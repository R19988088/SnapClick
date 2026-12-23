import Foundation

private func expect(_ condition: @autoclosure () -> Bool, _ message: String) {
    guard condition() else {
        fputs("FAIL: \(message)\n", stderr)
        exit(1)
    }
}

@main
enum LauncherStoreDiffTest {
    static func main() {
        let first = LauncherApp(
            id: "com.sample.first",
            bundleURL: URL(fileURLWithPath: "/Applications/First.app"),
            name: "First",
            alias: nil
        )
        let second = LauncherApp(
            id: "com.sample.second",
            bundleURL: URL(fileURLWithPath: "/Applications/Second.app"),
            name: "Second",
            alias: nil
        )
        let group = LauncherGroup(name: "Group", appIDs: [second.id])
        let apps = [first, second]

        expect(LauncherStoreDiff.shouldCommit(old: apps, new: apps) == false, "identical scan must not commit")
        expect(
            LauncherStoreDiff.shouldCommit(old: apps, new: [first, LauncherApp(id: second.id, bundleURL: second.bundleURL, name: "Renamed", alias: nil)]) == true,
            "renamed app must commit"
        )
        let topLevel = LauncherStoreDiff.topLevelItems(
            apps: apps,
            groups: [group],
            preferredOrder: [LauncherItemID.app(first.id), LauncherItemID.app(second.id)]
        )
        expect(topLevel.count == 2, "grouped apps must remain out of the top-level grid")
        expect(topLevel.contains { $0.id == LauncherItemID.group(group.id) }, "group must remain a top-level item")

        print("launcher store diff tests passed")
    }
}
