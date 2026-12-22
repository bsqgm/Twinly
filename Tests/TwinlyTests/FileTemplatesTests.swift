import AppKit
import XCTest
@testable import Twinly

final class FileTemplatesTests: XCTestCase {
    /// 每项测试使用独立的偏好域，导入的文件也只引用临时目录。
    private func preferences() throws -> UserDefaults {
        let id = "TwinlyTemplates-" + UUID().uuidString
        let suite = try XCTUnwrap(UserDefaults(suiteName: id))
        addTeardownBlock { suite.removePersistentDomain(forName: id) }
        return suite
    }

    func testBuiltinOrderDefaultAndFallback() throws {
        let defaults = try preferences()
        var options = TemplatePreferences(defaults)
        XCTAssertTrue(options.editName)
        XCTAssertFalse(options.autoOpen)
        XCTAssertEqual(options.defaultTemplate.ext, "txt")
        XCTAssertEqual(options.enabled.map(\.ext), ["txt", "md", "docx", "xlsx", "pptx", "json", "html", ""])
        XCTAssertEqual(options.enabled.filter(\.office).map(\.ext), ["docx", "xlsx", "pptx"])
        XCTAssertTrue(options.enabled.allSatisfy(\.builtIn))
        XCTAssertEqual(try JSONDecoder().decode([String: String].self, from: Data(options.enabled[5].content.utf8)), [:])
        XCTAssertTrue(options.enabled[6].content.contains("<!doctype html>"))
        options.remove(0)
        XCTAssertEqual(options.templates, FileTemplate.builtins)
        options.select(options.templates[3].id)
        options.move(3, to: 1)
        options.editName = false
        options.autoOpen = true
        var restored = TemplatePreferences(defaults)
        XCTAssertFalse(restored.editName)
        XCTAssertTrue(restored.autoOpen)
        XCTAssertEqual(restored.defaultTemplate.ext, "xlsx")
        XCTAssertEqual(restored.templates[1].ext, "xlsx")
        restored.setEnabled(false, at: 1)
        XCTAssertEqual(TemplatePreferences(defaults).defaultTemplate.ext, "txt")
        restored.select(restored.templates[1].id)
        XCTAssertEqual(restored.defaultTemplate.ext, "txt")
        for row in restored.templates.indices { restored.setEnabled(false, at: row) }
        XCTAssertEqual(TemplatePreferences(defaults).enabled.count, 1)

        let key = "fileTemplates.v1"
        let ids = FileTemplate.builtins.map(\.id)
        let malformed: [String: Any] = ["custom": [], "order": [ids[1], ids[1], "未知"], "disabled": ids, "selected": "未知"]
        defaults.set(try PropertyListSerialization.data(fromPropertyList: malformed, format: .binary, options: 0), forKey: key)
        let recovered = TemplatePreferences(defaults)
        XCTAssertEqual(recovered.templates.count, FileTemplate.builtins.count)
        XCTAssertEqual(recovered.enabled.count, 1)
        XCTAssertEqual(recovered.defaultTemplate.ext, "md")
        defaults.set(Data([0xff]), forKey: key)
        XCTAssertEqual(TemplatePreferences(defaults).enabled, FileTemplate.builtins)
    }

    func testCustomTextEditingAndValidation() throws {
        let defaults = try preferences()
        var options = TemplatePreferences(defaults)
        for ext in [".", "..", "x y", "x/y", "x:y", "x\\y", "m\nd", "DOCX", ".xlsx", "pptx", "txt.xls", "doc"] {
            XCTAssertThrowsError(try options.saveTemplate(title: "异常", ext: ext, content: "示例"), ext)
        }
        for title in [" ", "两\n行", "文本文档", "markdown", "文本文档  .txt"] {
            XCTAssertThrowsError(try options.saveTemplate(title: title, ext: "", content: ""))
        }
        XCTAssertThrowsError(try options.saveTemplate(title: "改写内置模板", ext: "md", content: "", row: 1))
        let text = "# 周报\n\n- 工作进度\n- 下周计划\n"
        let row = try options.saveTemplate(title: " 周报 ", ext: ".md", content: text)
        options.select(options.templates[row].id)
        var restored = TemplatePreferences(defaults)
        XCTAssertEqual(restored.defaultTemplate.title, "周报")
        XCTAssertEqual(restored.defaultTemplate.ext, "md")
        XCTAssertEqual(restored.defaultTemplate.content, text)
        XCTAssertNil(restored.defaultTemplate.source)
        XCTAssertThrowsError(try restored.saveTemplate(title: "冲突", ext: "docx", content: "无效", row: row))
        XCTAssertEqual(restored.defaultTemplate.content, text)
        try restored.saveTemplate(title: "月报", ext: "", content: "", row: row)
        XCTAssertEqual(TemplatePreferences(defaults).defaultTemplate.title, "月报")
        for other in restored.templates.indices where other != row { restored.setEnabled(false, at: other) }
        restored.remove(row)
        let final = TemplatePreferences(defaults)
        XCTAssertEqual(final.templates.count, FileTemplate.builtins.count)
        XCTAssertEqual(final.enabled.count, 1)
        XCTAssertEqual(final.defaultTemplate, final.enabled.first)
    }

    func testImportedTemplateOnlyReferencesRegularFile() throws {
        let defaults = try preferences()
        var options = TemplatePreferences(defaults)
        let fm = FileManager.default
        let folder = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try fm.createDirectory(at: folder, withIntermediateDirectories: false)
        defer { try? fm.removeItem(at: folder) }
        let original = folder.appendingPathComponent("合同.docx")
        let bytes = Data([0, 1, 2, 3])
        try bytes.write(to: original)
        let link = folder.appendingPathComponent("合同链接.docx")
        try fm.createSymbolicLink(at: link, withDestinationURL: original)
        XCTAssertThrowsError(try options.importFile(folder))
        XCTAssertThrowsError(try options.importFile(link))
        XCTAssertThrowsError(try options.importFile(folder.appendingPathComponent("缺失.md")))
        let row = try options.importFile(original)
        let item = TemplatePreferences(defaults).templates[row]
        XCTAssertFalse(item.builtIn)
        XCTAssertFalse(item.office)
        XCTAssertEqual(item.title, "合同")
        XCTAssertEqual(item.source, original)
        XCTAssertEqual(item.ext, "docx")
        XCTAssertEqual(item.content, "")
        let duplicate = try options.importFile(original)
        XCTAssertEqual(options.templates[duplicate].title, "合同 2")
        options.remove(duplicate)
        try options.saveTemplate(title: "新合同", ext: "md", content: "不能写入原文件", row: row)
        XCTAssertEqual(options.templates[row].ext, "docx")
        XCTAssertTrue(options.templates[row].content.isEmpty)
        options.remove(row)
        XCTAssertEqual(try Data(contentsOf: original), bytes)
        XCTAssertFalse(TemplatePreferences(defaults).templates.contains { $0.source == original })
    }

    @MainActor
    func testTemplatePageControlsInBothAppearances() async throws {
        _ = NSApplication.shared
        let defaults = try preferences()
        let integration = SystemIntegration(defaults: defaults, installed: false) { _ in XCTFail("设置不得打开文件夹") }
        let settings = IntegrationSettings(integration: integration)
        let window = try XCTUnwrap(settings.window)
        defer { window.close(); integration.stop() }
        let scroll = try XCTUnwrap(window.contentView as? NSScrollView)
        let main = try XCTUnwrap(scroll.documentView)
        settings.sections.selectedSegment = 1
        XCTAssertTrue(settings.sections.sendAction(settings.sections.action, to: settings.sections.target))
        let view = settings.templates
        XCTAssertTrue(scroll.documentView === view)
        XCTAssertEqual(view.table.numberOfRows, FileTemplate.builtins.count)
        let payload = try XCTUnwrap(view.tableView(view.table, pasteboardWriterForRow: 0) as? NSPasteboardItem)
        XCTAssertEqual(payload.types.count, 1)
        XCTAssertEqual(payload.string(forType: try XCTUnwrap(payload.types.first)), FileTemplate.builtins.first?.id)
        XCTAssertEqual(view.defaultType.numberOfItems, FileTemplate.builtins.count)
        XCTAssertEqual(view.editName.state, .on)
        XCTAssertEqual(view.autoOpen.state, .off)
        for appearance in [NSAppearance.Name.aqua, .darkAqua] {
            window.appearance = NSAppearance(named: appearance)
            // 等待 AppKit 提交外观变更，避免仅绘出表头。
            CATransaction.flush()
            scroll.layoutSubtreeIfNeeded()
            window.displayIfNeeded()
            view.layoutSubtreeIfNeeded()
            view.displayIfNeeded()
            for control in view.subviews {
                XCTAssertTrue(view.bounds.contains(control.frame))
                if let button = control as? NSButton {
                    XCTAssertGreaterThanOrEqual(button.frame.width, button.fittingSize.width, button.title)
                }
                if let label = control as? NSTextField {
                    XCTAssertGreaterThanOrEqual(label.frame.width, label.fittingSize.width, label.stringValue)
                }
            }
            let bitmap = try XCTUnwrap(view.bitmapImageRepForCachingDisplay(in: view.bounds))
            view.cacheDisplay(in: view.bounds, to: bitmap)
            if let path = ProcessInfo.processInfo.environment["TWINLY_PREVIEWS"] {
                let folder = URL(fileURLWithPath: path, isDirectory: true)
                try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
                let png = try XCTUnwrap(bitmap.representation(using: .png, properties: [:]))
                try png.write(to: folder.appendingPathComponent("Twinly-Templates-" + appearance.rawValue + ".png"))
            }
        }
        view.defaultType.selectItem(at: 1)
        XCTAssertTrue(view.defaultType.sendAction(view.defaultType.action, to: view.defaultType.target))
        XCTAssertEqual(TemplatePreferences(defaults).defaultTemplate.ext, "md")
        view.editName.state = .off
        view.autoOpen.state = .on
        for control in [view.editName, view.autoOpen] { XCTAssertTrue(control.sendAction(control.action, to: control.target)) }
        XCTAssertFalse(TemplatePreferences(defaults).editName)
        XCTAssertTrue(TemplatePreferences(defaults).autoOpen)
        let check = try XCTUnwrap(view.table.view(atColumn: 0, row: 1, makeIfNecessary: true) as? NSButton)
        check.state = .off
        XCTAssertTrue(check.sendAction(check.action, to: check.target))
        XCTAssertEqual(view.defaultType.numberOfItems, FileTemplate.builtins.count - 1)
        XCTAssertEqual(TemplatePreferences(defaults).defaultTemplate.ext, "txt")
        let down = try XCTUnwrap(view.subviews.compactMap { $0 as? NSButton }.first { $0.title == L("下移") })
        XCTAssertTrue(down.sendAction(down.action, to: down.target))
        XCTAssertEqual(TemplatePreferences(defaults).templates[2].ext, "md")
        settings.sections.selectedSegment = 0
        XCTAssertTrue(settings.sections.sendAction(settings.sections.action, to: settings.sections.target))
        XCTAssertTrue(scroll.documentView === main)
    }
}
