import AppKit
import XCTest
@testable import Twinly

/// 专用偏好域、临时目录和模拟启动器。测试不查询已安装应用，不启动终端，不发送系统打开请求。
final class FolderApplicationsTests: XCTestCase {
    private let suite = "TwinlyFolderApplications-" + UUID().uuidString
    private var root: URL { FileManager.default.temporaryDirectory.appendingPathComponent(suite, isDirectory: true) }
    private var defaults: UserDefaults { UserDefaults(suiteName: suite)! }
    private let fm = FileManager.default

    override func setUpWithError() throws {
        try fm.createDirectory(at: root, withIntermediateDirectories: false)
    }

    override func tearDownWithError() throws {
        defaults.removePersistentDomain(forName: suite)
        try fm.removeItem(at: root)
    }

    private func app(_ id: String, _ name: String) -> FolderApplication {
        FolderApplication(id: id, name: name, url: root.appendingPathComponent(name + ".app", isDirectory: true))
    }

    @MainActor
    func testTerminalChoiceRefreshAndNoWorkWhileDrawing() async throws {
        let system = app("com.apple.Terminal", L("终端")), tabby = app("org.tabby", "Tabby")
        var installed = [system.id: system]
        var count = 0
        let apps = FolderApplications(defaults: defaults, lookup: { id in count += 1; return installed[id] })
        XCTAssertEqual(apps.terminals, [system])
        installed[tabby.id] = tabby
        apps.refresh()
        XCTAssertEqual(apps.defaultTerminal, tabby)
        let initialCount = count
        for _ in 0..<100 {
            _ = apps.showInToolbar
            _ = apps.defaultTerminal
            _ = apps.terminals
            _ = apps.favorites
        }
        XCTAssertEqual(count, initialCount)

        let changed = expectation(description: "只在可见偏好或安装状态变化时通知")
        changed.expectedFulfillmentCount = 3
        changed.assertForOverFulfill = true
        let observer = NotificationCenter.default.addObserver(forName: FolderApplications.changed,
                                                               object: apps, queue: nil) { _ in changed.fulfill() }
        defer { NotificationCenter.default.removeObserver(observer) }
        apps.defaultTerminal = tabby
        installed[tabby.id] = nil
        apps.refresh()
        apps.refresh()
        XCTAssertEqual(apps.defaultTerminal.id, tabby.id)
        XCTAssertFalse(apps.defaultTerminal.isAvailable)
        XCTAssertEqual(apps.terminals.last, system)
        apps.defaultTerminal = system
        apps.showInToolbar = false
        apps.showInToolbar = false
        installed[tabby.id] = tabby
        let reloaded = FolderApplications(defaults: defaults, lookup: { installed[$0] })
        XCTAssertEqual(reloaded.defaultTerminal, system)
        XCTAssertFalse(reloaded.showInToolbar)
        XCTAssertEqual(reloaded.terminals, [system, tabby])
        await fulfillment(of: [changed], timeout: 1)
    }

    @MainActor
    func testMissingOrMismatchedTerminalDoesNotUseDefaultFileViewer() async throws {
        let wrong = app("test.other", "Tabby")
        let apps = FolderApplications(defaults: defaults, lookup: { _ in wrong }) { _, _, _ in
            XCTFail("没有匹配的终端，不能执行任何应用")
        }
        XCTAssertFalse(apps.defaultTerminal.isAvailable)
        XCTAssertTrue(apps.favorites.isEmpty)
        var message: String?
        apps.open(root, with: apps.defaultTerminal) { message = $0 }
        XCTAssertEqual(message, L("找不到「{0}」，请在外部应用设置中重新选择。", L("终端")))
    }

    @MainActor
    func testFavoritesAreIndependentOfTerminalAndSurviveRefresh() async throws {
        let code = app("com.microsoft.VSCode", "Visual Studio Code")
        let cursor = app("com.todesktop.230313mzl4w4u92", "Cursor")
        let custom = app("test.folder.editor", "工作区")
        let tabby = app("org.tabby", "Tabby")
        let twinly = app(FileViewerChoice.bundleID, "Twinly")
        var installed = [code.id: code, cursor.id: cursor, custom.id: custom, tabby.id: tabby]
        let apps = FolderApplications(defaults: defaults, lookup: { installed[$0] })
        XCTAssertEqual(apps.favorites, [code, cursor])
        apps.removeFavorite(code)
        apps.addFavorite(custom)
        apps.addFavorite(custom)
        apps.addFavorite(tabby)
        apps.addFavorite(twinly)
        apps.defaultTerminal = custom
        XCTAssertEqual(apps.defaultTerminal, tabby)
        XCTAssertEqual(apps.favorites, [cursor, custom])
        installed[custom.id] = nil
        let restored = FolderApplications(defaults: defaults, lookup: { installed[$0] })
        XCTAssertEqual(restored.favorites.map(\.name), [cursor.name, custom.name])
        XCTAssertNil(restored.favorites.last?.url)
        let moved = app(custom.id, "已移动")
        installed[custom.id] = moved
        restored.refresh()
        XCTAssertEqual(restored.favorites, [cursor, moved])
        restored.removeFavorite(custom)
        restored.removeFavorite(cursor)
        XCTAssertEqual(FolderApplications(defaults: defaults, lookup: { installed[$0] }).favorites, [])
    }

    @MainActor
    func testOpenOnlyAccessibleDirectoryAndNeverFallback() async throws {
        let tabby = app("org.tabby", "Tabby"), editor = app("test.editor", "示例")
        let system = app("com.apple.Terminal", L("终端"))
        let folder = root.appendingPathComponent("中文 空格 # $() ' & % {0}", isDirectory: true)
        let alias = root.appendingPathComponent("链接", isDirectory: true)
        let script = root.appendingPathComponent("文件.command")
        let package = root.appendingPathComponent("文档.app", isDirectory: true)
        try fm.createDirectory(at: folder, withIntermediateDirectories: false,
                               attributes: [.posixPermissions: 0o555])
        try fm.createDirectory(at: package, withIntermediateDirectories: false)
        try fm.createSymbolicLink(at: alias, withDestinationURL: folder)
        try Data().write(to: script)
        let fakeDirectory = root.appendingPathComponent("伪装的文件夹", isDirectory: true)
        try fm.createSymbolicLink(at: fakeDirectory, withDestinationURL: script)
        var received = [(FolderApplication, URL)]()
        var failed = [String]()
        var sent: XCTestExpectation?
        let apps = FolderApplications(defaults: defaults, lookup: { $0 == tabby.id ? tabby : nil }) { app, target, failure in
            received.append((app, target))
            if app == editor { failure("模拟启动失败") }
            else { sent?.fulfill() }
        }
        func open(_ location: URL, _ client: FolderApplication) async {
            let done = expectation(description: "收到启动请求或明确失败")
            sent = done
            apps.open(location, with: client) { failed.append($0); done.fulfill() }
            await fulfillment(of: [done], timeout: 3)
        }
        await open(folder, tabby)
        await open(alias, system)
        await open(folder, editor)
        XCTAssertEqual(received.map(\.0), [tabby, system, editor])
        XCTAssertEqual(received.map(\.1.path), [folder.path, alias.path, folder.path])
        XCTAssertEqual(failed, ["模拟启动失败"])
        XCTAssertEqual(apps.defaultTerminal, tabby)
        await open(script, tabby)
        await open(fakeDirectory, tabby)
        await open(package, tabby)
        await open(root.appendingPathComponent("已删除"), system)
        await open(try XCTUnwrap(URL(string: "https://example.invalid/")), tabby)
        await open(folder, app(FileViewerChoice.bundleID, "Twinly"))
        await open(folder, FolderApplication(id: tabby.id, name: tabby.name, url: nil))
        XCTAssertEqual(failed.count, 8)
        XCTAssertEqual(received.count, 3)
        XCTAssertTrue(try Data(contentsOf: script).isEmpty)
    }

    /// 伪包中的占位文件只有执行位，不含程序；仅检查创建出的 Process 对象，绝不运行。
    private func makeBundle(name: String, id: String, executable: String, type: String = "APPL") throws -> URL {
        let url = root.appendingPathComponent(name + ".app", isDirectory: true)
        let contents = url.appendingPathComponent("Contents", isDirectory: true)
        let folder = contents.appendingPathComponent("MacOS", isDirectory: true)
        try fm.createDirectory(at: folder, withIntermediateDirectories: true)
        let info = ["CFBundleIdentifier": id, "CFBundleExecutable": executable,
                    "CFBundleName": name, "CFBundlePackageType": type]
        try PropertyListSerialization.data(fromPropertyList: info, format: .xml, options: 0)
            .write(to: contents.appendingPathComponent("Info.plist"))
        let binary = folder.appendingPathComponent(executable)
        try Data().write(to: binary)
        try fm.setAttributes([.posixPermissions: 0o700], ofItemAtPath: binary.path)
        return url
    }

    func testFinderIsTheOnlyFolderHandlerWithSpecialPackageType() throws {
        let finder = try makeBundle(name: "Finder", id: "com.apple.finder", executable: "Finder", type: "FNDR")
        let invalid = try makeBundle(name: "另一个应用", id: "test.other", executable: "Other", type: "FNDR")
        XCTAssertEqual(FolderApplication.read(finder)?.id, "com.apple.finder")
        XCTAssertNil(FolderApplication.read(invalid))
    }

    @MainActor
    func testTabbyPassesOneLiteralArgumentAndRequiresMatchingBundle() async throws {
        let folder = root.appendingPathComponent("空格 ' \" $() & % # \n --run", isDirectory: true)
        try fm.createDirectory(at: folder, withIntermediateDirectories: false)
        let url = try makeBundle(name: "改过名的应用", id: "org.tabby", executable: "Tabby")
        let other = try makeBundle(name: "Tabby", id: "test.editor", executable: "Tabby")
        let invalid = try makeBundle(name: "别的程序", id: "org.tabby", executable: "Other")
        XCTAssertEqual(FolderApplication.read(url)?.name, "Tabby")
        let binary = url.resolvingSymlinksInPath().appendingPathComponent("Contents/MacOS/Tabby")
        let process = FolderApplications.tabbyProcess(executable: binary, folder: folder)
        XCTAssertEqual(process.executableURL?.path, binary.path)
        XCTAssertEqual(process.arguments, ["open", folder.path])
        XCTAssertFalse(process.isRunning)
        for name in ["项目", "项目\\", "项目\\\\", "项\\目"] {
            let target = root.appendingPathComponent(name, isDirectory: true)
            try fm.createDirectory(at: target, withIntermediateDirectories: false)
            let arguments = try XCTUnwrap(FolderApplications.tabbyProcess(executable: binary, folder: target).arguments)
            XCTAssertEqual(arguments.count, 2)
            var received = try XCTUnwrap(arguments.last)
            if received.hasSuffix("\\") { received.removeLast() }
            XCTAssertEqual(received, target.path)
        }
        XCTAssertNil(FolderApplications.verifiedTabbyExecutable(at: other))
        // 即使标识、文件名和文件结构都与正式应用一致，未签名的包也不能作为 Tabby 启动。
        XCTAssertNil(FolderApplications.verifiedTabbyExecutable(at: url))
        let fake = try XCTUnwrap(FolderApplication.read(url))
        let apps = FolderApplications(defaults: defaults, lookup: { $0 == fake.id ? fake : nil })
        let refused = expectation(description: "启动入口拒绝未签名的假应用")
        apps.open(folder, with: fake) { message in
            XCTAssertTrue(Thread.isMainThread)
            XCTAssertEqual(message, L("无法验证 Tabby，请安装官方版本或改用其他终端。"))
            refused.fulfill()
        }
        await fulfillment(of: [refused], timeout: 3)
        XCTAssertNil(FolderApplications.verifiedTabbyExecutable(at: invalid))

        // 原位置发生替换，已有对象和偏好都不能把别的应用当成 Tabby 运行。
        let executable = try XCTUnwrap(process.executableURL)
        try fm.removeItem(at: executable)
        try fm.createSymbolicLink(at: executable, withDestinationURL: other.appendingPathComponent("Contents/MacOS/Tabby"))
        XCTAssertNil(FolderApplications.verifiedTabbyExecutable(at: url))
    }
}
