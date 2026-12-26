import AppKit

/// 与其他工具按钮共用悬停和禁用状态，箭头提示这里可展开多个新建选项。
private final class CreationButton: ToolButton {
    override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)
        let tint = NSImage.SymbolConfiguration(paletteColors: [isEnabled ? .labelColor : .disabledControlTextColor])
        drawIcon(symbol("plus", size: 15)?.withSymbolConfiguration(tint),
                 in: NSRect(x: bounds.midX - 12, y: bounds.midY - 7, width: 14, height: 14))
        drawIcon(symbol("chevron.down", size: 9)?.withSymbolConfiguration(tint),
                 in: NSRect(x: bounds.midX + 4, y: bounds.midY - 4, width: 8, height: 8))
    }
}

final class TopBar: Surface, NSSearchFieldDelegate {
    weak var host: TwinlyWindow?
    let search = NSSearchField()
    private let sidebar = ToolButton("sidebar.left", L("显示或隐藏侧栏"))
    private let back = ToolButton("chevron.left", L("后退"), size: 15)
    private let forward = ToolButton("chevron.right", L("前进"), size: 15)
    private let up = ToolButton("arrow.up", L("上一级"))
    private let history = ToolButton("clock.arrow.circlepath", L("最近访问的文件夹"))
    private let create = CreationButton(nil, L("新建文件夹、文件或从模板新建"))
    private let copy = ToolButton("doc.on.doc", L("复制所选项目"))
    private let trash = ToolButton("trash", L("移到废纸篓"))
    private let tagButton = ToolButton("tag", L("设置或移除颜色标签"))
    private let preview = ToolButton("eye", L("快速查看"))
    let terminal = ToolButton("terminal", L("在终端中打开当前文件夹"))
    let chooseApp = ToolButton("chevron.down", L("选择打开文件夹的应用"), size: 10)
    private let more = ToolButton("ellipsis", L("更多操作"))
    private let dual = ToolButton("rectangle.split.2x1", L("单栏或双栏"))
    private let info = ToolButton("sidebar.right", L("显示或隐藏简介"))
    private var lines: [CGFloat] = []
    var reserveTitle = false

    override var mouseDownCanMoveWindow: Bool { true }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        install(sidebar, back, forward, up, history, create, copy, trash, tagButton, preview, terminal, chooseApp, more, dual, info, search)
        search.placeholderString = L("搜索当前目录")
        search.delegate = self
        search.sendsSearchStringImmediately = true
        search.focusRingType = .none
        sidebar.invoke = { [weak self] in self?.host?.toggleSidebar() }
        back.invoke = { [weak self] in self?.host?.active.back() }
        forward.invoke = { [weak self] in self?.host?.active.forward() }
        up.invoke = { [weak self] in self?.host?.active.up() }
        history.menuForClick = { [weak self] in self?.host?.historyMenu() ?? NSMenu() }
        create.menuForClick = { [weak self] in self?.host?.creationMenu() ?? NSMenu() }
        copy.invoke = { [weak self] in self?.host?.copySelection(cut: false) }
        trash.invoke = { [weak self] in
            guard let host = self?.host else { return }
            if host.active.inTrash { host.restoreSelected() } else { host.trashSelected() }
        }
        tagButton.menuForClick = { [weak self] in
            guard let host = self?.host else { return NSMenu() }
            return host.labelMenu(host.active.board.selectedURLs)
        }
        preview.invoke = { [weak self] in self?.host?.quickLook() }
        terminal.invoke = { [weak self] in self?.host?.openCurrentFolderInTerminal() }
        chooseApp.menuForClick = { [weak self] in
            guard let host = self?.host, let folder = host.active.tab.currentFolder else { return NSMenu() }
            return host.applicationMenu(for: folder)
        }
        more.menuForClick = { [weak self] in self?.host?.optionsMenu() ?? NSMenu() }
        dual.invoke = { [weak self] in self?.host?.toggleDual() }
        info.invoke = { [weak self] in self?.host?.toggleInfo() }
    }
    required init?(coder: NSCoder) { fatalError("仅使用代码创建") }

    func updateShortcutHints() {
        guard let host else { return }
        host.left.address.refresh()
        host.right.address.refresh()
        let links: [(ToolButton, ShortcutAction)] = [
            (sidebar, .sidebar), (back, .back), (forward, .forward), (up, .up),
            (copy, .copy), (preview, .preview),
            (dual, .dual), (info, .info)
        ]
        for (button, action) in links {
            let keys = host.shortcuts.keys(for: action).map { L($0) }.joined()
            let gesture = host.shortcuts.gestures[action].map { L($0.title) } ?? ""
            button.toolTip = [L(action.entry.title), keys, gesture].filter { !$0.isEmpty }.joined(separator: " · ")
            button.setAccessibilityLabel(button.toolTip)
        }
        updateTerminal()
        updateSelection()
    }

    @objc func updateTerminal() {
        guard let host else { return }
        let folder = host.active.tab.currentFolder
        let hint = folder.map(host.folderApps.defaultTerminal.hint) ?? L("请先打开一个文件夹")
        let keys = TwinlyLanguage.keyNames(host.shortcuts.keys(for: .terminal))
        terminal.isEnabled = folder != nil
        chooseApp.isEnabled = folder != nil
        terminal.toolTip = keys.isEmpty || folder == nil ? hint : hint + " · " + keys
        terminal.setAccessibilityLabel(terminal.toolTip)
        if terminal.isHidden == host.folderApps.showInToolbar { needsLayout = true }
    }

    func refresh() {
        guard let host else { return }
        let pane = host.active
        back.isEnabled = pane.tab.backTarget != nil
        search.placeholderString = pane.tab.scope.map { L("搜索{0}", host.favorites.scopeTitle($0)) }
            ?? (pane.tab.filter.deep ? L("搜索此目录和子目录") : L("搜索当前目录"))
        forward.isEnabled = !pane.tab.forward.isEmpty
        up.isEnabled = pane.tab.parentTarget != nil
        dual.selected = host.dual
        info.selected = host.infoVisible
        if search.stringValue != pane.tab.query { search.stringValue = pane.tab.query }
        updateTerminal()
        updateSelection()
    }

    func updateSelection() {
        guard let host else { return }
        let pane = host.active
        let selected = host.renameTarget == nil && !pane.board.selected.isEmpty
        copy.isEnabled = selected
        trash.isEnabled = selected && !host.running
        trash.image = symbol(pane.inTrash ? "arrow.uturn.backward" : "trash")
        let keys = host.shortcuts.keys(for: .trash).map { L($0) }.joined()
        trash.toolTip = pane.inTrash ? L("还原所选项目") : L("移到废纸篓") + (keys.isEmpty ? "" : " · " + keys)
        trash.setAccessibilityLabel(trash.toolTip)
        tagButton.isEnabled = selected && !host.running && !pane.inTrash
        create.isEnabled = !host.running && pane.canWriteHere
        preview.isEnabled = selected
    }

    override func layout() {
        super.layout()
        let w = bounds.width
        let left: CGFloat = reserveTitle ? 92 : 12
        let center = bounds.midY
        let available = w - left
        let step: CGFloat = available < 730 ? 30 : 36
        let groups = [[sidebar], [back, forward, up, history], [create, copy, trash, tagButton, preview, terminal, chooseApp, more]]
        let hideTerminal = host?.folderApps.showInToolbar == false
        var x = left
        lines = []
        for (i, group) in groups.enumerated() {
            if i > 0 { lines.append(x + 5); x += 12 }
            for button in group {
                button.isHidden = (available < 640 && button === copy) || (available < 585 && button === trash)
                    || (hideTerminal && (button === terminal || button === chooseApp))
                if button.isHidden { continue }
                // 主按钮和下拉箭头分别接受点按和旁白操作，紧邻排列以便辨认两者的关系。
                let width = button === chooseApp ? 19 : step - 3
                button.place(x, center - 15, width, 30)
                x += width + (button === terminal ? 0 : 3)
            }
        }
        info.place(w - 44, center - 15, 31, 30)
        dual.place(w - 80, center - 15, 31, 30)
        let searchWidth = max(86, min(256, min(w * 0.21, w - 98 - x)))
        search.place(w - 90 - searchWidth, center - 14, searchWidth, 28)
    }

    override func draw(_ dirtyRect: NSRect) {
        bounds.paint(.windowBackgroundColor)
        for x in lines { NSRect(x: x, y: bounds.midY - 10, width: 1, height: 20).paint(Palette.line) }
        NSRect(x: 0, y: bounds.height - 1, width: bounds.width, height: 1).paint(Palette.line)
    }

    func controlTextDidChange(_ obj: Notification) { host?.active.filter(search.stringValue) }
    func control(_ control: NSControl, textView: NSTextView, doCommandBy commandSelector: Selector) -> Bool {
        guard let host, !textView.hasMarkedText() else { return false }
        if commandSelector == #selector(NSResponder.cancelOperation(_:)) {
            search.stringValue = ""
            host.active.filter("")
            host.activate(host.active)
            return true
        }
        if commandSelector == #selector(NSResponder.insertNewline(_:)) || commandSelector == #selector(NSResponder.moveDown(_:)) {
            host.activate(host.active)
            if !host.active.board.items.isEmpty { host.active.board.select(0, reveal: true) }
            return true
        }
        return false
    }
}

final class WindowContent: Surface {
    weak var host: TwinlyWindow?
    let divider = Divider()
    let sidebar = Sidebar()
    let bar = TopBar()
    let info = ItemInfo()
    let notice = Notice()
    var ratio: CGFloat = 0.51
    private var start: CGFloat = 0
    private var available: CGFloat = 0

    @objc private func applyShortcuts() {
        guard let host else { return }
        // 另一窗口也能更改手势。不要沿用已失效的提示或在两种缩放都解绑后拦截操作。
        host.navigationGestures.cancel()
        let zoom = host.shortcuts.gestures.values.contains { $0.isZoom }
        host.left.magnification.isEnabled = zoom
        host.right.magnification.isEnabled = zoom
        bar.updateShortcutHints()
    }

    func configure(_ host: TwinlyWindow) {
        self.host = host
        sidebar.host = host
        bar.host = host
        NotificationCenter.default.addObserver(self, selector: #selector(applyShortcuts),
                                               name: ShortcutSettings.changed, object: host.shortcuts)
        NotificationCenter.default.addObserver(bar, selector: #selector(TopBar.updateTerminal),
                                               name: FolderApplications.changed, object: host.folderApps)
        applyShortcuts()
        info.host = host
        install(sidebar, bar, host.left, host.right, divider, info, notice)
        divider.onMove = { [weak self] x in
            guard let self, self.available > 0 else { return }
            self.ratio = max(0.20, min(0.80, (x - self.start) / self.available))
            self.needsLayout = true
        }
        divider.reset = { [weak self] in self?.ratio = 0.5; self?.needsLayout = true }
    }

    override func layout() {
        super.layout()
        guard let host else { return }
        let w = bounds.width, h = bounds.height
        let gap = Palette.header
        start = host.sidebarVisible ? min(225, max(193, floor(w * 0.155))) : 0
        let infoWidth = host.infoVisible ? max(200, min(300, floor(w * 0.21))) : 0
        available = w - start - infoWidth
        sidebar.isHidden = !host.sidebarVisible
        if host.sidebarVisible {
            sidebar.place(0, 0, start - 1, h)
        }
        bar.reserveTitle = !host.sidebarVisible
        bar.place(start, 0, w - start, gap)
        bar.needsLayout = true
        info.isHidden = !host.infoVisible
        if host.infoVisible { info.place(w - infoWidth + 1, gap, infoWidth - 1, h - gap) }
        divider.isHidden = !host.dual
        host.left.isHidden = !host.dual && host.active !== host.left
        host.right.isHidden = !host.dual && host.active !== host.right
        if host.dual {
            let minimum = min(303, floor(available / 2))
            let split = floor(min(available - minimum, max(minimum, ratio * available)))
            host.left.place(start, gap, split, h - gap)
            divider.place(start + split - 3, gap, 7, h - gap)
            host.right.place(start + split + 1, gap, available - split - 1, h - gap)
        } else {
            host.active.place(start, gap, available, h - gap)
        }
        let toast = min(440, max(200, CGFloat(notice.message.count * 14 + 42)))
        notice.place(start + (available - toast) / 2, h - 81, toast, 34)
    }

    override func draw(_ dirtyRect: NSRect) { bounds.paint(Palette.line) }

    final class Notice: Surface {
        var message = "" { didSet { needsDisplay = true } }
        override func hitTest(_ point: NSPoint) -> NSView? { nil }
        override func draw(_ dirtyRect: NSRect) {
            guard !message.isEmpty else { return }
            bounds.paint(NSColor(white: 0.10, alpha: 0.94), radius: 10)
            message.paint(bounds.insetBy(dx: 12, dy: 0), font: .systemFont(ofSize: 12.5), color: .white, align: .center)
        }
    }
}
