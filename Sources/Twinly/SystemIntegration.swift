import AppKit
import ApplicationServices
import ServiceManagement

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
    private let monitor: DesktopMonitor
    private var watching = false
    private(set) var desktopStatus: DesktopStatus = .off
    private(set) var accessibility = false
    private(set) var input = false
    private(set) var message = ""
    var changed: (() -> Void)?

    init(defaults: UserDefaults = .standard, viewer: FileViewerChoice? = nil,
         installed: Bool = Bundle.main.bundleIdentifier == FileViewerChoice.bundleID && Bundle.main.bundleURL.pathExtension == "app",
         open: @escaping (URL) -> Void) {
        options = ExternalOpen(defaults: defaults)
        self.viewer = viewer ?? .system(defaults: defaults)
        self.installed = installed
        monitor = DesktopMonitor(open: open)
        super.init()
        monitor.disabled = { [weak self] in self?.refresh() }
    }

    func start() { refresh() }

    func stop() {
        monitor.stop()
        if watching { NSWorkspace.shared.notificationCenter.removeObserver(self) }
        watching = false
    }

    /// Finder 重启后 PID 会变化。只在主动启用且已授权时订阅进程生命周期，不轮询窗口。
    @objc private func finderChanged(_ note: Notification) {
        guard let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication,
              app.bundleIdentifier == "com.apple.finder" else { return }
        if note.name == NSWorkspace.didTerminateApplicationNotification { monitor.stop() }
        refresh()
    }

    func refresh() {
        defer { changed?() }
        guard installed && options.desktop else {
            stop()
            accessibility = false
            input = false
            desktopStatus = .off
            return
        }
        accessibility = AXIsProcessTrusted()
        input = CGPreflightListenEventAccess()
        if accessibility && input && message == Self.authorizationHint { message = "" }
        guard accessibility && input else {
            stop()
            desktopStatus = .permission
            return
        }
        if !watching {
            let center = NSWorkspace.shared.notificationCenter
            for name in [NSWorkspace.didLaunchApplicationNotification, NSWorkspace.didTerminateApplicationNotification] {
                center.addObserver(self, selector: #selector(finderChanged(_:)), name: name, object: nil)
            }
            watching = true
        }
        guard let finder = NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.finder")
            .first(where: { !$0.isTerminated }) else {
            monitor.stop()
            desktopStatus = .waiting
            return
        }
        desktopStatus = monitor.start(pid: finder.processIdentifier) ? .active : .unavailable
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

    /// 只有点下对应的权限按钮才发起请求，避免一次弹出两个系统对话框。
    /// 之前已拒绝时系统可能不再提示，此时直接定位到相应的设置页。
    func requestAccess(accessibility requestingAX: Bool) {
        guard installed && options.desktop else { return }
        message = ""
        let allowed: Bool
        if requestingAX {
            let key = kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String
            allowed = AXIsProcessTrustedWithOptions([key: true] as CFDictionary)
        } else {
            allowed = CGRequestListenEventAccess()
        }
        if !allowed {
            let item = requestingAX ? "Privacy_Accessibility" : "Privacy_ListenEvent"
            if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?" + item),
               NSWorkspace.shared.open(url) {
                message = Self.authorizationHint
            } else {
                message = L("请在“系统设置 → 隐私与安全性”中允许 Twinly。")
            }
        }
        refresh()
    }
}
