import Foundation
import Darwin

/// 撤销新建或复制时，路径相同并不能证明文件还是当时的副本。
/// 以设备、文件号、修改时间和长度核对顶层项目。即使核对成功，也只移入系统废纸篓。
struct Creation {
    let url: URL
    let identity: Identity
    private let length: off_t
    private let modified: timespec

    init?(_ url: URL) {
        var info = stat()
        guard lstat(url.path, &info) == 0 else { return nil }
        self.init(url, info: info)
    }

    /// 写入新文件时直接沿用已打开文件的元数据，避免按路径重读时将同名替换项记入撤销。
    init(_ url: URL, info: stat) {
        self.url = url
        identity = Identity(info: info)
        length = info.st_size
        modified = info.st_mtimespec
    }

    func matches() -> Bool {
        guard let current = Creation(url) else { return false }
        return identity == current.identity && length == current.length &&
            modified.tv_sec == current.modified.tv_sec && modified.tv_nsec == current.modified.tv_nsec
    }
}

/// 颜色用系统资源键读写。避免直接改扩展属性或清空文件的所有自定义标签。
struct ColorState: Equatable {
    let color: Int
    let names: [String]

    static func read(_ url: URL) throws -> ColorState {
        // 新建 URL 绕过上一次枚举附带的资源缓存，保证写入及撤销前看到实际状态。
        let fresh = URL(fileURLWithPath: url.path, isDirectory: url.hasDirectoryPath)
        let values = try fresh.resourceValues(forKeys: [.labelNumberKey, .tagNamesKey, .isSymbolicLinkKey])
        guard values.isSymbolicLink != true else { throw FileIssue(L("请直接选择原项目设置标签。")) }
        return ColorState(color: values.labelNumber ?? 0, names: values.tagNames ?? [])
    }

    static func write(_ color: Int, to url: URL) throws -> ColorState {
        guard Labels.names.indices.contains(color) else { throw FileIssue(L("无效的标签颜色。")) }
        var target = URL(fileURLWithPath: url.path, isDirectory: url.hasDirectoryPath)
        var values = URLResourceValues()
        values.labelNumber = color
        try target.setResourceValues(values)
        return try read(target)
    }
}

struct Recolor {
    let url: URL
    let identity: Identity
    let before: ColorState
    let after: ColorState

    func restore() throws {
        guard Identity(url) == identity, try ColorState.read(url) == after else {
            throw FileIssue(L("项目或标签已发生变化，为避免覆盖新的标签，未执行撤销。"))
        }
        var restored = try ColorState.write(before.color, to: url)
        // 仅在资源键联动修改了标签名时恢复原集合。上面已经核对用户没有再改过它们。
        if Set(restored.names) != Set(before.names) {
            let target = URL(fileURLWithPath: url.path, isDirectory: url.hasDirectoryPath)
            // 为兼容旧版 SDK 的只读 Swift 属性，使用 Foundation 资源键并读回验证。
            try (target as NSURL).setResourceValue(before.names as NSArray, forKey: .tagNamesKey)
            restored = try ColorState.read(target)
            if restored.color != before.color { restored = try ColorState.write(before.color, to: url) }
        }
        guard restored.color == before.color, Set(restored.names) == Set(before.names) else {
            throw FileIssue(L("系统没有还原原来的颜色和标签，请在 Finder 核对。"))
        }
    }
}

/// 用户操作使用 FileManager 的废纸篓 API。测试单独注入临时目录，绝不读写用户的废纸篓。
struct RecycleBin {
    let put: (URL) throws -> URL

    static let system = RecycleBin { source in
        var output: NSURL?
        try FileManager.default.trashItem(at: source, resultingItemURL: &output)
        guard let output else { throw FileIssue(L("系统未返回还原地址，请在 Finder 的废纸篓核对。")) }
        return output as URL
    }
}

/// 一次命令的一批项目共占一个撤销步骤。部分成功时只记录成功项；
/// 撤销如果遇到冲突，保留失败项，腾出原位置后可以再试。
struct FileHistory {
    struct Step {
        let title: String
        let job: FileJob
    }
    private(set) var steps: [Step] = []
    var latest: Step? { steps.last }
    static let capacity = 35

    mutating func finish(_ job: FileJob, result: JobResult, undoing: Bool) {
        if undoing {
            guard let last = steps.popLast() else { return }
            if let remaining = Self.remaining(last, excluding: result.completed) { steps.append(remaining) }
            return
        }
        // 手动挑选并还原某些项目后，旧的“移到废纸篓”步骤不再包含它们。
        if case .restore = job {
            steps = steps.compactMap { step in
                guard case .undo(let moves) = step.job, moves.contains(where: \.trashed) else { return step }
                return Self.remaining(step, excluding: result.completed)
            }
        }
        let reverse: FileJob
        if !result.colors.isEmpty { reverse = .restoreColors(result.colors) }
        else if !result.creations.isEmpty { reverse = .undoCreation(result.creations) }
        else if !result.moved.isEmpty { reverse = .undo(result.moved) }
        else { return }
        steps.append(Step(title: job.action, job: reverse))
        if steps.count > Self.capacity { steps.removeFirst(steps.count - Self.capacity) }
    }

    private static func remaining(_ step: Step, excluding completed: Set<String>) -> Step? {
        switch step.job {
        case .undo(let moves):
            let kept = moves.filter { !completed.contains($0.new.standardizedFileURL.path) }
            return kept.isEmpty ? nil : Step(title: step.title, job: .undo(kept))
        case .undoCreation(let receipts):
            let kept = receipts.filter { !completed.contains($0.url.standardizedFileURL.path) }
            return kept.isEmpty ? nil : Step(title: step.title, job: .undoCreation(kept))
        case .restoreColors(let changes):
            let kept = changes.filter { !completed.contains($0.url.standardizedFileURL.path) }
            return kept.isEmpty ? nil : Step(title: step.title, job: .restoreColors(kept))
        default: return nil
        }
    }

    /// 用户发现原位置已永久被占用时，可以主动放弃这一步而保留更早的操作。
    mutating func discardLast() { _ = steps.popLast() }
}
