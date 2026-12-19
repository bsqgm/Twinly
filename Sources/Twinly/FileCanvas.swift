import AppKit

/// 画布将点击、拖放和右键统一映射到相同的几何区域。列表间隙和尾部空白都能双击向上。
final class FileCanvas: Surface, NSDraggingSource {
    weak var board: FileBoard?
    private var dragOrigin: NSPoint?
    private var delayedSelection: Int?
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
        let active = board.pane?.isActive == true
        if board.items.isEmpty {
            let message = board.pane?.emptyMessage(for: board) ?? "文件夹为空"
            message.paint(bounds.insetBy(dx: 12, dy: 0), color: .secondaryLabelColor, align: .center)
            return
        }
        for i in board.visibleIndices(dirtyRect) {
            let frame = board.cell(i)
            let entry = board.items[i]
            if board.dropIndex == i { frame.paint(Palette.accent.withAlphaComponent(0.23), radius: 6) }
            else if board.selected.contains(i) {
                frame.paint(active ? Palette.selected : Palette.inactive, radius: 6)
            }
            let grid = board.mode == .grid
            let image = Thumbnails.shared.image(for: entry, large: grid) { [weak self] in
                self?.setNeedsDisplay(frame)
            }
            if grid {
                let slot = NSRect(x: frame.minX + 4, y: frame.minY + 4, width: frame.width - 8, height: frame.height - 29)
                if Thumbnails.shared.isPhoto(entry) {
                    drawPhotograph(image, in: slot)
                } else { drawIcon(image, in: slot) }
                entry.name.paint(NSRect(x: frame.minX + 3, y: frame.maxY - 23, width: frame.width - 6, height: 22),
                                 font: .systemFont(ofSize: 12), align: .center)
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

    private func drawRow(_ entry: Entry, _ frame: NSRect, _ image: NSImage, _ board: FileBoard) {
        let column = board.mode == .columns
        let side: CGFloat = column || board.compact ? 20 : 25
        let iconRect = NSRect(x: frame.minX + 9, y: frame.midY - side / 2, width: side, height: side)
        drawIcon(image, in: iconRect)
        if entry.symbolic {
            "↗".paint(iconRect.offsetBy(dx: -3, dy: 6), font: .boldSystemFont(ofSize: 11), color: .secondaryLabelColor)
        }
        let start = iconRect.maxX + 9
        let badges = column || board.width < 310
        let nameEnd = badges ? frame.maxX - 17 : floor(board.width * 0.56) - 9
        let showPath = board.pane?.combinedResults == true && !board.ancestor && !board.compact && board.mode != .columns
        let titleHeight = showPath ? frame.height - 14 : frame.height
        entry.name.paint(NSRect(x: start, y: frame.minY, width: nameEnd - start - 9, height: titleHeight),
                         font: .systemFont(ofSize: column ? 12.5 : 13.5))
        if showPath {
            let parent = Directory.parentTitle(entry.url, inside: board.pane?.tab.scope == nil ? board.location : nil)
            parent.paint(NSRect(x: start, y: frame.maxY - 16, width: nameEnd - start - 9, height: 15),
                         font: .systemFont(ofSize: 10.5), color: .secondaryLabelColor)
        }
        paintTag(entry, x: nameEnd, y: frame.midY)
        if badges {
            if column && entry.folder {
                "›".paint(NSRect(x: frame.maxX - 13, y: frame.minY, width: 12, height: frame.height),
                          font: .systemFont(ofSize: 17), color: .secondaryLabelColor)
            }
            return
        }
        let age = entry.age()
        let color = board.pane?.windowHost?.ageColors == true ? Palette.folderAge[age.band] : .secondaryLabelColor
        let x = floor(board.width * 0.56) + 10
        let showSize = board.width >= 405
        let end = showSize ? board.width * 0.82 : frame.maxX
        NSRect(x: x, y: frame.midY - 6, width: 3, height: 12).paint(color.withAlphaComponent(0.76), radius: 1.5)
        age.text.paint(NSRect(x: x + 9, y: frame.minY, width: end - x - 13, height: frame.height),
                       font: .systemFont(ofSize: 12), color: color)
        if showSize {
            entry.sizeText.paint(NSRect(x: end, y: frame.minY, width: frame.maxX - end - 9, height: frame.height),
                                 font: .systemFont(ofSize: 12), color: .secondaryLabelColor, align: .right)
        }
    }

    override func mouseDown(with event: NSEvent) {
        guard let board, let pane = board.pane else { return }
        pane.activate()
        let point = convert(event.locationInWindow, from: nil)
        let index = board.index(point)
        dragOrigin = nil
        delayedSelection = nil
        guard let index else {
            if event.clickCount == 2 { pane.up() }
            else if !board.ancestor { board.select(nil) }
            return
        }
        let entry = board.items[index]
        if event.clickCount == 2 {
            pane.open(entry)
            return
        }
        dragOrigin = point
        let modifiers = event.modifierFlags.intersection([.command, .shift])
        if modifiers.isEmpty && board.selected.contains(index) && board.selected.count > 1 {
            // 等到 mouseUp 才收缩多选，按住并拖动时传递整个选择。
            delayedSelection = index
        } else { board.select(index, modifiers: modifiers) }
    }

    override func mouseUp(with event: NSEvent) {
        defer { dragOrigin = nil; delayedSelection = nil }
        guard dragOrigin != nil, let board, let pane = board.pane else { return }
        if let delayedSelection { board.select(delayedSelection) }
        guard board.mode == .columns, board.selected.count == 1, let entry = board.selectedItem,
              event.modifierFlags.intersection([.shift, .command]).isEmpty else { return }
        if pane.inTrash { return }
        if entry.folder { pane.go(entry.url) }
        else if board.ancestor { pane.go(board.location, selecting: entry.url) }
    }

    override func rightMouseDown(with event: NSEvent) {
        guard let board, let pane = board.pane else { return }
        pane.activate()
        let index = board.index(convert(event.locationInWindow, from: nil))
        if let index {
            if !board.selected.contains(index) { board.select(index) }
        } else { board.select(nil) }
        if let menu = pane.windowHost?.itemMenu(board.selectedURLs, in: board.location) {
            present(menu, event: event)
        }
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
