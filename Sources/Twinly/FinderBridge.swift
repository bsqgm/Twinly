import AppKit
import Carbon

/// Finder 传入的项目只用于导航。普通目录直接进入，文件和应用程序只定位到所在目录，
/// 不借助 NSWorkspace.open 执行任何文件。来自同一目录的文件合并在同一标签页中选中。
struct FinderLocation {
    let folder: URL
    var selection = Set<URL>()
    var needsHidden = false

    /// “在访达中显示”要求选中目标本身，即使它是一个目录。来自 Dock 和服务的普通打开请求才进入目录。
    static func resolve(_ urls: [URL], reveal: Bool = false) -> [FinderLocation] {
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
            let folderOnly = path == "/" || (!reveal && isDirectory.boolValue && values?.isPackage != true)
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
    /// 过滤、搜索和聚合页面均不参与复用，避免定位外部项目时丢失之前的查询。
    func matchingFolder(_ folder: URL, excluding: BrowserTab? = nil) -> BrowserTab? {
        func matches(_ page: BrowserTab) -> Bool {
            page !== excluding && page.scope == nil && !page.filter.enabled &&
                page.quickFilter == nil && page.query.isEmpty && page.location.path == folder.path
        }
        return matches(current) ? current : items.first(where: matches)
    }

    /// 同一个位置优先使用当前页，然后寻找已有的普通目录页。保留正在筛选的页和另一侧的目录。
    /// 多个目录只激活第一项，其他页等用户切换过去再读取，避免同时发起大量文件夹枚举。
    func showFinderLocations(_ locations: [FinderLocation], reuse: Bool = true, excluding: BrowserTab? = nil) {
        var first: BrowserTab?
        let initial = current
        for request in locations {
            let tab: BrowserTab
            if reuse, let existing = matchingFolder(request.folder, excluding: excluding) { tab = existing }
            else {
                tab = BrowserTab(request.folder, view: initial.view)
                add(tab)
            }
            if first == nil { first = tab }
            tab.selection = request.selection
            if !request.selection.isEmpty { tab.scrollY = 0 }
            tab.revealAfterLoad = !request.selection.isEmpty
        }
        if let first, let index = items.firstIndex(where: { $0 === first }) { select(index) }
    }
}

extension TwinlyWindow {
    /// 地址栏拖放已有明确目标，不参与跨窗口、跨栏的复用。
    func showFromFinder(_ urls: [URL], in pane: BrowserPane? = nil) {
        let destination = pane ?? active
        guard !urls.isEmpty else { announce(L("请先在 Finder 中选择文件或文件夹")); return }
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
                // 窗口关闭后控制器可能尚未释放，旧请求不应再改变已保存的标签。
                if let browsers = self.browsers, !browsers.all.contains(where: { $0 === self }) { return }
                guard !locations.isEmpty else { self.announce(L("找不到可显示的本地文件或文件夹")); return }
                guard self.window?.attachedSheet == nil, self.inlineName.board == nil else {
                    self.announce(L("请先结束当前编辑，再从 Finder 发送项目"))
                    return
                }
                self.displayLocations(locations, in: destination, reuse: true)
            }
        }
    }

    /// 路径的提交交给原有的异步读取流程，目标不可读时不污染后退记录。
    func displayLocations(_ locations: [FinderLocation], in pane: BrowserPane,
                          reuse: Bool, navigate: Bool = false) {
        guard let first = locations.first else { return }
        if locations.contains(where: { $0.needsHidden }) { enableHidden() }
        let old = pane.tab
        if navigate && !old.pinned && !pane.isSearching {
            // 第二个目录起各自落到后台页。排除当前页，避免第一项导航覆盖它们的选择。
            if locations.count > 1 {
                let original = pane.book.selected
                pane.book.showFinderLocations(Array(locations.dropFirst()), reuse: reuse, excluding: old)
                pane.book.select(original)
            }
            pane.openLocation(first)
        } else {
            pane.changeTabs { pane.book.showFinderLocations(locations, reuse: reuse) }
            // 复用当前标签仍需重新枚举刚下载的文件。
            if pane.tab === old { pane.reload() }
        }
    }
}

extension TwinlyApp {
    /// 系统的定位事件为 misc/mvis，普通打开事件仍由 AppKit 的 application(_:open:) 处理。
    /// 在冷启动的首条事件送到之前注册。只接收文件描述符，不解释脚本或普通文本。
    func registerRevealHandler() {
        NSAppleEventManager.shared().setEventHandler(self, andSelector: #selector(handleReveal(_:reply:)),
            forEventClass: AEEventClass(kAEMiscStandards), andEventID: AEEventID(kAEMakeObjectsVisible))
    }

    @objc private func handleReveal(_ event: NSAppleEventDescriptor, reply: NSAppleEventDescriptor) {
        guard let items = event.paramDescriptor(forKeyword: AEKeyword(keyDirectObject)) else { return }
        receiveLocations(Self.revealURLs(items), reveal: true)
    }

    static func revealURLs(_ items: NSAppleEventDescriptor) -> [URL] {
        func localFile(_ item: NSAppleEventDescriptor) -> URL? {
            guard item.descriptorType == DescType(typeFileURL) || item.descriptorType == DescType(typeAlias)
                    || item.descriptorType == DescType(typeFSRef) else { return nil }
            // 旧应用可能发送 Alias 或 FSRef。先让系统转换编码，再沿用本地文件路径校验。
            let file = item.descriptorType == DescType(typeFileURL) ? item : item.coerce(toDescriptorType: DescType(typeFileURL))
            guard let url = file?.fileURLValue, url.isFileURL else { return nil }
            return url
        }
        if items.descriptorType != DescType(typeAEList) { return localFile(items).map { [$0] } ?? [] }
        // Apple Event 列表以 1 为起点。空列表不应构造反向区间。
        return (0..<items.numberOfItems).compactMap { items.atIndex($0 + 1).flatMap(localFile) }
    }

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
            error?.pointee = L("请选择文件或文件夹。") as NSString
            return
        }
        receiveLocations(urls)
    }
}
