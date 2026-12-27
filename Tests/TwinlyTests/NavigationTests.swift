import XCTest
@testable import Twinly

final class NavigationTests: XCTestCase {
    private func folder(_ name: String) -> URL {
        URL(fileURLWithPath: "/示例/" + name, isDirectory: true)
    }

    func testFolderSizeDefaultBelongsToCurrentVisit() throws {
        let first = folder("甲"), second = folder("乙")
        let tab = BrowserTab(first)
        XCTAssertTrue(tab.measureSizes)
        tab.measureSizes = false
        tab.arrive(first)
        XCTAssertFalse(tab.measureSizes)
        XCTAssertFalse(tab.copyTab().measureSizes)
        XCTAssertTrue(try XCTUnwrap(BrowserTab(restoring: tab.savedPage)).measureSizes)
        tab.arrive(second)
        XCTAssertTrue(tab.measureSizes)
        tab.measureSizes = false
        tab.arrive(first, via: .back)
        XCTAssertTrue(tab.measureSizes)
        for scope in [CollectionScope.recent, .color(6), .trash] {
            tab.scope = scope
            XCTAssertFalse(tab.measureSizes)
            XCTAssertFalse(tab.copyTab().measureSizes)
            XCTAssertFalse(try XCTUnwrap(BrowserTab(restoring: tab.savedPage)).measureSizes)
            tab.scope = nil
            XCTAssertTrue(tab.measureSizes)
        }
    }

    func testBrowserHistoryIsPerTabAndBranchDiscardsForward() {
        let a = folder("甲"), b = folder("乙"), c = folder("丙")
        let tab = BrowserTab(a)
        tab.arrive(b)
        let second = tab.copyTab()
        tab.arrive(a, via: .back)
        XCTAssertEqual(tab.forward.last, b)
        XCTAssertEqual(second.location, b)
        XCTAssertTrue(second.forward.isEmpty)
        tab.arrive(b, via: .forward)
        XCTAssertEqual(tab.back.last, a)
        tab.arrive(a, via: .back)
        tab.arrive(c)
        XCTAssertTrue(tab.forward.isEmpty)
        XCTAssertEqual(tab.back, [a])
        tab.arrive(c)
        XCTAssertEqual(tab.back, [a])
    }

    func testParentSelectsFolderAndRemovesFilter() {
        let parent = folder("工作")
        let child = parent.appendingPathComponent("产品", isDirectory: true)
        let tab = BrowserTab(child)
        tab.query = "菜单"
        tab.arrive(parent)
        XCTAssertEqual(tab.selection, [child])
        XCTAssertEqual(tab.query, "")
    }

    func testPinMoveReorderAndReopen() {
        let a = BrowserTab(folder("甲"))
        let b = BrowserTab(folder("乙"), view: .columns)
        b.query = "素材"
        let left = TabBook(a), right = TabBook(BrowserTab(folder("丙")))
        left.add(b)
        left.togglePin(1)
        XCTAssertTrue(left.items[0] === b)
        XCTAssertFalse(left.close(0))
        left.move(1, to: left, insertion: 0)
        XCTAssertTrue(left.items[0] === b)
        left.move(0, to: right, insertion: Int.max)
        XCTAssertTrue(right.items[0] === b)
        XCTAssertEqual(right.current.query, "素材")
        XCTAssertNil(left.lastClosed)
        right.togglePin(0)
        XCTAssertTrue(right.close(0))
        right.reopen()
        XCTAssertTrue(right.current === b)
        XCTAssertEqual(right.current.view, .columns)
        XCTAssertTrue(left.close(0))
        XCTAssertEqual(left.items.count, 1)
        left.reopen()
        XCTAssertTrue(left.current === a)
    }

    func testFavoriteAliasesSurviveGroupingAndRelocationButNotRemoval() throws {
        let source = folder("项目"), moved = folder("归档")
        // 旧版记录没有别名字段，仍须保留全部收藏和默认名称。
        let legacy = #"{"groups":[],"links":[{"url":"file:///example/old/"}]}"#
        var pins = try JSONDecoder().decode(Favorites.self, from: Data(legacy.utf8))
        let old = try XCTUnwrap(pins.links.first)
        XCTAssertEqual(old.title, "old")
        pins.place(source)
        XCTAssertTrue(pins.nameLink(source, "  今年 / 一期  "))
        pins.nameGroup("常用")
        let group = try XCTUnwrap(pins.groups.first?.id)
        pins.place(source, group: group)
        pins.ungroup(group)
        pins.place(source, before: old.url)
        pins.relocate(from: source, to: moved)
        let restored = try JSONDecoder().decode(Favorites.self, from: JSONEncoder().encode(pins))
        XCTAssertEqual(restored.links.map(\.title), ["今年 / 一期", "old"])
        XCTAssertEqual(restored.links.first?.url, moved)
        XCTAssertFalse(pins.nameLink(source, "过期路径"))
        XCTAssertTrue(pins.nameLink(moved, "   "))
        XCTAssertNil(pins.links.first?.alias)
        pins.nameLink(moved, "临时别名")
        pins.remove(moved)
        pins.place(moved)
        XCTAssertEqual(pins.links.last?.title, "归档")
    }

    func testColorAliasAndTabAliasHaveIndependentLifetimes() throws {
        var pins = Favorites()
        let red = Labels.title(6)
        pins.nameLabel(6, "  待处理 ")
        pins.nameLabel(0, "不能修改无颜色")
        pins = try JSONDecoder().decode(Favorites.self, from: JSONEncoder().encode(pins))
        XCTAssertEqual(pins.labelTitle(6), "待处理")
        XCTAssertEqual(pins.labelTitle(0), Labels.title(0))
        XCTAssertEqual(Labels.title(6), red)
        let tab = BrowserTab(folder("文稿"))
        tab.scope = .color(6)
        XCTAssertEqual(pins.tabTitle(tab), L("标签 · ") + "待处理")
        tab.alias = "交付"
        let copy = tab.copyTab()
        XCTAssertEqual(copy.alias, tab.alias)
        copy.alias = "校对"
        let book = TabBook(tab)
        book.add(copy)
        book.close(1)
        XCTAssertEqual(book.lastClosed?.alias, "校对")
        book.reopen()
        XCTAssertEqual(book.current.alias, "校对")
        XCTAssertEqual(tab.alias, "交付")
        pins.nameLabel(6, "")
        XCTAssertEqual(pins.labelTitle(6), red)
        XCTAssertEqual(pins.tabTitle(tab), "交付")
        tab.arrive(folder("项目"))
        let restored = try XCTUnwrap(BrowserTab(restoring: tab.savedPage, pinned: false))
        XCTAssertEqual(pins.tabTitle(restored), "交付")
        restored.alias = displayAlias(" 项目 ", defaultName: restored.title)
        XCTAssertNil(restored.alias)
        XCTAssertEqual(pins.tabTitle(restored), "项目")
    }

    func testFavoriteGroupingIsNonDestructiveAndRoundTrips() throws {
        var pins = Favorites()
        XCTAssertTrue(pins.nameGroup("设计"))
        XCTAssertFalse(pins.nameGroup(" 设计 "))
        XCTAssertFalse(pins.nameGroup(" "))
        let id = try XCTUnwrap(pins.groups.first?.id)
        let asset = folder("资产"), photo = folder("照片")
        pins.place(photo, group: id)
        pins.place(asset, group: id, before: photo)
        XCTAssertEqual(pins.links.map(\.url), [asset, photo])
        pins.toggleGroup(id)
        XCTAssertTrue(pins.nameGroup("归档", editing: id))
        let copy = try JSONDecoder().decode(Favorites.self, from: JSONEncoder().encode(pins))
        XCTAssertEqual(copy, pins)
        pins.ungroup(id)
        XCTAssertTrue(pins.links.allSatisfy { $0.group == nil })
        XCTAssertEqual(pins.links.count, 2)
        pins.place(asset)
        XCTAssertEqual(pins.links.map(\.url), [photo, asset])
    }

    func testPinRelocationRequiresPathBoundary() {
        var pins = Favorites()
        pins.place(folder("工作/子目录"))
        pins.place(folder("工作副本"))
        pins.relocate(from: folder("工作"), to: folder("新工作"))
        XCTAssertEqual(pins.links.map { $0.url.path }, ["/示例/新工作/子目录", "/示例/工作副本"])
    }

    func testHistoryDeduplicationAndLimit() {
        var history = Visits()
        for i in 0...35 { history.record(folder("目录\(i)")) }
        history.record(folder("目录13"))
        XCTAssertEqual(history.urls.first, folder("目录13"))
        XCTAssertEqual(history.urls.count, 25)
        XCTAssertEqual(Set(history.urls).count, history.urls.count)
    }

    func testQuickFilterAndNaturalSort() {
        let files = ["参考设计.png", "设计.zip", "Logo10.ai", "logo2.ai"].map {
            Entry(url: folder($0), name: $0, folder: false, symbolic: false, modified: nil, bytes: 42, tag: 0)
        }
        // 不能把前缀匹配提前，否则方向键的顺序就与列头不一致。
        XCTAssertEqual(Directory.quickRows(files, text: "设计"), Array(files.prefix(2)))
        XCTAssertEqual(Directory.quickRows(files, text: "LOGO"), Array(files.suffix(2)))
        XCTAssertEqual(Directory.quickRows(files, text: ".ZIP"), [files[1]])
        XCTAssertEqual(Directory.quickRows(files, text: ""), files)
        XCTAssertTrue(Directory.quickRows(files, text: ".*").isEmpty)
        XCTAssertEqual(Directory.highlights(in: "📄Ａb-Ab", text: "ab"),
                       [NSRange(location: 2, length: 2), NSRange(location: 5, length: 2)])
        let filtered = Directory.filter(files, by: "logo")
        XCTAssertEqual(Directory.sorted(filtered, order: .name, ascending: true).map(\.name), ["logo2.ai", "Logo10.ai"])
        XCTAssertEqual(files.count, 4)
    }

    func testGroupingIsIndependentOfDirectionAndOrdering() {
        let rows = ["a", "b", "c", "d"].enumerated().map { index, name in
            Entry(url: folder(name), name: name, folder: index % 2 == 1, symbolic: false,
                  modified: Date(timeIntervalSince1970: Double(index)), bytes: Int64(index), tag: 0)
        }
        for key in Order.allCases {
            XCTAssertEqual(Directory.sorted(rows, order: key, ascending: true).map(\.name), ["b", "d", "a", "c"])
            XCTAssertEqual(Directory.sorted(rows, order: key, ascending: false).map(\.name), ["d", "b", "c", "a"])
            XCTAssertEqual(Directory.sorted(rows, order: key, ascending: false, foldersFirst: false), Array(rows.reversed()))
        }
    }

    func testQuickFilterIsTransientAndOldPagesStillRestore() throws {
        let page = BrowserTab(folder("目录"))
        page.foldersFirst = false
        page.quickFilter = .init(text: "privateword", selection: [folder("secret")], offset: 42)
        let duplicate = page.copyTab()
        duplicate.quickFilter?.text = "其他"
        XCTAssertEqual(page.quickFilter?.text, "privateword")
        XCTAssertFalse(duplicate.foldersFirst)
        XCTAssertNil(TabBook(page).matchingFolder(page.location))
        let data = try JSONEncoder().encode(page.savedPage)
        let json = String(decoding: data, as: UTF8.self)
        XCTAssertFalse(json.contains("privateword"))
        XCTAssertFalse(json.contains("secret"))
        var saved = try JSONDecoder().decode(BrowserTab.SavedPage.self, from: data)
        let restored = try XCTUnwrap(BrowserTab(restoring: saved))
        XCTAssertFalse(restored.foldersFirst)
        XCTAssertNil(restored.quickFilter)
        saved.foldersFirst = nil
        let legacy = try JSONDecoder().decode(BrowserTab.SavedPage.self, from: JSONEncoder().encode(saved))
        XCTAssertTrue(try XCTUnwrap(BrowserTab(restoring: legacy)).foldersFirst)
        page.arrive(folder("另一目录"))
        XCTAssertNil(page.quickFilter)
    }

    func testPinStorageExcludesOrdinaryPages() throws {
        let a = BrowserTab(folder("工程"), view: .columns)
        a.alias = "固定的工程"
        let book = TabBook(a)
        a.order = .modified
        a.ascending = false
        a.iconSize = 182
        a.query = "临时关键词"
        a.selection = [folder("选中项")]
        a.back = [folder("访问历史")]
        book.togglePin(0)
        book.add(BrowserTab(folder("普通页")))
        let data = try JSONEncoder().encode(book.pins)
        let restored = TabBook(BrowserTab(folder("初始目录")))
        restored.restore(try JSONDecoder().decode([BrowserTab.SavedPage].self, from: data))
        XCTAssertEqual(restored.items.count, 1)
        XCTAssertEqual(restored.current.pin, a.pin)
        XCTAssertTrue(restored.current.query.isEmpty)
        XCTAssertTrue(restored.current.selection.isEmpty)
        XCTAssertTrue(restored.current.back.isEmpty)
        restored.togglePin(0)
        XCTAssertTrue(restored.pins.isEmpty)
    }

    func testMovingParentUpdatesHistoryAndClosedTabs() throws {
        let before = folder("项目"), after = folder("归档")
        let a = BrowserTab(folder("项目/甲"))
        a.arrive(folder("项目/乙"))
        let book = TabBook(a)
        book.add(BrowserTab(folder("项目/丙")))
        XCTAssertTrue(book.close(1))
        book.relocate(from: before, to: after)
        XCTAssertEqual(book.current.location.path, folder("归档/乙").path)
        XCTAssertEqual(book.current.back.last?.path, folder("归档/甲").path)
        book.reopen()
        XCTAssertEqual(book.current.location.path, folder("归档/丙").path)
        var visits = Visits()
        visits.record(after)
        visits.record(before)
        visits.relocate(from: before, to: after)
        XCTAssertEqual(visits.urls, [after])
    }

    func testAgeBands() {
        let now = Date()
        for (minutes, band) in [(-10, 0), (1439, 0), (1440, 1), (10080, 2), (43200, 3)] {
            let f = Entry(url: folder("样本"), name: "样本", folder: false, symbolic: false,
                          modified: now.addingTimeInterval(-Double(minutes) * 60), bytes: 12, tag: 0)
            XCTAssertEqual(f.age(now: now).band, band)
        }
    }
}
