import AppKit
import UniformTypeIdentifiers

/// 右侧简介优先展示当前枚举已经取得的属性。单选目录只统计直接子项，
/// 递归字节数须由使用者在当前标签页明确开启，避免仅选中一个目录就扫遍整块磁盘。
final class ItemInfo: Surface {
    weak var host: TwinlyWindow?
    private let close = ToolButton("xmark", L("关闭简介"), size: 12)
    private let path = ToolButton("doc.on.doc", L("复制完整路径"), size: 15)
    private let measure = ToolButton("sum", L("切换当前目录的文件夹大小统计"), size: 13)
    private let queue = OperationQueue()
    private var currentKey = ""
    private var count = ""
    private var visibleTotal = "—"
    // 使用紧凑的固定长度日期，在并排显示双栏和简介时也能看清年、月、日及时间。
    private let dateText: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "zh_CN")
        formatter.dateFormat = "yyyy/MM/dd HH:mm"
        return formatter
    }()
    private var imageHeight: CGFloat { min(160, max(75, bounds.height - 395)) }
    private var rowsY: CGFloat { 84 + imageHeight }
    private var pathY: CGFloat { rowsY + 7 * 24 + 10 }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        queue.qualityOfService = .utility
        queue.maxConcurrentOperationCount = 1
        install(close, path, measure)
        close.invoke = { [weak self] in self?.host?.toggleInfo() }
        path.invoke = { [weak self] in
            guard let host = self?.host else { return }
            if host.active.inTrash, host.active.board.selected.count == 1,
               let url = host.active.board.selectedItem?.url, let original = host.trashIndex.original(for: url) {
                host.copyPaths([original.old])
            } else { host.copyPaths() }
        }
        measure.invoke = { [weak self] in self?.host?.active.toggleMeasurement() }
    }
    required init?(coder: NSCoder) { fatalError("仅使用代码创建") }

    func refresh() {
        needsDisplay = true
        guard let host, host.infoVisible else { currentKey = ""; queue.cancelAllOperations(); return }
        let pane = host.active, item = pane.board.selectedItem
        if item == nil { visibleTotal = Entry.sum(pane.board.items) }
        path.isEnabled = item != nil || pane.tab.scope == nil
        measure.isHidden = pane.tab.scope != nil
        measure.selected = pane.tab.measureSizes
        let includeHidden = host.hiddenFiles
        guard let item, item.folder, !item.symbolic, !pane.inTrash, pane.board.selected.count == 1,
              item.contentCount == nil else {
            currentKey = ""
            count = ""
            queue.cancelAllOperations()
            return
        }
        let key = "\(item.url.path)·\(item.modified?.timeIntervalSince1970 ?? 0)·\(includeHidden)"
        guard currentKey != key else { return }
        queue.cancelAllOperations()
        currentKey = key
        count = L("正在统计…")
        queue.addOperation { [weak self] in
            let items = try? FileManager.default.contentsOfDirectory(at: item.url, includingPropertiesForKeys: nil,
                                                                     options: includeHidden ? [] : [.skipsHiddenFiles])
            let value = items.map { L("{0} 个项目", $0.count) } ?? L("不可读取")
            DispatchQueue.main.async {
                guard let self, self.currentKey == key else { return }
                self.count = value
                self.needsDisplay = true
            }
        }
    }

    override func layout() {
        super.layout()
        close.place(bounds.width - 34, 6, 26, 26)
        measure.place(bounds.width - 63, 6, 26, 26)
        path.place(bounds.width - 35, pathY - 1, 26, 26)
        needsDisplay = true
    }

    override func draw(_ dirtyRect: NSRect) {
        guard let host, host.infoVisible else { return }
        let pane = host.active
        let board = pane.board
        bounds.paint(.windowBackgroundColor)
        let width = max(1, bounds.width - 28)
        L("简介").paint(NSRect(x: 14, y: 0, width: width, height: 38), font: .boldSystemFont(ofSize: 13))
        let entry = board.selectedItem
        let multiple = board.selected.count > 1
        let url = entry?.url ?? pane.tab.location
        let slot = NSRect(x: 14, y: 41, width: width, height: imageHeight)
        slot.paint(Palette.inactive.withAlphaComponent(0.06), radius: 9)
        let icon = entry.map {
            Thumbnails.shared.image(for: $0, large: true) { [weak self] in self?.needsDisplay = true }
        } ?? NSWorkspace.shared.icon(for: .folder)
        drawIcon(icon, in: slot.insetBy(dx: 7, dy: 7))
        // 简介描述当前集合或真实目录，独立的标签页别名不替换项目名称。
        let location = pane.tab.scope.map(host.favorites.scopeTitle) ?? pane.tab.title
        let title = multiple ? L("已选 {0} 个项目", board.selected.count) : entry?.name ?? location
        title.paint(NSRect(x: 14, y: slot.maxY + 5, width: width, height: 30),
                    font: .boldSystemFont(ofSize: 14), align: .center)
        func time(_ date: Date?) -> String {
            date.map { dateText.string(from: $0) } ?? "—"
        }
        let kind = entry.map { $0.folder || $0.isImage || $0.symbolic ? $0.kindText : $0.localizedType ?? $0.kindText } ?? (pane.tab.scope == nil ? L("文件夹") : L("聚合视图"))
        let names = entry?.tagNames.joined(separator: "、") ?? ""
        let tag = names.isEmpty ? host.favorites.labelTitle(entry?.tag ?? 0) : names
        let members = entry?.contentCount.map { L("{0} 个项目", $0) } ?? (entry == nil ? L("{0} 个项目", board.items.count) : count)
        let access = entry?.writable.map { $0 ? L("可写入") : L("只读") } ?? "—"
        let size = entry == nil ? visibleTotal : board.selectedSize
        let singleFile = !multiple && entry?.folder == false
        let details = multiple ? L("{0} 个项目", board.selected.count) : (members.isEmpty ? "—" : members)
        let info = [(L("种类"), multiple ? L("多个项目") : kind), (L("大小"), size),
                    (singleFile ? L("扩展名") : L("内容"), singleFile ? (url.pathExtension.isEmpty ? L("无") : url.pathExtension) : details),
                    (L("创建"), multiple ? "—" : time(entry?.created)), (L("修改"), multiple ? "—" : time(entry?.modified)),
                    (L("标签"), multiple ? "—" : tag), (L("权限"), multiple ? "—" : access)]
        for (i, line) in info.enumerated() {
            let y = rowsY + CGFloat(i) * 24
            line.0.paint(NSRect(x: 14, y: y, width: 40, height: 24), font: .systemFont(ofSize: 12), color: .secondaryLabelColor)
            line.1.paint(NSRect(x: 56, y: y, width: width - 42, height: 24), font: .systemFont(ofSize: 12), align: .right)
        }
        NSRect(x: 14, y: pathY - 6, width: width, height: 1).paint(Palette.line)
        let original = pane.inTrash && !multiple ? host.trashIndex.original(for: url)?.old : nil
        (original == nil ? L("完整路径") : L("原位置")).paint(NSRect(x: 14, y: pathY, width: width - 28, height: 24), color: .secondaryLabelColor)
        let style = NSMutableParagraphStyle()
        style.lineBreakMode = .byCharWrapping
        let text: String
        if multiple { text = board.selected.prefix(8).map { board.items[$0].url.path }.joined(separator: "\n") }
        else if entry == nil, let scope = pane.tab.scope { text = scope.title }
        else { text = (original ?? url).path }
        (text as NSString).draw(in: NSRect(x: 14, y: pathY + 27, width: width, height: max(15, bounds.height - pathY - 38)),
                                withAttributes: [.paragraphStyle: style, .foregroundColor: NSColor.labelColor,
                                                 .font: NSFont.systemFont(ofSize: 12)])
    }
}
