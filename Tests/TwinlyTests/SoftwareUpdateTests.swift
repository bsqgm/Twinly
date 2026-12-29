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
        XCTAssertEqual(release.channel, .official)
        for channel in ["manual", "official"] {
            let json = #"{"version":"1.2.3","build":9,"channel":"\#(channel)"}"#
            XCTAssertEqual(try PublishedVersion.read(Data(json.utf8))?.channel.rawValue, channel)
        }
        for invalid in [#"{"version":"1.2.3","build":9,"channel":"beta"}"#,
                        #"{"version":"1.2.3","build":9,"channel":null}"#,
                        #"{"version":"1.2.3","build":-1}"#,
                        #"{"version":"1.2.123456","build":9}"#,
                        "<html>", "{}", #"{"version":"1.2","build":5}"#,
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
        let defaults = try isolatedDefaults()
        let integration = SystemIntegration(defaults: defaults, installed: false) { _ in XCTFail("不得打开目录") }
        let updates = SoftwareUpdates(defaults: defaults) { XCTFail("不得重启"); return false }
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
            XCTAssertTrue(page.automatic.isEnabled)
            XCTAssertEqual(page.automatic.state, .on)
            page.automatic.performClick(nil)
            XCTAssertFalse(updates.state.automatic)
            page.automatic.performClick(nil)
            XCTAssertTrue(updates.state.automatic)
            updates.setDownload(true)
            XCTAssertFalse(updates.state.download)
            XCTAssertEqual(page.download.state, .off)
            let controls = page.subviews.filter { $0 is NSTextField || $0 is NSButton }
            for (index, control) in controls.enumerated() {
                XCTAssertTrue(page.bounds.contains(control.frame))
                for other in controls.dropFirst(index + 1) {
                    XCTAssertFalse(control.frame.intersects(other.frame))
                }
            }
            let messages = try XCTUnwrap(TwinlyMessages.bundled)
            for language in TwinlyLanguage.allCases {
                let table = messages.table(for: language)
                for button in controls.compactMap({ $0 as? NSButton }) {
                    let original = button.title
                    defer { button.title = original }
                    let key = try XCTUnwrap(messages.rows.first { L($0[0]) == original }?.first)
                    button.title = try XCTUnwrap(table[key])
                    XCTAssertLessThanOrEqual(button.fittingSize.width, button.frame.width, language.rawValue)
                }
                let note = page.note
                let original = note.stringValue
                defer { note.stringValue = original }
                let key = try XCTUnwrap(messages.rows.first { L($0[0]) == original }?.first)
                note.stringValue = try XCTUnwrap(table[key])
                let size = try XCTUnwrap(note.cell?.cellSize(forBounds: NSRect(x: 0, y: 0, width: note.frame.width, height: 1000)))
                XCTAssertLessThanOrEqual(size.height, note.frame.height, language.rawValue)
            }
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

extension SoftwareUpdateTests {
    private func isolatedDefaults() throws -> UserDefaults {
        let id = "Twinly.Updates." + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: id))
        addTeardownBlock { defaults.removePersistentDomain(forName: id) }
        return defaults
    }

    @MainActor
    private func manual(_ service: SoftwareUpdates) async {
        let done = expectation(description: "手动检查完成")
        service.changed = { [weak service] in
            if service?.state.canCheck == true { done.fulfill() }
        }
        service.check()
        await fulfillment(of: [done], timeout: 2)
        service.changed = nil
    }

    @MainActor
    func testAutomaticScheduleSkipLaterAndManualOverride() async throws {
        let defaults = try isolatedDefaults()
        var now = Date()
        var build = 9
        var calls = 0
        var notices: [SoftwareUpdates.Notice] = []
        var choice = SoftwareUpdates.Choice.skip
        func make() -> SoftwareUpdates {
            SoftwareUpdates(defaults: defaults, currentBuild: 8, fetcher: {
                calls += 1
                return Data(#"{"version":"0.4.0","build":\#(build),"channel":"manual"}"#.utf8)
            }, now: { now }, canPrompt: { true }, present: { notices.append($0); return choice }) { true }
        }
        let service = make()
        XCTAssertTrue(service.state.automatic)
        XCTAssertFalse(service.state.canInstall)
        service.setAutomatic(false)
        XCTAssertFalse(make().state.automatic)
        await service.checkIfDue()
        XCTAssertEqual(calls, 0)
        service.setAutomatic(true)
        await service.checkIfDue()
        XCTAssertEqual(notices, [.available("0.4.0", automatic: true)])
        let next = make()
        XCTAssertEqual(next.state.last, now)
        now.addTimeInterval(86399)
        await next.checkIfDue()
        XCTAssertEqual(calls, 1)
        now.addTimeInterval(1)
        await next.checkIfDue()
        XCTAssertEqual(calls, 2)
        XCTAssertEqual(notices.count, 1)
        choice = .later
        await manual(next)
        XCTAssertEqual(notices.last, .available("0.4.0", automatic: false))
        build += 1
        now.addTimeInterval(86400)
        await next.checkIfDue()
        XCTAssertEqual(notices.count, 3)
        XCTAssertEqual(notices.last, .available("0.4.0", automatic: true))
        now.addTimeInterval(86400)
        await next.checkIfDue()
        XCTAssertEqual(notices.count, 3)
        await manual(next)
        XCTAssertEqual(notices.count, 4)
        now.addTimeInterval(86400)
        await make().checkIfDue()
        XCTAssertEqual(notices.count, 5)
    }

    @MainActor
    func testPendingReminderOnActivationOrTimer() async throws {
        for busy in [true, false] {
            var running = busy
            var ready = busy
            var notices: [SoftwareUpdates.Notice] = []
            var calls = 0
            let service = SoftwareUpdates(defaults: try isolatedDefaults(), currentBuild: 8, fetcher: {
                calls += 1
                return Data(#"{"version":"0.4.0","build":9}"#.utf8)
            }, canPrompt: { ready }, restartBlocked: { XCTFail("后台提醒不应显示退出受阻提示") },
               present: { notices.append($0); return .dismiss }) { !running }
            await service.checkIfDue()
            service.start()
            XCTAssertTrue(notices.isEmpty)
            running = false
            ready = true
            service.start()
            XCTAssertEqual(notices, [.available("0.4.0", automatic: true)])
            service.start()
            await service.checkIfDue()
            XCTAssertEqual(calls, 1)
            XCTAssertEqual(notices.count, 1)
        }
    }

    @MainActor
    func testPendingReminderIsConsumedOrCleared() async throws {
        enum Action { case timer, disable, manual, failedManual }
        for action in [Action.timer, .disable, .manual, .failedManual] {
            var ready = false
            var notices: [SoftwareUpdates.Notice] = []
            var calls = 0
            let service = SoftwareUpdates(defaults: try isolatedDefaults(), currentBuild: 8, fetcher: {
                calls += 1
                if calls > 1 && action == .failedManual { throw URLError(.timedOut) }
                return Data(#"{"version":"0.4.0","build":9}"#.utf8)
            }, canPrompt: { ready }, present: { notices.append($0); return .dismiss }) { true }
            await service.checkIfDue()
            XCTAssertTrue(notices.isEmpty)
            switch action {
            case .disable:
                service.setAutomatic(false)
                service.setAutomatic(true)
            case .manual, .failedManual:
                await manual(service)
            case .timer:
                ready = true
                await service.checkIfDue()
                XCTAssertEqual(notices, [.available("0.4.0", automatic: true)])
                XCTAssertEqual(calls, 1)
            }
            ready = true
            service.start()
            await service.checkIfDue()
            switch action {
            case .disable: XCTAssertTrue(notices.isEmpty)
            case .manual: XCTAssertEqual(notices, [.available("0.4.0", automatic: false)])
            case .failedManual: XCTAssertEqual(notices, [.failed])
            case .timer: XCTAssertEqual(notices.count, 1)
            }
        }
    }

    @MainActor
    func testSilentBackgroundAndManualResults() async throws {
        let defaults = try isolatedDefaults()
        var now = Date()
        let responses: [(String?, Int?, SoftwareUpdates.Notice)] = [
            (#"{"version":"0.3.3","build":8}"#, 8, .latest),
            (#"{"version":"0.3.3","build":8}"#, 9, .latest),
            ("null", 8, .empty), (nil, 8, .failed), ("{}", 8, .failed),
            (#"{"version":"0.3.3","build":8}"#, nil, .unknownCurrentBuild("0.3.3"))
        ]
        for (body, build, result) in responses {
            now.addTimeInterval(86400)
            var notices: [SoftwareUpdates.Notice] = []
            let service = SoftwareUpdates(defaults: defaults, currentBuild: build, fetcher: {
                guard let body else { throw URLError(.timedOut) }
                return Data(body.utf8)
            }, now: { now }, present: { notices.append($0); return .dismiss }) { false }
            let last = service.state.last
            await service.checkIfDue()
            XCTAssertTrue(notices.isEmpty)
            XCTAssertEqual(service.state.last, result == .failed ? last : now)
            service.setAutomatic(false)
            await manual(service)
            XCTAssertEqual(notices, [result])
            XCTAssertEqual(service.state.last, result == .failed ? last : now)
            service.setAutomatic(true)
        }
    }

    @MainActor
    func testRepeatedStartAndManualRequestDuringBackgroundCheck() async throws {
        let done = expectation(description: "只发出一次请求，响应主动检查")
        var service: SoftwareUpdates!
        defer { service = nil }
        var calls = 0
        service = SoftwareUpdates(defaults: try isolatedDefaults(), currentBuild: 8, fetcher: {
            calls += 1
            service.check()
            return Data("null".utf8)
        }, schedule: .init(delay: 0, interval: 3600), present: { notice in
            XCTAssertEqual(notice, .empty)
            done.fulfill()
            return .dismiss
        }) { false }
        service.start()
        service.start()
        await fulfillment(of: [done], timeout: 2)
        XCTAssertEqual(calls, 1)
    }
}
