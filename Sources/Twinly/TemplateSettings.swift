import AppKit

/// 新建偏好不需要系统集成权限。文件菜单在展开时读取当前配置。
final class TemplateSettings: Surface, NSTableViewDelegate, NSTableViewDataSource {
    private static let rowType = NSPasteboard.PasteboardType("io.github.bsqgm.Twinly.template-row")
    private let defaults: UserDefaults
    private var preferences: TemplatePreferences
    let defaultType = NSPopUpButton(frame: .zero, pullsDown: false)
    let editName = NSButton(checkboxWithTitle: L("新建后立即编辑文件名"), target: nil, action: nil)
    let autoOpen = NSButton(checkboxWithTitle: L("新建后自动打开文件"), target: nil, action: nil)
    let table = NSTableView()
    private let add = NSButton(title: L("添加…"), target: nil, action: nil)
    private let importButton = NSButton(title: L("导入模板…"), target: nil, action: nil)
    private let edit = NSButton(title: L("编辑…"), target: nil, action: nil)
    private let remove = NSButton(title: L("移除"), target: nil, action: nil)
    private let up = NSButton(title: L("上移"), target: nil, action: nil)
    private let down = NSButton(title: L("下移"), target: nil, action: nil)
    private let detail = NSTextField(labelWithString: "")
    private var editor: TemplateEditor?

    init(frame: NSRect, defaults: UserDefaults) {
        self.defaults = defaults
        preferences = TemplatePreferences(defaults)
        super.init(frame: frame)
        let type = NSTextField(labelWithString: L("默认文件类型"))
        let note = NSTextField(labelWithString: L("仅自动打开常用文档"))
        let title = NSTextField(labelWithString: L("文件模板"))
        let hint = NSTextField(labelWithString: L("勾选要显示的模板，至少保留一项。拖动可排序。"))
        let info = NSTextField(wrappingLabelWithString: L("导入时只记录位置，新建时读取原文件的最新内容。移除模板不会删除原文件。"))
        for label in [note, hint, info, detail] {
            label.textColor = .secondaryLabelColor
            label.font = .systemFont(ofSize: 12)
        }
        title.font = .systemFont(ofSize: 14, weight: .semibold)
        hint.alignment = .right
        detail.lineBreakMode = .byTruncatingMiddle
        install(type, defaultType, editName, autoOpen, note, title, hint, info, detail)
        type.place(40, 70, 250, 23)
        defaultType.place(304, 64, 316, 32)
        defaultType.setAccessibilityLabel(type.stringValue)
        editName.place(39, 107, 540, 24)
        autoOpen.place(39, 144, 319, 24)
        note.alignment = .right
        note.place(363, 146, 255, 19)
        title.place(24, 204, 178, 23)
        hint.place(206, 206, 428, 20)
        detail.place(26, 591, bounds.width - 52, 20)
        info.place(26, 619, bounds.width - 52, 72)
        defaultType.target = self
        defaultType.action = #selector(selectType)
        for option in [editName, autoOpen] {
            option.target = self
            option.action = #selector(changeOption(_:))
        }
        let scroll = NSScrollView()
        addSubview(scroll)
        scroll.place(24, 237, bounds.width - 48, 295)
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        scroll.borderType = .bezelBorder
        table.style = .plain
        table.rowHeight = 31
        table.usesAlternatingRowBackgroundColors = true
        table.allowsColumnReordering = false
        table.allowsColumnResizing = false
        table.allowsEmptySelection = false
        table.setAccessibilityLabel(L("文件模板"))
        table.registerForDraggedTypes([Self.rowType])
        table.setDraggingSourceOperationMask(.move, forLocal: true)
        table.setDraggingSourceOperationMask([], forLocal: false)
        let columns: [(String, String, CGFloat)] = [
            ("enabled", L("启用"), 84), ("title", L("模板名称"), 214), ("ext", L("扩展名"), 110), ("source", L("来源"), 118)
        ]
        for (id, text, width) in columns {
            let column = NSTableColumn(identifier: .init(id))
            column.title = text
            column.width = width
            table.addTableColumn(column)
        }
        table.columnAutoresizingStyle = .lastColumnOnlyAutoresizingStyle
        table.dataSource = self
        table.delegate = self
        table.target = self
        table.doubleAction = #selector(editSelected)
        scroll.documentView = table

        let buttons: [(NSButton, Selector, CGFloat, CGFloat)] = [
            (add, #selector(addText), 20, 94), (importButton, #selector(chooseTemplate), 118, 146),
            (edit, #selector(editSelected), 268, 95), (remove, #selector(removeSelected), 367, 95),
            (up, #selector(move(_:)), 472, 80), (down, #selector(move(_:)), 556, 80)
        ]
        for (button, selector, x, width) in buttons {
            button.bezelStyle = .rounded
            button.target = self
            button.action = selector
            addSubview(button)
            button.place(x, 544, width, 32)
        }
        refresh()
    }

    required init?(coder: NSCoder) { fatalError("仅使用代码创建") }

    override func draw(_ dirtyRect: NSRect) {
        bounds.paint(.windowBackgroundColor)
        let card = NSRect(x: 24, y: 54, width: bounds.width - 48, height: 130)
        card.paint(Palette.line, radius: 12)
        card.insetBy(dx: 1, dy: 1).paint(.controlBackgroundColor, radius: 11)
        NSRect(x: 40, y: 99, width: bounds.width - 80, height: 1).paint(Palette.line)
    }

    func refresh() {
        preferences = TemplatePreferences(defaults)
        editName.state = preferences.editName ? .on : .off
        autoOpen.state = preferences.autoOpen ? .on : .off
        reload(row: table.selectedRow)
    }

    private func reload(row: Int) {
        let visible = preferences.enabled
        defaultType.removeAllItems()
        defaultType.addItems(withTitles: FileTemplate.menuTitles(visible))
        defaultType.selectItem(at: visible.firstIndex(of: preferences.defaultTemplate) ?? 0)
        table.reloadData()
        let current = max(0, min(row, preferences.templates.count - 1))
        table.selectRowIndexes(IndexSet(integer: current), byExtendingSelection: false)
        table.scrollRowToVisible(current)
        updateSelection()
    }

    @objc private func selectType() {
        let visible = preferences.enabled
        let index = defaultType.indexOfSelectedItem
        guard visible.indices.contains(index) else { return }
        preferences.select(visible[index].id)
    }

    @objc private func changeOption(_ sender: NSButton) {
        if sender === editName { preferences.editName = sender.state == .on }
        else { preferences.autoOpen = sender.state == .on }
    }

    func numberOfRows(in tableView: NSTableView) -> Int { preferences.templates.count }

    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        guard preferences.templates.indices.contains(row) else { return nil }
        let item = preferences.templates[row]
        let value: String
        switch tableColumn?.identifier.rawValue {
        case "enabled":
            let check = NSButton(checkboxWithTitle: "", target: self, action: #selector(toggleRow(_:)))
            check.setAccessibilityLabel(L("启用") + " " + item.displayTitle)
            check.tag = row
            check.state = item.enabled ? .on : .off
            check.isEnabled = !item.enabled || preferences.enabled.count > 1
            check.toolTip = check.isEnabled ? nil : L("至少保留一个已启用的模板")
            return check
        case "title": value = item.displayTitle
        case "ext": value = item.ext.isEmpty ? L("无") : "." + item.ext
        default: value = item.builtIn ? L("内置") : (item.source == nil ? L("自定义") : L("导入"))
        }
        let cell = NSTableCellView(frame: NSRect(x: 0, y: 0, width: tableColumn?.width ?? 0, height: tableView.rowHeight))
        let label = NSTextField(labelWithString: value)
        label.lineBreakMode = .byTruncatingMiddle
        label.toolTip = value
        if !item.enabled { label.textColor = .secondaryLabelColor }
        label.place(0, 6, cell.bounds.width, 19)
        label.autoresizingMask = [.width, .minYMargin, .maxYMargin]
        cell.textField = label
        cell.addSubview(label)
        return cell
    }

    // 拖放仅限本表，拖动数据只含模板标识，不携带文本或源文件位置。
    func tableView(_ tableView: NSTableView, pasteboardWriterForRow row: Int) -> NSPasteboardWriting? {
        guard preferences.templates.indices.contains(row) else { return nil }
        let item = NSPasteboardItem()
        item.setString(preferences.templates[row].id, forType: Self.rowType)
        return item
    }

    func tableView(_ tableView: NSTableView, validateDrop info: NSDraggingInfo, proposedRow row: Int,
                   proposedDropOperation operation: NSTableView.DropOperation) -> NSDragOperation {
        guard info.draggingSource as? NSTableView === tableView, row >= 0 else { return [] }
        if operation == .on {
            let y = tableView.convert(info.draggingLocation, from: nil).y
            tableView.setDropRow(y > tableView.rect(ofRow: row).midY ? row + 1 : row, dropOperation: .above)
        }
        return .move
    }

    func tableView(_ tableView: NSTableView, acceptDrop info: NSDraggingInfo, row: Int,
                   dropOperation operation: NSTableView.DropOperation) -> Bool {
        guard info.draggingSource as? NSTableView === tableView, operation == .above,
              let id = info.draggingPasteboard.string(forType: Self.rowType),
              let source = preferences.templates.firstIndex(where: { $0.id == id }) else { return false }
        // 插入缝隙按原列表计数，向下移动时需要扣除被移出的行。
        let target = source < row ? row - 1 : row
        guard preferences.templates.indices.contains(target) else { return false }
        preferences.move(source, to: target)
        reload(row: target)
        return true
    }

    @objc private func toggleRow(_ sender: NSButton) {
        preferences.setEnabled(sender.state == .on, at: sender.tag)
        reload(row: sender.tag)
    }

    func tableViewSelectionDidChange(_ notification: Notification) { updateSelection() }

    private func updateSelection() {
        let row = table.selectedRow
        guard preferences.templates.indices.contains(row) else { return }
        let item = preferences.templates[row]
        edit.isEnabled = !item.builtIn
        remove.isEnabled = !item.builtIn
        up.isEnabled = row > 0
        down.isEnabled = row < preferences.templates.count - 1
        detail.stringValue = item.source?.path ?? (item.builtIn ? L("内置模板可以停用或调整顺序。") : L("自定义模板的初始内容会以 UTF-8 纯文本保存。"))
        detail.toolTip = detail.stringValue
    }

    @objc private func move(_ button: NSButton) {
        let target = table.selectedRow + (button === up ? -1 : 1)
        preferences.move(table.selectedRow, to: target)
        reload(row: target)
    }

    @objc private func chooseTemplate() {
        guard let window, window.attachedSheet == nil else { return }
        let panel = NSOpenPanel()
        panel.message = L("请选择普通文件。Twinly 只记录位置，新建时读取原文件的最新内容。")
        panel.prompt = L("导入模板")
        panel.canChooseDirectories = false
        panel.resolvesAliases = false
        panel.beginSheetModal(for: window) { [weak self] response in
            guard response == .OK, let self, let url = panel.url else { return }
            do {
                let row = try self.preferences.importFile(url)
                self.reload(row: row)
            } catch {
                let alert = NSAlert()
                alert.messageText = L("无法导入模板")
                alert.informativeText = error.localizedDescription
                alert.beginSheetModal(for: window)
            }
        }
    }

    @objc private func removeSelected() {
        let row = table.selectedRow
        guard let window, window.attachedSheet == nil, preferences.templates.indices.contains(row) else { return }
        let item = preferences.templates[row]
        guard !item.builtIn else { return }
        let alert = NSAlert()
        alert.messageText = L("移除模板「{0}」？", item.title)
        alert.informativeText = item.source == nil ? L("模板及其初始内容将从设置中移除。已创建的文件会保留。") : L("只移除模板引用，保留原文件和已创建的文件。")
        alert.addButton(withTitle: L("取消"))
        alert.addButton(withTitle: L("移除")).hasDestructiveAction = true
        alert.beginSheetModal(for: window) { [weak self] response in
            guard let self, response == .alertSecondButtonReturn else { return }
            self.preferences.remove(row)
            self.reload(row: row)
        }
    }

    @objc private func addText() { showEditor(row: nil) }

    @objc private func editSelected() {
        let row = table.selectedRow
        guard preferences.templates.indices.contains(row), !preferences.templates[row].builtIn else { return }
        showEditor(row: row)
    }

    private func showEditor(row: Int?) {
        guard let window, window.attachedSheet == nil else { return }
        let sheet = TemplateEditor(item: row.map { preferences.templates[$0] }) { [weak self] name, ext, body in
            guard let self else { return }
            let index = try self.preferences.saveTemplate(title: name, ext: ext, content: body, row: row)
            self.reload(row: index)
        }
        editor = sheet
        window.beginSheet(sheet.panel) { [weak self] _ in self?.editor = nil }
    }
}

/// 保留多行纯文本的引号、连字符及空白。编辑导入条目时只允许修改菜单名称。
@MainActor
private final class TemplateEditor: NSObject {
    private final class Background: Surface {
        override func draw(_ dirtyRect: NSRect) { bounds.paint(.windowBackgroundColor) }
    }

    let panel: NSPanel
    private let name = NSTextField()
    private let ext = NSTextField()
    private let body = NSTextView.scrollableTextView()
    private let errorNote = NSTextField(labelWithString: "")
    private let save: (String, String, String) throws -> Void

    init(item: FileTemplate?, save: @escaping (String, String, String) throws -> Void) {
        self.save = save
        let height: CGFloat = item?.source == nil ? 345 : 211
        let view = Background(frame: NSRect(x: 0, y: 0, width: 510, height: height))
        panel = NSPanel(contentRect: view.bounds, styleMask: [.titled], backing: .buffered, defer: false)
        super.init()
        panel.isReleasedWhenClosed = false
        panel.title = item == nil ? L("添加文本模板") : L("编辑模板")
        panel.contentView = view
        let imported = item?.source != nil
        let fields: [(NSTextField, String, CGFloat, CGFloat)] = [
            (name, L("模板名称"), 22, 297), (ext, imported ? L("扩展名") : L("扩展名（可选）"), 335, 153)
        ]
        for (field, caption, x, width) in fields {
            let label = NSTextField(labelWithString: caption)
            view.install(label, field)
            field.setAccessibilityLabel(caption)
            field.bezelStyle = .roundedBezel
            label.place(x, 18, width, 19)
            field.place(x, 40, width, 27)
        }
        name.stringValue = item?.title ?? ""
        name.placeholderString = L("例如 项目周报")
        ext.stringValue = item?.ext ?? ""
        ext.placeholderString = imported ? L("无") : L("例如 md")
        ext.isEnabled = !imported
        if let source = item?.source {
            let path = NSTextField(labelWithString: L("原文件  ") + source.path)
            path.lineBreakMode = .byTruncatingMiddle
            path.toolTip = source.path
            view.addSubview(path)
            path.place(22, 85, 466, 22)
        } else {
            let label = NSTextField(labelWithString: L("初始内容（可选）"))
            view.install(label, body)
            label.place(22, 83, 466, 20)
            body.place(22, 107, 466, 137)
            body.borderType = .bezelBorder
            if let text = body.documentView as? NSTextView {
                text.setAccessibilityLabel(label.stringValue)
                text.isRichText = false
                text.importsGraphics = false
                text.isAutomaticDashSubstitutionEnabled = false
                text.isAutomaticQuoteSubstitutionEnabled = false
                text.isAutomaticTextReplacementEnabled = false
                text.isAutomaticSpellingCorrectionEnabled = false
                text.allowsUndo = true
                text.font = .monospacedSystemFont(ofSize: 13, weight: .regular)
                text.textContainerInset = NSSize(width: 4, height: 6)
                text.string = item?.content ?? ""
            }
        }
        let cancel = NSButton(title: L("取消"), target: self, action: #selector(dismiss))
        let done = NSButton(title: item == nil ? L("添加") : L("保存"), target: self, action: #selector(accept))
        view.install(errorNote, cancel, done)
        errorNote.textColor = .systemRed
        errorNote.place(22, height - 88, 466, 21)
        cancel.place(294, height - 52, 94, 32)
        done.place(393, height - 52, 99, 32)
        cancel.keyEquivalent = "\u{1b}"
        done.keyEquivalent = "\r"
        panel.initialFirstResponder = name
    }

    @objc private func accept() {
        do {
            try save(name.stringValue, ext.stringValue, (body.documentView as? NSTextView)?.string ?? "")
            dismiss()
        } catch { errorNote.stringValue = error.localizedDescription }
    }

    @objc private func dismiss() { panel.sheetParent?.endSheet(panel) }
}
