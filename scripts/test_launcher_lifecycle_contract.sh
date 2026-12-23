#!/bin/bash
set -euo pipefail

trigger="SnapClick/Modules/Launcher/LauncherTriggerController.swift"
delegate="SnapClick/App/AppDelegate.swift"

start_body="$(sed -n '/    func start()/,/    func stop(/p' "$trigger")"
if rg -Fq 'stop(restoreSystemGesture: false)' <<<"$start_body"; then
    echo "launcher setting refresh must not synchronously stop the multitouch monitor"
    exit 1
fi

rg -Fq 'private func stopRuntimeTriggers' "$trigger"
rg -Fq 'multitouch?.setEnabled(false)' "$trigger"
rg -Fq 'monitor.setEnabled(true)' "$trigger"
rg -Fq 'func shutdown()' "$trigger"
rg -Fq 'LauncherTriggerController.shared.shutdown()' "$delegate"

monitor_body="$(sed -n '/private final class LauncherMultitouchMonitor/,/^}/p' "$trigger")"
rg -Fq 'func setEnabled(_ enabled: Bool)' <<<"$monitor_body"
rg -Fq 'func shutdown()' <<<"$monitor_body"
rg -Fq 'private var hasShutdown = false' <<<"$monitor_body"

runtime_start_body="$(sed -n '/    func start() {/,/    func setEnabled(/p' "$trigger")"
if rg -q 'MTDeviceStop|MTUnregisterContactFrameCallback|dlclose' <<<"$runtime_start_body"; then
    echo "launcher setting refresh must not tear down multitouch devices or unload their library"
    exit 1
fi

shutdown_body="$(sed -n '/    func shutdown() {/,/    fileprivate func process/p' "$trigger")"
rg -Uq '(?s)guard !hasShutdown else \{.*lock\.unlock\(\).*return.*\}' <<<"$shutdown_body"
rg -Fq 'consumptionEnabled = false' <<<"$shutdown_body"
if rg -q 'MTDeviceStop|MTUnregisterContactFrameCallback|dlclose' "$trigger"; then
    echo "launcher must never tear down private multitouch resources while the process is alive"
    exit 1
fi

echo "Launcher multitouch lifecycle contracts passed"
