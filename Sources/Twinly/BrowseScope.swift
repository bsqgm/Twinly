import Foundation

/// 这些视图聚合多个目录的引用。tab.location 始终是进入聚合视图前的真实目录，
/// 不能把它当成聚合视图的粘贴、创建或批处理目标。
enum CollectionScope: Codable, Equatable {
    case recent, trash, color(Int)

    var title: String {
        switch self {
        case .recent: return L("最近使用")
        case .trash: return L("废纸篓")
        case .color(let value): return L("标签 · ") + Labels.title(value)
        }
    }
}

enum Labels {
    // 和 Finder 的 labelNumber 及 Palette.tags 一一对应，0 表示没有颜色。
    static let names = [L("无颜色"), L("灰色"), L("绿色"), L("紫色"), L("蓝色"), L("黄色"), L("红色"), L("橙色")]
    static let order = [6, 7, 5, 2, 4, 3, 1]
    static func title(_ number: Int) -> String {
        names.indices.contains(number) ? names[number] : names[0]
    }
}

/// 名称搜索独立于组合筛选。关闭高级筛选时，输入框里的关键词仍然有效。
struct SearchFilter: Equatable, Codable {
    enum Kind: Int, Codable, CaseIterable {
        case all, files, folders, images
        var title: String { [L("全部项目"), L("文件"), L("文件夹"), L("图片")][rawValue] }
    }
    var kind: Kind = .all
    var color: Int?
    var days: Int?
    var minimum: Int64?
    var extensions = Set<String>()
    var deep = false
    var enabled: Bool { self != SearchFilter() }

    static let imageExtensions: Set<String> = [
        "png", "jpg", "jpeg", "gif", "webp", "avif", "tif", "tiff", "bmp",
        "heic", "heif", "ico", "jp2", "jpe", "dng"
    ]

    static func parseExtensions(_ value: String) -> Set<String> {
        let separators = CharacterSet.whitespacesAndNewlines.union(CharacterSet(charactersIn: ",，;；"))
        return Set(value.lowercased().components(separatedBy: separators)
            .map { $0.trimmingCharacters(in: CharacterSet(charactersIn: ".*")) }.filter { !$0.isEmpty })
    }

    /// 大小输入用十进制 MB，和 Finder 显示单位相同。先约束范围，避免无穷值转换为整数时崩溃。
    static func parseSize(_ text: String) throws -> Int64? {
        let value = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if value.isEmpty { return nil }
        guard let mb = Double(value), mb.isFinite, mb >= 0, mb < 9_000_000_000_000 else {
            throw FileIssue(L("最小大小应为有效的非负数字，单位为 MB。"))
        }
        return Int64((mb * 1_000_000).rounded(.up))
    }

    func includes(_ entry: Entry, now: Date) -> Bool {
        switch kind {
        case .files where entry.folder: return false
        case .folders where !entry.folder: return false
        case .images where !entry.isImage: return false
        default: break
        }
        if let color, entry.tag != color { return false }
        if let days {
            guard let date = entry.modified, now.timeIntervalSince(date) < Double(days) * 86400 else { return false }
        }
        if let minimum, entry.folder || (entry.bytes ?? -1) < minimum { return false }
        if !extensions.isEmpty, entry.folder || !extensions.contains(entry.url.pathExtension.lowercased()) { return false }
        return true
    }

    func apply(_ rows: [Entry], query: String) -> [Entry] {
        let named = Directory.filter(rows, by: query)
        guard enabled else { return named }
        let now = Date()
        return named.filter { includes($0, now: now) }
    }
}

extension Entry {
    var isImage: Bool { !folder && SearchFilter.imageExtensions.contains(url.pathExtension.lowercased()) }
    var kindText: String {
        if symbolic { return folder ? L("文件夹链接") : L("符号链接") }
        if folder { return L("文件夹") }
        let ext = url.pathExtension
        return ext.isEmpty ? L("文件") : ext.uppercased() + (isImage ? L(" 图片") : L(" 文件"))
    }

    /// 多选中包含父目录和后代时只统计一次。缺少目录汇总时标记不完整，不能把未统计谎报为 0 字节。
    static func sum(_ items: [Entry]) -> String {
        var size: Int64 = 0, known = 0, missing = 0
        let folders = Set(items.filter { $0.folder && !$0.symbolic && $0.bytes != nil }.map { $0.url.path })
        for item in items {
            if !folders.isEmpty {
                // 使用已枚举的路径做纯字符串判断。无需在主线程重新解析挂载点和符号链接。
                var ancestor = (item.url.path as NSString).deletingLastPathComponent
                while !ancestor.isEmpty && ancestor != "/" && !folders.contains(ancestor) {
                    ancestor = (ancestor as NSString).deletingLastPathComponent
                }
                if folders.contains(ancestor) { continue }
            }
            if let bytes = item.bytes {
                size = size.addingReportingOverflow(bytes).overflow ? Int64.max : size + bytes
                known += 1
            } else { missing += 1 }
        }
        guard known > 0 else { return missing > 0 ? L("未统计") : L("0 字节") }
        return (missing > 0 ? L("已知 ") : "") + formattedSize(size)
    }
}

/// 目录清单和递归统计只存在于当次请求，不在磁盘上维护文件索引。
struct Listing {
    var entries: [Entry]
    var skipped = 0
    var available: Int64?
    var note = ""
}

extension Directory {
    /// 从目录内搜索时优先显示紧凑的相对位置，在聚合视图中则保留完整上级路径。
    static func parentTitle(_ url: URL, inside root: URL?) -> String {
        let parent = url.deletingLastPathComponent().path
        if let root {
            if parent == root.path { return title(root) }
            let prefix = root.path == "/" ? "/" : root.path + "/"
            if parent.hasPrefix(prefix) {
                return title(root) + "/" + String(parent.dropFirst(prefix.count))
            }
        }
        return (parent as NSString).abbreviatingWithTildeInPath
    }

    static func freeBytes(_ url: URL) -> Int64? {
        let value = try? url.resourceValues(forKeys: [.volumeAvailableCapacityKey])
        return value?.volumeAvailableCapacity.map { Int64($0) }
    }

    static func scan(_ root: URL, hidden: Bool, deep: Bool, measure: Bool,
                     cancelled: () -> Bool = { false }) throws -> Listing {
        let top = try read(root, hidden: hidden, cancelled: cancelled)
        var listing = try walk(root, entries: top, hidden: hidden, deep: deep, measure: measure, cancelled: cancelled)
        listing.available = freeBytes(root)
        return listing
    }

    /// 普通浏览先交付当前层，随后复用这批条目计算大小。深度搜索仍在一次遍历里汇总，
    /// 不为每个命中的目录再扫描一次子树。只有完整的分支才会公布字节数。
    static func walk(_ root: URL, entries top: [Entry], hidden: Bool, deep: Bool, measure: Bool,
                     progress: (([Entry]) -> Void)? = nil, cancelled: () -> Bool) throws -> Listing {
        var output = Listing(entries: deep ? [] : top)
        guard deep || measure else { return output }
        var nextUpdate = DispatchTime.now() + .milliseconds(150)
        var hasUpdates = false
        struct Frame {
            let rows: [Entry]
            let outputIndex: Int?
            // 首层总是可见。纯统计子树和应用程序包内部的条目永不出现在搜索结果中。
            let publish: Bool
            var cursor = 0
            var total: Int64 = 0
            var complete = true
        }
        var stack = [Frame(rows: top, outputIndex: nil, publish: true)]
        // 文件系统身份能识别环路和重复挂载。绝不沿子项中的符号链接递归。
        var seen = Set<Identity>()
        let rootIdentity = Identity(root, follow: true)
        if let rootIdentity { seen.insert(rootIdentity) }
        while !stack.isEmpty {
            if cancelled() { throw CancellationError() }
            let depth = stack.count - 1
            // 后面的大目录还在读取时，先交付之前算好的行。短时间内完成的小目录合并更新。
            if hasUpdates, let progress, DispatchTime.now() >= nextUpdate {
                progress(output.entries)
                hasUpdates = false
                nextUpdate = .now() + .milliseconds(150)
            }
            if stack[depth].cursor == stack[depth].rows.count {
                let done = stack.removeLast()
                if let i = done.outputIndex {
                    output.entries[i].contentCount = done.rows.count
                    if measure && done.complete { output.entries[i].bytes = done.total }
                    if !deep { hasUpdates = true }
                }
                if depth > 0 {
                    let (sum, overflow) = stack[depth - 1].total.addingReportingOverflow(done.total)
                    stack[depth - 1].total = sum
                    if overflow || !done.complete { stack[depth - 1].complete = false }
                }
                continue
            }
            let index = stack[depth].cursor
            let child = stack[depth].rows[index]
            stack[depth].cursor += 1
            var record: Int?
            if !deep && depth == 0 {
                // 单栏切换回双栏时可直接沿用同一批清单中已汇总的部分。
                if child.bytes != nil { continue }
                record = index
            } else if stack[depth].publish {
                record = output.entries.count
                output.entries.append(child)
            }
            if !child.symbolic && (child.folder || (measure && child.isPackage)) {
                // 首层清单和统计之间可能发生替换。重新确认末级仍为真实目录，
                // 自动统计不跨入挂载在其下的其他磁盘。
                guard let id = Identity(child.url, requiringDirectory: true),
                      deep || id.device == rootIdentity?.device, seen.insert(id).inserted else {
                    stack[depth].complete = false
                    output.skipped += 1
                    continue
                }
                do {
                    let publish = stack[depth].publish && deep && !child.isPackage
                    let source = child.isPackage ? URL(fileURLWithPath: child.url.path, isDirectory: true) : child.url
                    let rows = try read(source, hidden: hidden, sizesOnly: !publish, cancelled: cancelled)
                    stack.append(Frame(rows: rows, outputIndex: record, publish: publish))
                } catch is CancellationError { throw CancellationError() }
                catch {
                    stack[depth].complete = false
                    output.skipped += 1
                }
            } else if !child.symbolic {
                let (sum, overflow) = stack[depth].total.addingReportingOverflow(child.bytes ?? 0)
                stack[depth].total = sum
                if overflow || child.bytes == nil { stack[depth].complete = false }
            }
        }
        return output
    }
}
