#!/usr/bin/env bash
set -euo pipefail

view="SnapClick/Modules/Launcher/LauncherView.swift"
store="SnapClick/Modules/Launcher/LauncherStore.swift"
window="SnapClick/Modules/Launcher/LauncherWindowController.swift"
coordinator="SnapClick/Modules/Launcher/LauncherIconRequestCoordinator.swift"
project="SnapClick.xcodeproj/project.pbxproj"

rg -Fq 'LauncherIconRequestCoordinator<NSImage>' "$view"
rg -Fq 'func register(key: String, completion:' "$coordinator"
rg -Fq 'func finish(key: String, value:' "$coordinator"
rg -Fq 'private var inFlight:' "$coordinator"
rg -Fq 'NSLock' "$coordinator"
rg -Fq 'cachedTopLevelItems' "$store"
rg -Fq 'LauncherStoreDiff.topLevelItems' "$store"
rg -Fq 'private struct LauncherScanSnapshot: Equatable' "$store"
rg -Fq 'commit(snapshot: snapshot, startedAtRevision:' "$store"
rg -Fq 'scheduleRefreshAfterDismissal' "$window"
rg -Fq 'LauncherIconRequestCoordinator.swift in Sources' "$project"
rg -Fq 'category: "LauncherPerformance"' "$view" "$store" "$window"
rg -Fq 'os_signpost(.begin' "$view" "$store" "$window"
rg -Fq 'os_signpost(.end' "$view" "$store" "$window"

show_body="$(sed -n '/func show(on requestedScreen:/,/func hide()/p' "$window")"
if rg -q 'LauncherStore\.shared\.scan\(\)' <<<"$show_body"; then
    echo "launcher show must not start an application scan" >&2
    exit 1
fi

scan_body="$(sed -n '/func scan\(\)/,/nonisolated static func discoverApplications/p' "$store")"
rg -Fq 'worker.async' <<<"$scan_body"
rg -Fq 'LauncherScanSnapshot' <<<"$scan_body"

view_body="$(sed -n '/struct LauncherView/,/private final class LauncherIconLoader/p' "$view")"
if rg -q 'NSWorkspace\.shared\.icon\(forFile:' <<<"$view_body"; then
    echo "icon lookup must remain in LauncherIconLoader" >&2
    exit 1
fi
if rg -q 'Data\(contentsOf:|FileManager\.default\.enumerator' <<<"$view_body"; then
    echo "launcher view must not perform synchronous discovery" >&2
    exit 1
fi


visible_body="$(sed -n '/private var visibleItems/,/var body/p' "$view")"
if rg -q 'Dictionary\(uniqueKeysWithValues:' <<<"$visible_body"; then
    echo "drag preview must reuse the store item index instead of rebuilding a dictionary" >&2
    exit 1
fi
rg -Fq 'dragBaseGeneration == store.itemGeneration' <<<"$visible_body"
rg -Fq 'previewItemOrder.compactMap { store.itemIndex[$0] }' <<<"$visible_body"
rg -Fq 'LauncherOrder.moving(currentOrder' "$view"
rg -Fq 'private(set) var itemIndex' "$store"
rg -Fq 'private(set) var itemIDs' "$store"
rg -Fq 'private(set) var itemGeneration' "$store"
rg -Fq 'itemGeneration &+= 1' "$store"
rg -Fq 'targetIndex - (sourceIndex < targetIndex ? 1 : 0)' SnapClick/Modules/Launcher/LauncherModels.swift
rg -Fq 'func prefetch(_ urls: [URL])' "$view"
rg -Fq '.onAppear { LauncherIconLoader.shared.prefetch(allAppBundleURLs) }' "$view"

echo "Launcher performance contracts passed"
