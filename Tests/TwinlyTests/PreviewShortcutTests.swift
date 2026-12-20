import AppKit
import Quartz
import XCTest
@testable import Twinly

final class PreviewShortcutTests: XCTestCase {
    @MainActor
    private func key(_ window: NSWindow, _ code: UInt16 = 13, _ text: String = "w",
                     _ flags: NSEvent.ModifierFlags = .command, repeatKey: Bool = false) throws -> NSEvent {
        try XCTUnwrap(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: flags,
                                      timestamp: ProcessInfo.processInfo.systemUptime,
                                      windowNumber: window.windowNumber, context: nil,
                                      characters: text, charactersIgnoringModifiers: text,
                                      isARepeat: repeatKey, keyCode: code))
    }

    @MainActor
    func testClosePreviewKeepsTabAndReleasesItem() async throws {
        _ = NSApplication.shared
        let id = "TwinlyPreview-" + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: id))
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent(id, isDirectory: true)
        try fm.createDirectory(at: root, withIntermediateDirectories: false)
        let previousMenu = NSApp.windowsMenu
        defer {
            NSApp.windowsMenu = previousMenu
            defaults.removePersistentDomain(forName: id)
            try? fm.removeItem(at: root)
        }
        let file = root.appendingPathComponent("预览.txt")
        try Data("快速查看".utf8).write(to: file)
        let windows = BrowserWindows(defaults: defaults, isolated: true, left: root, right: root)
        let host = windows.create(), other = windows.create()
        defer { for host in windows.all { host.window?.close() } }
        let window = try XCTUnwrap(host.window)
        host.active.addTab(root)
        let menu = TwinlyApp().makeMenu(host)
        let panel = LookPanel()
        let preview = try XCTUnwrap(panel.contentView as? QLPreviewView)
        host.look = panel
        // 覆盖面板可见时的实际分支，不抢占前台窗口，也不接受鼠标操作。
        panel.alphaValue = 0
        panel.ignoresMouseEvents = true
        func show() {
            panel.display(file)
            panel.orderBack(nil)
            XCTAssertTrue(panel.isVisible)
            XCTAssertNotNil(preview.previewItem)
        }
        func checkClosed() {
            XCTAssertFalse(panel.isVisible)
            XCTAssertNil(preview.previewItem)
            XCTAssertEqual(host.active.book.items.count, 2)
        }

        show()
        XCTAssertFalse(other.route(try key(panel)))
        XCTAssertFalse(host.route(try key(panel, 13, "W", [.command, .shift])))
        XCTAssertTrue(panel.isVisible)
        XCTAssertTrue(host.route(try key(panel)))
        checkClosed()
        show()
        XCTAssertTrue(menu.performKeyEquivalent(with: try key(panel)))
        checkClosed()

        show()
        XCTAssertTrue(host.route(try key(window)))
        checkClosed()
        XCTAssertTrue(host.route(try key(window, repeatKey: true)))
        checkClosed()
        XCTAssertTrue(host.shortcuts.set(["⌘", "K"], for: .closeTab))
        for event in try [key(panel, 49, " ", []), key(panel, 53, "\u{1b}", []),
                          key(panel, 40, "k"), key(panel)] {
            show()
            XCTAssertTrue(host.route(event))
            checkClosed()
        }
        XCTAssertTrue(host.route(try key(window, 40, "k")))
        XCTAssertEqual(host.active.book.items.count, 1)
    }
}
