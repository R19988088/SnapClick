# 鼠标平滑滚动

目标：设置中增加普通鼠标滚轮的平滑滚动，交付签名 Release app。

采用 CGEventTap 过滤非连续滚轮，以 CVDisplayLink 驱动专用队列输出逐帧像素事件。每轴保存位置、速度和目标，采用临界阻尼弹簧；连续输入累加目标，反向输入替换非零轴目标，保留速度连续性。滚轮频率经 55ms 指数平滑后计算加速，像素与旧式行位移独立累积。默认关闭，参数默认 22 像素、180 毫秒响应、加速 0.7，支持反向与恢复参数。数值依据见同目录 `2026-09-08-smooth-scroll-reference.md`。

触控板及已有连续事件直接放行。SnapClick 设置窗口参与平滑，其他自身工具窗口、Dock、浮层菜单及带 Command/Control/Option 的操作保留原事件。目标窗口、前台程序或修饰键改变时停止尾部。权限缺失或事件监听失效时显示真实状态，启用期间重试。

- [x] 添加 `scripts/test_smooth_scroll.swift`：验证位移守恒、不同刷新频率、反向、连续输入、加速与重置。
- [x] 添加 `SmoothScrollMotion.swift` 和 `SmoothScrollController.swift`，接入 AppDelegate 生命周期。
- [x] 添加 `MouseSettingsView.swift`，接入 AppSettings 和 MainWindow，复用现有主题。
- [x] 运行针对性逻辑检查与 Debug 编译；修正发现的逻辑或接入错误。
- [x] 构建签名 Release app，核验应用及内嵌扩展身份，保留旧产物并交付 `dist/SnapClick.app`。

逻辑检查通过，Debug 与签名 Release 构建通过。最终 app 为 arm64 / x86_64 通用程序，`codesign --verify --deep --strict` 通过，应用与 Finder 扩展的 TeamIdentifier 均为 `HQ6YY6QF8H`。只读代码审阅无明确缺陷。

实际第三方程序与鼠标手感需要在签名 app 中人工试用，编译与数学检查不作为该项证据。
