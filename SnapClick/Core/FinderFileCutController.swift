// FinderFileCutController.swift
// SnapClick — 访达文件剪切（⌘X 标记，⌘V 移动）
// 参考 MoveX 的实现思路：拦截访达中的 ⌘X，先向访达发送 ⌘C 让选中项目进入剪贴板，
// 再记录剪贴板快照；随后在访达按 ⌘V 时改发 ⌥⌘V，调用访达自带的「将项目移到此处」。

import Cocoa
import Carbon
import ApplicationServices

// MARK: - 访达辅助功能判断

enum FinderKeyboardAccessibility {

    /// 访达当前焦点是否在文本输入控件（重命名、搜索框、前往文件夹等），
    /// 这类场景必须让 ⌘X / ⌘V 保持系统默认的文字编辑行为。
    static func isEditingText(finderPID: pid_t) -> Bool {
        let appElement = AXUIElementCreateApplication(finderPID)
        var focusedValue: CFTypeRef?
        let status = AXUIElementCopyAttributeValue(
            appElement,
            kAXFocusedUIElementAttribute as CFString,
            &focusedValue
        )

        guard status == .success,
              let focused = focusedValue,
              CFGetTypeID(focused) == AXUIElementGetTypeID() else {
            return false
        }

        let focusedElement = unsafeBitCast(focused, to: AXUIElement.self)
        let textRoles: Set<String> = ["AXTextField", "AXTextArea", "AXComboBox", "AXSearchField"]

        if let role = stringAttribute(focusedElement, attribute: kAXRoleAttribute as CFString),
           textRoles.contains(role) {
            return true
        }

        if let subrole = stringAttribute(focusedElement, attribute: kAXSubroleAttribute as CFString),
           textRoles.contains(subrole) {
            return true
        }

        return false
    }

    private static func stringAttribute(_ element: AXUIElement, attribute: CFString) -> String? {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, attribute, &value) == .success else { return nil }
        return value as? String
    }
}

// MARK: - 文件剪切状态机

final class FinderFileCutController {

    static let shared = FinderFileCutController()

    /// 合成事件标记，避免自己发出的事件被自己再次拦截。
    private static let syntheticEventTag: Int64 = 0x534E_5043 // "SNPC"

    private enum KeyCode {
        static let c = CGKeyCode(kVK_ANSI_C)
        static let v = CGKeyCode(kVK_ANSI_V)
        static let escape = CGKeyCode(kVK_Escape)
    }

    private(set) var isCutPending = false
    private var cutChangeCount = -1
    private var pasteboardWatchdog: Timer?

    private init() {}

    /// 取消本次待移动状态。
    func reset() {
        pasteboardWatchdog?.invalidate()
        pasteboardWatchdog = nil
        isCutPending = false
        cutChangeCount = -1
    }

    /// 处理访达内的按键；返回 true 表示事件已被消费，不再传给访达。
    func handleKeyDown(_ event: CGEvent, finderPID: pid_t) -> Bool {
        // 忽略自己合成的按键
        if event.getIntegerValueField(.eventSourceUserData) == Self.syntheticEventTag {
            return false
        }

        let settings = AppSettings.shared
        guard settings.fileCutEnabled else {
            if isCutPending { reset() }
            return false
        }

        let keyCode = CGKeyCode(event.getIntegerValueField(.keyboardEventKeycode))
        let relevantModifiers: CGEventFlags = [.maskCommand, .maskAlternate, .maskControl, .maskShift]
        let modifiers = event.flags.intersection(relevantModifiers)

        // Esc 清除待移动状态；文字编辑时不打断访达自身的取消行为。
        if keyCode == KeyCode.escape, modifiers.isEmpty, isCutPending {
            if !FinderKeyboardAccessibility.isEditingText(finderPID: finderPID) { reset() }
            return false
        }

        // 复制其他内容意味着放弃这次剪切。
        if keyCode == KeyCode.c, modifiers == .maskCommand, isCutPending {
            reset()
            return false
        }

        let isCutKey: Bool
        if let (cutModifiers, cutKeyCode) = HotkeyParser.parse(settings.fileCutHotkey),
           keyCode == cutKeyCode,
           modifiers == cutModifiers {
            isCutKey = true
        } else {
            isCutKey = false
        }

        let isPasteKey = (keyCode == KeyCode.v && modifiers == .maskCommand && isCutPending)
        guard isCutKey || isPasteKey else { return false }
        guard !FinderKeyboardAccessibility.isEditingText(finderPID: finderPID) else { return false }

        // ⌘X（或用户自定义的剪切组合键）：标记待移动。
        if isCutKey {
            let baseline = NSPasteboard.general.changeCount
            DispatchQueue.main.async { [weak self] in
                self?.copySelectionAndArmCut(baseline: baseline)
            }
            return true
        }

        // ⌘V：把访达自带的粘贴升级为「将项目移到此处」。
        let currentCount = NSPasteboard.general.changeCount
        let urls = readPasteboardFileURLs()
        guard currentCount == cutChangeCount, !urls.isEmpty else {
            reset()
            return false
        }

        reset()
        DispatchQueue.main.async { [weak self] in
            self?.postKeyShortcut(keyCode: KeyCode.v, flags: [.maskCommand, .maskAlternate])
        }
        return true
    }

    // MARK: - 内部实现

    /// 先替用户按一次 ⌘C，让访达把选中项目写入剪贴板，再监听剪贴板确认确实是文件。
    private func copySelectionAndArmCut(baseline: Int) {
        postKeyShortcut(keyCode: KeyCode.c, flags: .maskCommand)
        pollPasteboardForCut(baseline: baseline, attemptsRemaining: 15)
    }

    private func pollPasteboardForCut(baseline: Int, attemptsRemaining: Int) {
        let pasteboard = NSPasteboard.general
        if pasteboard.changeCount != baseline {
            let urls = readPasteboardFileURLs()
            guard !urls.isEmpty else {
                reset()
                return
            }

            pasteboardWatchdog?.invalidate()
            isCutPending = true
            cutChangeCount = pasteboard.changeCount

            // 轻提示音，确认「已标记待移动」；与访达自身拖动无冲突。
            NSSound(named: NSSound.Name("Tink"))?.play()

            pasteboardWatchdog = Timer.scheduledTimer(withTimeInterval: 0.4, repeats: true) { [weak self] _ in
                guard let self, self.isCutPending else { return }
                if NSPasteboard.general.changeCount != self.cutChangeCount {
                    self.reset()
                }
            }
            return
        }

        guard attemptsRemaining > 1 else { return }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.02) { [weak self] in
            self?.pollPasteboardForCut(baseline: baseline, attemptsRemaining: attemptsRemaining - 1)
        }
    }

    private func readPasteboardFileURLs() -> [URL] {
        let options: [NSPasteboard.ReadingOptionKey: Any] = [.urlReadingFileURLsOnly: true]
        return (NSPasteboard.general.readObjects(forClasses: [NSURL.self], options: options) as? [URL]) ?? []
    }

    private func postKeyShortcut(keyCode: CGKeyCode, flags: CGEventFlags) {
        let source = CGEventSource(stateID: .privateState)
        guard let down = CGEvent(keyboardEventSource: source, virtualKey: keyCode, keyDown: true),
              let up = CGEvent(keyboardEventSource: source, virtualKey: keyCode, keyDown: false) else {
            return
        }

        down.flags = flags
        up.flags = flags
        down.setIntegerValueField(.eventSourceUserData, value: Self.syntheticEventTag)
        up.setIntegerValueField(.eventSourceUserData, value: Self.syntheticEventTag)
        down.post(tap: .cgSessionEventTap)
        up.post(tap: .cgSessionEventTap)
    }
}

// MARK: - 快捷键文本解析

/// 把 "ctrl+shift+a" 这类可读字符串解析为 CGEventFlags + 键码。
/// 纯函数，不依赖主线程隔离，可被全局事件监听回调直接使用。
enum HotkeyParser {

    static func parse(_ str: String) -> (modifiers: CGEventFlags, keyCode: CGKeyCode)? {
        let sanitized = str.lowercased().replacingOccurrences(of: "+", with: " ")
        let parts = sanitized
            .split(separator: " ")
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
        guard !parts.isEmpty else { return nil }

        var flags = CGEventFlags()
        var charKey: String?

        for part in parts {
            switch part {
            case "ctrl", "control", "⌃":
                flags.insert(.maskControl)
            case "shift", "⇧":
                flags.insert(.maskShift)
            case "alt", "option", "opt", "⌥":
                flags.insert(.maskAlternate)
            case "cmd", "command", "⌘":
                flags.insert(.maskCommand)
            default:
                charKey = part
            }
        }

        guard let key = charKey, let keyCode = keyCodeMap[key] else { return nil }
        return (flags, keyCode)
    }

    private static let keyCodeMap: [String: CGKeyCode] = [
        "a": 0, "s": 1, "d": 2, "f": 3, "h": 4, "g": 5, "z": 6, "x": 7, "c": 8, "v": 9,
        "b": 11, "q": 12, "w": 13, "e": 14, "r": 15, "y": 16, "t": 17,
        "1": 18, "2": 19, "3": 20, "4": 21, "6": 22, "5": 23, "9": 25, "7": 26, "8": 28, "0": 29,
        "o": 31, "u": 32, "i": 34, "p": 35, "l": 37, "j": 38, "k": 40, "n": 45, "m": 46,
        "space": 49, "esc": 53, "escape": 53,
        "enter": 36, "tab": 48,
        "↑": 126, "↓": 125, "←": 123, "→": 124,
        "-": 27, "=": 24, "[": 33, "]": 30, "\\": 42, ";": 41, "'": 39, ",": 43, ".": 47, "/": 44, "`": 50
    ]
}
