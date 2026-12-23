#!/bin/zsh
set -euo pipefail

source_file="${0:A:h}/../SnapClick/App/AppDelegate.swift"

rg -q 'closeButtonSize: CGFloat = 30' "$source_file"
rg -q 'panel\.animator\(\)\.setFrame\(targetFrame, display: true\)' "$source_file"
rg -q 'DispatchQueue\.global\(qos: \.userInitiated\)\.async' "$source_file"
rg -Uq '(?s)private func handleMouseMoved.*dockProximityContains.*dockApp\(atAXPoint:' "$source_file"
rg -Uq '(?s)SCShareableContent\.excludingDesktopWindows\(\s*false,\s*onScreenWindowsOnly: false\s*\)' "$source_file"
rg -q 'configuration\.pixelFormat = kCVPixelFormatType_32BGRA' "$source_file"
rg -q 'configuration\.ignoreShadowsSingleWindow = true' "$source_file"
rg -q 'CGWindowListCreateImage' "$source_file"
rg -q 'captureVisibleThumbnail' "$source_file"
rg -Fq 'ThumbnailCaptureResult: @unchecked Sendable' "$source_file"
rg -q 'thumbnailCaptureConcurrency: Int = 4' "$source_file"
rg -Uq 'stride\(\s*from: 0,\s*to:' "$source_file"
rg -q 'cachedShareableContent: SCShareableContent' "$source_file"
rg -q 'shareableContentTask: Task<SCShareableContent, Error>' "$source_file"
rg -q 'shareableContentLock = NSLock\(\)' "$source_file"
rg -q 'shareableContentGeneration' "$source_file"
rg -q 'prewarmShareableContent\(\)' "$source_file"
rg -q 'loadShareableContent\(forceRefresh:' "$source_file"
rg -q 'CGWindowListCopyWindowInfo\(\[\.optionOnScreenOnly, \.excludeDesktopElements\]' "$source_file"
rg -q 'unmatchedAXWindows' "$source_file"

shareable_body="$(sed -n '/private func loadShareableContent(forceRefresh:/,/private func clearShareableContentCache/p' "$source_file")"
rg -Uq '(?s)if let shareableContentTask.*if !forceRefresh, let cachedShareableContent' <<<"$shareable_body"
rg -Fq 'if forceRefresh { cachedShareableContent = nil }' <<<"$shareable_body"

thumbnail_body="$(sed -n '/private func loadThumbnails/,/@available(macOS 14.0, \*)/p' "$source_file")"
task_group_count="$(printf '%s' "$thumbnail_body" | rg -c 'withTaskGroup' || true)"
if [[ "$task_group_count" -lt 2 ]]; then
    print -u2 'Dock visible and fallback thumbnail captures must both run concurrently'
    exit 1
fi
if rg -Uq '(?s)for request in missing.*Task\.detached.*\.value' <<<"$thumbnail_body"; then
    print -u2 'Dock visible thumbnails must not be captured serially'
    exit 1
fi
fast_capture_line="$(printf '%s' "$thumbnail_body" | rg -n 'captureVisibleThumbnail' | head -n 1 | cut -d: -f1)"
shareable_line="$(printf '%s' "$thumbnail_body" | rg -n 'loadShareableContent\(forceRefresh:' | head -n 1 | cut -d: -f1)"
if [[ -z "$fast_capture_line" || -z "$shareable_line" || "$fast_capture_line" -ge "$shareable_line" ]]; then
    print -u2 'Dock thumbnails must try direct visible-window capture before full ScreenCaptureKit enumeration'
    exit 1
fi
check_cancellation_count="$(printf '%s' "$thumbnail_body" | rg -c 'try Task\.checkCancellation\(\)' || true)"
if [[ "$check_cancellation_count" -lt 2 ]]; then
    print -u2 'Dock thumbnail loading must stop after each shareable-content wait when the preview is hidden'
    exit 1
fi

mouse_move_body="$(sed -n '/private func handleMouseMoved/,/private func handleDockMouseDown/p' "$source_file")"
refresh_count="$(printf '%s' "$mouse_move_body" | rg -c 'showPreview\(for:')"
if [[ "$refresh_count" -ne 2 ]]; then
    print -u2 "Dock hover must enumerate windows only when entering or switching apps (found $refresh_count refresh paths)"
    exit 1
fi
if [[ "$mouse_move_body" != *'currentDockApp.bounds.contains(appKitPoint)'* ]]; then
    print -u2 'Dock hover must short-circuit AX hit-testing inside the current icon'
    exit 1
fi

close_body="$(sed -n '/private func close(_ preview/,/private func closeWindow/p' "$source_file")"
if [[ "$close_body" == *'showPreview('* ]]; then
    print -u2 'Dock close must not rebuild the preview panel'
    exit 1
fi

clear_body="$(sed -n '/private func clearPreviewState/,/private func makePanel/p' "$source_file")"
rg -Fq 'thumbnailTask?.cancel()' <<<"$clear_body"
rg -Fq 'thumbnailTask = nil' <<<"$clear_body"

print 'Dock preview close contracts passed'
