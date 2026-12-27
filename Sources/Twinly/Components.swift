import AppKit

/// 统一的系统色与尺寸。颜色在绘制时解析，系统切换深浅色时无需重建窗口。
enum Palette {
    static let accent = NSColor.controlAccentColor
    static let line = NSColor(name: nil) { appearance in
        appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
            ? NSColor(white: 0.25, alpha: 1)
            : NSColor(srgbRed: 0.87, green: 0.89, blue: 0.93, alpha: 1)
    }
    static let matchBackground = NSColor(name: nil) { appearance in
        let dark = appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
        return NSColor.systemYellow.withAlphaComponent(dark ? 0.30 : 0.55)
    }
    // 混合色在创建时已解析为具体颜色，每次绘制按当前窗口的外观重新计算。
    static var bar: NSColor {
        NSColor.controlBackgroundColor.blended(withFraction: 0.08, of: .windowBackgroundColor) ?? .windowBackgroundColor
    }
    static let selected = NSColor.controlAccentColor.withAlphaComponent(0.15)
    static let inactive = NSColor.secondaryLabelColor.withAlphaComponent(0.10)
    static let fresh = NSColor(name: nil) { appearance in
        appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
            ? NSColor(srgbRed: 0.27, green: 0.85, blue: 0.62, alpha: 1)
            : NSColor(srgbRed: 0.04, green: 0.53, blue: 0.36, alpha: 1)
    }
    static let folderAge: [NSColor] = [fresh, .systemBlue, .systemPurple, .secondaryLabelColor]
    // Finder 的标签编号与 NSColor 预设顺序不同。
    static let tags: [NSColor] = [.clear, .systemGray, .systemGreen, .systemPurple, .systemBlue, .systemYellow, .systemRed, .systemOrange]
    static let header: CGFloat = 52
    static let tabs: CGFloat = 38
    static let address: CGFloat = 50
    static let bottom: CGFloat = 34
}

extension NSRect {
    func paint(_ color: NSColor, radius: CGFloat = 0) {
        guard width > 0, height > 0 else { return }
        color.setFill()
        NSBezierPath(roundedRect: self, xRadius: radius, yRadius: radius).fill()
    }
}

extension String {
    /// 非编辑文本使用单行截断。路径保留首尾，文件名保留扩展名。
    func paint(_ rect: NSRect, font: NSFont = .systemFont(ofSize: 13),
               color: NSColor = .labelColor, align: NSTextAlignment = .left,
               truncate: NSLineBreakMode = .byTruncatingMiddle, highlight: String = "") {
        guard rect.width > 0 else { return }
        let style = NSMutableParagraphStyle()
        // 让阿拉伯语段落从右侧起排。路径、快捷键和数值按原有顺序显示，
        // 同时保留左右窗格与拖放目标的物理位置。
        style.baseWritingDirection = .natural
        style.alignment = TwinlyLanguage.current == .arabic && align == .left ? .natural : align
        style.lineBreakMode = truncate
        let h = ceil(font.ascender - font.descender + font.leading) + 2
        let region = NSRect(x: rect.minX, y: floor(rect.midY - h / 2), width: rect.width, height: h)
        let attributes: [NSAttributedString.Key: Any] = [
            .font: font, .foregroundColor: color, .paragraphStyle: style
        ]
        // 普通滚动不创建富文本。只为当前画布可见的匹配文件名生成高亮，延用原来的截断和对齐。
        guard !highlight.isEmpty else {
            (self as NSString).draw(in: region, withAttributes: attributes)
            return
        }
        let marked = NSMutableAttributedString(string: self, attributes: attributes)
        for range in Directory.highlights(in: self, text: highlight) {
            marked.addAttribute(.backgroundColor, value: Palette.matchBackground, range: range)
        }
        marked.draw(in: region)
    }
}

func symbol(_ systemName: String, size: CGFloat = 16) -> NSImage? {
    let image = NSImage(systemSymbolName: systemName, accessibilityDescription: nil)
        ?? NSImage(systemSymbolName: "questionmark.circle", accessibilityDescription: nil)
    return image?.withSymbolConfiguration(.init(pointSize: size, weight: .regular))
}

func drawIcon(_ image: NSImage?, in rect: NSRect) {
    guard let image, image.size.width > 0, image.size.height > 0 else { return }
    let scale = min(rect.width / image.size.width, rect.height / image.size.height)
    let width = floor(image.size.width * scale)
    let height = floor(image.size.height * scale)
    let dest = NSRect(x: floor(rect.midX - width / 2), y: floor(rect.midY - height / 2), width: width, height: height)
    image.draw(in: dest, from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true, hints: nil)
}

class Surface: NSView {
    override var isFlipped: Bool { true }
    override var acceptsFirstResponder: Bool { true }
    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        needsDisplay = true
    }
    func install(_ children: NSView...) { children.forEach { addSubview($0) } }
}

extension NSView {
    /// 全部面板采用左上角原点。宽度经过截断，防止快速缩放时产生负的子视图尺寸。
    func place(_ x: CGFloat, _ y: CGFloat, _ w: CGFloat, _ h: CGFloat) {
        let next = NSRect(x: x.rounded(), y: y.rounded(), width: max(0, w.rounded()), height: max(0, h.rounded()))
        if frame != next { frame = next }
    }

    func present(_ menu: NSMenu, event: NSEvent? = nil) {
        if let event { NSMenu.popUpContextMenu(menu, with: event, for: self) }
        else { menu.popUp(positioning: nil, at: NSPoint(x: 0, y: isFlipped ? bounds.height + 3 : -3), in: self) }
    }
}

/// 菜单项自己保留操作闭包，菜单关闭后随菜单项一起释放。
final class CommandItem: NSMenuItem {
    private let command: () -> Void
    init(_ text: String, action: @escaping () -> Void) {
        self.command = action
        super.init(title: text, action: nil, keyEquivalent: "")
        target = self
        self.action = #selector(performCommand)
    }
    required init(coder: NSCoder) { fatalError("仅使用代码创建") }
    @objc private func performCommand() { command() }
}

/// 不同系统符号的固有宽高不同。按原比例居中放进同一个图标栏，保留模板着色和高分辨率绘制。
func menuIcon(_ name: String, color: NSColor? = nil) -> NSImage? {
    var style = NSImage.SymbolConfiguration(pointSize: color == nil ? 13 : 12, weight: .regular)
    if let color { style = style.applying(.init(paletteColors: [color])) }
    guard let source = NSImage(systemSymbolName: name, accessibilityDescription: nil)?
        .withSymbolConfiguration(style) else { return nil }
    let side: CGFloat = 16
    let size = source.size
    let scale = min(1, side / max(size.width, size.height))
    let width = size.width * scale, height = size.height * scale
    let image = NSImage(size: NSSize(width: side, height: side), flipped: false) { rect in
        let target = NSRect(x: rect.midX - width / 2, y: rect.midY - height / 2, width: width, height: height)
        source.draw(in: target, from: .zero, operation: .sourceOver, fraction: 1)
        return true
    }
    image.isTemplate = color == nil
    return image
}

extension NSMenu {
    private func append(_ item: NSMenuItem, icon: String?, enabled: Bool) {
        autoenablesItems = false
        if let icon { item.image = menuIcon(icon) }
        item.isEnabled = enabled
        addItem(item)
    }

    @discardableResult
    func add(_ title: String, icon: String? = nil, enabled: Bool = true, checked: Bool = false,
             toggle: Bool? = nil, action: @escaping () -> Void) -> NSMenuItem {
        let item = CommandItem(title, action: action)
        append(item, icon: icon, enabled: enabled)
        if let toggle { item.updateToggle(toggle) }
        else if checked { item.markSelected() }
        return item
    }

    /// 先给无动作的父项设置子菜单，AppKit 才能接管展开、重复点按和键盘导航。
    /// 若复用带空闭包的命令项，AppKit 会保留原来的动作并在点按父项时执行它。
    func addSubmenu(_ title: String, icon: String, enabled: Bool = true, submenu: NSMenu) {
        let item = NSMenuItem(title: title, action: nil, keyEquivalent: "")
        item.submenu = submenu
        append(item, icon: icon, enabled: enabled)
    }

    func divider() { addItem(.separator()) }

    func heading(_ text: String, icon: String = "info.circle") {
        append(NSMenuItem(title: text, action: nil, keyEquivalent: ""), icon: icon, enabled: false)
    }
}

extension NSMenuItem {
    /// 原生菜单默认把勾选和命令图标都放在标题左侧。保留状态语义，单独隐藏左侧状态图，
    /// 让右侧状态与快捷键各占一列，继续由系统处理整行点击、键盘导航和深浅色。
    private func showStatus(_ text: String, state value: NSControl.StateValue) {
        // 零宽占位图仍会让个别行向右缩进，须移除状态图本身。
        menu?.showsStateColumn = false
        onStateImage = nil
        mixedStateImage = nil
        state = value
        if #available(macOS 14.0, *) {
            badge = NSMenuItemBadge(string: text)
        } else {
            // macOS 13 没有菜单徽标。赋富文本时 AppKit 会改写 title，恢复原名供键盘选项和查找使用。
            let original = title
            let display = NSMutableAttributedString(string: original)
            display.append(NSAttributedString(string: "　" + text, attributes: [.font: NSFont.menuFont(ofSize: 11)]))
            attributedTitle = display
            title = original
            setAccessibilityValue(text)
        }
    }

    func markSelected(mixed: Bool = false) {
        showStatus(mixed ? "−" : "✓", state: mixed ? .mixed : .on)
    }

    fileprivate func updateToggle(_ on: Bool) {
        showStatus(on ? L("已开启") : L("已关闭"), state: on ? .on : .off)
    }

    func updateMeasurement(for tab: BrowserTab?) {
        isEnabled = tab?.currentFolder != nil
        updateToggle(isEnabled && tab?.measureSizes == true)
    }
}

/// 使用真实 NSButton，保留系统可访问性、工具提示和键盘行为；背景仅在悬停或选中时出现。
class ToolButton: NSButton {
    var invoke: (() -> Void)?
    var menuForClick: (() -> NSMenu)?
    var selected = false { didSet { needsDisplay = true; updateTint() } }
    var primaryColor: NSColor = .labelColor { didSet { updateTint() } }
    private var hover = false { didSet { needsDisplay = true } }
    private var tracking: NSTrackingArea?

    init(_ glyph: String?, _ hint: String, size: CGFloat = 16, run: (() -> Void)? = nil) {
        self.invoke = run
        super.init(frame: .zero)
        isBordered = false
        bezelStyle = .regularSquare
        setButtonType(.momentaryChange)
        title = ""
        imagePosition = .imageOnly
        imageScaling = .scaleProportionallyDown
        if let glyph { image = symbol(glyph, size: size) }
        toolTip = hint
        setAccessibilityLabel(hint)
        target = self
        action = #selector(hit)
        updateTint()
    }
    required init?(coder: NSCoder) { fatalError("仅使用代码创建") }
    override var isFlipped: Bool { true }

    private func updateTint() { contentTintColor = selected ? Palette.accent : primaryColor }
    @objc private func hit() {
        if let menu = menuForClick?() { present(menu) } else { invoke?() }
    }
    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let tracking { removeTrackingArea(tracking) }
        let area = NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .inVisibleRect, .activeInKeyWindow], owner: self)
        addTrackingArea(area)
        tracking = area
    }
    override func mouseEntered(with event: NSEvent) { hover = true }
    override func mouseExited(with event: NSEvent) { hover = false }

    override func draw(_ dirtyRect: NSRect) {
        if selected { bounds.paint(Palette.selected, radius: 6) }
        else if isEnabled && (hover || isHighlighted) { bounds.paint(Palette.inactive, radius: 6) }
        super.draw(dirtyRect)
    }
}

final class Divider: Surface {
    var onMove: ((CGFloat) -> Void)?
    var reset: (() -> Void)?
    override func resetCursorRects() { addCursorRect(bounds, cursor: .resizeLeftRight) }
    override func draw(_ dirtyRect: NSRect) {
        NSRect(x: floor(bounds.midX), y: 0, width: 1, height: bounds.height).paint(Palette.line)
    }
    override func mouseDown(with event: NSEvent) {
        if event.clickCount == 2 { reset?() }
    }
    override func mouseDragged(with event: NSEvent) {
        onMove?(superview?.convert(event.locationInWindow, from: nil).x ?? 0)
    }
}

enum Clipboard {
    /// 多个路径用换行分隔，便于粘贴到终端、编辑器或聊天窗口。
    static func text(_ paths: [String], into board: NSPasteboard) -> Bool {
        guard !paths.isEmpty else { return false }
        board.clearContents()
        return board.setString(paths.joined(separator: "\n"), forType: .string)
    }

    static func urls(_ board: NSPasteboard) -> [URL] {
        let values = board.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) ?? []
        return values.compactMap { ($0 as? NSURL).map { $0 as URL } }
    }
}
