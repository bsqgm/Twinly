import AppKit
#if canImport(Sparkle)
import Sparkle
#endif

/// 源码构建没有受信任的更新公钥，只读官网公布的版本号。即使摘要被篡改，
/// 也没有可由服务器指定的跳转地址、可执行命令或安装路径。
struct PublishedVersion: Decodable {
    static let maximumBytes = 1024
    let version: String
    let build: Int

    static func read(_ data: Data) throws -> PublishedVersion? {
        guard data.count <= maximumBytes else { throw CocoaError(.fileReadCorruptFile) }
        let value = try JSONDecoder().decode(PublishedVersion?.self, from: data)
        if let value {
            guard value.build > 0, value.version.range(of: #"^[0-9]{1,5}\.[0-9]{1,5}\.[0-9]{1,5}\z"#, options: .regularExpression) != nil
            else { throw CocoaError(.fileReadCorruptFile) }
        }
        return value
    }
}

/// 只有应用包能使用 Sparkle。所有真实的更新、跳过和稍后提醒都由同一个控制器管理。
@MainActor
final class SoftwareUpdates: NSObject {
    private let mayRestart: @MainActor () -> Bool
    private var checking = false
    private var manualDate: Date?
    var changed: (() -> Void)?
    let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String
    private let build = Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String
    private static let site = "https://twinly-mac.pages.dev"
    static var history: URL {
        let language = TwinlyLanguage.current
        let root = language == .chinese ? "/" : "/\(language.rawValue)/"
        return URL(string: site + root + "#releases")!
    }

    #if canImport(Sparkle)
    private var controller: SPUStandardUpdaterController?
    private var observers: [NSKeyValueObservation] = []
    #endif

    init(mayRestart: @escaping @MainActor () -> Bool) {
        self.mayRestart = mayRestart
        super.init()
    }

    func canRestart() -> Bool { mayRestart() }

    static func configured(_ info: [String: Any]) -> Bool {
        guard info["CFBundleIdentifier"] as? String == FileViewerChoice.bundleID,
              info["SUAllowsPackageUpdates"] as? Bool == false,
              info["SUSignedFeedFailureExpirationInterval"] as? Int == 0,
              info["SUFeedURL"] as? String == site + "/appcast.xml",
              let key = info["SUPublicEDKey"] as? String, Data(base64Encoded: key)?.count == 32,
              info["SUVerifyUpdateBeforeExtraction"] as? Bool == true,
              info["SURequireSignedFeed"] as? Bool == true,
              info["SURequireFeedBundleIdentifier"] as? Bool == true else { return false }
        return true
    }

    func start() {
        #if canImport(Sparkle)
        guard controller == nil, Bundle.main.bundleURL.pathExtension == "app",
              Self.configured(Bundle.main.infoDictionary ?? [:]) else { return }
        // 不预置 SUEnableAutomaticChecks，让 Sparkle 在第二次启动征得用户同意。
        let service = SPUStandardUpdaterController(startingUpdater: true, updaterDelegate: self,
                                                    userDriverDelegate: nil)
        controller = service
        let updater = service.updater
        // 许可弹窗和菜单也能改变设置。只观察框架本身，不再写第二份偏好。
        observers = [
            updater.observe(\.automaticallyChecksForUpdates) { [weak self] _, _ in self?.notify() },
            updater.observe(\.automaticallyDownloadsUpdates) { [weak self] _, _ in self?.notify() },
            updater.observe(\.lastUpdateCheckDate) { [weak self] _, _ in self?.notify() },
            updater.observe(\.canCheckForUpdates) { [weak self] _, _ in self?.notify() }
        ]
        changed?()
        #endif
    }

    private nonisolated func notify() {
        DispatchQueue.main.async { [weak self] in self?.changed?() }
    }

    /// 没有密钥的源码版明确禁用安装开关，仍允许用户手动查询，不在后台联网。
    var state: (enabled: Bool, automatic: Bool, download: Bool, canCheck: Bool, last: Date?) {
        #if canImport(Sparkle)
        if let updater = controller?.updater {
            return (true, updater.automaticallyChecksForUpdates, updater.automaticallyDownloadsUpdates,
                    updater.canCheckForUpdates, updater.lastUpdateCheckDate)
        }
        #endif
        return (false, false, false, !checking, manualDate)
    }

    func setAutomatic(_ enabled: Bool) {
        #if canImport(Sparkle)
        if !enabled { controller?.updater.automaticallyDownloadsUpdates = false }
        controller?.updater.automaticallyChecksForUpdates = enabled
        #endif
        changed?()
    }

    func setDownload(_ enabled: Bool) {
        #if canImport(Sparkle)
        guard state.automatic else { return }
        controller?.updater.automaticallyDownloadsUpdates = enabled
        #endif
        changed?()
    }

    func check() {
        #if canImport(Sparkle)
        if let controller {
            controller.checkForUpdates(nil)
            return
        }
        #endif
        guard !checking else { return }
        checking = true
        changed?()
        Task {
            let session = URLSession(configuration: .ephemeral)
            defer {
                session.invalidateAndCancel()
                checking = false
                changed?()
            }
            let alert = NSAlert()
            alert.messageText = L("软件更新")
            do {
                let url = URL(string: Self.site + "/latest.json")!
                let request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 15)
                let (bytes, response) = try await session.bytes(for: request)
                guard response.url == url, (response as? HTTPURLResponse)?.statusCode == 200,
                      response.expectedContentLength <= Int64(PublishedVersion.maximumBytes)
                else { throw URLError(.badServerResponse) }
                // 即使服务器未声明长度，也只接收固定大小的版本摘要。
                var data = Data()
                for try await byte in bytes {
                    guard data.count < PublishedVersion.maximumBytes else { throw URLError(.dataLengthExceedsMaximum) }
                    data.append(byte)
                }
                if let release = try PublishedVersion.read(data) {
                    if let number = build.flatMap(Int.init), number >= release.build {
                        alert.informativeText = L("已是最新版本")
                    } else {
                        alert.informativeText = L("可下载 Twinly {0}", release.version)
                    }
                } else {
                    alert.informativeText = L("暂无正式安装包")
                }
                manualDate = Date()
            } catch {
                // 网络、服务器或解析失败均不能被误报为“已经是最新版”。
                alert.informativeText = L("无法检查更新，请稍后重试。")
            }
            alert.addButton(withTitle: L("确定"))
            alert.addButton(withTitle: L("查看更新日志"))
            if alert.runModal() == .alertSecondButtonReturn { NSWorkspace.shared.open(Self.history) }
        }
    }
}

#if canImport(Sparkle)
extension SoftwareUpdates: SPUUpdaterDelegate {
    // 在安装阶段再拦一次，覆盖下载途中开始的文件任务。最终退出仍由应用代理复核，
    // 即使两个回调之间新开了操作，也不能在文件写入时终止进程。
    func updaterShouldRelaunchApplication(_ updater: SPUUpdater) -> Bool { canRestart() }
}
#endif

/// 使用系统控件、动态颜色和多行说明，沿用模板设置的滚动区域与分段选择器。
@MainActor
final class SoftwareUpdateSettings: Surface {
    private let updates: SoftwareUpdates
    private let dated = NSTextField(wrappingLabelWithString: "")
    private let note = NSTextField(wrappingLabelWithString: "")
    let automatic = NSButton(checkboxWithTitle: L("自动检查更新"), target: nil, action: nil)
    let download = NSButton(checkboxWithTitle: L("自动下载并在退出时安装"), target: nil, action: nil)
    let check = NSButton(title: L("检查更新…"), target: nil, action: nil)
    private let history = NSButton(title: L("查看更新日志"), target: nil, action: nil)

    init(frame: NSRect, updates: SoftwareUpdates) {
        self.updates = updates
        super.init(frame: frame)
        let name = NSTextField(labelWithString: ["Twinly", updates.version].compactMap { $0 }.joined(separator: " "))
        name.font = .systemFont(ofSize: 21, weight: .semibold)
        let icon = NSImageView(frame: .zero)
        icon.image = NSApp.applicationIconImage
        icon.imageScaling = .scaleProportionallyUpOrDown
        install(icon, name, dated, note, check, automatic, download, history)
        icon.place(40, 78, 72, 72)
        name.place(128, 85, 242, 29)
        check.place(378, 85, 240, 34)
        dated.place(128, 119, 490, 44)
        automatic.place(44, 193, 564, 26)
        download.place(44, 229, 564, 26)
        note.place(44, 271, 570, 110)
        history.place(36, 393, 280, 34)
        for field in [note, dated] { field.textColor = .secondaryLabelColor }
        for button in [check, automatic, download, history] {
            button.target = self
            button.action = #selector(performAction(_:))
        }
        updates.changed = { [weak self] in self?.refresh() }
        refresh()
    }

    required init?(coder: NSCoder) { fatalError("仅使用代码创建") }

    func refresh() {
        let state = updates.state
        check.isEnabled = state.canCheck
        automatic.isEnabled = state.enabled
        download.isEnabled = state.automatic
        automatic.state = state.automatic ? .on : .off
        download.state = state.automatic && state.download ? .on : .off
        dated.stringValue = state.last.map { L("上次检查：{0}", $0.formatted(date: .abbreviated, time: .shortened)) }
            ?? L("尚未检查更新")
        note.stringValue = state.enabled ? L("每天检查一次。文件操作期间不会重启。")
            : L("此构建仅支持手动查询版本。应用内更新需要带更新签名的版本。")
    }

    @objc private func performAction(_ sender: NSButton) {
        if sender === automatic { updates.setAutomatic(sender.state == .on) }
        else if sender === download { updates.setDownload(sender.state == .on) }
        else if sender === check { updates.check() }
        else { NSWorkspace.shared.open(SoftwareUpdates.history) }
    }
}
