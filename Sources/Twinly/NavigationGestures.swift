import AppKit

/// 每个窗口同时只跟踪一个手势。越过阈值只是提示，松手后才调用原有目录命令。
@MainActor
final class NavigationGestures {
    enum Direction {
        case back, forward, up, enter

        var isZoom: Bool { self == .up || self == .enter }
        var threshold: CGFloat { isZoom ? 0.18 : 72 }
    }

    /// 起手时还不知道是捏合还是张开。记录两个候选目录，避免缩放后重新命中别的行。
    @MainActor
    private struct PinchStart {
        let parent: URL?
        let index: Int?
        let fromSelection: Bool
        private(set) var child: URL?

        init(_ pane: BrowserPane, at point: NSPoint) {
            parent = pane.tab.parentTarget
            let board = pane.board
            fromSelection = !board.selected.isEmpty
            if fromSelection {
                index = board.selected.count == 1 ? board.selected.first : nil
            } else {
                // 分栏的上级列会自动选中沿途目录，只有末列可作为进入目标。
                let local = board.canvas.convert(point, from: nil)
                index = board.canvas.visibleRect.contains(local) ? board.index(local) : nil
            }
            child = folder(in: pane)
        }

        /// 只在锁定目标时计算一次。目标在可视区以外时仍以文件区中心放大。
        func zoomOrigin(in pane: BrowserPane) -> NSPoint? {
            guard child != nil, let index else { return nil }
            let board = pane.board
            let icon = board.iconRect(board.cell(index)).intersection(board.canvas.visibleRect)
            guard !icon.isEmpty else { return nil }
            return board.canvas.convert(NSPoint(x: icon.midX, y: icon.midY), to: pane.fileArea.rows)
        }

        func folder(in pane: BrowserPane) -> URL? {
            let board = pane.board
            guard !pane.inTrash, let index, board.items.indices.contains(index) else { return nil }
            let item = board.items[index]
            guard item.folder, !item.isPackage else { return nil }
            if fromSelection {
                guard board.selected.count == 1, board.selected.contains(index) else { return nil }
            } else {
                // 聚合结果可能来自不同目录，进入其中的文件夹需要明确选择。
                guard board.selected.isEmpty, !pane.combinedResults else { return nil }
            }
            return item.url
        }
    }

    private struct Gesture {
        let pane: BrowserPane
        let version: Int
        var pinch: PinchStart?
        var direction: Direction?
        var target: URL?
        var peak: CGFloat = 0
        var x: CGFloat = 0
        var vertical: CGFloat = 0

        @MainActor func destination(_ direction: Direction) -> URL? {
            switch direction {
            case .back: return pane.tab.backTarget
            case .forward: return pane.tab.forward.last
            case .up: return pane.tab.parentTarget
            case .enter: return pinch?.folder(in: pane)
            }
        }
    }

    private var gesture: Gesture?
    private var suppressMomentum = false

    func cancel(in pane: BrowserPane? = nil) {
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
            gesture = Gesture(pane: pane, version: pane.listingVersion, pinch: PinchStart(pane, at: point))
        }
        guard var current = gesture, let start = current.pinch, current.pane === pane else { return }
        guard state == .began || state == .changed || state == .ended, magnification.isFinite,
              pane.listingVersion == current.version, available(pane, at: point) else {
            cancel()
            return
        }
        let amount = abs(magnification)
        let direction: Direction = magnification < 0 ? .up : .enter
        // 略过起步抖动，随后锁定方向。回拉只能取消，不能在同一手势内转而进入或退出。
        if current.direction == nil {
            guard amount >= 0.015 else {
                if state == .ended { cancel() }
                return
            }
            current.direction = direction
            current.target = direction == .up ? start.parent : start.child
        }
        guard direction == current.direction, amount > 0, amount >= current.peak - 0.04 else { cancel(); return }
        update(current, direction: direction, distance: amount, ended: state == .ended)
    }

    func handle(_ event: NSEvent, in host: TwinlyWindow) -> Bool {
        guard event.hasPreciseScrollingDeltas, host.window?.isKeyWindow == true,
              NSEvent.isSwipeTrackingFromScrollEventsEnabled,
              event.modifierFlags.intersection([.control, .option, .shift, .command]).isEmpty,
              NSEvent.pressedMouseButtons == 0 else {
            if gesture?.pinch == nil { cancel() }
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
        if gesture?.pinch != nil { return !phase.isEmpty }
        if phase.contains(.mayBegin) || phase.contains(.began) {
            cancel()
            suppressMomentum = false
        }
        guard !phase.isEmpty else { cancel(); return false }
        if phase.contains(.began) {
            guard let pane = [host.left, host.right].first(where: { available($0, at: point) }) else { return false }
            gesture = Gesture(pane: pane, version: pane.listingVersion)
        }
        guard var current = gesture else { return false }
        let pane = current.pane
        guard !phase.contains(.cancelled), pane.listingVersion == current.version, available(pane, at: point) else {
            cancel()
            return current.direction != nil
        }
        current.x += dx
        current.vertical += abs(dy)
        let distance = abs(current.x)
        let ended = phase.contains(.ended)
        if current.direction == nil && max(distance, current.vertical) < 7 {
            gesture = ended ? nil : current
            // 很小的横向起步先留在这里，避免滚动视图抢先接管后续事件。
            return !ended && distance > 0 && distance >= current.vertical * 2
        }
        // 先横后竖时，把转向这一帧及其惯性一并交还给滚动视图。
        guard distance >= current.vertical * 2 else {
            suppressMomentum = false
            cancel()
            return false
        }
        // 回拉只会取消，不能在同一次手势中反向触发另一次导航。
        let direction: Direction = current.x > 0 ? .back : .forward
        guard distance >= current.peak - 10, current.direction == nil || current.direction == direction else {
            cancel()
            return current.direction != nil
        }
        if current.direction == nil {
            current.direction = direction
            current.target = current.destination(direction)
            suppressMomentum = true
        }
        update(current, direction: direction, distance: distance, ended: ended)
        return true
    }

    private func update(_ input: Gesture, direction: Direction, distance: CGFloat, ended: Bool) {
        var current = input
        let pane = current.pane
        guard current.destination(direction) == current.target else { cancel(); return }
        if current.peak == 0 {
            let origin = direction == .enter ? current.pinch?.zoomOrigin(in: pane) : nil
            pane.fileArea.begin(direction, target: current.target, origin: origin)
        }
        current.peak = max(current.peak, distance)
        // 到达阈值后留少量松手余量，避免提示在临界值附近闪烁。
        let tolerance: CGFloat = direction.isZoom ? 0.01 : 4
        let ready = current.peak >= direction.threshold && distance >= direction.threshold - tolerance && current.target != nil
        if !ended {
            gesture = current
            pane.fileArea.follow(distance: distance, ready: ready)
            return
        }
        gesture = nil
        pane.fileArea.retract(navigating: ready)
        guard ready, let target = current.target else { return }
        switch direction {
        case .back: pane.back()
        case .forward: pane.forward()
        case .up: pane.up()
        case .enter: pane.go(target)
        }
        pane.fileArea.expectArrival(version: pane.listingVersion, direction: direction)
    }
}
