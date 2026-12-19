import Foundation
import Darwin

struct FileIssue: LocalizedError {
    let message: String
    init(_ message: String) { self.message = message }
    var errorDescription: String? { message }
}

/// 用设备号和文件编号标识实际对象，不跟随末级符号链接。撤销前核对身份，
/// 以免同一路径已被另一个文件占用时移动不相关的数据。
struct Identity: Hashable {
    let device: dev_t
    let node: ino_t

    init?(_ url: URL, follow: Bool = false) {
        var info = stat()
        let resolved = follow ? url.resolvingSymlinksInPath() : url
        guard lstat(resolved.path, &info) == 0 else { return nil }
        device = info.st_dev
        node = info.st_ino
    }
}

struct Relocation {
    let old: URL
    let new: URL
    let identity: Identity?
    let trashed: Bool

    init(_ old: URL, _ new: URL, trashed: Bool = false) {
        self.old = old
        self.new = new
        self.trashed = trashed
        self.identity = Identity(new)
    }
}

struct JobResult {
    var produced: [URL] = []
    var moved: [Relocation] = []
    var failures: [String] = []
}

enum FileJob {
    case folder(URL, String)
    case rename(URL, String)
    case transfer([URL], to: URL, move: Bool)
    case trash([URL])
    case undo([Relocation])

    var action: String {
        switch self {
        case .folder: return "新建文件夹"
        case .rename: return "重命名"
        case .transfer(_, _, let move): return move ? "移动" : "复制"
        case .trash: return "移到废纸篓"
        case .undo: return "撤销"
        }
    }

    /// 此入口只接受文件名。带路径的字符和特殊目录名不能作为子项提交。
    static func child(_ name: String, under parent: URL, directory: Bool) throws -> URL {
        guard !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              name != ".", name != "..", !name.contains("/"), !name.contains(":"),
              !name.contains("\0") else { throw FileIssue("请填写有效名称，不要包含斜杠或冒号。") }
        return parent.appendingPathComponent(name, isDirectory: directory)
    }

    private static func requireFree(_ url: URL) throws {
        // fileExists 会漏掉悬空链接。使用 lstat 也能保护这些已有的目录项。
        guard Identity(url) == nil else { throw FileIssue("已存在「\(url.lastPathComponent)」，没有覆盖原项目。") }
    }

    private static func ensureSafeTarget(_ source: URL, _ target: URL) throws {
        let resolved = target.resolvingSymlinksInPath().standardizedFileURL
        guard let original = Identity(source), source.path != "/" else {
            throw FileIssue("找不到源项目或不支持操作磁盘根目录。")
        }
        // 同时按路径和实际目录编号检查，拦截通过链接和大小写差异绕回源目录的情况。
        let path = source.standardizedFileURL.path
        if resolved.path == path || resolved.path.hasPrefix(path + "/") ||
            Directory.ancestors(resolved).contains(where: { Identity($0) == original }) {
            throw FileIssue("不能把文件夹放入它自身或子目录。")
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
        // 同目录复制或目标已有同名项目时，按 Finder 习惯为副本生成独立名称。
        if Identity(dest) == nil { return dest }
        let ext = from.hasDirectoryPath ? "" : (name as NSString).pathExtension
        let base = ext.isEmpty ? name : (name as NSString).deletingPathExtension
        for n in 1...9999 {
            let suffix = n == 1 ? " 副本" : " 副本 \(n)"
            let candidate = parent.appendingPathComponent(base + suffix + (ext.isEmpty ? "" : "." + ext), isDirectory: from.hasDirectoryPath)
            if Identity(candidate) == nil { return candidate }
        }
        throw FileIssue("无法生成可用的副本名称。")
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
    func run() -> JobResult {
        let fm = FileManager.default
        var result = JobResult()
        func attempt(_ item: URL, _ work: () throws -> Void) {
            do { try work() }
            catch { result.failures.append("\(item.lastPathComponent)　\(error.localizedDescription)") }
        }
        switch self {
        case .folder(let parent, let name):
            attempt(parent) {
                let url = try Self.child(name, under: parent, directory: true)
                try Self.requireFree(url)
                try fm.createDirectory(at: url, withIntermediateDirectories: false)
                result.produced.append(url)
            }
        case .rename(let old, let name):
            attempt(old) {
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
                    } else {
                        try fm.copyItem(at: source, to: dest)
                    }
                    result.produced.append(dest)
                }
            }
        case .trash(let urls):
            for url in Self.distinct(urls) {
                attempt(url) {
                    guard url.path != "/" else { throw FileIssue("不支持操作磁盘根目录。") }
                    var output: NSURL?
                    try fm.trashItem(at: url, resultingItemURL: &output)
                    if let output { result.moved.append(Relocation(url, output as URL, trashed: true)) }
                }
            }
        case .undo(let moves):
            for move in moves.reversed() {
                attempt(move.new) {
                    guard let identity = move.identity, Identity(move.new) == identity else {
                        throw FileIssue("该项目已被替换或移走，无法安全撤销。")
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
