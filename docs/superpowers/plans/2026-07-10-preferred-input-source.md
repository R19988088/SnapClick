# 首选输入法实现计划

> **面向 AI 代理的工作者：** 在当前会话中逐项实现，步骤使用复选框跟踪进度。

**目标：** 为 SnapClick 增加静默保持首选输入法及例外应用功能。

**架构：** 纯策略层决定忽略、采用或选择输入源；Carbon 控制器执行系统操作；SwiftUI 页面只编辑控制器状态。应用激活和输入源变化通过系统通知驱动，不轮询、不模拟按键。

**技术栈：** Swift 5.9、SwiftUI、AppKit、Carbon HIToolbox、UserDefaults

---

### 任务 1：输入源策略

**文件：**
- 创建：`SnapClick/Core/InputSourceController.swift`
- 测试：`scripts/test_input_source_policy.swift`

- [x] 先写普通应用、例外应用、应用切换和保留用户选择的断言。
- [x] 运行 `xcrun swiftc scripts/test_input_source_policy.swift SnapClick/Core/InputSourceController.swift -o /tmp/test_input_source_policy`，确认因实现缺失失败。
- [x] 实现最小策略并再次运行测试，预期输出 `InputSourcePolicy tests passed`。

### 任务 2：系统控制器

**文件：**
- 修改：`SnapClick/Core/InputSourceController.swift`
- 修改：`SnapClick/App/AppDelegate.swift`

- [x] 使用 `TISCreateInputSourceList` 枚举已启用且可选择的输入源。
- [x] 监听 `kTISNotifySelectedKeyboardInputSourceChanged` 和 `NSWorkspace.didActivateApplicationNotification`。
- [x] 使用待处理输入源 ID 抑制自身通知循环，并通过 Bundle ID 跳过例外应用。
- [x] 在 AppDelegate 启动和退出时管理控制器生命周期。

### 任务 3：设置界面

**文件：**
- 创建：`SnapClick/UI/InputSourceSettingsView.swift`
- 修改：`SnapClick/UI/MainWindow.swift`
- 修改：`SnapClick/Core/AppSettings.swift`
- 修改：`SnapClick.xcodeproj/project.pbxproj`

- [x] 在 Finder 右键与快捷键之间增加输入法侧栏入口。
- [x] 增加首选输入法菜单和默认开启的“保留用户选择”开关。
- [x] 增加例外应用列表、空状态及底部增删按钮。
- [x] 补齐中英日显示文本并将新文件加入 SnapClick target。

### 任务 4：验证

- [x] 运行输入源策略测试。
- [x] 运行现有相关脚本回归检查。
- [x] 运行 `xcodebuild -project SnapClick.xcodeproj -scheme SnapClick -configuration Debug CODE_SIGNING_ALLOWED=NO build`。
- [x] 检查设置页布局约束、长列表滚动、空状态和本地化文本无静态截断风险。
