#!/bin/bash
set -euo pipefail

source_file="SnapClick/Core/InputSourceController.swift"
delegate_file="SnapClick/App/AppDelegate.swift"

rg -q 'struct RestartableInputMethod' "$source_file"
rg -q 'currentRestartableInputMethod' "$source_file"
rg -q 'isRestartingInputMethod' "$source_file"
rg -q 'restartCurrentInputMethod' "$source_file"
rg -q 'kTISPropertyBundleID' "$source_file"
rg -q 'Library/Input Methods' "$source_file"
rg -q 'runningApplications\(' "$source_file"
rg -q 'withBundleIdentifier:' "$source_file"
rg -q 'WeTypeRelaunch' "$source_file"
rg -q 'isExecutableFile' "$source_file"
rg -q 'process\.executableURL = relauncherURL' "$source_file"
wetype_body="$(sed -n '/if inputMethod\.bundleID == "com\.tencent\.inputmethod\.wetype"/,/^            return/p' "$source_file")"
rg -q 'reopenInputMethod\(inputMethod' <<<"$wetype_body"
rg -q 'openApplication\(' "$source_file"
rg -q 'private static func runningThirdPartyInputMethod\(\)' "$source_file"
rg -q 'NSWorkspace\.shared\.runningApplications' "$source_file"
running_body="$(sed -n '/private static func runningThirdPartyInputMethod()/,/^    private static func inputSource/p' "$source_file")"
rg -Uq '(?s)first\(where:.*com\.tencent\.inputmethod\.wetype.*\).*\?\?.*first' <<<"$running_body"
restart_body="$(sed -n '/func restartCurrentInputMethod/,/^    private func reopenInputMethod/p' "$source_file")"
rg -Uq '(?s)currentThirdPartyInputMethod\(\).*\?\?.*runningThirdPartyInputMethod\(\)' <<<"$restart_body"
rg -q 'func restartCurrentInputMethod\(\)' "$source_file"
rg -q 'func restartCurrentInputMethod\(preferWeType: Bool\)' "$source_file"
rg -q 'restartCurrentInputMethod\(preferWeType: true\)' "$delegate_file"
if rg -q 'imklaunchagent' "$source_file"; then
    echo "SnapClick must not terminate the shared InputMethodKit launch agent" >&2
    exit 1
fi

echo "input method restart contract passed"
