# SnapClick 启动器拖拽视觉与性能实现计划

> **面向 AI 代理的工作者：** 必需子技能：使用 superpowers:executing-plans 逐任务实现此计划。步骤使用复选框（`- [ ]`）语法来跟踪进度。

**目标：** 用稳定 ID 的稀疏悬停预排实现高性能图标让位动画，移除拖拽半透明，并让窗口每次居中显示。

**架构：** 保留现有 `LazyVGrid` 和原生 SwiftUI 拖放。视图仅维护临时 ID 顺序及最后一次插入位置，目标变化时复用 `LauncherOrder.moving`；窗口几何把历史 frame 降为尺寸输入，展示坐标始终由当前屏幕中心计算。

**技术栈：** Swift 5.9、SwiftUI、AppKit、shell 契约测试、`swiftc` 模型测试、Xcode。

**工作区约束：** 当前 `main` 包含用户未提交改动且启动器目录未跟踪。用户已明确要求在当前状态继续修改，因此不创建 worktree、不暂存、不提交、不触碰启动器范围外的已有改动。

---

### 任务 1：建立拖拽与居中回归红灯

**文件：**
- 修改：`scripts/test_launcher_models.swift`
- 修改：`scripts/test_launcher_ui_contracts.sh`

- [ ] 在模型测试中加入历史尺寸保留、历史坐标丢弃和当前屏幕居中的断言。
- [ ] 在 UI 契约中要求临时预览顺序、去重 placement 和悬停弹簧动画；禁止拖拽 tile 的条件透明度与条件缩放。
- [ ] 运行模型测试和 UI 契约，确认分别因缺少展示 frame API、缺少预排状态而失败。

### 任务 2：实现每次展示居中

**文件：**
- 修改：`SnapClick/Modules/Launcher/LauncherModels.swift`
- 修改：`SnapClick/Modules/Launcher/LauncherWindowController.swift`

- [ ] 在 `LauncherWindowGeometry` 中实现 `presentationFrame(in:savedFrame:)`：保留有效历史尺寸并把 origin 重算为 `visibleFrame` 中心。
- [ ] 让 `show()` 使用该 frame，继续调用现有 `constrain`。
- [ ] 重跑模型测试确认绿灯。

### 任务 3：实现稀疏悬停预排和全不透明拖拽

**文件：**
- 修改：`SnapClick/Modules/Launcher/LauncherView.swift`

- [ ] 新增 `previewItemOrder` 和 `dragPreviewPlacement` 状态，顶层 `visibleItems` 用稳定 ID 映射现有 item。
- [ ] 拖拽开始时初始化预览；`dropUpdated` 仅在目标或 before/after 改变时调用 `LauncherOrder.moving` 并执行短弹簧动画。
- [ ] 成功投放后清理临时状态，持久化继续只发生在 `performDrop`。
- [ ] 删除条件 `opacity`、`scaleEffect` 及其状态动画，不修改图标本身的尺寸、阴影和加载管线。
- [ ] 重跑 UI 契约确认绿灯。

### 任务 4：专项验证

**文件：**
- 不新增生产文件

- [ ] 运行启动器模型测试、UI 契约、图标栅格化测试和启动性能契约。
- [ ] 运行 `xcodebuild -project SnapClick.xcodeproj -scheme SnapClick -configuration Debug CODE_SIGNING_ALLOWED=NO build`。
- [ ] 检查最终 diff 只包含本任务文件，确认没有图标质量参数和缓存管线变化。
