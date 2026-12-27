import XCTest
@testable import Twinly

/// 独立创建所有测试数据。模拟回收目录位于同一个临时树，不调用用户的系统废纸篓。
final class DailyToolsTests: XCTestCase {
    let fm = FileManager.default
    var base: URL!
    var box: URL!
    var mock: RecycleBin!

    override func setUpWithError() throws {
        base = fm.temporaryDirectory.appendingPathComponent("TwinlyDaily-" + UUID().uuidString, isDirectory: true)
        box = base.appendingPathComponent("回收", isDirectory: true)
        try fm.createDirectory(at: box, withIntermediateDirectories: true)
        let destination = try XCTUnwrap(box)
        mock = RecycleBin { source in
            let path = destination.appendingPathComponent(UUID().uuidString + "-" + source.lastPathComponent, isDirectory: source.hasDirectoryPath)
            try FileManager.default.moveItem(at: source, to: path)
            return path
        }
    }

    override func tearDownWithError() throws {
        if let base, base.lastPathComponent.hasPrefix("TwinlyDaily-"),
           base.deletingLastPathComponent().path == fm.temporaryDirectory.path {
            try fm.removeItem(at: base)
        }
    }

    private func write(_ name: String, bytes: Int = 80) throws -> URL {
        let url = base.appendingPathComponent(name, isDirectory: false)
        try fm.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(repeating: 3, count: bytes).write(to: url, options: .withoutOverwriting)
        return url
    }

    func testScanCountsEveryBranchOnceAndStopsAtLinks() throws {
        let a = try write("设计/原图/a.jpg", bytes: 120)
        _ = try write("设计/b.jpg", bytes: 310)
        _ = try write("设计/.私有", bytes: 900)
        try fm.createSymbolicLink(at: a.deletingLastPathComponent().appendingPathComponent("递归链接"), withDestinationURL: base)
        let measured = try Directory.scan(base, hidden: false, deep: false, measure: true)
        let parent = try XCTUnwrap(measured.entries.first { $0.name == "设计" })
        XCTAssertEqual(parent.bytes, 430)
        XCTAssertEqual(parent.contentCount, 2)
        XCTAssertNotNil(measured.available)
        XCTAssertFalse(measured.entries.contains { $0.name == "a.jpg" })
        let deep = try Directory.scan(base, hidden: true, deep: true, measure: true)
        XCTAssertEqual(deep.entries.first { $0.name == "设计" }?.bytes, 1330)
        XCTAssertEqual(deep.entries.filter { $0.name == "a.jpg" }.count, 1)
        let children = deep.entries.filter { $0.name == "设计" || $0.name == "a.jpg" }
        XCTAssertEqual(Entry.sum(children), ByteCountFormatter.string(fromByteCount: 1330, countStyle: .file))
        XCTAssertThrowsError(try Directory.scan(base, hidden: true, deep: true, measure: true) { true })
    }

    func testBackgroundWalkUsesOnlyListedRowsAndRejectsReplacedLinks() throws {
        _ = try write("保留/文件", bytes: 42)
        let file = try write("待替换/文件", bytes: 77)
        let initial = try Directory.read(base, hidden: false)
        let newFile = try write("稍后创建/文件", bytes: 89)
        let old = file.deletingLastPathComponent()
        try fm.moveItem(at: old, to: base.appendingPathComponent("原目录", isDirectory: true))
        try fm.createSymbolicLink(at: old, withDestinationURL: newFile.deletingLastPathComponent())
        let result = try Directory.walk(base, entries: initial, hidden: false, deep: false,
                                        measure: true, cancelled: { false })
        XCTAssertEqual(result.entries.map(\.url), initial.map(\.url))
        XCTAssertEqual(result.entries.first { $0.name == "保留" }?.bytes, 42)
        XCTAssertEqual(result.entries.first { $0.name == "回收" }?.bytes, 0)
        let empty = try XCTUnwrap(result.entries.first { $0.name == "回收" })
        XCTAssertEqual(empty.sizeText, L("0 字节"))
        XCTAssertEqual(Entry.sum([empty]), L("0 字节"))
        XCTAssertNil(try XCTUnwrap(result.entries.first { $0.name == "待替换" }).bytes)
        XCTAssertEqual(result.skipped, 1)
        XCTAssertThrowsError(try Directory.walk(base, entries: initial, hidden: false, deep: false,
                                                measure: true, cancelled: { true }))
    }

    func testApplicationSizeCountsContentsWithoutListingInternals() throws {
        // 临时应用包只包含清单和普通数据，不安装、不执行。搜索不应把内部文件当成独立结果。
        _ = try write("安装/示例.app/Contents/Resources/图标.dat", bytes: 1320)
        _ = try write("安装/说明.md", bytes: 800)
        let manifest = try PropertyListSerialization.data(fromPropertyList: [
            "CFBundlePackageType": "APPL", "CFBundleIdentifier": "org.example.TwinlyTest",
            "CFBundleName": "示例", "CFBundleVersion": "1"
        ], format: .xml, options: 0)
        try manifest.write(to: base.appendingPathComponent("安装/示例.app/Contents/Info.plist"))
        let expected = Int64(manifest.count + 1320)
        let plain = try Directory.scan(base, hidden: true, deep: true, measure: false)
        let app = try XCTUnwrap(plain.entries.first { $0.name == "示例.app" })
        XCTAssertTrue(app.isPackage)
        XCTAssertFalse(app.folder)
        XCTAssertNil(app.bytes)
        XCTAssertFalse(plain.entries.contains { $0.name == "图标.dat" })
        let measured = try Directory.scan(base, hidden: true, deep: true, measure: true)
        XCTAssertEqual(measured.entries.first { $0.name == "示例.app" }?.bytes, expected)
        XCTAssertEqual(measured.entries.first { $0.name == "安装" }?.bytes, expected + 800)
        XCTAssertFalse(measured.entries.contains { $0.name == "图标.dat" })
        let totals = try Directory.scan(base, hidden: true, deep: false, measure: true)
        XCTAssertEqual(totals.entries.first { $0.name == "安装" }?.bytes, expected + 800)
        XCTAssertFalse(totals.entries.contains { $0.name == "示例.app" })
        // 父目录未统计时，选择的已知文件仍应计入合计并明确提示不完整。
        let selected = plain.entries.filter { $0.name == "安装" || $0.name == "说明.md" }
        XCTAssertEqual(Entry.sum(selected), L("已知 ") + ByteCountFormatter.string(fromByteCount: 800, countStyle: .file))
    }

    func testSearchComposesAllConditionsAndPreservesQuery() throws {
        _ = try write("甲/产品.jpg", bytes: 400)
        _ = try write("乙/产品.jpg", bytes: 110)
        _ = try write("乙/产品.pdf", bytes: 450)
        _ = try write("乙/旧产品.png", bytes: 900)
        let old = base.appendingPathComponent("乙/旧产品.png")
        try fm.setAttributes([.modificationDate: Date(timeIntervalSinceNow: -86400 * 9)], ofItemAtPath: old.path)
        let rows = try Directory.scan(base, hidden: false, deep: true, measure: false).entries
        var filter = SearchFilter()
        filter.extensions = SearchFilter.parseExtensions(" .JPG ，*.PnG  JPG ")
        filter.minimum = try SearchFilter.parseSize("0.0002")
        filter.days = 7
        filter.color = 0
        filter.kind = .images
        XCTAssertEqual(filter.extensions, ["jpg", "png"])
        let found = filter.apply(rows, query: "产品")
        XCTAssertEqual(found.count, 1)
        let item = try XCTUnwrap(found.first)
        XCTAssertEqual(item.bytes, 400)
        XCTAssertEqual(item.url.deletingLastPathComponent().lastPathComponent, "甲")
        XCTAssertTrue(filter.apply(rows, query: "无匹配").isEmpty)
        filter = SearchFilter()
        filter.kind = .folders
        XCTAssertEqual(filter.apply(rows, query: "甲").count, 1)
        for bad in ["nan", "inf", "-1", "1e200", "1.2.3"] { XCTAssertThrowsError(try SearchFilter.parseSize(bad)) }
        XCTAssertNil(try SearchFilter.parseSize(""))
    }

    func testOriginalOrderAndMultipleFileTotal() throws {
        let entries = try [write("b.txt", bytes: 3200), write("a.txt", bytes: 60)].compactMap { Directory.entry($0) }
        XCTAssertEqual(entries.count, 2)
        XCTAssertEqual(Directory.sorted(entries, order: .original, ascending: true), entries)
        XCTAssertEqual(Directory.sorted(entries, order: .original, ascending: false), Array(entries.reversed()))
        XCTAssertEqual(Entry.sum(entries), ByteCountFormatter.string(fromByteCount: 3260, countStyle: .file))
        XCTAssertTrue(entries.allSatisfy { $0.created != nil && !$0.kindText.isEmpty })
    }

    func testCrossGroupFavoriteOrderNeverLeaks() throws {
        var pins = Favorites()
        XCTAssertTrue(pins.nameGroup("图纸"))
        let id = try XCTUnwrap(pins.groups.first?.id)
        let a = base.appendingPathComponent("甲"), b = base.appendingPathComponent("乙"), c = base.appendingPathComponent("丙")
        pins.place(a)
        pins.place(b, group: id)
        pins.place(c)
        pins.shift(c, by: -1)
        XCTAssertEqual(pins.links.map(\.url), [c, b, a])
        XCTAssertNil(pins.neighbor(of: b, delta: -1))
        pins.shift(b, by: 1)
        pins.shift(c, by: 1)
        XCTAssertEqual(pins.links.map(\.url), [a, b, c])
    }

    func testRecentMatchesDeduplicateFilterAndLimit() throws {
        let urls = try (0...29).map { try write("项目\($0).txt") }
        let paths = [urls[7], urls[7], try write(".隐藏"), box!] + urls
        let list = try Directory.collected(.recent, urls: paths, hidden: false) { false }
        XCTAssertEqual(list.entries.count, 25)
        XCTAssertEqual(list.entries.first?.name, "项目7.txt")
        XCTAssertEqual(Set(list.entries.map(\.url)).count, 25)
        XCTAssertFalse(list.entries.contains { $0.folder || $0.name.hasPrefix(".") })
    }

    func testSameURLReflectsEveryFinderColorAndItsRemoval() throws {
        let url = try write("反复改色.txt")
        let load = { (scope: CollectionScope) in
            try Directory.collected(scope, urls: [url], hidden: false) { false }.entries
        }
        XCTAssertEqual(try load(.recent).first?.tag, 0)
        for color in Labels.order + [0] {
            let result = FileJob.color([url], color).run(bin: mock)
            XCTAssertTrue(result.failures.isEmpty, result.failures.joined())
            XCTAssertEqual(try ColorState.read(url).color, color)
            XCTAssertEqual(try load(.recent).first?.tag, color)
            if color != 0 { XCTAssertEqual(try load(.color(color)).count, 1) }
        }
        for color in Labels.order { XCTAssertTrue(try load(.color(color)).isEmpty) }
    }

    func testSystemLabelSetFilterRemoveAndUndo() throws {
        let url = try write("设计说明.txt")
        let before = try ColorState.read(url)
        var steps = FileHistory()
        let set = FileJob.color([url], 6)
        let red = set.run(bin: mock)
        XCTAssertTrue(red.failures.isEmpty, red.failures.joined())
        XCTAssertEqual(red.colors.count, 1)
        steps.finish(set, result: red, undoing: false)
        let found = try Directory.collected(.color(6), urls: [url, url], hidden: false) { false }
        XCTAssertEqual(found.entries.map(\.name), ["设计说明.txt"])
        let clear = FileJob.color([url], 0)
        let removed = clear.run(bin: mock)
        steps.finish(clear, result: removed, undoing: false)
        XCTAssertEqual(try ColorState.read(url).color, 0)
        for expected in [6, before.color] {
            let job = try XCTUnwrap(steps.latest?.job)
            let result = job.run(bin: mock)
            XCTAssertTrue(result.failures.isEmpty, result.failures.joined())
            steps.finish(job, result: result, undoing: true)
            XCTAssertEqual(try ColorState.read(url).color, expected)
        }
        XCTAssertTrue(steps.steps.isEmpty)
        XCTAssertEqual(try ColorState.read(url), before)
    }

    func testRestoreRefusesReplacedTrashItemAndRetainsOriginalOnConflict() throws {
        let first = try write("设计/说明.md", bytes: 420)
        let second = try write("设计/图纸.md", bytes: 820)
        let trash = FileJob.trash([first, second])
        let discarded = trash.run(bin: mock)
        XCTAssertEqual(discarded.moved.count, 2)
        var ledger = TrashIndex()
        ledger.merge(discarded.moved)
        var steps = FileHistory()
        steps.finish(trash, result: discarded, undoing: false)
        let data = try JSONEncoder().encode(ledger)
        ledger = try JSONDecoder().decode(TrashIndex.self, from: data)
        let files = try ledger.listing(roots: [box], cancelled: { false })
        XCTAssertEqual(files.entries.count, 2)
        let record = try XCTUnwrap(ledger.original(for: discarded.moved[0].new))
        let occupied = try write("设计/说明.md", bytes: 4)
        let restore = FileJob.restore([record])
        let restored = restore.run(bin: mock)
        ledger.merge(restored.moved)
        steps.finish(restore, result: restored, undoing: false)
        XCTAssertEqual(restored.produced.first?.lastPathComponent, "说明" + L(" 副本") + ".md")
        XCTAssertEqual(try Data(contentsOf: occupied).count, 4)
        XCTAssertEqual(try Data(contentsOf: XCTUnwrap(restored.produced.first)).count, 420)
        XCTAssertEqual(ledger.records.count, 1)
        let other = try XCTUnwrap(ledger.records.first)
        try fm.moveItem(at: other.new, to: box.appendingPathComponent("原件"))
        try Data("独立项目".utf8).write(to: other.new, options: .withoutOverwriting)
        XCTAssertEqual(FileJob.restore([other]).run(bin: mock).failures.count, 1)
        XCTAssertEqual(try String(contentsOf: other.new, encoding: .utf8), "独立项目")
        XCTAssertNil(Identity(second))
        XCTAssertEqual(steps.steps.count, 2)
    }

    func testExplicitRestoreToChosenDirectory() throws {
        let file = try write("回收/其他来源.txt")
        let item = Relocation(file, file, trashed: true)
        let restored = FileJob.restore([item.restoredTo(base)]).run(bin: mock)
        XCTAssertTrue(restored.failures.isEmpty, restored.failures.joined())
        XCTAssertTrue(fm.fileExists(atPath: base.appendingPathComponent("其他来源.txt").path))
        XCTAssertNil(Identity(file))
    }

    func testSeveralUndoOperationsAndProtectedCreation() throws {
        var history = FileHistory()
        let original = try write("原件.txt")
        for job in [FileJob.folder(base, "新增"), FileJob.transfer([original], to: base, move: false),
                    FileJob.rename(original, "改名.txt")] {
            let result = job.run(bin: mock)
            XCTAssertTrue(result.failures.isEmpty, result.failures.joined())
            history.finish(job, result: result, undoing: false)
        }
        XCTAssertEqual(history.steps.count, 3)
        for _ in 0..<3 {
            let job = try XCTUnwrap(history.latest?.job)
            let undo = job.run(bin: mock)
            XCTAssertTrue(undo.failures.isEmpty, undo.failures.joined())
            history.finish(job, result: undo, undoing: true)
        }
        XCTAssertNotNil(Identity(original))
        XCTAssertTrue(history.steps.isEmpty)
        XCTAssertEqual(try fm.contentsOfDirectory(atPath: box.path).count, 2)
        let copy = FileJob.transfer([original], to: base, move: false)
        let result = copy.run(bin: mock)
        let url = try XCTUnwrap(result.produced.first)
        try Data("我修改了这个副本".utf8).write(to: url)
        history.finish(copy, result: result, undoing: false)
        let job = try XCTUnwrap(history.latest?.job)
        let undo = job.run(bin: mock)
        history.finish(job, result: undo, undoing: true)
        XCTAssertEqual(undo.failures.count, 1)
        XCTAssertEqual(history.steps.count, 1)
        XCTAssertEqual(try String(contentsOf: url, encoding: .utf8), "我修改了这个副本")
    }

    func testFailedUndoRetainsOnlyUnfinishedItems() throws {
        let a = try write("a.txt"), b = try write("b.txt")
        let operation = FileJob.trash([a,b])
        let result = operation.run(bin: mock)
        var stack = FileHistory()
        stack.finish(operation, result: result, undoing: false)
        let replacement = try write("a.txt", bytes: 1)
        let job = try XCTUnwrap(stack.latest?.job)
        let partial = job.run(bin: mock)
        stack.finish(job, result: partial, undoing: true)
        XCTAssertEqual(partial.failures.count, 1)
        XCTAssertEqual(partial.moved.count, 1)
        XCTAssertNotNil(Identity(b))
        XCTAssertEqual(try Data(contentsOf: replacement).count, 1)
        try fm.moveItem(at: replacement, to: base.appendingPathComponent("保存副本.txt"))
        let retry = try XCTUnwrap(stack.latest?.job)
        let done = retry.run(bin: mock)
        XCTAssertTrue(done.failures.isEmpty, done.failures.joined())
        XCTAssertEqual(done.moved.count, 1)
        stack.finish(retry, result: done, undoing: true)
        XCTAssertEqual(try Data(contentsOf: a).count, 80)
        XCTAssertNil(stack.latest)
    }

    func testHistoryKeepsThirtyFiveRecentActions() throws {
        var history = FileHistory()
        for i in 0..<38 {
            let operation = FileJob.folder(base, "新增\(i)")
            history.finish(operation, result: operation.run(bin: mock), undoing: false)
        }
        XCTAssertEqual(history.steps.count, 35)
        history.discardLast()
        XCTAssertEqual(history.steps.count, 34)
    }
}
