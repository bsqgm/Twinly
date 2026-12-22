import Foundation

/// 只影响 Twinly 本身，不改系统语言、文件系统排序或用户的输入法。按启动时的偏好创建
/// 所有窗口，避免在文件确认对话框或正在重命名时替换控件、丢失当前选择。
enum TwinlyLanguage: String, CaseIterable {
    case chinese = "zh-Hans", english = "en", spanish = "es", arabic = "ar"
    case hindi = "hi", russian = "ru", french = "fr", portuguese = "pt"

    static let preference = "interfaceLanguage"
    static let current = resolve(saved: UserDefaults.standard.string(forKey: preference),
                                 preferred: Locale.preferredLanguages)

    /// 始终用各语言自己的名称，即使选错语言也能在设置里认出原来的选项。
    var name: String {
        switch self {
        case .chinese: return "简体中文"
        case .english: return "English"
        case .spanish: return "Español"
        case .arabic: return "العربية"
        case .hindi: return "हिन्दी"
        case .russian: return "Русский"
        case .french: return "Français"
        case .portuguese: return "Português"
        }
    }

    static func resolve(saved: String?, preferred: [String]) -> TwinlyLanguage {
        if let saved, let fixed = Self(rawValue: saved) { return fixed }
        // 区域变体共用文案。首选语言暂不支持时继续看列表，中文目前提供简体版。
        for identifier in preferred {
            let base = identifier.lowercased().prefix { $0 != "-" && $0 != "_" }
            if base == "zh" { return .chinese }
            if let match = Self(rawValue: String(base)) { return match }
        }
        return .english
    }

    /// 键位的持久化值与语言无关，仅在展示键帽和读屏名称时转换。
    static func keyNames(_ keys: [String]) -> String {
        keys.map { L($0) }.joined()
    }
}

/// 以简体中文原文为键，应用和单文件原型可在构建时读取同一份文案。
/// 不读取网络、工作目录或用户目录。资源缺失时仍可显示原文并安全处理文件。
struct TwinlyMessages: Decodable {
    let languages: [String]
    let rows: [[String]]

    static let bundled: TwinlyMessages? = {
        #if SWIFT_PACKAGE
        let url = Bundle.module.url(forResource: "Messages", withExtension: "json", subdirectory: "Localization")
        #else
        let url = Bundle.main.url(forResource: "Messages", withExtension: "json")
        #endif
        guard let url, let data = try? Data(contentsOf: url) else { return nil }
        return try? JSONDecoder().decode(Self.self, from: data)
    }()

    func table(for language: TwinlyLanguage) -> [String: String] {
        guard let column = languages.firstIndex(of: language.rawValue) else { return [:] }
        var result = [String: String]()
        for row in rows where row.count == languages.count && !row[column].isEmpty {
            result[row[0]] = row[column]
        }
        return result
    }

    static let active = bundled?.table(for: .current) ?? [:]

    /// 按译文里占位符出现的次序拼接。只扫描模板一次，不再次解析刚插入的文件名。
    /// 例如文件本身叫「{1} 100%.txt」时，花括号和百分号都应原样呈现。
    static func format(_ template: String, values: [Any]) -> String {
        guard !values.isEmpty else { return template }
        var result = ""
        var rest = template[...]
        while let start = rest.firstIndex(of: "{"), let end = rest[start...].firstIndex(of: "}") {
            result.append(contentsOf: rest[..<start])
            if let index = Int(rest[rest.index(after: start)..<end]), values.indices.contains(index) {
                result += String(describing: values[index])
            } else {
                result.append(contentsOf: rest[start...end])
            }
            rest = rest[rest.index(after: end)...]
        }
        return result + String(rest)
    }
}

/// 只传固定的界面文案或程序内置的快捷键条目。用户命名的项目必须作为参数传入。
func L(_ key: String, _ values: Any...) -> String {
    TwinlyMessages.format(TwinlyMessages.active[key] ?? key, values: values)
}
