import AppKit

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

    func prompt(_ title: String, initial: String, hint: String = "", accept: @escaping (String) -> Void) {
        guard let window, window.attachedSheet == nil else { return }
        let alert = NSAlert()
        alert.messageText = title
        alert.informativeText = hint
        let input = NSTextField(frame: NSRect(x: 0, y: 0, width: 330, height: 26))
        input.stringValue = initial
        input.setAccessibilityLabel(title)
        alert.accessoryView = input
        alert.addButton(withTitle: L("确定"))
        alert.addButton(withTitle: L("取消")).keyEquivalent = "\u{1b}"
        alert.window.initialFirstResponder = input
        alert.beginSheetModal(for: window) { response in
            if response == .alertFirstButtonReturn { accept(input.stringValue) }
        }
        input.selectText(nil)
    }

    enum RenameTarget {
        case favorite(URL), label(Int), tab(BrowserTab), group(UUID)
    }

    /// F2 和菜单共用入口。目标失效时停在这里，不能把改名请求转交给文件区残留的选中项。
    func editName(_ target: RenameTarget) {
        let initial: String
        switch target {
        case .favorite(let url):
            guard let link = favorites.links.first(where: { $0.url.path == url.path }) else { return }
            initial = link.title
        case .label(let number):
            guard Labels.order.contains(number) else { return }
            initial = favorites.labelTitle(number)
        case .tab(let tab):
            initial = favorites.tabTitle(tab)
        case .group(let id):
            editGroup(id)
            return
        }
        prompt(L("修改别名"), initial: initial, hint: L("仅在 Twinly 中显示。留空恢复默认名称。")) { [weak self] input in
            guard let self else { return }
            // 只保存显示偏好，不进入文件操作、Finder 标签写入或撤销历史。
            switch target {
            case .favorite(let url):
                guard self.favorites.nameLink(url, input) else { self.announce(L("请重新选择项目")); return }
                self.saveFavorites()
            case .label(let number):
                self.favorites.nameLabel(number, input)
                self.saveFavorites()
            case .tab(let tab):
                let name = tab.scope.map(self.favorites.scopeTitle) ?? tab.title
                tab.alias = displayAlias(input, defaultName: name)
                self.savePins()
                self.updateChrome()
            case .group: break
            }
        }
    }

    func addAliasItem(to menu: NSMenu, for target: RenameTarget) {
        let item = menu.add(L("修改别名"), icon: "pencil") { [weak self] in self?.editName(target) }
        shortcuts.bind(.rename, to: item)
    }

    func renameSelection() {
        guard active.board.selected.count == 1, let file = active.board.selectedItem else {
            announce(L("请只选择一个要重命名的项目"))
            return
        }
        rename(file.url)
    }

    /// F2、文件菜单和右键菜单都定位到实际展示该项目的画布，包括分栏视图的上级目录。
    func rename(_ file: URL) {
        guard !active.inTrash else { announce(L("请先还原项目")); return }
        guard !running && !active.reading else { announce(L("请等当前操作完成")); return }
        guard let target = ([active.board] + active.parents).first(where: {
            $0.selected.count == 1 && $0.selectedItem?.url.path == file.path && !$0.isHidden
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
            guard active.tab.scope == nil else { announce(L("请先选择要复制的项目")); return false }
            list = [active.tab.location]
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
        let name = favorites.groups.first(where: { $0.id == id })?.title ?? ""
        prompt(id == nil ? L("新建收藏分组") : L("重命名分组"), initial: name) { [weak self] value in
            guard let self else { return }
            guard self.favorites.nameGroup(value, editing: id) else { self.announce(L("请输入未使用的分组名称")); return }
            if let url { self.favorites.place(url, group: self.favorites.groups.last?.id) }
            self.saveFavorites()
        }
    }

    func groupMenu(_ id: UUID) -> NSMenu {
        let menu = NSMenu()
        menu.add(L("收藏当前目录到此组"), icon: "plus", enabled: active.tab.scope == nil) { [weak self] in
            guard let self else { return }
            self.saveFavorite(self.active.tab.location, group: id)
        }
        menu.add(L("重命名分组"), icon: "pencil") { [weak self] in self?.editGroup(id) }
        menu.add(L("移除分组，保留收藏"), icon: "folder.badge.minus") { [weak self] in
            self?.favorites.ungroup(id)
            self?.saveFavorites()
        }
        return menu
    }

    private func locationActions(_ menu: NSMenu, url: URL) {
        menu.add(L("在新标签页打开"), icon: "plus.square") { [weak self] in self?.active.addTab(url) }
        menu.add(L("在另一栏打开"), icon: "rectangle.split.2x1") { [weak self] in
            guard let self else { return }
            if !self.dual { self.toggleDual() }
            self.other.go(url)
        }
        let pinned = favorites.contains(url)
        menu.add(pinned ? L("取消收藏") : L("加入收藏夹"), icon: pinned ? "star.fill" : "star") { [weak self] in self?.toggleFavorite(url) }
        let groups = NSMenu()
        groups.add(L("未分组")) { [weak self] in self?.saveFavorite(url, group: nil) }
        for group in favorites.groups {
            groups.add(group.title, checked: favorites.links.contains { $0.url.path == url.path && $0.group == group.id }) { [weak self] in
                self?.saveFavorite(url, group: group.id)
            }
        }
        groups.divider()
        groups.add(L("新建分组…"), icon: "folder.badge.plus") { [weak self] in self?.editGroup(nil, thenPin: url) }
        menu.add(pinned ? L("移至分组") : L("收藏到分组"), icon: "folder") {}.submenu = groups
        if pinned {
            for (title, icon, offset) in [(L("上移"), "arrow.up", -1), (L("下移"), "arrow.down", 1)] {
                menu.add(title, icon: icon, enabled: favorites.neighbor(of: url, delta: offset) != nil) { [weak self] in
                    self?.favorites.shift(url, by: offset)
                    self?.saveFavorites()
                }
            }
        }
    }

    func locationMenu(_ url: URL) -> NSMenu {
        let menu = NSMenu()
        if favorites.contains(url) { addAliasItem(to: menu, for: .favorite(url)) }
        locationActions(menu, url: url)
        menu.divider()
        menu.add(L("复制路径"), icon: "doc.on.doc") { [weak self] in self?.copyPaths([url]) }
        menu.add(L("复制名称")) { [weak self] in self?.copyPaths([url], namesOnly: true) }
        menu.add(L("在 Finder 中显示")) { NSWorkspace.shared.activateFileViewerSelecting([url]) }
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
            menu.add(L("打开"), icon: "arrow.up.right.square") { [weak self] in
                if first.hasDirectoryPath { self?.active.go(first) }
                else if NSWorkspace.shared.open(first) { self?.recentFiles.record(first) }
            }
            if first.hasDirectoryPath { locationActions(menu, url: first) }
            else { menu.add(L("快速查看"), icon: "eye") { [weak self] in self?.quickLook() } }
            menu.add(L("重命名"), icon: "pencil") { [weak self] in self?.rename(first) }
            menu.divider()
        }
        if !files.isEmpty {
            menu.add(L("设置标签"), icon: "tag") {}.submenu = labelMenu(files)
            menu.add(L("复制完整路径"), icon: "link") { [weak self] in self?.copyPaths(files) }
            menu.add(L("复制名称")) { [weak self] in self?.copyPaths(files, namesOnly: true) }
            menu.add(L("复制"), icon: "doc.on.doc") { [weak self] in self?.copySelection(files, cut: false) }
            menu.add(L("剪切"), icon: "scissors") { [weak self] in self?.copySelection(files, cut: true) }
        } else {
            addCreationItems(to: menu, in: parent)
            menu.add(L("筛选与子目录搜索…"), icon: "line.3.horizontal.decrease.circle") { [weak self] in self?.showFilters() }
            menu.add(L("复制当前目录路径"), icon: "link", enabled: active.tab.scope == nil) { [weak self] in self?.copyPaths([parent]) }
        }
        menu.add(L("粘贴"), icon: "doc.on.clipboard", enabled: active.canWriteHere && pasteboard.canReadObject(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true])) { [weak self] in
            self?.paste(into: parent)
        }
        if dual && !files.isEmpty && other.canWriteHere {
            let target = other.tab.location
            menu.divider()
            menu.add(L("复制到另一栏"), icon: "rectangle.on.rectangle") { [weak self] in self?.run(.transfer(files, to: target, move: false)) }
            menu.add(L("移到另一栏"), icon: "arrow.right.arrow.left") { [weak self] in self?.run(.transfer(files, to: target, move: true)) }
        }
        if !files.isEmpty {
            menu.divider()
            menu.add(L("在 Finder 中显示")) { NSWorkspace.shared.activateFileViewerSelecting(files) }
            menu.add(L("移到废纸篓…"), icon: "trash") { [weak self] in self?.trashSelected(files) }
        }
        menu.divider()
        addHistoryItems(to: menu)
        return menu
    }

    func historyMenu() -> NSMenu {
        let menu = NSMenu()
        menu.heading(L("最近访问的文件夹"))
        for url in visits.urls {
            let name = Directory.title(url) + "   " + (url.deletingLastPathComponent().path as NSString).abbreviatingWithTildeInPath
            menu.add(name, icon: "folder", checked: url.path == active.tab.location.path) { [weak self] in self?.active.go(url) }
        }
        menu.divider()
        menu.add(L("清空访问记录")) { [weak self] in self?.visits = Visits() }
        return menu
    }

    func optionsMenu() -> NSMenu {
        let menu = NSMenu()
        menu.add(L("交换左右窗格"), icon: "arrow.left.arrow.right", enabled: dual) { [weak self] in self?.swapSides() }
        menu.add(L("恢复关闭的标签页"), enabled: active.book.lastClosed != nil) { [weak self] in self?.active.reopen() }
        addHistoryItems(to: menu)
        menu.divider()
        menu.add(L("筛选与子目录搜索…"), icon: "line.3.horizontal.decrease.circle") { [weak self] in self?.showFilters() }
        if active.tab.filter.enabled { menu.add(L("清除筛选")) { [weak self] in self?.active.applyFilter(SearchFilter()) } }
        menu.add(L("统计此目录下的文件夹大小"), enabled: active.tab.scope == nil, checked: active.tab.measureSizes) { [weak self] in self?.active.toggleMeasurement() }
        menu.add(L("最近使用的文件"), icon: "clock") { [weak self] in self?.active.showCollection(.recent) }
        menu.add(L("查看废纸篓"), icon: "trash") { [weak self] in self?.active.showCollection(.trash) }
        if active.inTrash {
            menu.add(L("还原到原位置"), enabled: !active.board.selected.isEmpty) { [weak self] in self?.restoreSelected() }
            menu.add(L("还原到…"), enabled: !active.board.selected.isEmpty) { [weak self] in self?.chooseRestoreFolder() }
            menu.add(L("在 Finder 打开废纸篓")) { [weak self] in self?.openTrashInFinder() }
        }
        menu.divider()
        menu.add(L("刷新"), icon: "arrow.clockwise") { [weak self] in self?.active.reload() }
        menu.add(L("显示与设置"), icon: "gearshape") {}.submenu = preferencesMenu()
        menu.add(L("快捷键"), icon: "keyboard") { [weak self] in self?.help() }
        return menu
    }

    /// 顶部“更多”中的显示偏好保持固定顺序，不随选中项、文件操作记录或废纸篓状态变化。
    func preferencesMenu() -> NSMenu {
        let menu = NSMenu()
        menu.add(L("Twinly 设置…"), icon: "gearshape") { (NSApp.delegate as? TwinlyApp)?.showSettings() }
        menu.divider()
        menu.add(L("显示隐藏文件"), checked: hiddenFiles) { [weak self] in self?.toggleHidden() }
        menu.add(L("按修改时间着色"), checked: ageColors) { [weak self] in
            guard let self else { return }
            self.ageColors.toggle()
            self.defaults.set(!self.ageColors, forKey: "plainTime")
            self.updateChrome()
        }
        menu.add(L("紧凑列表"), checked: compact) { [weak self] in
            guard let self else { return }
            self.compact.toggle()
            self.defaults.set(self.compact, forKey: "compact")
            self.left.showRows()
            self.right.showRows()
        }
        menu.divider()
        menu.add(L("跟随系统外观"), checked: window?.appearance == nil) { [weak self] in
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
