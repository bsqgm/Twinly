import AppKit

/// 每个窗口同时只跟踪一个手势。越过阈值只是提示，松手后才调用原有目录命令。
@MainActor
final class NavigationGestures {
    enum Direction {
        case back, forward, up

        var threshold: CGFloat { self == .up ? 0.18 : 72 }

        func destination(in tab: BrowserTab) -> URL? {
            switch self {
            case .back: return tab.backTarget
            case .forward: return tab.forward.last
            case .up: return tab.parentTarget
            }
        }
    }

    private struct Gesture {
        let pane: BrowserPane
        let version: Int
        var direction: Direction?
        var target: URL?
        var peak: CGFloat = 0
        var x: CGFloat = 0
        var vertical: CGFloat = 0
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
            gesture = Gesture(pane: pane, version: pane.listingVersion, direction: .up, target: pane.tab.parentTarget)
        }
        guard let current = gesture, current.direction == .up, current.pane === pane else { return }
        guard state == .began || state == .changed || state == .ended, magnification.isFinite,
              pane.listingVersion == current.version, available(pane, at: point) else {
            cancel()
            return
        }
        let amount = -magnification
        // 允许起步时的微小抖动。明确张开或中途反向就取消，余下的事件不能重新触发。
        if current.peak == 0, amount < 0.015 {
            if amount <= -0.015 || state == .ended { cancel() }
            return
        }
        guard amount > 0, amount >= current.peak - 0.04 else { cancel(); return }
        update(current, direction: .up, distance: amount, ended: state == .ended)
    }

    func handle(_ event: NSEvent, in host: TwinlyWindow) -> Bool {
        guard event.hasPreciseScrollingDeltas, host.window?.isKeyWindow == true,
              NSEvent.isSwipeTrackingFromScrollEventsEnabled,
              event.modifierFlags.intersection([.control, .option, .shift, .command]).isEmpty,
              NSEvent.pressedMouseButtons == 0 else {
            if gesture?.direction != .up { cancel() }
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
        if gesture?.direction == .up { return !phase.isEmpty }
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
            current.target = direction.destination(in: pane.tab)
            suppressMomentum = true
        }
        update(current, direction: direction, distance: distance, ended: ended)
        return true
    }

    private func update(_ input: Gesture, direction: Direction, distance: CGFloat, ended: Bool) {
        var current = input
        let pane = current.pane
        guard direction.destination(in: pane.tab) == current.target else { cancel(); return }
        if current.peak == 0 { pane.fileArea.begin(direction, target: current.target) }
        current.peak = max(current.peak, distance)
        // 到达阈值后留少量松手余量，避免提示在临界值附近闪烁。
        let tolerance: CGFloat = direction == .up ? 0.01 : 4
        let ready = current.peak >= direction.threshold && distance >= direction.threshold - tolerance && current.target != nil
        if !ended {
            gesture = current
            pane.fileArea.follow(distance: distance, ready: ready)
            return
        }
        gesture = nil
        pane.fileArea.retract(navigating: ready)
        guard ready else { return }
        switch direction {
        case .back: pane.back()
        case .forward: pane.forward()
        case .up: pane.up()
        }
        pane.fileArea.expectArrival(version: pane.listingVersion, direction: direction)
    }
}
