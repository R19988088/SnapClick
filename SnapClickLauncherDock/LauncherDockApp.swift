import AppKit

private let launcherOpenNotification = Notification.Name("com.snapclick.launcher.open")

@main
final class LauncherDockApp: NSObject, NSApplicationDelegate {
    private var lastRequestTime: TimeInterval = 0

    static func main() {
        let app = NSApplication.shared
        let delegate = LauncherDockApp()
        app.delegate = delegate
        app.setActivationPolicy(.regular)
        app.run()
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.applicationIconImage = launcherIcon()
        DispatchQueue.main.async { NSApp.hide(nil) }
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        requestLauncher()
        return true
    }

    private func requestLauncher() {
        let now = ProcessInfo.processInfo.systemUptime
        guard now - lastRequestTime > 0.35 else { return }
        lastRequestTime = now
        NSApp.hide(nil)

        if NSRunningApplication.runningApplications(withBundleIdentifier: "com.snapclick.app").isEmpty {
            let mainAppURL = (0..<4).reduce(Bundle.main.bundleURL) { url, _ in
                url.deletingLastPathComponent()
            }
            NSWorkspace.shared.openApplication(at: mainAppURL, configuration: .init()) { _, _ in
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) {
                    DistributedNotificationCenter.default().post(name: launcherOpenNotification, object: nil)
                }
            }
        } else {
            DistributedNotificationCenter.default().post(name: launcherOpenNotification, object: nil)
        }
    }

    private func launcherIcon() -> NSImage {
        let size = NSSize(width: 512, height: 512)
        return NSImage(size: size, flipped: false) { rect in
            NSColor(calibratedRed: 0.12, green: 0.48, blue: 0.96, alpha: 1).setFill()
            NSBezierPath(roundedRect: rect.insetBy(dx: 28, dy: 28), xRadius: 104, yRadius: 104).fill()
            let configuration = NSImage.SymbolConfiguration(pointSize: 262, weight: .medium)
            guard let symbol = NSImage(systemSymbolName: "square.grid.3x3.fill", accessibilityDescription: "SnapClick Launcher")?
                .withSymbolConfiguration(configuration) else { return true }
            NSColor.white.set()
            let symbolRect = NSRect(
                x: rect.midX - symbol.size.width / 2,
                y: rect.midY - symbol.size.height / 2,
                width: symbol.size.width,
                height: symbol.size.height
            )
            symbol.draw(in: symbolRect)
            return true
        }
    }
}
