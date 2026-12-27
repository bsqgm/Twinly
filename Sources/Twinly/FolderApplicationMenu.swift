import AppKit

extension FolderApplication {
    var menuName: String { isAvailable ? name : L("{0}（不可用）", name) }

    /// 系统终端使用各语言的完整句子，第三方应用名和文件夹名均作为原文传入。
    func openTitle(containing: Bool) -> String {
        if id == Self.terminalID { return containing ? L("在终端中打开所在文件夹") : L("在终端中打开") }
        return containing ? L("在 {0} 中打开所在文件夹", name) : L("在 {0} 中打开", name)
    }

    func hint(for folder: URL) -> String {
        let title = Directory.title(folder)
        return id == Self.terminalID ? L("在终端中打开「{0}」", title) : L("在 {0} 中打开「{1}」", name, title)
    }
}

extension TwinlyWindow {
    /// 工具栏、文件菜单和快捷键只看活动栏的地址，不借用选中项或另一个窗格的位置。
    func openCurrentFolderInTerminal() {
        guard let folder = active.tab.currentFolder else { announce(L("请先打开一个文件夹")); return }
        openFolder(folder, with: folderApps.defaultTerminal)
    }

    private func openFolder(_ folder: URL, with app: FolderApplication) {
        folderApps.open(folder, with: app) { [weak self] message in self?.announce(message) }
    }

    /// 二级菜单、系统选择面板均捕获点到的目录。切换焦点后仍由启动服务复查原目录。
    func addFolderActions(to menu: NSMenu, folder: URL, containing: Bool = false) {
        let terminal = folderApps.defaultTerminal
        let direct = menu.add(terminal.openTitle(containing: containing), icon: ShortcutAction.terminal.menuIcon) { [weak self] in
            self?.openFolder(folder, with: terminal)
        }
        direct.toolTip = folder.path
        if active.tab.currentFolder?.path == folder.path {
            shortcuts.bind(.terminal, to: direct, contextual: true)
        }
        let title = containing ? L("用其他应用打开所在文件夹") : L("用其他应用打开文件夹")
        menu.addSubmenu(title, icon: "macwindow", submenu: applicationMenu(for: folder, includeDefault: false))
    }

    func applicationMenu(for folder: URL, includeDefault: Bool = true) -> NSMenu {
        let menu = NSMenu()
        menu.heading(L("打开「{0}」", Directory.title(folder)), icon: "folder")
        func choice(_ app: FolderApplication) {
            let preferred = app.id == folderApps.defaultTerminal.id
            let item = menu.add(app.menuName, enabled: app.isAvailable, checked: preferred) { [weak self] in
                self?.openFolder(folder, with: app)
            }
            // 已卸载的常用应用仍保留一行，按终端或其他应用显示相应的系统图标。
            item.image = app.icon ?? menuIcon(app.isTerminal ? "terminal" : "macwindow")
            item.toolTip = preferred ? L("默认终端") : app.url?.path
        }
        let terminals = folderApps.terminals.filter { includeDefault || $0.id != folderApps.defaultTerminal.id }
        for app in terminals { choice(app) }
        if !terminals.isEmpty { menu.divider() }
        for app in folderApps.favorites { choice(app) }
        menu.add(L("其他应用…"), icon: "macwindow") { [weak self] in
            guard let self, let window = self.window else { return }
            self.folderApps.chooseApplication(for: window) { [weak self] app in
                self?.openFolder(folder, with: app)
            }
        }
        menu.divider()
        menu.add(L("外部应用设置…"), icon: "gearshape") { (NSApp.delegate as? TwinlyApp)?.showSettings(.external) }
        return menu
    }
}
