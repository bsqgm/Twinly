import AppKit

extension TwinlyWindow {
    /// 只有已成功移动的项目才更新路径。删除时收藏仍指向原位置，永远不把收藏写成废纸篓地址。
    func trackChanges(_ job: FileJob, _ result: JobResult) {
        switch job {
        case .color(let urls, _): coloredFiles.formUnion(urls)
        case .restoreColors(let rows): coloredFiles.formUnion(rows.map(\.url))
        default: break
        }
        guard !result.moved.isEmpty else { return }
        var changedFolder = false
        for move in result.moved where !move.trashed {
            // 手动还原遇同名冲突会落到新名称，此时收藏也应跟着恢复后的目录。
            let source = trashIndex.original(for: move.old)?.old ?? move.old
            recentFiles.relocate(from: source, to: move.new)
            if !coloredFiles.isEmpty {
                coloredFiles = Set(coloredFiles.map { $0.relocated(from: source, to: move.new) })
            }
            // 文件改名也要迁移选中项，尤其是搜索、最近使用和标签视图里的同名项目。
            if source.path != move.new.path {
                for host in peers {
                    host.left.book.relocate(from: source, to: move.new)
                    host.right.book.relocate(from: source, to: move.new)
                    // 上级列的显式选择独立于标签页。改名成功和撤销后都要跟随同一项目。
                    if case .column(let board, let file?, let entered) = host.renameTarget {
                        let next = file.relocated(from: source, to: move.new)
                        if next.path != file.path { host.renameTarget = .column(board, next, entered: entered) }
                    }
                }
            }
            if source.hasDirectoryPath && source.path != move.new.path {
                changedFolder = true
                favorites.relocate(from: source, to: move.new)
                for host in peers { host.visits.relocate(from: source, to: move.new) }
                browsers?.relocateClosedPins(from: source, to: move.new)
            }
        }
        if changedFolder { saveFavorites(); savePins() }
        trashIndex.merge(result.moved)
        if trashIndex.records.isEmpty { defaults.removeObject(forKey: "trashIndex") }
        else if let data = try? JSONEncoder().encode(trashIndex) { defaults.set(data, forKey: "trashIndex") }
    }

    func addHistoryItems(to menu: NSMenu) {
        let title = undoSteps.latest.map { L("撤销{0}", $0.title) } ?? L("撤销")
        addCommand(.undo, to: menu, title, enabled: undoSteps.latest != nil && !running) { [weak self] in self?.undoMove() }
        guard let latest = undoSteps.latest else { return }
        let history = NSMenu()
        history.heading(L("从最近一步开始撤销"), icon: "clock.arrow.circlepath")
        for (index, step) in undoSteps.steps.reversed().enumerated() {
            history.add("\(index + 1)　\(step.title)", icon: ShortcutAction.undo.menuIcon, enabled: index == 0 && !running) { [weak self] in self?.undoMove() }
        }
        history.divider()
        history.add(L("放弃最近一步的撤销记录…"), icon: "xmark.circle", enabled: !running) { [weak self] in
            guard let self, let window = self.window, window.attachedSheet == nil else { return }
            let alert = NSAlert()
            alert.messageText = L("放弃「{0}」的撤销记录？", latest.title)
            alert.informativeText = L("文件会保留在当前位置。放弃后可继续撤销之前的步骤。")
            alert.addButton(withTitle: L("放弃这一步"))
            alert.addButton(withTitle: L("取消"))
            alert.beginSheetModal(for: window) { [weak self] response in
                if response == .alertFirstButtonReturn { self?.undoSteps.discardLast() }
            }
        }
        menu.addSubmenu(L("撤销历史（{0}）", undoSteps.steps.count), icon: "clock.arrow.circlepath", submenu: history)
    }

    /// 支持直接从顶栏和文件右键菜单修改 Finder 颜色，混合选择用短横线标明。
    func labelMenu(_ files: [URL]) -> NSMenu {
        let menu = NSMenu()
        let paths = Set(files.map(\.path))
        let colors = Set(active.board.items.lazy.filter { paths.contains($0.url.path) }.map(\.tag))
        let enabled = !files.isEmpty && !running && !active.inTrash
        for value in Labels.order {
            let item = menu.add(favorites.labelTitle(value), enabled: enabled) { [weak self] in self?.run(.color(files, value)) }
            item.image = menuIcon("circle.fill", color: Palette.tags[value])
            if colors.contains(value) { item.markSelected(mixed: colors.count > 1) }
        }
        menu.divider()
        menu.add(L("移除颜色标签"), icon: "tag.slash", enabled: enabled) { [weak self] in self?.run(.color(files, 0)) }
        return menu
    }

    func trashMenu(_ files: [URL]) -> NSMenu {
        let menu = NSMenu()
        if !files.isEmpty {
            let recorded = files.allSatisfy { trashIndex.original(for: $0) != nil }
            menu.add(L("还原到原位置"), icon: "arrow.uturn.backward", enabled: recorded && !running) { [weak self] in self?.restoreSelected(files) }
            menu.add(L("还原到…"), icon: "folder", enabled: !running) { [weak self] in self?.chooseRestoreFolder(files) }
            if !recorded { menu.heading(L("部分项目没有原位置记录，请选择还原目录"), icon: "exclamationmark.triangle") }
            menu.divider()
            menu.add(L("复制名称"), icon: "textformat") { [weak self] in self?.copyPaths(files, namesOnly: true) }
            menu.add(L("在 Finder 中显示"), icon: "magnifyingglass") { NSWorkspace.shared.activateFileViewerSelecting(files) }
            menu.divider()
        }
        menu.add(L("在 Finder 中打开废纸篓"), icon: "trash") { [weak self] in self?.openTrashInFinder() }
        addCommand(.reload, to: menu, L("刷新")) { [weak self] in self?.active.reload() }
        addHistoryItems(to: menu)
        return menu
    }

    func openTrashInFinder() {
        let url = FileManager.default.urls(for: .trashDirectory, in: .userDomainMask).first
            ?? Directory.home.appendingPathComponent(".Trash", isDirectory: true)
        if !NSWorkspace.shared.open(url) { announce(L("请从 Dock 打开废纸篓")) }
    }

    func restoreSelected(_ urls: [URL]? = nil) {
        guard active.inTrash else { return }
        let files = urls ?? active.board.selectedURLs
        let moves = files.compactMap { trashIndex.original(for: $0) }
        guard !files.isEmpty else { announce(L("请先选择要还原的项目")); return }
        guard moves.count == files.count else { chooseRestoreFolder(files); return }
        run(.restore(moves))
    }

    func chooseRestoreFolder(_ urls: [URL]? = nil) {
        guard let window, active.inTrash, !running, window.attachedSheet == nil else { return }
        let files = urls ?? active.board.selectedURLs
        guard !files.isEmpty else { announce(L("请先选择要还原的项目")); return }
        // 在打开选择器前固定来源和身份。没有原位置记录时只使用实际文件名，用户明确选择目的地。
        let records = files.map { trashIndex.original(for: $0) ?? Relocation($0, $0, trashed: true) }
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.canCreateDirectories = true
        panel.allowsMultipleSelection = false
        panel.prompt = L("还原到此处")
        panel.message = L("选择 {0} 个项目的还原目录，同名时会自动使用新名称。", records.count)
        panel.beginSheetModal(for: window) { [weak self] response in
            guard response == .OK, let target = panel.url else { return }
            self?.run(.restore(records.map { $0.restoredTo(target) }))
        }
    }
}
