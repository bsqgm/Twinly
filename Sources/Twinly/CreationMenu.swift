import AppKit

/// 主菜单会跨多个窗口和设置变更长期存在。每次打开时从当前窗口读取模板和目标目录。
final class TemplateMenu: NSMenu, NSMenuDelegate {
    private let targetWindow: () -> TwinlyWindow?

    init(_ targetWindow: @escaping () -> TwinlyWindow?) {
        self.targetWindow = targetWindow
        super.init(title: L("从模板新建"))
        delegate = self
    }

    required init(coder: NSCoder) { fatalError("仅使用代码创建") }

    func menuNeedsUpdate(_ menu: NSMenu) {
        removeAllItems()
        if let host = targetWindow(), host.isolated || host.window === NSApp.keyWindow {
            host.addTemplates(to: self, in: host.active.tab.location)
        } else {
            add(L("管理模板…"), icon: "gearshape") { (NSApp.delegate as? TwinlyApp)?.showSettings(.templates) }
        }
    }
}

extension TwinlyWindow {
    func creationMenu() -> NSMenu {
        let menu = NSMenu()
        addCreationItems(to: menu, in: active.tab.location, expanded: true)
        return menu
    }

    func addCreationItems(to menu: NSMenu, in parent: URL, expanded: Bool = false) {
        let allowed = !running && active.canWriteHere
        let folder = menu.add(L("新建文件夹"), icon: ShortcutAction.newFolder.menuIcon, enabled: allowed) { [weak self] in
            self?.newFolder(in: parent)
        }
        let file = menu.add(L("新建文件"), icon: ShortcutAction.newFile.menuIcon, enabled: allowed) { [weak self] in
            self?.newFile(in: parent)
        }
        shortcuts.bind(.newFolder, to: folder, contextual: true)
        shortcuts.bind(.newFile, to: file, contextual: true)
        if expanded {
            menu.divider()
            addTemplates(to: menu, in: parent)
        } else {
            let templates = NSMenu()
            addTemplates(to: templates, in: parent)
            menu.addSubmenu(L("从模板新建"), icon: "doc.on.doc", enabled: allowed, submenu: templates)
            menu.divider()
        }
    }

    func addTemplates(to menu: NSMenu, in parent: URL) {
        let prefs = TemplatePreferences(defaults)
        let templates = prefs.enabled
        for (template, title) in zip(templates, FileTemplate.menuTitles(templates)) {
            menu.add(title, icon: template.office ? "doc.richtext" : "doc.text", enabled: !running && active.canWriteHere) { [weak self] in
                self?.newFile(in: parent, template: template)
            }
        }
        menu.divider()
        menu.add(L("管理模板…"), icon: "gearshape") { (NSApp.delegate as? TwinlyApp)?.showSettings(.templates) }
    }

    func newFolder(in parent: URL? = nil) {
        prepareCreation(in: parent ?? active.tab.location, template: nil, edit: true)
    }

    func newFile(in parent: URL? = nil, template: FileTemplate? = nil) {
        let prefs = TemplatePreferences(defaults)
        prepareCreation(in: parent ?? active.tab.location, template: template ?? prefs.defaultTemplate, edit: prefs.editName)
    }

    private func prepareCreation(in parent: URL, template: FileTemplate?, edit: Bool) {
        guard !running, !inlineName.isEditing, window?.attachedSheet == nil else {
            announce(L("请先完成当前操作"))
            return
        }
        guard active.canWriteHere, active.spring == nil,
              let board = ([active.board] + active.parents).first(where: {
                  !$0.isHidden && $0.location.standardizedFileURL.path == parent.standardizedFileURL.path
              }) else { announce(L("请先打开一个可写入的目录")); return }
        let item = NewItem(in: parent, template: template)
        do {
            let name = try item.suggestedName()
            if edit {
                inlineName.beginCreation(item, name: name, on: board)
            } else {
                create(item, named: name)
            }
        } catch { announce(error.localizedDescription) }
    }

    func create(_ item: NewItem, named name: String) {
        let open = !item.folder && !isolated && TemplatePreferences(defaults).autoOpen
        run(.create(item, name)) { [weak self] result in
            guard let self, open, let receipt = result.creations.first, receipt.matches() else { return }
            guard NewItem.canAutoOpen(receipt.url) else {
                self.announce(L("已创建，当前类型需手动打开"))
                return
            }
            if NSWorkspace.shared.open(receipt.url) { self.recentFiles.record(receipt.url) }
            else { self.announce(L("已创建文件，未能打开，请选择打开方式")) }
        }
    }
}
