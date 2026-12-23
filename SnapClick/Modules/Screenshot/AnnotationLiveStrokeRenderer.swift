import AppKit
import Metal
import QuartzCore

struct AnnotationLiveStrokeVertex {
    var position: SIMD2<Float>
    var segmentStart: SIMD2<Float>
    var segmentEnd: SIMD2<Float>
    var widths: SIMD2<Float>
    var color: SIMD4<Float>
}

struct AnnotationLiveStrokeSegment {
    var start: CGPoint
    var end: CGPoint
    var startWidth: CGFloat
    var endWidth: CGFloat

    func pixelBounds(scale: CGFloat) -> CGRect {
        let start = CGPoint(x: start.x * scale, y: start.y * scale)
        let end = CGPoint(x: end.x * scale, y: end.y * scale)
        let padding = max(startWidth, endWidth) * scale / 2 + 1
        let minX = floor(min(start.x, end.x) - padding)
        let minY = floor(min(start.y, end.y) - padding)
        let maxX = ceil(max(start.x, end.x) + padding)
        let maxY = ceil(max(start.y, end.y) + padding)
        return CGRect(x: minX, y: minY, width: maxX - minX, height: maxY - minY)
    }

    func vertices(
        scale: CGFloat,
        color: SIMD4<Float> = SIMD4<Float>(repeating: 0)
    ) -> [AnnotationLiveStrokeVertex] {
        var vertices: [AnnotationLiveStrokeVertex] = []
        vertices.reserveCapacity(6)
        appendVertices(to: &vertices, scale: scale, color: color)
        return vertices
    }

    func appendVertices(
        to vertices: inout [AnnotationLiveStrokeVertex],
        scale: CGFloat,
        color: SIMD4<Float>
    ) {
        let bounds = pixelBounds(scale: scale)
        let start = SIMD2(Float(start.x * scale), Float(start.y * scale))
        let end = SIMD2(Float(end.x * scale), Float(end.y * scale))
        let widths = SIMD2(Float(startWidth * scale), Float(endWidth * scale))
        let minX = Float(bounds.minX)
        let minY = Float(bounds.minY)
        let maxX = Float(bounds.maxX)
        let maxY = Float(bounds.maxY)

        func vertex(_ x: Float, _ y: Float) -> AnnotationLiveStrokeVertex {
            AnnotationLiveStrokeVertex(
                position: SIMD2(x, y),
                segmentStart: start,
                segmentEnd: end,
                widths: widths,
                color: color
            )
        }

        vertices.append(vertex(minX, minY))
        vertices.append(vertex(maxX, minY))
        vertices.append(vertex(minX, maxY))
        vertices.append(vertex(maxX, minY))
        vertices.append(vertex(maxX, maxY))
        vertices.append(vertex(minX, maxY))
    }
}

struct AnnotationLiveStrokeBatch {
    var generation: Int
    var scale: CGFloat
    var color: SIMD4<Float>
    var segments: [AnnotationLiveStrokeSegment]
}

struct AnnotationLiveStrokeBatchQueue {
    private struct Command {
        var generation: Int
        var scale: CGFloat
        var color: SIMD4<Float>
        var segments: [AnnotationLiveStrokeSegment]
        var isolated: Bool
    }

    private static let commandLimit = 64
    private var front: [Command] = []
    private var back: [Command] = []
    private var isConsumerActive = false
    private(set) var generation = 0

    mutating func enqueue(
        _ segments: [AnnotationLiveStrokeSegment],
        generation: Int,
        scale: CGFloat = 1,
        color: SIMD4<Float> = .zero,
        isolated: Bool = false,
        replacingPending: Bool = false
    ) -> Bool {
        guard !segments.isEmpty else { return false }
        if replacingPending || self.generation != generation {
            front.removeAll(keepingCapacity: true)
            back.removeAll(keepingCapacity: true)
            self.generation = generation
        }
        back.append(Command(
            generation: generation,
            scale: scale,
            color: color,
            segments: segments,
            isolated: isolated
        ))
        guard !isConsumerActive else { return false }
        isConsumerActive = true
        return true
    }

    mutating func takeNext() -> AnnotationLiveStrokeBatch? {
        refillFrontIfNeeded()
        guard let first = front.last else {
            isConsumerActive = false
            return nil
        }

        var segments: [AnnotationLiveStrokeSegment] = []
        let limit = first.isolated ? 1 : Self.commandLimit
        for _ in 0..<limit {
            refillFrontIfNeeded()
            guard let command = front.popLast() else { break }
            segments.append(contentsOf: command.segments)
        }
        return AnnotationLiveStrokeBatch(
            generation: first.generation,
            scale: first.scale,
            color: first.color,
            segments: segments
        )
    }

    mutating func discardPending(generation: Int) {
        front.removeAll(keepingCapacity: true)
        back.removeAll(keepingCapacity: true)
        self.generation = generation
    }

    private mutating func refillFrontIfNeeded() {
        guard front.isEmpty, !back.isEmpty else { return }
        front = back.reversed()
        back.removeAll(keepingCapacity: true)
    }
}

final class AnnotationLiveStrokeRenderer {
    let layer: CAMetalLayer

    private let device: MTLDevice
    private let commandQueue: MTLCommandQueue
    private let strokePipeline: MTLRenderPipelineState
    private let compositePipeline: MTLRenderPipelineState
    private let worker = DispatchQueue(label: "com.snapclick.annotation-live-stroke", qos: .userInteractive)

    private var inputGeneration = 0
    private var lastPoint: CGPoint?
    private var lastWidth: CGFloat = 0
    private var inputScale: CGFloat = 1
    private var inputColor = SIMD4<Float>(repeating: 0)
    private(set) var isActive = false

    private var renderGeneration = 0
    private var drawableSize = CGSize.zero
    private var strokeTexture: MTLTexture?
    private var vertexBuffer: MTLBuffer?
    private var vertexBufferCapacity = 0
    private var needsClear = true
    private let batchLock = NSLock()
    private var batchQueue = AnnotationLiveStrokeBatchQueue()

    init?() {
        guard let device = MTLCreateSystemDefaultDevice(),
              let commandQueue = device.makeCommandQueue(),
              let library = device.makeDefaultLibrary(),
              let strokeVertex = library.makeFunction(name: "annotationStrokeVertex"),
              let strokeFragment = library.makeFunction(name: "annotationStrokeFragment"),
              let compositeVertex = library.makeFunction(name: "annotationCompositeVertex"),
              let compositeFragment = library.makeFunction(name: "annotationCompositeFragment") else {
            return nil
        }

        let strokeDescriptor = MTLRenderPipelineDescriptor()
        strokeDescriptor.vertexFunction = strokeVertex
        strokeDescriptor.fragmentFunction = strokeFragment
        strokeDescriptor.colorAttachments[0].pixelFormat = .bgra8Unorm
        Self.configurePremultipliedBlending(strokeDescriptor.colorAttachments[0])

        let compositeDescriptor = MTLRenderPipelineDescriptor()
        compositeDescriptor.vertexFunction = compositeVertex
        compositeDescriptor.fragmentFunction = compositeFragment
        compositeDescriptor.colorAttachments[0].pixelFormat = .bgra8Unorm
        Self.configurePremultipliedBlending(compositeDescriptor.colorAttachments[0])

        guard let strokePipeline = try? device.makeRenderPipelineState(descriptor: strokeDescriptor),
              let compositePipeline = try? device.makeRenderPipelineState(descriptor: compositeDescriptor) else {
            return nil
        }

        self.device = device
        self.commandQueue = commandQueue
        self.strokePipeline = strokePipeline
        self.compositePipeline = compositePipeline
        layer = CAMetalLayer()
        layer.device = device
        layer.pixelFormat = .bgra8Unorm
        layer.framebufferOnly = true
        layer.isOpaque = false
        layer.backgroundColor = NSColor.clear.cgColor
        layer.displaySyncEnabled = false
        layer.presentsWithTransaction = false
        layer.maximumDrawableCount = 3
        layer.isHidden = true
    }

    func configure(frame: CGRect, scale: CGFloat) {
        let scale = max(1, scale)
        let size = CGSize(
            width: max(1, ceil(frame.width * scale)),
            height: max(1, ceil(frame.height * scale))
        )
        layer.frame = frame
        layer.contentsScale = scale
        layer.drawableSize = size
        worker.async { [weak self] in
            guard let self else { return }
            if self.drawableSize != size {
                self.drawableSize = size
                self.strokeTexture = nil
                self.needsClear = true
            }
        }
    }

    func begin(at point: CGPoint, width: CGFloat, color: NSColor, scale: CGFloat) {
        inputGeneration += 1
        let generation = inputGeneration
        inputScale = max(1, scale)
        inputColor = Self.rgba(color)
        lastPoint = point
        lastWidth = width
        isActive = true
        layer.isHidden = true

        let segment = AnnotationLiveStrokeSegment(
            start: point,
            end: point,
            startWidth: width,
            endWidth: width
        )
        enqueue(
            [segment],
            generation: generation,
            isolated: true,
            replacingPending: true
        )
    }

    func append(points: ArraySlice<CGPoint>, widths: ArraySlice<CGFloat>) {
        guard isActive, points.count == widths.count, !points.isEmpty,
              var previousPoint = lastPoint else { return }
        var previousWidth = lastWidth
        var segments: [AnnotationLiveStrokeSegment] = []
        segments.reserveCapacity(points.count)
        for (point, width) in zip(points, widths) {
            segments.append(AnnotationLiveStrokeSegment(
                start: previousPoint,
                end: point,
                startWidth: previousWidth,
                endWidth: width
            ))
            previousPoint = point
            previousWidth = width
        }
        lastPoint = previousPoint
        lastWidth = previousWidth
        let generation = inputGeneration
        enqueue(segments, generation: generation)
    }

    func end() {
        inputGeneration += 1
        let generation = inputGeneration
        isActive = false
        lastPoint = nil
        layer.isHidden = true
        batchLock.lock()
        batchQueue.discardPending(generation: generation)
        batchLock.unlock()
    }

    private func enqueue(
        _ segments: [AnnotationLiveStrokeSegment],
        generation: Int,
        isolated: Bool = false,
        replacingPending: Bool = false
    ) {
        batchLock.lock()
        let shouldStart = batchQueue.enqueue(
            segments,
            generation: generation,
            scale: inputScale,
            color: inputColor,
            isolated: isolated,
            replacingPending: replacingPending
        )
        batchLock.unlock()
        if shouldStart {
            worker.async { [weak self] in self?.consumeNextBatch() }
        }
    }

    private func consumeNextBatch() {
        batchLock.lock()
        let batch = batchQueue.takeNext()
        batchLock.unlock()
        guard let batch else { return }
        guard isGenerationCurrent(batch.generation) else {
            consumeNextBatch()
            return
        }
        if renderGeneration != batch.generation {
            renderGeneration = batch.generation
            needsClear = true
        }

        var vertices: [AnnotationLiveStrokeVertex] = []
        vertices.reserveCapacity(batch.segments.count * 6)
        for segment in batch.segments {
            segment.appendVertices(to: &vertices, scale: batch.scale, color: batch.color)
        }
        submit(batch: batch, vertices: vertices)
    }

    private func submit(
        batch: AnnotationLiveStrokeBatch,
        vertices: [AnnotationLiveStrokeVertex]
    ) {
        guard isGenerationCurrent(batch.generation) else {
            consumeNextBatch()
            return
        }
        guard let texture = textureForCurrentSize(),
              let drawable = layer.nextDrawable(),
              let commandBuffer = commandQueue.makeCommandBuffer(),
              let vertexBuffer = reusableBuffer(for: vertices) else {
            worker.asyncAfter(deadline: .now() + .milliseconds(1)) { [weak self] in
                guard let self else { return }
                if self.isGenerationCurrent(batch.generation) {
                    self.submit(batch: batch, vertices: vertices)
                } else {
                    self.consumeNextBatch()
                }
            }
            return
        }

        if !vertices.isEmpty {
            let pass = MTLRenderPassDescriptor()
            pass.colorAttachments[0].texture = texture
            pass.colorAttachments[0].loadAction = needsClear ? .clear : .load
            pass.colorAttachments[0].storeAction = .store
            pass.colorAttachments[0].clearColor = MTLClearColorMake(0, 0, 0, 0)
            if let encoder = commandBuffer.makeRenderCommandEncoder(descriptor: pass) {
                var viewport = SIMD2(Float(texture.width), Float(texture.height))
                encoder.setRenderPipelineState(strokePipeline)
                encoder.setVertexBuffer(vertexBuffer, offset: 0, index: 0)
                encoder.setVertexBytes(&viewport, length: MemoryLayout<SIMD2<Float>>.stride, index: 1)
                encoder.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: vertices.count)
                encoder.endEncoding()
            }
            needsClear = false
        }

        let composite = MTLRenderPassDescriptor()
        composite.colorAttachments[0].texture = drawable.texture
        composite.colorAttachments[0].loadAction = .clear
        composite.colorAttachments[0].storeAction = .store
        composite.colorAttachments[0].clearColor = MTLClearColorMake(0, 0, 0, 0)
        if let encoder = commandBuffer.makeRenderCommandEncoder(descriptor: composite) {
            encoder.setRenderPipelineState(compositePipeline)
            encoder.setFragmentTexture(texture, index: 0)
            encoder.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 6)
            encoder.endEncoding()
        }

        commandBuffer.present(drawable)
        commandBuffer.addCompletedHandler { [weak self] _ in
            guard let self else { return }
            DispatchQueue.main.async { [weak self] in
                guard let self,
                      self.isActive,
                      self.inputGeneration == batch.generation else { return }
                self.layer.isHidden = false
            }
            self.worker.async { [weak self] in
                self?.consumeNextBatch()
            }
        }
        commandBuffer.commit()
    }

    private func isGenerationCurrent(_ generation: Int) -> Bool {
        batchLock.lock()
        let isCurrent = batchQueue.generation == generation
        batchLock.unlock()
        return isCurrent
    }

    private func reusableBuffer(
        for vertices: [AnnotationLiveStrokeVertex]
    ) -> MTLBuffer? {
        let byteCount = vertices.count * MemoryLayout<AnnotationLiveStrokeVertex>.stride
        guard byteCount > 0 else { return nil }
        if vertexBufferCapacity < byteCount {
            var capacity = max(4096, vertexBufferCapacity)
            while capacity < byteCount { capacity *= 2 }
            vertexBuffer = device.makeBuffer(length: capacity, options: .storageModeShared)
            vertexBufferCapacity = vertexBuffer == nil ? 0 : capacity
        }
        guard let vertexBuffer else { return nil }
        vertices.withUnsafeBytes { bytes in
            if let source = bytes.baseAddress {
                memcpy(vertexBuffer.contents(), source, byteCount)
            }
        }
        return vertexBuffer
    }

    private func textureForCurrentSize() -> MTLTexture? {
        let width = max(1, Int(drawableSize.width))
        let height = max(1, Int(drawableSize.height))
        if let strokeTexture, strokeTexture.width == width, strokeTexture.height == height {
            return strokeTexture
        }
        let descriptor = MTLTextureDescriptor.texture2DDescriptor(
            pixelFormat: .bgra8Unorm,
            width: width,
            height: height,
            mipmapped: false
        )
        descriptor.storageMode = .private
        descriptor.usage = [.renderTarget, .shaderRead]
        strokeTexture = device.makeTexture(descriptor: descriptor)
        needsClear = true
        return strokeTexture
    }

    private static func configurePremultipliedBlending(_ attachment: MTLRenderPipelineColorAttachmentDescriptor?) {
        attachment?.isBlendingEnabled = true
        attachment?.rgbBlendOperation = .add
        attachment?.alphaBlendOperation = .add
        attachment?.sourceRGBBlendFactor = .one
        attachment?.sourceAlphaBlendFactor = .one
        attachment?.destinationRGBBlendFactor = .oneMinusSourceAlpha
        attachment?.destinationAlphaBlendFactor = .oneMinusSourceAlpha
    }

    private static func rgba(_ color: NSColor) -> SIMD4<Float> {
        let color = color.usingColorSpace(.deviceRGB) ?? color
        return SIMD4(
            Float(color.redComponent),
            Float(color.greenComponent),
            Float(color.blueComponent),
            Float(color.alphaComponent)
        )
    }
}
