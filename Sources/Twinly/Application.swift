import AppKit

@main
@MainActor
final class TwinlyApp: NSObject, NSApplicationDelegate {
    private var controller: TwinlyWindow?
    // Dock 的打开事件可能早于 applicationDidFinishLaunching。等主窗口建立后统一交给导航层。
    private var pendingLocations: [URL] = []

    static func main() {
        let app = NSApplication.shared
        let delegate = TwinlyApp()
        app.setActivationPolicy(.regular)
        app.delegate = delegate
        withExtendedLifetime(delegate) { app.run() }
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        let host = TwinlyWindow()
        controller = host
        NSApp.servicesProvider = self
        NSApp.mainMenu = makeMenu(host)
        host.showWindow(nil)
        host.start()
        NSApp.activate(ignoringOtherApps: true)
        if !pendingLocations.isEmpty {
            host.showFromFinder(pendingLocations)
            pendingLocations.removeAll()
        }
    }

    func application(_ application: NSApplication, open urls: [URL]) {
        receiveLocations(urls)
    }

    func receiveLocations(_ urls: [URL]) {
        if let controller { controller.showFromFinder(urls) }
        else { pendingLocations.append(contentsOf: urls.filter { $0.isFileURL }) }
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }
    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        if controller?.running == true {
            controller?.announce("文件操作完成后可退出")
            return .terminateCancel
        }
        controller?.savePins()
        return .terminateNow
    }

    func makeMenu(_ host: TwinlyWindow) -> NSMenu {
        let root = NSMenu()
        func group(_ title: String) -> NSMenu {
            let item = NSMenuItem()
            let menu = NSMenu(title: title)
            item.submenu = menu
            root.addItem(item)
            return menu
        }
        func key(_ menu: NSMenu, _ title: String, _ value: String,
                 _ modifiers: NSEvent.ModifierFlags = .command, _ action: @escaping () -> Void) {
            let item = menu.add(title, action: action)
            item.keyEquivalent = value
            item.keyEquivalentModifierMask = modifiers
        }
        let app = group("Twinly")
        app.addItem(withTitle: "关于 Twinly", action: #selector(NSApplication.orderFrontStandardAboutPanel(_:)), keyEquivalent: "")
        app.divider()
        app.addItem(withTitle: "隐藏 Twinly", action: #selector(NSApplication.hide(_:)), keyEquivalent: "h")
        app.addItem(withTitle: "退出 Twinly", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")

        let file = group("文件")
        key(file, "新建标签页", "t") { host.active.addTab(host.active.tab.location) }
        key(file, "关闭标签页", "w") { host.active.closeTab(host.active.book.selected) }
        key(file, "恢复关闭的标签页", "t", [.command, .shift]) { host.active.reopen() }
        file.divider()
        key(file, "新建文件夹…", "n", [.command, .shift]) { host.newFolder() }
        key(file, "打开", "o") { host.active.openSelected() }
        file.add("重命名") { host.renameSelection() }
        key(file, "复制完整路径", "c", [.command, .shift]) { host.copyPaths() }
        file.add("快速查看") { host.quickLook() }
        file.add("移到废纸篓…") { host.trashSelected() }

        // 编辑文本时把复制、粘贴等标准命令交给第一响应者，绝不误操作背景里的选中文件。
        let edit = group("编辑")
        for (name, key, selector) in [("撤销", "z", "undo:"), ("剪切", "x", "cut:"), ("复制", "c", "copy:"),
                                      ("粘贴", "v", "paste:"), ("全选", "a", "selectAll:")] {
            edit.addItem(withTitle: name, action: NSSelectorFromString(selector), keyEquivalent: key)
        }
        let view = group("显示")
        for mode in ViewMode.allCases {
            key(view, mode.title, String(mode.rawValue + 1)) { host.active.changeMode(mode) }
        }
        view.divider()
        key(view, "切换侧栏", "s", [.command, .option]) { host.toggleSidebar() }
        key(view, "切换双栏", "d", [.command, .shift]) { host.toggleDual() }
        key(view, "显示或隐藏简介", "i") { host.toggleInfo() }
        key(view, "切换隐藏文件显示", ".", [.command, .shift]) { host.toggleHidden() }
        view.add("切换文件夹大小统计") { host.active.toggleMeasurement() }
        key(view, "刷新", "r") { host.active.reload() }
        let go = group("前往")
        key(go, "后退", "[") { host.active.back() }
        key(go, "前进", "]") { host.active.forward() }
        key(go, "编辑路径", "l") { host.active.address.edit() }
        key(go, "搜索当前目录", "f") { host.root.bar.search.selectText(nil) }
        key(go, "筛选与子目录搜索…", "f", [.command, .shift]) { host.showFilters() }
        key(go, "切换收藏", "d") {
            if host.active.tab.scope == nil { host.toggleFavorite(host.active.tab.location) }
        }
        go.add("最近使用的文件") { host.active.showCollection(.recent) }
        go.add("废纸篓") { host.active.showCollection(.trash) }
        go.add("还原选中项目到原位置") { host.restoreSelected() }
        go.add("还原选中项目到…") { host.chooseRestoreFolder() }
        go.divider()
        for (name, _, url) in Directory.shortcuts { go.add(name) { host.active.go(url) } }
        let window = group("窗口")
        window.addItem(withTitle: "最小化", action: #selector(NSWindow.performMiniaturize(_:)), keyEquivalent: "m")
        window.addItem(withTitle: "缩放", action: #selector(NSWindow.performZoom(_:)), keyEquivalent: "")
        NSApp.windowsMenu = window
        let help = group("帮助")
        help.add("常用操作与快捷键") { host.help() }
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
    /// 仅监视当前应用自身的事件，不注册全局钩子，也不申请辅助功能权限。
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
