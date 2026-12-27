import AppKit

/// 主菜单、工具栏弹出菜单和右键菜单共用命令图标，改绑快捷键或切换语言时保持不变。
extension ShortcutAction {
    var menuIcon: String {
        switch self {
        case .up: return "arrow.up"
        case .enter: return "arrow.down"
        case .back: return "chevron.left"
        case .forward: return "chevron.right"
        case .open: return "arrow.up.right.square"
        case .path: return "text.cursor"
        case .reload: return "arrow.clockwise"
        case .terminal: return "terminal"
        case .newFolder: return "folder.badge.plus"
        case .newFile: return "doc.badge.plus"
        case .rename: return "pencil"
        case .selectAll: return "checkmark.square"
        case .trash: return "trash"
        case .undo: return "arrow.uturn.backward"
        case .copyPath: return "link"
        case .copy: return "doc.on.doc"
        case .cut: return "scissors"
        case .paste: return "doc.on.clipboard"
        case .moveHere: return "arrow.down.to.line"
        case .copyAcross: return "rectangle.on.rectangle"
        case .moveAcross: return "arrow.right.arrow.left"
        case .preview: return "eye"
        case .dual: return "rectangle.split.2x1"
        case .sidebar: return "sidebar.left"
        case .list: return ViewMode.list.symbol
        case .grid: return ViewMode.grid.symbol
        case .columns: return ViewMode.columns.symbol
        case .info: return "sidebar.right"
        case .hidden: return "eye.slash"
        case .search: return "magnifyingglass"
        case .filter: return "line.3.horizontal.decrease.circle"
        case .clear: return "xmark.circle"
        case .pane: return "arrow.left.and.right"
        case .newTab: return "plus.square"
        case .closeTab: return "xmark"
        case .reopen: return "arrow.counterclockwise"
        case .newWindow: return "rectangle.badge.plus"
        case .favorite: return "star"
        case .settings: return "gearshape"
        }
    }
}

extension TwinlyWindow {
    /// 同时只提交一个文件操作，避免用户连续点击、两次修改同一目标。读取始终可以继续。
    func run(_ job: FileJob, undoing: Bool = false, completion: ((JobResult) -> Void)? = nil) {
        guard !running else { announce(L("请等当前文件操作完成")); return }
        running = true
        root.bar.updateSelection()
        announce(L("正在{0}…", job.action))
        let bin = recycleBin
        let requestingPane = active
        let requestingTab = active.tab
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let result = job.run(bin: bin)
            DispatchQueue.main.async {
                guard let self else { return }
                self.running = false
                self.undoSteps.finish(job, result: result, undoing: undoing)
                // 失焦提交后用户可能已点到下一行，此时不能把选中项抢回改名后的文件。
                var followOutput = true
                if case .rename(let source, _, _) = job {
                    followOutput = requestingPane.board.selected.count == 1 &&
                        requestingPane.board.selectedItem?.url.path == source.path && !requestingPane.isSearching
                }
                if case .create = job, let output = result.produced.first,
                   requestingPane.tab === requestingTab, requestingTab.scope == nil, !requestingPane.reading,
                   output.deletingLastPathComponent().standardizedFileURL.path == requestingTab.location.path {
                    // 新文件可能不满足当前筛选。只清除发起创建的目录的筛选，失败时保留现场。
                    requestingTab.filter = SearchFilter()
                    if output.lastPathComponent.hasPrefix(".") { self.hiddenFiles = true }
                }
                self.trackChanges(job, result)
                // 其他窗口也可能正查看刚被移动的文件夹，不能继续监视旧路径或错用旧的撤销状态。
                for peer in self.peers where peer !== self {
                    for pane in [peer.left, peer.right] where pane.tab.scope != nil || pane.board.location.path != pane.tab.location.path {
                        pane.refreshAfterJob(selecting: nil)
                    }
                    peer.updateChrome()
                }
                for pane in [self.left, self.right] {
                    let shouldSelect = followOutput && pane === requestingPane && pane.tab === requestingTab && !pane.combinedResults
                    let first = result.produced.first { $0.deletingLastPathComponent().standardizedFileURL.path == pane.tab.location.path }
                    pane.refreshAfterJob(selecting: shouldSelect ? first : nil)
                }
                self.updateChrome()
                if result.failures.isEmpty {
                    self.announce(L("已完成{0}", job.action))
                } else if case .rename = job {
                    // 元数据检查完成后仍可能发生同名竞争、权限变动或断开磁盘，改名失败也不弹框。
                    self.announce(result.failures.first ?? L("未能重命名"))
                } else {
                    let summary = result.failures.prefix(5).joined(separator: "\n")
                    self.announce(L("有 {0} 项未完成", result.failures.count))
                    self.report(L("{0}有 {1} 项未完成", job.action, result.failures.count), summary)
                }
                completion?(result)
            }
        }
    }

    /// 右键菜单和主菜单共用快捷键偏好。操作对象取自打开菜单的位置。
    func addCommand(_ command: ShortcutAction, to menu: NSMenu, _ title: String,
                    enabled: Bool = true, toggle: Bool? = nil, action: @escaping () -> Void) {
        let item = menu.add(title, icon: command.menuIcon, enabled: enabled, toggle: toggle, action: action)
        shortcuts.bind(command, to: item, contextual: true)
    }

    func addAliasItem(to menu: NSMenu, for target: RenameTarget) {
        addCommand(.rename, to: menu, L("修改别名")) { [weak self] in self?.editName(target) }
    }

    func renameSelection() {
        guard active.board.selected.count == 1, let file = active.board.selectedItem else {
            announce(L("请只选择一个要重命名的项目"))
            return
        }
        rename(file.url)
    }

    /// F2、文件菜单和右键菜单都定位到实际展示该项目的画布，包括分栏视图的上级目录。
    func rename(_ file: URL, on column: FileBoard? = nil) {
        guard !active.inTrash else { announce(L("请先还原项目")); return }
        guard !running && !active.reading else { announce(L("请等当前操作完成")); return }
        guard let target = ([active.board] + active.parents).first(where: {
            (column == nil || $0 === column) && !$0.isHidden && $0.selected.count == 1 && $0.selectedItem?.url.path == file.path
        }) else { announce(L("请重新选择项目")); return }
        inlineName.begin(file, on: target)
    }

    func trashSelected(_ items: [URL]? = nil) {
        guard !active.inTrash else { announce(L("请在 Finder 中管理废纸篓")); return }
        let items = items ?? active.board.selectedURLs
        guard let window, !items.isEmpty, !running else { return }
        let alert = NSAlert()
        alert.messageText = items.count == 1 ? L("将「{0}」移到废纸篓？", items[0].lastPathComponent) : L("将选中的 {0} 项移到废纸篓？", items.count)
        alert.informativeText = L("如果所在磁盘不支持废纸篓，操作会停止并保留原文件。")
        alert.addButton(withTitle: L("移到废纸篓"))
        alert.addButton(withTitle: L("取消"))
        alert.beginSheetModal(for: window) { [weak self] response in
            if response == .alertFirstButtonReturn { self?.run(.trash(items)) }
        }
    }

    func undoMove() {
        guard !running, let step = undoSteps.latest else { announce(L("暂无可以撤销的操作")); return }
        if case .undoCreation(let items) = step.job, !isolated {
            // 撤销创建不会永久删除。确认框列出对象，特别提醒目录里的新增内容会和目录一起移动。
            guard let window, window.attachedSheet == nil else { return }
            let alert = NSAlert()
            alert.messageText = L("撤销{0}，把 {1} 项移到废纸篓？", step.title, items.count)
            let list = items.prefix(4).map { $0.url.lastPathComponent }.joined(separator: "、")
            alert.informativeText = list + L("\n文件夹中的内容会一同移入废纸篓。已更改的顶层项目会跳过。")
            alert.addButton(withTitle: L("移到废纸篓"))
            alert.addButton(withTitle: L("取消"))
            alert.beginSheetModal(for: window) { [weak self] response in
                if response == .alertFirstButtonReturn { self?.run(step.job, undoing: true) }
            }
        } else { run(step.job, undoing: true) }
    }

    @discardableResult
    func copyPaths(_ urls: [URL]? = nil, namesOnly: Bool = false) -> Bool {
        var list = urls ?? active.board.selectedURLs
        if list.isEmpty {
            guard let folder = active.tab.currentFolder else { announce(L("请先选择要复制的项目")); return false }
            list = [folder]
        }
        guard Clipboard.text(list.map { namesOnly ? $0.lastPathComponent : $0.path }, into: pasteboard) else {
            announce(L("无法写入剪贴板"))
            return false
        }
        cutStamp = nil
        announce(namesOnly ? L("已复制名称") : L("已复制路径"))
        return true
    }

    func copySelection(_ items: [URL]? = nil, cut: Bool) {
        if cut && active.inTrash { announce(L("请使用还原操作")); return }
        let urls = items ?? active.board.selectedURLs
        guard !urls.isEmpty else { return }
        let paste = pasteboard
        paste.clearContents()
        guard paste.writeObjects(urls.map { $0 as NSURL }) else { announce(L("无法写入剪贴板")); return }
        // 只有本次剪切创建的剪贴板版本允许普通粘贴执行移动。任何外部复制都会取消剪切状态。
        cutStamp = cut ? paste.changeCount : nil
        announce(cut ? L("已剪切 {0} 项", urls.count) : L("已复制 {0} 项", urls.count))
    }

    func paste(into target: URL? = nil, move: Bool = false) {
        guard active.canWriteHere else { announce(L("请先打开要粘贴到的文件夹")); return }
        let board = pasteboard
        let urls = Clipboard.urls(board)
        guard !urls.isEmpty else { announce(L("剪贴板里没有文件")); return }
        let stamp = board.changeCount
        let moving = move || cutStamp == stamp
        run(.transfer(urls, to: target ?? active.tab.location, move: moving)) { [weak self] result in
            guard let self, moving, !result.moved.isEmpty, board.changeCount == stamp else { return }
            self.cutStamp = nil
            let moved = Set(result.moved.map { $0.old.path })
            let remain = urls.filter { !moved.contains($0.path) }
            if remain.isEmpty { board.clearContents() }
            else { self.copySelection(remain, cut: true) }
        }
    }

    func saveFavorites() {
        if let data = try? JSONEncoder().encode(favorites) { defaults.set(data, forKey: "favorites") }
        for host in peers { host.updateChrome() }
    }

    func saveFavorite(_ url: URL, group: UUID?) {
        favorites.place(url, group: group)
        saveFavorites()
        announce(L("已加入收藏夹"))
    }

    func toggleFavorite(_ url: URL) {
        if favorites.contains(url) {
            favorites.remove(url)
            saveFavorites()
            announce(L("已取消收藏"))
        } else { saveFavorite(url, group: nil) }
    }

    func editGroup(_ id: UUID?, thenPin url: URL? = nil) {
        editName(id.map(RenameTarget.group) ?? .newGroup(url))
    }

    func groupMenu(_ id: UUID) -> NSMenu {
        let menu = NSMenu()
        menu.add(L("收藏当前目录到此组"), icon: "plus", enabled: active.tab.scope == nil) { [weak self] in
            guard let self else { return }
            self.saveFavorite(self.active.tab.location, group: id)
        }
        addCommand(.rename, to: menu, L("重命名分组")) { [weak self] in self?.editGroup(id) }
        menu.add(L("移除分组，保留收藏"), icon: "folder.badge.minus") { [weak self] in
            self?.favorites.ungroup(id)
            self?.saveFavorites()
        }
        return menu
    }

    private func locationActions(_ menu: NSMenu, url: URL) {
        let newTab = menu.add(L("在新标签页打开"), icon: ShortcutAction.newTab.menuIcon) { [weak self] in self?.active.addTab(url) }
        menu.add(L("在另一栏打开"), icon: "rectangle.split.2x1") { [weak self] in
            guard let self else { return }
            if !self.dual { self.toggleDual() }
            self.other.go(url)
        }
        addFolderActions(to: menu, folder: url)
        let link = favorites.links.first { $0.url.path == url.path }
        let pinned = link != nil
        let favorite = menu.add(pinned ? L("取消收藏") : L("加入收藏夹"), icon: pinned ? "star.fill" : ShortcutAction.favorite.menuIcon) { [weak self] in
            self?.toggleFavorite(url)
        }
        // 新标签页和切换收藏的键盘操作针对当前目录，右键其他目录时不能给出误导性提示。
        if active.tab.scope == nil && active.tab.location.path == url.path {
            shortcuts.bind(.newTab, to: newTab, contextual: true)
            shortcuts.bind(.favorite, to: favorite, contextual: true)
        }
        let groups = NSMenu()
        groups.add(L("未分组"), icon: "tray", checked: pinned && link?.group == nil) { [weak self] in
            self?.saveFavorite(url, group: nil)
        }
        for group in favorites.groups {
            groups.add(group.title, icon: "folder", checked: link?.group == group.id) { [weak self] in
                self?.saveFavorite(url, group: group.id)
            }
        }
        groups.divider()
        groups.add(L("新建分组…"), icon: "folder.badge.plus") { [weak self] in self?.editGroup(nil, thenPin: url) }
        menu.addSubmenu(pinned ? L("移至分组") : L("收藏到分组"), icon: "folder", submenu: groups)
    }

    func locationMenu(_ url: URL, favorite: Bool = false) -> NSMenu {
        let menu = NSMenu()
        // 常用位置、路径栏和收藏可能指向同一目录，只有收藏本身提供调整顺序与别名的命令。
        let managesFavorite = favorite && favorites.contains(url)
        if managesFavorite { addAliasItem(to: menu, for: .favorite(url)) }
        locationActions(menu, url: url)
        if managesFavorite {
            for (title, icon, offset) in [(L("上移"), "arrow.up", -1), (L("下移"), "arrow.down", 1)] {
                menu.add(title, icon: icon, enabled: favorites.neighbor(of: url, delta: offset) != nil) { [weak self] in
                    self?.favorites.shift(url, by: offset)
                    self?.saveFavorites()
                }
            }
        }
        menu.divider()
        menu.add(L("复制路径"), icon: ShortcutAction.copyPath.menuIcon) { [weak self] in self?.copyPaths([url]) }
        menu.add(L("复制名称"), icon: "textformat") { [weak self] in self?.copyPaths([url], namesOnly: true) }
        menu.add(L("在 Finder 中显示"), icon: "magnifyingglass") { NSWorkspace.shared.activateFileViewerSelecting([url]) }
        return menu
    }

    func itemMenu(_ files: [URL], in parent: URL) -> NSMenu {
        if active.inTrash { return trashMenu(files) }
        let menu = NSMenu()
        if files.count == 1, let file = files.first, active.combinedResults {
            menu.add(L("打开所在文件夹"), icon: "folder") { [weak self] in
                self?.active.go(file.deletingLastPathComponent(), selecting: file)
            }
        }
        if files.count == 1, let first = files.first {
            addCommand(.open, to: menu, L("打开")) { [weak self] in
                if first.hasDirectoryPath { self?.active.go(first) }
                else if NSWorkspace.shared.open(first) { self?.recentFiles.record(first) }
            }
            if first.hasDirectoryPath { locationActions(menu, url: first) }
            else {
                addCommand(.preview, to: menu, L("快速查看")) { [weak self] in self?.quickLook(first) }
                // 搜索结果可来自任意子目录。即便是脚本或应用包也只传它的父目录。
                addFolderActions(to: menu, folder: first.deletingLastPathComponent(), containing: true)
            }
            addCommand(.rename, to: menu, L("重命名")) { [weak self] in self?.rename(first) }
            menu.divider()
        }
        if !files.isEmpty {
            menu.addSubmenu(L("设置标签"), icon: "tag", submenu: labelMenu(files))
            addCommand(.copyPath, to: menu, L("复制完整路径")) { [weak self] in self?.copyPaths(files) }
            menu.add(L("复制名称"), icon: "textformat") { [weak self] in self?.copyPaths(files, namesOnly: true) }
            addCommand(.copy, to: menu, L("复制")) { [weak self] in self?.copySelection(files, cut: false) }
            addCommand(.cut, to: menu, L("剪切")) { [weak self] in self?.copySelection(files, cut: true) }
        } else {
            if active.tab.currentFolder != nil {
                addFolderActions(to: menu, folder: parent)
                menu.divider()
            }
            addCreationItems(to: menu, in: parent)
            addCommand(.filter, to: menu, L("筛选与子目录搜索…")) { [weak self] in self?.showFilters() }
            addCommand(.copyPath, to: menu, L("复制当前目录路径"), enabled: active.tab.scope == nil) { [weak self] in self?.copyPaths([parent]) }
        }
        addCommand(.paste, to: menu, L("粘贴"), enabled: active.canWriteHere && pasteboard.canReadObject(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true])) { [weak self] in
            self?.paste(into: parent)
        }
        if dual && !files.isEmpty && other.canWriteHere {
            let target = other.tab.location
            menu.divider()
            addCommand(.copyAcross, to: menu, L("复制到另一栏")) { [weak self] in self?.run(.transfer(files, to: target, move: false)) }
            addCommand(.moveAcross, to: menu, L("移到另一栏")) { [weak self] in self?.run(.transfer(files, to: target, move: true)) }
        }
        if !files.isEmpty {
            menu.divider()
            menu.add(L("在 Finder 中显示"), icon: "magnifyingglass") { NSWorkspace.shared.activateFileViewerSelecting(files) }
            addCommand(.trash, to: menu, L("移到废纸篓…")) { [weak self] in self?.trashSelected(files) }
        }
        menu.divider()
        addHistoryItems(to: menu)
        return menu
    }

    func historyMenu() -> NSMenu {
        let menu = NSMenu()
        menu.heading(L("最近访问的文件夹"), icon: "clock.arrow.circlepath")
        for url in visits.urls {
            let name = Directory.title(url) + "   " + (url.deletingLastPathComponent().path as NSString).abbreviatingWithTildeInPath
            menu.add(name, icon: "folder", checked: url.path == active.tab.currentFolder?.path) { [weak self] in self?.active.go(url) }
        }
        menu.divider()
        menu.add(L("清空访问记录"), icon: "xmark.circle") { [weak self] in self?.visits = Visits() }
        return menu
    }

    func optionsMenu() -> NSMenu {
        let menu = NSMenu()
        if let folder = active.tab.currentFolder {
            addFolderActions(to: menu, folder: folder)
            menu.divider()
        }
        menu.add(L("交换左右窗格"), icon: "arrow.left.arrow.right", enabled: dual) { [weak self] in self?.swapSides() }
        addCommand(.reopen, to: menu, L("恢复关闭的标签页"), enabled: active.book.lastClosed != nil) { [weak self] in self?.active.reopen() }
        addHistoryItems(to: menu)
        menu.divider()
        addCommand(.filter, to: menu, L("筛选与子目录搜索…")) { [weak self] in self?.showFilters() }
        if active.tab.filter.enabled {
            menu.add(L("清除筛选"), icon: ShortcutAction.clear.menuIcon) { [weak self] in self?.active.applyFilter(SearchFilter()) }
        }
        menu.add(L("统计此目录下的文件夹大小"), icon: "sum") { [weak self] in self?.active.toggleMeasurement() }
            .updateMeasurement(for: active.tab)
        menu.add(L("最近使用的文件"), icon: "clock") { [weak self] in self?.active.showCollection(.recent) }
        menu.add(L("查看废纸篓"), icon: "trash") { [weak self] in self?.active.showCollection(.trash) }
        if active.inTrash {
            menu.add(L("还原到原位置"), icon: "arrow.uturn.backward", enabled: !active.board.selected.isEmpty) { [weak self] in self?.restoreSelected() }
            menu.add(L("还原到…"), icon: "folder", enabled: !active.board.selected.isEmpty) { [weak self] in self?.chooseRestoreFolder() }
            menu.add(L("在 Finder 打开废纸篓"), icon: "trash") { [weak self] in self?.openTrashInFinder() }
        }
        menu.divider()
        addCommand(.reload, to: menu, L("刷新")) { [weak self] in self?.active.reload() }
        menu.addSubmenu(L("显示与设置"), icon: "gearshape", submenu: preferencesMenu())
        menu.add(L("快捷键"), icon: "keyboard") { [weak self] in self?.help() }
        return menu
    }

    /// 顶部“更多”中的显示偏好保持固定顺序，不随选中项、文件操作记录或废纸篓状态变化。
    func preferencesMenu() -> NSMenu {
        let menu = NSMenu()
        addCommand(.settings, to: menu, L("Twinly 设置…")) { (NSApp.delegate as? TwinlyApp)?.showSettings() }
        menu.divider()
        addCommand(.hidden, to: menu, L("显示隐藏文件"), toggle: hiddenFiles) { [weak self] in self?.toggleHidden() }
        menu.add(L("按修改时间着色"), icon: "paintpalette", toggle: ageColors) { [weak self] in
            guard let self else { return }
            self.ageColors.toggle()
            self.defaults.set(!self.ageColors, forKey: "plainTime")
            self.updateChrome()
        }
        menu.add(L("紧凑列表"), icon: "arrow.up.and.down.text.horizontal", toggle: compact) { [weak self] in
            guard let self else { return }
            self.compact.toggle()
            self.defaults.set(self.compact, forKey: "compact")
            self.left.showRows()
            self.right.showRows()
        }
        menu.divider()
        menu.add(L("跟随系统外观"), icon: "circle.lefthalf.filled", toggle: window?.appearance == nil) { [weak self] in
            guard let self, let window = self.window else { return }
            if window.appearance == nil {
                // 退出自动切换时保留当前配色，避免勾选状态变化导致界面突然反色。
                let dark = self.root.effectiveAppearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
                window.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
                self.defaults.set(dark ? "dark" : "light", forKey: "theme")
            } else {
                window.appearance = nil
                self.defaults.removeObject(forKey: "theme")
            }
            self.updateChrome()
        }
        return menu
    }
}
