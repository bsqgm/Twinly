import AppKit

/// 只裁切文件区。分栏的各级目录和分隔线共用一个移动图层，表头、滚动位置和另一栏保持原位。
final class FileArea: Surface {
    final class Rows: Surface {
        override func draw(_ dirtyRect: NSRect) {
            for case let column as FileBoard in subviews where column.ancestor && !column.isHidden {
                NSRect(x: column.frame.maxX, y: 0, width: 1, height: bounds.height).paint(Palette.line)
            }
        }
    }

    let rows = Rows()
    private let hint = SwipeHint()
    private var arrival: (version: Int, back: Bool)?
    private var reduceMotion = false

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        layer?.masksToBounds = true
        rows.wantsLayer = true
        hint.wantsLayer = true
        hint.alphaValue = 0
        hint.layer?.shadowColor = NSColor.black.cgColor
        hint.layer?.shadowOpacity = 0.15
        hint.layer?.shadowRadius = 6
        hint.layer?.shadowOffset = CGSize(width: 0, height: -2)
        install(rows, hint)
    }
    required init?(coder: NSCoder) { fatalError("仅使用代码创建") }

    override func layout() {
        super.layout()
        rows.place(rows.frame.minX, 0, bounds.width, bounds.height)
        rows.needsDisplay = true
        let width = min(240, bounds.width * 0.7, hint.intrinsicContentSize.width)
        hint.place(hint.back ? 12 : bounds.width - width - 12, bounds.midY - 21, width, 42)
    }

    func contains(_ windowPoint: NSPoint) -> Bool {
        !isHiddenOrHasHiddenAncestor && bounds.contains(convert(windowPoint, from: nil))
    }

    func begin(back: Bool, target: URL?, reduceMotion: Bool = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion) {
        self.reduceMotion = reduceMotion
        rows.layer?.removeAnimation(forKey: "history.move")
        rows.layer?.removeAnimation(forKey: "history.fade")
        hint.layer?.removeAnimation(forKey: "history.fade")
        hint.back = back
        hint.title = target.map(Directory.title)
        if target != nil && !reduceMotion { fade(hint, from: 0, to: 1, duration: 0.075) }
        hint.ready = false
        hint.needsDisplay = true
        needsLayout = true
    }

    func follow(distance: CGFloat, ready: Bool) {
        let available = hint.title != nil
        if !reduceMotion {
            // 位移先跟手，随后逐渐减速。无历史时只让文件区轻微让步。
            let limit = available ? min(112, bounds.width * 0.3) : 16
            let offset = limit * (1 - exp(-distance / (available ? 105 : 82)))
            rows.setFrameOrigin(NSPoint(x: hint.back ? offset : -offset, y: 0))
        }
        hint.ready = ready
        if available {
            let progress = reduceMotion ? 1 : min(1, distance / HistorySwipe.threshold)
            // 起步也要盖住下方的文件名，避免提示文字和列表叠在一起。
            hint.alphaValue = 0.94 + 0.06 * progress
            hint.scale = 0.88 + 0.12 * progress
        }
    }

    func retract(navigating: Bool = false) {
        let offset = rows.frame.minX
        let opacity = hint.layer?.presentation().map { CGFloat($0.opacity) } ?? hint.alphaValue
        hint.layer?.removeAnimation(forKey: "history.fade")
        rows.setFrameOrigin(.zero)
        hint.alphaValue = 0
        guard !reduceMotion else { return }
        // 确认后先让旧列表停在手指松开的位置，给目录读取留出时间。
        // 如果是慢盘或读取失败，旧页也能自行复位，避免文件长期偏出窗口。
        animate(from: offset, duration: 0.20, delay: navigating ? 0.08 : 0)
        if opacity > 0 { fade(hint, from: opacity, to: 0, duration: 0.115) }
    }

    func expectArrival(version: Int, back: Bool) {
        arrival = (version, back)
    }

    /// 只给本次滑动实际读出的目录做入场。读取失败、后续刷新或切换标签页不能带出旧动画。
    func arrive(version: Int) {
        guard let pending = arrival else { return }
        arrival = nil
        guard pending.version == version, !reduceMotion else { return }
        animate(from: pending.back ? -32 : 32, duration: 0.19)
        fade(rows, from: 0.6, to: 1, duration: 0.19)
    }

    // 动画只作用于显示图层。松手后模型立即归位，后续点击和连续手势使用实际坐标。
    private func animate(from offset: CGFloat, duration: TimeInterval, delay: TimeInterval = 0) {
        let animation = CABasicAnimation(keyPath: "transform.translation.x")
        animation.fromValue = offset
        animation.toValue = 0
        animation.duration = duration
        animation.timingFunction = CAMediaTimingFunction(controlPoints: 0.25, 0.75, 0.32, 1.04)
        if delay > 0 {
            animation.beginTime = CACurrentMediaTime() + delay
            animation.fillMode = .backwards
        }
        rows.layer?.add(animation, forKey: "history.move")
    }

    private func fade(_ view: NSView, from: CGFloat, to: CGFloat, duration: TimeInterval) {
        let animation = CABasicAnimation(keyPath: "opacity")
        animation.fromValue = from
        animation.toValue = to
        animation.duration = duration
        animation.timingFunction = CAMediaTimingFunction(name: .easeOut)
        view.layer?.add(animation, forKey: "history.fade")
    }
}

private final class SwipeHint: Surface {
    var back = true
    var scale: CGFloat = 1 { didSet { if scale != oldValue { needsDisplay = true } } }
    var title: String?
    var ready = false { didSet { if ready != oldValue { needsDisplay = true } } }
    private let font = NSFont.systemFont(ofSize: 13, weight: .medium)

    override var intrinsicContentSize: NSSize {
        let width = ((title ?? "") as NSString).size(withAttributes: [.font: font]).width
        return NSSize(width: ceil(width) + 59, height: 42)
    }

    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    override func draw(_ dirtyRect: NSRect) {
        guard let title else { return }
        // 缩放锚点落在靠近窗格边缘的一端，长目录名也不会令箭头来回漂移。
        NSGraphicsContext.saveGraphicsState()
        defer { NSGraphicsContext.restoreGraphicsState() }
        let transform = NSAffineTransform()
        transform.translateX(by: back ? 0 : bounds.width * (1 - scale), yBy: bounds.midY * (1 - scale))
        transform.scale(by: scale)
        transform.concat()
        bounds.paint(Palette.line, radius: 21)
        let box = bounds.insetBy(dx: 1, dy: 1)
        box.paint(.controlBackgroundColor, radius: 20)
        if ready { box.paint(Palette.selected, radius: 20) }
        let circle = NSRect(x: back ? 6 : bounds.width - 36, y: 6, width: 30, height: 30)
        circle.paint(ready ? Palette.accent : Palette.selected, radius: 15)
        let text = NSRect(x: back ? 44 : 14, y: 0, width: bounds.width - 58, height: bounds.height)
        title.paint(text, font: font, align: .center)
        let path = NSBezierPath()
        let sign: CGFloat = back ? -1 : 1
        let tip = NSPoint(x: circle.midX + sign * 7, y: circle.midY)
        path.move(to: NSPoint(x: circle.midX - sign * 7, y: circle.midY))
        path.line(to: tip)
        path.move(to: NSPoint(x: circle.midX + sign, y: circle.midY - 6))
        path.line(to: tip)
        path.line(to: NSPoint(x: circle.midX + sign, y: circle.midY + 6))
        path.lineWidth = 2
        path.lineCapStyle = .round
        path.lineJoinStyle = .round
        (ready ? NSColor.white : Palette.accent).setStroke()
        path.stroke()
    }
}
