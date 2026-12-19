import AppKit
import XCTest
@testable import Twinly

/// 双击测试只传入值，不向系统发送事件。偏好写入使用随机测试域，文件查看器用内存变量模拟。
final class SystemIntegrationTests: XCTestCase {
    private let point = CGPoint(x: 130, y: 246)

    func testDesktopDoubleClickIsAcceptedOnlyOnceAndAfterRelease() {
        let folder = FileManager.default.temporaryDirectory
        var click = DesktopClick()
        let down = click.handle(.down, count: 1, point: point, window: 8, time: 0, interval: 0.5, modified: false)
        XCTAssertEqual(down, .inspect(click.generation))
        let token = click.generation
        XCTAssertEqual(click.handle(.up, count: 1, point: point, window: 8, time: 0.06, interval: 0.5, modified: false), .pass)
        click.identified(folder, for: token)
        XCTAssertEqual(click.handle(.down, count: 2, point: point, window: 8, time: 0.2, interval: 0.5, modified: false), .single)
        XCTAssertEqual(click.handle(.up, count: 2, point: point, window: 8, time: 0.26, interval: 0.5, modified: false), .open(folder))
        XCTAssertEqual(click.handle(.up, count: 2, point: point, window: 8, time: 0.3, interval: 0.5, modified: false), .pass)
    }

    func testUncertainClicksKeepNativeBehavior() {
        let folder = FileManager.default.temporaryDirectory
        var click = DesktopClick()
        func event(_ phase: DesktopClick.Phase, _ count: Int64, _ time: TimeInterval,
                   window: Int64 = 8, offset: CGFloat = 0, modified: Bool = false) -> DesktopClick.Response {
            let location = CGPoint(x: point.x + offset, y: point.y)
            return click.handle(phase, count: count, point: location, window: window, time: time, interval: 0.5, modified: modified)
        }
        func prepare() {
            _ = event(.down, 1, 0)
            click.identified(folder, for: click.generation)
            _ = event(.up, 1, 0.06)
        }
        prepare()
        XCTAssertEqual(event(.down, 2, 0.2, window: 9), .pass)
        prepare()
        XCTAssertEqual(event(.down, 2, 0.2, offset: 12), .pass)
        prepare()
        XCTAssertEqual(event(.down, 2, 0.2, modified: true), .pass)
        prepare()
        XCTAssertEqual(event(.down, 2, 0.9), .pass)
        prepare()
        XCTAssertEqual(event(.down, 3, 0.3), .pass)
        prepare()
        XCTAssertEqual(event(.drag, 1, 0.1), .pass)
        XCTAssertEqual(event(.down, 2, 0.25), .pass)
        prepare()
        XCTAssertEqual(event(.down, 2, 0.2), .single)
        XCTAssertEqual(event(.drag, 2, 0.21), .single)
        XCTAssertEqual(event(.up, 2, 0.3), .pass)
        prepare()
        let stale = click.generation
        _ = event(.down, 1, 0)
        _ = event(.up, 1, 0.1)
        click.identified(folder, for: stale)
        XCTAssertEqual(event(.down, 2, 0.2), .pass)
        click.identified(folder, for: click.generation)
        XCTAssertEqual(event(.up, 2, 0.3), .pass)
        XCTAssertEqual(event(.down, 1, 0.5, modified: true), .pass)
    }

    func testDesktopAcceptsOnlyDirectRealFolders() throws {
        let fm = FileManager.default
        let desk = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        let folder = desk.appendingPathComponent("项目 甲", isDirectory: true)
        let nested = folder.appendingPathComponent("内部", isDirectory: true)
        let alias = desk.appendingPathComponent("链接", isDirectory: true)
        let bundle = desk.appendingPathComponent("预览.app", isDirectory: true)
        let file = desk.appendingPathComponent("项目.txt")
        try fm.createDirectory(at: desk, withIntermediateDirectories: false)
        defer { try? fm.removeItem(at: desk) }
        try fm.createDirectory(at: nested, withIntermediateDirectories: true)
        try fm.createDirectory(at: bundle, withIntermediateDirectories: false)
        try fm.createSymbolicLink(at: alias, withDestinationURL: folder)
        try Data([7]).write(to: file)
        XCTAssertEqual(DesktopFolder.validate(folder, desktop: desk)?.path, folder.standardizedFileURL.path)
        let remote = try XCTUnwrap(URL(string: "file://not-local.invalid/Desktop/folder"))
        for item in [desk, nested, alias, file, bundle, remote, desk.appendingPathComponent("消失")] {
            XCTAssertNil(DesktopFolder.validate(item, desktop: desk), item.lastPathComponent)
        }
    }

    func testRestoreViewerDoesNotOverwriteANewerChoice() throws {
        let id = "TwinlyViewer-" + UUID().uuidString
        let suite = try XCTUnwrap(UserDefaults(suiteName: id))
        defer { suite.removePersistentDomain(forName: id) }
        var value: String? = "example.previous"
        var writable = true
        let viewer = FileViewerChoice(defaults: suite, read: { value }, write: {
            guard writable else { return false }
            value = $0
            return true
        })
        XCTAssertTrue(viewer.setEnabled(true))
        XCTAssertTrue(viewer.setEnabled(true))
        XCTAssertEqual(value, FileViewerChoice.bundleID)
        writable = false
        XCTAssertFalse(viewer.setEnabled(false))
        writable = true
        XCTAssertTrue(viewer.setEnabled(false))
        XCTAssertEqual(value, "example.previous")
        value = nil
        XCTAssertTrue(viewer.setEnabled(true))
        XCTAssertTrue(viewer.setEnabled(false))
        XCTAssertNil(value)
        XCTAssertTrue(viewer.setEnabled(true))
        value = "example.someone-else"
        XCTAssertTrue(viewer.setEnabled(false))
        XCTAssertEqual(value, "example.someone-else")
    }

    @MainActor
    func testRevealEventDecodesFileListAndSelectsFoldersWithoutEntering() async throws {
        _ = NSApplication.shared
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        let folder = root.appendingPathComponent("交付 1", isDirectory: true)
        let file = root.appendingPathComponent(".说明")
        try fm.createDirectory(at: root, withIntermediateDirectories: false)
        defer { try? fm.removeItem(at: root) }
        try fm.createDirectory(at: folder, withIntermediateDirectories: false)
        try Data([1]).write(to: file)
        let list = NSAppleEventDescriptor.list()
        XCTAssertTrue(TwinlyApp.revealURLs(list).isEmpty)
        let first = NSAppleEventDescriptor(fileURL: folder)
        XCTAssertEqual(TwinlyApp.revealURLs(first).first?.path, folder.path)
        list.insert(first, at: 1)
        list.insert(NSAppleEventDescriptor(string: folder.path), at: 2)
        list.insert(NSAppleEventDescriptor(fileURL: file), at: 3)
        let urls = TwinlyApp.revealURLs(list)
        XCTAssertEqual(urls.map(\.path), [folder.path, file.path])
        let result = FinderLocation.resolve(urls, reveal: true)
        XCTAssertEqual(result.count, 1)
        XCTAssertEqual(result.first?.folder.path, root.standardizedFileURL.path)
        XCTAssertEqual(result.first?.selection.count, 2)
        XCTAssertEqual(result.first?.needsHidden, true)
        XCTAssertEqual(FinderLocation.resolve([folder]).first?.folder.path, folder.standardizedFileURL.path)
    }
}
