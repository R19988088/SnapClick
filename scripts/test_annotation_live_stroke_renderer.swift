import CoreGraphics
import Foundation

@main
enum AnnotationLiveStrokeRendererTest {
    static func main() {
        checkFixedSegmentGeometry()
        checkFirstPaintIsolation()
        checkBoundedBatchCoalescing()
        checkGenerationReplacement()
        print("AnnotationLiveStrokeRenderer tests passed")
    }

    private static func checkFixedSegmentGeometry() {
        let dot = AnnotationLiveStrokeSegment(
            start: CGPoint(x: 10, y: 20),
            end: CGPoint(x: 10, y: 20),
            startWidth: 8,
            endWidth: 8
        )
        expect(dot.vertices(scale: 2).count == 6, "a dot must use one fixed-size quad")
        expect(dot.pixelBounds(scale: 2) == CGRect(x: 11, y: 31, width: 18, height: 18), "dot bounds must include antialias padding")

        let line = AnnotationLiveStrokeSegment(
            start: CGPoint(x: 2, y: 3),
            end: CGPoint(x: 12, y: 8),
            startWidth: 4,
            endWidth: 10
        )
        expect(line.vertices(scale: 1).count == 6, "each appended line segment must keep constant vertex work")
        expect(line.pixelBounds(scale: 1) == CGRect(x: -4, y: -3, width: 22, height: 17), "line bounds must cover both variable-width endpoints")
    }

    private static func checkFirstPaintIsolation() {
        var queue = AnnotationLiveStrokeBatchQueue()
        expect(
            queue.enqueue(segments(1), generation: 1, isolated: true, replacingPending: true),
            "the first point must start the consumer immediately"
        )
        expect(
            !queue.enqueue(segments(1), generation: 1),
            "later samples must reuse the active consumer"
        )
        let first = queue.takeNext()
        expect(first?.segments.count == 1, "the first point must present before bulk batching")
        let second = queue.takeNext()
        expect(second?.segments.count == 1, "the second point must remain queued for the next present")
    }

    private static func checkBoundedBatchCoalescing() {
        var queue = AnnotationLiveStrokeBatchQueue()
        var consumerStarts = 0
        for _ in 0..<10_000 {
            if queue.enqueue(segments(1), generation: 7) {
                consumerStarts += 1
            }
        }
        expect(consumerStarts == 1, "a rapid stroke must schedule only one consumer pipeline")

        let first = queue.takeNext()
        expect(first?.segments.count == 64, "one GPU batch must merge at most 64 input events")
        var consumedEvents = 64
        while let batch = queue.takeNext() {
            expect(batch.segments.count <= 64, "every GPU batch must stay bounded")
            consumedEvents += batch.segments.count
        }
        expect(consumedEvents == 10_000, "bounded draining must preserve every stroke segment")
        expect(
            queue.enqueue(segments(1), generation: 8),
            "the consumer must restart after the queue becomes idle"
        )
    }

    private static func checkGenerationReplacement() {
        var queue = AnnotationLiveStrokeBatchQueue()
        _ = queue.enqueue(segments(3), generation: 1)
        _ = queue.enqueue(
            segments(1),
            generation: 2,
            isolated: true,
            replacingPending: true
        )
        let batch = queue.takeNext()
        expect(batch?.generation == 2, "a new stroke must discard queued vertices from the old generation")
        expect(batch?.segments.count == 1, "a new stroke must start from only its first point")
    }

    private static func segments(_ count: Int) -> [AnnotationLiveStrokeSegment] {
        let segment = AnnotationLiveStrokeSegment(
            start: .zero,
            end: .zero,
            startWidth: 1,
            endWidth: 1
        )
        return Array(repeating: segment, count: count)
    }

    private static func expect(_ condition: @autoclosure () -> Bool, _ message: String) {
        guard condition() else {
            fputs("FAIL: \(message)\n", stderr)
            exit(1)
        }
    }
}
