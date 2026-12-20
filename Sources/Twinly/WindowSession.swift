import AppKit

/// 只记录退出时仍在使用的文件窗口。普通页与固定页分开，关闭恢复后仍可沿用原有固定页。
struct WindowSession: Codable {
    static let key = "windowSession.v1"

    struct Pane: Codable {
        let pins: [BrowserTab.SavedPage]
        let ordinary: [BrowserTab.SavedPage]
        let selected: Int

        init(_ book: TabBook, extraPins: [BrowserTab.SavedPage]) {
            let count = book.pinCount
            pins = book.pins + extraPins
            ordinary = book.items.dropFirst(count).map(\.savedPage)
            // 已关闭窗口的固定页并入固定区，不能因此把焦点转到另一个标签。
            selected = book.selected + (book.selected >= count ? extraPins.count : 0)
        }

        func restore(into book: TabBook) {
            book.restore(pins, ordinary: ordinary, selected: selected)
        }
    }

    let left: Pane
    let right: Pane
    let rightActive: Bool
    let dual: Bool
    let sidebarVisible: Bool
    let infoVisible: Bool
    let ratio: CGFloat
    let frame: NSRect
    let maximized: Bool
    let normalFrame: NSRect?

    @MainActor
    init(_ host: TwinlyWindow, extraPins: [[BrowserTab.SavedPage]]) {
        left = Pane(host.left.book, extraPins: extraPins[0])
        right = Pane(host.right.book, extraPins: extraPins[1])
        rightActive = host.active === host.right
        dual = host.dual
        sidebarVisible = host.sidebarVisible
        infoVisible = host.infoVisible
        ratio = host.root.ratio
        frame = host.window?.frame ?? .zero
        maximized = frame == host.window?.screen?.visibleFrame
        normalFrame = maximized ? (host.window as? BrowserWindow)?.normalFrame : nil
    }

    /// 显示器拔掉或 Dock 换边后，限制到相交面积最大的屏幕；完全离屏时使用主屏。
    func fittedFrame(in screens: [NSRect], fallback: NSRect, minimum: NSSize) -> NSRect {
        let screen = screens.reduce((rect: fallback, area: CGFloat.zero)) { best, screen in
            let visible = frame.intersection(screen)
            let area = visible.width * visible.height
            return area > best.area ? (screen, area) : best
        }.rect
        if maximized { return screen }
        return Self.fit(frame, in: screen, minimum: minimum)
    }

    private static func fit(_ frame: NSRect, in screen: NSRect, minimum: NSSize) -> NSRect {
        let width = min(screen.width, max(minimum.width, frame.width))
        let height = min(screen.height, max(minimum.height, frame.height))
        return NSRect(x: min(screen.maxX - width, max(screen.minX, frame.minX)),
                      y: min(screen.maxY - height, max(screen.minY, frame.minY)), width: width, height: height)
    }

    @MainActor
    func restore(into host: TwinlyWindow) {
        left.restore(into: host.left.book)
        right.restore(into: host.right.book)
        host.active = rightActive ? host.right : host.left
        host.dual = dual
        host.sidebarVisible = sidebarVisible
        host.infoVisible = infoVisible
        host.root.ratio = min(0.80, max(0.20, ratio))
        guard let window = host.window, let main = NSScreen.main, !frame.isEmpty else { return }
        let rect = fittedFrame(in: NSScreen.screens.map(\.visibleFrame), fallback: main.visibleFrame, minimum: window.minSize)
        // 先还原非最大化尺寸，再经系统缩放。这样重启后双击标题仍能回到原来的位置。
        if maximized, let normalFrame, !normalFrame.isEmpty {
            window.setFrame(Self.fit(normalFrame, in: rect, minimum: window.minSize), display: false)
            if window.frame != rect { window.zoom(nil) }
        }
        if window.frame != rect { window.setFrame(rect, display: false) }
    }
}
