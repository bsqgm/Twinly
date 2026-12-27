import Foundation

extension URL {
    /// 文件夹改名也会改变所有后代路径。先判断完整目录边界，避免把“设计稿”误作“设计”的子项。
    /// 只改写路径引用，不读取磁盘，也不跟随末端的符号链接。
    func relocated(from old: URL, to new: URL) -> URL {
        if path == old.path { return URL(fileURLWithPath: new.path, isDirectory: hasDirectoryPath) }
        let prefix = old.path + "/"
        guard path.hasPrefix(prefix) else { return self }
        return new.appendingPathComponent(String(path.dropFirst(prefix.count)), isDirectory: hasDirectoryPath)
    }
}

enum ViewMode: Int, CaseIterable, Codable {
    case list, grid, columns

    var title: String { [L("列表"), L("图标"), L("分栏")][rawValue] }
    var symbol: String { ["list.bullet", "square.grid.2x2", "rectangle.split.3x1"][rawValue] }
}

enum Order: Int, CaseIterable, Codable {
    case name, modified, size, original
    var title: String { [L("名称"), L("修改时间"), L("大小"), L("原始顺序")][rawValue] }
}

/// 别名只用于单行显示，不做文件名校验。清空或填回默认名称后继续跟随目录和界面语言变化。
func displayAlias(_ input: String, defaultName: String) -> String? {
    let value = input.components(separatedBy: .newlines).joined(separator: " ")
        .trimmingCharacters(in: .whitespacesAndNewlines)
    return value.isEmpty || value == defaultName ? nil : value
}

/// 每个标签有自己的导航栈。选中项按路径记录，避免排序或刷新后错误地选中同一行号的其他文件。
final class BrowserTab {
    var location: URL
    // 绑定到标签页本身。切换目录、跨栏拖动时保留，另开同一路径的标签页不会共用。
    var alias: String?
    var back: [URL] = []
    var forward: [URL] = []
    /// 从最近项目、标签或废纸篓后退时，先回到打开集合前的目录。
    var backTarget: URL? { scope == nil ? back.last : location }
    /// 上一级取自实际路径，独立于浏览历史。集合沿用进入前的目录，根目录没有上一级。
    var parentTarget: URL? {
        if scope != nil { return location }
        return location.path == "/" ? nil : location.deletingLastPathComponent()
    }
    var view: ViewMode
    var order: Order = .name
    var ascending = true
    var foldersFirst = true

    /// 临时筛选只存在于标签内存中。首次键入时记住原来的选择和偏移，更新关键词时不覆盖。
    struct QuickFilter {
        var text: String
        var selection: Set<URL>
        let offset: CGFloat
    }
    var quickFilter: QuickFilter?
    var pinned = false
    var selection: Set<URL> = []
    // 从 Finder 传入而尚未读出的标签页在第一次显示时滚到对应文件。
    var revealAfterLoad = false
    var query = ""
    var filter = SearchFilter()
    var scope: CollectionScope? {
        didSet {
            // 聚合视图没有可统计的当前目录。返回普通目录时重新采用默认值。
            if oldValue != scope { measureSizes = scope == nil }
        }
    }
    /// 集合仍记住进入前的位置，不能将其作为用户此刻看到的目录交给其他应用。
    var currentFolder: URL? { scope == nil ? location : nil }
    // 关闭只影响当前标签的这次目录访问，刷新、临时筛选和切换标签不重置。
    var measureSizes = true
    var title: String { scope?.title ?? Directory.title(location) }
    var scrollY: Double = 0
    var iconSize: Double = 140

    init(_ location: URL, view: ViewMode = .list) {
        self.location = location.standardizedFileURL
        self.view = view
    }

    /// 路径必须在目录读取成功后才提交。无法进入的目录不应污染后退记录。
    enum Navigation { case visit, back, forward }
    func arrive(_ next: URL, via action: Navigation = .visit) {
        let next = next.standardizedFileURL
        guard next.path != location.path else { return }
        switch action {
        case .visit:
            back.append(location)
            forward.removeAll()
        case .back:
            guard back.last?.path == next.path else { return }
            back.removeLast()
            forward.append(location)
        case .forward:
            guard forward.last?.path == next.path else { return }
            forward.removeLast()
            back.append(location)
        }
        if back.count > 100 { back.removeFirst(back.count - 100) }
        // 从子目录回到父目录时自动选中原文件夹，便于接着浏览相邻目录。
        selection = location.deletingLastPathComponent().standardizedFileURL.path == next.path ? [location] : []
        location = next
        revealAfterLoad = false
        query = ""
        quickFilter = nil
        scope = nil
        filter = SearchFilter()
        measureSizes = true
        scrollY = 0
    }

    /// 固定页和窗口恢复共用相同的最小记录，不保存搜索、选中文件或访问历史。
    /// scope 可缺省，兼容旧版只保存真实目录的固定页。
    struct SavedPage: Codable, Equatable {
        var location: URL
        var view: ViewMode
        var order: Order
        var ascending: Bool
        var iconSize: Double
        var scope: CollectionScope?
        // 旧窗口和固定页没有该字段，按历史默认行为开启置顶。
        var foldersFirst: Bool? = nil
        var alias: String? = nil
    }

    var savedPage: SavedPage {
        SavedPage(location: location, view: view, order: order, ascending: ascending, iconSize: iconSize,
                  scope: scope, foldersFirst: foldersFirst, alias: alias)
    }

    var pin: SavedPage? { pinned ? savedPage : nil }

    convenience init?(restoring saved: SavedPage, pinned: Bool = true) {
        let url = saved.location
        guard url.isFileURL, url.path.hasPrefix("/"), !url.path.contains("\0"),
              (url.host ?? "").isEmpty || url.host?.lowercased() == "localhost" else { return nil }
        if case .color(let value) = saved.scope, !Labels.order.contains(value) { return nil }
        self.init(url, view: saved.view)
        self.pinned = pinned
        alias = saved.alias
        scope = saved.scope
        // 初始化期间不会调用 scope 的 didSet，恢复集合页时须显式关闭。
        measureSizes = scope == nil
        order = saved.order
        ascending = saved.ascending
        foldersFirst = saved.foldersFirst ?? true
        iconSize = min(240, max(83, saved.iconSize))
    }

    func relocate(from old: URL, to new: URL) {
        location = location.relocated(from: old, to: new)
        back = back.map { $0.relocated(from: old, to: new) }
        forward = forward.map { $0.relocated(from: old, to: new) }
        if var snapshot = quickFilter {
            snapshot.selection = Set(snapshot.selection.map { $0.relocated(from: old, to: new) })
            quickFilter = snapshot
        }
        selection = Set(selection.map { $0.relocated(from: old, to: new) })
    }

    func copyTab() -> BrowserTab {
        let clone = BrowserTab(location, view: view)
        clone.alias = alias
        clone.back = back
        clone.forward = forward
        clone.order = order
        clone.ascending = ascending
        clone.foldersFirst = foldersFirst
        clone.quickFilter = quickFilter
        clone.selection = selection
        clone.query = query
        clone.filter = filter
        clone.scope = scope
        clone.measureSizes = measureSizes
        clone.scrollY = scrollY
        clone.iconSize = iconSize
        return clone
    }
}

/// 以对象身份而非路径区分标签。两个打开相同目录的标签可以使用不同视图和排序方式。
final class TabBook {
    private(set) var items: [BrowserTab]
    private(set) var selected = 0
    private var closed: [(Int, BrowserTab)] = []
    var current: BrowserTab { items[selected] }
    var lastClosed: BrowserTab? { closed.last?.1 }
    var pinCount: Int { items.prefix { $0.pinned }.count }

    init(_ tab: BrowserTab) { items = [tab] }

    var pins: [BrowserTab.SavedPage] { items.compactMap(\.pin) }

    /// 保留同目录的不同标签。无效记录只影响本页，不提前读取后台页的磁盘。
    func restore(_ pins: [BrowserTab.SavedPage], ordinary: [BrowserTab.SavedPage] = [], selected index: Int = 0) {
        var restored: [BrowserTab] = []
        var target = 0
        for (i, page) in (pins + ordinary).enumerated() {
            guard let tab = BrowserTab(restoring: page, pinned: i < pins.count) else { continue }
            if i == index { target = restored.count }
            restored.append(tab)
        }
        guard !restored.isEmpty else { return }
        items = restored
        selected = target
    }

    func relocate(from old: URL, to new: URL) {
        for tab in items { tab.relocate(from: old, to: new) }
        for (_, tab) in closed { tab.relocate(from: old, to: new) }
    }

    func select(_ index: Int) {
        if items.indices.contains(index) { selected = index }
    }

    func add(_ tab: BrowserTab, at requested: Int? = nil) {
        // 固定区和普通区之间有明确边界，拖动不会改变固定状态。
        let target = requested ?? items.count
        let index = tab.pinned ? min(pinCount, max(0, target)) : min(items.count, max(pinCount, target))
        items.insert(tab, at: index)
        selected = index
    }

    func togglePin(_ index: Int) {
        guard items.indices.contains(index) else { return }
        let active = current
        let tab = items.remove(at: index)
        tab.pinned.toggle()
        items.insert(tab, at: pinCount)
        selected = items.firstIndex { $0 === active } ?? 0
    }

    @discardableResult
    func close(_ index: Int) -> Bool {
        guard items.indices.contains(index), !items[index].pinned else { return false }
        closed.append((index, detach(index)))
        if closed.count > 15 { closed.removeFirst() }
        return true
    }

    func reopen() {
        guard let (index, tab) = closed.popLast() else { return }
        add(tab, at: index)
    }

    /// 拖动到另一栏时不产生“最近关闭”记录，也不丢失原标签的历史。
    func move(_ index: Int, to other: TabBook, insertion: Int) {
        guard items.indices.contains(index) else { return }
        if other === self {
            let tab = items.remove(at: index)
            add(tab, at: insertion > index ? insertion - 1 : insertion)
        } else {
            other.add(detach(index), at: insertion)
        }
    }

    private func detach(_ index: Int) -> BrowserTab {
        let active = current
        let old = items.remove(at: index)
        if items.isEmpty { items = [BrowserTab(FileManager.default.homeDirectoryForCurrentUser)] }
        selected = items.firstIndex { $0 === active } ?? min(index, items.count - 1)
        return old
    }
}

struct Visits {
    private(set) var urls: [URL] = []

    mutating func relocate(from old: URL, to new: URL) {
        var seen = Set<String>()
        urls = urls.map { $0.relocated(from: old, to: new) }.filter { seen.insert($0.path).inserted }
    }

    mutating func record(_ url: URL) {
        urls.removeAll { $0.path == url.path }
        urls.insert(url, at: 0)
        if urls.count > 25 { urls.removeLast() }
    }
}

/// 分组仅改变快捷方式的归属。移除分组时把收藏移回未分组，绝不操作磁盘上的目录。
struct Favorites: Codable, Equatable {
    struct Group: Codable, Equatable {
        let id: UUID
        var title: String
        var collapsed = false
    }
    struct Link: Codable, Equatable {
        var url: URL
        var group: UUID?
        var alias: String?
        var title: String { alias ?? Directory.title(url) }
    }
    private(set) var groups: [Group] = []
    private(set) var links: [Link] = []
    // 随收藏一起跨窗口保存。旧数据不含此字段，颜色编号仍与 Finder 一一对应。
    private var labelAliases: [Int: String]?

    func labelTitle(_ number: Int) -> String { labelAliases?[number] ?? Labels.title(number) }

    func scopeTitle(_ scope: CollectionScope) -> String {
        if case .color(let color) = scope { return L("标签 · ") + labelTitle(color) }
        return scope.title
    }

    /// 标题栏优先使用本页别名，地址栏始终展示真实路径或集合名称。
    func tabTitle(_ tab: BrowserTab) -> String {
        tab.alias ?? tab.scope.map(scopeTitle) ?? tab.title
    }

    mutating func nameLabel(_ number: Int, _ input: String) {
        guard Labels.order.contains(number) else { return }
        var names = labelAliases ?? [:]
        names[number] = displayAlias(input, defaultName: Labels.title(number))
        labelAliases = names.isEmpty ? nil : names
    }

    /// 编辑期间其他窗口可能已移除或移动了收藏，不重新添加过期路径。
    @discardableResult
    mutating func nameLink(_ url: URL, _ input: String) -> Bool {
        guard let index = links.firstIndex(where: { $0.url.path == url.path }) else { return false }
        links[index].alias = displayAlias(input, defaultName: Directory.title(url))
        return true
    }

    func contains(_ url: URL) -> Bool { links.contains { $0.url.path == url.path } }

    @discardableResult
    mutating func nameGroup(_ title: String, editing id: UUID? = nil) -> Bool {
        let name = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty, !groups.contains(where: {
            $0.id != id && $0.title.localizedCaseInsensitiveCompare(name) == .orderedSame
        }) else { return false }
        if let id {
            guard let i = groups.firstIndex(where: { $0.id == id }) else { return false }
            groups[i].title = name
        } else {
            groups.append(Group(id: UUID(), title: name))
        }
        return true
    }

    mutating func toggleGroup(_ id: UUID) {
        guard let i = groups.firstIndex(where: { $0.id == id }) else { return }
        groups[i].collapsed.toggle()
    }

    mutating func ungroup(_ id: UUID) {
        groups.removeAll { $0.id == id }
        for i in links.indices where links[i].group == id { links[i].group = nil }
    }

    mutating func remove(_ url: URL) { links.removeAll { $0.url.path == url.path } }

    mutating func place(_ url: URL, group: UUID? = nil, before: URL? = nil) {
        guard url.isFileURL, before?.path != url.path else { return }
        if let group {
            guard let i = groups.firstIndex(where: { $0.id == group }) else { return }
            groups[i].collapsed = false
        }
        // 拖放排序与重新分组都经过这里，复用原记录以免丢失别名。
        var link = links.first { $0.url.path == url.path } ?? Link(url: url, group: group)
        link.group = group
        remove(url)
        let i = links.firstIndex { $0.url.path == before?.path && $0.group == group } ?? links.count
        links.insert(link, at: i)
    }

    /// 只在当前分组内寻找相邻收藏。其他组在底层数组中的插入顺序不影响挪动结果。
    func neighbor(of url: URL, delta: Int) -> Int? {
        guard let index = links.firstIndex(where: { $0.url.path == url.path }) else { return nil }
        let same = links.indices.filter { links[$0].group == links[index].group }
        guard let slot = same.firstIndex(of: index), same.indices.contains(slot + delta) else { return nil }
        return same[slot + delta]
    }

    mutating func shift(_ url: URL, by delta: Int) {
        guard let index = links.firstIndex(where: { $0.url.path == url.path }),
              let next = neighbor(of: url, delta: delta) else { return }
        links.swapAt(index, next)
    }

    /// 应用内重命名或移动收藏目录的父级后，更新所有子目录快捷方式。
    mutating func relocate(from: URL, to: URL) {
        for i in links.indices {
            links[i].url = links[i].url.relocated(from: from, to: to)
        }
        var paths = Set<String>()
        links = links.filter { paths.insert($0.url.path).inserted }
    }
}
