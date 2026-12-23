# 截图标注零延迟 Metal 笔迹实现计划

> **面向 AI 代理的工作者：** 必需子技能：使用 superpowers:subagent-driven-development（推荐）或 superpowers:executing-plans 逐任务实现此计划。步骤使用复选框（`- [ ]`）语法来跟踪进度。

**目标：** 让截图后的数位板笔迹每个采样立即推进，并让活动笔迹处理成本不随已绘制点数增长。

**架构：** 压力校准和解析曲线保持不变，输入稳定器严格对齐 picSSS 的 `Filter8`：坐标窗口 8、压力窗口 5、每个采样立即输出且不使用未来点。活动笔迹通过透明 `CAMetalLayer` 写入保留纹理，只渲染新增线段；抬笔时继续提交现有 `AnnotationItem`，因此撤销、导出和截图效果链保持原样。

**技术栈：** Swift、AppKit、Core Graphics、Metal、QuartzCore、shell/Swift 合同测试、xcodebuild。

---

## 文件职责

- 修改 `SnapClick/Modules/Screenshot/AnnotationInputStabilizer.swift`：实现与参考工程一致的 `Filter8` 即时输出。
- 创建 `SnapClick/Modules/Screenshot/AnnotationLiveStrokeRenderer.swift`：管理活动笔迹保留纹理、样本合批和单 Present 门控。
- 创建 `SnapClick/Modules/Screenshot/AnnotationLiveStrokeShaders.metal`：绘制变宽胶囊线段并把保留纹理合成到透明 drawable。
- 修改 `SnapClick/Modules/Screenshot/AnnotationCanvas.swift`：原位追加笔迹数据，并把新增点送入 Metal 活动层。
- 修改 `SnapClick.xcodeproj/project.pbxproj`：把新增 Swift 和 Metal 文件加入应用目标。
- 修改 `scripts/test_annotation_input_stabilizer.swift`：锁定第二个样本立即输出和 8 点窗口。
- 创建 `scripts/test_annotation_live_stroke_renderer.swift`：锁定线段几何和 Present 合批状态。
- 修改 `scripts/test_screenshot_annotation_contracts.sh`：锁定无 lookahead、无值复制热路径和 Metal 活动层接入。

### 任务 1：Filter8 即时输入链

- [x] 修改 `scripts/test_annotation_input_stabilizer.swift`，断言默认坐标窗口为 8、第二个采样立即输出一个点、第三个采样输出位置 4，并删除四点曲线补点预期。
- [x] 运行 `swiftc SnapClick/Modules/Screenshot/AnnotationInputStabilizer.swift scripts/test_annotation_input_stabilizer.swift -o /tmp/snapclick_annotation_input_tests && /tmp/snapclick_annotation_input_tests`，确认因当前窗口 10 和第二样本不输出而失败。
- [x] 将 `AnnotationFilter16` 改为 8 槽环形缓冲；把坐标默认值和上限改为 8；删除 `AnnotationCurveState`，让 `append` 每次直接输出当前过滤节点。
- [x] 重跑稳定器测试并确认通过。

### 任务 2：Metal 活动笔迹保留层

- [x] 创建 `scripts/test_annotation_live_stroke_renderer.swift`，断言点按生成一个退化胶囊、连续点生成一条线段，以及 Present 在途时只合并待处理线段。
- [x] 运行新 Swift 测试，确认因类型尚不存在而失败。
- [x] 创建 `AnnotationLiveStrokeRenderer.swift`：使用固定布局线段描述、串行高优先级队列、保留纹理和单 Present 门控；每批工作只包含新增线段。
- [x] 创建 `AnnotationLiveStrokeShaders.metal`：片元着色器按到线段的距离与插值半径输出抗锯齿覆盖；合成管线采样保留纹理。
- [x] 把两个文件加入 Xcode 工程目标，并重跑新 Swift 测试。

### 任务 3：画布热路径接入

- [x] 扩展 `scripts/test_screenshot_annotation_contracts.sh`，要求 `mouseDragged` 原位修改 `currentDrawing`、活动笔迹走 `AnnotationLiveStrokeRenderer`，并禁止 `AnnotationCurveState`。
- [x] 运行合同脚本，确认因当前值复制和缺少 Metal 渲染器而失败。
- [x] 在 `AnnotationCanvas` 初始化、布局、起笔、拖动、抬笔、取消、切换工具和移出窗口路径中管理活动笔迹层。
- [x] 把 `guard var drawing = currentDrawing` 的拖动热路径改为对 `currentDrawing` 原位追加，避免 Swift Array Copy-on-Write。
- [x] Metal 层活动时不触发 AppKit 活动笔迹重放；抬笔后隐藏 Metal 层并通过现有 `commitItem` 做一次最终重绘。
- [x] 运行稳定器、Metal 逻辑和截图合同测试并确认通过。

### 任务 4：构建和可安装产物验证

- [x] 运行 `git diff --check`、三个聚焦测试和 Debug 无签名构建。
- [x] 构建签名 Release：`xcodebuild -project SnapClick.xcodeproj -scheme SnapClick -configuration Release -destination 'platform=macOS' -derivedDataPath build/DerivedData DEVELOPMENT_TEAM=HQ6YY6QF8H CODE_SIGN_IDENTITY="Apple Development: esc_g@hotmail.com (72LZ3ELC38)" CODE_SIGN_STYLE=Manual build`。
- [x] 运行 `scripts/build_dmg.sh build/DerivedData/Build/Products/Release/SnapClick.app`。
- [x] 运行 `codesign --verify --deep --strict build/DerivedData/Build/Products/Release/SnapClick.app`、`hdiutil verify dist/SnapClick.dmg`、`shasum -a 256 dist/SnapClick.dmg` 和 `lipo -archs build/DerivedData/Build/Products/Release/SnapClick.app/Contents/MacOS/SnapClick`。
- [x] 不提交、不推送；保留用户现有工作区改动。
