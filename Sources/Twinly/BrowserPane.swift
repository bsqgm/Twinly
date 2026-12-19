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
    let board = FileBoard()
    var parents: [FileBoard] = []
    let scale = NSSlider(value: 140, minValue: 83, maxValue: 240, target: nil, action: nil)
    let seek = NSSearchField()
    let matchCount = NSTextField(labelWithString: "")
    let retry = ToolButton("arrow.clockwise", "重新读取")
    let busy = NSProgressIndicator()
    private let worker = OperationQueue()
    private var serial = 0
    private var observer: DirectoryWatch?
    private var refreshTask: DispatchWorkItem?
    private var refreshAfterRead = false
    private var loading = false
    private var issue: String?
    private var all: [Entry] = []
    private var springVersion = 0
    var spring: (view: FileBoard, location: URL, rows: [Entry], selection: Set<URL>, offset: CGFloat)?
    var findTimer: Timer?
    var matched: [Int] = []
    var matchIndex = 0
    var columns: Bool { tab.view == .columns }
    var isSearching: Bool { !tab.query.isEmpty }

    init(start: URL, mode: ViewMode) {
        book = TabBook(BrowserTab(start, view: mode))
        super.init(frame: .zero)
        worker.maxConcurrentOperationCount = 2
        worker.qualityOfService = .userInitiated
        tabs.pane = self
        address.pane = self
        board.pane = self
        install(tabs, address, board, busy, retry, scale, seek, matchCount)
        busy.style = .spinning
        busy.controlSize = .small
        busy.isDisplayedWhenStopped = false
        retry.isHidden = true
        retry.invoke = { [weak self] in self?.reload() }
        scale.target = self
        scale.action = #selector(resizeGrid)
        scale.toolTip = "缩略图大小"
        seek.isHidden = true
        seek.placeholderString = "键入名称定位"
        seek.delegate = self
        seek.focusRingType = .none
        matchCount.isHidden = true
        matchCount.font = .monospacedDigitSystemFont(ofSize: 11, weight: .medium)
        matchCount.textColor = .secondaryLabelColor
        matchCount.alignment = .right
        setAccessibilityLabel("文件浏览区")
    }

    required init?(coder: NSCoder) { fatalError("仅使用代码创建") }

    override func layout() { super.layout(); arrangePane() }
    override func draw(_ dirtyRect: NSRect) { paintPane() }
    override func mouseDown(with event: NSEvent) { hitHeader(event) }

    func activate() { windowHost?.activate(self) }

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
            windowHost?.announce("请先取消固定")
            return
        }
        changeTabs { book.close(i) }
    }
    func reopen() { changeTabs { book.reopen() } }
    func selectTab(_ i: Int) { changeTabs { book.select(i) } }
    func back() { if let url = tab.back.last { go(url, via: .back) } }
    func forward() { if let url = tab.forward.last { go(url, via: .forward) } }
    func up() {
        guard tab.location.path != "/" else { return }
        go(tab.location.deletingLastPathComponent())
    }

    func go(_ url: URL, via: BrowserTab.Navigation = .visit, selecting: URL? = nil) {
        activate()
        read(url, via: via, selecting: selecting)
    }

    func resolve(_ text: String) {
        let base = tab.location
        let generation = serial
        activate()
        worker.addOperation { [weak self] in
            let result = Result { try Directory.resolve(text, from: base) }
            DispatchQueue.main.async {
                guard let self, generation == self.serial else { return }
                switch result {
                case .success(let path):
                    if path.file?.lastPathComponent.hasPrefix(".") == true { self.windowHost?.enableHidden() }
                    self.go(path.folder, selecting: path.file)
                case .failure(let error): self.windowHost?.report("无法前往该位置", error.localizedDescription)
                }
            }
        }
    }

    /// 文件监视事件不会抢占正在进行的导航。连续写入只触发一次合并后的刷新。
    func scheduleRefresh() {
        refreshTask?.cancel()
        let task = DispatchWorkItem { [weak self] in
            guard let self else { return }
            if self.loading || self.spring != nil { self.refreshAfterRead = true }
            else { self.reload() }
        }
        refreshTask = task
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.28, execute: task)
    }

    func reload(selecting url: URL? = nil) {
        rememberScroll()
        read(tab.location, selecting: url, refreshing: true)
    }

    private func read(_ url: URL, via: BrowserTab.Navigation = .visit, selecting: URL? = nil,
                      refreshing: Bool = false, newTab: Bool = false) {
        serial += 1
        let generation = serial
        let hidden = windowHost?.hiddenFiles ?? false
        let order = tab.order, asc = tab.ascending
        worker.cancelAllOperations()
        refreshTask?.cancel()
        cancelSpring(on: nil)
        stopFinding()
        loading = true
        busy.startAnimation(nil)
        if newTab {
            observer = nil
            all = []
            issue = nil
            board.display([], at: url, mode: tab.view, selection: [], offset: 0)
            clearParents()
            refreshChrome()
        }
        let task = BlockOperation()
        task.addExecutionBlock { [weak self, weak task] in
            let result = Result { () -> [Entry] in
                let items = try Directory.read(url, hidden: hidden) { task?.isCancelled != false }
                return Directory.sorted(items, order: order, ascending: asc)
            }
            guard task?.isCancelled == false else { return }
            DispatchQueue.main.async {
                guard let self, self.serial == generation else { return }
                self.busy.stopAnimation(nil)
                self.loading = false
                switch result {
                case .success(let rows):
                    self.issue = nil
                    self.tab.arrive(url, via: via)
                    if let selecting {
                        self.tab.query = ""
                        self.tab.selection = [selecting]
                    }
                    self.all = rows
                    self.showRows(reveal: selecting != nil || (!refreshing && !newTab))
                    self.loadParents()
                    self.observe(url, generation: generation)
                    if self.isActive && !refreshing { self.windowHost?.visits.record(url) }
                case .failure(let error):
                    if newTab || refreshing {
                        // 当前目录已经不可访问时，不能继续把上个目录的数据当作有效项展示。
                        self.issue = "无法读取「\(Directory.title(url))」"
                        self.all = []
                        self.clearParents()
                        self.showRows()
                        self.retry.toolTip = error.localizedDescription
                    } else {
                        self.windowHost?.report("无法打开「\(Directory.title(url))」", error.localizedDescription)
                    }
                }
                self.refreshChrome()
                if self.refreshAfterRead {
                    self.refreshAfterRead = false
                    self.scheduleRefresh()
                }
            }
        }
        worker.addOperation(task)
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

    func showRows(reveal: Bool = false) {
        let rows = Directory.filter(all, by: tab.query)
        board.gridWidth = CGFloat(tab.iconSize)
        board.compact = windowHost?.compact ?? false
        board.display(rows, at: tab.location, mode: tab.view, selection: tab.selection, offset: tab.scrollY)
        tab.selection = Set(board.selectedURLs)
        if reveal, let i = board.selected.first { board.reveal(i) }
        needsDisplay = true
    }

    func emptyMessage(for target: FileBoard) -> String {
        if target !== board || spring != nil { return "文件夹为空" }
        if loading { return "正在读取…" }
        if let issue { return issue }
        return tab.query.isEmpty ? "文件夹为空" : "没有匹配的文件"
    }

    func selectionChanged(_ source: FileBoard) {
        guard source === board, spring == nil else { return }
        tab.selection = Set(board.selectedURLs)
        needsDisplay = true
        if isActive { windowHost?.selectionChanged() }
    }

    func open(_ item: Entry) {
        if item.folder { go(item.url) }
        else { NSWorkspace.shared.open(item.url) }
    }

    func openSelected() {
        if let item = board.selectedItem { open(item) }
    }

    func filter(_ text: String) {
        tab.query = text
        tab.scrollY = 0
        showRows()
        selectionChanged(board)
    }

    func sort(_ key: Order) {
        if tab.order == key { tab.ascending.toggle() }
        else { tab.order = key; tab.ascending = key == .name }
        reload()
    }

    func setAscending(_ ascending: Bool) { tab.ascending = ascending; reload() }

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
        scale.isHidden = tab.view != .grid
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
                    if folders.isEmpty { menu.heading("没有子文件夹") }
                }
                menu.popUp(positioning: nil, at: point, in: view)
            }
        }
    }

    /// 只取与当前目录最接近的两级，避免打开深层路径时扫描整个祖先链。
    private func clearParents() {
        parents.forEach { $0.removeFromSuperview() }
        parents = []
        needsLayout = true
    }

    private func loadParents() {
        clearParents()
        guard columns else { return }
        let chain = Array(Directory.ancestors(tab.location).suffix(3))
        let hidden = windowHost?.hiddenFiles ?? false
        for (i, url) in chain.dropLast().enumerated() {
            let column = FileBoard()
            column.ancestor = true
            column.pane = self
            column.display([], at: url, mode: .columns, selection: [], offset: 0)
            addSubview(column, positioned: .below, relativeTo: board)
            parents.append(column)
            let selected = chain[i + 1]
            worker.addOperation { [weak column] in
                let rows = (try? Directory.read(url, hidden: hidden)) ?? []
                let sorted = Directory.sorted(rows, order: .name, ascending: true)
                DispatchQueue.main.async {
                    guard let column else { return }
                    column.display(sorted, at: url, mode: .columns, selection: [selected], offset: 0)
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
    }
}
