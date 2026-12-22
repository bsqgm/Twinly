import Foundation
import XCTest
@testable import Twinly

final class OfficeDocumentsTests: XCTestCase {
    /// 系统解压器独立核对 ZIP 目录和校验和。只解压本次生成的固定模板到隔离目录。
    private func parts(_ ext: String) throws -> [String: XMLElement] {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent("TwinlyOffice-" + UUID().uuidString, isDirectory: true)
        try fm.createDirectory(at: root, withIntermediateDirectories: false)
        defer { try? fm.removeItem(at: root) }
        let file = root.appendingPathComponent("空白." + ext)
        let unpacked = root.appendingPathComponent("部件", isDirectory: true)
        try OfficeDocuments.blank(ext).write(to: file, options: .withoutOverwriting)
        let unzip = Process()
        unzip.executableURL = URL(fileURLWithPath: "/usr/bin/unzip")
        unzip.arguments = ["-qn", file.path, "-d", unpacked.path]
        unzip.environment = [:]
        try unzip.run()
        unzip.waitUntilExit()
        XCTAssertEqual(unzip.terminationStatus, 0)

        var xml = [String: XMLElement]()
        let contents = try XCTUnwrap(fm.enumerator(atPath: unpacked.path))
        for case let part as String in contents where part.hasSuffix(".rels") || part.hasSuffix(".xml") {
            let url = unpacked.appendingPathComponent(part)
            let doc = try XMLDocument(data: Data(contentsOf: url), options: .nodeLoadExternalEntitiesNever)
            xml[part] = try XCTUnwrap(doc.rootElement()?.copy() as? XMLElement)
        }
        XCTAssertEqual(xml["[Content_Types].xml"]?.localName, "Types")
        XCTAssertEqual(xml["_rels/.rels"]?.localName, "Relationships")
        // 检查所有关系，尤其是演示文稿中幻灯片、母版、版式和主题间的跨目录引用。
        for (path, root) in xml where path.hasSuffix(".rels") {
            let base = unpacked.appendingPathComponent(path).deletingLastPathComponent().deletingLastPathComponent()
            for case let link as XMLElement in root.children ?? [] {
                let target = try XCTUnwrap(link.attribute(forName: "Target")?.stringValue)
                let url = base.appendingPathComponent(target).standardizedFileURL
                let name = String(url.path.dropFirst(unpacked.standardizedFileURL.path.count + 1))
                XCTAssertNotNil(xml[name], "\(path) 中的 \(target) 无效")
            }
        }
        return xml
    }

    func testBlankDocumentsHaveEditableContent() throws {
        let word = try parts("docx")
        let document = try XCTUnwrap(word["word/document.xml"])
        XCTAssertEqual(document.localName, "document")
        XCTAssertEqual(try document.nodes(forXPath: "./w:body/w:p").count, 1)
        XCTAssertEqual(try document.nodes(forXPath: "./w:body/w:sectPr").count, 1)

        let book = try parts("xlsx")
        XCTAssertEqual(book["xl/workbook.xml"]?.localName, "workbook")
        XCTAssertEqual(book["xl/worksheets/sheet1.xml"]?.elements(forName: "sheetData").count, 1)

        let slides = try parts("pptx")
        XCTAssertEqual(slides["ppt/presentation.xml"]?.localName, "presentation")
        XCTAssertEqual(slides["ppt/slides/slide1.xml"]?.localName, "sld")
        XCTAssertEqual(slides["ppt/slideLayouts/slideLayout1.xml"]?.attribute(forName: "type")?.stringValue, "blank")
        XCTAssertEqual(slides["ppt/slideMasters/slideMaster1.xml"]?.localName, "sldMaster")
        let theme = try XCTUnwrap(slides["ppt/theme/theme1.xml"])
        XCTAssertEqual(theme.localName, "theme")
        XCTAssertEqual(theme.attribute(forName: "name")?.stringValue, "简洁")
        for scheme in ["clrScheme", "fontScheme", "fmtScheme"] {
            let names = try theme.nodes(forXPath: "./a:themeElements/a:\(scheme)/@name")
            XCTAssertEqual(names.compactMap(\.stringValue), ["简洁"], scheme)
        }
        XCTAssertThrowsError(try OfficeDocuments.blank("doc"))
    }
}
