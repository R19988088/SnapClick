import AppKit
import ApplicationServices
import Combine
import CoreVideo

final class SmoothScrollController: ObservableObject {
    static let shared = SmoothScrollController()
    static let settingsWindowID = NSUserInterfaceItemIdentifier("SnapClickSettings")
    private static let eventMarker: Int64 = 0x534E4150534352
    private static let modifierMask: CGEventFlags = [.maskAlphaShift, .maskShift, .maskControl,
                                                    .maskAlternate, .maskCommand, .maskSecondaryFn]

    enum Status { case disabled, permissionRequired, running, failed }
    @Published private(set) var status: Status = .disabled

    private var eventTap: CFMachPort?
    private var runLoopSource: CFRunLoopSource?
    private var displayLink: CVDisplayLink?
    private let frameSignal = DispatchSource.makeUserDataAddSource(
        queue: DispatchQueue(label: "com.snapclick.smooth-scroll", qos: .userInteractive)
    )
    private let motionLock = NSRecursiveLock()
    private var retryTimer: Timer?
    private var observers: [NSObjectProtocol] = []
    private var motion = SmoothScrollMotion()
    private var wheelRate = SmoothScrollRate()
    private var targetWindow = 0
    private var targetProcess: Int32 = 0
    private var targetFlags: CGEventFlags = []
    private var lastInputTime = 0.0
    private var lastOutputTime = 0.0
    private var horizontalPixels = SmoothScrollPixels()
    private var verticalPixels = SmoothScrollPixels()

    private init() {
        frameSignal.setEventHandler { [weak self] in self?.renderFrame() }
        frameSignal.resume()
    }

    func start() {
        guard observers.isEmpty else { return }
        observers.append(NotificationCenter.default.addObserver(
            forName: .smoothScrollSettingsDidChange, object: nil, queue: .main
        ) { [weak self] _ in self?.cancelMotion(); self?.refresh() })
        observers.append(NotificationCenter.default.addObserver(
            forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main
        ) { [weak self] _ in self?.tearDown(); self?.refresh() })
        observers.append(NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didWakeNotification, object: nil, queue: .main
        ) { [weak self] _ in self?.tearDown(); self?.refresh() })
        for name in [NSWorkspace.didActivateApplicationNotification,
                     NSWorkspace.willSleepNotification, NSWorkspace.sessionDidResignActiveNotification] {
            observers.append(NSWorkspace.shared.notificationCenter.addObserver(
                forName: name, object: nil, queue: .main
            ) { [weak self] _ in self?.cancelMotion() })
        }
        refresh()
    }

    func stop() {
        for observer in observers {
            NotificationCenter.default.removeObserver(observer)
            NSWorkspace.shared.notificationCenter.removeObserver(observer)
        }
        observers.removeAll()
        retryTimer?.invalidate()
        retryTimer = nil
        tearDown()
        status = .disabled
    }

    func refresh() {
        motionLock.lock()
        defer { motionLock.unlock() }
        let granted = PermissionManager.shared.checkAccessibilityPermission()
        if PermissionManager.shared.hasAccessibilityPermission != granted {
            PermissionManager.shared.hasAccessibilityPermission = granted
        }
        guard AppSettings.shared.smoothScrollEnabled else {
            retryTimer?.invalidate()
            retryTimer = nil
            tearDown()
            status = .disabled
            return
        }
        if retryTimer == nil {
            let timer = Timer(timeInterval: 2, repeats: true) { [weak self] _ in self?.refresh() }
            timer.tolerance = 0.3
            RunLoop.main.add(timer, forMode: .common)
            retryTimer = timer
        }
        guard granted else {
            tearDown()
            status = .permissionRequired
            return
        }
        if let eventTap, CFMachPortIsValid(eventTap), CGEvent.tapIsEnabled(tap: eventTap) {
            status = .running
            return
        }
        tearDown()
        guard CVDisplayLinkCreateWithActiveCGDisplays(&displayLink) == kCVReturnSuccess,
              let displayLink else { status = .failed; return }
        let context = Unmanaged.passUnretained(self).toOpaque()
        guard CVDisplayLinkSetOutputCallback(displayLink, { _, _, _, _, _, context in
            guard let context else { return kCVReturnError }
            // Display ticks and pixel output do not wait for the settings UI's run loop.
            Unmanaged<SmoothScrollController>.fromOpaque(context).takeUnretainedValue().frameSignal.add(data: 1)
            return kCVReturnSuccess
        }, context) == kCVReturnSuccess else { tearDown(); status = .failed; return }
        let types: [CGEventType] = [.scrollWheel, .leftMouseDown, .rightMouseDown, .otherMouseDown,
                                   .flagsChanged, .keyDown, .mouseMoved, .leftMouseDragged, .rightMouseDragged]
        let mask = types.reduce(CGEventMask(0)) { $0 | (1 << $1.rawValue) }
        eventTap = CGEvent.tapCreate(
            tap: .cgSessionEventTap, place: .headInsertEventTap, options: .defaultTap,
            eventsOfInterest: mask,
            callback: { _, type, event, context in
                guard let context else { return Unmanaged.passUnretained(event) }
                return Unmanaged<SmoothScrollController>.fromOpaque(context).takeUnretainedValue()
                    .handle(type: type, event: event)
            }, userInfo: context
        )
        guard let eventTap,
              let source = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, eventTap, 0) else {
            tearDown(); status = .failed; return
        }
        runLoopSource = source
        CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
        CGEvent.tapEnable(tap: eventTap, enable: true)
        status = CGEvent.tapIsEnabled(tap: eventTap) ? .running : .failed
    }

    private func tearDown() {
        motionLock.lock()
        defer { motionLock.unlock() }
        cancelMotion()
        if let eventTap { CFMachPortInvalidate(eventTap) }
        if let runLoopSource { CFRunLoopRemoveSource(CFRunLoopGetMain(), runLoopSource, .commonModes) }
        runLoopSource = nil
        eventTap = nil
        displayLink = nil
    }

    private func cancelMotion() {
        motionLock.lock()
        defer { motionLock.unlock() }
        if let displayLink, CVDisplayLinkIsRunning(displayLink) { CVDisplayLinkStop(displayLink) }
        motion.reset()
        wheelRate = SmoothScrollRate()
        targetWindow = 0
        targetProcess = 0
        horizontalPixels = SmoothScrollPixels()
        verticalPixels = SmoothScrollPixels()
        lastInputTime = 0
        lastOutputTime = 0
    }

    private func handle(type: CGEventType, event: CGEvent) -> Unmanaged<CGEvent>? {
        motionLock.lock()
        defer { motionLock.unlock() }
        let passthrough = Unmanaged.passUnretained(event)
        if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
            cancelMotion()
            if let eventTap { CGEvent.tapEnable(tap: eventTap, enable: true) }
            status = eventTap.map { CGEvent.tapIsEnabled(tap: $0) } == true ? .running : .failed
            return passthrough
        }
        guard event.getIntegerValueField(.eventSourceUserData) != Self.eventMarker else { return passthrough }
        if type == .mouseMoved || type == .leftMouseDragged || type == .rightMouseDragged {
            if motion.isActive && targetWindow != NSWindow.windowNumber(at: NSEvent.mouseLocation, belowWindowWithWindowNumber: 0) {
                cancelMotion()
            }
            return passthrough
        }
        guard type == .scrollWheel else { cancelMotion(); return passthrough }
        guard AppSettings.shared.smoothScrollEnabled,
              event.getIntegerValueField(.scrollWheelEventIsContinuous) == 0,
              event.getIntegerValueField(.scrollWheelEventScrollPhase) == 0,
              event.getIntegerValueField(.scrollWheelEventMomentumPhase) == 0,
              event.flags.intersection([.maskCommand, .maskControl, .maskAlternate]).isEmpty else {
            cancelMotion(); return passthrough
        }
        var x = Self.wheelDelta(event, line: .scrollWheelEventDeltaAxis2, point: .scrollWheelEventPointDeltaAxis2,
                               fixed: .scrollWheelEventFixedPtDeltaAxis2, raw: .scrollWheelEventRawDeltaAxis2,
                               accelerated: .scrollWheelEventAcceleratedDeltaAxis2)
        var y = Self.wheelDelta(event, line: .scrollWheelEventDeltaAxis1, point: .scrollWheelEventPointDeltaAxis1,
                               fixed: .scrollWheelEventFixedPtDeltaAxis1, raw: .scrollWheelEventRawDeltaAxis1,
                               accelerated: .scrollWheelEventAcceleratedDeltaAxis1)
        if event.flags.contains(.maskShift), x == 0 { x = y; y = 0 }
        guard x != 0 || y != 0 else { return passthrough }
        let flags = event.flags.intersection(Self.modifierMask)
        let window = NSWindow.windowNumber(at: NSEvent.mouseLocation, belowWindowWithWindowNumber: 0)
        if window != targetWindow || flags != targetFlags { cancelMotion() }
        if targetWindow == 0 {
            guard canSmooth(window: window), let displayLink else { return passthrough }
            if let screen = NSScreen.screens.first(where: { $0.frame.contains(NSEvent.mouseLocation) }),
               let displayID = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber {
                CVDisplayLinkSetCurrentCGDisplay(displayLink, displayID.uint32Value)
            }
            guard CVDisplayLinkStart(displayLink) == kCVReturnSuccess else {
                tearDown(); status = .failed; return passthrough
            }
            targetWindow = window
            targetFlags = flags
        }
        let now = ProcessInfo.processInfo.systemUptime
        let settings = AppSettings.shared
        let primaryDelta = y != 0 ? y : x
        let rate = wheelRate.update(ticks: abs(primaryDelta), direction: primaryDelta > 0 ? 1 : -1, at: now)
        let gain = SmoothScrollRate.gain(rate: rate.rate, acceleration: settings.smoothScrollAcceleration)
        let distance = min(100, max(1, settings.smoothScrollDistance)) * gain * (settings.smoothScrollReversed ? -1 : 1)
        motion.add(x: x * distance, y: y * distance,
                   response: min(0.5, max(0.06, settings.smoothScrollDuration / 1000)),
                   directionChanged: rate.directionChanged)
        lastInputTime = now
        return nil
    }

    private func canSmooth(window: Int) -> Bool {
        guard window > 0,
              let info = (CGWindowListCopyWindowInfo(.optionIncludingWindow, CGWindowID(window)) as? [[String: Any]])?.first,
              let pid = info[kCGWindowOwnerPID as String] as? Int32,
              (info[kCGWindowLayer as String] as? Int) == 0 else { return false }
        if pid == ProcessInfo.processInfo.processIdentifier {
            guard NSApp.window(withWindowNumber: window)?.identifier == Self.settingsWindowID else { return false }
        }
        guard NSRunningApplication(processIdentifier: pid)?.bundleIdentifier != "com.apple.dock" else { return false }
        targetProcess = pid
        return true
    }

    private func renderFrame() {
        motionLock.lock()
        defer { motionLock.unlock() }
        guard motion.isActive, let displayLink else { return }
        guard targetFlags == CGEventSource.flagsState(.combinedSessionState).intersection(Self.modifierMask) else {
            cancelMotion(); return
        }
        let period = CVDisplayLinkGetNominalOutputVideoRefreshPeriod(displayLink)
        let actualPeriod = CVDisplayLinkGetActualOutputVideoRefreshPeriod(displayLink)
        let interval = actualPeriod > 0 ? actualPeriod : (period.timeScale > 0 ? Double(period.timeValue) / Double(period.timeScale) : 1 / 60.0)
        let now = ProcessInfo.processInfo.systemUptime
        let delta = motion.advance(frameInterval: interval)
        let horizontal = horizontalPixels.consume(delta.x, finishing: !motion.isActive)
        let vertical = verticalPixels.consume(delta.y, finishing: !motion.isActive)
        let x = horizontal.pixels
        let y = vertical.pixels
        if x != 0 || y != 0 {
            if lastOutputTime >= lastInputTime && now - lastOutputTime > max(3 * interval, 1 / 30.0) {
                cancelMotion(); return
            }
            guard let output = CGEvent(scrollWheelEvent2Source: nil, units: .pixel,
                                       wheelCount: 2, wheel1: y, wheel2: x, wheel3: 0) else {
                tearDown()
                DispatchQueue.main.async { [weak self] in
                    if self?.status == .running { self?.status = .failed }
                }
                return
            }
            let pid = output.getIntegerValueField(.eventTargetUnixProcessID)
            guard pid == 0 || pid == Int64(targetProcess) else { cancelMotion(); return }
            output.setIntegerValueField(.scrollWheelEventDeltaAxis1, value: vertical.lines)
            output.setIntegerValueField(.scrollWheelEventDeltaAxis2, value: horizontal.lines)
            output.setIntegerValueField(.scrollWheelEventPointDeltaAxis1, value: Int64(y))
            output.setIntegerValueField(.scrollWheelEventPointDeltaAxis2, value: Int64(x))
            output.setDoubleValueField(.scrollWheelEventFixedPtDeltaAxis1, value: Double(y) / 10)
            output.setDoubleValueField(.scrollWheelEventFixedPtDeltaAxis2, value: Double(x) / 10)
            for field: CGEventField in [.scrollWheelEventRawDeltaAxis1, .scrollWheelEventRawDeltaAxis2,
                                        .scrollWheelEventAcceleratedDeltaAxis1, .scrollWheelEventAcceleratedDeltaAxis2] {
                output.setDoubleValueField(field, value: 0)
            }
            output.setIntegerValueField(.eventSourceUserData, value: Self.eventMarker)
            output.setIntegerValueField(.scrollWheelEventIsContinuous, value: 1)
            output.flags = targetFlags
            output.setIntegerValueField(.scrollWheelEventScrollPhase, value: 0)
            output.setIntegerValueField(.scrollWheelEventMomentumPhase, value: 0)
            output.post(tap: .cgSessionEventTap)
            lastOutputTime = now
        }
        if !motion.isActive { cancelMotion() }
    }

    private static func wheelDelta(_ event: CGEvent, line: CGEventField, point: CGEventField,
                                   fixed: CGEventField, raw: CGEventField, accelerated: CGEventField) -> Double {
        let lines = event.getDoubleValueField(line)
        if lines != 0 { return lines }
        let pixels = event.getIntegerValueField(point)
        if pixels != 0 { return Double(pixels) / 36 }
        let fixedLines = event.getDoubleValueField(fixed)
        if fixedLines != 0 { return fixedLines }
        let rawLines = event.getDoubleValueField(raw)
        return rawLines != 0 ? rawLines : event.getDoubleValueField(accelerated)
    }
}
