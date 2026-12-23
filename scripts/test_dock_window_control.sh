#!/usr/bin/env bash
set -euo pipefail

rg -q 'dockWindowControlEnabled' SnapClick/Core/AppSettings.swift
rg -q 'Dock 窗口控制' SnapClick/UI/MainWindow.swift
rg -q 'FinderDockPreviewController' SnapClick/App/AppDelegate.swift
rg -q 'private enum PreviewMetrics' SnapClick/App/AppDelegate.swift
rg -q 'tileWidth: CGFloat = 179' SnapClick/App/AppDelegate.swift
rg -q 'tileHeight: CGFloat = 179' SnapClick/App/AppDelegate.swift
rg -q 'imageHeight: CGFloat = 147' SnapClick/App/AppDelegate.swift
rg -q 'panelHeight: CGFloat = 195' SnapClick/App/AppDelegate.swift
rg -q 'override var intrinsicContentSize: NSSize' SnapClick/App/AppDelegate.swift
rg -q 'widthConstraint = widthAnchor.constraint\(equalToConstant: PreviewMetrics.tileWidth\)' SnapClick/App/AppDelegate.swift
rg -q 'heightAnchor.constraint\(equalToConstant: PreviewMetrics.tileHeight\).isActive = true' SnapClick/App/AppDelegate.swift
rg -q 'NSGlassEffectView' SnapClick/App/AppDelegate.swift
rg -q 'NSGlassEffectContainerView' SnapClick/App/AppDelegate.swift
rg -Fq 'private final class PreviewPointerView: NSVisualEffectView' SnapClick/App/AppDelegate.swift
rg -Fq 'let container = NSGlassEffectContainerView(frame:' SnapClick/App/AppDelegate.swift
rg -Fq 'let bodyGlass = NSGlassEffectView(frame: bodyFrame)' SnapClick/App/AppDelegate.swift
rg -Fq 'let pointerGlass = NSGlassEffectView(frame: pointerFrame)' SnapClick/App/AppDelegate.swift
rg -Fq 'if orientation == "bottom" {' SnapClick/App/AppDelegate.swift
rg -Fq 'pointerView = PreviewPointerView(' SnapClick/App/AppDelegate.swift
rg -Fq 'container.contentView = contentHost' SnapClick/App/AppDelegate.swift
rg -Fq 'applyPointerMask(to: pointerGlass' SnapClick/App/AppDelegate.swift
rg -q 'NSVisualEffectView' SnapClick/App/AppDelegate.swift
rg -q 'tileCornerRadius: CGFloat = 16' SnapClick/App/AppDelegate.swift
rg -q 'imageCornerRadius: CGFloat = 14' SnapClick/App/AppDelegate.swift
rg -q 'panelCornerRadius: CGFloat = 22' SnapClick/App/AppDelegate.swift
rg -q 'pointerSize: CGFloat = 12' SnapClick/App/AppDelegate.swift
rg -q 'cornerCurve = \.continuous' SnapClick/App/AppDelegate.swift
! rg -q 'layer\?\.borderWidth = 1' SnapClick/App/AppDelegate.swift
rg -q 'private final class ThumbnailView' SnapClick/App/AppDelegate.swift
rg -q 'aspectFitRect\(imageSize:' SnapClick/App/AppDelegate.swift
rg -q 'shadowBlurRadius = 8' SnapClick/App/AppDelegate.swift
rg -q 'shadowOffset = NSSize\(width: 0, height: -3\)' SnapClick/App/AppDelegate.swift
rg -q 'black.withAlphaComponent\(0.18\)' SnapClick/App/AppDelegate.swift
rg -q 'border.lineWidth = 1' SnapClick/App/AppDelegate.swift
rg -q 'black.withAlphaComponent\(0.3\)' SnapClick/App/AppDelegate.swift
rg -q 'NSColor.controlAccentColor.cgColor' SnapClick/App/AppDelegate.swift
rg -q 'accentView.alphaValue = 0.9' SnapClick/App/AppDelegate.swift
rg -q 'closeButton' SnapClick/App/AppDelegate.swift
rg -q 'private final class CloseButton' SnapClick/App/AppDelegate.swift
rg -q 'closeButtonSize: CGFloat = 30' SnapClick/App/AppDelegate.swift
rg -q 'NSColor.white.setFill\(\)' SnapClick/App/AppDelegate.swift
rg -q 'NSColor.darkGray.setStroke\(\)' SnapClick/App/AppDelegate.swift
rg -q 'NSColor.black.withAlphaComponent\(0.24\).setStroke\(\)' SnapClick/App/AppDelegate.swift
rg -q 'shadowBlurRadius = 4' SnapClick/App/AppDelegate.swift
rg -q 'closeButton.alphaValue = 0' SnapClick/App/AppDelegate.swift
rg -q 'closeButton.alphaValue = 1' SnapClick/App/AppDelegate.swift
rg -q 'func collapse\(alongside animations:' SnapClick/App/AppDelegate.swift
rg -q 'finishPreviewPanelResize' SnapClick/App/AppDelegate.swift
! rg -q 'panelHeight\(near dockApp: DockApp\)' SnapClick/App/AppDelegate.swift
! rg -q 'dockApp.bounds.height \+ 10' SnapClick/App/AppDelegate.swift
! rg -q 'effectView.alphaValue = 0.7' SnapClick/App/AppDelegate.swift
! rg -q 'setFrame\(centeredFrame\(width:' SnapClick/App/AppDelegate.swift
rg -q 'layer\?\.masksToBounds = false' SnapClick/App/AppDelegate.swift
! rg -q 'private func close\(_ preview: DockWindowPreview\).*hidePreview' SnapClick/App/AppDelegate.swift
! rg -q 'imageView.layer\?\.borderWidth = 2' SnapClick/App/AppDelegate.swift
rg -q 'NSTrackingArea' SnapClick/App/AppDelegate.swift
rg -q 'imageView.image = preview.image$' SnapClick/App/AppDelegate.swift
! rg -q 'imageView.image = preview.image \\?\\? preview.app.icon' SnapClick/App/AppDelegate.swift
rg -q 'dockApp\(atAXPoint point: CGPoint\)' SnapClick/App/AppDelegate.swift
rg -q 'AXUIElementCopyElementAtPosition' SnapClick/App/AppDelegate.swift
rg -q 'copyWindows\(for app: NSRunningApplication\)' SnapClick/App/AppDelegate.swift
rg -q 'copyCGWindows\(for app: NSRunningApplication\)' SnapClick/App/AppDelegate.swift
rg -q 'ownerNameMatches\(item: item, names: ownerNames\)' SnapClick/App/AppDelegate.swift
rg -q 'windowOwnerNames\(for app: NSRunningApplication\)' SnapClick/App/AppDelegate.swift
rg -q 'private struct AXWindowInfo' SnapClick/App/AppDelegate.swift
rg -q 'validAXWindows\(for pid: pid_t\)' SnapClick/App/AppDelegate.swift
rg -q 'previewForCGWindow\(' SnapClick/App/AppDelegate.swift
rg -q 'matchAXWindow\(windowID: CGWindowID, bounds: CGRect, in axWindows: \[AXWindowInfo\]\)' SnapClick/App/AppDelegate.swift
rg -q 'previewFingerprint\(for previews: \[DockWindowPreview\]\)' SnapClick/App/AppDelegate.swift
rg -q 'lastPreviewFingerprint' SnapClick/App/AppDelegate.swift
rg -q 'panelWidth = min\(contentWidth, visibleFrame' SnapClick/App/AppDelegate.swift
! rg -q 'max\(340, visibleFrame\(near: dockApp.bounds\)\.width - 24\)' SnapClick/App/AppDelegate.swift
rg -q 'PermissionManager.shared.requestScreenRecordingPermission\(\)' SnapClick/App/AppDelegate.swift
rg -q 'import ScreenCaptureKit' SnapClick/App/AppDelegate.swift
rg -q 'loadThumbnails\(' SnapClick/App/AppDelegate.swift
rg -q 'loadShareableContent\(forceRefresh:' SnapClick/App/AppDelegate.swift
rg -q 'SCScreenshotManager.captureImage' SnapClick/App/AppDelegate.swift
rg -q 'SCContentFilter\(desktopIndependentWindow: screenCaptureWindow\)' SnapClick/App/AppDelegate.swift
rg -q 'NSImage\(cgImage: image, size: targetSize\)' SnapClick/App/AppDelegate.swift
! rg -q 'CGSHWCaptureWindowList' SnapClick/App/AppDelegate.swift
rg -q 'CGWindowListCreateImage' SnapClick/App/AppDelegate.swift
rg -q 'kCGWindowSharingState' SnapClick/App/AppDelegate.swift
rg -q 'validAXWindows.isEmpty' SnapClick/App/AppDelegate.swift
rg -q 'isUsableCGWindowFallback\(title: title, bounds: bounds, onScreen: onScreen\)' SnapClick/App/AppDelegate.swift
! rg -q 'if !validAXWindows\.isEmpty && matchedAXWindow == nil \{ return nil \}' SnapClick/App/AppDelegate.swift
! rg -q 'return axPreviews \\+ previewsForCGWindows' SnapClick/App/AppDelegate.swift
rg -q 'activateWindow\(id: CGWindowID, app: NSRunningApplication\)' SnapClick/App/AppDelegate.swift
rg -q 'activate\(_ preview: DockWindowPreview\)' SnapClick/App/AppDelegate.swift
rg -q '_AXUIElementGetWindow' SnapClick/App/AppDelegate.swift
rg -q 'CGSOrderWindow' SnapClick/App/AppDelegate.swift
rg -q 'thumbnailTilesByWindowID' SnapClick/App/AppDelegate.swift
rg -q 'loadedThumbnailWindowIDs' SnapClick/App/AppDelegate.swift
rg -q 'loadingThumbnailWindowIDs' SnapClick/App/AppDelegate.swift
rg -Fq 'Self.captureThumbnail(' SnapClick/App/AppDelegate.swift
rg -q 'loadThumbnails\(' SnapClick/App/AppDelegate.swift
rg -q 'thumbnailCache' SnapClick/App/AppDelegate.swift
rg -Fq 'panel.level = .popUpMenu' SnapClick/App/AppDelegate.swift
rg -Fq 'private final class PreviewPointerView' SnapClick/App/AppDelegate.swift
rg -Fq 'private func dockMaximumIconSize() -> CGFloat' SnapClick/App/AppDelegate.swift
rg -Fq 'dockPreferenceNumber("largesize")' SnapClick/App/AppDelegate.swift
rg -Fq 'panel.setFrame(panelFrame, display: true)' SnapClick/App/AppDelegate.swift
! rg -Fq 'pointerView.frame = pointerFrame(' SnapClick/App/AppDelegate.swift
rg -Fq 'dockProximityContains' SnapClick/App/AppDelegate.swift
rg -Fq 'let stableTop = screenFrame.minY + maximumIconSize + 12' SnapClick/App/AppDelegate.swift
if rg -Fq 'max(dockIcon.maxY, screenFrame.minY + maximumIconSize + 12)' SnapClick/App/AppDelegate.swift; then
    exit 1
fi
rg -Fq 'titleLabel' SnapClick/App/AppDelegate.swift
rg -q 'titleHeight: CGFloat = 16' SnapClick/App/AppDelegate.swift
if rg -Fq 'path.close()' SnapClick/App/AppDelegate.swift; then
    exit 1
fi
rg -q 'windowID: CGWindowID\?' SnapClick/App/AppDelegate.swift
rg -q 'axWindow: AXUIElement\?' SnapClick/App/AppDelegate.swift
rg -q 'pidValue\(from item: \[String: Any\]\)' SnapClick/App/AppDelegate.swift
! rg -q 'copyCGWindows\(pid: app\.processIdentifier\)' SnapClick/App/AppDelegate.swift
rg -q 'numberValue\(in dict: \[String: Any\], key: String\)' SnapClick/App/AppDelegate.swift
rg -Fq 'private func handleEventTap(type: CGEventType, event: CGEvent) -> Unmanaged<CGEvent>?' SnapClick/App/AppDelegate.swift
rg -q 'handleDockMouseDown\(axPoint: CGPoint\).*-> Bool' SnapClick/App/AppDelegate.swift
rg -q 'handleDockMouseUp\(axPoint: CGPoint\).*-> Bool' SnapClick/App/AppDelegate.swift
rg -q 'pendingDockClick' SnapClick/App/AppDelegate.swift
! rg -q 'shouldMinimizeOnDockClick|setWindows\(_ previews:|setWindow\(_ window:' SnapClick/App/AppDelegate.swift
rg -Fq 'previews: [DockWindowPreview]' SnapClick/App/AppDelegate.swift
mouse_up_block="$(sed -n '/private func handleDockMouseUp/,/private func handleDockRightMouseDown/p' SnapClick/App/AppDelegate.swift)"
rg -Fq 'pendingDockClick.previews' <<< "$mouse_up_block"
! rg -Fq 'copyWindows(' <<< "$mouse_up_block"
! rg -Fq 'dockApp(atAXPoint:' <<< "$mouse_up_block"
rg -Fq 'pendingDockClick.app.bounds.contains(appKitPoint(fromAXPoint: axPoint))' <<< "$mouse_up_block"
rg -Fq 'pendingDockClick.previews.count == 1' <<< "$mouse_up_block"
rg -Fq 'activate(pendingDockClick.previews[0])' <<< "$mouse_up_block"
rg -Fq 'presentPreview(pendingDockClick.previews, for: pendingDockClick.app)' <<< "$mouse_up_block"
mouse_down_block="$(sed -n '/private func handleDockMouseDown/,/private func handleDockMouseUp/p' SnapClick/App/AppDelegate.swift)"
test "$(grep -Fc 'copyWindows(for: dockApp.app)' <<< "$mouse_down_block")" -eq 1
! rg -Fq 'cachedPreviews(for: dockApp.app) ??' <<< "$mouse_down_block"
rg -Fq 'guard !previews.isEmpty else { return false }' <<< "$mouse_down_block"
rg -Fq 'enqueueMouseMoved(axPoint:' SnapClick/App/AppDelegate.swift
rg -Fq 'enqueueDiscreteEvent(type:' SnapClick/App/AppDelegate.swift
rg -Fq 'drainPendingMouseMove(generation:' SnapClick/App/AppDelegate.swift
rg -q 'private var pendingMouseMovePoint: CGPoint\?' SnapClick/App/AppDelegate.swift
rg -q 'private var isMouseMoveScheduled = false' SnapClick/App/AppDelegate.swift
rg -q 'private var mouseMoveGeneration = 0' SnapClick/App/AppDelegate.swift
hide_preview_block="$(sed -n '/private func hidePreview()/,/private func hidePreview(toward/p' SnapClick/App/AppDelegate.swift)"
rg -Fq 'previewPanel?.isVisible == true || currentDockApp != nil' <<< "$hide_preview_block"
rg -q 'private let windowEnumerationQueue = DispatchQueue' SnapClick/App/AppDelegate.swift
rg -Fq 'windowEnumerationQueue.async' SnapClick/App/AppDelegate.swift
rg -q 'private static let previewCacheLifetime: TimeInterval' SnapClick/App/AppDelegate.swift
rg -q 'private var cachedPreviewsByPID:' SnapClick/App/AppDelegate.swift
rg -q 'private struct ThumbnailCacheKey: Hashable' SnapClick/App/AppDelegate.swift
rg -q 'private var thumbnailCache: \[ThumbnailCacheKey: ThumbnailCacheEntry\]' SnapClick/App/AppDelegate.swift
rg -Fq 'applyCachedThumbnails(' SnapClick/App/AppDelegate.swift
thumbnail_block="$(sed -n '/private func loadThumbnails/,/private static func captureVisibleThumbnail/p' SnapClick/App/AppDelegate.swift)"
test "$(grep -Fc 'cacheThumbnail(image, for: result.windowID' <<< "$thumbnail_block")" -eq 2
! rg -Fq 'content.windows.map' <<< "$thumbnail_block"
present_block="$(sed -n '/private func presentPreview/,/private func hidePreview()/p' SnapClick/App/AppDelegate.swift)"
! rg -Fq 'copyWindows(' <<< "$present_block"
rg -q 'CGEvent\.tapCreate' SnapClick/App/AppDelegate.swift
controller_body="$(sed -n '/private final class FinderDockPreviewController/,/private final class DockPreviewPanel/p' SnapClick/App/AppDelegate.swift)"
rg -Fq 'options: .defaultTap' <<< "$controller_body"
rg -Fq 'return controller.handleEventTap(type: type, event: event)' <<< "$controller_body"
rg -q 'CGEventType\.rightMouseDown\.rawValue' SnapClick/App/AppDelegate.swift
rg -q 'CGEventType\.keyDown\.rawValue' SnapClick/App/AppDelegate.swift
rg -q 'handleDockRightMouseDown\(axPoint: axPoint\)' SnapClick/App/AppDelegate.swift
rg -q 'private func handleDockRightMouseDown\(axPoint: CGPoint\)' SnapClick/App/AppDelegate.swift
rg -Fq 'currentDockApp.bounds.contains(appKitPoint)' SnapClick/App/AppDelegate.swift
rg -q 'private var isHidingPreview = false' SnapClick/App/AppDelegate.swift
rg -q 'private var isDockContextMenuTracking = false' SnapClick/App/AppDelegate.swift
rg -Fq 'guard !isDockContextMenuTracking else { return }' SnapClick/App/AppDelegate.swift
rg -Fq 'isDockContextMenuTracking = true' SnapClick/App/AppDelegate.swift
right_hide_block="$(sed -n '/private func hidePreview(toward/,/private func clearPreviewState/p' SnapClick/App/AppDelegate.swift)"
invalidate_line="$(grep -nF 'previewLoadGeneration &+= 1' <<< "$right_hide_block" | head -1 | cut -d: -f1)"
panel_guard_line="$(grep -nF 'let panel = previewPanel' <<< "$right_hide_block" | head -1 | cut -d: -f1)"
test "$invalidate_line" -lt "$panel_guard_line"
rg -Fq 'thumbnailTask?.cancel()' <<< "$right_hide_block"
present_guard="$(sed -n '/private func presentPreview/,/guard !previews.isEmpty/p' SnapClick/App/AppDelegate.swift)"
rg -Fq 'guard !isDockContextMenuTracking, !isHidingPreview else { return }' <<< "$present_guard"
rg -Fq '[36, 53, 76].contains(keyCode)' SnapClick/App/AppDelegate.swift
rg -q 'NSAnimationContext\.runAnimationGroup' SnapClick/App/AppDelegate.swift
rg -Fq 'panel.animator().setFrame(collapseFrame, display: true)' SnapClick/App/AppDelegate.swift
rg -Fq 'panel.animator().alphaValue = 0' SnapClick/App/AppDelegate.swift
rg -q 'previewPanel\?\.isVisible == true' SnapClick/App/AppDelegate.swift
rg -q 'previewAppPID == dockApp.app.processIdentifier' SnapClick/App/AppDelegate.swift
rg -q 'dockTargetCoreContains\(appKitPoint, bounds: dockApp.bounds, axis: dockLayoutAxis\(\)\)' SnapClick/App/AppDelegate.swift
rg -q 'dockRetentionContains\(appKitPoint, bounds: currentDockApp.bounds, axis: dockLayoutAxis\(\)\)' SnapClick/App/AppDelegate.swift
rg -q 'private func dockLayoutAxis\(\) -> DockLayoutAxis' SnapClick/App/AppDelegate.swift
test -f SnapClick/Core/WindowShakeController.swift
rg -q 'final class WindowShakeController' SnapClick/Core/WindowShakeController.swift
rg -q 'CGEventType.leftMouseDragged.rawValue' SnapClick/Core/WindowShakeController.swift
rg -q 'options: \.listenOnly' SnapClick/Core/WindowShakeController.swift
rg -q 'titleBarBounds\(for window: AXUIElement\)' SnapClick/Core/WindowShakeController.swift
rg -q 'WindowShakeRecognizer' SnapClick/Core/WindowShakeController.swift
rg -q 'let windowID: CGWindowID' SnapClick/Core/WindowShakeController.swift
rg -q 'kAXMinimizedAttribute' SnapClick/Core/WindowShakeController.swift
rg -q 'private var restoreSession: RestoreSession\?' SnapClick/Core/WindowShakeController.swift
rg -q 'let minimizedEntries = setMinimizedConcurrently' SnapClick/Core/WindowShakeController.swift
rg -q 'CGSOrderWindow' SnapClick/Core/WindowShakeController.swift
rg -q 'func CGSGetWindowLevel' SnapClick/App/AppDelegate.swift
rg -q 'func CGSSetWindowLevel' SnapClick/App/AppDelegate.swift
rg -Fq 'let orderedEntries = liveEntries.sorted(by: { $0.frontToBackRank > $1.frontToBackRank })' SnapClick/Core/WindowShakeController.swift
rg -Fq 'for entry in orderedEntries {' SnapClick/Core/WindowShakeController.swift
! rg -Fq 'let keepWindowFront = {' SnapClick/Core/WindowShakeController.swift
rg -Fq 'CGSOrderWindow(connection, entry.windowID, -1, session.keptWindowID)' SnapClick/Core/WindowShakeController.swift
rg -Fq 'private var elevatedWindow:' SnapClick/Core/WindowShakeController.swift
! rg -Fq 'private var elevationReleaseTimer: Timer?' SnapClick/Core/WindowShakeController.swift
rg -Fq 'holdDraggedWindowAboveAnimations(session.keptWindow, windowID: session.keptWindowID)' SnapClick/Core/WindowShakeController.swift
rg -Fq 'CGWindowLevelForKey(.assistiveTechHighWindow)' SnapClick/Core/WindowShakeController.swift
rg -Fq 'CGSSetWindowLevel(connection, state.windowID, state.originalLevel)' SnapClick/Core/WindowShakeController.swift
rg -Fq 'DispatchQueue.main.asyncAfter(deadline: .now() + 0.15)' SnapClick/Core/WindowShakeController.swift
restore_block="$(sed -n '/private func restore(_ session: RestoreSession)/,/private func visibleRestorableWindows/p' SnapClick/Core/WindowShakeController.swift)"
rg -Fq '_ = setMinimizedConcurrently(liveEntries, minimized: false)' <<< "$restore_block"
! grep -Fq 'CGSOrderWindow(connection, entry.windowID, 1, 0)' <<< "$restore_block"
rg -Fq 'private func setMinimizedConcurrently(' SnapClick/Core/WindowShakeController.swift
rg -Fq 'DispatchQueue.concurrentPerform(iterations: entries.count)' SnapClick/Core/WindowShakeController.swift
rg -Fq 'let minimizedEntries = setMinimizedConcurrently(entries, minimized: true)' SnapClick/Core/WindowShakeController.swift
minimize_helper_block="$(sed -n '/private func setMinimizedConcurrently/,/private func holdDraggedWindowAboveAnimations/p' SnapClick/Core/WindowShakeController.swift)"
test "$(grep -Fc 'kAXMinimizedAttribute as CFString' <<< "$minimize_helper_block")" -eq 1
release_block="$(sed -n '/private func releaseElevatedWindow()/,/private func visibleRestorableWindows/p' SnapClick/Core/WindowShakeController.swift)"
level_restore_line="$(grep -nF 'CGSSetWindowLevel(connection, state.windowID, state.originalLevel)' <<< "$release_block" | cut -d: -f1)"
liveness_check_line="$(grep -nF 'guard windowID(for: state.element) == state.windowID else { return }' <<< "$release_block" | cut -d: -f1)"
test "$level_restore_line" -lt "$liveness_check_line"
! rg -q 'Timer\.scheduledTimer' SnapClick/Core/WindowShakeController.swift
mouse_up_block="$(sed -n '/case \.leftMouseUp:/,/default:/p' SnapClick/Core/WindowShakeController.swift)"
rg -Fq 'releaseElevatedWindow()' <<< "$mouse_up_block"
rg -q 'windowShakeController.start\(\)' SnapClick/App/AppDelegate.swift
rg -q 'windowShakeController.stop\(\)' SnapClick/App/AppDelegate.swift

same_app_fast_path_line="$(rg -n -F 'if previewPanel?.isVisible == true,' SnapClick/App/AppDelegate.swift | head -n 1 | cut -d: -f1)"
stack_build_line="$(rg -n -F 'let stack = NSStackView()' SnapClick/App/AppDelegate.swift | head -n 1 | cut -d: -f1)"
test "$same_app_fast_path_line" -lt "$stack_build_line"
if sed -n "${same_app_fast_path_line},${stack_build_line}p" SnapClick/App/AppDelegate.swift | rg -q 'panel\.setFrame|pointerView\.frame'; then
    exit 1
fi
rg -q 'dockWindowControlDidChange' SnapClick/Core/AppSettings.swift
! rg -q 'dockWindowControlEnabled && !showInDock' SnapClick/Core/AppSettings.swift
! rg -q 'dockScrollVolume' SnapClick/Core/AppSettings.swift
! rg -q 'DockScrollVolume' SnapClick/App/AppDelegate.swift
! rg -q 'SystemOutputVolumeController' SnapClick/App/AppDelegate.swift
! rg -q 'Dock 滚轮调节音量' SnapClick/UI/MainWindow.swift SnapClick/Core/AppSettings.swift
! rg -q 'dockScrollVolumeEnabled' SnapClick/UI/MainWindow.swift
! rg -q 'fallbackDockRects\(\)' SnapClick/App/AppDelegate.swift
! rg -q 'dockAppElements\(in element' SnapClick/App/AppDelegate.swift
! rg -q 'addGlobalMonitorForEvents\(matching: \.leftMouseDown\)' SnapClick/App/AppDelegate.swift
! rg -q 'minimized \? nil : imageForMatchingWindow' SnapClick/App/AppDelegate.swift
! rg -q 'let axWindow: AXUIElement$' SnapClick/App/AppDelegate.swift
! rg -q 'super.init\(frame: NSRect\(x: 0, y: 0, width: 320' SnapClick/App/AppDelegate.swift
rg -q '截图包含边框投影' SnapClick/UI/MainWindow.swift
rg -q 'isOn: \$settings.screenshotAddShadow' SnapClick/UI/MainWindow.swift
rg -q 'screenshotAddShadow: Bool = true' SnapClick/Core/AppSettings.swift
