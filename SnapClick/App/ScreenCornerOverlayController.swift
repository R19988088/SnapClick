import AppKit

final class ScreenCornerOverlayController {
    private var windows: [NSWindow] = []

    func setEnabled(_ enabled: Bool) {
        enabled ? refresh() : hide()
    }

    func refresh() {
        guard AppSettings.shared.screenCornerEnabled else {
            hide()
            return
        }

        hide()
        let radius = CGFloat(AppSettings.shared.screenCornerRadius)
        guard radius > 0 else { return }

        windows = NSScreen.screens.flatMap { screen in
            zip(OverlayCorner.allCases, Self.cornerRects(screenFrame: screen.frame, radius: radius)).map { corner, rect in
                let window = NSWindow(
                    contentRect: rect,
                    styleMask: [.borderless],
                    backing: .buffered,
                    defer: false
                )
                window.backgroundColor = .clear
                window.isOpaque = false
                window.hasShadow = false
                window.ignoresMouseEvents = true
                window.level = .screenSaver
                window.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
                window.sharingType = .none
                window.contentView = ScreenCornerOverlayView(
                    frame: NSRect(origin: .zero, size: rect.size),
                    radius: radius,
                    corner: corner
                )
                window.orderFrontRegardless()
                return window
            }
        }
    }

    func hide() {
        windows.forEach { $0.orderOut(nil) }
        windows.removeAll()
    }

    static func cornerRects(screenFrame: CGRect, radius: CGFloat) -> [CGRect] {
        guard radius > 0 else { return [] }
        return [
            CGRect(x: screenFrame.minX, y: screenFrame.minY, width: radius, height: radius),
            CGRect(x: screenFrame.maxX - radius, y: screenFrame.minY, width: radius, height: radius),
            CGRect(x: screenFrame.minX, y: screenFrame.maxY - radius, width: radius, height: radius),
            CGRect(x: screenFrame.maxX - radius, y: screenFrame.maxY - radius, width: radius, height: radius)
        ]
    }
}

private enum OverlayCorner: CaseIterable {
    case bottomLeft
    case bottomRight
    case topLeft
    case topRight
}

private final class ScreenCornerOverlayView: NSView {
    private let radius: CGFloat
    private let corner: OverlayCorner

    init(frame: NSRect, radius: CGFloat, corner: OverlayCorner) {
        self.radius = radius
        self.corner = corner
        super.init(frame: frame)
        wantsLayer = true
        layer = makeLayer()
    }

    required init?(coder: NSCoder) {
        nil
    }

    override var frame: NSRect {
        didSet {
            layer = makeLayer()
        }
    }

    private func makeLayer() -> CALayer {
        let shape = CAShapeLayer()
        shape.frame = bounds
        let path = CGMutablePath()
        path.addRect(bounds)
        let circleOrigin = switch corner {
        case .bottomLeft: CGPoint(x: 0, y: 0)
        case .bottomRight: CGPoint(x: -radius, y: 0)
        case .topLeft: CGPoint(x: 0, y: -radius)
        case .topRight: CGPoint(x: -radius, y: -radius)
        }
        path.addEllipse(in: CGRect(origin: circleOrigin, size: CGSize(width: radius * 2, height: radius * 2)))
        shape.path = path
        shape.fillRule = .evenOdd
        shape.fillColor = NSColor.black.cgColor
        return shape
    }
}
