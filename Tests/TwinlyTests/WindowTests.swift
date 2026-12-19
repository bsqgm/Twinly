import AppKit
import XCTest
@testable import Twinly

/// 直接创建应用自己的窗口并渲染内容视图。既不抓取桌面，也不需要系统录屏和辅助功能权限。
final class WindowTests: XCTestCase {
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
        for name in ["品牌资产", "界面设计", "图标库", "参考素材", "交付文件"] {
            try fm.createDirectory(at: left.appendingPathComponent(name), withIntermediateDirectories: false)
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
        NSApp.applicationIconImage = NSImage(contentsOf: project.appendingPathComponent("Resources/Twinly.png"))
        window.appearance = NSAppearance(named: .aqua)
        window.setContentSize(NSSize(width: 1320, height: 800))
        host.favorites.place(right)
        host.favorites.nameGroup("设计素材")
        host.favorites.place(left, group: host.favorites.groups.first?.id)
        host.saveFavorites()
        // 使用同一份应用菜单，覆盖窗口真正启动时的命令绑定。
        let previousMenu = NSApp.windowsMenu
        let menu = TwinlyApp().makeMenu(host)
        defer { NSApp.windowsMenu = previousMenu }
        XCTAssertTrue(menu.items.contains { $0.submenu?.item(withTitle: "编辑路径")?.keyEquivalent == "l" })
        host.start()
        try await waitFor { host.left.board.items.count == 15 && host.right.board.items.count == 12 }
        host.root.layoutSubtreeIfNeeded()
        XCTAssertGreaterThan(host.left.board.bounds.width, 390)
        XCTAssertGreaterThan(host.right.board.countAcross, 1)
        host.left.locate("规范")
        XCTAssertEqual(host.left.board.selectedItem?.name, "设计规范.pdf")
        host.left.stopFinding()
        // 先绘制一次发起可见图片的异步解码，随后只输出测试窗口的内容。
        try draw(host.root)
        try await Task.sleep(nanoseconds: 650_000_000)
        try draw(host.root, name: "Twinly-Light")
        XCTAssertNotNil(host.left.availableBytes)
        XCTAssertNotNil(host.locationMenu(left).item(withTitle: "上移"))
        XCTAssertNotNil(host.itemMenu(host.left.board.selectedURLs, in: left).item(withTitle: "设置标签")?.submenu)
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
        try await waitFor { !host.left.reading && host.left.board.items.count == 15 }
        host.left.toggleMeasurement()
        try await waitFor { !host.left.reading }
        XCTAssertEqual(host.left.board.items.first { $0.name == "交付文件" }?.bytes, 31800)
        host.left.locate("规范")
        host.left.stopFinding()
        host.left.changeMode(.columns)
        try await waitFor { host.left.parents.last?.items.contains(where: { $0.name == "设计项目" }) == true }
        XCTAssertEqual(host.left.parents.last?.selectedItem?.name, "设计项目")
        window.appearance = NSAppearance(named: .darkAqua)
        host.root.layoutSubtreeIfNeeded()
        try draw(host.root, name: "Twinly-Dark")
        host.left.changeMode(.list)
        host.root.layoutSubtreeIfNeeded()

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
        XCTAssertTrue(footer.contains("可用 " + ByteCountFormatter.string(fromByteCount: free, countStyle: .file)))
        XCTAssertLessThanOrEqual((footer as NSString).size(withAttributes: [.font: NSFont.systemFont(ofSize: 11.5)]).width, 170)
        host.root.notice.message = ""
        try draw(host.root, name: "Twinly-Compact")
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
        XCTAssertNotNil(host.trashMenu(pane.board.selectedURLs).item(withTitle: "还原到原位置"))
        host.restoreSelected()
        try await waitFor { !host.running && !pane.reading && pane.board.items.isEmpty }
        XCTAssertNil(suite.data(forKey: "trashIndex"))
        XCTAssertEqual(try Data(contentsOf: a).count, 900)
        XCTAssertEqual(host.undoSteps.latest?.title, "还原")
        host.undoMove()
        try await waitFor { !host.running && !pane.reading && pane.board.items.count == 1 }
        XCTAssertNil(Identity(a))
        XCTAssertNotNil(Identity(b))
    }

    @MainActor
    private func waitFor(_ condition: @MainActor () -> Bool) async throws {
        for _ in 0..<160 {
            if condition() { return }
            try await Task.sleep(nanoseconds: 30_000_000)
        }
        throw FileIssue("等待原生视图更新超时")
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
        let data = try XCTUnwrap(bitmap.representation(using: .png, properties: [:]))
        try data.write(to: dir.appendingPathComponent(name + ".png"))
    }
}
