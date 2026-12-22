import AppKit

/// 只裁切文件区。分栏的各级目录和分隔线共用一个移动图层，表头、滚动位置和另一栏保持原位。
final class FileArea: Surface {
    final class Rows: Surface {
        override func draw(_ dirtyRect: NSRect) {
            dirtyRect.paint(.controlBackgroundColor)
            for case let column as FileBoard in subviews where column.ancestor && !column.isHidden {
                NSRect(x: column.frame.maxX, y: 0, width: 1, height: bounds.height).paint(Palette.line)
            }
        }
    }

    let rows = Rows()
    private let hint = NavigationHint()
    private var arrival: (version: Int, motion: TrackpadGesture)?
    private var reduceMotion = false
    private var zoomOrigin: NSPoint?

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        layer?.masksToBounds = true
        rows.wantsLayer = true
        rows.layer?.masksToBounds = true
        rows.layer?.cornerCurve = .continuous
        hint.wantsLayer = true
        hint.alphaValue = 0
        hint.layer?.shadowColor = NSColor.black.cgColor
        hint.layer?.shadowOpacity = 0.15
        hint.layer?.shadowRadius = 6
        hint.layer?.shadowOffset = CGSize(width: 0, height: -2)
        install(rows, hint)
    }
    required init?(coder: NSCoder) { fatalError("仅使用代码创建") }

    override func draw(_ dirtyRect: NSRect) {
        // 收拢时露出淡色底板，空目录也能看清文件区的缩放范围。
        dirtyRect.paint(Palette.inactive)
    }

    override func layout() {
        super.layout()
        rows.place(rows.frame.minX, 0, bounds.width, bounds.height)
        rows.needsDisplay = true
        let width = min(240, bounds.width * 0.7, hint.intrinsicContentSize.width)
        if hint.motion.isZoom {
            let y: CGFloat = hint.motion == .pinchIn ? 12 : bounds.height - 54
            hint.place((bounds.width - width) / 2, y, width, 42)
        } else {
            hint.place(hint.motion == .swipeRight ? 12 : bounds.width - width - 12, bounds.midY - 21, width, 42)
        }
    }

    func contains(_ windowPoint: NSPoint) -> Bool {
        !isHiddenOrHasHiddenAncestor && bounds.contains(convert(windowPoint, from: nil))
    }

    func begin(_ motion: TrackpadGesture, direction: NavigationGestures.Direction, target: URL?, origin: NSPoint? = nil,
               reduceMotion: Bool = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion) {
        self.reduceMotion = reduceMotion
        zoomOrigin = origin
        rows.layer?.removeAnimation(forKey: "history.move")
        rows.layer?.removeAnimation(forKey: "history.fade")
        rows.layer?.removeAnimation(forKey: "navigation.radius")
        hint.layer?.removeAnimation(forKey: "history.fade")
        hint.motion = motion
        hint.direction = direction
        hint.title = target.map(Directory.title)
        if target != nil && !reduceMotion { fade(hint, from: 0, to: 1, duration: 0.075) }
        hint.ready = false
        hint.needsDisplay = true
        needsLayout = true
    }

    func follow(distance: CGFloat, ready: Bool) {
        let available = hint.title != nil
        let progress = reduceMotion ? 1 : min(1, distance / hint.motion.threshold)
        if !reduceMotion {
            if hint.motion.isZoom {
                let amount = (available ? 0.16 : 0.026) * (1 - exp(-distance / hint.motion.threshold))
                let scale = hint.motion == .pinchIn ? 1 - amount : 1 + amount
                setZoom(scale, radius: progress * (available ? 10 : 3))
            } else {
                // 位移先跟手，随后逐渐减速。无历史时只让文件区轻微让步。
                let limit = available ? min(112, bounds.width * 0.3) : 16
                let offset = limit * (1 - exp(-distance / (available ? 105 : 82)))
                rows.setFrameOrigin(NSPoint(x: hint.motion == .swipeRight ? offset : -offset, y: 0))
            }
        }
        hint.ready = ready
        if available {
            // 起步也要盖住下方的文件名，避免提示文字和列表叠在一起。
            hint.alphaValue = 0.94 + 0.06 * progress
            hint.scale = 0.88 + 0.12 * progress
        }
    }

    /// 只变换显示图层，补偿 AppKit 管理的锚点。进入文件夹时绕目标图标缩放，其他缩放和入场以文件区中心为准。
    private func zoomTransform(_ scale: CGFloat, around origin: NSPoint? = nil) -> CATransform3D {
        let anchor = rows.layer?.anchorPoint ?? .zero
        let focus = origin ?? NSPoint(x: rows.bounds.midX, y: rows.bounds.midY)
        var transform = CATransform3DMakeScale(scale, scale, 1)
        transform.m41 = (focus.x - rows.bounds.width * anchor.x) * (1 - scale)
        transform.m42 = (focus.y - rows.bounds.height * anchor.y) * (1 - scale)
        return transform
    }

    private func setZoom(_ scale: CGFloat, radius: CGFloat) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        rows.layer?.transform = zoomTransform(scale, around: zoomOrigin)
        rows.layer?.cornerRadius = radius
        CATransaction.commit()
    }

    func retract(navigating: Bool = false) {
        let offset = rows.frame.minX
        let opacity = hint.layer?.presentation().map { CGFloat($0.opacity) } ?? hint.alphaValue
        hint.layer?.removeAnimation(forKey: "history.fade")
        rows.setFrameOrigin(.zero)
        zoomOrigin = nil
        hint.alphaValue = 0
        guard !reduceMotion else { return }
        // 确认后先让旧列表停在手指松开的位置，给目录读取留出时间。
        // 如果是慢盘或读取失败，旧页也能自行复位，避免文件长期偏出窗口。
        let delay: TimeInterval = navigating ? 0.08 : 0
        if hint.motion.isZoom {
            let zoom = rows.layer?.transform ?? CATransform3DIdentity
            let radius = rows.layer?.cornerRadius ?? 0
            setZoom(1, radius: 0)
            animateZoom(from: zoom, radius: radius, delay: delay)
        } else {
            animate("transform.translation.x", from: offset, to: 0, delay: delay)
        }
        if opacity > 0 { fade(hint, from: opacity, to: 0, duration: 0.115) }
    }

    func expectArrival(version: Int, motion: TrackpadGesture) {
        arrival = (version, motion)
    }

    /// 只给本次滑动实际读出的目录做入场。读取失败、后续刷新或切换标签页不能带出旧动画。
    func arrive(version: Int) {
        guard let pending = arrival else { return }
        arrival = nil
        guard pending.version == version, !reduceMotion else { return }
        if pending.motion.isZoom {
            let scale: CGFloat = pending.motion == .pinchIn ? 1.045 : 0.955
            animateZoom(from: zoomTransform(scale), radius: pending.motion == .pinchIn ? 0 : 6, delay: 0)
        } else {
            animate("transform.translation.x", from: pending.motion == .swipeRight ? -32.0 : 32.0, to: 0, duration: 0.19)
        }
        fade(rows, from: 0.6, to: 1, duration: 0.19)
    }

    private func animateZoom(from transform: CATransform3D, radius: CGFloat, delay: TimeInterval) {
        animate("transform", from: NSValue(caTransform3D: transform), to: NSValue(caTransform3D: CATransform3DIdentity), delay: delay)
        animate("cornerRadius", from: radius, to: 0, delay: delay)
    }

    // 松手后模型立即归位，后续点击和连续手势使用实际坐标。
    private func animate(_ property: String, from start: Any, to end: Any, duration: TimeInterval = 0.20, delay: TimeInterval = 0) {
        let animation = CABasicAnimation(keyPath: property)
        animation.fromValue = start
        animation.toValue = end
        animation.duration = duration
        animation.timingFunction = CAMediaTimingFunction(controlPoints: 0.25, 0.75, 0.32, 1.04)
        if delay > 0 {
            animation.beginTime = CACurrentMediaTime() + delay
            animation.fillMode = .backwards
        }
        rows.layer?.add(animation, forKey: property == "cornerRadius" ? "navigation.radius" : "history.move")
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

private final class NavigationHint: Surface {
    // 提示所在的边缘跟随手势，箭头指向命令对应的方向。
    var motion: TrackpadGesture = .swipeRight
    var direction: NavigationGestures.Direction = .back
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
        let anchor = motion.isZoom ? bounds.midX : (motion == .swipeRight ? 0 : bounds.width)
        transform.translateX(by: anchor * (1 - scale), yBy: bounds.midY * (1 - scale))
        transform.scale(by: scale)
        transform.concat()
        bounds.paint(Palette.line, radius: 21)
        let box = bounds.insetBy(dx: 1, dy: 1)
        box.paint(.controlBackgroundColor, radius: 20)
        if ready { box.paint(Palette.selected, radius: 20) }
        let circle = NSRect(x: motion == .swipeLeft ? bounds.width - 36 : 6, y: 6, width: 30, height: 30)
        circle.paint(ready ? Palette.accent : Palette.selected, radius: 15)
        let text = NSRect(x: motion == .swipeLeft ? 14 : 44, y: 0, width: bounds.width - 58, height: bounds.height)
        title.paint(text, font: font, align: .center)
        let path = NSBezierPath()
        func point(_ along: CGFloat, _ across: CGFloat = 0) -> NSPoint {
            switch direction {
            case .back: return NSPoint(x: circle.midX - along, y: circle.midY + across)
            case .forward: return NSPoint(x: circle.midX + along, y: circle.midY + across)
            case .up: return NSPoint(x: circle.midX + across, y: circle.midY - along)
            case .enter: return NSPoint(x: circle.midX + across, y: circle.midY + along)
            }
        }
        path.move(to: point(-7))
        path.line(to: point(7))
        path.move(to: point(1, -6))
        path.line(to: point(7))
        path.line(to: point(1, 6))
        path.lineWidth = 2
        path.lineCapStyle = .round
        path.lineJoinStyle = .round
        (ready ? NSColor.white : Palette.accent).setStroke()
        path.stroke()
    }
}
