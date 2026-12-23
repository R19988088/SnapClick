# SnapClick 启动器原生性能优化实现计划

> **面向 AI 代理的工作者：** 必需子技能：使用 superpowers:executing-plans 逐任务实现此计划。步骤使用复选框（`- [ ]`）语法来跟踪进度。

**目标：** 保留现有液态玻璃和视觉质量，修复启动器图标资源膨胀、点击失效和窗口被遮挡。

**架构：** 继续使用一个 `NSPanel`、一个根 `NSGlassEffectView` 和现有 SwiftUI 网格。图标在后台渲染成显示所需的 256 像素 RGBA 位图并按真实字节数缓存；窗口展示使用确定的激活/Key Window/层级顺序，外部点击监听在触发按键释放后安装；呈现动画不再缩放原生玻璃根视图。

**技术栈：** Swift、SwiftUI、AppKit、Core Animation、shell 契约测试、`swiftc` 独立测试、Xcode。

**工作区约束：** 当前 `main` 含大量用户未提交改动，且 `Launcher/` 尚未跟踪。直接在当前工作区修改，不创建 worktree，不暂存或提交生产文件，不覆盖无关差异。

---

### 任务 1：建立会失败的图标资源回归测试

**文件：**
- 创建：`SnapClick/Modules/Launcher/LauncherIconRasterizer.swift`
- 创建：`scripts/test_launcher_icon_rasterizer.swift`
- 修改：`scripts/test_launcher_ui_contracts.sh`

- [ ] **步骤 1：先创建只引用期望 API 的测试**

测试构造带透明像素的 1024 像素 `NSImage`，调用：

```swift
let rendered = LauncherIconRasterizer.render(source, pixelSize: 256)
expect(rendered?.representations.count == 1, "launcher icon must retain one decoded representation")
let rep = rendered?.representations.first as? NSBitmapImageRep
expect(rep?.pixelsWide == 256 && rep?.pixelsHigh == 256, "launcher icon must be display-sized")
expect(rep?.hasAlpha == true, "launcher icon alpha must be preserved")
expect(LauncherIconRasterizer.cost(pixelSize: 256) == 262_144, "cache cost must use actual RGBA bytes")
```

- [ ] **步骤 2：运行测试并确认红灯**

运行：

```bash
cp scripts/test_launcher_icon_rasterizer.swift /tmp/main.swift
swiftc -framework AppKit SnapClick/Modules/Launcher/LauncherIconRasterizer.swift /tmp/main.swift -o /tmp/test_launcher_icon_rasterizer
```

预期：因 `LauncherIconRasterizer` 尚无实现而编译失败。

- [ ] **步骤 3：反转错误的源码契约并确认红灯**

将 `scripts/test_launcher_ui_contracts.sh` 中禁止 `NSBitmapImageRep` 的断言改为要求：

```bash
rg -q 'LauncherIconRasterizer.render' "$view"
rg -q 'LauncherIconRasterizer.cost' "$view"
rg -q 'cache.totalCostLimit = 32 \* 1024 \* 1024' "$view"
```

并要求窗口代码包含 `.popUpMenu`、`makeKey()` 和按键释放后安装外部监听。运行脚本，预期因图标加载器仍缓存原始 `NSImage` 而失败。

### 任务 2：实现显示分辨率图标管线

**文件：**
- 修改：`SnapClick/Modules/Launcher/LauncherIconRasterizer.swift`
- 修改：`SnapClick/Modules/Launcher/LauncherView.swift`
- 修改：`SnapClick.xcodeproj/project.pbxproj`

- [ ] **步骤 1：实现最小位图渲染器**

`LauncherIconRasterizer.render(_:pixelSize:)` 创建单个 `NSBitmapImageRep`，设置 sRGB、8 bit、4 通道和透明度，在后台 `NSGraphicsContext` 中使用 `.high` 插值绘制源图，最终返回只含该 representation 的 `NSImage`。`cost(pixelSize:)` 返回 `pixelSize * pixelSize * 4`。

- [ ] **步骤 2：运行独立测试确认绿灯**

运行编译命令和 `/tmp/test_launcher_icon_rasterizer`，预期输出 `launcher icon rasterizer tests passed`。

- [ ] **步骤 3：接入加载器**

在 `LauncherIconLoader` 的后台 operation 内执行：

```swift
let source = NSWorkspace.shared.icon(forFile: path)
let image = LauncherIconRasterizer.render(source, pixelSize: 256) ?? source
cache.setObject(image, forKey: key, cost: LauncherIconRasterizer.cost(pixelSize: 256))
```

把缓存总成本设为 `32 MB`，保留现有两个后台并发、`autoreleasepool`、SwiftUI 高质量插值、图标尺寸和阴影。

- [ ] **步骤 4：把新文件加入 SnapClick target**

只在 `SnapClick` group 和主 target Sources 中加入 `LauncherIconRasterizer.swift`，不修改其他 target。

- [ ] **步骤 5：运行独立测试和 UI 契约**

预期两者通过，且加载器代码中不再把 `NSWorkspace` 原始多 representation 图标直接放入缓存。

### 任务 3：固定窗口层级、Key Window 与点击链路

**文件：**
- 修改：`SnapClick/Modules/Launcher/LauncherWindowController.swift`
- 修改：`scripts/test_launcher_ui_contracts.sh`

- [ ] **步骤 1：补充失败契约**

契约要求 `show()` 的顺序为：必要时激活应用、`orderFrontRegardless()`、`makeKey()`；要求 `panel.level = .popUpMenu`、`canBecomeKey == true`，并禁止 `.floating`。外部点击监听必须在左右键均释放后安装。

- [ ] **步骤 2：运行 UI 契约确认失败点**

当前源码中的部分保护可能已存在；测试必须至少因后续动画根视图约束失败，避免无效的立即绿灯。

- [ ] **步骤 3：保留并收紧窗口实现**

展示时无条件把面板层级恢复为 `.popUpMenu`，激活应用后前置并成为 Key Window。内部 local monitor 只在事件属于其他窗口时隐藏，始终返回原事件。

- [ ] **步骤 4：增加运行时窗口探针**

Debug 构建运行后通过 `CGWindowListCopyWindowInfo` 检查启动器实际 layer 高于普通窗口；通过 Accessibility/交互测试确认启动器成为可交互窗口，而不只依赖源码字符串。

### 任务 4：避免原生玻璃根视图参与缩放动画

**文件：**
- 修改：`SnapClick/Modules/Launcher/LauncherWindowController.swift`
- 修改：`scripts/test_launcher_ui_contracts.sh`

- [ ] **步骤 1：写失败契约**

要求呈现缩放作用于 `contentContainerView.layer`，并禁止对 `panel.contentView?.layer` 设置 transform；根 `NSGlassEffectView` 始终保持原生实时玻璃，不截图、不 rasterize。

- [ ] **步骤 2：确认契约因当前根层缩放而失败**

运行 `zsh scripts/test_launcher_ui_contracts.sh`，预期指出 `preparePresentation`/`animatePresentation` 仍操作 `panel.contentView?.layer`。

- [ ] **步骤 3：实施最小动画修复**

把缩放和内容 opacity 动画移到 `contentContainerView.layer`；窗口自身用 `panel.alphaValue` 完成相同 0.22/0.16 秒淡入淡出。显示、隐藏完成和中断路径都删除旧动画并恢复单位 transform、内容 opacity 1 和窗口 alpha 1。玻璃的 style、半径、阴影和实时采样保持不变。

- [ ] **步骤 4：重跑 UI 契约**

预期通过，且不存在 `shouldRasterize`、整窗快照或第二个玻璃根。

### 任务 5：专项验证与真实资源对照

**文件：**
- 不新增生产文件

- [ ] **步骤 1：运行启动器专项测试**

```bash
cp scripts/test_launcher_icon_rasterizer.swift /tmp/main.swift
swiftc -framework AppKit SnapClick/Modules/Launcher/LauncherIconRasterizer.swift /tmp/main.swift -o /tmp/test_launcher_icon_rasterizer
/tmp/test_launcher_icon_rasterizer
zsh scripts/test_launcher_ui_contracts.sh
zsh scripts/test_startup_performance_contract.sh
cp scripts/test_launcher_models.swift /tmp/main.swift
swiftc SnapClick/Modules/Launcher/LauncherModels.swift /tmp/main.swift -o /tmp/test_launcher_models
/tmp/test_launcher_models
```

- [ ] **步骤 2：Debug 编译**

```bash
xcodebuild -project SnapClick.xcodeproj -scheme SnapClick -configuration Debug CODE_SIGNING_ALLOWED=NO build
```

预期：`** BUILD SUCCEEDED **`。

- [ ] **步骤 3：运行 Debug 或签名 Release 并验证交互**

检查搜索框、应用按钮、分页圆点、右键菜单、拖拽和文件夹；用 `CGWindowListCopyWindowInfo` 记录窗口 layer；检查液态玻璃、阴影和动画没有视觉降级。

- [ ] **步骤 4：测量反复开关**

冷启动记录 `footprint -p <pid>`；首次打开后再次记录；连续切换 20 次后第三次记录。若 CoreAnimation/IOSurface 仍随次数近似线性增长，则停止交付并回到动画生命周期排查。

### 任务 6：签名 Release、DMG 与安装验证

**文件：**
- 生成：`build/DerivedData/Build/Products/Release/SnapClick.app`
- 生成：`dist/SnapClick.dmg`

- [ ] **步骤 1：签名 Release 编译**

```bash
xcodebuild -project SnapClick.xcodeproj -scheme SnapClick -configuration Release -destination 'platform=macOS' -derivedDataPath build/DerivedData DEVELOPMENT_TEAM=HQ6YY6QF8H CODE_SIGN_IDENTITY="Apple Development: esc_g@hotmail.com (72LZ3ELC38)" CODE_SIGN_STYLE=Manual build
```

- [ ] **步骤 2：打包并验证**

```bash
scripts/build_dmg.sh build/DerivedData/Build/Products/Release/SnapClick.app
codesign --verify --deep --strict build/DerivedData/Build/Products/Release/SnapClick.app
hdiutil verify dist/SnapClick.dmg
shasum -a 256 dist/SnapClick.dmg
```

- [ ] **步骤 3：安装同签名构建并复测**

替换 `/Applications/SnapClick.app` 后确认 `Identifier=com.snapclick.app`、`TeamIdentifier=HQ6YY6QF8H`，重新执行点击、层级和 20 次开关资源对照。未收到推送指令，不 push。
