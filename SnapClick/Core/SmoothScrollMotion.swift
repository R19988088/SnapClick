import Foundation

struct SmoothScrollMotion {
    private struct Axis {
        var position = 0.0
        var velocity = 0.0
        var target = 0.0
        var isSettled: Bool { abs(target - position) < 0.025 && abs(velocity) < 0.05 }

        mutating func add(_ distance: Double, response: Double, directionChanged: Bool) {
            guard distance != 0 else { return }
            if directionChanged {
                target = position + distance
                return
            }
            let wasSettled = isSettled
            target += distance
            if wasSettled { velocity = (2 / max(0.01, response)) * (target - position) * 0.35 }
        }

        mutating func advance(dt: Double, response: Double) -> Double {
            let omega = 2 / max(0.01, response)
            let displacement = position - target
            let coefficient = velocity + omega * displacement
            let decay = exp(-omega * dt)
            let previous = position
            position = target + (displacement + coefficient * dt) * decay
            velocity = (velocity - omega * coefficient * dt) * decay
            return position - previous
        }
    }

    private var horizontal = Axis()
    private var vertical = Axis()
    private var response = 0.18
    var isActive: Bool { !horizontal.isSettled || !vertical.isSettled }

    mutating func add(x: Double, y: Double, response: Double, directionChanged: Bool = false) {
        self.response = response
        horizontal.add(x, response: response, directionChanged: directionChanged)
        vertical.add(y, response: response, directionChanged: directionChanged)
    }

    mutating func advance(frameInterval: Double) -> (x: Double, y: Double) {
        guard isActive else { return (0, 0) }
        let dt = min(1 / 30.0, max(1 / 240.0, frameInterval))
        return (horizontal.advance(dt: dt, response: response), vertical.advance(dt: dt, response: response))
    }

    mutating func reset() { self = SmoothScrollMotion() }

}

struct SmoothScrollRate {
    private var rate = 0.0
    private var lastTimestamp: Double?
    private var lastDirection = 0.0

    mutating func update(ticks: Double, direction: Double, at time: Double) -> (rate: Double, directionChanged: Bool) {
        let reversed = lastDirection != 0 && direction != lastDirection
        defer { lastTimestamp = time; lastDirection = direction }
        guard !reversed, let previous = lastTimestamp, time > previous, time - previous < 0.22 else {
            rate = 0
            return (0, reversed)
        }
        let dt = min(0.22, max(1 / 240.0, time - previous))
        let instantaneous = abs(ticks) / dt
        rate = rate == 0 ? instantaneous : rate + (instantaneous - rate) * (1 - exp(-dt / 0.055))
        return (rate, reversed)
    }

    static func gain(rate: Double, acceleration: Double) -> Double {
        let t = min(1, max(0, (rate - 10) / 40))
        return 1 + max(0, acceleration) * t * t * (3 - 2 * t)
    }
}

struct SmoothScrollPixels {
    private var remainder = 0.0
    private var legacyRemainder: Int64 = 0

    mutating func consume(_ delta: Double, finishing: Bool) -> (pixels: Int32, lines: Int64) {
        remainder += delta
        let integral = remainder.rounded(finishing ? .toNearestOrAwayFromZero : .towardZero)
        let pixels = Int32(clamping: Int64(integral))
        remainder -= Double(pixels)
        legacyRemainder += Int64(pixels)
        let lines = legacyRemainder / 10
        legacyRemainder %= 10
        return (pixels, lines)
    }
}
