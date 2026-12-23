# 启动器崩溃与液态玻璃性能修复计划

日期：2026-08-12  
范围：启动器触控监听生命周期、启动器液态玻璃实时缩放性能  
约束：不精简静态视觉效果，不改变状态栏、音频兼容、截图、录屏等模块的既有行为。

## 1. 结论摘要

两个表面症状由两条不同问题链造成：

1. **状态栏图标与音频兼容同时消失**：不是两个模块各自失效，而是 SnapClick 主进程整体崩溃。启动器 helper 再次启动 App 后，状态栏和音频随进程重新初始化，所以看起来可通过再次启动或点击启动器恢复。
2. **液态玻璃面积越大越卡**：当前 resize snapshot 只冻结玻璃内的 SwiftUI 内容，原生 `NSGlassEffectView` 仍在 live resize 期间按变化中的大面积持续合成。面积增长会直接放大 GPU 合成成本。

最小修复路线：

- 将 Multitouch 设备注册改为进程生命周期常驻；设置变化只切换事件消费，不再反复调用 `MTDeviceStop`、释放设备和 `dlclose`。
- live resize 期间冻结**完整启动器视觉**为快照并暂时隐藏 root glass；结束后恢复同一个原生 glass。非缩放状态仍使用实时原生玻璃，静态视觉不变。

## 2. 已确认事实与证据

### 2.1 崩溃报告

2026-08-12 12:37 的 faulting thread：

```text
__CFCheckCFInfoPACSignature
CFRunLoopPerformBlock
MTDeviceStop
__MTDeviceRelease
```

2026-08-12 17:45 的主线程：

```text
CFRelease
MTDeviceStop
LauncherMultitouchMonitor.stop
LauncherTriggerController.stop/start
AppDelegate.updateLauncher
```

该调用由 `launcherSettingsDidChange` 通知触发。与此同时，另一线程正在执行：

```text
ParsedMultitouchFrameRepDestroy
__MTDeviceRelease
```

两份报告都指向 Multitouch 设备停止或释放阶段，并都导致整个主进程退出。

### 2.2 当前代码路径

- `LauncherTriggerController.start` 每次启动前先调用 `stop`。
- `LauncherMultitouchMonitor.stop` 对每个设备执行 unregister 与 `MTDeviceStop`，随后卸载动态库。
- 设置变化通过 `launcherSettingsDidChange` 进入 `AppDelegate.updateLauncher`，形成运行期 `stop -> start`。
- 私有 MultitouchSupport 仍有后台线程处理 frame representation，并可能在同一时段释放同一个设备。

因此，设置通知可以在设备后台处理尚未结束时，从主线程同步停止并释放设备；动态库卸载进一步扩大悬空回调或延迟释放的风险。

### 2.3 玻璃性能路径

- 启动器使用单根 `NSGlassEffectView`。
- 已有 resize snapshot 只冻结嵌入的 SwiftUI 内容。
- live resize 时 root glass 本身仍可见，且尺寸持续变化，因此系统仍需对完整玻璃区域实时取样和合成。
- 该成本随玻璃像素面积增加，符合“面积越大越卡”的复现规律。

## 3. 根因判断与置信度

### 3.1 主进程崩溃

**根因：运行期反复 stop/start Multitouch 设备，与 MultitouchSupport 内部后台线程的 frame 销毁或设备释放并发，造成重复释放、释放时序冲突或已失效 CF 对象访问。**

置信度：**高**。

依据：

- 两份独立崩溃均落在 `MTDeviceStop` / `__MTDeviceRelease`。
- 17:45 报告直接显示主线程 `LauncherMultitouchMonitor.stop` 与后台 `ParsedMultitouchFrameRepDestroy` 并发。
- 崩溃由设置变化触发的 `stop/start` 路径进入，与用户观察到的偶发性一致。
- 状态栏和音频同时消失、重启后同时恢复，符合主进程崩溃，不符合两个独立模块同时偶发失效。

剩余不确定性：MultitouchSupport 是私有实现，无法依赖其内部对象所有权契约；修复应从调用侧消除运行期 teardown race，而不是尝试猜测一个可同步等待的内部时机。

### 3.2 大面积玻璃卡顿

**根因：live resize 期间仅冻结 SwiftUI 子内容，没有冻结原生玻璃合成，导致 root glass 按持续变化的大面积实时合成。**

置信度：**高**。

依据：当前快照边界与实际高成本合成层不一致，且卡顿与玻璃面积呈正相关。

## 4. 红灯测试

先建立会在当前实现失败、在修复后通过的测试或可重复验证脚本。

### 4.1 Multitouch 生命周期红灯

增加可注入的 Multitouch backend spy，记录以下调用：

- device enumerate / create
- register callback
- `MTDeviceStart`
- unregister callback
- `MTDeviceStop`
- library close

测试场景：

1. 启动 launcher monitor。
2. 连续触发至少 100 次 launcher 设置变化，包括启用、禁用、触发方式及其他会调用 `updateLauncher` 的配置。
3. 模拟 callback 正在执行时触发设置变化。

当前实现预期红灯：运行期出现 `MTDeviceStop`、设备释放或 library close。  
修复后标准：运行期上述 teardown 调用次数均为 0；事件消费状态按最新设置生效；不重复注册设备。

补充测试：禁用事件消费后注入 frame，不应触发 launcher 动作；重新启用后同一常驻 monitor 能继续消费，无需重新注册设备。

### 4.2 终止清理红灯

模拟 `applicationWillTerminate`，验证清理入口至多执行一次；即使回调正在进行、单设备 stop 失败或符号缺失，也不得同步等待后台线程或二次释放。

### 4.3 玻璃 resize 红灯

为 resize 状态增加可观察测试点，验证：

- 进入 live resize 后完整视觉快照可见。
- root `NSGlassEffectView` 在 resize 期间隐藏。
- SwiftUI 内容与 glass 不同时参与实时重绘。
- resize 结束后同一个 root glass 实例恢复，而非重建。
- 最终 bounds、圆角、材质、色调、阴影和内容与 resize 前的正常实时玻璃路径一致。

当前实现预期红灯：resize 期间 root glass 仍可见。  
修复后标准：resize 期间只有完整快照可见，结束后恢复原生玻璃。

## 5. 实现步骤

### 阶段 A：稳定 Multitouch 生命周期

1. 将 `LauncherMultitouchMonitor` 拆分为两种状态：
   - 资源生命周期：库句柄、设备、callback 注册在进程运行期间常驻。
   - 消费状态：一个线程安全的 enabled/config snapshot，决定 frame 是否进入 launcher 判定。
2. 首次需要 launcher 触控能力时完成一次设备枚举、callback 注册和 `MTDeviceStart`；后续设置变化复用已启动资源。
3. 将 `LauncherTriggerController.start/stop` 的运行期语义改为启用或禁用事件消费；不得再因设置变化调用设备 unregister、`MTDeviceStop` 或 `dlclose`。
4. callback 入口读取最新不可变配置快照。禁用时立即返回，不触发动作；设置更新只原子替换配置，不触碰设备所有权。
5. 将物理 teardown 收敛到 `applicationWillTerminate` 的单一入口，并做幂等保护。
6. 终止清理采用最好努力策略：先关闭消费，再执行一次有限清理；不设计同步等待私有后台线程完成的 stop 屏障，不在终止过程中重启 monitor。
7. 保持 launcher helper 的现有职责，但不把 helper 重启作为正常恢复机制或状态同步手段。

关键不变量：

- `launcherSettingsDidChange` 不再造成 Multitouch 设备所有权变化。
- 运行期不存在 `stop -> release -> dlclose -> reopen` 循环。
- callback 能看到最新配置，但设备与库句柄地址保持稳定。
- 终止清理失败不得进入重试释放或阻塞退出。

### 阶段 B：冻结完整玻璃视觉

1. 在进入 live resize 前，从启动器容器的完整最终视觉生成一次 bitmap snapshot，范围包括原生 glass、SwiftUI 内容、圆角、边界与当前视觉效果。
2. 将快照放在与 root glass 相同坐标系的临时 image view 中，确保 resize 起始帧无闪烁、无尺寸跳变。
3. 快照显示后隐藏 root `NSGlassEffectView`，使系统在拖拽期间不再对大面积玻璃实时合成。
4. live resize 过程中只调整快照承载视图的 frame；不反复生成快照，不重建 glass，不降低快照分辨率或删除任何视觉层。
5. resize 结束时先更新真实内容和 root glass 到最终 bounds，等待布局完成后恢复同一个 glass，再移除快照。
6. 处理取消、窗口失焦、窗口关闭等非标准结束路径，统一恢复 root glass，避免永久隐藏。
7. 普通展示、非 resize 动画和最终静止状态继续走现有原生实时玻璃路径。

关键不变量：

- 静态状态的材质、透明度、折射感、色调、圆角、阴影与内容不精简。
- resize 性能优化只在 live resize 时间窗生效。
- 每次 resize 最多创建一次完整快照，结束后立即释放。
- root glass 实例不因 resize 重建，避免视觉状态和资源抖动。

## 6. 验收方案

### 6.1 自动化与构建

- 运行新增 Multitouch 生命周期测试和 glass resize 状态测试。
- 运行现有 launcher、状态栏和音频相关测试。
- 按项目命令完成 Debug compile check。
- 完成签名 Release 构建和本地 DMG 打包。
- 使用 `codesign --verify --deep --strict` 验证 App。
- 使用 `hdiutil verify` 验证 DMG，并记录 SHA-256。

### 6.2 崩溃与功能验收

在签名 Release App 上执行：

1. 连续修改 launcher 设置至少 100 次，包含快速连续切换。
2. 在触控板持续产生手势 frame 时反复切换 launcher 设置。
3. 让 App 长时间驻留，并多次睡眠/唤醒、显示器变化和窗口开关。
4. 确认无新增 `MTDeviceStop` / `__MTDeviceRelease` 崩溃报告。
5. 确认状态栏图标持续存在，菜单可用。
6. 确认音频兼容持续工作，不因 launcher 设置变化重建或失效。
7. 确认禁用 launcher 时不响应，重新启用后立即恢复响应，且不重启 App。
8. 正常退出 App，确认无退出期崩溃或卡死。

### 6.3 玻璃性能与视觉验收

选择小、中、大三个启动器面积，在相同机器和显示器条件下记录：

- live resize 平均帧率及最低帧率
- GPU utilization / WindowServer 占用
- resize 期间主线程 frame time
- 每次 resize 的快照创建次数

通过标准：

- 大面积 resize 不再随玻璃面积出现明显的交互性恶化。
- resize 期间 root glass 不参与实时合成。
- 拖拽开始与结束无白闪、黑帧、双层玻璃或内容错位。
- resize 结束后的静态截图与修复前基准在材质、颜色、圆角、阴影和内容上保持一致。
- 普通展示仍为实时液态玻璃，窗口后方内容变化能正确反映。

### 6.4 交付门槛

只有以下条件全部满足才生成最终 `dist/SnapClick.dmg`：

- 生命周期红灯测试转绿。
- 相关回归测试与 Debug 构建通过。
- 签名 Release App 的 bundle id、TeamIdentifier 与 Finder extension 身份符合项目约束。
- App 签名验证与 DMG 验证通过。
- 本机压力测试未出现崩溃。
- 大面积玻璃性能数据改善且静态视觉对比通过。

## 7. 回滚策略

### 7.1 Multitouch 回滚

- 将生命周期改动保持在独立提交中。
- 若常驻注册导致新的输入行为回归，回滚该提交即可恢复旧路径；不得只恢复运行期 `MTDeviceStop` 而保留部分新状态机。
- 发布前保留崩溃报告、调用计数日志和压力测试结果，回滚后用相同用例复测。

### 7.2 玻璃回滚

- 将完整快照优化保持在独立提交中。
- 若出现视觉差异或 resize 恢复异常，整体回滚完整快照切换，恢复现有 snapshot 行为。
- 不以降低玻璃材质质量、缩小玻璃面积或移除效果作为回滚补丁。

## 8. 实施顺序

1. 先写红灯测试并记录当前失败证据。
2. 实施 Multitouch 常驻生命周期，完成崩溃压力验收。
3. 实施完整玻璃快照，完成性能与像素视觉验收。
4. 运行全量相关验证，构建签名 Release DMG。
5. 独立审查崩溃修复、资源生命周期、视觉一致性与性能数据。
6. 审查通过后交付 App；若任一门槛未通过，保留验证结果并回到对应阶段修正。
