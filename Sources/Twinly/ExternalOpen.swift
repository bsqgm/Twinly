import Foundation
import CoreFoundation

/// 外部请求共用这一组设置。把文件拖到某一栏的地址栏已有明确目的地，不受窗口策略影响。
struct ExternalOpen {
    enum Destination: String, CaseIterable {
        case newTab, currentPane, newWindow

        var title: String {
            switch self {
            case .newTab: return L("在当前窗口新建标签页")
            case .currentPane: return L("在当前活动窗格打开")
            case .newWindow: return L("在新窗口打开")
            }
        }
    }

    let defaults: UserDefaults
    /// 首次使用默认恢复。关闭后立即清除已有的窗口记录，固定页使用独立的偏好键。
    var restoreWindows: Bool {
        get { !defaults.bool(forKey: "startWithDefaultFolders") }
        nonmutating set {
            defaults.set(!newValue, forKey: "startWithDefaultFolders")
            if !newValue { defaults.removeObject(forKey: WindowSession.key) }
        }
    }

    var destination: Destination {
        get { defaults.string(forKey: "externalDestination").flatMap(Destination.init(rawValue:)) ?? .newTab }
        nonmutating set { defaults.set(newValue.rawValue, forKey: "externalDestination") }
    }
    var reuse: Bool {
        get { !defaults.bool(forKey: "externalAllowDuplicates") }
        nonmutating set { defaults.set(!newValue, forKey: "externalAllowDuplicates") }
    }
    var desktop: Bool {
        get { defaults.bool(forKey: "openDesktopFolders") }
        nonmutating set { defaults.set(newValue, forKey: "openDesktopFolders") }
    }
}

/// 单独管理当前用户的 NSFileViewer 字段。保留其他程序原来的选择，关闭时只撤回自己仍拥有的值。
/// 读写函数由调用方传入，测试不碰全局偏好，也不需要安装应用。
struct FileViewerChoice {
    static let key = "NSFileViewer"
    static let bundleID = "io.github.bsqgm.Twinly"
    private static let previous = "viewerBeforeTwinly"
    let defaults: UserDefaults
    let read: () -> String?
    let write: (String?) -> Bool

    var enabled: Bool { read() == Self.bundleID }

    @discardableResult
    func setEnabled(_ enabled: Bool) -> Bool {
        let current = read()
        if enabled {
            guard current != Self.bundleID else { return true }
            // 备份先于系统写入。即使应用退出或写入被系统拒绝，也不会把 Twinly 本身设为恢复目标。
            defaults.set(current, forKey: Self.previous)
            return write(Self.bundleID) && self.enabled
        }
        guard current == Self.bundleID else {
            defaults.removeObject(forKey: Self.previous)
            return true
        }
        let previous = defaults.string(forKey: Self.previous)
        let restore = previous == Self.bundleID ? nil : previous
        guard write(restore), read() == restore else { return false }
        defaults.removeObject(forKey: Self.previous)
        return true
    }

    /// 直接读全局域，避开 Twinly 自己为“在 Finder 中显示”设置的应用级覆盖。
    /// 只提交单个键，不写回整份全局字典，以免覆盖同一时间其他应用保存的设置。
    static func system(defaults: UserDefaults = .standard) -> FileViewerChoice {
        let app: CFString = kCFPreferencesAnyApplication
        let user: CFString = kCFPreferencesCurrentUser
        let host: CFString = kCFPreferencesAnyHost
        let key = Self.key as CFString
        return FileViewerChoice(defaults: defaults, read: {
            CFPreferencesSynchronize(app, user, host)
            return CFPreferencesCopyValue(key, app, user, host) as? String
        }, write: { value in
            CFPreferencesSetValue(key, value.map { $0 as CFString }, app, user, host)
            return CFPreferencesSynchronize(app, user, host)
        })
    }
}
