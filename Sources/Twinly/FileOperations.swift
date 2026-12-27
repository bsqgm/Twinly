import Foundation
import Darwin

struct FileIssue: LocalizedError {
    let message: String
    init(_ message: String) { self.message = message }
    var errorDescription: String? { message }
}

/// 用设备号和文件编号标识实际对象，不跟随末级符号链接。撤销前核对身份，
/// 以免同一路径已被另一个文件占用时移动不相关的数据。
struct Identity: Hashable, Codable {
    let device: dev_t
    let node: ino_t

    init?(_ url: URL, follow: Bool = false, requiringDirectory: Bool = false) {
        var info = stat()
        let resolved = follow ? url.resolvingSymlinksInPath() : url
        guard lstat(resolved.path, &info) == 0 else { return nil }
        if requiringDirectory, info.st_mode & S_IFMT != S_IFDIR { return nil }
        self.init(info: info)
    }

    init(info: stat) {
        device = info.st_dev
        node = info.st_ino
    }
}

struct Relocation: Codable {
    private(set) var old: URL
    let new: URL
    let identity: Identity?
    let trashed: Bool

    init(_ old: URL, _ new: URL, trashed: Bool = false) {
        self.old = old
        self.new = new
        self.trashed = trashed
        self.identity = Identity(new)
    }

    /// 选择其他还原目录时只改变目的地，沿用最初记录的身份，防止同名替换。
    func restoredTo(_ folder: URL) -> Relocation {
        var copy = self
        copy.old = folder.appendingPathComponent(old.lastPathComponent, isDirectory: new.hasDirectoryPath)
        return copy
    }
}

struct JobResult {
    var produced: [URL] = []
    var moved: [Relocation] = []
    var failures: [String] = []
    var completed = Set<String>()
    var creations: [Creation] = []
    var colors: [Recolor] = []

    mutating func created(_ url: URL) {
        produced.append(url)
        if let receipt = Creation(url) { creations.append(receipt) }
        else { failures.append(L("已创建「{0}」，但无法安全记录撤销所需的信息。", url.lastPathComponent)) }
    }
}

enum FileJob {
    case create(NewItem, String)
    case rename(URL, String, expected: Identity? = nil)
    case transfer([URL], to: URL, move: Bool)
    case trash([URL])
    case undo([Relocation])
    case restore([Relocation])
    case undoCreation([Creation])
    case color([URL], Int)
    case restoreColors([Recolor])

    static func folder(_ parent: URL, _ name: String) -> FileJob {
        .create(NewItem(in: parent), name)
    }

    var action: String {
        switch self {
        case .create(let item, _): return item.action
        case .rename: return L("重命名")
        case .transfer(_, _, let move): return move ? L("移动") : L("复制")
        case .trash: return L("移到废纸篓")
        case .undo, .undoCreation, .restoreColors: return L("撤销")
        case .restore: return L("还原")
        case .color(_, let value): return value == 0 ? L("移除颜色标签") : L("设置颜色标签")
        }
    }

    /// 此入口只接受文件名。带路径的字符和特殊目录名不能作为子项提交。
    static func child(_ name: String, under parent: URL, directory: Bool) throws -> URL {
        // 按 Unicode 标量检查路径分隔符，避免组合音标把斜杠并进一个 Swift 字符。
        guard !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              name != ".", name != "..",
              !name.unicodeScalars.contains(where: { $0 == "\0" || $0 == "/" || $0 == ":" }) else {
            throw FileIssue(L("请填写有效名称，不要包含斜杠或冒号。"))
        }
        return parent.appendingPathComponent(name, isDirectory: directory)
    }

    private static func requireFree(_ url: URL) throws {
        // fileExists 会漏掉悬空链接。使用 lstat 也能保护这些已有的目录项。
        guard Identity(url) == nil else { throw FileIssue(L("已存在「{0}」，没有覆盖原项目。", url.lastPathComponent)) }
    }

    private static func ensureSafeTarget(_ source: URL, _ target: URL) throws {
        let resolved = target.resolvingSymlinksInPath().standardizedFileURL
        guard let original = Identity(source), source.path != "/" else {
            throw FileIssue(L("找不到源项目或不支持操作磁盘根目录。"))
        }
        // 同时按路径和实际目录编号检查，拦截通过链接和大小写差异绕回源目录的情况。
        let path = source.standardizedFileURL.path
        if resolved.path == path || resolved.path.hasPrefix(path + "/") ||
            Directory.ancestors(resolved).contains(where: { Identity($0) == original }) {
            throw FileIssue(L("不能把文件夹放入它自身或子目录。"))
        }
    }

    private static func destination(_ from: URL, in parent: URL, moving: Bool) throws -> URL {
        try ensureSafeTarget(from, parent)
        let name = from.lastPathComponent
        let dest = parent.appendingPathComponent(name, isDirectory: from.hasDirectoryPath)
        if moving {
            try requireFree(dest)
            return dest
        }
        return try unoccupied(name, under: parent, directory: from.hasDirectoryPath)
    }

    // 同目录复制或目标已有同名项目时，按 Finder 习惯为副本生成独立名称。
    private static func unoccupied(_ name: String, under parent: URL, directory: Bool) throws -> URL {
        let dest = parent.appendingPathComponent(name, isDirectory: directory)
        if Identity(dest) == nil { return dest }
        let ext = directory ? "" : (name as NSString).pathExtension
        let base = ext.isEmpty ? name : (name as NSString).deletingPathExtension
        for n in 1...9999 {
            let suffix = n == 1 ? L(" 副本") : L(" 副本 {0}", n)
            let candidate = parent.appendingPathComponent(base + suffix + (ext.isEmpty ? "" : "." + ext), isDirectory: directory)
            if Identity(candidate) == nil { return candidate }
        }
        throw FileIssue(L("无法生成可用的副本名称。"))
    }

    /// 外部拖放可能同时带来文件夹及它包含的文件。去掉重复和被父目录覆盖的项目。
    static func distinct(_ urls: [URL]) -> [URL] {
        let paths = Set(urls.filter(\.isFileURL).map { $0.standardizedFileURL.path })
        var seen = Set<String>()
        return urls.filter { url in
            let path = url.standardizedFileURL.path
            guard url.isFileURL, seen.insert(path).inserted else { return false }
            return !Directory.ancestors(url).dropLast().contains { paths.contains($0.path) }
        }
    }

    /// 每个项目单独处理错误。部分成功时返回真实完成清单，不清理用户文件或静默覆盖。
    func run(bin: RecycleBin = .system) -> JobResult {
        let fm = FileManager.default
        var result = JobResult()
        func attempt(_ item: URL, _ work: () throws -> Void) {
            do {
                try work()
                result.completed.insert(item.standardizedFileURL.path)
            }
            catch { result.failures.append("\(item.lastPathComponent)　\(error.localizedDescription)") }
        }
        switch self {
        case .create(let item, let name):
            attempt(item.parent) {
                let receipt = try item.create(name)
                result.produced.append(receipt.url)
                result.creations.append(receipt)
            }
        case .rename(let old, let name, let expected):
            attempt(old) {
                // 编辑框打开后，同一路径可能已被其他应用替换。队列真正执行时再次核验身份。
                if let expected, Identity(old) != expected { throw FileIssue(L("原项目已移走或被替换，未重命名。")) }
                let dest = try Self.child(name, under: old.deletingLastPathComponent(), directory: old.hasDirectoryPath)
                if old.lastPathComponent == name { return }
                try Self.requireFree(dest)
                try fm.moveItem(at: old, to: dest)
                result.moved.append(Relocation(old, dest))
                result.produced.append(dest)
            }
        case .transfer(let urls, let target, let moving):
            for source in Self.distinct(urls) {
                attempt(source) {
                    let dest = try Self.destination(source, in: target, moving: moving)
                    if moving {
                        try fm.moveItem(at: source, to: dest)
                        result.moved.append(Relocation(source, dest))
                        result.produced.append(dest)
                    } else {
                        try fm.copyItem(at: source, to: dest)
                        result.created(dest)
                    }
                }
            }
        case .trash(let urls):
            for url in Self.distinct(urls) {
                attempt(url) {
                    guard url.path != "/" else { throw FileIssue(L("不支持操作磁盘根目录。")) }
                    let output = try bin.put(url)
                    result.moved.append(Relocation(url, output, trashed: true))
                }
            }
        case .color(let urls, let value):
            var touched = Set<String>()
            for item in urls where item.isFileURL && touched.insert(item.path).inserted {
                attempt(item) {
                    guard let id = Identity(item) else { throw FileIssue(L("项目已经不存在。")) }
                    let before = try ColorState.read(item)
                    if before.color == value { return }
                    let after = try ColorState.write(value, to: item)
                    if before != after {
                        result.colors.append(Recolor(url: item, identity: id, before: before, after: after))
                    }
                    guard after.color == value else { throw FileIssue(L("磁盘没有保存这个颜色，请检查写入权限。")) }
                }
            }
        case .restoreColors(let changes):
            for change in changes { attempt(change.url) { try change.restore() } }
        case .undoCreation(let items):
            for receipt in items.reversed() {
                attempt(receipt.url) {
                    guard receipt.url.path != "/", receipt.matches() else {
                        throw FileIssue(L("项目已变更、移走或被替换，已保留现状。"))
                    }
                    let output = try bin.put(receipt.url)
                    result.moved.append(Relocation(receipt.url, output, trashed: true))
                }
            }
        case .restore(let moves):
            for move in moves {
                attempt(move.new) {
                    guard move.trashed, let identity = move.identity, Identity(move.new) == identity else {
                        throw FileIssue(L("废纸篓中原项目已移走或被替换。"))
                    }
                    let parent = move.old.deletingLastPathComponent()
                    try Self.ensureSafeTarget(move.new, parent)
                    // 手动还原时，名字若已被占用就生成保留原扩展名的新名称。
                    let dest = try Self.unoccupied(move.old.lastPathComponent, under: parent, directory: move.new.hasDirectoryPath)
                    try fm.moveItem(at: move.new, to: dest)
                    result.moved.append(Relocation(move.new, dest))
                    result.created(dest)
                }
            }
        case .undo(let moves):
            for move in moves.reversed() {
                attempt(move.new) {
                    guard let identity = move.identity, Identity(move.new) == identity else {
                        throw FileIssue(L("该项目已被替换或移走，无法安全撤销。"))
                    }
                    try Self.requireFree(move.old)
                    try fm.moveItem(at: move.new, to: move.old)
                    result.moved.append(Relocation(move.new, move.old))
                    result.produced.append(move.old)
                }
            }
        }
        return result
    }
}
