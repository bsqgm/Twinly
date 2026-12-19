import AppKit

/// 面包屑和编辑框共用同一块区域。点击路径尾部直接复制，点击上级目录独立导航。
final class PathBar: Surface, NSTextFieldDelegate, NSDraggingSource {
    weak var pane: BrowserPane?
    private let field = NSTextField()
    private let star = ToolButton("star", "收藏当前文件夹", size: 15)
    private let copyPath = ToolButton("doc.on.doc", "复制当前路径", size: 14)
    private let sort = ToolButton("line.3.horizontal.decrease", "排序与显示", size: 16)
    private let modes = ViewMode.allCases.map { ToolButton($0.symbol, $0.title, size: 15) }
    private var segments: [(rect: NSRect, url: URL, arrow: Bool)] = []
    private var locationRect = NSRect.zero
    private var editing = false
    private var pressedPath: (folder: URL, point: NSPoint)?
    private var receiving = false {
        didSet { if oldValue != receiving { needsDisplay = true } }
    }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        registerForDraggedTypes([.fileURL])
        install(field, star, copyPath, sort)
        field.isHidden = true
        field.delegate = self
        field.focusRingType = .none
        field.font = .systemFont(ofSize: 13)
        field.bezelStyle = .roundedBezel
        field.setAccessibilityLabel("输入目录或文件路径")
        field.placeholderString = "输入目录或文件路径"
        star.invoke = { [weak self] in
            guard let pane = self?.pane else { return }
            pane.activate()
            pane.windowHost?.toggleFavorite(pane.tab.location)
        }
        copyPath.invoke = { [weak self] in self?.copyCurrent() }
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
        sort.selected = pane.tab.filter.enabled || pane.tab.measureSizes
        sort.toolTip = pane.tab.filter.enabled ? "筛选已启用，点按修改或清除" : "筛选、排序与文件夹大小"
        star.image = symbol(saved ? "star.fill" : "star", size: 15)
        star.primaryColor = saved ? .systemOrange : .secondaryLabelColor
        star.toolTip = saved ? "取消收藏" : "收藏当前文件夹"
        star.setAccessibilityLabel(star.toolTip)
        for (index, item) in modes.enumerated() { item.selected = pane.tab.view.rawValue == index }
        toolTip = pane.tab.scope == nil ? pane.tab.location.path + "　点按复制路径，拖出当前文件夹，拖入项目在此栏定位" : "点按返回原目录"
        needsLayout = true
        needsDisplay = true
    }

    override func layout() {
        super.layout()
        let w = bounds.width
        let step: CGFloat = w < 405 ? 23 : 29
        sort.place(w - 31, 9, 24, 28)
        for (i, button) in modes.enumerated() {
            button.place(w - 38 - CGFloat(3 - i) * step, 10, step - 1, 26)
        }
        locationRect = NSRect(x: 10, y: 8, width: max(65, w - 57 - 3 * step), height: 30)
        field.frame = locationRect
        star.isHidden = editing || pane?.tab.scope != nil
        copyPath.isHidden = star.isHidden || locationRect.width < 180
        star.place(locationRect.maxX - 27, 11, 23, 24)
        copyPath.place(locationRect.maxX - 52, 11, 23, 24)
        needsDisplay = true
    }

    override func draw(_ dirtyRect: NSRect) {
        NSRect(x: 0, y: bounds.height - 1, width: bounds.width, height: 1).paint(Palette.line)
        guard let pane else { return }
        if editing {
            locationRect.insetBy(dx: -2, dy: -2).paint(Palette.accent.withAlphaComponent(0.4), radius: 8)
            return
        }
        if receiving {
            locationRect.paint(Palette.accent, radius: 7)
            locationRect.insetBy(dx: 1.5, dy: 1.5).paint(.controlBackgroundColor, radius: 6)
            let label = NSRect(x: locationRect.minX + 9, y: locationRect.minY,
                               width: max(0, locationRect.width - (copyPath.isHidden ? 42 : 66)), height: locationRect.height)
            "在此栏显示".paint(label, font: .systemFont(ofSize: 12.5, weight: .semibold), color: Palette.accent)
            return
        }
        locationRect.paint(Palette.line, radius: 7)
        locationRect.insetBy(dx: 1, dy: 1).paint(.controlBackgroundColor, radius: 6)
        if let scope = pane.tab.scope {
            segments.removeAll()
            let rect = locationRect.insetBy(dx: 9, dy: 0)
            scope.title.paint(NSRect(x: rect.minX, y: rect.minY, width: rect.width - 19, height: rect.height),
                              font: .systemFont(ofSize: 13, weight: .semibold), color: Palette.accent)
            "×".paint(rect, font: .systemFont(ofSize: 16), color: .secondaryLabelColor, align: .right)
            return
        }
        // 从当前目录向前分配宽度，保证深层路径也能看见当前目录。
        let here = pane.tab.location
        var path = Directory.ancestors(here)
        if let home = path.firstIndex(where: { $0.path == Directory.home.path }) { path = Array(path[home...]) }
        let limit = locationRect.width - (copyPath.isHidden ? 36 : 62)
        var parts: [(URL, CGFloat)] = []
        var used: CGFloat = 0
        for url in path.reversed() {
            let natural = ceil((Directory.title(url) as NSString).size(withAttributes: [.font: NSFont.systemFont(ofSize: 13, weight: .medium)]).width) + 12
            let width = min(max(23, limit), min(150, natural))
            if !parts.isEmpty && used + 14 + width > limit { break }
            parts.insert((url, width), at: 0)
            used += width + (parts.count > 1 ? 14 : 0)
        }
        var x = locationRect.minX + 6
        segments.removeAll(keepingCapacity: true)
        for (url, width) in parts {
            let current = url.path == here.path
            let rect = NSRect(x: x, y: locationRect.minY, width: width, height: locationRect.height)
            segments.append((rect, url, false))
            Directory.title(url).paint(rect.insetBy(dx: 3, dy: 0), font: .systemFont(ofSize: 12.5, weight: current ? .semibold : .regular),
                                       color: current ? .labelColor : .secondaryLabelColor, align: .center)
            x += width
            if !current {
                let arrow = NSRect(x: x, y: rect.minY, width: 14, height: rect.height)
                "›".paint(arrow, font: .systemFont(ofSize: 17), color: .secondaryLabelColor, align: .center)
                segments.append((arrow, url, true))
                x += 14
            }
        }
    }

    private func copyCurrent() {
        guard let pane else { return }
        pane.activate()
        pane.windowHost?.copyPaths([pane.tab.location])
    }

    func edit(copy: Bool = false) {
        guard let pane else { return }
        if copy { copyCurrent() } else { pane.activate() }
        editing = true
        field.stringValue = pane.tab.location.path
        field.isHidden = false
        needsLayout = true
        needsDisplay = true
        window?.makeFirstResponder(field)
        field.selectText(nil)
    }

    func stopEditing() {
        guard editing else { return }
        editing = false
        field.isHidden = true
        needsLayout = true
        needsDisplay = true
    }

    override func mouseDown(with event: NSEvent) {
        pressedPath = nil
        guard let pane else { return }
        let point = convert(event.locationInWindow, from: nil)
        guard locationRect.contains(point) else { pane.activate(); return }
        if pane.tab.scope != nil { pane.showCollection(nil); return }
        if let part = segments.first(where: { $0.rect.contains(point) }) {
            if part.arrow { pane.showChildren(of: part.url, from: self, at: point); return }
            if part.url.path != pane.tab.location.path {
                if event.modifierFlags.contains(.command) { pane.addTab(part.url) }
                else { pane.go(part.url) }
                return
            }
        }
        // 松手时才执行点击，避免用户把当前位置拖给系统面板时意外覆写剪贴板。
        pane.activate()
        pressedPath = (pane.tab.location, point)
    }

    override func mouseUp(with event: NSEvent) {
        defer { pressedPath = nil }
        guard let pressedPath, let pane, pane.tab.scope == nil, pane.tab.location == pressedPath.folder,
              locationRect.contains(convert(event.locationInWindow, from: nil)) else { return }
        edit(copy: true)
    }

    override func mouseDragged(with event: NSEvent) {
        guard let path = pressedPath, pane?.tab.location == path.folder, pane?.tab.scope == nil else { return }
        let point = convert(event.locationInWindow, from: nil)
        guard hypot(point.x - path.point.x, point.y - path.point.y) > 4 else { return }
        pressedPath = nil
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
        let point = convert(event.locationInWindow, from: nil)
        if event.buttonNumber == 2, let pane, pane.tab.scope == nil, locationRect.contains(point) {
            let url = segments.first { $0.rect.contains(point) }?.url ?? pane.tab.location
            pane.addTab(url)
        } else { super.otherMouseDown(with: event) }
    }

    override func rightMouseDown(with event: NSEvent) {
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
            let value = field.stringValue
            stopEditing()
            pane?.resolve(value)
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
        menu.add("筛选与子目录搜索…", icon: "line.3.horizontal.decrease.circle", checked: pane.tab.filter.enabled) { [weak pane] in
            pane?.windowHost?.showFilters()
        }
        if pane.tab.filter.enabled {
            menu.add("清除筛选") { [weak pane] in pane?.applyFilter(SearchFilter()) }
        }
        menu.add("统计文件夹大小", enabled: pane.tab.scope == nil, checked: pane.tab.measureSizes) { [weak pane] in pane?.toggleMeasurement() }
        menu.divider()
        for key in Order.allCases {
            menu.add(key.title, checked: pane.tab.order == key) { [weak pane] in pane?.sort(key) }
        }
        menu.divider()
        menu.add("升序", checked: pane.tab.ascending) { [weak pane] in pane?.setAscending(true) }
        menu.add("降序", checked: !pane.tab.ascending) { [weak pane] in pane?.setAscending(false) }
        menu.divider()
        menu.add("显示隐藏文件", checked: pane.windowHost?.hiddenFiles == true) { [weak pane] in pane?.windowHost?.toggleHidden() }
        return menu
    }
}
