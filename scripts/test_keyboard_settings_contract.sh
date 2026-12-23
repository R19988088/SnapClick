#!/usr/bin/env bash
set -euo pipefail

controller="SnapClick/Core/ExternalFunctionKeyController.swift"
policy="SnapClick/Core/ExternalFunctionKeyPolicy.swift"
settings="SnapClick/Core/AppSettings.swift"
delegate="SnapClick/App/AppDelegate.swift"
ui="SnapClick/UI/MainWindow.swift"
keyboard_ui="SnapClick/UI/KeyboardSettingsView.swift"
project="SnapClick.xcodeproj/project.pbxproj"

rg -Fq 'IOHIDEventSystemClientCopyServices' "$controller"
rg -Fq 'IOHIDServiceClientConformsTo' "$controller"
rg -Fq 'kIOHIDBuiltInKey' "$controller"
rg -Fq 'kIOHIDTransportKey' "$controller"
rg -Fq 'IOHIDServiceClientCopyProperty' "$controller"
rg -Fq 'IOHIDServiceClientSetProperty' "$controller"
rg -Fq 'kIOHIDUserKeyUsageMapKey' "$controller"
rg -Fq 'IOHIDManagerRegisterDeviceMatchingCallback' "$controller"
rg -Fq 'IOHIDManagerRegisterDeviceRemovalCallback' "$controller"
rg -Fq 'externalFunctionKeyDeviceMatched' "$controller"
rg -Fq 'externalFunctionKeyDeviceRemoved' "$controller"
rg -Fq 'IOHIDManagerScheduleWithRunLoop' "$controller"
rg -Fq 'IOHIDManagerOpen' "$controller"
rg -Fq 'IOHIDManagerClose' "$controller"
rg -Fq '@AppStorage("externalFunctionKeysUseStandard")' "$settings"
rg -Fq 'externalFunctionKeysUseStandardDidChange' "$settings"
rg -Fq 'private let externalFunctionKeyController = ExternalFunctionKeyController.shared' "$delegate"
rg -Fq 'externalFunctionKeyController.start()' "$delegate"
rg -Fq 'externalFunctionKeyController.stop()' "$delegate"
rg -Fq 'externalFunctionKeyController.reconcileAfterWake()' "$delegate"
rg -Fq 'externalFunctionKeyController.noteTopologyChange(.settingChanged)' "$delegate"
rg -Fq 'reconcileExternalFunctionKeysAfterDisplayChange' "$delegate"
rg -Fq 'NSApplication.didChangeScreenParametersNotification' "$delegate"
rg -Fq 'NSWorkspace.didWakeNotification' "$delegate"
rg -Fq 'ExternalFunctionKeyReconciliationWindow' "$policy"
rg -Fq 'ExternalFunctionKeyServiceGenerationState' "$controller"
rg -Fq 'IOHIDServiceClientGetRegistryID' "$controller"
rg -Fq 'pendingServiceCount' "$controller"
rg -Fq 'scheduleVerificationReadback' "$controller"
if rg -Fq 'scheduleReloadOnce' "$controller"; then
    echo 'removal must not replace the reconnect window with one reload' >&2
    exit 1
fi
if rg -Fq 'mappingReadMisses' "$controller"; then
    echo 'readiness must be isolated by service registry ID' >&2
    exit 1
fi

services_body="$(sed -n '/private func externalKeyboardServices/,/private func mappings/p' "$controller")"
rg -Fq 'return services.filter(isExternalKeyboard)' <<<"$services_body"
external_body="$(sed -n '/private func isExternalKeyboard/,/private func mappings/p' "$controller")"
rg -Fq 'kIOHIDBuiltInKey' <<<"$external_body"
rg -Fq 'kIOHIDTransportKey' <<<"$external_body"
rg -Fq 'normalizedTransport == "usb"' <<<"$external_body"
rg -Fq 'normalizedTransport.hasPrefix("bluetooth")' <<<"$external_body"

rg -Fq 'case keyboard    = "keyboard"' "$ui"
rg -Fq 'case .keyboard:    return "键盘".localized' "$ui"
rg -Uq 'case \.keyboard:\n\s+KeyboardSettingsView\(\)' "$ui"
rg -Fq 'SectionLabel(title: "键盘功能".localized' "$keyboard_ui"
rg -Fq 'ToggleRow(' "$keyboard_ui"
rg -Fq 'title: "将 F1、F2 等键用作标准功能键".localized' "$keyboard_ui"
rg -Fq 'isOn: $settings.externalFunctionKeysUseStandard' "$keyboard_ui"
rg -Fq '仅应用于外接键盘；Mac 内建键盘继续遵循 macOS 系统设置。' "$keyboard_ui"
rg -Fq 'title: "Del 删除到废纸篓".localized' "$keyboard_ui"
rg -Fq 'isOn: $settings.finderDeleteToTrashEnabled' "$keyboard_ui"

other_body="$(sed -n '/private struct OtherSettingsView/,/private struct SoftwareVolumeRow/p' "$ui")"
if rg -Fq 'finderDeleteToTrashEnabled' <<<"$other_body"; then
    echo "Del setting must move out of Other" >&2
    exit 1
fi

rg -Fq 'ExternalFunctionKeyPolicy.swift in Sources' "$project"
rg -Fq 'ExternalFunctionKeyController.swift in Sources' "$project"
rg -Fq 'KeyboardSettingsView.swift in Sources' "$project"

echo "Keyboard settings contracts passed"
