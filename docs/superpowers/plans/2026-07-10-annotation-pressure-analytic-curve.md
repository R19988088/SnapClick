# 标注压力解析曲线实现计划

> **面向 AI 代理的工作者：** 必需子技能：使用 superpowers:executing-plans 逐任务实现此计划。步骤使用复选框（`- [ ]`）语法来跟踪进度。

**目标：** 用短解析曲线替换压力 LUT，并删除压力优化代码注释，保持可感知输出基本不变。

**架构：** 保留稳定器的校准、Filter16 和坐标补点结构，只把 `AnnotationPressureCurveLUT` 与 `PreparedPressureCurve` 替换为固定解析响应。测试先锁定误差、端点和单调性，再删除旧实现。

**技术栈：** Swift、CoreGraphics、Foundation、shell 合同测试、xcodebuild

---

### 任务 1：锁定解析曲线合同

**文件：**
- 修改：`scripts/test_annotation_input_stabilizer.swift`
- 修改：`scripts/test_screenshot_annotation_contracts.sh`

- [ ] 增加解析曲线端点、单调性和代表值断言。
- [ ] 增加无 LUT、无旧控制点、无压力实现注释的合同断言。
- [ ] 运行测试，确认因旧实现仍存在而失败。

### 任务 2：替换曲线并删除注释

**文件：**
- 修改：`SnapClick/Modules/Screenshot/AnnotationInputStabilizer.swift`
- 修改：`SnapClick/Core/AppSettings.swift`

- [ ] 用三参数幂比函数替换通用 Hermite 曲线和 1024 项 LUT。
- [ ] 保留恒等响应以隔离压力校准与 Filter16 测试。
- [ ] 删除压力设置和压力实现中的注释。
- [ ] 运行数值测试与合同测试，确认通过。

### 任务 3：构建与交付验证

**文件：**
- 产物：`dist/SnapClick.dmg`

- [ ] 运行 Debug 编译检查。
- [ ] 构建签名 Release 应用并生成 DMG。
- [ ] 验证应用及 Finder 扩展签名、DMG、SHA-256 和通用架构。
