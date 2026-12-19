import AppKit

/// Finder 传入的项目只用于导航。普通目录直接进入，文件和应用程序只定位到所在目录，
/// 不借助 NSWorkspace.open 执行任何文件。来自同一目录的文件合并在同一标签页中选中。
struct FinderLocation {
    let folder: URL
    var selection = Set<URL>()
    var needsHidden = false

    static func resolve(_ urls: [URL]) -> [FinderLocation] {
        var locations: [FinderLocation] = []
        var indices: [String: Int] = [:]
        var seen = Set<String>()
        for requested in urls {
            guard requested.isFileURL, requested.path.hasPrefix("/"),
                  (requested.host ?? "").isEmpty || requested.host?.lowercased() == "localhost",
                  !requested.path.contains("\0") else { continue }
            let path = requested.standardizedFileURL.path
            guard seen.insert(path).inserted else { continue }
            // 不依赖发送方 URL 末尾是否带斜杠。有些应用会把目录也作为普通文件 URL 发送。
            var isDirectory: ObjCBool = false
            guard FileManager.default.fileExists(atPath: path, isDirectory: &isDirectory) else { continue }
            let item = URL(fileURLWithPath: path, isDirectory: isDirectory.boolValue)
            let values = try? item.resourceValues(forKeys: [.isPackageKey, .isHiddenKey])
            let folderOnly = isDirectory.boolValue && values?.isPackage != true
            let folder = folderOnly ? item : item.deletingLastPathComponent()
            let index = indices[folder.path] ?? locations.count
            if index == locations.count {
                indices[folder.path] = index
                locations.append(FinderLocation(folder: folder))
            }
            if !folderOnly {
                locations[index].selection.insert(item)
                if item.lastPathComponent.hasPrefix(".") || values?.isHidden == true {
                    locations[index].needsHidden = true
                }
            }
        }
        return locations
    }
}

extension TabBook {
    /// 同一个位置优先使用当前页，然后寻找已有的普通目录页。保留正在筛选的页和另一侧的目录。
    /// 多个目录只激活第一项，其他页等用户切换过去再读取，避免同时发起大量文件夹枚举。
    func showFinderLocations(_ locations: [FinderLocation]) {
        var first: BrowserTab?
        let initial = current
        for request in locations {
            func matches(_ tab: BrowserTab) -> Bool {
                tab.scope == nil && !tab.filter.enabled && tab.query.isEmpty && tab.location.path == request.folder.path
            }
            let tab: BrowserTab
            if matches(initial) { tab = initial }
            else if let existing = items.first(where: matches) { tab = existing }
            else {
                tab = BrowserTab(request.folder, view: initial.view)
                add(tab)
            }
            if first == nil { first = tab }
            tab.selection = request.selection
            tab.scrollY = 0
            tab.revealAfterLoad = !request.selection.isEmpty
        }
        if let first, let index = items.firstIndex(where: { $0 === first }) { select(index) }
    }
}

extension TwinlyWindow {
    /// 只响应用户主动发送的文件 URL。整个流程不读取 Finder 的窗口、没有全局监听，也不更改默认打开方式。
    func showFromFinder(_ urls: [URL], in pane: BrowserPane? = nil) {
        let destination = pane ?? active
        guard !urls.isEmpty else { announce("请先在 Finder 中选择文件或文件夹"); return }
        if !isolated {
            if window?.isMiniaturized == true { window?.deminiaturize(nil) }
            window?.makeKeyAndOrderFront(nil)
            NSApp.activate(ignoringOtherApps: true)
        }
        // 网络卷的属性读取可能阻塞。串行解析多次发送的请求，按原顺序交回主线程。
        finderQueue.async { [weak self, weak destination] in
            let locations = FinderLocation.resolve(urls)
            DispatchQueue.main.async {
                guard let self, let destination, self.window != nil else { return }
                guard !locations.isEmpty else { self.announce("找不到可显示的本地文件或文件夹"); return }
                guard self.window?.attachedSheet == nil, self.inlineName.board == nil else {
                    self.announce("请先结束当前编辑，再从 Finder 发送项目")
                    return
                }
                if locations.contains(where: { $0.needsHidden }) { self.enableHidden() }
                let old = destination.tab
                destination.changeTabs { destination.book.showFinderLocations(locations) }
                // changeTabs 只在切换到不同标签时发起读取，原地定位也需要重新枚举刚下载的文件。
                if destination.tab === old { destination.reload() }
            }
        }
    }
}

extension TwinlyApp {
    /// AppKit 服务会提供一块专用粘贴板。优先使用标准文件 URL，兼容旧版应用的路径数组。
    /// 服务绝不读取通用剪贴板，也不把任意文本当作路径、网址或可执行命令。
    static func serviceURLs(_ board: NSPasteboard) -> [URL] {
        let files = Clipboard.urls(board)
        if !files.isEmpty { return files }
        let legacy = NSPasteboard.PasteboardType("NSFilenamesPboardType")
        guard let paths = board.propertyList(forType: legacy) as? [String] else { return [] }
        return paths.filter { $0.hasPrefix("/") && !$0.contains("\0") }.map { URL(fileURLWithPath: $0, isDirectory: false) }
    }

    @objc(showInTwinly:userData:error:)
    func showInTwinly(_ board: NSPasteboard, userData: String?, error: AutoreleasingUnsafeMutablePointer<NSString?>?) {
        let urls = Self.serviceURLs(board)
        guard !urls.isEmpty else {
            error?.pointee = "请选择文件或文件夹。" as NSString
            return
        }
        receiveLocations(urls)
    }
}
