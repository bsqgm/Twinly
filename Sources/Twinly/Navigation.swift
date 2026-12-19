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

    var title: String { ["列表", "图标", "分栏"][rawValue] }
    var symbol: String { ["list.bullet", "square.grid.2x2", "rectangle.split.3x1"][rawValue] }
}

enum Order: Int, CaseIterable, Codable {
    case name, modified, size, original
    var title: String { ["名称", "修改时间", "大小", "原始顺序"][rawValue] }
}

/// 每个标签有自己的导航栈。选中项按路径记录，避免排序或刷新后错误地选中同一行号的其他文件。
final class BrowserTab {
    var location: URL
    var back: [URL] = []
    var forward: [URL] = []
    var view: ViewMode
    var order: Order = .name
    var ascending = true
    var pinned = false
    var selection: Set<URL> = []
    // 从 Finder 传入而尚未读出的标签页在第一次显示时滚到对应文件。
    var revealAfterLoad = false
    var query = ""
    var filter = SearchFilter()
    var scope: CollectionScope?
    var measureSizes = false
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
        scope = nil
        filter = SearchFilter()
        measureSizes = false
        scrollY = 0
    }

    /// 只有用户主动固定的标签可以跨启动保存。记录浏览方式，不保存筛选文字、选中文件或访问历史。
    struct Pin: Codable, Equatable {
        var location: URL
        var view: ViewMode
        var order: Order
        var ascending: Bool
        var iconSize: Double
    }

    var pin: Pin? {
        guard pinned else { return nil }
        return Pin(location: location, view: view, order: order, ascending: ascending, iconSize: iconSize)
    }

    convenience init?(restoring saved: Pin) {
        guard saved.location.isFileURL, saved.location.path.hasPrefix("/") else { return nil }
        self.init(saved.location, view: saved.view)
        pinned = true
        order = saved.order
        ascending = saved.ascending
        iconSize = min(240, max(83, saved.iconSize))
    }

    func relocate(from old: URL, to new: URL) {
        location = location.relocated(from: old, to: new)
        back = back.map { $0.relocated(from: old, to: new) }
        forward = forward.map { $0.relocated(from: old, to: new) }
        selection = Set(selection.map { $0.relocated(from: old, to: new) })
    }

    func copyTab() -> BrowserTab {
        let clone = BrowserTab(location, view: view)
        clone.back = back
        clone.forward = forward
        clone.order = order
        clone.ascending = ascending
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
    var lastClosed: URL? { closed.last?.1.location }
    var pinCount: Int { items.prefix { $0.pinned }.count }

    init(_ tab: BrowserTab) { items = [tab] }

    var pins: [BrowserTab.Pin] { items.compactMap(\.pin) }

    /// 启动时只读取当前页，其余固定页在首次选中时读取，避免逐个唤醒外接磁盘。
    func restore(_ pins: [BrowserTab.Pin]) {
        let valid = pins.compactMap { BrowserTab(restoring: $0) }
        guard !valid.isEmpty else { return }
        items = valid
        selected = 0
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
    }
    private(set) var groups: [Group] = []
    private(set) var links: [Link] = []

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
        remove(url)
        let i = links.firstIndex { $0.url.path == before?.path && $0.group == group } ?? links.count
        links.insert(Link(url: url, group: group), at: i)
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
