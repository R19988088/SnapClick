import AppKit
import os
import QuartzCore
import SwiftUI

private let launcherPerformanceLog = OSLog(
    subsystem: "com.snapclick.app",
    category: "LauncherPerformance"
)

@MainActor
final class LauncherWindowController: NSObject, NSWindowDelegate {
    static let shared = LauncherWindowController()

    private var panel: LauncherPanel?
    private var hostingView: NSHostingView<LauncherView>?
    private var backdropView: NSView?
    private var contentContainerView: NSView?
    private var rootVisualContainerView: NSView?
    private var resizeSnapshotView: NSView?
    private var activeScreen: NSScreen?
    private var clickMonitor: Any?
    private var localClickMonitor: Any?
    private var outsideClickMonitorWorkItem: DispatchWorkItem?
    private var hasScheduledInitialRefresh = false
    private var presentationID = 0
    private var isHiding = false
    private var lastExternalCloseTime: TimeInterval = 0
    private var pendingFrameSave: DispatchWorkItem?
    private let dockCloseSuppressionInterval: TimeInterval = 0.4

    var isVisible: Bool { panel?.isVisible == true }

    func prewarm() {
        guard panel == nil else { return }
        panel = makePanel()
    }

    func toggle(on screen: NSScreen? = nil) {
        if isVisible { hide() } else { show(on: screen) }
    }

    func toggleFromDock() {
        if isVisible || isHiding {
            hide()
            return
        }
        let now = ProcessInfo.processInfo.systemUptime
        if now - lastExternalCloseTime < dockCloseSuppressionInterval { return }
        show()
    }

    func show(on requestedScreen: NSScreen? = nil) {
        guard !isVisible else { return }
        let showSignpostID = OSSignpostID(log: launcherPerformanceLog)
        os_signpost(.begin, log: launcherPerformanceLog, name: "launcher.show", signpostID: showSignpostID)
        NotificationCenter.default.post(name: .launcherWillPresent, object: nil)
        LauncherStore.shared.start()
        let screen = requestedScreen ?? NSScreen.screens.first(where: { $0.frame.contains(NSEvent.mouseLocation) }) ?? NSScreen.main
        guard let screen else { return }
        activeScreen = screen
        let panel = panel ?? makePanel()
        self.panel = panel
        panel.setFrame(
            LauncherWindowGeometry.presentationFrame(in: screen.visibleFrame, savedFrame: savedFrame(for: screen)),
            display: false
        )
        constrain(panel: panel, to: screen.visibleFrame, display: false)
        updateBackdropAppearance()
        presentationID += 1
        let id = presentationID
        preparePresentation(on: panel, opacity: 0, scale: 0.88)
        if !NSApp.isActive {
            NSApp.activate(ignoringOtherApps: true)
        }
        panel.level = .popUpMenu
        panel.orderFrontRegardless()
        panel.makeKey()
        os_signpost(.end, log: launcherPerformanceLog, name: "launcher.show", signpostID: showSignpostID)
        CATransaction.flush()
        DispatchQueue.main.async { [weak self, weak panel] in
            guard let self, let panel, self.panel === panel, self.presentationID == id, panel.isVisible else { return }
            self.animatePresentation(on: panel, opacity: 1, scale: 1, duration: 0.22, timing: .easeOut)
            panel.invalidateShadow()
        }
        scheduleOutsideClickMonitor(for: id)
    }

    func hide() {
        guard !isHiding, let panel, panel.isVisible else { return }
        isHiding = true
        endResizePreview()
        saveFrame(panel.frame)
        presentationID += 1
        let id = presentationID
        animatePresentation(on: panel, opacity: 0, scale: 0.94, duration: 0.16, timing: .easeIn) { [weak self, weak panel] in
            Task { @MainActor in
                guard let self, let panel, self.panel === panel, self.presentationID == id else { return }
                panel.orderOut(nil)
                self.preparePresentation(on: panel, opacity: 1, scale: 1)
                self.activeScreen = nil
                self.isHiding = false
            }
        }
        removeOutsideClickMonitor()
        scheduleRefreshAfterDismissal()
    }

    private func hideFromExternalClick() {
        lastExternalCloseTime = ProcessInfo.processInfo.systemUptime
        hide()
    }

    private func makePanel() -> LauncherPanel {
        let panel = LauncherPanel(
            contentRect: CGRect(x: 0, y: 0, width: 1100, height: 720),
            styleMask: [.titled, .resizable, .fullSizeContentView],
            backing: .buffered,
            defer: false
        )
        panel.titlebarAppearsTransparent = true
        panel.titleVisibility = .hidden
        panel.titlebarSeparatorStyle = .none
        panel.standardWindowButton(.closeButton)?.isHidden = true
        panel.standardWindowButton(.miniaturizeButton)?.isHidden = true
        panel.standardWindowButton(.zoomButton)?.isHidden = true
        panel.level = .popUpMenu
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.isMovable = true
        panel.minSize = LauncherWindowGeometry.minimumSize
        panel.isReleasedWhenClosed = false
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient]
        panel.delegate = self
        panel.onEscape = { [weak self] in self?.hide() }

        let root = LauncherView(
            store: .shared,
            onOpen: { [weak self] app in
                LauncherStore.shared.open(app)
                self?.hide()
            },
            onDismiss: { [weak self] in self?.hide() }
        )
        let hosting = NSHostingView(rootView: root)
        hosting.wantsLayer = true

        let bounds = panel.contentView?.bounds ?? panel.contentRect(forFrameRect: panel.frame)
        let contentContainer = NSView(frame: bounds)
        contentContainer.autoresizingMask = [.width, .height]
        contentContainer.wantsLayer = true
        hosting.frame = contentContainer.bounds
        hosting.autoresizingMask = [.width, .height]
        contentContainer.addSubview(hosting)
        let backdrop: NSView
        let panelRoot: NSView
        if #available(macOS 26.0, *) {
            let glass = NSGlassEffectView(frame: bounds)
            glass.cornerRadius = AppSettings.shared.launcherGlassRadius
            glass.style = .regular
            glass.contentView = contentContainer
            glass.autoresizingMask = [.width, .height]
            backdrop = glass
            panelRoot = glass
        } else {
            let effect = NSVisualEffectView(frame: bounds)
            effect.material = .hudWindow
            effect.blendingMode = .behindWindow
            effect.state = .active
            effect.wantsLayer = true
            effect.layer?.cornerRadius = AppSettings.shared.launcherGlassRadius
            effect.layer?.cornerCurve = .continuous
            effect.layer?.masksToBounds = true
            contentContainer.frame = effect.bounds
            effect.addSubview(contentContainer)
            backdrop = effect
            panelRoot = effect
        }
        panelRoot.autoresizingMask = [.width, .height]
        configurePanelShape(panelRoot)
        let rootVisualContainer = NSView(frame: bounds)
        rootVisualContainer.autoresizingMask = [.width, .height]
        rootVisualContainer.addSubview(backdrop)
        panel.contentView = rootVisualContainer
        hostingView = hosting
        backdropView = backdrop
        contentContainerView = contentContainer
        rootVisualContainerView = rootVisualContainer
        return panel
    }

    func windowDidMove(_ notification: Notification) {
        guard let panel,
              let window = notification.object as? NSWindow,
              window === panel else { return }
        guard !window.inLiveResize else { return }
        activeScreen = window.screen ?? activeScreen
        guard let screen = activeScreen else { return }
        if AppSettings.shared.launcherLockHorizontalCenter {
            var frame = window.frame
            let lockedX = screen.visibleFrame.midX - frame.width / 2
            if abs(frame.minX - lockedX) > 0.5 {
                frame.origin.x = lockedX
                window.setFrameOrigin(frame.origin)
                return
            }
        }
        scheduleFrameSave(window.frame)
    }

    func windowWillResize(_ sender: NSWindow, to frameSize: NSSize) -> NSSize {
        guard let visibleFrame = (activeScreen ?? sender.screen)?.visibleFrame else { return frameSize }
        return NSSize(
            width: min(max(frameSize.width, LauncherWindowGeometry.minimumSize.width), visibleFrame.width - 24),
            height: min(max(frameSize.height, LauncherWindowGeometry.minimumSize.height), visibleFrame.height - 24)
        )
    }

    func windowWillStartLiveResize(_ notification: Notification) {
        guard let panel,
              let window = notification.object as? NSWindow,
              window === panel else { return }
        beginResizePreview()
    }

    func windowDidEndLiveResize(_ notification: Notification) {
        guard let panel,
              let window = notification.object as? NSWindow,
              window === panel else { return }
        endResizePreview()
        activeScreen = panel.screen ?? activeScreen
        saveFrame(panel.frame)
        panel.invalidateShadow()
    }

    func windowDidResignKey(_ notification: Notification) {
        guard notification.object as? NSWindow === panel else { return }
        endResizePreview()
    }

    func windowWillClose(_ notification: Notification) {
        guard notification.object as? NSWindow === panel else { return }
        endResizePreview()
    }

    private func beginResizePreview() {
        guard resizeSnapshotView == nil,
              let panel,
              let backdropView,
              let rootVisualContainer = rootVisualContainerView,
              let image = CGWindowListCreateImage(
                  .null,
                  .optionIncludingWindow,
                  CGWindowID(panel.windowNumber),
                  [.boundsIgnoreFraming, .bestResolution]
              ) else { return }
        let snapshot = LauncherResizeSnapshotView(frame: rootVisualContainer.bounds)
        snapshot.autoresizingMask = [.width, .height]
        snapshot.wantsLayer = true
        snapshot.layer?.contents = image
        snapshot.layer?.contentsGravity = .resize
        snapshot.layer?.contentsScale = max(1, CGFloat(image.width) / max(rootVisualContainer.bounds.width, 1))
        snapshot.layer?.cornerRadius = AppSettings.shared.launcherGlassRadius
        snapshot.layer?.cornerCurve = .continuous
        snapshot.layer?.masksToBounds = true
        rootVisualContainer.addSubview(snapshot, positioned: .above, relativeTo: backdropView)
        backdropView.isHidden = true
        resizeSnapshotView = snapshot
    }

    private func endResizePreview() {
        guard let resizeSnapshotView,
              let panel,
              let contentContainerView,
              let hostingView,
              let backdropView else { return }
        hostingView.frame = contentContainerView.bounds
        hostingView.autoresizingMask = [.width, .height]
        hostingView.needsLayout = true
        hostingView.layoutSubtreeIfNeeded()
        updateBackdropAppearance()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        backdropView.isHidden = false
        CATransaction.commit()
        hostingView.displayIfNeeded()
        backdropView.displayIfNeeded()
        resizeSnapshotView.removeFromSuperview()
        self.resizeSnapshotView = nil
        panel.invalidateShadow()
    }

    private func configurePanelShape(_ view: NSView) {
        view.wantsLayer = true
        guard let layer = view.layer else { return }
        layer.cornerRadius = AppSettings.shared.launcherGlassRadius
        layer.cornerCurve = .continuous
        layer.masksToBounds = true
    }

    private func updateBackdropAppearance() {
        let radius = AppSettings.shared.launcherGlassRadius
        if #available(macOS 26.0, *), let glass = backdropView as? NSGlassEffectView {
            glass.cornerRadius = radius
        }
        backdropView?.layer?.cornerRadius = radius
        panel?.invalidateShadow()
    }

    private func preparePresentation(on panel: NSPanel, opacity: Float, scale: CGFloat) {
        guard let layer = contentContainerView?.layer else { return }
        layer.removeAnimation(forKey: "launcherPresentation")
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        layer.opacity = 1
        layer.transform = CATransform3DMakeScale(scale, scale, 1)
        CATransaction.commit()
        panel.alphaValue = CGFloat(opacity)
    }

    private func animatePresentation(
        on panel: NSPanel,
        opacity: Float,
        scale: CGFloat,
        duration: TimeInterval,
        timing: CAMediaTimingFunctionName,
        completion: (() -> Void)? = nil
    ) {
        guard let layer = contentContainerView?.layer else { return }
        let current = layer.presentation()
        let transformAnimation = CABasicAnimation(keyPath: "transform")
        transformAnimation.fromValue = NSValue(caTransform3D: current?.transform ?? layer.transform)
        transformAnimation.toValue = NSValue(caTransform3D: CATransform3DMakeScale(scale, scale, 1))
        transformAnimation.duration = duration
        transformAnimation.timingFunction = CAMediaTimingFunction(name: timing)

        CATransaction.begin()
        CATransaction.setDisableActions(true)
        layer.transform = CATransform3DMakeScale(scale, scale, 1)
        layer.add(transformAnimation, forKey: "launcherPresentation")
        CATransaction.commit()

        NSAnimationContext.runAnimationGroup { context in
            context.duration = duration
            context.timingFunction = CAMediaTimingFunction(name: timing)
            panel.animator().alphaValue = CGFloat(opacity)
        } completionHandler: {
            completion?()
        }
    }

    private func scheduleRefreshAfterDismissal() {
        guard !hasScheduledInitialRefresh else { return }
        hasScheduledInitialRefresh = true
        DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + 0.6) {
            Task { @MainActor in LauncherStore.shared.scan() }
        }
    }

    private func constrain(panel: NSWindow, to bounds: CGRect, display: Bool = true) {
        var frame = panel.frame
        frame.size.width = min(frame.width, bounds.width - 24)
        frame.size.height = min(frame.height, bounds.height - 24)
        frame.origin.x = min(max(frame.minX, bounds.minX + 12), bounds.maxX - frame.width - 12)
        frame.origin.y = min(max(frame.minY, bounds.minY + 12), bounds.maxY - frame.height - 12)
        if AppSettings.shared.launcherLockHorizontalCenter {
            frame.origin.x = bounds.midX - frame.width / 2
        }
        panel.setFrame(frame, display: display)
    }

    private func screenID(_ screen: NSScreen) -> String {
        String((screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value ?? 0)
    }

    private func savedFrame(for screen: NSScreen) -> CGRect? {
        guard let text = UserDefaults.standard.string(forKey: "launcherWindowFrame.v3.\(screenID(screen))") else { return nil }
        let frame = NSRectFromString(text)
        return frame.width >= LauncherWindowGeometry.minimumSize.width && frame.height >= LauncherWindowGeometry.minimumSize.height ? frame : nil
    }

    private func saveFrame(_ frame: CGRect) {
        pendingFrameSave?.cancel()
        pendingFrameSave = nil
        guard let screen = activeScreen else { return }
        UserDefaults.standard.set(NSStringFromRect(frame), forKey: "launcherWindowFrame.v3.\(screenID(screen))")
    }

    /// 拖动窗口时 `windowDidMove` 每帧都会触发，直接写 UserDefaults 会在主线程
    /// 上产生大量同步磁盘写入，造成拖动掉帧。这里做 350ms 防抖，只在停手后落盘。
    private func scheduleFrameSave(_ frame: CGRect) {
        guard activeScreen != nil else { return }
        pendingFrameSave?.cancel()
        let item = DispatchWorkItem { [weak self] in
            self?.pendingFrameSave = nil
            self?.saveFrame(frame)
        }
        pendingFrameSave = item
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.35, execute: item)
    }

    private func installOutsideClickMonitor() {
        removeOutsideClickMonitor()
        clickMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self] _ in
            Task { @MainActor in
                guard let self, let panel = self.panel, panel.isVisible else { return }
                if !panel.frame.contains(NSEvent.mouseLocation) { self.hideFromExternalClick() }
            }
        }
        localClickMonitor = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self] event in
            guard let self, let panel = self.panel, panel.isVisible else { return event }
            if event.window !== panel { self.hideFromExternalClick() }
            return event
        }
    }

    private func scheduleOutsideClickMonitor(for id: Int) {
        removeOutsideClickMonitor()
        guard let panel else { return }
        let workItem = DispatchWorkItem { [weak self, weak panel] in
            guard let self, let panel,
                  self.panel === panel,
                  self.presentationID == id,
                  panel.isVisible else { return }
            if CGEventSource.buttonState(.combinedSessionState, button: .left)
                || CGEventSource.buttonState(.combinedSessionState, button: .right) {
                self.scheduleOutsideClickMonitor(for: id)
                return
            }
            self.outsideClickMonitorWorkItem = nil
            self.installOutsideClickMonitor()
        }
        outsideClickMonitorWorkItem = workItem
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.01, execute: workItem)
    }

    private func removeOutsideClickMonitor() {
        outsideClickMonitorWorkItem?.cancel()
        outsideClickMonitorWorkItem = nil
        if let clickMonitor { NSEvent.removeMonitor(clickMonitor) }
        if let localClickMonitor { NSEvent.removeMonitor(localClickMonitor) }
        clickMonitor = nil
        localClickMonitor = nil
    }
}

private final class LauncherResizeSnapshotView: NSView {
    override func hitTest(_ point: NSPoint) -> NSView? { nil }
}

private final class LauncherPanel: NSPanel {
    var onEscape: (() -> Void)?
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }

    override func keyDown(with event: NSEvent) {
        if event.keyCode == 53 { onEscape?() }
        else { super.keyDown(with: event) }
    }

    override func scrollWheel(with event: NSEvent) {
        if abs(event.scrollingDeltaY) > abs(event.scrollingDeltaX) {
            NotificationCenter.default.post(
                name: Notification.Name("LauncherMouseWheelPage"),
                object: event.scrollingDeltaY
            )
            return
        }
        super.scrollWheel(with: event)
    }
}
