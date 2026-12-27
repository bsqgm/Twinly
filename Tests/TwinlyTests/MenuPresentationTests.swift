import AppKit
import XCTest
@testable import Twinly

/// 只检查隔离窗口内的原生菜单。没有真实文件操作，不启动外部应用，也不向桌面发送事件。
final class MenuPresentationTests: XCTestCase {
    @MainActor
    private func withWindow(_ body: @MainActor (TwinlyWindow, NSMenu) throws -> Void) throws {
        _ = NSApplication.shared
        let id = "TwinlyMenu-" + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: id))
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(id, isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: false)
        let previous = NSApp.windowsMenu
        let apps = FolderApplications(defaults: defaults, lookup: { _ in nil })
        let owner = BrowserWindows(defaults: defaults, isolated: true, left: root, right: root, folderApps: apps)
        let host = TwinlyWindow(leftURL: root, rightURL: root, preferences: defaults, isolated: true, owner: owner)
        defer {
            host.window?.close()
            NSApp.windowsMenu = previous
            defaults.removePersistentDomain(forName: id)
            try? FileManager.default.removeItem(at: root)
        }
        try withExtendedLifetime(TwinlyApp()) { app in
            try body(host, app.makeMenu(host))
        }
    }

    @MainActor
    private func control(in view: NSView) throws -> ToolButton {
        try XCTUnwrap(view.subviews.compactMap { $0 as? ToolButton }.first { $0.menuForClick != nil })
    }

    @MainActor
    private func checkStatus(_ item: NSMenuItem, _ text: String, _ state: NSControl.StateValue) {
        XCTAssertEqual(item.state, state, item.title)
        XCTAssertFalse(item.menu?.showsStateColumn ?? true, item.title)
        XCTAssertNil(item.view, item.title)
        if #available(macOS 14.0, *) {
            XCTAssertEqual(item.badge?.stringValue, text, item.title)
        } else {
            XCTAssertEqual(item.attributedTitle?.string, item.title + "　" + text)
        }
    }

    @MainActor
    private func checkIcons(_ menu: NSMenu) throws {
        for item in menu.items where !item.isSeparatorItem {
            let image = try XCTUnwrap(item.image, item.title)
            XCTAssertEqual(image.size, NSSize(width: 16, height: 16), item.title)
            if let child = item.submenu {
                // 子菜单由 AppKit 跟踪，不能顺带触发一条空的业务命令。
                XCTAssertFalse(item is CommandItem, item.title)
                XCTAssertTrue(child.supermenu === menu, item.title)
                XCTAssertFalse(item.target === item, item.title)
                try checkIcons(child)
            }
        }
    }

    @MainActor
    func testSizeSwitchTracksTheActivePaneAcrossThreeMenus() async throws {
        try withWindow { host, main in
            let view = try XCTUnwrap(main.items.compactMap(\.submenu).first { $0.title == L("显示") })
            let sort = try control(in: host.left.address)
            let initial = host.left.tab.measureSizes
            let other = host.right.tab.measureSizes
            for on in [initial, !initial] {
                let more = host.optionsMenu()
                let command = try XCTUnwrap(more.item(withTitle: L("统计此目录下的文件夹大小")))
                let order = try XCTUnwrap(sort.menuForClick?())
                view.delegate?.menuNeedsUpdate?(view)
                for entry in [command, try XCTUnwrap(order.item(withTitle: L("统计文件夹大小"))),
                              try XCTUnwrap(view.item(withTitle: L("切换文件夹大小统计")))] {
                    XCTAssertTrue(entry.isEnabled)
                    XCTAssertEqual(entry.image?.isTemplate, true)
                    checkStatus(entry, on ? L("已开启") : L("已关闭"), on ? .on : .off)
                }
                host.left.address.layoutSubtreeIfNeeded()
                XCTAssertFalse(sort.selected)
                more.performActionForItem(at: more.index(of: command))
                XCTAssertEqual(host.left.tab.measureSizes, !on)
                XCTAssertEqual(host.right.tab.measureSizes, other)
            }
            host.activate(host.right)
            for scope in [CollectionScope.recent, .trash, .color(3)] {
                host.right.tab.scope = scope
                let more = host.optionsMenu()
                try checkIcons(more)
                let order = try XCTUnwrap(try control(in: host.right.address).menuForClick?())
                view.delegate?.menuNeedsUpdate?(view)
                for item in [more.item(withTitle: L("统计此目录下的文件夹大小")), order.item(withTitle: L("统计文件夹大小")),
                             view.item(withTitle: L("切换文件夹大小统计"))] {
                    let entry = try XCTUnwrap(item)
                    XCTAssertFalse(entry.isEnabled)
                    checkStatus(entry, L("已关闭"), .off)
                }
            }
        }
    }

    @MainActor
    func testMenusKeepIconsForDisabledItemsAndSubmenus() async throws {
        try withWindow { host, main in
            let pane = host.left, folder = pane.tab.location
            let file = folder.appendingPathComponent("示例.txt")
            host.visits.record(folder)
            host.favorites.place(folder)
            host.favorites.nameGroup("工作")
            pane.tab.filter.kind = .files
            let moved = Relocation(file, folder.appendingPathComponent("回收项"), trashed: true)
            host.undoSteps.finish(.trash([file]), result: JobResult(moved: [moved]), undoing: false)

            let more = host.optionsMenu()
            let reopen = try XCTUnwrap(more.item(withTitle: L("恢复关闭的标签页")))
            XCTAssertFalse(reopen.isEnabled)
            XCTAssertEqual(reopen.image?.isTemplate, true)
            XCTAssertEqual(reopen.keyEquivalent, "t")
            let order = try XCTUnwrap(try control(in: pane.address).menuForClick?())
            let tabs = try XCTUnwrap(try control(in: pane.tabs).menuForClick?())
            let menus = [more, order, tabs, host.historyMenu(), host.creationMenu(), host.locationMenu(folder, favorite: true),
                         host.itemMenu([file], in: folder), host.itemMenu([], in: folder), host.trashMenu([file]),
                         host.applicationMenu(for: folder)]
            for menu in menus { try checkIcons(menu) }
            for menu in main.items.compactMap(\.submenu) { try checkIcons(menu) }
            for menu in [more, order] {
                let filter = try XCTUnwrap(menu.item(withTitle: L("筛选与子目录搜索…")))
                XCTAssertEqual(filter.state, .off)
                XCTAssertNotNil(menu.item(withTitle: L("清除筛选")))
            }
            checkStatus(try XCTUnwrap(order.item(withTitle: Order.name.title)), "✓", .on)
            checkStatus(try XCTUnwrap(order.item(withTitle: L("升序"))), "✓", .on)
            checkStatus(try XCTUnwrap(order.item(withTitle: L("文件夹置顶"))), L("已开启"), .on)
            let hidden = try XCTUnwrap(order.item(withTitle: L("显示隐藏文件")))
            checkStatus(hidden, L("已关闭"), .off)
            XCTAssertEqual(hidden.keyEquivalent, ".")
            let groups = try XCTUnwrap(host.locationMenu(folder).item(withTitle: L("移至分组"))?.submenu)
            checkStatus(try XCTUnwrap(groups.item(withTitle: L("未分组"))), "✓", .on)
        }
    }

    @MainActor
    func testRepeatedParentSelectionDoesNotRunACommand() async throws {
        try withWindow { host, _ in
            let more = host.optionsMenu()
            let settings = try XCTUnwrap(more.item(withTitle: L("显示与设置")))
            let child = try XCTUnwrap(settings.submenu)
            let old = host.ageColors
            for _ in 0..<2 { more.performActionForItem(at: more.index(of: settings)) }
            XCTAssertTrue(settings.submenu === child)
            XCTAssertEqual(host.ageColors, old)
            let toggle = try XCTUnwrap(child.item(withTitle: L("按修改时间着色")))
            child.performActionForItem(at: child.index(of: toggle))
            XCTAssertEqual(host.ageColors, !old)
        }
    }

    @MainActor
    func testColorTagsKeepTheirColorsAndMixedState() async throws {
        try withWindow { host, _ in
            let folder = host.active.tab.location
            let entries = [6, 3].map { tag in
                Entry(url: folder.appendingPathComponent("标签-\(tag)"), name: "标签-\(tag)",
                      folder: false, symbolic: false, modified: nil, bytes: 0, tag: tag)
            }
            host.active.board.display(entries, at: folder, mode: .list, selection: [], offset: 0)
            let labels = host.labelMenu(entries.map(\.url))
            try checkIcons(labels)
            for tag in [6, 3] {
                let item = try XCTUnwrap(labels.item(withTitle: host.favorites.labelTitle(tag)))
                XCTAssertEqual(item.image?.isTemplate, false)
                checkStatus(item, "−", .mixed)
            }
        }
    }
}
