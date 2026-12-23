# 截图标注笔模式压力优化实现计划

> **面向 AI 代理的工作者：** 必需子技能：使用 superpowers:executing-plans 逐任务实现此计划。步骤使用复选框（`- [ ]`）语法跟踪进度。

**目标：** 在“截图与标注”设置页增加只包含设备最大压力和压力死区的“笔模式优化”分组，并把 SAI 压力曲线、Filter16、坐标稳定、三次曲线补点和 macOS 低延迟事件策略完整接入标注画笔。

**架构：** 保留 `AnnotationCanvas`、`AnnotationItem` 和 Core Graphics 可变线宽绘制，只替换画笔输入预处理。`AnnotationInputStabilizer` 使用固定容量输出和固定参数（压力窗口 5、坐标窗口 10、默认 1024 项压力 LUT）；`AppSettings` 只持久化设备最大压力和压力死区。活动画笔期间独占关闭 AppKit mouse coalescing，并在所有结束路径恢复原状态。

**技术栈：** Swift、SwiftUI、AppKit、Core Graphics、UserDefaults/AppStorage、xcrun swiftc、xcodebuild。

---

## 文件职责

- 修改 `scripts/test_annotation_input_stabilizer.swift`：覆盖完整 SAI 数值链、固定默认参数、尾段输出和重置隔离。
- 修改 `scripts/test_screenshot_annotation_contracts.sh`：锁定设置分组、两个持久化键、画笔 coalescing 生命周期和多点输出接入。
- 修改 `SnapClick/Modules/Screenshot/AnnotationInputStabilizer.swift`：实现 1024 项默认压力 LUT、16 位校准、Filter16、距离加权三次补点和固定容量输出。
- 修改 `SnapClick/Modules/Screenshot/AnnotationCanvas.swift`：将输入事件转换为稳定器样本，批量追加输出点，并管理 AppKit coalescing 生命周期。
- 修改 `SnapClick/Core/AppSettings.swift`：增加设备最大压力和压力死区持久化设置及中英日文案。
- 修改 `SnapClick/UI/MainWindow.swift`：在截图设置两列下方增加“笔模式优化”分组和两个滑杆。

### 任务 1：完整压力与坐标算法

- [x] 扩写 `scripts/test_annotation_input_stabilizer.swift`，断言默认参数为压力窗口 5、坐标窗口 10、压力曲线四控制点；校准顺序为最大压力、死区、LUT、压力 Filter16；首包立即输出；第三个坐标包输出四个三次曲线样本；finish 输出尾段；cancel 后不再输出。
- [x] 运行 `xcrun swiftc SnapClick/Modules/Screenshot/AnnotationInputStabilizer.swift scripts/test_annotation_input_stabilizer.swift -o /tmp/snapclick-stabilizer-test && /tmp/snapclick-stabilizer-test`，确认旧 4 样本平均与速度 EMA 因缺少新接口而失败。
- [x] 在 `AnnotationInputStabilizer.swift` 实现固定参数 SAI 稳定器；设备最大压力限制到 `0.001...1`，死区限制到 `0...0.3`；默认曲线控制点严格使用文档数值。
- [x] 重跑 Swift 行为测试并确认通过。

### 任务 2：画笔输入链与设置合同

- [x] 在 `scripts/test_screenshot_annotation_contracts.sh` 增加失败断言：存在 `annotationMaximumPressure`、`annotationPressureDeadZone`、“笔模式优化”分组、活动笔画 coalescing 保存/关闭/恢复，以及 `begin/append/finish` 多点消费。
- [x] 运行合同脚本，确认缺少新设置和新输入接口而失败。
- [x] 在 `AppSettings.swift` 添加 `@AppStorage`：设备最大压力默认 `100%`，死区默认 `6%`；补齐英文和日文翻译。
- [x] 在 `MainWindow.swift` 两列设置区下方增加全宽“笔模式优化”分组：设备最大压力 `1...100%`，死区 `0...30%`，使用与截图外观一致的纵向参数行和原生滑杆。
- [x] 在 `AnnotationCanvas.swift` 用稳定器固定容量输出替换当前 EMA 与线性补点；鼠标仍使用基准线宽，数位板使用压力链；起笔、抬笔、清空、切换工具、移出窗口和释放视图时恢复 coalescing。
- [x] 重跑合同脚本和 Swift 行为测试并确认通过。

### 任务 3：构建与可安装产物

- [x] 运行 `scripts/test_screenshot_annotation_contracts.sh` 和稳定器 Swift 测试。
- [x] 运行 `xcodebuild -project SnapClick.xcodeproj -scheme SnapClick -configuration Debug CODE_SIGNING_ALLOWED=NO build`，确认 Debug 编译通过。
- [x] 构建签名 Release：`xcodebuild -project SnapClick.xcodeproj -scheme SnapClick -configuration Release -destination 'platform=macOS' -derivedDataPath build/DerivedData DEVELOPMENT_TEAM=HQ6YY6QF8H CODE_SIGN_IDENTITY="Apple Development: esc_g@hotmail.com (72LZ3ELC38)" CODE_SIGN_STYLE=Manual build`。
- [x] 运行 `scripts/build_dmg.sh build/DerivedData/Build/Products/Release/SnapClick.app`。
- [x] 运行 `codesign --verify --deep --strict build/DerivedData/Build/Products/Release/SnapClick.app`、`hdiutil verify dist/SnapClick.dmg` 和 `shasum -a 256 dist/SnapClick.dmg`，记录结果；未收到推送要求，不提交或推送。
