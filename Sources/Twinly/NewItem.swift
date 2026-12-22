import Foundation
import Darwin

/// 命名时只记录目标目录和模板。结束编辑后以同一个目录的描述符创建，避免路径被替换后写错位置。
struct NewItem {
    let parent: URL
    let template: FileTemplate?
    private let directoryID: Identity?
    var folder: Bool { template == nil }
    var action: String { folder ? L("新建文件夹") : L("新建文件") }

    init(in parent: URL, template: FileTemplate? = nil) {
        self.parent = parent
        self.template = template
        directoryID = Identity(parent, follow: true)
    }

    func suggestedName() throws -> String {
        let base = folder ? L("未命名文件夹") : L("未命名文件")
        let ext = template?.ext ?? ""
        let suffix = ext.isEmpty ? "" : "." + ext
        for n in 1...9999 {
            let name = base + (n == 1 ? "" : " \(n)") + suffix
            let url = try FileJob.child(name, under: parent, directory: folder)
            if Identity(url) == nil { return name }
        }
        throw FileIssue(L("无法生成可用名称。"))
    }

    private static let officeTypes = ["docx", "xlsx", "pptx"]

    func destination(_ name: String) throws -> URL {
        let url = try FileJob.child(name, under: parent, directory: folder)
        guard let directoryID, Identity(parent, follow: true) == directoryID else {
            throw FileIssue(L("目标文件夹已移走或被替换，请重新打开。"))
        }
        guard Identity(url) == nil else { throw FileIssue(L("名称已被占用，请换一个名称。")) }
        if let template {
            let ext = url.pathExtension.lowercased()
            if (template.office || template.source != nil) && ext != template.ext.lowercased() {
                throw FileIssue(L("请保留模板原有的扩展名。"))
            }
            if FileTemplate.officeExtensions.contains(ext), template.source == nil,
               !Self.officeTypes.contains(ext) || !template.content.isEmpty {
                throw FileIssue(L("请使用对应的 Office 模板或空白文件。"))
            }
        }
        return url
    }

    /// 预先打开源文件并拒绝链接、设备和管道。导入时只记位置，每次使用都要重新检查。
    private func openTemplate(_ source: URL) throws -> Int32 {
        guard source.isFileURL else { throw FileIssue(L("模板应为本机文件。")) }
        let fd = open(source.path, O_RDONLY | O_CLOEXEC | O_NOFOLLOW | O_NONBLOCK)
        var info = stat()
        guard fd >= 0, fstat(fd, &info) == 0, info.st_mode & S_IFMT == S_IFREG else {
            if fd >= 0 { close(fd) }
            throw FileIssue(L("无法读取模板「{0}」，请在设置中重新导入普通文件。", source.lastPathComponent))
        }
        return fd
    }

    func create(_ name: String) throws -> Creation {
        let url = try destination(name)
        let dir = open(parent.path, O_RDONLY | O_DIRECTORY | O_CLOEXEC)
        guard dir >= 0 else { throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO) }
        defer { close(dir) }
        var info = stat()
        guard let directoryID, fstat(dir, &info) == 0, directoryID == Identity(info: info) else {
            throw FileIssue(L("目标文件夹已变更，未创建。"))
        }
        guard let template else {
            guard mkdirat(dir, name, 0o777) == 0 else { throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO) }
            guard fstatat(dir, name, &info, AT_SYMLINK_NOFOLLOW) == 0, info.st_mode & S_IFMT == S_IFDIR,
                  Identity(url) == Identity(info: info) else {
                throw FileIssue(L("已创建文件夹，但位置已变更或无法核实。请检查原目录。"))
            }
            return Creation(url, info: info)
        }
        let source = try template.source.map(openTemplate)
        defer { if let source { close(source) } }
        let ext = url.pathExtension.lowercased()
        let data = source == nil && Self.officeTypes.contains(ext)
            ? try OfficeDocuments.blank(ext) : Data(template.content.utf8)

        // 不能只靠预检。另一个进程刚占用名称或创建了悬空链接时也绝不覆盖。
        let fd = openat(dir, name, O_WRONLY | O_CREAT | O_EXCL | O_CLOEXEC, 0o666)
        guard fd >= 0 else { throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO) }
        let output = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
        do {
            if let source {
                // 保留隔离标记、资源分支等扩展属性，不继承源文件的可执行权限。
                guard fcopyfile(source, fd, nil, copyfile_flags_t(COPYFILE_DATA | COPYFILE_XATTR)) == 0 else {
                    throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
                }
            } else if !data.isEmpty {
                try output.write(contentsOf: data)
            }
            guard fstat(fd, &info) == 0, Identity(url) == Identity(info: info) else {
                throw FileIssue(L("文件在写入期间已被移走或替换。"))
            }
            try output.close()
        } catch {
            throw FileIssue(L("「{0}」可能未写入完整，请检查文件。{1}", name, error.localizedDescription))
        }
        return Creation(url, info: info)
    }

    static func canAutoOpen(_ url: URL) -> Bool {
        ["txt", "md", "json", "html", "csv", "tsv", "rtf", "pdf", "docx", "xlsx", "pptx"].contains(url.pathExtension.lowercased())
    }
}
