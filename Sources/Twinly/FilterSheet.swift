import AppKit
import UniformTypeIdentifiers

extension TwinlyWindow {
    func showFilters() {
        guard let window, window.attachedSheet == nil, filterSheet == nil else { return }
        guard !active.reading else { announce(L("正在读取目录，请稍后筛选")); return }
        let sheet = FilterSheet(pane: active)
        filterSheet = sheet
        window.beginSheet(sheet.panel) { [weak self] _ in
            self?.filterSheet?.cancelWork()
            self?.filterSheet = nil
        }
        sheet.panel.makeFirstResponder(sheet.keyword)
        sheet.keyword.selectText(nil)
    }
}

/// 自己绘制动态底色和操作区边线，嵌入窗口及独立渲染时都保持合适的文字对比度。
private final class FilterBackground: Surface {
    override func draw(_ dirtyRect: NSRect) {
        bounds.paint(.windowBackgroundColor)
        NSRect(x: 0, y: 439, width: bounds.width, height: 1).paint(Palette.line)
    }
}

/// 原生组合筛选面板。关键词、类型、颜色、日期、扩展名、最小大小可叠加。
/// 取消不修改原标签页，点击应用才一次性切换结果。切换条件时复用清单，不重复访问磁盘。
@MainActor
final class FilterSheet: NSObject, NSTableViewDataSource, NSTableViewDelegate, NSTextFieldDelegate, NSWindowDelegate {
    let panel: NSPanel
    let content: Surface = FilterBackground()
    let keyword = NSTextField()
    let ext = NSTextField()
    let minimum = NSTextField()
    let kind = NSPopUpButton(frame: .zero, pullsDown: false)
    let color = NSPopUpButton(frame: .zero, pullsDown: false)
    let age = NSPopUpButton(frame: .zero, pullsDown: false)
    let deep = NSButton(checkboxWithTitle: L("包含子文件夹"), target: nil, action: nil)
    let apply = NSButton(title: L("应用筛选"), target: nil, action: nil)
    private let summary = NSTextField(labelWithString: "")
    private let status = NSTextField(labelWithString: "")
    private let spinner = NSProgressIndicator()
    private let scroll = NSScrollView()
    private let table = NSTableView()
    private let pane: BrowserPane
    private let tab: BrowserTab
    private let version: Int
    private var initial: Listing
    private var recursive: Listing?
    private let scan = OperationQueue()
    private let search = OperationQueue()
    private var scanning = false
    private var revision = 0
    private var scanToken = 0
    private var valid: (Listing, SearchFilter, String)?
    private(set) var matches: [Entry] = []
    private let colors: [Int?] = [nil, 0, 6, 7, 5, 2, 4, 3, 1]
    private let periods: [Int?] = [nil, 1, 7, 30]

    init(pane: BrowserPane) {
        self.pane = pane
        tab = pane.tab
        version = pane.listingVersion
        var source = Listing(entries: pane.loadedEntries, available: pane.availableBytes, note: pane.notice)
        if pane.tab.filter.deep {
            recursive = source
            let root = pane.tab.location.path
            source.entries = source.entries.filter { $0.url.deletingLastPathComponent().standardizedFileURL.path == root }
        }
        initial = source
        panel = NSPanel(contentRect: NSRect(x: 0, y: 0, width: 660, height: 508),
                        styleMask: [.titled, .closable], backing: .buffered, defer: false)
        super.init()
        scan.maxConcurrentOperationCount = 1
        search.maxConcurrentOperationCount = 1
        scan.qualityOfService = .userInitiated
        search.qualityOfService = .userInitiated
        panel.title = L("筛选与搜索")
        panel.isReleasedWhenClosed = false
        panel.delegate = self
        panel.contentView = content
        configure()
        changed()
    }

    private func caption(_ name: String, _ x: CGFloat, _ y: CGFloat, width: CGFloat = 170) {
        let view = NSTextField(labelWithString: name)
        view.font = .systemFont(ofSize: 11.5, weight: .medium)
        view.textColor = .secondaryLabelColor
        content.addSubview(view)
        view.place(x, y, width, 17)
    }

    private func configure() {
        let filter = tab.filter
        let title = NSTextField(labelWithString: L("筛选 · ") + pane.title(for: tab))
        title.font = .systemFont(ofSize: 19, weight: .bold)
        title.lineBreakMode = .byTruncatingMiddle
        title.place(23, 17, 445, 27)
        content.install(title, keyword, ext, minimum, kind, color, age, deep, apply, summary, status, scroll, spinner)
        deep.place(485, 18, 153, 25)
        deep.isEnabled = tab.scope == nil
        deep.state = filter.deep && deep.isEnabled ? .on : .off
        deep.target = self
        deep.action = #selector(changed)
        deep.toolTip = L("按需读取下级目录，跳过符号链接和应用包")
        let fields: [(NSTextField, String, CGFloat, CGFloat, CGFloat, String)] = [
            (keyword, L("名称包含"), 24, 55, 281, L("保留当前关键词或在此修改")),
            (ext, L("扩展名"), 24, 115, 281, L("例如 jpg, png, pdf")),
            (minimum, L("最小大小（MB）"), 479, 115, 157, L("不限"))
        ]
        for (field, name, x, y, w, hint) in fields {
            caption(name, x, y, width: w)
            field.place(x, y + 19, w, 27)
            field.bezelStyle = .roundedBezel
            field.focusRingType = .none
            field.placeholderString = hint
            field.delegate = self
            field.setAccessibilityLabel(name)
        }
        keyword.stringValue = tab.query
        ext.stringValue = filter.extensions.sorted().joined(separator: ", ")
        if let value = filter.minimum { minimum.stringValue = String(Double(value) / 1_000_000) }
        // 别名允许重复。这里保留原色名，避免下拉框合并同名选项，导致筛选索引错位。
        let colorNames = colors.map { value -> String in
            guard let value else { return L("全部标签") }
            let original = Labels.title(value)
            guard let name = pane.windowHost?.favorites.labelTitle(value), name != original else { return original }
            return original + " · " + name
        }
        let menus: [(NSPopUpButton, String, CGFloat, CGFloat, CGFloat, [String], Int)] = [
            (kind, L("类型"), 321, 55, 143, SearchFilter.Kind.allCases.map(\.title), filter.kind.rawValue),
            (color, L("标签"), 479, 55, 157, colorNames, colors.firstIndex(of: filter.color) ?? 0),
            (age, L("修改时间"), 321, 115, 143, [L("不限"), L("24 小时内"), L("7 天内"), L("30 天内")], periods.firstIndex(of: filter.days) ?? 0)
        ]
        for (button, name, x, y, width, choices, selected) in menus {
            caption(name, x, y, width: width)
            button.place(x - 3, y + 17, width + 6, 30)
            button.addItems(withTitles: choices)
            button.selectItem(at: selected)
            button.target = self
            button.action = #selector(changed)
            button.setAccessibilityLabel(name)
        }
        for (i, value) in colors.enumerated() {
            guard let value, value > 0 else { continue }
            color.item(at: i)?.image = symbol("circle.fill", size: 11)?.withSymbolConfiguration(.init(paletteColors: [Palette.tags[value]]))
        }
        summary.place(24, 178, 572, 20)
        summary.font = .systemFont(ofSize: 13, weight: .semibold)
        spinner.style = .spinning
        spinner.controlSize = .small
        spinner.isDisplayedWhenStopped = false
        spinner.place(614, 178, 16, 16)
        scroll.place(24, 203, 612, 201)
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        scroll.borderType = .bezelBorder
        table.usesAlternatingRowBackgroundColors = true
        table.rowHeight = 26
        table.style = .plain
        table.allowsColumnReordering = false
        let columns: [(String, String, CGFloat)] = [("name", L("名称"), 235), ("parent", L("所在位置"), 244), ("size", L("大小"), 104)]
        for (id, name, w) in columns {
            let col = NSTableColumn(identifier: NSUserInterfaceItemIdentifier(id))
            col.title = name
            col.width = w
            col.minWidth = 62
            table.addTableColumn(col)
        }
        table.columnAutoresizingStyle = .lastColumnOnlyAutoresizingStyle
        table.delegate = self
        table.dataSource = self
        scroll.documentView = table
        status.place(24, 413, 612, 20)
        status.font = .systemFont(ofSize: 12)
        status.lineBreakMode = .byTruncatingTail
        let reset = NSButton(title: L("清除筛选"), target: self, action: #selector(resetFilters))
        let cancel = NSButton(title: L("取消"), target: self, action: #selector(cancelSheet))
        content.install(reset, cancel)
        reset.place(24, 453, 107, 33)
        cancel.place(419, 453, 90, 33)
        cancel.keyEquivalent = "\u{1b}"
        apply.place(519, 453, 117, 33)
        apply.keyEquivalent = "\r"
        apply.target = self
        apply.action = #selector(accept)
        for button in [reset, cancel, apply] { button.bezelStyle = .rounded }
    }

    func controlTextDidChange(_ obj: Notification) { changed() }

    /// 打开预览的同时可能还在统计。只接收同一栏、同一批目录的最终结果，保留输入和深度搜索。
    func updateSizes(from source: BrowserPane) {
        guard source === pane, tab === pane.tab, version == pane.listingVersion, !tab.filter.deep else { return }
        initial = Listing(entries: pane.loadedEntries, available: pane.availableBytes, note: pane.notice)
        if deep.state != .on { changed() }
    }

    @objc func changed() {
        revision += 1
        let token = revision
        search.cancelAllOperations()
        valid = nil
        apply.isEnabled = false
        var filter = SearchFilter()
        filter.kind = SearchFilter.Kind(rawValue: kind.indexOfSelectedItem) ?? .all
        filter.color = colors[color.indexOfSelectedItem]
        filter.days = periods[age.indexOfSelectedItem]
        filter.extensions = SearchFilter.parseExtensions(ext.stringValue)
        filter.deep = deep.isEnabled && deep.state == .on
        status.textColor = .secondaryLabelColor
        do { filter.minimum = try SearchFilter.parseSize(minimum.stringValue) }
        catch { showError(error.localizedDescription); return }

        if filter.deep && recursive == nil {
            if !scanning { scanChildren() }
            return
        }
        if !filter.deep && scanning {
            scanToken += 1
            scan.cancelAllOperations()
            scanning = false
        }
        let source = filter.deep ? recursive ?? initial : initial
        let query = keyword.stringValue
        let conditions = filter
        spinner.startAnimation(nil)
        summary.stringValue = L("正在筛选…")
        search.addOperation { [weak self] in
            let rows = conditions.apply(source.entries, query: query)
            DispatchQueue.main.async {
                guard let self, self.revision == token else { return }
                self.spinner.stopAnimation(nil)
                self.valid = (source, conditions, query)
                self.matches = rows
                self.table.reloadData()
                self.summary.stringValue = L("匹配 {0} 项", rows.count)
                let keys = self.pane.windowHost?.shortcuts.keys(for: .clear).map { L($0) }.joined() ?? ""
                let hint = keys.isEmpty ? L("可通过地址栏清除筛选。") : L("按 {0} 可清除筛选。", keys)
                self.status.stringValue = source.skipped > 0 ? L("跳过 {0} 个无法读取的目录", source.skipped) :
                    source.note.isEmpty ? L("应用后在当前标签页显示结果。") + " " + hint : source.note
                self.apply.isEnabled = true
            }
        }
    }

    private func scanChildren() {
        scanToken += 1
        scanning = true
        let token = scanToken, location = tab.location
        let hidden = pane.windowHost?.hiddenFiles ?? false
        let sizes = tab.measureSizes, order = tab.order, asc = tab.ascending, foldersFirst = tab.foldersFirst
        spinner.startAnimation(nil)
        summary.stringValue = L("正在读取子目录…")
        status.stringValue = L("取消勾选或关闭面板即可停止。")
        let task = BlockOperation()
        task.addExecutionBlock { [weak self, weak task] in
            let result = Result { () -> Listing in
                var listing = try Directory.scan(location, hidden: hidden, deep: true, measure: sizes) { task?.isCancelled != false }
                listing.entries = Directory.sorted(listing.entries, order: order, ascending: asc, foldersFirst: foldersFirst)
                return listing
            }
            guard task?.isCancelled == false else { return }
            DispatchQueue.main.async {
                guard let self, self.scanToken == token else { return }
                self.scanning = false
                switch result {
                case .success(let value): self.recursive = value; self.changed()
                case .failure(let issue): self.showError(issue.localizedDescription)
                }
            }
        }
        scan.addOperation(task)
    }

    private func showError(_ value: String) {
        matches = []
        table.reloadData()
        spinner.stopAnimation(nil)
        summary.stringValue = L("无法预览")
        status.textColor = .systemRed
        status.stringValue = value
    }

    func numberOfRows(in tableView: NSTableView) -> Int { matches.count }

    func tableView(_ tableView: NSTableView, viewFor column: NSTableColumn?, row: Int) -> NSView? {
        guard let column, matches.indices.contains(row) else { return nil }
        let item = matches[row]
        let text = tableView.makeView(withIdentifier: column.identifier, owner: self) as? NSTextField
            ?? NSTextField(labelWithString: "")
        text.identifier = column.identifier
        text.font = .systemFont(ofSize: 12.5)
        text.lineBreakMode = .byTruncatingMiddle
        text.toolTip = item.url.path
        text.textColor = column.identifier.rawValue == "name" ? .labelColor : .secondaryLabelColor
        switch column.identifier.rawValue {
        case "name": text.stringValue = item.name
        case "parent": text.stringValue = Directory.parentTitle(item.url, inside: tab.scope == nil ? tab.location : nil)
        default: text.stringValue = item.sizeText
        }
        return text
    }

    func cancelWork() {
        revision += 1
        scanToken += 1
        scan.cancelAllOperations()
        search.cancelAllOperations()
        spinner.stopAnimation(nil)
    }

    @objc func accept() {
        guard let (listing, filter, query) = valid, pane.tab === tab else { return }
        cancelSheet()
        pane.applyPreview(listing, version: version, filter: filter, query: query)
    }

    @objc private func resetFilters() {
        cancelSheet()
        guard pane.tab === tab else { return }
        pane.applyFilter(SearchFilter())
    }

    @objc func cancelSheet() {
        cancelWork()
        panel.sheetParent?.endSheet(panel)
    }

    func windowShouldClose(_ sender: NSWindow) -> Bool { cancelSheet(); return false }
}
