import AppKit
import Quartz

final class BrowserWindow: NSWindow {
    private(set) var normalFrame: NSRect?

    override func zoom(_ sender: Any?) {
        // 系统只在当前窗口的生命周期内记住还原尺寸，退出时还需要保存这份位置。
        if frame != screen?.visibleFrame { normalFrame = frame }
        super.zoom(sender)
    }

    /// 只接管标题区空白和品牌上的双击，单击拖动、搜索框和窗口按钮仍由系统处理。
    func isTitleBackground(_ point: NSPoint) -> Bool {
        guard let root = contentView as? WindowContent else { return false }
        let local = root.convert(point, from: nil)
        guard root.bounds.contains(local), local.y < Palette.header, local.x >= 80 else { return false }
        if !root.sidebar.isHidden && root.sidebar.frame.contains(local) { return true }
        return root.bar.hitTest(local) === root.bar
    }

    override func sendEvent(_ event: NSEvent) {
        if event.type == .leftMouseDown, event.clickCount == 2, attachedSheet == nil,
           isTitleBackground(event.locationInWindow) {
            zoom(nil)
            return
        }
        super.sendEvent(event)
    }
}

/// 仅在应用内协调两栏。窗口尺寸、收藏及显示偏好属于当前用户，访问记录不写入磁盘。
final class TwinlyWindow: NSWindowController, NSWindowDelegate {
    private(set) var left: BrowserPane
    private(set) var right: BrowserPane
    var active: BrowserPane
    var other: BrowserPane { active === left ? right : left }
    let root = WindowContent()
    let shortcuts: ShortcutSettings
    let folderApps: FolderApplications
    let defaults: UserDefaults
    // 窗口测试使用系统分配的独立剪贴板，不读取或替换用户当前的剪贴板内容。
    let pasteboard: NSPasteboard
    var dual = true
    var sidebarVisible = true
    var infoVisible = false
    var ageColors = true
    var compact = false
    var hiddenFiles = false
    weak var browsers: BrowserWindows?
    private let files: WindowFiles
    var canReceiveLocations: Bool { window?.attachedSheet == nil && !inlineName.isEditing }
    var peers: [TwinlyWindow] { browsers?.all ?? [self] }
    var running: Bool {
        get { files.running }
        set { files.running = newValue }
    }
    var visits = Visits()
    var favorites: Favorites {
        get { files.favorites }
        set { files.favorites = newValue }
    }
    var volumes: [URL] = []
    var undoSteps: FileHistory {
        get { files.history }
        set { files.history = newValue }
    }
    var recycleBin: RecycleBin
    var cutStamp: Int? {
        get { files.cutStamp }
        set { files.cutStamp = newValue }
    }
    var look: LookPanel?
    private var noticeToken = 0
    private var monitor: Any?
    let isolated: Bool
    var recentFiles: Visits {
        get { files.recent }
        set { files.recent = newValue }
    }
    var coloredFiles: Set<URL> {
        get { files.colored }
        set { files.colored = newValue }
    }
    var trashIndex: TrashIndex {
        get { files.trashIndex }
        set { files.trashIndex = newValue }
    }
    var filterSheet: FilterSheet?
    let navigationGestures = NavigationGestures()
    let inlineName = InlineRename()
    // 自绘区域保留文件画布的键盘响应链。另记最近明确选择的对象，防止文件命令误用旧选择。
    var renameTarget: RenameTarget? {
        didSet {
            guard renameTarget != oldValue else { return }
            root.sidebar.content.needsDisplay = true
            left.tabs.needsDisplay = true
            right.tabs.needsDisplay = true
            active.board.canvas.needsDisplay = true
            active.parents.forEach { $0.canvas.needsDisplay = true }
            root.bar.updateSelection()
        }
    }
    let finderQueue = DispatchQueue(label: "io.github.bsqgm.Twinly.finder", qos: .userInitiated)

    init(leftURL: URL = Directory.home, rightURL: URL = Directory.documents,
         preferences: UserDefaults = .standard, isolated: Bool = false, owner: BrowserWindows? = nil,
         restoring session: WindowSession? = nil) {
        self.isolated = isolated
        browsers = owner
        files = owner?.files ?? WindowFiles(preferences)
        recycleBin = isolated ? RecycleBin { _ in throw FileIssue("测试不能使用系统废纸篓。") } : .system
        shortcuts = owner?.shortcuts ?? ShortcutSettings(preferences)
        folderApps = owner?.folderApps ?? FolderApplications(defaults: preferences)
        self.defaults = preferences
        pasteboard = isolated ? NSPasteboard.withUniqueName() : .general
        let primary = BrowserPane(start: leftURL, mode: .list)
        left = primary
        active = primary
        right = BrowserPane(start: rightURL, mode: .grid)
        let display = NSScreen.main?.visibleFrame.size ?? NSSize(width: 1440, height: 900)
        let size = NSSize(width: min(1420, max(920, display.width * 0.94)), height: min(940, max(560, display.height * 0.90)))
        let window = BrowserWindow(contentRect: NSRect(origin: .zero, size: size),
                              styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
                              backing: .buffered, defer: false)
        super.init(window: window)
        window.title = "Twinly"
        window.titleVisibility = .hidden
        window.titlebarAppearsTransparent = true
        window.titlebarSeparatorStyle = .none
        // 让系统按统一工具栏的高度摆放窗口按钮，自绘控件仍由内容视图响应。
        window.toolbarStyle = .unified
        window.toolbar = NSToolbar(identifier: "Twinly.Main")
        // 绿色按钮和“窗口 > 缩放”共用系统缩放，交给 AppKit 记住每个窗口的还原位置。
        window.collectionBehavior = [.fullScreenNone]
        window.isReleasedWhenClosed = false
        window.minSize = NSSize(width: 940, height: 540)
        window.delegate = self
        window.center()
        let firstWindow = owner?.all.isEmpty ?? true
        if firstWindow && !isolated && session == nil { window.setFrameAutosaveName("Twinly.Main") }
        if let session {
            session.restore(into: self)
        } else if firstWindow, let data = defaults.data(forKey: "pinnedTabs"),
           let pins = try? JSONDecoder().decode([[BrowserTab.SavedPage]].self, from: data), pins.count == 2 {
            left.book.restore(pins[0])
            right.book.restore(pins[1])
        }
        ageColors = !defaults.bool(forKey: "plainTime")
        compact = defaults.bool(forKey: "compact")
        let theme = defaults.string(forKey: "theme")
        if theme == "light" { window.appearance = NSAppearance(named: .aqua) }
        if theme == "dark" { window.appearance = NSAppearance(named: .darkAqua) }
        left.windowHost = self
        right.windowHost = self
        root.configure(self)
        window.contentView = root
        root.needsLayout = true
        root.layoutSubtreeIfNeeded()
        if !isolated {
            let center = NSWorkspace.shared.notificationCenter
            for name in [NSWorkspace.didMountNotification, NSWorkspace.didUnmountNotification, NSWorkspace.didRenameVolumeNotification] {
                center.addObserver(self, selector: #selector(volumesChanged), name: name, object: nil)
            }
            volumesChanged()
        }
        updateChrome()
    }

    required init?(coder: NSCoder) { fatalError("仅使用代码创建") }

    func start() {
        left.start()
        right.start()
        activate(active)
        if !isolated && monitor == nil {
            monitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown, .leftMouseDown, .rightMouseDown, .otherMouseDown, .otherMouseUp, .scrollWheel]) { [weak self] event in
                guard let self else { return event }
                return self.route(event) ? nil : event
            }
        }
    }

    @objc private func volumesChanged() {
        volumes = FileManager.default.mountedVolumeURLs(includingResourceValuesForKeys: nil, options: [.skipHiddenVolumes]) ?? []
        root.sidebar.update()
    }

    /// 左右两侧分别存储。最后一个固定页被取消后同时删除本机中的路径。
    func savePins() {
        if let browsers { browsers.savePins(); return }
        Self.storePins([left.book.pins, right.book.pins], in: defaults)
    }

    static func storePins(_ pins: [[BrowserTab.SavedPage]], in defaults: UserDefaults) {
        if pins.allSatisfy({ $0.isEmpty }) {
            defaults.removeObject(forKey: "pinnedTabs")
        } else if let bytes = try? JSONEncoder().encode(pins) {
            defaults.set(bytes, forKey: "pinnedTabs")
        }
    }

    func windowShouldClose(_ sender: NSWindow) -> Bool {
        if running { announce(L("正在处理文件，完成后再关闭")); return false }
        return true
    }

    func windowWillUseStandardFrame(_ window: NSWindow, defaultFrame newFrame: NSRect) -> NSRect {
        // 取当前显示器的可用区域，避开菜单栏和 Dock。窗口尚未关联屏幕时沿用系统建议。
        window.screen?.visibleFrame ?? newFrame
    }

    func windowDidResignKey(_ notification: Notification) {
        navigationGestures.cancel()
        inlineName.cancelPending()
    }

    func windowDidBecomeMain(_ notification: Notification) {
        browsers?.becameMain(self)
    }

    func windowWillClose(_ notification: Notification) {
        navigationGestures.cancel()
        inlineName.cancel(refocus: false)
        if let browsers { browsers.closed(self) } else { savePins() }
        left.stopReading()
        right.stopReading()
        if isolated { pasteboard.releaseGlobally() }
        if let monitor { NSEvent.removeMonitor(monitor); self.monitor = nil }
        NSWorkspace.shared.notificationCenter.removeObserver(self)
        look?.close()
        look = nil
    }

    /// 切换到侧栏或标签页后原选择仍保留，使用非活动颜色，并让第一次点击先切回文件区。
    func hasFileFocus(_ board: FileBoard) -> Bool {
        guard board.pane === active else { return false }
        if case .column(let column, _, _) = renameTarget { return column === board }
        return renameTarget == nil
    }

    func activate(_ pane: BrowserPane) {
        renameTarget = nil
        setActivePane(pane)
        window?.makeFirstResponder(pane.board.canvas)
    }

    /// 点击另一侧的快速筛选输入框时只切换活动栏，不抢走正在编辑的文本焦点。
    func setActivePane(_ pane: BrowserPane) {
        if active !== pane {
            inlineName.cancelPending()
            active.address.stopEditing()
            active = pane
            if !dual {
                other.updateMeasurementVisibility()
                active.updateMeasurementVisibility()
            }
            if pane.tab.scope == nil { visits.record(pane.tab.location) }
            root.needsLayout = true
        }
        updateChrome()
    }

    func updateChrome() {
        window?.title = "\(favorites.tabTitle(active.tab)) — Twinly"
        for pane in [left, right] {
            pane.tabs.needsDisplay = true
            pane.board.canvas.needsDisplay = true
            pane.parents.forEach { $0.canvas.needsDisplay = true }
            pane.address.refresh()
        }
        root.sidebar.update()
        root.bar.refresh()
        selectionChanged()
    }

    func selectionChanged() {
        root.bar.updateSelection()
        root.info.refresh()
        if let look, look.isVisible, let item = active.board.selectedItem {
            look.display(item.url)
        }
    }

    func moveTab(from source: BrowserPane, index: Int, into target: BrowserPane?, at position: Int) {
        let dest = target ?? (source === left ? right : left)
        if source === dest {
            source.changeTabs { source.book.move(index, to: dest.book, insertion: position) }
        } else {
            dual = true
            source.changeTabs { source.book.move(index, to: dest.book, insertion: position) }
            dest.start()
            activate(dest)
        }
        root.needsLayout = true
    }

    func swapSides() {
        let original = left
        left = right
        right = original
        root.ratio = 1 - root.ratio
        savePins()
        root.needsLayout = true
        updateChrome()
    }

    func toggleSidebar() { sidebarVisible.toggle(); root.needsLayout = true; updateChrome() }
    func toggleDual() {
        dual.toggle()
        other.updateMeasurementVisibility()
        root.needsLayout = true
        updateChrome()
    }
    func toggleInfo() { infoVisible.toggle(); root.needsLayout = true; updateChrome() }
    func enableHidden() { if !hiddenFiles { toggleHidden() } }
    func toggleHidden() {
        hiddenFiles.toggle()
        left.reload()
        right.reload()
    }

    func cycleAppearance() {
        let dark = root.effectiveAppearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
        window?.appearance = NSAppearance(named: dark ? .aqua : .darkAqua)
        defaults.set(dark ? "light" : "dark", forKey: "theme")
        updateChrome()
    }

    func announce(_ text: String) {
        noticeToken += 1
        let current = noticeToken
        root.notice.message = text
        root.needsLayout = true
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.9) { [weak self] in
            guard let self, current == self.noticeToken, !self.running else { return }
            self.root.notice.message = ""
        }
    }

    func report(_ title: String, _ message: String) {
        guard let window, window.attachedSheet == nil, !isolated else { announce(title); return }
        let alert = NSAlert()
        alert.messageText = title
        alert.informativeText = message
        alert.alertStyle = .warning
        alert.addButton(withTitle: L("好"))
        alert.beginSheetModal(for: window)
    }

    func quickLook(_ item: URL? = nil) {
        if let look, look.isVisible { look.close(); return }
        guard let url = item ?? active.board.selectedItem?.url else { return }
        let panel = look ?? LookPanel()
        look = panel
        panel.display(url)
        panel.center()
        panel.makeKeyAndOrderFront(nil)
    }

    func help() {
        guard let window, window.attachedSheet == nil else { return }
        let guide = ShortcutGuide(settings: shortcuts)
        window.beginSheet(guide) { [weak guide] _ in guide?.stopEditing() }
        guide.makeFirstResponder(guide.search)
    }
}

/// 快速查看采用系统 Quick Look，切换选择时复用同一面板。关闭后不再持有文件预览。
final class LookPanel: NSPanel {
    private let preview = QLPreviewView(frame: .zero, style: .normal)
    private var shown: URL?

    init() {
        super.init(contentRect: NSRect(x: 0, y: 0, width: 760, height: 540),
                   styleMask: [.titled, .closable, .resizable], backing: .buffered, defer: false)
        isReleasedWhenClosed = false
        isFloatingPanel = true
        preview?.shouldCloseWithWindow = false
        preview?.autostarts = false
        contentView = preview
    }

    func display(_ url: URL) {
        guard shown != url else { return }
        title = url.lastPathComponent
        shown = url
        preview?.previewItem = url as NSURL
    }

    /// 面板可用标准 ⌘W 关闭，并同时接受自定义的预览和关闭快捷键。
    func handleClose(_ event: NSEvent, shortcuts: ShortcutSettings) -> Bool {
        guard event.type == .keyDown else { return false }
        let action = shortcuts.action(for: event)
        guard event.keyCode == 53 || action == .preview || action == .closeTab ||
                KeyChord(event: event)?.keys == ["⌘", "W"] else { return false }
        if !event.isARepeat { close() }
        return true
    }

    override func close() {
        preview?.previewItem = nil
        shown = nil
        super.close()
    }
}
