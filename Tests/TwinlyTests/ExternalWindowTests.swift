import AppKit
import XCTest
@testable import Twinly

/// 在隔离窗口中验证系统入口与双栏的协作。所有浏览路径、剪贴板和偏好都独立于真实账户。
final class ExternalWindowTests: XCTestCase {
    @MainActor
    private func settle(_ windows: BrowserWindows) async throws {
        for _ in 0..<160 {
            if windows.all.allSatisfy({ !$0.left.reading && !$0.right.reading }) { return }
            try await Task.sleep(nanoseconds: 25_000_000)
        }
        throw FileIssue("等待窗口读取目录超时")
    }

    @MainActor
    func testReuseAndNavigateAcrossPanesAndWindows() async throws {
        _ = NSApplication.shared
        let fm = FileManager.default
        let id = "TwinlyExternal-" + UUID().uuidString
        let suite = try XCTUnwrap(UserDefaults(suiteName: id))
        let root = fm.temporaryDirectory.appendingPathComponent(id, isDirectory: true)
        try fm.createDirectory(at: root, withIntermediateDirectories: false)
        defer {
            suite.removePersistentDomain(forName: id)
            try? fm.removeItem(at: root)
        }
        let folders = ["左侧", "右侧", "新目录", "单独窗口"].map { root.appendingPathComponent($0, isDirectory: true) }
        for folder in folders { try fm.createDirectory(at: folder, withIntermediateDirectories: false) }
        let first = folders[2].appendingPathComponent("第一份")
        let second = folders[2].appendingPathComponent("第二份")
        for file in [first, second] { try Data([1]).write(to: file) }
        let windows = BrowserWindows(defaults: suite, isolated: true, left: folders[0], right: folders[1])
        defer { for host in windows.all { host.window?.close() } }
        let host = windows.create()
        try await settle(windows)
        let options = windows.options
        XCTAssertEqual(options.destination, .newTab)
        XCTAssertTrue(options.reuse)
        XCTAssertFalse(options.desktop)

        // 当前窗口的另一栏已经有目标，不另开。新目录进入右栏新标签，重复发送只更新选择。
        windows.open(FinderLocation.resolve([folders[1]]))
        try await settle(windows)
        XCTAssertTrue(host.active === host.right)
        windows.open(FinderLocation.resolve([first, second]))
        try await settle(windows)
        XCTAssertEqual(host.right.book.items.count, 2)
        XCTAssertEqual(host.active.board.selectedURLs.count, 2)
        windows.open(FinderLocation.resolve([second]))
        try await settle(windows)
        XCTAssertEqual(host.right.book.items.count, 2)
        XCTAssertEqual(host.active.board.selectedItem?.name, second.lastPathComponent)

        // 活动栏导航保留历史；第二个目录在后台页，不能把第一项选中状态覆盖掉。
        options.destination = .currentPane
        options.reuse = false
        let original = host.active.tab
        windows.open(FinderLocation.resolve([folders[3], first, second]))
        try await settle(windows)
        XCTAssertTrue(host.active.tab === original)
        XCTAssertEqual(host.active.tab.location.lastPathComponent, folders[3].lastPathComponent)
        XCTAssertEqual(host.active.tab.back.last?.lastPathComponent, folders[2].lastPathComponent)
        XCTAssertEqual(host.active.book.items.last?.selection.count, 2)
        windows.open(FinderLocation.resolve([first, second]))
        try await settle(windows)
        XCTAssertEqual(host.active.board.selectedURLs.count, 2)
        XCTAssertTrue(host.active.tab === original)

        // 当前页包含筛选时不替换它。关闭复用后，新窗口使用自己的起始页。
        host.active.filter("第一")
        windows.open(FinderLocation.resolve([folders[0]]))
        try await settle(windows)
        XCTAssertEqual(original.query, "第一")
        XCTAssertFalse(host.active.tab === original)
        options.destination = .newWindow
        windows.open(FinderLocation.resolve([folders[3]]))
        try await settle(windows)
        let other = try XCTUnwrap(windows.front)
        XCTAssertFalse(other === host)
        XCTAssertEqual(windows.all.count, 2)
        XCTAssertEqual(other.left.book.items.count, 1)
        XCTAssertEqual(other.active.tab.location.lastPathComponent, folders[3].lastPathComponent)
        other.toggleFavorite(folders[3])
        XCTAssertTrue(host.favorites.contains(folders[3]))

        // 复用优先于新窗口偏好。第二个窗口的固定页不能在关闭时被第一个窗口的保存覆盖。
        options.reuse = true
        windows.open(FinderLocation.resolve([folders[0]]))
        try await settle(windows)
        XCTAssertTrue(windows.front === host)
        XCTAssertEqual(windows.all.count, 2)
        other.left.book.togglePin(0)
        other.savePins()
        other.window?.close()
        host.savePins()
        let saved = try XCTUnwrap(suite.data(forKey: "pinnedTabs"))
        let pins = try JSONDecoder().decode([[BrowserTab.SavedPage]].self, from: saved)
        XCTAssertEqual(pins.first?.first?.location.lastPathComponent, folders[3].lastPathComponent)
        XCTAssertEqual(ExternalOpen(defaults: suite).destination, .newWindow)
    }

    @MainActor
    func testSettingsAreIndependentOfSystemAuthorization() async throws {
        _ = NSApplication.shared
        let id = "TwinlySettings-" + UUID().uuidString
        let suite = try XCTUnwrap(UserDefaults(suiteName: id))
        defer { suite.removePersistentDomain(forName: id) }
        let viewer = FileViewerChoice(defaults: suite, read: { nil }, write: { _ in
            XCTFail("开发环境不得修改系统默认值")
            return false
        })
        let integration = SystemIntegration(defaults: suite, viewer: viewer, installed: false) { _ in
            XCTFail("设置页面不能打开实际文件夹")
        }
        integration.start()
        let settings = IntegrationSettings(integration: integration)
        defer { settings.window?.close(); integration.stop() }
        XCTAssertFalse(settings.viewer.isEnabled)
        XCTAssertFalse(settings.login.isEnabled)
        XCTAssertFalse(settings.desktop.isEnabled)
        XCTAssertEqual(integration.desktopStatus, .off)
        XCTAssertTrue(settings.restoreWindows.isEnabled)
        XCTAssertEqual(settings.restoreWindows.state, .on)
        settings.restoreWindows.state = .off
        XCTAssertTrue(settings.restoreWindows.sendAction(settings.restoreWindows.action, to: settings.restoreWindows.target))
        XCTAssertFalse(ExternalOpen(defaults: suite).restoreWindows)
        settings.refresh()
        XCTAssertEqual(settings.restoreWindows.state, .off)
        settings.restoreWindows.state = .on
        XCTAssertTrue(settings.restoreWindows.sendAction(settings.restoreWindows.action, to: settings.restoreWindows.target))
        XCTAssertTrue(integration.options.restoreWindows)
        settings.destination.selectItem(at: 2)
        XCTAssertTrue(settings.destination.sendAction(settings.destination.action, to: settings.destination.target))
        XCTAssertEqual(integration.options.destination, .newWindow)
        settings.reuse.state = .off
        XCTAssertTrue(settings.reuse.sendAction(settings.reuse.action, to: settings.reuse.target))
        XCTAssertFalse(integration.options.reuse)
        integration.setDesktop(true)
        integration.setViewer(true)
        XCTAssertFalse(integration.options.desktop)
        XCTAssertEqual(integration.desktopStatus, .off)

        // 只绘制当前测试创建的设置视图，不截取桌面和其他应用。重置为默认值供检查布局。
        integration.options.destination = .newTab
        integration.options.reuse = true
        settings.refresh()
        let window = try XCTUnwrap(settings.window)
        let scroll = try XCTUnwrap(window.contentView as? NSScrollView)
        let view = try XCTUnwrap(scroll.documentView)
        view.layoutSubtreeIfNeeded()
        // 系统集成不可用时仍可选择语言。偏好只写本次测试的独立容器。
        XCTAssertEqual(settings.language.numberOfItems, TwinlyLanguage.allCases.count + 1)
        settings.language.selectItem(at: 2)
        XCTAssertTrue(settings.language.sendAction(settings.language.action, to: settings.language.target))
        settings.refresh()
        XCTAssertEqual(settings.language.indexOfSelectedItem, 2)
        settings.language.selectItem(at: 0)
        XCTAssertTrue(settings.language.sendAction(settings.language.action, to: settings.language.target))
        for control in view.subviews { XCTAssertTrue(view.bounds.contains(control.frame)) }
        XCTAssertGreaterThan(settings.restoreWindows.frame.minY, settings.login.frame.maxY)
        XCTAssertLessThan(settings.restoreWindows.frame.maxY, settings.destination.frame.minY)
        XCTAssertEqual(settings.restoreWindows.frame.maxX, settings.login.frame.maxX)
        // 模拟矮屏可用高度。滚动后仍能操作最后一个开关，再恢复完整视图供绘制。
        let size = scroll.frame.size
        window.setContentSize(NSSize(width: size.width, height: 380))
        scroll.layoutSubtreeIfNeeded()
        XCTAssertLessThan(scroll.contentSize.height, view.bounds.height)
        view.scrollToVisible(settings.reuse.frame)
        XCTAssertTrue(view.visibleRect.contains(settings.reuse.frame))
        window.setContentSize(size)
        view.scroll(.zero)
        // 比较实际控件边界，避免系统按钮样式变化时相邻点击区域相贴。
        let buttons = view.subviews.compactMap { $0 as? NSButton }
        let access = try XCTUnwrap(buttons.first { $0.title == L("允许辅助功能…") })
        let input = try XCTUnwrap(buttons.first { $0.title == L("允许输入监控…") })
        let retry = try XCTUnwrap(buttons.first { $0.title == L("重新检查") })
        let gap = input.frame.minX - access.frame.maxX
        XCTAssertGreaterThanOrEqual(gap, 10)
        XCTAssertEqual(retry.frame.minX - input.frame.maxX, gap)
        XCTAssertEqual(access.frame.width, input.frame.width)
        XCTAssertEqual(input.frame.width, retry.frame.width)
        XCTAssertEqual(access.frame.minX, view.bounds.maxX - retry.frame.maxX)
        XCTAssertEqual(retry.frame.maxX, settings.desktop.frame.maxX)
        XCTAssertEqual(retry.frame.maxX, settings.destination.frame.maxX)
        for button in [access, input, retry] {
            XCTAssertGreaterThanOrEqual(button.frame.width, button.fittingSize.width)
        }
        let bitmap = try XCTUnwrap(view.bitmapImageRepForCachingDisplay(in: view.bounds))
        view.cacheDisplay(in: view.bounds, to: bitmap)
        if let path = ProcessInfo.processInfo.environment["TWINLY_PREVIEWS"] {
            let dir = URL(fileURLWithPath: path, isDirectory: true)
            try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            let data = try XCTUnwrap(bitmap.representation(using: .png, properties: [:]))
            try data.write(to: dir.appendingPathComponent("Twinly-Integration.png"))
        }
    }
}
