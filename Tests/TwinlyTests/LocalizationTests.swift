import Foundation
import XCTest
@testable import Twinly

final class LocalizationTests: XCTestCase {
    func testLanguageSelectionAndRegions() {
        let preferred = ["de-DE", "es-MX", "pt_BR"]
        XCTAssertEqual(TwinlyLanguage.resolve(saved: "ar", preferred: preferred), .arabic)
        XCTAssertEqual(TwinlyLanguage.resolve(saved: "bad", preferred: preferred), .spanish)
        XCTAssertEqual(TwinlyLanguage.resolve(saved: nil, preferred: ["zh-Hans-CN"]), .chinese)
        XCTAssertEqual(TwinlyLanguage.resolve(saved: nil, preferred: ["pt_BR"]), .portuguese)
        XCTAssertEqual(TwinlyLanguage.resolve(saved: nil, preferred: ["de"]), .english)
    }

    func testAllLanguagesLoadFromApplicationResources() throws {
        let messages = try XCTUnwrap(TwinlyMessages.bundled)
        XCTAssertEqual(messages.languages, TwinlyLanguage.allCases.map(\.rawValue))
        for language in TwinlyLanguage.allCases {
            let table = messages.table(for: language)
            XCTAssertEqual(table.count, messages.rows.count)
            for shortcut in Shortcut.all {
                for key in [shortcut.title, shortcut.section.rawValue, shortcut.gesture, shortcut.note] where !key.isEmpty {
                    XCTAssertNotNil(table[key], "\(language.rawValue) \(key)")
                }
            }
            for key in Shortcut.Section.allCases.map(\.rawValue) + TrackpadGesture.allCases.map(\.title) {
                XCTAssertNotNil(table[key], "\(language.rawValue) \(key)")
            }
            XCTAssertNotNil(table["允许辅助功能…"])
            XCTAssertNil(table["允许输入监控…"])
            XCTAssertNotNil(table["退出并重新打开 Twinly 后生效。"])
        }
        XCTAssertEqual(messages.table(for: .english)["复制"], "Copy")
        XCTAssertEqual(messages.table(for: .arabic)["打开"], "فتح")
        // 搜索当前显示的译名不应改变底层键位或命令标识。
        let matches = Shortcut.results(in: .common, query: L("复制文件"))
        XCTAssertTrue(matches.contains { $0.title == "复制文件" && $0.keys == ["⌘", "C"] })
    }

    func testNamesAreNeverReinterpretedAsTranslationKeysOrFormatStrings() {
        let name = "{1} 100% $&.txt"
        XCTAssertEqual(TwinlyMessages.format("{1} — {0} — {1}", values: [name, "2"]),
                       "2 — " + name + " — 2")
        XCTAssertTrue(L("无法打开「{0}」", name).contains(name))
        let user = FileTemplate(title: "复制", ext: "txt")
        XCTAssertEqual(user.displayTitle, "复制")
        // 语言切换后两个菜单标题偶然相同，仍须一一对应到原始模板，不能覆盖用户项。
        let builtin = FileTemplate.builtins[0]
        let same = FileTemplate(title: builtin.displayTitle, ext: builtin.ext)
        let menu = FileTemplate.menuTitles([builtin, same])
        XCTAssertEqual(Set(menu).count, 2)
        XCTAssertEqual(same.displayTitle, builtin.displayTitle)
    }
}
