import AppKit
import ImageIO

/// 仅按可视区域解码缩略图。使用有成本上限的内存缓存，不在用户文件夹建立缩略图数据库。
@MainActor
final class Thumbnails {
    static let shared = Thumbnails()
    private let cache = NSCache<NSString, NSImage>()
    private var waiting: [String: [() -> Void]] = [:]
    private let queue = OperationQueue()

    private init() {
        queue.maxConcurrentOperationCount = 3
        queue.qualityOfService = .userInitiated
        cache.totalCostLimit = 80 * 1024 * 1024
        cache.countLimit = 650
    }

    func isPhoto(_ entry: Entry) -> Bool {
        entry.isImage
    }

    func image(for entry: Entry, large: Bool, ready: @escaping () -> Void) -> NSImage {
        let url = entry.url
        let stamp = "\(entry.modified?.timeIntervalSince1970 ?? 0):\(entry.bytes ?? 0):\(url.path)"
        let key = "preview:" + stamp
        let iconKey = ("icon:" + stamp) as NSString
        let icon: NSImage
        if let saved = cache.object(forKey: iconKey) { icon = saved }
        else {
            icon = NSWorkspace.shared.icon(forFile: url.path)
            cache.setObject(icon, forKey: iconKey, cost: 65536)
        }
        guard large, isPhoto(entry) else { return icon }
        if let preview = cache.object(forKey: key as NSString) { return preview }
        if waiting[key] != nil {
            if (waiting[key]?.count ?? 0) < 6 { waiting[key]?.append(ready) }
            return icon
        }
        // 只取图片第一帧，限制解码边长。云端尚未下载的照片只显示图标。
        waiting[key] = [ready]
        queue.addOperation { [weak self] in
            let thumbnail = Self.decode(url)
            DispatchQueue.main.async {
                guard let self else { return }
                let photo = thumbnail.map { NSImage(cgImage: $0, size: .zero) }
                    ?? self.cache.object(forKey: ("icon:" + stamp) as NSString)
                    ?? NSWorkspace.shared.icon(forFile: url.path)
                let cost = thumbnail.map { $0.bytesPerRow * $0.height } ?? 65536
                self.cache.setObject(photo, forKey: key as NSString, cost: cost)
                self.waiting.removeValue(forKey: key)?.forEach { $0() }
            }
        }
        return icon
    }

    private nonisolated static func decode(_ url: URL) -> CGImage? {
        if let state = try? url.resourceValues(forKeys: [.ubiquitousItemDownloadingStatusKey]),
           state.ubiquitousItemDownloadingStatus == .notDownloaded { return nil }
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: 480,
            kCGImageSourceShouldCacheImmediately: true
        ]
        return CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary)
    }
}

/// 列表、图标和分栏的末级列表共用一个原生滚动视图。只绘制脏矩形内的行，
/// 不为每个目录项保留视图或解码图片，大文件夹的视图数量与窗口大小有关。
final class FileBoard: Surface {
    weak var pane: BrowserPane?
    let scroll = NSScrollView()
    let canvas = FileCanvas()
    private(set) var location = Directory.home
    private(set) var items: [Entry] = []
    var mode: ViewMode = .list
    var ancestor = false
    // 分栏沿途的高亮只用于展示路径。单独记录，避免把自动高亮当作一次主动选择。
    private(set) var highlightsPath = false
    private var selectionTotal = ""
    var selectedSize: String {
        if selected.count == 1, let item = selectedItem, isMeasuring(item) { return L("正在统计…") }
        return selectionTotal
    }
    func isMeasuring(_ item: Entry) -> Bool {
        !ancestor && item.canMeasure && item.bytes == nil && pane?.measuring == true && pane?.spring == nil
    }
    var selected = IndexSet() {
        didSet { updateSelectionSize() }
    }

    private func updateSelectionSize() {
        // 只在选择或大小发生变化时合计；滚动和重绘无需遍历大批选中项。
        let picked = selected.compactMap { items.indices.contains($0) ? items[$0] : nil }
        selectionTotal = picked.isEmpty ? "" : Entry.sum(picked)
        canvas.needsDisplay = true
    }

    /// 行序相同就原位更新，保留连续多选的起点、焦点和拖放状态。
    func updateMetadata(_ rows: [Entry]) -> Bool {
        guard rows.elementsEqual(items, by: { $0.url == $1.url }) else { return false }
        items = rows
        updateSelectionSize()
        return true
    }
    var anchor: Int?
    var lead: Int?
    var dropIndex: Int? { didSet { if oldValue != dropIndex { canvas.needsDisplay = true } } }
    var gridWidth: CGFloat = 140
    var compact = false
    var countAcross: Int {
        mode == .grid ? max(1, Int((width - 8) / (gridWidth + 10))) : 1
    }
    var width: CGFloat { max(1, scroll.contentSize.width) }
    var strideY: CGFloat {
        switch mode {
        case .list: return compact ? 29 : 38
        case .columns: return 32
        case .grid: return floor((width - 10) / CGFloat(countAcross) * 0.68) + 30
        }
    }
    var inset: CGFloat { mode == .grid ? 8 : 4 }
    var selectedURLs: [URL] { selected.compactMap { items.indices.contains($0) ? items[$0].url : nil } }
    var selectedItem: Entry? {
        guard let index = lead ?? selected.first, items.indices.contains(index) else { return nil }
        return items[index]
    }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        scroll.drawsBackground = false
        scroll.documentView = canvas
        canvas.board = self
        scroll.contentView.postsBoundsChangedNotifications = true
        addSubview(scroll)
        setAccessibilityRole(.group)
    }
    required init?(coder: NSCoder) { fatalError("仅使用代码创建") }

    func display(_ rows: [Entry], at directory: URL, mode: ViewMode, selection: Set<URL>, offset: CGFloat) {
        // 重建布局时决不能让旧输入框留在另一行上。目录监视触发的刷新在编辑期间会被延后。
        if let editor = pane?.windowHost?.inlineName, editor.board === self { editor.cancel(refocus: false) }
        location = directory
        items = rows
        self.mode = mode
        // 聚合视图和子目录搜索可能出现多份同名文件。始终比较完整规范路径，
        // 同一目录的直接子项再兼容 Foundation 枚举时的路径别名。
        let base = directory.standardizedFileURL.path
        let paths = Set(selection.map { $0.standardizedFileURL.path })
        let names = Set(selection.filter { $0.deletingLastPathComponent().standardizedFileURL.path == base }.map(\.lastPathComponent))
        selected = paths.isEmpty ? [] : IndexSet(rows.indices.filter {
            let row = rows[$0]
            return paths.contains(row.url.path) || (names.contains(row.name) && row.url.deletingLastPathComponent().standardizedFileURL.path == base)
        })
        anchor = selected.first
        lead = selected.last
        dropIndex = nil
        resizeDocument()
        scrollTo(offset)
        canvas.needsDisplay = true
        canvas.setAccessibilityLabel(L("{0}，{1} 个项目", Directory.title(directory), rows.count))
    }

    override func layout() {
        super.layout()
        scroll.frame = bounds
        resizeDocument()
    }

    var hasDraft: Bool {
        guard let editor = pane?.windowHost?.inlineName else { return false }
        return editor.board === self && editor.draft != nil
    }

    func resizeDocument() {
        let count = items.count + (hasDraft ? 1 : 0)
        let lines = (count + countAcross - 1) / countAcross
        let height = CGFloat(lines) * strideY + 2 * inset
        canvas.place(0, 0, width, max(scroll.contentSize.height, height))
        pane?.windowHost?.inlineName.layout(in: self)
        canvas.needsDisplay = true
    }

    func scrollTo(_ value: CGFloat) {
        let maxY = max(0, canvas.bounds.height - scroll.contentSize.height)
        scroll.contentView.scroll(to: NSPoint(x: 0, y: min(maxY, max(0, value))))
        scroll.reflectScrolledClipView(scroll.contentView)
    }

    func cell(_ index: Int) -> NSRect {
        let across = countAcross
        let itemWidth = (width - 2 * inset) / CGFloat(across)
        return NSRect(x: inset + CGFloat(index % across) * itemWidth,
                      y: inset + CGFloat(index / across) * strideY,
                      width: itemWidth, height: strideY).insetBy(dx: mode == .grid ? 5 : 2, dy: mode == .grid ? 5 : 1)
    }

    /// 文件绘制、新建草稿和张开手势都以实际图标位置为准。
    func iconRect(_ cell: NSRect) -> NSRect {
        if mode == .grid {
            return NSRect(x: cell.minX + 4, y: cell.minY + 4, width: cell.width - 8, height: cell.height - 29)
        }
        let side: CGFloat = mode == .columns || compact ? 20 : 25
        return NSRect(x: cell.minX + 9, y: cell.midY - side / 2, width: side, height: side)
    }

    func index(_ point: NSPoint) -> Int? {
        guard point.x >= inset, point.y >= inset, width > 2 * inset else { return nil }
        let across = countAcross
        let col = Int((point.x - inset) / ((width - 2 * inset) / CGFloat(across)))
        let row = Int((point.y - inset) / strideY)
        let i = row * across + col
        guard col < across, items.indices.contains(i), cell(i).contains(point) else { return nil }
        return i
    }

    func visibleIndices(_ rect: NSRect) -> Range<Int> {
        let lower = max(0, Int(floor((rect.minY - inset) / strideY))) * countAcross
        let upper = max(0, Int(ceil((rect.maxY - inset) / strideY))) * countAcross
        return min(items.count, lower)..<min(items.count, max(lower, upper))
    }

    func reveal(_ index: Int) {
        if items.indices.contains(index) { canvas.scrollToVisible(cell(index)) }
    }

    /// 切到其他列后移除上一次右键或多选的高亮，不触发键盘焦点切换。
    func highlightPath(_ child: URL) {
        guard ancestor, !items.isEmpty, !highlightsPath else { return }
        highlightsPath = true
        // 上级列只包含该目录的直接子项，使用实际名称也能兼容 /var 与 /private/var 等路径别名。
        let name = child.lastPathComponent
        anchor = items.firstIndex { $0.name == name }
        lead = anchor
        selected = anchor.map { IndexSet(integer: $0) } ?? []
    }

    func select(_ index: Int?, modifiers: NSEvent.ModifierFlags = [], reveal: Bool = false) {
        highlightsPath = false
        guard let index, items.indices.contains(index) else {
            selected.removeAll()
            anchor = nil
            lead = nil
            pane?.selectionChanged(self)
            return
        }
        if modifiers.contains(.shift), let anchor {
            selected = IndexSet(integersIn: min(anchor, index)...max(anchor, index))
        } else if modifiers.contains(.command) {
            if selected.contains(index) { selected.remove(index) } else { selected.insert(index) }
            anchor = index
        } else {
            selected = IndexSet(integer: index)
            anchor = index
        }
        lead = selected.contains(index) ? index : selected.last
        if reveal { self.reveal(index) }
        pane?.selectionChanged(self)
    }

    func moveSelection(_ step: Int, extend: Bool) {
        guard !items.isEmpty else { return }
        let target = lead.map { max(0, min(items.count - 1, $0 + step)) } ?? (step >= 0 ? 0 : items.count - 1)
        select(target, modifiers: extend ? [.shift] : [], reveal: true)
    }

    func selectAll() {
        highlightsPath = false
        selected = IndexSet(integersIn: items.indices)
        anchor = selected.first
        lead = selected.last
        pane?.selectionChanged(self)
    }
}
