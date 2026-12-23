import AppKit
import Foundation

private func expect(_ condition: @autoclosure () -> Bool, _ message: String) {
    guard condition() else {
        fputs("FAIL: \(message)\n", stderr)
        exit(1)
    }
}

let source = NSImage(size: NSSize(width: 1024, height: 1024), flipped: false) { rect in
    NSColor.clear.setFill()
    rect.fill()
    NSColor.systemBlue.withAlphaComponent(0.75).setFill()
    NSBezierPath(ovalIn: rect.insetBy(dx: 64, dy: 64)).fill()
    return true
}

guard let rendered = LauncherIconRasterizer.render(source, pixelSize: 256) else {
    fputs("FAIL: launcher icon rasterizer returned nil\n", stderr)
    exit(1)
}

expect(rendered.representations.count == 1, "launcher icon must retain one decoded representation")
let representation = rendered.representations.first as? NSBitmapImageRep
expect(representation?.pixelsWide == 256, "launcher icon width must match display pixels")
expect(representation?.pixelsHigh == 256, "launcher icon height must match display pixels")
expect(representation?.hasAlpha == true, "launcher icon alpha must be preserved")
expect(LauncherIconRasterizer.cost(pixelSize: 256) == 262_144, "cache cost must use actual RGBA bytes")
expect(LauncherIconRasterizer.cost(pixelSize: 0) == 0, "invalid pixel sizes must not produce cache cost")

print("launcher icon rasterizer tests passed")
