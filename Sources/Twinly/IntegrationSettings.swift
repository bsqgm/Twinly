import AppKit
import ServiceManagement

/// 设置窗口使用系统开关和弹出菜单，能通过键盘和旁白操作。说明文字使用动态系统颜色。
/// 设置立即生效，显示的系统状态每次回到应用都会重新核对。
@MainActor
final class IntegrationSettings: NSWindowController {
    private let integration: SystemIntegration
    private let content = SettingsSurface(frame: NSRect(x: 0, y: 0, width: 580, height: 670))
    private let scroll = NSScrollView()
    let sections = NSSegmentedControl(labels: ["系统与窗口", "新建文件"], trackingMode: .selectOne, target: nil, action: nil)
    let templates: TemplateSettings
    let viewer = NSSwitch(frame: .zero)
    let desktop = NSSwitch(frame: .zero)
    let login = NSSwitch(frame: .zero)
    let restoreWindows = NSSwitch(frame: .zero)
    let destination = NSPopUpButton(frame: .zero, pullsDown: false)
    let reuse = NSButton(checkboxWithTitle: "优先复用已打开的文件夹标签页", target: nil, action: nil)
    private let access = NSButton(title: "允许辅助功能…", target: nil, action: nil)
    private let input = NSButton(title: "允许输入监控…", target: nil, action: nil)
    private let loginSettings = NSButton(title: "查看登录项…", target: nil, action: nil)
    private let retry = NSButton(title: "重新检查", target: nil, action: nil)
    private let desktopNote = NSTextField(wrappingLabelWithString: "")
    private let loginNote = NSTextField(wrappingLabelWithString: "")
    private let footnote = NSTextField(wrappingLabelWithString: "")

    init(integration: SystemIntegration) {
        self.integration = integration
        templates = TemplateSettings(frame: content.bounds, defaults: integration.options.defaults)
        let panel = NSWindow(contentRect: content.bounds, styleMask: [.titled, .closable, .miniaturizable],
                             backing: .buffered, defer: false)
        super.init(window: panel)
        panel.isReleasedWhenClosed = false
        panel.title = "Twinly 设置"
        // 保留说明文字和点击区域的原始高度，小屏或更换显示器后可滚动到最后一项。
        scroll.frame = content.bounds
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        scroll.drawsBackground = false
        sections.target = self
        sections.action = #selector(changeSection)
        sections.selectedSegment = 0
        sections.setAccessibilityLabel("设置页面")
        sections.place(160, 11, 260, 32)
        changeSection()
        panel.contentView = scroll
        if let visible = NSScreen.main?.visibleFrame {
            let height = min(content.bounds.height, panel.contentRect(forFrameRect: visible).height)
            panel.setContentSize(NSSize(width: content.bounds.width, height: height))
        }
        panel.center()

        let inset: CGFloat = 40
        let right = content.bounds.width - inset
        let switchWidth = viewer.fittingSize.width
        let textWidth = right - inset - switchWidth - 16
        func label(_ text: String, _ x: CGFloat, _ y: CGFloat, width: CGFloat = 490, size: CGFloat = 13, bold: Bool = false) {
            let field = NSTextField(labelWithString: text)
            field.font = .systemFont(ofSize: size, weight: bold ? .semibold : .regular)
            content.addSubview(field)
            field.place(x, y, width, 24)
        }
        func note(_ field: NSTextField, _ x: CGFloat, _ y: CGFloat, _ width: CGFloat, _ height: CGFloat) {
            field.font = .systemFont(ofSize: 12)
            field.textColor = .secondaryLabelColor
            content.addSubview(field)
            field.place(x, y, width, height)
        }
        func toggle(_ control: NSSwitch, _ title: String, _ y: CGFloat) {
            label(title, inset, y, width: textWidth)
            control.setAccessibilityLabel(title)
            control.target = self
            control.action = #selector(toggleSetting(_:))
            content.addSubview(control)
            control.place(right - switchWidth, y + 7, switchWidth, 26)
        }
        toggle(viewer, "使用 Twinly 作为默认文件查看器", 70)
        note(NSTextField(wrappingLabelWithString: "让兼容应用的“在 Finder 中显示”直接定位到 Twinly。"), inset, 95, textWidth, 21)
        toggle(desktop, "双击桌面文件夹时使用 Twinly", 138)
        note(desktopNote, inset, 163, textWidth, 30)
        // 授权前后按钮文案不同，等宽排列可保持点击位置不变。
        let buttons = [access, input, retry]
        let gap: CGFloat = 13
        let buttonWidth = (right - inset - gap * CGFloat(buttons.count - 1)) / CGFloat(buttons.count)
        for (index, button) in buttons.enumerated() {
            content.addSubview(button)
            button.place(inset + CGFloat(index) * (buttonWidth + gap), 195, buttonWidth, 32)
        }
        toggle(login, "登录时自动启动", 260)
        note(loginNote, inset, 285, textWidth - 144, 36)
        content.addSubview(loginSettings)
        loginSettings.place(inset + textWidth - 132, 274, 132, 32)
        for button in [access, input, retry, loginSettings] {
            button.bezelStyle = .rounded
            button.target = self
            button.action = #selector(authorize(_:))
        }

        label("窗口", 24, 344, size: 14, bold: true)
        toggle(restoreWindows, "重新打开时恢复上次的窗口和标签页", 390)
        let restoreNote = "仅在本机保存目录和布局，关闭后清除记录，固定标签页保留。"
        restoreWindows.setAccessibilityHelp(restoreNote)
        note(NSTextField(wrappingLabelWithString: restoreNote), inset, 415, textWidth, 21)

        label("从其他应用打开", 24, 464, size: 14, bold: true)
        label("外部文件夹的打开位置", inset, 514, width: 220)
        destination.addItems(withTitles: ExternalOpen.Destination.allCases.map(\.title))
        destination.setAccessibilityLabel("外部文件夹的打开位置")
        destination.target = self
        destination.action = #selector(changeDestination)
        reuse.target = self
        reuse.action = #selector(changeReuse)
        content.install(destination, reuse)
        destination.place(right - 269, 508, 269, 34)
        reuse.place(inset, 552, 475, 25)
        note(footnote, 26, 611, 528, 49)
        integration.changed = { [weak self] in self?.refresh() }
        refresh()
    }

    required init?(coder: NSCoder) { fatalError("仅使用代码创建") }

    func present(templates: Bool = false) {
        if window?.attachedSheet == nil {
            sections.selectedSegment = templates ? 1 : 0
            changeSection()
        }
        integration.refresh()
        window?.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    @objc private func changeSection() {
        let page: Surface = sections.selectedSegment == 1 ? templates : content
        if scroll.documentView !== page {
            sections.removeFromSuperview()
            page.addSubview(sections)
            scroll.documentView = page
            page.scroll(.zero)
        }
        if page === templates { templates.refresh() }
    }

    func refresh() {
        let available = integration.installed
        let options = integration.options
        for control in [viewer, desktop, login] { control.isEnabled = available }
        viewer.state = available && integration.viewer.enabled ? .on : .off
        desktop.state = options.desktop ? .on : .off
        access.isEnabled = available && options.desktop && !integration.accessibility
        input.isEnabled = available && options.desktop && !integration.input
        access.title = integration.accessibility ? "辅助功能已允许" : "允许辅助功能…"
        input.title = integration.input ? "输入监控已允许" : "允许输入监控…"
        retry.isEnabled = available && options.desktop
        switch integration.desktopStatus {
        case .off: desktopNote.stringValue = "需要辅助功能和输入监控权限。仅处理 Finder 的鼠标左键，不读取键盘输入。"
        case .permission: desktopNote.stringValue = "等待授权。请分别允许下方两项权限，然后点“重新检查”。"
        case .waiting: desktopNote.stringValue = "等待 Finder 启动。它重新运行后将自动连接。"
        case .unavailable: desktopNote.stringValue = "无法连接 Finder，桌面仍按原方式打开。请检查权限或重新启动 Twinly。"
        case .active: desktopNote.stringValue = "已连接 Finder。关闭窗口后仍可双击桌面文件夹，退出 Twinly 后停止接管。"
        }
        let status = integration.login
        let pending = status == .requiresApproval
        login.state = status == .enabled || pending ? .on : .off
        loginSettings.isHidden = !pending
        loginNote.stringValue = pending ? "需在系统设置中允许 Twinly 登录时启动。" : "由 macOS 管理登录项，随时可以关闭。"
        restoreWindows.state = options.restoreWindows ? .on : .off
        destination.selectItem(at: ExternalOpen.Destination.allCases.firstIndex(of: options.destination) ?? 0)
        reuse.state = options.reuse ? .on : .off
        if !available {
            footnote.stringValue = "请从已安装的 Twinly.app 启用系统集成。窗口恢复、打开位置和标签页偏好仍可单独设置。"
        } else if !integration.message.isEmpty {
            footnote.stringValue = integration.message
        } else {
            footnote.stringValue = "复用时也会查找另一栏和其他窗口。固定页和筛选结果会保留。直接拖到地址栏时，以拖入的窗格为准。"
        }
    }

    @objc private func toggleSetting(_ sender: NSSwitch) {
        let enabled = sender.state == .on
        if sender === viewer { integration.setViewer(enabled) }
        else if sender === desktop { integration.setDesktop(enabled) }
        else if sender === login { integration.setLogin(enabled) }
        else if sender === restoreWindows { integration.options.restoreWindows = enabled }
    }

    @objc private func authorize(_ sender: NSButton) {
        if sender === loginSettings { SMAppService.openSystemSettingsLoginItems() }
        else if sender === retry { integration.refresh() }
        else { integration.requestAccess(accessibility: sender === access) }
    }

    @objc private func changeDestination() {
        let choices = ExternalOpen.Destination.allCases
        let index = destination.indexOfSelectedItem
        if choices.indices.contains(index) { integration.options.destination = choices[index] }
    }

    @objc private func changeReuse() { integration.options.reuse = reuse.state == .on }
}

/// 分组背景与现有文件窗口使用同一套配色。分隔线不参与控件命中测试。
private final class SettingsSurface: Surface {
    override func draw(_ dirtyRect: NSRect) {
        bounds.paint(.windowBackgroundColor)
        for rect in [NSRect(x: 24, y: 54, width: 532, height: 270),
                     NSRect(x: 24, y: 376, width: 532, height: 68),
                     NSRect(x: 24, y: 496, width: 532, height: 98)] {
            rect.paint(Palette.line, radius: 12)
            rect.insetBy(dx: 1, dy: 1).paint(.controlBackgroundColor, radius: 11)
        }
        for y: CGFloat in [122, 244] { NSRect(x: 40, y: y, width: 500, height: 1).paint(Palette.line) }
    }
}
