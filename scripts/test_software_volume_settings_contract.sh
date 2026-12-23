#!/bin/bash
set -euo pipefail

ui="SnapClick/UI/MainWindow.swift"

rg -q 'case audio *= *"audio"' "$ui"
rg -q 'case \.audio: *return "音频"\.localized' "$ui"
rg -q 'case \.audio: *return "speaker\.wave\.3"' "$ui"
rg -Uq '(?s)case \.audio:.*AudioSettingsView\(\)' "$ui"
rg -q 'private struct AudioSettingsView: View' "$ui"
rg -q '音频兼容输出' "$ui"
rg -q '音量放大' "$ui"
rg -q 'audioController\.setAmplificationLevel' "$ui"
rg -q 'Slider\(value: amplification, in: 0\.\.\.1, step: 0\.01\)' "$ui"
rg -q 'onReceive\(audioController\.\$state\)' "$ui"
rg -q 'case \.failed' "$ui"
rg -q '等待切回' "$ui"
rg -q '异常' "$ui"
rg -q 'controller\.isSupported' "$ui"
rg -q '需要 macOS 14\.2 或更高版本' "$ui"
rg -q '\.font\(\.system\(size: 12\.5\)\)' "$ui"
rg -q '\.foregroundStyle\(\.secondary\)' "$ui"
rg -q '\.disabled\(isBusy \|\| !controller\.isSupported\)' "$ui"
rg -q '启用' "$ui"
rg -q '停用' "$ui"
rg -q 'controller\.isEnabled' "$ui"
rg -Uq '(?s)if audioController\.isEnabled.*audioController\.disable\(\).*else.*audioController\.install\(\)' "$ui"
other_body=$(sed -n '/private struct OtherSettingsView/,/private struct SoftwareVolumeRow/p' "$ui" | sed '$d')
if rg -q 'SoftwareVolumeRow' <<<"$other_body"; then
    echo "audio compatibility settings must live in the audio category" >&2
    exit 1
fi

echo "software volume settings contract passed"
