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
        if pending.isEmpty {
            // 登录启动时先在后台等待，用户主动点击 Dock 才显示窗口。
            if !login { browsers.create() }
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

    func showSettings() {
        if settings == nil { settings = IntegrationSettings(integration: integration) }
        settings?.present()
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        if ready { browsers.reopen() }
        return false
    }

    func applicationDidBecomeActive(_ notification: Notification) {
        if ready { integration.refresh() }
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        !browsers.options.desktop
    }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        if browsers.files.running {
            browsers.front?.announce("文件操作完成后可退出")
            return .terminateCancel
        }
        if !browsers.all.isEmpty { browsers.savePins() }
        return .terminateNow
    }

    func applicationWillTerminate(_ notification: Notification) {
        integration.stop()
    }

    func makeMenu(_ initial: TwinlyWindow? = nil) -> NSMenu {
        let root = NSMenu()
        func group(_ title: String) -> NSMenu {
            let item = NSMenuItem()
            let menu = NSMenu(title: title)
            item.submenu = menu
            root.addItem(item)
            return menu
        }
        // 每次执行命令再确定前台窗口，避免菜单闭包一直操作最早创建的窗口。
        func command(_ action: @escaping (TwinlyWindow) -> Void) -> () -> Void {
            { [weak self, weak initial] in
                guard let host = initial ?? self?.browsers.front,
                      initial != nil || (NSApp.keyWindow === host.window && host.window?.attachedSheet == nil) else { return }
                action(host)
            }
        }
        func key(_ menu: NSMenu, _ title: String, _ value: String,
                 _ modifiers: NSEvent.ModifierFlags = .command, _ action: @escaping (TwinlyWindow) -> Void) {
            let item = menu.add(title, action: command(action))
            item.keyEquivalent = value
            item.keyEquivalentModifierMask = modifiers
        }
        let app = group("Twinly")
        app.addItem(withTitle: "关于 Twinly", action: #selector(NSApplication.orderFrontStandardAboutPanel(_:)), keyEquivalent: "")
        app.divider()
        app.add("设置…") { [weak self] in self?.showSettings() }.keyEquivalent = ","
        app.divider()
        app.addItem(withTitle: "隐藏 Twinly", action: #selector(NSApplication.hide(_:)), keyEquivalent: "h")
        app.addItem(withTitle: "退出 Twinly", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")

        let file = group("文件")
        file.add("新建窗口") { [weak self] in self?.browsers.create() }.keyEquivalent = "n"
        key(file, "新建标签页", "t") { host in host.active.addTab(host.active.tab.location) }
        file.add("关闭标签页") { [weak self, weak initial] in
            if let key = NSApp.keyWindow, key === self?.settings?.window { key.performClose(nil); return }
            guard let host = initial ?? self?.browsers.front, NSApp.keyWindow === host.window,
                  host.window?.attachedSheet == nil else { return }
            host.active.closeTab(host.active.book.selected)
        }.keyEquivalent = "w"
        key(file, "恢复关闭的标签页", "t", [.command, .shift]) { host in host.active.reopen() }
        file.divider()
        key(file, "新建文件夹…", "n", [.command, .shift]) { host in host.newFolder() }
        key(file, "打开", "o") { host in host.active.openSelected() }
        file.add("重命名", action: command { host in host.renameSelection() })
        key(file, "复制完整路径", "c", [.command, .shift]) { host in host.copyPaths() }
        file.add("快速查看", action: command { host in host.quickLook() })
        file.add("移到废纸篓…", action: command { host in host.trashSelected() })

        // 编辑文本时把复制、粘贴等标准命令交给第一响应者，绝不误操作背景里的选中文件。
        let edit = group("编辑")
        for (name, key, selector) in [("撤销", "z", "undo:"), ("剪切", "x", "cut:"), ("复制", "c", "copy:"),
                                      ("粘贴", "v", "paste:"), ("全选", "a", "selectAll:")] {
            edit.addItem(withTitle: name, action: NSSelectorFromString(selector), keyEquivalent: key)
        }
        let view = group("显示")
        for mode in ViewMode.allCases {
            key(view, mode.title, String(mode.rawValue + 1)) { host in host.active.changeMode(mode) }
        }
        view.divider()
        key(view, "切换侧栏", "s", [.command, .option]) { host in host.toggleSidebar() }
        key(view, "切换双栏", "d", [.command, .shift]) { host in host.toggleDual() }
        key(view, "显示或隐藏简介", "i") { host in host.toggleInfo() }
        key(view, "切换隐藏文件显示", ".", [.command, .shift]) { host in host.toggleHidden() }
        view.add("切换文件夹大小统计", action: command { host in host.active.toggleMeasurement() })
        key(view, "刷新", "r") { host in host.active.reload() }
        let go = group("前往")
        key(go, "后退", "[") { host in host.active.back() }
        key(go, "前进", "]") { host in host.active.forward() }
        key(go, "编辑路径", "l") { host in host.active.address.edit() }
        key(go, "搜索当前目录", "f") { host in host.root.bar.search.selectText(nil) }
        key(go, "筛选与子目录搜索…", "f", [.command, .shift]) { host in host.showFilters() }
        key(go, "切换收藏", "d") { host in
            if host.active.tab.scope == nil { host.toggleFavorite(host.active.tab.location) }
        }
        go.add("最近使用的文件", action: command { host in host.active.showCollection(.recent) })
        go.add("废纸篓", action: command { host in host.active.showCollection(.trash) })
        go.add("还原选中项目到原位置", action: command { host in host.restoreSelected() })
        go.add("还原选中项目到…", action: command { host in host.chooseRestoreFolder() })
        go.divider()
        for (name, _, url) in Directory.shortcuts { go.add(name, action: command { host in host.active.go(url) }) }
        let window = group("窗口")
        window.addItem(withTitle: "最小化", action: #selector(NSWindow.performMiniaturize(_:)), keyEquivalent: "m")
        window.addItem(withTitle: "缩放", action: #selector(NSWindow.performZoom(_:)), keyEquivalent: "")
        NSApp.windowsMenu = window
        let help = group("帮助")
        help.add("常用操作与快捷键", action: command { host in host.help() })
        return root
    }
}

extension FileCanvas {
    /// 允许菜单中的系统编辑命令沿响应链到达当前栏。
    @objc func copy(_ sender: Any?) { board?.pane?.windowHost?.copySelection(cut: false) }
    @objc func cut(_ sender: Any?) { board?.pane?.windowHost?.copySelection(cut: true) }
    @objc func paste(_ sender: Any?) { board?.pane?.windowHost?.paste() }
    @objc func undo(_ sender: Any?) { board?.pane?.windowHost?.undoMove() }

}

extension TwinlyWindow {
    /// 窗口内快捷键只使用应用本地事件。桌面双击由用户单独启用，生命周期与这里的窗口无关。
    func route(_ e: NSEvent) -> Bool {
        guard let window, window.attachedSheet == nil else { return false }
        // 鼠标事件不能读取 keyCode。先按事件类型分流，兼容带前进、后退侧键的鼠标。
        if let look, e.window === look, e.type == .keyDown {
            let key = Int(e.keyCode)
            if key == 49 || key == 53 { look.close(); return true }
            if (123...126).contains(key) {
                active.board.moveSelection(key == 123 || key == 126 ? -1 : 1, extend: false)
                return true
            }
            return false
        }
        guard e.window === window else { return false }
        // 等待慢点时任何新输入都应取消计时。编辑框外的点击先交还文本焦点，再由原控件处理。
        inlineName.cancelPending()
        if e.type == .leftMouseDown || e.type == .rightMouseDown || e.type == .otherMouseDown {
            if let target = inlineName.board {
                let input = inlineName.field
                if !input.bounds.contains(input.convert(e.locationInWindow, from: nil)) {
                    window.makeFirstResponder(target.canvas)
                }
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
        let key = Int(e.keyCode)
        let flags = e.modifierFlags.intersection([.command, .option, .shift, .control])
        let input = e.charactersIgnoringModifiers?.lowercased() ?? ""
        if flags.contains(.command) {
            if key == 126 { active.up(); return true }
            if key == 125 { active.openSelected(); return true }
            if key == 51 { trashSelected(); return true }
            if flags == [.command, .option], input == "v" { paste(move: true); return true }
            return false
        }
        if flags == .option && (key == 123 || key == 124) {
            if key == 123 { active.back() } else { active.forward() }
            return true
        }
        guard flags.isEmpty || flags == .shift else { return false }
        let board = active.board
        switch key {
        case 48: if dual { activate(other) }
        case 49: quickLook()
        case 36, 76: active.openSelected()
        case 51: active.up()
        case 53:
            if active.isSearching { active.clearSearch() }
            else { board.select(nil) }
        case 120: renameSelection()
        case 118: active.address.edit()
        case 96, 97:
            if dual && !active.inTrash && other.canWriteHere && !board.selectedURLs.isEmpty { run(.transfer(board.selectedURLs, to: other.tab.location, move: key == 97)) }
        case 98: newFolder()
        case 100, 117: trashSelected()
        case 123, 124, 125, 126:
            if active.columns && key == 123 { active.up() }
            else if active.columns && key == 124 { active.openSelected() }
            else {
                let step = key == 123 ? -1 : key == 124 ? 1 : key == 125 ? board.countAcross : -board.countAcross
                board.moveSelection(step, extend: flags.contains(.shift))
            }
        default:
            guard let text = e.characters, !text.isEmpty,
                  text.unicodeScalars.allSatisfy({ !CharacterSet.controlCharacters.contains($0) && $0.value < 0xF700 }) else { return false }
            active.findByTyping(e)
        }
        return true
    }
}
