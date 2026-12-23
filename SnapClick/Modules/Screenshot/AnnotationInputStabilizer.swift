import CoreGraphics
import Foundation

struct AnnotationInputSample {
    var point: CGPoint
    var pressure: CGFloat
    var timestamp: TimeInterval

    func withPressure(_ pressure: CGFloat) -> AnnotationInputSample {
        AnnotationInputSample(point: point, pressure: pressure, timestamp: timestamp)
    }
}

enum AnnotationPressureCurve: Equatable {
    case identity
    case standard

    func map(_ value: UInt16) -> UInt16 {
        guard self == .standard, value > 0, value < 65535 else { return value }
        let x = Double(value) / 65535
        let rise = pow(x, 0.92)
        let fall = 4.24 * pow(1 - x, 1.19)
        return UInt16((rise / (rise + fall) * 65535).rounded())
    }
}

struct AnnotationStabilizerConfiguration: Equatable {
    var coordinateWindow: Int
    var pressureWindow: Int
    var maximumPressure: CGFloat
    var deadZone: CGFloat
    var pressureCurve: AnnotationPressureCurve

    init(
        coordinateWindow: Int = 8,
        pressureWindow: Int = 5,
        maximumPressure: CGFloat,
        deadZone: CGFloat,
        pressureCurve: AnnotationPressureCurve = .standard
    ) {
        self.coordinateWindow = coordinateWindow
        self.pressureWindow = pressureWindow
        self.maximumPressure = maximumPressure
        self.deadZone = deadZone
        self.pressureCurve = pressureCurve
    }

    var clamped: AnnotationStabilizerConfiguration {
        var value = self
        value.coordinateWindow = max(1, min(coordinateWindow, 8))
        value.pressureWindow = max(1, min(pressureWindow, 8))
        value.maximumPressure = max(0.001, min(maximumPressure, 1))
        value.deadZone = max(0, min(deadZone, max(0, value.maximumPressure - 1 / 65535)))
        return value
    }
}

struct AnnotationInputSamples {
    private var storage: (
        AnnotationInputSample?, AnnotationInputSample?, AnnotationInputSample?, AnnotationInputSample?,
        AnnotationInputSample?, AnnotationInputSample?, AnnotationInputSample?, AnnotationInputSample?
    ) = (nil, nil, nil, nil, nil, nil, nil, nil)
    private(set) var count = 0

    subscript(index: Int) -> AnnotationInputSample {
        precondition(index >= 0 && index < count)
        switch index {
        case 0: return storage.0!
        case 1: return storage.1!
        case 2: return storage.2!
        case 3: return storage.3!
        case 4: return storage.4!
        case 5: return storage.5!
        case 6: return storage.6!
        default: return storage.7!
        }
    }

    mutating func append(_ sample: AnnotationInputSample) {
        precondition(count < 8)
        switch count {
        case 0: storage.0 = sample
        case 1: storage.1 = sample
        case 2: storage.2 = sample
        case 3: storage.3 = sample
        case 4: storage.4 = sample
        case 5: storage.5 = sample
        case 6: storage.6 = sample
        default: storage.7 = sample
        }
        count += 1
    }

    mutating func append(contentsOf other: AnnotationInputSamples) {
        for index in 0..<other.count { append(other[index]) }
    }
}

private struct AnnotationFilter8 {
    private var history = Array(repeating: 0, count: 8)
    private var index = 0
    private var count = 0

    mutating func clear() {
        index = 0
        count = 0
    }

    mutating func apply(_ input: Int, window: Int) -> Int {
        var sum = input
        var used = 1
        let previousCount = min(max(1, min(window, 8)) - 1, count)
        for offset in 0..<previousCount {
            sum += history[(index - offset - 1 + 8) & 7]
            used += 1
        }
        let output = (sum + used - 1) / used
        history[index] = input
        index = (index + 1) & 7
        count = min(count + 1, 8)
        return output
    }
}

private struct AnnotationCurveNode {
    var x: Int
    var y: Int
    var pressure: Int
    var sample: AnnotationInputSample
}

struct AnnotationInputStabilizer {
    private var configuration: AnnotationStabilizerConfiguration?
    private var xFilter = AnnotationFilter8()
    private var yFilter = AnnotationFilter8()
    private var pressureFilter = AnnotationFilter8()
    private var lastRawSample: AnnotationInputSample?
    private var lastEmittedNode: AnnotationCurveNode?

    mutating func begin(
        _ sample: AnnotationInputSample,
        configuration: AnnotationStabilizerConfiguration
    ) -> AnnotationInputSamples {
        cancel()
        self.configuration = configuration.clamped
        lastRawSample = sample
        let node = filteredNode(sample)
        lastEmittedNode = node
        var result = AnnotationInputSamples()
        result.append(node.sample)
        return result
    }

    mutating func append(_ sample: AnnotationInputSample) -> AnnotationInputSamples {
        guard configuration != nil else { return AnnotationInputSamples() }
        lastRawSample = sample
        let node = filteredNode(sample)
        if let lastEmittedNode,
           node.x == lastEmittedNode.x,
           node.y == lastEmittedNode.y,
           node.pressure == lastEmittedNode.pressure {
            return AnnotationInputSamples()
        }
        lastEmittedNode = node
        var result = AnnotationInputSamples()
        result.append(node.sample)
        return result
    }

    mutating func finish(at sample: AnnotationInputSample?) -> AnnotationInputSamples {
        guard configuration != nil else { return AnnotationInputSamples() }
        var result = AnnotationInputSamples()
        if let sample, !isSameRawSample(sample, lastRawSample) {
            result.append(contentsOf: append(sample))
        }
        if let lastRawSample, configuration!.coordinateWindow > 1, result.count <= 4 {
            result.append(contentsOf: append(lastRawSample.withPressure(0)))
        }
        cancel()
        return result
    }

    mutating func cancel() {
        configuration = nil
        xFilter.clear()
        yFilter.clear()
        pressureFilter.clear()
        lastRawSample = nil
        lastEmittedNode = nil
    }

    private mutating func filteredNode(_ sample: AnnotationInputSample) -> AnnotationCurveNode {
        let configuration = configuration!
        let maximum16 = max(1, Int((configuration.maximumPressure * 65535).rounded()))
        let deadZone16 = min(maximum16 - 1, Int((configuration.deadZone * 65535).rounded()))
        let raw16 = min(maximum16, max(0, Int((sample.pressure * 65535).rounded())))
        let mapped16 = raw16 <= deadZone16
            ? 0
            : min(65535, (raw16 - deadZone16) * 65535 / max(1, maximum16 - deadZone16))
        let curved16 = Int(configuration.pressureCurve.map(UInt16(mapped16)))
        let pressure16 = pressureFilter.apply(curved16, window: configuration.pressureWindow)
        let x = xFilter.apply(Int((sample.point.x * 256).rounded()), window: configuration.coordinateWindow)
        let y = yFilter.apply(Int((sample.point.y * 256).rounded()), window: configuration.coordinateWindow)
        var filtered = sample
        filtered.point = CGPoint(x: CGFloat(x) / 256, y: CGFloat(y) / 256)
        filtered.pressure = CGFloat(pressure16) / 65535
        return AnnotationCurveNode(x: x, y: y, pressure: pressure16, sample: filtered)
    }

    private func isSameRawSample(_ lhs: AnnotationInputSample, _ rhs: AnnotationInputSample?) -> Bool {
        guard let rhs else { return false }
        return lhs.point == rhs.point
            && lhs.pressure == rhs.pressure
            && lhs.timestamp == rhs.timestamp
    }
}
