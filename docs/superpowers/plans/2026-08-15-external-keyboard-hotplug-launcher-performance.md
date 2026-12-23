# 外接键盘热插拔与启动台性能优化计划

> **面向 AI 代理的工作者：** 必需子技能：使用 `superpowers-zh:executing-plans` 逐任务实施。步骤使用复选框（`- [ ]`）语法跟踪进度。

**目标：** 外接 USB、2.4 GHz 接收器和 Bluetooth 键盘在拔插、重连及唤醒后稳定恢复 F1-F12 模式；在不降低图标清晰度、阴影、液态玻璃或拖拽手感的前提下，降低启动台首次展示、分页和排序期间的主线程负载。

**架构：** 键盘控制器保留逐 HID service 的 `UserKeyMapping` 模式，但把一次性的 100 ms 重载改为事件驱动的短时重试序列，并让无历史快照的已映射设备可重新推导原始状态。启动台保持一个 `NSPanel`、一个原生玻璃根视图、256 px 图标栅格化和现有分页/拖拽语义；优化集中在图标请求合并、派生列表缓存、扫描结果差异提交和可观测性，避免以牺牲视觉效果换取速度。

**技术栈：** Swift 5.9、AppKit、SwiftUI、IOKit HID、OSLog signpost、OperationQueue、现有 Swift/shell 契约测试、Xcode。

**范围边界：**

- 不触碰 Mac 内建键盘；只处理 `Built-In != true` 且传输类型为 USB/Bluetooth 的 HID 键盘。
- 不轮询 HID 设备、不启动 helper、不调用 `hidutil` 子进程；只在 HID 匹配、移除、系统唤醒和设置变更时调度有限重试。
- 保留 F1-F12 标准功能键为默认值，保留 `finderDeleteToTrashEnabled` 的存储键和 Finder 事件路径。
- 保留 256 px 图标、`.high` 插值、现有阴影、文件夹视觉、液态玻璃和稀疏拖拽预排；不降图标尺寸、不隐藏阴影、不将玻璃替换为不透明背景。
- 不把扫描移到主线程，不在拖拽悬停时写入排序状态或 JSON。

---

## 1. 已确认事实与根因

### 1.1 外接键盘热插拔

- `ExternalFunctionKeyController.start()` 在主 RunLoop 注册 `IOHIDManager` 匹配/移除回调，但两个回调都只调用 `scheduleReload()`。
- `scheduleReload()` 会取消旧 work item，并只在 100 ms 后执行一次 `IOHIDEventSystemClientCopyServices` 枚举。
- USB 接收器和 Bluetooth 重连的 HID manager 回调可以早于 EventSystem service 注册、传输属性填充或 `UserKeyMapping` 可写时刻；该唯一一次枚举若返回空集，后续没有事件再触发同步，键盘就保持未应用状态。
- 当前基线 key 优先使用物理 ID/序列号，之后退化到 vendor/product/location/transport。设备换 USB 口、接收器重新枚举或 Bluetooth service 重建时，可能得到新 key；若该 service 已带有 SnapClick 写入的媒体映射而新 key 没有快照，现有逻辑会把媒体映射当作原始基线，切回标准 F 键后无法移除。
- `mappings(on:)` 的 `nil` property 目前按空映射处理。设备刚上线时这会把“尚未可读”与“已确认没有映射”混在一起，放大上述竞态。

### 1.2 启动台性能

- `LauncherView.body` 每次分页、手势、搜索、拖拽预排或设置变化都会重新计算 `store.topLevelItems`、`Dictionary` 和 `LauncherOrder.reconciling`，并为每页创建切片数组。
- `LauncherAppIcon` 对每一个可见应用和每一个文件夹预览图标都启动 `.task(id: bundleURL.path)`；缓存命中前的相同路径请求没有 in-flight 合并。一个应用同时出现在顶层与最多 9 格文件夹预览时，可能排入多次相同的 `NSWorkspace.icon(forFile:)` 与 256 px 栅格化工作。
- `LauncherStore.scan()` 的枚举在 utility queue 执行，但完整结果的排序、`apps`/`groups` 发布和 JSON 保存发生在 MainActor。首次展示后 0.6 秒的完整扫描可能恰好和分页、拖拽或图标加载竞争。
- `NSPanel`、根玻璃和图标品质相关路径已有针对性优化：面板预热、展示时不缩放原生玻璃根、live resize 使用 WindowServer 快照、图标限制为 256 px RGBA 且缓存 32 MiB。这些路径保留，不作为本轮删减对象。

---

## 2. 验收指标与采样方法

实现前后在同一台机器、相同显示器缩放和至少 80 个应用的启动台状态下各采样 10 次；记录中位数和 P95，避免单次主观感受替代数据。

| 场景 | 通过门槛 | 采样证据 |
| --- | --- | --- |
| 已打开过一次后的启动台展示 | 从触发到 panel `orderFrontRegardless()` 后首帧 P95 不高于 120 ms；现有 220 ms 入场动画不计入首帧 | `LauncherPerformance` signpost 区间与 Instruments Points of Interest |
| 冷图标填充 | 首屏全部可见图标开始显示 P95 不高于 450 ms，且每个 bundle path 一次展示周期最多一次解码 | signpost 计数、in-flight 合并计数 |
| 拖拽预排和左右分页 | 连续 20 次操作中无超过 16.7 ms 的主线程长帧，排序只在 placement 改变时更新 | Core Animation FPS / Time Profiler；现有 UI 契约 |
| 应用目录刷新 | 无变化扫描不发布 `apps/groups`、不写 `state.json`；有变化时仅一次 MainActor diff 提交 | signpost、状态写入计数、目录变更回归测试 |
| 外接键盘热插拔 | USB 接收器和 Bluetooth 键盘各连续 3 次断开/重连后，2 秒内恢复当前 F 键模式 | 控制器结构测试、设备日志、逐键验收表 |
| 设置/退出恢复 | 切回标准 F 键和应用退出后，已连接设备恢复保存的用户映射；未知旧 SnapClick 映射仅移除 SnapClick 的 12 对 | 纯策略测试、`hidutil property --get UserKeyMapping` 前后记录 |

性能 signpost 只在 Debug 或统一轻量 `OSLog` category 下写入，Release 不打印逐图标日志；计数以累加器和单个区间事件记录，不在热路径格式化长字符串。

---

## 3. 文件结构

**创建：**

- `scripts/test_external_function_key_reconnect.swift`：重连延迟序列、基线推导和重复调度覆盖。
- `scripts/test_launcher_icon_request_coalescing.swift`：同一路径并发请求只执行一次加载工作的单元测试。
- `scripts/test_launcher_store_diff.swift`：无变化扫描不发布/不持久化、变化扫描一次提交的纯数据测试。
- `scripts/test_launcher_performance_contract.sh`：锁定 signpost 边界、in-flight 合并、后台扫描和批量提交的静态契约。
- `SnapClick/Modules/Launcher/LauncherIconRequestCoordinator.swift`：线程安全地合并相同图标 key 的等待者；只负责请求会话，不负责图标读取、栅格化或缓存。

**修改：**

- `SnapClick/Core/ExternalFunctionKeyPolicy.swift`：重连退避表、SnapClick 已拥有映射识别、无快照基线推导。
- `SnapClick/Core/ExternalFunctionKeyController.swift`：分离匹配与移除回调、有限重连调度、service readiness 处理、写入成功后持久化。
- `SnapClick/App/AppDelegate.swift`：监听 `NSWorkspace.didWakeNotification` 并触发一次有限键盘重连同步。
- `scripts/test_keyboard_settings_contract.sh`：固定匹配/移除/唤醒入口和有限重试约束。
- `SnapClick/Modules/Launcher/LauncherStore.swift`：缓存顶层 items、在 worker 生成扫描快照、仅在 diff 存在时 MainActor 发布和保存。
- `SnapClick/Modules/Launcher/LauncherModels.swift`：新增纯值 `LauncherStoreDiff`，供 Store 和独立脚本共享比较/派生规则。
- `SnapClick/Modules/Launcher/LauncherView.swift`：顶层显示快照输入、图标请求合并、磁贴等价边界和页切片稳定化。
- `SnapClick/Modules/Launcher/LauncherWindowController.swift`：展示/首次图标/扫描调度 signpost，扫描改为用户空闲后的低优先级提交。
- `scripts/test_launcher_models.swift`、`scripts/test_launcher_ui_contracts.sh`、`scripts/test_startup_performance_contract.sh`：补齐派生状态、分页/拖拽不回归与延迟扫描断言。
- `SnapClick.xcodeproj/project.pbxproj`：仅把新增 Swift 测试所需的生产源保持在 `SnapClick` target；shell/Swift 测试脚本不加入 App target。

---

## 4. 实施步骤

### 任务 1：先建立外接键盘重连红灯

**文件：**
- 创建：`scripts/test_external_function_key_reconnect.swift`
- 修改：`SnapClick/Core/ExternalFunctionKeyPolicy.swift`
- 修改：`scripts/test_keyboard_settings_contract.sh`

- [ ] **步骤 1：定义纯重连时序**

在 `ExternalFunctionKeyPolicy.swift` 新增不依赖 IOKit 的 `ExternalFunctionKeyReconnectPlan`：

```swift
enum ExternalFunctionKeyReconnectPlan {
    static let delays: [TimeInterval] = [0, 0.12, 0.35, 0.8, 1.5]

    static func delay(forAttempt attempt: Int) -> TimeInterval? {
        delays.indices.contains(attempt) ? delays[attempt] : nil
    }
}
```

`test_external_function_key_reconnect.swift` 断言 5 次有限调度、首个调度即时、最后一次不晚于 1.5 秒、尝试 5 返回 `nil`。这将热插拔稳定性从不可测试的 AppKit 回调中抽出。

- [ ] **步骤 2：定义无快照基线推导**

在 `ExternalFunctionKeyPolicy` 新增：

```swift
static func baselineSnapshot(from current: [HIDKeyMapping]) -> [HIDKeyMapping] {
    current.filter { !ownedMappings.contains("\($0.source):\($0.destination)") }
}
```

测试覆盖：一组普通映射加 12 个 SnapClick 映射时，推导结果只保留普通映射；普通 F 键自定义映射仍保留；随后 `applyingMediaMappings` 和 `restoring(snapshot:inferred, current:)` 精确还原普通映射。

- [ ] **步骤 3：补全结构契约**

`scripts/test_keyboard_settings_contract.sh` 要求：

```bash
rg -Fq 'IOHIDManagerRegisterDeviceMatchingCallback' "$controller"
rg -Fq 'IOHIDManagerRegisterDeviceRemovalCallback' "$controller"
rg -Fq 'ExternalFunctionKeyReconnectPlan.delays' "$controller"
rg -Fq 'func reconcileAfterWake()' "$controller"
rg -Fq 'NSWorkspace.didWakeNotification' "$delegate"
if rg -Fq 'asyncAfter(deadline: .now() + 0.1' "$controller"; then
  echo 'single 100 ms HID reload must be removed' >&2
  exit 1
fi
```

- [ ] **步骤 4：运行红灯**

运行：

```bash
tmpdir="$(mktemp -d /tmp/snapclick-fkey-reconnect.XXXXXX)"
xcrun swiftc \
  scripts/test_external_function_key_reconnect.swift \
  SnapClick/Core/ExternalFunctionKeyPolicy.swift \
  -o "$tmpdir/test_external_function_key_reconnect"
"$tmpdir/test_external_function_key_reconnect"
bash scripts/test_keyboard_settings_contract.sh
```

预期：在控制器接入前，时序/基线测试或结构契约失败；既有 `scripts/test_external_function_key_policy.swift` 保持通过。

### 任务 2：实现有限、可取消的 HID 重连同步

**文件：**
- 修改：`SnapClick/Core/ExternalFunctionKeyController.swift`
- 修改：`SnapClick/App/AppDelegate.swift`
- 修改：`scripts/test_keyboard_settings_contract.sh`

- [ ] **步骤 1：分离 HID 回调语义**

将当前共用的 `externalFunctionKeyDeviceChanged` 拆为文件级 C 回调：

```swift
private func externalFunctionKeyDeviceMatched(...) {
    controller.scheduleReconnectSequence()
}

private func externalFunctionKeyDeviceRemoved(...) {
    controller.scheduleReloadOnce()
}
```

匹配回调启动完整有限重试序列；移除回调只取消过期序列并做一次当前 service 刷新。两者继续通过 `DispatchQueue.main.async` 回到 controller 所在的主 RunLoop，避免在 IOKit 回调线程访问 `AppSettings` 或 `UserDefaults`。

- [ ] **步骤 2：以 generation 取消过期序列**

把单个 `reloadWorkItem` 改为 `reloadGeneration` 与 `[DispatchWorkItem]`。每次匹配、唤醒、设置变更或 `stop()` 都先递增 generation 并取消全部旧 item；每个 work item 执行前检查 generation 和 `eventSystemClient != nil`。

```swift
private func scheduleReconnectSequence() {
    cancelScheduledReloads()
    reloadGeneration &+= 1
    let generation = reloadGeneration
    for delay in ExternalFunctionKeyReconnectPlan.delays {
        let work = DispatchWorkItem { [weak self] in
            guard let self, self.reloadGeneration == generation else { return }
            self.reload()
        }
        scheduledReloads.append(work)
        DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: work)
    }
}
```

`reload()` 必须保持幂等：已达到目标映射的 service 不写 property，不产生日志，不改基线。

- [ ] **步骤 3：只在 service 就绪时写入，并修复基线恢复**

将映射读取结果改为显式状态：`available([HIDKeyMapping])` 与 `unavailable`。service 属性尚不可读时本轮不写、不覆盖已有 `baselines[key]`，让后续重试接管；已确认的空映射才产生空数组基线。

媒体模式下使用：

```swift
let baseline = baselines[key] ?? ExternalFunctionKeyPolicy.baselineSnapshot(from: current)
let target = ExternalFunctionKeyPolicy.applyingMediaMappings(to: baseline)
guard setMappings(target, on: service) else { return }
baselines[key] = baseline
persistBaselines()
```

这让 service key 改变但仍带有 SnapClick 媒体映射的设备不会把那 12 对映射存成原始基线。标准模式继续优先恢复保存快照；不存在快照时只移除 SnapClick 自己的完整映射对。

- [ ] **步骤 4：接入唤醒与开关变更**

在 `AppDelegate.applicationDidFinishLaunching` 注册 `NSWorkspace.didWakeNotification`，selector 调用 `externalFunctionKeyController.reconcileAfterWake()`。`updateExternalFunctionKeys()` 调用同一有限序列，不直接同步遍历 service；正常启动仍在 `start()` 后立即执行首轮。

- [ ] **步骤 5：运行回归**

```bash
bash scripts/test_keyboard_settings_contract.sh
tmpdir="$(mktemp -d /tmp/snapclick-fkey-policy.XXXXXX)"
xcrun swiftc \
  scripts/test_external_function_key_policy.swift \
  SnapClick/Core/ExternalFunctionKeyPolicy.swift \
  -o "$tmpdir/test_external_function_key_policy"
"$tmpdir/test_external_function_key_policy"
tmpdir="$(mktemp -d /tmp/snapclick-fkey-reconnect.XXXXXX)"
xcrun swiftc \
  scripts/test_external_function_key_reconnect.swift \
  SnapClick/Core/ExternalFunctionKeyPolicy.swift \
  -o "$tmpdir/test_external_function_key_reconnect"
"$tmpdir/test_external_function_key_reconnect"
```

预期：三个命令分别输出键盘设置契约、映射策略测试和重连策略测试通过。

### 任务 3：建立启动台性能基线和可观测性

**文件：**
- 创建：`scripts/test_launcher_performance_contract.sh`
- 修改：`SnapClick/Modules/Launcher/LauncherWindowController.swift`
- 修改：`SnapClick/Modules/Launcher/LauncherStore.swift`
- 修改：`SnapClick/Modules/Launcher/LauncherView.swift`

- [ ] **步骤 1：建立统一、低开销的 signpost 边界**

在现有模块内定义私有静态 `OSLog(subsystem: "com.snapclick.app", category: "LauncherPerformance")`，不新建全局诊断框架。只记录以下区间：

```text
launcher.show.request -> launcher.show.firstFront
launcher.icons.request -> launcher.icons.ready
launcher.scan.begin -> launcher.scan.workerReady
launcher.scan.commit.begin -> launcher.scan.commit.end
```

`launcher.icons` 只为一批首屏请求记录，不逐个图标打印；附加 `cacheHit`、`coalesced`、`rasterized` 计数。

- [ ] **步骤 2：添加性能结构契约**

脚本要求 `LauncherStore.discoverApplications` 仍在 `worker`，`show()` 不直接调用 `scan()`，`LauncherIconLoader` 具有 `inFlight` 表和锁，且不存在在 `LauncherView.body` 中写入 `UserDefaults`、同步文件枚举或 `NSWorkspace.icon(forFile:)`。

- [ ] **步骤 3：采集实施前基线**

用签名 Release 打开启动台并录制 10 次 warm show、20 次跨页拖拽、一次 80+ app 全量刷新：

```bash
log stream --style compact \
  --predicate 'subsystem == "com.snapclick.app" AND category == "LauncherPerformance"'
```

在 Instruments 选择 Time Profiler 和 Points of Interest，导出 run 中 `LauncherPerformance` 区间的中位数/P95。该步骤只记录，不依据单个样本先改动画、玻璃或图标像素尺寸。

### 任务 4：合并图标请求并隔离磁贴重绘

**文件：**
- 创建：`scripts/test_launcher_icon_request_coalescing.swift`
- 创建：`SnapClick/Modules/Launcher/LauncherIconRequestCoordinator.swift`
- 修改：`SnapClick/Modules/Launcher/LauncherView.swift`
- 修改：`SnapClick.xcodeproj/project.pbxproj`
- 修改：`scripts/test_launcher_performance_contract.sh`

- [ ] **步骤 1：为 `LauncherIconLoader` 增加 in-flight 合并**

保留 `NSCache<NSString, NSImage>`、32 MiB 上限、utility `OperationQueue` 和并发数 2。新增 `LauncherIconRequestCoordinator<Value>`（放在独立生产文件中），内部由 `NSLock` 保护 `inFlight: [String: [(Value) -> Void]]`。`LauncherIconLoader.image(for:)` 用 continuation 包装 coordinator，不把 `NSImage` 或 AppKit 状态暴露给测试：

```swift
final class LauncherIconRequestCoordinator<Value>: @unchecked Sendable {
    init(lock: NSLock = NSLock())
    func register(key: String, completion: @escaping (Value) -> Void) -> Bool
    func finish(key: String, value: Value)
    func cancel(key: String, value: Value)
}
```

`register` 返回 `true` 表示调用方创建了新的加载会话，返回 `false` 表示等待已有会话；`finish` 和 `cancel` 都必须清空会话并在锁外回调所有等待者。`cancel` 使用 fallback `Value` 完成等待者，避免图标视图永久停留在进度占位。

1. 先检查缓存。
2. `coordinator.register(key:completion:)` 返回已有会话时只追加 completion，并计入 `coalesced`。
3. coordinator 表示新会话时才排入 `OperationQueue`。
4. operation 栅格化完成后先写缓存，再调用 `coordinator.finish(key:value:)`，由 coordinator 在锁外恢复同一路径全部 completion 并删除会话。

所有恢复路径都必须完成等待者：缓存二次命中、正常图标、栅格化 fallback 和 operation 取消。`scripts/test_launcher_icon_request_coalescing.swift` 直接编译 `LauncherIconRequestCoordinator.swift`，以字符串值注入一次可计数 loader，连续发起 12 个相同 key 请求，断言 12 个返回结果有效且底层加载次数为 1；因此测试不需要编译私有的 SwiftUI `LauncherIconLoader`。

- [ ] **步骤 2：让磁贴只依赖展示数据**

把 `LauncherGroupTile` 的 `@ObservedObject var store` 改为由父级传入已解析的最多 9 个 `LauncherApp` 预览项。`LauncherAppTile`、`LauncherGroupTile` 采用手写 `Equatable`，比较 app/group、预览 app IDs 和 `iconSize`，不比较点击闭包；父级以 `.equatable()` 包裹磁贴。

分页值、滚轮时间、拖拽 placement 改变时，图标视图仍按稳定 ID 保留状态，但不重新构造每一格的标签、阴影和 `.task`。排序预览继续移动相同 ID 的 tile；不引入 opacity/scale 的拖拽替代效果。

- [ ] **步骤 3：稳定页面输入**

在 `LauncherStore` 发布 `topLevelItems` 的缓存数组。`LauncherView.visibleItems` 在顶层浏览时直接读取该数组；只在 `previewItemOrder` 存在时做一次 ID 重排。`pageGrid` 使用稳定的页索引范围遍历，避免每次 `body` 计算都分配多个 `Array(items[start..<end])`。

- [ ] **步骤 4：运行回归**

```bash
tmpdir="$(mktemp -d /tmp/snapclick-launcher-icons.XXXXXX)"
xcrun swiftc \
  scripts/test_launcher_icon_request_coalescing.swift \
  SnapClick/Modules/Launcher/LauncherIconRequestCoordinator.swift \
  -o "$tmpdir/test_launcher_icon_request_coalescing"
"$tmpdir/test_launcher_icon_request_coalescing"
bash scripts/test_launcher_ui_contracts.sh
bash scripts/test_launcher_performance_contract.sh
```

预期：相同路径只解码一次；分页、鼠标/笔拖拽、文件夹、捏合、滚轮和现有图标质量契约全部通过。

### 任务 5：将完整扫描改为后台快照和有差异提交

**文件：**
- 创建：`scripts/test_launcher_store_diff.swift`
- 修改：`SnapClick/Modules/Launcher/LauncherStore.swift`
- 修改：`SnapClick/Modules/Launcher/LauncherModels.swift`
- 修改：`SnapClick/Modules/Launcher/LauncherWindowController.swift`
- 修改：`scripts/test_launcher_models.swift`
- 修改：`scripts/test_startup_performance_contract.sh`

- [ ] **步骤 1：提取可比较扫描快照**

在 `LauncherStore` 内定义私有 `LauncherScanSnapshot: Equatable`，包含排序后的 apps、有效 groups、`itemOrder` 和序列化前的 persistent state。worker 接收不可变的 `state.order`、aliases、groups 副本，在后台完成枚举、命名、去重、排序和 group 过滤；MainActor 仅比较并一次性应用新 snapshot。可独立测试的比较和顶层 item 派生规则放在 `LauncherModels.swift` 的 `LauncherStoreDiff`，不让测试依赖 `@MainActor LauncherStore`、文件系统或 `NSWorkspace`。

- [ ] **步骤 2：只在数据变化时发布和落盘**

`commit(snapshot:)` 比较 apps、groups、itemOrder、aliases 和 cachedApps。完全相同则不设置 `@Published apps/groups`，不调用 `saveState()`；有变化时在一个 MainActor 回合内更新 `appsByID`、派生顶层 items、state 和一次异步 JSON 写入。目录 watcher 继续 0.5 秒防抖，扫描中的变更继续由 `scanRequestedWhileScanning` 合并为下一次扫描。

- [ ] **步骤 3：不在展示动画期间启动全量扫描**

移除 `show()` 后固定 0.6 秒的 `LauncherStore.shared.scan()`。面板首次显示仅消费 `cachedApps`；首次全量扫描由 `LauncherWindowController.hide()` 后的 utility 延迟任务或目录事件启动。用户手动“重新扫描”保持立即请求。这样启动台的第一屏、入场动画、图标栅格化和全应用目录枚举不在同一交互窗口竞争。

- [ ] **步骤 4：测试快照差异**

`test_launcher_store_diff.swift` 使用三个固定 `LauncherApp` 和一个 group，验证：

```swift
expect(LauncherStoreDiff.shouldCommit(old: snapshot, new: snapshot) == false,
       "identical scan must not publish or write state")
expect(LauncherStoreDiff.shouldCommit(old: snapshot, new: renamedSnapshot) == true,
       "renamed app must publish exactly once")
expect(LauncherStoreDiff.topLevelItems(snapshot: groupedSnapshot).count == 2,
       "grouped apps must remain out of the top-level grid")
```

`LauncherStoreDiff` 是纯值类型 helper，仅承载比较和派生计算；文件 I/O、`NSWorkspace`、发布和 UI 仍留在 `LauncherStore`。

- [ ] **步骤 5：运行回归**

```bash
tmpdir="$(mktemp -d /tmp/snapclick-launcher-models.XXXXXX)"
cp scripts/test_launcher_models.swift "$tmpdir/main.swift"
xcrun swiftc "$tmpdir/main.swift" SnapClick/Modules/Launcher/LauncherModels.swift -o "$tmpdir/test_launcher_models"
"$tmpdir/test_launcher_models"
tmpdir="$(mktemp -d /tmp/snapclick-launcher-diff.XXXXXX)"
xcrun swiftc \
  scripts/test_launcher_store_diff.swift \
  SnapClick/Modules/Launcher/LauncherModels.swift \
  -o "$tmpdir/test_launcher_store_diff"
"$tmpdir/test_launcher_store_diff"
bash scripts/test_startup_performance_contract.sh
```

预期：模型、快照差异和启动性能契约全部通过；`show()` 路径不再同步或固定延迟触发全量应用扫描。

### 任务 6：构建、实机验收与交付

**文件：**
- 不新增生产文件

- [ ] **步骤 1：完整静态和 Debug 验证**

```bash
bash scripts/test_keyboard_settings_contract.sh
bash scripts/test_launcher_lifecycle_contract.sh
bash scripts/test_launcher_ui_contracts.sh
bash scripts/test_startup_performance_contract.sh
bash scripts/test_launcher_performance_contract.sh
xcodebuild -project SnapClick.xcodeproj -scheme SnapClick \
  -configuration Debug CODE_SIGNING_ALLOWED=NO build
git diff --check
```

- [ ] **步骤 2：外接设备矩阵**

每台设备在“标准 F 键”和“媒体/系统控制”两个开关状态下各执行：连接、F1/F4/F8/F10/F12、断开 5 秒、重连、等待 2 秒、重复五个按键、切回标准键、退出 App。设备至少覆盖：USB 键盘、2.4 GHz USB 接收器键盘、Bluetooth 键盘。记录 transport、service key 类型、重试次数、是否恢复原有自定义映射；Mac 内建键盘只做“未写入/行为未变”确认。

- [ ] **步骤 3：启动台性能和视觉矩阵**

在 80+ 应用、至少一个含 9 个预览图标的文件夹、两页以上图标条件下验证：第一次打开、第二次打开、连续横向分页 20 次、鼠标/笔拖拽排序 20 次、打开/关闭文件夹、捏合缩放、窗口 live resize、显示器切换。对照实施前后的 signpost P50/P95 和 Instruments 长帧；检查图标边缘、阴影、玻璃折射、分页动画、拖拽让位和 folder 预览没有视觉降级。

- [ ] **步骤 4：签名 Release 与 DMG**

按项目约束使用签名 Release 构建并生成 DMG：

```bash
xcodebuild -project SnapClick.xcodeproj -scheme SnapClick \
  -configuration Release -destination 'platform=macOS' \
  -derivedDataPath build/DerivedData \
  DEVELOPMENT_TEAM=HQ6YY6QF8H \
  CODE_SIGN_IDENTITY="Apple Development: esc_g@hotmail.com (72LZ3ELC38)" \
  CODE_SIGN_STYLE=Manual build
scripts/build_dmg.sh build/DerivedData/Build/Products/Release/SnapClick.app
codesign --verify --deep --strict build/DerivedData/Build/Products/Release/SnapClick.app
hdiutil verify dist/SnapClick.dmg
shasum -a 256 dist/SnapClick.dmg
```

只有上述签名、DMG、实机输入和性能矩阵均有记录后，才提交或推送本轮代码。

---

## 5. 回滚边界

- 键盘：停止 `ExternalFunctionKeyController` 会先恢复当前连接设备的保存快照；若新重连策略出现异常，只回退 `ExternalFunctionKeyReconnectPlan` 与 controller 调度，保留 `ExternalFunctionKeyPolicy` 的映射和设置 UI。
- 图标：`inFlight` 合并仅替换重复加载调度，保留原 NSCache、256 px rasterizer 和 OperationQueue。回滚时可独立恢复原 `image(for:)`，不会改变已持久化启动台排序。
- Store：扫描快照提交失败时保留最近一次已发布 `cachedApps`，不清空网格；回滚时恢复原 scan/apply 流程，不删除 `state.json`。
- 视觉：任何优化若改变图标像素、阴影、玻璃或拖拽位置动画，停止该子任务并保留前一阶段的测量结果；性能优化不以视觉回退作为验收方式。

## 6. 执行顺序

1. 任务 1-2 先修复外接键盘可用性，并完成三类外接设备热插拔验收。
2. 任务 3 采集启动台基线；没有基线数据不调整图标或玻璃路径。
3. 任务 4 合并图标请求和隔离重绘；任务 5 再处理扫描提交，避免同时改变两条性能链路而失去归因。
4. 任务 6 完成 Debug、签名 Release、DMG 和真实交互验收。
