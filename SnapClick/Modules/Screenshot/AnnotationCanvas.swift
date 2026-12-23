// AnnotationCanvas.swift
// SnapClick - 标注画布
// NSView 实现，支持多种标注工具的绘制、撤销/重做和图像导出

import AppKit
import CoreGraphics
import CoreImage

private enum HighlightRendering {
    static let highlightWhiteIntensity: CGFloat = 0.9
    static let highlightBlurRadius: CGFloat = 2.0
    static let highlightEdgeFeather: CGFloat = 3.0
}

extension NSImage {
    func reducedContrastImage() -> NSImage? {
        guard let cgImage = cgImage(forProposedRect: nil, context: nil, hints: nil) else { return nil }

        let input = CIImage(cgImage: cgImage)
        let blurred = input.clampedToExtent()
            .applyingFilter("CIGaussianBlur", parameters: [
                kCIInputRadiusKey: HighlightRendering.highlightBlurRadius
            ])
            .cropped(to: input.extent)
        let white = CIImage(
            color: CIColor(red: 1, green: 1, blue: 1, alpha: HighlightRendering.highlightWhiteIntensity)
        ).cropped(to: input.extent)
        let output = white.composited(over: blurred)

        guard let outputCGImage = sharedScreenshotCIContext.createCGImage(output, from: input.extent) else {
            return nil
        }

        return NSImage(cgImage: outputCGImage, size: size)
    }
}

// MARK: - 标注画布委托
protocol AnnotationCanvasDelegate: AnyObject {
    /// 标注内容发生变化时调用（用于刷新工具栏按钮状态）
    func canvasDidChange(_ canvas: AnnotationCanvas)
}

// MARK: - 标注画布
class AnnotationCanvas: NSView {

    private enum ViewTransformGestureMode {
        case rotation
        case scale
    }

    // MARK: - 委托
    weak var delegate: AnnotationCanvasDelegate?

    // MARK: - 当前工具设置
    var currentTool:      AnnotationToolType = .drag
    var currentColor:     NSColor            = .systemRed
    var currentLineWidth: CGFloat            = 2.0
    var currentFontSize:  CGFloat            = 16.0
    var mosaicBlockSize:  Int                = 12
    private var toolSizes: [AnnotationToolType: CGFloat] = AnnotationCanvas.loadToolSizes()

    // MARK: - 底图（截图）
    var baseImage: NSImage? {
        didSet {
            reducedContrastImageCache = nil
            didBuildReducedContrastImage = false
            needsDisplay = true
        }
    }
    private var reducedContrastImageCache: NSImage?
    private var didBuildReducedContrastImage = false

    // MARK: - 序号计数
    private var numberCounter: Int = 1

    // MARK: - 标注数据
    private var items:          [AnnotationItem] = []  // 已完成的标注
    private var redoStack:      [AnnotationItem] = []  // 重做栈
    private var currentDrawing: AnnotationItem?         // 正在绘制的标注
    private var textEditing:    Bool = false            // 是否正在编辑文字
    private var inputStabilizer = AnnotationInputStabilizer()
    private var liveStrokeRenderer: AnnotationLiveStrokeRenderer?
    private var isTabletPenStroke = false
    private var previousMouseCoalescingEnabled: Bool?
    private(set) var viewScale: CGFloat = 1.0
    private(set) var viewRotation: CGFloat = 0.0
    private var viewTransformDragPoint: CGPoint?
    private var viewTransformGestureMode: ViewTransformGestureMode?
    private var scrollTransformGestureMode: ViewTransformGestureMode?

    // MARK: - 文字输入框
    private var textField: NSTextField?

    // MARK: - 初始化
    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        setup()
    }

    required init?(coder: NSCoder) {
        super.init(coder: coder)
        setup()
    }

    deinit {
        NotificationCenter.default.removeObserver(self)
        restoreMouseCoalescing()
    }

    private func setup() {
        wantsLayer   = true
        layer?.backgroundColor = NSColor.white.cgColor
        liveStrokeRenderer = AnnotationLiveStrokeRenderer()
        if let liveStrokeRenderer {
            layer?.addSublayer(liveStrokeRenderer.layer)
        }

        // 添加文字输入跟踪区域
        let tracking = NSTrackingArea(
            rect: bounds,
            options: [.activeInActiveApp, .mouseMoved, .inVisibleRect],
            owner: self,
            userInfo: nil
        )
        addTrackingArea(tracking)
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(cancelActivePenInput(_:)),
            name: NSApplication.didResignActiveNotification,
            object: NSApplication.shared
        )
    }

    override func layout() {
        super.layout()
        liveStrokeRenderer?.configure(frame: bounds, scale: backingScaleFactor)
    }

    func selectTool(_ tool: AnnotationToolType) {
        if currentTool == .pen, tool != .pen, currentDrawing != nil {
            currentDrawing = nil
            endTabletPenInput()
            needsDisplay = true
        }
        currentTool = tool
        applySize(size(for: tool))
    }

    override func viewWillMove(toWindow newWindow: NSWindow?) {
        if let window {
            NotificationCenter.default.removeObserver(
                self,
                name: NSWindow.didResignKeyNotification,
                object: window
            )
        }
        if newWindow == nil {
            currentDrawing = nil
            endTabletPenInput()
        }
        super.viewWillMove(toWindow: newWindow)
        if let newWindow {
            NotificationCenter.default.addObserver(
                self,
                selector: #selector(cancelActivePenInput(_:)),
                name: NSWindow.didResignKeyNotification,
                object: newWindow
            )
        }
    }

    func size(for tool: AnnotationToolType) -> CGFloat {
        toolSizes[tool] ?? 2
    }

    func setSize(_ size: CGFloat, for tool: AnnotationToolType) {
        toolSizes[tool] = size
        saveToolSizes()
        if currentTool == tool {
            applySize(size)
        }
    }

    private func applySize(_ size: CGFloat) {
        currentLineWidth = size
        currentFontSize = size * 4
        mosaicBlockSize = Int(max(2, size.rounded()))
    }

    private static func loadToolSizes() -> [AnnotationToolType: CGFloat] {
        var sizes: [AnnotationToolType: CGFloat] = [.text: 4, .mosaic: 12]
        let saved = UserDefaults.standard.dictionary(forKey: "annotationToolSizes") as? [String: Double] ?? [:]
        for (key, value) in saved {
            guard let tool = AnnotationToolType(rawValue: key) else { continue }
            sizes[tool] = CGFloat(value)
        }
        return sizes
    }

    private func saveToolSizes() {
        UserDefaults.standard.set(
            Dictionary(uniqueKeysWithValues: toolSizes.map { ($0.key.rawValue, Double($0.value)) }),
            forKey: "annotationToolSizes"
        )
    }


    // MARK: - 首响应者
    override var acceptsFirstResponder: Bool { true }
    override var isFlipped:             Bool { true }  // 使用从上到下坐标系

    // MARK: - 绘制
    override func draw(_ dirtyRect: NSRect) {
        guard let context = NSGraphicsContext.current?.cgContext else { return }

        // 1. 绘制底图（截图）
        if let image = baseImage {
            image.draw(in: bounds)
        } else {
            // 没有底图时绘制白色背景
            NSColor.white.setFill()
            bounds.fill()
        }

        // 2. 绘制高亮工具的低对比度底图
        drawHighlightMask(context: context)

        // 3. 绘制所有已完成的标注
        for item in items {
            drawAnnotationItem(item, in: context)
        }

        // 4. 绘制正在进行的标注（实时预览）
        if let current = currentDrawing,
           current.type != .pen || liveStrokeRenderer?.isActive != true {
            drawAnnotationItem(current, in: context)
        }
    }

    // MARK: - 高亮低对比度处理
    private func drawHighlightMask(context: CGContext) {
        let highlightItems = items.filter { $0.type == .highlight }
            + (currentDrawing.map { [$0] } ?? []).filter { $0.type == .highlight }

        let rects = highlightItems.map(\.normalizedRect).filter { $0.width > 1 && $0.height > 1 }
        guard !rects.isEmpty, let image = highlightCompositeImage(highlightRects: rects) else { return }
        image.draw(in: bounds)
    }

    private func cachedReducedContrastImage() -> NSImage? {
        if didBuildReducedContrastImage {
            return reducedContrastImageCache
        }
        didBuildReducedContrastImage = true
        reducedContrastImageCache = baseImage?.reducedContrastImage()
        return reducedContrastImageCache
    }

    private func highlightCompositeImage(highlightRects: [CGRect]) -> NSImage? {
        guard let baseCGImage = baseImage?.cgImage(forProposedRect: nil, context: nil, hints: nil),
              let reducedCGImage = cachedReducedContrastImage()?.cgImage(
                forProposedRect: nil,
                context: nil,
                hints: nil
              ) else { return nil }

        let width = baseCGImage.width
        let height = baseCGImage.height
        let bytesPerRow = width
        var pixels = [UInt8](repeating: 0, count: bytesPerRow * height)
        guard let maskContext = CGContext(
            data: &pixels,
            width: width,
            height: height,
            bitsPerComponent: 8,
            bytesPerRow: bytesPerRow,
            space: CGColorSpaceCreateDeviceGray(),
            bitmapInfo: CGImageAlphaInfo.none.rawValue
        ) else { return nil }

        maskContext.setFillColor(gray: 1, alpha: 1)
        let scaleX = CGFloat(width) / max(bounds.width, 1)
        let scaleY = CGFloat(height) / max(bounds.height, 1)
        for rect in highlightRects {
            maskContext.fill(CGRect(
                x: rect.minX * scaleX,
                y: CGFloat(height) - rect.maxY * scaleY,
                width: rect.width * scaleX,
                height: rect.height * scaleY
            ))
        }
        guard let maskCGImage = maskContext.makeImage() else { return nil }

        let extent = CGRect(x: 0, y: 0, width: width, height: height)
        let mask = CIImage(cgImage: maskCGImage)
            .clampedToExtent()
            .applyingFilter("CIGaussianBlur", parameters: [
                kCIInputRadiusKey: HighlightRendering.highlightEdgeFeather * max(scaleX, scaleY)
            ])
            .cropped(to: extent)
        guard let blend = CIFilter(name: "CIBlendWithMask") else { return nil }
        blend.setValue(CIImage(cgImage: baseCGImage), forKey: kCIInputImageKey)
        blend.setValue(CIImage(cgImage: reducedCGImage), forKey: kCIInputBackgroundImageKey)
        blend.setValue(mask, forKey: kCIInputMaskImageKey)
        guard let output = blend.outputImage,
              let outputCGImage = sharedScreenshotCIContext.createCGImage(output, from: extent) else { return nil }
        return NSImage(cgImage: outputCGImage, size: bounds.size)
    }

    // MARK: - 单个标注绘制分派
    private func drawAnnotationItem(_ item: AnnotationItem, in context: CGContext) {
        switch item.type {
        case .rectangle: drawRectangle(item, in: context)
        case .ellipse:   drawEllipse(item, in: context)
        case .arrow:     drawArrow(item, in: context)
        case .pen:       drawPen(item, in: context)
        case .mosaic:    drawMosaic(item, in: context)
        case .text:      drawText(item, in: context)
        case .number:    drawNumber(item, in: context)
        case .highlight: break  // 高亮由 drawHighlightMask 统一处理
        case .eraser:    break  // 橡皮已在 mouseUp 时从 items 中移除
        case .drag:      break  // 拖动不绘制
        }
    }

    // MARK: - 矩形绘制
    private func drawRectangle(_ item: AnnotationItem, in context: CGContext) {
        let rect = item.normalizedRect
        guard rect.width > 1 && rect.height > 1 else { return }

        context.saveGState()
        context.setStrokeColor(item.color.cgColor)
        context.setLineWidth(item.lineWidth)
        context.stroke(rect)
        context.restoreGState()
    }

    // MARK: - 椭圆绘制
    private func drawEllipse(_ item: AnnotationItem, in context: CGContext) {
        let rect = item.normalizedRect
        guard rect.width > 1 && rect.height > 1 else { return }

        context.saveGState()
        context.setStrokeColor(item.color.cgColor)
        context.setLineWidth(item.lineWidth)
        context.strokeEllipse(in: rect)
        context.restoreGState()
    }

    // MARK: - 箭头绘制
    private func drawArrow(_ item: AnnotationItem, in context: CGContext) {
        ArrowDrawHelper.drawArrow(
            in: context,
            from: item.startPoint,
            to: item.endPoint,
            lineWidth: item.lineWidth,
            color: item.color
        )
    }

    // MARK: - 画笔绘制
    private func drawPen(_ item: AnnotationItem, in context: CGContext) {
        guard let firstPoint = item.points.first else { return }

        context.saveGState()
        context.setStrokeColor(item.color.cgColor)
        context.setFillColor(item.color.cgColor)
        context.setLineCap(.round)
        context.setLineJoin(.round)

        if item.points.count == 1 {
            let width = item.pointLineWidths.first ?? item.lineWidth
            context.fillEllipse(in: CGRect(
                x: firstPoint.x - width / 2,
                y: firstPoint.y - width / 2,
                width: width,
                height: width
            ))
            context.restoreGState()
            return
        }

        if item.pointLineWidths.count == item.points.count {
            for index in 1..<item.points.count {
                context.setLineWidth((item.pointLineWidths[index - 1] + item.pointLineWidths[index]) / 2)
                context.move(to: item.points[index - 1])
                context.addLine(to: item.points[index])
                context.strokePath()
            }
        } else {
            context.setLineWidth(item.lineWidth)
            context.move(to: item.points[0])
            for point in item.points.dropFirst() {
                context.addLine(to: point)
            }
            context.strokePath()
        }
        context.restoreGState()
    }

    // MARK: - 马赛克绘制
    private func drawMosaic(_ item: AnnotationItem, in context: CGContext) {
        let rect = item.normalizedRect
        guard rect.width > 1 && rect.height > 1 else { return }
        guard let baseImage = baseImage,
              let cgImage = baseImage.cgImage(forProposedRect: nil,
                                              context: nil,
                                              hints: nil) else { return }

        // 坐标适配（isFlipped=true，不需要额外翻转）
        let scale   = backingScaleFactor
        let srcRect = CGRect(
            x:      rect.origin.x * scale,
            y:      rect.origin.y * scale,
            width:  rect.width    * scale,
            height: rect.height   * scale
        )

        let blockSize = Int(max(2, item.lineWidth.rounded()))
        if let pixelated = MosaicHelper.pixelate(image: cgImage,
                                                  rect: srcRect,
                                                  blockSize: blockSize) {
            context.saveGState()
            context.interpolationQuality = .none
            context.draw(pixelated, in: rect)
            context.restoreGState()
        } else {
            // 后备方案：绘制半透明灰色块
            context.saveGState()
            context.setFillColor(NSColor.gray.withAlphaComponent(0.5).cgColor)
            context.fill(rect)
            context.restoreGState()
        }
    }

    // MARK: - 文字绘制
    private func drawText(_ item: AnnotationItem, in context: CGContext) {
        guard !item.text.isEmpty else { return }

        let attrs: [NSAttributedString.Key: Any] = [
            .font:            NSFont.systemFont(ofSize: item.fontSize, weight: .regular),
            .foregroundColor: item.color
        ]
        let attrStr = NSAttributedString(string: item.text, attributes: attrs)

        NSGraphicsContext.saveGraphicsState()
        attrStr.draw(at: item.startPoint)
        NSGraphicsContext.restoreGraphicsState()
    }

    // MARK: - 序号绘制
    private func drawNumber(_ item: AnnotationItem, in context: CGContext) {
        let radius:  CGFloat = max(12, item.fontSize * 0.9)
        let center           = item.startPoint
        let circleRect = CGRect(
            x:      center.x - radius,
            y:      center.y - radius,
            width:  radius * 2,
            height: radius * 2
        )

        context.saveGState()

        // 圆形背景
        context.setFillColor(item.color.cgColor)
        context.fillEllipse(in: circleRect)

        // 序号文字
        let numText = "\(item.numberIndex)"
        let attrs: [NSAttributedString.Key: Any] = [
            .font:            NSFont.boldSystemFont(ofSize: item.fontSize * 0.8),
            .foregroundColor: NSColor.white
        ]
        let attrStr  = NSAttributedString(string: numText, attributes: attrs)
        let textSize = attrStr.size()
        let textRect = CGRect(
            x:      center.x - textSize.width  / 2,
            y:      center.y - textSize.height / 2,
            width:  textSize.width,
            height: textSize.height
        )
        NSGraphicsContext.saveGraphicsState()
        attrStr.draw(in: textRect)
        NSGraphicsContext.restoreGraphicsState()

        context.restoreGState()
    }

    // MARK: - 鼠标事件
    override func mouseDown(with event: NSEvent) {
        if event.modifierFlags.contains(.shift) {
            viewTransformDragPoint = convert(event.locationInWindow, from: nil)
            viewTransformGestureMode = nil
            return
        }
        if currentTool == .drag {
            nextResponder?.mouseDown(with: event)
            return
        }

        // 如果正在编辑文字，先提交
        if textEditing { commitTextInput() }

        let loc = convert(event.locationInWindow, from: nil)

        switch currentTool {
        case .text:
            // 显示内嵌文字输入框
            showTextInput(at: loc)
        case .number:
            // 直接添加序号
            let item = AnnotationItem(
                type:        .number,
                startPoint:  loc,
                endPoint:    loc,
                color:       currentColor,
                lineWidth:   currentLineWidth,
                fontSize:    currentFontSize,
                numberIndex: numberCounter
            )
            numberCounter += 1
            commitItem(item)
        default:
            // 起点-终点型 和 路径型工具
            var item = AnnotationItem(
                type:       currentTool,
                startPoint: loc,
                endPoint:   loc,
                color:      currentColor,
                lineWidth:  currentLineWidth,
                fontSize:   currentFontSize
            )
            if currentTool.isPathBased {
                if currentTool == .pen {
                    item.points.reserveCapacity(256)
                    item.pointLineWidths.reserveCapacity(256)
                    if isTabletPenEvent(event) {
                        beginTabletPenInput()
                        let configuration = AnnotationStabilizerConfiguration(
                            maximumPressure: CGFloat(AppSettings.shared.annotationMaximumPressure),
                            deadZone: CGFloat(AppSettings.shared.annotationPressureDeadZone)
                        )
                        let samples = inputStabilizer.begin(
                            tabletSample(point: loc, event: event),
                            configuration: configuration
                        )
                        _ = appendTabletSamples(samples, to: &item)
                    } else {
                        isTabletPenStroke = false
                        item.points.append(loc)
                        item.pointLineWidths.append(currentLineWidth)
                    }
                } else {
                    item.points.reserveCapacity(128)
                    item.points.append(loc)
                }
            }
            currentDrawing = item
            if currentTool == .pen, let point = item.points.last {
                let width = item.pointLineWidths.last ?? item.lineWidth
                liveStrokeRenderer?.configure(frame: bounds, scale: backingScaleFactor)
                liveStrokeRenderer?.begin(
                    at: point,
                    width: width,
                    color: item.color,
                    scale: backingScaleFactor
                )
                if liveStrokeRenderer?.isActive != true {
                    setNeedsDisplay(CGRect(x: point.x, y: point.y, width: 0, height: 0)
                        .insetBy(dx: -(width / 2 + 3), dy: -(width / 2 + 3)))
                }
            }
        }
    }

    override func mouseDragged(with event: NSEvent) {
        if let previous = viewTransformDragPoint {
            let current = convert(event.locationInWindow, from: nil)
            let delta = CGPoint(x: current.x - previous.x, y: current.y - previous.y)
            if viewTransformGestureMode == nil, hypot(delta.x, delta.y) >= 3 {
                viewTransformGestureMode = abs(delta.x) >= abs(delta.y) ? .rotation : .scale
            }
            if viewTransformGestureMode == .rotation {
                viewScale = 1.0
                viewRotation += delta.x * 0.012
                applyViewTransform()
            } else if viewTransformGestureMode == .scale {
                viewRotation = 0.0
                setViewScale(factor: exp(-delta.y * 0.009))
            }
            viewTransformDragPoint = current
            return
        }
        if currentTool == .drag {
            nextResponder?.mouseDragged(with: event)
            return
        }

        guard currentDrawing != nil else { return }
        let loc = convert(event.locationInWindow, from: nil)

        if currentDrawing!.type.isPathBased {
            let firstNewPoint = currentDrawing!.points.count
            let dirtyRect = appendPathPoint(loc, event: event, to: &currentDrawing!)
            if currentDrawing!.type == .pen,
               liveStrokeRenderer?.isActive == true,
               firstNewPoint < currentDrawing!.points.count {
                liveStrokeRenderer?.append(
                    points: currentDrawing!.points[firstNewPoint...],
                    widths: currentDrawing!.pointLineWidths[firstNewPoint...]
                )
            } else if let dirtyRect {
                setNeedsDisplay(dirtyRect)
            }
            return
        } else {
            currentDrawing!.endPoint = loc
        }
        needsDisplay   = true
    }

    override func mouseUp(with event: NSEvent) {
        if viewTransformDragPoint != nil {
            viewTransformDragPoint = nil
            viewTransformGestureMode = nil
            return
        }
        if currentTool == .drag {
            nextResponder?.mouseUp(with: event)
            return
        }

        guard currentDrawing != nil else { return }
        var drawing = currentDrawing!
        currentDrawing = nil
        let loc = convert(event.locationInWindow, from: nil)
        defer {
            if drawing.type == .pen {
                endTabletPenInput()
            }
        }

        if drawing.type.isPathBased {
            if drawing.type == .pen, isTabletPenStroke {
                let samples = inputStabilizer.finish(at: tabletSample(point: loc, event: event))
                _ = appendTabletSamples(samples, to: &drawing)
            } else {
                _ = appendDirectPathPoint(loc, to: &drawing)
            }
        } else {
            drawing.endPoint = loc
        }

        // 橡皮：移除与路径相交的标注
        if drawing.type == .eraser {
            applyEraser(path: drawing.points, lineWidth: drawing.lineWidth)
        } else {
            // 忽略太小的操作
            let minSize: CGFloat = 3
            if !drawing.type.isPathBased {
                let rect = drawing.normalizedRect
                if rect.width < minSize && rect.height < minSize { return }
            } else if drawing.type == .pen {
                if drawing.points.isEmpty || (drawing.pointLineWidths.max() ?? 0) <= 0 { return }
            } else {
                if drawing.points.count < 2 { return }
            }
            commitItem(drawing)
        }
    }

    // MARK: - 文字输入
    private func showTextInput(at point: CGPoint) {
        textEditing = true

        let field = NSTextField(frame: CGRect(x: point.x, y: point.y, width: 200, height: 30))
        field.isEditable       = true
        field.isBordered       = false
        field.drawsBackground  = false
        field.backgroundColor  = .clear
        field.textColor        = currentColor
        field.font             = NSFont.systemFont(ofSize: currentFontSize)
        field.placeholderString = "输入文字…"
        field.focusRingType    = .none

        // 当用户按 Return 或失焦时提交
        field.target = self
        field.action = #selector(textFieldAction(_:))

        addSubview(field)
        window?.makeFirstResponder(field)

        textField = field
    }

    @objc private func textFieldAction(_ sender: NSTextField) {
        commitTextInput()
    }

    private func commitTextInput() {
        guard let field = textField else { return }
        let text = field.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        let origin = field.frame.origin

        field.removeFromSuperview()
        textField  = nil
        textEditing = false

        guard !text.isEmpty else { return }

        let item = AnnotationItem(
            type:       .text,
            startPoint: origin,
            endPoint:   origin,
            color:      currentColor,
            lineWidth:  currentLineWidth,
            text:       text,
            fontSize:   currentFontSize
        )
        commitItem(item)
    }

    // MARK: - 提交标注
    private func commitItem(_ item: AnnotationItem) {
        items.append(item)
        redoStack.removeAll()
        needsDisplay = true
        delegate?.canvasDidChange(self)
    }

    // MARK: - 橡皮操作
    private func applyEraser(path: [CGPoint], lineWidth: CGFloat) {
        guard !path.isEmpty else { return }

        // 创建橡皮路径
        let eraserPath = NSBezierPath()
        eraserPath.move(to: path[0])
        for pt in path.dropFirst() { eraserPath.line(to: pt) }
        eraserPath.lineWidth = lineWidth * 10

        // 移除路径范围内的标注
        items.removeAll { item in
            if item.type.isPathBased {
                return item.points.contains { eraserPath.contains($0) }
            } else if item.type == .text || item.type == .number {
                return eraserPath.contains(item.startPoint)
            } else {
                let rect = item.normalizedRect
                let corners: [CGPoint] = [
                    rect.origin,
                    CGPoint(x: rect.maxX, y: rect.minY),
                    CGPoint(x: rect.midX, y: rect.midY),
                    CGPoint(x: rect.minX, y: rect.maxY),
                    CGPoint(x: rect.maxX, y: rect.maxY)
                ]
                return corners.contains { eraserPath.contains($0) }
            }
        }
        needsDisplay = true
        delegate?.canvasDidChange(self)
    }

    // MARK: - 撤销 / 重做 / 清除
    func undo() {
        guard !items.isEmpty else { return }
        let last = items.removeLast()
        redoStack.append(last)

        // 序号计数回退
        if last.type == .number { numberCounter = max(1, numberCounter - 1) }

        needsDisplay = true
        delegate?.canvasDidChange(self)
    }

    func redo() {
        guard !redoStack.isEmpty else { return }
        let item = redoStack.removeLast()
        items.append(item)

        // 序号计数递进
        if item.type == .number { numberCounter += 1 }

        needsDisplay = true
        delegate?.canvasDidChange(self)
    }

    func clear() {
        endTabletPenInput()
        items.removeAll()
        redoStack.removeAll()
        currentDrawing = nil
        numberCounter  = 1
        needsDisplay   = true
        delegate?.canvasDidChange(self)
    }

    // MARK: - 查询状态
    var canUndo: Bool { !items.isEmpty }
    var canRedo: Bool { !redoStack.isEmpty }

    // MARK: - 导出图像
    func exportAsImage() -> NSImage {
        let size = bounds.size
        if let rep = bitmapImageRepForCachingDisplay(in: bounds) {
            cacheDisplay(in: bounds, to: rep)
            let image = NSImage(size: size)
            image.addRepresentation(rep)
            return image
        }

        let result = NSImage(size: size)
        result.lockFocus()
        guard let context = NSGraphicsContext.current?.cgContext else {
            result.unlockFocus()
            return result
        }

        context.translateBy(x: 0, y: size.height)
        context.scaleBy(x: 1, y: -1)

        // 先画底图
        if let image = baseImage {
            image.draw(in: NSRect(origin: .zero, size: size))
        }

        // 再绘制所有标注（与 draw(_:) 逻辑一致）
        drawHighlightMask(context: context)
        for item in items {
            drawAnnotationItem(item, in: context)
        }

        result.unlockFocus()
        return result
    }

    override func scrollWheel(with event: NSEvent) {
        guard event.modifierFlags.contains(.shift) else {
            super.scrollWheel(with: event)
            return
        }
        if event.phase == .began || scrollTransformGestureMode == nil {
            scrollTransformGestureMode = abs(event.scrollingDeltaX) >= abs(event.scrollingDeltaY) ? .rotation : .scale
        }
        if scrollTransformGestureMode == .rotation {
            viewScale = 1.0
            viewRotation += event.scrollingDeltaX * 0.01
            applyViewTransform()
        } else {
            viewRotation = 0.0
            setViewScale(factor: exp(-event.scrollingDeltaY * 0.0018))
        }
        if event.phase == .ended || event.phase == .cancelled {
            scrollTransformGestureMode = nil
        }
    }

    func resetViewRotation() {
        viewRotation = 0
        applyViewTransform()
    }

    private func setViewScale(factor: CGFloat) {
        viewScale = min(2.0, max(0.2, viewScale * factor))
        applyViewTransform()
    }

    private func applyViewTransform() {
        wantsLayer = true
        layer?.setAffineTransform(
            CGAffineTransform(rotationAngle: viewRotation).scaledBy(x: viewScale, y: viewScale)
        )
    }

    func resizeFramePreservingAnnotations(to newFrame: CGRect) {
        let offset = CGPoint(x: frame.minX - newFrame.minX, y: frame.minY - newFrame.minY)
        guard frame != newFrame else { return }
        frame = newFrame
        translateAnnotations(by: offset)
        needsDisplay = true
    }

    private func translateAnnotations(by offset: CGPoint) {
        guard offset != .zero else { return }
        func translated(_ item: AnnotationItem) -> AnnotationItem {
            var item = item
            item.startPoint.x += offset.x
            item.startPoint.y += offset.y
            item.endPoint.x += offset.x
            item.endPoint.y += offset.y
            item.points = item.points.map { CGPoint(x: $0.x + offset.x, y: $0.y + offset.y) }
            return item
        }
        items = items.map(translated)
        redoStack = redoStack.map(translated)
        currentDrawing = currentDrawing.map(translated)
    }

    // MARK: - 键盘事件（快捷键切换工具，由 AnnotationEditorWindow 处理）
    override func keyDown(with event: NSEvent) {
        // 文字编辑时不处理工具快捷键
        if textEditing {
            super.keyDown(with: event)
            return
        }

        // 将快捷键上报给父窗口
        nextResponder?.keyDown(with: event)
    }

    // MARK: - 辅助：backingScaleFactor
    private var backingScaleFactor: CGFloat {
        window?.backingScaleFactor ?? NSScreen.main?.backingScaleFactor ?? 1.0
    }

    private func lineWidth(forPressure pressure: CGFloat) -> CGFloat {
        return currentLineWidth * min(1.8, pressure * 1.8)
    }

    @discardableResult
    private func appendPathPoint(
        _ point: CGPoint,
        event: NSEvent,
        to drawing: inout AnnotationItem
    ) -> CGRect? {
        if drawing.type == .pen, isTabletPenStroke {
            return appendTabletSamples(
                inputStabilizer.append(tabletSample(point: point, event: event)),
                to: &drawing
            )
        }
        return appendDirectPathPoint(point, to: &drawing)
    }

    private func appendDirectPathPoint(
        _ point: CGPoint,
        to drawing: inout AnnotationItem
    ) -> CGRect? {
        guard let lastPoint = drawing.points.last else {
            drawing.points.append(point)
            if drawing.type == .pen {
                drawing.pointLineWidths.append(currentLineWidth)
            }
            return nil
        }

        let nextWidth = drawing.type == .pen
            ? currentLineWidth
            : drawing.lineWidth
        let lastWidth = drawing.pointLineWidths.last ?? nextWidth
        let distance = hypot(point.x - lastPoint.x, point.y - lastPoint.y)
        let steps = max(1, min(8, Int(ceil(distance / 4))))

        for step in 1...steps {
            let t = CGFloat(step) / CGFloat(steps)
            drawing.points.append(CGPoint(
                x: lastPoint.x + (point.x - lastPoint.x) * t,
                y: lastPoint.y + (point.y - lastPoint.y) * t
            ))
            if drawing.type == .pen {
                drawing.pointLineWidths.append(lastWidth + (nextWidth - lastWidth) * t)
            }
        }

        let padding = max(lastWidth, nextWidth) / 2 + 3
        return CGRect(
            x: min(lastPoint.x, point.x),
            y: min(lastPoint.y, point.y),
            width: abs(point.x - lastPoint.x),
            height: abs(point.y - lastPoint.y)
        ).insetBy(dx: -padding, dy: -padding)
    }

    private func appendTabletSamples(
        _ samples: AnnotationInputSamples,
        to drawing: inout AnnotationItem
    ) -> CGRect? {
        var dirtyRect: CGRect?
        for index in 0..<samples.count {
            let sample = samples[index]
            let width = lineWidth(forPressure: sample.pressure)
            if let previousPoint = drawing.points.last {
                let previousWidth = drawing.pointLineWidths.last ?? width
                let padding = max(previousWidth, width) / 2 + 3
                let segment = CGRect(
                    x: min(previousPoint.x, sample.point.x),
                    y: min(previousPoint.y, sample.point.y),
                    width: abs(sample.point.x - previousPoint.x),
                    height: abs(sample.point.y - previousPoint.y)
                ).insetBy(dx: -padding, dy: -padding)
                dirtyRect = dirtyRect.map { $0.union(segment) } ?? segment
            }
            drawing.points.append(sample.point)
            drawing.pointLineWidths.append(width)
        }
        return dirtyRect
    }

    private func isTabletPenEvent(_ event: NSEvent) -> Bool {
        event.subtype == .tabletPoint
    }

    private func tabletSample(point: CGPoint, event: NSEvent) -> AnnotationInputSample {
        AnnotationInputSample(
            point: point,
            pressure: max(0, min(1, CGFloat(event.pressure))),
            timestamp: event.timestamp
        )
    }

    private func beginTabletPenInput() {
        guard previousMouseCoalescingEnabled == nil else { return }
        isTabletPenStroke = true
        previousMouseCoalescingEnabled = NSEvent.isMouseCoalescingEnabled
        NSEvent.isMouseCoalescingEnabled = false
    }

    @objc private func cancelActivePenInput(_ notification: Notification) {
        if currentDrawing?.type == .pen {
            currentDrawing = nil
            needsDisplay = true
        }
        endTabletPenInput()
    }

    private func endTabletPenInput() {
        liveStrokeRenderer?.end()
        inputStabilizer.cancel()
        isTabletPenStroke = false
        restoreMouseCoalescing()
    }

    private func restoreMouseCoalescing() {
        if let previousMouseCoalescingEnabled {
            NSEvent.isMouseCoalescingEnabled = previousMouseCoalescingEnabled
            self.previousMouseCoalescingEnabled = nil
        }
    }
}
