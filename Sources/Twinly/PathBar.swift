import AppKit

private extension Order {
    var menuIcon: String {
        switch self {
        case .name: return "textformat"
        case .modified: return "calendar"
        case .size: return "chart.bar"
        case .original: return "list.number"
        }
    }
}

/// 组合系统文件夹和向上箭头，兼容没有专用置顶符号的 macOS 版本。
final class FolderOrderButton: ToolButton {
    override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)
        let rect = NSRect(x: bounds.maxX - 11, y: bounds.midY - 11, width: 11, height: 12)
        rect.paint(.controlBackgroundColor, radius: 4)
        "↑".paint(rect, font: .boldSystemFont(ofSize: 10),
                  color: selected ? Palette.accent : primaryColor, align: .center)
    }
}

/// 面包屑和编辑框共用同一块区域。点击路径尾部直接复制，点击上级目录独立导航。
final class PathBar: Surface, NSTextFieldDelegate, NSDraggingSource {
    weak var pane: BrowserPane?
    private let field = NSTextField()
    private let star = ToolButton("star", L("收藏当前文件夹"), size: 15)
    private let copyPath = ToolButton("doc.on.doc", L("复制当前文件夹路径"), size: 15)
    let resolveButton = ToolButton("return", L("前往文件夹"))
    let filterButton = ToolButton("line.3.horizontal.decrease", L("筛选与子目录搜索"))
    private let copied = NSTextField(labelWithString: L("✓ 已复制"))
    private var copyTimer: DispatchWorkItem?
    private var pendingClick: DispatchWorkItem?
    private var invalid = false
    private var modeRect = NSRect.zero
    let foldersFirst = FolderOrderButton("folder", L("文件夹置顶"), size: 16)
    private let sort = ToolButton("arrow.up.arrow.down", L("排序方式"), size: 16)
    private let modes = ViewMode.allCases.map {
        ToolButton($0.symbol, [L("列表视图"), L("图标视图"), L("分栏视图")][$0.rawValue], size: 16)
    }
    private var segments: [(rect: NSRect, url: URL, arrow: Bool)] = []
    private var locationRect = NSRect.zero
    private var editing = false
    private var pressedPath: (folder: URL, point: NSPoint, parent: URL?)?
    private var receiving = false {
        didSet { if oldValue != receiving { needsDisplay = true } }
    }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        registerForDraggedTypes([.fileURL])
        install(field, star, copyPath, sort, foldersFirst, filterButton, resolveButton, copied)
        for button in modes + [sort, foldersFirst, filterButton, copyPath] { button.primaryColor = .secondaryLabelColor }
        resolveButton.primaryColor = Palette.accent
        resolveButton.invoke = { [weak self] in self?.submit() }
        filterButton.invoke = { [weak self] in
            guard let pane = self?.pane else { return }
            pane.activate()
            pane.windowHost?.showFilters()
        }
        copied.font = .systemFont(ofSize: 12)
        copied.textColor = Palette.fresh
        copied.isHidden = true
        field.isHidden = true
        field.delegate = self
        field.focusRingType = .none
        field.font = .systemFont(ofSize: 13)
        field.isBezeled = false
        field.drawsBackground = false
        field.setAccessibilityLabel(L("输入目录或文件路径"))
        field.placeholderString = L("输入目录或文件路径")
        star.invoke = { [weak self] in
            guard let pane = self?.pane else { return }
            pane.activate()
            pane.windowHost?.toggleFavorite(pane.tab.location)
        }
        copyPath.invoke = { [weak self] in self?.copyCurrent() }
        foldersFirst.invoke = { [weak self] in self?.pane?.toggleFoldersFirst() }
        sort.menuForClick = { [weak self] in self?.sortMenu() ?? NSMenu() }
        for (i, button) in modes.enumerated() {
            addSubview(button)
            button.invoke = { [weak self] in
                guard let mode = ViewMode(rawValue: i) else { return }
                self?.pane?.changeMode(mode)
            }
        }
    }

    required init?(coder: NSCoder) { fatalError("仅使用代码创建") }

    func refresh() {
        guard let pane else { return }
        let saved = pane.windowHost?.favorites.contains(pane.tab.location) == true
        let keys = pane.windowHost?.shortcuts.keys(for: .filter).map { L($0) }.joined() ?? ""
        foldersFirst.selected = pane.tab.foldersFirst
        foldersFirst.toolTip = pane.tab.foldersFirst ? L("文件夹置顶（已开启）") : L("文件夹置顶（已关闭）")
        foldersFirst.setAccessibilityLabel(foldersFirst.toolTip)
        filterButton.selected = pane.tab.filter.enabled
        filterButton.toolTip = L("筛选与子目录搜索") + (keys.isEmpty ? "" : " · " + keys)
        filterButton.setAccessibilityLabel(filterButton.toolTip)
        star.image = symbol(saved ? "star.fill" : "star", size: 15)
        star.primaryColor = saved ? .systemOrange : .secondaryLabelColor
        star.toolTip = saved ? L("取消收藏") : L("收藏当前文件夹")
        star.setAccessibilityLabel(star.toolTip)
        for (index, item) in modes.enumerated() { item.selected = pane.tab.view.rawValue == index }
        toolTip = pane.tab.scope == nil ? pane.tab.location.path + L("　单击复制路径，双击直接输入，拖出当前文件夹，拖入项目在此栏定位") : L("点按返回原目录")
        needsLayout = true
        needsDisplay = true
    }

    override func layout() {
        super.layout()
        let w = bounds.width, y = bounds.midY
        let compact = w <= 460
        let margin: CGFloat = compact ? 7 : 12
        let gap: CGFloat = compact ? 4 : 7
        let step: CGFloat = w <= 365 ? 25 : 30
        sort.place(w - margin - 24, y - 14, 24, 28)
        // 仅在窄栏替代被收起的筛选按钮。统计开关的状态由菜单勾选和简介按钮显示。
        sort.selected = compact && filterButton.selected
        sort.toolTip = compact ? L("筛选、排序与文件夹大小") : L("排序方式与文件夹大小")
        sort.setAccessibilityLabel(sort.toolTip)
        let groupWidth = CGFloat(modes.count) * step + 3
        modeRect = NSRect(x: sort.frame.minX - gap - groupWidth, y: y - 14, width: groupWidth, height: 28)
        for (i, button) in modes.enumerated() {
            button.place(modeRect.minX + 2 + CGFloat(i) * step, y - 12, step - 1, 24)
        }
        // 窄栏仍可通过排序菜单筛选，优先保留路径和视图切换。
        filterButton.isHidden = compact
        foldersFirst.isHidden = w <= 400
        foldersFirst.place(modeRect.minX - gap - 24, y - 14, 24, 28)
        let next = foldersFirst.isHidden ? modeRect.minX : foldersFirst.frame.minX
        filterButton.place(next - gap - 24, y - 14, 24, 28)
        let end = compact ? next : filterButton.frame.minX
        locationRect = NSRect(x: margin, y: y - 16, width: max(0, end - gap - margin), height: 32)
        let size: CGFloat = compact ? 22 : 25
        let trailing = locationRect.maxX - 4 - size
        star.isHidden = editing || pane?.tab.scope != nil
        copyPath.isHidden = star.isHidden || compact
        star.place(trailing, y - 12, size, 25)
        copyPath.place(trailing - size - 1, y - 12, size, 25)
        resolveButton.isHidden = !editing
        resolveButton.place(trailing, y - 12, size, 25)
        copied.isHidden = !editing || copyTimer == nil || w <= 365
        copied.place(trailing - 60, y - 9, 60, 18)
        let textEnd = copied.isHidden ? trailing : copied.frame.minX
        field.place(locationRect.minX + 8, y - 9, textEnd - locationRect.minX - 12, 18)
        needsDisplay = true
    }

    override func draw(_ dirtyRect: NSRect) {
        NSRect(x: 0, y: bounds.height - 1, width: bounds.width, height: 1).paint(Palette.line)
        guard let pane else { return }
        modeRect.paint(Palette.inactive, radius: 7)
        for button in modes where button.selected {
            button.frame.insetBy(dx: -0.5, dy: -0.5).paint(Palette.line, radius: 6)
            button.frame.paint(.controlBackgroundColor, radius: 5)
        }
        if editing {
            let accent = invalid ? NSColor.systemRed : Palette.accent
            locationRect.insetBy(dx: -2, dy: -2).paint(accent.withAlphaComponent(0.16), radius: 9)
            locationRect.paint(accent, radius: 7)
            locationRect.insetBy(dx: 1, dy: 1).paint(.controlBackgroundColor, radius: 6)
            return
        }
        if receiving {
            locationRect.paint(Palette.accent, radius: 7)
            locationRect.insetBy(dx: 1.5, dy: 1.5).paint(.controlBackgroundColor, radius: 6)
            let label = NSRect(x: locationRect.minX + 9, y: locationRect.minY,
                               width: max(0, locationRect.width - (copyPath.isHidden ? 42 : 66)), height: locationRect.height)
            L("在此栏显示").paint(label, font: .systemFont(ofSize: 12.5, weight: .semibold), color: Palette.accent)
            return
        }
        locationRect.paint(Palette.line, radius: 7)
        locationRect.insetBy(dx: 1, dy: 1).paint(Palette.bar, radius: 6)
        if let scope = pane.tab.scope {
            segments.removeAll()
            let rect = locationRect.insetBy(dx: 9, dy: 0)
            let title = pane.windowHost?.favorites.scopeTitle(scope) ?? scope.title
            title.paint(NSRect(x: rect.minX, y: rect.minY, width: rect.width - 19, height: rect.height),
                              font: .systemFont(ofSize: 13, weight: .semibold), color: Palette.accent)
            "×".paint(rect, font: .systemFont(ofSize: 16), color: .secondaryLabelColor, align: .right)
            return
        }
        // 从当前目录向前分配宽度，保证深层路径也能看见当前目录。
        let here = pane.tab.location
        var path = Directory.ancestors(here)
        if let home = path.firstIndex(where: { $0.path == Directory.home.path }) { path = Array(path[home...]) }
        let limit = max(0, (copyPath.isHidden ? star : copyPath).frame.minX - locationRect.minX - 5)
        let padding: CGFloat = bounds.width <= 460 ? 3 : 5
        var parts: [(URL, CGFloat, NSFont, Bool)] = []
        var remaining = limit
        for url in path.reversed() {
            let current = parts.isEmpty
            let house = !current && url.path == Directory.home.path
            let font = NSFont.systemFont(ofSize: 13, weight: current ? .semibold : .regular)
            let textWidth = house ? 16 : ceil((Directory.title(url) as NSString).size(withAttributes: [.font: font]).width)
            let natural = textWidth + 2 * padding
            if !current {
                remaining -= 13
                guard remaining >= min(36, natural) else { break }
            }
            let width = min(natural, current && path.count > 1 ? floor(limit * 0.68) : remaining)
            parts.append((url, width, font, house))
            remaining -= width
        }
        var x = locationRect.minX + 4
        segments.removeAll(keepingCapacity: true)
        for (url, width, font, house) in parts.reversed() {
            let current = url.path == here.path
            let rect = NSRect(x: x, y: locationRect.minY, width: width, height: locationRect.height)
            segments.append((rect, url, false))
            if house {
                drawGlyph("house", size: 16, in: rect)
            } else {
                Directory.title(url).paint(rect.insetBy(dx: padding, dy: 0), font: font,
                                           color: current ? .labelColor : .secondaryLabelColor, truncate: .byTruncatingTail)
            }
            x += width
            if !current {
                let arrow = NSRect(x: x, y: rect.minY, width: 13, height: rect.height)
                drawGlyph("chevron.right", size: 11, in: arrow)
                segments.append((arrow, url, true))
                x += 13
            }
        }
    }

    private func drawGlyph(_ name: String, size: CGFloat, in rect: NSRect) {
        let config = NSImage.SymbolConfiguration(paletteColors: [.secondaryLabelColor])
        let image = symbol(name, size: size)?.withSymbolConfiguration(config)
        drawIcon(image, in: NSRect(x: rect.midX - size / 2, y: rect.midY - size / 2, width: size, height: size))
    }

    @discardableResult private func copyCurrent() -> Bool {
        guard let pane, let folder = pane.tab.currentFolder else { return false }
        pane.activate()
        return pane.windowHost?.copyPaths([folder]) ?? false
    }

    func edit(copy: Bool = false) {
        guard let pane else { return }
        if !copy { pane.activate() }
        beginEditing(pane.tab.location.path, copiedPath: copy && copyCurrent(), failed: false)
    }

    func retryEditing(_ text: String) {
        guard !editing else { return }
        beginEditing(text, copiedPath: false, failed: true)
    }

    private func beginEditing(_ text: String, copiedPath: Bool, failed: Bool) {
        cancelClick()
        editing = true
        invalid = failed
        clearCopyHint()
        if copiedPath {
            let task = DispatchWorkItem { [weak self] in self?.clearCopyHint() }
            copyTimer = task
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.6, execute: task)
        }
        field.stringValue = text
        field.isHidden = false
        needsLayout = true
        layoutSubtreeIfNeeded()
        // selectText 会同时聚焦并全选，重复聚焦会触发结束编辑回调。
        field.selectText(nil)
    }

    private func clearCopyHint() {
        copyTimer?.cancel()
        copyTimer = nil
        needsLayout = true
    }

    func controlTextDidChange(_ obj: Notification) {
        invalid = false
        clearCopyHint()
    }

    private func submit() {
        guard editing, (field.currentEditor() as? NSTextView)?.hasMarkedText() != true else { return }
        let value = field.stringValue
        stopEditing()
        if value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { pane?.activate() }
        else { pane?.resolve(value) }
    }

    private func cancelClick() {
        pendingClick?.cancel()
        pendingClick = nil
        pressedPath = nil
    }

    func stopEditing() {
        cancelClick()
        guard editing else { return }
        editing = false
        clearCopyHint()
        field.isHidden = true
        needsLayout = true
        needsDisplay = true
    }

    override func mouseDown(with event: NSEvent) {
        cancelClick()
        guard let pane else { return }
        let point = convert(event.locationInWindow, from: nil)
        guard locationRect.contains(point) else { pane.activate(); return }
        if event.clickCount == 2 { edit(); return }
        if pane.tab.scope != nil { pane.showCollection(nil); return }
        let part = segments.first { $0.rect.contains(point) }
        if let part, part.arrow { pane.showChildren(of: part.url, from: self, at: point); return }
        let parent = part?.url.path == pane.tab.location.path ? nil : part?.url
        if let parent, event.modifierFlags.contains(.command) { pane.addTab(parent); return }
        pane.activate()
        pressedPath = (pane.tab.location, point, parent)
    }

    override func mouseUp(with event: NSEvent) {
        defer { pressedPath = nil }
        guard let pressedPath, let pane, pane.tab.scope == nil, pane.tab.location == pressedPath.folder,
              locationRect.contains(convert(event.locationInWindow, from: nil)) else { return }
        // 双击任何一级名称只编辑完整路径。等双击间隔结束后才允许单击导航或写剪贴板。
        let click = DispatchWorkItem { [weak self, weak tab = pane.tab] in
            guard let self, let pane = self.pane, pane.isActive, pane.tab === tab,
                  pane.tab.scope == nil, pane.tab.location == pressedPath.folder,
                  self.window?.attachedSheet == nil, self.window?.firstResponder === pane.board.canvas else { return }
            self.pendingClick = nil
            if let parent = pressedPath.parent { pane.go(parent) }
            else { self.edit(copy: true) }
        }
        pendingClick = click
        DispatchQueue.main.asyncAfter(deadline: .now() + NSEvent.doubleClickInterval, execute: click)
    }

    override func mouseDragged(with event: NSEvent) {
        guard let path = pressedPath, pane?.tab.location == path.folder, pane?.tab.scope == nil else { return }
        let point = convert(event.locationInWindow, from: nil)
        guard hypot(point.x - path.point.x, point.y - path.point.y) > 4 else { return }
        pressedPath = nil
        guard path.parent == nil else { return }
        let item = NSDraggingItem(pasteboardWriter: path.folder as NSURL)
        let icon = NSWorkspace.shared.icon(forFile: path.folder.path)
        item.setDraggingFrame(NSRect(x: point.x - 16, y: point.y - 16, width: 32, height: 32), contents: icon)
        beginDraggingSession(with: [item], event: event, source: self)
    }

    func draggingSession(_ session: NSDraggingSession, sourceOperationMaskFor context: NSDraggingContext) -> NSDragOperation {
        // 在 Twinly 内只能借此定位目录，避免把整棵目录无意复制到文件区。对外也从不允许移动。
        context == .withinApplication ? .link : [.copy, .link]
    }

    /// 文件区接收复制或移动，地址栏只负责定位。即使拖入多个项目也不提交任何文件操作。
    private func navigationOperation(_ sender: NSDraggingInfo) -> NSDragOperation {
        guard !editing, locationRect.contains(convert(sender.draggingLocation, from: nil)),
              sender.draggingPasteboard.canReadObject(forClasses: [NSURL.self],
                                                      options: [.urlReadingFileURLsOnly: true]) else { return [] }
        let offered = sender.draggingSourceOperationMask
        if offered.contains(.link) { return .link }
        if offered.contains(.generic) { return .generic }
        return offered.contains(.copy) ? .copy : []
    }

    override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation { draggingUpdated(sender) }

    override func draggingUpdated(_ sender: NSDraggingInfo) -> NSDragOperation {
        let operation = navigationOperation(sender)
        receiving = !operation.isEmpty
        return operation
    }

    override func draggingExited(_ sender: NSDraggingInfo?) { receiving = false }
    override func draggingEnded(_ sender: NSDraggingInfo) { receiving = false }

    override func prepareForDragOperation(_ sender: NSDraggingInfo) -> Bool {
        !navigationOperation(sender).isEmpty
    }

    override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
        defer { receiving = false }
        guard let pane, let host = pane.windowHost, !navigationOperation(sender).isEmpty else { return false }
        let urls = Clipboard.urls(sender.draggingPasteboard)
        guard !urls.isEmpty else { return false }
        host.showFromFinder(urls, in: pane)
        return true
    }

    override func otherMouseDown(with event: NSEvent) {
        cancelClick()
        let point = convert(event.locationInWindow, from: nil)
        if event.buttonNumber == 2, let pane, pane.tab.scope == nil, locationRect.contains(point) {
            let url = segments.first { $0.rect.contains(point) }?.url ?? pane.tab.location
            pane.addTab(url)
        } else { super.otherMouseDown(with: event) }
    }

    override func rightMouseDown(with event: NSEvent) {
        cancelClick()
        guard let pane else { return }
        pane.activate()
        if pane.tab.scope != nil { present(sortMenu(), event: event); return }
        let point = convert(event.locationInWindow, from: nil)
        let url = segments.first { $0.rect.contains(point) }?.url ?? pane.tab.location
        if let menu = pane.windowHost?.locationMenu(url) { present(menu, event: event) }
    }

    func controlTextDidEndEditing(_ obj: Notification) { stopEditing() }
    func control(_ control: NSControl, textView: NSTextView, doCommandBy commandSelector: Selector) -> Bool {
        guard !textView.hasMarkedText() else { return false }
        if commandSelector == #selector(NSResponder.insertNewline(_:)) {
            submit()
            return true
        }
        if commandSelector == #selector(NSResponder.cancelOperation(_:)) {
            stopEditing(); pane?.activate()
            return true
        }
        return false
    }

    private func sortMenu() -> NSMenu {
        let menu = NSMenu()
        guard let pane else { return menu }
        pane.activate()
        let filter = menu.add(L("筛选与子目录搜索…"), icon: ShortcutAction.filter.menuIcon, checked: pane.tab.filter.enabled) { [weak pane] in
            pane?.windowHost?.showFilters()
        }
        pane.windowHost?.shortcuts.bind(.filter, to: filter, contextual: true)
        if pane.tab.filter.enabled {
            menu.add(L("清除筛选"), icon: ShortcutAction.clear.menuIcon) { [weak pane] in pane?.applyFilter(SearchFilter()) }
        }
        menu.add(L("文件夹置顶"), icon: "folder", toggle: pane.tab.foldersFirst) { [weak pane] in pane?.toggleFoldersFirst() }
        menu.add(L("统计文件夹大小"), icon: "sum") { [weak pane] in pane?.toggleMeasurement() }
            .updateMeasurement(for: pane.tab)
        menu.divider()
        for key in Order.allCases {
            menu.add(key.title, icon: key.menuIcon, checked: pane.tab.order == key) { [weak pane] in pane?.sort(key) }
        }
        menu.divider()
        menu.add(L("升序"), icon: "arrow.up", checked: pane.tab.ascending) { [weak pane] in pane?.setAscending(true) }
        menu.add(L("降序"), icon: "arrow.down", checked: !pane.tab.ascending) { [weak pane] in pane?.setAscending(false) }
        menu.divider()
        let hidden = menu.add(L("显示隐藏文件"), icon: ShortcutAction.hidden.menuIcon, toggle: pane.windowHost?.hiddenFiles == true) { [weak pane] in pane?.windowHost?.toggleHidden() }
        pane.windowHost?.shortcuts.bind(.hidden, to: hidden, contextual: true)
        return menu
    }
}
