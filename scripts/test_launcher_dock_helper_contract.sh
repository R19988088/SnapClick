#!/bin/bash
set -euo pipefail

helper="SnapClickLauncherDock/LauncherDockApp.swift"
delegate="SnapClick/App/AppDelegate.swift"
project="SnapClick.xcodeproj/project.pbxproj"

test -f "$helper"
rg -q 'com\.snapclick\.launcher\.open' "$helper" "$delegate"
rg -q 'applicationShouldHandleReopen' "$helper"
rg -q 'square\.grid\.3x3\.fill' "$helper"
rg -q 'SnapClick Launcher\.app in Embed Launcher Dock App' "$project"
rg -q 'com\.snapclick\.launcher-dock' "$project"
rg -q 'LauncherDockController' "$delegate"
rg -q 'LauncherWindowController\.shared\.toggleFromDock()' "$delegate"
if rg -Fq 'LauncherWindowController.shared.toggle()' "$delegate"; then
    echo "Dock helper requests must use the Dock-specific toggle entry point" >&2
    exit 1
fi
rg -q 'private var generation = 0' "$delegate"
rg -q 'private var lastRequestTime: TimeInterval = 0' "$delegate"
rg -Fq 'guard now - lastRequestTime > 0.25 else { return }' "$delegate"
completion_body="$(sed -n '/NSWorkspace\.shared\.openApplication/,/^    }/p' "$delegate")"
rg -Uq '(?s)guard self\.generation == generation else \{.*if self\.observer == nil \{ app\?\.terminate\(\) \}.*return.*guard self\.observer != nil else' <<<"$completion_body"

window="SnapClick/Modules/Launcher/LauncherWindowController.swift"
rg -Fq 'func toggleFromDock()' "$window"
rg -Fq 'private var isHiding = false' "$window"
rg -Fq 'private var lastExternalCloseTime: TimeInterval = 0' "$window"
rg -Fq 'private let dockCloseSuppressionInterval: TimeInterval = 0.4' "$window"
dock_toggle_body="$(sed -n '/func toggleFromDock()/,/func show(on requestedScreen:/p' "$window")"
rg -Fq 'if isVisible || isHiding {' <<<"$dock_toggle_body"
rg -Fq 'hide()' <<<"$dock_toggle_body"
rg -Fq 'now - lastExternalCloseTime < dockCloseSuppressionInterval' <<<"$dock_toggle_body"
if rg -q 'pendingDock|reopenAfterHide|showAfterHide' "$window"; then
    echo "a Dock request received while the same external click is closing the panel must remain closed" >&2
    exit 1
fi
hide_body="$(sed -n '/func hide(/,/private func makePanel/p' "$window")"
rg -Fq 'guard !isHiding' <<<"$hide_body"
rg -Fq 'isHiding = true' <<<"$hide_body"
rg -Fq 'self.isHiding = false' <<<"$hide_body"
rg -Fq 'func hideFromExternalClick()' "$window"
outside_monitor_body="$(sed -n '/private func installOutsideClickMonitor/,/private func scheduleOutsideClickMonitor/p' "$window")"
rg -Fq 'hideFromExternalClick()' <<<"$outside_monitor_body"

echo "Launcher Dock helper contracts passed"
