import CoreAudio
import Foundation

private func expect(_ condition: @autoclosure () -> Bool, _ message: String) {
    guard condition() else { fatalError(message) }
}

@main
private enum SoftwareVolumePolicyTests {
    static func main() {
        expect(clampVolume(-0.2) == 0, "negative volume clamps to zero")
        expect(clampVolume(0.4) == 0.4, "in-range volume is unchanged")
        expect(clampVolume(1.2) == 1, "volume above one clamps to one")
        expect(amplificationMultiplier(level: 0) == 0, "zero amplification is silent")
        expect(amplificationMultiplier(level: 0.5) == 1, "50 percent is unity gain")
        expect(amplificationMultiplier(level: 1) == 2, "100 percent is double amplitude")
        expect(
            effectiveOutputGain(volume: 0.5, amplificationLevel: 1) == 1,
            "half volume at full amplification is unity"
        )
        expect(limitedAudioSample(0.75, gain: 2) == 1, "positive samples are limited")
        expect(limitedAudioSample(-0.75, gain: 2) == -1, "negative samples are limited")

        let virtual = AudioDeviceID(99)
        expect(
            selectPhysicalOutput(
                saved: AudioDeviceID(7),
                currentDefault: virtual,
                available: [virtual, AudioDeviceID(8)],
                virtual: virtual
            ) == AudioDeviceID(8),
            "virtual output is never its own destination"
        )
        expect(
            selectPhysicalOutput(
                saved: AudioDeviceID(7),
                currentDefault: AudioDeviceID(8),
                available: [AudioDeviceID(7), AudioDeviceID(8)],
                virtual: virtual
            ) == AudioDeviceID(7),
            "saved output is preferred while active"
        )
        expect(
            restoredOutput(
                saved: AudioDeviceID(7),
                available: [AudioDeviceID(7), AudioDeviceID(8)],
                virtual: virtual
            ) == AudioDeviceID(7),
            "saved physical output is restored"
        )
        expect(
            restoredOutput(
                saved: virtual,
                available: [virtual, AudioDeviceID(8)],
                virtual: virtual
            ) == AudioDeviceID(8),
            "virtual output is never restored"
        )

        print("software volume policy tests passed")
    }
}
