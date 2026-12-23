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
    func testGestureChangesPersistApartFromKeyBindings() async throws {
        let id = "TwinlyGestureKeys-" + UUID().uuidString
        let prefs = try XCTUnwrap(UserDefaults(suiteName: id))
        defer { prefs.removePersistentDomain(forName: id) }
        let settings = ShortcutSettings(prefs)
        XCTAssertEqual(Set(settings.gestures.values), Set(TrackpadGesture.allCases))
        XCTAssertEqual(settings.customizationCount, 0)
        XCTAssertFalse(settings.set(["回车"], for: .enter))
        XCTAssertTrue(settings.set(["F10"], for: .enter))
        settings.setGesture(.pinchOut, for: .trash)
        XCTAssertNil(settings.gestures[.trash])
        settings.setGesture(.pinchOut, for: .up)
        settings.setGesture(nil, for: .back)
        XCTAssertEqual(settings.customizationCount, 4)
        let reopened = ShortcutSettings(prefs)
        XCTAssertEqual(reopened.action(for: .pinchOut), .up)
        XCTAssertEqual(reopened.action(for: .pinchIn), .enter)
        XCTAssertNil(reopened.action(for: .swipeRight))
        XCTAssertEqual(reopened.keys(for: .enter), ["F10"])
        reopened.setGesture(.pinchIn, for: .back)
        XCTAssertNil(reopened.gestures[.enter])
        XCTAssertEqual(reopened.action(for: .pinchIn), .back)
        XCTAssertTrue(reopened.set([], for: .up))
        XCTAssertEqual(reopened.action(for: .pinchOut), .up)
        for action in TrackpadGesture.defaults.keys { reopened.setGesture(nil, for: action) }
        let disabled = ShortcutSettings(prefs)
        XCTAssertTrue(disabled.gestures.isEmpty)
        disabled.resetGestures()
        XCTAssertEqual(ShortcutSettings(prefs).gestures, TrackpadGesture.defaults)
        XCTAssertEqual(disabled.keys(for: .enter), ["F10"])
        XCTAssertTrue(disabled.keys(for: .up).isEmpty)
        prefs.set(["up": "pinchOut", "trash": "swipeRight"], forKey: "trackpadGestures.v1")
        let invalid = ShortcutSettings(prefs)
        XCTAssertEqual(invalid.gestures, TrackpadGesture.defaults)
        XCTAssertEqual(invalid.keys(for: .enter), ["F10"])
        invalid.resetAll()
        XCTAssertNil(prefs.object(forKey: "trackpadGestures.v1"))
        XCTAssertEqual(ShortcutSettings(prefs).customizationCount, 0)
    }

    @MainActor
    func testEnterKeyOnlyNavigatesToASingleSelectedFolder() async throws {
        _ = NSApplication.shared
        let id = "TwinlyEnterKey-" + UUID().uuidString
        let prefs = try XCTUnwrap(UserDefaults(suiteName: id))
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent(id, isDirectory: true)
        let folder = root.appendingPathComponent("素材", isDirectory: true)
        try fm.createDirectory(at: folder, withIntermediateDirectories: true)
        let windows = BrowserWindows(defaults: prefs, isolated: true, left: root, right: root)
        defer {
            for host in windows.all { host.window?.close() }
            prefs.removePersistentDomain(forName: id)
            try? fm.removeItem(at: root)
        }
        try Data().write(to: root.appendingPathComponent("说明.txt"))
        let first = windows.create(), second = windows.create()
        let pane = second.active
        let board = pane.board
        let window = try XCTUnwrap(second.window)
        let shortcut = try key(109, "\u{f70d}", .function, in: window)
        for _ in 0..<100 where pane.reading { try await Task.sleep(nanoseconds: 20_000_000) }
        let index = try XCTUnwrap(board.items.firstIndex { $0.folder })
        let file = try XCTUnwrap(board.items.firstIndex { !$0.folder })
        let version = pane.listingVersion
        first.shortcuts.setGesture(.pinchOut, for: .up)
        let up = try XCTUnwrap(second.root.bar.subviews.first { $0.toolTip?.hasPrefix(L("返回上级目录")) == true })
        XCTAssertTrue(up.toolTip?.contains(L("双指向外张开")) == true)
        first.shortcuts.setGesture(nil, for: .enter)
        XCTAssertTrue(first.shortcuts.set(["F10"], for: .enter))
        XCTAssertEqual(second.shortcuts.action(for: shortcut), .enter)
        board.select(nil)
        XCTAssertTrue(second.route(shortcut))
        board.select(file)
        XCTAssertTrue(second.route(shortcut))
        board.select(index, modifiers: .command)
        XCTAssertTrue(second.route(shortcut))
        board.select(index)
        pane.tab.scope = .trash
        XCTAssertTrue(second.route(shortcut))
        pane.tab.scope = nil
        second.root.bar.search.selectText(nil)
        XCTAssertFalse(second.route(shortcut))
        XCTAssertEqual(pane.listingVersion, version)
        second.activate(pane)
        XCTAssertTrue(second.route(shortcut))
        for _ in 0..<100 where pane.reading { try await Task.sleep(nanoseconds: 20_000_000) }
        XCTAssertEqual(pane.tab.location.path, folder.path)
        XCTAssertEqual(first.active.tab.location.path, root.path)
        XCTAssertEqual(second.other.tab.location.path, root.path)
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
    func testRecordingInterceptsParentMenuCommands() async throws {
        _ = NSApplication.shared
        let id = "TwinlyRecording-" + UUID().uuidString
        let prefs = try XCTUnwrap(UserDefaults(suiteName: id))
        let panel = ShortcutGuide(settings: ShortcutSettings(prefs))
        let parent = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 800, height: 600),
                              styleMask: [.titled], backing: .buffered, defer: false)
        let other = NSWindow(contentRect: parent.frame, styleMask: [.titled], backing: .buffered, defer: false)
        parent.isReleasedWhenClosed = false
        other.isReleasedWhenClosed = false
        let previous = NSApp.windowsMenu
        defer {
            NSApp.windowsMenu = previous
            panel.stopEditing()
            parent.endSheet(panel)
            parent.close()
            other.close()
            prefs.removePersistentDomain(forName: id)
        }
        let menu = TwinlyApp().makeMenu()
        // 用计数代替真实退出命令，既能验证拦截，也能验证取消后恢复分发。
        menu.removeAllItems()
        var calls = 0
        let item = menu.add("模拟退出") { calls += 1 }
        item.keyEquivalent = "q"
        item.keyEquivalentModifierMask = .command
        parent.beginSheet(panel) { _ in }
        panel.edit(.rename)
        let editor = try XCTUnwrap(panel.editor)
        let quit = try key(12, "q", .command, in: parent)
        XCTAssertTrue(menu.performKeyEquivalent(with: quit))
        XCTAssertEqual(calls, 0)
        XCTAssertEqual(editor.proposed, ["⌘", "Q"])
        XCTAssertNotNil(editor.issue)
        XCTAssertTrue(menu.performKeyEquivalent(with: try key(13, "w", .command, in: panel)))
        XCTAssertEqual(editor.proposed, ["⌘", "W"])
        XCTAssertNotNil(editor.issue)
        // 另一个窗口的同一组合键应照常执行，不改变正在录入的内容。
        XCTAssertTrue(menu.performKeyEquivalent(with: try key(12, "q", .command, in: other)))
        XCTAssertEqual(calls, 1)
        XCTAssertEqual(editor.proposed, ["⌘", "W"])
        XCTAssertTrue(parent.attachedSheet === panel)
        XCTAssertTrue(panel.settings.overrides.isEmpty)
        editor.abort()
        XCTAssertNil(ShortcutGuide.recordingGuide(for: quit))
        XCTAssertTrue(menu.performKeyEquivalent(with: quit))
        XCTAssertEqual(calls, 2)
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
        // 两个窗口共享收藏和颜色别名，只有实际点击的窗口接收本次 F2。
        first.favorites.place(temp)
        first.favorites.nameLink(temp, "本周")
        first.favorites.nameLabel(6, "待处理")
        first.saveFavorites()
        XCTAssertEqual(second.favorites.links.first?.title, "本周")
        XCTAssertNotNil(second.labelMenu([sample]).item(withTitle: "待处理"))
        let alias = try XCTUnwrap(second.locationMenu(temp, favorite: true).item(withTitle: L("修改别名")))
        XCTAssertEqual(alias.keyEquivalent, "\u{f705}")
        // 另一窗口取消收藏后，过期的 F2 目标不得回落为文件改名。
        second.renameTarget = .favorite(temp)
        first.favorites.remove(temp)
        first.saveFavorites()
        XCTAssertTrue(second.route(try key(120, "\u{f705}", .function, in: window)))
        XCTAssertNil(second.inlineName.board)
        XCTAssertNil(window.attachedSheet)
        second.activate(second.active)
        XCTAssertNil(second.renameTarget)
        XCTAssertTrue(first.shortcuts.set(["⌘", "O"], for: .open))
        XCTAssertTrue(first.shortcuts.set(["回车"], for: .rename))
        XCTAssertEqual(alias.keyEquivalent, "\r")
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
