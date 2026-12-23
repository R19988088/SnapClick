import AppKit
import AudioToolbox
import CoreAudio

@MainActor
final class SoftwareVolumeController: ObservableObject {
    enum State: Equatable {
        case notInstalled
        case installing
        case uninstalling
        case disabled
        case starting
        case active
        case recovering
        case failed(String)
    }

    static let shared = SoftwareVolumeController()

    @Published private(set) var state: State = .disabled
    @Published private(set) var outputName = ""
    @Published private(set) var gain: Float32
    @Published private(set) var amplificationLevel: Float32
    @Published private(set) var usesSoftwareGain = false

    var isSupported: Bool {
        if #available(macOS 14.2, *) { return true }
        return false
    }

    var isDriverInstalled: Bool {
        FileManager.default.fileExists(atPath: Self.installedDriverURL.path)
    }

    var isActive: Bool { state == .active }
    var isEnabled: Bool { defaults.bool(forKey: enabledKey) && isDriverInstalled }

    var errorMessage: String? {
        guard case let .failed(message) = state else { return nil }
        return message
    }

    private var forwarder: NativeAudioTapForwarder?
    private var defaultOutputListener: AudioPropertyListenerToken?
    private var deviceListListener: AudioPropertyListenerToken?
    private var volumeListener: AudioPropertyListenerToken?
    private var muteListener: AudioPropertyListenerToken?
    private var screenParametersObserver: NSObjectProtocol?
    private var savedPhysicalOutput: AudioDeviceID?
    private var isChangingDefaultOutput = false
    private var isSyncingControl = false
    private let defaults = UserDefaults.standard
    private let gainKey = "softwareVolumeGain"
    private let amplificationKey = "softwareVolumeAmplification"
    private let enabledKey = "softwareVolumeEnabled"
    private let physicalUIDKey = "softwareVolumePhysicalOutputUID"
    /// 软件音量接管后，物理输出设备的硬件音量会被临时推到最大，
    /// 避免 tap 增益与硬件音量叠加成双重衰减；退出接管时必须还原。
    private var savedPhysicalVolume: Float32?
    private var savedPhysicalMuted: Bool?
    private var savedPhysicalVolumeUID: String?
    private let hardwareVolumeKey = "softwareVolumeSavedHardwareVolume"
    private let hardwareMutedKey = "softwareVolumeSavedHardwareMuted"
    private let hardwareVolumeUIDKey = "softwareVolumeSavedHardwareUID"
    private var lastNonzeroGain: Float32
    private var screenChangeRecoveryTask: Task<Void, Never>?
    private static let launchRetryDelays: [UInt64] = [0, 1, 2, 4, 8, 8]
    private static let installedDriverURL = URL(
        fileURLWithPath: "/Library/Audio/Plug-Ins/HAL/SnapClickAudio.driver",
        isDirectory: true
    )

    private init() {
        let savedGain = UserDefaults.standard.object(forKey: "softwareVolumeGain") as? NSNumber
        let savedAmplification = UserDefaults.standard.object(forKey: "softwareVolumeAmplification") as? NSNumber
        let initialGain = min(max(savedGain?.floatValue ?? 1, 0), 1)
        let initialAmplification = min(max(savedAmplification?.floatValue ?? 0.5, 0), 1)
        gain = initialGain
        amplificationLevel = initialAmplification
        lastNonzeroGain = initialGain > 0 ? initialGain : 1

        // 监听显示器参数变化（拔插显示器时触发）
        screenParametersObserver = NotificationCenter.default.addObserver(
            forName: NSApplication.didChangeScreenParametersNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor in
                self?.handleScreenParametersChanged()
            }
        }
    }

    deinit {
        if let observer = screenParametersObserver {
            NotificationCenter.default.removeObserver(observer)
        }
        screenChangeRecoveryTask?.cancel()
    }

    func prepareForLaunch() async {
        // 若上次异常退出时硬件音量被推到最大，先恢复用户原本的设备音量。
        restorePhysicalHardwareVolumeIfNeeded()
        await recoverStrandedControlOutput()
        if let control = try? SystemAudioDevice.controlOutputID(),
           (try? SystemAudioDevice.defaultOutputID()) == control {
            NSLog("[SnapClickAudio] control output is still default after recovery")
        }
        guard defaults.bool(forKey: enabledKey), isSupported, isDriverInstalled else {
            state = isDriverInstalled ? .disabled : .notInstalled
            return
        }
        await retryLaunchEnablement()
    }

    private func retryLaunchEnablement() async {
        for attempt in 0..<Self.launchRetryDelays.count {
            guard defaults.bool(forKey: enabledKey), isSupported, isDriverInstalled else { return }
            if attempt > 0 {
                state = .recovering
                try? await Task.sleep(
                    nanoseconds: Self.launchRetryDelays[attempt] * 1_000_000_000
                )
                guard !Task.isCancelled else { return }
            }
            state = .disabled
            await runInstall()
            if state == .active { return }
        }
    }

    func installAndEnable() {
        install()
    }

    func install() {
        guard state != .installing, state != .starting, state != .active, state != .recovering else { return }
        Task { @MainActor in
            await runInstall()
        }
    }

    private func runInstall() async {
        guard state != .installing, state != .starting, state != .active, state != .recovering else { return }
        guard #available(macOS 14.2, *) else {
            state = .failed("Software volume requires macOS 14.2 or later")
            return
        }
        do {
            if !isDriverInstalled {
                state = .installing
                try Self.installDriver()
                guard !Task.isCancelled else { return }
                state = .starting
            } else {
                state = .starting
            }
            try await start()
            guard !Task.isCancelled, state == .starting else {
                restoreAndStop()
                return
            }
            defaults.set(true, forKey: enabledKey)
            state = .active
            print("软件音量已启用: \(outputName)")
        } catch {
            let shouldRetryAutomaticRecovery =
                defaults.bool(forKey: enabledKey) && isDriverInstalled
            restoreAndStop()
            if shouldRetryAutomaticRecovery {
                installDefaultOutputListener()
            }
            state = .failed(error.localizedDescription)
            print("软件音量启用失败: \(error.localizedDescription)")
            NSLog("[SnapClickAudio] install failed: %@", error.localizedDescription)
        }
    }

    func uninstall() {
        guard state != .installing, state != .uninstalling else { return }
        state = .uninstalling
        restoreAndStop()
        do {
            try Self.uninstallDriver()
            defaults.set(false, forKey: enabledKey)
            state = .notInstalled
        } catch {
            state = .failed(error.localizedDescription)
        }
    }

    func disable() {
        restoreAndStop()
        defaults.set(false, forKey: enabledKey)
        state = .disabled
    }

    func restoreAndStop() {
        defaultOutputListener = nil
        deviceListListener = nil
        volumeListener = nil
        muteListener = nil
        screenChangeRecoveryTask?.cancel()
        screenChangeRecoveryTask = nil
        restorePhysicalHardwareVolumeIfNeeded()
        restorePhysicalOutput()
        forwarder?.stop()
        forwarder = nil
        outputName = ""
        usesSoftwareGain = false
    }

    private func handleScreenParametersChanged() {
        // 取消之前的恢复任务
        screenChangeRecoveryTask?.cancel()

        // 只在活动状态下处理
        guard state == .active else { return }

        // 延迟处理，等待音频设备稳定
        screenChangeRecoveryTask = Task { @MainActor in
            do {
                try await Task.sleep(nanoseconds: 800_000_000) // 800ms
                guard !Task.isCancelled else { return }

                // 检查虚拟控制设备是否仍然是默认输出
                guard let control = try? SystemAudioDevice.controlOutputID(),
                      (try? SystemAudioDevice.defaultOutputID()) == control else {
                    // 默认输出不是虚拟设备，不需要处理
                    return
                }

                // 检查保存的物理设备是否仍然可用
                if let savedUID = defaults.string(forKey: physicalUIDKey),
                   let savedDevice = try? SystemAudioDevice.deviceID(uid: savedUID),
                   let _ = try? SystemAudioDevice.name(for: savedDevice) {
                    // 保存的设备仍然可用，重新启动转发
                    NSLog("[SnapClickAudio] display reconnected, restarting audio forwarding to saved device")
                    if #available(macOS 14.2, *) {
                        do {
                            try await restartForwardingAfterDisplayChange(to: savedDevice)
                        } catch {
                            NSLog("[SnapClickAudio] display reconnected forwarding restart failed: \(error.localizedDescription)")
                            beginPhysicalOutputRecovery()
                        }
                    }
                } else {
                    // 保存的设备不可用，尝试回退到其他物理设备
                    NSLog("[SnapClickAudio] display reconnected, saved device unavailable, attempting fallback")
                    beginPhysicalOutputRecovery()
                }
            } catch {
                NSLog("[SnapClickAudio] screen parameters change recovery failed: \(error.localizedDescription)")
            }
        }
    }

    @available(macOS 14.2, *)
    private func restartForwardingAfterDisplayChange(to physical: AudioDeviceID) async throws {
        // 停止当前的转发
        forwarder?.stop()
        forwarder = nil
        restorePhysicalHardwareVolumeIfNeeded()

        // 等待一小段时间让音频系统稳定
        try await Task.sleep(nanoseconds: 200_000_000) // 200ms
        guard !Task.isCancelled else { return }

        // 重新启动转发
        try startForwarding(to: physical)
        outputName = (try? SystemAudioDevice.name(for: physical)) ?? ""

        // 重新安装监听器
        if let control = try? SystemAudioDevice.controlOutputID() {
            volumeListener = nil
            muteListener = nil
            volumeListener = try? SystemAudioDevice.addOutputControlListener(
                deviceID: control,
                selector: kAudioDevicePropertyVolumeScalar
            ) { [weak self] in self?.syncFromControl(control) }
            muteListener = try? SystemAudioDevice.addOutputControlListener(
                deviceID: control,
                selector: kAudioDevicePropertyMute
            ) { [weak self] in self?.syncFromControl(control) }
        }

        NSLog("[SnapClickAudio] audio forwarding restarted successfully after display change")
    }

    func setGain(_ gain: Float32) {
        let clamped = min(max(gain, 0), 1)
        self.gain = clamped
        if clamped > 0 { lastNonzeroGain = clamped }
        defaults.set(clamped, forKey: gainKey)
        updateForwarderGain()
        if !isSyncingControl,
           let control = try? SystemAudioDevice.controlOutputID() {
            isSyncingControl = true
            try? SystemAudioDevice.setOutputVolume(clamped, for: control)
            try? SystemAudioDevice.setOutputMuted(clamped == 0, for: control)
            isSyncingControl = false
        }
    }

    func setAmplificationLevel(_ level: Float32) {
        amplificationLevel = min(max(level, 0), 1)
        defaults.set(amplificationLevel, forKey: amplificationKey)
        updateForwarderGain()
    }

    private func updateForwarderGain() {
        forwarder?.setGain(
            effectiveOutputGain(volume: gain, amplificationLevel: amplificationLevel)
        )
    }

    func handleMediaKey(_ keyType: Int32) -> Bool {
        guard state == .active, usesSoftwareGain else { return false }
        if let control = try? SystemAudioDevice.controlOutputID(),
           (try? SystemAudioDevice.defaultOutputID()) == control {
            return false
        }
        switch keyType {
        case NX_KEYTYPE_SOUND_UP:
            setGain(gain + 1.0 / 16.0)
        case NX_KEYTYPE_SOUND_DOWN:
            setGain(gain - 1.0 / 16.0)
        case NX_KEYTYPE_MUTE:
            setGain(gain > 0 ? 0 : lastNonzeroGain)
        default:
            return false
        }
        return true
    }

    @available(macOS 14.2, *)
    private func start(physicalDevice requestedPhysical: AudioDeviceID? = nil) async throws {
        guard let control = try await waitForControlOutput() else {
            throw SoftwareVolumeError.controlDeviceUnavailable
        }
        let physical: AudioDeviceID
        if let requestedPhysical {
            physical = requestedPhysical
        } else if try SystemAudioDevice.defaultOutputID() == control {
            guard let restored = try savedPhysicalDevice() else {
                throw SoftwareVolumeError.noPhysicalOutput
            }
            physical = restored
        } else {
            physical = try SystemAudioDevice.defaultOutputID()
        }
        savedPhysicalOutput = physical
        defaults.set(try SystemAudioDevice.uid(for: physical), forKey: physicalUIDKey)
        usesSoftwareGain = true
        isChangingDefaultOutput = true
        defer { isChangingDefaultOutput = false }
        // 先把默认输出切到虚拟设备，再启动转发，避免转发信号与原始信号
        // 在物理设备上短暂叠加。
        try SystemAudioDevice.setDefaultOutput(control)
        try startForwarding(to: physical)
        outputName = (try? SystemAudioDevice.name(for: physical)) ?? ""
        installListeners(control: control)
    }

    private func installListeners(control: AudioDeviceID) {
        if deviceListListener == nil {
            deviceListListener = try? SystemAudioDevice.addDeviceListListener { [weak self] in
                self?.handleDeviceListChange()
            }
        }
        installDefaultOutputListener()
        volumeListener = try? SystemAudioDevice.addOutputControlListener(
            deviceID: control,
            selector: kAudioDevicePropertyVolumeScalar
        ) { [weak self] in self?.syncFromControl(control) }
        muteListener = try? SystemAudioDevice.addOutputControlListener(
            deviceID: control,
            selector: kAudioDevicePropertyMute
        ) { [weak self] in self?.syncFromControl(control) }
        try? SystemAudioDevice.setOutputVolume(gain, for: control)
        try? SystemAudioDevice.setOutputMuted(gain == 0, for: control)
    }

    private func installDefaultOutputListener() {
        defaultOutputListener = try? SystemAudioDevice.addDefaultOutputListener { [weak self] in
            self?.restartForCurrentOutput()
        }
    }

    private func restartForCurrentOutput() {
        guard !isChangingDefaultOutput else { return }
        guard #available(macOS 14.2, *) else { return }
        do {
            let current = try SystemAudioDevice.defaultOutputID()
            guard let control = try SystemAudioDevice.controlOutputID() else { return }
            let canAutomaticallyResume: Bool
            switch state {
            case .disabled, .failed:
                canAutomaticallyResume = true
            default:
                canAutomaticallyResume = false
            }
            if canAutomaticallyResume,
               defaults.bool(forKey: enabledKey),
               current == control {
                install()
                return
            }
            guard state == .active, current != control else { return }
            try deactivateForSelectedOutput(current)
        } catch {
            isChangingDefaultOutput = false
            restoreAndStop()
            state = .failed(error.localizedDescription)
        }
    }

    private func deactivateForSelectedOutput(_ physical: AudioDeviceID) throws {
        deviceListListener = nil
        volumeListener = nil
        muteListener = nil
        isChangingDefaultOutput = true
        defer { isChangingDefaultOutput = false }
        restorePhysicalHardwareVolumeIfNeeded()
        try SystemAudioDevice.setDefaultOutput(physical)
        let oldForwarder = forwarder
        forwarder = nil
        Task.detached(priority: .userInitiated) {
            oldForwarder?.stop()
        }
        savedPhysicalOutput = physical
        defaults.set(try SystemAudioDevice.uid(for: physical), forKey: physicalUIDKey)
        outputName = (try? SystemAudioDevice.name(for: physical)) ?? ""
        usesSoftwareGain = false
        state = .disabled
    }

    private func handleDeviceListChange() {
        guard defaults.bool(forKey: enabledKey),
              state == .active || state == .recovering,
              let uid = defaults.string(forKey: physicalUIDKey) else { return }
        let physical = try? SystemAudioDevice.deviceID(uid: uid)
        switch (state, physical ?? nil) {
        case (.active, nil):
            beginPhysicalOutputRecovery()
        case let (.recovering, .some(device)):
            resumeRecoveredPhysicalOutput(device)
        default:
            break
        }
    }

    private func beginPhysicalOutputRecovery() {
        guard defaults.bool(forKey: enabledKey), state == .active else { return }
        state = .recovering
        defaultOutputListener = nil
        volumeListener = nil
        muteListener = nil
        restorePhysicalHardwareVolumeIfNeeded()
        forwarder?.stop()
        forwarder = nil
        savedPhysicalOutput = nil
        usesSoftwareGain = false

        guard let fallback = try? fallbackPhysicalOutput() else { return }
        isChangingDefaultOutput = true
        try? SystemAudioDevice.setDefaultOutput(fallback)
        isChangingDefaultOutput = false
        outputName = (try? SystemAudioDevice.name(for: fallback)) ?? ""
    }

    private func resumeRecoveredPhysicalOutput(_ physical: AudioDeviceID) {
        guard #available(macOS 14.2, *), state == .recovering else { return }
        state = .starting
        Task { @MainActor in
            do {
                guard let control = try await waitForControlOutput() else {
                    throw SoftwareVolumeError.controlDeviceUnavailable
                }
                savedPhysicalOutput = physical
                isChangingDefaultOutput = true
                try SystemAudioDevice.setDefaultOutput(control)
                try startForwarding(to: physical)
                usesSoftwareGain = true
                outputName = (try? SystemAudioDevice.name(for: physical)) ?? ""
                installListeners(control: control)
                isChangingDefaultOutput = false
                state = .active
            } catch {
                isChangingDefaultOutput = false
                restoreAndStop()
                state = .failed(error.localizedDescription)
            }
        }
    }

    @available(macOS 14.2, *)
    private func startForwarding(to physical: AudioDeviceID) throws {
        let replacement = NativeAudioTapForwarder()
        try replacement.start(physicalDevice: physical)
        replacement.setGain(
            effectiveOutputGain(volume: gain, amplificationLevel: amplificationLevel)
        )
        forwarder = replacement
        maximizePhysicalHardwareVolume(physical)
    }

    /// 物理设备自身的硬件音量会和 tap 增益叠加。接管期间把它推到最大，
    /// 让“50% 放大档”精确对应系统 100% 响度，而不是被硬件音量二次衰减。
    private func maximizePhysicalHardwareVolume(_ physical: AudioDeviceID) {
        guard let uid = try? SystemAudioDevice.uid(for: physical) else { return }
        if savedPhysicalVolumeUID == uid, savedPhysicalVolume != nil { return }
        restorePhysicalHardwareVolumeIfNeeded()

        guard let volume = try? SystemAudioDevice.outputVolume(for: physical) else { return }
        let muted = try? SystemAudioDevice.outputMuted(for: physical)
        savedPhysicalVolume = volume
        savedPhysicalMuted = muted
        savedPhysicalVolumeUID = uid
        defaults.set(volume, forKey: hardwareVolumeKey)
        if let muted { defaults.set(muted, forKey: hardwareMutedKey) }
        defaults.set(uid, forKey: hardwareVolumeUIDKey)

        try? SystemAudioDevice.setOutputMuted(false, for: physical)
        try? SystemAudioDevice.setOutputVolume(1, for: physical)
        NSLog("[SnapClickAudio] normalized hardware volume %@: %.3f -> 1.000",
              uid, Double(volume))
    }

    private func restorePhysicalHardwareVolumeIfNeeded() {
        let uid = savedPhysicalVolumeUID ?? defaults.string(forKey: hardwareVolumeUIDKey)
        let volume = savedPhysicalVolume
            ?? (defaults.object(forKey: hardwareVolumeKey) as? NSNumber)?.floatValue
        let muted = savedPhysicalMuted
            ?? (defaults.object(forKey: hardwareMutedKey) as? NSNumber)?.boolValue

        if let uid, let volume,
           let device = (try? SystemAudioDevice.deviceID(uid: uid)) ?? nil {
            try? SystemAudioDevice.setOutputVolume(volume, for: device)
            if let muted {
                try? SystemAudioDevice.setOutputMuted(muted, for: device)
            }
            NSLog("[SnapClickAudio] restored hardware volume %@ -> %.3f", uid, Double(volume))
        }

        savedPhysicalVolume = nil
        savedPhysicalMuted = nil
        savedPhysicalVolumeUID = nil
        defaults.removeObject(forKey: hardwareVolumeKey)
        defaults.removeObject(forKey: hardwareMutedKey)
        defaults.removeObject(forKey: hardwareVolumeUIDKey)
    }


    private func fallbackPhysicalOutput() throws -> AudioDeviceID {
        let outputs = try SystemAudioDevice.physicalOutputDeviceIDs()
        guard let fallback = try outputs.first(where: SystemAudioDevice.isBuiltInOutput) ?? outputs.first else {
            throw SoftwareVolumeError.noPhysicalOutput
        }
        return fallback
    }

    private func syncFromControl(_ control: AudioDeviceID) {
        guard !isSyncingControl else { return }
        let volume = (try? SystemAudioDevice.outputVolume(for: control)) ?? gain
        let muted = (try? SystemAudioDevice.outputMuted(for: control)) ?? false
        isSyncingControl = true
        setGain(muted ? 0 : volume)
        isSyncingControl = false
    }

    private func restorePhysicalOutput() {
        guard let physical = savedPhysicalOutput ?? (try? savedPhysicalDevice()) else { return }
        if (try? SystemAudioDevice.defaultOutputID()) != physical {
            isChangingDefaultOutput = true
            try? SystemAudioDevice.setDefaultOutput(physical)
            isChangingDefaultOutput = false
        }
        savedPhysicalOutput = nil
    }

    private func savedPhysicalDevice() throws -> AudioDeviceID? {
        if let uid = defaults.string(forKey: physicalUIDKey),
           let device = try SystemAudioDevice.deviceID(uid: uid) {
            return device
        }
        return try SystemAudioDevice.physicalOutputDeviceIDs().first
    }

    private func recoverStrandedControlOutput() async {
        guard let control = try? SystemAudioDevice.controlOutputID() else { return }
        for attempt in 0..<Self.launchRetryDelays.count {
            guard (try? SystemAudioDevice.defaultOutputID()) == control,
                  let physical = try? savedPhysicalDevice() else { return }
            if attempt > 0 {
                try? await Task.sleep(
                    nanoseconds: Self.launchRetryDelays[attempt] * 1_000_000_000
                )
                guard !Task.isCancelled else { return }
            }
            try? SystemAudioDevice.setDefaultOutput(physical)
            if (try? SystemAudioDevice.defaultOutputID()) != control {
                NSLog("[SnapClickAudio] restored physical output: %@", (try? SystemAudioDevice.name(for: physical)) ?? "unknown")
                return
            }
        }
        NSLog("[SnapClickAudio] failed to restore physical output from stranded control output")
    }

    private func waitForControlOutput() async throws -> AudioDeviceID? {
        for _ in 0..<40 {
            if let device = try SystemAudioDevice.controlOutputID() { return device }
            do {
                try await Task.sleep(nanoseconds: 100_000_000)
            } catch {
                return nil
            }
        }
        return nil
    }

    private static func installDriver() throws {
        guard let source = Bundle.main.resourceURL?.appendingPathComponent("SnapClickAudio.driver", isDirectory: true),
              FileManager.default.fileExists(atPath: source.path) else {
            throw SoftwareVolumeError.embeddedDriverMissing
        }
        try verifyDriver(at: source)
        let staging = installedDriverURL.deletingLastPathComponent()
            .appendingPathComponent(".SnapClickAudio.driver.installing")
        try runPrivileged([
            "/bin/rm -rf \(shellQuote(staging.path))",
            "/usr/bin/ditto \(shellQuote(source.path)) \(shellQuote(staging.path))",
            "/usr/sbin/chown -R root:wheel \(shellQuote(staging.path))",
            "/bin/chmod -R u=rwX,go=rX \(shellQuote(staging.path))",
            "/bin/rm -rf \(shellQuote(installedDriverURL.path))",
            "/bin/mv \(shellQuote(staging.path)) \(shellQuote(installedDriverURL.path))",
            "/usr/bin/killall coreaudiod || true",
        ], operation: "installation")
    }

    private static func uninstallDriver() throws {
        try runPrivileged([
            "/bin/rm -rf \(shellQuote(installedDriverURL.path))",
            "/usr/bin/killall coreaudiod || true",
        ], operation: "uninstallation")
    }

    private static func verifyDriver(at url: URL) throws {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/codesign")
        process.arguments = ["--verify", "--deep", "--strict", url.path]
        try process.run()
        process.waitUntilExit()
        guard process.terminationStatus == 0 else { throw SoftwareVolumeError.invalidDriverSignature }
        guard Bundle(url: url)?.bundleIdentifier == "com.snapclick.audio.driver" else {
            throw SoftwareVolumeError.invalidDriverIdentifier
        }
    }

    private static func runPrivileged(_ commands: [String], operation: String) throws {
        let command = commands.joined(separator: " && ")
        let escaped = command.replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "\"", with: "\\\"")
        var errorInfo: NSDictionary?
        let result = NSAppleScript(source: "do shell script \"\(escaped)\" with administrator privileges")?
            .executeAndReturnError(&errorInfo)
        guard result != nil, errorInfo == nil else {
            throw SoftwareVolumeError.driverOperationFailed(operation, errorInfo?.description ?? "Unknown error")
        }
    }

    private static func shellQuote(_ value: String) -> String {
        "'" + value.replacingOccurrences(of: "'", with: "'\\''") + "'"
    }
}

private enum SoftwareVolumeError: Error, LocalizedError {
    case embeddedDriverMissing
    case invalidDriverSignature
    case invalidDriverIdentifier
    case driverOperationFailed(String, String)
    case controlDeviceUnavailable
    case noPhysicalOutput
    case coreAudio(String, OSStatus)
    case ownProcessUnavailable
    case aggregateFormatUnavailable

    var errorDescription: String? {
        switch self {
        case .embeddedDriverMissing: return "The bundled SnapClick audio driver is missing"
        case .invalidDriverSignature: return "The bundled SnapClick audio driver signature is invalid"
        case .invalidDriverIdentifier: return "The bundled SnapClick audio driver identifier is invalid"
        case let .driverOperationFailed(operation, message): return "Audio driver \(operation) failed: \(message)"
        case .controlDeviceUnavailable: return "SnapClick Control Output did not become available"
        case .noPhysicalOutput: return "No physical audio output is available"
        case let .coreAudio(operation, status):
            return "\(operation) failed with CoreAudio status \(status)"
        case .ownProcessUnavailable:
            return "SnapClick could not exclude its own audio from the system tap"
        case .aggregateFormatUnavailable:
            return "The system audio tap did not provide a playback format"
        }
    }
}

private final class NativeAudioTapForwarder {
    private var tapID = AudioObjectID(kAudioObjectUnknown)
    private var aggregateDeviceID = AudioObjectID(kAudioObjectUnknown)
    private var captureIOProcID: AudioDeviceIOProcID?
    private var outputUnit: AudioUnit?
    private let captureQueue = DispatchQueue(
        label: "com.snapclick.audio.tap",
        qos: .userInteractive
    )
    private let ring: OpaquePointer
    private static let maximumFramesPerSlice: UInt32 = 4096

    init() {
        guard let ring = SCAudioRingBufferCreate(1 << 20) else {
            fatalError("Unable to allocate audio ring buffer")
        }
        self.ring = ring
    }

    deinit {
        stop()
        SCAudioRingBufferDestroy(ring)
    }

    @available(macOS 14.2, *)
    func start(physicalDevice: AudioDeviceID) throws {
        stop()
        SCAudioRingBufferReset(ring)
        guard let processID = try Self.audioProcessObjectID(pid: getpid()) else {
            throw SoftwareVolumeError.ownProcessUnavailable
        }

        let description = CATapDescription(
            stereoGlobalTapButExcludeProcesses: [processID]
        )
        description.name = "SnapClick Software Volume"
        description.uuid = UUID()
        description.isPrivate = true
        description.muteBehavior = CATapMuteBehavior(rawValue: 2)!

        try Self.check(
            AudioHardwareCreateProcessTap(description, &tapID),
            "create system audio tap"
        )

        let aggregateDescription: [String: Any] = [
            kAudioAggregateDeviceNameKey: "SnapClick Audio Tap",
            kAudioAggregateDeviceUIDKey: "com.snapclick.audio.tap.\(UUID().uuidString)",
            kAudioAggregateDeviceIsPrivateKey: true,
            kAudioAggregateDeviceTapAutoStartKey: true,
            kAudioAggregateDeviceTapListKey: [[
                kAudioSubTapUIDKey: description.uuid.uuidString
            ]]
        ]
        do {
            try Self.check(
                AudioHardwareCreateAggregateDevice(
                    aggregateDescription as CFDictionary,
                    &aggregateDeviceID
                ),
                "create private tap device"
            )
            let format = try Self.inputStreamFormat(deviceID: aggregateDeviceID)
            try startCapture()
            try startOutput(physicalDevice: physicalDevice, format: format)
        } catch {
            stop()
            throw error
        }
    }

    func stop() {
        if let outputUnit {
            AudioOutputUnitStop(outputUnit)
            AudioUnitUninitialize(outputUnit)
            AudioComponentInstanceDispose(outputUnit)
        }
        outputUnit = nil

        if aggregateDeviceID != kAudioObjectUnknown, let captureIOProcID {
            AudioDeviceStop(aggregateDeviceID, captureIOProcID)
            AudioDeviceDestroyIOProcID(aggregateDeviceID, captureIOProcID)
        }
        captureIOProcID = nil

        if aggregateDeviceID != kAudioObjectUnknown {
            AudioHardwareDestroyAggregateDevice(aggregateDeviceID)
            aggregateDeviceID = kAudioObjectUnknown
        }
        if tapID != kAudioObjectUnknown {
            if #available(macOS 14.2, *) {
                AudioHardwareDestroyProcessTap(tapID)
            }
            tapID = kAudioObjectUnknown
        }
        SCAudioRingBufferReset(ring)
    }

    func setGain(_ gain: Float32) {
        SCAudioRingBufferSetGain(ring, min(max(gain, 0), 2))
    }

    private func startCapture() throws {
        var ioProcID: AudioDeviceIOProcID?
        try Self.check(
            AudioDeviceCreateIOProcIDWithBlock(
                &ioProcID,
                aggregateDeviceID,
                captureQueue
            ) { [weak self] _, inputData, _, _, _ in
                self?.capture(inputData)
            },
            "create tap capture callback"
        )
        guard let ioProcID else {
            throw SoftwareVolumeError.coreAudio("create tap capture callback", kAudio_ParamError)
        }
        captureIOProcID = ioProcID
        try Self.check(
            AudioDeviceStart(aggregateDeviceID, ioProcID),
            "start tap capture"
        )
    }

    private func capture(_ buffers: UnsafePointer<AudioBufferList>) {
        let mutable = UnsafeMutablePointer(mutating: buffers)
        for buffer in UnsafeMutableAudioBufferListPointer(mutable) {
            guard let data = buffer.mData else { continue }
            let count = Int(buffer.mDataByteSize) / MemoryLayout<Float32>.size
            SCAudioRingBufferWrite(
                ring,
                data.assumingMemoryBound(to: Float32.self),
                count
            )
        }
    }

    private func startOutput(
        physicalDevice: AudioDeviceID,
        format: AudioStreamBasicDescription
    ) throws {
        let output = try Self.makeHALUnit()
        do {
            var device = physicalDevice
            try Self.set(
                output,
                kAudioOutputUnitProperty_CurrentDevice,
                kAudioUnitScope_Global,
                0,
                &device,
                "select physical output"
            )
            var clientFormat = format
            try Self.set(
                output,
                kAudioUnitProperty_StreamFormat,
                kAudioUnitScope_Input,
                0,
                &clientFormat,
                "set physical client format"
            )
            var maximumFrames = Self.maximumFramesPerSlice
            try Self.set(
                output,
                kAudioUnitProperty_MaximumFramesPerSlice,
                kAudioUnitScope_Global,
                0,
                &maximumFrames,
                "set physical output maximum frames"
            )
            var callback = AURenderCallbackStruct(
                inputProc: Self.renderCallback,
                inputProcRefCon: Unmanaged.passUnretained(self).toOpaque()
            )
            try Self.set(
                output,
                kAudioUnitProperty_SetRenderCallback,
                kAudioUnitScope_Input,
                0,
                &callback,
                "set physical render callback"
            )
            try Self.check(AudioUnitInitialize(output), "initialize physical output")
            outputUnit = output
            try Self.check(AudioOutputUnitStart(output), "start physical output")
        } catch {
            AudioComponentInstanceDispose(output)
            throw error
        }
    }

    private func render(
        flags: UnsafeMutablePointer<AudioUnitRenderActionFlags>,
        buffers: UnsafeMutablePointer<AudioBufferList>
    ) -> OSStatus {
        let gain = SCAudioRingBufferGetGain(ring)
        var readCount = 0
        for buffer in UnsafeMutableAudioBufferListPointer(buffers) {
            guard let data = buffer.mData else { continue }
            let samples = data.assumingMemoryBound(to: Float32.self)
            let count = Int(buffer.mDataByteSize) / MemoryLayout<Float32>.size
            readCount += SCAudioRingBufferRead(ring, samples, count)
            if gain != 1 {
                for index in 0..<count {
                    samples[index] = limitedAudioSample(samples[index], gain: gain)
                }
            }
        }
        if readCount > 0 {
            flags.pointee.remove(.unitRenderAction_OutputIsSilence)
        }
        return noErr
    }

    private static let renderCallback: AURenderCallback = {
        refCon, flags, _, _, _, buffers in
        guard let buffers else { return kAudio_ParamError }
        return Unmanaged<NativeAudioTapForwarder>.fromOpaque(refCon)
            .takeUnretainedValue()
            .render(flags: flags, buffers: buffers)
    }

    private static func audioProcessObjectID(pid: pid_t) throws -> AudioObjectID? {
        let system = AudioObjectID(kAudioObjectSystemObject)
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyTranslatePIDToProcessObject,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        var processID = AudioObjectID(kAudioObjectUnknown)
        var size = UInt32(MemoryLayout<AudioObjectID>.size)
        var qualifier = pid
        let qualifierSize = UInt32(MemoryLayout<pid_t>.size)
        try check(
            AudioObjectGetPropertyData(
                system,
                &address,
                qualifierSize,
                &qualifier,
                &size,
                &processID
            ),
            "resolve SnapClick audio process"
        )
        return processID == kAudioObjectUnknown ? nil : processID
    }

    private static func inputStreamFormat(
        deviceID: AudioDeviceID
    ) throws -> AudioStreamBasicDescription {
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertyStreamFormat,
            mScope: kAudioDevicePropertyScopeInput,
            mElement: kAudioObjectPropertyElementMain
        )
        var format = AudioStreamBasicDescription()
        var size = UInt32(MemoryLayout<AudioStreamBasicDescription>.size)
        try check(
            AudioObjectGetPropertyData(deviceID, &address, 0, nil, &size, &format),
            "read tap stream format"
        )
        guard format.mChannelsPerFrame > 0, format.mSampleRate > 0 else {
            throw SoftwareVolumeError.aggregateFormatUnavailable
        }
        return format
    }

    private static func makeHALUnit() throws -> AudioUnit {
        var description = AudioComponentDescription(
            componentType: kAudioUnitType_Output,
            componentSubType: kAudioUnitSubType_HALOutput,
            componentManufacturer: kAudioUnitManufacturer_Apple,
            componentFlags: 0,
            componentFlagsMask: 0
        )
        guard let component = AudioComponentFindNext(nil, &description) else {
            throw SoftwareVolumeError.coreAudio("find HAL output unit", kAudio_ParamError)
        }
        var unit: AudioUnit?
        try check(AudioComponentInstanceNew(component, &unit), "create HAL output unit")
        guard let unit else {
            throw SoftwareVolumeError.coreAudio("create HAL output unit", kAudio_ParamError)
        }
        return unit
    }

    private static func set<T>(
        _ unit: AudioUnit,
        _ property: AudioUnitPropertyID,
        _ scope: AudioUnitScope,
        _ element: AudioUnitElement,
        _ value: inout T,
        _ operation: String
    ) throws {
        let status = withUnsafeBytes(of: &value) { bytes in
            AudioUnitSetProperty(
                unit,
                property,
                scope,
                element,
                bytes.baseAddress,
                UInt32(bytes.count)
            )
        }
        try check(status, operation)
    }

    private static func check(_ status: OSStatus, _ operation: String) throws {
        guard status == noErr else {
            throw SoftwareVolumeError.coreAudio(operation, status)
        }
    }
}
