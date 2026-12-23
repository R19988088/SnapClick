import AppKit
import Combine
import CoreServices
import Foundation
import os

private let launcherStorePerformanceLog = OSLog(
    subsystem: "com.snapclick.app",
    category: "LauncherPerformance"
)

private struct LauncherPersistentState: Codable, Equatable {
    var order: [String] = []
    var itemOrder: [String]?
    var aliases: [String: String] = [:]
    var groups: [LauncherGroup] = []
    var cachedApps: [LauncherApp]?
}

private struct LauncherScanSnapshot: Equatable {
    let apps: [LauncherApp]
}

@MainActor
final class LauncherStore: ObservableObject {
    static let shared = LauncherStore()

    @Published private(set) var apps: [LauncherApp] = []
    @Published private(set) var groups: [LauncherGroup] = []
    @Published var presentedError: String?
    private var cachedTopLevelItems: [LauncherItem] = []
    /// 拖拽预览每次 body 求值都要把 ID 还原成 item。缓存一份索引，
    /// 避免每个拖拽事件都重建 175 项字典和 Set。
    private(set) var itemIndex: [String: LauncherItem] = [:]
    private(set) var itemIDs: [String] = []
    /// topLevelItems 每次重建都会自增，供拖拽预览判断缓存是否仍然有效。
    private(set) var itemGeneration = 0

    private let worker = DispatchQueue(label: "com.snapclick.launcher.index", qos: .utility)
    private var state = LauncherPersistentState()
    private var appsByID: [String: LauncherApp] = [:]
    private var directorySources: [DispatchSourceFileSystemObject] = []
    private var directoryRefreshWorkItem: DispatchWorkItem?
    private var isScanning = false
    private var scanRequestedWhileScanning = false
    private var started = false
    private var stateRevision = 0

    private var stateURL: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        return base.appendingPathComponent("SnapClick/Launcher/state.json")
    }

    private var applicationRoots: [URL] {
        [
            URL(fileURLWithPath: "/Applications", isDirectory: true),
            URL(fileURLWithPath: "/System/Applications", isDirectory: true),
            FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Applications", isDirectory: true),
        ]
    }

    func start() {
        guard !started else { return }
        started = true
        loadState()
        startDirectoryMonitoring()
    }

    func stop() {
        directoryRefreshWorkItem?.cancel()
        directoryRefreshWorkItem = nil
        directorySources.forEach { $0.cancel() }
        directorySources.removeAll()
        scanRequestedWhileScanning = false
        started = false
    }

    var ungroupedApps: [LauncherApp] {
        let grouped = Set(groups.flatMap(\.appIDs))
        return apps.filter { !grouped.contains($0.id) }
    }

    var topLevelItems: [LauncherItem] {
        cachedTopLevelItems
    }

    func app(withID id: String) -> LauncherApp? {
        appsByID[id]
    }

    func rename(appID: String, to name: String) {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty {
            state.aliases.removeValue(forKey: appID)
        } else {
            state.aliases[appID] = trimmed
        }
        applyState()
        saveState()
    }

    func createGroup(sourceID: String, targetID: String) {
        guard sourceID != targetID else { return }
        reconcileItemOrder()
        var itemOrder = state.itemOrder ?? []
        let sourceItemID = LauncherItemID.app(sourceID)
        let targetItemID = LauncherItemID.app(targetID)
        itemOrder.removeAll { $0 == sourceItemID }
        removeFromGroups(appID: sourceID, persist: false)
        removeFromGroups(appID: targetID, persist: false)
        let group = LauncherGroup(name: "新建分组", appIDs: [targetID, sourceID])
        state.groups.append(group)
        let groupItemID = LauncherItemID.group(group.id)
        if let targetIndex = itemOrder.firstIndex(of: targetItemID) {
            itemOrder[targetIndex] = groupItemID
        } else {
            itemOrder.append(groupItemID)
        }
        state.itemOrder = itemOrder
        applyState()
        saveState()
    }

    func move(appID: String, toGroup groupID: UUID) {
        guard state.groups.contains(where: { $0.id == groupID }),
              !state.groups.contains(where: { $0.id == groupID && $0.appIDs.contains(appID) }) else { return }
        reconcileItemOrder()
        state.itemOrder?.removeAll { $0 == LauncherItemID.app(appID) }
        removeFromGroups(appID: appID, persist: false)
        guard let index = state.groups.firstIndex(where: { $0.id == groupID }) else { return }
        state.groups[index].appIDs.append(appID)
        applyState()
        saveState()
    }

    func move(itemID: String, relativeTo targetID: String, after: Bool) {
        reconcileItemOrder()
        let order = LauncherOrder.moving(
            state.itemOrder ?? [],
            sourceID: itemID,
            targetID: targetID,
            after: after
        )
        guard order != state.itemOrder else { return }
        state.itemOrder = order
        applyState()
        saveState()
    }

    func removeFromGroups(appID: String) {
        removeFromGroups(appID: appID, persist: true)
    }

    func rename(groupID: UUID, to name: String) {
        guard let index = state.groups.firstIndex(where: { $0.id == groupID }) else { return }
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        state.groups[index].name = trimmed.isEmpty ? "未命名分组" : trimmed
        applyState()
        saveState()
    }

    func dissolve(groupID: UUID) {
        reconcileItemOrder()
        let group = state.groups.first { $0.id == groupID }
        var itemOrder = state.itemOrder ?? []
        if let index = itemOrder.firstIndex(of: LauncherItemID.group(groupID)) {
            itemOrder.remove(at: index)
            let appItemIDs = (group?.appIDs ?? []).map(LauncherItemID.app)
            itemOrder.insert(contentsOf: appItemIDs, at: index)
        }
        state.groups = LauncherGroups.dissolving(state.groups, groupID: groupID)
        state.itemOrder = itemOrder
        applyState()
        saveState()
    }

    func open(_ app: LauncherApp) {
        NSWorkspace.shared.openApplication(at: app.bundleURL, configuration: .init()) { [weak self] _, error in
            if let error {
                Task { @MainActor in self?.presentedError = error.localizedDescription }
            }
        }
    }

    func moveToTrash(_ app: LauncherApp, completion: (() -> Void)? = nil) {
        NSWorkspace.shared.recycle([app.bundleURL]) { [weak self] _, error in
            Task { @MainActor in
                if let error {
                    self?.presentedError = error.localizedDescription
                } else {
                    self?.removeAppFromState(app.id)
                    self?.scan()
                    completion?()
                }
            }
        }
    }

    func uninstallAndClean(_ app: LauncherApp) {
        moveToTrash(app) { [weak self] in
            self?.worker.async {
                let manager = FileManager.default
                for url in LauncherCleanup.userDataURLs(bundleID: app.id) where manager.fileExists(atPath: url.path) {
                    try? manager.removeItem(at: url)
                }
            }
        }
    }

    func scan() {
        guard !isScanning else {
            scanRequestedWhileScanning = true
            return
        }
        isScanning = true
        let scanSignpostID = OSSignpostID(log: launcherStorePerformanceLog)
        os_signpost(.begin, log: launcherStorePerformanceLog, name: "launcher.scan", signpostID: scanSignpostID)
        let roots = applicationRoots
        let preferredOrder = state.order
        let revision = stateRevision
        worker.async { [weak self] in
            let discovered = Self.discoverApplications(in: roots)
            let snapshot = LauncherScanSnapshot(
                apps: Self.sorted(discovered, preferredOrder: preferredOrder)
            )
            Task { @MainActor in
                guard let self else { return }
                self.commit(snapshot: snapshot, startedAtRevision: revision)
                os_signpost(.end, log: launcherStorePerformanceLog, name: "launcher.scan", signpostID: scanSignpostID)
                let shouldRescan = self.scanRequestedWhileScanning
                self.scanRequestedWhileScanning = false
                self.isScanning = false
                if shouldRescan { self.scan() }
            }
        }
    }

    private func commit(snapshot: LauncherScanSnapshot, startedAtRevision: Int) {
        let preferredOrder = startedAtRevision == stateRevision ? state.order : apps.map(\.id)
        let discovered = Self.sorted(snapshot.apps, preferredOrder: preferredOrder).map { app in
            var app = app
            app.alias = state.aliases[app.id]
            return app
        }
        let nextAppsByID = Dictionary(discovered.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let nextGroups = state.groups.compactMap { group in
            let ids = group.appIDs.filter { nextAppsByID[$0] != nil }
            return ids.isEmpty ? nil : LauncherGroup(id: group.id, name: group.name, appIDs: ids)
        }
        let nextOrder = LauncherOrder.reconciling(
            state.itemOrder ?? [],
            available: nextGroups.map { LauncherItemID.group($0.id) }
                + discovered.filter { app in !nextGroups.contains { $0.appIDs.contains(app.id) } }
                    .map { LauncherItemID.app($0.id) }
        )
        let changed = apps != discovered || groups != nextGroups || state.itemOrder != nextOrder
        guard changed else { return }

        apps = discovered
        appsByID = nextAppsByID
        groups = nextGroups
        state.order = discovered.map(\.id)
        state.groups = nextGroups
        state.itemOrder = nextOrder
        state.cachedApps = discovered
        rebuildTopLevelItems()
        stateRevision &+= 1
        saveState()
    }

    nonisolated static func discoverApplications(in roots: [URL]) -> [LauncherApp] {
        let manager = FileManager.default
        let keys: [URLResourceKey] = [.isDirectoryKey, .isApplicationKey, .nameKey]
        var byID: [String: LauncherApp] = [:]
        for root in roots where manager.fileExists(atPath: root.path) {
            guard let enumerator = manager.enumerator(
                at: root,
                includingPropertiesForKeys: keys,
                options: [.skipsHiddenFiles, .skipsPackageDescendants]
            ) else { continue }
            for case let url as URL in enumerator {
                guard url.pathExtension.caseInsensitiveCompare("app") == .orderedSame,
                      let bundle = Bundle(url: url) else { continue }
                enumerator.skipDescendants()
                let id = bundle.bundleIdentifier ?? url.standardizedFileURL.path
                let name = LauncherApplicationName.resolve(
                    systemDisplayName: systemDisplayName(for: url),
                    localizedInfo: bundle.localizedInfoDictionary,
                    baseInfo: bundle.infoDictionary,
                    fallback: url.deletingPathExtension().lastPathComponent
                )
                let candidate = LauncherApp(id: id, bundleURL: url, name: name, alias: nil)
                if let existing = byID[id] {
                    if priority(of: candidate.bundleURL) < priority(of: existing.bundleURL) {
                        byID[id] = candidate
                    }
                } else {
                    byID[id] = candidate
                }
            }
        }
        return Array(byID.values)
    }

    nonisolated private static func systemDisplayName(for url: URL) -> String? {
        guard let item = MDItemCreate(kCFAllocatorDefault, url.path as CFString) else { return nil }
        return MDItemCopyAttribute(item, kMDItemDisplayName) as? String
    }

    nonisolated private static func priority(of url: URL) -> Int {
        if url.path.hasPrefix("/Applications/") { return 0 }
        if url.path.hasPrefix(FileManager.default.homeDirectoryForCurrentUser.path) { return 1 }
        return 2
    }

    private func sorted(_ discovered: [LauncherApp]) -> [LauncherApp] {
        Self.sorted(discovered, preferredOrder: state.order)
    }

    nonisolated private static func sorted(_ discovered: [LauncherApp], preferredOrder: [String]) -> [LauncherApp] {
        let positions = Dictionary(uniqueKeysWithValues: preferredOrder.enumerated().map { ($1, $0) })
        return discovered.sorted { left, right in
            let leftPosition = positions[left.id] ?? Int.max
            let rightPosition = positions[right.id] ?? Int.max
            if leftPosition != rightPosition { return leftPosition < rightPosition }
            return left.displayName.localizedStandardCompare(right.displayName) == .orderedAscending
        }
    }

    private func removeFromGroups(appID: String, persist: Bool) {
        for index in state.groups.indices {
            state.groups[index].appIDs.removeAll { $0 == appID }
        }
        state.groups.removeAll { $0.appIDs.isEmpty }
        if persist {
            applyState()
            saveState()
        }
    }

    private func removeAppFromState(_ appID: String) {
        state.order.removeAll { $0 == appID }
        state.itemOrder?.removeAll { $0 == LauncherItemID.app(appID) }
        state.aliases.removeValue(forKey: appID)
        removeFromGroups(appID: appID, persist: false)
        saveState()
    }

    private func applyState() {
        apps = sorted(apps.map { app in
            var app = app
            app.alias = state.aliases[app.id]
            return app
        })
        appsByID = Dictionary(apps.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        groups = state.groups
        reconcileItemOrder()
        rebuildTopLevelItems()
        stateRevision &+= 1
    }

    private func loadState() {
        let url = stateURL
        worker.async { [weak self] in
            guard let data = try? Data(contentsOf: url),
                  var decoded = try? JSONDecoder().decode(LauncherPersistentState.self, from: data) else { return }
            if decoded.cachedApps == nil {
                decoded.cachedApps = Self.restoreCachedApps(bundleIDs: decoded.order)
            }
            Task { @MainActor in
                guard let self else { return }
                self.state = decoded
                self.apps = self.sorted((decoded.cachedApps ?? []).map { app in
                    var app = app
                    app.alias = decoded.aliases[app.id]
                    return app
                })
                self.appsByID = Dictionary(self.apps.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
                self.groups = decoded.groups
                self.reconcileItemOrder()
                self.rebuildTopLevelItems()
                if self.state.cachedApps != nil { self.saveState() }
            }
        }
    }

    nonisolated private static func restoreCachedApps(bundleIDs: [String]) -> [LauncherApp] {
        bundleIDs.compactMap { bundleID in
            guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) else { return nil }
            let fallback = url.deletingPathExtension().lastPathComponent
            let name = FileManager.default.displayName(atPath: url.path)
            return LauncherApp(
                id: bundleID,
                bundleURL: url,
                name: name.isEmpty ? fallback : name,
                alias: nil
            )
        }
    }

    private func saveState() {
        let state = state
        let url = stateURL
        worker.async {
            do {
                try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
                let data = try JSONEncoder().encode(state)
                try data.write(to: url, options: .atomic)
            } catch {
                print("[Launcher] 保存状态失败: \(error)")
            }
        }
    }

    private func startDirectoryMonitoring() {
        for root in applicationRoots {
            let descriptor = Darwin.open(root.path, O_EVTONLY)
            guard descriptor >= 0 else { continue }
            let source = DispatchSource.makeFileSystemObjectSource(
                fileDescriptor: descriptor,
                eventMask: [.write, .rename, .delete],
                queue: worker
            )
            source.setEventHandler { [weak self] in
                Task { @MainActor in self?.scheduleDirectoryRefresh() }
            }
            source.setCancelHandler { Darwin.close(descriptor) }
            source.resume()
            directorySources.append(source)
        }
    }

    private func scheduleDirectoryRefresh() {
        directoryRefreshWorkItem?.cancel()
        let workItem = DispatchWorkItem { [weak self] in
            Task { @MainActor in self?.scan() }
        }
        directoryRefreshWorkItem = workItem
        worker.asyncAfter(deadline: .now() + 0.5, execute: workItem)
    }

    private func reconcileItemOrder() {
        let grouped = Set(groups.flatMap(\.appIDs))
        let available = groups.map { LauncherItemID.group($0.id) }
            + apps.filter { !grouped.contains($0.id) }.map { LauncherItemID.app($0.id) }
        state.itemOrder = LauncherOrder.reconciling(state.itemOrder ?? [], available: available)
    }

    private func rebuildTopLevelItems() {
        let items = LauncherStoreDiff.topLevelItems(
            apps: apps,
            groups: groups,
            preferredOrder: state.itemOrder ?? []
        )
        cachedTopLevelItems = items
        itemIDs = items.map(\.id)
        itemIndex = Dictionary(items.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        itemGeneration &+= 1
    }
}
