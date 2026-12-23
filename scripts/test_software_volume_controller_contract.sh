#!/bin/bash
set -euo pipefail

controller="SnapClick/Core/SoftwareVolumeController.swift"
ring_header="SnapClick/Core/AudioRingBuffer.h"
ring_source="SnapClick/Core/AudioRingBuffer.c"
test -f "$controller"
test -f "$ring_header"
test -f "$ring_source"
test ! -f "SnapClick/Core/AtomicFloat.h"
test ! -f "SnapClick/Core/AtomicFloat.c"

for state in notInstalled installing uninstalling disabled starting active recovering failed; do
    rg -q "case .*${state}|case ${state}" "$controller"
done

rg -q 'var isDriverInstalled: Bool' "$controller"
rg -q 'func install\(\)' "$controller"
rg -q 'func uninstall\(\)' "$controller"
rg -q 'restoreAndStop\(\)' "$controller"
rg -q 'AudioHardwareCreateProcessTap' "$controller"
rg -q 'kAudioHardwarePropertyTranslatePIDToProcessObject' "$controller"
rg -q 'AudioHardwareCreateAggregateDevice' "$controller"
rg -q 'AudioDeviceCreateIOProcIDWithBlock' "$controller"
rg -q 'AudioComponentInstanceNew' "$controller"
rg -q 'kAudioUnitSubType_HALOutput' "$controller"
rg -q 'kAudioOutputUnitProperty_CurrentDevice' "$controller"
rg -q 'kAudioUnitProperty_MaximumFramesPerSlice' "$controller"
rg -q 'SCAudioRingBufferWrite' "$controller"
rg -q 'SCAudioRingBufferRead' "$controller"
rg -q 'SCAudioRingBufferGetGain' "$controller"
rg -q 'flags\.pointee\.remove\(\.unitRenderAction_OutputIsSilence\)' "$controller"
start_output_body=$(sed -n '/private func startOutput(/,/^    }/p' "$controller")
if ! rg -q 'kAudioUnitProperty_StreamFormat' <<<"$start_output_body"; then
    echo "physical output must configure the tap stream format on a HAL AudioUnit" >&2
    exit 1
fi
if ! rg -q 'AudioOutputUnitStart' <<<"$start_output_body"; then
    echo "physical output must start the format-converting HAL AudioUnit" >&2
    exit 1
fi
if rg -q '_ = format|AudioDeviceCreateIOProcIDWithBlock' <<<"$start_output_body"; then
    echo "physical output must use the tap format through HAL sample-rate conversion" >&2
    exit 1
fi
rg -q 'atomic_' "$ring_source"
rg -q 'memset' "$ring_source"
xcrun clang -std=c11 "$ring_source" scripts/test_audio_ring_buffer.c -o /tmp/test_audio_ring_buffer
/tmp/test_audio_ring_buffer
rg -q 'SystemAudioDevice\.setDefaultOutput' "$controller"
rg -q 'SystemAudioDevice\.controlOutputID' "$controller"
rg -q 'addOutputControlListener' "$controller"
rg -q 'restorePhysicalOutput' "$controller"
rg -q 'var isActive: Bool' "$controller"
rg -q 'var isEnabled: Bool' "$controller"
rg -q '@Published private\(set\) var amplificationLevel' "$controller"
rg -q 'amplificationKey' "$controller"
rg -q 'savedAmplification\?\.floatValue \?\? 0\.5' "$controller"
rg -q 'func setAmplificationLevel' "$controller"
rg -Uq '(?s)updateForwarderGain.*effectiveOutputGain\(volume: gain, amplificationLevel: amplificationLevel\)' "$controller"
rg -Uq '(?s)func setGain\(_ gain: Float32\).*min\(max\(gain, 0\), 2\)' "$controller"
rg -q 'limitedAudioSample\(samples\[index\], gain: gain\)' "$controller"
rg -q 'retryLaunchEnablement' "$controller"
rg -Uq '(?s)func prepareForLaunch\(\) async.*await recoverStrandedControlOutput\(\).*await retryLaunchEnablement\(\)' "$controller"
rg -Uq '(?s)recoverStrandedControlOutput\(\) async.*launchRetryDelays.*Task\.sleep.*SystemAudioDevice\.setDefaultOutput.*defaultOutputID' "$controller"
rg -Uq '(?s)retryLaunchEnablement\(\).*for attempt in 0\.\.<.*Task\.sleep.*install\(\).*state == \.active' "$controller"
rg -Uq '(?s)retryLaunchEnablement\(\).*defaults\.bool\(forKey: enabledKey\)' "$controller"
rg -q 'deactivateForSelectedOutput' "$controller"
deactivate_body=$(sed -n '/private func deactivateForSelectedOutput/,/^    }/p' "$controller")
if rg -q 'defaults\.set\(false, forKey: enabledKey\)' <<<"$deactivate_body"; then
    echo "manual output selection must preserve automatic audio compatibility" >&2
    exit 1
fi
if rg -q 'defaultOutputListener = nil' <<<"$deactivate_body"; then
    echo "manual output selection must keep watching for the control output" >&2
    exit 1
fi
rg -Uq '(?s)restartForCurrentOutput.*case \.disabled, \.failed.*current == control.*install\(\)' "$controller"
rg -q 'installDefaultOutputListener' "$controller"
rg -q 'maximizePhysicalHardwareVolume' "$controller"
rg -q 'restorePhysicalHardwareVolumeIfNeeded' "$controller"
rg -q 'setOutputVolume\(1, for: physical\)' "$controller"
rg -Uq '(?s)catch.*shouldRetryAutomaticRecovery.*restoreAndStop\(\).*shouldRetryAutomaticRecovery.*installDefaultOutputListener\(\).*state = \.failed' "$controller"
false_writes=$(rg -c 'defaults\.set\(false, forKey: enabledKey\)' "$controller")
if [[ "$false_writes" -ne 2 ]]; then
    echo "only explicit disable and uninstall may turn off automatic audio compatibility" >&2
    exit 1
fi
if rg -q 'setDefaultInput|defaultInputID|savedInputUID|restoreDefaultInput' "$controller"; then
    echo "software volume must never access the default input device"
    exit 1
fi
rg -q 'deviceListListener' "$controller"
rg -q 'SystemAudioDevice\.addDeviceListListener' "$controller"
rg -q 'handleDeviceListChange' "$controller"
rg -q 'beginPhysicalOutputRecovery' "$controller"
rg -q 'resumeRecoveredPhysicalOutput' "$controller"
rg -Uq '(?s)beginPhysicalOutputRecovery.*state = \.recovering.*forwarder\?\.stop\(\).*SystemAudioDevice\.setDefaultOutput' "$controller"
rg -Uq '(?s)resumeRecoveredPhysicalOutput.*SystemAudioDevice\.setDefaultOutput\(control\).*startForwarding.*state = \.active' "$controller"
rg -Uq '(?s)beginPhysicalOutputRecovery.*defaults\.bool\(forKey: enabledKey\)' "$controller"
if rg -q 'try\? await restartForwardingAfterDisplayChange' "$controller"; then
    echo "display recovery must not swallow forwarding restart failures" >&2
    exit 1
fi
rg -Uq '(?s)restartForwardingAfterDisplayChange.*catch.*beginPhysicalOutputRecovery' "$controller"

echo "software volume controller contract passed"
