#!/bin/bash
set -euo pipefail

ui="SnapClick/UI/MainWindow.swift"
input_ui="SnapClick/UI/InputSourceSettingsView.swift"
localization="SnapClick/Core/AppSettings.swift"

rg -q 'InputMethodRestartRow' "$input_ui"
rg -q 'currentRestartableInputMethod' "$input_ui"
rg -q 'restartCurrentInputMethod' "$input_ui"
rg -q 'isRestartingInputMethod' "$input_ui"
rg -q '重启输入法' "$input_ui"
other_body="$(sed -n '/private struct OtherSettingsView/,/private struct SoftwareVolumeRow/p' "$ui")"
if rg -q 'InputMethodRestartRow|currentRestartableInputMethod|重启输入法' <<<"$other_body"; then
    echo "input method restart controls must not remain in Other settings" >&2
    exit 1
fi
rg -q '"重启输入法"' "$localization"
rg -q '"当前输入法"' "$localization"

echo "input method restart UI contract passed"
