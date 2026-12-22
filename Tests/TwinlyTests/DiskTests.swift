import XCTest
@testable import Twinly

/// 只在 UUID 隔离的临时树内操作，既不读真实个人目录，也不接触用户废纸篓。
final class DiskTests: XCTestCase {
    private let fm = FileManager.default
    private var root: URL!

    override func setUpWithError() throws {
        root = fm.temporaryDirectory.appendingPathComponent("TwinlyTests-" + UUID().uuidString, isDirectory: true)
        try fm.createDirectory(at: root, withIntermediateDirectories: false)
    }

    override func tearDownWithError() throws {
        if let root, root.lastPathComponent.hasPrefix("TwinlyTests-") {
            try fm.removeItem(at: root)
        }
    }

    private func folder(_ name: String) throws -> URL {
        let result = FileJob.folder(root, name).run()
        XCTAssertTrue(result.failures.isEmpty)
        return try XCTUnwrap(result.produced.first)
    }

    private func put(_ name: String, under directory: URL? = nil, text: String = "内容") throws -> URL {
        let url = (directory ?? root).appendingPathComponent(name)
        try Data(text.utf8).write(to: url, options: .withoutOverwriting)
        return url
    }

    func testNonOverwritingCopyMoveAndPartialFailures() throws {
        let target = try folder("目标目录")
        let a = try put("报告.txt"), b = try put("第二份.txt")
        let prior = try put("报告.txt", under: target, text: "原件")
        let copy = FileJob.transfer([a, a], to: target, move: false).run()
        XCTAssertEqual(copy.produced.map(\.lastPathComponent), ["报告" + L(" 副本") + ".txt"])
        let result = FileJob.transfer([a,b], to: target, move: true).run()
        XCTAssertEqual(result.failures.count, 1)
        XCTAssertEqual(result.moved.count, 1)
        XCTAssertEqual(try String(contentsOf: prior, encoding: .utf8), "原件")
        XCTAssertNotNil(Identity(a))
        XCTAssertNil(Identity(b))
        XCTAssertTrue(FileJob.undo(result.moved).run().failures.isEmpty)
        XCTAssertNotNil(Identity(b))
    }

    func testUnsafeNamesAreRejected() throws {
        for name in ["", ".", "..", " ../bad", "a/b", "a:b", "  ", "x\0x"] {
            XCTAssertThrowsError(try FileJob.child(name, under: root, directory: false))
        }
        let first = try put("旧名.txt")
        _ = try put("新名.txt")
        XCTAssertEqual(FileJob.rename(first, "新名.txt").run().failures.count, 1)
        XCTAssertNotNil(Identity(first))
    }

    func testNoRecursiveCopyThroughSymbolicLink() throws {
        let parent = try folder("源")
        let sub = parent.appendingPathComponent("下级", isDirectory: true)
        try fm.createDirectory(at: sub, withIntermediateDirectories: false)
        let alias = root.appendingPathComponent("下级链接", isDirectory: true)
        try fm.createSymbolicLink(at: alias, withDestinationURL: sub)
        for target in [parent, sub, alias] {
            let res = FileJob.transfer([parent], to: target, move: false).run()
            XCTAssertEqual(res.failures.count, 1)
            XCTAssertTrue(res.produced.isEmpty)
        }
        XCTAssertTrue(try fm.contentsOfDirectory(atPath: sub.path).isEmpty)
    }

    func testDanglingLinkIsNeverReplaced() throws {
        let file = try put("项目")
        let link = root.appendingPathComponent("链接")
        try fm.createSymbolicLink(atPath: link.path, withDestinationPath: "没有此文件")
        XCTAssertFalse(FileJob.rename(file, "链接").run().failures.isEmpty)
        XCTAssertEqual(try fm.destinationOfSymbolicLink(atPath: link.path), "没有此文件")
    }

    func testUndoRejectsReplacedFileAndOccupiedOriginal() throws {
        let old = try put("A")
        let renamed = FileJob.rename(old, "B").run()
        let new = try XCTUnwrap(renamed.produced.first)
        try fm.moveItem(at: new, to: root.appendingPathComponent("C"))
        _ = try put("B", text: "不能移动")
        XCTAssertEqual(FileJob.undo(renamed.moved).run().failures.count, 1)
        XCTAssertEqual(try String(contentsOf: new, encoding: .utf8), "不能移动")
        let next = FileJob.rename(new, "D").run()
        _ = try put("B", text: "不能覆盖")
        XCTAssertEqual(FileJob.undo(next.moved).run().failures.count, 1)
        XCTAssertEqual(try String(contentsOf: new, encoding: .utf8), "不能覆盖")
    }

    func testMoveFolderLinkLeavesTargetInPlace() throws {
        let original = try folder("素材")
        let target = try folder("转交")
        let file = try put("保留.txt", under: original)
        let shortcut = root.appendingPathComponent("指向素材", isDirectory: true)
        try fm.createSymbolicLink(at: shortcut, withDestinationURL: original)
        let rows = try Directory.read(root, hidden: false)
        let entry = try XCTUnwrap(rows.first { $0.name == "指向素材" })
        XCTAssertTrue(entry.folder)
        XCTAssertTrue(entry.symbolic)
        let result = FileJob.transfer([entry.url], to: target, move: true).run()
        let moved = try XCTUnwrap(result.produced.first)
        XCTAssertEqual(try fm.destinationOfSymbolicLink(atPath: moved.path), original.path)
        XCTAssertNotNil(Identity(file))
        XCTAssertNil(Identity(shortcut))
        XCTAssertTrue(FileJob.undo(result.moved).run().failures.isEmpty)
        XCTAssertNotNil(Identity(shortcut))
        XCTAssertNotNil(Identity(file))
    }

    func testResolveAndRead() throws {
        let sub = try folder("有 空格")
        let item = try put("样本.txt", under: sub)
        _ = try put(".隐藏", under: sub)
        for path in ["有 空格/样本.txt", item.path, item.absoluteString, "\"\(item.path)\""] {
            let resolved = try Directory.resolve(path, from: root)
            XCTAssertEqual(resolved.folder.path, sub.path)
            XCTAssertEqual(resolved.file?.path, item.path)
        }
        XCTAssertEqual(try Directory.read(sub, hidden: false).count, 1)
        XCTAssertEqual(try Directory.read(sub, hidden: true).count, 2)
        XCTAssertThrowsError(try Directory.read(sub, hidden: true, cancelled: { true }))
        XCTAssertThrowsError(try Directory.resolve("不存在", from: root))
        XCTAssertEqual(FileJob.distinct([item,sub,sub]), [sub])
    }
}
