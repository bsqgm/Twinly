import AppKit

final class TopBar: Surface, NSSearchFieldDelegate {
    weak var host: TwinlyWindow?
    let search = NSSearchField()
    private let sidebar = ToolButton("sidebar.left", "显示或隐藏侧栏")
    private let back = ToolButton("chevron.left", "后退", size: 15)
    private let forward = ToolButton("chevron.right", "前进", size: 15)
    private let up = ToolButton("arrow.up", "上一级")
    private let history = ToolButton("clock.arrow.circlepath", "最近访问的文件夹")
    private let create = ToolButton("folder.badge.plus", "新建文件夹")
    private let copy = ToolButton("doc.on.doc", "复制所选项目")
    private let trash = ToolButton("trash", "移到废纸篓")
    private let preview = ToolButton("eye", "快速查看 · 空格")
    private let more = ToolButton("ellipsis", "更多操作")
    private let dual = ToolButton("rectangle.split.2x1", "单栏或双栏")
    private let info = ToolButton("sidebar.right", "显示或隐藏简介")
    private var lines: [CGFloat] = []
    var reserveTitle = false

    override var mouseDownCanMoveWindow: Bool { true }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        install(sidebar, back, forward, up, history, create, copy, trash, preview, more, dual, info, search)
        search.placeholderString = "搜索当前目录"
        search.delegate = self
        search.sendsSearchStringImmediately = true
        search.focusRingType = .none
        sidebar.invoke = { [weak self] in self?.host?.toggleSidebar() }
        back.invoke = { [weak self] in self?.host?.active.back() }
        forward.invoke = { [weak self] in self?.host?.active.forward() }
        up.invoke = { [weak self] in self?.host?.active.up() }
        history.menuForClick = { [weak self] in self?.host?.historyMenu() ?? NSMenu() }
        create.invoke = { [weak self] in self?.host?.newFolder() }
        copy.invoke = { [weak self] in self?.host?.copySelection(cut: false) }
        trash.invoke = { [weak self] in self?.host?.trashSelected() }
        preview.invoke = { [weak self] in self?.host?.quickLook() }
        more.menuForClick = { [weak self] in self?.host?.optionsMenu() ?? NSMenu() }
        dual.invoke = { [weak self] in self?.host?.toggleDual() }
        info.invoke = { [weak self] in self?.host?.toggleInfo() }
    }
    required init?(coder: NSCoder) { fatalError("仅使用代码创建") }

    func refresh() {
        guard let host else { return }
        let pane = host.active
        back.isEnabled = !pane.tab.back.isEmpty
        forward.isEnabled = !pane.tab.forward.isEmpty
        up.isEnabled = pane.tab.location.path != "/"
        dual.selected = host.dual
        info.selected = host.infoVisible
        if search.stringValue != pane.tab.query { search.stringValue = pane.tab.query }
        updateSelection()
    }

    func updateSelection() {
        guard let host else { return }
        let pane = host.active
        let selected = !pane.board.selected.isEmpty
        copy.isEnabled = selected
        trash.isEnabled = selected && !host.running
        create.isEnabled = !host.running
        preview.isEnabled = selected
    }

    override func layout() {
        super.layout()
        let w = bounds.width
        let left: CGFloat = reserveTitle ? 78 : 12
        let available = w - left
        let step: CGFloat = available < 730 ? 30 : 36
        let groups = [[sidebar], [back, forward, up, history], [create, copy, trash, preview, more]]
        var x = left
        lines = []
        for (i, group) in groups.enumerated() {
            if i > 0 { lines.append(x + 5); x += 12 }
            for button in group {
                button.isHidden = (available < 640 && button === copy) || (available < 585 && button === trash)
                if button.isHidden { continue }
                button.place(x, 13, step - 3, 30)
                x += step
            }
        }
        info.place(w - 44, 13, 31, 30)
        dual.place(w - 80, 13, 31, 30)
        let searchWidth = max(86, min(256, min(w * 0.21, w - 102 - x)))
        search.place(w - 93 - searchWidth, 14, searchWidth, 28)
    }

    override func draw(_ dirtyRect: NSRect) {
        bounds.paint(.windowBackgroundColor)
        for x in lines { NSRect(x: x, y: 18, width: 1, height: 20).paint(Palette.line) }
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

/// 简介面板只显示已读取的元数据，选中文件夹不会触发递归统计。
final class ItemInfo: Surface {
    weak var host: TwinlyWindow?
    private let close = ToolButton("xmark", "关闭简介", size: 12)
    private let path = ToolButton("doc.on.doc", "复制完整路径", size: 15)

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        install(close, path)
        close.invoke = { [weak self] in self?.host?.toggleInfo() }
        path.invoke = { [weak self] in
            guard let host = self?.host else { return }
            let urls = host.active.board.selectedURLs
            Clipboard.text(urls.isEmpty ? [host.active.tab.location.path] : urls.map(\.path))
            host.announce("已复制路径")
        }
    }
    required init?(coder: NSCoder) { fatalError("仅使用代码创建") }

    override func layout() {
        super.layout()
        close.place(bounds.width - 34, 6, 26, 26)
        path.place(bounds.width - 35, 309, 26, 26)
    }

    override func draw(_ dirtyRect: NSRect) {
        guard let pane = host?.active else { return }
        bounds.paint(.windowBackgroundColor)
        let width = bounds.width - 28
        "简介".paint(NSRect(x: 14, y: 0, width: width, height: 38), font: .boldSystemFont(ofSize: 13))
        let entry = pane.board.selectedItem
        let url = entry?.url ?? pane.tab.location
        let slot = NSRect(x: 14, y: 44, width: width, height: 155)
        slot.paint(.controlBackgroundColor, radius: 9)
        let icon = entry.map {
            Thumbnails.shared.image(for: $0, large: true) { [weak self] in self?.needsDisplay = true }
        } ?? NSWorkspace.shared.icon(forFile: url.path)
        drawIcon(icon, in: slot.insetBy(dx: 8, dy: 8))
        (entry?.name ?? Directory.title(url)).paint(NSRect(x: 14, y: 210, width: width, height: 26), font: .boldSystemFont(ofSize: 15))
        let count = entry == nil ? "\(pane.board.items.count) 个项目" : entry?.sizeText ?? "—"
        let date = entry?.modified.map { DateFormatter.localizedString(from: $0, dateStyle: .short, timeStyle: .short) } ?? "—"
        let info = [("大小", count), ("修改", date), ("选中", "\(pane.board.selected.count) 项")]
        for (i, line) in info.enumerated() {
            let rect = NSRect(x: 14, y: 240 + CGFloat(i * 23), width: width, height: 23)
            line.0.paint(rect, font: .systemFont(ofSize: 12), color: .secondaryLabelColor)
            line.1.paint(rect, font: .systemFont(ofSize: 12), align: .right)
        }
        "路径".paint(NSRect(x: 14, y: 310, width: width, height: 24), color: .secondaryLabelColor)
        let style = NSMutableParagraphStyle()
        style.lineBreakMode = .byCharWrapping
        (url.path as NSString).draw(in: NSRect(x: 14, y: 338, width: width, height: max(15, bounds.height - 350)),
                                   withAttributes: [.paragraphStyle: style, .foregroundColor: NSColor.labelColor,
                                                    .font: NSFont.systemFont(ofSize: 12)])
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

    func configure(_ host: TwinlyWindow) {
        self.host = host
        sidebar.host = host
        bar.host = host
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
        start = host.sidebarVisible ? min(225, max(181, floor(w * 0.155))) : 0
        let infoWidth = host.infoVisible ? max(200, min(300, floor(w * 0.21))) : 0
        available = w - start - infoWidth
        sidebar.isHidden = !host.sidebarVisible
        if host.sidebarVisible { sidebar.place(0, 0, start - 1, h) }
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
