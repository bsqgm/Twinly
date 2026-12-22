import AppKit
import XCTest
@testable import Twinly

final class WindowSessionTests: XCTestCase {
    /// 两次启动只共用本次测试的偏好和目录。窗口不显示，不读取个人目录或系统剪贴板。
    @MainActor
    private func withWindows(_ test: (BrowserWindows, BrowserWindows, URL) async throws -> Void) async throws {
        _ = NSApplication.shared
        let id = "TwinlySession-" + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: id))
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent(id, isDirectory: true)
        try fm.createDirectory(at: root, withIntermediateDirectories: false)
        defer {
            defaults.removePersistentDomain(forName: id)
            try? fm.removeItem(at: root)
        }
        func folder(_ name: String) throws -> URL {
            let url = root.appendingPathComponent(name, isDirectory: true)
            try fm.createDirectory(at: url, withIntermediateDirectories: false)
            return url.standardizedFileURL
        }
        let left = try folder("左栏"), right = try folder("右栏"), extra = try folder("另一个目录")
        let first = BrowserWindows(defaults: defaults, isolated: true, left: left, right: right)
        let next = BrowserWindows(defaults: defaults, isolated: true, left: left, right: right)
        defer { for host in first.all + next.all { host.window?.close() } }
        try await test(first, next, extra)
    }

    @MainActor
    private func settle(_ windows: BrowserWindows) async throws {
        for _ in 0..<160 {
            if windows.all.allSatisfy({ !$0.left.reading && !$0.right.reading }) { return }
            try await Task.sleep(nanoseconds: 25_000_000)
        }
        throw FileIssue("等待恢复窗口读取目录超时")
    }

    @MainActor
    func testLastWindowReopensWithIndependentPagesAndRightPane() async throws {
        try await withWindows { windows, _, extra in
            XCTAssertTrue(windows.options.restoreWindows)
            windows.reopen()
            let host = try XCTUnwrap(windows.front)
            XCTAssertEqual(host.left.tab.location.lastPathComponent, "左栏")
            XCTAssertEqual(host.right.tab.location.lastPathComponent, "右栏")
            host.left.addTab(host.left.tab.location)
            host.left.changeMode(.grid)
            host.left.sort(.size)
            host.left.toggleFoldersFirst()
            host.left.tab.iconSize = 172
            host.right.addTab(extra)
            host.toggleDual()
            host.toggleSidebar()
            host.toggleInfo()
            host.root.ratio = 0.64
            try await settle(windows)
            host.right.tab.query = "private-search"
            host.right.tab.filter.deep = true
            host.right.tab.selection = [extra.appendingPathComponent("selected-name")]
            host.right.tab.back = [extra.appendingPathComponent("old-path", isDirectory: true)]
            host.window?.close()
            XCTAssertTrue(windows.all.isEmpty)
            let data = try XCTUnwrap(windows.options.defaults.data(forKey: WindowSession.key))
            for marker in ["private-search", "selected-name", "old-path"] {
                XCTAssertFalse(String(decoding: data, as: UTF8.self).contains(marker))
            }
            windows.reopen()
            windows.reopen()
            try await settle(windows)
            XCTAssertEqual(windows.all.count, 1)
            let restored = try XCTUnwrap(windows.front)
            XCTAssertTrue(restored.active === restored.right)
            XCTAssertEqual(restored.right.tab.location, extra)
            XCTAssertTrue(restored.right.tab.query.isEmpty && restored.right.tab.selection.isEmpty)
            XCTAssertTrue(restored.right.tab.back.isEmpty && !restored.right.tab.filter.enabled)
            XCTAssertFalse(restored.dual)
            XCTAssertFalse(restored.sidebarVisible)
            XCTAssertTrue(restored.infoVisible)
            XCTAssertEqual(restored.root.ratio, 0.64, accuracy: 0.001)
            let book = restored.left.book
            XCTAssertEqual(book.selected, 1)
            XCTAssertEqual(book.items.map(\.view), [.list, .grid])
            XCTAssertEqual(book.items.map(\.order), [.name, .size])
            XCTAssertEqual(book.items.map(\.ascending), [true, false])
            XCTAssertEqual(book.items.map(\.foldersFirst), [true, false])
            XCTAssertEqual(book.current.iconSize, 172)
            restored.left.selectTab(0)
            try await settle(windows)
            XCTAssertEqual(restored.left.tab.view, .list)
            XCTAssertEqual(restored.left.tab.location.lastPathComponent, "左栏")
        }
    }

    @MainActor
    func testTerminationPreservesFrontWindowAndMergesClosedPinsOnlyOnce() async throws {
        try await withWindows { windows, next, extra in
            let front = windows.create()
            front.left.addTab(extra)
            let other = windows.create()
            other.right.book.togglePin(0)
            let closed = windows.create()
            closed.left.book.togglePin(0)
            try await settle(windows)
            closed.window?.close()
            windows.becameMain(front)
            windows.prepareForTermination()
            front.window?.close()
            other.window?.close()
            windows.prepareForTermination()
            next.reopen()
            try await settle(next)
            XCTAssertEqual(next.all.count, 2)
            let active = try XCTUnwrap(next.front)
            XCTAssertEqual(active.left.tab.location, extra)
            XCTAssertEqual(active.left.book.selected, 2)
            XCTAssertEqual(active.left.book.pinCount, 1)
            XCTAssertEqual(next.all.flatMap { $0.left.book.pins }.count, 1)
            XCTAssertEqual(next.all.flatMap { $0.right.book.pins }.count, 1)
            XCTAssertEqual(next.all.first?.right.book.pinCount, 1)
        }
    }

    @MainActor
    func testRestoredMaximizedWindowCanZoomBack() async throws {
        try await withWindows { windows, next, _ in
            let host = windows.create()
            let window = try XCTUnwrap(host.window)
            let screen = try XCTUnwrap(window.screen ?? NSScreen.main)
            let visible = screen.visibleFrame
            let original = visible.insetBy(dx: 50, dy: 40)
            guard original.width >= window.minSize.width, original.height >= window.minSize.height else {
                throw XCTSkip("屏幕可用范围过小")
            }
            window.setFrame(original, display: false)
            window.zoom(nil)
            window.close()
            windows.prepareForTermination()
            next.reopen()
            let restored = try XCTUnwrap(next.front?.window)
            XCTAssertEqual(restored.frame, visible)
            restored.zoom(nil)
            XCTAssertEqual(restored.frame, original)
        }
    }

    @MainActor
    func testDisablingRestorationClearsRecordButKeepsPins() async throws {
        try await withWindows { windows, next, extra in
            let host = windows.create()
            host.left.addTab(extra)
            host.left.book.togglePin(1)
            host.right.addTab(extra)
            try await settle(windows)
            host.window?.close()
            let defaults = windows.options.defaults
            XCTAssertNotNil(defaults.data(forKey: WindowSession.key))
            windows.options.restoreWindows = false
            XCTAssertNil(defaults.data(forKey: WindowSession.key))
            next.reopen()
            try await settle(next)
            let restored = try XCTUnwrap(next.front)
            XCTAssertTrue(restored.left.tab.pinned)
            XCTAssertEqual(restored.left.tab.location, extra)
            XCTAssertEqual(restored.right.tab.location.lastPathComponent, "右栏")
            next.prepareForTermination()
            XCTAssertNil(defaults.data(forKey: WindowSession.key))
        }
    }

    @MainActor
    func testCorruptRecordFallsBackAndExternalRequestWinsOnLaunch() async throws {
        try await withWindows { windows, next, extra in
            windows.options.defaults.set(Data([0xff]), forKey: WindowSession.key)
            windows.reopen()
            let host = try XCTUnwrap(windows.front)
            XCTAssertEqual(host.left.tab.location.lastPathComponent, "左栏")
            host.left.addTab(host.right.tab.location)
            try await settle(windows)
            windows.prepareForTermination()
            host.window?.close()

            let file = extra.appendingPathComponent("定位.txt")
            try Data([1]).write(to: file)
            next.open(FinderLocation.resolve([file]))
            next.reopen()
            try await settle(next)
            let opened = try XCTUnwrap(next.front)
            XCTAssertEqual(next.all.count, 1)
            XCTAssertEqual(opened.left.book.items.count, 1)
            XCTAssertEqual(opened.active.tab.location, extra)
            XCTAssertEqual(opened.active.board.selectedItem?.name, file.lastPathComponent)
        }
    }
}
