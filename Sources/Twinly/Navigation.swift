import Foundation

enum ViewMode: Int, CaseIterable, Codable {
    case list, grid, columns

    var title: String { ["列表", "图标", "分栏"][rawValue] }
    var symbol: String { ["list.bullet", "square.grid.2x2", "rectangle.split.3x1"][rawValue] }
}

enum Order: Int, CaseIterable {
    case name, modified, size
    var title: String { ["名称", "修改时间", "大小"][rawValue] }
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
    var query = ""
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
        query = ""
        scrollY = 0
    }

    func copyTab() -> BrowserTab {
        let clone = BrowserTab(location, view: view)
        clone.back = back
        clone.forward = forward
        clone.order = order
        clone.ascending = ascending
        clone.selection = selection
        clone.query = query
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

    /// 应用内重命名或移动收藏目录的父级后，更新所有子目录快捷方式。
    mutating func relocate(from: URL, to: URL) {
        for i in links.indices {
            let old = links[i].url.path
            if old == from.path { links[i].url = to }
            else if old.hasPrefix(from.path + "/") {
                links[i].url = to.appendingPathComponent(String(old.dropFirst(from.path.count + 1)), isDirectory: true)
            }
        }
        var paths = Set<String>()
        links = links.filter { paths.insert($0.url.path).inserted }
    }
}
