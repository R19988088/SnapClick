# 启动器 Dock 二次点击与拖拽稳定性修复计划

日期：2026-08-12

## 目标

1. 启动器已显示时，再次点击 `SnapClick Launcher` Dock 图标只关闭一次，不被同一次点击重新打开。
2. 拖动启动器图标时保持连续让位，不在预览顺序和持久顺序之间反复跳动。
3. 保留现有图标质量、阴影、液态玻璃、分页、分组和最终落位动画。

## 检测结论

### Dock 二次点击

当前一次 Dock 点击被两个异步入口处理：

- `LauncherWindowController` 的全局外部点击监听发现点击位于面板外，调用 `hide()`。
- `SnapClick Launcher` helper 随后发送 `com.snapclick.launcher.open`，`LauncherDockController.handleLauncherRequest()` 再调用 `toggle()`。

如果通知在 0.16 秒隐藏动画结束后到达，`toggle()` 看到面板已经不可见，便重新执行 `show()`。如果通知在动画结束前到达，又会重复进入 `hide()`。因此同一物理点击存在关闭后重开和重复隐藏两种竞态。

根因置信度：高。相关路径位于：

- `SnapClickLauncherDock/LauncherDockApp.swift:22-44`
- `SnapClick/App/AppDelegate.swift:462-466`
- `SnapClick/Modules/Launcher/LauncherWindowController.swift:29-30, 67-81, 359-369`

### 拖拽抖动

当前每个磁贴的 `dropExited` 在 80ms 后把 `previewItemOrder` 重置为 `store.topLevelItems`。但临时预排本身会移动目标磁贴，目标移动又会触发 `dropExited`，形成：

```text
临时让位 -> 目标离开指针 -> 回滚持久顺序 -> 目标重新进入 -> 再次让位
```

此外，`dropUpdated` 持续使用移动后目标的局部 `x` 判断 before/after；目标自身位移会让局部中线反复跨过指针，进一步放大往返重排。

根因置信度：高。相关路径位于 `LauncherView.swift:492-552`。

## 修复设计

### 1. Dock 专用切换入口

- 在 `LauncherWindowController` 增加 `toggleFromDock()`，让 Dock 请求与普通快捷键/触发角切换分开。
- 外部点击关闭时记录时间，并让 `hide()` 对正在进行的隐藏保持幂等。
- `toggleFromDock()` 的规则：
  - 面板可见或正在隐藏：只确保关闭，不重新打开。
  - 面板刚被同一次外部 Dock 点击关闭：忽略随后到达的 helper 通知。
  - 面板原本隐藏且没有刚发生的外部关闭：正常打开。
- `LauncherDockController.handleLauncherRequest()` 改用 `toggleFromDock()`；F4、触发角等现有 `toggle(on:)` 行为不变。

### 2. 单向稳定的拖拽预排

- 保留 `dropUpdated`，但只在目标或离散落点意图（前置、分组、后置）变化时更新预排；普通指针帧直接返回。
- 同一拖拽会话中，相同目标和相同落点意图只应用一次，避免目标动画导致每帧重复重排，同时保留跨越 30%/70% 阈值时的准确反馈。
- 单个磁贴的 `dropExited` 不得把 `previewItemOrder` 重置为持久顺序。
- 成功投放仍只在 `performDrop` 写入 `LauncherStore`。
- 拖拽离开整个网格或会话取消时，只在网格级延迟清理临时状态；进入磁贴或开始新会话会取消旧清理，避免父网格 `dropExited` 抢先破坏子磁贴 `performDrop`。
- 拖拽图标继续保持原始不透明度、尺寸、阴影和 256px 图标资源。

## 测试先行

### Dock 红灯

扩展 `scripts/test_launcher_dock_helper_contract.sh`：

- 要求 helper 通知入口调用 `toggleFromDock()`，禁止直接调用 `toggle()`。
- 要求窗口控制器具备幂等隐藏状态和最近外部关闭判定。
- 要求全局外部点击走专用关闭入口。

当前实现应因仍调用 `LauncherWindowController.shared.toggle()` 失败。

### 拖拽红灯

扩展 `scripts/test_launcher_ui_contracts.sh`：

- 禁止磁贴 `dropExited` 修改 `previewItemOrder` 或恢复 `store.topLevelItems`。
- 要求预排只在目标或离散落点意图变化时更新，并锁定相同 placement。
- 要求持久化仍只在 `performDrop` 发生。
- 要求取消清理位于整个网格/拖拽会话边界，而非单个磁贴边界。

当前实现应因 `dropExited` 中的延迟回滚失败。

## 实施顺序

1. 修改两份契约并确认红灯原因与上述根因一致。
2. 实现 Dock 专用切换和幂等隐藏，运行 Dock/UI 契约转绿。
3. 实现稳定预排和网格级取消清理，运行 UI/模型契约转绿。
4. 运行 launcher lifecycle、Dock helper、UI、models、startup performance 契约。
5. 运行 Debug 编译。
6. 构建同身份签名 Release App 和 DMG，验证主 App、Finder 扩展、launcher helper、音频驱动签名及 DMG 校验和。

## 验收

- 连续点击 Dock launcher 图标 20 次，窗口严格一开一关，不出现关闭后重开。
- 点击窗口外普通应用仍只关闭，不影响下一次 Dock 打开。
- 快速拖动图标跨越同排和跨排目标，图标只向目标方向连续让位，不反复回弹。
- 停留在同一目标上时不因目标动画位移重复 before/after 切换。
- 成功落位、创建分组、移入分组和取消拖拽保持正确。
- 现有液态玻璃、图标、阴影、分页和右键菜单视觉不变。

## 实施与验证结果

- Dock helper 通知已改走 `toggleFromDock()`；外部点击关闭时间窗与幂等隐藏共同抑制同一次点击导致的关闭后重开。
- 磁贴级 `dropExited` 不再恢复持久顺序；预排只响应离散 placement 变化；网格退出使用可取消的 80ms 会话清理。
- Launcher Dock、UI、lifecycle、models、startup performance 与音频兼容集成契约通过，`git diff --check` 通过。
- Debug 与同身份签名 Release 构建通过；主 App、Finder 扩展、Launcher helper、音频驱动均为 `TeamIdentifier=HQ6YY6QF8H` 且包含 `x86_64 arm64`。
- 最终 DMG 和 ZIP 已重建，并对挂载/解压后的 App 执行深度签名验证。
- Dock 连续点击 20 次与真实跨行、取消拖拽的手感仍属于安装后的实机验收项。

## 回滚

- Dock 修复限定在 `LauncherWindowController.swift`、`AppDelegate.swift` 和 Dock helper 契约。
- 拖拽修复限定在 `LauncherView.swift` 及 launcher 契约/模型测试。
- 任一路径发生回归时整体回滚对应小块，不修改 Store 持久格式或窗口视觉实现。
