import AppKit

enum LauncherIconRasterizer {
    static func cost(pixelSize: Int) -> Int {
        guard pixelSize > 0 else { return 0 }
        return pixelSize * pixelSize * 4
    }

    static func render(_ source: NSImage, pixelSize: Int) -> NSImage? {
        guard pixelSize > 0,
              let bitmap = NSBitmapImageRep(
                  bitmapDataPlanes: nil,
                  pixelsWide: pixelSize,
                  pixelsHigh: pixelSize,
                  bitsPerSample: 8,
                  samplesPerPixel: 4,
                  hasAlpha: true,
                  isPlanar: false,
                  colorSpaceName: .deviceRGB,
                  bytesPerRow: 0,
                  bitsPerPixel: 0
              ) else { return nil }

        let size = NSSize(width: pixelSize, height: pixelSize)
        bitmap.size = size
        NSGraphicsContext.saveGraphicsState()
        defer { NSGraphicsContext.restoreGraphicsState() }
        guard let context = NSGraphicsContext(bitmapImageRep: bitmap) else { return nil }
        context.imageInterpolation = NSImageInterpolation.high
        NSGraphicsContext.current = context
        source.draw(
            in: NSRect(origin: .zero, size: size),
            from: .zero,
            operation: .copy,
            fraction: 1,
            respectFlipped: true,
            hints: [.interpolation: NSImageInterpolation.high]
        )
        context.flushGraphics()

        let image = NSImage(size: size)
        image.addRepresentation(bitmap)
        return image
    }
}
