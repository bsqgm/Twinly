import AppKit
import XCTest
@testable import Twinly

/// 只向隔离窗口传递手势阶段、像素增量和缩放比例，不向系统注入事件，也不读取桌面。
final class NavigationGestureTests: XCTestCase {
    private let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
    private var first: URL { root.appendingPathComponent("设计项目", isDirectory: true) }
    private var second: URL { first.appendingPathComponent("展览资料", isDirectory: true) }
    private var third: URL { second.appendingPathComponent("海报", isDirectory: true) }

    override func setUpWithError() throws {
        try FileManager.default.createDirectory(at: third, withIntermediateDirectories: true)
        for name in ["概念草图", "导览图", "现场照片", "展厅", "色板", "字形", "参考", "样张", "定稿"] {
            try FileManager.default.createDirectory(at: third.appendingPathComponent(name), withIntermediateDirectories: false)
        }
    }

    override func tearDownWithError() throws {
        UserDefaults(suiteName: root.lastPathComponent)?.removePersistentDomain(forName: root.lastPathComponent)
        try FileManager.default.removeItem(at: root)
    }

    @MainActor
    private func browser() async throws -> TwinlyWindow {
        _ = NSApplication.shared
        let prefs = try XCTUnwrap(UserDefaults(suiteName: root.lastPathComponent))
        let host = TwinlyWindow(leftURL: first, rightURL: third, preferences: prefs, isolated: true)
        host.right.tab.back = [first, second]
        host.start()
        try await finish(host)
        return host
    }

    @MainActor
    private func finish(_ host: TwinlyWindow) async throws {
        for _ in 0..<200 {
            if !host.left.reading && !host.right.reading {
                host.root.layoutSubtreeIfNeeded()
                return
            }
            try await Task.sleep(nanoseconds: 10_000_000)
        }
        throw FileIssue("等待目录载入超时")
    }

    @MainActor
    private func center(_ view: NSView) -> NSPoint {
        view.convert(NSPoint(x: view.bounds.midX, y: view.bounds.midY), to: nil)
    }

    @MainActor
    @discardableResult
    private func send(_ host: TwinlyWindow, _ phase: NSEvent.Phase, _ x: CGFloat = 0, _ y: CGFloat = 0,
                      over view: NSView? = nil, momentum: NSEvent.Phase = []) -> Bool {
        host.navigationGestures.track(in: host, at: center(view ?? host.right.fileArea), phase: phase,
                                      momentum: momentum, dx: x, dy: y)
    }

    @MainActor
    func testReleaseNavigatesOnlyThePointedPaneOnce() async throws {
        let host = try await browser()
        defer { host.window?.close() }
        let pane = host.right
        let generation = host.left.listingVersion
        XCTAssertTrue(send(host, .began, 2, 1))
        XCTAssertEqual(pane.fileArea.rows.frame.minX, 0)
        XCTAssertTrue(send(host, .changed, 71, 1))
        XCTAssertTrue(host.active === host.left)
        XCTAssertEqual(pane.tab.location, third)
        XCTAssertFalse(pane.reading)
        XCTAssertTrue(send(host, .changed, -3))
        XCTAssertTrue(send(host, .ended))
        try await finish(host)
        XCTAssertTrue(host.active === pane)
        XCTAssertEqual(pane.tab.location, second)
        XCTAssertEqual(pane.tab.back, [first])
        XCTAssertEqual(pane.tab.forward, [third])
        XCTAssertTrue(send(host, [], 150, momentum: .began))
        XCTAssertTrue(send(host, [], 100, momentum: .changed))
        XCTAssertTrue(send(host, [], momentum: .ended))
        XCTAssertFalse(send(host, .ended, 110))
        XCTAssertFalse(pane.reading)
        XCTAssertTrue(send(host, .began, -96, 4))
        XCTAssertTrue(send(host, .ended))
        try await finish(host)
        XCTAssertEqual(pane.tab.location, third)
        XCTAssertTrue(pane.tab.forward.isEmpty)
        XCTAssertEqual(host.left.listingVersion, generation)
        XCTAssertEqual(host.left.fileArea.rows.frame.minX, 0)
    }

    @MainActor
    func testShortReversedVerticalAndInterruptedSwipesNeverNavigate() async throws {
        let host = try await browser()
        defer { host.window?.close() }
        let pane = host.right
        let version = pane.listingVersion
        XCTAssertFalse(send(host, [], 120))
        XCTAssertFalse(send(host, .began, 3, 15))
        XCTAssertFalse(send(host, .changed, 180))
        XCTAssertFalse(send(host, .ended))
        XCTAssertFalse(send(host, [], 100, momentum: .changed))
        XCTAssertFalse(send(host, .began, 90, 52))
        XCTAssertTrue(send(host, .began, 8))
        XCTAssertFalse(send(host, .changed, 0, 36))
        XCTAssertFalse(send(host, .changed, 0, 50))
        XCTAssertFalse(send(host, .ended))
        XCTAssertFalse(send(host, [], 0, 80, momentum: .changed))
        for outside in [host.root.sidebar, pane.address, pane.tabs, host.root.bar] as [NSView] {
            XCTAssertFalse(send(host, .began, 110, over: outside))
            XCTAssertFalse(send(host, .changed, 100))
            XCTAssertFalse(send(host, .ended))
        }
        for phase in [NSEvent.Phase.ended, .cancelled] {
            XCTAssertTrue(send(host, .began, phase == .ended ? 65 : 120))
            XCTAssertTrue(send(host, phase))
            XCTAssertEqual(pane.fileArea.rows.frame.minX, 0)
        }
        XCTAssertTrue(send(host, .began, 130))
        XCTAssertTrue(send(host, .changed, -6))
        XCTAssertTrue(send(host, .changed, -5))
        XCTAssertFalse(send(host, .ended, 120))
        XCTAssertTrue(send(host, .began, 90))
        XCTAssertTrue(send(host, .ended, over: host.left.fileArea))
        XCTAssertTrue(send(host, .began, -140))
        XCTAssertLessThanOrEqual(abs(pane.fileArea.rows.frame.minX), 16)
        XCTAssertTrue(send(host, .ended))
        XCTAssertTrue(send(host, .began, 90))
        host.windowDidResignKey(Notification(name: NSWindow.didResignKeyNotification))
        XCTAssertFalse(send(host, .ended))
        XCTAssertTrue(host.active === host.left)
        XCTAssertEqual(pane.listingVersion, version)
        XCTAssertEqual(pane.tab.location, third)
        XCTAssertEqual(pane.fileArea.rows.frame.minX, 0)
        XCTAssertTrue(send(host, .began, 120))
        pane.reload()
        XCTAssertFalse(send(host, .ended))
        try await finish(host)
        XCTAssertEqual(pane.tab.location, third)
        XCTAssertEqual(pane.fileArea.rows.frame.minX, 0)
    }

    @MainActor
    func testEditorsAndChangedTabsKeepTheirContext() async throws {
        let host = try await browser()
        defer { host.window?.close() }
        let pane = host.right
        host.root.bar.search.selectText(nil)
        XCTAssertTrue(host.window?.firstResponder is NSTextView)
        XCTAssertFalse(send(host, .began, 140))
        host.activate(pane)
        pane.address.edit()
        XCTAssertFalse(send(host, .began, 140))
        pane.address.stopEditing()
        let item = try XCTUnwrap(pane.board.items.first)
        pane.board.select(0)
        host.inlineName.begin(item.url, on: pane.board)
        XCTAssertTrue(host.inlineName.board === pane.board)
        XCTAssertFalse(send(host, .began, 140))
        XCTAssertTrue(host.inlineName.board === pane.board)
        host.inlineName.cancel()
        XCTAssertTrue(send(host, .began, 100))
        pane.addTab(first)
        XCTAssertFalse(send(host, .ended))
        try await finish(host)
        XCTAssertEqual(pane.tab.location, first)
        XCTAssertEqual(pane.fileArea.rows.frame.minX, 0)
        pane.selectTab(0)
        try await finish(host)
        XCTAssertEqual(pane.tab.location, third)
        XCTAssertEqual(pane.tab.backTarget, second)
    }

    @MainActor
    func testColumnsCollectionsAndFailedDestination() async throws {
        let host = try await browser()
        defer { host.window?.close() }
        let pane = host.right
        pane.changeMode(.columns)
        let parent = try XCTUnwrap(pane.parents.last)
        XCTAssertTrue(send(host, .began, 82, over: parent))
        XCTAssertTrue(send(host, .ended, over: parent))
        try await finish(host)
        XCTAssertEqual(pane.tab.location, second)
        pane.showCollection(.recent)
        try await finish(host)
        XCTAssertEqual(pane.tab.backTarget, second)
        XCTAssertTrue(send(host, .began, 86))
        XCTAssertTrue(send(host, .ended))
        try await finish(host)
        XCTAssertNil(pane.tab.scope)
        XCTAssertEqual(pane.tab.location, second)
        XCTAssertEqual(pane.tab.backTarget, first)
        let missing = root.appendingPathComponent("不存在的目录", isDirectory: true)
        pane.tab.back = [missing]
        XCTAssertTrue(send(host, .began, 100))
        XCTAssertTrue(send(host, .ended))
        try await finish(host)
        XCTAssertEqual(pane.tab.location, second)
        XCTAssertEqual(pane.tab.backTarget, missing)
        XCTAssertEqual(pane.fileArea.rows.frame.minX, 0)
    }

    @MainActor
    func testFollowReboundArrivalAndReducedMotion() async throws {
        let host = try await browser()
        let window = try XCTUnwrap(host.window)
        defer { window.close() }
        window.setContentSize(NSSize(width: 1050, height: 580))
        let pane = host.right
        let area = pane.fileArea
        let layer = try XCTUnwrap(area.rows.layer)
        let longTitle = first.appendingPathComponent("冬季视觉设计项目与国内巡回展览设计资料汇总")
        for mode in ViewMode.allCases {
            pane.changeMode(mode)
            host.root.layoutSubtreeIfNeeded()
            let header = pane.address.frame
            let other = host.left.fileArea.frame
            let offset = pane.board.scroll.contentView.bounds.origin
            for back in [true, false] {
                window.appearance = NSAppearance(named: back ? .aqua : .darkAqua)
                area.begin(back ? .swipeRight : .swipeLeft, direction: back ? .back : .forward, target: back ? second : longTitle, reduceMotion: false)
                area.follow(distance: 30, ready: false)
                let initial = area.rows.frame.minX
                if mode == .list { try draw(host.root, name: back ? "Swipe-start-light" : "Swipe-start-dark") }
                XCTAssertGreaterThan(back ? initial : -initial, 0)
                area.follow(distance: 104, ready: true)
                try draw(host.root, name: "Swipe-\(mode.rawValue)-\(back ? "light" : "dark")")
                XCTAssertGreaterThan(abs(area.rows.frame.minX), abs(initial))
                XCTAssertLessThanOrEqual(abs(area.rows.frame.minX), 112)
                XCTAssertEqual(pane.address.frame, header)
                XCTAssertEqual(host.left.fileArea.frame, other)
                XCTAssertEqual(pane.board.scroll.contentView.bounds.origin, offset)
                area.retract()
                XCTAssertEqual(area.rows.frame.minX, 0)
                let move = try XCTUnwrap(layer.animation(forKey: "history.move") as? CABasicAnimation)
                XCTAssertGreaterThan(move.duration, 0)
                area.expectArrival(version: 7, motion: back ? .swipeRight : .swipeLeft)
                area.arrive(version: 7)
                let entry = try XCTUnwrap(layer.animation(forKey: "history.move") as? CABasicAnimation)
                XCTAssertEqual(entry.fromValue as? CGFloat, back ? -32 : 32)
                XCTAssertNotNil(layer.animation(forKey: "history.fade"))
            }
        }
        area.begin(.swipeRight, direction: .back, target: second, reduceMotion: true)
        area.follow(distance: 150, ready: true)
        try draw(host.root, name: "Swipe-reduced")
        XCTAssertEqual(area.rows.frame.minX, 0)
        area.retract()
        area.expectArrival(version: 9, motion: .swipeRight)
        area.arrive(version: 9)
        XCTAssertNil(layer.animation(forKey: "history.move"))
        XCTAssertNil(layer.animation(forKey: "history.fade"))
    }

    @MainActor
    private func pinch(_ host: TwinlyWindow, _ state: NSGestureRecognizer.State, _ value: CGFloat,
                       over view: NSView? = nil) {
        host.navigationGestures.pinch(in: host.right, at: center(view ?? host.right.fileArea),
                                      state: state, magnification: value)
    }

    @MainActor
    func testPinchGoesUpOneLevelIndependentOfHistory() async throws {
        let host = try await browser()
        defer { host.window?.close() }
        let pane = host.right
        let recognizers = pane.fileArea.gestureRecognizers.compactMap { $0 as? NSMagnificationGestureRecognizer }
        XCTAssertEqual(recognizers.count, 1)
        XCTAssertTrue(recognizers.first?.target as? BrowserPane === pane)
        XCTAssertNotNil(recognizers.first?.action)
        // 模拟直接从另一条路径打开深层文件夹，后退和返回上级的目标不同。
        pane.tab.back = [first]
        pane.tab.forward = [root]
        let otherVersion = host.left.listingVersion
        let size = pane.tab.iconSize
        pinch(host, .began, 0)
        pinch(host, .changed, -0.12)
        pinch(host, .changed, -0.19)
        XCTAssertTrue(host.active === host.left)
        XCTAssertEqual(pane.tab.location, third)
        XCTAssertFalse(pane.reading)
        pinch(host, .ended, -0.175)
        try await finish(host)
        XCTAssertTrue(host.active === pane)
        XCTAssertEqual(pane.tab.location, second)
        XCTAssertEqual(pane.tab.back, [first, third])
        XCTAssertTrue(pane.tab.forward.isEmpty)
        XCTAssertEqual(pane.board.selectedItem?.url.path, third.path)
        XCTAssertEqual(pane.tab.iconSize, size)
        pinch(host, .ended, -0.8)
        XCTAssertFalse(pane.reading)
        XCTAssertEqual(host.left.listingVersion, otherVersion)
        XCTAssertEqual(host.left.tab.location, first)
        // 仍可通过横滑回到刚离开的子目录。
        XCTAssertTrue(send(host, .began, 83))
        XCTAssertTrue(send(host, .ended))
        try await finish(host)
        XCTAssertEqual(pane.tab.location, third)
    }

    @MainActor
    func testShortReversedAndInterruptedPinchesCancel() async throws {
        let host = try await browser()
        defer { host.window?.close() }
        let pane = host.right
        let version = pane.listingVersion
        let layer = try XCTUnwrap(pane.fileArea.rows.layer)
        for amounts: [CGFloat] in [[-0.1, -0.1, -0.1], [0.08, -0.3], [-0.31, -0.26, -0.42], [-0.19, -0.16]] {
            pinch(host, .began, 0)
            for amount in amounts { pinch(host, .changed, amount) }
            pinch(host, .ended, try XCTUnwrap(amounts.last))
            XCTAssertTrue(CATransform3DIsIdentity(layer.transform))
        }
        pinch(host, .began, -0.24)
        pinch(host, .cancelled, -0.24)
        pinch(host, .began, -0.24)
        pinch(host, .ended, -0.24, over: host.left.fileArea)
        pinch(host, .began, -0.23, over: pane.address)
        pinch(host, .ended, -0.23)
        pinch(host, .began, -0.2)
        host.windowDidResignKey(Notification(name: NSWindow.didResignKeyNotification))
        pinch(host, .ended, -0.2)
        host.root.bar.search.selectText(nil)
        pinch(host, .began, -0.3)
        pinch(host, .ended, -0.3)
        XCTAssertTrue(host.window?.firstResponder is NSTextView)
        XCTAssertTrue(host.active === host.left)
        XCTAssertEqual(pane.listingVersion, version)
        XCTAssertEqual(pane.tab.location, third)
        XCTAssertTrue(CATransform3DIsIdentity(layer.transform))
        host.activate(host.left)
        pinch(host, .began, -0.3)
        pane.addTab(first)
        pinch(host, .ended, -0.3)
        try await finish(host)
        XCTAssertEqual(pane.tab.location, first)
        XCTAssertTrue(CATransform3DIsIdentity(layer.transform))
    }

    @MainActor
    func testPinchFromColumnsAndCollectionDoesNotDoubleNavigate() async throws {
        let host = try await browser()
        defer { host.window?.close() }
        let pane = host.right
        pane.changeMode(.columns)
        let parent = try XCTUnwrap(pane.parents.last)
        pinch(host, .began, -0.03, over: parent)
        pinch(host, .changed, -0.4, over: parent)
        send(host, .began, 140)
        send(host, .ended)
        XCTAssertFalse(pane.reading)
        pinch(host, .ended, -0.4, over: parent)
        try await finish(host)
        XCTAssertEqual(pane.tab.location, second)
        pane.showCollection(.recent)
        try await finish(host)
        let history = pane.tab.back
        XCTAssertEqual(pane.tab.parentTarget, second)
        pinch(host, .began, -0.24)
        pinch(host, .ended, -0.24)
        try await finish(host)
        XCTAssertNil(pane.tab.scope)
        XCTAssertEqual(pane.tab.location, second)
        XCTAssertEqual(pane.tab.back, history)
        XCTAssertNil(BrowserTab(URL(fileURLWithPath: "/")).parentTarget)
    }

    @MainActor
    private func point(in board: FileBoard, at index: Int) -> NSPoint {
        let row = board.cell(index)
        return board.canvas.convert(NSPoint(x: row.midX, y: row.midY), to: nil)
    }

    @MainActor
    func testSpreadReentersSelectedFolderAfterPinchingUpInEveryView() async throws {
        try FileManager.default.createDirectory(at: second.appendingPathComponent("其他目录"), withIntermediateDirectories: false)
        let host = try await browser()
        defer { host.window?.close() }
        let pane = host.right
        let otherVersion = host.left.listingVersion
        for mode in ViewMode.allCases {
            pane.changeMode(mode)
            pinch(host, .began, -0.18)
            pinch(host, .ended, -0.18)
            try await finish(host)
            XCTAssertEqual(pane.tab.location, second)
            XCTAssertEqual(pane.board.selectedURLs.map(\.path), [third.path])
            let other = try XCTUnwrap(pane.board.items.firstIndex { $0.name == "其他目录" })
            let pointer = point(in: pane.board, at: other)
            // 指针在另一个文件夹上，仍应优先进入刚刚选中的目录。
            host.activate(host.left)
            host.navigationGestures.pinch(in: pane, at: pointer, state: .began, magnification: 0)
            pinch(host, .changed, 0.18)
            XCTAssertTrue(host.active === host.left)
            XCTAssertFalse(pane.reading)
            pinch(host, .ended, 0.175)
            try await finish(host)
            XCTAssertEqual(pane.tab.location, third)
            XCTAssertTrue(host.active === pane)
            XCTAssertEqual(pane.tab.back.last, second)
            pinch(host, .ended, 0.45)
            XCTAssertFalse(pane.reading)
        }
        XCTAssertEqual(host.left.listingVersion, otherVersion)
    }

    @MainActor
    func testSpreadWithoutSelectionLocksTheHoveredFolderBeforeScaling() async throws {
        let host = try await browser()
        defer { host.window?.close() }
        let pane = host.right
        let board = pane.board
        for mode in ViewMode.allCases {
            pane.changeMode(mode)
            board.select(nil)
            host.root.layoutSubtreeIfNeeded()
            if let parent = pane.parents.last {
                pinch(host, .began, 0.24, over: parent)
                pinch(host, .ended, 0.24, over: parent)
                XCTAssertFalse(pane.reading)
            }
            let last = board.items.count - 1
            board.reveal(last)
            let start = point(in: board, at: last)
            let folder = board.items[last].url
            host.navigationGestures.pinch(in: pane, at: start, state: .began, magnification: -0.005)
            pinch(host, .changed, 0.32)
            pinch(host, .ended, 0.32)
            try await finish(host)
            XCTAssertEqual(pane.tab.location.path, folder.path)
            pane.up()
            try await finish(host)
            XCTAssertEqual(pane.tab.location, third)
        }
    }

    @MainActor
    func testSpreadDoesNotMoveTheTargetIconAtEitherEdge() async throws {
        let host = try await browser()
        let window = try XCTUnwrap(host.window)
        window.setContentSize(NSSize(width: 1050, height: 580))
        defer { window.close() }
        let pane = host.right, board = pane.board, area = pane.fileArea
        let rows = try XCTUnwrap(area.rows.layer)
        for mode in ViewMode.allCases {
            pane.changeMode(mode)
            host.root.layoutSubtreeIfNeeded()
            for index in [0, board.items.count - 1] {
                board.select(index, reveal: true)
                let rect = board.iconRect(board.cell(index)).intersection(board.canvas.visibleRect)
                XCTAssertFalse(rect.isEmpty)
                let focus = board.canvas.convert(NSPoint(x: rect.midX, y: rect.midY), to: area.rows)
                let before = rows.convert(focus, to: area.layer)
                pinch(host, .began, 0.02)
                pinch(host, .changed, 0.42)
                try draw(host.root, name: "Target-\(mode.rawValue)-\(index)")
                let after = rows.convert(focus, to: area.layer)
                XCTAssertEqual(after.x, before.x, accuracy: 0.5)
                XCTAssertEqual(after.y, before.y, accuracy: 0.5)
                pinch(host, .cancelled, 0.42)
                XCTAssertTrue(CATransform3DIsIdentity(rows.transform))
            }
        }
    }

    @MainActor
    func testSpreadIgnoresFilesMultipleSelectionTrashAndStaleTargets() async throws {
        try Data().write(to: third.appendingPathComponent("请勿打开.txt"))
        let host = try await browser()
        defer { host.window?.close() }
        let pane = host.right
        let board = pane.board
        let version = pane.listingVersion
        let file = try XCTUnwrap(board.items.firstIndex { !$0.folder })
        let point = point(in: board, at: 0)
        func spread() {
            host.navigationGestures.pinch(in: pane, at: point, state: .began, magnification: 0.28)
            pinch(host, .ended, 0.28)
        }
        board.select(file)
        spread()
        board.select(0)
        board.select(1, modifiers: .command)
        spread()
        board.select(0)
        pane.tab.scope = .trash
        spread()
        pane.tab.scope = .recent
        board.select(nil)
        spread()
        pane.tab.scope = nil
        board.select(0)
        pinch(host, .began, 0.22)
        board.select(1)
        pinch(host, .ended, 0.22)
        XCTAssertEqual(board.selected, IndexSet(integer: 1))
        XCTAssertEqual(pane.listingVersion, version)
        XCTAssertTrue(host.active === host.left)
        XCTAssertEqual(pane.tab.location, third)
    }

    @MainActor
    func testSpreadLocksDirectionAndCancelsWithoutChangingFocus() async throws {
        let host = try await browser()
        defer { host.window?.close() }
        let pane = host.right
        pane.board.select(0)
        let version = pane.listingVersion
        for values: [CGFloat] in [[0.12, 0.12], [0.24, 0.19, 0.36], [0.2, -0.25], [-0.2, 0.25], [0.18, 0.16]] {
            pinch(host, .began, 0)
            for value in values { pinch(host, .changed, value) }
            pinch(host, .ended, try XCTUnwrap(values.last))
        }
        pinch(host, .began, 0.25)
        pinch(host, .cancelled, 0.25)
        pinch(host, .began, 0.25)
        pinch(host, .ended, 0.25, over: host.left.fileArea)
        XCTAssertTrue(host.active === host.left)
        XCTAssertEqual(pane.listingVersion, version)
        XCTAssertEqual(pane.tab.location, third)
        XCTAssertEqual(pane.board.selected, IndexSet(integer: 0))
    }

    @MainActor
    func testPinchScalesAroundCenterAndRespectsReducedMotion() async throws {
        let host = try await browser()
        let window = try XCTUnwrap(host.window)
        defer { window.close() }
        let pane = host.right
        let area = pane.fileArea
        let layer = try XCTUnwrap(area.rows.layer)
        window.setContentSize(NSSize(width: 1050, height: 580))
        for mode in ViewMode.allCases {
            pane.changeMode(mode)
            host.root.layoutSubtreeIfNeeded()
            let frame = pane.board.frame
            let scroll = pane.board.scroll.contentView.bounds
            let iconSize = pane.tab.iconSize
            let other = host.left.fileArea.frame
            for dark in [false, true] {
                window.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
                for direction in [NavigationGestures.Direction.up, .enter] {
                    area.begin(direction == .up ? .pinchIn : .pinchOut, direction: direction, target: direction == .up ? second : pane.board.items.first?.url, reduceMotion: false)
                    area.follow(distance: 0.06, ready: false)
                    let initial = layer.transform.m11
                    XCTAssertTrue(direction == .up ? initial < 1 : initial > 1)
                    area.follow(distance: 0.22, ready: true)
                    try draw(host.root, name: "\(direction == .up ? "Pinch" : "Spread")-\(mode.rawValue)-\(dark ? "dark" : "light")")
                    XCTAssertGreaterThan(abs(layer.transform.m11 - 1), abs(initial - 1))
                    XCTAssertTrue((0.84...1.16).contains(layer.transform.m11))
                    XCTAssertEqual(layer.transform.m11, layer.transform.m22)
                    XCTAssertEqual(layer.frame.midX, area.bounds.midX, accuracy: 0.5)
                    XCTAssertEqual(layer.frame.midY, area.bounds.midY, accuracy: 0.5)
                    XCTAssertEqual(pane.board.frame, frame)
                    XCTAssertEqual(pane.board.scroll.contentView.bounds, scroll)
                    XCTAssertEqual(pane.tab.iconSize, iconSize)
                    XCTAssertEqual(host.left.fileArea.frame, other)
                    area.retract()
                    XCTAssertTrue(CATransform3DIsIdentity(layer.transform))
                    XCTAssertEqual(layer.cornerRadius, 0)
                    let rebound = try XCTUnwrap(layer.animation(forKey: "history.move") as? CABasicAnimation)
                    XCTAssertEqual(rebound.keyPath, "transform")
                    area.expectArrival(version: 1, motion: direction == .up ? .pinchIn : .pinchOut)
                    area.arrive(version: 1)
                    let entry = try XCTUnwrap(layer.animation(forKey: "history.move") as? CABasicAnimation)
                    let start = try XCTUnwrap(entry.fromValue as? NSValue)
                    XCTAssertEqual(start.caTransform3DValue.m11, direction == .up ? 1.045 : 0.955, accuracy: 0.001)
                }
            }
        }
        for direction in [NavigationGestures.Direction.up, .enter] {
            area.begin(direction == .up ? .pinchIn : .pinchOut, direction: direction, target: nil, reduceMotion: false)
            area.follow(distance: 0.75, ready: false)
            XCTAssertTrue((0.974...1.026).contains(layer.transform.m11))
            area.retract()
            area.begin(direction == .up ? .pinchIn : .pinchOut, direction: direction, target: second, reduceMotion: true)
            area.follow(distance: 0.5, ready: true)
            try draw(host.root, name: direction == .up ? "Pinch-reduced" : "Spread-reduced")
            XCTAssertTrue(CATransform3DIsIdentity(layer.transform))
            area.retract()
            area.expectArrival(version: 2, motion: direction == .up ? .pinchIn : .pinchOut)
            area.arrive(version: 2)
            XCTAssertNil(layer.animation(forKey: "history.move"))
            XCTAssertNil(layer.animation(forKey: "history.fade"))
            XCTAssertNil(layer.animation(forKey: "navigation.radius"))
        }
    }

    /// 四种物理手势均可绑定四个目录命令。故意让上级、后退、前进和选中项各不相同。
    @MainActor
    func testEveryMotionFollowsItsBindingWithoutChangingItsAnimation() async throws {
        let host = try await browser()
        defer { host.window?.close() }
        let pane = host.right, area = pane.fileArea
        let rows = try XCTUnwrap(area.rows.layer)
        let child = try XCTUnwrap(pane.board.items.first?.url)
        let destinations: [(ShortcutAction, URL)] = [(.back, first), (.forward, root), (.up, second), (.enter, child)]
        let other = host.left.listingVersion
        for motion in TrackpadGesture.allCases {
            for (action, destination) in destinations {
                if pane.tab.location != third {
                    pane.go(third)
                    try await finish(host)
                }
                pane.tab.back = [first]
                pane.tab.forward = [root]
                pane.board.select(0)
                host.activate(host.left)
                host.shortcuts.setGesture(motion, for: action)
                let amount: CGFloat = motion == .pinchIn ? -0.25 : 0.25
                if motion.isZoom {
                    pinch(host, .began, amount)
                } else {
                    XCTAssertTrue(send(host, .began, motion == .swipeRight ? 96 : -96))
                }
                XCTAssertTrue(host.active === host.left)
                XCTAssertFalse(pane.reading)
                if !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
                    switch motion {
                    case .pinchIn: XCTAssertLessThan(rows.transform.m11, 1)
                    case .pinchOut: XCTAssertGreaterThan(rows.transform.m11, 1)
                    case .swipeRight: XCTAssertGreaterThan(area.rows.frame.minX, 0)
                    case .swipeLeft: XCTAssertLessThan(area.rows.frame.minX, 0)
                    }
                }
                if motion.isZoom { pinch(host, .ended, amount) }
                else { XCTAssertTrue(send(host, .ended)) }
                try await finish(host)
                XCTAssertEqual(pane.tab.location.path, destination.path, "\(motion) / \(action)")
                XCTAssertTrue(host.active === pane)
                XCTAssertTrue(CATransform3DIsIdentity(rows.transform))
                XCTAssertEqual(area.rows.frame.minX, 0)
            }
        }
        XCTAssertEqual(host.left.listingVersion, other)
    }

    @MainActor
    func testDisabledGesturesAndChangesDuringTracking() async throws {
        let host = try await browser()
        defer { host.window?.close() }
        let pane = host.right, area = pane.fileArea
        let rows = try XCTUnwrap(area.rows.layer)
        let version = pane.listingVersion
        pane.board.select(0)
        host.shortcuts.setGesture(nil, for: .back)
        host.shortcuts.setGesture(nil, for: .enter)
        XCTAssertFalse(send(host, .began, 2))
        XCTAssertFalse(send(host, .changed, 110))
        XCTAssertFalse(send(host, .ended))
        XCTAssertFalse(send(host, [], 80, momentum: .began))
        XCTAssertFalse(send(host, [], momentum: .ended))
        pinch(host, .began, 0)
        pinch(host, .changed, 0.32)
        pinch(host, .ended, 0.32)
        XCTAssertEqual(area.rows.frame.minX, 0)
        XCTAssertTrue(CATransform3DIsIdentity(rows.transform))
        XCTAssertNil(rows.animation(forKey: "history.move"))
        XCTAssertTrue(pane.magnification.isEnabled)
        host.shortcuts.setGesture(nil, for: .up)
        XCTAssertFalse(host.left.magnification.isEnabled)
        XCTAssertFalse(host.right.magnification.isEnabled)
        host.shortcuts.resetGestures()
        XCTAssertTrue(host.left.magnification.isEnabled)
        XCTAssertTrue(host.right.magnification.isEnabled)
        XCTAssertTrue(send(host, .began, 100))
        host.shortcuts.setGesture(nil, for: .back)
        XCTAssertEqual(area.rows.frame.minX, 0)
        XCTAssertFalse(send(host, .ended))
        XCTAssertFalse(send(host, [], 100, momentum: .changed))
        pinch(host, .began, -0.24)
        host.shortcuts.setGesture(.pinchIn, for: .enter)
        XCTAssertTrue(CATransform3DIsIdentity(rows.transform))
        pinch(host, .ended, -0.24)
        // 即使重置后命令又与起始值一致，中断过的手势也不能在松手时生效。
        XCTAssertTrue(send(host, .began, -2))
        host.shortcuts.resetGestures()
        XCTAssertFalse(send(host, .changed, -110))
        XCTAssertFalse(send(host, .ended))
        XCTAssertEqual(pane.listingVersion, version)
        XCTAssertTrue(host.active === host.left)
    }

    @MainActor
    func testSwipeIntoFolderLocksInitialHitAndRejectsUnsafeSelections() async throws {
        try Data().write(to: third.appendingPathComponent("不应打开.txt"))
        try FileManager.default.createDirectory(at: third.appendingPathComponent("示例.app"), withIntermediateDirectories: false)
        let host = try await browser()
        defer { host.window?.close() }
        let pane = host.right, board = pane.board
        host.shortcuts.setGesture(.swipeRight, for: .enter)
        let version = pane.listingVersion
        let firstPoint = point(in: board, at: 0), nextPoint = point(in: board, at: 1)
        func start() {
            XCTAssertTrue(host.navigationGestures.track(in: host, at: firstPoint, phase: .began, dx: 2, dy: 0))
        }
        func release() {
            _ = host.navigationGestures.track(in: host, at: nextPoint, phase: .changed, dx: 86, dy: 0)
            send(host, .ended)
        }
        for index in board.items.indices where !board.items[index].folder || board.items[index].isPackage {
            board.select(index)
            start()
            release()
        }
        board.select(0)
        board.select(1, modifiers: .command)
        start()
        release()
        board.select(0)
        start()
        board.select(1)
        release()
        pane.tab.scope = .trash
        start()
        release()
        pane.tab.scope = .recent
        board.select(nil)
        start()
        release()
        pane.tab.scope = nil
        XCTAssertEqual(pane.listingVersion, version)
        XCTAssertTrue(host.active === host.left)
        let folder = board.items[0].url
        start()
        release()
        try await finish(host)
        XCTAssertEqual(pane.tab.location.path, folder.path)
    }

    @MainActor
    func testPinchInReboundUsesSelectedIconAndCommandHint() async throws {
        let host = try await browser()
        let window = try XCTUnwrap(host.window)
        defer { window.close() }
        let pane = host.right, board = pane.board, area = pane.fileArea
        let rows = try XCTUnwrap(area.rows.layer)
        host.shortcuts.setGesture(.pinchIn, for: .enter)
        board.select(0)
        let icon = board.iconRect(board.cell(0))
        let focus = board.canvas.convert(NSPoint(x: icon.midX, y: icon.midY), to: area.rows)
        let before = rows.convert(focus, to: area.layer)
        pinch(host, .began, -0.24)
        try draw(host.root, name: "Remapped-pinch-enter")
        let after = rows.convert(focus, to: area.layer)
        XCTAssertEqual(after.x, before.x, accuracy: 0.5)
        XCTAssertEqual(after.y, before.y, accuracy: 0.5)
        pinch(host, .cancelled, -0.24)
        window.appearance = NSAppearance(named: .darkAqua)
        host.shortcuts.setGesture(.swipeLeft, for: .up)
        XCTAssertTrue(send(host, .began, -108))
        try draw(host.root, name: "Remapped-swipe-up")
        XCTAssertTrue(send(host, .cancelled))
        XCTAssertTrue(host.active === host.left)
        XCTAssertEqual(pane.tab.location, third)
    }

    @MainActor
    private func draw(_ view: NSView, name: String) throws {
        view.layoutSubtreeIfNeeded()
        let bitmap = try XCTUnwrap(view.bitmapImageRepForCachingDisplay(in: view.bounds))
        view.cacheDisplay(in: view.bounds, to: bitmap)
        guard let path = ProcessInfo.processInfo.environment["TWINLY_PREVIEWS"] else { return }
        let folder = URL(fileURLWithPath: path, isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let image = try XCTUnwrap(bitmap.representation(using: .png, properties: [:]))
        try image.write(to: folder.appendingPathComponent(name + ".png"))
    }
}
