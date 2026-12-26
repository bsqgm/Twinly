import AppKit

/// 同一份目录为快捷键面板、菜单、窗口和离线原型提供默认绑定。鼠标操作与系统命令仅供查阅。
struct Shortcut {
    enum Section: String, CaseIterable {
        case common = "常用操作", trackpad = "触控板手势", navigation = "目录导航", files = "文件管理", transfer = "复制与移动"
        case views = "视图与布局", search = "搜索与定位", tabs = "窗口与标签页"
        case drag = "拖放与收藏", system = "系统与访达"

        var symbolName: String {
            switch self {
            case .common: return "star.fill"
            case .trackpad: return "rectangle.and.hand.point.up.left"
            case .navigation: return "arrow.triangle.turn.up.right.diamond"
            case .files: return "folder"
            case .transfer: return "doc.on.doc"
            case .views: return "rectangle.split.2x1"
            case .search: return "magnifyingglass"
            case .tabs: return "macwindow.on.rectangle"
            case .drag: return "hand.draw"
            case .system: return "gearshape"
            }
        }
    }

    let section: Section
    let title: String
    let action: ShortcutAction?
    var keys: [String]
    let note: String
    let gesture: String
    let trackpad: TrackpadGesture?
    let common: Bool

    init(_ section: Section, _ title: String, _ keys: String = "", action: ShortcutAction? = nil, note: String = "",
         gesture: String = "", trackpad: TrackpadGesture? = nil, common: Bool = false) {
        self.section = section
        self.title = title
        self.action = action
        self.keys = keys.split(separator: " ").map(String.init)
        self.note = note
        self.gesture = gesture
        self.trackpad = trackpad
        self.common = common
    }

    static let all: [Shortcut] = [
        .init(.navigation, "返回上级目录", "⌘ ↑", action: .up, note: "双击文件区空白处", trackpad: .pinchIn, common: true),
        .init(.navigation, "进入文件夹", action: .enter, note: "未选择时，手势可进入指针下的文件夹", trackpad: .pinchOut),
        .init(.navigation, "后退", "⌘ [", action: .back, note: "鼠标后退侧键", trackpad: .swipeRight),
        .init(.navigation, "前进", "⌘ ]", action: .forward, note: "鼠标前进侧键", trackpad: .swipeLeft),
        .init(.navigation, "打开选中项目", "回车", action: .open),
        .init(.navigation, "编辑路径", "⌘ L", action: .path, note: "输入文件路径可定位并选中文件"),
        .init(.navigation, "复制并选中当前路径", gesture: "点按地址栏的当前目录名"),
        .init(.navigation, "刷新目录", "⌘ R", action: .reload),
        .init(.navigation, "在终端中打开当前文件夹", "⌥ ⌘ T", action: .terminal, note: "默认终端可在「设置」的「外部应用」中更改"),

        .init(.files, "新建文件夹", "⇧ ⌘ N", action: .newFolder, common: true),
        .init(.files, "新建文件", "⌥ ⌘ N", action: .newFile, note: "回车创建，Esc 取消。可在设置中更改默认模板", common: true),
        .init(.files, "重命名", "F2", action: .rename, note: "原地改分组名或收藏项、颜色标签和标签页的别名", common: true),
        .init(.files, "全选", "⌘ A", action: .selectAll),
        .init(.files, "选择多个不连续的项目", gesture: "按住 ⌘ 逐个点按"),
        .init(.files, "选择一段连续的项目", gesture: "按住 Shift 点按末项"),
        .init(.files, "移到废纸篓", "⌘ ⌫", action: .trash),
        .init(.files, "撤销文件操作", "⌘ Z", action: .undo),
        .init(.files, "还原到指定位置", gesture: "右键点按废纸篓中的项目"),

        .init(.transfer, "复制完整路径", "⇧ ⌘ C", action: .copyPath, note: "多选时每行复制一条路径", common: true),
        .init(.transfer, "复制文件", "⌘ C", action: .copy),
        .init(.transfer, "剪切文件", "⌘ X", action: .cut, note: "粘贴时才会移动文件"),
        .init(.transfer, "粘贴", "⌘ V", action: .paste),
        .init(.transfer, "将已复制的文件移到此处", "⌥ ⌘ V", action: .moveHere),
        .init(.transfer, "复制到另一栏", "F5", action: .copyAcross, note: "在双栏视图中使用"),
        .init(.transfer, "移动到另一栏", "F6", action: .moveAcross, note: "在双栏视图中使用"),

        .init(.views, "快速预览", "空格", action: .preview, note: "用方向键切换文件，按 Esc 或 ⌘W 关闭预览", common: true),
        .init(.views, "切换单栏与双栏", "⇧ ⌘ D", action: .dual),
        .init(.views, "显示或隐藏侧栏", "⌥ ⌘ S", action: .sidebar),
        .init(.views, "列表视图", "⌘ 1", action: .list),
        .init(.views, "图标视图", "⌘ 2", action: .grid),
        .init(.views, "分栏视图", "⌘ 3", action: .columns),
        .init(.views, "显示或隐藏简介", "⌘ I", action: .info),
        .init(.views, "切换隐藏文件显示", "⇧ ⌘ .", action: .hidden),

        .init(.search, "搜索当前目录", "⌘ F", action: .search, common: true),
        .init(.search, "筛选或搜索子目录", "⇧ ⌘ F", action: .filter, note: "勾选「包含子文件夹」可搜索下级目录"),
        .init(.search, "清除搜索或筛选", "Esc", action: .clear),
        .init(.search, "按名称快速筛选", note: "按退格键逐字删除，Esc 退出并恢复选择", gesture: "直接键入名称"),
        .init(.search, "切换匹配项", gesture: "按 ↑ 或 ↓"),
        .init(.search, "为选中项目设置颜色", gesture: "点按工具栏标签图标"),
        .init(.search, "按颜色浏览文件", gesture: "点按侧栏中的颜色标签"),

        .init(.tabs, "切换左右窗格", "Tab", action: .pane, common: true),
        .init(.tabs, "新建标签页", "⌘ T", action: .newTab, common: true),
        .init(.tabs, "关闭当前标签页", "⌘ W", action: .closeTab, note: "有快速预览时先关闭预览"),
        .init(.tabs, "恢复刚关闭的标签页", "⇧ ⌘ T", action: .reopen),
        .init(.tabs, "固定标签页", note: "下次启动时自动恢复", gesture: "右键点按标签页"),
        .init(.tabs, "调整顺序或跨栏移动", gesture: "拖动标签页"),
        .init(.tabs, "新建窗口", "⌘ N", action: .newWindow),

        .init(.drag, "收藏或取消收藏当前目录", "⌘ D", action: .favorite, note: "也可以点按地址栏的星标"),
        .init(.drag, "整理收藏", gesture: "拖到侧栏的收藏分组"),
        .init(.drag, "复制到另一栏", gesture: "拖到另一栏的文件区"),
        .init(.drag, "移动到另一栏", note: "在 Twinly 内拖动文件时使用", gesture: "按住 Shift 再松手"),
        .init(.drag, "临时展开文件夹", gesture: "拖动时悬停在文件夹上"),
        .init(.drag, "取消拖放", "Esc"),
        .init(.drag, "在指定窗格定位", note: "仅定位，不复制或移动文件", gesture: "拖到该栏的地址栏"),

        .init(.system, "打开 Twinly 设置", "⌘ ,", action: .settings, note: "管理桌面双击、文件定位和登录启动"),
        .init(.system, "从访达定位文件", note: "选中项目后打开访达的「服务」菜单", gesture: "选择「在 Twinly 中显示」"),
        .init(.system, "跳转到指定目录", "⇧ ⌘ G", note: "在打开或存储面板中使用，再粘贴路径并回车"),
        .init(.system, "从程序坞打开文件夹", gesture: "拖到 Twinly 图标上")
    ]

    // 组合键同时支持符号和英文写法，修饰键顺序不影响结果。
    static func results(in section: Section, query: String, overrides: [ShortcutAction: [String]] = [:],
                        gestures: [ShortcutAction: TrackpadGesture] = TrackpadGesture.defaults) -> [Shortcut] {
        let current = all.map { entry -> Shortcut in
            var item = entry
            if let action = item.action, let keys = overrides[action] { item.keys = keys }
            return item
        }
        let input = query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let trackpadNames = ["手势", "触控板", Section.trackpad.rawValue, L("手势").lowercased(), L(Section.trackpad.rawValue).lowercased()]
        if (input.isEmpty && section == .trackpad) || trackpadNames.contains(input) {
            return current.filter { $0.trackpad != nil }
        }
        // 用户搜索物理动作时，按当前分配查找，不能把“放大”固定指向进入文件夹。
        let motions: [TrackpadGesture]
        switch input {
        case "双指缩放", "缩放": motions = [.pinchIn, .pinchOut]
        case "缩小", "双指缩小", "双指捏合": motions = [.pinchIn]
        case "放大", "双指放大", "双指张开": motions = [.pinchOut]
        case "横滑", "轻扫", "双指横滑": motions = [.swipeRight, .swipeLeft]
        default: motions = []
        }
        if !motions.isEmpty {
            return current.filter { item in
                guard let action = item.action, let gesture = gestures[action] else { return false }
                return motions.contains(gesture)
            }
        }
        let aliases = ["改名": "重命名", "删除": "移到废纸篓", "复制路径": "复制完整路径",
                       "finder": "访达", "tabby": "在终端中打开当前文件夹", "terminal": "在终端中打开当前文件夹", "上一级": "上级目录", "快速查看": "快速预览"]
        let text = aliases[input] ?? input
        guard !text.isEmpty else { return current.filter { section == .common ? $0.common : $0.section == section } }
        var chord = text.replacingOccurrences(of: "+", with: "").replacingOccurrences(of: " ", with: "")
        for (name, key) in [("control","⌃"), ("ctrl","⌃"), ("command","⌘"), ("cmd","⌘"), ("shift","⇧"), ("option","⌥"), ("alt","⌥"),
                            ("space","空格"), ("return","回车"), ("enter","回车"), ("delete","⌫"), ("arrowup","↑"), ("arrowdown","↓"), ("left","←"), ("right","→")] {
            chord = chord.replacingOccurrences(of: name, with: key)
        }
        for key in ["空格", "回车"] {
            chord = chord.replacingOccurrences(of: L(key).lowercased().replacingOccurrences(of: " ", with: ""), with: key)
        }
        let modifiers = Set("⌃⌘⇧⌥")
        let required = Set(chord).intersection(modifiers)
        let key = String(chord.filter { !modifiers.contains($0) })
        return current.compactMap { item in
            // 保留原目录供键位持久化、原型同步和中文别名匹配。搜索也接受界面当前显示的译文。
            let binding = item.action.flatMap { gestures[$0] }
            let gestureName = item.trackpad == nil ? item.gesture : binding?.title ?? "不使用手势"
            let original = [item.title, item.note, gestureName]
            let words = (original + original.map { L($0) }).joined(separator: " ").lowercased()
            if item.section.rawValue == text || L(item.section.rawValue).lowercased() == input || words.contains(text) { return item }
            if text == Section.common.rawValue || input == L(Section.common.rawValue).lowercased() { return item.common ? item : nil }
            if key.isEmpty && !required.isEmpty && required.allSatisfy({ item.gesture.contains($0) }) { return item }
            let bindings = item.action?.bindings(overrides) ?? [item.keys]
            // 搜索 F4 等备用键时直接展示命中的组合。编辑仍作用于同一条命令。
            for candidate in bindings where !candidate.isEmpty {
                let flags = Set(candidate.joined()).intersection(modifiers)
                let match = key.isEmpty ? !required.isEmpty && required.isSubset(of: flags)
                    : (required.isEmpty || required == flags) && candidate.last?.lowercased() == key
                if match {
                    var result = item
                    result.keys = candidate
                    return result
                }
            }
            return nil
        }
    }
}

/// 搜索跨越全部分类，清空后回到上一次选择。面板由当前窗口作为工作表持有。
@MainActor
final class ShortcutGuide: NSPanel, NSSearchFieldDelegate {
    let settings: ShortcutSettings
    let search = NSSearchField()
    private let heading = NSTextField(labelWithString: "")
    private(set) var editor: ShortcutEditor?
    private let singleAction: Bool
    private var recorder: Any?
    private let restoreAll = NSButton(title: L("全部恢复默认…"), target: nil, action: nil)
    private let done = NSButton(title: L("完成"), target: nil, action: nil)
    private let scroll = NSScrollView()
    private let list = Surface()
    private let empty = NSTextField(labelWithString: L("没有匹配的操作"))
    private let reset = NSButton(title: L("清除搜索"), target: nil, action: nil)
    private var buttons: [SectionButton] = []
    private(set) var section = Shortcut.Section.common
    private(set) var entries: [Shortcut] = []

    init(settings: ShortcutSettings, editing action: ShortcutAction? = nil) {
        self.settings = settings
        singleAction = action != nil
        let body = GuideBackground(frame: NSRect(x: 0, y: 0, width: 864, height: 496))
        if singleAction { body.setFrameSize(ShortcutEditor.pageSize) }
        super.init(contentRect: body.bounds, styleMask: [.titled, .fullSizeContentView], backing: .buffered, defer: false)
        title = L("快捷键与操作")
        titleVisibility = .hidden
        titlebarAppearsTransparent = true
        titlebarSeparatorStyle = .none
        isReleasedWhenClosed = false
        hidesOnDeactivate = false
        contentView = body
        // 设置中的键帽只展开对应命令，沿用同一套录入、冲突检查和取消逻辑。
        if let action {
            title = L("修改快捷键")
            edit(action)
            initialFirstResponder = editor
            return
        }

        let icon = NSImageView(image: NSApp.applicationIconImage)
        let name = NSTextField(labelWithString: "Twinly")
        name.font = .systemFont(ofSize: 18, weight: .bold)
        body.install(icon, name)
        icon.place(19, 17, 38, 38)
        name.place(63, 24, 104, 25)
        for (index, section) in Shortcut.Section.allCases.enumerated() {
            let button = SectionButton(section)
            button.invoke = { [weak self] in self?.choose(section) }
            body.addSubview(button)
            button.place(12, 75 + CGFloat(index * 39) + (index == 0 ? 0 : 18), 198, 36)
            buttons.append(button)
        }

        body.install(heading, search, scroll, done, empty, reset)
        heading.font = .systemFont(ofSize: 20, weight: .bold)
        heading.place(247, 23, 265, 28)
        search.placeholderString = L("搜索操作或快捷键")
        search.setAccessibilityLabel(L("搜索所有操作和快捷键"))
        search.sendsSearchStringImmediately = true
        search.delegate = self
        search.controlSize = .large
        search.focusRingType = .none
        search.place(529, 20, 309, 32)
        initialFirstResponder = search

        scroll.drawsBackground = false
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        scroll.automaticallyAdjustsContentInsets = false
        scroll.documentView = list
        scroll.place(223, 70, 641, 368)
        empty.font = .systemFont(ofSize: 15, weight: .medium)
        empty.textColor = .secondaryLabelColor
        empty.alignment = .center
        empty.place(249, 214, 589, 24)
        reset.bezelStyle = .rounded
        reset.target = self
        reset.action = #selector(clearSearch)
        reset.place(470, 248, 148, 30)

        let legend = NSTextField(labelWithString: L("选择手势或点按键帽修改"))
        legend.font = .systemFont(ofSize: 12)
        legend.textColor = .secondaryLabelColor
        body.addSubview(legend)
        legend.place(248, 458, 295, 20)
        body.addSubview(restoreAll)
        restoreAll.bezelStyle = .rounded
        restoreAll.target = self
        restoreAll.action = #selector(resetAll)
        restoreAll.place(548, 451, 164, 32)
        done.bezelStyle = .rounded
        done.controlSize = .large
        done.keyEquivalent = "\r"
        done.target = self
        done.action = #selector(finish)
        done.place(722, 449, 119, 36)
        NotificationCenter.default.addObserver(self, selector: #selector(bindingsChanged),
                                               name: ShortcutSettings.changed, object: settings)
        refresh()
    }

    required init?(coder: NSCoder) { fatalError("仅使用代码创建") }

    @objc private func bindingsChanged() {
        guard editor == nil else { return }
        let offset = scroll.documentVisibleRect.origin
        refresh()
        list.scroll(offset)
    }

    @objc private func resetAll() { edit(nil) }
    @objc private func resetGestures() { settings.resetGestures() }

    func edit(_ action: ShortcutAction?) {
        guard editor == nil, let body = contentView else { return }
        makeFirstResponder(nil)
        for button in buttons { button.isEnabled = false }
        for view in body.subviews where view.frame.minX > 222 { view.isHidden = true }
        let page = ShortcutEditor(settings: settings, action: action) { [weak self] in self?.stopEditing() }
        if singleAction { page.setFrameOrigin(.zero) }
        body.addSubview(page)
        editor = page
        makeFirstResponder(page)
        // 在 AppKit 派发菜单命令之前截取本面板的按键，不注册全局热键，也不读取其他窗口输入。
        recorder = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard let self, Self.recordingGuide(for: event) === self else { return event }
            self.editor?.record(event)
            return nil
        }
    }

    // 工作表切换焦点时，按键可能仍指向父窗口。只接管这对窗口的录入事件。
    static func recordingGuide(for event: NSEvent) -> ShortcutGuide? {
        guard event.type == .keyDown, let target = event.window ?? NSApp.keyWindow,
              let guide = (target as? ShortcutGuide) ?? (target.attachedSheet as? ShortcutGuide),
              guide.editor != nil else { return nil }
        return guide
    }

    func stopEditing() {
        guard let editor else { return }
        if let recorder { NSEvent.removeMonitor(recorder); self.recorder = nil }
        editor.removeFromSuperview()
        self.editor = nil
        if singleAction { finish(); return }
        for button in buttons { button.isEnabled = true }
        for view in contentView?.subviews ?? [] where view.frame.minX > 222 { view.isHidden = false }
        refresh()
        makeFirstResponder(search)
    }

    deinit {
        if let recorder { NSEvent.removeMonitor(recorder) }
    }

    func choose(_ category: Shortcut.Section) {
        section = category
        search.stringValue = ""
        refresh()
    }

    func controlTextDidChange(_ obj: Notification) { refresh() }

    func refresh() {
        guard editor == nil else { return }
        restoreAll.isEnabled = settings.customizationCount > 0
        let query = search.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        entries = Shortcut.results(in: section, query: query, overrides: settings.overrides, gestures: settings.gestures)
        heading.stringValue = query.isEmpty ? L(section.rawValue) : L("搜索结果 · ") + String(entries.count)
        for button in buttons {
            button.selected = query.isEmpty && section == button.section
            button.setAccessibilitySelected(button.selected)
        }
        empty.isHidden = !entries.isEmpty
        reset.isHidden = !entries.isEmpty
        scroll.isHidden = entries.isEmpty
        list.subviews.forEach { $0.removeFromSuperview() }
        // 手势分类单列出四个命令。其他分类和跨分类搜索仍共用这些控件。
        let trackpad = section == .trackpad && query.isEmpty
        let top: CGFloat = trackpad ? 32 : 0
        let height: CGFloat = trackpad ? 61 : max(40, min(46, floor(scroll.bounds.height / CGFloat(max(1, entries.count)))))
        list.place(0, 0, scroll.bounds.width, max(scroll.bounds.height, height * CGFloat(entries.count)))
        scroll.tile()
        list.setFrameSize(NSSize(width: scroll.contentSize.width, height: list.frame.height))
        // 按最长的自定义组合给键帽留出空间，保持每行的下拉菜单对齐。
        let keyboard = max(96, entries.filter { $0.trackpad != nil }.map(ShortcutRow.bindingWidth).max() ?? 0)
        let menuWidth: CGFloat = 185
        let menuX = list.bounds.width - 26 - keyboard - 16 - menuWidth
        if trackpad { addGestureLabels(menuX: menuX, menuWidth: menuWidth, bottom: top + height * CGFloat(entries.count)) }
        for (index, item) in entries.enumerated() {
            let custom = item.action.map { settings.overrides[$0] != nil } ?? false
            let row = ShortcutRow(item, first: index == 0, custom: custom)
            if let action = item.action { row.invoke = { [weak self] in self?.edit(action) } }
            list.addSubview(row)
            row.place(0, top + CGFloat(index) * height, list.bounds.width, height)
            row.autoresizingMask = [.width]
            if let action = item.action, item.trackpad != nil {
                let picker = GesturePicker(action, settings: settings)
                list.addSubview(picker)
                picker.place(menuX, row.frame.midY - 13, menuWidth, 26)
                row.gestureColumn = menuX
            }
        }
        list.scroll(.zero)
    }

    private func addGestureLabels(menuX: CGFloat, menuWidth: CGFloat, bottom: CGFloat) {
        func column(_ title: String, x: CGFloat, width: CGFloat, align: NSTextAlignment = .left) {
            let label = NSTextField(labelWithString: title)
            label.font = .systemFont(ofSize: 11.5, weight: .medium)
            label.textColor = .secondaryLabelColor
            label.alignment = align
            list.addSubview(label)
            label.place(x, 11, width, 18)
        }
        column(L("操作"), x: 24, width: menuX - 32)
        column(L("手势"), x: menuX + 4, width: menuWidth - 8)
        let keysX = menuX + menuWidth + 6
        column(L("快捷键"), x: keysX, width: list.bounds.width - keysX - 24, align: .right)
        let note = NSTextField(wrappingLabelWithString: L("在文件区用双指操作。更改手势不会影响键盘快捷键。"))
        note.font = .systemFont(ofSize: 12)
        note.textColor = .secondaryLabelColor
        let button = NSButton(title: L("恢复默认手势"), target: self, action: #selector(resetGestures))
        button.bezelStyle = .rounded
        button.isEnabled = settings.gestures != TrackpadGesture.defaults
        list.install(note, button)
        button.place(list.bounds.width - 211, bottom + 19, 190, 32)
        let width = button.frame.minX - 42
        let height = note.cell?.cellSize(forBounds: NSRect(x: 0, y: 0, width: width, height: 70)).height ?? 34
        note.place(24, button.frame.midY - height / 2, width, ceil(height))
    }

    @objc private func finish() { sheetParent?.endSheet(self) }
    @objc private func clearSearch() {
        choose(section)
        search.selectText(nil)
    }

    override func cancelOperation(_ sender: Any?) {
        if editor != nil { stopEditing() }
        else if search.stringValue.isEmpty { finish() }
        else { clearSearch() }
    }

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        if let editor { editor.record(event); return true }
        if event.modifierFlags.intersection([.command, .control, .option, .shift]) == .command {
            switch event.charactersIgnoringModifiers?.lowercased() {
            case "f": search.selectText(nil); return true
            case "w": finish(); return true
            default: break
            }
        }
        return super.performKeyEquivalent(with: event)
    }

    func control(_ control: NSControl, textView: NSTextView, doCommandBy commandSelector: Selector) -> Bool {
        guard !textView.hasMarkedText() else { return false }
        if commandSelector == #selector(cancelOperation(_:)) { cancelOperation(nil); return true }
        return false
    }
}

private final class GuideBackground: Surface {
    override func draw(_ dirtyRect: NSRect) {
        bounds.paint(.controlBackgroundColor)
        let sidebar = NSRect(x: 0, y: 0, width: 222, height: bounds.height)
        sidebar.paint(.windowBackgroundColor)
        sidebar.paint(Palette.accent.withAlphaComponent(0.035))
        NSRect(x: 222, y: 0, width: 1, height: bounds.height).paint(.separatorColor)
        NSRect(x: 23, y: 122, width: 136, height: 1).paint(.separatorColor)
        for y: CGFloat in [69, 438] { NSRect(x: 223, y: y, width: 641, height: 1).paint(.separatorColor) }
    }
}

private final class SectionButton: ToolButton {
    let section: Shortcut.Section

    init(_ section: Shortcut.Section) {
        self.section = section
        super.init(nil, L(section.rawValue))
        toolTip = L(section.rawValue)
        toolTip = nil
    }

    required init?(coder: NSCoder) { fatalError("仅使用代码创建") }

    override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)
        let color: NSColor = selected ? .controlAccentColor : .labelColor
        let tint = selected ? color : NSColor.labelColor.withAlphaComponent(0.65)
        let config = NSImage.SymbolConfiguration(paletteColors: [tint])
        let icon = symbol(section.symbolName)?.withSymbolConfiguration(config)
        drawIcon(icon, in: NSRect(x: 12, y: 9, width: 18, height: 18))
        L(section.rawValue).paint(NSRect(x: 40, y: 0, width: 155, height: 36),
                               font: .systemFont(ofSize: 13.5, weight: selected ? .semibold : .regular), color: color)
    }
}

/// 键盘录入保留整行点击区域，独立的手势菜单在上层优先响应。
final class ShortcutRow: ToolButton {
    private let item: Shortcut
    private let first: Bool
    private let custom: Bool
    var gestureColumn: CGFloat?

    private static func keycap(_ key: String) -> (font: NSFont, width: CGFloat) {
        let font = NSFont.systemFont(ofSize: key.count == 1 ? 14 : 12, weight: .medium)
        return (font, max(27, ceil((key as NSString).size(withAttributes: [.font: font]).width) + 16))
    }

    static func bindingWidth(_ item: Shortcut) -> CGFloat {
        if item.keys.isEmpty {
            let size = (L("未设置") as NSString).size(withAttributes: [.font: NSFont.systemFont(ofSize: 12)])
            return 25 + max(62, ceil(size.width) + 2)
        }
        return 25 + item.keys.reduce(0) { $0 + keycap(L($1)).width + 5 }
    }

    init(_ item: Shortcut, first: Bool, custom: Bool) {
        self.item = item
        self.first = first
        self.custom = custom
        super.init(nil, L(item.title))
        isEnabled = item.action != nil
        toolTip = isEnabled ? L("修改「{0}」的快捷键", L(item.title)) : item.keys.isEmpty ? nil : L("由 macOS 控制")
        // 长说明截断时，鼠标悬停和旁白仍可获得完整的手势和操作说明。
        toolTip = [toolTip ?? L(item.title), L(item.gesture), L(item.note)].filter { !$0.isEmpty }.joined(separator: "\n")
        if !isEnabled { setAccessibilityRole(.staticText) }
        let labels = ["⌃": "Control", "⌘": "Command", "⇧": "Shift", "⌥": "Option", "⌫": L("删除键"), "↑": L("向上键")]
        let keys = item.keys.map { labels[$0] ?? L($0) }.joined(separator: L(" 加 "))
        setAccessibilityLabel([L(item.title), keys, L(item.gesture), L(item.note), isEnabled ? L("修改快捷键") : ""].filter { !$0.isEmpty }.joined(separator: "，"))
    }

    required init?(coder: NSCoder) { fatalError("仅使用代码创建") }

    override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)
        let inset: CGFloat = 26
        if !first {
            NSRect(x: inset, y: 0, width: bounds.width - 2 * inset, height: 1).paint(NSColor.separatorColor.withAlphaComponent(0.12))
        }
        var right = bounds.maxX - inset
        if isEnabled || !item.keys.isEmpty {
            let color: NSColor = custom ? .controlAccentColor : .secondaryLabelColor
            let icon = symbol(isEnabled ? "pencil" : "lock.fill", size: 13)
            drawIcon(icon?.withSymbolConfiguration(.init(paletteColors: [color])),
                     in: NSRect(x: right - 14, y: bounds.midY - 7, width: 14, height: 14))
            right -= 25
            if item.keys.isEmpty {
                let width = Self.bindingWidth(item) - 25
                L("未设置").paint(NSRect(x: right - width, y: 0, width: width, height: bounds.height),
                            font: .systemFont(ofSize: 12), color: color, align: .right)
                right -= width
            }
        }
        if !L(item.gesture).isEmpty {
            let font = NSFont.systemFont(ofSize: 12.5)
            let width = min(bounds.width * 0.47, ceil((L(item.gesture) as NSString).size(withAttributes: [.font: font]).width) + 2)
            right -= width
            L(item.gesture).paint(NSRect(x: right, y: 0, width: width, height: bounds.height),
                               font: font, color: .secondaryLabelColor, align: .right)
        }
        for token in item.keys.reversed() {
            let key = L(token)
            let (font, width) = Self.keycap(key)
            let cap = NSRect(x: right - width, y: floor(bounds.midY) - 12, width: width, height: 25)
            cap.paint(custom ? Palette.accent.withAlphaComponent(0.4) : .separatorColor, radius: 6)
            let face = NSRect(x: cap.minX + 1, y: cap.minY + 1, width: width - 2, height: 22)
            face.paint(.controlBackgroundColor, radius: 5)
            face.paint(custom ? Palette.selected : NSColor.labelColor.withAlphaComponent(0.045), radius: 5)
            key.paint(face, font: font, align: .center)
            right = cap.minX - 5
        }
        let width = (gestureColumn ?? right) - inset - 12
        let note = L(item.note)
        let detail = !note.isEmpty
        let font = NSFont.systemFont(ofSize: 11.5)
        let wrap = bounds.height >= 60 && (note as NSString).size(withAttributes: [.font: font]).width > width
        let y = bounds.midY - (wrap ? 26 : 19)
        L(item.title).paint(NSRect(x: inset, y: detail ? y : 0, width: width, height: detail ? 21 : bounds.height),
                         font: .systemFont(ofSize: 13.5, weight: .medium))
        if wrap {
            (note as NSString).draw(with: NSRect(x: inset, y: y + 21, width: width, height: 32),
                                    options: [.usesLineFragmentOrigin, .truncatesLastVisibleLine],
                                    attributes: [.font: font, .foregroundColor: NSColor.secondaryLabelColor])
        } else if detail {
            note.paint(NSRect(x: inset, y: y + 20, width: width, height: 17), font: font, color: .secondaryLabelColor)
        }
    }
}
