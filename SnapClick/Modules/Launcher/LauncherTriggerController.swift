import AppKit
import ApplicationServices
import CoreGraphics
import Darwin
import Foundation
import IOKit.hidsystem

private let launcherSystemDefinedEventRawValue: UInt32 = 14

enum LauncherCornerConfiguration {
    static func screenID(_ screen: NSScreen) -> String {
        String((screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value ?? 0)
    }

    static func corners(for screen: NSScreen) -> Set<LauncherCorner> {
        let key = "launcherCorners.\(screenID(screen))"
        guard UserDefaults.standard.object(forKey: key) != nil else { return [.bottomRight] }
        return Set((UserDefaults.standard.stringArray(forKey: key) ?? []).compactMap(LauncherCorner.init(rawValue:)))
    }

    static func set(_ corners: Set<LauncherCorner>, for screen: NSScreen) {
        UserDefaults.standard.set(corners.map(\.rawValue).sorted(), forKey: "launcherCorners.\(screenID(screen))")
        NotificationCenter.default.post(name: .launcherSettingsDidChange, object: nil)
    }
}

@MainActor
final class LauncherTriggerController {
    static let shared = LauncherTriggerController()

    private var cornerTimer: Timer?
    private var cornerDwellGate = LauncherCornerDwellGate()
    private var lastTriggerTime: TimeInterval = 0
    private var eventTap: CFMachPort?
    private var eventSource: CFRunLoopSource?
    private var multitouch: LauncherMultitouchMonitor?
    private var warnedConflicts: Set<String> = []
    private var hintPanel: NSPanel?

    func start() {
        stopRuntimeTriggers(restoreSystemGesture: false)
        guard AppSettings.shared.launcherEnabled else {
            LauncherStore.shared.stop()
            multitouch?.setEnabled(false)
            LauncherSystemGesturePreferences.restore()
            return
        }
        LauncherStore.shared.start()
        startCornerMonitor()
        if AppSettings.shared.launcherSystemTakeover {
            startLaunchPanelKeyTap()
            LauncherSystemGesturePreferences.disableAndRemember()
            let monitor: LauncherMultitouchMonitor
            if let multitouch {
                monitor = multitouch
            } else {
                monitor = LauncherMultitouchMonitor { [weak self] in
                    Task { @MainActor in self?.trigger(on: Self.screenUnderPointer()) }
                }
                multitouch = monitor
                monitor.start()
            }
            monitor.setEnabled(true)
        } else {
            multitouch?.setEnabled(false)
            LauncherSystemGesturePreferences.restore()
        }
        showCornerHintIfNeeded()
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) {
            guard AppSettings.shared.launcherEnabled else { return }
            LauncherWindowController.shared.prewarm()
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { [weak self] in self?.warnAboutConfiguredConflicts() }
    }

    func stop(restoreSystemGesture: Bool = true) {
        stopRuntimeTriggers(restoreSystemGesture: restoreSystemGesture)
        multitouch?.setEnabled(false)
    }

    func shutdown() {
        stopRuntimeTriggers(restoreSystemGesture: true)
        multitouch?.shutdown()
    }

    private func stopRuntimeTriggers(restoreSystemGesture: Bool) {
        cornerTimer?.invalidate()
        cornerTimer = nil
        cornerDwellGate = LauncherCornerDwellGate()
        if let eventTap { CGEvent.tapEnable(tap: eventTap, enable: false) }
        if let eventSource { CFRunLoopRemoveSource(CFRunLoopGetMain(), eventSource, .commonModes) }
        eventTap = nil
        eventSource = nil
        if restoreSystemGesture { LauncherSystemGesturePreferences.restore() }
    }

    func setCorner(_ corner: LauncherCorner, enabled: Bool, for screen: NSScreen) {
        var corners = LauncherCornerConfiguration.corners(for: screen)
        if enabled { corners.insert(corner) } else { corners.remove(corner) }
        LauncherCornerConfiguration.set(corners, for: screen)
        if enabled && SystemHotCornerState.current.conflicts(with: corner) {
            showSystemCornerConflict(corner: corner, screen: screen)
        }
    }

    private func startCornerMonitor() {
        let timer = Timer(timeInterval: 0.08, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.pollCorners() }
        }
        RunLoop.main.add(timer, forMode: .common)
        cornerTimer = timer
    }

    private func pollCorners() {
        let point = NSEvent.mouseLocation
        let now = ProcessInfo.processInfo.systemUptime
        guard let hit = Self.corner(at: point) else {
            _ = cornerDwellGate.update(hit: nil, now: now)
            return
        }
        let id = LauncherCornerConfiguration.screenID(hit.screen)
        guard LauncherCornerConfiguration.corners(for: hit.screen).contains(hit.corner) else {
            _ = cornerDwellGate.update(hit: nil, now: now)
            return
        }
        let cornerKey = "\(id)-\(hit.corner.rawValue)"
        guard cornerDwellGate.update(hit: cornerKey, now: now), now - lastTriggerTime >= 1 else { return }
        trigger(on: hit.screen)
    }

    private func trigger(on screen: NSScreen?) {
        let now = ProcessInfo.processInfo.systemUptime
        guard now - lastTriggerTime >= 0.8 else { return }
        lastTriggerTime = now
        LauncherWindowController.shared.toggle(on: screen)
    }

    private func startLaunchPanelKeyTap() {
        guard AXIsProcessTrusted() else { return }
        let rawTypes = [
            CGEventType.keyDown.rawValue,
            launcherSystemDefinedEventRawValue,
            CGEventType.tapDisabledByTimeout.rawValue,
            CGEventType.tapDisabledByUserInput.rawValue,
        ]
        let mask = rawTypes.reduce(CGEventMask(0)) { partial, rawValue in
            partial | (CGEventMask(1) << CGEventMask(rawValue))
        }
        let callback: CGEventTapCallBack = { _, type, event, refcon in
            guard let refcon else { return Unmanaged.passUnretained(event) }
            let controller = Unmanaged<LauncherTriggerController>.fromOpaque(refcon).takeUnretainedValue()
            if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
                Task { @MainActor in
                    if let tap = controller.eventTap { CGEvent.tapEnable(tap: tap, enable: true) }
                }
                return Unmanaged.passUnretained(event)
            }
            var handled = false
            if type == .keyDown {
                handled = event.getIntegerValueField(.keyboardEventKeycode) == 118 && event.flags.intersection([.maskCommand, .maskControl, .maskAlternate, .maskShift]).isEmpty
            } else if type.rawValue == launcherSystemDefinedEventRawValue, let nsEvent = NSEvent(cgEvent: event), nsEvent.subtype.rawValue == 8 {
                let keyType = (nsEvent.data1 & 0xFFFF0000) >> 16
                let keyState = (nsEvent.data1 & 0x0000FF00) >> 8
                handled = keyType == NX_KEYTYPE_LAUNCH_PANEL
                if handled && keyState != 0xA { return nil }
            }
            if handled {
                Task { @MainActor in controller.trigger(on: LauncherTriggerController.screenUnderPointer()) }
                return nil
            }
            return Unmanaged.passUnretained(event)
        }
        let refcon = Unmanaged.passUnretained(self).toOpaque()
        eventTap = CGEvent.tapCreate(
            tap: .cgSessionEventTap,
            place: .headInsertEventTap,
            options: .defaultTap,
            eventsOfInterest: mask,
            callback: callback,
            userInfo: refcon
        )
        guard let eventTap else { return }
        eventSource = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, eventTap, 0)
        if let eventSource { CFRunLoopAddSource(CFRunLoopGetMain(), eventSource, .commonModes) }
        CGEvent.tapEnable(tap: eventTap, enable: true)
    }

    private func warnAboutConfiguredConflicts() {
        let state = SystemHotCornerState.current
        for screen in NSScreen.screens {
            for corner in LauncherCornerConfiguration.corners(for: screen) where state.conflicts(with: corner) {
                let key = "\(LauncherCornerConfiguration.screenID(screen))-\(corner.rawValue)"
                guard warnedConflicts.insert(key).inserted else { continue }
                showSystemCornerConflict(corner: corner, screen: screen)
                return
            }
        }
    }

    private func showSystemCornerConflict(corner: LauncherCorner, screen: NSScreen) {
        let alert = NSAlert()
        alert.messageText = "触发角冲突"
        alert.informativeText = "\(screen.localizedName)的\(corner.title)已被 macOS 触发角占用，请在系统设置中更换其中一个设置。"
        alert.alertStyle = .warning
        alert.addButton(withTitle: "打开系统设置")
        alert.addButton(withTitle: "稍后处理")
        NSApp.activate(ignoringOtherApps: true)
        if alert.runModal() == .alertFirstButtonReturn {
            let modern = URL(string: "x-apple.systempreferences:com.apple.Desktop-Settings.extension")!
            NSWorkspace.shared.open(modern)
        }
    }

    private func showCornerHintIfNeeded() {
        let defaults = UserDefaults.standard
        guard !defaults.bool(forKey: "launcherCornerHintShown"), let screen = NSScreen.main else { return }
        defaults.set(true, forKey: "launcherCornerHintShown")
        let panel = NSPanel(
            contentRect: .zero,
            styleMask: [.borderless],
            backing: .buffered,
            defer: false
        )
        panel.level = .floating
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.ignoresMouseEvents = true
        let effect = NSVisualEffectView(frame: CGRect(x: 0, y: 0, width: 330, height: 54))
        effect.material = .hudWindow
        effect.state = .active
        effect.wantsLayer = true
        effect.layer?.cornerRadius = 15
        let label = NSTextField(labelWithString: "移动指针到右下角打开启动器")
        label.font = .systemFont(ofSize: 14, weight: .medium)
        label.alignment = .center
        label.frame = effect.bounds.insetBy(dx: 16, dy: 16)
        effect.addSubview(label)
        panel.contentView = effect
        let frame = screen.visibleFrame
        panel.setFrameOrigin(CGPoint(x: frame.maxX - 354, y: frame.minY + 24))
        panel.orderFront(nil)
        hintPanel = panel
        DispatchQueue.main.asyncAfter(deadline: .now() + 4) { [weak self, weak panel] in
            NSAnimationContext.runAnimationGroup { context in
                context.duration = 0.3
                panel?.animator().alphaValue = 0
            } completionHandler: {
                panel?.orderOut(nil)
                Task { @MainActor in self?.hintPanel = nil }
            }
        }
    }

    private static func corner(at point: CGPoint) -> (screen: NSScreen, corner: LauncherCorner)? {
        let tolerance: CGFloat = 3
        for screen in NSScreen.screens {
            let frame = screen.frame
            if abs(point.x - frame.minX) <= tolerance && abs(point.y - frame.maxY) <= tolerance { return (screen, .topLeft) }
            if abs(point.x - frame.maxX) <= tolerance && abs(point.y - frame.maxY) <= tolerance { return (screen, .topRight) }
            if abs(point.x - frame.minX) <= tolerance && abs(point.y - frame.minY) <= tolerance { return (screen, .bottomLeft) }
            if abs(point.x - frame.maxX) <= tolerance && abs(point.y - frame.minY) <= tolerance { return (screen, .bottomRight) }
        }
        return nil
    }

    fileprivate static func screenUnderPointer() -> NSScreen? {
        let point = NSEvent.mouseLocation
        return NSScreen.screens.first { $0.frame.contains(point) } ?? NSScreen.main
    }
}

extension SystemHotCornerState {
    static var current: SystemHotCornerState {
        let defaults = UserDefaults(suiteName: "com.apple.dock")
        return SystemHotCornerState(actions: [
            .topLeft: defaults?.integer(forKey: "wvous-tl-corner") ?? 0,
            .topRight: defaults?.integer(forKey: "wvous-tr-corner") ?? 0,
            .bottomLeft: defaults?.integer(forKey: "wvous-bl-corner") ?? 0,
            .bottomRight: defaults?.integer(forKey: "wvous-br-corner") ?? 0,
        ])
    }
}

private enum LauncherSystemGesturePreferences {
    private static let domains = ["com.apple.AppleMultitouchTrackpad", "com.apple.driver.AppleBluetoothMultitouch.trackpad"]
    private static let keys = ["TrackpadFourFingerPinchGesture", "TrackpadFiveFingerPinchGesture"]

    static func disableAndRemember() {
        let own = UserDefaults.standard
        guard !own.bool(forKey: "launcherSystemGestureOverridden") else { return }
        for domain in domains {
            guard let defaults = UserDefaults(suiteName: domain) else { continue }
            for key in keys {
                if let value = defaults.object(forKey: key) {
                    own.set(value, forKey: "launcherPreviousGesture.\(domain).\(key)")
                }
                defaults.set(0, forKey: key)
            }
            defaults.synchronize()
        }
        own.set(true, forKey: "launcherSystemGestureOverridden")
    }

    static func restore() {
        let own = UserDefaults.standard
        guard own.bool(forKey: "launcherSystemGestureOverridden") else { return }
        for domain in domains {
            guard let defaults = UserDefaults(suiteName: domain) else { continue }
            for key in keys {
                let savedKey = "launcherPreviousGesture.\(domain).\(key)"
                if let value = own.object(forKey: savedKey) { defaults.set(value, forKey: key) }
                else { defaults.removeObject(forKey: key) }
                own.removeObject(forKey: savedKey)
            }
            defaults.synchronize()
        }
        own.set(false, forKey: "launcherSystemGestureOverridden")
    }
}

private struct MTPoint { var x: Float; var y: Float }
private struct MTReadout { var position: MTPoint; var velocity: MTPoint }
private struct MTTouch {
    var frame: Int32
    var timestamp: Double
    var identifier: Int32
    var state: Int32
    var fingerID: Int32
    var handID: Int32
    var normalized: MTReadout
    var size: Float
    var zero1: Int32
    var angle: Float
    var majorAxis: Float
    var minorAxis: Float
    var mm: MTReadout
    var zero2a: Int32
    var zero2b: Int32
    var unknown: Float
}

private typealias MTContactCallback = @convention(c) (UnsafeMutableRawPointer?, UnsafeMutableRawPointer?, Int32, Double, Int32) -> Int32
private var activeMultitouchMonitor: LauncherMultitouchMonitor?

private let launcherContactCallback: MTContactCallback = { _, rawTouches, count, _, _ in
    guard let rawTouches, count > 0 else {
        activeMultitouchMonitor?.process([])
        return 0
    }
    let touches = rawTouches.assumingMemoryBound(to: MTTouch.self)
    let points = (0..<Int(count)).map { index in
        CGPoint(x: CGFloat(touches[index].normalized.position.x), y: CGFloat(touches[index].normalized.position.y))
    }
    activeMultitouchMonitor?.process(points)
    return 0
}

private final class LauncherMultitouchMonitor {
    private typealias CreateList = @convention(c) () -> Unmanaged<CFArray>
    private typealias Register = @convention(c) (UnsafeMutableRawPointer, MTContactCallback) -> Void
    private typealias Start = @convention(c) (UnsafeMutableRawPointer, Int32) -> Void

    private let action: () -> Void
    private var handle: UnsafeMutableRawPointer?
    private var devices: [UnsafeMutableRawPointer] = []
    private var baselineRadius: CGFloat?
    private var lastFire: TimeInterval = 0
    private var hasStarted = false
    private var hasShutdown = false
    private var consumptionEnabled = false
    private let lock = NSLock()

    init(action: @escaping () -> Void) {
        self.action = action
    }

    func start() {
        guard !hasStarted, !hasShutdown else { return }
        let path = "/System/Library/PrivateFrameworks/MultitouchSupport.framework/MultitouchSupport"
        guard let handle = dlopen(path, RTLD_LAZY),
              let createSymbol = dlsym(handle, "MTDeviceCreateList"),
              let registerSymbol = dlsym(handle, "MTRegisterContactFrameCallback"),
              let startSymbol = dlsym(handle, "MTDeviceStart") else { return }
        self.handle = handle
        let create = unsafeBitCast(createSymbol, to: CreateList.self)
        let register = unsafeBitCast(registerSymbol, to: Register.self)
        let startDevice = unsafeBitCast(startSymbol, to: Start.self)
        let list = create().takeRetainedValue()
        activeMultitouchMonitor = self
        for index in 0..<CFArrayGetCount(list) {
            guard let value = CFArrayGetValueAtIndex(list, index) else { continue }
            let device = UnsafeMutableRawPointer(mutating: value)
            devices.append(device)
            register(device, launcherContactCallback)
            startDevice(device, 0)
        }
        hasStarted = true
    }

    func setEnabled(_ enabled: Bool) {
        lock.lock()
        consumptionEnabled = enabled && !hasShutdown
        if !consumptionEnabled { baselineRadius = nil }
        lock.unlock()
    }

    func shutdown() {
        lock.lock()
        guard !hasShutdown else {
            lock.unlock()
            return
        }
        hasShutdown = true
        consumptionEnabled = false
        baselineRadius = nil
        lock.unlock()
    }

    fileprivate func process(_ points: [CGPoint]) {
        lock.lock()
        defer { lock.unlock() }
        guard consumptionEnabled else { return }
        guard points.count == 4 || points.count == 5 else {
            baselineRadius = nil
            return
        }
        let center = CGPoint(
            x: points.map(\.x).reduce(0, +) / CGFloat(points.count),
            y: points.map(\.y).reduce(0, +) / CGFloat(points.count)
        )
        let radius = points.map { hypot($0.x - center.x, $0.y - center.y) }.reduce(0, +) / CGFloat(points.count)
        if baselineRadius == nil { baselineRadius = radius }
        guard let baselineRadius, baselineRadius - radius > 0.11 else { return }
        let now = ProcessInfo.processInfo.systemUptime
        guard now - lastFire > 1 else { return }
        lastFire = now
        self.baselineRadius = radius
        action()
    }
}
