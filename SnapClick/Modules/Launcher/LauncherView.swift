@preconcurrency import AppKit
import os
import SwiftUI
import UniformTypeIdentifiers

private let launcherIconPerformanceLog = OSLog(
    subsystem: "com.snapclick.app",
    category: "LauncherPerformance"
)

struct LauncherView: View {
    @ObservedObject var store: LauncherStore
    @ObservedObject private var settings = AppSettings.shared
    let onOpen: (LauncherApp) -> Void
    let onDismiss: () -> Void

    @State private var query = ""
    @State private var page: Int? = 0
    @State private var lastWheelPageTime: TimeInterval = 0
    @GestureState private var pinchScale: CGFloat = 1
    @State private var openGroup: LauncherGroup?
    @State private var draggedItemID: String?
    @State private var previewItemOrder: [String]?
    @State private var dragPreviewPlacement: LauncherDragPreviewPlacement?
    @State private var dragBaseGeneration = 0
    @State private var dragSessionID = 0
    @State private var dragCleanupWorkItem: DispatchWorkItem?
    @State private var renameApp: LauncherApp?
    @State private var renameGroup: LauncherGroup?
    @State private var pendingRemoval: (LauncherApp, Bool)?
    @FocusState private var searchFocused: Bool

    private var isBrowsingTopLevel: Bool {
        query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    /// 启动器里所有可能出现的应用图标。翻页时如果某个页是第一次出现，
    /// 惰性 tile 会在这才触发图标解码，解码 + 占位符替换会在翻页动画里
    /// 插进一帧长任务。打开时就把全部图标预热到缓存，翻页只做贴图切换。
    private var allAppBundleURLs: [URL] {
        store.apps.map(\.bundleURL)
    }

    private var visibleItems: [LauncherItem] {
        if !isBrowsingTopLevel {
            return LauncherSearch.filter(store.apps, query: query).map(LauncherItem.app)
        }
        let items = store.topLevelItems
        guard let previewItemOrder else { return items }
        // 拖拽期间预览只是把同一批 item 重新排列。只要 store 的 item 集合
        // 没有变化，直接用缓存索引还原，避免每次拖拽事件重建字典和 Set。
        if dragBaseGeneration == store.itemGeneration {
            return previewItemOrder.compactMap { store.itemIndex[$0] }
        }
        let itemsByID = store.itemIndex
        return LauncherOrder.reconciling(previewItemOrder, available: items.map(\.id))
            .compactMap { itemsByID[$0] }
    }

    var body: some View {
        GeometryReader { proxy in
            let metrics = LauncherGridMetrics(availableSize: proxy.size, iconSize: settings.launcherIconSize)
            let allItems = visibleItems
            let pageCount = max(1, Int(ceil(Double(allItems.count) / Double(metrics.itemsPerPage))))
            let currentPage = min(max(page ?? 0, 0), pageCount - 1)

            ZStack {
                VStack(spacing: 0) {
                    header
                        .frame(height: 72)
                        .padding(.horizontal, 26)

                    Divider().opacity(0.32)

                    pagedGrid(
                        items: allItems,
                        metrics: metrics,
                        pageCount: pageCount,
                        availableSize: proxy.size
                    )

                    pageDots(count: pageCount, current: currentPage)
                        .frame(height: 38)
                }

                if openGroup != nil {
                    Color.black.opacity(0.22).ignoresSafeArea()
                        .transition(.opacity)
                        .onTapGesture {
                            withAnimation(.spring(response: 0.24, dampingFraction: 0.9)) {
                                openGroup = nil
                            }
                        }
                        .zIndex(9)
                }

                if let group = openGroup {
                    groupOverlay(group, availableSize: proxy.size, metrics: metrics)
                        .transition(.scale(scale: 0.82).combined(with: .opacity))
                        .zIndex(10)
                }
            }
            .onChange(of: query) { _ in page = 0 }
            .onChange(of: metrics.itemsPerPage) { _ in page = min(page ?? 0, pageCount - 1) }
            .onReceive(NotificationCenter.default.publisher(for: .launcherWillPresent)) { _ in
                openGroup = nil
                draggedItemID = nil
                previewItemOrder = nil
                dragPreviewPlacement = nil
            }
            .alert("更名", isPresented: Binding(
                get: { renameApp != nil },
                set: { if !$0 { renameApp = nil } }
            ), presenting: renameApp) { app in
                TextField("应用名称", text: Binding(
                    get: { renameApp?.displayName ?? "" },
                    set: { renameApp?.alias = $0 }
                ))
                Button("取消", role: .cancel) { renameApp = nil }
                Button("保存") {
                    store.rename(appID: app.id, to: renameApp?.alias ?? "")
                    renameApp = nil
                }
            }
            .alert("分组名称", isPresented: Binding(
                get: { renameGroup != nil },
                set: { if !$0 { renameGroup = nil } }
            ), presenting: renameGroup) { group in
                TextField("分组名称", text: Binding(
                    get: { renameGroup?.name ?? "" },
                    set: { renameGroup?.name = $0 }
                ))
                Button("取消", role: .cancel) { renameGroup = nil }
                Button("保存") {
                    store.rename(groupID: group.id, to: renameGroup?.name ?? "")
                    renameGroup = nil
                }
            }
            .alert("确认操作", isPresented: Binding(
                get: { pendingRemoval != nil },
                set: { if !$0 { pendingRemoval = nil } }
            ), presenting: pendingRemoval) { removal in
                Button("取消", role: .cancel) { pendingRemoval = nil }
                Button(removal.1 ? "移除并清理" : "移到废纸篓", role: .destructive) {
                    if removal.1 {
                        store.uninstallAndClean(removal.0)
                    } else {
                        store.moveToTrash(removal.0)
                    }
                    pendingRemoval = nil
                }
            } message: { removal in
                Text(removal.1
                     ? "将移除 \(removal.0.displayName)，并清理当前用户下与其 Bundle ID 对应的数据。"
                     : "将把 \(removal.0.displayName) 移到废纸篓。")
            }
            .alert("启动器", isPresented: Binding(
                get: { store.presentedError != nil },
                set: { if !$0 { store.presentedError = nil } }
            )) {
                Button("好") { store.presentedError = nil }
            } message: {
                Text(store.presentedError ?? "")
            }
        }
        .frame(minWidth: LauncherWindowGeometry.minimumSize.width, minHeight: LauncherWindowGeometry.minimumSize.height)
        .onAppear { LauncherIconLoader.shared.prefetch(allAppBundleURLs) }
        .preferredColorScheme(settings.appAppearance == "light" ? .light : (settings.appAppearance == "dark" ? .dark : nil))
    }

    @ViewBuilder
    private func pagedGrid(
        items: [LauncherItem],
        metrics: LauncherGridMetrics,
        pageCount: Int,
        availableSize: CGSize
    ) -> some View {
        Group {
            if #available(macOS 14.0, *) {
            ScrollView(.horizontal) {
                LazyHStack(spacing: 0) {
                    ForEach(0..<pageCount, id: \.self) { pageIndex in
                        pageGrid(items: items, pageIndex: pageIndex, metrics: metrics)
                            .frame(width: availableSize.width)
                            .id(pageIndex)
                    }
                }
                .scrollTargetLayout()
            }
            .scrollIndicators(.hidden)
            .scrollTargetBehavior(.paging)
            .scrollPosition(id: $page)
            .onReceive(NotificationCenter.default.publisher(for: .launcherMouseWheelPage)) { notification in
                guard let direction = notification.object as? CGFloat else { return }
                stepPage(direction: direction, pageCount: pageCount)
            }
            .simultaneousGesture(pageGesture(pageCount: pageCount))
            .simultaneousGesture(iconMagnificationGesture)
            } else {
            pageGrid(items: items, pageIndex: page ?? 0, metrics: metrics)
                .contentShape(Rectangle())
                .gesture(pageGesture(pageCount: pageCount))
            .simultaneousGesture(iconMagnificationGesture)
            }
        }
        .onDrop(
            of: [UTType.launcherItem],
            delegate: LauncherGridDropDelegate(
                draggedItemID: $draggedItemID,
                previewItemOrder: $previewItemOrder,
                dragPreviewPlacement: $dragPreviewPlacement,
                dragSessionID: $dragSessionID,
                dragCleanupWorkItem: $dragCleanupWorkItem
            )
        )
    }

    private func pageGrid(items: [LauncherItem], pageIndex: Int, metrics: LauncherGridMetrics) -> some View {
        let start = pageIndex * metrics.itemsPerPage
        let end = min(start + metrics.itemsPerPage, items.count)
        let pageItems = start < end ? Array(items[start..<end]) : []
        return LazyVGrid(
            columns: Array(
                repeating: GridItem(.flexible(minimum: 88), spacing: LauncherGridMetrics.columnSpacing),
                count: metrics.columns
            ),
            spacing: LauncherGridMetrics.rowSpacing
        ) {
            ForEach(pageItems) { item in
                tile(for: item)
                    .frame(height: settings.launcherIconSize + 38)
                    .scaleEffect(pinchScale)
                    // 拖动中的图标和当前光标压住的目标格都隐藏：
                    // 只保留跟随指针的拖拽影像，落点处不会出现
                    // “拖影 + 目标图标”两个图标叠在一起。
                    .opacity(
                        (draggedItemID == item.id || dragPreviewPlacement?.targetID == item.id) ? 0 : 1
                    )
            }
        }
        .padding(.horizontal, 36)
        .padding(.top, 28)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
    }

    private var iconMagnificationGesture: some Gesture {
        MagnificationGesture(minimumScaleDelta: 0.002)
            .updating($pinchScale) { value, scale, _ in
                scale = clampedIconScale(value)
            }
            .onEnded { value in
                let size = settings.launcherIconSize * clampedIconScale(value)
                settings.launcherIconSize = (size / 2).rounded() * 2
            }
    }

    private func clampedIconScale(_ scale: CGFloat) -> CGFloat {
        min(120 / settings.launcherIconSize, max(56 / settings.launcherIconSize, scale))
    }

    private func stepPage(direction: CGFloat, pageCount: Int) {
        let now = ProcessInfo.processInfo.systemUptime
        guard now - lastWheelPageTime > 0.22 else { return }
        lastWheelPageTime = now
        withAnimation(.easeOut(duration: 0.24)) {
            let current = page ?? 0
            page = direction < 0 ? min(current + 1, pageCount - 1) : max(current - 1, 0)
        }
    }

    private var header: some View {
        HStack(spacing: 18) {
            HStack(spacing: 12) {
                Image(systemName: "magnifyingglass")
                    .font(.system(size: 23, weight: .regular))
                    .foregroundStyle(.secondary)
                TextField("搜索应用", text: $query)
                    .textFieldStyle(.plain)
                    .font(.system(size: 22, weight: .medium))
                    .focused($searchFocused)
                if !query.isEmpty {
                    Button { query = "" } label: {
                        Image(systemName: "xmark.circle.fill")
                    }
                    .buttonStyle(.plain)
                    .foregroundStyle(.secondary)
                }
            }
            .frame(maxWidth: 430)

            LauncherWindowDragRegion()

            Menu {
                Button("重新扫描") { store.scan() }
                Button("关闭") { onDismiss() }
            } label: {
                Image(systemName: "ellipsis.circle")
                    .font(.system(size: 25, weight: .regular))
            }
            .menuStyle(.borderlessButton)
            .frame(width: 36)
        }
    }

    @ViewBuilder
    private func tile(for item: LauncherItem) -> some View {
        switch item {
        case .app(let app):
            let itemID = LauncherItemID.app(app.id)
            let appTile = LauncherAppTile(app: app, iconSize: settings.launcherIconSize) {
                onOpen(app)
            }
            .equatable()
            .contextMenu { appMenu(app) }
            if isBrowsingTopLevel {
                appTile
                    .onDrag { beginDragging(itemID) }
                    .onDrop(
                        of: [UTType.launcherItem],
                        delegate: LauncherItemDropDelegate(
                            targetID: itemID,
                            targetWidth: settings.launcherIconSize + 38,
                            draggedItemID: $draggedItemID,
                            previewItemOrder: $previewItemOrder,
                            dragPreviewPlacement: $dragPreviewPlacement,
                            dragSessionID: $dragSessionID,
                            dragCleanupWorkItem: $dragCleanupWorkItem,
                            store: store
                        )
                    )
            } else {
                appTile
            }
        case .group(let group):
            let itemID = LauncherItemID.group(group.id)
            let previewApps = group.appIDs.prefix(9).compactMap(store.app(withID:))
            LauncherGroupTile(group: group, previewApps: previewApps, iconSize: settings.launcherIconSize) {
                withAnimation(.spring(response: 0.28, dampingFraction: 0.86)) {
                    openGroup = group
                }
            }
            .equatable()
            .onDrag { beginDragging(itemID) }
            .onDrop(
                of: [UTType.launcherItem],
                delegate: LauncherItemDropDelegate(
                    targetID: itemID,
                    targetWidth: settings.launcherIconSize + 38,
                    draggedItemID: $draggedItemID,
                    previewItemOrder: $previewItemOrder,
                    dragPreviewPlacement: $dragPreviewPlacement,
                    dragSessionID: $dragSessionID,
                    dragCleanupWorkItem: $dragCleanupWorkItem,
                    store: store
                )
            )
            .contextMenu {
                Button("更名") { renameGroup = group }
                Divider()
                Button("解散文件夹", role: .destructive) {
                    store.dissolve(groupID: group.id)
                    if openGroup?.id == group.id {
                        withAnimation(.spring(response: 0.24, dampingFraction: 0.9)) {
                            openGroup = nil
                        }
                    }
                }
            }
        }
    }

    @ViewBuilder
    private func appMenu(_ app: LauncherApp) -> some View {
        Button("更名") {
            var copy = app
            copy.alias = app.displayName
            renameApp = copy
        }
        if !store.groups.isEmpty {
            Menu("移入分组") {
                ForEach(store.groups) { group in
                    Button(group.name) { store.move(appID: app.id, toGroup: group.id) }
                }
            }
        }
        Divider()
        Button("移到废纸篓") { pendingRemoval = (app, false) }
        Button("移除并清理") { pendingRemoval = (app, true) }
    }

    private func beginDragging(_ itemID: String) -> NSItemProvider {
        cancelPendingCleanup()
        draggedItemID = itemID
        previewItemOrder = store.itemIDs
        dragBaseGeneration = store.itemGeneration
        dragPreviewPlacement = nil
        return launcherItemProvider(for: itemID)
    }

    private func cancelPendingCleanup() {
        dragCleanupWorkItem?.cancel()
        dragCleanupWorkItem = nil
        dragSessionID &+= 1
    }

    private func groupOverlay(
        _ group: LauncherGroup,
        availableSize: CGSize,
        metrics: LauncherGridMetrics
    ) -> some View {
        let apps = group.appIDs.compactMap(store.app(withID:))
        let overlayHeight = max(260, availableSize.height - 112)
        let content = ScrollView(.vertical) {
            LazyVGrid(
                columns: Array(repeating: GridItem(.flexible()), count: metrics.folderColumns),
                spacing: 22
            ) {
                ForEach(apps) { app in
                    LauncherAppTile(app: app, iconSize: min(settings.launcherIconSize, 82)) {
                        onOpen(app)
                    }
                    .contextMenu {
                        Button("移出分组") {
                            store.removeFromGroups(appID: app.id)
                            openGroup = store.groups.first { $0.id == group.id }
                        }
                        appMenu(app)
                    }
                }
            }
            .padding(.horizontal, 4)
            .padding(.vertical, 12)
        }
        return folderScrollChrome(content, group: group)
        .padding(.horizontal, 28)
        .frame(width: metrics.folderOverlayWidth)
        .frame(maxHeight: overlayHeight)
        .launcherFolderGlass(cornerRadius: 24)
        .shadow(color: .black.opacity(0.25), radius: 30, y: 14)
    }

    @ViewBuilder
    private func folderScrollChrome<Content: View>(_ content: Content, group: LauncherGroup) -> some View {
        if #available(macOS 26.0, *) {
            content
                .scrollEdgeEffectStyle(.soft, for: [.top, .bottom])
                .safeAreaInset(edge: .top, spacing: 0) { groupHeader(group) }
                .safeAreaInset(edge: .bottom, spacing: 0) { Color.clear.frame(height: 24) }
        } else {
            content
                .launcherFolderScrollEdgeFade()
                .safeAreaInset(edge: .top, spacing: 0) { groupHeader(group) }
                .safeAreaInset(edge: .bottom, spacing: 0) { Color.clear.frame(height: 24) }
        }
    }

    private func groupHeader(_ group: LauncherGroup) -> some View {
        ZStack {
            Text(group.name)
                .font(.system(size: 21, weight: .semibold))
                .lineLimit(1)
                .frame(maxWidth: .infinity)
            HStack {
                Spacer()
                Button {
                    withAnimation(.spring(response: 0.24, dampingFraction: 0.9)) { openGroup = nil }
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.system(size: 22))
                }
                .buttonStyle(.plain)
                .foregroundStyle(.secondary)
            }
        }
        .frame(height: 72)
    }

    private func pageDots(count: Int, current: Int) -> some View {
        HStack(spacing: 10) {
            ForEach(0..<count, id: \.self) { index in
                Button { withAnimation(.easeOut(duration: 0.24)) { page = index } } label: {
                    Circle()
                        .fill(index == current ? Color.primary.opacity(0.72) : Color.primary.opacity(0.22))
                        .frame(width: 8, height: 8)
                }
                .buttonStyle(.plain)
            }
        }
    }

    private func pageGesture(pageCount: Int) -> some Gesture {
        DragGesture(minimumDistance: 28)
            .onEnded { value in
                guard pageCount > 1,
                      openGroup == nil,
                      draggedItemID == nil,
                      abs(value.translation.width) > abs(value.translation.height)
                else { return }
                withAnimation(.easeOut(duration: 0.18)) {
                    let current = page ?? 0
                    if value.translation.width < 0 { page = min(current + 1, pageCount - 1) }
                    else { page = max(current - 1, 0) }
                }
            }
    }

}

private struct LauncherWindowDragRegion: NSViewRepresentable {
    func makeNSView(context _: Context) -> NSView { LauncherWindowDragView() }
    func updateNSView(_: NSView, context _: Context) {}
}

private final class LauncherWindowDragView: NSView {
    override var mouseDownCanMoveWindow: Bool { true }
}

private extension UTType {
    static let launcherItem = UTType(exportedAs: "com.snapclick.launcher-item")
}

private func launcherItemProvider(for itemID: String) -> NSItemProvider {
    let provider = NSItemProvider()
    provider.registerDataRepresentation(
        forTypeIdentifier: UTType.launcherItem.identifier,
        visibility: .ownProcess
    ) { completion in
        completion(itemID.data(using: .utf8), nil)
        return nil
    }
    return provider
}

private struct LauncherDragPreviewPlacement: Equatable {
    let targetID: String
    let intent: LauncherDropIntent
}

private struct LauncherItemDropDelegate: DropDelegate {
    let targetID: String
    let targetWidth: CGFloat
    @Binding var draggedItemID: String?
    @Binding var previewItemOrder: [String]?
    @Binding var dragPreviewPlacement: LauncherDragPreviewPlacement?
    @Binding var dragSessionID: Int
    @Binding var dragCleanupWorkItem: DispatchWorkItem?
    let store: LauncherStore

    func validateDrop(info _: DropInfo) -> Bool {
        guard let draggedItemID else { return false }
        return draggedItemID != targetID
    }

    func dropEntered(info: DropInfo) {
        cancelPendingCleanup()
        updatePreview(info: info)
    }

    func dropUpdated(info: DropInfo) -> DropProposal? {
        updatePreview(info: info)
        return DropProposal(operation: .move)
    }

    func dropExited(info _: DropInfo) {}

    func performDrop(info: DropInfo) -> Bool {
        guard let expectedSourceID = draggedItemID,
              expectedSourceID != targetID,
              let provider = info.itemProviders(for: [UTType.launcherItem]).first else { return false }
        cancelPendingCleanup()
        let intent = LauncherDropIntent.resolve(x: info.location.x, width: targetWidth)
        provider.loadDataRepresentation(forTypeIdentifier: UTType.launcherItem.identifier) { data, _ in
            guard let data,
                  let sourceID = String(data: data, encoding: .utf8),
                  sourceID == expectedSourceID else { return }
            DispatchQueue.main.async {
                withAnimation(.spring(response: 0.22, dampingFraction: 0.82)) {
                    applyDrop(sourceID: sourceID, targetID: targetID, intent: intent, store: store)
                }
                draggedItemID = nil
                previewItemOrder = nil
                dragPreviewPlacement = nil
            }
        }
        return true
    }

    private func updatePreview(info: DropInfo) {
        guard let sourceID = draggedItemID,
              sourceID != targetID else { return }
        let intent = LauncherDropIntent.resolve(x: info.location.x, width: targetWidth)
        let placement = LauncherDragPreviewPlacement(targetID: targetID, intent: intent)
        guard placement != dragPreviewPlacement else { return }
        let currentOrder = previewItemOrder ?? store.itemIDs
        let updatedOrder: [String]
        switch intent {
        case .reorderBefore:
            updatedOrder = LauncherOrder.moving(currentOrder, sourceID: sourceID, targetID: targetID, after: false)
        case .createGroup:
            updatedOrder = currentOrder
        case .reorderAfter:
            updatedOrder = LauncherOrder.moving(currentOrder, sourceID: sourceID, targetID: targetID, after: true)
        }
        guard updatedOrder != currentOrder else {
            dragPreviewPlacement = placement
            return
        }
        withAnimation(.interactiveSpring(response: 0.18, dampingFraction: 0.88, blendDuration: 0.06)) {
            previewItemOrder = updatedOrder
            dragPreviewPlacement = placement
        }
    }

    private func cancelPendingCleanup() {
        dragCleanupWorkItem?.cancel()
        dragCleanupWorkItem = nil
        dragSessionID &+= 1
    }

    private func applyDrop(
        sourceID: String,
        targetID: String,
        intent: LauncherDropIntent,
        store: LauncherStore
    ) {
        if intent == .createGroup,
           let sourceAppID = LauncherItemID.appID(from: sourceID) {
            if let targetAppID = LauncherItemID.appID(from: targetID) {
                store.createGroup(sourceID: sourceAppID, targetID: targetAppID)
                return
            }
            if let targetGroupID = LauncherItemID.groupID(from: targetID) {
                store.move(appID: sourceAppID, toGroup: targetGroupID)
                return
            }
        }
        let after: Bool
        switch intent {
        case .reorderBefore: after = false
        case .reorderAfter: after = true
        case .createGroup: after = true
        }
        store.move(itemID: sourceID, relativeTo: targetID, after: after)
    }
}

private struct LauncherGridDropDelegate: DropDelegate {
    @Binding var draggedItemID: String?
    @Binding var previewItemOrder: [String]?
    @Binding var dragPreviewPlacement: LauncherDragPreviewPlacement?
    @Binding var dragSessionID: Int
    @Binding var dragCleanupWorkItem: DispatchWorkItem?

    func validateDrop(info _: DropInfo) -> Bool { draggedItemID != nil }

    func dropExited(info _: DropInfo) {
        dragCleanupWorkItem?.cancel()
        let sessionID = dragSessionID
        let cleanup = DispatchWorkItem {
            guard dragSessionID == sessionID else { return }
            withAnimation(.interactiveSpring(response: 0.18, dampingFraction: 0.88, blendDuration: 0.06)) {
                previewItemOrder = nil
                dragPreviewPlacement = nil
            }
            draggedItemID = nil
            dragCleanupWorkItem = nil
        }
        dragCleanupWorkItem = cleanup
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.08, execute: cleanup)
    }

    func performDrop(info _: DropInfo) -> Bool { false }
}

struct LauncherSettingsView: View {
    @ObservedObject private var settings = AppSettings.shared
    @State private var screenRefresh = UUID()

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            SectionLabel(title: "启动器", icon: "square.grid.3x3", color: .blue)

            DesignCard {
                ToggleRow(title: "启用启动器", description: "显示本机应用、分组和启动器内搜索", isOn: $settings.launcherEnabled)
                CardDivider()
                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("图标尺寸").font(.system(size: 13, weight: .medium))
                        Text("窗口变大时自动增加行列数量").font(.system(size: 11)).foregroundStyle(.secondary)
                    }
                    Spacer()
                    Text("\(Int(settings.launcherIconSize)) px")
                        .font(.system(size: 12, weight: .semibold, design: .monospaced))
                        .foregroundStyle(DT.accent)
                        .frame(width: 58, alignment: .trailing)
                }
                .padding(.horizontal, DT.rowPadH)
                .padding(.top, DT.rowPadV)
                Slider(value: $settings.launcherIconSize, in: 56...120, step: 2)
                    .tint(DT.accent)
                    .padding(.horizontal, DT.rowPadH)
                    .padding(.bottom, DT.rowPadV)
                CardDivider()
                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("液态玻璃折射半径").font(.system(size: 13, weight: .medium))
                        Text("调节窗口玻璃边缘的折射范围").font(.system(size: 11)).foregroundStyle(.secondary)
                    }
                    Spacer()
                    Text("\(Int(settings.launcherGlassRadius)) px")
                        .font(.system(size: 12, weight: .semibold, design: .monospaced))
                        .foregroundStyle(DT.accent)
                        .frame(width: 58, alignment: .trailing)
                }
                .padding(.horizontal, DT.rowPadH)
                .padding(.top, DT.rowPadV)
                Slider(value: $settings.launcherGlassRadius, in: 16...48, step: 1)
                    .tint(DT.accent)
                    .padding(.horizontal, DT.rowPadH)
                    .padding(.bottom, DT.rowPadV)
                CardDivider()
                ToggleRow(title: "锁定水平居中", description: "拖动顶部时只允许窗口上下移动", isOn: $settings.launcherLockHorizontalCenter)
                CardDivider()
                ToggleRow(title: "接管系统启动器", description: "使用 F4/启动台键和四指或五指合拢打开 SnapClick 启动器", isOn: $settings.launcherSystemTakeover)
                CardDivider()
                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("打开启动器").font(.system(size: 13, weight: .medium))
                        Text("预览当前窗口尺寸和图标布局").font(.system(size: 11)).foregroundStyle(.secondary)
                    }
                    Spacer()
                    Button("打开") { LauncherWindowController.shared.show() }
                }
                .padding(.horizontal, DT.rowPadH)
                .padding(.vertical, DT.rowPadV)
            }

            SectionLabel(title: "屏幕触发角", icon: "rectangle.inset.filled.and.cursorarrow", color: .orange)
            Text("每块屏幕独立设置；首次默认启用右下角。将指针停留在角落即可打开启动器。")
                .font(.system(size: 11))
                .foregroundStyle(.secondary)

            ForEach(Array(NSScreen.screens.enumerated()), id: \.offset) { _, screen in
                screenCard(screen)
            }
            .id(screenRefresh)
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didChangeScreenParametersNotification)) { _ in
            screenRefresh = UUID()
        }
    }

    private func screenCard(_ screen: NSScreen) -> some View {
        let selected = LauncherCornerConfiguration.corners(for: screen)
        let systemCorners = SystemHotCornerState.current
        return DesignCard {
            VStack(alignment: .leading, spacing: 12) {
                HStack {
                    Image(systemName: "display").foregroundStyle(DT.accent)
                    Text(screen.localizedName).font(.system(size: 13, weight: .semibold))
                    Spacer()
                }
                LazyVGrid(columns: Array(repeating: GridItem(.flexible()), count: 2), spacing: 8) {
                    ForEach(LauncherCorner.allCases) { corner in
                        Toggle(isOn: Binding(
                            get: { selected.contains(corner) },
                            set: { enabled in
                                LauncherTriggerController.shared.setCorner(corner, enabled: enabled, for: screen)
                                screenRefresh = UUID()
                            }
                        )) {
                            HStack(spacing: 5) {
                                Text(corner.title + (corner == .bottomRight ? "（默认）" : "")).font(.system(size: 12))
                                if systemCorners.conflicts(with: corner) {
                                    Image(systemName: "exclamationmark.triangle.fill")
                                        .font(.system(size: 10))
                                        .foregroundStyle(.orange)
                                        .help("与 macOS 触发角冲突")
                                }
                            }
                        }
                        .toggleStyle(.switch)
                    }
                }
            }
            .padding(.horizontal, DT.rowPadH)
            .padding(.vertical, DT.rowPadV)
        }
    }
}

private struct LauncherAppTile: View, Equatable {
    let app: LauncherApp
    let iconSize: CGFloat
    let action: () -> Void

    static func == (lhs: LauncherAppTile, rhs: LauncherAppTile) -> Bool {
        lhs.app == rhs.app && lhs.iconSize == rhs.iconSize
    }

    var body: some View {
        Button(action: action) {
            VStack(spacing: 8) {
                LauncherAppIcon(app: app, size: iconSize)
                    .frame(width: iconSize, height: iconSize)
                    .shadow(color: .black.opacity(0.30), radius: 4.5, y: 2)
                Text(app.displayName)
                    .font(.system(size: 13.5, weight: .medium))
                    .foregroundStyle(.primary)
                    .lineLimit(1)
                    .truncationMode(.tail)
                    .frame(maxWidth: iconSize + 38)
            }
            .frame(width: iconSize + 38)
            .contentShape(Rectangle())
        }
        .buttonStyle(LauncherTileButtonStyle())
        .accessibilityLabel(app.displayName)
    }
}

private struct LauncherGroupTile: View, Equatable {
    let group: LauncherGroup
    let previewApps: [LauncherApp]
    let iconSize: CGFloat
    let action: () -> Void

    private var miniIconSize: CGFloat { max(14, (iconSize - 18) / 3) }

    static func == (lhs: LauncherGroupTile, rhs: LauncherGroupTile) -> Bool {
        lhs.group == rhs.group && lhs.previewApps == rhs.previewApps && lhs.iconSize == rhs.iconSize
    }

    var body: some View {
        Button(action: action) {
            VStack(spacing: 8) {
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 3), count: 3), spacing: 3) {
                    ForEach(previewApps) { app in
                        LauncherAppIcon(app: app, size: miniIconSize)
                            .frame(width: miniIconSize, height: miniIconSize)
                    }
                }
                .padding(8)
                .frame(width: iconSize, height: iconSize)
                .background(.thinMaterial, in: RoundedRectangle(cornerRadius: iconSize * 0.2, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: iconSize * 0.2).stroke(.white.opacity(0.4), lineWidth: 0.6))
                .shadow(color: .black.opacity(0.34), radius: 4.5, y: 2)
                Text(group.name)
                    .font(.system(size: 13.5, weight: .medium))
                    .foregroundStyle(.primary)
                    .lineLimit(1)
            }
        }
        .frame(width: iconSize + 38)
        .buttonStyle(LauncherTileButtonStyle())
    }
}

private struct LauncherAppIcon: View {
    let app: LauncherApp
    let size: CGFloat
    @State private var image: NSImage?

    init(app: LauncherApp, size: CGFloat) {
        self.app = app
        self.size = size
        // 拖拽重排会让 tile 重新构建一次；缓存里已有图标时直接同步取出，
        // 避免重建瞬间闪一下进度占位符。
        _image = State(initialValue: LauncherIconLoader.shared.cachedImage(for: app.bundleURL))
    }

    var body: some View {
        Group {
            if let image {
                Image(nsImage: image)
                    .resizable()
                    .interpolation(.high)
                    .aspectRatio(contentMode: .fit)
            } else {
                RoundedRectangle(cornerRadius: size * 0.2, style: .continuous)
                    .fill(.white.opacity(0.18))
                    .overlay(ProgressView().controlSize(.small))
            }
        }
        .task(id: app.bundleURL.path) {
            image = await LauncherIconLoader.shared.image(for: app.bundleURL)
        }
    }
}

private extension View {
    @ViewBuilder
    func launcherFolderGlass(cornerRadius: CGFloat) -> some View {
        if #available(macOS 26.0, *) {
            background { LauncherFolderGlassView(cornerRadius: cornerRadius) }
        } else {
            background {
                ZStack {
                    RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                        .fill(.regularMaterial)
                    RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                        .fill(Color.white.opacity(0.82))
                }
            }
        }
    }

    @ViewBuilder
    func launcherFolderScrollEdgeFade() -> some View {
        if #available(macOS 26.0, *) {
            scrollEdgeEffectStyle(.soft, for: [.top, .bottom])
        } else {
            mask(
                LinearGradient(
                    stops: [
                        .init(color: .clear, location: 0),
                        .init(color: .black, location: 0.04),
                        .init(color: .black, location: 0.94),
                        .init(color: .clear, location: 1),
                    ],
                    startPoint: .top,
                    endPoint: .bottom
                )
            )
        }
    }
}

@available(macOS 26.0, *)
private struct LauncherFolderGlassView: NSViewRepresentable {
    let cornerRadius: CGFloat

    func makeNSView(context: Context) -> NSGlassEffectView {
        let glass = NSGlassEffectView()
        glass.style = .regular
        glass.cornerRadius = cornerRadius
        glass.tintColor = NSColor.white.withAlphaComponent(0.82)
        return glass
    }

    func updateNSView(_ glass: NSGlassEffectView, context: Context) {
        glass.cornerRadius = cornerRadius
        glass.tintColor = NSColor.white.withAlphaComponent(0.82)
    }
}

private final class LauncherIconLoader: @unchecked Sendable {
    static let shared = LauncherIconLoader()

    private static let pixelSize = 256
    private let cache: NSCache<NSString, NSImage> = {
        let cache = NSCache<NSString, NSImage>()
        cache.totalCostLimit = 32 * 1024 * 1024
        return cache
    }()
    private let queue: OperationQueue = {
        let queue = OperationQueue()
        queue.name = "com.snapclick.launcher-icons"
        queue.qualityOfService = .utility
        queue.maxConcurrentOperationCount = 4
        return queue
    }()
    private let requestCoordinator = LauncherIconRequestCoordinator<NSImage>()

    func cachedImage(for url: URL) -> NSImage? {
        cache.object(forKey: url.path as NSString)
    }

    /// 后台把全部图标预热进缓存：翻页时新页第一次出现只需要取缓存，
    /// 不会在滑动动画中间做解码和占位符替换。
    func prefetch(_ urls: [URL]) {
        for url in urls {
            if cache.object(forKey: url.path as NSString) != nil { continue }
            Task(priority: .utility) { _ = await image(for: url) }
        }
    }

    func image(for url: URL) async -> NSImage {        let path = url.path
        let key = path as NSString
        if let cached = cache.object(forKey: key) { return cached }
        return await withCheckedContinuation { continuation in
            let owner = requestCoordinator.register(key: path) { image in
                continuation.resume(returning: image)
            }
            guard owner else { return }
            let iconSignpostID = OSSignpostID(log: launcherIconPerformanceLog)
            os_signpost(.begin, log: launcherIconPerformanceLog, name: "launcher.icon", signpostID: iconSignpostID)
            queue.addOperation { [self] in
                let key = path as NSString
                if let cached = cache.object(forKey: key) {
                    requestCoordinator.finish(key: path, value: cached)
                    os_signpost(.end, log: launcherIconPerformanceLog, name: "launcher.icon", signpostID: iconSignpostID)
                    return
                }
                let image = autoreleasepool {
                    LauncherIconRasterizer.render(
                        NSWorkspace.shared.icon(forFile: path),
                        pixelSize: Self.pixelSize
                    ) ?? NSImage(size: NSSize(width: Self.pixelSize, height: Self.pixelSize))
                }
                cache.setObject(
                    image,
                    forKey: key,
                    cost: LauncherIconRasterizer.cost(pixelSize: Self.pixelSize)
                )
                requestCoordinator.finish(key: path, value: image)
                os_signpost(.end, log: launcherIconPerformanceLog, name: "launcher.icon", signpostID: iconSignpostID)
            }
        }
    }
}

extension Notification.Name {
    static let launcherMouseWheelPage = Notification.Name("LauncherMouseWheelPage")
    static let launcherWillPresent = Notification.Name("LauncherWillPresent")
}

private struct LauncherTileButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? 0.94 : 1)
            .animation(.easeOut(duration: 0.1), value: configuration.isPressed)
    }
}
