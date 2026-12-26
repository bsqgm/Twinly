import AppKit
import XCTest
@testable import Twinly

final class SoftwareUpdateTests: XCTestCase {
    /// 未发布和检查失败要分开处理。网页返回 HTML、异常版本或超长内容均不能显示为最新版。
    func testSourceBuildAcceptsOnlyValidSummaries() throws {
        XCTAssertNil(try PublishedVersion.read(Data("null".utf8)))
        let data = Data(#"{"version":"0.3.0","build":5}"#.utf8)
        let release = try XCTUnwrap(PublishedVersion.read(data))
        XCTAssertEqual(release.build, 5)
        XCTAssertEqual(release.version, "0.3.0")
        for invalid in ["<html>", "{}", #"{"version":"1.2","build":5}"#,
                        #"{"version":"0.3.0","build":0}"#, #"{"version":"0.3.0\n","build":5}"#,
                        #"{"version":"https://example.org","build":5}"#] {
            XCTAssertThrowsError(try PublishedVersion.read(Data(invalid.utf8)))
        }
        XCTAssertThrowsError(try PublishedVersion.read(Data(repeating: 32, count: 1025)))
    }

    @MainActor
    func testOnlyConfiguredSignedUpdatesCanStart() async {
        var info: [String: Any] = [
            "SUFeedURL": "https://twinly-mac.pages.dev/appcast.xml",
            "SUPublicEDKey": Data(repeating: 1, count: 32).base64EncodedString(),
            "SUVerifyUpdateBeforeExtraction": true, "SURequireSignedFeed": true,
            "SURequireFeedBundleIdentifier": true, "SUSignedFeedFailureExpirationInterval": 0,
            "CFBundleIdentifier": FileViewerChoice.bundleID, "SUAllowsPackageUpdates": false
        ]
        XCTAssertTrue(SoftwareUpdates.configured(info))
        for key in info.keys {
            var invalid = info
            invalid.removeValue(forKey: key)
            XCTAssertFalse(SoftwareUpdates.configured(invalid), key)
        }
        info["SUFeedURL"] = "http://example.org/appcast.xml"
        XCTAssertFalse(SoftwareUpdates.configured(info))
    }

    @MainActor
    func testSettingsAndMenuWithoutNetworkOrUserPreferences() async throws {
        _ = NSApplication.shared
        let id = "Twinly.SoftwareUpdateTests." + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: id))
        defer { defaults.removePersistentDomain(forName: id) }
        let integration = SystemIntegration(defaults: defaults, installed: false) { _ in XCTFail("不得打开目录") }
        let updates = SoftwareUpdates { XCTFail("不得重启"); return false }
        let settings = IntegrationSettings(integration: integration, updates: updates)
        let window = try XCTUnwrap(settings.window)
        defer { window.close(); integration.stop() }
        let scroll = try XCTUnwrap(window.contentView as? NSScrollView)
        let page = settings.software
        for appearance in [NSAppearance.Name.aqua, .darkAqua] {
            window.appearance = NSAppearance(named: appearance)
            for section in IntegrationSettings.Page.allCases {
                settings.sections.selectedSegment = section.rawValue
                XCTAssertTrue(settings.sections.sendAction(settings.sections.action, to: settings.sections.target))
                XCTAssertEqual(scroll.documentView === page, section == .software)
            }
            XCTAssertFalse(page.automatic.isEnabled)
            XCTAssertFalse(page.download.isEnabled)
            XCTAssertTrue(page.check.isEnabled)
            XCTAssertTrue(page.bounds.contains(page.check.frame))
            XCTAssertFalse(page.check.frame.intersects(settings.sections.frame))
        }
        // 菜单只保留一个入口，不抢占现有快捷键。
        let menu = try XCTUnwrap(TwinlyApp().makeMenu().items.first?.submenu)
        let entries = menu.items.filter { $0.title == L("检查更新…") }
        XCTAssertEqual(entries.count, 1)
        XCTAssertEqual(entries.first?.keyEquivalent, "")
    }

    @MainActor
    func testRestartDecisionReadsCurrentFileOperationState() async {
        var busy = false
        let service = SoftwareUpdates { !busy }
        XCTAssertTrue(service.canRestart())
        busy = true
        XCTAssertFalse(service.canRestart())
        busy = false
        XCTAssertTrue(service.canRestart())
        #if canImport(Sparkle)
        // 防止可选的 Objective-C 代理方法拼写错误导致 Sparkle 跳过重启检查。
        XCTAssertTrue(service.responds(to: NSSelectorFromString("updaterShouldRelaunchApplication:")))
        #endif
    }
}
