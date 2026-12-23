# 启动台拖拽翻页与外接键盘功能键实现计划

> **面向 AI 代理的工作者：** 必需子技能：使用 superpowers:subagent-driven-development（推荐）或 superpowers:executing-plans 逐任务实现此计划。步骤使用复选框（`- [ ]`）语法跟踪进度。

**目标：** 让启动台支持鼠标和笔左右拖拽翻页；新增“键盘”设置页，通过“将 F1、F2 等键用作标准功能键”开关切换外接键盘的 F1-F12 行为，并把现有“Del 删除到废纸篓”开关迁入该页。

**架构：** 启动台直接复用已有 `pageGesture(pageCount:)` 和 `page` 状态，不引入第二套分页容器。外接键盘通过 IOKit 的逐 HID service `UserKeyMapping` 修改，只处理 `Built-In != true` 且传输类型为 USB/Bluetooth 的键盘；映射前保存该设备原有映射，切回标准功能键或退出 SnapClick 时精确恢复，因此内建键盘和其他自定义映射保持不变。设置页只负责持久化布尔开关和展示，生命周期由 `AppDelegate` 统一管理。

**技术栈：** Swift 5.9、SwiftUI、AppKit、IOKit HID、UserDefaults、现有 shell/Swift 契约测试、Xcode 15+、macOS 13+

**实施状态（2026-08-14）：** 任务 1-4 已落地，分页/设置/策略契约与 Debug 编译通过；签名 Release、DMG、鼠标/数位笔实机和外接键盘逐键验收待后续设备验收阶段完成。

---

## 已确认的现状与产品口径

### 现有代码路径

- `SnapClick/Modules/Launcher/LauncherView.swift:12-20` 已持有分页状态、图标拖拽状态和清理会话。
- `SnapClick/Modules/Launcher/LauncherView.swift:159-183` 在 macOS 14+ 使用横向 `ScrollView`、`.scrollTargetBehavior(.paging)` 和 `.scrollPosition(id: $page)`；当前只接入滚轮通知和捏合手势。
- `SnapClick/Modules/Launcher/LauncherView.swift:460-470` 已有 `DragGesture(minimumDistance: 28)` 的 `pageGesture(pageCount:)`，但它目前只接在 macOS 14 以下的回退分支，所以当前主路径没有鼠标/笔拖拽翻页。
- `SnapClick/Modules/Launcher/LauncherWindowController.swift:437-445` 将纵向鼠标滚轮转成 `LauncherMouseWheelPage`，这条路径必须保留。
- `SnapClick/UI/MainWindow.swift:158-203` 的设置侧栏没有“键盘”；`MainWindow.swift:477-500` 的详情路由也没有键盘页。
- `SnapClick/UI/MainWindow.swift:841-902` 的“其他”页包含“Del 删除到废纸篓”；持久化键 `finderDeleteToTrashEnabled` 及 AppDelegate 的 Finder 事件控制器已经存在，不需要迁移数据或重写删除逻辑。
- `SnapClick/App/AppDelegate.swift:41-148` 是全局控制器启动、设置变更监听和退出清理的统一入口。
- 工程使用手工 PBX 文件引用，新 Swift 文件必须显式加入 `SnapClick` target。

### 接口与设备筛选调查

- 当前 macOS SDK 的公开 IOKit 头文件包含 `IOHIDEventSystemClientCopyServices`、`IOHIDServiceClientCopyProperty`、`IOHIDServiceClientSetProperty` 和 `kIOHIDUserKeyUsageMapKey`，因此不需要复制私有声明或调用 `hidutil` 子进程。
- 只读执行 `hidutil list --matching '{"PrimaryUsagePage":1,"PrimaryUsage":6}'` 已确认当前机器的内建键盘报告为 `Built-In=1`、`Transport=FIFO`，外接接收器键盘报告为 `Built-In=0`、`Transport=USB`。实现仍必须同时检查两个属性，不能把当前设备列表硬编码进产品逻辑。
- 当前外接和内建键盘的 `UserKeyMapping` 均为 null；调查阶段未写入任何 HID property。

### 标准化设置文案

设置层级固定为：

```text
键盘
  键盘功能
    将 F1、F2 等键用作标准功能键（默认开启）
  Finder 键盘操作
    Del 删除到废纸篓
```

辅助说明固定为：

```text
仅应用于外接键盘；Mac 内建键盘继续遵循 macOS 系统设置。
```

关闭“将 F1、F2 等键用作标准功能键”后，外接键盘直接执行以下映射：

| 按键 | 系统功能 | Consumer HID usage |
| --- | --- | --- |
| F1 | 降低显示器亮度 | `0x0C00000070` |
| F2 | 提高显示器亮度 | `0x0C0000006F` |
| F3 | 调度中心 | `0x0C0000029F` |
| F4 | 启动台 | `0x0C000002A2` |
| F5 | 降低键盘背光 | `0x0C0000007A` |
| F6 | 提高键盘背光 | `0x0C00000079` |
| F7 | 快退 | `0x0C000000B4` |
| F8 | 播放/暂停 | `0x0C000000CD` |
| F9 | 快进 | `0x0C000000B3` |
| F10 | 静音 | `0x0C000000E2` |
| F11 | 降低音量 | `0x0C000000EA` |
| F12 | 提高音量 | `0x0C000000E9` |

F4 继续进入系统 Launchpad usage；当现有“接管系统启动器”开启时，仍由已有 `LauncherTriggerController` 接管，不新增旁路。

### 明确边界

- 功能键开关只作用于外接 USB、2.4GHz USB 接收器和 Bluetooth 键盘。
- `Built-In == true`、`Transport == FIFO` 的 Mac 内建键盘永不写入映射。
- 开关默认开启，即 F1-F12 保持标准功能键。升级现有用户后也保持该默认值。
- 不改变 `finderDeleteToTrashEnabled` 的 UserDefaults key、Finder 删除事件实现或权限行为，只移动设置入口。
- 不改变启动台图标排序、分组、滚轮翻页、触控板分页、捏合缩放、搜索和文件夹层级。
- 不新增第三方键盘驱动、后台 helper、轮询定时器或私有 API。

## 文件结构

**创建：**

- `SnapClick/Core/ExternalFunctionKeyPolicy.swift`：纯值类型、12 个 HID 映射、合并与恢复策略、设备快照编码。
- `SnapClick/Core/ExternalFunctionKeyController.swift`：枚举外接键盘 service、写入/恢复 `UserKeyMapping`、设备连接刷新和生命周期。
- `SnapClick/UI/KeyboardSettingsView.swift`：外接键盘标准功能键开关和 Finder Del 开关。
- `scripts/test_external_function_key_policy.swift`：纯策略单元断言。
- `scripts/test_keyboard_settings_contract.sh`：设置路由、外接过滤、控制器生命周期和 PBX 归属契约。

**修改：**

- `SnapClick/Modules/Launcher/LauncherView.swift`：把现有 `pageGesture` 接入 macOS 14+ 主分页路径，并隔离图标拖拽/文件夹状态。
- `scripts/test_launcher_ui_contracts.sh`：锁定鼠标/笔拖拽分页和与图标拖拽的冲突边界。
- `SnapClick/Core/AppSettings.swift`：新增功能键布尔设置、变更通知和中英日本地化。
- `SnapClick/App/AppDelegate.swift`：启动、重载、退出外接功能键控制器。
- `SnapClick/UI/MainWindow.swift`：新增“键盘”侧栏路由，移除“其他”页中的 Del 行。
- `SnapClick.xcodeproj/project.pbxproj`：将三个新 Swift 文件加入主 App target。

---

### 任务 1：让 macOS 14+ 主分页路径接受鼠标和笔拖拽

**文件：**
- 修改：`scripts/test_launcher_ui_contracts.sh`
- 修改：`SnapClick/Modules/Launcher/LauncherView.swift:159-183,460-470`

- [ ] **步骤 1：先写主路径拖拽契约**

在 `scripts/test_launcher_ui_contracts.sh` 现有分页断言后加入：

```bash
mac14_paging_body="$(sed -n '/if #available(macOS 14.0, \*)/,/} else {/p' "$view")"
rg -Fq '.simultaneousGesture(pageGesture(pageCount: pageCount))' <<<"$mac14_paging_body"

page_gesture_body="$(sed -n '/private func pageGesture(pageCount:/,/^    }/p' "$view")"
rg -Fq 'guard pageCount > 1' <<<"$page_gesture_body"
rg -Fq 'openGroup == nil' <<<"$page_gesture_body"
rg -Fq 'draggedItemID == nil' <<<"$page_gesture_body"
rg -Fq 'abs(value.translation.width) > abs(value.translation.height)' <<<"$page_gesture_body"

if rg -Fq '.highPriorityGesture(pageGesture' "$view"; then
    echo "launcher page drag must not steal item reordering" >&2
    exit 1
fi
```

- [ ] **步骤 2：运行契约并确认红灯**

运行：

```bash
bash scripts/test_launcher_ui_contracts.sh
```

预期：FAIL，第一处新失败为 macOS 14+ 分支缺少 `.simultaneousGesture(pageGesture(pageCount: pageCount))`；不能先出现既有契约失败。

- [ ] **步骤 3：复用现有分页手势并增加冲突守卫**

在 macOS 14+ `ScrollView` 上同时挂接现有拖拽手势；保留捏合和滚轮路径：

```swift
.onReceive(NotificationCenter.default.publisher(for: .launcherMouseWheelPage)) { notification in
    guard let direction = notification.object as? CGFloat else { return }
    stepPage(direction: direction, pageCount: pageCount)
}
.simultaneousGesture(pageGesture(pageCount: pageCount))
.simultaneousGesture(iconMagnificationGesture)
```

把 `pageGesture` 收紧为：

```swift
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
                if value.translation.width < 0 {
                    page = min(current + 1, pageCount - 1)
                } else {
                    page = max(current - 1, 0)
                }
            }
        }
}
```

SwiftUI 的 `DragGesture` 统一接收 AppKit 鼠标拖动和 tablet-point 产生的指针拖动，不需要新增 tablet event tap。`.simultaneousGesture` 保留磁贴 `.onDrag`；`draggedItemID` 一旦进入排序会话，分页手势在结束时直接退出。

- [ ] **步骤 4：运行启动台回归**

运行：

```bash
bash scripts/test_launcher_ui_contracts.sh
tmpdir="$(mktemp -d /tmp/snapclick-launcher-models.XXXXXX)"
cp scripts/test_launcher_models.swift "$tmpdir/main.swift"
xcrun swiftc "$tmpdir/main.swift" SnapClick/Modules/Launcher/LauncherModels.swift -o "$tmpdir/test_launcher_models"
"$tmpdir/test_launcher_models"
```

预期：分别输出 `Launcher UI contracts passed` 和 `launcher model tests passed`；不出现 `.onDrag`、`LauncherDropIntent` 或滚轮分页契约回归。

---

### 任务 2：建立可独立测试的外接功能键映射策略

**文件：**
- 创建：`SnapClick/Core/ExternalFunctionKeyPolicy.swift`
- 创建：`scripts/test_external_function_key_policy.swift`

- [ ] **步骤 1：先写 12 键、合并和恢复断言**

`scripts/test_external_function_key_policy.swift` 至少覆盖：

```swift
import Foundation

func expect(_ condition: @autoclosure () -> Bool, _ message: String) {
    if !condition() {
        fputs("FAIL: \(message)\n", stderr)
        exit(1)
    }
}

let mappings = ExternalFunctionKeyPolicy.mediaMappings
expect(mappings.count == 12, "F1-F12 must all be mapped")
expect(mappings.first == HIDKeyMapping(source: 0x70000003A, destination: 0xC00000070), "F1 must lower display brightness")
expect(mappings[3] == HIDKeyMapping(source: 0x70000003D, destination: 0xC000002A2), "F4 must emit Launchpad")
expect(mappings[7] == HIDKeyMapping(source: 0x700000041, destination: 0xC000000CD), "F8 must play or pause")
expect(mappings.last == HIDKeyMapping(source: 0x700000045, destination: 0xC000000E9), "F12 must raise volume")

let capsLockSwap = HIDKeyMapping(source: 0x700000039, destination: 0x700000029)
let oldF1 = HIDKeyMapping(source: 0x70000003A, destination: 0x700000004)
let baseline = [capsLockSwap, oldF1]
let enabled = ExternalFunctionKeyPolicy.applyingMediaMappings(to: baseline)
expect(enabled.contains(capsLockSwap), "unrelated mappings must survive")
expect(!enabled.contains(oldF1), "the selected mode owns F1-F12 sources")
expect(enabled.count == 13, "unrelated mapping plus twelve media mappings expected")
expect(ExternalFunctionKeyPolicy.restoring(snapshot: baseline, current: enabled) == baseline, "saved baseline must restore byte-for-byte")
expect(ExternalFunctionKeyPolicy.restoring(snapshot: nil, current: enabled) == [capsLockSwap], "missing snapshot must remove only SnapClick media pairs")

print("external function key policy tests passed")
```

- [ ] **步骤 2：运行测试验证缺失实现红灯**

运行：

```bash
xcrun swiftc scripts/test_external_function_key_policy.swift SnapClick/Core/ExternalFunctionKeyPolicy.swift -o /tmp/test_external_function_key_policy
```

预期：FAIL，错误指向文件或 `ExternalFunctionKeyPolicy`/`HIDKeyMapping` 不存在。

- [ ] **步骤 3：实现纯映射与恢复策略**

`ExternalFunctionKeyPolicy.swift` 定义以下公开给项目内部使用的类型：

```swift
import Foundation

struct HIDKeyMapping: Codable, Equatable {
    let source: UInt64
    let destination: UInt64

    static let sourceKey = "HIDKeyboardModifierMappingSrc"
    static let destinationKey = "HIDKeyboardModifierMappingDst"

    init(source: UInt64, destination: UInt64) {
        self.source = source
        self.destination = destination
    }

    init?(dictionary: [String: Any]) {
        guard let source = (dictionary[Self.sourceKey] as? NSNumber)?.uint64Value,
              let destination = (dictionary[Self.destinationKey] as? NSNumber)?.uint64Value
        else { return nil }
        self.init(source: source, destination: destination)
    }

    var dictionary: [String: NSNumber] {
        [
            Self.sourceKey: NSNumber(value: source),
            Self.destinationKey: NSNumber(value: destination)
        ]
    }
}

enum ExternalFunctionKeyPolicy {
    private static let fKeySources: [UInt64] = (0x3A...0x45).map { 0x700000000 | UInt64($0) }
    private static let mediaDestinations: [UInt64] = [
        0xC00000070, 0xC0000006F, 0xC0000029F, 0xC000002A2,
        0xC0000007A, 0xC00000079, 0xC000000B4, 0xC000000CD,
        0xC000000B3, 0xC000000E2, 0xC000000EA, 0xC000000E9
    ]

    static let mediaMappings = zip(fKeySources, mediaDestinations).map(HIDKeyMapping.init)
    private static let ownedSources = Set(fKeySources)
    private static let ownedMappings = Set(mediaMappings.map { "\($0.source):\($0.destination)" })

    static func applyingMediaMappings(to current: [HIDKeyMapping]) -> [HIDKeyMapping] {
        current.filter { !ownedSources.contains($0.source) } + mediaMappings
    }

    static func restoring(snapshot: [HIDKeyMapping]?, current: [HIDKeyMapping]) -> [HIDKeyMapping] {
        if let snapshot { return snapshot }
        return current.filter { !ownedMappings.contains("\($0.source):\($0.destination)") }
    }
}
```

- [ ] **步骤 4：运行策略测试转绿**

运行：

```bash
xcrun swiftc scripts/test_external_function_key_policy.swift SnapClick/Core/ExternalFunctionKeyPolicy.swift -o /tmp/test_external_function_key_policy
/tmp/test_external_function_key_policy
```

预期：输出 `external function key policy tests passed`。

---

### 任务 3：逐设备应用并恢复外接键盘映射

**文件：**
- 创建：`SnapClick/Core/ExternalFunctionKeyController.swift`
- 修改：`SnapClick/Core/AppSettings.swift:174-187,963-972`
- 修改：`SnapClick/App/AppDelegate.swift:24-148,193-210`
- 修改：`SnapClick.xcodeproj/project.pbxproj`
- 创建：`scripts/test_keyboard_settings_contract.sh`

- [ ] **步骤 1：先写外接过滤和生命周期契约**

`scripts/test_keyboard_settings_contract.sh` 的控制器部分固定检查：

```bash
#!/usr/bin/env bash
set -euo pipefail

controller="SnapClick/Core/ExternalFunctionKeyController.swift"
policy="SnapClick/Core/ExternalFunctionKeyPolicy.swift"
settings="SnapClick/Core/AppSettings.swift"
delegate="SnapClick/App/AppDelegate.swift"
project="SnapClick.xcodeproj/project.pbxproj"

rg -Fq 'IOHIDEventSystemClientCopyServices' "$controller"
rg -Fq 'IOHIDServiceClientConformsTo' "$controller"
rg -Fq 'kIOHIDBuiltInKey' "$controller"
rg -Fq 'kIOHIDTransportKey' "$controller"
rg -Fq 'IOHIDServiceClientCopyProperty' "$controller"
rg -Fq 'IOHIDServiceClientSetProperty' "$controller"
rg -Fq 'kIOHIDUserKeyUsageMapKey' "$controller"
rg -Fq 'IOHIDManagerRegisterDeviceMatchingCallback' "$controller"
rg -Fq 'IOHIDManagerRegisterDeviceRemovalCallback' "$controller"
rg -Fq 'IOHIDManagerScheduleWithRunLoop' "$controller"
rg -Fq 'IOHIDManagerOpen' "$controller"
rg -Fq 'IOHIDManagerClose' "$controller"
rg -Fq '@AppStorage("externalFunctionKeysUseStandard")' "$settings"
rg -Fq 'externalFunctionKeysUseStandardDidChange' "$settings"
rg -Fq 'private let externalFunctionKeyController = ExternalFunctionKeyController.shared' "$delegate"
rg -Fq 'externalFunctionKeyController.start()' "$delegate"
rg -Fq 'externalFunctionKeyController.reload()' "$delegate"
rg -Fq 'externalFunctionKeyController.stop()' "$delegate"
rg -Fq 'ExternalFunctionKeyPolicy.swift in Sources' "$project"
rg -Fq 'ExternalFunctionKeyController.swift in Sources' "$project"
```

再提取 `externalServices`/`isExternalKeyboard` 方法体，要求同时出现 `Built-In` 排除和 USB/Bluetooth 传输判断；如果仅按产品名或 VendorID 判断则失败。

- [ ] **步骤 2：运行新契约确认红灯**

运行：

```bash
bash scripts/test_keyboard_settings_contract.sh
```

预期：FAIL，第一处缺失为 `ExternalFunctionKeyController.swift`。

- [ ] **步骤 3：增加布尔设置持久化与通知**

在 `AppSettings` 增加：

```swift
@AppStorage("externalFunctionKeysUseStandard")
var externalFunctionKeysUseStandard: Bool = true {
    didSet {
        NotificationCenter.default.post(name: .externalFunctionKeysUseStandardDidChange, object: nil)
    }
}
```

在通知扩展增加：

```swift
static let externalFunctionKeysUseStandardDidChange = Notification.Name("ExternalFunctionKeysUseStandardDidChange")
```

- [ ] **步骤 4：实现 IOKit service 筛选、快照和幂等写入**

控制器必须遵守以下实现顺序：

1. `IOHIDEventSystemClientCreateSimpleClient` 创建 client。
2. `IOHIDEventSystemClientCopyServices` 枚举 service，并用 `IOHIDServiceClientConformsTo(service, kHIDPage_GenericDesktop, kHIDUsage_GD_Keyboard)` 限定键盘。
3. 读取 `kIOHIDBuiltInKey`；值为 true 立即排除。
4. 读取 `kIOHIDTransportKey`；只接受大小写无关的 `USB`、`Bluetooth` 或以 `Bluetooth` 开头的传输类型，排除 `FIFO` 和 virtual service。
5. 使用序列号/物理设备 ID；缺失时回退到 VendorID、ProductID、LocationID 组合，形成快照 key。
6. 读取当前 `kIOHIDUserKeyUsageMapKey` 并转成 `[HIDKeyMapping]`。
7. 开关关闭时，首次为该设备保存完整 baseline，再调用 `applyingMediaMappings`；已有 baseline 时不得覆盖。
8. 开关开启或 `stop()` 时，调用 `restoring(snapshot:current:)`，恢复成功后删除该设备 baseline。
9. 目标数组与当前数组相等时不写 property，避免无意义 HID service 刷新。
10. `IOHIDServiceClientSetProperty` 返回 false 时保留 baseline 并记录错误，不能假装已经恢复。

写入核心保持为单一方法：

```swift
private func setMappings(_ mappings: [HIDKeyMapping], on service: IOHIDServiceClient) -> Bool {
    let value = mappings.map(\.dictionary) as CFArray
    return IOHIDServiceClientSetProperty(
        service,
        kIOHIDUserKeyUsageMapKey as CFString,
        value
    )
}
```

设备快照使用 `JSONEncoder` 写入独立 UserDefaults key `externalFunctionKeyBaselines.v1`，值为 `[String: [HIDKeyMapping]]`。不复用 `AppSettings` 的公开 UI 属性，避免设置页承担恢复状态。

- [ ] **步骤 5：接入连接/断开刷新，不轮询**

控制器 `start()` 使用 `IOHIDManager` 匹配 Generic Desktop/Keyboard，注册：

```swift
IOHIDManagerRegisterDeviceMatchingCallback(manager, deviceChanged, context)
IOHIDManagerRegisterDeviceRemovalCallback(manager, deviceChanged, context)
IOHIDManagerScheduleWithRunLoop(manager, CFRunLoopGetMain(), CFRunLoopMode.commonModes.rawValue)
IOHIDManagerOpen(manager, IOOptionBits(kIOHIDOptionsTypeNone))
```

回调只把 `reload()` 合并调度到主队列，延迟 100ms 等待 HID event service 完成注册；连续多次回调取消上一个 `DispatchWorkItem`。启动时立即 `reload()`；退出时先恢复当前连接外接键盘的 baseline，再取消 work item，随后 `IOHIDManagerUnscheduleFromRunLoop` 并 `IOHIDManagerClose`。任何 open/close 返回值都要记录，不能静默忽略失败。

- [ ] **步骤 6：接入 AppDelegate 生命周期**

在 `AppDelegate` 增加控制器属性并按以下位置调用：

```swift
private let externalFunctionKeyController = ExternalFunctionKeyController.shared
```

`applicationDidFinishLaunching` 中在其他全局输入控制器附近：

```swift
externalFunctionKeyController.start()
NotificationCenter.default.addObserver(
    self,
    selector: #selector(updateExternalFunctionKeys),
    name: .externalFunctionKeysUseStandardDidChange,
    object: nil
)
```

设置变化入口：

```swift
@objc private func updateExternalFunctionKeys() {
    externalFunctionKeyController.reload()
}
```

`applicationWillTerminate` 调用：

```swift
externalFunctionKeyController.stop()
```

- [ ] **步骤 7：将两个 Core 文件加入主 App target 并运行契约**

手工编辑 `project.pbxproj` 时分别增加 PBXFileReference、PBXBuildFile、Core group child 和主 `PBXSourcesBuildPhase` 条目；不得重排或重写现有 PBX UUID。

运行：

```bash
bash scripts/test_keyboard_settings_contract.sh
xcrun swiftc scripts/test_external_function_key_policy.swift SnapClick/Core/ExternalFunctionKeyPolicy.swift -o /tmp/test_external_function_key_policy
/tmp/test_external_function_key_policy
```

预期：控制器契约通过，策略测试输出 `external function key policy tests passed`。

---

### 任务 4：新增“键盘”设置页并迁移 Del 开关

**文件：**
- 创建：`SnapClick/UI/KeyboardSettingsView.swift`
- 修改：`SnapClick/UI/MainWindow.swift:158-203,477-500,841-902`
- 修改：`SnapClick/Core/AppSettings.swift` 的英/日翻译字典
- 修改：`SnapClick.xcodeproj/project.pbxproj`
- 修改：`scripts/test_keyboard_settings_contract.sh`

- [ ] **步骤 1：先补设置结构和迁移契约**

在 `scripts/test_keyboard_settings_contract.sh` 增加：

```bash
ui="SnapClick/UI/MainWindow.swift"
keyboard_ui="SnapClick/UI/KeyboardSettingsView.swift"

rg -q 'case keyboard *= *"keyboard"' "$ui"
rg -q 'case \.keyboard: *return "键盘"\.localized' "$ui"
rg -q 'case \.keyboard: *return "keyboard"' "$ui"
rg -Uq '(?s)case \.keyboard:.*KeyboardSettingsView\(\)' "$ui"
rg -Fq 'SectionLabel(title: "键盘功能".localized' "$keyboard_ui"
rg -Fq 'ToggleRow(' "$keyboard_ui"
rg -Fq 'title: "将 F1、F2 等键用作标准功能键".localized' "$keyboard_ui"
rg -Fq 'isOn: $settings.externalFunctionKeysUseStandard' "$keyboard_ui"
rg -Fq '仅应用于外接键盘；Mac 内建键盘继续遵循 macOS 系统设置。' "$keyboard_ui"
rg -Fq 'title: "Del 删除到废纸篓".localized' "$keyboard_ui"
rg -Fq 'isOn: $settings.finderDeleteToTrashEnabled' "$keyboard_ui"

other_body="$(sed -n '/private struct OtherSettingsView/,/private struct SoftwareVolumeRow/p' "$ui")"
if rg -Fq 'finderDeleteToTrashEnabled' <<<"$other_body"; then
    echo "Del setting must move out of Other" >&2
    exit 1
fi

rg -Fq 'KeyboardSettingsView.swift in Sources' "$project"
```

- [ ] **步骤 2：运行契约并确认 UI 红灯**

运行：

```bash
bash scripts/test_keyboard_settings_contract.sh
```

预期：FAIL，缺少 `.keyboard` 路由或 `KeyboardSettingsView.swift`。

- [ ] **步骤 3：增加侧栏目的地和详情路由**

在 `SettingsDestination` 中将 `.keyboard` 放在 `.inputSource` 与 `.shortcuts` 之间：

```swift
case keyboard = "keyboard"
```

对应显示和图标：

```swift
case .keyboard: return "键盘".localized
case .keyboard: return "keyboard"
```

`DetailView` 增加：

```swift
case .keyboard:
    KeyboardSettingsView()
```

- [ ] **步骤 4：实现键盘页的标准功能键开关和 Finder 操作**

`KeyboardSettingsView.swift` 使用现有 `DesignCard`、`SectionLabel` 和 `ToggleRow`，不新增另一套样式。功能键使用现有开关行组件，开启值直接绑定默认值为 true 的布尔设置：

```swift
import SwiftUI

struct KeyboardSettingsView: View {
    @ObservedObject private var settings = AppSettings.shared

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            VStack(alignment: .leading, spacing: 10) {
                SectionLabel(title: "键盘功能".localized, icon: "keyboard")
                DesignCard {
                    VStack(alignment: .leading, spacing: 10) {
                        ToggleRow(
                            title: "将 F1、F2 等键用作标准功能键".localized,
                            description: "仅应用于外接键盘；Mac 内建键盘继续遵循 macOS 系统设置。".localized,
                            isOn: $settings.externalFunctionKeysUseStandard
                        )

                        Text("仅应用于外接键盘；Mac 内建键盘继续遵循 macOS 系统设置。".localized)
                            .font(.system(size: 11))
                            .foregroundStyle(.secondary)

                        if !settings.externalFunctionKeysUseStandard {
                            Text("关闭后，直接按 F1-F6 控制亮度与桌面，F7-F9 控制播放，F10-F12 控制音量。".localized)
                                .font(.system(size: 11))
                                .foregroundStyle(.secondary)
                        }
                    }
                    .padding(.horizontal, DT.rowPadH)
                    .padding(.vertical, DT.rowPadV)
                }
            }

            VStack(alignment: .leading, spacing: 10) {
                SectionLabel(title: "Finder 键盘操作".localized, icon: "folder")
                DesignCard {
                    ToggleRow(
                        title: "Del 删除到废纸篓".localized,
                        description: "Finder 中按 Del 将选中文件移到废纸篓".localized,
                        isOn: $settings.finderDeleteToTrashEnabled
                    )
                }
            }
        }
    }
}
```

从 `OtherSettingsView` 只删除 Del 的 `ToggleRow` 及它相邻的一个 `CardDivider()`；保留“双击 Shift 复制文件名”和其他设置。因为绑定仍是 `finderDeleteToTrashEnabled`，已有用户值自动保留。

- [ ] **步骤 5：补齐中英日本地化**

在 `AppSettings.swift` 现有英语、日语字典中加入以下所有新字符串：

```text
键盘
键盘功能
将 F1、F2 等键用作标准功能键
仅应用于外接键盘；Mac 内建键盘继续遵循 macOS 系统设置。
关闭后，直接按 F1-F6 控制亮度与桌面，F7-F9 控制播放，F10-F12 控制音量。
Finder 键盘操作
```

英语采用 `Keyboard`、`Keyboard Functions`、`Use F1, F2, etc. keys as standard function keys`；日语采用 `キーボード`、`キーボード機能`、`F1、F2 などのキーを標準のファンクションキーとして使用`。两种语言都必须明确“仅外接键盘、内建键盘遵循 macOS 设置”，并说明关闭开关后可直接使用亮度、桌面、播放和音量控制。

- [ ] **步骤 6：加入主 target 并运行设置回归**

将 `KeyboardSettingsView.swift` 加入 UI group 和主 `PBXSourcesBuildPhase`，然后运行：

```bash
bash scripts/test_keyboard_settings_contract.sh
bash scripts/test_settings_titles_contract.sh
bash scripts/test_software_volume_settings_contract.sh
bash scripts/test_input_source_settings.sh
```

预期：四个脚本全部退出 0；“其他”页不再含 Del，“音频”“输入法”“快捷键”路由不变。

---

### 任务 5：编译、签名包与实机验收

**文件：**
- 验证以上所有变更文件
- 生成：`build/DerivedData/Build/Products/Release/SnapClick.app`
- 生成：`dist/SnapClick.dmg`

- [ ] **步骤 1：运行聚焦契约和静态检查**

```bash
bash scripts/test_launcher_ui_contracts.sh
bash scripts/test_launcher_lifecycle_contract.sh
bash scripts/test_keyboard_settings_contract.sh
bash scripts/test_settings_titles_contract.sh
bash scripts/test_input_source_settings.sh
xcrun swiftc scripts/test_external_function_key_policy.swift SnapClick/Core/ExternalFunctionKeyPolicy.swift -o /tmp/test_external_function_key_policy
/tmp/test_external_function_key_policy
git diff --check
```

预期：所有脚本退出 0，策略测试打印通过，`git diff --check` 无输出。

- [ ] **步骤 2：运行 Debug 编译**

```bash
xcodebuild -project SnapClick.xcodeproj -scheme SnapClick -configuration Debug CODE_SIGNING_ALLOWED=NO build
```

预期：`** BUILD SUCCEEDED **`。重点确认 IOKit C API 的 Swift 桥接类型、三个新文件 target membership 和 `SettingsDestination` switch 完整。

- [ ] **步骤 3：验证启动台鼠标/笔行为**

在至少两页应用的启动台逐项检查：

1. 鼠标在网格空白处向左拖超过 28pt，只前进一页；向右拖只后退一页。
2. 笔产生的 tablet-point 拖动执行相同翻页，点击和轻微移动不翻页。
3. 上下拖动不翻页；第一页右拖、末页左拖不越界。
4. 从应用图标开始拖动仍只执行排序/分组，不触发分页。
5. 打开文件夹时，在文件夹内容内拖动不切换顶层页。
6. 鼠标滚轮、触控板横向分页、页点按钮和捏合图标尺寸保持原行为。
7. 连续左右拖动 20 次，页点与实际页面一致，不出现一次手势跳两页。

- [ ] **步骤 4：验证只修改外接键盘**

同时连接内建键盘和至少一把外接键盘：

1. 默认开启“将 F1、F2 等键用作标准功能键”时，外接键盘产生 F1-F12；内建键盘行为与修改前一致。
2. 关闭该开关后，外接 F1-F12 逐一验证表中 12 项系统与媒体功能。
3. 同一开关状态下再次验证内建 F1-F12，必须仍遵循 macOS 系统设置。
4. 拔出再插入 USB 键盘、断开再连接 Bluetooth 键盘，媒体映射自动重新应用。
5. 退出 SnapClick 后，当前连接的外接键盘恢复 baseline；重新启动 SnapClick 后按保存的开关状态重新应用。
6. 预先建立一个与 F1-F12 无关的 `UserKeyMapping`，切换开关和退出后该映射仍存在。
7. 同时连接两把不同外接键盘，两把都切换；内建键盘不变。
8. F4 在“接管系统启动器”关闭时进入系统启动台，开启时进入 SnapClick 启动台。

若某把外接键盘在硬件固件中把 Fn 组合直接转换成 Consumer usage，它不经过 F1-F12 source，SnapClick 不二次改写；验收记录该键盘型号和其固件行为，不把它误报为内建键盘回归。

- [ ] **步骤 5：按项目要求构建同身份签名 Release 和 DMG**

```bash
xcodebuild -project SnapClick.xcodeproj -scheme SnapClick -configuration Release -destination 'platform=macOS' -derivedDataPath build/DerivedData DEVELOPMENT_TEAM=HQ6YY6QF8H CODE_SIGN_IDENTITY="Apple Development: esc_g@hotmail.com (72LZ3ELC38)" CODE_SIGN_STYLE=Manual build
scripts/build_dmg.sh build/DerivedData/Build/Products/Release/SnapClick.app
codesign --verify --deep --strict build/DerivedData/Build/Products/Release/SnapClick.app
hdiutil verify dist/SnapClick.dmg
shasum -a 256 dist/SnapClick.dmg
```

预期：Release `** BUILD SUCCEEDED **`，App 深度签名和 DMG 校验通过，并记录新的 SHA-256。功能键和笔的实机验收必须使用该同身份签名安装包，编译成功不能替代输入设备验收。

---

## 回滚边界

- 启动台回滚只涉及 `LauncherView.swift` 中 macOS 14+ 的一个手势挂接和 `pageGesture` 守卫，以及对应 UI 契约；不得回滚现有分页、拖拽排序或窗口滚轮代码。
- 键盘功能回滚先调用控制器恢复所有保存的 baseline，再删除控制器/策略/UI 路由；不能只删设置页而遗留活动 `UserKeyMapping`。
- Del 设置迁移回滚只把同一个 `finderDeleteToTrashEnabled` 绑定移回“其他”，不更换持久化 key。
- `project.pbxproj` 只移除本计划新增的三个文件引用和 build phase 条目，保留工作区已有未提交变更。

## 完成判定

只有以下条件全部满足才可称为完成：聚焦契约与 Debug 构建通过；鼠标和笔均完成真实分页验收；外接键盘 12 键、热插拔、退出恢复和多键盘通过；内建键盘在开关开启和关闭时均未改变；Del 旧值在新页面保留；同身份签名 Release App 与 DMG 验证通过。本文档阶段不实施生产代码、不提交、不推送。
