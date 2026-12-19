import XCTest
@testable import Twinly

final class NavigationTests: XCTestCase {
    private func folder(_ name: String) -> URL {
        URL(fileURLWithPath: "/示例/" + name, isDirectory: true)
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

    func testTypeAheadAndNaturalSort() {
        let files = ["参考设计.png", "设计.zip", "Logo10.ai", "logo2.ai"].map {
            Entry(url: folder($0), name: $0, folder: false, symbolic: false, modified: nil, bytes: 42, tag: 0)
        }
        XCTAssertEqual(Directory.matches("设计", in: files), [1, 0])
        XCTAssertEqual(Directory.matches("LOGO", in: files), [2, 3])
        let filtered = Directory.filter(files, by: "logo")
        XCTAssertEqual(Directory.sorted(filtered, order: .name, ascending: true).map(\.name), ["logo2.ai", "Logo10.ai"])
        XCTAssertEqual(files.count, 4)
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
