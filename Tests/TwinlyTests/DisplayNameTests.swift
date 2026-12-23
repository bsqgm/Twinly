import AppKit
import XCTest
@testable import Twinly

/// 只在本次创建的窗口、目录、剪贴板和偏好中操作，不把事件发送给桌面或其他应用。
final class DisplayNameTests: XCTestCase {
    private typealias Target = TwinlyWindow.RenameTarget

    @MainActor
    private func withWindow(_ body: @MainActor (TwinlyWindow, URL, UUID) async throws -> Void) async throws {
        _ = NSApplication.shared
        let fm = FileManager.default
        let id = "TwinlyDisplayNames-" + UUID().uuidString
        let suite = try XCTUnwrap(UserDefaults(suiteName: id))
        let root = fm.temporaryDirectory.appendingPathComponent(id, isDirectory: true)
        let left = root.appendingPathComponent("本周.v1", isDirectory: true)
        let right = root.appendingPathComponent("交付", isDirectory: true)
        try fm.createDirectory(at: left, withIntermediateDirectories: true)
        defer {
            suite.removePersistentDomain(forName: id)
            try? fm.removeItem(at: root)
        }
        try fm.createDirectory(at: right, withIntermediateDirectories: false)
        try Data([1, 2, 3]).write(to: left.appendingPathComponent("示例.txt"))
        let host = TwinlyWindow(leftURL: left, rightURL: right, preferences: suite, isolated: true)
        let window = try XCTUnwrap(host.window)
        defer { window.close() }
        window.setContentSize(NSSize(width: 1100, height: 720))
        host.start()
        for _ in 0..<200 where host.left.reading || host.right.reading { try await Task.sleep(nanoseconds: 20_000_000) }
        XCTAssertEqual(host.left.board.items.count, 1)
        host.left.board.select(0)
        host.favorites.place(left)
        host.favorites.nameGroup("项目组")
        let group = try XCTUnwrap(host.favorites.groups.first?.id)
        host.saveFavorites()
        host.root.layoutSubtreeIfNeeded()
        try await body(host, left, group)
    }

    @MainActor
    private func key(_ code: UInt16 = 120, _ characters: String = "\u{f705}", in host: TwinlyWindow) throws -> NSEvent {
        try XCTUnwrap(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0,
                                      windowNumber: host.window?.windowNumber ?? 0, context: nil,
                                      characters: characters, charactersIgnoringModifiers: characters,
                                      isARepeat: false, keyCode: code))
    }

    @MainActor
    private func mouse(_ type: NSEvent.EventType, _ view: NSView, _ point: NSPoint, count: Int = 1) throws -> NSEvent {
        try XCTUnwrap(NSEvent.mouseEvent(with: type, location: view.convert(point, to: nil), modifierFlags: [],
                                        timestamp: ProcessInfo.processInfo.systemUptime,
                                        windowNumber: view.window?.windowNumber ?? 0, context: nil,
                                        eventNumber: 1, clickCount: count, pressure: 1))
    }

    @MainActor
    private func click(_ host: TwinlyWindow, _ view: NSView, _ point: NSPoint, count: Int = 1) throws {
        let down = try mouse(.leftMouseDown, view, point, count: count)
        XCTAssertFalse(host.route(down))
        view.mouseDown(with: down)
        view.mouseUp(with: try mouse(.leftMouseUp, view, point, count: count))
    }

    @MainActor
    private func command(_ host: TwinlyWindow, _ selector: Selector, text: String) throws {
        let editor = host.inlineName
        let input = try XCTUnwrap(editor.field.currentEditor() as? NSTextView)
        input.string = text
        XCTAssertTrue(editor.control(editor.field, textView: input, doCommandBy: selector))
    }

    @MainActor
    func testContextMenusFollowRenameBinding() async throws {
        try await withWindow { host, folder, group in
            let list = host.root.sidebar.content, tabs = host.left.tabs
            let tab = host.left.tab
            let file = try XCTUnwrap(host.left.board.selectedItem?.url)
            var items = [NSMenuItem]()
            for url in [file, folder] {
                let menu = host.itemMenu([url], in: url.deletingLastPathComponent())
                items.append(try XCTUnwrap(menu.item(withTitle: L("重命名"))))
            }
            // 路径栏或常用位置的右键菜单即使指向已收藏的目录，也不能改到另一个位置的名字。
            XCTAssertNil(host.locationMenu(folder).item(withTitle: L("修改别名")))
            for target in [Target.favorite(folder), .group(group), .label(6), .tab(tab)] {
                let view: NSView = target == .tab(tab) ? tabs : list
                let slot = try XCTUnwrap(target == .tab(tab) ? tabs.nameSlot(for: tab) : list.nameSlot(for: target))
                view.scrollToVisible(slot.rect)
                let event = try mouse(.rightMouseDown, view, NSPoint(x: slot.rect.minX + 3, y: slot.rect.midY))
                let menu = try XCTUnwrap(view.menu(for: event))
                let item = try XCTUnwrap(menu.item(withTitle: target.title))
                items.append(item)
                menu.performActionForItem(at: menu.index(of: item))
                XCTAssertNil(host.window?.attachedSheet)
                XCTAssertEqual(host.inlineName.displayTarget, target)
                XCTAssertTrue(host.inlineName.field.superview === view)
                host.inlineName.cancel()
                XCTAssertTrue(host.route(try key(in: host)))
                XCTAssertEqual(host.inlineName.displayTarget, target)
                host.inlineName.cancel()
            }
            XCTAssertEqual(items.count, 6)
            let fileMenu = host.itemMenu([file], in: folder)
            let commands: [(String, ShortcutAction)] = [
                (L("复制"), .copy), (L("剪切"), .cut), (L("粘贴"), .paste), (L("复制完整路径"), .copyPath),
                (L("复制到另一栏"), .copyAcross), (L("移到另一栏"), .moveAcross), (L("移到废纸篓…"), .trash),
                (L("快速查看"), .preview), (L("撤销"), .undo)
            ]
            let current = host.locationMenu(folder), other = host.locationMenu(host.right.tab.location)
            let settings = host.preferencesMenu()
            let contextual: [(NSMenu, String, ShortcutAction)] = [
                (current, L("取消收藏"), .favorite), (current, L("在新标签页打开"), .newTab),
                (settings, L("显示隐藏文件"), .hidden), (settings, L("Twinly 设置…"), .settings),
                (host.optionsMenu(), L("恢复关闭的标签页"), .reopen),
                (host.itemMenu([], in: folder), L("复制当前目录路径"), .copyPath)
            ]
            for (menu, title, action) in contextual + commands.map({ (fileMenu, $0.0, $0.1) }) {
                let item = try XCTUnwrap(menu.item(withTitle: title))
                let chord = KeyChord(host.shortcuts.keys(for: action))
                XCTAssertEqual(item.keyEquivalent, chord.equivalent)
                XCTAssertEqual(item.keyEquivalentModifierMask, chord.flags)
            }
            XCTAssertEqual(other.item(withTitle: L("在新标签页打开"))?.keyEquivalent, "")
            XCTAssertEqual(other.item(withTitle: L("加入收藏夹"))?.keyEquivalent, "")
            for keys in [["F2"], ["⌥", "⌘", "R"], [], ["F2"]] {
                XCTAssertTrue(host.shortcuts.set(keys, for: .rename))
                for item in items {
                    XCTAssertEqual(item.keyEquivalent, KeyChord(keys).equivalent)
                    XCTAssertEqual(item.keyEquivalentModifierMask, KeyChord(keys).flags)
                }
            }
            XCTAssertTrue(host.shortcuts.set(["⌘", "O"], for: .open))
            XCTAssertTrue(host.shortcuts.set(["回车"], for: .rename))
            for item in items { XCTAssertEqual(item.keyEquivalent, "\r") }
            // 误按旧快捷键或未绑定的按键，不能将新快捷键转交给文件区。
            XCTAssertFalse(host.route(try key(in: host)))
            XCTAssertFalse(host.route(try key(111, "\u{f70b}", in: host)))
            XCTAssertEqual(host.renameTarget, .tab(tab))
            XCTAssertTrue(host.route(try key(36, "\r", in: host)))
            XCTAssertEqual(host.inlineName.displayTarget, .tab(tab))
            XCTAssertFalse(host.route(try key(36, "\r", in: host)))
        }
    }

    @MainActor
    func testSharedEditingAndAliasBoundaries() async throws {
        try await withWindow { host, folder, group in
            let editor = host.inlineName, list = host.root.sidebar.content, tab = host.left.tab
            let file = folder.appendingPathComponent("示例.txt")
            for target in [Target.favorite(folder), .label(6), .tab(tab), .group(group)] {
                let old = try XCTUnwrap(host.displayName(for: target))
                host.renameTarget = target
                XCTAssertTrue(host.route(try key(in: host)))
                XCTAssertNil(host.window?.attachedSheet)
                XCTAssertFalse(host.canReceiveLocations)
                XCTAssertNil(editor.board)
                XCTAssertTrue(editor.field.superview === (target == .tab(tab) ? host.left.tabs as NSView : list))
                let input = try XCTUnwrap(editor.field.currentEditor() as? NSTextView)
                XCTAssertEqual(input.selectedRange(), NSRange(location: 0, length: old.utf16.count))
                try command(host, #selector(NSResponder.cancelOperation(_:)), text: "未保存")
                XCTAssertEqual(host.displayName(for: target), old)
                XCTAssertTrue(host.canReceiveLocations)
                host.performShortcut(.rename)
                try command(host, #selector(NSResponder.insertNewline(_:)), text: "  计划.二📁  ")
                XCTAssertFalse(editor.isEditing)
                XCTAssertEqual(host.displayName(for: target), "计划.二📁")
                if target.isAlias {
                    host.performShortcut(.rename)
                    try command(host, #selector(NSResponder.insertTab(_:)), text: " ")
                    XCTAssertEqual(host.displayName(for: target), old)
                }
            }
            XCTAssertEqual(try Data(contentsOf: file), Data([1, 2, 3]))
            XCTAssertNil(host.undoSteps.latest)
            XCTAssertEqual(host.favorites.groups.first?.collapsed, false)
            XCTAssertFalse(host.running)
        }
    }

    @MainActor
    func testGroupDraftValidationAndFocusLoss() async throws {
        try await withWindow { host, _, group in
            let editor = host.inlineName, target = host.right.tab.location
            let original = host.favorites
            host.toggleSidebar()
            host.editGroup(nil, thenPin: target)
            XCTAssertTrue(host.sidebarVisible)
            XCTAssertEqual(editor.displayTarget, .newGroup(target))
            XCTAssertEqual(editor.field.stringValue, L("新建收藏分组"))
            XCTAssertEqual(host.favorites, original)
            editor.cancel()
            XCTAssertEqual(host.favorites, original)
            host.editGroup(nil, thenPin: target)
            for bad in ["  ", "项目组"] {
                try command(host, #selector(NSResponder.insertNewline(_:)), text: bad)
                XCTAssertTrue(editor.invalid)
                XCTAssertEqual((editor.field.currentEditor() as? NSTextView)?.string, bad)
                XCTAssertEqual(host.favorites, original)
            }
            try command(host, #selector(NSResponder.insertBacktab(_:)), text: "Archive")
            let newGroup = try XCTUnwrap(host.favorites.groups.last)
            XCTAssertEqual(newGroup.title, "Archive")
            XCTAssertEqual(host.favorites.links.first { $0.url.path == target.path }?.group, newGroup.id)
            XCTAssertEqual(host.renameTarget, .group(newGroup.id))
            host.editGroup(group)
            try command(host, #selector(NSResponder.insertNewline(_:)), text: "archive")
            XCTAssertTrue(editor.invalid)
            host.root.bar.search.selectText(nil)
            XCTAssertFalse(editor.isEditing)
            XCTAssertEqual(host.favorites.groups.first?.title, "项目组")
            XCTAssertTrue(host.window?.firstResponder === host.root.bar.search.currentEditor())
            host.editGroup(group)
            let input = try XCTUnwrap(editor.field.currentEditor() as? NSTextView)
            input.string = "完成"
            // 先走事件监视器提交，再把这次按下和松开交给文件区切换目标。
            try click(host, host.left.board.canvas, NSPoint(x: 8, y: 8))
            XCTAssertFalse(editor.isEditing)
            XCTAssertNil(host.renameTarget)
            XCTAssertEqual(host.favorites.groups.first?.title, "完成")
            host.favorites.nameGroup(L("新建收藏分组"))
            host.editGroup(nil)
            XCTAssertEqual(editor.field.stringValue, L("新建收藏分组") + " 2")
            editor.cancel()
        }
    }

    @MainActor
    func testSelectedNameBlocksBackgroundFileCommands() async throws {
        try await withWindow { host, folder, group in
            let list = host.root.sidebar.content
            let slot = try XCTUnwrap(list.nameSlot(for: .group(group)))
            let title = NSPoint(x: slot.rect.minX + 2, y: slot.rect.midY)
            try click(host, list, title)
            XCTAssertEqual(host.renameTarget, .group(group))
            XCTAssertFalse(try XCTUnwrap(host.favorites.groups.first?.collapsed))
            let stamp = host.pasteboard.changeCount
            let copy = try XCTUnwrap(host.root.bar.subviews.compactMap { $0 as? ToolButton }.first {
                $0.toolTip?.hasPrefix(L("复制文件")) == true
            })
            XCTAssertFalse(copy.isEnabled)
            _ = host.route(try mouse(.leftMouseDown, copy, NSPoint(x: copy.bounds.midX, y: copy.bounds.midY)))
            XCTAssertFalse(copy.isEnabled)
            XCTAssertEqual(host.renameTarget, .group(group))
            for target in [Target.group(group), .favorite(folder), .label(6), .tab(host.left.tab)] {
                host.renameTarget = target
                for action in [ShortcutAction.copy, .cut, .copyPath, .moveAcross, .copyAcross, .trash] {
                    host.performShortcut(action)
                    XCTAssertEqual(host.renameTarget, target)
                    XCTAssertFalse(host.running)
                    XCTAssertEqual(host.pasteboard.changeCount, stamp)
                    XCTAssertNil(host.window?.attachedSheet)
                }
            }
            let arrow = NSPoint(x: slot.rect.minX - 8, y: title.y)
            try click(host, list, arrow)
            XCTAssertTrue(try XCTUnwrap(host.favorites.groups.first?.collapsed))
            try click(host, list, title)
            XCTAssertTrue(host.route(try key(in: host)))
            host.inlineName.cancel()
            XCTAssertTrue(try XCTUnwrap(host.favorites.groups.first?.collapsed))
            host.activate(host.left)
            XCTAssertTrue(host.route(try key(in: host)))
            XCTAssertTrue(host.inlineName.board === host.left.board)
        }
    }

    @MainActor
    func testDraftClickKeepsOriginalRowAndFirstClickNavigates() async throws {
        try await withWindow { host, _, _ in
            let list = host.root.sidebar.content
            for name in ["新分组", "  "] {
                host.editGroup(nil)
                let input = try XCTUnwrap(host.inlineName.field.currentEditor() as? NSTextView)
                input.string = name
                let orange = try XCTUnwrap(list.nameSlot(for: .label(7)))
                list.scrollToVisible(orange.rect)
                try click(host, list, NSPoint(x: orange.rect.minX + 3, y: orange.rect.midY))
                XCTAssertFalse(host.inlineName.isEditing)
                XCTAssertEqual(host.renameTarget, .label(7))
                XCTAssertEqual(host.left.tab.scope, .color(7))
            }
            let red = try XCTUnwrap(list.nameSlot(for: .label(6)))
            let point = NSPoint(x: red.rect.minX + 3, y: red.rect.midY)
            _ = list.menu(for: try mouse(.rightMouseDown, list, point))
            XCTAssertEqual(host.renameTarget, .label(6))
            XCTAssertEqual(host.left.tab.scope, .color(7))
            try click(host, list, point)
            XCTAssertEqual(host.left.tab.scope, .color(6))
            XCTAssertFalse(host.inlineName.isEditing)
        }
    }

    @MainActor
    func testSlowClickDoubleClickAndAppearance() async throws {
        try await withWindow { host, folder, group in
            let list = host.root.sidebar.content, tabs = host.left.tabs, tab = host.left.tab
            let delay = UInt64((NSEvent.doubleClickInterval + 0.12) * 1_000_000_000)
            for target in [Target.favorite(folder), .group(group), .tab(tab), .label(6)] {
                let view: NSView = target == .tab(tab) ? tabs : list
                let slot = try XCTUnwrap(target == .tab(tab) ? tabs.nameSlot(for: tab) : list.nameSlot(for: target))
                view.scrollToVisible(slot.rect)
                let point = NSPoint(x: slot.rect.minX + 4, y: slot.rect.midY)
                try click(host, view, point)
                XCTAssertFalse(host.inlineName.isEditing)
                try click(host, view, point)
                try await Task.sleep(nanoseconds: delay)
                XCTAssertEqual(host.inlineName.displayTarget, target)
                for theme in [NSAppearance.Name.aqua, .darkAqua] {
                    host.window?.appearance = NSAppearance(named: theme)
                    host.window?.setContentSize(NSSize(width: theme == .aqua ? 940 : 1350, height: 680))
                    host.root.layoutSubtreeIfNeeded()
                    let field = host.inlineName.field
                    XCTAssertTrue(view.bounds.contains(field.frame))
                    XCTAssertTrue(field.superview === view)
                    let image = try XCTUnwrap(view.bitmapImageRepForCachingDisplay(in: view.bounds))
                    view.cacheDisplay(in: view.bounds, to: image)
                }
                host.inlineName.cancel()
            }
            let slot = try XCTUnwrap(list.nameSlot(for: .group(group)))
            list.scrollToVisible(slot.rect)
            let point = NSPoint(x: slot.rect.minX + 3, y: slot.rect.midY)
            try click(host, list, point)
            try click(host, list, point)
            try click(host, list, point, count: 2)
            try await Task.sleep(nanoseconds: delay)
            XCTAssertFalse(host.inlineName.isEditing)
        }
    }

    @MainActor
    func testStaleTargetAndInactiveTabDoNotChangeOtherNames() async throws {
        try await withWindow { host, folder, group in
            let pane = host.left, tab = pane.tab
            pane.addTab(folder)
            let next = pane.tab
            host.root.layoutSubtreeIfNeeded()
            host.editName(.tab(tab))
            host.inlineName.commit("原标签")
            XCTAssertEqual(tab.alias, "原标签")
            XCTAssertNil(next.alias)
            XCTAssertTrue(pane.tab === next)
            host.editGroup(group)
            host.favorites.ungroup(group)
            host.saveFavorites()
            XCTAssertFalse(host.inlineName.isEditing)
            host.performShortcut(.rename)
            XCTAssertFalse(host.inlineName.isEditing)
            host.editName(.favorite(folder))
            host.favorites.nameLink(folder, "其他窗口")
            host.saveFavorites()
            host.inlineName.commit("本窗口")
            XCTAssertTrue(host.inlineName.invalid)
            XCTAssertEqual(host.favorites.links.first?.alias, "其他窗口")
            host.inlineName.cancel()
        }
    }
}
