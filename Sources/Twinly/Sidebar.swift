import AppKit
import UniformTypeIdentifiers

/// 系统位置、收藏和卷是三个不同的数据源。拖入收藏区只写快捷方式，绝不传输文件。
final class Sidebar: Surface {
    weak var host: TwinlyWindow?
    private let effect = NSVisualEffectView()
    private let brand = Brand()
    private let wash = Tint()
    private let scroll = NSScrollView()
    let content = FavoriteList()
    private let settings = ToolButton("gearshape", L("Twinly 设置"))
    private let help = ToolButton("keyboard", L("快捷键"))
    private let theme = ToolButton("moon", L("切换深浅外观"))

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        effect.material = .sidebar
        effect.blendingMode = .behindWindow
        effect.state = .active
        effect.autoresizingMask = [.width, .height]
        scroll.drawsBackground = false
        // 标题已经在布局中预留，不再让系统为统一工具栏叠加顶部留白。
        scroll.automaticallyAdjustsContentInsets = false
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        scroll.documentView = content
        install(effect, wash, scroll, settings, help, theme)
        settings.invoke = { [weak self] in self?.host?.performShortcut(.settings) }
        help.invoke = { [weak self] in self?.host?.help() }
        theme.invoke = { [weak self] in self?.host?.cycleAppearance() }
        install(brand)
    }

    required init?(coder: NSCoder) { fatalError("仅使用代码创建") }

    func update() {
        content.host = host
        content.refresh()
        theme.image = symbol(effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua ? "sun.max" : "moon")
    }

    override func layout() {
        super.layout()
        let w = bounds.width, h = bounds.height
        effect.frame = bounds
        wash.frame = bounds
        let inset: CGFloat = 80
        brand.place(inset, 0, w - inset, Palette.header)
        scroll.place(0, Palette.header, w, h - Palette.header - Palette.bottom - 3)
        content.place(0, 0, scroll.contentSize.width, max(content.neededHeight, scroll.contentSize.height))
        settings.place(12, h - 33, 29, 28)
        help.place(w / 2 - 15, h - 33, 30, 28)
        theme.place(w - 41, h - 33, 29, 28)
    }

    private final class Tint: Surface {
        override func draw(_ dirtyRect: NSRect) {
            NSColor.controlAccentColor.withAlphaComponent(0.055).setFill()
            NSBezierPath(rect: dirtyRect).fill()
        }
    }

    private final class Brand: Surface {
        override var mouseDownCanMoveWindow: Bool { true }
        override func draw(_ dirtyRect: NSRect) {
            // 在系统窗口按钮与侧栏右边缘之间居中，窄窗口也保留间距。
            let font = NSFont.systemFont(ofSize: 16, weight: .bold)
            let width = ceil(("Twinly" as NSString).size(withAttributes: [.font: font]).width)
            let left = floor((bounds.width - 33 - width) / 2)
            drawIcon(NSApp.applicationIconImage, in: NSRect(x: left, y: bounds.midY - 15, width: 30, height: 30))
            "Twinly".paint(NSRect(x: left + 33, y: 0, width: width + 1, height: bounds.height), font: font)
        }
    }
}

final class FavoriteList: Surface, NSDraggingSource, NSViewToolTipOwner {
    private static let pinType = NSPasteboard.PasteboardType("io.github.bsqgm.Twinly.favorite")
    weak var host: TwinlyWindow?
    private enum Kind {
        case heading, pins, group, location, favorite, empty
    }
    private struct Row {
        var kind: Kind
        var text: String
        var glyph: String?
        var url: URL?
        var group: UUID?
        var rect: NSRect
        var scope: CollectionScope?
        var target: TwinlyWindow.RenameTarget?
        var acceptsPin: Bool {
            switch kind {
            case .pins, .favorite, .empty: return true
            case .group: return group != nil
            default: return false
            }
        }
    }
    private var rows: [Row] = []
    private(set) var hints: [NSView.ToolTipTag: String] = [:]
    private var folded = Set<String>()
    private var dragStart: (URL, NSPoint, Kind)?
    private var nameClick: InlineRename.Click?
    private var rowBeforeCommit: (event: NSEvent, row: Row?)?
    private var highlighted: Int?
    private(set) var neededHeight: CGFloat = 0

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        registerForDraggedTypes([Self.pinType, .fileURL])
        setAccessibilityLabel(L("常用位置与收藏夹"))
    }
    required init?(coder: NSCoder) { fatalError("仅使用代码创建") }

    func refresh() {
        guard let host else { return }
        rows = []
        var y: CGFloat = 0
        func append(_ kind: Kind, _ text: String, _ glyph: String? = nil, _ url: URL? = nil, _ group: UUID? = nil, scope: CollectionScope? = nil) {
            if kind == .heading || kind == .pins { y += 5 }
            let height: CGFloat = kind == .heading || kind == .pins || kind == .group ? 25 : 29
            let target: TwinlyWindow.RenameTarget?
            switch kind {
            case .favorite: target = url.map(TwinlyWindow.RenameTarget.favorite)
            case .group: target = group.map(TwinlyWindow.RenameTarget.group) ?? host.inlineName.displayTarget
            case .location:
                if case .color(let number) = scope { target = .label(number) }
                else { target = nil }
            default: target = nil
            }
            rows.append(Row(kind: kind, text: text, glyph: glyph, url: url, group: group,
                            rect: NSRect(x: 0, y: y, width: 1, height: height), scope: scope, target: target))
            y += height + 1
        }
        func links(_ group: UUID?) {
            let matches = host.favorites.links.filter { $0.group == group }
            for link in matches { append(.favorite, link.title, nil, link.url, group) }
            if matches.isEmpty {
                append(.empty, group == nil && !host.favorites.groups.isEmpty ? L("拖到这里取消分组") : L("拖入文件夹即可收藏"), nil, nil, group)
            }
        }
        append(.heading, L("常用位置"))
        if !folded.contains(L("常用位置")) {
            append(.location, L("最近使用"), "clock", scope: .recent)
            for (name, icon, url) in Directory.shortcuts { append(.location, name, icon, url) }
        }
        append(.pins, L("收藏夹"))
        if !folded.contains(L("收藏夹")) {
            links(nil)
            for group in host.favorites.groups {
                append(.group, group.title, group.collapsed ? "chevron.right" : "chevron.down", nil, group.id)
                if !group.collapsed { links(group.id) }
            }
            if case .newGroup = host.inlineName.displayTarget { append(.group, "") }
        }
        append(.heading, L("位置"))
        if !folded.contains(L("位置")) {
            append(.location, Directory.title(Directory.root), "internaldrive", Directory.root)
            for volume in host.volumes where volume.path != "/" {
                append(.location, Directory.title(volume), "externaldrive", volume)
            }
            append(.location, L("废纸篓"), "trash", scope: .trash)
        }
        append(.heading, L("标签"))
        if !folded.contains(L("标签")) {
            for color in Labels.order { append(.location, host.favorites.labelTitle(color), "circle.fill", scope: .color(color)) }
        }
        neededHeight = y + 10
        if let clip = enclosingScrollView?.contentSize {
            place(0, 0, clip.width, max(neededHeight, clip.height))
        }
        rebuildToolTips()
        host.inlineName.layoutDisplay(in: self)
        needsDisplay = true
    }

    override func setFrameSize(_ newSize: NSSize) {
        let previousWidth = bounds.width
        super.setFrameSize(newSize)
        if previousWidth != bounds.width {
            rebuildToolTips()
            host?.inlineName.layoutDisplay(in: self)
        }
    }

    private func rebuildToolTips() {
        removeAllToolTips()
        hints.removeAll(keepingCapacity: true)
        guard bounds.width > 20 else { return }
        for row in rows {
            let hint: String
            switch row.kind {
            case .pins: hint = L("左侧按钮新建分组，右侧加号收藏当前目录")
            case .group: hint = L("点箭头折叠或展开，点名称选中分组")
            default: hint = row.url?.path ?? row.text
            }
            // AppKit 延迟向所有者请求提示，因此由视图自己接收回调，不能传临时字符串。
            let tag = addToolTip(rect(row), owner: self, userData: nil)
            hints[tag] = hint
        }
    }

    func view(_ view: NSView, stringForToolTip tag: NSView.ToolTipTag, point: NSPoint,
              userData: UnsafeMutableRawPointer?) -> String {
        hints[tag] ?? ""
    }

    private func rect(_ row: Row) -> NSRect {
        NSRect(x: 10, y: row.rect.minY, width: bounds.width - 20, height: row.rect.height)
    }

    func revealNewGroup() {
        folded.remove(L("收藏夹"))
        refresh()
    }

    private func textOrigin(_ row: Row) -> CGFloat {
        rect(row).minX + (row.kind == .favorite && row.group != nil ? 20 : 9)
    }

    private func nameSlot(_ row: Row, chosen: Bool) -> NameSlot {
        let box = rect(row), x = textOrigin(row)
        let group = row.kind == .group
        let start = x + (group ? 13 : 28)
        let end = box.maxX - (group || row.kind == .favorite ? 28 : 5)
        let font = NSFont.systemFont(ofSize: group ? 11.5 : 13.5, weight: group || chosen ? .semibold : .regular)
        return NameSlot(rect: NSRect(x: start, y: box.minY, width: max(0, end - start), height: box.height), font: font)
    }

    func nameSlot(for target: TwinlyWindow.RenameTarget) -> NameSlot? {
        rows.first { $0.target == target }.map { nameSlot($0, chosen: true) }
    }

    /// 常用位置与收藏有时指向同一路径。先找明确点选的行，否则只标出首个对应位置。
    private var selectedRow: Int? {
        guard let host else { return nil }
        if let focus = host.renameTarget, let index = rows.firstIndex(where: { $0.target == focus }) { return index }
        if let scope = host.active.tab.scope { return rows.firstIndex { $0.scope == scope } }
        return rows.firstIndex { $0.url?.path == host.active.tab.location.path }
    }

    override func draw(_ dirtyRect: NSRect) {
        let selected = selectedRow
        for (index, row) in rows.enumerated() where rect(row).intersects(dirtyRect) {
            let box = rect(row)
            let chosen = index == selected
            if chosen { box.paint(Palette.selected, radius: 7) }
            if highlighted == index { box.paint(Palette.accent.withAlphaComponent(0.21), radius: 6) }
            let x = textOrigin(row)
            switch row.kind {
            case .heading, .pins, .group:
                let grouped = row.kind == .group
                let collapsed = grouped ? row.glyph == "chevron.right" : folded.contains(row.text)
                let glyph = symbol(collapsed ? "chevron.right" : "chevron.down", size: 10)?.withSymbolConfiguration(.init(paletteColors: [.secondaryLabelColor]))
                drawIcon(glyph, in: NSRect(x: x - 2, y: box.midY - 5, width: 10, height: 10))
                if grouped {
                    if host?.inlineName.paintDisplay(row.target, in: self) != true {
                        let slot = nameSlot(row, chosen: chosen)
                        row.text.paint(slot.rect, font: slot.font, color: chosen ? Palette.accent : .secondaryLabelColor)
                    }
                } else {
                    row.text.paint(NSRect(x: x + 13, y: box.minY, width: box.width - 74, height: box.height),
                                   font: .systemFont(ofSize: 11.5, weight: .semibold), color: .secondaryLabelColor)
                }
                if row.kind == .pins {
                    drawIcon(symbol("folder.badge.plus", size: 14)?.withSymbolConfiguration(.init(paletteColors: [.secondaryLabelColor])), in: NSRect(x: box.maxX - 49, y: box.midY - 8, width: 18, height: 16))
                    "＋".paint(NSRect(x: box.maxX - 23, y: box.minY, width: 20, height: box.height),
                               font: .systemFont(ofSize: 16), color: .secondaryLabelColor, align: .center)
                } else if grouped && row.group != nil {
                    "•••".paint(NSRect(x: box.maxX - 25, y: box.minY, width: 23, height: box.height),
                                font: .systemFont(ofSize: 10), color: .secondaryLabelColor)
                }
            case .empty:
                row.text.paint(box, font: .systemFont(ofSize: 11.5), color: .secondaryLabelColor, align: .center)
            case .location, .favorite:
                let slot = NSRect(x: x, y: box.midY - 10, width: 20, height: 20)
                if case .color(let number) = row.scope {
                    slot.insetBy(dx: 4, dy: 4).paint(Palette.tags[number], radius: 6)
                } else if let glyph = row.glyph {
                    let config = NSImage.SymbolConfiguration(paletteColors: [Palette.accent])
                    let glyphImage = symbol(glyph, size: 16)?.withSymbolConfiguration(config)
                    drawIcon(glyphImage, in: slot.insetBy(dx: 1, dy: 1))
                } else { drawIcon(NSWorkspace.shared.icon(for: .folder), in: slot) }
                if host?.inlineName.paintDisplay(row.target, in: self) != true {
                    let name = nameSlot(row, chosen: chosen)
                    row.text.paint(name.rect, font: name.font, color: chosen ? Palette.accent : .labelColor)
                }
                if row.kind == .favorite {
                    "•••".paint(NSRect(x: box.maxX - 25, y: box.minY, width: 23, height: box.height), font: .systemFont(ofSize: 10), color: .secondaryLabelColor)
                }
            }
        }
    }

    private func hit(_ point: NSPoint) -> Int? { rows.indices.first { rect(rows[$0]).contains(point) } }
    /// 新分组确认会插入空行，取消会撤掉草稿。失焦提交前保留本次鼠标按下时命中的行。
    func rememberRow(beforeCommit event: NSEvent) {
        rowBeforeCommit = (event, row(event))
    }

    private func row(_ event: NSEvent) -> Row? {
        defer { rowBeforeCommit = nil }
        if let previous = rowBeforeCommit, previous.event === event { return previous.row }
        return hit(convert(event.locationInWindow, from: nil)).map { rows[$0] }
    }

    private func canRepeatClick(_ row: Row, in pane: BrowserPane) -> Bool {
        // 右键菜单也可以选中尚未打开的收藏和颜色。第一次单击仍需正常导航。
        switch row.target {
        case .favorite(let url): return pane.tab.scope == nil && pane.tab.location.path == url.path
        case .label: return pane.tab.scope == row.scope
        case .group: return true
        default: return false
        }
    }

    override func mouseDown(with event: NSEvent) {
        dragStart = nil
        nameClick = nil
        guard let host else { return }
        let previous = host.renameTarget
        host.renameTarget = nil
        host.inlineName.cancelPending()
        guard let row = row(event) else { return }
        let point = convert(event.locationInWindow, from: nil)
        let distance = rect(row).maxX - point.x
        if let target = row.target, target == previous, canRepeatClick(row, in: host.active),
           nameSlot(row, chosen: true).contains(point, text: row.text) {
            nameClick = InlineRename.Click(target, at: point, event: event)
        }
        switch row.kind {
        case .heading, .pins:
            if row.kind == .pins && distance < 28 {
                guard host.active.tab.scope == nil else { host.announce(L("请先打开要收藏的文件夹")); return }
                folded.remove(row.text)
                host.saveFavorite(host.active.tab.location, group: nil)
            } else if row.kind == .pins && distance < 56 {
                folded.remove(row.text)
                host.editGroup(nil)
            } else {
                if !folded.insert(row.text).inserted { folded.remove(row.text) }
                refresh()
            }
        case .group:
            guard let id = row.group else { return }
            host.activate(host.active)
            if point.x < nameSlot(row, chosen: true).rect.minX {
                host.favorites.toggleGroup(id)
                host.saveFavorites()
            } else {
                host.renameTarget = row.target
                if distance < 28 { present(host.groupMenu(id), event: event) }
            }
        case .location, .favorite:
            if let scope = row.scope {
                // 第二次点名称不能重载集合或清掉搜索条件。
                if nameClick == nil { host.active.showCollection(scope) }
                host.renameTarget = row.target
            } else if let url = row.url {
                if row.kind == .favorite && distance < 28 {
                    host.renameTarget = row.target
                    present(host.locationMenu(url, favorite: true), event: event)
                } else { dragStart = (url, point, row.kind) }
            }
        default: break
        }
    }

    override func mouseUp(with event: NSEvent) {
        defer { dragStart = nil; nameClick = nil }
        guard let host, let row = row(event) else { return }
        if let click = nameClick, row.target == click.target {
            let point = convert(event.locationInWindow, from: nil)
            host.renameTarget = click.target
            if nameSlot(row, chosen: true).contains(point, text: row.text) {
                click.finish(at: point, event: event, view: self, host: host)
            }
            return
        }
        guard let (url, _, kind) = dragStart, row.url == url, row.kind == kind else { return }
        if event.modifierFlags.contains(.command) { host.active.addTab(url) }
        else {
            host.active.go(url)
            host.renameTarget = row.target
        }
    }

    override func otherMouseDown(with event: NSEvent) {
        if event.buttonNumber == 2, let url = row(event)?.url { host?.active.addTab(url) }
        else { super.otherMouseDown(with: event) }
    }

    override func rightMouseDown(with event: NSEvent) {
        if let menu = menu(for: event) { present(menu, event: event) }
    }

    override func menu(for event: NSEvent) -> NSMenu? {
        guard let host, let row = row(event) else { return nil }
        host.inlineName.cancelPending()
        host.renameTarget = row.target
        if case .color(let number) = row.scope {
            let menu = NSMenu()
            host.addAliasItem(to: menu, for: .label(number))
            return menu
        }
        if row.scope == .trash { return host.trashMenu([]) }
        if let url = row.url { return host.locationMenu(url, favorite: row.kind == .favorite) }
        if let group = row.group { return host.groupMenu(group) }
        if row.kind == .pins || row.kind == .empty {
            let menu = NSMenu()
            menu.add(L("新建收藏分组"), icon: "folder.badge.plus") { [weak host] in host?.editGroup(nil) }
            return menu
        }
        return nil
    }

    override func mouseDragged(with event: NSEvent) {
        let p = convert(event.locationInWindow, from: nil)
        if let click = nameClick, hypot(p.x - click.origin.x, p.y - click.origin.y) > 4 { nameClick = nil }
        guard let (url, start, _) = dragStart else { return }
        guard hypot(p.x - start.x, p.y - start.y) > 4 else { return }
        dragStart = nil
        let data = NSPasteboardItem()
        data.setString(url.path, forType: Self.pinType)
        let item = NSDraggingItem(pasteboardWriter: data)
        item.setDraggingFrame(NSRect(x: p.x, y: p.y, width: 25, height: 25), contents: NSWorkspace.shared.icon(for: .folder))
        beginDraggingSession(with: [item], event: event, source: self)
    }

    func draggingSession(_ session: NSDraggingSession, sourceOperationMaskFor context: NSDraggingContext) -> NSDragOperation {
        context == .withinApplication ? .move : []
    }

    override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation { draggingUpdated(sender) }
    override func draggingUpdated(_ sender: NSDraggingInfo) -> NSDragOperation {
        let index = hit(convert(sender.draggingLocation, from: nil))
        highlighted = index.flatMap { rows[$0].acceptsPin ? $0 : nil }
        needsDisplay = true
        guard highlighted != nil else { return [] }
        return sender.draggingSource is FavoriteList ? .move : .copy
    }

    override func draggingExited(_ sender: NSDraggingInfo?) { highlighted = nil; needsDisplay = true }

    override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
        defer { highlighted = nil; needsDisplay = true }
        guard let i = highlighted, rows.indices.contains(i), let host else { return false }
        let row = rows[i]
        let urls: [URL]
        if sender.draggingSource is FavoriteList, let path = sender.draggingPasteboard.string(forType: Self.pinType) {
            urls = [URL(fileURLWithPath: path, isDirectory: true)]
        } else {
            urls = Clipboard.urls(sender.draggingPasteboard).filter { url in
                guard let values = try? url.resourceValues(forKeys: [.isDirectoryKey, .isPackageKey]) else { return false }
                return values.isDirectory == true && values.isPackage != true
            }
        }
        guard !urls.isEmpty else { host.announce(L("请拖入文件夹")); return false }
        var before = row.url
        if let target = row.url, convert(sender.draggingLocation, from: nil).y > row.rect.midY {
            let siblings = host.favorites.links.filter { $0.group == row.group }
            if let idx = siblings.firstIndex(where: { $0.url.path == target.path }) {
                before = siblings.dropFirst(idx + 1).first?.url
            }
        }
        folded.remove(L("收藏夹"))
        for url in urls { host.favorites.place(url, group: row.group, before: before) }
        host.saveFavorites()
        return true
    }
}
