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
    init(_ text: String, image: String? = nil, enabled: Bool = true, action: @escaping () -> Void) {
        self.command = action
        super.init(title: text, action: nil, keyEquivalent: "")
        target = self
        self.action = #selector(performCommand)
        if let image { self.image = symbol(image, size: 13) }
        isEnabled = enabled
    }
    required init(coder: NSCoder) { fatalError("仅使用代码创建") }
    @objc private func performCommand() { command() }
}

extension NSMenu {
    @discardableResult
    func add(_ title: String, icon: String? = nil, enabled: Bool = true, checked: Bool = false,
             action: @escaping () -> Void) -> NSMenuItem {
        autoenablesItems = false
        let item = CommandItem(title, image: icon, enabled: enabled, action: action)
        if checked { item.state = .on }
        addItem(item)
        return item
    }

    func divider() { addItem(.separator()) }
    func heading(_ text: String) { add(text, enabled: false) {} }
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
