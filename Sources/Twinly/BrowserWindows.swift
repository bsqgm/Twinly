import AppKit

/// 多个窗口共用文件操作和本机收藏。剪切标记跟随剪贴板，不能因为切到另一个窗口就变成复制。
/// 各窗口保留自己的两栏、选中项、筛选、后退历史和外观。测试可注入完全独立的偏好域。
final class WindowFiles {
    var favorites = Favorites()
    var trashIndex = TrashIndex()
    var history = FileHistory()
    var running = false
    var cutStamp: Int?
    var recent = Visits()
    var colored = Set<URL>()

    init(_ defaults: UserDefaults) {
        if let data = defaults.data(forKey: "favorites"), let saved = try? JSONDecoder().decode(Favorites.self, from: data) {
            favorites = saved
        }
        if let data = defaults.data(forKey: "trashIndex"), let saved = try? JSONDecoder().decode(TrashIndex.self, from: data) {
            trashIndex = saved
        }
    }
}

/// 集中处理外部请求、窗口生命周期和固定页。主窗口关闭后仍可由程序坞、服务或桌面双击唤起。
@MainActor
final class BrowserWindows {
    let shortcuts: ShortcutSettings
    let folderApps: FolderApplications
    let options: ExternalOpen
    let files: WindowFiles
    private(set) var all: [TwinlyWindow] = []
    private weak var lastMain: TwinlyWindow?
    private var closedPins: [[BrowserTab.SavedPage]] = [[], []]
    private var terminating = false
    private let isolated: Bool
    private let initial: (left: URL, right: URL)
    private let queue = DispatchQueue(label: "io.github.bsqgm.Twinly.external", qos: .userInitiated)
    var front: TwinlyWindow? { lastMain ?? all.last }

    init(defaults: UserDefaults = .standard, isolated: Bool = false,
         left: URL = Directory.home, right: URL = Directory.documents, folderApps: FolderApplications? = nil) {
        self.isolated = isolated
        self.initial = (left, right)
        shortcuts = ShortcutSettings(defaults)
        self.folderApps = folderApps ?? FolderApplications(defaults: defaults)
        options = ExternalOpen(defaults: defaults)
        files = WindowFiles(defaults)
    }

    /// ⌘N 和外部请求保持自己的起点，只有普通启动与无窗口时点程序坞才恢复完整会话。
    @discardableResult
    func create(locations: [FinderLocation] = []) -> TwinlyWindow {
        makeWindow(locations: locations, session: nil)
    }

    @discardableResult
    private func makeWindow(locations: [FinderLocation], session: WindowSession?, foreground: Bool = true) -> TwinlyWindow {
        let host = TwinlyWindow(leftURL: locations.first?.folder ?? initial.left, rightURL: initial.right,
                                preferences: options.defaults, isolated: isolated, owner: self, restoring: session)
        if session == nil, !isolated, let parent = front?.window {
            let origin = NSPoint(x: parent.frame.minX + 24, y: parent.frame.maxY - 24)
            host.window?.cascadeTopLeft(from: origin)
        }
        all.append(host)
        if !locations.isEmpty {
            // 恢复了固定页时遵守复用开关，否则新建的初始页就是目标本身。
            let book = host.left.book
            book.showFinderLocations(locations, reuse: !book.current.pinned || options.reuse)
            host.hiddenFiles = locations.contains { $0.needsHidden }
        }
        if foreground { present(host) }
        else if !isolated { host.window?.orderFront(nil) }
        host.start()
        return host
    }

    func becameMain(_ host: TwinlyWindow) {
        if all.contains(where: { $0 === host }) { lastMain = host }
    }

    func present(_ host: TwinlyWindow) {
        lastMain = host
        guard !isolated, let window = host.window else { return }
        if window.isMiniaturized { window.deminiaturize(nil) }
        window.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    func reopen() {
        if let front { present(front); return }
        guard options.restoreWindows, let data = options.defaults.data(forKey: WindowSession.key),
              let saved = try? JSONDecoder().decode([WindowSession].self, from: data), !saved.isEmpty else {
            create()
            return
        }
        for (index, session) in saved.enumerated() {
            makeWindow(locations: [], session: session, foreground: index == saved.count - 1)
        }
    }

    /// 解析网络卷和本地元数据均在同一串行队列，避免主线程等待，也让冷启动期间的请求依次到达。
    func receive(_ urls: [URL], reveal: Bool) {
        guard !urls.isEmpty else { return }
        queue.async { [weak self] in
            let locations = FinderLocation.resolve(urls, reveal: reveal)
            DispatchQueue.main.async {
                guard let self else { return }
                guard !locations.isEmpty else {
                    self.reopen()
                    self.front?.announce(L("找不到可显示的本地文件或文件夹"))
                    return
                }
                self.open(locations)
            }
        }
    }

    /// 同一批请求放在同一个窗格里，第一项目录决定目标，其他目录作为后台页。
    /// 查找顺序为前台活动栏、同窗另一栏、其他窗口。正在重命名或显示对话框的窗口不被抢占。
    func open(_ locations: [FinderLocation]) {
        guard let first = locations.first else { return }
        let front = self.front
        let ordered = [front].compactMap { $0 } + all.reversed().filter { $0 !== front }
        let reuse = options.reuse
        if reuse {
            for host in ordered where host.canReceiveLocations {
                for pane in [host.active, host.other] where pane.book.matchingFolder(first.folder) != nil {
                    present(host)
                    host.displayLocations(locations, in: pane, reuse: true)
                    return
                }
            }
        }
        let destination = options.destination
        guard destination != .newWindow, let front, front.canReceiveLocations else {
            create(locations: locations)
            return
        }
        present(front)
        front.displayLocations(locations, in: front.active, reuse: reuse, navigate: destination == .currentPane)
    }

    /// 在退出已获准时保存，避免退出过程中逐一关闭窗口把多窗口记录覆盖成最后一扇。
    func prepareForTermination() {
        guard !terminating else { return }
        saveWindows()
        savePins()
        terminating = true
    }

    private func saveWindows() {
        guard options.restoreWindows, let front else { return }
        // 最后恢复前台窗口，其他窗口不抢焦点。已主动关闭的窗口仅保留固定页。
        let ordered = all.filter { $0 !== front } + [front]
        let sessions = ordered.map { WindowSession($0, extraPins: $0 === front ? closedPins : [[], []]) }
        if let data = try? JSONEncoder().encode(sessions) {
            options.defaults.set(data, forKey: WindowSession.key)
        }
    }

    /// 关掉最后一扇窗口后可能继续在后台运行。移除控制器前记住最后一次浏览的位置。
    func closed(_ host: TwinlyWindow) {
        guard let index = all.firstIndex(where: { $0 === host }) else { return }
        if all.count == 1 && !terminating { saveWindows() }
        savePins()
        all.remove(at: index)
        if lastMain === host { lastMain = nil }
        if all.isEmpty {
            closedPins = [[], []]
        } else {
            closedPins[0].append(contentsOf: host.left.book.pins)
            closedPins[1].append(contentsOf: host.right.book.pins)
        }
    }

    func savePins() {
        guard !terminating, !all.isEmpty else { return }
        let pins = [all.flatMap { $0.left.book.pins } + closedPins[0],
                    all.flatMap { $0.right.book.pins } + closedPins[1]]
        TwinlyWindow.storePins(pins, in: options.defaults)
    }

    /// 其他窗口中已经关闭的固定页仍然跟随应用内改名，避免重新打开时指向旧路径。
    func relocateClosedPins(from old: URL, to new: URL) {
        closedPins = closedPins.map { pins in
            pins.map { pin in
                var moved = pin
                moved.location = pin.location.relocated(from: old, to: new)
                return moved
            }
        }
    }
}
