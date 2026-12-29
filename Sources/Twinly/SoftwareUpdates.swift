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
    enum Channel: String, Decodable { case official, manual }
    let channel: Channel

    private enum CodingKeys: CodingKey { case version, build, channel }

    init(from decoder: Decoder) throws {
        let fields = try decoder.container(keyedBy: CodingKeys.self)
        version = try fields.decode(String.self, forKey: .version)
        build = try fields.decode(Int.self, forKey: .build)
        channel = fields.contains(.channel) ? try fields.decode(Channel.self, forKey: .channel) : .official
    }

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

/// 签名版完全交由 Sparkle 管理。其余构建只读版本摘要，绝不下载或替换应用。
@MainActor
final class SoftwareUpdates: NSObject {
    private let mayRestart: @MainActor () -> Bool
    private let canPrompt: @MainActor () -> Bool
    private let restartBlocked: @MainActor () -> Void
    private var pendingUpdate: PublishedVersion?
    private var checking = false
    private var manualRequested = false
    private var deferredBuilds = Set<Int>()
    private let defaults: UserDefaults
    private let currentBuild: Int?
    private let fetcher: @MainActor () async throws -> Data
    private let now: () -> Date
    private let schedule: Schedule
    private var started = false
    private var timer: Timer?
    private let present: @MainActor (Notice) -> Choice

    struct Schedule {
        var delay: TimeInterval = 20
        var interval: TimeInterval = 3600
        var age: TimeInterval = 86400
    }

    enum Notice: Equatable {
        case available(String, automatic: Bool)
        case unknownCurrentBuild(String), latest, empty, failed
    }

    enum Choice { case dismiss, later, skip, download, history }

    private enum Key {
        static let automatic = "websiteUpdates.automatic"
        static let last = "websiteUpdates.lastCheckDate"
        static let skipped = "websiteUpdates.skippedBuild"
    }

    var changed: (() -> Void)?
    let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String
    private nonisolated static let site = "https://twinly-mac.pages.dev"
    static var history: URL { page("releases") }
    private static func page(_ anchor: String) -> URL {
        let language = TwinlyLanguage.current
        let root = language == .chinese ? "/" : "/\(language.rawValue)/"
        return URL(string: site + root + "#" + anchor)!
    }

    #if canImport(Sparkle)
    private var controller: SPUStandardUpdaterController?
    private var observers: [NSKeyValueObservation] = []
    #endif

    init(defaults: UserDefaults = .standard,
         currentBuild: Int? = (Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String).flatMap(Int.init),
         fetcher: @escaping @MainActor () async throws -> Data = SoftwareUpdates.fetch,
         now: @escaping () -> Date = Date.init, schedule: Schedule = Schedule(),
         canPrompt: @escaping @MainActor () -> Bool = { NSApp?.isActive == true && NSApp.modalWindow == nil },
         restartBlocked: @escaping @MainActor () -> Void = {},
         present: @escaping @MainActor (Notice) -> Choice = SoftwareUpdates.alert,
         mayRestart: @escaping @MainActor () -> Bool) {
        self.defaults = defaults
        self.currentBuild = currentBuild.flatMap { $0 > 0 ? $0 : nil }
        self.fetcher = fetcher
        self.now = now
        self.schedule = schedule
        self.canPrompt = canPrompt
        self.restartBlocked = restartBlocked
        self.present = present
        self.mayRestart = mayRestart
        super.init()
    }

    deinit { timer?.invalidate() }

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
        if Bundle.main.bundleURL.pathExtension == "app", Self.configured(Bundle.main.infoDictionary ?? [:]) {
            if controller == nil { startSparkle() }
            return
        }
        #endif
        started = true
        scheduleChecks()
        promptIfReady()
    }

    private func scheduleChecks() {
        guard started, state.automatic else {
            timer?.invalidate()
            timer = nil
            return
        }
        guard timer == nil else { return }
        let timer = Timer(fire: now().addingTimeInterval(schedule.delay), interval: schedule.interval,
                          repeats: true) { [weak self] _ in
            Task { @MainActor in await self?.checkIfDue() }
        }
        self.timer = timer
        RunLoop.main.add(timer, forMode: .default)
    }

    #if canImport(Sparkle)
    private func startSparkle() {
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
    }

    private nonisolated func notify() {
        DispatchQueue.main.async { [weak self] in self?.changed?() }
    }
    #endif

    /// 自动检查独立于安装权限，官网摘要不能授予安装权限。
    var state: (canInstall: Bool, automatic: Bool, download: Bool, canCheck: Bool, last: Date?) {
        #if canImport(Sparkle)
        if let updater = controller?.updater {
            return (true, updater.automaticallyChecksForUpdates, updater.automaticallyDownloadsUpdates,
                    updater.canCheckForUpdates, updater.lastUpdateCheckDate)
        }
        #endif
        let automatic = defaults.object(forKey: Key.automatic) as? Bool ?? true
        return (false, automatic, false, !manualRequested, defaults.object(forKey: Key.last) as? Date)
    }

    func setAutomatic(_ enabled: Bool) {
        #if canImport(Sparkle)
        if let updater = controller?.updater {
            if !enabled { updater.automaticallyDownloadsUpdates = false }
            updater.automaticallyChecksForUpdates = enabled
            changed?()
            return
        }
        #endif
        if !enabled { pendingUpdate = nil }
        defaults.set(enabled, forKey: Key.automatic)
        scheduleChecks()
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
        // 用户在后台请求期间点了菜单，复用同一份结果并改为手动反馈。
        guard !manualRequested else { return }
        pendingUpdate = nil
        manualRequested = true
        changed?()
        guard !checking else { return }
        Task { await query() }
    }

    func checkIfDue() async {
        let status = state
        guard !status.canInstall, status.automatic, !checking, !manualRequested else { return }
        if promptIfReady() { return }
        if let last = status.last, now().timeIntervalSince(last) < schedule.age { return }
        await query()
        promptIfReady()
    }

    private func query() async {
        guard !checking else { return }
        checking = true
        defer {
            checking = false
            manualRequested = false
            changed?()
        }
        let release: PublishedVersion?
        do {
            release = try PublishedVersion.read(await fetcher())
            // 后续成功查询以最新摘要为准，包括撤回安装包的情况。
            pendingUpdate = nil
            defaults.set(now(), forKey: Key.last)
        } catch {
            if manualRequested { respond(to: .failed) }
            return
        }
        guard let release else {
            if manualRequested { respond(to: .empty) }
            return
        }
        // 直接运行源码可能没有构建号，手动查询只说明可下载的版本，避免宣称发现新版。
        guard let currentBuild else {
            if manualRequested { respond(to: .unknownCurrentBuild(release.version)) }
            return
        }
        if currentBuild >= release.build {
            if manualRequested { respond(to: .latest) }
            return
        }
        if manualRequested {
            respond(to: .available(release.version, automatic: false), build: release.build)
        } else {
            pendingUpdate = release
        }
    }

    /// 激活或定时检查时先处理上次暂存的提醒，不受每日请求间隔限制。
    @discardableResult
    private func promptIfReady() -> Bool {
        guard let release = pendingUpdate, !checking, !manualRequested else { return false }
        guard state.automatic, !deferredBuilds.contains(release.build),
              defaults.integer(forKey: Key.skipped) != release.build else {
            pendingUpdate = nil
            return false
        }
        guard canPrompt(), canRestart() else { return false }
        // 模态事件循环可能再次触发激活通知，弹窗前先消费提醒。
        pendingUpdate = nil
        respond(to: .available(release.version, automatic: true), build: release.build)
        return true
    }

    private func respond(to notice: Notice, build: Int? = nil) {
        switch present(notice) {
        case .later: if let build { deferredBuilds.insert(build) }
        case .skip: if let build { defaults.set(build, forKey: Key.skipped) }
        case .download: NSWorkspace.shared.open(Self.page("install"))
        case .history: NSWorkspace.shared.open(Self.history)
        case .dismiss: break
        }
    }

    private static func alert(_ notice: Notice) -> Choice {
        let alert = NSAlert()
        alert.messageText = L("软件更新")
        var buttons = [(L("确定"), Choice.dismiss), (L("查看更新日志"), .history)]
        switch notice {
        case .latest: alert.informativeText = L("已是最新版本")
        case .empty: alert.informativeText = L("暂无可用安装包")
        case .failed: alert.informativeText = L("无法检查更新，请稍后重试。")
        case let .unknownCurrentBuild(version):
            alert.informativeText = L("可下载 Twinly {0}，请前往官网下载安装包手动更新。", version)
            buttons = [(L("前往下载"), .download), (L("确定"), .dismiss), (L("查看更新日志"), .history)]
        case let .available(version, automatic):
            alert.messageText = L("发现新版本")
            alert.informativeText = L("可下载 Twinly {0}，请前往官网下载安装包手动更新。", version)
            buttons = [(L("前往下载"), .download), (L("稍后提醒"), .later),
                       automatic ? (L("跳过此版本"), .skip) : (L("查看更新日志"), .history)]
        }
        for (title, _) in buttons { alert.addButton(withTitle: title) }
        let index = alert.runModal().rawValue - NSApplication.ModalResponse.alertFirstButtonReturn.rawValue
        return buttons.indices.contains(index) ? buttons[index].1 : .dismiss
    }

    private nonisolated static func fetch() async throws -> Data {
        let session = URLSession(configuration: .ephemeral)
        defer { session.invalidateAndCancel() }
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
        return data
    }
}

#if canImport(Sparkle)
extension SoftwareUpdates: SPUUpdaterDelegate {
    // 在安装阶段再拦一次，覆盖下载途中开始的文件任务。最终退出仍由应用代理复核，
    // 即使两个回调之间新开了操作，也不能在文件写入时终止进程。
    func updaterShouldRelaunchApplication(_ updater: SPUUpdater) -> Bool {
        guard canRestart() else {
            restartBlocked()
            return false
        }
        return true
    }
}
#endif

/// 使用系统控件、动态颜色和多行说明，沿用模板设置的滚动区域与分段选择器。
@MainActor
final class SoftwareUpdateSettings: Surface {
    private let updates: SoftwareUpdates
    private let dated = NSTextField(wrappingLabelWithString: "")
    let note = NSTextField(wrappingLabelWithString: "")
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
        automatic.isEnabled = true
        download.isEnabled = state.canInstall && state.automatic
        automatic.state = state.automatic ? .on : .off
        download.state = state.automatic && state.download ? .on : .off
        dated.stringValue = state.last.map { L("上次检查：{0}", $0.formatted(date: .abbreviated, time: .shortened)) }
            ?? L("尚未检查更新")
        note.stringValue = state.canInstall ? L("每天检查一次。文件操作期间不会重启。")
            : L("开启后每天检查官网新版本，发现更新时提醒你前往官网下载并手动安装。应用内自动安装需要带更新签名的版本。")
    }

    @objc private func performAction(_ sender: NSButton) {
        if sender === automatic { updates.setAutomatic(sender.state == .on) }
        else if sender === download { updates.setDownload(sender.state == .on) }
        else if sender === check { updates.check() }
        else { NSWorkspace.shared.open(SoftwareUpdates.history) }
    }
}
