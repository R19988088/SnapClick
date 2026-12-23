# 启动器与 Dock 缩略图性能实现计划

> **面向 AI 代理的工作者：** 必需子技能：使用 superpowers:subagent-driven-development（推荐）或 superpowers:executing-plans 逐任务实现此计划。步骤使用复选框（`- [ ]`）语法来跟踪进度。

**目标：** 在不降低启动器和 Dock 缩略图视觉质量的前提下，缩短首次图标显示和多窗口缩略图填充时间，并补齐图标排序、文件夹收回及 8 列到 6 列的文件夹布局。

**架构：** 保留现有 `NSPanel`、SwiftUI 网格和 AppKit Dock 预览树。启动器直接缓存系统提供的多分辨率 `NSImage`，Store 只增加顺序移动与真正的目录事件防抖；Dock 保留现有 AX/CG 枚举和 ScreenCaptureKit 回退，仅把互不依赖的可见窗口截图由串行改为受控并发。

**技术栈：** Swift、SwiftUI、AppKit、CoreGraphics、ScreenCaptureKit、Swift Concurrency、shell 源契约测试。

**工作区约束：** 当前 `main` 含用户未提交改动，`Launcher/` 仍是未跟踪模块。本计划直接在当前工作区执行，不创建 worktree、不提交、不覆盖无关差异。

---

### 任务 1：启动器纯逻辑契约

**文件：**
- 修改：`SnapClick/Modules/Launcher/LauncherModels.swift`
- 修改：`scripts/test_launcher_models.swift`

- [ ] **步骤 1：为文件夹列数、弹层宽度和拖放意图写失败测试**

```swift
let eightColumns = LauncherGridMetrics(availableSize: CGSize(width: 1200, height: 700), iconSize: 88)
expect(eightColumns.columns == 8, "fixture must produce eight launcher columns")
expect(eightColumns.folderColumns == 6, "folder must inset one launcher column per side")
expect(abs(eightColumns.folderOverlayWidth - 841) < 0.001, "folder width must span the middle six tracks")

expect(LauncherDropIntent.resolve(x: 10, width: 120) == .reorderBefore, "leading edge must reorder before")
expect(LauncherDropIntent.resolve(x: 60, width: 120) == .createGroup, "center must create a group")
expect(LauncherDropIntent.resolve(x: 110, width: 120) == .reorderAfter, "trailing edge must reorder after")

expect(
    LauncherOrder.moving(["a", "b", "c"], sourceID: "c", targetID: "a", after: false) == ["c", "a", "b"],
    "reorder before must preserve all ids"
)
```

- [ ] **步骤 2：运行模型测试并确认新断言失败**

运行：

```bash
cp scripts/test_launcher_models.swift /tmp/main.swift
swiftc SnapClick/Modules/Launcher/LauncherModels.swift /tmp/main.swift -o /tmp/test_launcher_models
```

预期：因 `folderColumns`、`folderOverlayWidth`、`LauncherDropIntent` 或 `LauncherOrder` 尚不存在而编译失败。

- [ ] **步骤 3：加入最小纯逻辑实现**

```swift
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
```

`LauncherGridMetrics` 保存主网格实际轨道宽度，并以 `max(1, columns - 2)` 计算文件夹列数；弹层宽度覆盖主网格中间轨道。`LauncherOrder.moving` 对未知 ID、自身移动返回原数组，对前移和后移只做一次删除与插入。

- [ ] **步骤 4：重跑模型测试**

预期：输出 `launcher model tests passed`。

### 任务 2：启动器 Store 排序与扫描防抖

**文件：**
- 修改：`SnapClick/Modules/Launcher/LauncherStore.swift`
- 修改：`scripts/test_launcher_ui_contracts.sh`

- [ ] **步骤 1：扩展源契约并确认失败**

断言：

```bash
rg -q 'private var isScanning = false' "$store"
rg -q 'private var directoryRefreshWorkItem: DispatchWorkItem?' "$store"
rg -q 'directoryRefreshWorkItem?.cancel()' "$store"
rg -q 'func move(appID: String, relativeTo targetID: String, after: Bool)' "$store"
```

预期：当前 `isScanning` 仍为 `@Published`，且没有可取消防抖任务或排序 API，脚本失败。

- [ ] **步骤 2：实现排序写入**

`move(appID:relativeTo:after:)` 调用已测试的 `LauncherOrder.moving` 更新 `state.order`，仅当顺序变化时执行 `applyState()` 和 `saveState()`。

- [ ] **步骤 3：实现真正防抖并减少无效发布**

将未被 UI 使用的 `isScanning` 改为普通私有状态。目录事件到达时取消旧 `DispatchWorkItem`，只把最新任务安排到 worker 队列 0.5 秒后；`stop()` 同时取消该任务。

- [ ] **步骤 4：运行模型和 UI 契约测试**

预期：模型测试和 `Launcher UI contracts passed` 均通过。

### 任务 3：启动器拖拽、文件夹收回和 8 到 6 布局

**文件：**
- 修改：`SnapClick/Modules/Launcher/LauncherView.swift`
- 修改：`SnapClick/Modules/Launcher/LauncherWindowController.swift`
- 修改：`SnapClick/App/AppDelegate.swift`
- 修改：`scripts/test_launcher_ui_contracts.sh`
- 修改：`scripts/test_launcher_dock_helper_contract.sh`

- [ ] **步骤 1：添加失败的 UI 源契约**

断言以下行为存在：

```bash
rg -q 'metrics.folderColumns' "$view"
rg -q 'metrics.folderOverlayWidth' "$view"
rg -q 'LauncherDropIntent.resolve' "$view"
rg -q 'store.move(appID: sourceID, relativeTo: targetID, after:' "$view"
rg -q 'launcherWillPresent' "$view" "$window"
rg -q 'LauncherWindowController.shared.toggle()' "$delegate"
```

同时禁止 `groupOverlay` 重新出现固定 `count: 4` 和 `min(560`。

- [ ] **步骤 2：实现位置拖放且保留创建文件夹**

应用磁贴继续使用原生 `.onDrag`。DropDelegate 根据落点横向区域选择：左 30% 排到目标前、中央 40% 创建文件夹、右 30% 排到目标后；拖到现有文件夹仍加入文件夹。视觉层不增加编辑模式、抖动或占位图。

- [ ] **步骤 3：每次展示前收回文件夹状态**

`LauncherWindowController.show()` 在窗口显示前发布 `.launcherWillPresent`；`LauncherView` 收到后将 `openGroup` 置空。Dock helper 通知入口从幂等 `show()` 改为 `toggle()`，再次点击可收回整个启动器。

- [ ] **步骤 4：应用动态文件夹几何**

`groupOverlay` 接收根网格 `metrics`，使用 `metrics.folderColumns` 和 `metrics.folderOverlayWidth`。图标尺寸、22 点内部间距、玻璃、阴影、滚动边缘和动画保持不变。

- [ ] **步骤 5：运行启动器专项测试**

运行模型、UI、Dock helper 和 startup performance 契约，预期全部通过。

### 任务 4：删除启动器图标固定重采样

**文件：**
- 修改：`SnapClick/Modules/Launcher/LauncherView.swift`
- 修改：`scripts/test_launcher_ui_contracts.sh`

- [ ] **步骤 1：添加失败的性能契约**

```bash
if sed -n '/private final class LauncherIconLoader/,/^}/p' "$view" | rg -q 'CGContext\(|context\.draw|makeImage\(\)'; then
    echo "launcher icon loader must preserve native image representations" >&2
    exit 1
fi
```

预期：当前固定 256x256 `CGContext` 路径使脚本失败。

- [ ] **步骤 2：实现最小图标路径**

后台队列直接取得 `NSWorkspace.shared.icon(forFile:)` 并放入现有 `NSCache`，删除固定像素尺寸、CGContext 和重绘函数。保留 SwiftUI `.resizable()`、`.interpolation(.high)`、尺寸和阴影。

- [ ] **步骤 3：重跑性能契约**

预期：`Launcher UI contracts passed`。本机基线为 121 图标原生读取约 0.059 秒、额外重绘约 0.444 秒；修复后不再承担后者。

### 任务 5：Dock 缩略图并发加载

**文件：**
- 修改：`SnapClick/App/AppDelegate.swift`
- 修改：`scripts/test_dock_preview_close_contracts.sh`

- [ ] **步骤 1：写失败的串行捕获回归契约**

脚本要求 `loadThumbnails` 的可见窗口快路径使用 `withTaskGroup`，并禁止逐项创建任务后立即 `.value` 的串行形态：

```bash
rg -q 'withTaskGroup' <<<"$thumbnail_body"
if rg -Uq 'for request in missing.*Task\.detached.*\.value' <<<"$thumbnail_body"; then
    print -u2 'Dock visible thumbnails must not be captured serially'
    exit 1
fi
```

预期：当前 1685-1688 的串行循环使契约失败。

- [ ] **步骤 2：实现受控并发捕获**

使用 task group 并行处理当前应用的可见窗口，每个子任务只返回 `(windowID, NSImage?)`。主任务逐个接收结果并在 `MainActor` 更新现有 `PreviewTile`；保持取消检查、PID/fingerprint 防串图和 ScreenCaptureKit 最小化窗口回退。

- [ ] **步骤 3：不扩大修改范围**

不改变 `copyWindows`、AX/CG 匹配、面板尺寸、标题、关闭动画、玻璃和缩略图像素尺寸。当前代码已避免鼠标停留时重复枚举，也已缓存 `SCShareableContent`，本次不再添加第二层图片缓存。

- [ ] **步骤 4：运行 Dock 契约**

运行：

```bash
zsh scripts/test_dock_preview_close_contracts.sh
bash scripts/test_dock_window_control.sh
```

预期：输出 `Dock preview close contracts passed`，Dock window control 脚本通过。

### 任务 6：构建、签名与产物验证

**文件：**
- 不新增源文件；只生成 `build/DerivedData` 和 `dist/SnapClick.dmg`

- [ ] **步骤 1：运行全部专项契约**

运行启动器模型/UI/startup/Dock helper、Dock preview/window control，以及现有 icon cache performance 脚本。

- [ ] **步骤 2：Debug 编译**

```bash
xcodebuild -project SnapClick.xcodeproj -scheme SnapClick -configuration Debug CODE_SIGNING_ALLOWED=NO build
```

预期：`** BUILD SUCCEEDED **`。

- [ ] **步骤 3：签名 Release 编译**

```bash
xcodebuild -project SnapClick.xcodeproj -scheme SnapClick -configuration Release -destination 'platform=macOS' -derivedDataPath build/DerivedData DEVELOPMENT_TEAM=HQ6YY6QF8H CODE_SIGN_IDENTITY="Apple Development: esc_g@hotmail.com (72LZ3ELC38)" CODE_SIGN_STYLE=Manual build
```

- [ ] **步骤 4：打包并验证 DMG**

```bash
scripts/build_dmg.sh build/DerivedData/Build/Products/Release/SnapClick.app
codesign --verify --deep --strict build/DerivedData/Build/Products/Release/SnapClick.app
hdiutil verify dist/SnapClick.dmg
shasum -a 256 dist/SnapClick.dmg
```

预期：签名和 DMG 校验成功并记录 SHA-256。未收到推送指令，因此不 commit、不 push。
