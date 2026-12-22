import Foundation
import zlib

/// 内置空白文档只使用固定的 Office Open XML 部件，不读取本机 Office、用户模板或作者信息。
enum OfficeDocuments {
    private static let formats = "http://schemas.openxmlformats.org"
    private static let relation = "\(formats)/officeDocument/2006/relationships"
    private static let drawing = "\(formats)/drawingml/2006/main"
    private typealias Part = (path: String, type: String, xml: String)

    static func blank(_ ext: String) throws -> Data {
        let parts: [Part]
        switch ext {
        case "docx":
            parts = [
                ("word/document.xml", "wordprocessingml.document.main", """
                <w:document xmlns:w="\(formats)/wordprocessingml/2006/main">
                    <w:body><w:p/><w:sectPr>
                        <w:pgSz w:w="11906" w:h="16838"/>
                        <w:pgMar w:top="1440" w:right="1440" w:bottom="1440" w:left="1440"
                            w:header="720" w:footer="720" w:gutter="0"/>
                    </w:sectPr></w:body>
                </w:document>
                """)
            ]
        case "xlsx":
            let sheet = "\(formats)/spreadsheetml/2006/main"
            parts = [
                ("xl/workbook.xml", "spreadsheetml.sheet.main", """
                <workbook xmlns="\(sheet)" xmlns:r="\(relation)">
                    <sheets><sheet name="Sheet1" sheetId="1" r:id="rId1"/></sheets>
                </workbook>
                """),
                ("xl/worksheets/sheet1.xml", "spreadsheetml.worksheet", """
                <worksheet xmlns="\(sheet)"><sheetData/></worksheet>
                """),
                links("xl/_rels/workbook.xml.rels", ("worksheet", "worksheets/sheet1.xml"))
            ]
        case "pptx":
            parts = presentation()
        default:
            throw FileIssue(L("不支持这个 Office 文档类型。"))
        }

        // 首项为主文档，其余部件通过各自的相对关系定位。关系文件统一使用默认类型。
        let types = parts.filter { !$0.type.isEmpty }.map {
            """
            <Override PartName="/\($0.path)" ContentType="application/vnd.openxmlformats-officedocument.\($0.type)+xml"/>
            """
        }.joined()
        let manifest = """
        <Types xmlns="\(formats)/package/2006/content-types">
            <Default Extension="rels" ContentType="application/vnd.openxmlformats-package.relationships+xml"/>
            <Default Extension="xml" ContentType="application/xml"/>
            \(types)
        </Types>
        """
        let root = links("_rels/.rels", ("officeDocument", parts[0].path))
        return archive([("[Content_Types].xml", "", manifest), root] + parts)
    }

    private static func links(_ path: String, _ targets: (String, String)...) -> Part {
        let items = targets.enumerated().map { index, target in
            """
            <Relationship Id="rId\(index + 1)" Type="\(relation)/\(target.0)" Target="\(target.1)"/>
            """
        }.joined()
        return (path, "", "<Relationships xmlns=\"\(formats)/package/2006/relationships\">\(items)</Relationships>")
    }

    /// 一张 16:9 空白幻灯片。版式和母版双向引用，便于插入新页时继续沿用主题。
    private static func presentation() -> [Part] {
        let namespaces = """
        xmlns:p="\(formats)/presentationml/2006/main" xmlns:a="\(drawing)" xmlns:r="\(relation)"
        """
        let shapes = """
        <p:cSld><p:spTree>
            <p:nvGrpSpPr><p:cNvPr id="1" name=""/><p:cNvGrpSpPr/><p:nvPr/></p:nvGrpSpPr>
            <p:grpSpPr/>
        </p:spTree></p:cSld>
        """
        return [
            ("ppt/presentation.xml", "presentationml.presentation.main", """
            <p:presentation \(namespaces)>
                <p:sldMasterIdLst><p:sldMasterId id="2147483648" r:id="rId1"/></p:sldMasterIdLst>
                <p:sldIdLst><p:sldId id="256" r:id="rId2"/></p:sldIdLst>
                <p:sldSz cx="12192000" cy="6858000" type="screen16x9"/>
                <p:notesSz cx="6858000" cy="9144000"/>
            </p:presentation>
            """),
            links("ppt/_rels/presentation.xml.rels",
                  ("slideMaster", "slideMasters/slideMaster1.xml"), ("slide", "slides/slide1.xml"),
                  ("presProps", "presProps.xml"), ("theme", "theme/theme1.xml")),
            ("ppt/presProps.xml", "presentationml.presProps", "<p:presentationPr \(namespaces)/>"),
            ("ppt/slides/slide1.xml", "presentationml.slide", "<p:sld \(namespaces)>\(shapes)</p:sld>"),
            links("ppt/slides/_rels/slide1.xml.rels", ("slideLayout", "../slideLayouts/slideLayout1.xml")),
            ("ppt/slideLayouts/slideLayout1.xml", "presentationml.slideLayout", """
            <p:sldLayout \(namespaces) type="blank" preserve="1">\(shapes)</p:sldLayout>
            """),
            links("ppt/slideLayouts/_rels/slideLayout1.xml.rels", ("slideMaster", "../slideMasters/slideMaster1.xml")),
            ("ppt/slideMasters/slideMaster1.xml", "presentationml.slideMaster", """
            <p:sldMaster \(namespaces)>
                \(shapes)
                <p:clrMap bg1="lt1" tx1="dk1" bg2="lt2" tx2="dk2" accent1="accent1" accent2="accent2"
                    accent3="accent3" accent4="accent4" accent5="accent5" accent6="accent6" hlink="hlink" folHlink="folHlink"/>
                <p:sldLayoutIdLst><p:sldLayoutId id="2147483649" r:id="rId1"/></p:sldLayoutIdLst>
            </p:sldMaster>
            """),
            links("ppt/slideMasters/_rels/slideMaster1.xml.rels",
                  ("slideLayout", "../slideLayouts/slideLayout1.xml"), ("theme", "../theme/theme1.xml")),
            ("ppt/theme/theme1.xml", "theme", theme())
        ]
    }

    private static func theme() -> String {
        // 主题和三个方案共用固定的文档元数据，不随应用界面语言切换。
        let themeName = "简洁"
        let colors = [
            ("dk1", "000000"), ("lt1", "FFFFFF"), ("dk2", "202838"), ("lt2", "E8ECF2"),
            ("accent1", "2866C5"), ("accent2", "E37731"), ("accent3", "268272"), ("accent4", "844BBB"),
            ("accent5", "3794BE"), ("accent6", "DCB03B"), ("hlink", "1652BF"), ("folHlink", "743489")
        ].map { key, value in "<a:\(key)><a:srgbClr val=\"\(value)\"/></a:\(key)>" }.joined()
        let fonts = #"<a:latin typeface="Arial"/><a:ea typeface=""/><a:cs typeface=""/>"#
        // DrawingML 的四组样式各至少需要三个条目。
        let fill = #"<a:solidFill><a:schemeClr val="phClr"/></a:solidFill>"#
        let fills = String(repeating: fill, count: 3)
        let lines = [6350, 12700, 19050].map { "<a:ln w=\"\($0)\">\(fill)</a:ln>" }.joined()
        let effects = String(repeating: "<a:effectStyle><a:effectLst/></a:effectStyle>", count: 3)
        return """
        <a:theme xmlns:a="\(drawing)" name="\(themeName)"><a:themeElements>
            <a:clrScheme name="\(themeName)">\(colors)</a:clrScheme>
            <a:fontScheme name="\(themeName)"><a:majorFont>\(fonts)</a:majorFont><a:minorFont>\(fonts)</a:minorFont></a:fontScheme>
            <a:fmtScheme name="\(themeName)">
                <a:fillStyleLst>\(fills)</a:fillStyleLst><a:lnStyleLst>\(lines)</a:lnStyleLst>
                <a:effectStyleLst>\(effects)</a:effectStyleLst><a:bgFillStyleLst>\(fills)</a:bgFillStyleLst>
            </a:fmtScheme>
        </a:themeElements></a:theme>
        """
    }

    /// 仅封装以上几 KB 固定 XML，使用 ZIP 的无压缩存储方式和固定日期，不落地中间文件。
    private static func archive(_ parts: [Part]) -> Data {
        var data = Data(), directory = Data()
        for part in parts {
            let name = Data(part.path.utf8)
            let content = Data(part.xml.utf8)
            let crc = content.withUnsafeBytes { crc32(0, $0.bindMemory(to: Bytef.self).baseAddress, uInt($0.count)) }
            let size = UInt32(content.count)
            let offset = UInt32(data.count)
            // 本地文件头和中央目录共用的字段：解压版本、标志、存储方式、时间、日期、校验和及长度。
            var header = Data()
            header.zip16(20, 0, 0, 0, 0x0021)
            header.zip32(UInt32(crc), size, size)
            header.zip16(UInt16(name.count), 0)
            data.zip32(0x04034b50)
            data.append(header)
            data.append(name)
            data.append(content)
            directory.zip32(0x02014b50)
            directory.zip16(20)
            directory.append(header)
            directory.zip16(0, 0, 0)
            directory.zip32(0, offset)
            directory.append(name)
        }
        let start = UInt32(data.count)
        data.append(directory)
        data.zip32(0x06054b50)
        data.zip16(0, 0, UInt16(parts.count), UInt16(parts.count))
        data.zip32(UInt32(directory.count), start)
        data.zip16(0)
        return data
    }
}

private extension Data {
    mutating func zip16(_ words: UInt16...) {
        for word in words { Swift.withUnsafeBytes(of: word.littleEndian) { append(contentsOf: $0) } }
    }

    mutating func zip32(_ words: UInt32...) {
        for word in words { Swift.withUnsafeBytes(of: word.littleEndian) { append(contentsOf: $0) } }
    }
}
