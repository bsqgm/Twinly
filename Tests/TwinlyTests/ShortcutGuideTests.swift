import AppKit
import XCTest
@testable import Twinly

final class ShortcutGuideTests: XCTestCase {
    func testSearchAcrossSectionsAndKeyNames() {
        func titles(_ text: String) -> [String] {
            Shortcut.results(in: .tabs, query: text).map(\.title)
        }
        XCTAssertEqual(titles("⌘F"), ["搜索当前目录"])
        XCTAssertEqual(titles("  cmd + shift + F  "), ["筛选或搜索子目录"])
        XCTAssertEqual(titles("⇧⌘F"), titles("command shift f"))
        XCTAssertEqual(titles("⌘C"), ["复制文件"])
        XCTAssertEqual(titles("复制路径"), ["复制完整路径"])
        XCTAssertEqual(titles("改名"), titles("F2"))
        XCTAssertEqual(titles("别名"), titles("F2"))
        XCTAssertTrue(titles("分组").contains("重命名"))
        XCTAssertEqual(titles("删除"), titles("cmd+delete"))
        XCTAssertEqual(titles("访达"), titles("Finder"))
        XCTAssertEqual(titles("双指"), ["返回上级目录", "进入文件夹", "后退", "前进"])
        XCTAssertEqual(titles("捏合"), ["返回上级目录"])
        XCTAssertEqual(titles("张开"), ["进入文件夹"])
        XCTAssertEqual(titles("双指缩放"), ["返回上级目录", "进入文件夹"])
        XCTAssertEqual(titles("手势"), titles("触控板手势"))
        XCTAssertEqual(titles("双指张开"), titles("放大"))
        XCTAssertEqual(titles("轻扫"), ["后退", "前进"])
        XCTAssertEqual(titles("鼠标"), ["后退", "前进"])
        XCTAssertTrue(titles("悬停").contains("临时展开文件夹"))
        XCTAssertTrue(titles("无此操作").isEmpty)
        XCTAssertEqual(titles("  "), titles("窗口与标签页"))
        XCTAssertEqual(titles("⌘").count, Set(titles("⌘")).count)
        for entry in Shortcut.all {
            XCTAssertTrue(entry.gesture.isEmpty != (entry.keys.isEmpty && entry.trackpad == nil))
        }
    }

    @MainActor
    func testGestureMenusAndKeyboardButtonsShareTheSameSettings() async throws {
        _ = NSApplication.shared
        let id = "TwinlyGestures-" + UUID().uuidString
        let suite = try XCTUnwrap(UserDefaults(suiteName: id))
        let settings = ShortcutSettings(suite)
        let guide = ShortcutGuide(settings: settings)
        defer {
            guide.stopEditing()
            guide.close()
            suite.removePersistentDomain(forName: id)
        }
        let body = try XCTUnwrap(guide.contentView)
        let scroll = try XCTUnwrap(body.subviews.compactMap { $0 as? NSScrollView }.first)
        let list = try XCTUnwrap(scroll.documentView)
        func picker(_ action: ShortcutAction) throws -> GesturePicker {
            try XCTUnwrap(list.subviews.compactMap { $0 as? GesturePicker }.first { $0.command == action })
        }
        func choose(_ control: GesturePicker, _ gesture: TrackpadGesture?) throws {
            let item = try XCTUnwrap(control.itemArray.first {
                !$0.isSeparatorItem && ($0.representedObject as? String) == gesture?.rawValue
            })
            control.select(item)
            XCTAssertTrue(control.sendAction(control.action, to: control.target))
            XCTAssertNil(guide.editor)
        }
        guide.choose(.trackpad)
        XCTAssertEqual(guide.entries.compactMap(\.action), [.up, .enter, .back, .forward])
        for appearance in [NSAppearance.Name.aqua, .darkAqua] {
            guide.appearance = NSAppearance(named: appearance)
            body.layoutSubtreeIfNeeded()
            let bitmap = try XCTUnwrap(body.bitmapImageRepForCachingDisplay(in: body.bounds))
            body.cacheDisplay(in: body.bounds, to: bitmap)
            for command in TrackpadGesture.defaults.keys {
                let control = try picker(command)
                let point = NSPoint(x: control.frame.midX, y: control.frame.midY)
                let hit = list.hitTest(scroll.contentView.convert(point, from: list))
                XCTAssertTrue(hit === control || hit?.isDescendant(of: control) == true)
                XCTAssertTrue(list.visibleRect.contains(control.frame))
                XCTAssertEqual(control.title, L(try XCTUnwrap(command.entry.trackpad).title))
            }
        }
        let up = try picker(.up)
        XCTAssertTrue(up.itemTitles.contains(L("{0}（与「{1}」交换）", L("双指向外张开"), L("进入文件夹"))))
        try choose(up, .pinchOut)
        XCTAssertEqual(try picker(.enter).title, L("双指向内捏合"))
        guide.choose(.navigation)
        XCTAssertEqual(try picker(.up).title, L("双指向外张开"))
        guide.search.stringValue = "放大"
        guide.refresh()
        XCTAssertEqual(guide.entries.compactMap(\.action), [.up])
        try choose(picker(.up), nil)
        XCTAssertTrue(guide.entries.isEmpty)
        guide.choose(.common)
        let unbound = try picker(.up)
        XCTAssertEqual(unbound.title, L("不使用手势"))
        XCTAssertTrue(unbound.itemTitles.contains(L("{0}（从「{1}」移到这里）", L("双指右滑"), L("后退"))))
        try choose(unbound, .swipeRight)
        XCTAssertNil(settings.gestures[.back])
        guide.choose(.trackpad)
        let rows = list.subviews.compactMap { $0 as? ShortcutRow }
        let index = try XCTUnwrap(guide.entries.firstIndex { $0.action == .enter })
        rows[index].performClick(nil)
        XCTAssertEqual(guide.editor?.action, .enter)
        guide.editor?.abort()
        XCTAssertTrue(settings.set(["F10"], for: .enter))
        let reset = try XCTUnwrap(list.subviews.compactMap { $0 as? NSButton }.first { $0.title == L("恢复默认手势") })
        XCTAssertTrue(reset.isEnabled)
        reset.performClick(nil)
        XCTAssertEqual(settings.gestures, TrackpadGesture.defaults)
        XCTAssertEqual(settings.keys(for: .enter), ["F10"])
        settings.setGesture(nil, for: .enter)
        guide.edit(nil)
        guide.editor?.abort()
        XCTAssertEqual(settings.customizationCount, 2)
        guide.edit(nil)
        guide.editor?.commit()
        XCTAssertEqual(settings.customizationCount, 0)
        XCTAssertTrue(settings.keys(for: .enter).isEmpty)
        XCTAssertEqual(try picker(.enter).title, L("双指向外张开"))
    }

    @MainActor
    func testSheetCategoriesSearchAndDismissal() async throws {
        _ = NSApplication.shared
        let id = "TwinlyGuide-" + UUID().uuidString
        let suite = try XCTUnwrap(UserDefaults(suiteName: id))
        let fm = FileManager.default
        let folder = fm.temporaryDirectory.appendingPathComponent(id, isDirectory: true)
        try fm.createDirectory(at: folder, withIntermediateDirectories: false)
        defer {
            suite.removePersistentDomain(forName: id)
            try? fm.removeItem(at: folder)
        }
        let host = TwinlyWindow(leftURL: folder, rightURL: folder, preferences: suite, isolated: true)
        let window = try XCTUnwrap(host.window)
        defer { window.close() }
        host.help()
        let guide = try XCTUnwrap(window.attachedSheet as? ShortcutGuide)
        host.help()
        XCTAssertTrue(window.attachedSheet === guide)
        XCTAssertEqual(guide.section, .common)
        let body = try XCTUnwrap(guide.contentView)
        let scroll = try XCTUnwrap(body.subviews.compactMap { $0 as? NSScrollView }.first)
        let buttons = body.subviews.compactMap { $0 as? ToolButton }
        XCTAssertEqual(buttons.count, Shortcut.Section.allCases.count)
        for (button, section) in zip(buttons, Shortcut.Section.allCases) {
            button.invoke?()
            body.layoutSubtreeIfNeeded()
            XCTAssertEqual(guide.section, section)
            XCTAssertTrue(button.selected)
            XCTAssertFalse(guide.entries.isEmpty)
            XCTAssertLessThanOrEqual(scroll.contentView.documentRect.height, scroll.bounds.height)
        }
        guide.search.stringValue = "⌘"
        guide.refresh()
        XCTAssertGreaterThan(scroll.contentView.documentRect.height, scroll.bounds.height)
        scroll.documentView?.scroll(NSPoint(x: 0, y: 200))
        guide.search.stringValue = "F2"
        guide.refresh()
        XCTAssertEqual(guide.entries.map(\.title), ["重命名"])
        XCTAssertEqual(scroll.documentVisibleRect.minY, 0, accuracy: 1)
        guide.search.stringValue = "无此操作"
        guide.refresh()
        XCTAssertTrue(guide.entries.isEmpty)
        guide.cancelOperation(nil)
        XCTAssertTrue(window.attachedSheet === guide)
        XCTAssertEqual(guide.section, .system)
        XCTAssertFalse(guide.entries.isEmpty)
        guide.cancelOperation(nil)
        for _ in 0..<30 where window.attachedSheet != nil { try await Task.sleep(nanoseconds: 20_000_000) }
        XCTAssertNil(window.attachedSheet)
        XCTAssertTrue(host.canReceiveLocations)
    }

    @MainActor
    func testGuideUsesMenuShortcuts() async throws {
        _ = NSApplication.shared
        let previous = NSApp.windowsMenu
        defer { NSApp.windowsMenu = previous }
        let menus = TwinlyApp().makeMenu().items.compactMap(\.submenu)
        let keys = menus.flatMap(\.items).filter { !$0.keyEquivalent.isEmpty }.map { item -> String in
            let flags = item.keyEquivalentModifierMask
            return (flags.contains(.shift) ? "⇧" : "") + (flags.contains(.option) ? "⌥" : "")
                + (flags.contains(.command) ? "⌘" : "") + item.keyEquivalent.uppercased()
        }
        for item in Shortcut.all where item.keys.contains("⌘") {
            let chord = item.keys.joined()
            // 文件窗口直接响应的按键和系统面板的跳转按键不在主菜单中。
            if ["⌘↑", "⌘⌫", "⇧⌘G", "⌥⌘V"].contains(chord) { continue }
            XCTAssertTrue(keys.contains(chord), item.title)
        }
    }
}
