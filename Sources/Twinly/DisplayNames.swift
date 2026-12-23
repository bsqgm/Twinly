import AppKit

extension TwinlyWindow {
    /// 记录实际点过的对象。目录和它的收藏可以同名，两个标签页也可以显示同一路径。
    enum RenameTarget: Equatable {
        case favorite(URL), label(Int), tab(BrowserTab), group(UUID)
        case newGroup(URL?)
        // 在分栏中点击目录会同时进入该目录。只跟随这次点击改名，不把沿途高亮当成文件选择。
        case column(FileBoard, URL?, entered: Bool = false)

        static func == (lhs: Self, rhs: Self) -> Bool {
            switch (lhs, rhs) {
            case (.favorite(let a), .favorite(let b)): return a.path == b.path
            case (.label(let a), .label(let b)): return a == b
            case (.tab(let a), .tab(let b)): return a === b
            case (.group(let a), .group(let b)): return a == b
            case (.newGroup(let a), .newGroup(let b)): return a == b
            case (.column(let a, let x, let u), .column(let b, let y, let v)):
                return a === b && x?.path == y?.path && u == v
            default: return false
            }
        }

        var title: String {
            switch self {
            case .group: return L("重命名分组")
            case .newGroup: return L("新建收藏分组")
            case .column: return L("重命名")
            default: return L("修改别名")
            }
        }

        var isAlias: Bool {
            switch self {
            case .favorite, .label, .tab: return true
            default: return false
            }
        }
    }

    func tabPane(_ tab: BrowserTab) -> BrowserPane? {
        [left, right].first { pane in pane.book.items.contains { $0 === tab } }
    }

    func displayName(for target: RenameTarget) -> String? {
        switch target {
        case .favorite(let url): return favorites.links.first { $0.url.path == url.path }?.title
        case .label(let number): return Labels.order.contains(number) ? favorites.labelTitle(number) : nil
        case .tab(let tab): return tabPane(tab)?.title(for: tab)
        case .group(let id): return favorites.groups.first { $0.id == id }?.title
        case .newGroup:
            let base = L("新建收藏分组")
            var name = base, number = 1
            while favorites.groups.contains(where: { $0.title.localizedCaseInsensitiveCompare(name) == .orderedSame }) {
                number += 1
                name = "\(base) \(number)"
            }
            return name
        case .column: return nil
        }
    }

    /// F2、慢点和右键均从这里开始。目标失效时绝不把命令转交给原来选中的文件。
    func editName(_ target: RenameTarget) {
        guard !inlineName.isEditing, window?.attachedSheet == nil else { return }
        if case .column(let board, let url, _) = target {
            guard let url else { announce(L("请只选择一个要重命名的项目")); return }
            rename(url, on: board)
            return
        }
        guard let name = displayName(for: target) else { announce(L("请重新选择项目")); return }
        if case .newGroup = target, !sidebarVisible { toggleSidebar() }
        root.layoutSubtreeIfNeeded()
        renameTarget = target
        inlineName.beginDisplay(target, name: name, in: self)
    }

    /// 仅更新 Twinly 显示偏好。旧分组在另一窗口被移除或改名时，保留对方的更新。
    /// 新建分组和把目录收入该组一次完成，校验通过前没有草稿以外的更改。
    func applyDisplayName(_ value: String, to target: RenameTarget, initial: String) throws -> RenameTarget {
        if case .newGroup(let url) = target {
            guard favorites.nameGroup(value), let group = favorites.groups.last else {
                throw FileIssue(L("请输入未使用的分组名称"))
            }
            if let url { favorites.place(url, group: group.id) }
            return .group(group.id)
        }
        guard displayName(for: target) == initial else { throw FileIssue(L("请重新选择项目")) }
        if value == initial { return target }
        switch target {
        case .favorite(let url):
            guard favorites.nameLink(url, value) else { throw FileIssue(L("请重新选择项目")) }
        case .label(let number):
            favorites.nameLabel(number, value)
        case .tab(let tab):
            let base = tab.scope.map(favorites.scopeTitle) ?? tab.title
            tab.alias = displayAlias(value, defaultName: base)
        case .group(let id):
            guard favorites.nameGroup(value, editing: id) else { throw FileIssue(L("请输入未使用的分组名称")) }
        case .newGroup, .column: throw FileIssue(L("请重新选择项目"))
        }
        return target
    }
}
