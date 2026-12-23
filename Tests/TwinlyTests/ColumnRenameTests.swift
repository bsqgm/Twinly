import AppKit
import XCTest
@testable import Twinly

/// 用隔离目录和窗口验证分栏键盘目标。右键只构造实际菜单，不弹出系统菜单或发送全局事件。
final class ColumnRenameTests: XCTestCase {
    @MainActor
    private func waitFor(line: UInt = #line, _ condition: @MainActor () -> Bool) async throws {
        for _ in 0..<200 {
            if condition() { return }
            try await Task.sleep(nanoseconds: 20_000_000)
        }
        throw FileIssue("等待分栏更新超时，检查测试第 \(line) 行")
    }

    @MainActor
    private func withColumns(_ body: @MainActor (TwinlyWindow, FileBoard) async throws -> Void) async throws {
        _ = NSApplication.shared
        let fm = FileManager.default
        let id = "TwinlyColumns-" + UUID().uuidString
        let suite = try XCTUnwrap(UserDefaults(suiteName: id))
        let root = fm.temporaryDirectory.appendingPathComponent(id, isDirectory: true)
        let parent = root.appendingPathComponent("项目", isDirectory: true)
        let current = parent.appendingPathComponent("当前目录", isDirectory: true)
        try fm.createDirectory(at: current.appendingPathComponent("下级"), withIntermediateDirectories: true)
        defer {
            suite.removePersistentDomain(forName: id)
            try? fm.removeItem(at: root)
        }
        try Data([1]).write(to: current.appendingPathComponent("甲.txt"))
        try Data([2]).write(to: parent.appendingPathComponent("乙.txt"))
        try Data([3]).write(to: parent.appendingPathComponent("丙.txt"))
        let host = TwinlyWindow(leftURL: current, rightURL: current, preferences: suite, isolated: true)
        let window = try XCTUnwrap(host.window)
        defer { window.close() }
        window.setContentSize(NSSize(width: 1320, height: 680))
        host.start()
        let pane = host.left
        try await waitFor { !pane.reading && !host.right.reading }
        pane.changeMode(.columns)
        try await waitFor { pane.parents.last?.items.count == 3 && pane.parents.first?.items.count == 1 }
        host.root.layoutSubtreeIfNeeded()
        try await body(host, XCTUnwrap(pane.parents.last))
    }

    @MainActor
    private func event(_ type: NSEvent.EventType, on board: FileBoard, name: String?) throws -> NSEvent {
        var point = NSPoint(x: 5, y: 1)
        if let name {
            let index = try XCTUnwrap(board.items.firstIndex { $0.name == name })
            let slot = board.nameRect(board.cell(index))
            point = NSPoint(x: slot.minX + 4, y: slot.midY)
        }
        return try XCTUnwrap(NSEvent.mouseEvent(with: type, location: board.canvas.convert(point, to: nil),
            modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
            windowNumber: board.window?.windowNumber ?? 0, context: nil, eventNumber: 1, clickCount: 1, pressure: 1))
    }

    @MainActor
    private func click(_ name: String, in board: FileBoard) throws {
        board.canvas.mouseDown(with: try event(.leftMouseDown, on: board, name: name))
        board.canvas.mouseUp(with: try event(.leftMouseUp, on: board, name: name))
    }

    @MainActor
    func testColumnMenuShortcutAndSlowClick() async throws {
        try await withColumns { host, parent in
            let board = host.left.board, editor = host.inlineName
            let f2 = try XCTUnwrap(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: .function,
                timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: host.window?.windowNumber ?? 0,
                context: nil, characters: "\u{f705}", charactersIgnoringModifiers: "\u{f705}", isARepeat: false, keyCode: 120))
            // 沿途自动高亮的目录不是改名对象。
            XCTAssertTrue(host.route(f2))
            XCTAssertNil(editor.board)
            board.select(board.items.firstIndex { $0.name == "甲.txt" })
            let rightClick = try event(.rightMouseDown, on: parent, name: "乙.txt")
            let menu = try XCTUnwrap(parent.canvas.menu(for: rightClick))
            XCTAssertTrue(board.selected.isEmpty)
            XCTAssertTrue(host.left.tab.selection.isEmpty)
            // 关闭菜单后按 F2，或直接点菜单，都在乙所在列启动同一编辑框。
            XCTAssertTrue(host.route(f2))
            XCTAssertTrue(editor.board === parent)
            XCTAssertEqual(editor.original?.lastPathComponent, "乙.txt")
            editor.cancel()
            let item = try XCTUnwrap(menu.item(withTitle: L("重命名")))
            XCTAssertEqual(item.keyEquivalent, "\u{f705}")
            menu.performActionForItem(at: menu.index(of: item))
            XCTAssertTrue(editor.board === parent)
            XCTAssertEqual(editor.original?.lastPathComponent, "乙.txt")
            editor.cancel()
            try click("乙.txt", in: parent)
            try await waitFor { editor.board === parent }
            XCTAssertEqual(editor.original?.lastPathComponent, "乙.txt")
            XCTAssertNil(host.window?.attachedSheet)
            editor.cancel()
            board.select(board.items.firstIndex { $0.name == "甲.txt" })
            XCTAssertEqual(parent.selectedItem?.name, "当前目录")
            host.performShortcut(.rename)
            XCTAssertTrue(editor.board === board)
            XCTAssertEqual(editor.original?.lastPathComponent, "甲.txt")
            editor.cancel()
        }
    }

    @MainActor
    func testColumnNavigationDoesNotStealFocus() async throws {
        try await withColumns { host, parent in
            let pane = host.left
            try click("下级", in: pane.board)
            host.performShortcut(.rename)
            XCTAssertNil(host.inlineName.board)
            try await waitFor { !pane.reading && pane.parents.last?.selectedItem?.name == "下级" }
            host.root.layoutSubtreeIfNeeded()
            host.performShortcut(.rename)
            XCTAssertTrue(host.inlineName.board === pane.parents.last)
            XCTAssertEqual(host.inlineName.original?.lastPathComponent, "下级")
            host.inlineName.cancel()

            // 刷新期间改点标签页，完成读取后不能重新占用 F2。
            pane.reload()
            host.renameTarget = .tab(pane.tab)
            try await waitFor { !pane.reading && pane.parents.last?.selectedItem?.name == "下级" }
            guard case .tab(let tab) = host.renameTarget, tab === pane.tab else {
                return XCTFail("上级列重载抢走了标签页的改名目标")
            }
            // 旧画布即使仍有选中项也不能把编辑器挂到新画布。
            let previous = try XCTUnwrap(parent.selectedItem?.url)
            host.editName(.column(parent, previous))
            XCTAssertNil(host.inlineName.board)
        }
    }

    @MainActor
    func testColumnClipboardUsesExplicitSourceAndDestination() async throws {
        try await withColumns { host, parent in
            let pane = host.left, folder = parent.location, current = pane.tab.location
            let source = current.appendingPathComponent("甲.txt")
            let other = folder.appendingPathComponent("乙.txt")
            let copied = folder.appendingPathComponent("甲.txt")
            pane.board.select(pane.board.items.firstIndex { $0.name == "甲.txt" })
            let menu = try XCTUnwrap(parent.canvas.menu(for: try event(.rightMouseDown, on: parent, name: "乙.txt")))
            XCTAssertEqual(menu.item(withTitle: L("复制"))?.keyEquivalent, "c")
            host.performShortcut(.copy)
            XCTAssertEqual(Clipboard.urls(host.pasteboard).map(\.path), [other.path])
            host.copySelection([source], cut: false)
            pane.board.canvas.paste(nil)
            try await waitFor { !host.running && !pane.reading && !host.right.reading }
            XCTAssertEqual(try Data(contentsOf: copied), Data([1]))
            XCTAssertEqual(try Data(contentsOf: source), Data([1]))
            XCTAssertEqual(try Data(contentsOf: other), Data([2]))
            // 单击进入子目录后，粘贴目标是刚打开的目录，不能把上级列自动高亮当成待移动项目。
            try click("下级", in: pane.board)
            try await waitFor { !pane.reading && pane.parents.last?.selectedItem?.name == "下级" }
            host.root.layoutSubtreeIfNeeded()
            host.performShortcut(.moveAcross)
            XCTAssertFalse(host.running)
            host.performShortcut(.paste)
            try await waitFor { !host.running && !pane.reading }
            XCTAssertEqual(try Data(contentsOf: current.appendingPathComponent("下级/甲.txt")), Data([1]))
        }
    }

    @MainActor
    func testColumnSelectionGuardsAndUndo() async throws {
        try await withColumns { host, parent in
            let pane = host.left, editor = host.inlineName
            pane.board.select(0)
            _ = parent.canvas.menu(for: try event(.rightMouseDown, on: parent, name: nil))
            host.performShortcut(.rename)
            XCTAssertNil(editor.board)
            pane.board.select(0)
            parent.selectAll()
            _ = parent.canvas.menu(for: try event(.rightMouseDown, on: parent, name: "乙.txt"))
            XCTAssertEqual(parent.selected.count, 3)
            host.performShortcut(.rename)
            XCTAssertNil(editor.board)
            XCTAssertTrue(pane.board.selected.isEmpty)

            _ = parent.canvas.menu(for: try event(.rightMouseDown, on: parent, name: nil))
            _ = parent.canvas.menu(for: try event(.rightMouseDown, on: parent, name: "乙.txt"))
            host.performShortcut(.rename)
            let folder = parent.location
            editor.commit("丙.txt")
            XCTAssertTrue(editor.invalid)
            XCTAssertTrue(editor.board === parent)
            editor.commit("新名.txt")
            try await waitFor { !host.running && !pane.reading && !host.right.reading && pane.parents.last?.selectedItem?.name == "新名.txt" }
            XCTAssertEqual(try Data(contentsOf: folder.appendingPathComponent("新名.txt")), Data([2]))
            XCTAssertEqual(try Data(contentsOf: folder.appendingPathComponent("丙.txt")), Data([3]))
            host.root.layoutSubtreeIfNeeded()
            host.performShortcut(.rename)
            XCTAssertTrue(editor.board === pane.parents.last)
            XCTAssertEqual(editor.original?.lastPathComponent, "新名.txt")
            editor.cancel()
            host.performShortcut(.undo)
            try await waitFor { !host.running && !pane.reading && !host.right.reading && pane.parents.last?.selectedItem?.name == "乙.txt" }
            XCTAssertEqual(try Data(contentsOf: folder.appendingPathComponent("乙.txt")), Data([2]))
            XCTAssertEqual(try Data(contentsOf: pane.tab.location.appendingPathComponent("甲.txt")), Data([1]))
            XCTAssertTrue(host.undoSteps.steps.isEmpty)
        }
    }
}
