#!/bin/bash
set -euo pipefail

controller="SnapClick/Core/SoftwareVolumeController.swift"
project="SnapClick.xcodeproj/project.pbxproj"

test -f "$controller"
test -f SnapClick/Core/SystemAudioDevice.swift
test -f SnapClick/Core/SoftwareVolumePolicy.swift
test -f SnapClick/Core/AudioRingBuffer.c
test -f SnapClick/SnapClick-Bridging-Header.h
test -f SnapClick/UI/VolumeMenuItemView.swift
test -f scripts/build_audio_driver.sh

rg -q 'launchRetryDelays: \[UInt64\] = \[0, 1, 2, 4, 8, 8\]' "$controller"
rg -q 'retryLaunchEnablement\(\)' "$controller"
rg -q 'SoftwareVolumeController\.shared\.prepareForLaunch\(\)' SnapClick/App/AppDelegate.swift
rg -q 'SoftwareVolumeController\.shared\.restoreAndStop\(\)' SnapClick/App/AppDelegate.swift
rg -q 'SoftwareVolumeController\.shared\.handleMediaKey' SnapClick/Core/HotkeyManager.swift
rg -q 'Build SnapClick Audio Driver' "$project"
rg -q 'SWIFT_OBJC_BRIDGING_HEADER' "$project"

echo "Audio compatibility integration contract passed"
