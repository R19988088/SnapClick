import CoreAudio

func clampVolume(_ value: Float) -> Float {
    min(1, max(0, value))
}

func amplificationMultiplier(level: Float) -> Float {
    clampVolume(level) * 2
}

func effectiveOutputGain(volume: Float, amplificationLevel: Float) -> Float {
    clampVolume(volume) * amplificationMultiplier(level: amplificationLevel)
}

func limitedAudioSample(_ sample: Float, gain: Float) -> Float {
    min(1, max(-1, sample * gain))
}

func selectPhysicalOutput(
    saved: AudioDeviceID?,
    currentDefault: AudioDeviceID?,
    available: [AudioDeviceID],
    virtual: AudioDeviceID?
) -> AudioDeviceID? {
    let physical = available.filter { $0 != virtual }
    if let saved, physical.contains(saved) {
        return saved
    }
    if let currentDefault, physical.contains(currentDefault) {
        return currentDefault
    }
    return physical.first
}

func restoredOutput(
    saved: AudioDeviceID?,
    available: [AudioDeviceID],
    virtual: AudioDeviceID?
) -> AudioDeviceID? {
    let physical = available.filter { $0 != virtual }
    if let saved, physical.contains(saved) {
        return saved
    }
    return physical.first
}
