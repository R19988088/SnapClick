import Foundation

private func expect(_ condition: @autoclosure () -> Bool, _ message: String) {
    guard condition() else {
        fputs("FAIL: \(message)\n", stderr)
        exit(1)
    }
}

let metrics = LauncherGridMetrics(
    availableSize: CGSize(width: 1000, height: 700),
    iconSize: 88
)
expect(metrics.columns >= 7, "large launcher should show at least seven columns")
expect(metrics.rows >= 4, "large launcher should show at least four rows")
expect(metrics.itemsPerPage == metrics.columns * metrics.rows, "page capacity must match grid")
expect(LauncherGridMetrics.rowSpacing == 4, "launcher row spacing must be four points")

let eightColumns = LauncherGridMetrics(
    availableSize: CGSize(width: 1200, height: 700),
    iconSize: 88
)
expect(eightColumns.columns == 8, "fixture must produce eight launcher columns")
expect(eightColumns.folderColumns == 6, "folder must inset one launcher column per side")
expect(abs(eightColumns.folderOverlayWidth - 841) < 0.001, "folder width must span the middle six launcher tracks")

expect(LauncherDropIntent.resolve(x: 10, width: 120) == .reorderBefore, "leading edge must reorder before")
expect(LauncherDropIntent.resolve(x: 60, width: 120) == .createGroup, "center must create a group")
expect(LauncherDropIntent.resolve(x: 110, width: 120) == .reorderAfter, "trailing edge must reorder after")
expect(LauncherDropIntent.resolve(x: 10, width: 0) == .createGroup, "invalid drop width must keep grouping behavior")

expect(
    LauncherOrder.moving(["a", "b", "c"], sourceID: "c", targetID: "a", after: false) == ["c", "a", "b"],
    "reorder before must preserve all ids"
)
expect(
    LauncherOrder.moving(["a", "b", "c"], sourceID: "a", targetID: "b", after: true) == ["b", "a", "c"],
    "reorder after must account for removing the source first"
)
expect(
    LauncherOrder.moving(["a", "b", "c"], sourceID: "a", targetID: "missing", after: false) == ["a", "b", "c"],
    "unknown targets must not change ordering"
)
expect(
    LauncherOrder.moving(["a", "b", "c"], sourceID: "b", targetID: "b", after: true) == ["a", "b", "c"],
    "dropping on the same item must not change ordering"
)
expect(
    LauncherOrder.moving(["a", "b", "c", "d"], sourceID: "b", targetID: "d", after: true) == ["a", "c", "d", "b"],
    "moving forward after a target must land directly after it"
)
expect(
    LauncherOrder.moving(["a", "b", "c", "d"], sourceID: "b", targetID: "d", after: false) == ["a", "c", "b", "d"],
    "moving forward before a target must land directly before it"
)
expect(
    LauncherOrder.moving(["a", "b", "c", "d"], sourceID: "d", targetID: "b", after: true) == ["a", "b", "d", "c"],
    "moving backward after a target must land directly after it"
)
expect(
    LauncherOrder.moving(["a", "b", "c", "d"], sourceID: "d", targetID: "b", after: false) == ["a", "d", "b", "c"],
    "moving backward before a target must land directly before it"
)
expect(
    LauncherOrder.moving(["a", "b", "c"], sourceID: "missing", targetID: "a", after: false) == ["a", "b", "c"],
    "unknown sources must not change ordering"
)
expect(
    LauncherOrder.reconciling(
        ["group:g", "app:a", "app:removed"],
        available: ["app:a", "group:g", "app:b"]
    ) == ["group:g", "app:a", "app:b"],
    "top-level order must remove missing items and append new items"
)
expect(LauncherItemID.app("com.example.app") == "app:com.example.app", "app item IDs must be namespaced")
expect(LauncherItemID.appID(from: "app:com.example.app") == "com.example.app", "app item IDs must round-trip")
expect(LauncherItemID.groupID(from: "group:00000000-0000-0000-0000-000000000001") != nil, "group item IDs must round-trip")

expect(LauncherWindowGeometry.minimumSize == CGSize(width: 360, height: 520), "native resize must allow the thirty-percent launcher width")

let visibleFrame = CGRect(x: 120, y: 80, width: 1400, height: 900)
let savedFrame = CGRect(x: 140, y: 100, width: 980, height: 640)
let presentationFrame = LauncherWindowGeometry.presentationFrame(in: visibleFrame, savedFrame: savedFrame)
expect(presentationFrame.size == savedFrame.size, "launcher presentation must preserve the saved window size")
expect(abs(presentationFrame.midX - visibleFrame.midX) < 0.001, "launcher presentation must ignore the saved horizontal position")
expect(abs(presentationFrame.midY - visibleFrame.midY) < 0.001, "launcher presentation must ignore the saved vertical position")
let initialPresentationFrame = LauncherWindowGeometry.presentationFrame(in: visibleFrame, savedFrame: nil)
expect(initialPresentationFrame == LauncherWindowGeometry.defaultFrame(in: visibleFrame), "launcher without a saved size must use the centered default frame")
expect(abs(initialPresentationFrame.width - max(LauncherWindowGeometry.minimumSize.width, visibleFrame.width * 0.3)) < 0.001, "launcher default width ratio must be thirty percent")

let apps = [
    LauncherApp(id: "com.example.editor", bundleURL: URL(fileURLWithPath: "/Applications/Editor.app"), name: "Editor", alias: "写作"),
    LauncherApp(id: "com.example.music", bundleURL: URL(fileURLWithPath: "/Applications/Music.app"), name: "Music", alias: nil),
]
expect(LauncherSearch.filter(apps, query: "写作").map(\.id) == ["com.example.editor"], "search should match launcher alias")
expect(LauncherSearch.filter(apps, query: "example.music").map(\.id) == ["com.example.music"], "search should match bundle id")

let conflicts = SystemHotCornerState(actions: [.bottomRight: 4, .topLeft: 0])
expect(conflicts.conflicts(with: .bottomRight), "non-zero system action should conflict")
expect(!conflicts.conflicts(with: .topLeft), "zero system action should not conflict")
expect(!SystemHotCornerState(actions: [.bottomRight: 1]).conflicts(with: .bottomRight), "system action 1 means no hot-corner action")

let localizedName = LauncherApplicationName.resolve(
    systemDisplayName: "系统显示名称",
    localizedInfo: ["CFBundleDisplayName": "系统语言名称"],
    baseInfo: ["CFBundleDisplayName": "Fallback Name"],
    fallback: "Example"
)
expect(localizedName == "系统显示名称", "application name should prefer the system display name")

let dissolvedGroups = LauncherGroups.dissolving(
    [LauncherGroup(name: "工具", appIDs: ["com.example.editor"]), LauncherGroup(name: "娱乐", appIDs: ["com.example.music"])],
    groupID: UUID(uuidString: "00000000-0000-0000-0000-000000000001")!
)
expect(dissolvedGroups.count == 2, "dissolving an unknown group should preserve groups")
let knownGroup = LauncherGroup(id: UUID(uuidString: "00000000-0000-0000-0000-000000000002")!, name: "工具", appIDs: ["com.example.editor"])
expect(LauncherGroups.dissolving([knownGroup], groupID: knownGroup.id).isEmpty, "dissolving a group should remove only the group")

var dwellGate = LauncherCornerDwellGate()
expect(!dwellGate.update(hit: "3-bottomRight", now: 1.0), "entering a corner should start the dwell timer")
expect(!dwellGate.update(hit: "3-bottomRight", now: 1.2), "corner should not fire before the dwell delay")
expect(dwellGate.update(hit: "3-bottomRight", now: 1.4), "corner should fire after the dwell delay")
expect(!dwellGate.update(hit: "3-bottomRight", now: 2.4), "corner must not fire again until the pointer exits")
expect(!dwellGate.update(hit: nil, now: 2.5), "leaving the corner should re-arm it")
expect(!dwellGate.update(hit: "3-bottomRight", now: 3.0), "re-entering should start a new dwell timer")
expect(dwellGate.update(hit: "3-bottomRight", now: 3.4), "re-entered corner should fire again")

let cleanup = LauncherCleanup.userDataURLs(bundleID: "com.example.editor", home: URL(fileURLWithPath: "/Users/test"))
expect(cleanup.map(\.path).contains("/Users/test/Library/Caches/com.example.editor"), "cleanup should include exact cache path")
expect(cleanup.allSatisfy { $0.path.hasPrefix("/Users/test/Library/") }, "cleanup must stay inside user Library")

print("launcher model tests passed")
