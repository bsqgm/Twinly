import AppKit

/// 一个窗格拥有独立的标签簿和读取队列。界面只接收当前代的结果，快速切换目录时，
/// 旧请求即使晚返回，也不能替换用户刚打开的新目录。
final class BrowserPane: Surface {
    weak var windowHost: TwinlyWindow?
    let book: TabBook
    var tab: BrowserTab { book.current }
    var isActive: Bool { windowHost?.active === self }
    let tabs = TabStrip()
    let address = PathBar()
    let fileArea = FileArea()
    private(set) lazy var magnification = NSMagnificationGestureRecognizer(target: self, action: #selector(pinchFiles(_:)))
    let board = FileBoard()
    var parents: [FileBoard] = []
    let scale = NSSlider(value: 140, minValue: 83, maxValue: 240, target: nil, action: nil)
    let seek = NSTextField()
    let closeQuick = ToolButton("xmark", L("退出快速筛选 (Esc)"), size: 11)
    let sortHeaders = [Order.name, .modified, .size].map { SortHeader($0) }
    let matchCount = NSTextField(labelWithString: "")
    let retry = ToolButton("arrow.clockwise", L("重新读取"))
    let busy = NSProgressIndicator()
    private let worker = OperationQueue()
    // 全部窗口至多同时汇总两棵目录树。读取当前层、导航与目录监视不排在统计后面。
    private static let sizeWorker: OperationQueue = {
        let queue = OperationQueue()
        queue.qualityOfService = .utility
        queue.maxConcurrentOperationCount = 2
        return queue
    }()
    private var sizeTask: BlockOperation?
    private var deferredSizes: Listing?
    var measuring: Bool { sizeTask != nil }
    private var serial = 0
    private var pathRequest = 0
    private var lookup: IndexLookup?
    let stopButton = ToolButton("stop.circle", L("停止读取并返回普通目录"))
    var availableBytes: Int64?
    var notice = ""
    var combinedResults: Bool { tab.scope != nil || tab.filter.deep }
    var inTrash: Bool { tab.scope == .trash }
    var canWriteHere: Bool { tab.scope == nil && !loading && issue == nil }
    var loadedEntries: [Entry] { all }
    var listingVersion: Int { serial }
    var reading: Bool { loading }
    private var observer: DirectoryWatch?
    private var refreshTask: DispatchWorkItem?
    private var refreshAfterRead = false
    private var loading = false
    private var issue: String?
    private var all: [Entry] = []
    private var springVersion = 0
    var spring: (view: FileBoard, location: URL, rows: [Entry], selection: Set<URL>, offset: CGFloat)?
    // 只记录输入法尚未提交首字时的界面状态，已提交的关键词属于标签页。
    var startingQuick = false
    var columns: Bool { tab.view == .columns }
    var isSearching: Bool { tab.quickFilter != nil || !tab.query.isEmpty || tab.filter.enabled || tab.scope != nil }

    init(start: URL, mode: ViewMode) {
        book = TabBook(BrowserTab(start, view: mode))
        super.init(frame: .zero)
        worker.maxConcurrentOperationCount = 2
        worker.qualityOfService = .userInitiated
        tabs.pane = self
        address.pane = self
        board.pane = self
        install(tabs, address, fileArea, busy, retry, scale, seek, matchCount)
        fileArea.rows.addSubview(board)
        fileArea.addGestureRecognizer(magnification)
        addSubview(closeQuick)
        closeQuick.isHidden = true
        closeQuick.primaryColor = .secondaryLabelColor
        closeQuick.invoke = { [weak self] in self?.activate(); self?.stopFinding() }
        for header in sortHeaders {
            header.pane = self
            addSubview(header)
        }
        addSubview(stopButton)
        stopButton.isHidden = true
        stopButton.invoke = { [weak self] in
            guard let self else { return }
            if self.measuring { self.toggleMeasurement() }
            else { self.resetListing() }
        }
        busy.style = .spinning
        busy.controlSize = .small
        busy.isDisplayedWhenStopped = false
        retry.isHidden = true
        retry.invoke = { [weak self] in self?.reload() }
        scale.target = self
        scale.action = #selector(resizeGrid)
        scale.toolTip = L("缩略图大小")
        seek.isHidden = true
        seek.isBezeled = false
        seek.drawsBackground = false
        seek.font = .systemFont(ofSize: 13, weight: .medium)
        seek.placeholderString = L("输入名称")
        seek.setAccessibilityLabel(L("快速筛选文件名"))
        seek.delegate = self
        seek.focusRingType = .none
        matchCount.isHidden = true
        matchCount.font = .monospacedDigitSystemFont(ofSize: 11, weight: .medium)
        matchCount.textColor = .secondaryLabelColor
        matchCount.alignment = .right
        setAccessibilityLabel(L("文件浏览区"))
    }

    required init?(coder: NSCoder) { fatalError("仅使用代码创建") }

    override func layout() { super.layout(); arrangePane() }
    override func draw(_ dirtyRect: NSRect) { paintPane() }
    override func mouseDown(with event: NSEvent) { activate() }

    // 只把识别器装在文件区。缩放量由 AppKit 按本次捏合累计，不能再逐帧相加。
    @objc private func pinchFiles(_ pinch: NSMagnificationGestureRecognizer) {
        guard let host = windowHost else { return }
        guard window?.isKeyWindow == true, NSEvent.pressedMouseButtons == 0,
              NSEvent.modifierFlags.intersection([.control, .option, .shift, .command]).isEmpty else {
            host.navigationGestures.cancel(in: self)
            return
        }
        host.inlineName.cancelPending()
        host.navigationGestures.pinch(in: self, at: pinch.location(in: nil),
                                       state: pinch.state, magnification: pinch.magnification)
    }

    func activate() { windowHost?.activate(self) }

    func title(for page: BrowserTab) -> String {
        windowHost?.favorites.tabTitle(page) ?? page.alias ?? page.title
    }

    func start() { read(tab.location, newTab: true) }

    private func rememberScroll() {
        if board.location.path == tab.location.path { tab.scrollY = board.scroll.contentView.bounds.origin.y }
    }

    func changeTabs(_ mutate: () -> Void) {
        rememberScroll()
        let old = tab
        mutate()
        if !book.pins.isEmpty || old.pinned { windowHost?.savePins() }
        activate()
        if old !== tab { start() }
        else { tabs.needsLayout = true; tabs.needsDisplay = true }
    }

    func addTab(_ url: URL) { changeTabs { book.add(BrowserTab(url, view: tab.view)) } }
    func closeTab(_ i: Int) {
        if book.items.indices.contains(i), book.items[i].pinned {
            windowHost?.announce(L("请先取消固定"))
            return
        }
        changeTabs { book.close(i) }
    }
    func reopen() { changeTabs { book.reopen() } }
    func selectTab(_ i: Int) { changeTabs { book.select(i) } }
    func back() {
        if tab.scope != nil { showCollection(nil) }
        else if let url = tab.backTarget { go(url, via: .back) }
    }
    func forward() { if let url = tab.forward.last { go(url, via: .forward) } }
    func up() {
        if tab.scope != nil { showCollection(nil); return }
        if let parent = tab.parentTarget { go(parent) }
    }

    func go(_ url: URL, via: BrowserTab.Navigation = .visit, selecting: URL? = nil) {
        activate()
        read(url, via: via, selecting: selecting)
    }

    /// 只有读取成功才提交来自外部的选择。空集合表示打开文件夹，不能遗留原来选择的项目。
    func openLocation(_ request: FinderLocation) {
        activate()
        read(request.folder, externalSelection: request.selection)
    }

    func resolve(_ text: String) {
        pathRequest += 1
        let request = pathRequest
        let base = tab.location
        let generation = serial
        activate()
        worker.addOperation { [weak self] in
            let result = Result { try Directory.resolve(text, from: base) }
            DispatchQueue.main.async {
                guard let self, generation == self.serial, request == self.pathRequest else { return }
                switch result {
                case .success(let path):
                    if path.file?.lastPathComponent.hasPrefix(".") == true { self.windowHost?.enableHidden() }
                    self.go(path.folder, selecting: path.file)
                case .failure(let error):
                    // 保留输入供直接修正，切栏或开始其他编辑后不再夺回焦点。
                    guard self.isActive, self.window?.attachedSheet == nil,
                          self.window?.firstResponder === self.board.canvas else { return }
                    self.address.retryEditing(text)
                    self.windowHost?.announce(error.localizedDescription)
                }
            }
        }
    }

    private var editingName: Bool { windowHost?.inlineName.board?.pane === self }

    /// 编辑时暂存目录变动，以免别的应用写入文件时突然打断输入。编辑结束只需一次合并刷新。
    func resumeAfterRename() {
        if refreshAfterRead && !loading && spring == nil {
            refreshAfterRead = false
            scheduleRefresh()
        } else { applyDeferredSizes() }
    }

    /// 文件监视事件不会抢占正在进行的导航。连续写入只触发一次合并后的刷新。
    func scheduleRefresh() {
        refreshTask?.cancel()
        let task = DispatchWorkItem { [weak self] in
            guard let self else { return }
            if self.loading || self.spring != nil || self.editingName { self.refreshAfterRead = true }
            else { self.reload() }
        }
        refreshTask = task
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.28, execute: task)
    }

    /// 用户正在切换目录时，文件操作的自动刷新不能把画面拉回上一个目录。
    func refreshAfterJob(selecting url: URL?) {
        if loading || spring != nil || editingName { refreshAfterRead = true }
        else { reload(selecting: url) }
    }

    func reload(selecting url: URL? = nil) {
        rememberScroll()
        read(tab.location, selecting: url, refreshing: true)
    }

    private func read(_ url: URL, via: BrowserTab.Navigation = .visit, selecting: URL? = nil,
                      refreshing: Bool = false, newTab: Bool = false, externalSelection: Set<URL>? = nil,
                      sorting: Listing? = nil) {
        windowHost?.navigationGestures.cancel(in: self)
        if editingName { windowHost?.inlineName.cancel(refocus: false) }
        serial += 1
        let generation = serial
        let hidden = windowHost?.hiddenFiles ?? false
        let order = tab.order, asc = tab.ascending, foldersFirst = tab.foldersFirst
        cancelMeasurement()
        worker.cancelAllOperations()
        // 内存排序没有读取磁盘，已经排队的文件变化仍需在随后刷新。
        if sorting == nil { refreshTask?.cancel() }
        cancelSpring(on: nil)
        loading = true
        busy.startAnimation(nil)
        if newTab {
            observer = nil
            all = []
            syncQuickBar(total: 0, count: 0)
            issue = nil
            notice = ""
            availableBytes = nil
            board.display([], at: url, mode: tab.view, selection: [], offset: 0)
            clearParents()
            refreshChrome()
        }
        let scoped = newTab || refreshing
        let collection = scoped ? tab.scope : nil
        let recursive = scoped && tab.filter.deep && collection == nil
        // 明确搜索子目录时才需要等整棵树；普通浏览先交付第一层，再按到达后的标签状态统计。
        let measure = recursive && tab.measureSizes
        let known = collection == .recent ? windowHost?.recentFiles.urls ?? [] : Array(windowHost?.coloredFiles ?? [])
        let trash = windowHost?.trashIndex ?? TrashIndex()
        let volumes = windowHost?.volumes ?? []
        let isolated = windowHost?.isolated == true
        let submit: ([URL], String) -> Void = { [weak self] indexed, message in
            guard let self, self.serial == generation else { return }
            let task = BlockOperation()
            task.addExecutionBlock { [weak self, weak task] in
                let result = Result { () -> Listing in
                    let stopped = { [weak task] in task?.isCancelled != false }
                    var listing: Listing
                    if let sorting {
                        listing = sorting
                    } else if collection == .trash {
                        let roots = isolated ? [] : TrashIndex.roots(volumes: volumes)
                        listing = try trash.listing(roots: roots, cancelled: stopped)
                    } else if let collection {
                        listing = try Directory.collected(collection, urls: known + indexed, hidden: hidden, cancelled: stopped)
                        listing.note = message
                    } else {
                        listing = try Directory.scan(url, hidden: hidden, deep: recursive, measure: measure, cancelled: stopped)
                    }
                    listing.entries = Directory.sorted(listing.entries, order: order, ascending: asc, foldersFirst: foldersFirst)
                    return listing
                }
                guard task?.isCancelled == false else { return }
                DispatchQueue.main.async {
                    guard let self, self.serial == generation else { return }
                    self.lookup = nil
                    self.busy.stopAnimation(nil)
                    self.loading = false
                    self.stopButton.isHidden = true
                    switch result {
                    case .success(let listing):
                        self.issue = nil
                        // 导航失败时仍保留旧页的筛选与选择，只有读取成功才切换上下文。
                        if !scoped || selecting != nil { self.tab.quickFilter = nil }
                        self.tab.arrive(url, via: via)
                        if !scoped, self.tab.scope != nil || self.tab.filter.enabled {
                            self.tab.scope = nil
                            self.tab.filter = SearchFilter()
                            self.tab.query = ""
                        }
                        if let selecting {
                            self.tab.query = ""
                            if !scoped { self.tab.filter = SearchFilter() }
                            self.tab.selection = [selecting]
                        }
                        if let externalSelection {
                            self.tab.selection = externalSelection
                            self.tab.revealAfterLoad = !externalSelection.isEmpty
                        }
                        self.all = listing.entries
                        // 未启用 Spotlight 的卷也能按颜色回到本次会话已经浏览过的带标签项目。
                        // 仅保存引用，进入颜色列表时仍逐个核对磁盘上的当前属性。
                        if collection == nil {
                            self.windowHost?.coloredFiles.formUnion(listing.entries.lazy.filter { $0.tag > 0 }.map(\.url))
                        }
                        self.availableBytes = listing.available
                        self.notice = listing.note.isEmpty && listing.skipped > 0
                            ? L("{0} 个目录未能统计", listing.skipped) : listing.note
                        self.showRows(reveal: selecting != nil || self.tab.revealAfterLoad || (!refreshing && !newTab))
                        self.tab.revealAfterLoad = false
                        self.loadParents()
                        self.fileArea.arrive(version: generation)
                        if collection == nil {
                            self.observe(url, generation: generation)
                            self.beginMeasurement(hidden: hidden)
                            if self.isActive && !refreshing { self.windowHost?.visits.record(url) }
                        } else { self.observer = nil }
                    case .failure(let error):
                        if newTab || refreshing {
                            self.issue = L("无法读取「{0}」", self.tab.title)
                            self.all = []
                            self.clearParents()
                            self.showRows()
                            self.retry.toolTip = error.localizedDescription
                        } else {
                            // 导航失败仍停留在原目录，继续刚才中断的统计。
                            self.beginMeasurement(hidden: hidden)
                            self.windowHost?.report(L("无法打开「{0}」", Directory.title(url)), error.localizedDescription)
                        }
                    }
                    self.refreshChrome()
                    if self.refreshAfterRead {
                        self.refreshAfterRead = false
                        self.scheduleRefresh()
                    }
                }
            }
            self.worker.addOperation(task)
        }
        lookup?.cancel()
        lookup = nil
        stopButton.isHidden = !(recursive || collection != nil)
        stopButton.toolTip = L("停止读取并返回普通目录")
        stopButton.setAccessibilityLabel(stopButton.toolTip)
        if let collection, collection != .trash, !isolated {
            let lookup = IndexLookup()
            self.lookup = lookup
            lookup.fetch(collection, completion: submit)
        } else { submit([], "") }
    }

    /// 所有取消与正常导航共用代数保护。旧的 Spotlight 查询或目录队列不能覆盖后来打开的路径。
    func stopReading() {
        serial += 1
        cancelMeasurement()
        lookup?.cancel()
        lookup = nil
        worker.cancelAllOperations()
        observer = nil
        refreshTask?.cancel()
        refreshAfterRead = false
        busy.stopAnimation(nil)
        loading = false
        stopButton.isHidden = true
    }

    func showCollection(_ scope: CollectionScope?) {
        activate()
        tab.quickFilter = nil
        tab.scope = scope
        tab.query = ""
        tab.filter = SearchFilter()
        tab.selection = []
        tab.scrollY = 0
        tab.order = scope == .recent ? .original : .name
        tab.ascending = true
        start()
    }

    func applyFilter(_ filter: SearchFilter) {
        tab.quickFilter = nil
        tab.filter = filter
        tab.selection = []
        tab.scrollY = 0
        start()
    }

    /// 预览期间若磁盘和标签未发生变化，可直接采用同一份清单。否则丢弃预览并重新读取。
    func applyPreview(_ listing: Listing, version: Int, filter: SearchFilter, query: String) {
        tab.quickFilter = nil
        tab.query = query
        guard !loading, version == serial else { applyFilter(filter); return }
        // 打开筛选面板期间普通目录可能已补齐大小，不能用打开面板时的旧快照覆盖。
        let keepCurrent = !filter.deep && !tab.filter.deep
        if !keepCurrent { cancelMeasurement() }
        tab.filter = filter
        tab.selection = []
        tab.scrollY = 0
        if !keepCurrent {
            all = listing.entries
            availableBytes = listing.available
            notice = listing.note.isEmpty && listing.skipped > 0 ? L("{0} 个目录未能统计", listing.skipped) : listing.note
        }
        showRows()
        loadParents()
        refreshChrome()
        activate()
    }

    func resetListing() {
        stopReading()
        if tab.scope != nil { showCollection(nil); return }
        tab.measureSizes = false
        applyFilter(SearchFilter())
    }

    func toggleMeasurement() {
        guard tab.scope == nil else { return }
        tab.measureSizes.toggle()
        reload()
    }

    private func cancelMeasurement() {
        sizeTask?.cancel()
        sizeTask = nil
        deferredSizes = nil
        busy.stopAnimation(nil)
        stopButton.isHidden = true
    }

    /// 单栏模式下，隐藏的一侧不应在背后遍历未显示的目录。
    func updateMeasurementVisibility() {
        guard let host = windowHost, !loading, issue == nil else { return }
        if host.dual || isActive { beginMeasurement(hidden: host.hiddenFiles) }
        else if measuring { cancelMeasurement() }
    }

    private func beginMeasurement(hidden: Bool) {
        guard !measuring, windowHost?.dual != false || isActive,
              tab.measureSizes, !combinedResults, all.contains(where: { $0.canMeasure && $0.bytes == nil }) else { return }
        let generation = serial, root = tab.location, rows = all
        let order = tab.order, ascending = tab.ascending, foldersFirst = tab.foldersFirst
        let task = BlockOperation()
        sizeTask = task
        board.canvas.needsDisplay = true
        task.addExecutionBlock { [weak self, weak task] in
            let cancelled = { [weak task] in task?.isCancelled != false }
            let deliver: (Listing, Bool) -> Void = { [weak self, weak task] listing, finished in
                DispatchQueue.main.async { [weak self, weak task] in
                    guard let self, let task, self.serial == generation, self.sizeTask === task else { return }
                    if finished { self.cancelMeasurement() }
                    self.applySizes(listing, finished: finished)
                }
            }
            do {
                var listing = try Directory.walk(root, entries: rows, hidden: hidden, deep: false, measure: true,
                                                 progress: { deliver(Listing(entries: $0), false) }, cancelled: cancelled)
                guard !cancelled() else { return }
                if order == .size {
                    listing.entries = Directory.sorted(listing.entries, order: order, ascending: ascending, foldersFirst: foldersFirst)
                }
                deliver(listing, true)
            } catch {
                // 取消时该任务已与窗格脱钩。其他分支读取失败由 walk 标为未知。
                if !cancelled() { deliver(Listing(entries: rows, skipped: 1), true) }
            }
        }
        // 快速穿过目录时不启动递归任务，避免反复读取即将离开的子树。
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) { [weak self, weak task] in
            guard let self, let task, self.sizeTask === task else { return }
            Self.sizeWorker.addOperation(task)
        }
        // 小目录通常在此之前已经结束，不闪烁加载按钮。
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) { [weak self, weak task] in
            guard let self, let task, self.sizeTask === task else { return }
            self.stopButton.toolTip = L("停止统计文件夹大小")
            self.stopButton.setAccessibilityLabel(self.stopButton.toolTip)
            self.stopButton.isHidden = false
            self.busy.startAnimation(nil)
            self.needsLayout = true
            self.needsDisplay = true
        }
    }

    /// 统计只补元数据，不夺取焦点、滚动位置或编辑框。按大小排序也只在最终结果到齐时重排。
    private func applySizes(_ listing: Listing, finished: Bool) {
        needsDisplay = true
        needsLayout = true
        guard !editingName, spring == nil else {
            if finished { deferredSizes = listing }
            return
        }
        all = listing.entries
        if finished {
            notice = listing.skipped == 0 ? "" : L("{0} 个目录未能统计", listing.skipped)
            windowHost?.filterSheet?.updateSizes(from: self)
        }
        let rows = Directory.quickRows(tab.filter.apply(all, query: tab.query), text: tab.quickFilter?.text ?? "")
        if !board.updateMetadata(rows) {
            rememberScroll()
            showRows()
        }
        if isActive { windowHost?.root.info.refresh() }
    }

    private func applyDeferredSizes() {
        guard let listing = deferredSizes, !editingName, spring == nil else { return }
        deferredSizes = nil
        applySizes(listing, finished: true)
    }

    func clearSearch() {
        if tab.quickFilter != nil { stopFinding(); return }
        tab.query = ""
        if tab.filter.enabled { applyFilter(SearchFilter()) }
        else if tab.scope != nil { showCollection(nil) }
        else { filter("") }
        windowHost?.root.bar.refresh()
    }

    private func observe(_ url: URL, generation: Int) {
        // 打开网络卷可能需要时间，连文件描述符的申请也放到后台。
        worker.addOperation { [weak self] in
            let watch = DirectoryWatch(url) { [weak self] in self?.scheduleRefresh() }
            DispatchQueue.main.async {
                guard let self, self.serial == generation else { return }
                self.observer = watch
            }
        }
    }

    func showRows(reveal: Bool = false, firstMatch: Bool = false) {
        // 始终从完整清单重新计算，删除字符时可以找回上一轮隐藏的行，不需要重新读取磁盘。
        let base = tab.filter.apply(all, query: tab.query)
        let rows = Directory.quickRows(base, text: tab.quickFilter?.text ?? "")
        syncQuickBar(total: base.count, count: rows.count)
        if firstMatch { tab.selection = [] }
        board.gridWidth = CGFloat(tab.iconSize)
        board.compact = windowHost?.compact ?? false
        board.display(rows, at: tab.location, mode: tab.view, selection: tab.selection, offset: tab.scrollY)
        if firstMatch && !rows.isEmpty { board.select(0) }
        tab.selection = Set(board.selectedURLs)
        if reveal, let i = board.selected.first { board.reveal(i) }
        needsDisplay = true
    }

    func emptyMessage(for target: FileBoard) -> String {
        if target !== board || spring != nil { return L("文件夹为空") }
        if loading { return L("正在读取…") }
        if let issue { return issue }
        if tab.quickFilter != nil { return L("没有匹配的项目，按 Esc 退出快速筛选") }
        if !notice.isEmpty { return notice }
        if tab.scope == .trash { return L("没有可显示的废纸篓项目") }
        if tab.scope == .recent { return L("没有可显示的最近文件") }
        return isSearching ? L("没有匹配的文件") : L("文件夹为空")
    }

    func selectionChanged(_ source: FileBoard) {
        guard spring == nil, source === board || (isActive && parents.contains(where: { $0 === source })) else { return }
        if !source.selected.isEmpty {
            for (index, column) in parents.enumerated() where column !== source {
                let next = index + 1 < parents.count ? parents[index + 1].location : tab.location
                column.highlightPath(next)
            }
        }
        if source !== board {
            // 上级列取得焦点时撤下末列选择，空白和多选都不能把 F2、复制或移动交回旧项目。
            if !board.selected.isEmpty { board.select(nil) }
            let single = source.selected.count == 1 ? source.selectedItem?.url : nil
            windowHost?.renameTarget = .column(source, single)
            return
        }
        if case .column(let target, _, _) = windowHost?.renameTarget, target.pane === self {
            windowHost?.renameTarget = nil
        }
        tab.selection = Set(board.selectedURLs)
        needsDisplay = true
        if isActive { windowHost?.selectionChanged() }
    }

    func open(_ item: Entry) {
        if inTrash { NSWorkspace.shared.activateFileViewerSelecting([item.url]) }
        else if item.folder { go(item.url) }
        else if NSWorkspace.shared.open(item.url) { windowHost?.recentFiles.record(item.url) }
    }

    func openSelected() {
        if let item = board.selectedItem { open(item) }
    }

    /// “进入文件夹”只导航目录。按键和手势都不能借此打开普通文件、应用或废纸篓项目。
    func enterableFolder(at index: Int) -> URL? {
        guard !inTrash, board.items.indices.contains(index) else { return nil }
        let item = board.items[index]
        return item.folder && !item.isPackage ? item.url : nil
    }

    func enterSelectedFolder() {
        guard !reading, spring == nil, board.selected.count == 1,
              let index = board.selected.first, let url = enterableFolder(at: index) else { return }
        go(url)
    }

    func filter(_ text: String) {
        tab.quickFilter = nil
        tab.query = text
        tab.scrollY = 0
        showRows()
        selectionChanged(board)
    }

    /// 标题切换方向，箭头直接设置方向。共用后台排序，连续点选时沿用读取代数保护。
    func sort(_ key: Order, ascending: Bool? = nil) {
        activate()
        tab.ascending = ascending ?? (tab.order == key ? !tab.ascending : key == .name || key == .original)
        tab.order = key
        reorder()
    }

    func setAscending(_ ascending: Bool) { sort(tab.order, ascending: ascending) }

    func toggleFoldersFirst() {
        activate()
        tab.foldersFirst.toggle()
        reorder()
    }

    private func reorder() {
        tab.scrollY = 0
        refreshChrome()
        // 切换排序不应丢弃刚算完的大小。恢复原始顺序时仍以磁盘枚举为准。
        let reuse = !loading && issue == nil && !combinedResults && tab.order != .original &&
            !editingName && spring == nil && !all.isEmpty
        let source = reuse ? Listing(entries: all, available: availableBytes, note: notice) : nil
        read(tab.location, refreshing: true, sorting: source)
    }

    func changeMode(_ mode: ViewMode) {
        activate()
        tab.view = mode
        tab.scrollY = 0
        showRows()
        loadParents()
        refreshChrome()
        layoutSubtreeIfNeeded()
        if let i = board.selected.first { board.reveal(i) }
    }

    @objc private func resizeGrid() {
        tab.iconSize = scale.doubleValue
        board.gridWidth = CGFloat(tab.iconSize)
        board.needsLayout = true
    }

    func refreshChrome() {
        tabs.needsLayout = true
        tabs.needsDisplay = true
        retry.isHidden = issue == nil
        address.refresh()
        scale.isHidden = tab.view != .grid || (!measuring && !stopButton.isHidden)
        scale.doubleValue = tab.iconSize
        needsLayout = true
        needsDisplay = true
        windowHost?.updateChrome()
    }

    func showChildren(of parent: URL, from view: NSView, at point: NSPoint) {
        activate()
        let token = serial, hidden = windowHost?.hiddenFiles ?? false
        worker.addOperation { [weak self, weak view] in
            let entries = Result { try Directory.read(parent, hidden: hidden).filter(\.folder) }
            DispatchQueue.main.async {
                guard let self, let view, self.serial == token, self.isActive else { return }
                let menu = NSMenu()
                switch entries {
                case .failure(let error): menu.heading(error.localizedDescription)
                case .success(let folders):
                    let chain = Set(Directory.ancestors(self.tab.location).map(\.path))
                    for item in Directory.sorted(folders, order: .name, ascending: true) {
                        menu.add(item.name, icon: "folder", checked: chain.contains(item.url.path)) { [weak self] in self?.go(item.url) }
                    }
                    if folders.isEmpty { menu.heading(L("没有子文件夹")) }
                }
                menu.popUp(positioning: nil, at: point, in: view)
            }
        }
    }

    /// 只取与当前目录最接近的两级，避免打开深层路径时扫描整个祖先链。
    private func clearParents() {
        if case .column(let target, _, _) = windowHost?.renameTarget, target.pane === self {
            windowHost?.renameTarget = nil
        }
        parents.forEach { $0.removeFromSuperview() }
        parents = []
        needsLayout = true
    }

    private func loadParents() {
        // 鼠标进入目录或刷新清单后，原列会被替换。只迁移仍在本栏的显式选择，绝不按行号恢复。
        var requested: (file: URL, entered: Bool)?
        if isActive, case .column(let target, let file?, let entered) = windowHost?.renameTarget, target.pane === self {
            requested = (file, entered)
        }
        clearParents()
        guard columns && !combinedResults else { return }
        let chain = Array(Directory.ancestors(tab.location).suffix(3))
        let hidden = windowHost?.hiddenFiles ?? false
        for (i, url) in chain.dropLast().enumerated() {
            let column = FileBoard()
            column.ancestor = true
            column.pane = self
            column.display([], at: url, mode: .columns, selection: [], offset: 0)
            fileArea.rows.addSubview(column, positioned: .below, relativeTo: board)
            parents.append(column)
            let selected = chain[i + 1]
            if let requested, requested.file.deletingLastPathComponent().standardizedFileURL.path == url.path {
                if !board.selected.isEmpty { board.select(nil) }
                windowHost?.renameTarget = .column(column, requested.file, entered: requested.entered)
            }
            worker.addOperation { [weak column] in
                let rows = (try? Directory.read(url, hidden: hidden)) ?? []
                let sorted = Directory.sorted(rows, order: .name, ascending: true)
                DispatchQueue.main.async {
                    guard let column else { return }
                    // 等待磁盘时用户可能切换了栏、侧栏或标签页。这里只读目标，不重新夺回焦点。
                    if case .column(let target, let file?, _) = column.pane?.windowHost?.renameTarget, target === column {
                        column.display(sorted, at: url, mode: .columns, selection: [file], offset: 0)
                    } else {
                        column.display(sorted, at: url, mode: .columns, selection: [], offset: 0)
                        column.highlightPath(selected)
                    }
                    if let i = column.selected.first { column.reveal(i) }
                }
            }
        }
    }

    /// 在已有画布上临时展开，而不替换拖放源。取消时恢复进入第一层前的完整选择和偏移。
    func springOpen(_ url: URL, on target: FileBoard, completed: @escaping () -> Void) {
        springVersion += 1
        let token = springVersion
        let hidden = windowHost?.hiddenFiles ?? false
        worker.addOperation { [weak self, weak target] in
            guard let rows = try? Directory.read(url, hidden: hidden) else { return }
            let sorted = Directory.sorted(rows, order: .name, ascending: true)
            DispatchQueue.main.async {
                guard let self, let target, self.springVersion == token else { return }
                if self.spring == nil {
                    self.spring = (target, target.location, target.items, Set(target.selectedURLs), target.scroll.contentView.bounds.origin.y)
                }
                target.display(sorted, at: url, mode: target.mode, selection: [], offset: 0)
                completed()
                self.needsDisplay = true
            }
        }
    }

    // 定时任务触发后目录可能还在读取。鼠标移走时让旧结果失效，保留已经展开的层级。
    func cancelPendingSpring() { springVersion += 1 }

    func hasSpring(on target: FileBoard) -> Bool { spring?.view === target }

    func cancelSpring(on target: FileBoard?) {
        springVersion += 1
        guard let state = spring, target == nil || state.view === target else { return }
        spring = nil
        state.view.display(state.rows, at: state.location, mode: state.view.mode, selection: state.selection, offset: state.offset)
        needsDisplay = true
        if refreshAfterRead { refreshAfterRead = false; scheduleRefresh() }
        else { applyDeferredSizes() }
    }
}
