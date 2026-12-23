import CoreGraphics
import Foundation

struct LauncherApp: Identifiable, Codable, Hashable {
    let id: String
    var bundleURL: URL
    var name: String
    var alias: String?

    var displayName: String {
        let trimmed = alias?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return trimmed.isEmpty ? name : trimmed
    }
}

struct LauncherGroup: Identifiable, Codable, Hashable {
    let id: UUID
    var name: String
    var appIDs: [String]

    init(id: UUID = UUID(), name: String, appIDs: [String]) {
        self.id = id
        self.name = name
        self.appIDs = appIDs
    }
}

enum LauncherItemID {
    private static let appPrefix = "app:"
    private static let groupPrefix = "group:"

    static func app(_ appID: String) -> String { appPrefix + appID }
    static func group(_ groupID: UUID) -> String { groupPrefix + groupID.uuidString }

    static func appID(from itemID: String) -> String? {
        guard itemID.hasPrefix(appPrefix) else { return nil }
        return String(itemID.dropFirst(appPrefix.count))
    }

    static func groupID(from itemID: String) -> UUID? {
        guard itemID.hasPrefix(groupPrefix) else { return nil }
        return UUID(uuidString: String(itemID.dropFirst(groupPrefix.count)))
    }
}

enum LauncherItem: Identifiable, Hashable {
    case app(LauncherApp)
    case group(LauncherGroup)

    var id: String {
        switch self {
        case .app(let app): return LauncherItemID.app(app.id)
        case .group(let group): return LauncherItemID.group(group.id)
        }
    }
}

enum LauncherCorner: String, CaseIterable, Codable, Hashable, Identifiable {
    case topLeft
    case topRight
    case bottomLeft
    case bottomRight

    var id: String { rawValue }

    var title: String {
        switch self {
        case .topLeft: return "左上角"
        case .topRight: return "右上角"
        case .bottomLeft: return "左下角"
        case .bottomRight: return "右下角"
        }
    }
}

struct LauncherGridMetrics: Equatable {
    static let horizontalPadding: CGFloat = 72
    static let topAndBottomReserved: CGFloat = 150
    static let columnSpacing: CGFloat = 20
    static let rowSpacing: CGFloat = 4

    let columns: Int
    let rows: Int
    let itemsPerPage: Int
    let folderColumns: Int
    let folderOverlayWidth: CGFloat

    init(availableSize: CGSize, iconSize: CGFloat) {
        let cellWidth = max(iconSize + 44, 96)
        let cellHeight = max(iconSize + 48, 116)
        let contentWidth = max(1, availableSize.width - Self.horizontalPadding)
        columns = max(1, Int(contentWidth / cellWidth))
        rows = max(1, Int((availableSize.height - Self.topAndBottomReserved) / cellHeight))
        itemsPerPage = columns * rows
        folderColumns = max(1, columns - 2)
        let trackWidth = max(
            1,
            (contentWidth - CGFloat(columns - 1) * Self.columnSpacing) / CGFloat(columns)
        )
        let middleTracksWidth = CGFloat(folderColumns) * trackWidth
            + CGFloat(folderColumns - 1) * Self.columnSpacing
        folderOverlayWidth = min(contentWidth, max(360, middleTracksWidth))
    }
}

enum LauncherDropIntent: Equatable {
    case reorderBefore
    case createGroup
    case reorderAfter

    static func resolve(x: CGFloat, width: CGFloat) -> Self {
        guard width > 0 else { return .createGroup }
        let ratio = x / width
        if ratio < 0.3 { return .reorderBefore }
        if ratio > 0.7 { return .reorderAfter }
        return .createGroup
    }
}

enum LauncherOrder {
    static func moving(
        _ order: [String],
        sourceID: String,
        targetID: String,
        after: Bool
    ) -> [String] {
        guard sourceID != targetID,
              let sourceIndex = order.firstIndex(of: sourceID),
              let targetIndex = order.firstIndex(of: targetID) else { return order }
        var result = order
        result.remove(at: sourceIndex)
        // 删除 source 后，位于其后的 target 会左移一位；一次查找同时得到两个下标，
        // 避免再对整条顺序做一次 firstIndex 扫描。
        let anchor = targetIndex - (sourceIndex < targetIndex ? 1 : 0)
        result.insert(sourceID, at: anchor + (after ? 1 : 0))
        return result
    }

    static func reconciling(_ preferred: [String], available: [String]) -> [String] {
        let availableSet = Set(available)
        var seen = Set<String>()
        var result = preferred.filter { availableSet.contains($0) && seen.insert($0).inserted }
        result.append(contentsOf: available.filter { seen.insert($0).inserted })
        return result
    }
}

enum LauncherStoreDiff {
    static func shouldCommit<Value: Equatable>(old: Value, new: Value) -> Bool {
        old != new
    }

    static func topLevelItems(
        apps: [LauncherApp],
        groups: [LauncherGroup],
        preferredOrder: [String]
    ) -> [LauncherItem] {
        let grouped = Set(groups.flatMap(\.appIDs))
        let available = groups.map(LauncherItem.group)
            + apps.filter { !grouped.contains($0.id) }.map(LauncherItem.app)
        let byID = Dictionary(uniqueKeysWithValues: available.map { ($0.id, $0) })
        let order = LauncherOrder.reconciling(preferredOrder, available: available.map(\.id))
        return order.compactMap { byID[$0] }
    }
}

enum LauncherWindowGeometry {
    static let minimumSize = CGSize(width: 360, height: 520)

    static func defaultFrame(in visibleFrame: CGRect) -> CGRect {
        let size = CGSize(
            width: max(minimumSize.width, visibleFrame.width * 0.3),
            height: max(minimumSize.height, visibleFrame.height * 0.82)
        )
        return CGRect(
            x: visibleFrame.midX - size.width / 2,
            y: visibleFrame.midY - size.height / 2,
            width: size.width,
            height: size.height
        )
    }

    static func presentationFrame(in visibleFrame: CGRect, savedFrame: CGRect?) -> CGRect {
        var frame = savedFrame ?? defaultFrame(in: visibleFrame)
        frame.origin = CGPoint(
            x: visibleFrame.midX - frame.width / 2,
            y: visibleFrame.midY - frame.height / 2
        )
        return frame
    }

}

enum LauncherSearch {
    static func filter(_ apps: [LauncherApp], query: String) -> [LauncherApp] {
        let needle = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !needle.isEmpty else { return apps }
        return apps.filter { app in
            app.displayName.localizedCaseInsensitiveContains(needle)
                || app.name.localizedCaseInsensitiveContains(needle)
                || app.id.localizedCaseInsensitiveContains(needle)
        }
    }
}

struct SystemHotCornerState {
    let actions: [LauncherCorner: Int]

    func conflicts(with corner: LauncherCorner) -> Bool {
        (actions[corner] ?? 0) > 1
    }
}

enum LauncherApplicationName {
    static func resolve(systemDisplayName: String?, localizedInfo: [String: Any]?, baseInfo: [String: Any]?, fallback: String) -> String {
        if let systemDisplayName, !systemDisplayName.isEmpty { return systemDisplayName }
        let keys = ["CFBundleDisplayName", "CFBundleName"]
        for info in [localizedInfo, baseInfo] {
            for key in keys {
                if let name = info?[key] as? String, !name.isEmpty { return name }
            }
        }
        return fallback
    }
}

enum LauncherGroups {
    static func dissolving(_ groups: [LauncherGroup], groupID: UUID) -> [LauncherGroup] {
        groups.filter { $0.id != groupID }
    }
}

struct LauncherCornerDwellGate {
    private var currentHit: String?
    private var enteredAt: TimeInterval = 0
    private var hasFired = false

    mutating func update(hit: String?, now: TimeInterval, dwellDelay: TimeInterval = 0.35) -> Bool {
        guard let hit else {
            currentHit = nil
            hasFired = false
            return false
        }
        guard currentHit == hit else {
            currentHit = hit
            enteredAt = now
            hasFired = false
            return false
        }
        guard !hasFired, now - enteredAt >= dwellDelay else { return false }
        hasFired = true
        return true
    }
}

enum LauncherCleanup {
    static func userDataURLs(bundleID: String, home: URL = FileManager.default.homeDirectoryForCurrentUser) -> [URL] {
        let library = home.appendingPathComponent("Library", isDirectory: true)
        return [
            library.appendingPathComponent("Application Support/\(bundleID)", isDirectory: true),
            library.appendingPathComponent("Caches/\(bundleID)", isDirectory: true),
            library.appendingPathComponent("Preferences/\(bundleID).plist"),
            library.appendingPathComponent("Containers/\(bundleID)", isDirectory: true),
            library.appendingPathComponent("Saved Application State/\(bundleID).savedState", isDirectory: true),
            library.appendingPathComponent("HTTPStorages/\(bundleID)", isDirectory: true),
            library.appendingPathComponent("WebKit/\(bundleID)", isDirectory: true),
        ]
    }
}
