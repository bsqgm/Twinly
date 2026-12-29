import AppKit
import ServiceManagement

/// 设置窗口使用系统开关和弹出菜单，能通过键盘和旁白操作。说明文字使用动态系统颜色。
/// 除界面语言在重启后生效外，设置立即生效。每次回到应用都会重新核对系统状态。
@MainActor
final class IntegrationSettings: NSWindowController {
    enum Page: Int, CaseIterable {
        case system, templates, external, software

        var title: String {
            switch self {
            case .system: return L("系统与窗口")
            case .templates: return L("新建文件")
            case .external: return L("外部应用")
            case .software: return L("软件更新")
            }
        }
    }

    private let integration: SystemIntegration
    private let content = SettingsSurface(frame: NSRect(x: 0, y: 0, width: 658, height: 756))
    private let scroll = NSScrollView()
    let sections = NSSegmentedControl(labels: Page.allCases.map(\.title), trackingMode: .selectOne, target: nil, action: nil)
    let templates: TemplateSettings
    let external: FolderApplicationSettings
    let software: SoftwareUpdateSettings
    let viewer = NSSwitch(frame: .zero)
    let desktop = NSSwitch(frame: .zero)
    let login = NSSwitch(frame: .zero)
    let restoreWindows = NSSwitch(frame: .zero)
    let destination = NSPopUpButton(frame: .zero, pullsDown: false)
    let language = NSPopUpButton(frame: .zero, pullsDown: false)
    let reuse = NSButton(checkboxWithTitle: L("优先复用已打开的文件夹标签页"), target: nil, action: nil)
    private let access = NSButton(title: L("允许辅助功能…"), target: nil, action: nil)
    private let loginSettings = NSButton(title: L("查看登录项…"), target: nil, action: nil)
    private let retry = NSButton(title: L("重新检查"), target: nil, action: nil)
    private let desktopNote = NSTextField(wrappingLabelWithString: "")
    private var showAccessHelp = false
    private let loginNote = NSTextField(wrappingLabelWithString: "")
    private let footnote = NSTextField(wrappingLabelWithString: "")

    init(integration: SystemIntegration, updates: SoftwareUpdates? = nil,
         folderApps: FolderApplications? = nil, shortcuts: ShortcutSettings? = nil) {
        // 测试和单独创建的设置面板不启动网络检查，也不访问系统更新偏好。
        software = SoftwareUpdateSettings(frame: content.bounds, updates: updates ?? SoftwareUpdates(defaults: integration.options.defaults) { false })
        self.integration = integration
        templates = TemplateSettings(frame: content.bounds, defaults: integration.options.defaults)
        external = FolderApplicationSettings(frame: content.bounds,
            apps: folderApps ?? FolderApplications(defaults: integration.options.defaults),
            shortcuts: shortcuts ?? ShortcutSettings(integration.options.defaults))
        let panel = NSWindow(contentRect: content.bounds, styleMask: [.titled, .closable, .miniaturizable],
                             backing: .buffered, defer: false)
        super.init(window: panel)
        panel.isReleasedWhenClosed = false
        panel.title = L("Twinly 设置")
        // 保留说明文字和点击区域的原始高度，小屏或更换显示器后可滚动到最后一项。
        scroll.frame = content.bounds
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        scroll.drawsBackground = false
        sections.target = self
        sections.action = #selector(changeSection)
        sections.selectedSegment = Page.system.rawValue
        sections.setAccessibilityLabel(L("设置页面"))
        sections.place(20, 11, 618, 32)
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
            field.toolTip = text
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
        toggle(viewer, L("使用 Twinly 作为默认文件查看器"), 70)
        note(NSTextField(wrappingLabelWithString: L("让兼容应用的“在 Finder 中显示”直接定位到 Twinly。")), inset, 95, textWidth, 21)
        toggle(desktop, L("双击桌面文件夹时使用 Twinly"), 138)
        note(desktopNote, inset, 162, textWidth, 34)
        // 授权前后按钮文案不同，等宽排列可保持点击位置不变。
        let buttons = [access, retry]
        let gap: CGFloat = 14
        let buttonWidth = (right - inset - gap * CGFloat(buttons.count - 1)) / CGFloat(buttons.count)
        for (index, button) in buttons.enumerated() {
            content.addSubview(button)
            button.place(inset + CGFloat(index) * (buttonWidth + gap), 199, buttonWidth, 32)
        }
        toggle(login, L("登录时自动启动"), 260)
        note(loginNote, inset, 285, textWidth - 144, 36)
        content.addSubview(loginSettings)
        loginSettings.place(right - 176, 274, 176, 32)
        for button in buttons + [loginSettings] {
            button.bezelStyle = .rounded
            button.target = self
            button.action = #selector(authorize(_:))
        }

        label(L("窗口"), 24, 344, size: 14, bold: true)
        toggle(restoreWindows, L("重新打开时恢复上次的窗口和标签页"), 390)
        let restoreNote = L("目录、标签页别名和布局保存在本机。关闭后仅保留固定标签页。")
        restoreWindows.setAccessibilityHelp(restoreNote)
        // 长译文允许折成两行，说明位于开关下方，可使用整行宽度。
        note(NSTextField(wrappingLabelWithString: restoreNote), inset, 411, right - inset, 31)

        label(L("从其他应用打开"), 24, 464, size: 14, bold: true)
        label(L("外部文件夹的打开位置"), inset, 514, width: 290)
        destination.addItems(withTitles: ExternalOpen.Destination.allCases.map(\.title))
        destination.setAccessibilityLabel(L("外部文件夹的打开位置"))
        destination.target = self
        destination.action = #selector(changeDestination)
        reuse.target = self
        reuse.action = #selector(changeReuse)
        content.install(destination, reuse)
        destination.place(right - 269, 508, 269, 34)
        reuse.place(inset, 552, right - inset, 25)
        note(footnote, 26, 606, content.bounds.width - 52, 52)

        // 选择器始终可用，既不依赖系统集成权限，也不主动退出正在处理文件的应用。
        label(L("界面语言"), inset, 671, width: 285)
        language.addItem(withTitle: L("跟随系统"))
        language.addItems(withTitles: TwinlyLanguage.allCases.map(\.name))
        language.setAccessibilityLabel(L("界面语言"))
        language.target = self
        language.action = #selector(changeLanguage)
        content.addSubview(language)
        language.place(right - 269, 665, 269, 34)
        note(NSTextField(wrappingLabelWithString: L("退出并重新打开 Twinly 后生效。")), inset, 704, right - inset, 32)
        integration.changed = { [weak self] in self?.refresh() }
        refresh()
    }

    required init?(coder: NSCoder) { fatalError("仅使用代码创建") }

    func present(_ page: Page = .system) {
        if window?.attachedSheet == nil {
            sections.selectedSegment = page.rawValue
            changeSection()
        }
        integration.refresh()
        window?.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    @objc private func changeSection() {
        let page: Surface
        switch Page(rawValue: sections.selectedSegment) ?? .system {
        case .templates: page = templates
        case .external: page = external
        case .software: page = software
        case .system: page = content
        }
        if scroll.documentView !== page {
            sections.removeFromSuperview()
            page.addSubview(sections)
            scroll.documentView = page
            page.scroll(.zero)
        }
        if page === templates { templates.refresh() }
        if page === external { external.refresh() }
        if page === software { software.refresh() }
    }

    func refresh() {
        let available = integration.installed
        let options = integration.options
        for control in [viewer, desktop, login] { control.isEnabled = available }
        viewer.state = available && integration.viewer.enabled ? .on : .off
        desktop.state = options.desktop ? .on : .off
        access.isEnabled = available && options.desktop && !integration.accessibility
        access.title = integration.accessibility ? L("辅助功能已允许") : L("允许辅助功能…")
        retry.isEnabled = available && options.desktop
        if integration.desktopStatus != .permission { showAccessHelp = false }
        switch integration.desktopStatus {
        case .off: desktopNote.stringValue = L("需要辅助功能权限。仅处理 Finder 的鼠标左键，不读取键盘输入。")
        case .permission:
            desktopNote.stringValue = showAccessHelp
                ? L("若已允许，请退出 Twinly，从“辅助功能”列表移除 Twinly，再添加“应用程序”里的 Twinly.app 并启用。")
                : L("等待辅助功能授权。桌面文件夹仍由 Finder 打开。若系统已允许，请点“重新检查”。")
        case .waiting: desktopNote.stringValue = L("等待 Finder 启动。它重新运行后将自动连接。")
        case .unavailable: desktopNote.stringValue = L("无法连接 Finder，桌面仍按原方式打开。请检查权限或重新启动 Twinly。")
        case .active: desktopNote.stringValue = L("已连接 Finder。关闭窗口后仍可双击桌面文件夹，退出 Twinly 后停止接管。")
        }
        desktop.setAccessibilityHelp(desktopNote.stringValue)
        let status = integration.login
        let pending = status == .requiresApproval
        login.state = status == .enabled || pending ? .on : .off
        loginSettings.isHidden = !pending
        loginNote.stringValue = pending ? L("需在系统设置中允许 Twinly 登录时启动。") : L("由 macOS 管理登录项，随时可以关闭。")
        restoreWindows.state = options.restoreWindows ? .on : .off
        destination.selectItem(at: ExternalOpen.Destination.allCases.firstIndex(of: options.destination) ?? 0)
        reuse.state = options.reuse ? .on : .off
        let saved = options.defaults.string(forKey: TwinlyLanguage.preference)
        let fixedIndex = TwinlyLanguage.allCases.firstIndex { $0.rawValue == saved }
        language.selectItem(at: fixedIndex.map { $0 + 1 } ?? 0)
        if !available {
            footnote.stringValue = L("请从已安装的 Twinly.app 启用系统集成。窗口恢复、打开位置和标签页偏好仍可单独设置。")
        } else if !integration.message.isEmpty {
            footnote.stringValue = integration.message
        } else {
            footnote.stringValue = L("复用时也会查找另一栏和其他窗口。固定页和筛选结果会保留。直接拖到地址栏时，以拖入的窗格为准。")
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
        else if sender === retry {
            showAccessHelp = true
            integration.refresh()
        } else if sender === access { integration.requestAccessibility() }
    }

    @objc private func changeDestination() {
        let choices = ExternalOpen.Destination.allCases
        let index = destination.indexOfSelectedItem
        if choices.indices.contains(index) { integration.options.destination = choices[index] }
    }

    @objc private func changeReuse() { integration.options.reuse = reuse.state == .on }

    @objc private func changeLanguage() {
        let index = language.indexOfSelectedItem
        let defaults = integration.options.defaults
        if index == 0 {
            defaults.removeObject(forKey: TwinlyLanguage.preference)
        } else if TwinlyLanguage.allCases.indices.contains(index - 1) {
            defaults.set(TwinlyLanguage.allCases[index - 1].rawValue, forKey: TwinlyLanguage.preference)
        }
    }
}

/// 分组背景与现有文件窗口使用同一套配色。分隔线不参与控件命中测试。
private final class SettingsSurface: Surface {
    override func draw(_ dirtyRect: NSRect) {
        bounds.paint(.windowBackgroundColor)
        let width = bounds.width - 48
        for rect in [NSRect(x: 24, y: 54, width: width, height: 270),
                     NSRect(x: 24, y: 376, width: width, height: 68),
                     NSRect(x: 24, y: 496, width: width, height: 98),
                     NSRect(x: 24, y: 656, width: width, height: 82)] {
            rect.paint(Palette.line, radius: 12)
            rect.insetBy(dx: 1, dy: 1).paint(.controlBackgroundColor, radius: 11)
        }
        for y: CGFloat in [122, 244] { NSRect(x: 40, y: y, width: bounds.width - 80, height: 1).paint(Palette.line) }
    }
}
