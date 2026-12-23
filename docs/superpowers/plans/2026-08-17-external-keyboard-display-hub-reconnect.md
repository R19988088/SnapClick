# 外接键盘经显示器 Hub 重连稳定性修复计划

> **面向 AI 代理的工作者：** 必需子技能：使用 `superpowers-zh:systematic-debugging`、`superpowers-zh:test-driven-development` 和 `superpowers-zh:executing-plans` 逐任务实施。步骤使用复选框（`- [ ]`）语法跟踪进度。

**目标：** 外接 USB、USB 无线接收器和 Bluetooth 键盘在显示器 Hub 断开、重连或快速抖动后，自动恢复当前选择的 F1-F12/媒体系统控制模式，不影响 Mac 内建键盘，也不覆盖用户已有的其他 HID 映射。

**架构：** 保留现有 `IOHIDManager` 负责设备拓扑事件、`IOHIDEventSystemClient` 负责逐 service 读写 `UserKeyMapping` 的结构。把“匹配事件启动长重试、移除事件取消长重试”的两套调度改成一个有截止时间、可被新事件延长但不会被旧事件缩短的 reconciliation window；每次写入后读回验证，未就绪、写入失败或读回不一致都留在同一窗口继续处理。持久 baseline 继续按物理设备身份保存，瞬态可读状态改按 `IOHIDServiceClientGetRegistryID` 隔离，避免旧 service 的状态污染 Hub 重枚举后的新 service。

**技术栈：** Swift 5.9、Foundation、AppKit、SwiftUI、IOKit HID、`OSLog`、现有 Swift/shell 契约测试、Xcode。

---

## 1. 当前调查结论

### 1.1 已复现的当前状态

2026-08-17 在当前机器只做只读检查，得到以下事实：

- 正在运行的 `/Applications/SnapClick.app` 主程序 SHA-256 为 `0fbbbae6309e0fb967f431bb7acfccea199647bd8d01e7db33dca1b94e6b67ca`，与上轮已验证的热插拔实现一致，不是旧 App 未替换。
- `externalFunctionKeysUseStandard = 0`，即设置要求外接键盘直接使用亮度、播放、音量等媒体/系统控制功能。
- HID Event System 当前能看到两个外接 USB 键盘 service：`USB Receiver` 和 `Xiaomi Wireless Keyboard and Mouse Combo 3`，两者均为 `PrimaryUsagePage=1`、`PrimaryUsage=6`、`Transport=USB`。
- 两个外接键盘的 `UserKeyMapping` 都是 `(null)`；保存的 `externalFunctionKeyBaselines.v1` 是空字典。也就是说，App 正在运行、设置仍为媒体模式、外接 service 已重新出现，但目标映射没有恢复，失效状态当前确实存在。

### 1.2 已确认的代码级竞态

当前 `ExternalFunctionKeyController` 有三处会共同造成显示器 Hub 场景不稳定：

1. `externalFunctionKeyDeviceMatched` 调用 `scheduleReconnectSequence()`，安排 `0/0.12/0.35/0.8/1.5` 秒的重试。
2. `externalFunctionKeyDeviceRemoved` 随后若收到旧 Hub/旧复合设备的迟到移除事件，会调用 `scheduleReloadOnce()`；该方法先执行 `cancelScheduledReloads()`，因此会取消刚由新设备匹配事件创建的完整重试序列，只留下 120 ms 后的一次枚举。
3. 显示器 Hub 重枚举会同时产生多个复合 HID interface 的移除和匹配，事件顺序没有“所有 removal 必定早于所有 match”的保证。若最后到达的是旧 removal，唯一的 120 ms 枚举很可能早于新 `IOHIDServiceClient` 可写时刻，此后没有任务继续恢复映射。

这是现有调度器可以从源码直接证明的竞态；物理重连时的实际回调顺序仍需通过新增的低开销日志捕获，不能用推测替代。

### 1.3 其他放大因素

- 1.5 秒上限以第一个 HID device callback 为起点，但显示器、Hub、USB 接收器和 Event System service 是分阶段上线的；上限未与“目标 service 已出现且可写”对齐。
- `mappingReadMisses` 使用持久 `serviceKey` 计数。Hub 重枚举后，新旧 service 可能具有相同 vendor/product/location key，旧实例留下的 miss 次数会让新实例第一次读取 `(null)` 就被当作确认空映射。
- `setMappings` 只检查 `IOHIDServiceClientSetProperty` 的布尔返回值，没有延迟读回；无法区分“调用返回成功”和“新 service 实际保留了完整 12 对映射”。
- 当前只有 `print` 错误日志，没有记录拓扑事件、service registry ID、过滤原因、重试代次和读回结果；故障发生后无法判断是未枚举、被过滤、读取未就绪、写入失败还是写后丢失。
- 显示器 Hub 变化还会触发 `NSApplication.didChangeScreenParametersNotification`，当前键盘控制器没有复用这个与故障场景高度相关的恢复信号。

## 2. 范围与验收标准

### 2.1 范围边界

- 只处理 `IOHIDServiceClientConformsTo(... keyboard) != 0`、`Built-In != true`、`Transport` 为 USB 或 Bluetooth 的键盘。
- 不更改 `@AppStorage("externalFunctionKeysUseStandard")` 的含义和默认值，不改设置页文案，不改 `finderDeleteToTrashEnabled`。
- 不使用常驻高频轮询、不启动 helper、不调用 `hidutil --set` 子进程；重试只存在于启动、设置变化、HID 拓扑变化、显示器变化和系统唤醒后的有限窗口内。
- 不把 location ID 当作 service 实例 ID；持久 baseline 身份和瞬态 service generation 明确分开。
- 不在日志中输出完整用户映射内容，只输出设备匿名指纹、registry ID、映射数量、结果和耗时。

### 2.2 通过标准

| 场景 | 通过标准 |
| --- | --- |
| 显示器 Hub 断开/重连 | 连续 10 次，键盘 service 重新出现在 `hidutil list` 后 8 秒内恢复当前模式，10/10 成功 |
| 快速抖动 | 5 轮“断开后 1 秒内重新接入”，迟到 removal 不会终止新 match 的恢复窗口 |
| 媒体模式 | F1-F12 的 12 对目标映射读回完全一致；亮度、调度中心、启动台、播放和音量键逐项生效 |
| 标准模式 | 外接键盘保持 F1-F12；控制器不写入 12 对媒体映射 |
| 内建键盘 | 测试前后 `UserKeyMapping` 与按键行为完全不变 |
| 用户自定义映射 | 预置一对非 F1-F12 映射，切换模式、Hub 重连和退出 App 后仍逐字节保留 |
| 退出恢复 | App 退出时，已连接外接键盘恢复各自保存的 baseline |
| 无事件稳态 | reconciliation window 结束后无定时器、无继续枚举、无逐键日志 |

恢复时间从目标外接 `IOHIDServiceClient` 首次出现在 `hidutil list --ndjson --matching keyboard` 开始计时，不从显示器线缆插入时间开始计时，避免把显示器自身供电和枚举耗时误算为 App 恢复耗时。

## 3. 文件结构

**修改：**

- `SnapClick/Core/ExternalFunctionKeyPolicy.swift`：增加可纯测试的 reconciliation window 状态与退避策略；保留现有映射策略。
- `SnapClick/Core/ExternalFunctionKeyController.swift`：统一拓扑事件入口、按 registry ID 管理瞬态状态、结果驱动重试、写后读回及 `OSLog`。
- `SnapClick/App/AppDelegate.swift`：将显示器参数变化接入同一个 reconciliation window；保留现有启动、设置变化、唤醒和退出生命周期。
- `scripts/test_external_function_key_reconnect.swift`：覆盖迟到 removal、事件风暴、窗口延长、成功收敛、截止停止及 service generation 隔离。
- `scripts/test_keyboard_settings_contract.sh`：锁定统一事件入口、禁止 removal 缩短窗口、要求 registry ID 和读回验证。

**创建：**

- `scripts/test_external_function_key_reconnect_runtime.sh`：只读采集模式、外接 service、registry ID、`UserKeyMapping` 和控制器日志，生成每轮 Hub 重连验收记录；脚本不写 HID property。

不新增后台进程、第三方依赖、XPC service 或全局设备监控框架。

## 4. 实施任务

### 任务 1：先把迟到 removal 竞态写成失败测试

**文件：**
- 修改：`SnapClick/Core/ExternalFunctionKeyPolicy.swift`
- 修改：`scripts/test_external_function_key_reconnect.swift`

- [ ] **步骤 1：定义纯状态输入与输出**

在 `ExternalFunctionKeyPolicy.swift` 增加只负责时间状态、不依赖 IOKit 的值类型：

```swift
enum ExternalFunctionKeyTopologyEvent: Equatable {
    case matched
    case removed
    case displayChanged
    case wake
    case settingChanged
}

struct ExternalFunctionKeyReconciliationWindow {
    static let retryDelays: [TimeInterval] = [0, 0.1, 0.25, 0.5, 1, 2, 4, 8]
    static let maximumDuration: TimeInterval = 8

    private(set) var deadline: TimeInterval?
    private(set) var attempt = 0

    mutating func noteEvent(at now: TimeInterval) {
        deadline = max(deadline ?? now, now + Self.maximumDuration)
        attempt = 0
    }

    mutating func nextDelay(at now: TimeInterval) -> TimeInterval? {
        guard let deadline, now < deadline else { return nil }
        let index = min(attempt, Self.retryDelays.count - 1)
        attempt += 1
        return min(Self.retryDelays[index], deadline - now)
    }
}
```

最终实现可调整字段，但必须保持两个不变量：新事件只能延长截止时间；`.removed` 与 `.matched` 使用同一规则，移除事件不得把已有窗口改短为一次 120 ms 重载。

- [ ] **步骤 2：增加失败用例**

`scripts/test_external_function_key_reconnect.swift` 至少覆盖：

```swift
var window = ExternalFunctionKeyReconciliationWindow()
window.noteEvent(at: 0.0)       // 新设备 match
let firstDeadline = window.deadline
window.noteEvent(at: 0.3)       // 旧 Hub 的迟到 removal
expect(window.deadline! >= firstDeadline!, "late removal must not shorten reconnect coverage")
expect(window.deadline! >= 8.3, "a topology event must extend coverage from that event")
```

再覆盖 20 个密集事件只保留一个逻辑窗口、到达 deadline 后返回 `nil`、成功后可显式结束、下一次新事件可重新启动。

- [ ] **步骤 3：运行红灯**

```bash
tmpdir="$(mktemp -d /tmp/snapclick-fkey-window.XXXXXX)"
xcrun swiftc \
  scripts/test_external_function_key_reconnect.swift \
  SnapClick/Core/ExternalFunctionKeyPolicy.swift \
  -o "$tmpdir/test_external_function_key_reconnect"
"$tmpdir/test_external_function_key_reconnect"
```

预期：新增窗口类型或竞态断言尚未满足时失败；原有 12 对映射与 baseline 测试保持通过。

### 任务 2：统一拓扑恢复窗口，移除相互取消的调度器

**文件：**
- 修改：`SnapClick/Core/ExternalFunctionKeyController.swift`
- 修改：`scripts/test_keyboard_settings_contract.sh`

- [ ] **步骤 1：删除双调度语义**

移除 `scheduleReloadOnce()` 和固定 `[DispatchWorkItem]` 批量安排方式。匹配、移除、设置变化、唤醒和显示器变化全部调用：

```swift
func noteTopologyChange(_ event: ExternalFunctionKeyTopologyEvent) {
    reconciliationWindow.noteEvent(at: ProcessInfo.processInfo.systemUptime)
    scheduleNextReconciliation(immediate: true)
}
```

控制器在主线程最多持有一个 pending `DispatchWorkItem`。新事件可把下一次执行提前到立即，但保留被延长后的 deadline；不得通过 generation 使已有恢复覆盖变短。

- [ ] **步骤 2：让 `reload()` 返回可决策结果**

将无返回值的 `reload()` 改为汇总结果：

```swift
struct ReconciliationResult: Equatable {
    var externalServiceCount = 0
    var reconciledServiceCount = 0
    var pendingServiceCount = 0
}

private enum ReconciliationEndReason: String {
    case verified
    case deadlineReached
    case stopped
}
```

枚举为空、属性未就绪、写入失败、读回不一致都计入 pending。只有发现至少一个外接 service，且全部 service 已达到目标映射，才允许在一次短延迟读回后结束窗口；单纯的“当前没有 service”不能提前结束 Hub removal 后的窗口。

- [ ] **步骤 3：按结果继续或停止**

```swift
private func runReconciliation() {
    let result = reload()
    if result.externalServiceCount > 0,
       result.pendingServiceCount == 0 {
        scheduleVerificationReadback()
        return
    }
    guard let delay = reconciliationWindow.nextDelay(
        at: ProcessInfo.processInfo.systemUptime
    ) else {
        finishWindow(reason: .deadlineReached)
        return
    }
    scheduleNextReconciliation(after: delay)
}
```

`scheduleVerificationReadback()` 在 100 ms 后再次枚举并比较；读回仍一致才结束，失败则回到同一窗口，且不重置 deadline。

- [ ] **步骤 4：加强结构契约**

`scripts/test_keyboard_settings_contract.sh` 增加：

```bash
rg -Fq 'noteTopologyChange(.matched)' "$controller"
rg -Fq 'noteTopologyChange(.removed)' "$controller"
rg -Fq 'IOHIDServiceClientGetRegistryID' "$controller"
rg -Fq 'pendingServiceCount' "$controller"
rg -Fq 'scheduleVerificationReadback' "$controller"
if rg -Fq 'scheduleReloadOnce' "$controller"; then
  echo 'removal must not replace the reconnect window with one reload' >&2
  exit 1
fi
```

- [ ] **步骤 5：运行纯逻辑与结构测试**

```bash
bash scripts/test_keyboard_settings_contract.sh
tmpdir="$(mktemp -d /tmp/snapclick-fkey-policy.XXXXXX)"
xcrun swiftc scripts/test_external_function_key_policy.swift \
  SnapClick/Core/ExternalFunctionKeyPolicy.swift \
  -o "$tmpdir/test_external_function_key_policy"
"$tmpdir/test_external_function_key_policy"
```

预期：键盘设置契约和映射策略测试通过。

### 任务 3：隔离新旧 HID service 状态并验证写入

**文件：**
- 修改：`SnapClick/Core/ExternalFunctionKeyController.swift`
- 修改：`scripts/test_external_function_key_reconnect.swift`

- [ ] **步骤 1：分离两种身份**

保留 `serviceKey(_:)` 只用于持久 baseline。新增瞬态实例 ID：

```swift
private func serviceInstanceID(_ service: IOHIDServiceClient) -> UInt64? {
    (IOHIDServiceClientGetRegistryID(service) as? NSNumber)?.uint64Value
}
```

将 `mappingReadMisses` 改为 `[UInt64: Int]`，每次枚举后删除已不在当前 service 集合中的 registry ID。Hub 重枚举得到的新 registry ID 必须从零开始，不继承旧实例的可读性判断。

- [ ] **步骤 2：明确读取状态**

读取结果使用：

```swift
enum MappingReadResult {
    case available([HIDKeyMapping])
    case temporarilyUnavailable
    case malformed
}
```

第一次 `(null)` 仍不覆盖 baseline；同一 registry ID 在后续稳定枚举中仍为 `(null)` 时可视作空映射。类型不是数组、数组元素无法完整解析时标记 `malformed`，不以 `compactMap` 静默丢弃用户映射。

- [ ] **步骤 3：写后读回**

`setMappings` 写入成功只代表“已提交”。100 ms 验证轮次必须重新通过 Event System 枚举当前 registry ID，并断言完整数组等于目标；service 已换代时按新实例重新 reconciliation，不用旧引用继续写。

- [ ] **步骤 4：增加 service generation 测试**

纯测试模拟：旧 registry ID 已有一次 miss，新 registry ID 使用相同 persistent key。断言新实例第一次读取仍为 `temporarilyUnavailable`，不会继承旧实例计数；旧实例从当前集合消失后状态被清理。

### 任务 4：加入可定位但低开销的运行日志

**文件：**
- 修改：`SnapClick/Core/ExternalFunctionKeyController.swift`
- 创建：`scripts/test_external_function_key_reconnect_runtime.sh`

- [ ] **步骤 1：增加统一日志分类**

使用：

```swift
private let logger = Logger(
    subsystem: Bundle.main.bundleIdentifier ?? "com.snapclick.app",
    category: "ExternalFunctionKey"
)
```

每个窗口只记录：事件类型、窗口编号、匿名设备指纹、service registry ID、外接 service 数、目标模式、读取结果、set 布尔结果、读回结果、结束原因和耗时。正常稳态不打印逐按键或逐映射详情。

- [ ] **步骤 2：建立只读采集脚本**

`scripts/test_external_function_key_reconnect_runtime.sh` 输出时间戳和以下命令结果：

```bash
defaults read com.snapclick.app externalFunctionKeysUseStandard
hidutil list --ndjson --matching keyboard
hidutil property --matching keyboard --get UserKeyMapping
/usr/bin/log show --style compact --last 2m \
  --predicate 'subsystem == "com.snapclick.app" AND category == "ExternalFunctionKey"'
```

脚本接收 `--label before|disconnected|reconnected` 并追加到指定报告文件，便于 10 轮测试逐轮留下证据；它不得调用 `hidutil property --set`。

- [ ] **步骤 3：用日志确认真实断点**

在修改调度行为前先用带日志的 Debug/Release build 复现一次显示器 Hub 重连，确认旧实现的最后一个事件和最后一个 reconciliation 结果。若证据显示断点不是迟到 removal，而是 `set=false`、过滤器误判或写后丢失，则只修日志证明的分支，并保留“事件不能缩短窗口”和“registry ID 隔离”两个已独立成立的修复。

### 任务 5：把显示器变化接入同一恢复窗口

**文件：**
- 修改：`SnapClick/App/AppDelegate.swift`
- 修改：`scripts/test_keyboard_settings_contract.sh`

- [ ] **步骤 1：复用现有系统通知**

当前 App 已监听 `NSApplication.didChangeScreenParametersNotification`。增加独立 selector：

```swift
@objc private func reconcileExternalFunctionKeysAfterDisplayChange() {
    externalFunctionKeyController.noteTopologyChange(.displayChanged)
}
```

该通知只触发同一个 8 秒有限窗口，不直接写映射，不新增永久 timer。

- [ ] **步骤 2：统一生命周期入口**

- 启动：`.matched` 语义启动窗口。
- 设置变化：`.settingChanged`，立即处理并验证读回。
- HID match/removal：分别记录事件类型，但进入同一窗口。
- 唤醒：`.wake`。
- 显示器参数变化：`.displayChanged`。
- 退出：取消 pending work item，再同步尝试恢复当前已连接 service 的 baseline。

- [ ] **步骤 3：运行 AppDelegate 契约**

```bash
bash scripts/test_keyboard_settings_contract.sh
```

预期：启动、设置、match/removal、唤醒、显示器变化和退出六条入口均被固定，内建键盘过滤仍存在。

### 任务 6：编译与自动回归

**文件：**
- 不新增生产文件

- [ ] **步骤 1：运行键盘专项测试**

```bash
bash scripts/test_keyboard_settings_contract.sh

tmpdir="$(mktemp -d /tmp/snapclick-fkey-policy.XXXXXX)"
xcrun swiftc scripts/test_external_function_key_policy.swift \
  SnapClick/Core/ExternalFunctionKeyPolicy.swift \
  -o "$tmpdir/test_external_function_key_policy"
"$tmpdir/test_external_function_key_policy"

tmpdir="$(mktemp -d /tmp/snapclick-fkey-reconnect.XXXXXX)"
xcrun swiftc scripts/test_external_function_key_reconnect.swift \
  SnapClick/Core/ExternalFunctionKeyPolicy.swift \
  -o "$tmpdir/test_external_function_key_reconnect"
"$tmpdir/test_external_function_key_reconnect"
```

预期：三个测试均通过；连接窗口测试必须明确覆盖迟到 removal 不缩短窗口。

- [ ] **步骤 2：运行 Debug 编译**

```bash
xcodebuild -project SnapClick.xcodeproj \
  -scheme SnapClick \
  -configuration Debug \
  CODE_SIGNING_ALLOWED=NO \
  build
```

预期：`** BUILD SUCCEEDED **`。

- [ ] **步骤 3：运行已有相关回归**

```bash
bash scripts/test_hotkey_safety.sh
bash scripts/test_input_method_restart_contract.sh
bash scripts/test_launcher_lifecycle_contract.sh
git diff --check
```

预期：全部通过，避免键盘恢复事件影响快捷键、输入法和启动台屏幕变化路径。

### 任务 7：签名构建与显示器 Hub 物理验收

**文件：**
- 生成：`build/DerivedData/Build/Products/Release/SnapClick.app`
- 生成：`dist/SnapClick.dmg`
- 生成：`artifacts/external-function-key-hub-reconnect-2026-08-17.log`

- [ ] **步骤 1：构建签名 Release**

```bash
xcodebuild -project SnapClick.xcodeproj \
  -scheme SnapClick \
  -configuration Release \
  -destination 'platform=macOS' \
  -derivedDataPath build/DerivedData \
  DEVELOPMENT_TEAM=HQ6YY6QF8H \
  CODE_SIGN_IDENTITY="Apple Development: esc_g@hotmail.com (72LZ3ELC38)" \
  CODE_SIGN_STYLE=Manual \
  build
```

若证书显示名在本机不匹配，先运行 `security find-identity -v -p codesigning`，使用属于 `HQ6YY6QF8H` 的实际证书 SHA-1；不回退到 unsigned/ad-hoc App 做权限或输入验收。

- [ ] **步骤 2：执行物理矩阵**

使用安装后的同一签名 App，依次完成：

1. 媒体模式，显示器 Hub 上的接收器重连 10 次。
2. 标准 F1-F12 模式，同一路径重连 10 次。
3. 快速断开/接入 5 次。
4. 直接 USB 接口重连 3 次。
5. Bluetooth 键盘断开/重连 3 次。
6. 睡眠/唤醒 3 次。
7. 带一对非 F1-F12 用户映射重复媒体/标准切换、Hub 重连和 App 退出。

每轮在报告中记录 service 首次出现时间、首次读回目标映射时间、恢复耗时、窗口结束原因和逐键结果。任何一轮失败都保留该轮日志，不用再次成功覆盖失败记录。

- [ ] **步骤 3：生成并验证 DMG**

```bash
scripts/build_dmg.sh build/DerivedData/Build/Products/Release/SnapClick.app
codesign --verify --deep --strict build/DerivedData/Build/Products/Release/SnapClick.app
hdiutil verify dist/SnapClick.dmg
shasum -a 256 dist/SnapClick.dmg
```

预期：App 深度签名通过，`TeamIdentifier=HQ6YY6QF8H`，DMG 验证通过并记录 SHA-256。完成这些步骤和物理矩阵后，才进入提交、推送及 GitHub Actions 验证。

## 5. 回滚边界

- 回滚调度器前先调用当前控制器的 `restoreConnectedServices()`，确认外接键盘恢复 baseline。
- 回滚只涉及本计划列出的键盘控制器、策略、AppDelegate 入口和测试，不触碰启动台、截图、音频及其他现有脏改动。
- 若新窗口逻辑出现异常，优先回退为“统一事件入口 + 有限 8 秒窗口”，不恢复会由 removal 取消 match 重试的旧双调度器。
- 删除日志时保留错误级别的 set/readback 失败记录，避免再次失去硬件故障证据。

## 6. 完成定义

同时满足以下条件才算完成：

- 自动测试、Debug build、签名 Release build、App 签名和 DMG 验证通过。
- 显示器 Hub 两种 F 键模式共 20 次重连全部恢复，快速抖动、直接 USB、Bluetooth 和唤醒矩阵通过。
- 内建键盘未变化，非 F1-F12 用户映射保留，退出恢复 baseline。
- 日志证明迟到 removal 不会缩短新 match 的恢复窗口，且每次写入都有读回结果。
- reconciliation window 结束后没有常驻 timer 或后台轮询。
