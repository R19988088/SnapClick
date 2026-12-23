import Foundation
import IOKit.hid
import IOKit.hidsystem
import OSLog

final class ExternalFunctionKeyController {
    static let shared = ExternalFunctionKeyController()

    private let defaults = UserDefaults.standard
    private let baselineDefaultsKey = "externalFunctionKeyBaselines.v1"
    private let logger = Logger(
        subsystem: Bundle.main.bundleIdentifier ?? "com.snapclick.app",
        category: "ExternalFunctionKey"
    )
    private var eventSystemClient: IOHIDEventSystemClient?
    private var manager: IOHIDManager?
    private var reconciliationWorkItem: DispatchWorkItem?
    private var reconciliationWindow = ExternalFunctionKeyReconciliationWindow()
    private var serviceGenerationState = ExternalFunctionKeyServiceGenerationState()
    private var verificationScheduled = false
    private var baselines: [String: [HIDKeyMapping]] = [:]

    fileprivate struct ReconciliationResult: Equatable {
        var externalServiceCount = 0
        var reconciledServiceCount = 0
        var pendingServiceCount = 0
    }

    private enum ReconciliationEndReason: String {
        case verified
        case deadlineReached
        case stopped
    }

    private init() {
        loadBaselines()
    }

    func start() {
        guard manager == nil else {
            noteTopologyChange(.matched)
            return
        }

        loadBaselines()
        eventSystemClient = IOHIDEventSystemClientCreateSimpleClient(kCFAllocatorDefault)

        let manager = IOHIDManagerCreate(kCFAllocatorDefault, IOOptionBits(kIOHIDOptionsTypeNone))
        let matching: [String: Any] = [
            kIOHIDDeviceUsagePageKey as String: kHIDPage_GenericDesktop,
            kIOHIDDeviceUsageKey as String: kHIDUsage_GD_Keyboard
        ]
        IOHIDManagerSetDeviceMatching(manager, matching as CFDictionary)
        let context = Unmanaged.passUnretained(self).toOpaque()
        IOHIDManagerRegisterDeviceMatchingCallback(manager, externalFunctionKeyDeviceMatched, context)
        IOHIDManagerRegisterDeviceRemovalCallback(manager, externalFunctionKeyDeviceRemoved, context)
        IOHIDManagerScheduleWithRunLoop(manager, CFRunLoopGetMain(), CFRunLoopMode.commonModes.rawValue)
        let result = IOHIDManagerOpen(manager, IOOptionBits(kIOHIDOptionsTypeNone))
        guard result == kIOReturnSuccess else {
            print("[ExternalFunctionKey] HID manager open failed: \(result)")
            IOHIDManagerUnscheduleFromRunLoop(manager, CFRunLoopGetMain(), CFRunLoopMode.commonModes.rawValue)
            _ = IOHIDManagerClose(manager, IOOptionBits(kIOHIDOptionsTypeNone))
            self.eventSystemClient = nil
            return
        }

        self.manager = manager
        noteTopologyChange(.matched)
    }

    @discardableResult
    fileprivate func reload() -> ReconciliationResult {
        guard eventSystemClient != nil else { return ReconciliationResult() }
        let services = externalKeyboardServices()
        let activeRegistryIDs = Set(services.compactMap(serviceInstanceID))
        serviceGenerationState.removeServices(notIn: activeRegistryIDs)
        var result = ReconciliationResult()
        result.externalServiceCount = services.count
        for service in services {
            if reconcile(service) {
                result.reconciledServiceCount += 1
            } else {
                result.pendingServiceCount += 1
            }
        }
        logger.debug(
            "reload services=\(result.externalServiceCount, privacy: .public) reconciled=\(result.reconciledServiceCount, privacy: .public) pending=\(result.pendingServiceCount, privacy: .public)"
        )
        return result
    }

    func stop() {
        cancelReconciliationWindow(reason: .stopped)
        restoreConnectedServices()

        if let manager {
            IOHIDManagerUnscheduleFromRunLoop(manager, CFRunLoopGetMain(), CFRunLoopMode.commonModes.rawValue)
            let result = IOHIDManagerClose(manager, IOOptionBits(kIOHIDOptionsTypeNone))
            if result != kIOReturnSuccess {
                print("[ExternalFunctionKey] HID manager close failed: \(result)")
            }
        }
        manager = nil
        eventSystemClient = nil
        serviceGenerationState = ExternalFunctionKeyServiceGenerationState()
        persistBaselines()
    }

    func reconcileAfterWake() {
        noteTopologyChange(.wake)
    }

    func noteTopologyChange(_ event: ExternalFunctionKeyTopologyEvent) {
        let now = ProcessInfo.processInfo.systemUptime
        let wasActive = reconciliationWindow.deadline != nil
        let isDisplayChange = (event == .displayChanged)
        reconciliationWindow.noteEvent(at: now, isDisplayChange: isDisplayChange)
        verificationScheduled = false
        logger.info(
            "topology event=\(String(describing: event), privacy: .public) windowActive=\(wasActive, privacy: .public)"
        )

        // 显示器变化事件使用更长的初始延迟，等待 HID 服务稳定
        let initialDelay = isDisplayChange ?
            ExternalFunctionKeyReconciliationWindow.displayChangeInitialDelay : 0.0
        scheduleReconciliation(after: initialDelay)
    }

    private func reconcile(_ service: IOHIDServiceClient) -> Bool {
        let key = serviceKey(service)
        let current: [HIDKeyMapping]
        switch mappings(on: service) {
        case .available(let value):
            current = value
        case .temporarilyUnavailable:
            logger.debug("mapping pending key=\(key, privacy: .private(mask: .hash)) reason=temporary-read")
            return false
        case .malformed:
            logger.error("mapping malformed key=\(key, privacy: .private(mask: .hash))")
            return false
        }

        if AppSettings.shared.externalFunctionKeysUseStandard {
            let target = ExternalFunctionKeyPolicy.restoring(snapshot: baselines[key], current: current)
            guard target != current else {
                if baselines[key] != nil {
                    baselines.removeValue(forKey: key)
                    persistBaselines()
                }
                return true
            }
            guard setMappings(target, on: service) else { return false }
            guard verifyMappingsWithStabilityCheck(target, on: service) else { return false }
            baselines.removeValue(forKey: key)
            persistBaselines()
            logger.info("reconciled to standard mode key=\(key, privacy: .private(mask: .hash))")
            return true
        }

        let baseline = baselines[key] ?? ExternalFunctionKeyPolicy.baselineSnapshot(from: current)
        let target = ExternalFunctionKeyPolicy.applyingMediaMappings(to: baseline)
        if target == current {
            if baselines[key] == nil {
                baselines[key] = baseline
                persistBaselines()
            }
            return true
        }
        guard setMappings(target, on: service) else { return false }
        guard verifyMappingsWithStabilityCheck(target, on: service) else { return false }
        baselines[key] = baseline
        persistBaselines()
        logger.info("reconciled to media mode key=\(key, privacy: .private(mask: .hash))")
        return true
    }

    private func restoreConnectedServices() {
        guard eventSystemClient != nil else { return }
        for service in externalKeyboardServices() {
            let key = serviceKey(service)
            guard case .available(let current) = mappings(on: service) else {
                logger.debug("restore pending key=\(key, privacy: .private(mask: .hash))")
                continue
            }
            let target = ExternalFunctionKeyPolicy.restoring(snapshot: baselines[key], current: current)
            guard target != current else {
                baselines.removeValue(forKey: key)
                continue
            }
            guard setMappings(target, on: service), verifyMappings(target, on: service) else { continue }
            baselines.removeValue(forKey: key)
        }
    }

    private func externalKeyboardServices() -> [IOHIDServiceClient] {
        guard let eventSystemClient,
              let services = IOHIDEventSystemClientCopyServices(eventSystemClient) as? [IOHIDServiceClient] else {
            return []
        }
        return services.filter(isExternalKeyboard)
    }

    private func isExternalKeyboard(_ service: IOHIDServiceClient) -> Bool {
        guard IOHIDServiceClientConformsTo(
            service,
            UInt32(kHIDPage_GenericDesktop),
            UInt32(kHIDUsage_GD_Keyboard)
        ) != 0 else {
            return false
        }

        if (property(kIOHIDBuiltInKey, on: service) as? NSNumber)?.boolValue == true {
            return false
        }

        guard let transport = property(kIOHIDTransportKey, on: service) as? String else {
            return false
        }
        let normalizedTransport = transport.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return normalizedTransport == "usb" || normalizedTransport.hasPrefix("bluetooth")
    }

    private enum MappingReadResult {
        case available([HIDKeyMapping])
        case temporarilyUnavailable
        case malformed
    }

    private func mappings(on service: IOHIDServiceClient) -> MappingReadResult {
        let registryID = serviceInstanceID(service)
        guard let value = property(kIOHIDUserKeyUsageMapKey, on: service) else {
            guard let registryID else { return .temporarilyUnavailable }
            serviceGenerationState.recordMiss(for: registryID)
            switch serviceGenerationState.readState(for: registryID) {
            case .confirmedEmpty:
                return .available([])
            case .temporarilyUnavailable, .none:
                return .temporarilyUnavailable
            }
        }
        guard let dictionaries = value as? [[String: Any]] else {
            return .malformed
        }
        var mappings: [HIDKeyMapping] = []
        mappings.reserveCapacity(dictionaries.count)
        for dictionary in dictionaries {
            guard let mapping = HIDKeyMapping(dictionary: dictionary) else {
                return .malformed
            }
            mappings.append(mapping)
        }
        return .available(mappings)
    }

    private func setMappings(_ mappings: [HIDKeyMapping], on service: IOHIDServiceClient) -> Bool {
        let value = mappings.map(\.dictionary) as CFArray
        let success = IOHIDServiceClientSetProperty(
            service,
            kIOHIDUserKeyUsageMapKey as CFString,
            value
        )
        if !success {
            logger.error("set failed key=\(self.serviceKey(service), privacy: .private(mask: .hash)) registry=\(self.serviceInstanceID(service) ?? 0, privacy: .public)")
        }
        return success
    }

    private func verifyMappings(_ expected: [HIDKeyMapping], on service: IOHIDServiceClient) -> Bool {
        guard case .available(let actual) = mappings(on: service) else { return false }
        let matches = actual == expected
        if !matches {
            logger.debug(
                "readback mismatch registry=\(self.serviceInstanceID(service) ?? 0, privacy: .public) expectedCount=\(expected.count, privacy: .public) actualCount=\(actual.count, privacy: .public)"
            )
        }
        return matches
    }

    private func verifyMappingsWithStabilityCheck(_ expected: [HIDKeyMapping], on service: IOHIDServiceClient) -> Bool {
        // 只做一次同步回读。稳定性由 `scheduleVerificationReadback()` 在稍后的
        // 异步复读中确认；不要在 main run loop 上阻塞等待，否则键盘热插拔时
        // 会连续卡住主线程。
        guard verifyMappings(expected, on: service) else {
            logger.debug("first readback failed registry=\(self.serviceInstanceID(service) ?? 0, privacy: .public)")
            return false
        }
        return true
    }

    private func property(_ key: String, on service: IOHIDServiceClient) -> Any? {
        IOHIDServiceClientCopyProperty(service, key as CFString)
    }

    private func serviceInstanceID(_ service: IOHIDServiceClient) -> UInt64? {
        (IOHIDServiceClientGetRegistryID(service) as? NSNumber)?.uint64Value
    }

    private func serviceKey(_ service: IOHIDServiceClient) -> String {
        if let physicalID = property(kIOHIDPhysicalDeviceUniqueIDKey, on: service) as? String,
           !physicalID.isEmpty {
            return "physical:\(physicalID)"
        }
        if let serial = property(kIOHIDSerialNumberKey, on: service) as? String,
           !serial.isEmpty {
            return "serial:\(serial)"
        }

        let vendor = (property(kIOHIDVendorIDKey, on: service) as? NSNumber)?.uint64Value ?? 0
        let product = (property(kIOHIDProductIDKey, on: service) as? NSNumber)?.uint64Value ?? 0
        let location = (property(kIOHIDLocationIDKey, on: service) as? NSNumber)?.uint64Value ?? 0
        let transport = (property(kIOHIDTransportKey, on: service) as? String ?? "unknown").lowercased()
        return "hid:\(vendor):\(product):\(location):\(transport)"
    }

    private func scheduleReconciliation(after delay: TimeInterval) {
        reconciliationWorkItem?.cancel()
        let workItem = DispatchWorkItem { [weak self] in
            self?.runReconciliation()
        }
        reconciliationWorkItem = workItem
        DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: workItem)
    }

    private func runReconciliation() {
        reconciliationWorkItem = nil
        let now = ProcessInfo.processInfo.systemUptime
        guard let deadline = reconciliationWindow.deadline else { return }
        guard now < deadline else {
            cancelReconciliationWindow(reason: .deadlineReached)
            return
        }

        let wasVerification = verificationScheduled
        verificationScheduled = false
        let result = reload()
        if result.externalServiceCount > 0, result.pendingServiceCount == 0 {
            if wasVerification && reconciliationWindow.canFinishVerification(at: now) {
                cancelReconciliationWindow(reason: .verified)
            } else {
                scheduleVerificationReadback()
            }
            return
        }

        guard let delay = reconciliationWindow.nextDelay(at: now) else {
            cancelReconciliationWindow(reason: .deadlineReached)
            return
        }
        scheduleReconciliation(after: delay)
    }

    private func scheduleVerificationReadback() {
        verificationScheduled = true
        let now = ProcessInfo.processInfo.systemUptime
        scheduleReconciliation(after: reconciliationWindow.verificationDelay(at: now))
    }

    private func cancelReconciliationWindow(reason: ReconciliationEndReason) {
        reconciliationWorkItem?.cancel()
        reconciliationWorkItem = nil
        verificationScheduled = false
        reconciliationWindow.finish()
        logger.info("reconciliation finished reason=\(reason.rawValue, privacy: .public)")
    }

    private func loadBaselines() {
        guard let data = defaults.data(forKey: baselineDefaultsKey),
              let decoded = try? JSONDecoder().decode([String: [HIDKeyMapping]].self, from: data) else {
            return
        }
        baselines = decoded
    }

    private func persistBaselines() {
        guard let data = try? JSONEncoder().encode(baselines) else { return }
        defaults.set(data, forKey: baselineDefaultsKey)
    }
}

private func externalFunctionKeyDeviceMatched(
    _ context: UnsafeMutableRawPointer?,
    _: IOReturn,
    _: UnsafeMutableRawPointer?,
    _: IOHIDDevice
) {
    guard let context else { return }
    let controller = Unmanaged<ExternalFunctionKeyController>.fromOpaque(context).takeUnretainedValue()
    DispatchQueue.main.async {
        controller.noteTopologyChange(.matched)
    }
}

private func externalFunctionKeyDeviceRemoved(
    _ context: UnsafeMutableRawPointer?,
    _: IOReturn,
    _: UnsafeMutableRawPointer?,
    _: IOHIDDevice
) {
    guard let context else { return }
    let controller = Unmanaged<ExternalFunctionKeyController>.fromOpaque(context).takeUnretainedValue()
    DispatchQueue.main.async {
        controller.noteTopologyChange(.removed)
    }
}
