import AppKit

/// 画布将点击、拖放和右键统一映射到相同的几何区域。列表间隙和尾部空白都能双击向上。
final class FileCanvas: Surface, NSDraggingSource {
    weak var board: FileBoard?
    private var dragOrigin: NSPoint?
    private var delayedSelection: Int?
    // 等到松开鼠标再判断，支持从已选中的文字直接拖动文件。
    private var renameCandidate: URL?
    private var waiting: DispatchWorkItem?
    private var hoverURL: URL?
    private var hoverPosition: NSPoint?
    private var draggedURLs: [URL] = []

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        registerForDraggedTypes([.fileURL])
        setAccessibilityElement(true)
        setAccessibilityRole(.list)
    }
    required init?(coder: NSCoder) { fatalError("仅使用代码创建") }

    override func selectAll(_ sender: Any?) { board?.selectAll() }

    override func draw(_ dirtyRect: NSRect) {
        guard let board else { return }
        let active = board.pane?.windowHost?.hasFileFocus(board) == true
        if board.hasDraft { board.pane?.windowHost?.inlineName.paintDraft(in: board) }
        else if board.items.isEmpty {
            let message = board.pane?.emptyMessage(for: board) ?? L("文件夹为空")
            message.paint(bounds.insetBy(dx: 12, dy: 0), color: .secondaryLabelColor, align: .center)
            return
        }
        for i in board.visibleIndices(dirtyRect) {
            let frame = board.cell(i)
            let entry = board.items[i]
            if board.dropIndex == i { frame.paint(Palette.accent.withAlphaComponent(0.23), radius: 6) }
            else if !board.hasDraft && board.selected.contains(i) {
                frame.paint(active ? Palette.selected : Palette.inactive, radius: 6)
            }
            let grid = board.mode == .grid
            let image = Thumbnails.shared.image(for: entry, large: grid) { [weak self] in
                self?.setNeedsDisplay(frame)
            }
            if grid {
                let slot = board.iconRect(frame)
                if Thumbnails.shared.isPhoto(entry) {
                    drawPhotograph(image, in: slot)
                } else { drawIcon(image, in: slot) }
                if board.pane?.windowHost?.inlineName.paintEditor(for: entry, in: board) != true {
                    entry.name.paint(board.nameRect(frame), font: board.nameFont, align: .center, highlight: quickText)
                }
                paintTag(entry, x: frame.maxX - 10, y: frame.minY + 10)
            } else {
                drawRow(entry, frame, image, board)
            }
        }
    }

    /// 缩略图统一中心裁切，简介与快速查看仍保持原始比例。仅在画布上裁切，不改动源图。
    private func drawPhotograph(_ image: NSImage, in slot: NSRect) {
        guard image.size.width > 0, image.size.height > 0, slot.width > 0, slot.height > 0 else { return }
        NSGraphicsContext.saveGraphicsState()
        NSBezierPath(roundedRect: slot, xRadius: 6, yRadius: 6).addClip()
        let ratio = max(slot.width / image.size.width, slot.height / image.size.height)
        let w = image.size.width * ratio, h = image.size.height * ratio
        let target = NSRect(x: slot.midX - w / 2, y: slot.midY - h / 2, width: w, height: h)
        image.draw(in: target, from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true, hints: nil)
        NSGraphicsContext.restoreGraphicsState()
    }

    private func paintTag(_ entry: Entry, x: CGFloat, y: CGFloat) {
        guard entry.tag > 0, entry.tag < Palette.tags.count else { return }
        NSRect(x: x - 4, y: y - 4, width: 8, height: 8).paint(Palette.tags[entry.tag], radius: 4)
    }

    // 分栏的上级目录、拖放悬停时临时展开的目录不属于快速筛选结果。
    private var quickText: String {
        guard let board, let pane = board.pane, board === pane.board, !pane.hasSpring(on: board) else { return "" }
        return pane.tab.quickFilter?.text ?? ""
    }

    private func drawRow(_ entry: Entry, _ frame: NSRect, _ image: NSImage, _ board: FileBoard) {
        let column = board.mode == .columns
        let iconRect = board.iconRect(frame)
        drawIcon(image, in: iconRect)
        if entry.symbolic {
            "↗".paint(iconRect.offsetBy(dx: -3, dy: 6), font: .boldSystemFont(ofSize: 11), color: .secondaryLabelColor)
        }
        let slot = board.nameRect(frame)
        let nameEnd = slot.maxX + 9
        if board.pane?.windowHost?.inlineName.paintEditor(for: entry, in: board) != true {
            entry.name.paint(slot, font: board.nameFont, highlight: quickText)
        }
        if board.showsParent {
            let parent = Directory.parentTitle(entry.url, inside: board.pane?.tab.scope == nil ? board.location : nil)
            parent.paint(NSRect(x: slot.minX, y: frame.maxY - 16, width: slot.width, height: 15),
                         font: .systemFont(ofSize: 10.5), color: .secondaryLabelColor)
        }
        paintTag(entry, x: nameEnd, y: frame.midY)
        if column {
            if entry.folder {
                "›".paint(NSRect(x: frame.maxX - 13, y: frame.minY, width: 12, height: frame.height),
                          font: .systemFont(ofSize: 17), color: .secondaryLabelColor)
            }
            return
        }
        let columns = ListColumns(width: board.width)
        let font = NSFont.systemFont(ofSize: 12)
        if columns.modified < columns.size {
            let age = entry.age()
            let tinted = board.pane?.windowHost?.ageColors == true
            let color = tinted ? Palette.folderAge[age.band] : .secondaryLabelColor
            let x = columns.modified + (columns.size - columns.modified < 110 ? 4 : 10)
            let padding: CGFloat = tinted ? 6 : 0
            let width = min(columns.size - x - 4, ceil((age.text as NSString).size(withAttributes: [.font: font]).width) + 2 * padding)
            let badge = NSRect(x: x, y: frame.midY - 10, width: width, height: 20)
            if tinted { badge.paint(color.withAlphaComponent(0.12), radius: 5) }
            age.text.paint(badge.insetBy(dx: padding, dy: 0), font: font, color: color)
        }
        if columns.size < board.width {
            let size = board.isMeasuring(entry) ? "…" : entry.sizeText
            size.paint(NSRect(x: columns.size, y: frame.minY, width: frame.maxX - columns.size - 9, height: frame.height),
                       font: font, color: .secondaryLabelColor, align: .right)
        }
    }

    override func mouseDown(with event: NSEvent) {
        guard let board, let pane = board.pane else { return }
        let alreadyActive = pane.windowHost?.hasFileFocus(board) == true
        pane.windowHost?.inlineName.cancelPending()
        renameCandidate = nil
        pane.activate()
        let point = convert(event.locationInWindow, from: nil)
        let index = board.index(point)
        dragOrigin = nil
        delayedSelection = nil
        guard let index else {
            if event.clickCount == 2 { pane.up() }
            else { board.select(nil) }
            return
        }
        let entry = board.items[index]
        if event.clickCount == 2 {
            pane.open(entry)
            return
        }
        // 自动高亮的更高层目录仍可单击导航。右键或主动选过的名称允许慢点编辑。
        if alreadyActive && event.clickCount == 1 && !pane.inTrash && !pane.reading &&
            event.modifierFlags.intersection([.command, .shift, .option, .control]).isEmpty &&
            board.selected.count == 1 && board.selected.contains(index) && board.hitsName(point, at: index) &&
            (!board.highlightsPath || entry.url.path == pane.tab.location.path) {
            renameCandidate = entry.url
        }
        dragOrigin = point
        let modifiers = event.modifierFlags.intersection([.command, .shift])
        if modifiers.isEmpty && board.selected.contains(index) && board.selected.count > 1 {
            // 等到 mouseUp 才收缩多选，按住并拖动时传递整个选择。
            delayedSelection = index
        } else { board.select(index, modifiers: modifiers) }
    }

    override func mouseUp(with event: NSEvent) {
        defer { dragOrigin = nil; delayedSelection = nil; renameCandidate = nil }
        guard let origin = dragOrigin, let board, let pane = board.pane else { return }
        if let delayedSelection { board.select(delayedSelection) }
        let point = convert(event.locationInWindow, from: nil)
        if let file = renameCandidate, let index = board.index(point), board.items[index].url == file,
           board.hitsName(point, at: index), hypot(point.x - origin.x, point.y - origin.y) <= 4,
           event.modifierFlags.intersection([.command, .shift, .option, .control]).isEmpty {
            pane.windowHost?.inlineName.schedule(file, on: board)
            return
        }
        guard board.mode == .columns, board.selected.count == 1, let entry = board.selectedItem,
              event.modifierFlags.intersection([.shift, .command]).isEmpty else { return }
        if pane.inTrash { return }
        if entry.folder {
            pane.go(entry.url)
            // 进入目录后该项目会移到上级列。只跟随这次明确的单击，不跟随地址栏等自动导航。
            pane.windowHost?.renameTarget = .column(board, entry.url, entered: true)
        }
        else if board.ancestor { pane.go(board.location, selecting: entry.url) }
    }

    override func rightMouseDown(with event: NSEvent) {
        if let menu = menu(for: event) { present(menu, event: event) }
    }

    override func menu(for event: NSEvent) -> NSMenu? {
        guard let board, let pane = board.pane else { return nil }
        pane.windowHost?.inlineName.cancelPending()
        pane.activate()
        let index = board.index(convert(event.locationInWindow, from: nil))
        // 右键已有单选也要接管键盘目标。多选中右键保留整组，禁止按 F2 误改其中一项。
        if let index, board.selected.contains(index), board.selected.count > 1 { pane.selectionChanged(board) }
        else { board.select(index) }
        return pane.windowHost?.itemMenu(board.selectedURLs, in: board.location)
    }

    override func otherMouseDown(with event: NSEvent) {
        if event.buttonNumber == 2, let board, board.pane?.inTrash != true,
           let i = board.index(convert(event.locationInWindow, from: nil)), board.items[i].folder {
            board.pane?.addTab(board.items[i].url)
        } else { super.otherMouseDown(with: event) }
    }

    // 对 Finder 和其他应用只提供文件 URL。Twinly 内部拖放默认复制，按 Shift 明确移动。
    override func mouseDragged(with event: NSEvent) {
        guard let board, board.pane?.inTrash != true, let origin = dragOrigin else { return }
        let p = convert(event.locationInWindow, from: nil)
        guard hypot(p.x - origin.x, p.y - origin.y) > 4 else { return }
        dragOrigin = nil
        delayedSelection = nil
        renameCandidate = nil
        board.pane?.windowHost?.inlineName.cancelPending()
        let dragging = board.selectedURLs.enumerated().map { i, url -> NSDraggingItem in
            let item = NSDraggingItem(pasteboardWriter: url as NSURL)
            let shift = CGFloat(min(4, i)) * 3
            item.setDraggingFrame(NSRect(x: p.x + shift, y: p.y + shift, width: 30, height: 30),
                                  contents: NSWorkspace.shared.icon(forFile: url.path))
            return item
        }
        if !dragging.isEmpty { beginDraggingSession(with: dragging, event: event, source: self) }
    }

    func draggingSession(_ session: NSDraggingSession, sourceOperationMaskFor context: NSDraggingContext) -> NSDragOperation {
        context == .withinApplication ? [.copy, .move] : [.copy]
    }

    func ignoreModifierKeys(for session: NSDraggingSession) -> Bool { true }

    private func dragOperation(_ sender: NSDraggingInfo) -> NSDragOperation {
        if draggedURLs.isEmpty { return [] }
        if NSEvent.modifierFlags.contains(.shift), sender.draggingSourceOperationMask.contains(.move) { return .move }
        return sender.draggingSourceOperationMask.contains(.copy) ? .copy : []
    }

    override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation {
        draggedURLs = Clipboard.urls(sender.draggingPasteboard)
        return draggingUpdated(sender)
    }

    private func target(_ sender: NSDraggingInfo) -> Int? {
        guard let board else { return nil }
        let windowPoint = sender.draggingLocation
        if let p = hoverPosition, hypot(windowPoint.x - p.x, windowPoint.y - p.y) < 6 { return nil }
        hoverPosition = nil
        let local = convert(windowPoint, from: nil)
        guard let i = board.index(local), board.items[i].folder else { return nil }
        return i
    }

    override func draggingUpdated(_ sender: NSDraggingInfo) -> NSDragOperation {
        guard let board, board.pane?.canWriteHere == true, !draggedURLs.isEmpty else { return [] }
        let index = target(sender)
        board.dropIndex = index
        let next = index.map { board.items[$0].url }
        if next != hoverURL {
            waiting?.cancel()
            board.pane?.cancelPendingSpring()
            hoverURL = next
            if let next, !draggedURLs.contains(where: { next.path == $0.path || next.path.hasPrefix($0.path + "/") }) {
                let point = sender.draggingLocation
                let task = DispatchWorkItem { [weak self] in
                    guard let self, self.hoverURL == next, !self.draggedURLs.isEmpty else { return }
                    self.board?.pane?.springOpen(next, on: board) { [weak self] in
                        self?.hoverURL = nil
                        self?.hoverPosition = point
                    }
                }
                waiting = task
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.65, execute: task)
            }
        }
        return dragOperation(sender)
    }

    override func draggingExited(_ sender: NSDraggingInfo?) { endHover() }
    override func draggingEnded(_ sender: NSDraggingInfo) { endHover() }

    private func endHover() {
        waiting?.cancel()
        waiting = nil
        hoverURL = nil
        hoverPosition = nil
        draggedURLs.removeAll()
        board?.dropIndex = nil
        if let board { board.pane?.cancelSpring(on: board) }
    }

    override func prepareForDragOperation(_ sender: NSDraggingInfo) -> Bool { board?.pane?.canWriteHere == true && !dragOperation(sender).isEmpty }

    override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
        guard let board, let pane = board.pane, pane.canWriteHere, !draggedURLs.isEmpty else { return false }
        let dest = target(sender).map { board.items[$0].url } ?? board.location
        let urls = draggedURLs
        let moving = dragOperation(sender) == .move
        let entered = pane.hasSpring(on: board)
        endHover()
        pane.activate()
        pane.windowHost?.run(.transfer(urls, to: dest, move: moving)) { [weak pane] result in
            if entered && !result.produced.isEmpty { pane?.go(dest, selecting: result.produced.first) }
        }
        return true
    }
}
