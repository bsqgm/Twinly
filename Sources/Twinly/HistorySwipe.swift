import AppKit

/// 一个窗口只跟踪一次实体手势。越过阈值只是提示，收到抬手事件才允许导航。
@MainActor
final class HistorySwipe {
    private struct Gesture {
        let pane: BrowserPane
        let version: Int
        var x: CGFloat = 0
        var vertical: CGFloat = 0
        var peak: CGFloat = 0
        var back: Bool?
        var target: URL?
    }

    private var gesture: Gesture?
    private var suppressMomentum = false
    static let threshold: CGFloat = 72

    func cancel(in pane: BrowserPane? = nil) {
        guard let current = gesture, pane == nil || pane === current.pane else { return }
        gesture = nil
        if current.back != nil { current.pane.fileArea.retract() }
    }

    func handle(_ event: NSEvent, in host: TwinlyWindow) -> Bool {
        guard event.hasPreciseScrollingDeltas, host.window?.isKeyWindow == true,
              NSEvent.isSwipeTrackingFromScrollEventsEnabled,
              event.modifierFlags.intersection([.control, .option, .shift, .command]).isEmpty,
              NSEvent.pressedMouseButtons == 0 else {
            cancel()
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
        if phase.contains(.mayBegin) || phase.contains(.began) {
            cancel()
            suppressMomentum = false
        }
        guard !phase.isEmpty, host.canReceiveLocations, !(host.window?.firstResponder is NSTextView),
              host.look?.isVisible != true else {
            cancel()
            return false
        }
        if phase.contains(.began) {
            guard let pane = [host.left, host.right].first(where: { $0.fileArea.contains(point) }),
                  !pane.reading, pane.spring == nil else { return false }
            gesture = Gesture(pane: pane, version: pane.listingVersion)
        }
        guard var current = gesture else { return false }
        let pane = current.pane
        guard !phase.contains(.cancelled), pane.listingVersion == current.version,
              pane.spring == nil, pane.fileArea.contains(point) else {
            cancel()
            return current.back != nil
        }
        current.x += dx
        current.vertical += abs(dy)
        let distance = abs(current.x)
        let ended = phase.contains(.ended)
        if current.back == nil && max(distance, current.vertical) < 7 {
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
        guard distance >= current.peak - 10, current.back == nil || current.back == (current.x > 0) else {
            cancel()
            return current.back != nil
        }
        let back = current.x > 0
        let target = back ? pane.tab.backTarget : pane.tab.forward.last
        if current.back == nil {
            current.back = back
            current.target = target
            suppressMomentum = true
            pane.fileArea.begin(back: back, target: target)
        }
        current.peak = max(current.peak, distance)
        // 允许松手时几像素的抖动，避免提示在阈值附近闪烁。
        let ready = current.peak >= Self.threshold && distance >= Self.threshold - 4 && target != nil
        gesture = current
        guard target == current.target else { cancel(); return true }
        if !ended {
            pane.fileArea.follow(distance: distance, ready: ready)
            return true
        }
        gesture = nil
        pane.fileArea.retract(navigating: ready)
        if ready {
            if back { pane.back() } else { pane.forward() }
            pane.fileArea.expectArrival(version: pane.listingVersion, back: back)
        }
        return true
    }
}
