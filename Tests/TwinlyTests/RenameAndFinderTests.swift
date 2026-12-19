import AppKit
import XCTest
@testable import Twinly

/// 所有文件都在本次测试创建的临时目录内。服务从独立粘贴板取值，既不读取访达窗口，也不打开文稿。
final class RenameAndFinderTests: XCTestCase {
    @MainActor
    func testFilenameSelectionUsesUTF16AndPreservesOnlyLastExtension() async {
        let samples: [(String, Bool, String)] = [
            ("文稿.txt", false, "文稿"), ("拼图🧩.设计稿.psd", false, "拼图🧩.设计稿"),
            (".gitignore", false, ".gitignore"), (".env.local", false, ".env"),
            ("资料.2026", true, "资料.2026"), ("无扩展名", false, "无扩展名"),
            ("年末.", false, "年末."), ("包.tar.gz", false, "包.tar")
        ]
        for (name, folder, expected) in samples {
            let selected = InlineRename.initialSelection(name, folder: folder)
            XCTAssertEqual((name as NSString).substring(with: selected), expected)
        }
    }

    func testRenameRefusesPathReuseDuringEditing() throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent("TwinlyEdit-" + UUID().uuidString, isDirectory: true)
        try fm.createDirectory(at: root, withIntermediateDirectories: false)
        defer { try? fm.removeItem(at: root) }
        let old = root.appendingPathComponent("原稿.md")
        try Data("原稿".utf8).write(to: old)
        let expected = try XCTUnwrap(Identity(old))
        let request = FileJob.rename(old, "改名.md", expected: expected)
        let other = root.appendingPathComponent("移走.md")
        try fm.moveItem(at: old, to: other)
        try Data("另一份".utf8).write(to: old)
        let result = request.run()
        XCTAssertEqual(result.failures.count, 1)
        XCTAssertTrue(result.produced.isEmpty)
        XCTAssertEqual(try Data(contentsOf: old), Data("另一份".utf8))
        XCTAssertEqual(Identity(other), expected)
        XCTAssertNil(Identity(root.appendingPathComponent("改名.md")))
    }

    @MainActor
    func testFinderRegistrationAndServicePasteboard() async throws {
        _ = NSApplication.shared
        let project = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let data = try Data(contentsOf: project.appendingPathComponent("Resources/Info.plist"))
        let plist = try XCTUnwrap(try PropertyListSerialization.propertyList(from: data, options: [], format: nil) as? [String: Any])
        let service = try XCTUnwrap((plist["NSServices"] as? [[String: Any]])?.first)
        let selector = try XCTUnwrap(service["NSMessage"] as? String)
        XCTAssertTrue(TwinlyApp().responds(to: NSSelectorFromString(selector + ":userData:error:")))
        XCTAssertEqual(service["NSPortName"] as? String, plist["CFBundleExecutable"] as? String)
        XCTAssertEqual((service["NSRequiredContext"] as? [String: String])?["NSApplicationIdentifier"], "com.apple.finder")
        let types = try XCTUnwrap((plist["CFBundleDocumentTypes"] as? [[String: Any]])?.first)
        XCTAssertEqual(types["LSHandlerRank"] as? String, "Alternate")
        XCTAssertEqual(types["LSItemContentTypes"] as? [String], ["public.folder"])

        let board = NSPasteboard.withUniqueName()
        defer { board.releaseGlobally() }
        let temp = FileManager.default.temporaryDirectory
        let files = ["原始 稿件.md", "终稿.txt"].map { temp.appendingPathComponent($0, isDirectory: false) }
        XCTAssertTrue(board.writeObjects(files.map { $0 as NSURL }))
        XCTAssertEqual(TwinlyApp.serviceURLs(board).map(\.path), files.map(\.path))
        board.clearContents()
        XCTAssertTrue(board.setPropertyList(files.map(\.path), forType: NSPasteboard.PasteboardType("NSFilenamesPboardType")))
        XCTAssertEqual(TwinlyApp.serviceURLs(board).map(\.path), files.map(\.path))
        board.clearContents()
        XCTAssertTrue(board.setString(files[0].path, forType: .string))
        XCTAssertTrue(TwinlyApp.serviceURLs(board).isEmpty)
    }

    func testGroupFinderLocationsWithoutLosingSearchOrTabs() throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent("TwinlyFinder-" + UUID().uuidString, isDirectory: true)
        let a = root.appendingPathComponent("甲", isDirectory: true)
        let b = root.appendingPathComponent("乙", isDirectory: true)
        try fm.createDirectory(at: root, withIntermediateDirectories: false)
        defer { try? fm.removeItem(at: root) }
        try fm.createDirectory(at: a, withIntermediateDirectories: false)
        try fm.createDirectory(at: b, withIntermediateDirectories: false)
        let one = a.appendingPathComponent("同名.txt"), two = a.appendingPathComponent(".隐藏")
        let three = b.appendingPathComponent("同名.txt")
        for url in [one, two, three] { try Data([1]).write(to: url) }
        let missing = b.appendingPathComponent("不存在")
        let web = try XCTUnwrap(URL(string: "https://example.invalid/file"))
        let locations = FinderLocation.resolve([one, missing, web, three, two, one, b])
        XCTAssertEqual(locations.map { $0.folder.lastPathComponent }, ["甲", "乙"])
        XCTAssertEqual(locations.first?.selection.count, 2)
        XCTAssertTrue(locations.first?.needsHidden == true)
        XCTAssertEqual(locations.last?.selection.first?.lastPathComponent, "同名.txt")
        let tab = BrowserTab(a, view: .grid)
        tab.query = "保留关键词"
        tab.pinned = true
        let book = TabBook(tab)
        book.showFinderLocations(locations)
        XCTAssertEqual(book.items.count, 3)
        XCTAssertFalse(book.current === tab)
        XCTAssertTrue(tab.pinned)
        XCTAssertEqual(tab.query, "保留关键词")
        XCTAssertEqual(book.current.selection.count, 2)
        XCTAssertTrue(book.current.revealAfterLoad)
        book.showFinderLocations(locations)
        XCTAssertEqual(book.items.count, 3)
        XCTAssertEqual(book.current.view, .grid)
        let folderURL = URL(fileURLWithPath: b.path, isDirectory: false)
        book.showFinderLocations(FinderLocation.resolve([folderURL]))
        XCTAssertEqual(book.current.location.lastPathComponent, "乙")
        XCTAssertTrue(book.current.selection.isEmpty)
        XCTAssertEqual(book.items.count, 3)
    }
}
