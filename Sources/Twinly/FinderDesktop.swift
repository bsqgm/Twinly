import AppKit
import ApplicationServices

/// 在后台对第一次按下的位置做命中测试。只向指定的 Finder 进程请求该图标及其有限层父级。
/// 普通访达窗口也能浏览“桌面”这个路径，因此还要核对 UI 层级，不能只凭 URL 判断。
enum FinderDesktop {
    private static func attribute(_ name: String, of element: AXUIElement) -> CFTypeRef? {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, name as CFString, &value) == .success else { return nil }
        return value
    }

    private static func parent(_ element: AXUIElement, name: String = "AXParent") -> AXUIElement? {
        guard let value = attribute(name, of: element), CFGetTypeID(value) == AXUIElementGetTypeID() else { return nil }
        return (value as! AXUIElement)
    }

    private static func fileURL(_ element: AXUIElement) -> URL? {
        let value = attribute("AXURL", of: element)
        if let url = value as? URL { return url }
        if let text = value as? String, text.hasPrefix("file:") { return URL(string: text) }
        return nil
    }

    static func folder(at point: CGPoint, pid: pid_t, desktop: URL) -> URL? {
        let finder = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(finder, 0.08)
        var hit: AXUIElement?
        guard AXUIElementCopyElementAtPosition(finder, Float(point.x), Float(point.y), &hit) == .success,
              let target = hit else { return nil }
        var actual: pid_t = 0
        guard AXUIElementGetPid(target, &actual) == .success, actual == pid else { return nil }

        // 桌面图标通常是滚动区域中的 AXGroup / AXImage，点到标签也可能返回 AXStaticText。
        // 先排除普通窗口，避免向访达列表或侧栏询问文件属性。
        if let window = parent(target, name: "AXWindow"),
           attribute("AXRole", of: window) as? String == "AXWindow" { return nil }
        var current = target
        var item: URL?
        let top = parent(target, name: "AXTopLevelUIElement")
        if let top, attribute("AXRole", of: top) as? String == "AXWindow" { return nil }
        var sawDesktop = false
        for _ in 0..<8 {
            AXUIElementSetMessagingTimeout(current, 0.08)
            guard let role = attribute("AXRole", of: current) as? String else { return nil }
            switch role {
            case "AXWindow", "AXSheet", "AXMenu", "AXPopover", "AXOutline", "AXTable":
                return nil
            case "AXApplication":
                guard sawDesktop, let item else { return nil }
                return DesktopFolder.validate(item, desktop: desktop)
            case "AXScrollArea", "AXList":
                // 某些版本把桌面本身标成顶层滚动区，不再返回它的父元素。
                if let top, CFEqual(top, current), let item {
                    return DesktopFolder.validate(item, desktop: desktop)
                }
                sawDesktop = true
            case "AXImage", "AXStaticText", "AXGroup", "AXButton":
                if !sawDesktop {
                    if item == nil { item = fileURL(current) }
                    // Finder 可能仅在图标子元素上暴露 URL。只查单个图标组，禁止按显示名称猜测文件。
                    if role == "AXGroup", item == nil,
                       let children = attribute("AXChildren", of: current) as? [AXUIElement], children.count <= 4 {
                        let icons = children.filter { attribute("AXRole", of: $0) as? String == "AXImage" }
                        if icons.count == 1 { item = fileURL(icons[0]) }
                    }
                }
            default: break
            }
            guard let ancestor = parent(current) else { return nil }
            current = ancestor
        }
        return nil
    }
}

/// 使用 Finder 进程自己的鼠标事件流。无法安装进程级过滤器时明确提示，不自动扩大到整台机器。
/// 回调和生命周期都在主运行循环。不得在事件回调中等待辅助功能、磁盘、网络或窗口启动。
@MainActor
final class DesktopMonitor {
    private let inspection = DispatchQueue(label: "io.github.bsqgm.Twinly.desktop", qos: .userInitiated)
    private var click = DesktopClick()
    private var port: CFMachPort?
    private var source: CFRunLoopSource?
    private var process: pid_t?
    private var desktop: URL?
    private var interval: TimeInterval = 0.5
    private let open: (URL) -> Void
    var disabled: (() -> Void)?

    init(open: @escaping (URL) -> Void) { self.open = open }

    deinit {
        // 正常退出由 stop 拆除事件源。若持有方提前释放，也不能遗留指向已释放实例的回调。
        if let source { CFRunLoopSourceInvalidate(source) }
        if let port { CFMachPortInvalidate(port) }
    }

    func start(pid: pid_t) -> Bool {
        if process == pid, let port, CFMachPortIsValid(port), CGEvent.tapIsEnabled(tap: port) { return true }
        stop()
        guard pid > 0, let root = FileManager.default.urls(for: .desktopDirectory, in: .userDomainMask).first else { return false }
        let mask = [CGEventType.leftMouseDown, .leftMouseUp, .leftMouseDragged].reduce(CGEventMask(0)) {
            $0 | (CGEventMask(1) << $1.rawValue)
        }
        let callback: CGEventTapCallBack = { _, type, event, info in
            // 事件源仅安装在主运行循环，stop 先移除事件源再使端口失效，非持有引用不会延长对象生命周期。
            guard let info, Thread.isMainThread else { return Unmanaged.passUnretained(event) }
            let monitor = Unmanaged<DesktopMonitor>.fromOpaque(info).takeUnretainedValue()
            MainActor.assumeIsolated { monitor.filter(type, event: event) }
            return Unmanaged.passUnretained(event)
        }
        let context = Unmanaged.passUnretained(self).toOpaque()
        guard let tap = CGEvent.tapCreateForPid(pid: pid, place: .headInsertEventTap, options: .defaultTap,
                                               eventsOfInterest: mask, callback: callback, userInfo: context) else { return false }
        guard let loopSource = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, tap, 0) else {
            CFMachPortInvalidate(tap)
            return false
        }
        port = tap
        source = loopSource
        process = pid
        desktop = root
        interval = NSEvent.doubleClickInterval
        CFRunLoopAddSource(CFRunLoopGetMain(), loopSource, .commonModes)
        CGEvent.tapEnable(tap: tap, enable: true)
        guard CGEvent.tapIsEnabled(tap: tap) else { stop(); return false }
        return true
    }

    func stop() {
        click.reset()
        if let source { CFRunLoopRemoveSource(CFRunLoopGetMain(), source, .commonModes) }
        if let port { CFMachPortInvalidate(port) }
        source = nil
        port = nil
        process = nil
        desktop = nil
    }

    private func filter(_ type: CGEventType, event: CGEvent) {
        let phase: DesktopClick.Phase
        switch type {
        case .leftMouseDown: phase = .down
        case .leftMouseUp: phase = .up
        case .leftMouseDragged: phase = .drag
        case .tapDisabledByTimeout, .tapDisabledByUserInput:
            click.reset()
            DispatchQueue.main.async { [weak self] in self?.disabled?() }
            return
        default: return
        }
        guard let pid = process, let desktop else { return }
        let modified = !event.flags.intersection([.maskCommand, .maskAlternate, .maskControl, .maskShift, .maskSecondaryFn]).isEmpty
        let point = event.location
        let response = click.handle(phase, count: event.getIntegerValueField(.mouseEventClickState), point: point,
                                    window: event.getIntegerValueField(.mouseEventWindowUnderMousePointer),
                                    time: Double(event.timestamp) / 1_000_000_000, interval: interval, modified: modified)
        switch response {
        case .pass: break
        case .inspect(let token):
            let interval = self.interval
            inspection.async { [weak self] in
                let folder = FinderDesktop.folder(at: point, pid: pid, desktop: desktop)
                DispatchQueue.main.async { [weak self] in self?.click.identified(folder, for: token) }
            }
            // 没有第二次点击时及时丢弃临时信息。已经失效的旧计时器不影响下一次点击。
            DispatchQueue.main.asyncAfter(deadline: .now() + interval + 0.55) { [weak self] in
                if self?.click.generation == token { self?.click.reset() }
            }
        case .single, .open:
            // 保留完整的按下、拖动和抬起序列，只把已确认的第二击降为单击。
            event.setIntegerValueField(.mouseEventClickState, value: 1)
            if case .open(let folder) = response {
                DispatchQueue.main.async { [weak self] in
                    guard let self, self.process == pid else { return }
                    self.open(folder)
                }
            }
        }
    }
}
