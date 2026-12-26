import AppKit

/// 从 Twinly 向外传递目录的偏好独立于“从其他应用打开”，也不改变系统默认应用。
final class FolderApplicationSettings: Surface {
    private let apps: FolderApplications
    private let shortcuts: ShortcutSettings
    private let rows = Surface()
    private let minimumHeight: CGFloat
    private let rowHeight: CGFloat = 49
    let terminal = NSPopUpButton(frame: .zero, pullsDown: false)
    let toolbar = NSSwitch(frame: .zero)
    let key = NSButton(title: "", target: nil, action: nil)
    let add = NSButton(title: L("添加应用…"), target: nil, action: nil)

    init(frame: NSRect, apps: FolderApplications, shortcuts: ShortcutSettings) {
        self.apps = apps
        self.shortcuts = shortcuts
        minimumHeight = frame.height
        super.init(frame: frame)
        let right = bounds.width - 40
        func label(_ text: String, _ x: CGFloat, _ y: CGFloat, _ width: CGFloat, heading: Bool = false) {
            let field = NSTextField(labelWithString: text)
            field.font = .systemFont(ofSize: heading ? 14 : 13, weight: heading ? .semibold : .regular)
            field.toolTip = text
            addSubview(field)
            field.place(x, y, width, 24)
        }
        func note(_ text: String, _ x: CGFloat, _ y: CGFloat) {
            let field = NSTextField(wrappingLabelWithString: text)
            field.font = .systemFont(ofSize: 12)
            field.textColor = .secondaryLabelColor
            addSubview(field)
            field.place(x, y, bounds.width - 2 * x, 39)
        }
        install(terminal, toolbar, key, add, rows)
        label(L("在终端中打开当前文件夹"), 24, 63, bounds.width - 48, heading: true)
        label(L("默认终端"), 40, 113, 284)
        terminal.place(right - 265, 108, 269, 34)
        terminal.setAccessibilityLabel(L("默认终端"))
        terminal.target = self
        terminal.action = #selector(selectTerminal)
        note(L("只用于 Twinly。临时选择其他应用不会改变默认终端。"), 40, 147)

        label(L("在工具栏显示终端按钮"), 40, 201, right - 102)
        toolbar.place(right - toolbar.fittingSize.width, 201, toolbar.fittingSize.width, 25)
        toolbar.setAccessibilityLabel(L("在工具栏显示终端按钮"))
        toolbar.target = self
        toolbar.action = #selector(toggleToolbar)
        label(L("打开当前目录的快捷键"), 40, 254, right - 221)
        key.place(right - 163, 250, 167, 32)
        key.bezelStyle = .rounded
        key.target = self
        key.action = #selector(editShortcut)

        label(L("常用应用"), 24, 329, 320, heading: true)
        add.place(right - 193, 324, 213, 34)
        add.bezelStyle = .rounded
        add.target = self
        add.action = #selector(chooseApplication)
        note(L("常用应用会出现在终端按钮旁的下拉菜单中。"), 26, 365)
        NotificationCenter.default.addObserver(self, selector: #selector(refresh),
                                               name: FolderApplications.changed, object: apps)
        NotificationCenter.default.addObserver(self, selector: #selector(updateShortcut),
                                               name: ShortcutSettings.changed, object: shortcuts)
        refresh()
    }

    required init?(coder: NSCoder) { fatalError("仅使用代码创建") }

    override func draw(_ dirtyRect: NSRect) {
        bounds.paint(.windowBackgroundColor)
        for card in [NSRect(x: 24, y: 98, width: bounds.width - 48, height: 200), rows.frame] {
            card.paint(Palette.line, radius: 12)
            card.insetBy(dx: 1, dy: 1).paint(.controlBackgroundColor, radius: 11)
        }
        for y: CGFloat in [188, 239] {
            NSRect(x: 40, y: y, width: bounds.width - 80, height: 1).paint(Palette.line)
        }
    }

    @objc func refresh() {
        terminal.removeAllItems()
        terminal.autoenablesItems = false
        for app in apps.terminals {
            terminal.addItem(withTitle: app.menuName)
            terminal.lastItem?.representedObject = app.id
            terminal.lastItem?.image = app.icon
            terminal.lastItem?.isEnabled = app.isAvailable
        }
        terminal.selectItem(at: 0)
        toolbar.state = apps.showInToolbar ? .on : .off
        updateShortcut()
        // 使用设置窗口本身的滚动区域，应用较多时也可访问列表底部的移除按钮。
        rows.subviews.forEach { $0.removeFromSuperview() }
        rows.place(24, 408, bounds.width - 48, rowHeight * CGFloat(max(1, apps.favorites.count)))
        setFrameSize(NSSize(width: bounds.width, height: max(minimumHeight, rows.frame.maxY + 24)))
        if apps.favorites.isEmpty {
            let empty = NSTextField(labelWithString: L("请选择支持打开文件夹的应用。"))
            empty.textColor = .secondaryLabelColor
            rows.addSubview(empty)
            empty.place(16, 14, rows.bounds.width - 32, 23)
        }
        for (index, app) in apps.favorites.enumerated() {
            let y = CGFloat(index) * rowHeight
            let image = NSImageView()
            image.image = app.icon ?? symbol("macwindow", size: 16)
            let name = NSTextField(labelWithString: app.menuName)
            name.lineBreakMode = .byTruncatingMiddle
            name.toolTip = app.url?.path ?? app.name
            let remove = NSButton(title: L("移除"), target: self, action: #selector(removeApplication(_:)))
            remove.bezelStyle = .rounded
            remove.identifier = NSUserInterfaceItemIdentifier(app.id)
            remove.setAccessibilityLabel(L("移除「{0}」", app.name))
            rows.install(image, name, remove)
            image.place(16, y + 14, 21, 21)
            name.place(48, y + 15, rows.bounds.width - 200, 22)
            remove.place(rows.bounds.width - 139, y + 9, 126, 32)
        }
        needsDisplay = true
    }

    @objc private func updateShortcut() {
        let keys = shortcuts.keys(for: .terminal)
        key.title = keys.isEmpty ? L("未设置") : TwinlyLanguage.keyNames(keys)
        key.setAccessibilityLabel(L("修改「{0}」的快捷键", L("在终端中打开当前文件夹")) + " · " + key.title)
    }

    @objc private func editShortcut() {
        guard let window, window.attachedSheet == nil else { return }
        let sheet = ShortcutGuide(settings: shortcuts, editing: .terminal)
        window.beginSheet(sheet) { [weak sheet] _ in sheet?.stopEditing() }
    }

    @objc private func selectTerminal() {
        guard let id = terminal.selectedItem?.representedObject as? String,
              let app = apps.terminals.first(where: { $0.id == id }) else { return }
        apps.defaultTerminal = app
    }

    @objc private func toggleToolbar() { apps.showInToolbar = toolbar.state == .on }

    @objc private func chooseApplication() {
        guard let window else { return }
        apps.chooseApplication(for: window, addToFavorites: true) { _ in }
    }

    @objc private func removeApplication(_ sender: NSButton) {
        guard let app = apps.favorites.first(where: { $0.id == sender.identifier?.rawValue }) else { return }
        apps.removeFavorite(app)
    }
}
