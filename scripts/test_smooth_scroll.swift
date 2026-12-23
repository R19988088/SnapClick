import Foundation

@main
enum SmoothScrollCheck {
    static func main() {
        // MouseSR 1.0.7 arm64: spring input 0x10000737c, integration 0x100007420.
        var motion = SmoothScrollMotion()
        motion.add(x: 0, y: 22, response: 0.18)
        let first = motion.advance(frameInterval: 1 / 120.0).y
        assert(abs(first - 0.7385950136475152) < 0.000001, "Reference startup response")
        var positions: [Double] = []
        for fps in [60.0, 120.0, 144.0] {
            var spring = SmoothScrollMotion()
            spring.add(x: 0, y: 22, response: 0.18)
            var total = 0.0
            for _ in 0..<Int(fps / 2) { total += spring.advance(frameInterval: 1 / fps).y }
            positions.append(total)
        }
        assert(positions.max()! - positions.min()! < 0.000001, "Response must be independent of refresh rate")
        var uninterrupted = motion
        motion.add(x: 0, y: 22, response: 0.18)
        let next = motion.advance(frameInterval: 1 / 120.0).y
        let baseline = uninterrupted.advance(frameInterval: 1 / 120.0).y
        assert(next > baseline && next - baseline < 0.1, "New input changes target, not velocity")
        motion.add(x: 0, y: -22, response: 0.18, directionChanged: true)
        var reversed = 0.0
        for _ in 0..<240 { reversed += motion.advance(frameInterval: 1 / 120.0).y }
        assert(abs(reversed + 22) < 0.025 && !motion.isActive, "Reversal replaces old target and settles")
        motion.reset()
        assert(!motion.isActive && motion.advance(frameInterval: 1 / 120.0).y == 0)
        var rate = SmoothScrollRate()
        assert(rate.update(ticks: 1, direction: 1, at: 1).rate == 0)
        let fast = rate.update(ticks: 1, direction: 1, at: 1.02)
        assert(abs(fast.rate - 50) < 0.000001)
        assert(abs(SmoothScrollRate.gain(rate: fast.rate, acceleration: 0.7) - 1.7) < 0.000001)
        let slower = rate.update(ticks: 1, direction: 1, at: 1.06)
        assert(slower.rate > 25 && slower.rate < 50, "Wheel frequency must be filtered")
        assert(rate.update(ticks: 1, direction: -1, at: 1.08).directionChanged)
        assert(rate.update(ticks: 1, direction: -1, at: 2).rate == 0, "Pause resets acceleration")
        assert(SmoothScrollRate.gain(rate: 10, acceleration: 0.7) == 1)
        assert(abs(SmoothScrollRate.gain(rate: 30, acceleration: 0.7) - 1.35) < 0.000001)
        var small = SmoothScrollMotion()
        var pixels = SmoothScrollPixels()
        small.add(x: 0, y: 1, response: 0.18)
        var totalPixels: Int32 = 0
        for _ in 0..<240 {
            let delta = small.advance(frameInterval: 1 / 120.0)
            totalPixels += pixels.consume(delta.y, finishing: !small.isActive).pixels
        }
        assert(totalPixels == 1, "A minimum-distance notch must not disappear")
        pixels = SmoothScrollPixels()
        for step in 1...10 {
            let output = pixels.consume(1, finishing: false)
            assert(output.pixels == 1 && output.lines == (step == 10 ? 1 : 0), "Legacy lines accumulate independently")
        }
        print("PASS: reference startup, continuity, refresh rates, reversal, settling and acceleration")
    }
}
