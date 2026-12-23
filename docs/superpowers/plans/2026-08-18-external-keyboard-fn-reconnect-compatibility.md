# 外接键盘经显示器 Hub 重连后 Fn 兼容修复计划

> **面向 AI 代理的工作者：** 必需子技能：使用 `superpowers-zh:systematic-debugging`、`superpowers-zh:test-driven-development` 和 `superpowers-zh:executing-plans` 逐任务实施。步骤使用复选框（`- [ ]`）跟踪进度。

**目标：** 修复外接蓝牙键盘连接到显示器 USB Hub 时，显示器断开并重新连接后 F1-F12 音量、播放和亮度键恢复为需要 Fn 的状态；设置中的“标准功能键”开关语义在重连前后保持一致。

**架构：** 保留现有 `IOHIDManager` 拓扑回调、`IOHIDEventSystemClient` 的 `UserKeyMapping` 读写和 `ExternalFunctionKeyPolicy`。把显示器参数变化、HID match/removal、唤醒和设置变化统一送入一个可延长的有限 reconciliation window；每次写入后重新枚举并读回验证，区分持久设备 baseline 与本次 HID service 的 registry generation。

**技术栈：** Swift 5.9、Foundation、AppKit、IOKit HID、OSLog、现有 Swift/shell 契约测试、Xcode。

---

## 当前调查结论

1. 设置值是 `@AppStorage("externalFunctionKeysUseStandard")`，默认 `true`；关闭时控制器应为外接键盘写入 12 对 F1-F12 媒体映射，开启时应恢复保存的 baseline。
2. `ExternalFunctionKeyController` 已过滤内建键盘，并只接收 USB/Bluetooth transport；`AppDelegate` 已将设置变化、唤醒和 `didChangeScreenParametersNotification` 接到同一控制器。
3. 当前代码已经有 `[0, 0.1, 0.25, 0.5, 1, 2, 4, 8]` 重试窗口、registry ID 读取状态和写后读回，但故障现场仍表现为 `UserKeyMapping` 缺失时未恢复映射，因此必须用运行日志确认是服务未就绪、读写失败、服务换代还是设置语义被反转。
4. 现有 `scripts/test_external_function_key_reconnect_runtime.sh` 采集 `hidutil` 和日志，尚未证明“目标 service 首次出现后在窗口内读回 12 对映射”；计划新增逐轮时间点和判定格式，避免仅凭进程存在判断修复。

## 范围与兼容约束

- 只处理 `keyboard && Built-In != true && transport in {USB, Bluetooth*}`。
- `externalFunctionKeysUseStandard` 的默认值、设置文案和内建键盘行为保持现状。
- 非 F1-F12 的用户 `UserKeyMapping` 全量保留；baseline 按 physical unique ID/serial 保存，瞬态 readiness 按 registry ID 保存。
- 采用有限事件窗口，不引入常驻轮询、helper、第三方依赖或 `hidutil --set` 子进程。
- 日志字段限定为匿名 service key、registry ID、映射数量、目标模式、set/readback 结果和耗时，完整用户映射留在日志之外。

## 文件清单

**修改：**

- `SnapClick/Core/ExternalFunctionKeyPolicy.swift`：补齐可纯测试的窗口不变量和设置模式测试数据。
- `SnapClick/Core/ExternalFunctionKeyController.swift`：统一事件窗口、service generation、写后读回和诊断日志。
- `SnapClick/App/AppDelegate.swift`：确认显示器参数通知与设置/唤醒入口只触发同一恢复路径。
- `scripts/test_external_function_key_reconnect.swift`：增加 Fn 模式、迟到 removal、服务换代和窗口收敛测试。
- `scripts/test_keyboard_settings_contract.sh`：锁定外接过滤、统一入口和禁止旧单次 reload 调度。
- `scripts/test_external_function_key_reconnect_runtime.sh`：增加 `before/disconnected/reconnected` 轮次标签和恢复判定字段。

**生成：**

- `artifacts/external-function-key-fn-reconnect-2026-08-18.log`：物理 Hub 矩阵的逐轮证据。
- `build/DerivedData/Build/Products/Release/SnapClick.app`、`dist/SnapClick.dmg`：签名验证产物。

## 实施任务

### 任务 1：先固定设置语义和失败行为

**文件：** `SnapClick/Core/ExternalFunctionKeyPolicy.swift`、`scripts/test_external_function_key_reconnect.swift`

- [ ] 增加纯逻辑断言：`externalFunctionKeysUseStandard == false` 的目标包含 12 对媒体映射；`true` 的目标只恢复 baseline；两种模式都保留一对非 F1-F12 用户映射。
- [ ] 增加事件序列测试：`.matched` 后 `.removed`、`.displayChanged` 后 `.matched`、20 个连续事件都保持最新 deadline；窗口达到 deadline 后停止，成功读回后显式结束。
- [ ] 运行：

```bash
tmpdir="$(mktemp -d /tmp/snapclick-fn-reconnect.XXXXXX)"
xcrun swiftc scripts/test_external_function_key_reconnect.swift \
  SnapClick/Core/ExternalFunctionKeyPolicy.swift \
  -o "$tmpdir/test_external_function_key_reconnect"
"$tmpdir/test_external_function_key_reconnect"
```

预期：新增断言在实现前失败，现有 baseline/映射断言继续通过。

### 任务 2：核实并修正 service 换代后的恢复路径

**文件：** `SnapClick/Core/ExternalFunctionKeyController.swift`

- [ ] 在每次 `reload()` 记录外接 service 数、registry ID、`serviceKey`、当前模式、读取状态和映射数量；对同一 registry ID 的第一次空属性保持 pending，第二次稳定空属性才确认空数组。
- [ ] 保证 `setMappings` 成功后通过新的 service 枚举执行 readback；readback 不匹配、service 被替换或属性暂不可读时返回 pending，继续当前窗口。
- [ ] 保证旧 removal 回调只触发同一窗口，新 match 的退避序列持续到窗口结束；窗口结束时只允许 `verified` 或 `deadlineReached` 两种结果。
- [ ] 保证标准模式恢复 baseline 后清理 baseline 记录；媒体模式只有读回完整 12 对媒体映射后才持久化新的 baseline。

### 任务 3：锁定 AppKit 生命周期入口

**文件：** `SnapClick/App/AppDelegate.swift`、`scripts/test_keyboard_settings_contract.sh`

- [ ] 保留 `updateExternalFunctionKeys()`、`reconcileExternalFunctionKeysAfterWake()`、`reconcileExternalFunctionKeysAfterDisplayChange()` 三个入口，但都只调用 `noteTopologyChange`/`reconcileAfterWake`，不直接写 HID 属性。
- [ ] 契约测试要求存在 `.matched`、`.removed`、`.displayChanged`、`.wake`、`.settingChanged` 五类事件；要求存在 `IOHIDServiceClientGetRegistryID`、`pendingServiceCount`、readback；若出现旧 `scheduleReloadOnce` 则失败。
- [ ] 运行：`bash scripts/test_keyboard_settings_contract.sh`。

### 任务 4：建立真实 Hub 兼容验收

**文件：** `scripts/test_external_function_key_reconnect_runtime.sh`

- [ ] 为每轮追加 `before`、`disconnected`、`reconnected` 记录：设置值、`hidutil list --ndjson --matching keyboard`、`UserKeyMapping` 和最近 2 分钟控制器日志。
- [ ] 在 `reconnected` 记录目标外接 service 首次出现时间、首次读回目标映射时间、恢复耗时、窗口结束原因；媒体模式需读回 12 对目标映射，标准模式需保持媒体映射集合为空。
- [ ] 使用同一签名安装包执行：媒体模式 10 次、标准模式 10 次、快速断开重连 5 次、直接 USB 3 次、Bluetooth 3 次、睡眠唤醒 3 次；内建键盘和一对非 F1-F12 用户映射各做前后对比。

### 任务 5：构建、打包和完成门槛

**文件：** `build/DerivedData/Build/Products/Release/SnapClick.app`、`dist/SnapClick.dmg`

- [ ] 先运行键盘专项测试、`scripts/test_hotkey_safety.sh`、`scripts/test_input_method_restart_contract.sh`、`git diff --check`，再运行 Debug 编译：

```bash
xcodebuild -project SnapClick.xcodeproj -scheme SnapClick -configuration Debug \
  CODE_SIGNING_ALLOWED=NO build
```

- [ ] 使用项目规定的 Apple Development 签名构建 Release，执行 `scripts/build_dmg.sh`，随后运行 `codesign --verify --deep --strict`、`hdiutil verify` 和 `shasum -a 256 dist/SnapClick.dmg`。
- [ ] 只有当物理矩阵达到媒体/标准模式共 20 次恢复、无内建键盘变化、用户映射保留、退出恢复 baseline，且日志能定位每次失败分支时，才进入提交和推送流程。

## 回滚边界

- 回滚前对当前已连接外接 service 执行 baseline restore，并保留失败日志。
- 回滚范围限定为本计划列出的键盘控制器、策略、AppDelegate 入口和测试；截图、音频、启动台等无关脏改动保持原样。
- 若新逻辑异常，保留统一事件入口和有限恢复窗口，仅回退具体的日志或 readiness 判定改动；旧双调度器继续排除在实现之外。

## 完成定义

设置开关在重连前后语义一致；蓝牙键盘经显示器 Hub 断开/重连后无需 Fn 即可按当前模式控制音量等功能；所有专项测试、签名 DMG 验证和物理矩阵均有可复核证据。
