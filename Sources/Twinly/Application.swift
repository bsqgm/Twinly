import AppKit
import Carbon

@main
@MainActor
final class TwinlyApp: NSObject, NSApplicationDelegate {
    private lazy var browsers = BrowserWindows()
    private lazy var integration = SystemIntegration { [weak self] folder in
        self?.receiveLocations([folder])
    }
    private var settings: IntegrationSettings?
    // 所有窗口共用同一个更新会话。安装即将重启前再次检查全局文件任务。
    private lazy var updates = SoftwareUpdates { [weak self] in
        guard let self else { return false }
        if self.browsers.files.running {
            self.browsers.front?.announce(L("文件操作完成后可退出"))
            return false
        }
        return true
    }
    // 服务、Dock 和显示事件都可能早于应用启动完成。分别保存意图，避免把“显示文件夹”误当作“进入”。
    private var pending: [([URL], Bool)] = []
    private var ready = false

    static func main() {
        // 只写 Twinly 自己的域。即使外部查看器指向 Twinly，应用内“在 Finder 中显示”仍直达访达。
        UserDefaults.standard.set("com.apple.finder", forKey: FileViewerChoice.key)
        let app = NSApplication.shared
        if let icon = applicationIcon() { app.applicationIconImage = icon }
        let delegate = TwinlyApp()
        app.setActivationPolicy(.regular)
        app.delegate = delegate
        withExtendedLifetime(delegate) { app.run() }
    }

    static func applicationIcon() -> NSImage? {
        if let url = Bundle.main.url(forResource: "Twinly", withExtension: "icns") {
            return NSImage(contentsOf: url)
        }
        #if SWIFT_PACKAGE
        // 直接 swift run 时没有应用包，使用与正式图标相同的源图。
        return Bundle.module.url(forResource: "Twinly", withExtension: "png").flatMap(NSImage.init(contentsOf:))
        #else
        return nil
        #endif
    }

    func applicationWillFinishLaunching(_ notification: Notification) {
        registerRevealHandler()
        NSApp.servicesProvider = self
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.mainMenu = makeMenu()
        ready = true
        integration.start()
        let launch = NSAppleEventManager.shared().currentAppleEvent
        let login = launch?.eventID == AEEventID(kAEOpenApplication) &&
            launch?.paramDescriptor(forKeyword: AEKeyword(keyAEPropData))?.enumCodeValue == OSType(keyAELaunchedAsLogInItem)
        // 登录启动时等首次激活再安排官网检查或请求 Sparkle 许可。start 可重复调用。
        if !login { updates.start() }
        if pending.isEmpty {
            // 登录启动时先在后台等待，用户主动点击 Dock 才显示窗口。
            if !login { browsers.reopen() }
        } else {
            for (urls, reveal) in pending { browsers.receive(urls, reveal: reveal) }
            pending.removeAll()
        }
    }

    func application(_ application: NSApplication, open urls: [URL]) {
        receiveLocations(urls)
    }

    func receiveLocations(_ urls: [URL], reveal: Bool = false) {
        let files = urls.filter { $0.isFileURL }
        guard !files.isEmpty else { return }
        if ready { browsers.receive(files, reveal: reveal) }
        else { pending.append((files, reveal)) }
    }

    func showSettings(_ page: IntegrationSettings.Page = .system) {
        if settings == nil {
            settings = IntegrationSettings(integration: integration, updates: updates,
                                           folderApps: browsers.folderApps, shortcuts: browsers.shortcuts)
        }
        settings?.present(page)
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        if ready { browsers.reopen() }
        return false
    }

    func applicationDidBecomeActive(_ notification: Notification) {
        if ready { integration.refresh(); browsers.folderApps.refresh(); updates.start() }
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        !browsers.options.desktop
    }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        if browsers.files.running {
            browsers.front?.announce(L("文件操作完成后可退出"))
            return .terminateCancel
        }
        browsers.prepareForTermination()
        return .terminateNow
    }

    func applicationWillTerminate(_ notification: Notification) {
        integration.stop()
    }

    func makeMenu(_ initial: TwinlyWindow? = nil) -> NSMenu {
        let shortcuts = initial?.shortcuts ?? browsers.shortcuts
        let root = ShortcutMenu()
        root.shortcuts = shortcuts
        func group(_ title: String) -> NSMenu {
            let item = NSMenuItem()
            let menu = NSMenu(title: title)
            item.submenu = menu
            root.addItem(item)
            return menu
        }
        // 每次执行命令再确定前台窗口，避免菜单闭包一直操作最早创建的窗口。
        let front: () -> TwinlyWindow? = { [weak self, weak initial] in
            guard let host = initial ?? self?.browsers.front,
                  initial != nil || (NSApp.keyWindow === host.window && host.window?.attachedSheet == nil) else { return nil }
            return host
        }
        func command(_ action: @escaping (TwinlyWindow) -> Void) -> () -> Void {
            { if let host = front() { action(host) } }
        }
        @discardableResult
        func key(_ menu: NSMenu, _ title: String, _ id: ShortcutAction) -> NSMenuItem {
            let item = menu.add(title, icon: id.menuIcon, action: command { $0.performShortcut(id) })
            shortcuts.bind(id, to: item)
            return item
        }
        let app = group("Twinly")
        app.addItem(withTitle: L("关于 Twinly"), action: #selector(NSApplication.orderFrontStandardAboutPanel(_:)),
                    keyEquivalent: "").image = menuIcon("info.circle")
        app.add(L("检查更新…"), icon: "arrow.triangle.2.circlepath") { [weak self] in self?.updates.check() }
        app.divider()
        shortcuts.bind(.settings, to: app.add(L("设置…"), icon: ShortcutAction.settings.menuIcon) { [weak self] in self?.showSettings() })
        app.divider()
        app.addItem(withTitle: L("隐藏 Twinly"), action: #selector(NSApplication.hide(_:)), keyEquivalent: "h").image = menuIcon("eye.slash")
        app.addItem(withTitle: L("退出 Twinly"), action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q").image = menuIcon("power")

        let file = group(L("文件"))
        shortcuts.bind(.newWindow, to: file.add(L("新建窗口"), icon: ShortcutAction.newWindow.menuIcon) { [weak self] in self?.browsers.create() })
        key(file, L("新建标签页"), .newTab)
        shortcuts.bind(.closeTab, to: file.add(L("关闭预览或标签页"), icon: ShortcutAction.closeTab.menuIcon) { [weak self, weak initial] in
            if let panel = NSApp.keyWindow as? LookPanel { panel.close(); return }
            if let key = NSApp.keyWindow, key === self?.settings?.window { key.performClose(nil); return }
            guard let host = initial ?? self?.browsers.front, NSApp.keyWindow === host.window,
                  host.window?.attachedSheet == nil else { return }
            host.performShortcut(.closeTab)
        })
        let reopen = key(file, L("恢复关闭的标签页"), .reopen)
        file.divider()
        key(file, L("新建文件夹"), .newFolder)
        key(file, L("新建文件"), .newFile)
        let templates = TemplateMenu { [weak self, weak initial] in initial ?? self?.browsers.front }
        file.addSubmenu(L("从模板新建"), icon: "doc.on.doc", submenu: templates)
        key(file, L("打开"), .open)
        let terminal = key(file, L("在终端中打开当前文件夹"), .terminal)
        key(file, L("重命名"), .rename)
        key(file, L("复制完整路径"), .copyPath)
        key(file, L("快速查看"), .preview)
        key(file, L("移到废纸篓…"), .trash)

        let edit = group(L("编辑"))
        for (name, id, selector) in ShortcutMenu.editActions {
            let item = edit.addItem(withTitle: name, action: NSSelectorFromString(selector), keyEquivalent: "")
            item.image = menuIcon(id.menuIcon)
            shortcuts.bind(id, to: item)
        }
        let view = group(L("显示"))
        key(view, ViewMode.list.title, .list)
        key(view, ViewMode.grid.title, .grid)
        key(view, ViewMode.columns.title, .columns)
        view.divider()
        key(view, L("切换侧栏"), .sidebar)
        key(view, L("切换双栏"), .dual)
        key(view, L("显示或隐藏简介"), .info)
        key(view, L("切换隐藏文件显示"), .hidden)
        let measurement = view.add(L("切换文件夹大小统计"), icon: "sum", action: command { host in host.active.toggleMeasurement() })
        key(view, L("刷新"), .reload)
        // 主菜单跨窗口常驻。展开时再读取当前栏，避免沿用另一栏的历史和统计开关。
        file.delegate = root
        view.delegate = root
        root.updateWindowCommands = { [weak terminal, weak reopen, weak measurement] in
            let pane = front()?.active
            let folder = pane?.tab.currentFolder
            terminal?.isEnabled = folder != nil
            terminal?.toolTip = folder?.path
            reopen?.isEnabled = pane?.book.lastClosed != nil
            measurement?.updateMeasurement(for: pane?.tab)
        }
        root.updateWindowCommands?()

        let go = group(L("前往"))
        key(go, L("后退"), .back)
        key(go, L("前进"), .forward)
        key(go, L("编辑路径"), .path)
        key(go, L("搜索当前目录"), .search)
        key(go, L("筛选与子目录搜索…"), .filter)
        key(go, L("切换收藏"), .favorite)
        go.add(L("最近使用的文件"), icon: "clock", action: command { host in host.active.showCollection(.recent) })
        go.add(L("废纸篓"), icon: "trash", action: command { host in host.active.showCollection(.trash) })
        go.add(L("还原选中项目到原位置"), icon: "arrow.uturn.backward", action: command { host in host.restoreSelected() })
        go.add(L("还原选中项目到…"), icon: "folder", action: command { host in host.chooseRestoreFolder() })
        go.divider()
        for (name, icon, url) in Directory.shortcuts { go.add(name, icon: icon, action: command { host in host.active.go(url) }) }
        let window = group(L("窗口"))
        window.addItem(withTitle: L("最小化"), action: #selector(NSWindow.performMiniaturize(_:)), keyEquivalent: "m").image = menuIcon("minus.circle")
        window.addItem(withTitle: L("缩放"), action: #selector(NSWindow.performZoom(_:)), keyEquivalent: "").image = menuIcon("arrow.up.left.and.arrow.down.right")
        NSApp.windowsMenu = window
        let help = group(L("帮助"))
        help.add(L("常用操作与快捷键"), icon: "keyboard", action: command { host in host.help() })
        return root
    }
}

/// 字段编辑时始终保留系统文本快捷键，不把自定义文件操作转交给背景窗口。
private final class ShortcutMenu: NSMenu, NSMenuDelegate {
    weak var shortcuts: ShortcutSettings?
    var updateWindowCommands: (() -> Void)?

    func menuNeedsUpdate(_ menu: NSMenu) { updateWindowCommands?() }

    static let editActions: [(String, ShortcutAction, String)] = [
        (L("撤销"), .undo, "undo:"), (L("剪切"), .cut, "cut:"), (L("复制"), .copy, "copy:"),
        (L("粘贴"), .paste, "paste:"), (L("全选"), .selectAll, "selectAll:")
    ]

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        MainActor.assumeIsolated { handleKeyEquivalent(event) }
    }

    @MainActor
    private func handleKeyEquivalent(_ event: NSEvent) -> Bool {
        // 菜单也可能直接收到组合键。录入期间 ⌘Q、⌘W 等只能参与校验。
        if let editor = ShortcutGuide.recordingGuide(for: event)?.editor {
            editor.record(event)
            return true
        }
        // 部分快速预览内容自带文本视图，优先交给实际收到事件的预览窗口。
        if let panel = (event.window ?? NSApp.keyWindow) as? LookPanel, let shortcuts,
           panel.handleClose(event, shortcuts: shortcuts) { return true }
        if (event.window ?? NSApp.keyWindow)?.firstResponder is NSTextView, let shortcuts {
            if let chord = KeyChord(event: event),
               let edit = Self.editActions.first(where: { $0.1.entry.keys == chord.keys }) {
                return NSApp.sendAction(NSSelectorFromString(edit.2), to: nil, from: self)
            }
            if let action = shortcuts.action(for: event),
               shortcuts.overrides[action] != nil || [.trash, .rename, .moveHere, .copyAcross, .moveAcross, .terminal].contains(action) {
                return false
            }
        }
        return super.performKeyEquivalent(with: event)
    }
}

extension FileCanvas {
    /// 允许菜单中的系统编辑命令沿响应链到达当前栏。
    @objc func copy(_ sender: Any?) { board?.pane?.windowHost?.performShortcut(.copy) }
    @objc func cut(_ sender: Any?) { board?.pane?.windowHost?.performShortcut(.cut) }
    @objc func paste(_ sender: Any?) { board?.pane?.windowHost?.performShortcut(.paste) }
    @objc func undo(_ sender: Any?) { board?.pane?.windowHost?.undoMove() }

}

extension TwinlyWindow {
    /// 窗口内快捷键只使用应用本地事件。桌面双击由用户单独启用，生命周期与这里的窗口无关。
    func route(_ e: NSEvent) -> Bool {
        guard let window, window.attachedSheet == nil else { navigationGestures.cancel(); return false }
        // 鼠标事件不能读取 keyCode。先按事件类型分流，兼容带前进、后退侧键的鼠标。
        if e.type == .keyDown, let look, (e.window ?? NSApp.keyWindow) === look {
            if look.handleClose(e, shortcuts: shortcuts) { return true }
            let key = Int(e.keyCode)
            if (123...126).contains(key) {
                active.board.moveSelection(key == 123 || key == 126 ? -1 : 1, extend: false)
                return true
            }
            return false
        }
        guard e.window === window else { return false }
        // 等待慢点时任何新输入都应取消计时。编辑框外的点击先交还文本焦点，再由原控件处理。
        inlineName.cancelPending()
        if e.type == .scrollWheel { return navigationGestures.handle(e, in: self) }
        navigationGestures.cancel()
        if e.type == .leftMouseDown || e.type == .rightMouseDown || e.type == .otherMouseDown {
            let hit = root.superview.flatMap { $0.hitTest($0.convert(e.locationInWindow, from: nil)) }
            let disabled = renameTarget != nil && (hit as? ToolButton)?.isEnabled == false
            if inlineName.isEditing {
                let input = inlineName.field
                if input.bounds.contains(input.convert(e.locationInWindow, from: nil)) { return false }
                if case .newGroup = inlineName.displayTarget, let list = hit as? FavoriteList {
                    list.rememberRow(beforeCommit: e)
                }
                window.makeFirstResponder(active.board.canvas)
            }
            // 按下时已禁用的工具栏按钮不能因这次点击清除焦点而突然可用。
            if disabled { return true }
            // 自绘视图在 mouseDown 中比较前一次选择，判定是否再次单击了同一个名称。
            if e.type != .leftMouseDown || !(hit is FavoriteList || hit is TabStrip || hit is FileCanvas) {
                renameTarget = nil
            }
        }
        if e.type == .otherMouseDown || e.type == .otherMouseUp {
            guard e.buttonNumber == 3 || e.buttonNumber == 4 else { return false }
            if e.type == .otherMouseUp {
                let point = root.convert(e.locationInWindow, from: nil)
                if dual {
                    if left.frame.contains(point) { activate(left) }
                    if right.frame.contains(point) { activate(right) }
                }
                if e.buttonNumber == 3 { active.back() } else { active.forward() }
            }
            return true
        }
        guard e.type == .keyDown, !(window.firstResponder is NSTextView) else { return false }
        let shortcut = shortcuts.action(for: e)
        // 只有实际执行导航或筛选才回到文件区。改绑前的旧键或未绑定的组合键不改变选择。
        let key = Int(e.keyCode)
        let flags = e.modifierFlags.intersection([.command, .option, .shift, .control])
        // 从另一栏切回或点击文件后焦点在画布。此时退格继续逐字缩短关键词，
        // 上下键与筛选输入框一致，逐项移动，不会在图标视图一次跳过一行。
        if flags.isEmpty, let quick = active.tab.quickFilter {
            switch key {
            case 51: renameTarget = nil; active.updateQuickFilter(String(quick.text.dropLast())); return true
            case 125, 126: renameTarget = nil; active.board.moveSelection(key == 125 ? 1 : -1, extend: false); return true
            default: break
            }
        }
        if let action = shortcut {
            if !e.isARepeat { performShortcut(action) }
            return true
        }
        guard flags.isEmpty || flags == .shift else { return false }
        let board = active.board
        switch key {
        case 123, 124, 125, 126:
            renameTarget = nil
            if active.columns && key == 123 { active.up() }
            else if active.columns && key == 124 { active.openSelected() }
            else {
                let step = key == 123 ? -1 : key == 124 ? 1 : key == 125 ? board.countAcross : -board.countAcross
                board.moveSelection(step, extend: flags.contains(.shift))
            }
        default:
            guard let text = e.characters, !text.isEmpty,
                  text.unicodeScalars.allSatisfy({ !CharacterSet.controlCharacters.contains($0) && $0.value < 0xF700 }) else { return false }
            renameTarget = nil
            active.findByTyping(e)
        }
        return true
    }

    /// 右键选中的上级列和菜单使用同一份选择。粘贴、新建则需要明确的目标目录。
    /// 刚进入目录时允许在其内创建项目，不能把沿途高亮的父目录当作待移动的文件。
    private func commandBoard(destination: Bool) -> FileBoard? {
        guard let renameTarget else { return active.board }
        switch renameTarget {
        case .column(let board, let path, let entered):
            guard !active.reading, active.spring == nil else { return nil }
            if entered {
                return destination && path?.path == active.tab.location.path ? active.board : nil
            }
            guard active.parents.contains(where: { $0 === board }), !board.isHidden, !board.highlightsPath,
                  (board.selected.count == 1 ? board.selectedItem?.url.path : nil) == path?.path else { return nil }
            return board
        case .favorite(let url):
            return destination && active.tab.scope == nil && active.tab.location.path == url.path ? active.board : nil
        case .tab(let tab):
            return destination && active.tab === tab ? active.board : nil
        case .label, .group, .newGroup: return nil
        }
    }

    /// 菜单和文件区共用命令，保留文件操作原有的确认、权限及目标检查。
    func performShortcut(_ action: ShortcutAction) {
        var board = active.board
        switch action {
        case .open, .enter, .trash, .copyPath, .copy, .cut, .copyAcross, .moveAcross, .preview:
            guard let source = commandBoard(destination: false) else {
                announce(L("请选择文件或文件夹。"))
                return
            }
            board = source
        case .paste, .moveHere, .newFile, .newFolder:
            guard let target = commandBoard(destination: true) else {
                announce(L("请先打开一个可写入的目录"))
                return
            }
            board = target
            if board === active.board { renameTarget = nil }
        case .rename, .undo, .terminal: break
        default: renameTarget = nil
        }
        switch action {
        case .up: active.up()
        case .enter:
            if board === active.board { active.enterSelectedFolder() }
            else if board.selected.count == 1, let item = board.selectedItem, item.folder, !item.isPackage { active.go(item.url) }
        case .back: active.back()
        case .forward: active.forward()
        case .open: if let file = board.selectedItem { active.open(file) }
        case .path: active.address.edit()
        case .reload: active.reload()
        case .terminal: openCurrentFolderInTerminal()
        case .newFolder: newFolder(in: board.location)
        case .newFile: newFile(in: board.location)
        case .rename:
            if let renameTarget { editName(renameTarget) }
            else { renameSelection() }
        case .undo: undoMove()
        case .selectAll: active.board.selectAll()
        case .trash: trashSelected(board.selectedURLs)
        case .copyPath:
            let urls = board.selectedURLs
            copyPaths(urls.isEmpty && board.ancestor ? [board.location] : urls)
        case .copy, .cut: copySelection(board.selectedURLs, cut: action == .cut)
        case .paste, .moveHere: paste(into: board.location, move: action == .moveHere)
        case .copyAcross, .moveAcross:
            let urls = board.selectedURLs
            if dual && !active.inTrash && other.canWriteHere && !urls.isEmpty {
                run(.transfer(urls, to: other.tab.location, move: action == .moveAcross))
            }
        case .preview: quickLook(board.selectedItem?.url)
        case .dual: toggleDual()
        case .sidebar: toggleSidebar()
        case .list: active.changeMode(.list)
        case .grid: active.changeMode(.grid)
        case .columns: active.changeMode(.columns)
        case .info: toggleInfo()
        case .hidden: toggleHidden()
        case .search: root.bar.search.selectText(nil)
        case .filter: showFilters()
        case .clear:
            if active.isSearching { active.clearSearch() }
            else { active.board.select(nil) }
        case .pane: if dual { activate(other) }
        case .newTab: active.addTab(active.tab.location)
        case .closeTab:
            // 点回文件列表后，仍可先关闭本窗口浮在上方的预览。
            if let look, look.isVisible { look.close() }
            else { active.closeTab(active.book.selected) }
        case .reopen: active.reopen()
        case .newWindow: browsers?.create()
        case .favorite: if active.tab.scope == nil { toggleFavorite(active.tab.location) }
        case .settings: (NSApp.delegate as? TwinlyApp)?.showSettings()
        }
    }
}
