import Foundation

/// 内置模板使用稳定的标识。导入的普通文件仅记录位置，创建时另行校验并读取。
struct FileTemplate: Codable, Equatable {
    var id = UUID().uuidString
    var title: String
    var ext: String
    var source: URL?
    var content = ""
    var enabled = true

    var builtIn: Bool { id.hasPrefix("builtin.") }
    var office: Bool { builtIn && ["docx", "xlsx", "pptx"].contains(ext) }
    // 保持保存和去重使用的标题不变。切换语言后，即使自定义模板与译名相同也不丢弃。
    var displayTitle: String { builtIn ? L(title) : title }
    var displayName: String { ext.isEmpty ? displayTitle : displayTitle + "  ." + ext }
    var originalName: String { ext.isEmpty ? title : title + "  ." + ext }

    /// 两种语言的内置模板译名可能刚好与已有模板重名。仅为重复的菜单项添加序号，
    /// 不更改模板本身，也不让 NSPopUpButton 去重后选中错误的原文件。
    static func menuTitles(_ items: [FileTemplate]) -> [String] {
        var used = Set<String>()
        return items.map { item in
            var label = item.displayName
            var index = 1
            while !used.insert(label.lowercased()).inserted {
                index += 1
                label = item.displayName + " · " + String(index)
            }
            return label
        }
    }

    static let builtins: [FileTemplate] = [
        .init(id: "builtin.txt", title: "文本文档", ext: "txt"),
        .init(id: "builtin.md", title: "Markdown", ext: "md"),
        .init(id: "builtin.docx", title: "Word 文档", ext: "docx"),
        .init(id: "builtin.xlsx", title: "Excel 表格", ext: "xlsx"),
        .init(id: "builtin.pptx", title: "PowerPoint 演示文稿", ext: "pptx"),
        .init(id: "builtin.json", title: "JSON", ext: "json", content: "{}\n"),
        .init(id: "builtin.html", title: "HTML", ext: "html", content: """
            <!doctype html>
            <html lang="\(TwinlyLanguage.current.rawValue)">
            <head>
              <meta charset="utf-8">
              <meta name="viewport" content="width=device-width, initial-scale=1">
              <title>\(L("未命名文档"))</title>
            </head>
            <body>

            </body>
            </html>

            """),
        .init(id: "builtin.blank", title: "空白文件", ext: "")
    ]

    /// 纯文本不能生成 Office 容器。已导入的文档保留源文件扩展名。
    static let officeExtensions: Set<String> = [
        "doc", "docx", "docm", "dot", "dotx", "dotm", "xls", "xlsx", "xlsm", "xlsb",
        "xlt", "xltx", "xltm", "ppt", "pptx", "pptm", "pot", "potx", "potm", "pps", "ppsx", "ppsm"
    ]

    private var validationError: String? {
        if title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ||
            title.rangeOfCharacter(from: .controlCharacters) != nil {
            return L("请填写单行模板名称。")
        }
        let forbidden = CharacterSet(charactersIn: "/\\:").union(.whitespacesAndNewlines).union(.controlCharacters)
        if ext.hasPrefix(".") || ext.hasSuffix(".") || ext.contains("..") || ext.rangeOfCharacter(from: forbidden) != nil {
            return L("扩展名不能包含空格、路径字符或空段。")
        }
        if let source {
            guard source.isFileURL, source.pathExtension == ext, content.isEmpty else { return L("导入的文件位置或扩展名无效。") }
        } else if Self.officeExtensions.contains((ext.split(separator: ".").last ?? "").lowercased()) {
            return L("请使用内置 Office 模板或导入现有文档。")
        }
        return nil
    }

    /// 不在加载设置时访问磁盘。源文件移走后，用户仍能在设置里找到并移除该引用。
    fileprivate var validCustom: Bool { UUID(uuidString: id) != nil && validationError == nil }

    fileprivate mutating func setText(title: String, ext: String, content: String) throws {
        self.title = title.trimmingCharacters(in: .whitespacesAndNewlines)
        if source == nil {
            let suffix = ext.trimmingCharacters(in: .whitespacesAndNewlines)
            if suffix == "." { throw FileIssue(L("无需扩展名时请留空。")) }
            self.ext = suffix.hasPrefix(".") ? String(suffix.dropFirst()) : suffix
            self.content = content
        }
        if let message = validationError { throw FileIssue(message) }
    }
}

/// 设置窗口和文件菜单共用同一份偏好。停用或移除默认类型时改用列表里首个已启用的模板。
struct TemplatePreferences {
    private static let key = "fileTemplates.v1"
    private let defaults: UserDefaults
    private(set) var templates = FileTemplate.builtins
    private var selected = FileTemplate.builtins[0].id
    var enabled: [FileTemplate] { templates.filter(\.enabled) }
    var defaultTemplate: FileTemplate { enabled.first { $0.id == selected } ?? enabled.first ?? FileTemplate.builtins[0] }
    var editName: Bool {
        get { !defaults.bool(forKey: "createWithoutNaming") }
        nonmutating set { defaults.set(!newValue, forKey: "createWithoutNaming") }
    }
    var autoOpen: Bool {
        get { defaults.bool(forKey: "openCreatedDocument") }
        nonmutating set { defaults.set(newValue, forKey: "openCreatedDocument") }
    }

    private struct Saved: Codable {
        let custom: [FileTemplate]
        let order: [String]
        let disabled: Set<String>
        let selected: String
    }

    init(_ defaults: UserDefaults) {
        self.defaults = defaults
        guard let data = defaults.data(forKey: Self.key),
              let saved = try? PropertyListDecoder().decode(Saved.self, from: data) else { return }
        var names = Set(templates.map { $0.title.lowercased() })
        var labels = Set(templates.map { $0.originalName.lowercased() })
        for item in saved.custom where item.validCustom && names.insert(item.title.lowercased()).inserted &&
            labels.insert(item.originalName.lowercased()).inserted {
            templates.append(item)
        }
        // 去重并补上升级后新增的内置类型，损坏的配置不能覆盖内置文档或使列表为空。
        var index = Dictionary(templates.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        templates = (saved.order + templates.map(\.id)).compactMap { id in
            guard var item = index.removeValue(forKey: id) else { return nil }
            item.enabled = !saved.disabled.contains(id)
            return item
        }
        if enabled.isEmpty { templates[0].enabled = true }
        selected = enabled.first { $0.id == saved.selected }?.id ?? enabled[0].id
    }

    private mutating func save() {
        selected = defaultTemplate.id
        let saved = Saved(custom: templates.filter { !$0.builtIn }, order: templates.map(\.id),
                          disabled: Set(templates.filter { !$0.enabled }.map(\.id)), selected: selected)
        guard let data = try? PropertyListEncoder().encode(saved) else { return }
        defaults.set(data, forKey: Self.key)
    }

    mutating func select(_ id: String) {
        guard enabled.contains(where: { $0.id == id }) else { return }
        selected = id
        save()
    }

    mutating func setEnabled(_ value: Bool, at row: Int) {
        guard templates.indices.contains(row), templates[row].enabled != value, value || enabled.count > 1 else { return }
        templates[row].enabled = value
        save()
    }

    mutating func move(_ row: Int, to target: Int) {
        guard templates.indices.contains(row), templates.indices.contains(target), row != target else { return }
        templates.insert(templates.remove(at: row), at: target)
        save()
    }

    mutating func remove(_ row: Int) {
        guard templates.indices.contains(row), !templates[row].builtIn else { return }
        templates.remove(at: row)
        if enabled.isEmpty { templates[0].enabled = true }
        save()
    }

    // 弹出按钮按显示名称去重。无扩展名的条目也不能占用另一个模板的完整菜单文案。
    private func conflicts(_ item: FileTemplate) -> Bool {
        templates.contains { other in
            other.id != item.id && (other.title.caseInsensitiveCompare(item.title) == .orderedSame ||
                other.originalName.caseInsensitiveCompare(item.originalName) == .orderedSame ||
                other.displayName.caseInsensitiveCompare(item.displayName) == .orderedSame)
        }
    }

    @discardableResult
    mutating func saveTemplate(title: String, ext: String, content: String, row: Int? = nil) throws -> Int {
        var item = FileTemplate(title: "", ext: "")
        if let row {
            guard templates.indices.contains(row), !templates[row].builtIn else { throw FileIssue(L("不能修改内置模板。")) }
            item = templates[row]
        }
        try item.setText(title: title, ext: ext, content: content)
        guard !conflicts(item) else {
            throw FileIssue(L("这个名称已用于其他模板，请换个名称。"))
        }
        if let row { templates[row] = item }
        else { templates.append(item) }
        save()
        return row ?? templates.count - 1
    }

    @discardableResult
    mutating func importFile(_ url: URL) throws -> Int {
        guard url.isFileURL else { throw FileIssue(L("请选择本机上的普通文件。")) }
        let info = try url.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey, .isAliasFileKey])
        guard info.isRegularFile == true, info.isSymbolicLink != true, info.isAliasFile != true else {
            throw FileIssue(L("请选择普通文件。文件夹、替身和符号链接不能作为模板。"))
        }
        let base = url.deletingPathExtension().lastPathComponent.trimmingCharacters(in: .whitespacesAndNewlines)
        var item = FileTemplate(title: base, ext: url.pathExtension, source: url)
        try item.setText(title: base, ext: item.ext, content: "")
        var suffix = 2
        while conflicts(item) {
            item.title = base + " \(suffix)"
            suffix += 1
        }
        templates.append(item)
        save()
        return templates.count - 1
    }
}
