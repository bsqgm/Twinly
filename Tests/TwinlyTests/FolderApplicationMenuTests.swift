import AppKit
import XCTest
@testable import Twinly

/// 只向隔离窗口发送事件，记录实际传到启动边界的应用和目录。不启动用户的终端或编辑器。
final class FolderApplicationMenuTests: XCTestCase {
    @MainActor
    private final class Requests {
        var items = [(String, String)]()

        func expect(_ app: String, _ folder: URL, file: StaticString = #filePath, line: UInt = #line) async throws {
            for _ in 0..<100 where items.isEmpty { try await Task.sleep(nanoseconds: 10_000_000) }
            XCTAssertEqual(items.map(\.0), [app], file: file, line: line)
            XCTAssertEqual(items.map(\.1), [folder.path], file: file, line: line)
            items.removeAll()
        }
    }

    @MainActor
    private func withWindow(_ body: @MainActor (TwinlyWindow, BrowserWindows, URL, Requests) async throws -> Void) async throws {
        _ = NSApplication.shared
        let id = "TwinlyFolderMenu-" + UUID().uuidString
        let suite = try XCTUnwrap(UserDefaults(suiteName: id))
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent(id, isDirectory: true)
        let left = root.appendingPathComponent("设计 项目", isDirectory: true)
        let child = left.appendingPathComponent("交付 '$ {1}", isDirectory: true)
        let right = root.appendingPathComponent("文稿", isDirectory: true)
        try fm.createDirectory(at: child, withIntermediateDirectories: true)
        defer {
            suite.removePersistentDomain(forName: id)
            try? fm.removeItem(at: root)
        }
        try fm.createDirectory(at: right, withIntermediateDirectories: true)
        try Data().write(to: child.appendingPathComponent("脚本.command"))
        let requests = Requests()
        let names = [FolderApplication.tabbyID: "Tabby", FolderApplication.terminalID: L("终端"),
                     "com.microsoft.VSCode": "Visual Studio Code", "com.todesktop.230313mzl4w4u92": "Cursor"]
        let apps = FolderApplications(defaults: suite, lookup: { id in
            guard let name = names[id] else { return nil }
            return FolderApplication(id: id, name: name, url: root.appendingPathComponent(name + ".app", isDirectory: true))
        }, launch: { app, folder, _ in requests.items.append((app.id, folder.path)) })
        let browsers = BrowserWindows(defaults: suite, isolated: true, left: left, right: right, folderApps: apps)
        let host = browsers.create()
        defer { for browser in browsers.all { browser.window?.close() } }
        for _ in 0..<200 where host.left.reading || host.right.reading { try await Task.sleep(nanoseconds: 10_000_000) }
        host.root.layoutSubtreeIfNeeded()
        try await body(host, browsers, child, requests)
    }

    @MainActor
    private func key(_ window: NSWindow, flags: NSEvent.ModifierFlags = [.option, .command], repeatKey: Bool = false) throws -> NSEvent {
        try XCTUnwrap(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: flags, timestamp: 0,
                                      windowNumber: window.windowNumber, context: nil, characters: "t",
                                      charactersIgnoringModifiers: "t", isARepeat: repeatKey, keyCode: 17))
    }

    @MainActor
    private func choose(_ title: String, in menu: NSMenu) throws {
        let item = try XCTUnwrap(menu.item(withTitle: title))
        XCTAssertTrue(item.isEnabled)
        menu.performActionForItem(at: menu.index(of: item))
    }

    @MainActor
    func testToolbarShortcutAndTemporaryChoiceFollowTheActivePane() async throws {
        try await withWindow { host, _, child, requests in
            let window = try XCTUnwrap(host.window)
            let bar = host.root.bar, left = host.left.tab.location, right = host.right.tab.location
            host.activate(host.left)
            host.left.board.select(0)
            XCTAssertEqual(host.left.board.selectedItem?.url.path, child.path)
            XCTAssertTrue(bar.terminal.toolTip?.contains(left.lastPathComponent) == true)
            bar.terminal.invoke?()
            try await requests.expect(FolderApplication.tabbyID, left)
            let choices = try XCTUnwrap(bar.chooseApp.menuForClick?())
            XCTAssertEqual(choices.item(withTitle: "Tabby")?.state, .on)
            host.activate(host.right)
            // 菜单已展开时切换焦点，也不能把请求改送到另一栏。
            try choose("Visual Studio Code", in: choices)
            try await requests.expect("com.microsoft.VSCode", left)
            XCTAssertTrue(bar.terminal.toolTip?.contains(right.lastPathComponent) == true)
            XCTAssertTrue(host.route(try key(window)))
            try await requests.expect(FolderApplication.tabbyID, right)
            XCTAssertTrue(host.route(try key(window, repeatKey: true)))
            window.makeFirstResponder(bar.search)
            XCTAssertTrue(window.firstResponder is NSTextView)
            XCTAssertFalse(host.route(try key(window)))
            try await Task.sleep(nanoseconds: 50_000_000)
            XCTAssertTrue(requests.items.isEmpty)
        }
    }

    @MainActor
    func testContextTargetsAreIndependentOfSelectionAndSearchRoot() async throws {
        try await withWindow { host, _, child, requests in
            let folder = host.left.tab.location
            let terminal = host.folderApps.defaultTerminal
            let direct = terminal.openTitle(containing: false)
            let parent = terminal.openTitle(containing: true)
            let file = child.appendingPathComponent("脚本.command")
            host.activate(host.left)
            for menu in [host.itemMenu([child], in: folder), host.locationMenu(child, favorite: true),
                         host.locationMenu(child), host.itemMenu([], in: child)] {
                XCTAssertEqual(menu.item(withTitle: direct)?.keyEquivalent, "")
                try choose(direct, in: menu)
                try await requests.expect(terminal.id, child)
            }
            XCTAssertNil(host.itemMenu([child, file], in: folder).item(withTitle: direct))
            host.left.tab.filter.deep = true
            XCTAssertEqual(host.optionsMenu().item(withTitle: direct)?.keyEquivalent, "t")
            let result = host.itemMenu([file], in: folder)
            XCTAssertNil(result.item(withTitle: direct))
            try choose(parent, in: result)
            try await requests.expect(terminal.id, child)
            let others = try XCTUnwrap(result.item(withTitle: L("用其他应用打开所在文件夹"))?.submenu)
            XCTAssertNil(others.item(withTitle: terminal.name))
            try choose(L("终端"), in: others)
            try await requests.expect(FolderApplication.terminalID, child)
            host.performShortcut(.terminal)
            try await requests.expect(terminal.id, folder)
        }
    }

    @MainActor
    func testCollectionsNeverReuseThePreviousDirectory() async throws {
        try await withWindow { host, _, child, requests in
            host.activate(host.left)
            let pane = host.left, bar = host.root.bar, tabs = pane.tabs, folder = pane.tab.location
            let direct = host.folderApps.defaultTerminal.openTitle(containing: false)
            let main = TwinlyApp().makeMenu(host)
            let file = try XCTUnwrap(main.items.compactMap(\.submenu).first { $0.title == L("文件") })
            let command = try XCTUnwrap(file.item(withTitle: L("在终端中打开当前文件夹")))
            file.delegate?.menuNeedsUpdate?(file)
            XCTAssertTrue(command.isEnabled)
            XCTAssertEqual(command.toolTip, folder.path)
            XCTAssertEqual(command.keyEquivalent, "t")
            try choose(command.title, in: file)
            try await requests.expect(FolderApplication.tabbyID, folder)
            @MainActor func tabMenu() throws -> NSMenu {
                let rect = try XCTUnwrap(tabs.nameSlot(for: pane.tab)).rect
                let point = tabs.convert(NSPoint(x: rect.minX + 3, y: rect.midY), to: nil)
                let event = try XCTUnwrap(NSEvent.mouseEvent(with: .rightMouseDown, location: point, modifierFlags: [],
                    timestamp: 0, windowNumber: tabs.window?.windowNumber ?? 0, context: nil, eventNumber: 0, clickCount: 1, pressure: 1))
                return try XCTUnwrap(tabs.menu(for: event))
            }
            try choose(direct, in: tabMenu())
            try await requests.expect(FolderApplication.tabbyID, folder)
            for scope in [CollectionScope.recent, .color(3), .trash] {
                pane.tab.scope = scope
                host.updateChrome()
                host.root.layoutSubtreeIfNeeded()
                XCTAssertNil(pane.tab.currentFolder)
                XCTAssertFalse(bar.terminal.isEnabled)
                XCTAssertFalse(bar.chooseApp.isEnabled)
                file.delegate?.menuNeedsUpdate?(file)
                XCTAssertFalse(command.isEnabled)
                XCTAssertNil(command.toolTip)
                XCTAssertFalse(host.historyMenu().items.contains { $0.state == .on })
                XCTAssertNil(host.optionsMenu().item(withTitle: direct))
                XCTAssertNil(host.itemMenu([], in: folder).item(withTitle: direct))
                let menu = try tabMenu()
                XCTAssertNil(menu.item(withTitle: direct))
                XCTAssertNil(menu.item(withTitle: L("复制路径")))
                XCTAssertEqual(host.itemMenu([child], in: folder).item(withTitle: direct) != nil, scope != .trash)
                host.performShortcut(.terminal)
            }
            try await Task.sleep(nanoseconds: 50_000_000)
            XCTAssertTrue(requests.items.isEmpty)
            pane.tab.scope = nil
            file.delegate?.menuNeedsUpdate?(file)
            XCTAssertTrue(command.isEnabled)
        }
    }

    @MainActor
    func testExternalSettingsUpdateAllWindowsAndEditTheSharedShortcut() async throws {
        try await withWindow { host, browsers, _, requests in
            let other = browsers.create()
            let integration = SystemIntegration(defaults: browsers.options.defaults, installed: false) { _ in XCTFail() }
            let settings = IntegrationSettings(integration: integration, folderApps: browsers.folderApps, shortcuts: browsers.shortcuts)
            let window = try XCTUnwrap(settings.window)
            defer { window.close() }
            settings.sections.selectedSegment = IntegrationSettings.Page.external.rawValue
            XCTAssertTrue(settings.sections.sendAction(settings.sections.action, to: settings.sections.target))
            let view = settings.external
            XCTAssertTrue(view.window === window)
            XCTAssertEqual(view.terminal.titleOfSelectedItem, "Tabby")
            XCTAssertEqual(view.key.title, "⌥⌘T")
            if let path = ProcessInfo.processInfo.environment["TWINLY_PREVIEWS"] {
                let dir = URL(fileURLWithPath: path, isDirectory: true)
                try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
                for (theme, name) in [(NSAppearance.Name.aqua, "Twinly-External"), (.darkAqua, "Twinly-External-Dark")] {
                    window.appearance = NSAppearance(named: theme)
                    view.layoutSubtreeIfNeeded()
                    let bitmap = try XCTUnwrap(view.bitmapImageRepForCachingDisplay(in: view.bounds))
                    view.cacheDisplay(in: view.bounds, to: bitmap)
                    let data = try XCTUnwrap(bitmap.representation(using: .png, properties: [:]))
                    try data.write(to: dir.appendingPathComponent(name + ".png"))
                }
            }
            view.terminal.selectItem(withTitle: L("终端"))
            XCTAssertTrue(view.terminal.sendAction(view.terminal.action, to: view.terminal.target))
            XCTAssertEqual(browsers.folderApps.defaultTerminal.id, FolderApplication.terminalID)
            view.toolbar.state = .off
            XCTAssertTrue(view.toolbar.sendAction(view.toolbar.action, to: view.toolbar.target))
            for browser in [host, other] {
                browser.root.layoutSubtreeIfNeeded()
                XCTAssertTrue(browser.root.bar.terminal.isHidden)
                XCTAssertTrue(browser.root.bar.chooseApp.isHidden)
                XCTAssertFalse(browser.root.bar.terminal.toolTip?.contains("Tabby") == true)
                XCTAssertNotNil(browser.optionsMenu().item(withTitle: L("在终端中打开")))
            }
            let command = try XCTUnwrap(host.optionsMenu().item(withTitle: L("在终端中打开")))
            view.key.performClick(nil)
            let sheet = try XCTUnwrap(window.attachedSheet as? ShortcutGuide)
            let editor = try XCTUnwrap(sheet.editor)
            XCTAssertEqual(editor.action, .terminal)
            XCTAssertEqual(editor.frame, sheet.contentView?.bounds)
            editor.record(try key(sheet, flags: [.command]))
            XCTAssertNotNil(editor.issue)
            editor.record(try key(sheet, flags: [.control, .command]))
            XCTAssertNil(editor.issue)
            editor.commit()
            XCTAssertNil(sheet.editor)
            XCTAssertEqual(view.key.title, "⌃⌘T")
            XCTAssertEqual(command.keyEquivalentModifierMask, [.control, .command])
            XCTAssertTrue(other.root.bar.terminal.toolTip?.contains(view.key.title) == true)
            let browserWindow = try XCTUnwrap(host.window)
            XCTAssertFalse(host.route(try key(browserWindow)))
            XCTAssertTrue(host.route(try key(browserWindow, flags: [.control, .command])))
            try await requests.expect(FolderApplication.terminalID, host.active.tab.location)
        }
    }

    @MainActor
    func testPreviousShortcutWinsAndTerminalIsSearchable() throws {
        let id = "TwinlyTerminalShortcut-" + UUID().uuidString
        let suite = try XCTUnwrap(UserDefaults(suiteName: id))
        defer { suite.removePersistentDomain(forName: id) }
        let chord = ["⌥", "⌘", "T"]
        suite.set(["rename": chord], forKey: "customShortcuts.v1")
        let shortcuts = ShortcutSettings(suite)
        XCTAssertEqual(shortcuts.keys(for: .rename), chord)
        XCTAssertTrue(shortcuts.keys(for: .terminal).isEmpty)
        XCTAssertFalse(shortcuts.set(chord, for: .terminal))
        shortcuts.resetAll()
        XCTAssertEqual(shortcuts.keys(for: .terminal), chord)
        for query in ["tabby", "Terminal", "cmd+option+t"] {
            XCTAssertEqual(Shortcut.results(in: .common, query: query).map(\.action), [.terminal])
        }
    }
}
