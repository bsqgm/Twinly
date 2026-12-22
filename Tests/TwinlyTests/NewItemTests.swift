import AppKit
import XCTest
@testable import Twinly

/// 创建与撤销都限定在本次临时目录，测试不启动任何文档应用或访问系统废纸篓。
final class NewItemTests: XCTestCase {
    private let fm = FileManager.default
    private let root = FileManager.default.temporaryDirectory.appendingPathComponent("TwinlyCreate-" + UUID().uuidString, isDirectory: true)

    override func setUpWithError() throws {
        try fm.createDirectory(at: root, withIntermediateDirectories: false)
    }

    override func tearDownWithError() throws { try fm.removeItem(at: root) }

    func testBuiltinsAndExtensionChanges() throws {
        for template in FileTemplate.builtins {
            let item = NewItem(in: root, template: template)
            let name = try item.suggestedName()
            let file = try item.create(name).url
            XCTAssertEqual(file.pathExtension, template.ext)
            XCTAssertEqual(try item.suggestedName(), name.replacingOccurrences(of: L("未命名文件"), with: L("未命名文件") + " 2"))
            let data = try Data(contentsOf: file)
            if template.office {
                XCTAssertEqual(data, try OfficeDocuments.blank(template.ext))
                XCTAssertThrowsError(try item.create("错误.txt"))
            } else {
                XCTAssertEqual(data, Data(template.content.utf8))
            }
        }
        let blank = NewItem(in: root, template: FileTemplate.builtins[0])
        XCTAssertEqual(try Data(contentsOf: blank.create("计划.DOCX").url), try OfficeDocuments.blank("docx"))
        XCTAssertEqual(try Data(contentsOf: blank.create(".gitignore").url), Data())
        XCTAssertThrowsError(try blank.create("不支持.xls"))
        XCTAssertTrue(NewItem.canAutoOpen(root.appendingPathComponent("计划.DOCX")))
        XCTAssertFalse(NewItem.canAutoOpen(root.appendingPathComponent("脚本.command")))
        let json = NewItem(in: root, template: try XCTUnwrap(FileTemplate.builtins.first { $0.ext == "json" }))
        XCTAssertThrowsError(try json.create("错误.xlsx"))
    }

    func testImportAndSafeUndo() throws {
        let original = root.appendingPathComponent("周报.md")
        try Data("原件".utf8).write(to: original)
        let item = NewItem(in: root, template: FileTemplate(title: "周报", ext: "md", source: original))
        try Data("更新内容".utf8).write(to: original)
        let job = FileJob.create(item, "草稿.md")
        let result = job.run()
        XCTAssertTrue(result.failures.isEmpty, result.failures.joined())
        let file = try XCTUnwrap(result.produced.first)
        let trash = root.appendingPathComponent("模拟废纸篓.md")
        let bin = RecycleBin { url in try self.fm.moveItem(at: url, to: trash); return trash }
        XCTAssertEqual(try Data(contentsOf: file), Data("更新内容".utf8))
        XCTAssertNotEqual(Identity(original), Identity(file))
        var history = FileHistory()
        history.finish(job, result: result, undoing: false)
        XCTAssertEqual(history.latest?.title, L("新建文件"))
        XCTAssertTrue(try XCTUnwrap(history.latest).job.run(bin: bin).failures.isEmpty)
        XCTAssertNil(Identity(file))
        XCTAssertNotNil(Identity(original))
        let second = job.run()
        try Data("后来编辑过的内容".utf8).write(to: file)
        let rejected = FileJob.undoCreation(second.creations).run(bin: RecycleBin { _ in
            XCTFail("修改过的文件不应进入废纸篓"); return trash
        })
        XCTAssertEqual(rejected.failures.count, 1)
        XCTAssertEqual(try Data(contentsOf: file), Data("后来编辑过的内容".utf8))
        XCTAssertEqual(try Data(contentsOf: original), Data("更新内容".utf8))
        try fm.moveItem(at: original, to: root.appendingPathComponent("移走.md"))
        XCTAssertThrowsError(try item.create("不存在.md"))
        try fm.createSymbolicLink(at: original, withDestinationURL: file)
        XCTAssertThrowsError(try item.create("链接.md"))
        XCTAssertNil(Identity(root.appendingPathComponent("不存在.md")))
        XCTAssertNil(Identity(root.appendingPathComponent("链接.md")))
    }

    func testCollisionPathsAndReplacedFolder() throws {
        let inside = root.appendingPathComponent("目标", isDirectory: true)
        try fm.createDirectory(at: inside, withIntermediateDirectories: false)
        let draft = NewItem(in: inside, template: FileTemplate.builtins[0])
        for name in ["", "  ", ".", "..", "../外部", "a:b", "a\0b", "子项/a.txt", "../\u{0301}路径"] {
            XCTAssertThrowsError(try draft.create(name))
        }
        let link = inside.appendingPathComponent(try draft.suggestedName())
        let missing = inside.appendingPathComponent("空缺")
        try fm.createSymbolicLink(at: link, withDestinationURL: missing)
        XCTAssertThrowsError(try draft.create(link.lastPathComponent))
        XCTAssertNil(Identity(missing))
        XCTAssertEqual(try draft.suggestedName(), L("未命名文件") + " 2.txt")
        let occupied = inside.appendingPathComponent("已存在.txt")
        try Data([42]).write(to: occupied)
        XCTAssertThrowsError(try draft.create(occupied.lastPathComponent))
        XCTAssertEqual(try Data(contentsOf: occupied), Data([42]))
        try fm.moveItem(at: inside, to: root.appendingPathComponent("原目录"))
        try fm.createDirectory(at: inside, withIntermediateDirectories: false)
        XCTAssertThrowsError(try draft.create("不要写入.txt"))
        XCTAssertEqual(try fm.contentsOfDirectory(atPath: inside.path), [])
    }

    @MainActor
    func testNewFileShortcutPreservesPreviousBinding() async throws {
        let id = root.lastPathComponent
        let defaults = try XCTUnwrap(UserDefaults(suiteName: id))
        defer { defaults.removePersistentDomain(forName: id) }
        let event = try XCTUnwrap(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [.option, .command],
            timestamp: 0, windowNumber: 0, context: nil, characters: "n", charactersIgnoringModifiers: "n",
            isARepeat: false, keyCode: 45))
        XCTAssertEqual(ShortcutSettings(defaults).action(for: event), .newFile)
        defaults.set(["rename": ["⌥", "⌘", "N"]], forKey: "customShortcuts.v1")
        let migrated = ShortcutSettings(defaults)
        XCTAssertEqual(migrated.action(for: event), .rename)
        XCTAssertTrue(migrated.keys(for: .newFile).isEmpty)
        migrated.resetAll()
        XCTAssertEqual(migrated.action(for: event), .newFile)
    }

    @MainActor
    private func waitFor(_ condition: () -> Bool, line: UInt = #line) async throws {
        for _ in 0..<160 {
            if condition() { return }
            try await Task.sleep(nanoseconds: 30_000_000)
        }
        throw FileIssue("等待新建操作超时，检查测试第 \(line) 行")
    }

    @MainActor
    func testColumnParentAndLongFolderDraft() async throws {
        _ = NSApplication.shared
        let folder = root.appendingPathComponent("外层/内层", isDirectory: true)
        let parent = folder.deletingLastPathComponent()
        try fm.createDirectory(at: folder, withIntermediateDirectories: true)
        for i in 0..<65 { try Data().write(to: folder.appendingPathComponent("项目-\(i).txt")) }
        let defaults = try XCTUnwrap(UserDefaults(suiteName: root.lastPathComponent))
        defer { defaults.removePersistentDomain(forName: root.lastPathComponent) }
        let host = TwinlyWindow(leftURL: folder, rightURL: parent, preferences: defaults, isolated: true)
        let window = try XCTUnwrap(host.window)
        defer { window.close() }
        window.setContentSize(NSSize(width: 1280, height: 600))
        host.start()
        let pane = host.left, board = pane.board, edit = host.inlineName
        try await waitFor({ !pane.reading && !host.right.reading })
        host.root.layoutSubtreeIfNeeded()
        board.select(0)
        let original = board.selectedURLs
        host.newFile()
        XCTAssertTrue(board.canvas.visibleRect.contains(edit.field.frame))
        XCTAssertGreaterThan(board.scroll.contentView.bounds.minY, 0)
        XCTAssertEqual(board.items.count, 65)
        edit.cancel()
        XCTAssertEqual(board.selectedURLs, original)
        XCTAssertEqual(board.scroll.contentView.bounds.minY, 0, accuracy: 1)
        pane.changeMode(.columns)
        host.root.layoutSubtreeIfNeeded()
        try await waitFor({ pane.parents.last?.items.count == 1 })
        let outer = try XCTUnwrap(pane.parents.last)
        let menu = host.itemMenu([], in: outer.location)
        menu.performActionForItem(at: try XCTUnwrap(menu.items.firstIndex { $0.title == L("新建文件") }))
        XCTAssertTrue(edit.board === outer)
        let input = try XCTUnwrap(edit.field.currentEditor() as? NSTextView)
        input.string = "创建在外层.txt"
        window.makeFirstResponder(board.canvas)
        try await waitFor({ !host.running && !pane.reading && !host.right.reading })
        XCTAssertNotNil(Identity(parent.appendingPathComponent("创建在外层.txt")))
        XCTAssertNil(Identity(folder.appendingPathComponent("创建在外层.txt")))
        XCTAssertEqual(host.undoSteps.steps.count, 1)
    }

    @MainActor
    func testCreationMenusAndInlineDraft() async throws {
        _ = NSApplication.shared
        let id = root.lastPathComponent
        let defaults = try XCTUnwrap(UserDefaults(suiteName: id))
        defer { defaults.removePersistentDomain(forName: id) }
        let folder = root.appendingPathComponent("第一级/第二级", isDirectory: true)
        try fm.createDirectory(at: folder, withIntermediateDirectories: true)
        let host = TwinlyWindow(leftURL: folder, rightURL: root, preferences: defaults, isolated: true)
        let window = try XCTUnwrap(host.window)
        defer { window.close() }
        host.start()
        try await waitFor({ !host.left.reading && !host.right.reading })
        let pane = host.left, board = pane.board, editor = host.inlineName
        let previous = NSApp.windowsMenu
        defer { NSApp.windowsMenu = previous }
        let menu = TwinlyApp().makeMenu(host)
        let fileMenu = try XCTUnwrap(menu.items.compactMap(\.submenu).first { $0.title == L("文件") })
        let templates = try XCTUnwrap(fileMenu.item(withTitle: L("从模板新建"))?.submenu as? TemplateMenu)
        templates.menuNeedsUpdate(templates)
        XCTAssertEqual(templates.items.first?.title, L("文本文档") + "  .txt")
        var prefs = TemplatePreferences(defaults)
        let row = try prefs.saveTemplate(title: "周报", ext: "md", content: "# 周报")
        prefs.move(row, to: 0)
        templates.menuNeedsUpdate(templates)
        XCTAssertEqual(templates.items.first?.title, "周报  .md")
        XCTAssertNotNil(host.creationMenu().item(withTitle: L("管理模板…")))
        let context = host.itemMenu([], in: folder)
        let new = try XCTUnwrap(context.item(withTitle: L("新建文件")))
        XCTAssertEqual(new.keyEquivalent, "n")
        XCTAssertEqual(new.keyEquivalentModifierMask, [.option, .command])
        for (mode, appearance) in [(ViewMode.list, NSAppearance.Name.aqua), (.grid, .darkAqua), (.columns, .aqua)] {
            window.appearance = NSAppearance(named: appearance)
            pane.changeMode(mode)
            host.root.layoutSubtreeIfNeeded()
            context.performActionForItem(at: context.index(of: new))
            XCTAssertTrue(board.hasDraft)
            XCTAssertTrue(board.items.isEmpty)
            XCTAssertTrue(board.cell(0).contains(editor.field.frame))
            XCTAssertEqual(editor.field.stringValue, L("未命名文件") + ".txt")
            XCTAssertNil(window.attachedSheet)
            XCTAssertEqual(try fm.contentsOfDirectory(atPath: folder.path), [])
            let view = try XCTUnwrap(editor.field.currentEditor() as? NSTextView)
            XCTAssertEqual(view.selectedRange(), NSRange(location: 0, length: (L("未命名文件") as NSString).length))
            let image = try XCTUnwrap(host.root.bitmapImageRepForCachingDisplay(in: host.root.bounds))
            host.root.cacheDisplay(in: host.root.bounds, to: image)
            XCTAssertTrue(editor.control(editor.field, textView: view, doCommandBy: #selector(NSResponder.cancelOperation(_:))))
            XCTAssertFalse(board.hasDraft)
            XCTAssertEqual(try fm.contentsOfDirectory(atPath: folder.path), [])
        }
        pane.changeMode(.list)
        pane.filter("不匹配")
        templates.performActionForItem(at: 0)
        XCTAssertEqual(editor.field.stringValue, L("未命名文件") + ".md")
        editor.commit("../不可用")
        XCTAssertTrue(editor.invalid)
        editor.commit("本周.md")
        try await waitFor({ !host.running && !pane.reading && board.selectedItem?.name == "本周.md" })
        XCTAssertEqual(try Data(contentsOf: folder.appendingPathComponent("本周.md")), Data("# 周报".utf8))
        XCTAssertTrue(pane.tab.query.isEmpty)
        host.performShortcut(.newFolder)
        XCTAssertEqual(editor.field.stringValue, L("未命名文件夹"))
        editor.commit("本周.md")
        XCTAssertTrue(editor.invalid)
        editor.commit("工作")
        try await waitFor({ !host.running && !pane.reading && board.selectedItem?.name == "工作" })
        XCTAssertTrue(board.selectedItem?.folder == true)
        prefs.editName = false
        prefs.select(prefs.templates[0].id)
        host.performShortcut(.newFile)
        XCTAssertNil(editor.board)
        try await waitFor({ !host.running && !pane.reading && board.selectedItem?.name == L("未命名文件") + ".md" })
        XCTAssertEqual(try Data(contentsOf: folder.appendingPathComponent(L("未命名文件") + ".md")), Data("# 周报".utf8))
        XCTAssertEqual(host.undoSteps.steps.count, 3)
        pane.showCollection(.recent)
        try await waitFor({ !pane.reading })
        XCTAssertFalse(try XCTUnwrap(host.itemMenu([], in: folder).item(withTitle: L("新建文件"))).isEnabled)
        host.performShortcut(.newFile)
        XCTAssertFalse(host.running)
    }
}
