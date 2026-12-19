import AppKit

/// 操作说明只用于查阅，不执行命令，也不读取当前选中的文件。
struct Shortcut {
    enum Section: String, CaseIterable {
        case common = "常用操作", navigation = "目录导航", files = "文件管理", transfer = "复制与移动"
        case views = "视图与布局", search = "搜索与定位", tabs = "窗口与标签页"
        case drag = "拖放与收藏", system = "系统与访达"

        var symbolName: String {
            switch self {
            case .common: return "star.fill"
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
    let keys: [String]
    let note: String
    let gesture: String
    let common: Bool

    init(_ section: Section, _ title: String, _ keys: String = "", note: String = "",
         gesture: String = "", common: Bool = false) {
        self.section = section
        self.title = title
        self.keys = keys.split(separator: " ").map(String.init)
        self.note = note
        self.gesture = gesture
        self.common = common
    }

    static let all: [Shortcut] = [
        .init(.navigation, "返回上级目录", "⌘ ↑", note: "也可以双击文件区空白处", common: true),
        .init(.navigation, "后退", "⌘ [", note: "也可按鼠标后退侧键"),
        .init(.navigation, "前进", "⌘ ]", note: "也可按鼠标前进侧键"),
        .init(.navigation, "打开选中项目", "回车"),
        .init(.navigation, "编辑路径", "⌘ L", note: "输入文件路径可定位并选中文件"),
        .init(.navigation, "复制并选中当前路径", gesture: "点按地址栏的当前目录名"),
        .init(.navigation, "刷新目录", "⌘ R"),

        .init(.files, "新建文件夹", "⇧ ⌘ N", common: true),
        .init(.files, "重命名", "F2", note: "选中后稍等再点名称。回车确认，Esc 取消", common: true),
        .init(.files, "全选", "⌘ A"),
        .init(.files, "选择多个不连续的项目", gesture: "按住 ⌘ 逐个点按"),
        .init(.files, "选择一段连续的项目", gesture: "按住 Shift 点按末项"),
        .init(.files, "移到废纸篓", "⌘ ⌫"),
        .init(.files, "撤销文件操作", "⌘ Z"),
        .init(.files, "还原到指定位置", gesture: "右键点按废纸篓中的项目"),

        .init(.transfer, "复制完整路径", "⇧ ⌘ C", note: "多选时每行复制一条路径", common: true),
        .init(.transfer, "复制文件", "⌘ C"),
        .init(.transfer, "剪切文件", "⌘ X", note: "粘贴时才会移动文件"),
        .init(.transfer, "粘贴", "⌘ V"),
        .init(.transfer, "将已复制的文件移到此处", "⌥ ⌘ V"),
        .init(.transfer, "复制到另一栏", "F5", note: "在双栏视图中使用"),
        .init(.transfer, "移动到另一栏", "F6", note: "在双栏视图中使用"),

        .init(.views, "快速预览", "空格", note: "预览时用方向键切换文件", common: true),
        .init(.views, "切换单栏与双栏", "⇧ ⌘ D"),
        .init(.views, "显示或隐藏侧栏", "⌥ ⌘ S"),
        .init(.views, "列表视图", "⌘ 1"),
        .init(.views, "图标视图", "⌘ 2"),
        .init(.views, "分栏视图", "⌘ 3"),
        .init(.views, "显示或隐藏简介", "⌘ I"),
        .init(.views, "切换隐藏文件显示", "⇧ ⌘ ."),

        .init(.search, "搜索当前目录", "⌘ F", common: true),
        .init(.search, "筛选或搜索子目录", "⇧ ⌘ F", note: "勾选「包含子文件夹」可搜索下级目录"),
        .init(.search, "清除搜索或筛选", "Esc"),
        .init(.search, "按名称定位文件", gesture: "直接键入名称"),
        .init(.search, "切换匹配项", gesture: "按 ↑ 或 ↓"),
        .init(.search, "为选中项目设置颜色", gesture: "点按工具栏标签图标"),
        .init(.search, "按颜色浏览文件", gesture: "点按侧栏中的颜色标签"),

        .init(.tabs, "切换左右窗格", "Tab", common: true),
        .init(.tabs, "新建标签页", "⌘ T", common: true),
        .init(.tabs, "关闭当前标签页", "⌘ W"),
        .init(.tabs, "恢复刚关闭的标签页", "⇧ ⌘ T"),
        .init(.tabs, "固定标签页", note: "下次启动时自动恢复", gesture: "右键点按标签页"),
        .init(.tabs, "调整顺序或跨栏移动", gesture: "拖动标签页"),
        .init(.tabs, "新建窗口", "⌘ N"),

        .init(.drag, "收藏或取消收藏当前目录", "⌘ D", note: "也可以点按地址栏的星标"),
        .init(.drag, "整理收藏", gesture: "拖到侧栏的收藏分组"),
        .init(.drag, "复制到另一栏", gesture: "拖到另一栏的文件区"),
        .init(.drag, "移动到另一栏", note: "在 Twinly 内拖动文件时使用", gesture: "按住 Shift 再松手"),
        .init(.drag, "临时展开文件夹", gesture: "拖动时悬停在文件夹上"),
        .init(.drag, "取消拖放", "Esc"),
        .init(.drag, "在指定窗格定位", note: "仅定位，不复制或移动文件", gesture: "拖到该栏的地址栏"),

        .init(.system, "打开 Twinly 设置", "⌘ ,", note: "管理桌面双击、文件定位和登录启动"),
        .init(.system, "从访达定位文件", note: "选中项目后打开访达的「服务」菜单", gesture: "选择「在 Twinly 中显示」"),
        .init(.system, "跳转到指定目录", "⇧ ⌘ G", note: "在打开或存储面板中使用，再粘贴路径并回车"),
        .init(.system, "从程序坞打开文件夹", gesture: "拖到 Twinly 图标上")
    ]

    // 组合键同时支持符号和英文写法，修饰键顺序不影响结果。
    static func results(in section: Section, query: String) -> [Shortcut] {
        let input = query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let aliases = ["改名": "重命名", "删除": "移到废纸篓", "复制路径": "复制完整路径",
                       "finder": "访达", "上一级": "上级目录", "快速查看": "快速预览"]
        let text = aliases[input] ?? input
        guard !text.isEmpty else { return all.filter { section == .common ? $0.common : $0.section == section } }
        var chord = text.replacingOccurrences(of: "+", with: "").replacingOccurrences(of: " ", with: "")
        for (name, key) in [("command","⌘"), ("cmd","⌘"), ("shift","⇧"), ("option","⌥"), ("alt","⌥"),
                            ("space","空格"), ("return","回车"), ("enter","回车"), ("delete","⌫")] {
            chord = chord.replacingOccurrences(of: name, with: key)
        }
        let modifiers = Set("⌘⇧⌥")
        let required = Set(chord).intersection(modifiers)
        let key = String(chord.filter { !modifiers.contains($0) })
        return all.filter { item in
            let words = [item.title, item.note, item.gesture].joined(separator: " ").lowercased()
            if item.section.rawValue == text || words.contains(text) { return true }
            if text == Section.common.rawValue { return item.common }
            let keys = item.keys.joined().lowercased()
            guard !required.isEmpty else { return !key.isEmpty && item.keys.last?.lowercased() == key }
            let flags = Set(keys).intersection(modifiers)
            if key.isEmpty {
                return required.isSubset(of: flags) || required.allSatisfy { item.gesture.contains($0) }
            }
            return required == flags && item.keys.last?.lowercased() == key
        }
    }
}

/// 搜索跨越全部分类，清空后回到上一次选择。面板由当前窗口作为工作表持有。
@MainActor
final class ShortcutGuide: NSPanel, NSSearchFieldDelegate {
    let search = NSSearchField()
    private let heading = NSTextField(labelWithString: "")
    private let done = NSButton(title: "完成", target: nil, action: nil)
    private let scroll = NSScrollView()
    private let list = Surface()
    private let empty = NSTextField(labelWithString: "没有匹配的操作")
    private let reset = NSButton(title: "清除搜索", target: nil, action: nil)
    private var buttons: [SectionButton] = []
    private(set) var section = Shortcut.Section.common
    private(set) var entries: [Shortcut] = []

    init() {
        let body = GuideBackground(frame: NSRect(x: 0, y: 0, width: 694, height: 496))
        super.init(contentRect: body.bounds, styleMask: [.titled, .fullSizeContentView], backing: .buffered, defer: false)
        title = "快捷键与操作"
        titleVisibility = .hidden
        titlebarAppearsTransparent = true
        titlebarSeparatorStyle = .none
        isReleasedWhenClosed = false
        hidesOnDeactivate = false
        contentView = body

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
            button.place(12, 75 + CGFloat(index * 42) + (index == 0 ? 0 : 18), 158, 36)
            buttons.append(button)
        }

        body.install(heading, search, scroll, done, empty, reset)
        heading.font = .systemFont(ofSize: 20, weight: .bold)
        heading.place(207, 23, 195, 28)
        search.placeholderString = "搜索操作或快捷键"
        search.setAccessibilityLabel("搜索所有操作和快捷键")
        search.sendsSearchStringImmediately = true
        search.delegate = self
        search.controlSize = .large
        search.focusRingType = .none
        search.place(419, 20, 249, 32)
        initialFirstResponder = search

        scroll.drawsBackground = false
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        scroll.automaticallyAdjustsContentInsets = false
        scroll.documentView = list
        scroll.place(183, 70, 511, 368)
        empty.font = .systemFont(ofSize: 15, weight: .medium)
        empty.textColor = .secondaryLabelColor
        empty.alignment = .center
        empty.place(209, 214, 459, 24)
        reset.bezelStyle = .rounded
        reset.target = self
        reset.action = #selector(clearSearch)
        reset.place(386, 248, 104, 30)

        let legend = NSTextField(labelWithString: "⌘  Command      ⇧  Shift      ⌥  Option")
        legend.font = .systemFont(ofSize: 12)
        legend.textColor = .secondaryLabelColor
        body.addSubview(legend)
        legend.place(208, 458, 320, 20)
        done.bezelStyle = .rounded
        done.controlSize = .large
        done.keyEquivalent = "\r"
        done.target = self
        done.action = #selector(finish)
        done.place(580, 449, 91, 36)
        refresh()
    }

    required init?(coder: NSCoder) { fatalError("仅使用代码创建") }

    func choose(_ category: Shortcut.Section) {
        section = category
        search.stringValue = ""
        refresh()
    }

    func controlTextDidChange(_ obj: Notification) { refresh() }

    func refresh() {
        let query = search.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        entries = Shortcut.results(in: section, query: query)
        heading.stringValue = query.isEmpty ? section.rawValue : "搜索结果 · " + String(entries.count)
        for button in buttons {
            button.selected = query.isEmpty && section == button.section
            button.setAccessibilitySelected(button.selected)
        }
        empty.isHidden = !entries.isEmpty
        reset.isHidden = !entries.isEmpty
        scroll.isHidden = entries.isEmpty
        list.subviews.forEach { $0.removeFromSuperview() }
        let height: CGFloat = 46
        list.place(0, 0, scroll.bounds.width, max(scroll.bounds.height, height * CGFloat(entries.count)))
        scroll.tile()
        list.setFrameSize(NSSize(width: scroll.contentSize.width, height: list.frame.height))
        for (index, item) in entries.enumerated() {
            let row = ShortcutRow(item, first: index == 0)
            list.addSubview(row)
            row.place(0, CGFloat(index) * height, list.bounds.width, height)
            row.autoresizingMask = [.width]
        }
        list.scroll(.zero)
    }

    @objc private func finish() { sheetParent?.endSheet(self) }
    @objc private func clearSearch() {
        choose(section)
        search.selectText(nil)
    }

    override func cancelOperation(_ sender: Any?) {
        if search.stringValue.isEmpty { finish() } else { clearSearch() }
    }

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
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
        let sidebar = NSRect(x: 0, y: 0, width: 182, height: bounds.height)
        sidebar.paint(.windowBackgroundColor)
        sidebar.paint(Palette.accent.withAlphaComponent(0.035))
        NSRect(x: 182, y: 0, width: 1, height: bounds.height).paint(.separatorColor)
        NSRect(x: 23, y: 122, width: 136, height: 1).paint(.separatorColor)
        for y: CGFloat in [69, 438] { NSRect(x: 183, y: y, width: 511, height: 1).paint(.separatorColor) }
    }
}

private final class SectionButton: ToolButton {
    let section: Shortcut.Section

    init(_ section: Shortcut.Section) {
        self.section = section
        super.init(nil, section.rawValue)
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
        section.rawValue.paint(NSRect(x: 40, y: 0, width: 115, height: 36),
                               font: .systemFont(ofSize: 13.5, weight: selected ? .semibold : .regular), color: color)
    }
}

/// 每行作为一个静态文本提供给旁白。键帽只表示按键，不创建可点击的假按钮。
private final class ShortcutRow: NSView {
    private let item: Shortcut
    private let first: Bool
    override var isFlipped: Bool { true }

    init(_ item: Shortcut, first: Bool) {
        self.item = item
        self.first = first
        super.init(frame: .zero)
        setAccessibilityElement(true)
        setAccessibilityRole(.staticText)
        let labels = ["⌘": "Command", "⇧": "Shift", "⌥": "Option", "⌫": "删除键", "↑": "向上键"]
        let keys = item.keys.map { labels[$0] ?? $0 }.joined(separator: " 加 ")
        setAccessibilityLabel([item.title, keys, item.gesture, item.note].filter { !$0.isEmpty }.joined(separator: "，"))
    }

    required init?(coder: NSCoder) { fatalError("仅使用代码创建") }

    override func draw(_ dirtyRect: NSRect) {
        let inset: CGFloat = 26
        if !first {
            NSRect(x: inset, y: 0, width: bounds.width - 2 * inset, height: 1).paint(NSColor.separatorColor.withAlphaComponent(0.12))
        }
        var right = bounds.maxX - inset
        if !item.gesture.isEmpty {
            let font = NSFont.systemFont(ofSize: 12.5)
            let width = ceil((item.gesture as NSString).size(withAttributes: [.font: font]).width) + 2
            right -= width
            item.gesture.paint(NSRect(x: right, y: 0, width: width, height: bounds.height),
                               font: font, color: .secondaryLabelColor, align: .right)
        }
        for key in item.keys.reversed() {
            let font = NSFont.systemFont(ofSize: key.count == 1 ? 14 : 12, weight: .medium)
            let width = max(27, ceil((key as NSString).size(withAttributes: [.font: font]).width) + 16)
            let cap = NSRect(x: right - width, y: 11, width: width, height: 25)
            cap.paint(.separatorColor, radius: 6)
            let face = NSRect(x: cap.minX + 1, y: cap.minY + 1, width: width - 2, height: 22)
            face.paint(.controlBackgroundColor, radius: 5)
            face.paint(NSColor.labelColor.withAlphaComponent(0.045), radius: 5)
            key.paint(face, font: font, align: .center)
            right = cap.minX - 5
        }
        let width = right - inset - 12
        let detail = !item.note.isEmpty
        item.title.paint(NSRect(x: inset, y: detail ? 4 : 0, width: width, height: detail ? 21 : bounds.height),
                         font: .systemFont(ofSize: 13.5, weight: .medium))
        if detail {
            item.note.paint(NSRect(x: inset, y: 24, width: width, height: 17),
                            font: .systemFont(ofSize: 11.5), color: .secondaryLabelColor)
        }
    }
}
