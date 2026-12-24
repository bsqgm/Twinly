import AppKit
import XCTest
@testable import Twinly

/// 双击测试只传入值，不向系统发送事件。偏好写入使用随机测试域，文件查看器用内存变量模拟。
final class SystemIntegrationTests: XCTestCase {
    private let point = CGPoint(x: 130, y: 246)

    @MainActor
    private final class Monitor: DesktopMonitoring {
        var accessibilityAllowed = false
        var finderPID: pid_t?
        var disabled: (() -> Void)?
        var canConnect = true
        var attempts = [pid_t]()
        var connected: pid_t?

        func start(pid: pid_t) -> Bool {
            attempts.append(pid)
            connected = canConnect ? pid : nil
            return canConnect
        }

        func stop() { connected = nil }
    }

    @MainActor
    func testDesktopPermissionAndConnectionAreCheckedSeparately() async throws {
        let id = "TwinlyDesktop-" + UUID().uuidString
        let suite = try XCTUnwrap(UserDefaults(suiteName: id))
        defer { suite.removePersistentDomain(forName: id) }
        let monitor = Monitor()
        let integration = SystemIntegration(defaults: suite, installed: true, monitor: monitor) { _ in
            XCTFail("检查授权不能打开文件夹")
        }
        defer { integration.stop() }
        integration.start()
        XCTAssertEqual(integration.desktopStatus, .off)
        // 更新后开关保留，但当前进程尚未获准，不能安装事件过滤器。
        integration.options.desktop = true
        monitor.finderPID = 12
        integration.refresh()
        XCTAssertEqual(integration.desktopStatus, .permission)
        XCTAssertTrue(monitor.attempts.isEmpty)
        monitor.accessibilityAllowed = true
        monitor.finderPID = nil
        integration.workspaceChanged(NSWorkspace.didDeactivateApplicationNotification, bundleID: "com.apple.finder")
        XCTAssertEqual(integration.desktopStatus, .permission)
        integration.workspaceChanged(NSWorkspace.didDeactivateApplicationNotification, bundleID: "com.apple.systempreferences")
        XCTAssertEqual(integration.desktopStatus, .waiting)
        monitor.finderPID = 23
        monitor.canConnect = false
        integration.workspaceChanged(NSWorkspace.didLaunchApplicationNotification, bundleID: "com.apple.finder")
        XCTAssertEqual(integration.desktopStatus, .unavailable)
        monitor.canConnect = true
        integration.refresh()
        XCTAssertEqual(integration.desktopStatus, .active)
        XCTAssertEqual(monitor.connected, 23)
        // 已获准的过滤器被停用后，应重新核对实际 PID 和授权，不沿用旧的连接状态。
        monitor.finderPID = 34
        monitor.disabled?()
        XCTAssertEqual(monitor.connected, 34)
        monitor.accessibilityAllowed = false
        integration.workspaceChanged(NSWorkspace.didTerminateApplicationNotification, bundleID: "com.apple.systempreferences")
        XCTAssertEqual(integration.desktopStatus, .permission)
        XCTAssertNil(monitor.connected)
        XCTAssertTrue(integration.options.desktop)
        integration.setDesktop(false)
        monitor.accessibilityAllowed = true
        integration.workspaceChanged(NSWorkspace.didDeactivateApplicationNotification, bundleID: "com.apple.systempreferences")
        XCTAssertEqual(integration.desktopStatus, .off)
        XCTAssertEqual(monitor.attempts, [23, 23, 34])
    }

    @MainActor
    func testDesktopRecoveryAndPermissionControls() async throws {
        _ = NSApplication.shared
        let id = "TwinlyPermissionPanel-" + UUID().uuidString
        let suite = try XCTUnwrap(UserDefaults(suiteName: id))
        defer { suite.removePersistentDomain(forName: id) }
        let monitor = Monitor()
        monitor.finderPID = 12
        let viewer = FileViewerChoice(defaults: suite, read: { nil }, write: { _ in
            XCTFail("桌面双击不能改动默认查看器")
            return false
        })
        let integration = SystemIntegration(defaults: suite, viewer: viewer, installed: true, monitor: monitor) { _ in
            XCTFail("不能打开实际目录")
        }
        let settings = IntegrationSettings(integration: integration)
        defer { settings.window?.close(); integration.stop() }
        let window = try XCTUnwrap(settings.window)
        let scroll = try XCTUnwrap(window.contentView as? NSScrollView)
        let view = try XCTUnwrap(scroll.documentView)
        let buttons = view.subviews.compactMap { $0 as? NSButton }
        let allow = try XCTUnwrap(buttons.first { $0.title == L("允许辅助功能…") })
        let retry = try XCTUnwrap(buttons.first { $0.title == L("重新检查") })
        let note = try XCTUnwrap(view.subviews.compactMap { $0 as? NSTextField }.first {
            $0.stringValue == L("需要辅助功能权限。仅处理 Finder 的鼠标左键，不读取键盘输入。")
        })
        XCTAssertFalse(allow.isEnabled)
        XCTAssertFalse(retry.isEnabled)
        XCTAssertLessThanOrEqual(note.frame.maxY, allow.frame.minY)
        integration.setDesktop(true)
        XCTAssertTrue(allow.isEnabled)
        XCTAssertTrue(retry.isEnabled)
        XCTAssertEqual(note.stringValue, L("等待辅助功能授权。桌面文件夹仍由 Finder 打开。若系统已允许，请点“重新检查”。"))
        XCTAssertTrue(retry.sendAction(retry.action, to: retry.target))
        XCTAssertTrue(note.stringValue.contains("Twinly.app"))
        XCTAssertTrue(monitor.attempts.isEmpty)
        // 只渲染这个测试窗口。深浅色均核对提示与两枚按钮的布局，不截取用户桌面。
        for (appearance, name) in [(NSAppearance.Name.aqua, "Twinly-Integration"), (.darkAqua, "Twinly-Integration-Dark")] {
            window.appearance = NSAppearance(named: appearance)
            view.layoutSubtreeIfNeeded()
            XCTAssertEqual(settings.desktop.state, .on)
            XCTAssertGreaterThanOrEqual(retry.frame.minX - allow.frame.maxX, 10)
            if let path = ProcessInfo.processInfo.environment["TWINLY_PREVIEWS"] {
                let dir = URL(fileURLWithPath: path, isDirectory: true)
                try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
                let bitmap = try XCTUnwrap(view.bitmapImageRepForCachingDisplay(in: view.bounds))
                view.cacheDisplay(in: view.bounds, to: bitmap)
                let data = try XCTUnwrap(bitmap.representation(using: .png, properties: [:]))
                try data.write(to: dir.appendingPathComponent(name + ".png"))
            }
        }
        monitor.accessibilityAllowed = true
        XCTAssertTrue(retry.sendAction(retry.action, to: retry.target))
        XCTAssertEqual(integration.desktopStatus, .active)
        XCTAssertFalse(allow.isEnabled)
        XCTAssertEqual(allow.title, L("辅助功能已允许"))
        XCTAssertFalse(note.stringValue.contains("Twinly.app"))
        monitor.accessibilityAllowed = false
        integration.refresh()
        XCTAssertTrue(allow.isEnabled)
        XCTAssertFalse(note.stringValue.contains("Twinly.app"))
    }

    func testDesktopDoubleClickIsAcceptedOnlyOnceAndAfterRelease() {
        let folder = FileManager.default.temporaryDirectory
        var click = DesktopClick()
        let down = click.handle(.down, count: 1, point: point, window: 8, time: 0, interval: 0.5, modified: false)
        XCTAssertEqual(down, .inspect(click.generation))
        let token = click.generation
        XCTAssertEqual(click.handle(.up, count: 1, point: point, window: 8, time: 0.06, interval: 0.5, modified: false), .pass)
        click.identified(folder, for: token)
        XCTAssertEqual(click.handle(.down, count: 2, point: point, window: 8, time: 0.2, interval: 0.5, modified: false), .single)
        XCTAssertEqual(click.handle(.up, count: 2, point: point, window: 8, time: 0.26, interval: 0.5, modified: false), .open(folder))
        XCTAssertEqual(click.handle(.up, count: 2, point: point, window: 8, time: 0.3, interval: 0.5, modified: false), .pass)
    }

    func testUncertainClicksKeepNativeBehavior() {
        let folder = FileManager.default.temporaryDirectory
        var click = DesktopClick()
        func event(_ phase: DesktopClick.Phase, _ count: Int64, _ time: TimeInterval,
                   window: Int64 = 8, offset: CGFloat = 0, modified: Bool = false) -> DesktopClick.Response {
            let location = CGPoint(x: point.x + offset, y: point.y)
            return click.handle(phase, count: count, point: location, window: window, time: time, interval: 0.5, modified: modified)
        }
        func prepare() {
            _ = event(.down, 1, 0)
            click.identified(folder, for: click.generation)
            _ = event(.up, 1, 0.06)
        }
        prepare()
        XCTAssertEqual(event(.down, 2, 0.2, window: 9), .pass)
        prepare()
        XCTAssertEqual(event(.down, 2, 0.2, offset: 12), .pass)
        prepare()
        XCTAssertEqual(event(.down, 2, 0.2, modified: true), .pass)
        prepare()
        XCTAssertEqual(event(.down, 2, 0.9), .pass)
        prepare()
        XCTAssertEqual(event(.down, 3, 0.3), .pass)
        prepare()
        XCTAssertEqual(event(.drag, 1, 0.1), .pass)
        XCTAssertEqual(event(.down, 2, 0.25), .pass)
        prepare()
        XCTAssertEqual(event(.down, 2, 0.2), .single)
        XCTAssertEqual(event(.drag, 2, 0.21), .single)
        XCTAssertEqual(event(.up, 2, 0.3), .pass)
        prepare()
        let stale = click.generation
        _ = event(.down, 1, 0)
        _ = event(.up, 1, 0.1)
        click.identified(folder, for: stale)
        XCTAssertEqual(event(.down, 2, 0.2), .pass)
        click.identified(folder, for: click.generation)
        XCTAssertEqual(event(.up, 2, 0.3), .pass)
        XCTAssertEqual(event(.down, 1, 0.5, modified: true), .pass)
    }

    func testDesktopAcceptsOnlyDirectRealFolders() throws {
        let fm = FileManager.default
        let desk = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        let folder = desk.appendingPathComponent("项目 甲", isDirectory: true)
        let nested = folder.appendingPathComponent("内部", isDirectory: true)
        let alias = desk.appendingPathComponent("链接", isDirectory: true)
        let bundle = desk.appendingPathComponent("预览.app", isDirectory: true)
        let file = desk.appendingPathComponent("项目.txt")
        try fm.createDirectory(at: desk, withIntermediateDirectories: false)
        defer { try? fm.removeItem(at: desk) }
        try fm.createDirectory(at: nested, withIntermediateDirectories: true)
        try fm.createDirectory(at: bundle, withIntermediateDirectories: false)
        try fm.createSymbolicLink(at: alias, withDestinationURL: folder)
        try Data([7]).write(to: file)
        XCTAssertEqual(DesktopFolder.validate(folder, desktop: desk)?.path, folder.standardizedFileURL.path)
        let remote = try XCTUnwrap(URL(string: "file://not-local.invalid/Desktop/folder"))
        for item in [desk, nested, alias, file, bundle, remote, desk.appendingPathComponent("消失")] {
            XCTAssertNil(DesktopFolder.validate(item, desktop: desk), item.lastPathComponent)
        }
    }

    func testRestoreViewerDoesNotOverwriteANewerChoice() throws {
        let id = "TwinlyViewer-" + UUID().uuidString
        let suite = try XCTUnwrap(UserDefaults(suiteName: id))
        defer { suite.removePersistentDomain(forName: id) }
        var value: String? = "example.previous"
        var writable = true
        let viewer = FileViewerChoice(defaults: suite, read: { value }, write: {
            guard writable else { return false }
            value = $0
            return true
        })
        XCTAssertTrue(viewer.setEnabled(true))
        XCTAssertTrue(viewer.setEnabled(true))
        XCTAssertEqual(value, FileViewerChoice.bundleID)
        writable = false
        XCTAssertFalse(viewer.setEnabled(false))
        writable = true
        XCTAssertTrue(viewer.setEnabled(false))
        XCTAssertEqual(value, "example.previous")
        value = nil
        XCTAssertTrue(viewer.setEnabled(true))
        XCTAssertTrue(viewer.setEnabled(false))
        XCTAssertNil(value)
        XCTAssertTrue(viewer.setEnabled(true))
        value = "example.someone-else"
        XCTAssertTrue(viewer.setEnabled(false))
        XCTAssertEqual(value, "example.someone-else")
    }

    @MainActor
    func testRevealEventDecodesFileListAndSelectsFoldersWithoutEntering() async throws {
        _ = NSApplication.shared
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        let folder = root.appendingPathComponent("交付 1", isDirectory: true)
        let file = root.appendingPathComponent(".说明")
        try fm.createDirectory(at: root, withIntermediateDirectories: false)
        defer { try? fm.removeItem(at: root) }
        try fm.createDirectory(at: folder, withIntermediateDirectories: false)
        try Data([1]).write(to: file)
        let list = NSAppleEventDescriptor.list()
        XCTAssertTrue(TwinlyApp.revealURLs(list).isEmpty)
        let first = NSAppleEventDescriptor(fileURL: folder)
        XCTAssertEqual(TwinlyApp.revealURLs(first).first?.path, folder.path)
        list.insert(first, at: 1)
        list.insert(NSAppleEventDescriptor(string: folder.path), at: 2)
        list.insert(NSAppleEventDescriptor(fileURL: file), at: 3)
        let urls = TwinlyApp.revealURLs(list)
        XCTAssertEqual(urls.map(\.path), [folder.path, file.path])
        let result = FinderLocation.resolve(urls, reveal: true)
        XCTAssertEqual(result.count, 1)
        XCTAssertEqual(result.first?.folder.path, root.standardizedFileURL.path)
        XCTAssertEqual(result.first?.selection.count, 2)
        XCTAssertEqual(result.first?.needsHidden, true)
        XCTAssertEqual(FinderLocation.resolve([folder]).first?.folder.path, folder.standardizedFileURL.path)
    }
}
