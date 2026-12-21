import AppKit
import UniformTypeIdentifiers

extension FileBoard {
    // 文字绘制、鼠标命中和编辑框使用同一块区域。标题下方的路径、日期和标签圆点均不启动重命名。
    var nameFont: NSFont {
        .systemFont(ofSize: mode == .grid ? 12 : (mode == .columns ? 12.5 : 13.5))
    }

    var showsParent: Bool {
        pane?.combinedResults == true && !ancestor && !compact && mode == .list
    }

    func nameRect(_ cell: NSRect) -> NSRect {
        if mode == .grid {
            return NSRect(x: cell.minX + 3, y: cell.maxY - 23, width: max(0, cell.width - 6), height: 22)
        }
        let column = mode == .columns
        let start = cell.minX + (column || compact ? 38 : 43)
        let end = column || width < 310 ? cell.maxX - 17 : floor(width * 0.56) - 9
        return NSRect(x: start, y: cell.minY, width: max(0, end - start - 9),
                      height: cell.height - (showsParent ? 14 : 0))
    }

    /// 留一点点击余量，但不要把文件名右侧整片空白都当作文字。
    func hitsName(_ point: NSPoint, at index: Int) -> Bool {
        guard items.indices.contains(index) else { return false }
        let slot = nameRect(cell(index))
        let natural = ceil((items[index].name as NSString).size(withAttributes: [.font: nameFont]).width)
        let length = min(slot.width, natural + 6)
        let left = mode == .grid ? slot.midX - length / 2 : slot.minX
        return NSRect(x: left, y: slot.midY - 11, width: length, height: 22).contains(point)
    }
}

/// 一个窗口最多有一个待判定的慢点或一个编辑框。通过真实文件路径和文件身份绑定目标，
/// 不把行号当成文件身份。编辑期间外部目录变动先排队，提交前再次检查原件是否还在。
@MainActor
final class InlineRename: NSObject, NSTextFieldDelegate {
    let field = NSTextField()
    private(set) weak var board: FileBoard?
    private(set) var original: URL?
    private(set) var invalid = false
    private var identity: Identity?
    private(set) var draft: NewItem?
    private var previousOffset: CGFloat = 0
    private var pending: DispatchWorkItem?
    private var revision = 0

    override init() {
        super.init()
        field.isBezeled = false
        field.isBordered = false
        field.drawsBackground = true
        field.backgroundColor = .textBackgroundColor
        field.textColor = .textColor
        field.focusRingType = .none
        field.isEditable = true
        field.isSelectable = true
        field.cell?.usesSingleLineMode = true
        field.cell?.isScrollable = true
        field.setAccessibilityLabel("重命名")
        field.toolTip = "回车确认，Esc 取消"
    }

    /// NSTextView 使用 UTF-16 范围。保留最后一个扩展名，点开头的无扩展名文件和带点的文件夹全选。
    static func initialSelection(_ name: String, folder: Bool) -> NSRange {
        var end = name.endIndex
        if !folder, let dot = name.lastIndex(of: "."), dot != name.startIndex, name.index(after: dot) != name.endIndex {
            end = dot
        }
        return NSRange(name.startIndex..<end, in: name)
    }

    func cancelPending() {
        revision += 1
        pending?.cancel()
        pending = nil
    }

    /// 系统把双击的第一次按下也报告为单击。等双击窗口过去才进入编辑，第二次快速按下、
    /// 键盘导航、滚动或拖动都会打断等待。这样在已经选中的文件上快速双击依然可以打开。
    func schedule(_ file: URL, on target: FileBoard) {
        cancelPending()
        guard let pane = target.pane, pane.isActive, !pane.reading, !pane.inTrash, board == nil else { return }
        let token = revision, version = pane.listingVersion
        let offset = target.scroll.contentView.bounds.origin
        let work = DispatchWorkItem { [weak self, weak target, weak pane] in
            guard let self, self.revision == token, let target, let pane, target.pane === pane,
                  pane.listingVersion == version, pane.isActive, target.scroll.contentView.bounds.origin == offset,
                  pane.windowHost?.isolated == true || target.window?.isKeyWindow == true else { return }
            self.begin(file, on: target)
        }
        pending = work
        DispatchQueue.main.asyncAfter(deadline: .now() + NSEvent.doubleClickInterval, execute: work)
    }

    func begin(_ file: URL, on target: FileBoard) {
        cancelPending()
        guard let pane = target.pane, let host = pane.windowHost, host.active === pane,
              let window = target.window, window.attachedSheet == nil, !target.isHidden, !pane.isHidden,
              !pane.inTrash, !pane.reading, pane.spring == nil, !host.running,
              target.selected.count == 1, let index = target.selected.first, target.items.indices.contains(index),
              target.items[index].url.path == file.path else { return }
        if board != nil { return }
        guard let id = Identity(file) else { host.announce("项目已移走或无法访问"); return }
        pane.stopFinding()
        target.reveal(index)
        original = file
        identity = id
        start(on: target, window: window, name: file.lastPathComponent, folder: target.items[index].folder)
    }

    /// 新建草稿只占一个显示位置。它不进入目录清单或选择集，不能被拖走、复制或删除。
    func beginCreation(_ item: NewItem, name: String, on target: FileBoard) {
        cancelPending()
        guard board == nil, let window = target.window else { return }
        target.pane?.stopFinding()
        previousOffset = target.scroll.contentView.bounds.minY
        draft = item
        start(on: target, window: window, name: name, folder: item.folder)
    }

    private func start(on target: FileBoard, window: NSWindow, name: String, folder: Bool) {
        board = target
        if draft != nil {
            target.resizeDocument()
            target.canvas.scrollToVisible(target.cell(target.items.count))
        }
        invalid = false
        field.setAccessibilityLabel(draft?.action ?? "重命名")
        field.stringValue = name
        field.font = target.nameFont
        field.alignment = target.mode == .grid ? .center : .left
        target.canvas.addSubview(field)
        layout(in: target)
        // NSTextField 通过窗口共享的 NSTextView 编辑。切换焦点后再次调用 selectText
        // 可能先结束前一次文本会话。只在没有编辑器时补选一次，完成初始化后才接收结束通知。
        window.makeFirstResponder(field)
        if field.currentEditor() == nil { field.selectText(nil) }
        if let editor = field.currentEditor() as? NSTextView {
            editor.setSelectedRange(Self.initialSelection(name, folder: folder))
        }
        field.delegate = self
        target.canvas.needsDisplay = true
    }

    func layout(in target: FileBoard) {
        guard target === board else { return }
        let index: Int
        if draft != nil { index = target.items.count }
        else if let selected = target.selected.first, target.items.indices.contains(selected) { index = selected }
        else { return }
        let slot = target.nameRect(target.cell(index))
        let height = ceil(target.nameFont.ascender - target.nameFont.descender + target.nameFont.leading) + 2
        field.place(slot.minX - 1, slot.midY - height / 2, max(24, slot.width + 2), height)
        target.canvas.needsDisplay = true
    }

    /// 由父画布绘制焦点边框，不遮住图标和相邻项目。输入内容、光标和输入法候选由系统文本框管理。
    func paintEditor(for item: Entry, in target: FileBoard) -> Bool {
        guard target === board, item.url.path == original?.path else { return false }
        paintBorder()
        return true
    }

    func paintDraft(in target: FileBoard) {
        guard target === board, let draft else { return }
        let cell = target.cell(target.items.count)
        cell.paint(Palette.selected, radius: 6)
        let type = draft.template.flatMap { UTType(filenameExtension: $0.ext) }
        let icon = NSWorkspace.shared.icon(for: draft.folder ? .folder : (type ?? .data))
        let side: CGFloat = target.mode == .columns || target.compact ? 20 : 25
        let rect = target.mode == .grid
            ? NSRect(x: cell.minX + 4, y: cell.minY + 4, width: cell.width - 8, height: cell.height - 29)
            : NSRect(x: cell.minX + 9, y: cell.midY - side / 2, width: side, height: side)
        drawIcon(icon, in: rect)
        paintBorder()
    }

    private func paintBorder() {
        field.frame.insetBy(dx: -3, dy: -2).paint(invalid ? .systemRed : Palette.accent, radius: 4)
        field.frame.insetBy(dx: -1.5, dy: -0.5).paint(.textBackgroundColor, radius: 3)
    }

    func controlTextDidChange(_ obj: Notification) {
        if invalid { invalid = false; board?.canvas.needsDisplay = true }
    }

    func control(_ control: NSControl, textView: NSTextView, doCommandBy command: Selector) -> Bool {
        // 组合输入时的回车或 Esc 先由输入法处理，不能提前改名或退出。
        guard !textView.hasMarkedText() else { return false }
        switch command {
        case #selector(NSResponder.cancelOperation(_:)):
            cancel()
        case #selector(NSResponder.insertNewline(_:)), #selector(NSResponder.insertTab(_:)),
             #selector(NSResponder.insertBacktab(_:)):
            commit(textView.string)
        default: return false
        }
        return true
    }

    func controlTextDidEndEditing(_ obj: Notification) {
        guard board != nil, let sender = obj.object as? NSTextField, sender === field else { return }
        commit(field.stringValue, refocus: false)
    }

    func cancel(refocus: Bool = true) {
        cancelPending()
        close(refocus: refocus)
    }

    /// 失焦时不从新控件抢回键盘。键入无效名称按回车时保留输入，提示错误后可以继续修改。
    func commit(_ name: String, refocus: Bool = true) {
        guard let target = board, let host = target.pane?.windowHost else { return }
        do {
            if let draft {
                guard !host.running, target.pane?.canWriteHere == true else { throw FileIssue("当前目录暂不可用") }
                _ = try draft.destination(name)
                close(refocus: refocus)
                host.create(draft, named: name)
                return
            }
            guard let file = original, let id = identity else { return }
            if name == file.lastPathComponent { close(refocus: refocus); return }
            let destination = try FileJob.child(name, under: file.deletingLastPathComponent(), directory: file.hasDirectoryPath)
            guard target.selected.count == 1, target.selectedItem?.url.path == file.path,
                  Identity(file) == id else { throw FileIssue("原项目已移走或被替换，未重命名") }
            guard !host.running else { throw FileIssue("请等当前文件操作完成") }
            guard Identity(destination) == nil else { throw FileIssue("名称已被占用，请换一个名称") }
            close(refocus: refocus)
            host.run(.rename(file, name, expected: id))
        } catch {
            host.announce(error.localizedDescription)
            if refocus {
                invalid = true
                target.canvas.needsDisplay = true
            } else { close(refocus: false) }
        }
    }

    private func close(refocus: Bool) {
        guard let target = board else { return }
        // abortEditing 和切换第一响应者可能同步触发结束通知。先解除绑定，确保每次只提交一次。
        board = nil
        original = nil
        identity = nil
        invalid = false
        field.delegate = nil
        if field.currentEditor() != nil { _ = field.abortEditing() }
        field.removeFromSuperview()
        if draft != nil {
            draft = nil
            target.resizeDocument()
            target.scrollTo(previousOffset)
        }
        if refocus { target.window?.makeFirstResponder(target.canvas) }
        target.canvas.needsDisplay = true
        target.pane?.resumeAfterRename()
    }
}
