#!/bin/bash
set -euo pipefail

app_delegate="SnapClick/App/AppDelegate.swift"
permission_manager="SnapClick/Core/PermissionManager.swift"
launcher_window="SnapClick/Modules/Launcher/LauncherWindowController.swift"
launcher_trigger="SnapClick/Modules/Launcher/LauncherTriggerController.swift"

if sed -n '/func applicationDidFinishLaunching/,/func applicationWillTerminate/p' "$app_delegate" | rg -q 'LauncherStore\.shared\.start\(\)'; then
    echo "launcher application scan must be lazy" >&2
    exit 1
fi
rg -q 'LauncherStore\.shared\.start\(\)' "$launcher_window"
rg -Uq '(?s)func start\(\).*LauncherStore\.shared\.start\(\)' "$launcher_trigger"
if sed -n '/func start()/,/func stop()/p' SnapClick/Modules/Launcher/LauncherStore.swift | rg -q 'scan\(\)'; then
    echo "launcher startup must restore its cached index without starting a full application scan" >&2
    exit 1
fi
rg -q 'cachedApps' SnapClick/Modules/Launcher/LauncherStore.swift
rg -q 'scheduleRefreshAfterDismissal' "$launcher_window"
show_body="$(sed -n '/func show(on requestedScreen:/,/func hide()/p' "$launcher_window")"
if rg -q 'scan\(\)' <<<"$show_body"; then
    echo "launcher show path must use cached apps and defer full scans" >&2
    exit 1
fi
rg -q 'Task \{ @MainActor in LauncherStore.shared.scan\(\) \}' "$launcher_window"
rg -q 'func prewarm\(\)' "$launcher_window"
rg -Uq '(?s)func prewarm\(\).*guard panel == nil else \{ return \}.*panel = makePanel\(\)' "$launcher_window"
rg -Uq '(?s)func start\(\).*LauncherStore\.shared\.start\(\).*LauncherWindowController\.shared\.prewarm\(\)' "$launcher_trigger"
show_body="$(sed -n '/func show(on requestedScreen:/,/func hide()/p' "$launcher_window")"
rg -Uq '(?s)if !NSApp\.isActive \{.*NSApp\.activate\(ignoringOtherApps: true\).*\}' <<< "$show_body"
corner_timer_body="$(sed -n '/private func startCornerMonitor/,/private func pollCorners/p' "$launcher_trigger")"
if rg -q 'Task *\{' <<<"$corner_timer_body"; then
    echo "launcher corner timer must not enqueue a main-actor task on every poll" >&2
    exit 1
fi
rg -q 'MainActor\.assumeIsolated' <<<"$corner_timer_body"
if sed -n '/private init\(\)/,/^    }/p' "$permission_manager" | rg -q 'resetStalePermissionRecordsIfNeeded'; then
    echo "permission initialization must not synchronously invoke tccutil" >&2
    exit 1
fi
rg -Uq '(?s)Task.*sleep.*SoftwareVolumeController\.shared\.prepareForLaunch\(\)' "$app_delegate"
rg -q 'beginActivity' "$app_delegate"
rg -q 'userInitiatedAllowingIdleSystemSleep' "$app_delegate"
rg -q 'endActivity' "$app_delegate"

echo "Startup performance contracts passed"
