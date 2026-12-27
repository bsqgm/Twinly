import AppKit
import XCTest
@testable import Twinly

/// 直接创建应用自己的窗口并渲染内容视图。既不抓取桌面，也不需要系统录屏和辅助功能权限。
final class WindowTests: XCTestCase {
    @MainActor
    func testNarrowListKeepsSizeAndNameColumnsAligned() throws {
        _ = NSApplication.shared
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: root) }
        let pane = BrowserPane(start: root, mode: .list)
        let entry = Entry(url: root.appendingPathComponent("项目"), name: "项目", folder: true,
                          symbolic: false, modified: nil, bytes: 4096, tag: 0)
        pane.board.display([entry], at: root, mode: .list, selection: [], offset: 0)
        let name = try XCTUnwrap(pane.sortHeaders.first { $0.key == .name })
        let modified = try XCTUnwrap(pane.sortHeaders.first { $0.key == .modified })
        let size = try XCTUnwrap(pane.sortHeaders.first { $0.key == .size })
        for w: CGFloat in [600, 405, 404, 340, 310, 309, 250, 225, 224, 560] {
            pane.place(0, 0, w, 480)
            pane.layoutSubtreeIfNeeded()
            let width = pane.board.width
            XCTAssertEqual(modified.isHidden, width < 310)
            XCTAssertEqual(size.isHidden, width < 225)
            XCTAssertLessThan(pane.board.nameRect(pane.board.cell(0)).maxX, name.frame.maxX)
            for header in pane.sortHeaders where !header.isHidden {
                XCTAssertLessThanOrEqual(header.down.frame.maxX, header.bounds.maxX)
            }
            if !size.isHidden {
                XCTAssertEqual(size.frame.maxX, width)
                XCTAssertGreaterThanOrEqual(size.bounds.width, 82)
                XCTAssertEqual(name.frame.maxX, modified.isHidden ? size.frame.minX : modified.frame.minX)
                XCTAssertFalse(pane.board.hitsName(NSPoint(x: size.frame.midX, y: pane.board.cell(0).midY), at: 0))
            }
        }
    }

    @MainActor
    func testAddressBarFollowsAppearanceChanges() throws {
        _ = NSApplication.shared
        for theme in [NSAppearance.Name.aqua, .darkAqua, .aqua] {
            let appearance = try XCTUnwrap(NSAppearance(named: theme))
            appearance.performAsCurrentDrawingAppearance {
                let background = Palette.bar.usingColorSpace(.sRGB)?.brightnessComponent ?? 0.5
                let text = NSColor.labelColor.usingColorSpace(.sRGB)?.brightnessComponent ?? 0.5
                XCTAssertGreaterThan(abs(background - text), 0.6)
            }
        }
    }

    @MainActor
    func testSidebarToolTipsAndTitleBar() async throws {
        _ = NSApplication.shared
        let id = "TwinlySidebar-" + UUID().uuidString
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
        let list = host.root.sidebar.content
        let button = try XCTUnwrap(window.standardWindowButton(.zoomButton))
        host.favorites.place(folder)
        for width: CGFloat in [940, 1420, 1100] {
            autoreleasepool {
                window.setContentSize(NSSize(width: width, height: 600))
                host.root.layoutSubtreeIfNeeded()
                host.root.sidebar.update()
            }
            // 模拟提示延迟触发，等刷新时的临时字符串释放后再请求内容。
            let tag = try XCTUnwrap(list.hints.first { $0.value == folder.path }?.key)
            let owner: NSViewToolTipOwner = list
            XCTAssertEqual(owner.view(list, stringForToolTip: tag, point: .zero, userData: nil), folder.path)
            let zoom = host.root.convert(button.bounds, from: button)
            XCTAssertEqual(zoom.midY, host.root.bar.frame.midY, accuracy: 3)
            XCTAssertGreaterThan(host.root.sidebar.bounds.width - zoom.maxX, 100)
            XCTAssertEqual(list.visibleRect.minY, 0, accuracy: 1)
            // 透明标题栏不能挡住自绘按钮和下方的侧栏列表。
            let frame = try XCTUnwrap(host.root.superview)
            let firstRow = list.convert(NSPoint(x: 45, y: 45), to: frame)
            XCTAssertTrue(frame.hitTest(firstRow) === list)
            for control in host.root.bar.subviews where !control.isHidden {
                let box = frame.convert(control.bounds, from: control)
                let hit = frame.hitTest(NSPoint(x: box.midX, y: box.midY))
                XCTAssertTrue(hit === control || hit?.isDescendant(of: control) == true)
            }
        }
        host.favorites.remove(folder)
        host.root.sidebar.update()
        XCTAssertFalse(list.hints.values.contains(folder.path))
        XCTAssertEqual(list.view(list, stringForToolTip: -1, point: .zero, userData: nil), "")
        host.toggleSidebar()
        host.root.layoutSubtreeIfNeeded()
        let first = try XCTUnwrap(host.root.bar.subviews.first)
        XCTAssertGreaterThan(host.root.convert(first.bounds, from: first).minX, host.root.convert(button.bounds, from: button).maxX)
    }

    @MainActor
    func testMaximizeAndRestoreWindow() async throws {
        _ = NSApplication.shared
        let id = "TwinlyZoom-" + UUID().uuidString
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
        let toolbar = try XCTUnwrap(window.toolbar)
        let root = host.root
        XCTAssertTrue(window.collectionBehavior.contains(.fullScreenNone))
        let screen = try XCTUnwrap(window.screen ?? NSScreen.main)
        let visible = screen.visibleFrame
        let original = visible.insetBy(dx: 50, dy: 40)
        guard original.width >= window.minSize.width, original.height >= window.minSize.height else {
            throw XCTSkip("屏幕不足以区分原始窗口和最大化窗口")
        }
        window.setFrame(original, display: false)
        let saved = window.frame
        XCTAssertEqual(host.windowWillUseStandardFrame(window, defaultFrame: saved), visible)
        let browser = try XCTUnwrap(window as? BrowserWindow)
        func doubleClick(_ point: NSPoint) throws {
            let event = try XCTUnwrap(NSEvent.mouseEvent(with: .leftMouseDown, location: point,
                modifierFlags: [], timestamp: 0, windowNumber: window.windowNumber,
                context: nil, eventNumber: 1, clickCount: 2, pressure: 1))
            window.sendEvent(event)
        }
        let search = root.bar.search
        XCTAssertFalse(browser.isTitleBackground(search.convert(NSPoint(x: 10, y: 10), to: nil)))
        XCTAssertFalse(browser.isTitleBackground(host.left.address.convert(NSPoint(x: 20, y: 20), to: nil)))
        try doubleClick(root.sidebar.convert(NSPoint(x: 110, y: 20), to: nil))
        root.layoutSubtreeIfNeeded()
        XCTAssertEqual(window.frame, visible)
        XCTAssertFalse(window.styleMask.contains(.fullScreen))
        XCTAssertTrue(window.toolbar === toolbar)
        host.toggleSidebar()
        root.layoutSubtreeIfNeeded()
        XCTAssertTrue(root.bar.reserveTitle)
        XCTAssertEqual(root.bar.frame.maxY, host.left.frame.minY)
        try doubleClick(root.bar.convert(NSPoint(x: 140, y: 5), to: nil))
        XCTAssertEqual(window.frame, saved)
    }

    @MainActor
    func testNativeWindowWithIsolatedFiles() async throws {
        _ = NSApplication.shared
        let fm = FileManager.default
        let id = "TwinlyWindow-" + UUID().uuidString
        let temp = fm.temporaryDirectory.appendingPathComponent(id, isDirectory: true)
        let suite = try XCTUnwrap(UserDefaults(suiteName: id))
        let data = temp.appendingPathComponent("Twinly/工作室/项目空间", isDirectory: true)
        let left = data.appendingPathComponent("设计项目", isDirectory: true)
        let right = data.appendingPathComponent("风景摄影", isDirectory: true)
        try fm.createDirectory(at: left, withIntermediateDirectories: true)
        try fm.createDirectory(at: right, withIntermediateDirectories: true)
        defer {
            suite.removePersistentDomain(forName: id)
            try? fm.removeItem(at: temp)
        }
        for name in ["文稿", "参考资料", "素材库"] {
            try fm.createDirectory(at: data.deletingLastPathComponent().appendingPathComponent(name), withIntermediateDirectories: false)
        }
        for (index, name) in ["品牌资产", "界面设计", "图标库", "参考素材", "交付文件"].enumerated() {
            let folder = left.appendingPathComponent(name, isDirectory: true)
            try fm.createDirectory(at: folder, withIntermediateDirectories: false)
            // 从真实的临时文件汇总不同大小，在列表截图中同时保留一个空目录。
            if index < 3 {
                try Data(repeating: 0, count: [1_280_000, 2_750_000, 428_000][index])
                    .write(to: folder.appendingPathComponent("设计草稿.fig"))
            }
        }
        for (index, name) in ["Twinly UI Kit.fig", "Logo 探索.ai", "首页视觉.psd", "设计规范.pdf", "项目说明.md",
                              "配色方案.png", "原型演示.mov", "字体合集.zip", "灵感收集.jpg", "项目排期.xlsx"].enumerated() {
            let file = left.appendingPathComponent(name)
            try Data(repeating: 0, count: (index + 1) * 19780).write(to: file)
            try fm.setAttributes([.modificationDate: Date(timeIntervalSinceNow: -pow(3.0, Double(index)) * 600)], ofItemAtPath: file.path)
        }
        let nested = left.appendingPathComponent("交付文件", isDirectory: true)
        for (i, name) in ["设计规范.pdf", "交付清单.pdf", "README.md"].enumerated() {
            try Data(repeating: 7, count: (i + 1) * 5300).write(to: nested.appendingPathComponent(name))
        }
        let project = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        // 仅在测试进程中读取已归档的照片数据，应用本体不依赖 HTML，也不会执行其中的脚本。
        let proto = try String(contentsOf: project.appendingPathComponent("Prototype/Luma.html"), encoding: .utf8)
        let start = try XCTUnwrap(proto.range(of: "const photos={")?.upperBound)
        let end = try XCTUnwrap(proto[start...].firstIndex(of: "}"))
        let json = Data(("{" + proto[start...end]).utf8)
        let pictures = try JSONDecoder().decode([String: String].self, from: json)
        let names = ["Alpenglow", "Lago", "Monument", "Evergreen", "Ocean", "Aurora", "Dolomites",
                     "Skógafoss", "Sunset", "Milky Way", "Canyon", "Moraine"]
        for (i, key) in [7,9,12,13,16,10,2,19,23,8,3,11].enumerated() {
            let jpeg = try XCTUnwrap(pictures[String(key)]?.split(separator: ",").last)
            try XCTUnwrap(Data(base64Encoded: String(jpeg))).write(to: right.appendingPathComponent(names[i] + ".jpg"))
        }
        let host = TwinlyWindow(leftURL: left, rightURL: right, preferences: suite, isolated: true)
        let window = try XCTUnwrap(host.window)
        defer { window.close() }
        let previousIcon = NSApp.applicationIconImage
        NSApp.applicationIconImage = try XCTUnwrap(TwinlyApp.applicationIcon())
        defer { NSApp.applicationIconImage = previousIcon }
        window.appearance = NSAppearance(named: .aqua)
        window.setContentSize(NSSize(width: 1320, height: 800))
        host.favorites.place(right)
        host.favorites.nameGroup("设计素材")
        host.favorites.place(left, group: host.favorites.groups.first?.id)
        host.saveFavorites()
        // 侧栏齿轮直接打开设置，显示偏好保留在顶部更多菜单。
        let gear = try XCTUnwrap(host.root.sidebar.subviews.compactMap { $0 as? ToolButton }.first { $0.toolTip == L("Twinly 设置") })
        XCTAssertNil(gear.menuForClick)
        XCTAssertNotNil(gear.invoke)
        let settingsTitles = [L("Twinly 设置…"), L("显示隐藏文件"), L("按修改时间着色"), L("紧凑列表"), L("跟随系统外观")]
        let settingsMenu = host.preferencesMenu()
        XCTAssertEqual(settingsMenu.items.filter { !$0.isSeparatorItem }.map(\.title), settingsTitles)
        let nestedSettings = try XCTUnwrap(host.optionsMenu().item(withTitle: L("显示与设置"))?.submenu)
        XCTAssertEqual(nestedSettings.items.map(\.title), settingsMenu.items.map(\.title))
        XCTAssertNil(settingsMenu.item(withTitle: L("查看废纸篓")))
        // 使用同一份应用菜单，覆盖窗口真正启动时的命令绑定。
        let previousMenu = NSApp.windowsMenu
        let app = TwinlyApp()
        let menu = app.makeMenu(host)
        defer { NSApp.windowsMenu = previousMenu; withExtendedLifetime(app) {} }
        XCTAssertTrue(menu.items.contains { $0.submenu?.item(withTitle: L("编辑路径"))?.keyEquivalent == "l" })
        host.start()
        try await waitFor { host.left.board.items.count == 15 && host.right.board.items.count == 12 }
        host.root.layoutSubtreeIfNeeded()
        XCTAssertGreaterThan(host.left.board.bounds.width, 390)
        XCTAssertGreaterThan(host.right.board.countAcross, 1)
        let pane = host.left
        let original = try XCTUnwrap(pane.board.items.firstIndex { $0.name == "设计规范.pdf" })
        pane.board.select(original)
        pane.updateQuickFilter("项目")
        XCTAssertEqual(pane.board.items.count, 2)
        XCTAssertEqual(pane.matchCount.stringValue, L("{0} / {1} 项", 2, 15))
        XCTAssertTrue(pane.board.selected.contains(0))
        XCTAssertTrue(pane.control(pane.seek, textView: NSTextView(frame: .zero), doCommandBy: #selector(NSResponder.moveDown(_:))))
        XCTAssertTrue(pane.board.selected.contains(1))
        host.activate(host.right)
        host.right.updateQuickFilter("o")
        XCTAssertEqual(host.right.board.items.count, 9)
        XCTAssertEqual(pane.board.items.count, 2)
        host.right.stopFinding()
        host.activate(pane)
        pane.updateQuickFilter("没有这样的项目")
        XCTAssertTrue(pane.board.items.isEmpty)
        XCTAssertTrue(pane.board.selected.isEmpty)
        pane.updateQuickFilter("设计")
        let header = try XCTUnwrap(pane.sortHeaders.first { $0.key == .modified })
        header.down.invoke?()
        try await waitFor { !pane.reading }
        host.root.layoutSubtreeIfNeeded()
        XCTAssertTrue(header.down.selected)
        XCTAssertFalse(header.up.selected)
        XCTAssertLessThanOrEqual(header.up.frame.maxX, header.down.frame.minX)
        XCTAssertEqual(pane.board.items.count, 2)
        XCTAssertFalse(pane.seek.frame.intersects(pane.convert(pane.board.bounds, from: pane.board)))
        XCTAssertFalse(pane.seek.frame.intersects(header.frame))
        try draw(host.root, name: "Twinly-QuickFilter")
        window.appearance = NSAppearance(named: .darkAqua)
        try draw(host.root, name: "Twinly-QuickFilter-Dark")
        window.appearance = NSAppearance(named: .aqua)
        pane.address.foldersFirst.invoke?()
        try await waitFor { !pane.reading }
        XCTAssertFalse(pane.tab.foldersFirst)
        XCTAssertTrue(host.right.tab.foldersFirst)
        pane.toggleFoldersFirst()
        pane.sort(.name, ascending: true)
        try await waitFor { !pane.reading && !pane.measuring }
        pane.stopFinding()
        XCTAssertTrue(pane.seek.isHidden)
        XCTAssertEqual(pane.board.items.count, 15)
        XCTAssertEqual(pane.board.selectedItem?.name, "设计规范.pdf")
        // 快速筛选叠加在顶部搜索上，退出只撤销临时条件。
        pane.filter("设计")
        pane.updateQuickFilter(".PDF")
        XCTAssertEqual(pane.board.items.map(\.name), ["设计规范.pdf"])
        pane.clearSearch()
        XCTAssertEqual(pane.tab.query, "设计")
        XCTAssertEqual(pane.board.items.count, 2)
        pane.filter("")
        XCTAssertEqual(pane.board.selectedItem?.name, "设计规范.pdf")
        // 先绘制一次发起可见图片的异步解码，随后只输出测试窗口的内容。
        try draw(host.root)
        try await Task.sleep(nanoseconds: 650_000_000)
        try draw(host.root, name: "Twinly-Light")
        window.appearance = NSAppearance(named: .darkAqua)
        try draw(host.root, name: "Twinly-Dark")
        window.appearance = NSAppearance(named: .aqua)
        // 仅渲染窗口内容视图的编辑状态，图片不包含用户文件和实际访达窗口。
        host.renameSelection()
        XCTAssertTrue(host.inlineName.board === host.left.board)
        if let input = host.inlineName.field.currentEditor() as? NSTextView {
            XCTAssertEqual(input.selectedRange(), NSRange(location: 0, length: ("设计规范" as NSString).length))
        }
        try draw(host.root, name: "Twinly-Rename")
        host.inlineName.cancel()
        host.editName(.favorite(left))
        XCTAssertTrue(host.inlineName.field.superview === host.root.sidebar.content)
        try draw(host.root, name: "Twinly-FavoriteName")
        host.inlineName.cancel()
        host.activate(host.left)
        XCTAssertNotNil(host.left.availableBytes)
        XCTAssertNotNil(host.locationMenu(left, favorite: true).item(withTitle: L("上移")))
        XCTAssertNil(host.locationMenu(left).item(withTitle: L("上移")))
        XCTAssertNotNil(host.itemMenu(host.left.board.selectedURLs, in: left).item(withTitle: L("设置标签"))?.submenu)
        let preview = FilterSheet(pane: host.left)
        preview.panel.appearance = NSAppearance(named: .aqua)
        preview.ext.stringValue = "pdf, md, png"
        preview.deep.state = .on
        preview.changed()
        try await waitFor { preview.matches.count == 6 && preview.apply.isEnabled }
        XCTAssertEqual(host.left.board.items.count, 15)
        try draw(preview.content, name: "Twinly-Filter")
        preview.accept()
        try await waitFor { !host.left.reading && host.left.board.items.count == 6 }
        let matches = host.left.board.items.indices.filter { host.left.board.items[$0].name == "设计规范.pdf" }
        XCTAssertEqual(matches.count, 2)
        let child = try XCTUnwrap(matches.first { host.left.board.items[$0].url.deletingLastPathComponent().lastPathComponent == "交付文件" })
        host.left.board.select(child)
        host.left.reload()
        try await waitFor { !host.left.reading }
        XCTAssertEqual(host.left.board.selectedURLs.count, 1)
        XCTAssertEqual(host.left.board.selectedItem?.url.deletingLastPathComponent().lastPathComponent, "交付文件")
        host.left.clearSearch()
        try await waitFor { !host.left.reading && !host.left.measuring && host.left.board.items.count == 15 }
        XCTAssertTrue(host.left.tab.measureSizes)
        XCTAssertEqual(host.left.board.items.first { $0.name == "交付文件" }?.bytes, 31800)
        host.left.updateQuickFilter("规范")
        host.left.changeMode(.columns)
        XCTAssertEqual(host.left.board.items.count, 1)
        host.left.stopFinding()
        try await waitFor { host.left.parents.last?.items.contains(where: { $0.name == "设计项目" }) == true }
        XCTAssertEqual(host.left.parents.last?.selectedItem?.name, "设计项目")
        window.appearance = NSAppearance(named: .darkAqua)
        host.root.layoutSubtreeIfNeeded()
        try draw(host.root, name: "Twinly-Columns-Dark")
        host.left.changeMode(.list)
        host.root.layoutSubtreeIfNeeded()

        // 第一次点击不能抢先导航或覆盖剪贴板，第二次点击应选中整条路径。
        for pane in [host.right, host.left] {
            let bar = pane.address
            let stamp = host.pasteboard.changeCount
            let point = bar.convert(NSPoint(x: 26, y: 25), to: nil)
            for count in 1...2 {
                for type: NSEvent.EventType in [.leftMouseDown, .leftMouseUp] {
                    let event = try XCTUnwrap(NSEvent.mouseEvent(with: type, location: point, modifierFlags: [],
                        timestamp: Double(count) / 10, windowNumber: window.windowNumber, context: nil,
                        eventNumber: count, clickCount: count, pressure: 1))
                    if type == .leftMouseDown { bar.mouseDown(with: event) } else { bar.mouseUp(with: event) }
                }
            }
            let editor = try XCTUnwrap(window.firstResponder as? NSTextView)
            XCTAssertFalse(bar.resolveButton.isHidden)
            XCTAssertEqual(editor.string, pane.tab.location.path)
            XCTAssertEqual(editor.selectedRange(), NSRange(location: 0, length: editor.string.utf16.count))
            XCTAssertEqual(host.pasteboard.changeCount, stamp)
            editor.doCommand(by: #selector(NSResponder.cancelOperation(_:)))
        }

        // 已选中文件时，点地址栏仍复制本目录。复制所选项目路径则保留每一行的完整名称。
        host.left.address.edit(copy: true)
        XCTAssertEqual(host.pasteboard.string(forType: .string), left.path)
        host.left.address.stopEditing()
        host.left.activate()
        host.left.board.select(0)
        host.left.board.select(2, modifiers: [.command])
        host.copyPaths()
        let chosen = host.left.board.selectedURLs
        XCTAssertEqual(chosen.count, 2)
        XCTAssertEqual(host.pasteboard.string(forType: .string), chosen.map(\.path).joined(separator: "\n"))
        host.copySelection(cut: true)
        XCTAssertEqual(host.cutStamp, host.pasteboard.changeCount)
        XCTAssertEqual(Clipboard.urls(host.pasteboard).map(\.path), chosen.map(\.path))
        host.copyPaths()
        XCTAssertNil(host.cutStamp)
        let saved = try XCTUnwrap(suite.data(forKey: "favorites"))
        XCTAssertEqual(try JSONDecoder().decode(Favorites.self, from: saved), host.favorites)

        let folder = left.appendingPathComponent("交付文件", isDirectory: true)
        host.left.go(folder)
        try await waitFor { host.left.tab.location.path == folder.path }
        XCTAssertEqual(host.left.tab.back.last?.path, left.path)
        XCTAssertEqual(host.left.tab.location.deletingLastPathComponent().standardizedFileURL.path, left.path)
        host.left.back()
        try await waitFor { host.left.board.items.count == 15 }
        XCTAssertEqual(host.left.tab.location.path, left.path)
        XCTAssertTrue(host.left.board.items.contains { $0.name == "交付文件" })
        XCTAssertEqual(host.left.board.selectedItem?.name, "交付文件")
        host.left.forward()
        try await waitFor { host.left.tab.location.path == folder.path }
        // 模拟快速连续导航，最后一次请求拥有最终视图。
        host.left.go(data)
        host.left.go(right)
        host.left.go(left)
        try await waitFor { host.left.tab.location.path == left.path && host.left.board.items.count == 15 }
        // 展开后取消拖拽，目录、选中项都应还原。目录枚举完成前移走也不应出现迟到的展开。
        host.left.board.select(2)
        let oldSelection = host.left.board.selectedURLs
        host.left.springOpen(folder, on: host.left.board) {}
        try await waitFor { host.left.hasSpring(on: host.left.board) }
        XCTAssertEqual(host.left.board.location.path, folder.path)
        host.left.cancelSpring(on: host.left.board)
        XCTAssertEqual(host.left.board.location.path, left.path)
        XCTAssertEqual(host.left.board.selectedURLs, oldSelection)
        host.left.springOpen(folder, on: host.left.board) { XCTFail("应丢弃鼠标移走后返回的结果") }
        host.left.cancelPendingSpring()
        host.left.addTab(right)
        try await waitFor { host.left.board.items.count == 12 }
        host.left.closeTab(1)
        try await waitFor { host.left.board.items.count == 15 }
        host.left.reopen()
        try await waitFor { host.left.board.items.count == 12 }
        XCTAssertEqual(host.left.board.items.count, host.right.board.items.count)
        // 新窗口只还原用户固定的标签页和收藏，选择、搜索和访问历史均不跨窗口保存。
        host.left.book.togglePin(1)
        host.savePins()
        let next = TwinlyWindow(leftURL: data, rightURL: left, preferences: suite, isolated: true)
        XCTAssertEqual(next.left.book.items.count, 1)
        XCTAssertEqual(next.left.tab.location.path, right.path)
        XCTAssertTrue(next.left.tab.pinned)
        XCTAssertTrue(next.visits.urls.isEmpty)
        XCTAssertEqual(next.favorites, host.favorites)
        next.window?.close()
        host.left.book.togglePin(0)
        host.savePins()
        XCTAssertNil(suite.data(forKey: "pinnedTabs"))
        host.toggleInfo()
        window.setContentSize(NSSize(width: 950, height: 575))
        host.root.layoutSubtreeIfNeeded()
        XCTAssertGreaterThan(host.right.board.bounds.width, 225)
        host.left.board.select(0)
        // 让最窄双栏中的右侧网格给滑杆留出空间后，仍能完整展示容量和单位。
        let footer = host.right.footerText(width: 170)
        let free = try XCTUnwrap(host.right.availableBytes)
        XCTAssertTrue(footer.contains(L("可用 ") + ByteCountFormatter.string(fromByteCount: free, countStyle: .file)))
        XCTAssertLessThanOrEqual((footer as NSString).size(withAttributes: [.font: NSFont.systemFont(ofSize: 11.5)]).width, 170)
        host.root.notice.message = ""
        try draw(host.root, name: "Twinly-Compact")
    }

    @MainActor
    func testFolderSizesFollowNavigationWithoutBlockingFileActions() async throws {
        _ = NSApplication.shared
        let id = "TwinlySizes-" + UUID().uuidString
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent(id, isDirectory: true)
        let suite = try XCTUnwrap(UserDefaults(suiteName: id))
        let a = root.appendingPathComponent("甲", isDirectory: true)
        let b = root.appendingPathComponent("乙", isDirectory: true)
        let child = a.appendingPathComponent("子目录", isDirectory: true)
        try fm.createDirectory(at: child, withIntermediateDirectories: true)
        defer {
            suite.removePersistentDomain(forName: id)
            try? fm.removeItem(at: root)
        }
        try fm.createDirectory(at: b, withIntermediateDirectories: false)
        try Data(repeating: 7, count: 120).write(to: child.appendingPathComponent("示例"))
        try Data(repeating: 7, count: 50).write(to: a.appendingPathComponent(".隐藏"))
        try Data(repeating: 7, count: 10).write(to: b.appendingPathComponent("文件"))
        let host = TwinlyWindow(leftURL: root, rightURL: root, preferences: suite, isolated: true)
        defer { host.window?.close() }
        let pane = host.left
        host.toggleDual()
        host.start()
        try await waitFor { !pane.reading && pane.board.items.count == 2 }
        XCTAssertTrue(pane.canWriteHere)
        try await waitFor { !host.right.reading }
        XCTAssertFalse(host.right.measuring)
        XCTAssertTrue(host.right.loadedEntries.allSatisfy { $0.bytes == nil })
        host.toggleDual()
        let index = try XCTUnwrap(pane.board.items.firstIndex { $0.name == "甲" })
        pane.board.select(index)
        let preview = Listing(entries: pane.loadedEntries, available: pane.availableBytes)
        let version = pane.listingVersion
        let sheet = FilterSheet(pane: pane)
        host.filterSheet = sheet
        sheet.keyword.stringValue = "甲"
        sheet.changed()
        try await waitFor { !pane.measuring && !host.right.measuring && !host.right.reading }
        try await waitFor { sheet.apply.isEnabled && sheet.matches.first?.bytes == 120 }
        XCTAssertEqual(sheet.matches.map(\.name), ["甲"])
        XCTAssertEqual(sheet.keyword.stringValue, "甲")
        sheet.cancelWork()
        host.filterSheet = nil
        XCTAssertEqual(pane.board.selectedItem?.bytes, 120)
        XCTAssertEqual(pane.board.selectedSize, ByteCountFormatter.string(fromByteCount: 120, countStyle: .file))
        XCTAssertEqual(pane.board.selectedItem?.contentCount, 1)
        pane.applyPreview(preview, version: version, filter: SearchFilter(), query: "甲")
        XCTAssertEqual(pane.board.items.first?.bytes, 120)
        pane.clearSearch()
        pane.sort(.size, ascending: true)
        try await waitFor { !pane.reading }
        XCTAssertFalse(pane.measuring, "排序应复用已算出的大小")
        XCTAssertEqual(pane.board.items.map(\.bytes), [10, 120])
        pane.board.select(1)
        let menu = host.optionsMenu()
        let toggle = try XCTUnwrap(menu.item(withTitle: L("统计此目录下的文件夹大小")))
        menu.performActionForItem(at: menu.index(of: toggle))
        try await waitFor { !pane.reading }
        XCTAssertFalse(pane.tab.measureSizes)
        XCTAssertFalse(pane.measuring)
        XCTAssertEqual(pane.board.selectedItem?.name, "甲")
        XCTAssertNil(pane.board.selectedItem?.bytes)
        XCTAssertEqual(pane.board.selectedSize, L("未统计"))
        XCTAssertTrue(host.right.tab.measureSizes)
        XCTAssertEqual(host.right.board.items.first { $0.name == "甲" }?.bytes, 120)
        pane.reload()
        try await waitFor { !pane.reading }
        XCTAssertFalse(pane.tab.measureSizes)
        pane.go(a)
        try await waitFor { !pane.reading && !pane.measuring }
        XCTAssertTrue(pane.tab.measureSizes)
        XCTAssertEqual(pane.board.items.first?.bytes, 120)
        pane.back()
        try await waitFor { !pane.reading && !pane.measuring }
        XCTAssertEqual(pane.board.selectedItem?.bytes, 120)
        host.toggleHidden()
        try await waitFor { !pane.reading && !pane.measuring }
        XCTAssertEqual(pane.board.selectedItem?.bytes, 170)
        pane.showCollection(.recent)
        try await waitFor { !pane.reading }
        XCTAssertFalse(pane.tab.measureSizes)
        XCTAssertFalse(pane.measuring)
        pane.toggleMeasurement()
        XCTAssertFalse(pane.tab.measureSizes)
        pane.back()
        try await waitFor { !pane.reading }
        pane.go(b)
        try await waitFor { !pane.reading && !pane.measuring }
        XCTAssertTrue(pane.tab.measureSizes)
        XCTAssertEqual(pane.board.items.map(\.name), ["文件"])
        XCTAssertEqual(pane.board.items.first?.bytes, 10)
    }

    /// 从真实窗口提交任务，再检查异步刷新、独立的聚合列表和撤销记录。隔离模式禁止查询
    /// 个人 Spotlight 和使用系统废纸篓，测试中的暂存目录只保存本次创建的临时文件。
    @MainActor
    func testCollectionsAndUndoInNativeWindow() async throws {
        _ = NSApplication.shared
        let fm = FileManager.default
        let id = "TwinlySelections-" + UUID().uuidString
        let temp = fm.temporaryDirectory.appendingPathComponent(id, isDirectory: true)
        let suite = try XCTUnwrap(UserDefaults(suiteName: id))
        let root = temp.appendingPathComponent("文件", isDirectory: true)
        let recycling = temp.appendingPathComponent("回收", isDirectory: true)
        try fm.createDirectory(at: root, withIntermediateDirectories: true)
        try fm.createDirectory(at: recycling, withIntermediateDirectories: true)
        defer {
            suite.removePersistentDomain(forName: id)
            try? fm.removeItem(at: temp)
        }
        let a = root.appendingPathComponent("第一个.txt"), b = root.appendingPathComponent("第二个.txt")
        try Data(repeating: 3, count: 900).write(to: a)
        try Data(repeating: 5, count: 300).write(to: b)
        let host = TwinlyWindow(leftURL: root, rightURL: root, preferences: suite, isolated: true)
        defer { host.window?.close() }
        host.recycleBin = RecycleBin { url in
            let out = recycling.appendingPathComponent(url.lastPathComponent)
            try fm.moveItem(at: url, to: out)
            return out
        }
        let pane = host.left
        host.start()
        try await waitFor { !pane.reading && pane.board.items.count == 2 }
        pane.board.selectAll()
        XCTAssertEqual(pane.board.selectedSize, ByteCountFormatter.string(fromByteCount: 1200, countStyle: .file))
        host.recentFiles.record(a)
        pane.showCollection(.recent)
        try await waitFor { !pane.reading && pane.board.items.count == 1 }
        XCTAssertFalse(pane.canWriteHere)
        XCTAssertEqual(pane.board.items.first?.name, "第一个.txt")
        host.run(.color([a], 4))
        try await waitFor { !host.running && !pane.reading }
        XCTAssertEqual(try ColorState.read(a).color, 4)
        XCTAssertTrue(host.coloredFiles.contains(a))
        XCTAssertEqual(pane.board.items.first?.tag, 4)
        pane.showCollection(.color(4))
        try await waitFor { !pane.reading }
        XCTAssertEqual(pane.board.items.map(\.name), ["第一个.txt"])
        host.undoMove()
        try await waitFor { !host.running && !pane.reading }
        XCTAssertEqual(pane.board.items.count, 0)
        pane.back()
        try await waitFor { !pane.reading && pane.board.items.count == 2 }
        host.run(.trash([a]))
        try await waitFor { !host.running && !pane.reading && pane.board.items.count == 1 }
        XCTAssertNotNil(suite.data(forKey: "trashIndex"))
        pane.showCollection(.trash)
        try await waitFor { !pane.reading && pane.board.items.count == 1 }
        pane.board.select(0)
        XCTAssertEqual(pane.board.selectedItem?.name, a.lastPathComponent)
        XCTAssertNotNil(host.trashMenu(pane.board.selectedURLs).item(withTitle: L("还原到原位置")))
        host.restoreSelected()
        try await waitFor { !host.running && !pane.reading && pane.board.items.isEmpty }
        XCTAssertNil(suite.data(forKey: "trashIndex"))
        XCTAssertEqual(try Data(contentsOf: a).count, 900)
        XCTAssertEqual(host.undoSteps.latest?.title, L("还原"))
        host.undoMove()
        try await waitFor { !host.running && !pane.reading && pane.board.items.count == 1 }
        XCTAssertNil(Identity(a))
        XCTAssertNotNil(Identity(b))
    }


    /// 用鼠标事件直接调用画布响应函数，不向窗口服务器投递事件，也不移动鼠标或抓取桌面。
    @MainActor
    private func click(_ view: NSView, at point: NSPoint, count: Int = 1, flags: NSEvent.ModifierFlags = []) throws {
        let window = try XCTUnwrap(view.window)
        let location = view.convert(point, to: nil)
        for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
            let event = try XCTUnwrap(NSEvent.mouseEvent(with: type, location: location, modifierFlags: flags,
                                                       timestamp: ProcessInfo.processInfo.systemUptime,
                                                       windowNumber: window.windowNumber, context: nil, eventNumber: 1,
                                                       clickCount: count, pressure: type == .leftMouseDown ? 1 : 0))
            if type == .leftMouseDown { view.mouseDown(with: event) }
            else { view.mouseUp(with: event) }
        }
    }

    @MainActor
    func testRenameAndFinderNavigationInWindow() async throws {
        _ = NSApplication.shared
        let fm = FileManager.default
        let id = "TwinlyInline-" + UUID().uuidString
        let temp = fm.temporaryDirectory.appendingPathComponent(id, isDirectory: true)
        // 把两级上级分栏也留在本次创建的目录树内。
        let root = temp.appendingPathComponent("工作室/设计", isDirectory: true)
        let suite = try XCTUnwrap(UserDefaults(suiteName: id))
        let folder = root.appendingPathComponent("交付.2026", isDirectory: true)
        try fm.createDirectory(at: folder, withIntermediateDirectories: true)
        defer {
            suite.removePersistentDomain(forName: id)
            try? fm.removeItem(at: temp)
        }
        let a = root.appendingPathComponent("设计图.初稿.txt"), b = root.appendingPathComponent("占用.txt")
        let destination = root.appendingPathComponent("最终稿.txt")
        try Data([11]).write(to: a)
        try Data([12]).write(to: b)
        let host = TwinlyWindow(leftURL: root, rightURL: folder, preferences: suite, isolated: true)
        let window = try XCTUnwrap(host.window)
        defer { window.close() }
        let pane = host.left, board = pane.board, edit = host.inlineName
        window.setContentSize(NSSize(width: 1220, height: 740))
        host.start()
        try await waitFor { !pane.reading && !host.right.reading && board.items.count == 3 }
        host.root.layoutSubtreeIfNeeded()
        let item = try XCTUnwrap(board.items.firstIndex { $0.name == a.lastPathComponent })
        let row = board.cell(item), label = board.nameRect(row)
        let name = NSPoint(x: label.minX + 10, y: label.midY)
        let icon = NSPoint(x: row.minX + 15, y: row.midY)
        XCTAssertTrue(board.hitsName(name, at: item))
        XCTAssertFalse(board.hitsName(icon, at: item))
        XCTAssertFalse(board.hitsName(NSPoint(x: row.maxX - 9, y: row.midY), at: item))

        // 第一次选中、再点图标都不会进入编辑。慢点名称才出现原地编辑框。
        try click(board.canvas, at: name)
        XCTAssertEqual(board.selectedItem?.name, a.lastPathComponent)
        try click(board.canvas, at: icon)
        let interval = UInt64((NSEvent.doubleClickInterval + 0.08) * 1_000_000_000)
        try await Task.sleep(nanoseconds: interval)
        XCTAssertNil(edit.board)
        try click(board.canvas, at: name)
        XCTAssertNil(edit.board)
        try await waitFor { edit.board === board }
        XCTAssertTrue(edit.field.superview === board.canvas)
        XCTAssertTrue(row.contains(edit.field.frame))
        XCTAssertNil(window.attachedSheet)
        // 目录更新不能使刚输入的名称消失。非法输入和同名冲突留在原处，不触发文件任务或警告框。
        pane.scheduleRefresh()
        try await Task.sleep(nanoseconds: 360_000_000)
        XCTAssertTrue(edit.board === board)
        edit.commit("../错误")
        XCTAssertTrue(edit.invalid)
        edit.commit(b.lastPathComponent)
        XCTAssertTrue(edit.invalid)
        XCTAssertFalse(host.running)
        XCTAssertTrue(edit.board === board)
        XCTAssertNil(window.attachedSheet)
        XCTAssertEqual(try Data(contentsOf: b), Data([12]))
        let text = NSTextView(frame: .zero)
        text.string = destination.lastPathComponent
        XCTAssertTrue(edit.control(edit.field, textView: text, doCommandBy: #selector(NSResponder.insertNewline(_:))))
        try await waitFor { !host.running && !pane.reading && board.selectedItem?.name == destination.lastPathComponent }
        XCTAssertNil(edit.board)
        XCTAssertEqual(try Data(contentsOf: destination), Data([11]))
        XCTAssertNil(Identity(a))
        XCTAssertEqual(host.undoSteps.steps.count, 1)
        host.undoMove()
        try await waitFor { !host.running && !pane.reading && board.selectedItem?.name == a.lastPathComponent }
        XCTAssertNil(Identity(destination))
        XCTAssertEqual(try Data(contentsOf: a), Data([11]))

        // F2 与右键菜单走同一入口，切换视图后编辑框仍位于对应名称区域。
        for view in [ViewMode.grid, .columns, .list] {
            pane.changeMode(view)
            host.root.layoutSubtreeIfNeeded()
            host.renameSelection()
            XCTAssertTrue(edit.board === board)
            let index = try XCTUnwrap(board.selected.first)
            XCTAssertTrue(board.nameRect(board.cell(index)).intersects(edit.field.frame))
            XCTAssertTrue(edit.control(edit.field, textView: text, doCommandBy: #selector(NSResponder.cancelOperation(_:))))
            XCTAssertNil(edit.board)
            XCTAssertFalse(host.running)
        }
        XCTAssertNotNil(host.itemMenu(board.selectedURLs, in: root).item(withTitle: L("重命名")))
        XCTAssertTrue(host.undoSteps.steps.isEmpty)

        // 已选中的文件夹上快速双击应直接进入。迟到的定时任务不能落在新目录中的同一行。
        let dir = try XCTUnwrap(board.items.firstIndex { $0.name == folder.lastPathComponent })
        board.select(dir)
        let title = board.nameRect(board.cell(dir))
        let point = NSPoint(x: title.minX + 8, y: title.midY)
        try click(board.canvas, at: point)
        try click(board.canvas, at: point, count: 2)
        try await waitFor { !pane.reading && pane.tab.location.lastPathComponent == folder.lastPathComponent }
        try await Task.sleep(nanoseconds: interval)
        XCTAssertNil(edit.board)

        // 主动发送 Finder 选择后保留原标签页，重复定位只更新已有标签页，不运行任何文件。
        let previous = pane.tab
        host.showFromFinder([a, b, a])
        try await waitFor { !pane.reading && board.selected.count == 2 }
        XCTAssertTrue(pane.book.items.contains { $0 === previous })
        XCTAssertEqual(Set(board.selectedURLs.map(\.lastPathComponent)), [a.lastPathComponent, b.lastPathComponent])
        XCTAssertEqual(host.right.tab.location.path, folder.standardizedFileURL.path)
        let count = pane.book.items.count
        host.showFromFinder([b])
        try await waitFor { !pane.reading && board.selected.count == 1 && board.selectedItem?.name == b.lastPathComponent }
        XCTAssertEqual(pane.book.items.count, count)
        XCTAssertTrue(host.undoSteps.steps.isEmpty)
        XCTAssertTrue(host.recentFiles.urls.isEmpty)
        // 地址栏区分单击和拖动后，普通点击依然复制目录而非当前选中的文件。
        host.root.layoutSubtreeIfNeeded()
        // 地址栏会先等待系统双击判定。点击最左侧留白，避免窄栏模式下命中父目录。
        let expected = pane.tab.location.path
        try click(pane.address, at: NSPoint(x: pane.address.bounds.width <= 460 ? 9 : 14, y: 22))
        try await waitFor { host.pasteboard.string(forType: .string) == expected }
        XCTAssertEqual(pane.tab.location.path, expected)
    }

    @MainActor
    private func waitFor(line: UInt = #line, _ condition: @MainActor () -> Bool) async throws {
        for _ in 0..<160 {
            if condition() { return }
            try await Task.sleep(nanoseconds: 30_000_000)
        }
        throw FileIssue("等待原生视图更新超时，检查测试第 \(line) 行的条件")
    }

    @MainActor
    private func draw(_ view: NSView, name: String? = nil) throws {
        view.layoutSubtreeIfNeeded()
        let bitmap = try XCTUnwrap(view.bitmapImageRepForCachingDisplay(in: view.bounds))
        view.cacheDisplay(in: view.bounds, to: bitmap)
        if name == "Twinly-Filter" {
            XCTAssertGreaterThanOrEqual(bitmap.pixelsWide, 660)
            XCTAssertGreaterThanOrEqual(bitmap.pixelsHigh, 508)
        } else { XCTAssertGreaterThan(bitmap.pixelsWide, 800) }
        guard let name, let path = ProcessInfo.processInfo.environment["TWINLY_PREVIEWS"] else { return }
        let dir = URL(fileURLWithPath: path, isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        // 隔离窗口没有桌面衬底。在原生窗口的逻辑尺寸上绘制不透明底色，
        // 避免透明侧栏放到深色文档中看不清，也让截图不随测试机的缩放比例变化。
        let output = try XCTUnwrap(NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(view.bounds.width),
            pixelsHigh: Int(view.bounds.height), bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true,
            isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0))
        let context = try XCTUnwrap(NSGraphicsContext(bitmapImageRep: output))
        let sidebar = (view as? WindowContent)?.sidebar
        // 离屏缓存可能跳过半透明材质内的滚动层，单独取同一个原生列表的可见部分。
        let list = sidebar?.isHidden == false ? sidebar?.content : nil
        let rows = list.flatMap { $0.bitmapImageRepForCachingDisplay(in: $0.visibleRect) }
        if let list, let rows { list.cacheDisplay(in: list.visibleRect, to: rows) }
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = context
        view.effectiveAppearance.performAsCurrentDrawingAppearance {
            NSColor.textBackgroundColor.setFill()
            NSRect(origin: .zero, size: view.bounds.size).fill()
            if let sidebar, !sidebar.isHidden {
                NSColor.controlAccentColor.withAlphaComponent(0.055).setFill()
                sidebar.frame.fill()
            }
            context.imageInterpolation = .high
            bitmap.draw(in: NSRect(origin: .zero, size: view.bounds.size), from: .zero,
                        operation: .sourceOver, fraction: 1, respectFlipped: false, hints: nil)
            if let list, let rows {
                var area = list.convert(list.visibleRect, to: view)
                area.origin.y = view.bounds.maxY - area.maxY
                NSColor.textBackgroundColor.setFill()
                area.fill()
                NSColor.controlAccentColor.withAlphaComponent(0.055).setFill()
                area.fill()
                rows.draw(in: area, from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: false, hints: nil)
            }
        }
        NSGraphicsContext.restoreGraphicsState()
        let data = try XCTUnwrap(output.representation(using: .png, properties: [:]))
        try data.write(to: dir.appendingPathComponent(name + ".png"))
    }
}
