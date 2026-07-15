# 音频兼容自动恢复与增益实现计划

> **面向 AI 代理的工作者：** 必需子技能：使用 superpowers:subagent-driven-development（推荐）或 superpowers:executing-plans 逐任务实现此计划。步骤使用复选框（`- [ ]`）语法来跟踪进度。

**目标：** 让音频兼容输出只在用户显式停用时关闭，并新增独立音频设置分类及以 `50%` 为原始响度基准的放大控制。

**架构：** 保留 `softwareVolumeEnabled` 作为用户自动管理意图，物理输出切换只暂停转发并保留默认输出监听。现有系统音量 `gain` 继续保持 `0...1`，新增 `amplificationLevel` 映射到 `0...2x`，实际转发增益为两者乘积并在输出端限幅。

**技术栈：** Swift 5.9、SwiftUI、AppKit、CoreAudio、AudioToolbox、Shell 契约测试、Swift 可执行策略测试。

**工作区约束：** 当前 `main` 含用户未提交修改，且 `MainWindow.swift` 等目标文件已被修改。执行时不得提交整份脏文件；只保留实现修改并完成验证。

---

## 文件结构

- 修改 `SnapClick/Core/SoftwareVolumeController.swift`：自动恢复状态、放大值持久化、有效输出增益及实时限幅。
- 修改 `SnapClick/Core/SoftwareVolumePolicy.swift`：放大映射、有效增益和单采样限幅纯函数。
- 修改 `SnapClick/UI/MainWindow.swift`：新增音频导航与设置页面，从“其他”迁移兼容控制。
- 修改 `SnapClick/Core/AppSettings.swift`：补齐中英日“音频”和放大功能文案。
- 修改 `scripts/test_software_volume_controller_contract.sh`：自动恢复与有效增益源契约。
- 修改 `scripts/test_software_volume_policy.swift`：放大映射及限幅行为测试。
- 修改 `scripts/test_software_volume_settings_contract.sh`：独立音频分类和设置控件契约。
- 修改 `scripts/test_volume_menu_contract.sh`：确认菜单栏仍使用原有 `0...1` 系统音量。

### 任务 1：默认输出自动恢复

**文件：**
- 修改：`scripts/test_software_volume_controller_contract.sh`
- 修改：`SnapClick/Core/SoftwareVolumeController.swift:234-261`

- [ ] **步骤 1：编写失败的自动恢复契约**

将旧的“切换物理输出即清除 enabled”断言替换为：

```bash
deactivate_body=$(sed -n '/private func deactivateForSelectedOutput/,/^    }/p' "$controller")
if rg -q 'defaults\.set\(false, forKey: enabledKey\)' <<<"$deactivate_body"; then
    echo "manual output selection must preserve automatic audio compatibility" >&2
    exit 1
fi
if rg -q 'defaultOutputListener = nil' <<<"$deactivate_body"; then
    echo "manual output selection must keep watching for the control output" >&2
    exit 1
fi
rg -Uq '(?s)restartForCurrentOutput.*state == \.disabled.*current == control.*install\(\)' "$controller"
```

- [ ] **步骤 2：运行测试验证失败**

运行：`bash scripts/test_software_volume_controller_contract.sh`

预期：FAIL，报告手动输出切换仍会清除 enabled 或缺少 `.disabled` 自动安装路径。

- [ ] **步骤 3：实现最小状态转换**

`restartForCurrentOutput()` 先读取当前输出与控制输出；当状态为 `.disabled`、自动管理仍启用且当前输出为控制输出时调用 `install()`。活动状态切到物理设备时调用 `deactivateForSelectedOutput`。

```swift
private func restartForCurrentOutput() {
    guard !isChangingDefaultOutput else { return }
    guard #available(macOS 14.2, *) else { return }
    do {
        let current = try SystemAudioDevice.defaultOutputID()
        let control = try SystemAudioDevice.controlOutputID()
        if state == .disabled,
           defaults.bool(forKey: enabledKey),
           current == control {
            install()
            return
        }
        guard state == .active, current != control else { return }
        try deactivateForSelectedOutput(current)
    } catch {
        isChangingDefaultOutput = false
        restoreAndStop()
        state = .failed(error.localizedDescription)
    }
}
```

`deactivateForSelectedOutput` 不再清除 `defaultOutputListener` 或 `enabledKey`，显式 `disable()` 和 `uninstall()` 仍是唯一关闭自动管理的路径。

- [ ] **步骤 4：运行测试验证通过**

运行：`bash scripts/test_software_volume_controller_contract.sh`

预期：输出 `software volume controller contract passed`。

### 任务 2：50% 基准的软件放大

**文件：**
- 修改：`scripts/test_software_volume_policy.swift`
- 修改：`SnapClick/Core/SoftwareVolumePolicy.swift`
- 修改：`SnapClick/Core/SoftwareVolumeController.swift:20-65,152-165,320-325,655-670`
- 修改：`scripts/test_software_volume_controller_contract.sh`

- [ ] **步骤 1：编写失败的增益策略测试**

```swift
expect(amplificationMultiplier(level: 0) == 0, "zero amplification is silent")
expect(amplificationMultiplier(level: 0.5) == 1, "50 percent is unity gain")
expect(amplificationMultiplier(level: 1) == 2, "100 percent is double amplitude")
expect(effectiveOutputGain(volume: 0.5, amplificationLevel: 1) == 1,
       "half volume at full amplification is unity")
expect(limitedAudioSample(0.75, gain: 2) == 1, "positive samples are limited")
expect(limitedAudioSample(-0.75, gain: 2) == -1, "negative samples are limited")
```

- [ ] **步骤 2：运行测试验证失败**

运行：

```bash
xcrun swiftc -parse-as-library SnapClick/Core/SoftwareVolumePolicy.swift scripts/test_software_volume_policy.swift -o /tmp/snapclick_test_software_volume_policy
/tmp/snapclick_test_software_volume_policy
```

预期：编译失败，提示放大策略函数不存在。

- [ ] **步骤 3：实现纯策略函数**

```swift
func amplificationMultiplier(level: Float) -> Float {
    min(1, max(0, level)) * 2
}

func effectiveOutputGain(volume: Float, amplificationLevel: Float) -> Float {
    clampVolume(volume) * amplificationMultiplier(level: amplificationLevel)
}

func limitedAudioSample(_ sample: Float, gain: Float) -> Float {
    min(1, max(-1, sample * gain))
}
```

- [ ] **步骤 4：验证纯策略通过**

重跑步骤 2 命令。

预期：输出 `software volume policy tests passed`。

- [ ] **步骤 5：接入控制器和实时转发**

控制器新增持久化的 `@Published private(set) var amplificationLevel`，旧用户默认读取 `0.5`；`setGain` 和 `setAmplificationLevel` 都把 `effectiveOutputGain(...)` 写入 forwarder。`NativeAudioTapForwarder.setGain` 允许 `0...2`，渲染循环使用 `limitedAudioSample`。

```swift
func setAmplificationLevel(_ level: Float32) {
    amplificationLevel = min(1, max(0, level))
    defaults.set(amplificationLevel, forKey: amplificationKey)
    updateForwarderGain()
}

private func updateForwarderGain() {
    forwarder?.setGain(effectiveOutputGain(volume: gain, amplificationLevel: amplificationLevel))
}
```

- [ ] **步骤 6：验证控制器契约**

运行：`bash scripts/test_software_volume_controller_contract.sh`

预期：输出 `software volume controller contract passed`，并确认 forwarder 最大增益为 `2`、渲染路径含限幅。

### 任务 3：独立音频设置分类

**文件：**
- 修改：`scripts/test_software_volume_settings_contract.sh`
- 修改：`scripts/test_volume_menu_contract.sh`
- 修改：`SnapClick/UI/MainWindow.swift:158-201,474-495,752-948`
- 修改：`SnapClick/Core/AppSettings.swift:345-645,646-930`

- [ ] **步骤 1：编写失败的设置契约**

```bash
rg -q 'case audio *= *"audio"' "$ui"
rg -q 'case \.audio:.*return "音频"\.localized' "$ui"
rg -q 'case \.audio:.*AudioSettingsView\(\)' "$ui"
rg -q 'private struct AudioSettingsView: View' "$ui"
rg -q '音量放大' "$ui"
rg -q 'controller\.setAmplificationLevel' "$ui"
rg -q 'Slider\(value: amplification, in: 0\.\.\.1' "$ui"
```

同时断言 `OtherSettingsView` 的函数体不再包含 `SoftwareVolumeRow`。

- [ ] **步骤 2：运行测试验证失败**

运行：`bash scripts/test_software_volume_settings_contract.sh`

预期：FAIL，缺少 `.audio` 和 `AudioSettingsView`。

- [ ] **步骤 3：新增导航并迁移兼容控制**

在 `SettingsDestination` 增加 `.audio`，标题为“音频”，图标为 `speaker.wave.3`；在 `DetailView` 路由到 `AudioSettingsView()`。把 `SoftwareVolumeRow` 和错误弹窗从 `OtherSettingsView` 移入新页面。

- [ ] **步骤 4：添加放大滑杆**

`AudioSettingsView` 使用 controller binding：

```swift
private var amplification: Binding<Double> {
    Binding(
        get: { Double(audioController.amplificationLevel) },
        set: { audioController.setAmplificationLevel(Float32($0)) }
    )
}
```

滑杆范围 `0...1`、步长 `0.01`，显示 `Int(amplificationLevel * 100)%`；兼容输出未活动时仍允许调整。

- [ ] **步骤 5：补齐本地化文案**

为中英日字典加入“音频”“音量放大”“50% 为原始音量，最高可放大至两倍”等键值，确保侧边栏和设置页面不回退到中文。

- [ ] **步骤 6：验证设置与菜单契约**

运行：

```bash
bash scripts/test_software_volume_settings_contract.sh
bash scripts/test_volume_menu_contract.sh
```

预期：两个契约均通过，菜单栏音量仍为 `0...1`。

### 任务 4：完整验证

**文件：** 不新增生产文件。

- [ ] **步骤 1：运行全部音频测试**

```bash
bash scripts/test_audio_compatibility_integration.sh
bash scripts/test_audio_driver_contract.sh
bash scripts/test_software_volume_controller_contract.sh
bash scripts/test_system_audio_device_contract.sh
bash scripts/test_software_volume_settings_contract.sh
bash scripts/test_software_volume_hotkeys_contract.sh
bash scripts/test_volume_menu_contract.sh
xcrun swiftc -parse-as-library SnapClick/Core/SoftwareVolumePolicy.swift scripts/test_software_volume_policy.swift -o /tmp/snapclick_test_software_volume_policy
/tmp/snapclick_test_software_volume_policy
```

预期：全部命令退出码为 `0`。

- [ ] **步骤 2：运行 Debug 构建**

运行：`xcodebuild -project SnapClick.xcodeproj -scheme SnapClick -configuration Debug CODE_SIGNING_ALLOWED=NO build`

预期：输出 `BUILD SUCCEEDED`。

- [ ] **步骤 3：检查工作区范围**

运行：`git diff --check`、`git status --short`、`git diff -- SnapClick/Core/SoftwareVolumeController.swift SnapClick/Core/SoftwareVolumePolicy.swift SnapClick/UI/MainWindow.swift SnapClick/Core/AppSettings.swift scripts/test_software_volume_controller_contract.sh scripts/test_software_volume_policy.swift scripts/test_software_volume_settings_contract.sh scripts/test_volume_menu_contract.sh`。

预期：无冲突标记和空白错误；不提交或覆盖任务开始前已有的无关修改。
