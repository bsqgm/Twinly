import AppKit

extension TrackpadGesture {
    var isZoom: Bool { self == .pinchIn || self == .pinchOut }
    var threshold: CGFloat { isZoom ? 0.18 : 72 }
}

/// 每个窗口同时只跟踪一个手势。手指动作决定阈值和动效，绑定的目录命令决定提示和松手操作。
@MainActor
final class NavigationGestures {
    enum Direction {
        case back, forward, up, enter

        init?(_ action: ShortcutAction?) {
            switch action {
            case .back: self = .back
            case .forward: self = .forward
            case .up: self = .up
            case .enter: self = .enter
            default: return nil
            }
        }
    }

    /// 进入文件夹时锁定起手的选择或命中行。横滑与缩放共用同一套目标校验。
    @MainActor
    private struct EntryStart {
        let index: Int?
        let fromSelection: Bool

        init(_ pane: BrowserPane, at point: NSPoint) {
            let board = pane.board
            fromSelection = !board.selected.isEmpty
            if fromSelection {
                index = board.selected.count == 1 ? board.selected.first : nil
            } else {
                // 分栏的上级列会自动选中沿途目录，只有末列可作为进入目标。
                let local = board.canvas.convert(point, from: nil)
                index = board.canvas.visibleRect.contains(local) ? board.index(local) : nil
            }
        }

        /// 只在锁定目标时计算一次。目标在可视区以外时仍以文件区中心缩放。
        func zoomOrigin(in pane: BrowserPane) -> NSPoint? {
            guard let index else { return nil }
            let board = pane.board
            let icon = board.iconRect(board.cell(index)).intersection(board.canvas.visibleRect)
            guard !icon.isEmpty else { return nil }
            return board.canvas.convert(NSPoint(x: icon.midX, y: icon.midY), to: pane.fileArea.rows)
        }

        func folder(in pane: BrowserPane) -> URL? {
            guard let index else { return nil }
            let selected = pane.board.selected
            if fromSelection {
                guard selected.count == 1, selected.contains(index) else { return nil }
            } else {
                // 聚合结果可能来自不同目录，进入其中的文件夹需要明确选择。
                guard selected.isEmpty, !pane.combinedResults else { return nil }
            }
            return pane.enterableFolder(at: index)
        }
    }

    /// 方向尚未确定时就记录两边的命令和目标，避免用户抬手时打开刚刚变更的选择。
    @MainActor
    private struct Binding {
        let motion: TrackpadGesture
        let direction: Direction
        let entry: EntryStart?
        private(set) var target: URL?

        init?(_ motion: TrackpadGesture, in pane: BrowserPane, at point: NSPoint) {
            guard let direction = Direction(pane.windowHost?.shortcuts.action(for: motion)) else { return nil }
            self.motion = motion
            self.direction = direction
            entry = direction == .enter ? EntryStart(pane, at: point) : nil
            target = destination(in: pane)
        }

        func destination(in pane: BrowserPane) -> URL? {
            switch direction {
            case .back: return pane.tab.backTarget
            case .forward: return pane.tab.forward.last
            case .up: return pane.tab.parentTarget
            case .enter: return entry?.folder(in: pane)
            }
        }
    }

    @MainActor
    private struct Gesture {
        let pane: BrowserPane
        let version: Int
        let isZoom: Bool
        let positive: Binding?
        let negative: Binding?
        var motion: TrackpadGesture?
        var peak: CGFloat = 0
        var x: CGFloat = 0
        var vertical: CGFloat = 0

        init?(_ pane: BrowserPane, at point: NSPoint, isZoom: Bool) {
            self.pane = pane
            version = pane.listingVersion
            self.isZoom = isZoom
            positive = Binding(isZoom ? .pinchOut : .swipeRight, in: pane, at: point)
            negative = Binding(isZoom ? .pinchIn : .swipeLeft, in: pane, at: point)
            if positive == nil && negative == nil { return nil }
        }
    }

    private var gesture: Gesture?
    private var suppressMomentum = false

    func cancel(in pane: BrowserPane? = nil) {
        // 改绑、失焦等窗口级中断同时释放惯性。正常读目录只取消本栏跟踪，仍需拦住上次横滑的尾帧。
        if pane == nil { suppressMomentum = false }
        guard let current = gesture, pane == nil || pane === current.pane else { return }
        gesture = nil
        if current.peak > 0 { current.pane.fileArea.retract() }
    }

    private func available(_ pane: BrowserPane, at point: NSPoint) -> Bool {
        guard let host = pane.windowHost, host.canReceiveLocations, !(host.window?.firstResponder is NSTextView),
              host.look?.isVisible != true, !pane.reading, pane.spring == nil else { return false }
        return pane.fileArea.contains(point)
    }

    func pinch(in pane: BrowserPane, at point: NSPoint, state: NSGestureRecognizer.State, magnification: CGFloat) {
        if state == .began {
            cancel()
            guard available(pane, at: point) else { return }
            gesture = Gesture(pane, at: point, isZoom: true)
        }
        guard let current = gesture, current.isZoom, current.pane === pane else { return }
        guard state == .began || state == .changed || state == .ended, magnification.isFinite,
              pane.listingVersion == current.version, available(pane, at: point) else {
            cancel()
            return
        }
        let amount = abs(magnification)
        // 略过起步抖动，随后锁定方向。回拉只能取消，不能在同一手势内转而触发另一个命令。
        if current.motion == nil && amount < 0.015 {
            if state == .ended { cancel() }
            return
        }
        guard let binding = magnification < 0 ? current.negative : current.positive,
              current.motion == nil || current.motion == binding.motion,
              amount > 0, amount >= current.peak - 0.04 else { cancel(); return }
        update(current, binding: binding, distance: amount, ended: state == .ended)
    }

    func handle(_ event: NSEvent, in host: TwinlyWindow) -> Bool {
        guard event.hasPreciseScrollingDeltas, host.window?.isKeyWindow == true,
              NSEvent.isSwipeTrackingFromScrollEventsEnabled,
              event.modifierFlags.intersection([.control, .option, .shift, .command]).isEmpty,
              NSEvent.pressedMouseButtons == 0 else {
            if gesture?.isZoom != true { cancel() }
            return false
        }
        // AppKit 已按系统“自然滚动”偏好调整方向，不能再按设备方向反转一次。
        return track(in: host, at: event.locationInWindow, phase: event.phase, momentum: event.momentumPhase,
                     dx: event.scrollingDeltaX, dy: event.scrollingDeltaY)
    }

    func track(in host: TwinlyWindow, at point: NSPoint, phase: NSEvent.Phase, momentum: NSEvent.Phase = [],
               dx: CGFloat, dy: CGFloat) -> Bool {
        if !momentum.isEmpty {
            let handled = suppressMomentum
            if momentum.contains(.ended) || momentum.contains(.cancelled) { suppressMomentum = false }
            return handled
        }
        if let current = gesture, current.isZoom { return current.motion != nil && !phase.isEmpty }
        if phase.contains(.mayBegin) || phase.contains(.began) { cancel() }
        guard !phase.isEmpty else { cancel(); return false }
        if phase.contains(.began) {
            guard let pane = [host.left, host.right].first(where: { available($0, at: point) }) else { return false }
            gesture = Gesture(pane, at: point, isZoom: false)
        }
        guard var current = gesture else { return false }
        let pane = current.pane
        guard !phase.contains(.cancelled), pane.listingVersion == current.version, available(pane, at: point) else {
            cancel()
            return current.motion != nil
        }
        current.x += dx
        current.vertical += abs(dy)
        let distance = abs(current.x)
        let ended = phase.contains(.ended)
        let candidate = current.x > 0 ? current.positive : current.negative
        if current.motion == nil && max(distance, current.vertical) < 7 {
            gesture = ended ? nil : current
            // 只暂留已绑定的横向起步，未绑定的方向从第一帧开始交给滚动视图。
            return candidate != nil && !ended && distance > 0 && distance >= current.vertical * 2
        }
        // 先横后竖时，把转向这一帧及其惯性一并交还给滚动视图。
        guard distance >= current.vertical * 2 else { cancel(); return false }
        // 回拉只会取消，不能在同一次手势中反向触发另一次导航。
        guard let binding = candidate, distance >= current.peak - 10,
              current.motion == nil || current.motion == binding.motion else {
            cancel()
            return current.motion != nil
        }
        suppressMomentum = true
        update(current, binding: binding, distance: distance, ended: ended)
        return true
    }

    private func update(_ input: Gesture, binding: Binding, distance: CGFloat, ended: Bool) {
        var current = input
        let pane = current.pane
        let motion = binding.motion
        guard Direction(pane.windowHost?.shortcuts.action(for: motion)) == binding.direction,
              binding.destination(in: pane) == binding.target else { cancel(); return }
        if current.motion == nil {
            current.motion = motion
            let origin = motion.isZoom && binding.target != nil ? binding.entry?.zoomOrigin(in: pane) : nil
            pane.fileArea.begin(motion, direction: binding.direction, target: binding.target, origin: origin)
        }
        current.peak = max(current.peak, distance)
        // 到达阈值后留少量松手余量，避免提示在临界值附近闪烁。
        let tolerance: CGFloat = motion.isZoom ? 0.01 : 4
        let ready = current.peak >= motion.threshold && distance >= motion.threshold - tolerance && binding.target != nil
        if !ended {
            gesture = current
            pane.fileArea.follow(distance: distance, ready: ready)
            return
        }
        gesture = nil
        pane.fileArea.retract(navigating: ready)
        guard ready, let target = binding.target else { return }
        switch binding.direction {
        case .back: pane.back()
        case .forward: pane.forward()
        case .up: pane.up()
        case .enter: pane.go(target)
        }
        pane.fileArea.expectArrival(version: pane.listingVersion, motion: motion)
    }
}
