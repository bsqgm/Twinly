import AppKit

/// 表头、行内文字和重命名编辑框共享分界线。窄栏优先给大小留位，再决定能否同时显示日期。
struct ListColumns {
    let modified: CGFloat
    let size: CGFloat

    init(width: CGFloat) {
        size = width >= 225 ? min(floor(width * 0.82), width - 82) : width
        modified = width >= 310 ? min(floor(width * 0.56), size - 96) : size
    }
}

/// 三个列头共用同一套按钮，标题和两个方向各自拥有焦点、提示和点击区域。
final class SortHeader: Surface {
    weak var pane: BrowserPane?
    let key: Order
    let up = ToolButton("chevron.up", L("升序"), size: 10)
    let down = ToolButton("chevron.down", L("降序"), size: 10)
    private var lastOrder: Order?
    private var lastAscending = false
    private let label = NSButton(title: "", target: nil, action: nil)

    init(_ order: Order) {
        key = order
        super.init(frame: .zero)
        install(label, up, down)
        label.isBordered = false
        label.cell?.lineBreakMode = .byTruncatingTail
        label.bezelStyle = .regularSquare
        label.title = order.title
        label.alignment = .left
        label.font = .systemFont(ofSize: 11.5, weight: .medium)
        label.target = self
        label.action = #selector(toggleOrder)
        label.toolTip = L("按{0}排序", order.title)
        up.primaryColor = .secondaryLabelColor
        down.primaryColor = .secondaryLabelColor
        up.invoke = { [weak self] in self?.choose(true) }
        down.invoke = { [weak self] in self?.choose(false) }
    }

    required init?(coder: NSCoder) { fatalError("仅使用代码创建") }

    @objc private func toggleOrder() { pane?.sort(key) }

    private func choose(_ ascending: Bool) { pane?.sort(key, ascending: ascending) }

    func refresh(_ tab: BrowserTab) {
        let current = tab.order == key
        // 不在每次调整窗口时重设富文本标题，以免触发重复布局。
        guard lastOrder != tab.order || lastAscending != tab.ascending else { return }
        lastOrder = tab.order
        lastAscending = tab.ascending
        let color: NSColor = current ? Palette.accent : .secondaryLabelColor
        label.attributedTitle = NSAttributedString(string: key.title, attributes: [
            .font: NSFont.systemFont(ofSize: 11.5, weight: .medium), .foregroundColor: color
        ])
        up.selected = current && tab.ascending
        down.selected = current && !tab.ascending
        for button in [up, down] {
            let direction = button === up ? L("升序") : L("降序")
            let detail = key == .modified ? (button === up ? L("（最早在前）") : L("（最新在前）")) : ""
            button.toolTip = key.title + " · " + direction + detail
            button.setAccessibilityLabel(key.title + " " + direction + (button.selected ? L("，当前排序") : ""))
        }
    }

    override func layout() {
        super.layout()
        // 窄列先缩小间距和箭头，给“修改时间”保留完整文字宽度。
        let padding: CGFloat = bounds.width < 110 ? 4 : 10
        let arrow: CGFloat = bounds.width < 110 ? 17 : 20
        let natural = ceil(label.attributedTitle.size().width) + 6
        let titleWidth = min(max(0, bounds.width - 2 * (padding + arrow)), natural)
        let x = key == .size ? max(padding, bounds.width - padding - titleWidth - 2 * arrow) : padding
        label.place(x, 2, titleWidth, 25)
        up.place(x + titleWidth, 3, arrow, 22)
        down.place(up.frame.maxX, 3, arrow, 22)
    }

    override func draw(_ dirtyRect: NSRect) {
        if key != .name { NSRect(x: 0, y: 6, width: 1, height: 16).paint(Palette.line) }
    }

    override func mouseDown(with event: NSEvent) { toggleOrder() }
}

extension BrowserPane: NSTextFieldDelegate {
    private var quickY: CGFloat { Palette.tabs + Palette.address }
    private var headingY: CGFloat { quickY + (seek.isHidden ? 0 : 34) }
    private var contentY: CGFloat { headingY + (tab.view == .list ? 29 : 0) }
    private var footerY: CGFloat { bounds.height - Palette.bottom }
    private var sliderWidth: CGFloat { bounds.width < 360 ? 68 : 100 }

    /// 先为缩略图滑杆和取消按钮留出实际宽度，再按可用空间选择文案。
    /// 优先保留合计和可用容量，避免在小窗口中把数字截断。
    func footerText(width: CGFloat) -> String {
        let n = board.items.count
        let selected = board.selected.count
        let count = (tab.filter.enabled ? (tab.filter.deep ? L("含子目录 · ") : L("已筛选 · ")) : "") + L("{0} 个项目", n)
        let choices: [String]
        if let spring {
            choices = [L("松开放入「{0}」 · Esc 取消", Directory.title(spring.view.location)), L("松开放入 · Esc 取消")]
        } else if selected > 0 {
            choices = [L("{0}  |  选中 {1} 项 · {2}", count, selected, board.selectedSize),
                       L("已选 {0} 项 · {1}", selected, board.selectedSize), board.selectedSize]
        } else if measuring && !stopButton.isHidden {
            let progress = L("正在统计…")
            choices = [count + "  |  " + progress, progress]
        } else if !notice.isEmpty { choices = [count + "  |  " + notice, notice] }
        else if let availableBytes {
            let disk = L("可用 ") + ByteCountFormatter.string(fromByteCount: availableBytes, countStyle: .file)
            choices = [count + "  |  " + disk, L("{0} 项 · ", n) + disk, disk]
        } else { choices = [count, L("{0} 项", n)] }
        let font = NSFont.systemFont(ofSize: 11.5)
        return choices.first { ($0 as NSString).size(withAttributes: [.font: font]).width <= width - 3 } ?? choices.last ?? count
    }

    func arrangePane() {
        let width = bounds.width
        tabs.place(0, 0, width, Palette.tabs)
        address.place(0, Palette.tabs, width, Palette.address)
        let height = max(0, footerY - contentY)
        fileArea.place(0, contentY, width, height)
        let shown = min(parents.count, max(0, Int(width / 150) - 1))
        let cellWidth = floor(width / CGFloat(shown + 1))
        var x: CGFloat = 0
        for (i, parent) in parents.enumerated() {
            parent.isHidden = i < parents.count - shown
            if !parent.isHidden {
                parent.place(x, 0, cellWidth - 1, height)
                x += cellWidth
            }
        }
        board.place(x, 0, width - x, height)
        busy.place(width - 26, footerY + 9, 16, 16)
        stopButton.place(width - 59, footerY + 4, 25, 25)
        retry.place(width / 2 - 15, contentY + height / 2 + 16, 30, 30)
        let slider = sliderWidth
        scale.place(width - slider - (stopButton.isHidden ? 12 : 65), footerY + 7, slider, 20)
        let countWidth = min(width * 0.38, max(68, matchCount.intrinsicContentSize.width + 4))
        closeQuick.place(width - 30, quickY + 6, 22, 22)
        matchCount.place(closeQuick.frame.minX - countWidth - 32, quickY + 9, countWidth, 17)
        let inputX: CGFloat = width < 320 ? 10 : 77
        seek.place(inputX, quickY + 8, matchCount.frame.minX - inputX - 4, 20)

        // 与文件画布使用同一个有效宽度，兼容始终显示滚动条的系统设置。
        var w = board.bounds.width
        if board.scroll.scrollerStyle == .legacy, let scroller = board.scroll.verticalScroller, !scroller.isHidden {
            w = max(0, w - scroller.frame.width)
        }
        let columns = ListColumns(width: w)
        let edges: [CGFloat] = [0, columns.modified, columns.size, w]
        for (i, header) in sortHeaders.enumerated() {
            header.isHidden = tab.view != .list || edges[i] == edges[i + 1]
            header.place(edges[i], headingY, edges[i + 1] - edges[i], 29)
            header.refresh(tab)
        }
    }

    func paintPane() {
        let w = bounds.width
        bounds.paint(.controlBackgroundColor)
        if !seek.isHidden {
            NSRect(x: 0, y: quickY, width: w, height: 34).paint(Palette.accent.withAlphaComponent(0.06))
            NSRect(x: 0, y: headingY - 1, width: w, height: 1).paint(Palette.line)
            if w >= 320 {
                L("快速筛选").paint(NSRect(x: 12, y: quickY, width: 60, height: 34),
                               font: .systemFont(ofSize: 12, weight: .medium), color: Palette.accent)
            }
            "Esc".paint(NSRect(x: w - 56, y: quickY, width: 23, height: 34),
                        font: .systemFont(ofSize: 11), color: .secondaryLabelColor)
        }
        if tab.view == .list {
            let heading = NSRect(x: 0, y: headingY, width: w, height: 29)
            heading.paint(Palette.inactive.withAlphaComponent(0.042))
            NSRect(x: 0, y: heading.maxY - 1, width: w, height: 1).paint(Palette.line)
        }
        NSRect(x: 0, y: footerY, width: w, height: Palette.bottom).paint(.windowBackgroundColor)
        NSRect(x: 0, y: footerY, width: w, height: 1).paint(Palette.line)
        let legend = tab.view == .list && w > 454 && windowHost?.ageColors == true && spring == nil && stopButton.isHidden && notice.isEmpty
        let space: CGFloat = !stopButton.isHidden ? (scale.isHidden ? 72 : sliderWidth + 88)
            : (tab.view == .grid ? sliderWidth + 37 : (legend ? 146 : 38))
        let textWidth = max(0, w - space)
        footerText(width: textWidth).paint(NSRect(x: 13, y: footerY, width: textWidth, height: Palette.bottom),
                                          font: .systemFont(ofSize: 11.5), color: .secondaryLabelColor)
        if legend {
            L("文件年龄").paint(NSRect(x: w - 128, y: footerY, width: 53, height: Palette.bottom),
                             font: .systemFont(ofSize: 11), color: .secondaryLabelColor)
            for (i, color) in Palette.folderAge.enumerated() {
                NSRect(x: w - 75 + CGFloat(i * 11), y: footerY + 14, width: 6, height: 6).paint(color, radius: 3)
            }
        }
    }

    /// 筛选条位于地址栏下方，不占底部统计、图标滑杆或停止读取按钮的位置。
    /// 合成拼音期间避免重写编辑器，以免后台刷新打断选词。
    func syncQuickBar(total: Int, count: Int) {
        let text = tab.quickFilter?.text ?? ""
        let hidden = text.isEmpty && !startingQuick
        seek.isHidden = hidden
        matchCount.isHidden = hidden
        closeQuick.isHidden = hidden
        if seek.currentEditor() == nil && seek.stringValue != text { seek.stringValue = text }
        matchCount.stringValue = L("{0} / {1} 项", count, total)
        needsLayout = true
        needsDisplay = true
    }

    /// 把首键原样交给系统输入法；切回已筛选的窗格时继续追加，避免覆盖旧关键词。
    func findByTyping(_ event: NSEvent) {
        guard spring == nil else { return }
        startingQuick = tab.quickFilter == nil
        if startingQuick { syncQuickBar(total: board.items.count, count: board.items.count) }
        layoutSubtreeIfNeeded()
        window?.makeFirstResponder(seek)
        if let editor = seek.currentEditor() as? NSTextView {
            editor.setSelectedRange(NSRange(location: (editor.string as NSString).length, length: 0))
            editor.keyDown(with: event)
        }
    }

    func updateQuickFilter(_ text: String) {
        guard !text.isEmpty else { stopFinding(); return }
        startingQuick = false
        if tab.quickFilter == nil {
            tab.quickFilter = .init(text: text, selection: tab.selection, offset: board.scroll.contentView.bounds.minY)
        } else { tab.quickFilter?.text = text }
        tab.scrollY = 0
        showRows(firstMatch: true)
        // 非空时由 board.select 通知选择变化；空结果也要清空工具栏和简介中的旧项目。
        if board.items.isEmpty { selectionChanged(board) }
    }

    /// 仅恢复此标签起始时的选择和偏移；FileBoard 会剔除期间已移走的路径并限制偏移。
    func stopFinding() {
        startingQuick = false
        if let snapshot = tab.quickFilter {
            tab.quickFilter = nil
            tab.selection = snapshot.selection
            tab.scrollY = snapshot.offset
        }
        if seek.currentEditor() != nil { window?.makeFirstResponder(board.canvas) }
        showRows()
        selectionChanged(board)
    }

    func controlTextDidBeginEditing(_ obj: Notification) {
        if !isActive { windowHost?.setActivePane(self) }
    }

    func controlTextDidEndEditing(_ obj: Notification) {
        if startingQuick {
            startingQuick = false
            syncQuickBar(total: board.items.count, count: board.items.count)
        }
    }

    func controlTextDidChange(_ obj: Notification) {
        guard let editor = seek.currentEditor() as? NSTextView, !editor.hasMarkedText() else { return }
        updateQuickFilter(editor.string)
    }

    func control(_ control: NSControl, textView: NSTextView, doCommandBy commandSelector: Selector) -> Bool {
        if textView.hasMarkedText() { return false }
        switch commandSelector {
        case #selector(NSResponder.cancelOperation(_:)):
            stopFinding()
        case #selector(NSResponder.insertNewline(_:)):
            guard !board.items.isEmpty else { return true }
            if board.selected.isEmpty { board.select(0) }
            activate()
            openSelected()
        case #selector(NSResponder.moveUp(_:)), #selector(NSResponder.moveDown(_:)):
            board.moveSelection(commandSelector == #selector(NSResponder.moveUp(_:)) ? -1 : 1, extend: false)
        case #selector(NSResponder.insertTab(_:)):
            guard let host = windowHost, host.dual else { return false }
            host.activate(host.other)
        default: return false
        }
        return true
    }
}
