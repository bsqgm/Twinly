import AppKit
import UniformTypeIdentifiers

/// 标签栏由本进程的私有拖动类型排序。文件拖放始终走文件 URL，避免把移动标签误当成移动目录。
final class TabStrip: Surface, NSDraggingSource {
    private static let kind = NSPasteboard.PasteboardType("io.github.bsqgm.Twinly.tab")
    weak var pane: BrowserPane?
    private let plus = ToolButton("plus", L("新建标签页"))
    private let menuButton = ToolButton("chevron.down", L("所有标签页和最近关闭的标签页"), size: 13)
    private var dragged: Int?
    private var origin: NSPoint?
    private var nameClick: InlineRename.Click?
    private var boundary: Int?
    private var cells: [(Int, NSRect)] = []

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        registerForDraggedTypes([Self.kind])
        install(plus, menuButton)
        plus.invoke = { [weak self] in
            guard let pane = self?.pane else { return }
            pane.addTab(pane.tab.location)
        }
        menuButton.menuForClick = { [weak self] in
            self?.pane?.activate()
            return self?.makeMenu(nil) ?? NSMenu()
        }
        setAccessibilityLabel(L("标签页"))
    }
    required init?(coder: NSCoder) { fatalError("仅使用代码创建") }

    override func layout() {
        super.layout()
        guard let book = pane?.book else { return }
        let usable = max(70, bounds.width - 69)
        let count = min(book.items.count, max(1, Int(usable / 105)))
        let width = min(166, floor(usable / CGFloat(count)))
        // 使当前标签始终可见。空间不够时可通过右侧下拉菜单选择其他标签。
        var start = max(0, book.selected - count + 1)
        // 右键可以编辑非当前页。缩窄窗口时保留正在输入的那一页，避免编辑框落到相邻页。
        if case .tab(let tab) = pane?.windowHost?.inlineName.displayTarget,
           let editing = book.items.firstIndex(where: { $0 === tab }) {
            start = min(editing, max(start, editing - count + 1))
        }
        cells = (start..<(start + count)).map { index in
            (index, NSRect(x: CGFloat(index - start) * width, y: 0, width: width, height: bounds.height))
        }
        plus.place(CGFloat(count) * width + 3, 5, 27, bounds.height - 10)
        menuButton.place(bounds.width - 32, 5, 26, bounds.height - 10)
        pane?.windowHost?.inlineName.layoutDisplay(in: self)
        needsDisplay = true
    }

    private func nameSlot(_ rect: NSRect, active: Bool) -> NameSlot {
        let text = NSRect(x: rect.minX + 37, y: 0, width: max(0, rect.width - 62), height: rect.height)
        return NameSlot(rect: text, font: .systemFont(ofSize: 12.5, weight: active ? .semibold : .regular))
    }

    func nameSlot(for tab: BrowserTab) -> NameSlot? {
        guard let book = pane?.book, let index = book.items.firstIndex(where: { $0 === tab }),
              let rect = cells.first(where: { $0.0 == index })?.1 else { return nil }
        return nameSlot(rect, active: book.selected == index)
    }

    override func draw(_ dirtyRect: NSRect) {
        guard let pane else { return }
        bounds.paint(.windowBackgroundColor)
        NSRect(x: 0, y: bounds.height - 1, width: bounds.width, height: 1).paint(Palette.line)
        for (index, rect) in cells where pane.book.items.indices.contains(index) {
            let tab = pane.book.items[index]
            let active = pane.book.selected == index
            if active {
                rect.paint(.controlBackgroundColor)
                if pane.isActive { NSRect(x: rect.minX, y: 0, width: rect.width, height: 2).paint(Palette.accent) }
            }
            if pane.windowHost?.renameTarget == .tab(tab) {
                rect.insetBy(dx: 2, dy: 3).paint(Palette.selected, radius: 6)
            }
            NSRect(x: rect.maxX - 1, y: 0, width: 1, height: rect.height).paint(Palette.line)
            drawIcon(NSWorkspace.shared.icon(for: .folder), in: NSRect(x: rect.minX + 11, y: rect.midY - 10, width: 20, height: 20))
            if pane.windowHost?.inlineName.paintDisplay(.tab(tab), in: self) != true {
                let slot = nameSlot(rect, active: active)
                pane.title(for: tab).paint(slot.rect, font: slot.font, color: active ? .labelColor : .secondaryLabelColor)
            }
            if tab.pinned {
                drawIcon(symbol("pin.fill", size: 11)?.withSymbolConfiguration(.init(paletteColors: [.controlAccentColor])), in: NSRect(x: rect.maxX - 21, y: rect.midY - 6, width: 12, height: 12))
            } else {
                "×".paint(NSRect(x: rect.maxX - 23, y: 0, width: 19, height: rect.height),
                          font: .systemFont(ofSize: 15), color: .secondaryLabelColor, align: .center)
            }
            if let boundary {
                let edge = boundary == index ? rect.minX : (boundary == index + 1 ? rect.maxX - 2 : -1)
                if edge >= 0 { NSRect(x: edge, y: 1, width: 2, height: rect.height - 2).paint(Palette.accent) }
            }
        }
    }

    private func makeMenu(_ tabIndex: Int?) -> NSMenu {
        let menu = NSMenu()
        guard let pane else { return menu }
        let book = pane.book
        let index = tabIndex ?? book.selected
        if tabIndex == nil {
            for (i, tab) in book.items.enumerated() {
                let item = menu.add(pane.title(for: tab), icon: tab.pinned ? "pin" : "folder", checked: book.selected == i) { [weak pane] in
                    pane?.selectTab(i)
                    pane?.windowHost?.renameTarget = .tab(tab)
                }
                item.toolTip = tab.currentFolder?.path
            }
            menu.divider()
        }
        let tab = book.items[index]
        pane.windowHost?.addAliasItem(to: menu, for: .tab(tab))
        menu.add(tab.pinned ? L("取消固定") : L("固定标签页"), icon: tab.pinned ? "pin.slash" : "pin") { [weak self] in
            book.togglePin(index)
            self?.pane?.windowHost?.savePins()
            self?.needsLayout = true
            self?.needsDisplay = true
        }
        menu.add(L("复制标签页"), icon: "plus.square.on.square") { [weak pane] in
            pane?.changeTabs { book.add(tab.copyTab()) }
        }
        menu.add(L("移到另一栏"), icon: "rectangle.split.2x1") { [weak pane] in
            guard let pane else { return }
            pane.windowHost?.moveTab(from: pane, index: index, into: nil, at: Int.max)
        }
        if let folder = tab.currentFolder {
            if tabIndex != nil { pane.windowHost?.addFolderActions(to: menu, folder: folder) }
            menu.add(L("复制路径"), icon: ShortcutAction.copyPath.menuIcon) { [weak pane] in pane?.windowHost?.copyPaths([folder]) }
        }
        menu.divider()
        let close = menu.add(L("关闭标签页"), icon: ShortcutAction.closeTab.menuIcon, enabled: !tab.pinned) { [weak pane] in pane?.closeTab(index) }
        let name = book.lastClosed.map { L("恢复「{0}」", pane.title(for: $0)) } ?? L("恢复关闭的标签页")
        let reopen = menu.add(name, icon: ShortcutAction.reopen.menuIcon, enabled: book.lastClosed != nil) { [weak pane] in pane?.reopen() }
        if index == book.selected { pane.windowHost?.shortcuts.bind(.closeTab, to: close, contextual: true) }
        pane.windowHost?.shortcuts.bind(.reopen, to: reopen, contextual: true)
        return menu
    }

    private func cell(_ event: NSEvent) -> (Int, NSRect)? {
        let point = convert(event.locationInWindow, from: nil)
        return cells.first { pane?.book.items.indices.contains($0.0) == true && $0.1.contains(point) }
    }

    override func mouseDown(with event: NSEvent) {
        guard let pane else { return }
        let previous = pane.windowHost?.renameTarget
        pane.windowHost?.inlineName.cancelPending()
        pane.activate()
        origin = nil
        nameClick = nil
        guard let (i, rect) = cell(event) else {
            if event.clickCount == 2 { pane.addTab(pane.tab.location) }
            return
        }
        let point = convert(event.locationInWindow, from: nil)
        if point.x > rect.maxX - 24 && !pane.book.items[i].pinned { pane.closeTab(i); return }
        dragged = i
        origin = point
        let tab = pane.book.items[i]
        if previous == .tab(tab), nameSlot(rect, active: pane.tab === tab).contains(point, text: pane.title(for: tab)) {
            nameClick = InlineRename.Click(.tab(tab), at: point, event: event)
        }
        pane.selectTab(i)
        pane.windowHost?.renameTarget = .tab(pane.tab)
    }

    override func mouseUp(with event: NSEvent) {
        defer { nameClick = nil; origin = nil }
        guard let click = nameClick, let pane, let host = pane.windowHost, let (i, rect) = cell(event),
              pane.book.items[i] === pane.tab else { return }
        let point = convert(event.locationInWindow, from: nil)
        if nameSlot(rect, active: true).contains(point, text: pane.title(for: pane.tab)) {
            click.finish(at: point, event: event, view: self, host: host)
        }
    }

    override func otherMouseDown(with event: NSEvent) {
        if event.buttonNumber == 2, let (i, _) = cell(event) { pane?.closeTab(i) }
        else { super.otherMouseDown(with: event) }
    }

    override func rightMouseDown(with event: NSEvent) {
        if let menu = menu(for: event) { present(menu, event: event) }
    }

    override func menu(for event: NSEvent) -> NSMenu? {
        guard let pane else { return nil }
        pane.windowHost?.inlineName.cancelPending()
        pane.activate()
        let index = cell(event)?.0
        if let index { pane.windowHost?.renameTarget = .tab(pane.book.items[index]) }
        return makeMenu(index)
    }

    override func mouseDragged(with event: NSEvent) {
        guard let origin, let index = dragged, let pane else { return }
        let point = convert(event.locationInWindow, from: nil)
        guard hypot(point.x - origin.x, point.y - origin.y) > 5 else { return }
        nameClick = nil
        self.origin = nil
        let data = NSPasteboardItem()
        data.setString(String(index), forType: Self.kind)
        let item = NSDraggingItem(pasteboardWriter: data)
        item.setDraggingFrame(NSRect(x: point.x, y: point.y, width: 32, height: 32),
                              contents: NSWorkspace.shared.icon(forFile: pane.tab.location.path))
        beginDraggingSession(with: [item], event: event, source: self)
    }

    func draggingSession(_ session: NSDraggingSession, sourceOperationMaskFor context: NSDraggingContext) -> NSDragOperation {
        context == .withinApplication ? .move : []
    }

    override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation { draggingUpdated(sender) }
    override func draggingUpdated(_ sender: NSDraggingInfo) -> NSDragOperation {
        guard sender.draggingSource is TabStrip else { return [] }
        let x = convert(sender.draggingLocation, from: nil).x
        boundary = cells.first { x < $0.1.midX }?.0 ?? cells.last.map { $0.0 + 1 }
        needsDisplay = true
        return .move
    }
    override func draggingExited(_ sender: NSDraggingInfo?) { boundary = nil; needsDisplay = true }
    override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
        defer { boundary = nil; needsDisplay = true }
        guard let source = sender.draggingSource as? TabStrip, let from = source.pane, let i = source.dragged,
              let pane, let boundary else { return false }
        pane.windowHost?.moveTab(from: from, index: i, into: pane, at: boundary)
        return true
    }
}
