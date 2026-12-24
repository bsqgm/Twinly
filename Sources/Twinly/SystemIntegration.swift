import AppKit
import ApplicationServices
import ServiceManagement

/// 对授权、Finder 进程和事件过滤器做同一次核对。测试替换这些系统调用，不需要真实权限。
@MainActor
protocol DesktopMonitoring: AnyObject {
    var accessibilityAllowed: Bool { get }
    var finderPID: pid_t? { get }
    var disabled: (() -> Void)? { get set }
    func start(pid: pid_t) -> Bool
    func stop()
}

extension DesktopMonitor: DesktopMonitoring {
    var accessibilityAllowed: Bool { AXIsProcessTrusted() }

    var finderPID: pid_t? {
        NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.finder")
            .first(where: { !$0.isTerminated })?.processIdentifier
    }
}

/// 系统集成跟随应用进程，最后一个浏览窗口关闭时也能响应桌面请求。
/// 授权请求、全局偏好写入和登录项变更都只能从设置里的显式操作进入。
@MainActor
final class SystemIntegration: NSObject {
    enum DesktopStatus: Equatable {
        case off, permission, waiting, unavailable, active
    }

    let options: ExternalOpen
    let viewer: FileViewerChoice
    let installed: Bool
    private let monitor: DesktopMonitoring
    private var watching = false
    private(set) var desktopStatus: DesktopStatus = .off
    var accessibility: Bool { desktopStatus != .off && desktopStatus != .permission }
    private(set) var message = ""
    var changed: (() -> Void)?

    init(defaults: UserDefaults = .standard, viewer: FileViewerChoice? = nil,
         installed: Bool = Bundle.main.bundleIdentifier == FileViewerChoice.bundleID && Bundle.main.bundleURL.pathExtension == "app",
         monitor: DesktopMonitoring? = nil, open: @escaping (URL) -> Void) {
        options = ExternalOpen(defaults: defaults)
        self.viewer = viewer ?? .system(defaults: defaults)
        self.installed = installed
        self.monitor = monitor ?? DesktopMonitor(open: open)
        super.init()
        self.monitor.disabled = { [weak self] in self?.refresh() }
    }

    func start() { refresh() }

    func stop() {
        monitor.stop()
        if watching { NSWorkspace.shared.notificationCenter.removeObserver(self) }
        watching = false
    }

    /// 授权后可能直接回桌面，未必会先激活 Twinly。离开系统设置时也要复查授权或撤销。
    @objc private func applicationChanged(_ note: Notification) {
        guard let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication else { return }
        workspaceChanged(note.name, bundleID: app.bundleIdentifier)
    }

    func workspaceChanged(_ event: Notification.Name, bundleID: String?) {
        guard watching else { return }
        switch (bundleID, event) {
        case ("com.apple.finder", NSWorkspace.didTerminateApplicationNotification):
            monitor.stop()
        case ("com.apple.finder", NSWorkspace.didLaunchApplicationNotification),
             ("com.apple.systempreferences", NSWorkspace.didDeactivateApplicationNotification),
             ("com.apple.systempreferences", NSWorkspace.didTerminateApplicationNotification):
            break
        default: return
        }
        refresh()
    }

    func refresh() {
        defer { changed?() }
        guard installed && options.desktop else {
            stop()
            desktopStatus = .off
            return
        }
        if !watching {
            let center = NSWorkspace.shared.notificationCenter
            for name in [NSWorkspace.didLaunchApplicationNotification, NSWorkspace.didTerminateApplicationNotification,
                         NSWorkspace.didDeactivateApplicationNotification] {
                center.addObserver(self, selector: #selector(applicationChanged(_:)), name: name, object: nil)
            }
            watching = true
        }
        // Finder 专属的 .defaultTap 需要辅助功能。只读监听的预检结果不能替代实际连接。
        guard monitor.accessibilityAllowed else {
            monitor.stop()
            desktopStatus = .permission
            return
        }
        if message == Self.authorizationHint || message == Self.settingsHint { message = "" }
        guard let pid = monitor.finderPID else {
            monitor.stop()
            desktopStatus = .waiting
            return
        }
        desktopStatus = monitor.start(pid: pid) ? .active : .unavailable
    }

    func setDesktop(_ enabled: Bool) {
        guard installed else { return }
        message = ""
        options.desktop = enabled
        refresh()
    }

    func setViewer(_ enabled: Bool) {
        guard installed else { return }
        if viewer.setEnabled(enabled) {
            message = enabled ? L("重新打开已在运行的应用后，文件定位设置才可能生效。") : L("已恢复原来的文件查看器设置。")
        } else {
            message = L("系统未保存文件查看器设置，请检查权限后重试。")
        }
        changed?()
    }

    var login: SMAppService.Status { installed ? SMAppService.mainApp.status : .notRegistered }

    func setLogin(_ enabled: Bool) {
        guard installed else { return }
        message = ""
        do {
            if enabled {
                if login == .requiresApproval { SMAppService.openSystemSettingsLoginItems() }
                else if login != .enabled { try SMAppService.mainApp.register() }
            } else if login == .enabled || login == .requiresApproval {
                try SMAppService.mainApp.unregister()
            }
        } catch {
            message = L("无法更改登录项，{0}", error.localizedDescription)
        }
        changed?()
    }

    private static let authorizationHint = L("在系统设置中允许 Twinly，按系统提示重新打开应用。")
    private static let settingsHint = L("请在“系统设置 → 隐私与安全性”中允许 Twinly。")

    /// 只在用户点下授权按钮时向系统申请。更新后系统可能保留同名旧条目，允许手动重新添加。
    func requestAccessibility() {
        guard installed && options.desktop else { return }
        message = ""
        let key = kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String
        if !AXIsProcessTrustedWithOptions([key: true] as CFDictionary) {
            if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility"),
               NSWorkspace.shared.open(url) {
                message = Self.authorizationHint
            } else {
                message = Self.settingsHint
            }
        }
        refresh()
    }
}
