import SwiftUI
import ServiceManagement

// MARK: - AppSettings

/// 全局应用设置
/// 使用 UserDefaults + @AppStorage 持久化，支持 SwiftUI 双向绑定
final class AppSettings: ObservableObject {

    // MARK: 单例

    static let shared = AppSettings()

    private init() {
        // 历史遗留：录制分辨率档位文案演进
        //   720p / 1080p / 2K / 标准 → 已废弃，回落为「与选区匹配」
        //   4K / 超清 → 原画
        let key = "recordResolution"
        if let old = UserDefaults.standard.string(forKey: key) {
            switch old {
            case "720p", "1080p", "2K", "标准":
                UserDefaults.standard.set("与选区匹配", forKey: key)
            case "4K", "超清":
                UserDefaults.standard.set("原画", forKey: key)
            default:
                break
            }
        }

        let oldPressureKey = "annotationPressureAmplification"
        let maximumPressureKey = "annotationMaximumPressure"
        let storedMaximumPressure: Double
        if let maximumPressure = UserDefaults.standard.object(forKey: maximumPressureKey) as? NSNumber {
            storedMaximumPressure = maximumPressure.doubleValue
        } else if let oldAmplification = UserDefaults.standard.object(forKey: oldPressureKey) as? NSNumber {
            storedMaximumPressure = 1 / max(1, oldAmplification.doubleValue)
        } else {
            storedMaximumPressure = 1
        }
        let normalizedMaximumPressure = (max(0.01, min(storedMaximumPressure, 1)) * 100).rounded() / 100
        let storedDeadZone = (UserDefaults.standard.object(forKey: "annotationPressureDeadZone") as? NSNumber)?.doubleValue ?? 0.06
        let normalizedDeadZone = (max(0, min(storedDeadZone, 0.3)) * 100).rounded() / 100
        UserDefaults.standard.set(normalizedMaximumPressure, forKey: maximumPressureKey)
        UserDefaults.standard.set(normalizedDeadZone, forKey: "annotationPressureDeadZone")
        annotationMaximumPressure = normalizedMaximumPressure
        annotationPressureDeadZone = normalizedDeadZone
        UserDefaults.standard.removeObject(forKey: oldPressureKey)

        if UserDefaults.standard.string(forKey: "hotkeyAreaScreenshot") == "ctrl+shift+a",
           UserDefaults.standard.string(forKey: "hotkeyWindowScreenshot") == "ctrl+shift+w" {
            UserDefaults.standard.set("alt+a", forKey: "hotkeyAreaScreenshot")
            UserDefaults.standard.set("ctrl+shift+w", forKey: "hotkeyWindowScreenshot")
        } else if UserDefaults.standard.string(forKey: "hotkeyAreaScreenshot") == "ctrl+shift+w",
                  UserDefaults.standard.string(forKey: "hotkeyWindowScreenshot") == "alt+a" {
            UserDefaults.standard.set("alt+a", forKey: "hotkeyAreaScreenshot")
            UserDefaults.standard.set("ctrl+shift+w", forKey: "hotkeyWindowScreenshot")
        } else if UserDefaults.standard.string(forKey: "hotkeyWindowScreenshot") == "ctrl+shift+a" {
            UserDefaults.standard.set("ctrl+shift+w", forKey: "hotkeyWindowScreenshot")
        }

        if UserDefaults.standard.bool(forKey: "dockWindowControlEnabled"),
           UserDefaults.standard.bool(forKey: "showInDock") {
            UserDefaults.standard.set(false, forKey: "showInDock")
        }
    }

    // MARK: 截图设置

    /// 截图保存路径（默认桌面）
    @AppStorage("screenshotSavePath")
    var screenshotSavePath: String = "~/Desktop"

    /// 截图格式（PNG / JPG / TIFF / GIF / BMP）
    @AppStorage("screenshotFormat")
    var screenshotFormat: String = "PNG"

    /// 是否为截图添加圆角
    @AppStorage("screenshotAddRoundCorner")
    var screenshotAddRoundCorner: Bool = true

    /// 截图圆角半径（点）
    @AppStorage("screenshotCornerRadius")
    var screenshotCornerRadius: Double = 12.0

    /// 是否为截图添加阴影
    @AppStorage("screenshotAddShadow")
    var screenshotAddShadow: Bool = true

    @AppStorage("annotationMaximumPressure")
    var annotationMaximumPressure: Double = 1.0

    @AppStorage("annotationPressureDeadZone")
    var annotationPressureDeadZone: Double = 0.06


    // MARK: 快捷键设置（存储为可读字符串描述，由 HotkeyManager 解析）

    /// 区域截图快捷键
    @AppStorage("hotkeyAreaScreenshot")
    var hotkeyAreaScreenshot: String = "alt+a" {
        didSet { NotificationCenter.default.post(name: .hotkeySettingsDidChange, object: nil) }
    }

    /// 窗口截图快捷键
    @AppStorage("hotkeyWindowScreenshot")
    var hotkeyWindowScreenshot: String = "ctrl+shift+w" {
        didSet { NotificationCenter.default.post(name: .hotkeySettingsDidChange, object: nil) }
    }

    /// 长截图快捷键
    @AppStorage("hotkeyLongScreenshot")
    var hotkeyLongScreenshot: String = "ctrl+shift+l" {
        didSet { NotificationCenter.default.post(name: .hotkeySettingsDidChange, object: nil) }
    }

    /// 屏幕取色快捷键
    @AppStorage("hotkeyColorPicker")
    var hotkeyColorPicker: String = "ctrl+shift+c" {
        didSet { NotificationCenter.default.post(name: .hotkeySettingsDidChange, object: nil) }
    }

    /// 贴图快捷键
    @AppStorage("hotkeyPin")
    var hotkeyPin: String = "ctrl+shift+p" {
        didSet { NotificationCenter.default.post(name: .hotkeySettingsDidChange, object: nil) }
    }

    /// 访达文件剪切快捷键（按下后标记待移动，⌘V 执行移动）
    @AppStorage("fileCutHotkey")
    var fileCutHotkey: String = "cmd+x" {
        didSet { NotificationCenter.default.post(name: .hotkeySettingsDidChange, object: nil) }
    }

    func resetHotkeys() {
        hotkeyAreaScreenshot = "alt+a"
        hotkeyWindowScreenshot = "ctrl+shift+w"
        hotkeyLongScreenshot = "ctrl+shift+l"
        hotkeyColorPicker = "ctrl+shift+c"
        hotkeyPin = "ctrl+shift+p"
        hotkeyRecordArea = "ctrl+shift+r"
        hotkeyRecordScreen = "ctrl+shift+f"
        hotkeyStopRecording = "ctrl+shift+s"
        fileCutHotkey = "cmd+x"
    }

    // MARK: 快捷键启用开关
    // 每个全局快捷键都可单独关闭；除区域截图（Alt+A）外默认关闭，
    // 避免新装用户被大量全局组合键抢占系统按键。

    @AppStorage("hotkeyAreaScreenshotEnabled")
    var hotkeyAreaScreenshotEnabled: Bool = true {
        didSet { NotificationCenter.default.post(name: .hotkeySettingsDidChange, object: nil) }
    }

    @AppStorage("hotkeyWindowScreenshotEnabled")
    var hotkeyWindowScreenshotEnabled: Bool = false {
        didSet { NotificationCenter.default.post(name: .hotkeySettingsDidChange, object: nil) }
    }

    @AppStorage("hotkeyLongScreenshotEnabled")
    var hotkeyLongScreenshotEnabled: Bool = false {
        didSet { NotificationCenter.default.post(name: .hotkeySettingsDidChange, object: nil) }
    }

    @AppStorage("hotkeyColorPickerEnabled")
    var hotkeyColorPickerEnabled: Bool = false {
        didSet { NotificationCenter.default.post(name: .hotkeySettingsDidChange, object: nil) }
    }

    @AppStorage("hotkeyPinEnabled")
    var hotkeyPinEnabled: Bool = false {
        didSet { NotificationCenter.default.post(name: .hotkeySettingsDidChange, object: nil) }
    }

    @AppStorage("hotkeyRecordAreaEnabled")
    var hotkeyRecordAreaEnabled: Bool = false {
        didSet { NotificationCenter.default.post(name: .hotkeySettingsDidChange, object: nil) }
    }

    @AppStorage("hotkeyRecordScreenEnabled")
    var hotkeyRecordScreenEnabled: Bool = false {
        didSet { NotificationCenter.default.post(name: .hotkeySettingsDidChange, object: nil) }
    }

    @AppStorage("hotkeyStopRecordingEnabled")
    var hotkeyStopRecordingEnabled: Bool = false {
        didSet { NotificationCenter.default.post(name: .hotkeySettingsDidChange, object: nil) }
    }

    @AppStorage("fileCutEnabled")
    var fileCutEnabled: Bool = false {
        didSet {
            NotificationCenter.default.post(name: .hotkeySettingsDidChange, object: nil)
            NotificationCenter.default.post(name: .finderKeyActionsDidChange, object: nil)
        }
    }

    // MARK: 鼠标平滑滚动

    @AppStorage("smoothScrollEnabled")
    var smoothScrollEnabled = false {
        didSet { NotificationCenter.default.post(name: .smoothScrollSettingsDidChange, object: nil) }
    }

    @AppStorage("smoothScrollDistance")
    var smoothScrollDistance = 22.0 {
        didSet { NotificationCenter.default.post(name: .smoothScrollSettingsDidChange, object: nil) }
    }

    @AppStorage("smoothScrollDuration")
    var smoothScrollDuration = 180.0 {
        didSet { NotificationCenter.default.post(name: .smoothScrollSettingsDidChange, object: nil) }
    }

    @AppStorage("smoothScrollAcceleration")
    var smoothScrollAcceleration = 0.7 {
        didSet { NotificationCenter.default.post(name: .smoothScrollSettingsDidChange, object: nil) }
    }

    @AppStorage("smoothScrollReversed")
    var smoothScrollReversed = false {
        didSet { NotificationCenter.default.post(name: .smoothScrollSettingsDidChange, object: nil) }
    }

    func resetSmoothScrollParameters() {
        smoothScrollDistance = 22
        smoothScrollDuration = 180
        smoothScrollAcceleration = 0.7
        smoothScrollReversed = false
    }

    // MARK: 通用设置

    /// 是否首次启动（用于显示引导页）
    @AppStorage("isFirstLaunch")
    var isFirstLaunch: Bool = true

    /// 系统语言选择 — 通过 LanguageManager 桥接以触发实时刷新
    var appLanguage: String {
        get { LanguageManager.shared.appLanguage }
        set { LanguageManager.shared.appLanguage = newValue }
    }

    /// 开机自启动
    @AppStorage("launchAtLogin")
    var launchAtLogin: Bool = false {
        didSet {
            updateLaunchAtLogin()
        }
    }

    /// 在菜单栏显示图标
    var showInMenuBar: Bool = true {
        didSet {
            NotificationCenter.default.post(name: .showInMenuBarDidChange, object: nil)
        }
    }

    /// 在程序坞中显示图标
    @AppStorage("showInDock")
    var showInDock: Bool = false {
        didSet {
            NotificationCenter.default.post(name: .showInDockDidChange, object: nil)
        }
    }

    @AppStorage("dockWindowControlEnabled")
    var dockWindowControlEnabled: Bool = false {
        didSet {
            NotificationCenter.default.post(name: .dockWindowControlDidChange, object: nil)
        }
    }

    @AppStorage("restartInputMethodOnLaunch")
    var restartInputMethodOnLaunch: Bool = true

    @AppStorage("finderDeleteToTrashEnabled")
    var finderDeleteToTrashEnabled: Bool = false {
        didSet {
            NotificationCenter.default.post(name: .finderKeyActionsDidChange, object: nil)
        }
    }

    /// 仅对外接键盘启用 F1-F12 标准功能键行为
    @AppStorage("externalFunctionKeysUseStandard")
    var externalFunctionKeysUseStandard: Bool = true {
        didSet {
            NotificationCenter.default.post(name: .externalFunctionKeysUseStandardDidChange, object: nil)
        }
    }

    @AppStorage("finderDoubleShiftCopyNamesEnabled")
    var finderDoubleShiftCopyNamesEnabled: Bool = false {
        didSet {
            NotificationCenter.default.post(name: .finderKeyActionsDidChange, object: nil)
        }
    }

    @AppStorage("screenCornerEnabled")
    var screenCornerEnabled: Bool = true {
        didSet {
            NotificationCenter.default.post(name: .screenCornerDidChange, object: nil)
        }
    }

    @AppStorage("screenCornerRadius")
    var screenCornerRadius: Double = 24 {
        didSet {
            NotificationCenter.default.post(name: .screenCornerDidChange, object: nil)
        }
    }

    @AppStorage("launcherEnabled")
    var launcherEnabled: Bool = true {
        didSet {
            NotificationCenter.default.post(name: .launcherSettingsDidChange, object: nil)
        }
    }

    @AppStorage("launcherIconSize")
    var launcherIconSize: Double = 88

    @AppStorage("launcherLockHorizontalCenter")
    var launcherLockHorizontalCenter: Bool = true

    @AppStorage("launcherGlassRadius")
    var launcherGlassRadius: Double = 30

    @AppStorage("launcherSystemTakeover")
    var launcherSystemTakeover: Bool = true {
        didSet {
            NotificationCenter.default.post(name: .launcherSettingsDidChange, object: nil)
        }
    }

    /// 外观模式（"light" / "dark" / "auto"）
    @AppStorage("appAppearance")
    var appAppearance: String = "auto"

    /// 是否开启毛玻璃/玻璃半透明效果
    @AppStorage("enableGlassEffect")
    var enableGlassEffect: Bool = true {
        didSet {
            NotificationCenter.default.post(name: .enableGlassEffectDidChange, object: nil)
        }
    }

    /// 玻璃面板透明度（0.3 ~ 1.0，值越小越透明）
    @AppStorage("glassOpacity")
    var glassOpacity: Double = 1.0 {
        didSet {
            NotificationCenter.default.post(name: .enableGlassEffectDidChange, object: nil)
        }
    }

    private func updateLaunchAtLogin() {
        if #available(macOS 13.0, *) {
            do {
                if launchAtLogin {
                    try SMAppService.mainApp.register()
                } else {
                    try SMAppService.mainApp.unregister()
                }
            } catch {
                print("[AppSettings] 开机自启动设置失败: \(error)")
            }
        }
    }

    // MARK: 新建文件设置

    @AppStorage("templateShowIcons")
    var templateShowIcons: Bool = true

    @AppStorage("templateSoundEffects")
    var templateSoundEffects: Bool = true

    @AppStorage("templateAutoOpen")
    var templateAutoOpen: Bool = false

    // MARK: 屏幕录制设置

    /// 录制文件保存路径（默认桌面）
    @AppStorage("recordSavePath")
    var recordSavePath: String = "~/Desktop"

    /// 录制格式（MOV / MP4）
    @AppStorage("recordFormat")
    var recordFormat: String = "MOV"

    /// 视频编解码（H.264 / HEVC）
    @AppStorage("recordCodec")
    var recordCodec: String = "HEVC"

    /// 帧率（30 / 60 / 120）
    @AppStorage("recordFPS")
    var recordFPS: Int = 60

    /// 分辨率（与选区匹配 / 原画）
    @AppStorage("recordResolution")
    var recordResolution: String = "与选区匹配"

    /// 录制系统音频
    @AppStorage("recordSystemAudio")
    var recordSystemAudio: Bool = true

    /// 麦克风设备名称（"无" 表示不录麦克风）
    @AppStorage("recordMicrophone")
    var recordMicrophone: String = "无"

    /// 定时录制秒数（默认 3 秒）
    @AppStorage("recordTimer")
    var recordTimer: Int = 3

    /// 鼠标高亮
    @AppStorage("recordHighlightCursor")
    var recordHighlightCursor: Bool = false

    /// 区域录制快捷键
    @AppStorage("hotkeyRecordArea")
    var hotkeyRecordArea: String = "ctrl+shift+r" {
        didSet { NotificationCenter.default.post(name: .hotkeySettingsDidChange, object: nil) }
    }

    /// 全屏录制快捷键
    @AppStorage("hotkeyRecordScreen")
    var hotkeyRecordScreen: String = "ctrl+shift+f" {
        didSet { NotificationCenter.default.post(name: .hotkeySettingsDidChange, object: nil) }
    }

    /// 停止录制快捷键
    @AppStorage("hotkeyStopRecording")
    var hotkeyStopRecording: String = "ctrl+shift+s" {
        didSet { NotificationCenter.default.post(name: .hotkeySettingsDidChange, object: nil) }
    }

    /// 默认录制范围/模式（"area" / "screen" / "window"）
    @AppStorage("recordDefaultMode")
    var recordDefaultMode: String = "area"
}

// MARK: - LanguageManager

/// 语言管理器
/// - 使用 @Published 触发 SwiftUI 实时刷新
/// - 字典覆盖所有 UI 中通过 `.localized` 引用的中文文案
public final class LanguageManager: ObservableObject {
    public static let shared = LanguageManager()

    /// 当前语言（持久化到 UserDefaults，并触发 objectWillChange）
    @Published public var appLanguage: String {
        didSet {
            UserDefaults.standard.set(appLanguage, forKey: "appLanguage")
            // 广播通知用于 AppKit 部分（菜单栏等）的刷新
            NotificationCenter.default.post(name: .appLanguageDidChange, object: nil)
        }
    }

    private init() {
        self.appLanguage = UserDefaults.standard.string(forKey: "appLanguage") ?? "zh-CN"
    }

    // MARK: - 翻译字典

    private let translations: [String: [String: String]] = [
        "en": [
            "鼠标平滑滚动": "Mouse Scrolling",
            "平滑滚动": "Smooth Scrolling",
            "平滑滚动已启用": "Smooth Scrolling Enabled",
            "平滑滚动未启用": "Smooth Scrolling Disabled",
            "已获得辅助功能权限": "Accessibility Access Granted",
            "SnapClick 已就绪": "SnapClick is ready",
            "无法启动平滑滚动": "Unable to start smooth scrolling",
            "每格滚动距离": "Distance per Notch",
            "平滑度": "Smoothness",
            "滚动加速": "Acceleration",
            "反转滚动方向": "Reverse Scrolling Direction",
            "触控板、Magic Mouse 及其他连续滚动输入不受影响。": "Trackpads, Magic Mouse and other continuous scrolling inputs are unaffected.",
            "恢复默认设置": "Restore Defaults",
            "像素": "px",
            "毫秒": "ms",
            "重试": "Retry",
            // 应用 & 版本
            "SnapClick": "SnapClick",
            "v1.0.2": "v1.0.2",
            "版本 1.0.2": "Version 1.0.2",
            "版本 %@": "Version %@",
            "发现新版本": "Update Available",
            "检测到新版本 %@，当前版本 %@。是否前往下载页面？": "A new version %@ is available (current: %@). Go to the download page?",
            "前往下载": "Download",
            "稍后": "Later",
            "已是最新版本": "You're Up to Date",
            "当前版本 %@ 已是最新。": "Current version %@ is the latest.",
            "好": "OK",
            "检查更新失败": "Update Check Failed",
            "无法连接到更新服务器，请检查网络后重试。": "Could not connect to the update server. Please check your network and try again.",
            "设置": "Settings",
            "设置…": "Settings…",
            "退出 SnapClick": "Quit SnapClick",
            "音量": "Volume",
            "系统总音量": "System Volume",
            "启用音量控制": "Enable Volume Control",
            "正在安装音频驱动…": "Installing Audio Driver…",
            "正在启用音量控制…": "Starting Volume Control…",
            "重试音量控制": "Retry Volume Control",
            "音频驱动": "Audio Driver",
            "使用系统音量键控制内建扬声器和外接显示器": "Use the system volume keys with built-in speakers and external displays",
            "安装": "Install",
            "卸载": "Uninstall",
            "音频驱动操作失败": "Audio Driver Operation Failed",
            "软件音量": "Software Volume",
            "软件音量操作失败": "Software Volume Failed",
            "音频兼容输出": "Audio Compatibility Output",
            "音频兼容输出操作失败": "Audio Compatibility Output Failed",
            "音量放大": "Audio Boost",
            "50% 等于系统 100% 响度，最高可放大至两倍": "50% matches the system's 100% loudness; boost up to 2x",
            "启动 SnapClick 时重启输入法": "Restart Input Method When SnapClick Starts",
            "避免音频兼容功能影响系统语音输入": "Prevents audio compatibility from affecting system dictation",
            "需要 macOS 14.2 或更高版本": "Requires macOS 14.2 or later",
            "未启用": "Disabled",
            "等待切回": "Waiting to Switch Back",
            "异常": "Error",
            "停用": "Disable",
            "启用": "Enable",
            "当前输入法": "Current Input Method",
            "重启输入法": "Restart Input Method",
            "输入法重启失败": "Input Method Restart Failed",
            "请按下组合键...": "Press a key combination…",
            "无": "None",
            "更改…": "Change…",

            // 侧边栏 / 导航
            "通用": "General",
            "截图与标注": "Screenshot & Annotation",
            "贴图 & 取色": "Pin & Color",
            "右键菜单": "Right-Click Menu",
            "输入法": "Input Method",
            "键盘": "Keyboard",
            "键盘功能": "Keyboard Functions",
            "将 F1、F2 等键用作标准功能键": "Use F1, F2, etc. keys as standard function keys",
            "仅应用于外接键盘；Mac 内建键盘继续遵循 macOS 系统设置。": "Applies only to external keyboards; the built-in keyboard continues to follow macOS settings.",
            "关闭后，直接按 F1-F6 控制亮度与桌面，F7-F9 控制播放，F10-F12 控制音量。": "When off, press F1-F6 for brightness and desktop controls, F7-F9 for playback, and F10-F12 for volume.",
            "Finder 键盘操作": "Finder Keyboard Actions",
            "访达": "Finder",
            "文件剪切": "File Cut",
            "选中文件后标记，⌘V 移动": "Mark the selection, then ⌘V to move",
            "已开启": "On",
            "已关闭": "Off",
            "修改后立即生效": "Changes take effect immediately",
            "点击快捷键区域后，按下目标组合键即可完成录制，更改会实时应用到全局监听。关闭开关后该快捷键不再抢占系统按键，菜单栏功能不受影响。": "Click a shortcut field, then press the key combination to record it. Changes apply to global listening immediately. When a switch is off, the shortcut stops capturing system keys; menu bar actions still work.",
            "其他": "Other",
            "关于": "About",
            "请选择一个设置项": "Please select a setting",
            "从左侧侧边栏选择要配置的功能模块": "Select a module to configure from the sidebar",

            // 欢迎页
            "SETUP PROGRESS": "SETUP PROGRESS",
            "已启用": "Enabled",
            "欢迎使用 SnapClick": "Welcome to SnapClick",
            "让您的 macOS 效率飞跃，请授予以下权限以开启全部功能": "Boost your macOS productivity. Please grant the following permissions to enable all features.",
            "完成设置": "Complete Setup",
            "您可以随时在系统偏好设置中撤销或调整这些权限。": "You can revoke or adjust these permissions at any time in System Settings.",
            "已授权": "Authorized",
            "未授权": "Unauthorized",
            "去授权": "Authorize",
            "去启用": "Enable",
            "重置": "Reset",
            " / 3 已授权": " / 3 Authorized",

            // 通用设置页
            "权限状态概览": "Permissions Overview",
            "全部已授权": "All Permissions Granted",
            "存在未授权项": "Some Permissions Missing",
            "屏幕录制权限": "Screen Recording Permission",
            "区域/窗口截图及放大镜取色所需": "Required for screenshots & magnifier color picker",
            "辅助功能权限": "Accessibility Permission",
            "全局快捷键拦截与响应所需": "Required for global hotkey interception",
            "Finder 右键扩展": "Finder Right-Click Extension",
            "在 Finder 中显示增强右键菜单所需": "Required to show enhanced right-click menu in Finder",
            "刷新权限状态": "Refresh Permissions",
            "重新检测": "Re-check",
            "检测中…": "Checking…",
            "启动与系统": "Startup & System",
            "开机自启动": "Launch at Login",
            "在菜单栏显示图标": "Show Icon in Menu Bar",
            "在程序坞中显示图标": "Show Icon in Dock",
            "在下方程序坞中显示应用图标": "Show the application icon in the Dock",
            "屏幕圆角": "Screen Rounded Corners",
            "在屏幕四角叠加圆角遮罩，壁纸和桌面实时生效": "Overlay rounded masks on the screen corners, visible on wallpaper and desktop in real time",
            "屏幕圆角尺寸": "Screen Corner Size",
            "调整圆角遮罩半径": "Adjust the corner mask radius",
            "Dock 窗口控制": "Dock Window Control",
            "悬停 Dock 图标时预览并控制该应用窗口": "Preview and control windows from the hovered Dock icon",
            "截图包含边框投影": "Include Screenshot Border Shadow",
            "复制、保存和标注截图时保留圆角外的投影边框": "Keep the shadow border outside rounded screenshots when copying, saving, or annotating",
            "Del 删除到废纸篓": "Delete to Trash with Del",
            "Finder 中按 Del 将选中文件移到废纸篓": "Press Del in Finder to move selected files to Trash",
            "双击 Shift 复制文件名": "Double Shift to Copy Names",
            "Finder 多选时连按两次 Shift 复制文件名，每行一个并按名称排序": "Double press Shift with multiple Finder selections to copy sorted names, one per line",
            "输入法偏好": "Input Method Preference",
            "首选输入法": "Preferred Input Method",
            "普通应用统一使用此输入法": "Use this input method in regular apps",
            "没有可用的输入法": "No available input methods",
            "保留用户选择": "Keep User Selection",
            "手动切换后，将新输入法设为首选": "Make a manually selected input method the new preference",
            "例外应用": "Exception Apps",
            "以下应用忽略首选输入法并使用系统规则": "These apps ignore the preference and use macOS rules",
            "暂无例外应用": "No exception apps",
            "添加例外应用": "Add Exception App",
            "移除例外应用": "Remove Exception App",
            "选择应用": "Choose App",
            "语言与外观偏好": "Language & Appearance",
            "系统语言": "System Language",
            "应用界面及菜单的呈现语言": "Display language for the app interface and menus",
            "简体中文": "Simplified Chinese",
            "English (US)": "English (US)",
            "日本語": "Japanese",
            "毛玻璃效果": "Glass Effect",
            "使窗口背景呈现半透明的玻璃质感": "Make window backgrounds translucent and glassy",
            "面板透明度": "Panel Opacity",
            "透明": "Transparent",
            "不透明": "Opaque",
            "全局快捷键": "Global Shortcuts",
            "截图": "Screenshot",
            "区域截图": "Screenshot",
            "窗口截图": "Window Screenshot",
            "点击截取窗口 · 拖拽选择区域": "Click to capture window · Drag to select area",
            "点击确认 · Enter 确定  |  ESC 取消": "Click to confirm · Press Enter  |  ESC Cancel",
            "选取目标窗口": "Select target window",
            "长截图": "Long Screenshot",
            "屏幕取色": "Color Picker",
            "贴图": "Pin Image",

            // 截图设置
            "保存路径与格式": "Save Path & Format",
            "保存路径": "Save Path",
            "默认格式": "Default Format",
            "截图外观美化": "Screenshot Beautification",
            "添加圆角": "Add Rounded Corners",
            "圆角半径": "Corner Radius",
            "添加阴影": "Add Shadow",
            "笔模式优化": "Pen Mode Optimization",
            "设备最大压力": "Device Maximum Pressure",
            "达到完整压力所需的设备输入上限": "Device input required to reach full pressure",
            "压力死区": "Pressure Dead Zone",
            "忽略数位板起始压力噪声": "Ignore low-end tablet pressure noise",

            // 取色 & 贴图
            "取色器": "Color Picker",
            "贴图板": "Pin Board",
            "启动取色": "Launch Color Picker",
            "默认复制格式": "Default Copy Format",
            "颜色历史（最近 20 个）": "Color History (Latest 20)",
            "快捷键": "Shortcut",
            "暂无历史记录": "No History",
            "贴图快捷键": "Pin Image Shortcut",
            "复制": "Copy",
            "清空历史": "Clear History",
            "窗口控制": "Window Control",
            "显示全部": "Show All",
            "隐藏全部": "Hide All",
            "关闭全部": "Close All",
            "关闭贴图": "Close Pin",
            "复制图片": "Copy Image",
            "存储到历史": "Save to History",

            // 右键菜单设置
            "常用目录": "Common Directories",
            "常用目录 (Common Directories)": "Common Directories",
            "从右键菜单快速访问常用文件夹。": "Quickly access common folders from the right-click menu.",
            "恢复默认": "Restore Defaults",
            "添加目录": "Add Directory",
            "选择目录": "Select Directory",
            "桌面": "Desktop",
            "文稿": "Documents",
            "下载": "Downloads",
            "图片": "Pictures",
            "名称": "Name",
            "路径": "Path",
            "暂无常用目录，请点击上方按钮添加": "No common directories yet. Click the button above to add.",
            "新建常用文件 (New File Templates)": "New File Templates",
            "新建常用文件，这些文件将显示在右键菜单中。": "Create common files. These templates will appear in the right-click menu.",
            "添加": "Add",
            "导入": "Import",
            "图标": "Icon",
            "显示名称": "Display Name",
            "后缀": "Extension",
            "主菜单": "Main Menu",
            "操作": "Actions",
            "内置": "Built-in",
            "显示图标": "Show Icons",
            "开启提示音": "Enable Sound Effects",
            "自动打开": "Auto Open",
            "Pro Tip:": "Pro Tip:",
            "在 Finder 中按住 Option (⌥) 键右击，可查看系统原生右键菜单。": "Hold Option (⌥) and right-click in Finder to see the native system right-click menu.",
            "添加自定义模板": "Add Custom Template",
            "模板名称（如 Vue 组件）": "Template name (e.g. Vue Component)",
            "扩展名（如 vue）": "Extension (e.g. vue)",
            "取消": "Cancel",
            "开发者工具": "Developer Tools",
            "已安装的工具会自动显示在\"用…打开\"子菜单中，无需手动配置。": "Installed tools will automatically appear in the \"Open With…\" submenu.",
            "已安装": "Installed",
            "未安装": "Not Installed",
            "如需添加更多工具，请确保对应应用已通过 App Store 或官网安装。": "To add more tools, please ensure they are installed via the App Store or official website.",
            "新建文件模板": "New File Templates",

            // 关于
            "专为 macOS 打造的原生效率整合包\n右键增强 · 截图标注 · 屏幕录制 · 贴图取色":
                "A native productivity suite built for macOS\nRight-Click · Screenshots · Screen Recording · Color Picker",

            // 提示对话框
            "剪贴板未包含图片": "Clipboard does not contain an image",
            "请先使用 ⌘C 复制一张图片或使用截图功能，随后即可在此直接贴图。": "Please copy an image with ⌘C or take a screenshot first, then you can pin it here.",
            "好的": "OK",
            "需要屏幕录制权限": "Screen Recording Permission Required",
            "请在系统设置 → 隐私与安全性 → 屏幕录制中授权 SnapClick。": "Please authorize SnapClick in System Settings → Privacy & Security → Screen Recording.",
            "去设置": "Open Settings",
            "需要辅助功能权限": "Accessibility Permission Required",
            "请在系统设置 → 隐私与安全性 → 辅助功能中授权 SnapClick。": "Please authorize SnapClick in System Settings → Privacy & Security → Accessibility.",

            // 欢迎页权限卡片
            "Finder 增强": "Finder Enhancement",
            "屏幕录制 (Screen Recording)": "Screen Recording",
            "辅助功能 (Accessibility)": "Accessibility",
            "Finder 右键扩展 (Finder Extension)": "Finder Extension",
            "用于区域/窗口截图及放大镜取色": "Required for area/window screenshots and magnifier color picker",
            "用于全局快捷键拦截与极速响应": "Required for global hotkey interception and rapid response",
            "直接在系统右键菜单中集成高级新建文件与复制工具": "Integrate new file creation and copy tools directly in the system right-click menu",

            // 取色器
            "单击取色并复制到剪贴板": "Click to pick color and copy to clipboard",

            // 侧边栏 - 新增
            "Finder 右键": "Finder Right-Click",
            "请从左侧选择设置项": "Select a setting from the sidebar",

            // 截图设置 - 新增
            "截图外观": "Screenshot Appearance",
            "窗口透明": "Window Transparency",
            "保留截图原始透明度": "Preserve original transparency in screenshots",
            "储存设置": "Storage",

            // 快捷键 - 新增
            "快速编辑": "Quick Edit",
            "打开标注编辑": "Open annotation editor",
            "点击录制": "Click to Record",
            "复位快捷键": "Reset Shortcuts",

            // 关于页 - 新增
            "官方网站": "Official Website",
            "检查更新": "Check for Updates",
            "高性能屏幕录制，支持音频路由与 GIF 导出。": "High-performance screen recording with audio routing & GIF export.",

            // 右键菜单 - 新增
            "菜单行为": "Menu Behavior",

            // 取色 & 贴图 - 新增
            "按下快捷键后，将鼠标悬停在目标颜色上并单击即可拾取，支持屏幕任意位置。": "After pressing the shortcut, hover over the target color and click to pick. Works anywhere on screen.",
            "从剪贴板抓取图片并钉在屏幕上": "Grab image from clipboard and pin it on screen",
            "使用贴图功能钉上图片后将在此显示最近记录": "Recently pinned images will appear here",

            // 屏幕录制 - 新增
            "屏幕录制": "Screen Recording",
            "音频": "Audio",
            "录制预览": "Recording Preview",
            "录制范围": "Recording Area",
            "选区录制": "Area Selection",
            "全屏录制": "Full Screen",
            "应用窗口": "App Window",
            "视频参数": "Video Settings",
            "分辨率": "Resolution",
            "与选区匹配": "Match Selection",
            "原画": "Original Quality",
            "帧率": "Frame Rate",
            "视频格式": "Format",
            "编解码": "Codec",
            "音频与高级": "Audio & Advanced",
            "系统声音": "System Audio",
            "录制系统内部声音（macOS 13+）": "Record internal system audio (macOS 13+)",
            "麦克风": "Microphone",
            "定时录制": "Countdown Timer",
            "关闭": "Off",
            "鼠标高亮": "Highlight Cursor",
            "录制时高亮显示鼠标光标位置": "Highlight mouse cursor during recording",
            "保存位置": "Save Location",
            "区域录制": "Area Record",
            "选取矩形录制区域": "Select rectangular area to record",
            "全屏开始": "Record Full Screen",
            "立即录制全屏": "Start full-screen recording immediately",
            "选区录制快捷键": "Area Recording Shortcut",
            "全屏录制快捷键": "Full Screen Shortcut",
            "单击选取录制区域": "Click to select recording area",
            "高帧率（流畅）": "High FPS (Smooth)",
            "无损": "Lossless",
            "取消录制？": "Cancel Recording?",
            "当前录制的视频将被丢弃且无法恢复。如需保留，请先点击停止按钮。": "The current recording will be discarded and cannot be recovered. To keep it, click Stop first.",
            "取消录制": "Cancel Recording",
            "继续录制": "Continue Recording",
            "取消并删除": "Cancel & Delete",
            "停止并保存": "Stop & Save",
        ],
        "ja": [
            "鼠标平滑滚动": "マウススクロール",
            "平滑滚动": "スムーズスクロール",
            "平滑滚动已启用": "スムーズスクロール有効",
            "平滑滚动未启用": "スムーズスクロール無効",
            "已获得辅助功能权限": "アクセシビリティ許可済み",
            "SnapClick 已就绪": "SnapClick の準備完了",
            "无法启动平滑滚动": "スムーズスクロールを開始できません",
            "每格滚动距离": "1 ノッチの移動距離",
            "平滑度": "滑らかさ",
            "滚动加速": "スクロール加速",
            "反转滚动方向": "スクロール方向を反転",
            "触控板、Magic Mouse 及其他连续滚动输入不受影响。": "トラックパッド、Magic Mouse などの連続スクロール入力には影響しません。",
            "恢复默认设置": "初期設定に戻す",
            "像素": "px",
            "毫秒": "ms",
            "重试": "再試行",
            "SnapClick": "SnapClick",
            "v1.0.2": "v1.0.2",
            "版本 1.0.2": "バージョン 1.0.2",
            "版本 %@": "バージョン %@",
            "发现新版本": "アップデートがあります",
            "检测到新版本 %@，当前版本 %@。是否前往下载页面？": "新しいバージョン %@ が利用可能です（現在: %@）。ダウンロードページを開きますか？",
            "前往下载": "ダウンロード",
            "稍后": "後で",
            "已是最新版本": "最新バージョンです",
            "当前版本 %@ 已是最新。": "現在のバージョン %@ が最新です。",
            "好": "OK",
            "检查更新失败": "アップデートの確認に失敗しました",
            "无法连接到更新服务器，请检查网络后重试。": "アップデートサーバーに接続できません。ネットワークを確認して再試行してください。",
            "设置": "設定",
            "设置…": "設定…",
            "退出 SnapClick": "SnapClick を終了",
            "请按下组合键...": "キーの組み合わせを押してください…",
            "无": "なし",
            "更改…": "変更…",

            "通用": "一般",
            "截图与标注": "スクリーンショットと注釈",
            "贴图 & 取色": "ピン留めとカラーピッカー",
            "右键菜单": "右クリックメニュー",
            "输入法": "入力ソース",
            "键盘": "キーボード",
            "键盘功能": "キーボード機能",
            "将 F1、F2 等键用作标准功能键": "F1、F2 などのキーを標準のファンクションキーとして使用",
            "仅应用于外接键盘；Mac 内建键盘继续遵循 macOS 系统设置。": "外付けキーボードにのみ適用。内蔵キーボードは macOS の設定に従います。",
            "关闭后，直接按 F1-F6 控制亮度与桌面，F7-F9 控制播放，F10-F12 控制音量。": "オフにすると、F1-F6 で明るさとデスクトップ、F7-F9 で再生、F10-F12 で音量を操作します。",
            "Finder 键盘操作": "Finder キーボード操作",
            "访达": "Finder",
            "文件剪切": "ファイルカット",
            "选中文件后标记，⌘V 移动": "選択項目をマークし、⌘V で移動",
            "已开启": "オン",
            "已关闭": "オフ",
            "修改后立即生效": "変更はすぐに反映されます",
            "点击快捷键区域后，按下目标组合键即可完成录制，更改会实时应用到全局监听。关闭开关后该快捷键不再抢占系统按键，菜单栏功能不受影响。": "ショートカット欄をクリックし、目的のキーを押して登録します。変更はグローバル監視にすぐ反映されます。スイッチをオフにするとシステムキーを占有しません。メニューバーの機能は引き続き使用できます。",
            "其他": "その他",
            "音频驱动": "オーディオドライバ",
            "使用系统音量键控制内建扬声器和外接显示器": "システム音量キーで内蔵スピーカーと外部ディスプレイを制御",
            "安装": "インストール",
            "卸载": "アンインストール",
            "音频驱动操作失败": "オーディオドライバの操作に失敗しました",
            "软件音量": "ソフトウェア音量",
            "软件音量操作失败": "ソフトウェア音量の操作に失敗しました",
            "音频兼容输出": "オーディオ互換出力",
            "音频兼容输出操作失败": "オーディオ互換出力の操作に失敗しました",
            "音量放大": "音量ブースト",
            "50% 等于系统 100% 响度，最高可放大至两倍": "50%がシステム100%の音量、最大2倍まで増幅",
            "启动 SnapClick 时重启输入法": "SnapClick起動時に入力ソースを再起動",
            "避免音频兼容功能影响系统语音输入": "オーディオ互換機能が音声入力に影響するのを防ぎます",
            "需要 macOS 14.2 或更高版本": "macOS 14.2以降が必要です",
            "未启用": "無効",
            "等待切回": "切り替え待ち",
            "异常": "エラー",
            "停用": "無効にする",
            "启用": "有効にする",
            "当前输入法": "現在の入力ソース",
            "重启输入法": "入力ソースを再起動",
            "输入法重启失败": "入力ソースの再起動に失敗しました",
            "关于": "情報",
            "请选择一个设置项": "設定項目を選択してください",
            "从左侧侧边栏选择要配置的功能模块": "左のサイドバーから設定するモジュールを選択",

            "SETUP PROGRESS": "セットアップの進行状況",
            "已启用": "有効",
            "欢迎使用 SnapClick": "SnapClick へようこそ",
            "让您的 macOS 效率飞跃，请授予以下权限以开启全部功能": "macOS の生産性を向上させます。すべての機能を有効にするには以下の権限を付与してください。",
            "完成设置": "セットアップを完了",
            "您可以随时在系统偏好设置中撤销或调整这些权限。": "これらの権限はシステム設定でいつでも取り消しや調整が可能です。",
            "已授权": "承認済み",
            "未授权": "未承認",
            "去授权": "認証",
            "去启用": "有効化",
            "重置": "リセット",
            " / 3 已授权": " / 3 承認済み",

            "权限状态概览": "権限の概要",
            "全部已授权": "すべて承認済み",
            "存在未授权项": "未承認の項目があります",
            "屏幕录制权限": "画面録画の権限",
            "区域/窗口截图及放大镜取色所需": "スクリーンショットとカラーピッカーに必要",
            "辅助功能权限": "アクセシビリティの権限",
            "全局快捷键拦截与响应所需": "グローバルショートカットの取得に必要",
            "Finder 右键扩展": "Finder 右クリック拡張",
            "在 Finder 中显示增强右键菜单所需": "Finder で右クリックメニューを拡張するために必要",
            "刷新权限状态": "権限を更新",
            "重新检测": "再チェック",
            "检测中…": "確認中…",
            "启动与系统": "起動とシステム",
            "开机自启动": "ログイン時に起動",
            "在菜单栏显示图标": "メニューバーにアイコンを表示",
            "在程序坞中显示图标": "ドックにアイコンを表示",
            "在下方程序坞中显示应用图标": "ドックにアプリのアイコンを表示する",
            "屏幕圆角": "画面の角丸",
            "在屏幕四角叠加圆角遮罩，壁纸和桌面实时生效": "画面の四隅に角丸マスクを重ね、壁紙とデスクトップにリアルタイムで反映",
            "屏幕圆角尺寸": "画面角丸サイズ",
            "调整圆角遮罩半径": "角丸マスクの半径を調整",
            "Dock 窗口控制": "Dock ウィンドウ制御",
            "悬停 Dock 图标时预览并控制该应用窗口": "Dock アイコンにホバーしてそのアプリのウィンドウをプレビュー、操作",
            "截图包含边框投影": "スクリーンショットに境界シャドウを含める",
            "复制、保存和标注截图时保留圆角外的投影边框": "コピー、保存、注釈時に角丸外側のシャドウ境界を保持",
            "Del 删除到废纸篓": "Del でゴミ箱へ移動",
            "Finder 中按 Del 将选中文件移到废纸篓": "Finder で Del を押すと選択項目をゴミ箱へ移動",
            "双击 Shift 复制文件名": "Shift 2 回で名前をコピー",
            "Finder 多选时连按两次 Shift 复制文件名，每行一个并按名称排序": "Finder で複数選択時に Shift を 2 回押すと名前をソートして行ごとにコピー",
            "语言与外观偏好": "言語と外観",
            "系统语言": "システム言語",
            "应用界面及菜单的呈现语言": "アプリのインターフェイスとメニューの表示言語",
            "简体中文": "簡体字中国語",
            "English (US)": "英語 (米国)",
            "日本語": "日本語",
            "毛玻璃效果": "すりガラス効果",
            "使窗口背景呈现半透明的玻璃质感": "ウィンドウの背景を半透明でガラスのような質感にします",
            "面板透明度": "パネル透明度",
            "透明": "透明",
            "不透明": "不透明",
            "全局快捷键": "グローバルショートカット",
            "截图": "スクリーンショット",
            "区域截图": "スクリーンショット",
            "窗口截图": "ウィンドウスクリーンショット",
            "点击截取窗口 · 拖拽选择区域": "クリックでウィンドウキャプチャ · ドラッグで領域選択",
            "点击确认 · Enter 确定  |  ESC 取消": "クリックで確認 · Enterで決定  |  ESC キャンセル",
            "选取目标窗口": "対象ウィンドウを選択",
            "长截图": "ロングスクリーンショット",
            "屏幕取色": "カラーピッカー",
            "贴图": "ピン留め",

            "保存路径与格式": "保存パスとフォーマット",
            "保存路径": "保存パス",
            "默认格式": "デフォルトのフォーマット",
            "截图外观美化": "スクリーンショットの美化",
            "添加圆角": "角丸を追加",
            "圆角半径": "角丸の半径",
            "添加阴影": "シャドウを追加",
            "笔模式优化": "ペンモード最適化",
            "设备最大压力": "デバイス最大筆圧",
            "达到完整压力所需的设备输入上限": "最大筆圧に達するためのデバイス入力上限",
            "压力死区": "筆圧デッドゾーン",
            "忽略数位板起始压力噪声": "タブレットの低筆圧ノイズを無視",

            "取色器": "カラーピッカー",
            "贴图板": "ピンボード",
            "启动取色": "カラーピッカーを起動",
            "默认复制格式": "デフォルトコピー形式",
            "颜色历史（最近 20 个）": "カラー履歴（最近 20 件）",
            "快捷键": "ショートカット",
            "暂无历史记录": "履歴なし",
            "贴图快捷键": "画像のピン留めショートカット",
            "复制": "コピー",
            "清空历史": "履歴を消去",
            "窗口控制": "ウィンドウ制御",
            "显示全部": "すべて表示",
            "隐藏全部": "すべて非表示",
            "关闭全部": "すべて閉じる",
            "关闭贴图": "ピン留めを閉じる",
            "复制图片": "画像をコピー",
            "存储到历史": "履歴に保存",

            "常用目录": "よく使うディレクトリ",
            "常用目录 (Common Directories)": "よく使うディレクトリ",
            "从右键菜单快速访问常用文件夹。": "右クリックメニューからよく使うフォルダにすばやくアクセス。",
            "恢复默认": "デフォルトに戻す",
            "添加目录": "ディレクトリを追加",
            "选择目录": "ディレクトリを選択",
            "桌面": "デスクトップ",
            "文稿": "書類",
            "下载": "ダウンロード",
            "图片": "ピクチャ",
            "名称": "名前",
            "路径": "パス",
            "暂无常用目录，请点击上方按钮添加": "よく使うディレクトリがありません。上のボタンで追加してください。",
            "新建常用文件 (New File Templates)": "新規ファイルテンプレート",
            "新建常用文件，这些文件将显示在右键菜单中。": "新しいファイルを作成。テンプレートは右クリックメニューに表示されます。",
            "添加": "追加",
            "导入": "インポート",
            "图标": "アイコン",
            "显示名称": "表示名",
            "后缀": "拡張子",
            "主菜单": "メインメニュー",
            "操作": "操作",
            "内置": "組み込み",
            "显示图标": "アイコンを表示",
            "开启提示音": "効果音を有効",
            "自动打开": "自動で開く",
            "Pro Tip:": "ヒント:",
            "在 Finder 中按住 Option (⌥) 键右击，可查看系统原生右键菜单。": "Finder で Option (⌥) を押しながら右クリックすると、ネイティブメニューが表示されます。",
            "添加自定义模板": "カスタムテンプレートを追加",
            "模板名称（如 Vue 组件）": "テンプレート名（例：Vue コンポーネント）",
            "扩展名（如 vue）": "拡張子（例：vue）",
            "取消": "キャンセル",
            "开发者工具": "開発者ツール",
            "已安装的工具会自动显示在\"用…打开\"子菜单中，无需手动配置。": "インストールされたツールは自動的に「このアプリケーションで開く」サブメニューに表示されます。",
            "已安装": "インストール済み",
            "未安装": "未インストール",
            "如需添加更多工具，请确保对应应用已通过 App Store 或官网安装。": "ツールを追加するには、App Store または公式サイト経由でインストールしてください。",
            "新建文件模板": "新規ファイルテンプレート",

            "专为 macOS 打造的原生效率整合包\n右键增强 · 截图标注 · 屏幕录制 · 贴图取色":
                "macOS 専用のネイティブ生産性スイート\n右クリック · スクリーンショット · 画面録画 · カラーピッカー",

            // 提示対話
            "剪贴板未包含图片": "クリップボードに画像が含まれていません",
            "请先使用 ⌘C 复制一张图片或使用截图功能，随后即可在此直接贴图。": "⌘C で画像をコピーするか、スクリーンショットを撮ってからピン留めしてください。",
            "好的": "OK",
            "需要屏幕录制权限": "画面録画の権限が必要です",
            "请在系统设置 → 隐私与安全性 → 屏幕录制中授权 SnapClick。": "システム設定 → プライバシーとセキュリティ → 画面録画 で SnapClick を承認してください。",
            "去设置": "設定を開く",
            "需要辅助功能权限": "アクセシビリティの権限が必要です",
            "请在系统设置 → 隐私与安全性 → 辅助功能中授权 SnapClick。": "システム設定 → プライバシーとセキュリティ → アクセシビリティ で SnapClick を承認してください。",

            // ウェルカムページ権限カード
            "Finder 增强": "Finder 拡張",
            "屏幕录制 (Screen Recording)": "画面録画",
            "辅助功能 (Accessibility)": "アクセシビリティ",
            "Finder 右键扩展 (Finder Extension)": "Finder 拡張機能",
            "用于区域/窗口截图及放大镜取色": "領域/ウィンドウのスクリーンショットとカラーピッカーに必要",
            "用于全局快捷键拦截与极速响应": "グローバルショートカットの取得と高速応答に必要",
            "直接在系统右键菜单中集成高级新建文件与复制工具": "システムの右クリックメニューに新規ファイル作成とコピーツールを統合",

            // カラーピッカー
            "单击取色并复制到剪贴板": "クリックして色を取得しクリップボードにコピー",

            // サイドバー - 新增
            "Finder 右键": "Finder 右クリック",
            "请从左侧选择设置项": "左のサイドバーから設定を選択",
            "输入法偏好": "入力ソース設定",
            "首选输入法": "優先入力ソース",
            "普通应用统一使用此输入法": "通常のアプリでこの入力ソースを使用",
            "没有可用的输入法": "利用可能な入力ソースがありません",
            "保留用户选择": "ユーザーの選択を保持",
            "手动切换后，将新输入法设为首选": "手動で切り替えた入力ソースを優先設定にする",
            "例外应用": "例外アプリ",
            "以下应用忽略首选输入法并使用系统规则": "以下のアプリでは優先設定を無視してシステム規則を使用",
            "暂无例外应用": "例外アプリはありません",
            "添加例外应用": "例外アプリを追加",
            "移除例外应用": "例外アプリを削除",
            "选择应用": "アプリを選択",

            // スクリーンショット設定 - 新增
            "截图外观": "スクリーンショットの外観",
            "窗口透明": "ウィンドウ透明度",
            "保留截图原始透明度": "スクリーンショットの元の透明度を保持",
            "储存设置": "保存設定",

            // ショートカット - 新增
            "快速编辑": "クイック編集",
            "打开标注编辑": "注釈エディタを開く",
            "点击录制": "クリックして録画",
            "复位快捷键": "ショートカットをリセット",

            // 情報ページ - 新增
            "官方网站": "公式サイト",
            "检查更新": "アップデートを確認",
            "高性能屏幕录制，支持音频路由与 GIF 导出。": "高性能な画面録画、オーディオルーティングと GIF エクスポートをサポート。",

            // 右クリックメニュー - 新增
            "菜单行为": "メニュー動作",

            // カラーピッカー & ピン留め - 新增
            "按下快捷键后，将鼠标悬停在目标颜色上并单击即可拾取，支持屏幕任意位置。": "ショートカットキーを押した後、対象の色にカーソルを合わせてクリックで取得。画面のどこでも可能。",
            "从剪贴板抓取图片并钉在屏幕上": "クリップボードから画像を取得して画面にピン留め",
            "使用贴图功能钉上图片后将在此显示最近记录": "ピン留め機能で画像を固定すると、ここに最近の記録が表示されます",

            // 画面録画 - 新增
            "屏幕录制": "画面録画",
            "音频": "オーディオ",
            "录制预览": "録画プレビュー",
            "录制范围": "録画範囲",
            "选区录制": "範囲選択",
            "全屏录制": "全画面",
            "应用窗口": "アプリウィンドウ",
            "视频参数": "映像設定",
            "分辨率": "解像度",
            "与选区匹配": "選択範囲に合わせる",
            "原画": "オリジナル画質",
            "帧率": "フレームレート",
            "视频格式": "フォーマット",
            "编解码": "コーデック",
            "音频与高级": "オーディオと詳細",
            "系统声音": "システムオーディオ",
            "录制系统内部声音（macOS 13+）": "システム内部音声を録音（macOS 13+）",
            "麦克风": "マイク",
            "定时录制": "カウントダウン",
            "关闭": "オフ",
            "鼠标高亮": "カーソル強調",
            "录制时高亮显示鼠标光标位置": "録画中にマウスカーソルを強調表示",
            "保存位置": "保存場所",
            "区域录制": "範囲録画",
            "选取矩形录制区域": "録画する矩形領域を選択",
            "全屏开始": "全画面録画",
            "立即录制全屏": "全画面録画をすぐに開始",
            "选区录制快捷键": "範囲録画ショートカット",
            "全屏录制快捷键": "全画面録画ショートカット",
            "单击选取录制区域": "クリックして録画範囲を選択",
            "高帧率（流畅）": "高フレームレート（スムーズ）",
            "无损": "ロスレス",
            "取消录制？": "録画をキャンセルしますか？",
            "当前录制的视频将被丢弃且无法恢复。如需保留，请先点击停止按钮。": "現在の録画は破棄され、復元できません。残す場合は、先に停止ボタンをクリックしてください。",
            "取消录制": "録画をキャンセル",
            "继续录制": "録画を続行",
            "取消并删除": "キャンセルして削除",
            "停止并保存": "停止して保存",
        ]
    ]

    public func localized(_ text: String) -> String {
        let currentLang = appLanguage
        if currentLang == "zh-CN" { return text }
        if let langDict = translations[currentLang], let localizedStr = langDict[text] {
            return localizedStr
        }
        return text
    }
}

// MARK: - Notification

public extension Notification.Name {
    static let smoothScrollSettingsDidChange = Notification.Name("SmoothScrollSettingsDidChange")
    static let appLanguageDidChange = Notification.Name("AppLanguageDidChange")
    static let showInMenuBarDidChange = Notification.Name("ShowInMenuBarDidChange")
    static let showInDockDidChange = Notification.Name("ShowInDockDidChange")
    static let dockWindowControlDidChange = Notification.Name("DockWindowControlDidChange")
    static let finderKeyActionsDidChange = Notification.Name("FinderKeyActionsDidChange")
    static let hotkeySettingsDidChange = Notification.Name("HotkeySettingsDidChange")
    static let externalFunctionKeysUseStandardDidChange = Notification.Name("ExternalFunctionKeysUseStandardDidChange")
    static let enableGlassEffectDidChange = Notification.Name("EnableGlassEffectDidChange")
    static let screenCornerDidChange = Notification.Name("ScreenCornerDidChange")
    static let launcherSettingsDidChange = Notification.Name("LauncherSettingsDidChange")
}

// MARK: - String Extension

public extension String {
    /// 通过 LanguageManager 翻译当前字符串
    var localized: String {
        return LanguageManager.shared.localized(self)
    }
}
