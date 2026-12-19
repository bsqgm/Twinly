import AppKit

extension TwinlyWindow {
    /// 同时只提交一个文件操作，避免用户连续点击、两次修改同一目标。读取始终可以继续。
    func run(_ job: FileJob, completion: ((JobResult) -> Void)? = nil) {
        guard !running else { announce("请等当前文件操作完成"); return }
        running = true
        root.bar.updateSelection()
        announce("正在\(job.action)…")
        let requestingPane = active
        let requestingTab = active.tab
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let result = job.run()
            DispatchQueue.main.async {
                guard let self else { return }
                self.running = false
                if case .undo = job {
                    // 只消耗已成功还原的记录。若原路径暂时被占用，腾出后仍可重试。
                    let restored = Set(result.moved.map { $0.old.path })
                    self.lastMoves.removeAll { restored.contains($0.new.path) }
                } else if !result.moved.isEmpty || !result.produced.isEmpty {
                    self.lastMoves = result.moved
                }
                let changes = result.moved.filter { !$0.trashed }
                for move in changes {
                    self.favorites.relocate(from: move.old, to: move.new)
                }
                if !changes.isEmpty { self.saveFavorites() }
                for pane in [self.left, self.right] {
                    // 跟随在应用内改名或移动的目录。其他标签下次激活时再重新读取。
                    for tab in pane.book.items {
                        for move in changes {
                            let old = tab.location.path
                            if old == move.old.path {
                                tab.location = URL(fileURLWithPath: move.new.path, isDirectory: true)
                            } else if old.hasPrefix(move.old.path + "/") {
                                tab.location = move.new.appendingPathComponent(String(old.dropFirst(move.old.path.count + 1)), isDirectory: true)
                            }
                        }
                    }
                    let shouldSelect = pane === requestingPane && pane.tab === requestingTab
                    let first = result.produced.first { $0.deletingLastPathComponent().path == pane.tab.location.path }
                    pane.reload(selecting: shouldSelect ? first : nil)
                }
                self.updateChrome()
                if result.failures.isEmpty {
                    self.announce("已完成\(job.action)")
                } else {
                    let summary = result.failures.prefix(5).joined(separator: "\n")
                    self.announce("有 \(result.failures.count) 项未完成")
                    self.report("\(job.action)有 \(result.failures.count) 项未完成", summary)
                }
                completion?(result)
            }
        }
    }

    func prompt(_ title: String, initial: String, omitExtension: Bool = false, accept: @escaping (String) -> Void) {
        guard let window, window.attachedSheet == nil else { return }
        let alert = NSAlert()
        alert.messageText = title
        let input = NSTextField(frame: NSRect(x: 0, y: 0, width: 330, height: 26))
        input.stringValue = initial
        input.setAccessibilityLabel(title)
        alert.accessoryView = input
        alert.addButton(withTitle: "确定")
        alert.addButton(withTitle: "取消")
        alert.window.initialFirstResponder = input
        alert.beginSheetModal(for: window) { response in
            if response == .alertFirstButtonReturn { accept(input.stringValue) }
        }
        input.selectText(nil)
        if omitExtension, let editor = input.currentEditor() as? NSTextView {
            editor.setSelectedRange(NSRange(location: 0, length: ((initial as NSString).deletingPathExtension as NSString).length))
        }
    }

    func newFolder(in parent: URL? = nil) {
        let dest = parent ?? active.tab.location
        prompt("新建文件夹", initial: "未命名文件夹") { [weak self] name in self?.run(.folder(dest, name)) }
    }

    func rename(_ file: URL) {
        prompt("重命名", initial: file.lastPathComponent, omitExtension: !file.hasDirectoryPath) { [weak self] name in
            if name != file.lastPathComponent { self?.run(.rename(file, name)) }
        }
    }

    func trashSelected(_ items: [URL]? = nil) {
        let items = items ?? active.board.selectedURLs
        guard let window, !items.isEmpty, !running else { return }
        let alert = NSAlert()
        alert.messageText = items.count == 1 ? "将「\(items[0].lastPathComponent)」移到废纸篓？" : "将选中的 \(items.count) 项移到废纸篓？"
        alert.informativeText = "如果所在磁盘不支持废纸篓，操作会停止并保留原文件。"
        alert.addButton(withTitle: "移到废纸篓")
        alert.addButton(withTitle: "取消")
        alert.beginSheetModal(for: window) { [weak self] response in
            if response == .alertFirstButtonReturn { self?.run(.trash(items)) }
        }
    }

    func undoMove() {
        if !lastMoves.isEmpty { run(.undo(lastMoves)) }
        else { announce("可撤销上一次移动、改名或移到废纸篓操作") }
    }

    func copyPaths(_ urls: [URL]? = nil, namesOnly: Bool = false) {
        var list = urls ?? active.board.selectedURLs
        if list.isEmpty { list = [active.tab.location] }
        guard Clipboard.text(list.map { namesOnly ? $0.lastPathComponent : $0.path }, into: pasteboard) else {
            announce("无法写入剪贴板")
            return
        }
        cutStamp = nil
        announce(namesOnly ? "已复制名称" : "已复制路径")
    }

    func copySelection(_ items: [URL]? = nil, cut: Bool) {
        let urls = items ?? active.board.selectedURLs
        guard !urls.isEmpty else { return }
        let paste = pasteboard
        paste.clearContents()
        guard paste.writeObjects(urls.map { $0 as NSURL }) else { announce("无法写入剪贴板"); return }
        // 只有本次剪切创建的剪贴板版本允许普通粘贴执行移动。任何外部复制都会取消剪切状态。
        cutStamp = cut ? paste.changeCount : nil
        announce(cut ? "已剪切 \(urls.count) 项" : "已复制 \(urls.count) 项")
    }

    func paste(into target: URL? = nil, move: Bool = false) {
        let board = pasteboard
        let urls = Clipboard.urls(board)
        guard !urls.isEmpty else { announce("剪贴板里没有文件"); return }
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
        updateChrome()
    }

    func saveFavorite(_ url: URL, group: UUID?) {
        favorites.place(url, group: group)
        saveFavorites()
        announce("已加入收藏夹")
    }

    func toggleFavorite(_ url: URL) {
        if favorites.contains(url) {
            favorites.remove(url)
            saveFavorites()
            announce("已取消收藏")
        } else { saveFavorite(url, group: nil) }
    }

    func editGroup(_ id: UUID?, thenPin url: URL? = nil) {
        let name = favorites.groups.first(where: { $0.id == id })?.title ?? ""
        prompt(id == nil ? "新建收藏分组" : "重命名分组", initial: name) { [weak self] value in
            guard let self else { return }
            guard self.favorites.nameGroup(value, editing: id) else { self.announce("请输入未使用的分组名称"); return }
            if let url { self.favorites.place(url, group: self.favorites.groups.last?.id) }
            self.saveFavorites()
        }
    }

    func groupMenu(_ id: UUID) -> NSMenu {
        let menu = NSMenu()
        menu.add("收藏当前目录到此组", icon: "plus") { [weak self] in
            guard let self else { return }
            self.saveFavorite(self.active.tab.location, group: id)
        }
        menu.add("重命名分组", icon: "pencil") { [weak self] in self?.editGroup(id) }
        menu.add("移除分组，保留收藏", icon: "folder.badge.minus") { [weak self] in
            self?.favorites.ungroup(id)
            self?.saveFavorites()
        }
        return menu
    }

    private func locationActions(_ menu: NSMenu, url: URL) {
        menu.add("在新标签页打开", icon: "plus.square") { [weak self] in self?.active.addTab(url) }
        menu.add("在另一栏打开", icon: "rectangle.split.2x1") { [weak self] in
            guard let self else { return }
            if !self.dual { self.toggleDual() }
            self.other.go(url)
        }
        let pinned = favorites.contains(url)
        menu.add(pinned ? "取消收藏" : "加入收藏夹", icon: pinned ? "star.fill" : "star") { [weak self] in self?.toggleFavorite(url) }
        let groups = NSMenu()
        groups.add("未分组") { [weak self] in self?.saveFavorite(url, group: nil) }
        for group in favorites.groups {
            groups.add(group.title, checked: favorites.links.contains { $0.url.path == url.path && $0.group == group.id }) { [weak self] in
                self?.saveFavorite(url, group: group.id)
            }
        }
        groups.divider()
        groups.add("新建分组…", icon: "folder.badge.plus") { [weak self] in self?.editGroup(nil, thenPin: url) }
        menu.add(pinned ? "移至分组" : "收藏到分组", icon: "folder") {}.submenu = groups
    }

    func locationMenu(_ url: URL) -> NSMenu {
        let menu = NSMenu()
        locationActions(menu, url: url)
        menu.divider()
        menu.add("复制路径", icon: "doc.on.doc") { [weak self] in self?.copyPaths([url]) }
        menu.add("复制名称") { [weak self] in self?.copyPaths([url], namesOnly: true) }
        menu.add("在 Finder 中显示") { NSWorkspace.shared.activateFileViewerSelecting([url]) }
        return menu
    }

    func itemMenu(_ files: [URL], in parent: URL) -> NSMenu {
        let menu = NSMenu()
        if files.count == 1, let first = files.first {
            menu.add("打开", icon: "arrow.up.right.square") { [weak self] in
                if first.hasDirectoryPath { self?.active.go(first) }
                else { NSWorkspace.shared.open(first) }
            }
            if first.hasDirectoryPath { locationActions(menu, url: first) }
            else { menu.add("快速查看", icon: "eye") { [weak self] in self?.quickLook() } }
            menu.add("重命名…", icon: "pencil") { [weak self] in self?.rename(first) }
            menu.divider()
        }
        if !files.isEmpty {
            menu.add("复制完整路径", icon: "link") { [weak self] in self?.copyPaths(files) }
            menu.add("复制名称") { [weak self] in self?.copyPaths(files, namesOnly: true) }
            menu.add("复制", icon: "doc.on.doc") { [weak self] in self?.copySelection(files, cut: false) }
            menu.add("剪切", icon: "scissors") { [weak self] in self?.copySelection(files, cut: true) }
        } else {
            menu.add("新建文件夹…", icon: "folder.badge.plus") { [weak self] in self?.newFolder(in: parent) }
            menu.add("复制当前目录路径", icon: "link") { [weak self] in self?.copyPaths([parent]) }
        }
        menu.add("粘贴", icon: "doc.on.clipboard", enabled: pasteboard.canReadObject(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true])) { [weak self] in
            self?.paste(into: parent)
        }
        if dual && !files.isEmpty {
            let target = other.tab.location
            menu.divider()
            menu.add("复制到另一栏", icon: "rectangle.on.rectangle") { [weak self] in self?.run(.transfer(files, to: target, move: false)) }
            menu.add("移到另一栏", icon: "arrow.right.arrow.left") { [weak self] in self?.run(.transfer(files, to: target, move: true)) }
        }
        if !files.isEmpty {
            menu.divider()
            menu.add("在 Finder 中显示") { NSWorkspace.shared.activateFileViewerSelecting(files) }
            menu.add("移到废纸篓…", icon: "trash") { [weak self] in self?.trashSelected(files) }
        }
        return menu
    }

    func historyMenu() -> NSMenu {
        let menu = NSMenu()
        menu.heading("最近访问的文件夹")
        for url in visits.urls {
            let name = Directory.title(url) + "   " + (url.deletingLastPathComponent().path as NSString).abbreviatingWithTildeInPath
            menu.add(name, icon: "folder", checked: url.path == active.tab.location.path) { [weak self] in self?.active.go(url) }
        }
        menu.divider()
        menu.add("清空访问记录") { [weak self] in self?.visits = Visits() }
        return menu
    }

    func optionsMenu() -> NSMenu {
        let menu = NSMenu()
        menu.add("交换左右窗格", icon: "arrow.left.arrow.right", enabled: dual) { [weak self] in self?.swapSides() }
        menu.add("恢复关闭的标签页", enabled: active.book.lastClosed != nil) { [weak self] in self?.active.reopen() }
        menu.add("撤销上一次移动或改名", enabled: !lastMoves.isEmpty) { [weak self] in self?.undoMove() }
        menu.divider()
        menu.add("显示隐藏文件", checked: hiddenFiles) { [weak self] in self?.toggleHidden() }
        menu.add("按修改时间着色", checked: ageColors) { [weak self] in
            guard let self else { return }
            self.ageColors.toggle()
            self.defaults.set(!self.ageColors, forKey: "plainTime")
            self.updateChrome()
        }
        menu.add("紧凑列表", checked: compact) { [weak self] in
            guard let self else { return }
            self.compact.toggle()
            self.defaults.set(self.compact, forKey: "compact")
            self.left.showRows()
            self.right.showRows()
        }
        menu.add("跟随系统外观", checked: window?.appearance == nil) { [weak self] in
            self?.window?.appearance = nil
            self?.defaults.removeObject(forKey: "theme")
            self?.updateChrome()
        }
        menu.divider()
        menu.add("刷新", icon: "arrow.clockwise") { [weak self] in self?.active.reload() }
        menu.add("快捷键", icon: "keyboard") { [weak self] in self?.help() }
        return menu
    }
}
