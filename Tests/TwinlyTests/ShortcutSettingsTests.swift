import AppKit
import XCTest
@testable import Twinly

/// 快捷键用应用内部创建的事件验证，不向系统或用户当前窗口发送按键。
final class ShortcutSettingsTests: XCTestCase {
    @MainActor
    private func key(_ code: UInt16, _ characters: String, _ flags: NSEvent.ModifierFlags = [],
                     in window: NSWindow? = nil) throws -> NSEvent {
        try XCTUnwrap(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: flags,
                                     timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window?.windowNumber ?? 0,
                                     context: nil, characters: characters, charactersIgnoringModifiers: characters,
                                     isARepeat: false, keyCode: code))
    }

    @MainActor
    func testConflictsPersistenceAndReset() async throws {
        _ = NSApplication.shared
        let id = "TwinlyKeys-" + UUID().uuidString
        let prefs = try XCTUnwrap(UserDefaults(suiteName: id))
        defer { prefs.removePersistentDomain(forName: id) }
        let settings = ShortcutSettings(prefs)
        XCTAssertEqual(ShortcutAction.entries.count, ShortcutAction.allCases.count)
        for action in ShortcutAction.allCases {
            XCTAssertNil(settings.issue(for: action, keys: action.entry.keys))
        }
        XCTAssertTrue(settings.issue(for: .rename, keys: ["⌘", "C"])?.contains(L("复制文件")) == true)
        XCTAssertFalse(settings.set(["F8"], for: .rename))
        XCTAssertFalse(settings.set(["⌘", "Q"], for: .rename))
        XCTAssertFalse(settings.set(["K"], for: .rename))
        XCTAssertFalse(settings.set(["⇧", "K"], for: .rename))
        XCTAssertFalse(settings.set(["⌘", "⌘", "K"], for: .rename))
        XCTAssertTrue(settings.overrides.isEmpty)

        let f2 = try key(120, "\u{f705}", .function)
        let cmdK = try key(40, "k", .command)
        let f7 = try key(98, "\u{f70a}", .function)
        XCTAssertEqual(Shortcut.results(in: .common, query: "F7").first?.keys, ["F7"])
        XCTAssertEqual(Shortcut.results(in: .common, query: "F4").first?.action, .path)
        XCTAssertEqual(settings.action(for: f2), .rename)
        XCTAssertEqual(settings.action(for: f7), .newFolder)
        XCTAssertTrue(settings.set(["⌘", "K"], for: .rename))
        XCTAssertTrue(settings.set([], for: .newFolder))
        XCTAssertNil(settings.action(for: f2))
        XCTAssertNil(settings.action(for: f7))
        XCTAssertTrue(Shortcut.results(in: .common, query: "F7", overrides: settings.overrides).isEmpty)
        XCTAssertFalse(settings.set(["回车"], for: .rename))
        XCTAssertTrue(settings.set(["⌘", "O"], for: .open))
        XCTAssertTrue(settings.set(["回车"], for: .info))
        XCTAssertEqual(settings.action(for: try key(36, "\r")), .info)
        XCTAssertTrue(settings.set(["F7"], for: .info))
        XCTAssertFalse(settings.set(ShortcutAction.newFolder.entry.keys, for: .newFolder))
        let restored = ShortcutSettings(prefs)
        XCTAssertEqual(restored.keys(for: .newFolder), [])
        XCTAssertEqual(restored.action(for: cmdK), .rename)
        XCTAssertEqual(restored.action(for: f7), .info)
        XCTAssertNil(restored.action(for: f2))
        XCTAssertEqual(Shortcut.results(in: .files, query: "cmd+k", overrides: restored.overrides).first?.action, .rename)
        XCTAssertTrue(Shortcut.results(in: .files, query: "F2", overrides: restored.overrides).isEmpty)
        restored.resetAll()
        XCTAssertNil(restored.action(for: cmdK))
        XCTAssertEqual(restored.action(for: f2), .rename)
        XCTAssertEqual(restored.action(for: f7), .newFolder)
        XCTAssertTrue(ShortcutSettings(prefs).overrides.isEmpty)
    }

    @MainActor
    func testGuideRecordingAndCancellation() async throws {
        _ = NSApplication.shared
        let id = "TwinlyCapture-" + UUID().uuidString
        let prefs = try XCTUnwrap(UserDefaults(suiteName: id))
        defer { prefs.removePersistentDomain(forName: id) }
        let settings = ShortcutSettings(prefs)
        let panel = ShortcutGuide(settings: settings)
        defer { panel.stopEditing(); panel.close() }
        panel.choose(.files)
        let content = try XCTUnwrap(panel.contentView)
        let scroll = try XCTUnwrap(content.subviews.compactMap { $0 as? NSScrollView }.first)
        let rows = try XCTUnwrap(scroll.documentView).subviews.compactMap { $0 as? ShortcutRow }
        let index = try XCTUnwrap(panel.entries.firstIndex { $0.action == .rename })
        rows[index].performClick(nil)
        let editor = try XCTUnwrap(panel.editor)
        XCTAssertEqual(editor.action, .rename)
        editor.record(try key(8, "c", .command, in: panel))
        XCTAssertNotNil(editor.issue)
        editor.commit()
        XCTAssertTrue(panel.editor === editor)
        XCTAssertTrue(settings.overrides.isEmpty)
        editor.record(try key(40, "k", [.command, .control], in: panel))
        XCTAssertNil(editor.issue)
        XCTAssertTrue(settings.overrides.isEmpty)
        editor.record(try key(53, "\u{1b}", in: panel))
        XCTAssertNil(panel.editor)
        XCTAssertTrue(settings.overrides.isEmpty)
        panel.edit(.rename)
        panel.editor?.record(try key(40, "k", [.command, .control], in: panel))
        panel.editor?.record(try key(36, "\r", in: panel))
        XCTAssertNil(panel.editor)
        XCTAssertEqual(settings.keys(for: .rename), ["⌃", "⌘", "K"])
        panel.search.stringValue = "ctrl+cmd+k"
        panel.refresh()
        XCTAssertEqual(panel.entries.map(\.action), [.rename])
        panel.edit(.rename)
        panel.editor?.clearBinding()
        panel.editor?.commit()
        XCTAssertTrue(panel.entries.isEmpty)
        panel.edit(.rename)
        panel.editor?.useDefault()
        panel.editor?.commit()
        XCTAssertEqual(settings.keys(for: .rename), ["F2"])
        XCTAssertTrue(settings.overrides.isEmpty)
    }

    @MainActor
    func testLiveRoutingMenuAndTextEditing() async throws {
        _ = NSApplication.shared
        let fm = FileManager.default
        let id = "TwinlyRouting-" + UUID().uuidString
        let prefs = try XCTUnwrap(UserDefaults(suiteName: id))
        let temp = fm.temporaryDirectory.appendingPathComponent(id, isDirectory: true)
        try fm.createDirectory(at: temp, withIntermediateDirectories: false)
        let browsers = BrowserWindows(defaults: prefs, isolated: true, left: temp, right: temp)
        let previous = NSApp.windowsMenu
        defer {
            NSApp.windowsMenu = previous
            for host in browsers.all { host.window?.close() }
            prefs.removePersistentDomain(forName: id)
            try? fm.removeItem(at: temp)
        }
        let sample = temp.appendingPathComponent("验证快捷键.txt")
        try Data("仅供测试".utf8).write(to: sample)
        let first = browsers.create()
        let second = browsers.create()
        let menu = TwinlyApp().makeMenu(first)
        let item = try XCTUnwrap(menu.items.compactMap(\.submenu).compactMap { $0.item(withTitle: L("切换双栏")) }.first)
        let window = try XCTUnwrap(second.window)
        let custom = try key(40, "k", [.command, .option], in: window)
        let original = try key(2, "D", [.shift, .command], in: window)
        XCTAssertEqual(second.shortcuts.action(for: original), .dual)
        XCTAssertTrue(first.shortcuts.set(["⌥", "⌘", "K"], for: .dual))
        XCTAssertEqual(item.keyEquivalent, "k")
        XCTAssertEqual(item.keyEquivalentModifierMask, [.command, .option])
        XCTAssertFalse(second.route(original))
        XCTAssertTrue(second.dual)
        XCTAssertTrue(second.route(custom))
        XCTAssertFalse(second.dual)
        XCTAssertTrue(first.dual)
        second.root.bar.search.selectText(nil)
        XCTAssertTrue(window.firstResponder is NSTextView)
        XCTAssertFalse(second.route(custom))
        XCTAssertFalse(second.dual)
        second.activate(second.active)
        XCTAssertTrue(first.shortcuts.set([], for: .dual))
        XCTAssertEqual(item.keyEquivalent, "")
        XCTAssertFalse(second.route(custom))
        first.shortcuts.resetAll()
        XCTAssertEqual(item.keyEquivalent, "d")
        XCTAssertTrue(second.route(original))
        XCTAssertTrue(second.dual)

        // 首先换走回车原来的打开命令，再让它进入重命名。输入框里仍由编辑器处理回车。
        for _ in 0..<100 where second.active.reading { try await Task.sleep(nanoseconds: 20_000_000) }
        second.root.layoutSubtreeIfNeeded()
        let board = second.active.board
        XCTAssertEqual(board.items.count, 1)
        board.select(0, reveal: true)
        XCTAssertTrue(first.shortcuts.set(["⌘", "O"], for: .open))
        XCTAssertTrue(first.shortcuts.set(["回车"], for: .rename))
        let enter = try key(36, "\r", in: window)
        XCTAssertFalse(second.route(try key(120, "\u{f705}", .function, in: window)))
        XCTAssertNil(second.inlineName.board)
        XCTAssertTrue(second.route(enter))
        XCTAssertTrue(second.inlineName.board === board)
        XCTAssertTrue(window.firstResponder is NSTextView)
        XCTAssertFalse(second.route(enter))
        second.inlineName.cancel()
        XCTAssertTrue(fm.fileExists(atPath: sample.path))
    }
}
