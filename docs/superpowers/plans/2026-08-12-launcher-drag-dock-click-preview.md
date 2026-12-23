# 启动台拖拽稳定与 Dock 点击窗口预览实现计划

> **面向 AI 代理的工作者：** 必需子技能：使用 superpowers:subagent-driven-development（推荐）或 superpowers:executing-plans 逐任务实现此计划。步骤使用复选框（`- [ ]`）语法来跟踪进度。

**目标：** 消除启动台拖过图标时的一次反向对调，并把 Dock 应用图标左键行为改为：单窗口直接激活，多窗口弹出现有横向预览条，且不再触发 macOS 最小化/恢复缩放。

**架构：** 启动台继续使用稳定 ID 的临时预排，只修正 `.createGroup` 对预排顺序的处理。Dock 窗口控制复用现有 `FinderDockPreviewController`、窗口枚举、缩略图和激活路径，把 CGEvent tap 从只监听改为可拦截，并在回调返回前同步决定是否消费 Dock 左键；无窗口、未运行应用、右键和非 Dock 点击仍交给系统。

**技术栈：** Swift 5.9、SwiftUI `DropDelegate`、AppKit、ApplicationServices Accessibility、Core Graphics Event Tap、ScreenCaptureKit、shell 契约测试、`swiftc` 模型测试、Xcode。

---

## 范围与现状

### 修改文件

- `SnapClick/Modules/Launcher/LauncherView.swift`
  - 修正 `.createGroup` 悬停时的临时顺序，不修改图标、阴影、液态玻璃或持久化格式。
- `SnapClick/App/AppDelegate.swift`
  - 修改 `FinderDockPreviewController` 的事件 tap、点击分类和单/多窗口行为；复用现有 `presentPreview`、`activate`、窗口缓存和缩略图加载。
- `scripts/test_launcher_ui_contracts.sh`
  - 增加分组落点不得恢复 `store.topLevelItems` 的回归契约。
- `scripts/test_dock_window_control.sh`
  - 把旧的“点击时最小化/恢复全部窗口”契约替换为“同步拦截、单窗口激活、多窗口预览、无窗口透传”的契约。
- `scripts/test_dock_preview_close_contracts.sh`
  - 仅在现有关闭/异步缩略图契约需要适配新点击入口时修改。

### 不修改

- 不新增设置项；沿用 `dockWindowControlEnabled`。
- 不改变悬停预览的玻璃、指针、尺寸、缩略图质量、关闭按钮与横向滚动。
- 不改变 Dock 右键菜单、图标拖动、未运行应用启动和无窗口应用的系统行为。
- 不再调用 `setWindows(_:minimized:)` 处理 Dock 左键，不保留系统的最小化/恢复缩放。
- 不提交、不推送，保留工作区全部既有脏改动。

## 根因

### 启动台反向对调一次

`LauncherItemDropDelegate.updatePreview(info:)` 在 `.reorderBefore` / `.reorderAfter` 时使用当前 `previewItemOrder`，但进入目标中央 `.createGroup` 区域时把顺序替换为 `store.topLevelItems`。因此从边缘进入中央会执行一次“临时让位 -> 恢复原序”，视觉上就是两个图标交换后又反向交换一次。

### Dock 仍出现系统缩放

`FinderDockPreviewController` 的 event tap 使用 `.listenOnly`，回调无条件返回原事件。SnapClick 在异步主队列执行窗口最小化/恢复后，系统 Dock 仍收到同一组 mouseDown/mouseUp，于是继续播放系统缩放。仅修改 `setWindows` 无法阻止这一系统行为，必须在事件 tap 回调返回前消费被接管的左键事件。

## 点击行为矩阵

| 点击目标 | 窗口数 | SnapClick 行为 | 原 Dock 事件 |
|---|---:|---|---|
| 正在运行的应用 | 1 | 取消最小化并激活唯一窗口 | 消费 down/up |
| 正在运行的应用 | 2 或更多 | 固定显示该应用现有横向预览条 | 消费 down/up |
| 正在运行的应用 | 0 | 不处理，由 Dock 执行原行为 | 透传 |
| 未运行应用 | 不适用 | 由 Dock 启动应用 | 透传 |
| 文件夹、废纸篓、分隔区 | 不适用 | 系统原行为 | 透传 |
| 任意 Dock 项目右键 | 不适用 | 系统菜单原行为 | 透传 |
| 非 Dock 区域 | 不适用 | 不处理 | 透传 |

## 状态与事件规则

1. mouseDown 在 event tap 回调内识别 Dock 应用和可用窗口。
2. 只有窗口数至少为 1 时才建立 `pendingDockClick`，并返回 `nil` 消费 mouseDown。
3. mouseUp 只有在存在 pending、仍落在同一 Dock 图标内时才消费：
   - 1 个窗口：调用现有 `activate(_:)`。
   - 多个窗口：设置 `currentDockApp` 并调用 `presentPreview(_:for:)`；预览保持可点击，不执行收缩隐藏动画。
4. mouseUp 离开原图标时清理 pending；已经消费 mouseDown 的 mouseUp 也必须消费，避免把不完整点击交给 Dock。
5. event tap 被系统禁用时继续重新启用；停止功能时清空 pending。
6. 事件回调不等待 ScreenCaptureKit 缩略图。窗口列表用于同步分类，图片继续由现有异步加载路径填充。

## 任务 1：建立启动台拖拽红灯

**文件：**
- 修改：`scripts/test_launcher_ui_contracts.sh`
- 测试：`SnapClick/Modules/Launcher/LauncherView.swift`

- [ ] **步骤 1：增加失败契约**

从 `private func updatePreview(info:)` 提取函数体，并加入：

```bash
create_group_body="$(sed -n '/case \.createGroup:/,/case \.reorderAfter:/p' <<<"$preview_drop_body")"
if rg -Fq 'store.topLevelItems.map(\.id)' <<<"$create_group_body"; then
    echo "group hover must preserve the current preview order instead of swapping icons back" >&2
    exit 1
fi
rg -Fq 'updatedOrder = currentOrder' <<<"$create_group_body"
```

- [ ] **步骤 2：运行并确认红灯**

运行：`bash scripts/test_launcher_ui_contracts.sh`

预期：FAIL，信息为 `group hover must preserve the current preview order instead of swapping icons back`。

## 任务 2：最小修复启动台反向对调

**文件：**
- 修改：`SnapClick/Modules/Launcher/LauncherView.swift:553-576`
- 测试：`scripts/test_launcher_ui_contracts.sh`

- [ ] **步骤 1：修正分组落点的临时顺序**

把 `.createGroup` 分支从恢复持久顺序改成保持当前顺序：

```swift
case .createGroup:
    updatedOrder = currentOrder
```

`dragPreviewPlacement` 仍更新为当前 `.createGroup`，因此重复 `dropUpdated` 会被 `guard placement != dragPreviewPlacement` 去重；最终分组仍只在 `performDrop` 持久化。

- [ ] **步骤 2：验证绿灯**

运行：

```bash
bash scripts/test_launcher_ui_contracts.sh
mkdir -p /tmp/SnapClickLauncherModels-dock-click
cp scripts/test_launcher_models.swift /tmp/SnapClickLauncherModels-dock-click/main.swift
swiftc SnapClick/Modules/Launcher/LauncherModels.swift /tmp/SnapClickLauncherModels-dock-click/main.swift -o /tmp/SnapClickLauncherModels-dock-click/tests
/tmp/SnapClickLauncherModels-dock-click/tests
```

预期：UI contract 与 `launcher model tests passed`。

## 任务 3：建立 Dock 点击行为红灯

**文件：**
- 修改：`scripts/test_dock_window_control.sh`
- 测试：`SnapClick/App/AppDelegate.swift`

- [ ] **步骤 1：删除陈旧的最小化/恢复断言**

移除对下列旧路径的要求：

```text
shouldMinimizeOnDockClick(app:previews:)
setWindows(_:minimized:)
pendingDockClick.hadVisibleWindow
options: .listenOnly（仅限 FinderDockPreviewController）
```

- [ ] **步骤 2：增加同步消费与行为矩阵契约**

契约要求：

```bash
rg -Fq 'options: .defaultTap' <<<"$dock_controller_body"
rg -Fq 'return controller.handleEventTap(type: type, event: event)' <<<"$dock_controller_body"
rg -Fq 'private func handleEventTap(type: CGEventType, event: CGEvent) -> Unmanaged<CGEvent>?' <<<"$dock_controller_body"
rg -Fq 'previews.count == 1' <<<"$dock_click_body"
rg -Fq 'activate(previews[0])' <<<"$dock_click_body"
rg -Fq 'presentPreview(previews, for: dockApp)' <<<"$dock_click_body"
rg -Fq 'guard !previews.isEmpty else { return false }' <<<"$dock_click_body"
```

同时要求右键、mouseMoved、keyDown 返回原事件，并要求 pending 点击保存 `DockApp` 与 `[DockWindowPreview]`，不再保存 `hadVisibleWindow`。

- [ ] **步骤 3：运行并确认红灯**

运行：`bash scripts/test_dock_window_control.sh`

预期：FAIL，原因是 controller 仍使用 `.listenOnly`、回调总是返回原事件、左键仍调用 `setWindows`。

## 任务 4：实现可拦截的 Dock 单/多窗口点击

**文件：**
- 修改：`SnapClick/App/AppDelegate.swift:827-1133,1599-1648`
- 测试：`scripts/test_dock_window_control.sh`
- 测试：`scripts/test_dock_preview_close_contracts.sh`

- [ ] **步骤 1：收窄 pending 状态**

改为：

```swift
private var pendingDockClick: (app: DockApp, previews: [DockWindowPreview])?
```

- [ ] **步骤 2：把 Finder Dock event tap 改为 active tap**

仅修改 `FinderDockPreviewController.start()` 内的 tap：

```swift
eventTap = CGEvent.tapCreate(
    tap: .cgSessionEventTap,
    place: .headInsertEventTap,
    options: .defaultTap,
    eventsOfInterest: CGEventMask(eventMask),
    callback: callback,
    userInfo: Unmanaged.passUnretained(self).toOpaque()
)
```

不要修改 `WindowShakeController` 等其他 `.listenOnly` tap。

- [ ] **步骤 3：让回调同步返回消费决策**

保留 tap-disabled 的重新启用逻辑。mouseMoved、keyDown、rightMouseDown 继续入队并返回 `Unmanaged.passUnretained(event)`；leftMouseDown/leftMouseUp 调用同步入口：

```swift
return controller.handleEventTap(type: type, event: event)
```

`handleEventTap` 只返回两种结果：透传时返回原事件，接管时返回 `nil`。

- [ ] **步骤 4：同步处理 mouseDown**

在 mouseDown：

```swift
pendingDockClick = nil
let point = event.location
guard let dockApp = dockApp(atAXPoint: point) else { return pass(event) }
let previews = copyWindows(for: dockApp.app)
guard !previews.isEmpty else { return pass(event) }
pendingDockClick = (dockApp, previews)
return nil
```

优先复用 `currentDockApp` 和未过期的 `cachedPreviews`，缓存缺失时才调用 `copyWindows`。不要在回调中抓取缩略图。

- [ ] **步骤 5：同步处理 mouseUp**

mouseUp 先取出并清空 pending。只要 mouseDown 已被消费，mouseUp 始终返回 `nil`；仅当释放点仍位于原图标内时执行动作：

```swift
if pending.app.bounds.contains(appKitPoint(fromAXPoint: event.location)) {
    if pending.previews.count == 1 {
        activate(pending.previews[0])
    } else {
        currentDockApp = pending.app
        presentPreview(pending.previews, for: pending.app)
    }
}
return nil
```

- [ ] **步骤 6：移除旧缩放路径**

删除不再被使用的：

```swift
shouldMinimizeOnDockClick(app:previews:)
setWindows(_:minimized:)
setWindow(_:minimized:)
```

保留 `activate(_:)`、`activateWindow(id:app:)`、`close(_:)` 和现有预览呈现逻辑。

- [ ] **步骤 7：验证 Dock 契约转绿**

运行：

```bash
bash scripts/test_dock_window_control.sh
bash scripts/test_dock_preview_close_contracts.sh
bash scripts/test_launcher_dock_helper_contract.sh
```

预期：三项全部 PASS。

## 任务 5：静态回归与构建

**文件：**
- 不新增生产文件

- [ ] **步骤 1：运行专项契约**

```bash
bash scripts/test_launcher_ui_contracts.sh
bash scripts/test_launcher_lifecycle_contract.sh
bash scripts/test_launcher_dock_helper_contract.sh
bash scripts/test_dock_window_control.sh
bash scripts/test_dock_preview_close_contracts.sh
bash scripts/test_startup_performance_contract.sh
bash scripts/test_audio_compatibility_integration.sh
git diff --check
```

预期：全部 PASS，`git diff --check` 无输出。

- [ ] **步骤 2：Debug 编译**

```bash
xcodebuild -project SnapClick.xcodeproj -scheme SnapClick -configuration Debug \
  -derivedDataPath build/DerivedData-dock-click-preview-debug \
  CODE_SIGNING_ALLOWED=NO build
```

预期：`** BUILD SUCCEEDED **`。

## 任务 6：签名 Release、DMG 与 APP 交付

**文件：**
- 生成：`dist/SnapClick.app`
- 生成：`dist/SnapClick.app.zip`
- 生成：`dist/SnapClick.dmg`

- [ ] **步骤 1：构建同身份签名 Release**

```bash
xcodebuild -project SnapClick.xcodeproj -scheme SnapClick -configuration Release \
  -destination 'platform=macOS' \
  -derivedDataPath build/DerivedData-dock-click-preview-release \
  DEVELOPMENT_TEAM=HQ6YY6QF8H \
  CODE_SIGN_IDENTITY='Apple Development: esc_g@hotmail.com (72LZ3ELC38)' \
  CODE_SIGN_STYLE=Manual build
```

预期：`** BUILD SUCCEEDED **`。

- [ ] **步骤 2：验证构建目录 App**

对主 App、Finder 扩展、Launcher helper 与 `SnapClickAudio.driver` 运行 `codesign --verify --deep --strict` 和 `codesign -dv --verbose=4`，要求 `TeamIdentifier=HQ6YY6QF8H`；对四个可执行文件运行 `lipo -archs`，要求 `x86_64 arm64`。

- [ ] **步骤 3：重建并验证 DMG**

```bash
scripts/build_dmg.sh build/DerivedData-dock-click-preview-release/Build/Products/Release/SnapClick.app
hdiutil verify dist/SnapClick.dmg
shasum -a 256 dist/SnapClick.dmg
```

挂载 DMG 后，再对包内四个组件执行深度签名、Team ID 和架构检查。

- [ ] **步骤 4：生成并验证 ZIP**

轮换现有 `dist/SnapClick.app` 与 ZIP 后，用 `ditto` 复制签名 App 并创建 ZIP。解压到唯一临时目录，对解压 App 重新执行深度签名和四组件 Team ID 检查，最后记录 ZIP SHA-256。

## 实机验收

1. 启动台拖动图标从左/右边缘进入中央分组区域，两个图标不再反向对调一次。
2. 在同一目标内跨越 30%/70% 阈值，预排只在前置/分组/后置意图变化时发生一次。
3. 单窗口应用：点击 Dock 图标立即激活窗口，不出现最小化或恢复缩放。
4. 多窗口应用：点击 Dock 图标显示横向预览条；点击每个缩略图都激活正确窗口。
5. 最小化窗口包含在预览中，选择后取消最小化并置前。
6. 无窗口和未运行应用仍由 Dock 正常处理。
7. Dock 右键菜单、图标拖动、悬停预览和关闭缩略图行为不变。

## 风险与回滚

- active event tap 必须快速返回；同步阶段只做 Dock 命中与窗口列表分类，缩略图继续异步加载。若 event tap 超时，已有 tap-disabled 分支会重新启用。
- Accessibility 或 Input Monitoring 未授权时 controller 不启动，Dock 保持系统原行为。
- Dock 修改集中在 `FinderDockPreviewController`，回滚时恢复 `.listenOnly` 与旧点击路径即可；启动台修改只需恢复 `.createGroup` 的单个赋值，但会重新引入已确认的反向对调。
- 自动化契约证明源代码路由和构建，不替代安装签名 App 后对系统 Dock 事件消费与动画的实机验证。

## 实施结果

- 已按 TDD 完成：两份新契约均先在旧实现上失败，再由 `sol` 轻度模式完成最小生产修改并转绿。
- 启动台 `.createGroup` 悬停保留 `currentOrder`，不再把临时预排恢复成持久顺序。
- Finder Dock event tap 已改为 `.defaultTap`；有窗口应用的左键 down/up 由 SnapClick 同步消费，单窗口调用 `activate(_:)`，多窗口调用现有 `presentPreview(_:for:)`，无窗口与非应用 Dock 项目继续透传。
- Launcher UI/lifecycle/Dock helper、Dock window、Dock preview close、startup performance、audio compatibility integration、launcher models 与 `git diff --check` 全部通过。
- Debug 与同身份签名 Release 构建通过；主 App、Finder 扩展、Launcher helper、音频驱动均为 `TeamIdentifier=HQ6YY6QF8H` 且包含 `x86_64 arm64`。
- 最终 DMG 与 ZIP 已重建，并对挂载/解压后的四组件重新执行深度签名与团队身份验证。
- 实机验收矩阵仍需使用安装后的签名 App 执行，重点观察 active tap 超时、单窗口无缩放、多窗口预览和 Dock 原生右键/拖动透传。
