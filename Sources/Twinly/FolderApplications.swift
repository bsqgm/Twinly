import AppKit
import Security
import UniformTypeIdentifiers

/// 菜单和设置均使用应用标识去重。没有关联 URL 的条目保留名称，便于移除或重新选择。
struct FolderApplication: Equatable {
    static let tabbyID = "org.tabby"
    static let terminalID = "com.apple.Terminal"
    let id: String
    let name: String
    let url: URL?

    var isAvailable: Bool { url != nil }
    var isTerminal: Bool { id == Self.tabbyID || id == Self.terminalID }
    var icon: NSImage? {
        guard let url, let image = NSWorkspace.shared.icon(forFile: url.path).copy() as? NSImage else { return nil }
        image.size = NSSize(width: 16, height: 16)
        return image
    }

    /// 不允许通过默认文件查看器或再次选择 Twinly 把请求送回自己。
    static func external(_ id: String) -> Bool {
        !id.isEmpty && id.caseInsensitiveCompare(FileViewerChoice.bundleID) != .orderedSame &&
            id.caseInsensitiveCompare(Bundle.main.bundleIdentifier ?? "") != .orderedSame
    }

    /// 每次提交启动请求都重新读实际应用包，不能仅凭用户偏好、文件名或先前缓存的包标识决定如何启动。
    static func read(_ url: URL) -> FolderApplication? {
        guard url.isFileURL, url.pathExtension.lowercased() == "app",
              let info = CFBundleCopyInfoDictionaryForURL(url as CFURL) as? [String: Any],
              let id = info["CFBundleIdentifier"] as? String, !id.isEmpty,
              let type = info["CFBundlePackageType"] as? String,
              // 访达的应用包使用专有类型。仅在明确选取它时向它发送目录。
              type == "APPL" || (type == "FNDR" && id == "com.apple.finder"),
              let executable = Bundle(url: url)?.executableURL,
              FileManager.default.isExecutableFile(atPath: executable.path) else { return nil }
        let name: String
        switch id {
        case tabbyID: name = "Tabby"
        case terminalID: name = L("终端")
        default: name = url.deletingPathExtension().lastPathComponent
        }
        return FolderApplication(id: id, name: name, url: url)
    }
}

/// 这是从 Twinly 向外打开目录的入口，不改动系统默认程序，也不使用用于接收外部请求的窗口偏好。
@MainActor
final class FolderApplications: NSObject {
    typealias Lookup = (String) -> FolderApplication?
    typealias Launch = (FolderApplication, URL, @escaping (String) -> Void) -> Void

    static let changed = Notification.Name("Twinly.FolderApplicationsChanged")
    private static let preferredKey = "folderApplications.terminal"
    private static let favoritesKey = "folderApplications.favorites"
    private static let hiddenKey = "folderApplications.hideButton"
    private let defaults: UserDefaults
    private let lookup: Lookup
    private let launch: Launch?
    private(set) var terminals = [FolderApplication]()
    private(set) var favorites = [FolderApplication]()

    init(defaults: UserDefaults = .standard, lookup: Lookup? = nil, launch: Launch? = nil) {
        self.defaults = defaults
        self.lookup = lookup ?? { id in
            NSWorkspace.shared.urlForApplication(withBundleIdentifier: id).flatMap(FolderApplication.read)
        }
        self.launch = launch
        super.init()
        refresh()
    }

    var defaultTerminal: FolderApplication {
        get { terminals[0] }
        set {
            guard newValue.isTerminal, newValue.isAvailable, terminals.contains(newValue) else { return }
            defaults.set(newValue.id, forKey: Self.preferredKey)
            refresh()
        }
    }

    var showInToolbar: Bool {
        get { !defaults.bool(forKey: Self.hiddenKey) }
        set {
            guard newValue != showInToolbar else { return }
            defaults.set(!newValue, forKey: Self.hiddenKey)
            notify()
        }
    }

    private func notify() { NotificationCenter.default.post(name: Self.changed, object: self) }

    /// 只在初始化、回到应用或更新设置时检查安装情况。绘制工具栏时不扫描磁盘。
    /// 未指定时优先 Tabby。明确指定的终端即使已卸载也保留，以免用户意外打开另一款应用。
    func refresh() {
        func installed(_ id: String) -> FolderApplication? {
            guard let app = lookup(id), app.id == id, app.isAvailable else { return nil }
            return app
        }
        let tabby = installed(FolderApplication.tabbyID)
        let system = installed(FolderApplication.terminalID)
        let preferred = defaults.string(forKey: Self.preferredKey)
        let useTabby = preferred == FolderApplication.tabbyID || (preferred == nil && tabby != nil)
        let first = useTabby ? tabby ?? FolderApplication(id: FolderApplication.tabbyID, name: "Tabby", url: nil)
                              : system ?? FolderApplication(id: FolderApplication.terminalID, name: L("终端"), url: nil)
        let next = [first, useTabby ? system : tabby].compactMap { $0 }
        let apps: [FolderApplication]
        if let stored = defaults.array(forKey: Self.favoritesKey) as? [[String: String]] {
            var ids = Set<String>()
            apps = stored.compactMap { record in
                guard let id = record["id"], let name = record["name"], !name.isEmpty,
                      FolderApplication.external(id), ids.insert(id).inserted else { return nil }
                let app = installed(id) ?? FolderApplication(id: id, name: name, url: nil)
                return app.isTerminal ? nil : app
            }
        } else {
            apps = ["com.microsoft.VSCode", "com.todesktop.230313mzl4w4u92"].compactMap(installed)
        }
        let changed = !terminals.isEmpty && (next != terminals || apps != favorites)
        terminals = next
        favorites = apps
        if changed { notify() }
    }

    func addFavorite(_ app: FolderApplication) {
        guard !app.isTerminal, app.isAvailable, FolderApplication.external(app.id) else { return }
        if let index = favorites.firstIndex(where: { $0.id == app.id }) {
            guard favorites[index] != app else { return }
            favorites[index] = app
        } else { favorites.append(app) }
        saveFavorites()
    }

    func removeFavorite(_ app: FolderApplication) {
        guard let index = favorites.firstIndex(where: { $0.id == app.id }) else { return }
        favorites.remove(at: index)
        saveFavorites()
    }

    /// 记住应用标识和显示名，不记录打开过的目录。显式清空的列表与首次运行不同。
    private func saveFavorites() {
        defaults.set(favorites.map { ["id": $0.id, "name": $0.name] }, forKey: Self.favoritesKey)
        notify()
    }

    func chooseApplication(for window: NSWindow, addToFavorites: Bool = false,
                           completion: @escaping (FolderApplication) -> Void) {
        guard window.attachedSheet == nil else { return }
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.applicationBundle]
        panel.canChooseDirectories = false
        panel.canChooseFiles = true
        panel.allowsMultipleSelection = false
        panel.directoryURL = Directory.applications
        panel.message = L("请选择支持打开文件夹的应用。")
        panel.prompt = addToFavorites ? L("添加应用") : L("打开")
        let pin = NSButton(checkboxWithTitle: L("添加到常用应用"), target: nil, action: nil)
        if !addToFavorites {
            pin.sizeToFit()
            panel.accessoryView = pin
            panel.isAccessoryViewDisclosed = true
        }
        panel.beginSheetModal(for: window) { [weak self] response in
            guard response == .OK, let url = panel.url, let self else { return }
            func warn(_ message: String) {
                let alert = NSAlert()
                alert.messageText = message
                alert.beginSheetModal(for: window)
            }
            guard let app = FolderApplication.read(url) else { return warn(L("请选择支持打开文件夹的应用。")) }
            guard FolderApplication.external(app.id) else { return warn(L("请选择 Twinly 以外的应用。")) }
            if app.isTerminal && addToFavorites { return warn(L("终端已单独列出，无需添加到常用应用。")) }
            if addToFavorites || pin.state == .on { self.addFavorite(app) }
            completion(app)
        }
    }

    /// 只接受仍可访问的真实文件夹。只读目录同样可用，文件、脚本和文件包绝不作为参数送给终端。
    func open(_ folder: URL, with app: FolderApplication, failure: @escaping (String) -> Void) {
        guard FolderApplication.external(app.id) else { return failure(L("请选择 Twinly 以外的应用。")) }
        guard let url = app.url, url.isFileURL, url.pathExtension.lowercased() == "app" else {
            return failure(Self.unavailable(app))
        }
        // 已卸载的共享卷可能长时间没有响应。目录及实际应用包均在后台检查，界面回调统一回主线程。
        DispatchQueue.global(qos: .userInitiated).async { [launch] in
            let fail: (String) -> Void = { message in DispatchQueue.main.async { failure(message) } }
            let path = folder.path
            guard folder.isFileURL, path.hasPrefix("/"), !path.contains("\0"),
                  folder.host == nil || folder.host == "" || folder.host == "localhost",
                  let values = try? folder.resolvingSymlinksInPath().resourceValues(forKeys: [.isDirectoryKey, .isPackageKey]),
                  values.isDirectory == true, values.isPackage != true, access(path, R_OK | X_OK) == 0 else {
                return fail(L("路径不存在或没有读取权限。"))
            }
            let target = URL(fileURLWithPath: path, isDirectory: true)
            if let launch { DispatchQueue.main.async { launch(app, target, failure) } }
            else { Self.launchApplication(app, folder: target, failure: fail) }
        }
    }

    private nonisolated static func unavailable(_ app: FolderApplication) -> String {
        L("找不到「{0}」，请在外部应用设置中重新选择。", app.name)
    }

    /// Tabby 通过子进程启动，不能仅信任 Launch Services 的同名记录。核对官方签名团队、包标识、
    /// 所有架构的主程序和签名资源。处理目录的代码也在应用包的 JavaScript 资源里。
    nonisolated static func verifiedTabbyExecutable(at url: URL) -> URL? {
        let root = url.resolvingSymlinksInPath()
        let standard = SecCSFlags()
        var code: SecStaticCode?
        var requirement: SecRequirement?
        let signing = #"anchor apple generic and identifier "org.tabby" and certificate leaf[subject.OU] = "V4JSMC46SY""#
        let flags = SecCSFlags(rawValue: kSecCSCheckAllArchitectures)
        guard FolderApplication.read(root)?.id == FolderApplication.tabbyID,
              let executable = Bundle(url: root)?.executableURL?.resolvingSymlinksInPath(),
              executable.path == root.appendingPathComponent("Contents/MacOS/Tabby").path,
              SecRequirementCreateWithString(signing as CFString, standard, &requirement) == errSecSuccess, let requirement,
              SecStaticCodeCreateWithPath(root as CFURL, standard, &code) == errSecSuccess, let code,
              SecStaticCodeCheckValidity(code, flags, requirement) == errSecSuccess else { return nil }
        return executable
    }

    /// open 子命令接收独立目录参数，已运行时由 Tabby 自行转发。绝不经过 shell 或模拟键入。
    nonisolated static func tabbyProcess(executable: URL, folder: URL) -> Process {
        let process = Process()
        process.executableURL = executable
        // Tabby 的 handleOpenDirectory 在 macOS 上也会剥掉末尾的一个反斜杠。
        // 它是合法文件名字符，传输时补一个，避免「项目\」被当成同级的「项目」。
        let path = folder.path
        process.arguments = ["open", path.hasSuffix("\\") ? path + "\\" : path]
        process.standardInput = FileHandle.nullDevice
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        return process
    }

    private nonisolated static func launchApplication(_ app: FolderApplication, folder: URL,
                                                     failure: @escaping (String) -> Void) {
        guard let url = app.url, FolderApplication.read(url)?.id == app.id else { return failure(unavailable(app)) }
        if app.id == FolderApplication.tabbyID {
            guard let executable = verifiedTabbyExecutable(at: url) else {
                return failure(L("无法验证 Tabby，请安装官方版本或改用其他终端。"))
            }
            let process = tabbyProcess(executable: executable, folder: folder)
            // 首次打开的进程可能与整个终端同寿命。只反馈启动阶段的失败，不等待应用退出。
            let deadline = ProcessInfo.processInfo.systemUptime + 15
            process.terminationHandler = { result in
                guard result.terminationStatus != 0, ProcessInfo.processInfo.systemUptime < deadline else { return }
                failure(L("「{0}」启动失败，请检查应用或重新选择。", app.name))
            }
            do { try process.run() }
            catch { failure(L("无法用「{0}」打开文件夹。{1}", app.name, error.localizedDescription)) }
        } else {
            let configuration = NSWorkspace.OpenConfiguration()
            configuration.addsToRecentItems = false
            NSWorkspace.shared.open([folder], withApplicationAt: url, configuration: configuration) { _, error in
                if let error { failure(L("无法用「{0}」打开文件夹。{1}", app.name, error.localizedDescription)) }
            }
        }
    }
}
