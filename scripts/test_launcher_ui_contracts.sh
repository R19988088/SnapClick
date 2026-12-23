#!/bin/bash
set -euo pipefail

view="SnapClick/Modules/Launcher/LauncherView.swift"
window="SnapClick/Modules/Launcher/LauncherWindowController.swift"
settings="SnapClick/Core/AppSettings.swift"
store="SnapClick/Modules/Launcher/LauncherStore.swift"
plist="SnapClick/App/Info.plist"

rg -q 'Button\("解散文件夹"' "$view"
rg -q 'launcherGlassRadius' "$view" "$settings"
rg -q 'beginResizePreview' "$window"
rg -q 'endResizePreview' "$window"
rg -q 'snapshot\.layer\?\.contents = image' "$window"
rg -q 'snapshot\.layer\?\.contentsGravity = \.resize' "$window"
rg -q 'resizeSnapshotView: NSView' "$window"
if rg -q 'resizeSnapshotView: NSImageView' "$window"; then
    echo "launcher resize preview must use GPU layer contents instead of NSImageView resampling"
    exit 1
fi
rg -Fq 'styleMask: [.titled, .resizable, .fullSizeContentView]' "$window"
rg -Fq 'panel.titlebarAppearsTransparent = true' "$window"
rg -Fq 'panel.titleVisibility = .hidden' "$window"
rg -Fq 'panel.standardWindowButton(.closeButton)?.isHidden = true' "$window"
rg -Fq 'panel.standardWindowButton(.miniaturizeButton)?.isHidden = true' "$window"
rg -Fq 'panel.standardWindowButton(.zoomButton)?.isHidden = true' "$window"
rg -Fq 'panel.minSize = LauncherWindowGeometry.minimumSize' "$window"
rg -Fq 'override var mouseDownCanMoveWindow: Bool { true }' "$view"
rg -Fq 'panel.isMovable = true' "$window"
if rg -q 'dragStartFrame|private func dragWindow' "$window"; then
    echo "launcher header dragging must defer to AppKit so native edge resizing wins"
    exit 1
fi
header_body="$(sed -n '/private var header:/,/private func tile/p' "$view")"
if rg -q 'DragGesture|onDrag\(' <<<"$header_body"; then
    echo "launcher header must not intercept native AppKit resize tracking"
    exit 1
fi
rg -Fq 'func windowWillStartLiveResize(_ notification: Notification)' "$window"
rg -Fq 'func windowDidEndLiveResize(_ notification: Notification)' "$window"
move_body="$(sed -n '/func windowDidMove/,/func windowWillResize/p' "$window")"
rg -Fq 'guard !window.inLiveResize' <<<"$move_body"
rg -Fq 'AppSettings.shared.launcherLockHorizontalCenter' <<<"$move_body"
rg -Fq 'window.setFrameOrigin(frame.origin)' <<<"$move_body"
rg -q 'CATransform3DMakeScale' "$window"
rg -q 'CATransaction\.flush\(\)' "$window"
rg -q 'panel\.animator\(\)\.alphaValue' "$window"
rg -q 'panel\.hasShadow = true' "$window"
if rg -q 'shadowPanel|LauncherWindowShadowView|updateShadowFrame' "$window"; then
    echo "launcher must not create a second rectangular window just for its shadow"
    exit 1
fi
rg -q 'NSGlassEffectView' "$window"
rg -q 'contentContainerView: NSView' "$window"
rg -q 'glass\.contentView = contentContainer' "$window"
if rg -q 'NSGlassEffectContainerView|glassContainer' "$window"; then
    echo "launcher has one root glass and must not add a redundant glass container pass"
    exit 1
fi
rg -q 'contentContainer\.addSubview\(hosting\)' "$window"
if rg -q 'glass\.contentView = hosting' "$window"; then
    echo "launcher glass must not resize the live SwiftUI view while content is frozen"
    exit 1
fi
rg -q 'configurePanelShape\(panelRoot\)' "$window"
shape_body="$(sed -n '/private func configurePanelShape/,/private func updateBackdropAppearance/p' "$window")"
rg -q 'view\.wantsLayer = true' <<<"$shape_body"
rg -q 'layer\.cornerRadius = AppSettings\.shared\.launcherGlassRadius' <<<"$shape_body"
rg -q 'layer\.cornerCurve = \.continuous' <<<"$shape_body"
rg -q 'layer\.masksToBounds = true' <<<"$shape_body"
rg -q 'effect\.addSubview\(contentContainer\)' "$window"
rg -q 'panel\.contentView = rootVisualContainer' "$window"
rg -q 'panel\.level = \.popUpMenu' "$window"
rg -q 'NSApp\.activate\(ignoringOtherApps: true\)' "$window"
rg -q 'panel\.orderFrontRegardless\(\)' "$window"
show_body="$(sed -n '/func show(on requestedScreen:/,/func hide()/p' "$window")"
activate_line="$(grep -nF 'NSApp.activate(ignoringOtherApps: true)' <<<"$show_body" | head -1 | cut -d: -f1)"
front_line="$(grep -nF 'panel.orderFrontRegardless()' <<<"$show_body" | head -1 | cut -d: -f1)"
test "$activate_line" -lt "$front_line"
rg -q 'rootVisualContainerView: NSView' "$window"
rg -q 'rootVisualContainer\.addSubview\(backdrop\)' "$window"
rg -q 'panel\.contentView = rootVisualContainer' "$window"
resize_begin_body="$(sed -n '/private func beginResizePreview/,/private func endResizePreview/p' "$window")"
rg -Fq 'CGWindowListCreateImage(' <<<"$resize_begin_body"
rg -Fq '.optionIncludingWindow' <<<"$resize_begin_body"
rg -Fq 'CGWindowID(panel.windowNumber)' <<<"$resize_begin_body"
rg -Fq '[.boundsIgnoreFraming, .bestResolution]' <<<"$resize_begin_body"
if rg -q 'bitmapImageRepForCachingDisplay|cacheDisplay' <<<"$resize_begin_body"; then
    echo "launcher resize must snapshot the WindowServer-composited glass instead of only the AppKit view tree"
    exit 1
fi
rg -Fq 'rootVisualContainer.addSubview(snapshot, positioned: .above, relativeTo: backdropView)' <<<"$resize_begin_body"
rg -Fq 'backdropView.isHidden = true' <<<"$resize_begin_body"
if rg -q 'hostingView\.removeFromSuperview|glass\.contentView = nil|hostingView\.layer\?\.opacity = 0' <<<"$resize_begin_body"; then
    echo "launcher resize must preserve the live glass and icon tree beneath the complete visual snapshot"
    exit 1
fi
resize_end_body="$(sed -n '/private func endResizePreview/,/private func configurePanelShape/p' "$window")"
rg -Uq '(?s)hostingView\.layoutSubtreeIfNeeded\(\).*backdropView\.isHidden = false.*hostingView\.displayIfNeeded\(\).*backdropView\.displayIfNeeded\(\).*resizeSnapshotView\.removeFromSuperview\(\)' <<<"$resize_end_body"
rg -Fq 'func windowDidResignKey(_ notification: Notification)' "$window"
rg -Fq 'func windowWillClose(_ notification: Notification)' "$window"
live_resize_begin_body="$(sed -n '/func windowWillStartLiveResize/,/func windowDidEndLiveResize/p' "$window")"
rg -Fq 'beginResizePreview()' <<<"$live_resize_begin_body"
live_resize_end_body="$(sed -n '/func windowDidEndLiveResize/,/^    }/p' "$window")"
rg -Fq 'endResizePreview()' <<<"$live_resize_end_body"
rg -Fq 'saveFrame(panel.frame)' <<<"$live_resize_end_body"
if rg -q 'resizeWindow|startResizeTracking|resizeTrackingTimer|resizeHandles|onResize' "$window" "$view"; then
    echo "launcher must use native AppKit live resize without custom corner tracking"
    exit 1
fi
rg -q 'LauncherResizeSnapshotView' "$window"
rg -q 'override func hitTest' "$window"
if rg -q 'destroyPanelAfterHide|hiddenPanel\.contentView = nil|hostingView = nil' "$window"; then
    echo "launcher hide must retain the glass and SwiftUI tree for the next open"
    exit 1
fi
rg -Uq '(?s)func hide\(\).*panel\.orderOut\(nil\)' "$window"
rg -q '\.shadow\(color: \.black\.opacity' "$view"
rg -q 'ScrollView\(\.vertical' "$view"
rg -q 'scrollEdgeEffectStyle\(\.soft, for: \[\.top, \.bottom\]\)' "$view"
rg -q 'launcherFolderScrollEdgeFade' "$view"
rg -q 'safeAreaInset\(edge: \.top' "$view"
rg -q 'safeAreaInset\(edge: \.bottom' "$view"
if rg -q 'safeAreaBar\(' "$view"; then
    echo "launcher folder must not add a second glass bar over the native scroll edge effect"
    exit 1
fi
rg -Uq '(?s)Text\(group\.name\).*frame\(maxWidth: \.infinity\)' "$view"
rg -q '\.transition\(\.scale' "$view"
rg -q 'withAnimation\(\.spring' "$view"
if rg -q 'contentContainer\.layer\?\.masksToBounds = true' "$window"; then
    echo "launcher root must not add a full-window offscreen mask"
    exit 1
fi
if rg -q 'glassEffect\(' "$view"; then
    echo "launcher glass must live outside the SwiftUI content tree"
    exit 1
fi
rg -q 'ScrollView\(\.horizontal' "$view"
rg -q 'scrollTargetBehavior\(\.paging\)' "$view"
rg -q 'scrollPosition\(id: \$page\)' "$view"
mac14_paging_body="$(sed -n '/if #available(macOS 14.0, \*)/,/} else {/p' "$view")"
rg -Fq '.simultaneousGesture(pageGesture(pageCount: pageCount))' <<<"$mac14_paging_body"
page_gesture_body="$(sed -n '/private func pageGesture(pageCount:/,/^    }/p' "$view")"
rg -Fq 'guard pageCount > 1' <<<"$page_gesture_body"
rg -Fq 'openGroup == nil' <<<"$page_gesture_body"
rg -Fq 'draggedItemID == nil' <<<"$page_gesture_body"
rg -Fq 'abs(value.translation.width) > abs(value.translation.height)' <<<"$page_gesture_body"
if rg -Fq '.highPriorityGesture(pageGesture' "$view"; then
    echo "launcher page drag must not steal item reordering" >&2
    exit 1
fi
rg -q 'MagnificationGesture' "$view"
rg -q '@GestureState private var pinchScale' "$view"
rg -q 'scaleEffect\(pinchScale\)' "$view"
rg -q 'maxConcurrentOperationCount = 4' "$view"
rg -q '\.task\(id: app\.bundleURL\.path\)' "$view"
rg -q '\.frame\(width: miniIconSize, height: miniIconSize\)' "$view"
rg -q 'autoreleasepool' "$view"
rg -q 'cache.totalCostLimit = 32 \* 1024 \* 1024' "$view"
rg -q 'LauncherIconRasterizer.render' "$view"
rg -q 'LauncherIconRasterizer.cost' "$view"
icon_loader_body="$(sed -n '/private final class LauncherIconLoader/,/^}/p' "$view")"
if rg -Fq '[cache]' <<<"$icon_loader_body"; then
    echo "launcher icon operations must capture the sendable loader instead of NSCache"
    exit 1
fi
if rg -q 'cache\.setObject\(source' <<<"$icon_loader_body"; then
    echo "launcher icon loader must not retain the original multi-representation image"
    exit 1
fi
if rg -q '\.clipShape\(RoundedRectangle\(cornerRadius: glassRadius' "$view"; then
    echo "launcher must use the native glass view as its only outer corner system"
    exit 1
fi
if rg -q 'hosting\.layer\?\.cornerRadius|hosting\.layer\?\.masksToBounds = true' "$window"; then
    echo "launcher hosting content must not add a second outer corner mask"
    exit 1
fi
rg -q 'Color\.black\.opacity\(0\.22\)\.ignoresSafeArea\(\)' "$view"
rg -q 'LauncherFolderGlassView' "$view"
rg -q 'NSGlassEffectView' "$view"
rg -q 'glass\.tintColor = NSColor\.white' "$view"
rg -q 'Color\.white\.opacity\(0\.82\)' "$view"
if sed -n '/if openGroup != nil/,/if let group = openGroup/p' "$view" | rg -q '\.scale'; then
    echo "launcher folder dimming layer must fade independently instead of scaling"
    exit 1
fi
rg -q '\.shadow\(color: \.black\.opacity\(0\.30\), radius: 4\.5, y: 2\)' "$view"
rg -q '\.shadow\(color: \.black\.opacity\(0\.34\), radius: 4\.5, y: 2\)' "$view"
if rg -q 'layer\.shouldRasterize' "$window"; then
    echo "launcher presentation must not toggle rasterization on the live glass root"
    exit 1
fi
rg -q 'preparePresentation\(on: panel, opacity: 0, scale: 0\.88\)' "$window"
presentation_body="$(sed -n '/private func preparePresentation/,/private func scheduleRefreshAfterPresentation/p' "$window")"
if rg -Fq 'panel.contentView?.layer' <<<"$presentation_body"; then
    echo "launcher presentation must not transform the native glass root"
    exit 1
fi
rg -Fq 'contentContainerView?.layer' <<<"$presentation_body"
rg -Fq 'panel.level = .popUpMenu' <<<"$show_body"
rg -Fq 'panel.makeKey()' <<<"$show_body"

show_body="$(sed -n '/func show(on requestedScreen:/,/func hide()/p' "$window")"
rg -Fq 'scheduleOutsideClickMonitor(for: id)' <<<"$show_body"
if rg -Fq 'installOutsideClickMonitor()' <<<"$show_body"; then
    echo "launcher must wait for the opening Dock click to finish before monitoring outside clicks"
    exit 1
fi
outside_monitor_body="$(sed -n '/private func scheduleOutsideClickMonitor/,/private func installOutsideClickMonitor/p' "$window")"
rg -Fq 'CGEventSource.buttonState(.combinedSessionState, button: .left)' <<<"$outside_monitor_body"
rg -Fq 'CGEventSource.buttonState(.combinedSessionState, button: .right)' <<<"$outside_monitor_body"
rg -Fq 'outsideClickMonitorWorkItem' <<<"$outside_monitor_body"

scroll_body="$(sed -n '/override func scrollWheel/,/^    }/p' "$window")"
if rg -Fq '!event.hasPreciseScrollingDeltas' <<<"$scroll_body"; then
    echo "launcher must consume precise vertical scrolling instead of forwarding it behind the panel"
    exit 1
fi
rg -Fq 'abs(event.scrollingDeltaY) > abs(event.scrollingDeltaX)' <<<"$scroll_body"
rg -Fq 'name: Notification.Name("LauncherMouseWheelPage")' <<<"$scroll_body"
return_line="$(grep -nF 'return' <<<"$scroll_body" | head -1 | cut -d: -f1)"
super_line="$(grep -nF 'super.scrollWheel(with: event)' <<<"$scroll_body" | head -1 | cut -d: -f1)"
test "$return_line" -lt "$super_line"

rg -q 'metrics\.folderColumns' "$view"
rg -q 'metrics\.folderOverlayWidth' "$view"
rg -Fq 'spacing: LauncherGridMetrics.rowSpacing' "$view"
rg -q 'LauncherDropIntent\.resolve' "$view"
rg -Fq 'store.topLevelItems' "$view"
rg -Fq '@State private var draggedItemID' "$view"
rg -Fq '@State private var previewItemOrder: [String]?' "$view"
rg -Fq '@State private var dragPreviewPlacement: LauncherDragPreviewPlacement?' "$view"
rg -Fq '@State private var dragSessionID = 0' "$view"
rg -Fq '@State private var dragCleanupWorkItem: DispatchWorkItem?' "$view"
rg -Fq 'UTType.launcherItem' "$view"
rg -Fq 'loadDataRepresentation' "$view"
test "$(plutil -extract UTExportedTypeDeclarations.0.UTTypeIdentifier raw "$plist")" = 'com.snapclick.launcher-item'
preview_drop_body="$(sed -n '/private func updatePreview(info: DropInfo)/,/private func applyDrop/p' "$view")"
if rg -Fq 'store.move(' <<<"$preview_drop_body"; then
    echo "launcher hover previews must not persist ordering before a drop succeeds"
    exit 1
fi
rg -Fq 'let intent = LauncherDropIntent.resolve(x: info.location.x, width: targetWidth)' <<<"$preview_drop_body"
rg -Fq 'let placement = LauncherDragPreviewPlacement(targetID: targetID, intent: intent)' <<<"$preview_drop_body"
rg -Fq 'guard placement != dragPreviewPlacement else { return }' <<<"$preview_drop_body"
rg -Fq 'LauncherOrder.moving(' <<<"$preview_drop_body"
rg -Fq 'case .createGroup:' <<<"$preview_drop_body"
create_group_body="$(sed -n '/case \.createGroup:/,/case \.reorderAfter:/p' <<<"$preview_drop_body")"
if rg -Fq 'store.topLevelItems.map(\.id)' <<<"$create_group_body"; then
    echo "group hover must preserve the current preview order instead of swapping icons back" >&2
    exit 1
fi
rg -Fq 'updatedOrder = currentOrder' <<<"$create_group_body"
rg -Fq 'withAnimation(.interactiveSpring(response: 0.18, dampingFraction: 0.88, blendDuration: 0.06))' <<<"$preview_drop_body"
item_drop_body="$(sed -n '/private struct LauncherItemDropDelegate: DropDelegate/,/private struct LauncherGridDropDelegate/p' "$view")"
rg -Fq 'func dropEntered(info: DropInfo)' <<<"$item_drop_body"
drop_updated_body="$(sed -n '/func dropUpdated(info: DropInfo)/,/func dropExited/p' "$view")"
if ! rg -Fq 'updatePreview(info: info)' <<<"$drop_updated_body"; then
    echo "launcher hover preview must react when a pointer crosses an intent threshold within the current tile" >&2
    exit 1
fi
item_drop_exited_body="$(sed -n '/func dropExited(info _: DropInfo)/,/func performDrop/p' <<<"$item_drop_body")"
if rg -q 'previewItemOrder|store\.topLevelItems|DispatchQueue\.main\.asyncAfter' <<<"$item_drop_exited_body"; then
    echo "individual tiles must not roll back launcher preview ordering" >&2
    exit 1
fi
rg -Fq 'private struct LauncherGridDropDelegate: DropDelegate' "$view"
grid_drop_body="$(sed -n '/private struct LauncherGridDropDelegate: DropDelegate/,/struct LauncherSettingsView/p' "$view")"
rg -Fq 'func dropExited(info _: DropInfo)' <<<"$grid_drop_body"
rg -Fq 'previewItemOrder = nil' <<<"$grid_drop_body"
rg -Fq 'dragPreviewPlacement = nil' <<<"$grid_drop_body"
rg -Fq 'let sessionID = dragSessionID' <<<"$grid_drop_body"
rg -Fq 'DispatchWorkItem' <<<"$grid_drop_body"
rg -Fq 'DispatchQueue.main.asyncAfter' <<<"$grid_drop_body"
rg -Fq 'guard dragSessionID == sessionID else { return }' <<<"$grid_drop_body"
if sed -n '/func dropExited(info _: DropInfo)/,/func performDrop/p' <<<"$grid_drop_body" | rg -q '^        draggedItemID = nil'; then
    echo "grid exit must keep the drag session alive long enough for a nested tile drop to finish" >&2
    exit 1
fi
rg -Fq 'cancelPendingCleanup()' <<<"$item_drop_body"
rg -Fq 'dragSessionID &+= 1' "$view"
rg -Fq '.onDrop(' "$view"
perform_drop_body="$(sed -n '/func performDrop(info: DropInfo)/,/private func applyDrop/p' "$view")"
rg -Fq 'withAnimation(.spring(response: 0.22, dampingFraction: 0.82))' <<<"$perform_drop_body"
if rg -q '\.(scaleEffect|opacity)\(draggedItemID == itemID' "$view"; then
    echo "launcher dragged tiles must keep their original scale and full opacity"
    exit 1
fi
rg -Fq 'LauncherWindowGeometry.presentationFrame(in: screen.visibleFrame, savedFrame: savedFrame(for: screen))' "$window"
rg -Fq 'launcherWindowFrame.v3.' "$window"
rg -Fq 'func move(itemID: String, relativeTo targetID: String, after: Bool)' "$store"
rg -Fq 'var itemOrder: [String]?' "$store"
rg -Fq 'LauncherItemID.group(group.id)' "$view"
rg -Fq '.frame(width: iconSize + 38)' "$view"
rg -Fq 'if isBrowsingTopLevel {' "$view"
rg -q 'launcherWillPresent' "$view" "$window"
launcher_present_body="$(sed -n '/publisher(for: \.launcherWillPresent)/,/^            }/p' "$view")"
rg -Fq 'draggedItemID = nil' <<<"$launcher_present_body"
rg -q 'private var isScanning = false' "$store"
rg -q 'private var scanRequestedWhileScanning = false' "$store"
rg -Fq 'private var directoryRefreshWorkItem: DispatchWorkItem?' "$store"
rg -Fq 'directoryRefreshWorkItem?.cancel()' "$store"
rg -Uq '(?s)guard !isScanning else \{.*scanRequestedWhileScanning = true.*return.*\}' "$store"
rg -Uq '(?s)let shouldRescan = self\.scanRequestedWhileScanning.*self\.isScanning = false.*if shouldRescan \{ self\.scan\(\) \}' "$store"

move_to_group_body="$(sed -n '/func move(appID: String, toGroup/,/func move(itemID:/p' "$store")"
rg -Uq '(?s)guard state\.groups\.contains\(where:.*appIDs\.contains\(appID\).*else \{ return \}.*reconcileItemOrder\(\)' <<<"$move_to_group_body"

group_overlay_body="$(sed -n '/private func groupOverlay/,/private func folderScrollChrome/p' "$view")"
if rg -q 'count: 4|min\(560' <<<"$group_overlay_body"; then
    echo "launcher folder geometry must derive from the root grid"
    exit 1
fi

rg -Fq 'draggedItemID == item.id || dragPreviewPlacement?.targetID == item.id' "$view"
rg -Fq 'LauncherIconLoader.shared.cachedImage(for: app.bundleURL)' "$view"
rg -Fq 'func cachedImage(for url: URL)' "$view"

echo "Launcher UI contracts passed"
