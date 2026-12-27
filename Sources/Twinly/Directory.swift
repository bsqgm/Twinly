import Foundation
import Darwin

struct Entry: Equatable {
    let url: URL
    let name: String
    let folder: Bool
    let symbolic: Bool
    let modified: Date?
    var bytes: Int64?
    let tag: Int
    var contentCount: Int?
    var tagNames: [String] = []
    var created: Date?
    var localizedType: String?
    var writable: Bool?
    // 应用程序和文档包在界面上始终是一个项目，容量统计时才进入包内读取字节数。
    var isPackage = false

    /// 包在文件区只占一行，和普通文件夹一样可以汇总大小。链接不递归。
    var canMeasure: Bool { !symbolic && (folder || isPackage) }

    /// “文件年龄”统一使用修改时间，不把创建日期或访问时间混进来。
    func age(now: Date = Date()) -> (text: String, band: Int) {
        guard let modified else { return ("—", 3) }
        let minutes = max(0, Int(now.timeIntervalSince(modified) / 60))
        switch minutes {
        case 0: return (L("刚刚"), 0)
        case 1..<60: return (L("{0} 分钟前", minutes), 0)
        case 60..<1440: return (L("{0} 小时前", minutes / 60), 0)
        case 1440..<10080: return (L("{0} 天前", minutes / 1440), 1)
        case 10080..<43200: return (L("{0} 周前", minutes / 10080), 2)
        default:
            let formatter = DateFormatter()
            formatter.dateFormat = "yyyy/MM/dd"
            return (formatter.string(from: modified), 3)
        }
    }

    var sizeText: String {
        guard let bytes else { return "—" }
        return Self.formattedSize(bytes)
    }

    static func formattedSize(_ bytes: Int64) -> String {
        // 系统格式化器有时将零值拼写为英文。空目录和空文件都明确表示为 0 字节。
        bytes == 0 ? L("0 字节") : ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file)
    }
}

enum Directory {
    static let home = FileManager.default.homeDirectoryForCurrentUser
    static let documents = home.appendingPathComponent("Documents", isDirectory: true)
    static let applications = URL(fileURLWithPath: "/Applications", isDirectory: true)
    static let root = URL(fileURLWithPath: "/", isDirectory: true)
    static let shortcuts: [(String, String, URL)] = [
        (L("个人"), "house", home), (L("桌面"), "menubar.dock.rectangle", home.appendingPathComponent("Desktop", isDirectory: true)),
        (L("下载"), "arrow.down.circle", home.appendingPathComponent("Downloads", isDirectory: true)),
        (L("文稿"), "doc.text", documents),
        (L("图片"), "photo", home.appendingPathComponent("Pictures", isDirectory: true)),
        (L("应用程序"), "square.grid.2x2", applications)
    ]

    static func title(_ url: URL) -> String {
        if url.path == "/" { return FileManager.default.displayName(atPath: "/") }
        return shortcuts.first { $0.2.path == url.path }?.0 ?? url.lastPathComponent
    }

    static func ancestors(_ url: URL) -> [URL] {
        var result: [URL] = []
        var cursor = url.standardizedFileURL
        while true {
            result.append(cursor)
            let up = cursor.deletingLastPathComponent()
            if cursor.path == "/" || up.path == cursor.path { break }
            cursor = up
        }
        return result.reversed()
    }

    private static let keys: Set<URLResourceKey> = [
        .isDirectoryKey, .isPackageKey, .isSymbolicLinkKey, .tagNamesKey,
        .contentModificationDateKey, .fileSizeKey, .labelNumberKey,
        .creationDateKey, .localizedTypeDescriptionKey, .isWritableKey
    ]

    // 仅为累计容量而读取的后代无需取 Finder 标签、文件类型名称及写入权限。
    private static let sizeKeys: Set<URLResourceKey> = [.isDirectoryKey, .isSymbolicLinkKey, .fileSizeKey]

    /// 最近文件、标签和废纸篓与普通目录使用同一套元数据解析。无法读取时不把它当作可编辑的目录。
    static func entry(_ resource: URL, parent: URL? = nil, sizesOnly: Bool = false) -> Entry? {
        // 目录枚举的 URL 携带本次预取的属性，可直接复用。最近记录和颜色聚合会重复
        // 使用旧 URL，必须换成独立的新地址，防止 Finder 颜色、大小和修改时间停留在上次读取。
        let url = parent == nil ? URL(fileURLWithPath: resource.path, isDirectory: resource.hasDirectoryPath) : resource
        guard let values = try? url.resourceValues(forKeys: sizesOnly ? sizeKeys : keys) else { return nil }
        let link = values.isSymbolicLink == true
        let base = parent ?? url.deletingLastPathComponent().standardizedFileURL
        if sizesOnly {
            // 在不展示的子树中把嵌套的包当作普通目录统计，既不解析链接，也不向结果列表暴露内部文件。
            let folder = values.isDirectory == true
            let clean = base.appendingPathComponent(url.lastPathComponent, isDirectory: folder)
            return Entry(url: clean, name: clean.lastPathComponent, folder: folder, symbolic: link, modified: nil,
                         bytes: folder ? nil : values.fileSize.map { Int64($0) }, tag: 0)
        }
        let isPackage = !link && values.isDirectory == true && values.isPackage == true
        var folder = values.isDirectory == true && !isPackage
        if link {
            let target = try? url.resolvingSymlinksInPath().resourceValues(forKeys: [.isDirectoryKey, .isPackageKey])
            folder = target?.isDirectory == true && target?.isPackage != true
        }
        let clean = base.appendingPathComponent(url.lastPathComponent, isDirectory: folder)
        return Entry(url: clean, name: clean.lastPathComponent, folder: folder,
                     symbolic: link, modified: values.contentModificationDate,
                     bytes: (folder || isPackage) ? nil : values.fileSize.map { Int64($0) },
                     tag: values.labelNumber ?? 0, tagNames: values.tagNames ?? [],
                     created: values.creationDate, localizedType: values.localizedTypeDescription, writable: values.isWritable,
                     isPackage: isPackage)
    }

    /// 只读取当前层。预取展示字段，避免在主线程的绘制、滚动、排序期间重复查询磁盘。
    static func read(_ directory: URL, hidden: Bool, sizesOnly: Bool = false,
                     cancelled: () -> Bool = { false }) throws -> [Entry] {
        if cancelled() { throw CancellationError() }
        // 枚举器可能返回 /private/var/... 等解析后的别名。保留导航时使用的父路径，
        // 以免返回上级、切到分栏时，同一个目录在选择集合与枚举结果中变成两个路径。
        let parent = directory.standardizedFileURL
        let urls = try FileManager.default.contentsOfDirectory(
            at: directory, includingPropertiesForKeys: Array(sizesOnly ? sizeKeys : keys),
            options: hidden ? [] : [.skipsHiddenFiles])
        var result: [Entry] = []
        result.reserveCapacity(urls.count)
        for url in urls {
            if cancelled() { throw CancellationError() }
            if let row = entry(url, parent: parent, sizesOnly: sizesOnly) { result.append(row) }
            else {
                // 目录仍包含此项但属性不可读时保留占位。统计会标注未知，避免消失或显示虚假的大小。
                let fallback = parent.appendingPathComponent(url.lastPathComponent, isDirectory: url.hasDirectoryPath)
                result.append(Entry(url: fallback, name: url.lastPathComponent, folder: false,
                                    symbolic: false, modified: nil, bytes: nil, tag: 0))
            }
        }
        return result
    }

    static func sorted(_ rows: [Entry], order: Order, ascending: Bool, foldersFirst: Bool = true) -> [Entry] {
        // 原始顺序保留枚举或聚合源的相对次序，置顶只把两组分开，降序也不颠倒组别。
        if order == .original {
            let ordered = ascending ? rows : Array(rows.reversed())
            return foldersFirst ? ordered.filter(\.folder) + ordered.filter { !$0.folder } : ordered
        }
        return rows.sorted { a, b in
            if foldersFirst && a.folder != b.folder { return a.folder }
            if order == .modified && a.modified != b.modified {
                let l = a.modified ?? .distantPast, r = b.modified ?? .distantPast
                return ascending ? l < r : l > r
            }
            if order == .size && a.bytes != b.bytes {
                let l = a.bytes ?? -1, r = b.bytes ?? -1
                return ascending ? l < r : l > r
            }
            let cmp = a.name.localizedStandardCompare(b.name)
            return ascending ? cmp == .orderedAscending : cmp == .orderedDescending
        }
    }

    static func filter(_ rows: [Entry], by text: String) -> [Entry] {
        text.isEmpty ? rows : rows.filter { $0.name.localizedStandardContains(text) }
    }

    /// 过滤与绘制共享匹配规则。按字面量查找，点号等扩展名字符不解析为通配符。
    static let quickOptions: String.CompareOptions = [.caseInsensitive, .widthInsensitive, .diacriticInsensitive]

    static func quickRows(_ rows: [Entry], text: String) -> [Entry] {
        guard !text.isEmpty else { return rows }
        return rows.filter { $0.name.range(of: text, options: quickOptions) != nil }
    }

    /// AppKit 按 UTF-16 取属性范围，不能直接使用 Swift 字符数作为下标。
    static func highlights(in name: String, text: String) -> [NSRange] {
        guard !text.isEmpty else { return [] }
        var start = name.startIndex
        var ranges: [NSRange] = []
        while start < name.endIndex,
              let match = name.range(of: text, options: quickOptions, range: start..<name.endIndex),
              match.upperBound > start {
            ranges.append(NSRange(match, in: name))
            start = match.upperBound
        }
        return ranges
    }

    /// 支持本地绝对路径、相对路径、~ 和 file URL。粘贴文件路径只定位该文件，不执行它。
    static func resolve(_ value: String, from current: URL) throws -> (folder: URL, file: URL?) {
        var text = value.trimmingCharacters(in: .whitespacesAndNewlines)
        if text.count >= 2, (text.first == "\"" && text.last == "\"") || (text.first == "'" && text.last == "'") {
            text = String(text.dropFirst().dropLast())
        }
        guard !text.isEmpty else { throw FileIssue(L("请输入文件夹或文件路径。")) }
        let url: URL
        if text.lowercased().hasPrefix("file:"), let path = URL(string: text), path.isFileURL {
            url = path.standardizedFileURL
        } else {
            let path = (text as NSString).expandingTildeInPath
            url = URL(fileURLWithPath: path, relativeTo: current).absoluteURL.standardizedFileURL
        }
        var directory: ObjCBool = false
        guard FileManager.default.fileExists(atPath: url.path, isDirectory: &directory)
        else { throw FileIssue(L("路径不存在或没有读取权限。")) }
        if directory.boolValue { return (URL(fileURLWithPath: url.path, isDirectory: true), nil) }
        return (url.deletingLastPathComponent(), url)
    }
}

/// 只监听当前显示的目录。一个系统事件可能对应多次写入，调用方负责短时间合并。
/// 取消处理器在队列不再使用文件描述符后执行，避免复用描述符造成错误刷新。
final class DirectoryWatch {
    private let source: DispatchSourceFileSystemObject

    init?(_ url: URL, changed: @escaping () -> Void) {
        let fd = open(url.path, O_EVTONLY)
        guard fd >= 0 else { return nil }
        source = DispatchSource.makeFileSystemObjectSource(
            fileDescriptor: fd, eventMask: [.write, .rename, .delete, .attrib, .revoke], queue: .main)
        source.setEventHandler(handler: changed)
        source.setCancelHandler { close(fd) }
        source.resume()
    }

    deinit { source.cancel() }
}
