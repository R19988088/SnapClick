// AnnotationEditorWindow.swift
// SnapClick - 标注编辑器窗口
// 提供完整的图片标注编辑界面

import AppKit

// MARK: - 标注编辑器窗口控制器
class AnnotationEditorWindowController: NSWindowController {
    convenience init(screenshot: NSImage) {
        let window = AnnotationEditorWindow(screenshot: screenshot)
        self.init(window: window)
    }
}

// MARK: - 标注编辑器窗口
class AnnotationEditorWindow: NSWindow, AnnotationCanvasDelegate {

    // MARK: - 子视图
    fileprivate let canvas:       AnnotationCanvas
    private let editorToolbar: NSView
    private let scrollView:   NSScrollView

    // MARK: - 工具栏按钮
    private var toolButtons:  [AnnotationToolType: NSButton] = [:]
    private var undoButton:   NSButton!
    private var redoButton:   NSButton!
    private var clearButton:  NSButton!
    private var doneButton:   NSButton!
    private var copyButton:   NSButton!
    private var shareButton:  NSButton!

    // MARK: - 颜色和大小控件
    private var colorWell:    NSColorWell!

    // MARK: - 常量
    private let toolbarH:     CGFloat = AnnotationToolbarChrome.height
    private let canvasInset:  CGFloat = 20  // 画布内边距

    // MARK: - 初始化
    init(screenshot: NSImage) {
        // 计算窗口大小
        let screenFrame = NSScreen.main?.visibleFrame ?? CGRect(x: 0, y: 0, width: 1280, height: 800)
        let maxW = screenFrame.width  * 0.9
        let maxH = screenFrame.height * 0.9
        let imgW  = screenshot.size.width
        let imgH  = screenshot.size.height

        // 按比例缩放截图到窗口
        let scale = min(maxW / max(imgW, 1), (maxH - 120) / max(imgH, 1), 1.0)
        let winW  = max(imgW * scale + canvasInset * 2, 780)
        let winH  = max(imgH * scale + canvasInset * 2 + 100, 480)

        let windowRect = CGRect(
            x: screenFrame.midX - winW / 2,
            y: screenFrame.midY - winH / 2,
            width:  winW,
            height: winH
        )

        // 初始化 canvas
        let canvasFrame = CGRect(
            x:      canvasInset,
            y:      canvasInset,
            width:  imgW * scale,
            height: imgH * scale
        )
        canvas = AnnotationCanvas(frame: canvasFrame)
        canvas.baseImage = screenshot

        editorToolbar = AnnotationToolbarChrome.makeView()
        AnnotationToolbarChrome.apply(to: editorToolbar)

        // 初始化 scrollView（包裹 canvas）
        scrollView = NSScrollView(frame: CGRect(
            x:      0,
            y:      0,
            width:  winW,
            height: winH
        ))

        super.init(
            contentRect: windowRect,
            styleMask:   [.titled, .closable, .miniaturizable, .resizable],
            backing:     .buffered,
            defer:       false
        )

        title       = "SnapClick 标注编辑器"
        isReleasedWhenClosed = false
        minSize     = CGSize(width: 780, height: 480)
        canvas.delegate = self

        setupContentView(winSize: CGSize(width: winW, height: winH))
        setupScrollView(canvasFrame: canvasFrame)
        setupToolbar()
        setupLiveIndicator()
        updateButtonStates()
        
        // 默认选中矩形工具
        selectTool(.rectangle)
    }

    // MARK: - 内容视图
    private func setupContentView(winSize: CGSize) {
        let contentView = NSView(frame: CGRect(origin: .zero, size: winSize))
        contentView.wantsLayer = true
        // 采用稍微深沉的专业灰色背景以烘托截图
        contentView.layer?.backgroundColor = NSColor(calibratedRed: 0.11, green: 0.11, blue: 0.12, alpha: 1.0).cgColor
        self.contentView = contentView
    }

    // MARK: - 悬浮工具栏
    private func setupToolbar() {
        contentView?.addSubview(editorToolbar)
        editorToolbar.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            editorToolbar.centerXAnchor.constraint(equalTo: contentView!.centerXAnchor),
            editorToolbar.bottomAnchor.constraint(equalTo: contentView!.bottomAnchor, constant: -20),
            editorToolbar.heightAnchor.constraint(equalToConstant: toolbarH),
            editorToolbar.widthAnchor.constraint(equalToConstant: 800)
        ])

        let toolGroup = makeToolButtonGroup()
        let actionGroup = makeActionButtons()

        let spacer = NSView()
        spacer.setContentHuggingPriority(.defaultLow, for: .horizontal)

        let topRow = NSStackView(views: [toolGroup, spacer, actionGroup])
        topRow.orientation = .horizontal
        topRow.spacing = AnnotationToolbarChrome.groupSpacing
        topRow.alignment = .centerY

        let bottomRow = makeStyleControls()
        let stack = NSStackView(views: [topRow, bottomRow])
        stack.orientation = .vertical
        stack.spacing = AnnotationToolbarChrome.rowSpacing
        stack.alignment = .centerX

        AnnotationToolbarChrome.contentHost(for: editorToolbar).addSubview(stack)
        stack.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: editorToolbar.leadingAnchor, constant: AnnotationToolbarChrome.horizontalPadding),
            stack.trailingAnchor.constraint(equalTo: editorToolbar.trailingAnchor, constant: -AnnotationToolbarChrome.horizontalPadding),
            stack.centerYAnchor.constraint(equalTo: editorToolbar.centerYAnchor)
        ])
        editorToolbar.layoutSubtreeIfNeeded()
        AnnotationToolbarChrome.apply(to: editorToolbar)
    }

    // MARK: 工具按钮组
    private func makeToolButtonGroup() -> NSStackView {
        var buttons: [NSView] = []

        for tool in AnnotationToolType.allCases {
            let btn = makeToolButton(for: tool)
            toolButtons[tool] = btn
            buttons.append(btn)
        }

        // 插入小隔断，美化排版
        let separator1 = makeSeparator()
        buttons.insert(separator1, at: 4) // 在画笔之前

        let stack = NSStackView(views: buttons)
        stack.orientation = .horizontal
        stack.spacing     = AnnotationToolbarChrome.itemSpacing
        return stack
    }

    private func makeToolButton(for tool: AnnotationToolType) -> HoverButton {
        let btn = ToolAdjustButton(tool: tool, value: canvas.currentLineWidth)
        btn.layer?.cornerRadius = AnnotationToolbarChrome.buttonCornerRadius
        btn.onSizeChange = { [weak self] value in
            self?.setToolSize(value)
        }
        btn.contentTintColor  = toolbarIconColor
        btn.customToolTip    = "\(tool.displayName) (\(tool.shortcutKey))"
        btn.onHover          = { [weak self] isHovered, button in
            self?.handleButtonHover(isHovered: isHovered, button: button)
        }
        btn.target           = self
        btn.action           = #selector(toolButtonClicked(_:))
        btn.tag              = AnnotationToolType.allCases.firstIndex(of: tool) ?? 0
        return btn
    }

    // MARK: 样式控件
    private func makeStyleControls() -> NSStackView {
        // 颜色选择器
        colorWell = NSColorWell(frame: CGRect(x: 0, y: 0, width: AnnotationToolbarChrome.colorSide, height: AnnotationToolbarChrome.colorSide))
        colorWell.color = .systemRed
        colorWell.target = self
        colorWell.action = #selector(colorWellChanged(_:))
        colorWell.toolTip = "更多颜色"
        colorWell.widthAnchor.constraint(equalToConstant: AnnotationToolbarChrome.colorSide).isActive = true
        colorWell.heightAnchor.constraint(equalToConstant: AnnotationToolbarChrome.colorSide).isActive = true

        // 快捷正圆色标组件
        var colorButtons: [NSView] = []
        for color in AnnotationColorPreset.presets {
            let swatch = ColorSwatch(color: color, parent: self)
            colorButtons.append(swatch)
        }

        let views: [NSView] = [colorWell] + colorButtons

        let stack = NSStackView(views: views)
        stack.orientation = .horizontal
        stack.spacing     = AnnotationToolbarChrome.itemSpacing
        stack.alignment = .centerY
        return stack
    }

    // MARK: 操作按钮
    private func makeActionButtons() -> NSStackView {
        undoButton  = makeIconButton(symbol: "arrow.uturn.backward", tip: "撤销 ⌘Z",    action: #selector(undoAction))
        redoButton  = makeIconButton(symbol: "arrow.uturn.forward",  tip: "重做 ⌘⇧Z", action: #selector(redoAction))
        clearButton = makeIconButton(symbol: "trash",                  tip: "清除全部",   action: #selector(clearAction))
        copyButton  = makeIconButton(symbol: "doc.on.doc",             tip: "复制 ⌘C",    action: #selector(copyAction))
        shareButton = makeIconButton(symbol: "square.and.arrow.up",   tip: "分享",       action: #selector(shareAction))
        
        // 极富质感的高饱和度 Done 蓝色完成大按钮
        doneButton = NSButton(frame: CGRect(x: 0, y: 0, width: 68, height: 30))
        doneButton.bezelStyle = .regularSquare
        doneButton.isBordered = false
        doneButton.wantsLayer = true
        doneButton.layer?.cornerRadius = 15
        doneButton.layer?.backgroundColor = NSColor.systemBlue.cgColor
        doneButton.title = "Done"
        doneButton.contentTintColor = .white
        doneButton.font = NSFont.systemFont(ofSize: 11.5, weight: .bold)
        doneButton.target = self
        doneButton.action = #selector(doneAction)
        doneButton.toolTip = "保存并复制 (Enter)"
        doneButton.widthAnchor.constraint(equalToConstant: 68).isActive = true
        doneButton.heightAnchor.constraint(equalToConstant: 30).isActive = true

        let cancelBtn = makeIconButton(symbol: "xmark", tip: "取消", action: #selector(cancelAction))

        let stack = NSStackView(views: [
            undoButton, redoButton, makeSeparator(),
            clearButton, makeSeparator(),
            copyButton, shareButton, cancelBtn,
            doneButton
        ])
        stack.orientation = .horizontal
        stack.spacing     = AnnotationToolbarChrome.itemSpacing
        stack.alignment = .centerY
        return stack
    }

    private func makeIconButton(symbol: String, tip: String, action: Selector) -> HoverButton {
        let btn = HoverButton(frame: CGRect(x: 0, y: 0, width: AnnotationToolbarChrome.buttonSide, height: AnnotationToolbarChrome.buttonSide))
        btn.bezelStyle = .regularSquare
        btn.isBordered = false
        btn.wantsLayer = true
        btn.layer?.cornerRadius = AnnotationToolbarChrome.buttonCornerRadius

        let config = NSImage.SymbolConfiguration(pointSize: 13, weight: .semibold)
        if let img = NSImage(systemSymbolName: symbol, accessibilityDescription: tip)?
            .withSymbolConfiguration(config) {
            btn.image = img
        }
        btn.contentTintColor = toolbarIconColor
        btn.customToolTip = tip
        btn.onHover       = { [weak self] isHovered, button in
            self?.handleButtonHover(isHovered: isHovered, button: button)
        }
        btn.target   = self
        btn.action   = action
        btn.widthAnchor.constraint(equalToConstant: AnnotationToolbarChrome.buttonSide).isActive = true
        btn.heightAnchor.constraint(equalToConstant: AnnotationToolbarChrome.buttonSide).isActive = true
        return btn
    }

    private func makeSeparator() -> NSView {
        let sep = NSView(frame: CGRect(x: 0, y: 0, width: 1, height: 22))
        sep.wantsLayer = true
        sep.layer?.backgroundColor = AnnotationToolbarChrome.separatorColor(in: editorToolbar).cgColor
        sep.widthAnchor.constraint(equalToConstant: 1).isActive = true
        sep.heightAnchor.constraint(equalToConstant: 22).isActive = true
        return sep
    }

    private func makeLabel(_ text: String) -> NSTextField {
        let label = NSTextField(labelWithString: text)
        label.textColor = NSColor.white.withAlphaComponent(0.7)
        label.font      = NSFont.systemFont(ofSize: 10.5, weight: .medium)
        return label
    }

    private var toolbarIconColor: NSColor {
        AnnotationToolbarChrome.iconColor(in: editorToolbar)
    }

    // MARK: - 自定义 ToolTip
    private var customToolTipView: NSView?
    private var customToolTipLabel: NSTextField?
    
    private func handleButtonHover(isHovered: Bool, button: HoverButton) {
        guard let contentView = self.contentView else { return }
        if !isHovered {
            customToolTipView?.isHidden = true
            return
        }
        if button.customToolTip.isEmpty { return }
        
        if customToolTipView == nil {
            let effect = NSView()
            effect.wantsLayer = true
            effect.layer?.backgroundColor = NSColor.black.cgColor
            effect.layer?.cornerRadius = 6
            effect.layer?.borderColor = NSColor(white: 1.0, alpha: 0.15).cgColor
            effect.layer?.borderWidth = 0.5
            
            let label = NSTextField(labelWithString: "")
            label.textColor = .white
            label.font = NSFont.systemFont(ofSize: 11)
            effect.addSubview(label)
            label.translatesAutoresizingMaskIntoConstraints = false
            NSLayoutConstraint.activate([
                label.leadingAnchor.constraint(equalTo: effect.leadingAnchor, constant: 8),
                label.trailingAnchor.constraint(equalTo: effect.trailingAnchor, constant: -8),
                label.topAnchor.constraint(equalTo: effect.topAnchor, constant: 4),
                label.bottomAnchor.constraint(equalTo: effect.bottomAnchor, constant: -4)
            ])
            
            contentView.addSubview(effect)
            self.customToolTipView = effect
            self.customToolTipLabel = label
        }
        
        customToolTipLabel?.stringValue = button.customToolTip
        customToolTipView?.isHidden = false
        
        let btnFrame = button.convert(button.bounds, to: contentView)
        customToolTipLabel?.sizeToFit()
        let width = (customToolTipLabel?.bounds.width ?? 0) + 16
        let height: CGFloat = 22
        
        // 显示在按钮上方
        customToolTipView?.frame = CGRect(
            x: btnFrame.midX - width / 2,
            y: btnFrame.maxY + 8,
            width: width,
            height: height
        )
    }

    // MARK: - 右上角 Live Annotation 红色呼吸灯面板
    private func setupLiveIndicator() {
        let indicator = NSVisualEffectView()
        indicator.material = .hudWindow
        indicator.blendingMode = .withinWindow
        indicator.state = .active
        indicator.wantsLayer = true
        indicator.layer?.cornerRadius = 8
        indicator.layer?.borderColor = NSColor(white: 1.0, alpha: 0.15).cgColor
        indicator.layer?.borderWidth = 0.5
        
        let redDot = NSView()
        redDot.wantsLayer = true
        redDot.layer?.backgroundColor = NSColor.systemRed.cgColor
        redDot.layer?.cornerRadius = 4.5
        
        // 呼吸脉冲动画
        let pulse = CABasicAnimation(keyPath: "opacity")
        pulse.fromValue = 1.0
        pulse.toValue = 0.25
        pulse.duration = 0.85
        pulse.repeatCount = .infinity
        pulse.autoreverses = true
        pulse.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
        redDot.layer?.add(pulse, forKey: "pulse")
        
        let label = NSTextField(labelWithString: "Live Annotation Mode")
        label.textColor = .white
        label.font = NSFont.systemFont(ofSize: 10.5, weight: .bold)
        
        let stack = NSStackView(views: [redDot, label])
        stack.orientation = .horizontal
        stack.spacing = 6
        stack.alignment = .centerY
        
        indicator.addSubview(stack)
        stack.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: indicator.leadingAnchor, constant: 10),
            stack.trailingAnchor.constraint(equalTo: indicator.trailingAnchor, constant: -10),
            stack.topAnchor.constraint(equalTo: indicator.topAnchor, constant: 6),
            stack.bottomAnchor.constraint(equalTo: indicator.bottomAnchor, constant: -6),
            
            redDot.widthAnchor.constraint(equalToConstant: 9),
            redDot.heightAnchor.constraint(equalToConstant: 9)
        ])
        
        contentView?.addSubview(indicator)
        indicator.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            indicator.trailingAnchor.constraint(equalTo: contentView!.trailingAnchor, constant: -20),
            indicator.topAnchor.constraint(equalTo: contentView!.topAnchor, constant: 20)
        ])
    }

    // MARK: - 滚动视图（包裹 canvas）
    private func setupScrollView(canvasFrame: CGRect) {
        scrollView.hasVerticalScroller   = true
        scrollView.hasHorizontalScroller = true
        scrollView.autohidesScrollers    = true
        scrollView.backgroundColor       = .clear
        scrollView.drawsBackground       = false

        let clipView = scrollView.contentView
        clipView.documentView = canvas

        // 设置 canvas 在 scrollView 中的大小，保留优雅的 30pt 外间隙
        let totalW = canvasFrame.width + canvasInset * 2
        let totalH = canvasFrame.height + canvasInset * 2
        let docView = NSView(frame: CGRect(x: 0, y: 0, width: totalW, height: totalH))
        docView.wantsLayer = true
        docView.layer?.backgroundColor = NSColor.clear.cgColor
        
        canvas.frame = CGRect(
            x:      canvasInset,
            y:      canvasInset,
            width:  canvasFrame.width,
            height: canvasFrame.height
        )
        docView.addSubview(canvas)
        scrollView.documentView = docView

        contentView?.addSubview(scrollView)
        scrollView.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            scrollView.leadingAnchor.constraint(equalTo: contentView!.leadingAnchor),
            scrollView.trailingAnchor.constraint(equalTo: contentView!.trailingAnchor),
            scrollView.topAnchor.constraint(equalTo: contentView!.topAnchor),
            scrollView.bottomAnchor.constraint(equalTo: contentView!.bottomAnchor)
        ])
    }

    // MARK: - 工具切换
    @objc private func toolButtonClicked(_ sender: NSButton) {
        let tool = AnnotationToolType.allCases[sender.tag]
        selectTool(tool)
    }

    private func selectTool(_ tool: AnnotationToolType) {
        canvas.selectTool(tool)

        // 更新按钮高亮状态 (vibrant hover 效果)
        let iconColor = toolbarIconColor
        let selectedFill = AnnotationToolbarChrome.selectedFill(in: editorToolbar)
        for (t, btn) in toolButtons {
            let isSelected = (t == tool)
            btn.layer?.backgroundColor = (t == tool)
                ? selectedFill.cgColor
                : .none
            btn.state = isSelected ? .on : .off
            btn.contentTintColor = iconColor
            (btn as? ToolAdjustButton)?.update(value: canvas.size(for: t), expanded: isSelected)
        }
    }

    // MARK: - 颜色变更
    @objc private func colorWellChanged(_ sender: NSColorWell) {
        setColor(sender.color)
    }

    func setColor(_ color: NSColor) {
        canvas.currentColor = color
        colorWell?.color    = color
        updateColorSwatches(in: editorToolbar, selectedColor: color)
    }

    private func setToolSize(_ val: CGFloat) {
        canvas.setSize(val, for: canvas.currentTool)
        selectTool(canvas.currentTool)
    }

    private func exportImage(applyingOutputEffects: Bool = true) -> NSImage {
        let image = canvas.exportAsImage()
        return applyingOutputEffects ? ScreenCaptureEngine.shared.applyScreenshotEffects(to: image) : image
    }

    private func updateColorSwatches(in view: NSView, selectedColor: NSColor) {
        if let swatch = view as? ColorSwatch {
            swatch.updateHighlightState(selectedColor: selectedColor)
        }
        view.subviews.forEach { updateColorSwatches(in: $0, selectedColor: selectedColor) }
    }

    // MARK: - 工具操作
    @objc private func undoAction()  { canvas.undo(); updateButtonStates() }
    @objc private func redoAction()  { canvas.redo(); updateButtonStates() }
    @objc private func clearAction() { canvas.clear(); updateButtonStates() }

    @objc private func doneAction() {
        // 点击 Done：一键保存到桌面并复制到剪贴板，随后优雅地关闭窗口
        let exported = exportImage()
        ScreenCaptureEngine.shared.copyToClipboard(exported)
        
        let path = (AppSettings.shared.screenshotSavePath as NSString).expandingTildeInPath
        let fmt = DateFormatter()
        fmt.dateFormat = "yyyy-MM-dd_HH.mm.ss"
        let fileURL = URL(fileURLWithPath: path).appendingPathComponent("SnapClick_截图_\(fmt.string(from: Date())).png")
        
        do {
            try ScreenCaptureEngine.shared.saveScreenshot(exported, to: fileURL.path)
        } catch {
            print("自动保存失败: \(error)")
        }
        self.close()
    }

    @objc private func cancelAction() {
        self.close()
    }

    @objc private func copyAction() {
        let exported = exportImage()
        ScreenCaptureEngine.shared.copyToClipboard(exported)

        // 短暂高亮 Done 按钮为绿色以示成功
        let originalColor = doneButton.layer?.backgroundColor
        doneButton.layer?.backgroundColor = NSColor.systemGreen.cgColor
        doneButton.title = "Copied!"
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) { [weak self] in
            self?.doneButton.layer?.backgroundColor = originalColor
            self?.doneButton.title = "Done"
        }
    }

    @objc private func shareAction() {
        let exported = exportImage()
        let picker   = NSSharingServicePicker(items: [exported])
        picker.show(relativeTo: shareButton.bounds, of: shareButton, preferredEdge: .minY)
    }

    // MARK: - 更新撤销/重做按钮状态
    private func updateButtonStates() {
        undoButton.alphaValue = canvas.canUndo ? 1.0 : 0.35
        redoButton.alphaValue = canvas.canRedo ? 1.0 : 0.35
    }

    // MARK: AnnotationCanvasDelegate
    func canvasDidChange(_ canvas: AnnotationCanvas) {
        updateButtonStates()
    }

    // MARK: - 键盘快捷键
    override var canBecomeKey:  Bool { true }
    override var canBecomeMain: Bool { true }
    override var acceptsFirstResponder: Bool { true }

    override func keyDown(with event: NSEvent) {
        if event.keyCode == 53 {
            canvas.resetViewRotation()
            return
        }
        // ⌘Z 撤销
        if event.modifierFlags.contains(.command) && event.charactersIgnoringModifiers == "z" {
            if event.modifierFlags.contains(.shift) {
                redoAction()
            } else {
                undoAction()
            }
            return
        }
        // ⌘C 复制
        if event.modifierFlags.contains(.command) && event.charactersIgnoringModifiers == "c" {
            copyAction(); return
        }
        // 回车键 Done
        if event.keyCode == 36 { // Enter
            doneAction(); return
        }

        // 工具快捷键（不含修饰键时）
        guard event.modifierFlags.intersection([.command, .option, .control]).isEmpty else {
            super.keyDown(with: event)
            return
        }

        if let char = event.charactersIgnoringModifiers?.uppercased(),
           let tool = AnnotationToolType.allCases.first(where: { $0.shortcutKey == char }) {
            selectTool(tool)
        } else {
            super.keyDown(with: event)
        }
    }
}

// MARK: - 颜色快选色块

private class ColorSwatch: NSView {
    private let color: NSColor
    private weak var parent: AnnotationEditorWindow?
    private var isHovered = false
    private let fillLayer = CAShapeLayer()

    init(color: NSColor, parent: AnnotationEditorWindow) {
        self.color = color
        self.parent = parent
        let side = AnnotationToolbarChrome.colorSide
        super.init(frame: CGRect(x: 0, y: 0, width: side, height: side))
        wantsLayer = true
        layer?.cornerRadius    = side / 2 // 圆形背景
        layer?.masksToBounds   = true
        
        widthAnchor.constraint(equalToConstant: side).isActive  = true
        heightAnchor.constraint(equalToConstant: side).isActive = true
        
        // 内部彩色填充层
        fillLayer.path = CGPath(ellipseIn: bounds.insetBy(dx: 3, dy: 3), transform: nil)
        fillLayer.fillColor = color.cgColor
        fillLayer.strokeColor = AnnotationToolbarChrome.swatchStroke(for: color).cgColor
        fillLayer.lineWidth = 0.5
        self.layer?.addSublayer(fillLayer)
        
        updateHighlightState(selectedColor: parent.canvas.currentColor)
        
        // 创建 Tracking Area 以便在 Hover 时实现放大
        let trackingArea = NSTrackingArea(
            rect: bounds,
            options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect],
            owner: self,
            userInfo: nil
        )
        addTrackingArea(trackingArea)
    }

    required init?(coder: NSCoder) { fatalError() }

    func updateHighlightState(selectedColor: NSColor) {
        let isSelected = (color == selectedColor)
        // 选中时带有半透明白色背景（跟左侧工具按钮一致），未选中时透明
        self.layer?.backgroundColor = isSelected ? NSColor.white.withAlphaComponent(0.2).cgColor : NSColor.clear.cgColor
    }

    override func mouseEntered(with event: NSEvent) {
        isHovered = true
        // 放大微动效
        NSAnimationContext.runAnimationGroup { context in
            context.duration = 0.15
            self.animator().frame = self.frame.insetBy(dx: -1.5, dy: -1.5)
        }
    }

    override func mouseExited(with event: NSEvent) {
        isHovered = false
        NSAnimationContext.runAnimationGroup { context in
            context.duration = 0.15
            let side = AnnotationToolbarChrome.colorSide
            self.animator().frame = CGRect(x: self.frame.midX - side / 2, y: self.frame.midY - side / 2, width: side, height: side)
        }
    }

    override func mouseDown(with event: NSEvent) {
        parent?.setColor(color)
    }
}
