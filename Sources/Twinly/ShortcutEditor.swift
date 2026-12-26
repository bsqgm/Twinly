import AppKit

/// 只在这个面板内暂存按下的组合，保存前不改动菜单、偏好或文件窗口。
final class ShortcutEditor: Surface {
    static let pageSize = NSSize(width: 641, height: 496)
    let action: ShortcutAction?
    private let settings: ShortcutSettings
    private let finish: () -> Void
    private let save = NSButton(title: L("保存"), target: nil, action: nil)
    private let cancel = NSButton(title: L("取消"), target: nil, action: nil)
    private let clear = NSButton(title: L("清除绑定"), target: nil, action: nil)
    private let restore = NSButton(title: L("恢复默认"), target: nil, action: nil)
    private let message = NSTextField(labelWithString: "")
    private let display = NSTextField(labelWithString: "")
    private(set) var proposed: [String]?
    private(set) var issue: String?

    init(settings: ShortcutSettings, action: ShortcutAction?, finish: @escaping () -> Void) {
        self.settings = settings
        self.action = action
        self.finish = finish
        super.init(frame: NSRect(origin: NSPoint(x: 223, y: 0), size: Self.pageSize))

        func label(_ value: String, at y: CGFloat, size: CGFloat, bold: Bool = false) {
            let text = NSTextField(labelWithString: value)
            text.alignment = .center
            text.font = .systemFont(ofSize: size, weight: bold ? .semibold : .regular)
            text.textColor = bold ? .labelColor : .secondaryLabelColor
            addSubview(text)
            text.place(16, y, 609, 32)
        }
        let title = NSTextField(labelWithString: action == nil ? L("恢复快捷键") : L("修改快捷键"))
        title.font = .systemFont(ofSize: 20, weight: .bold)
        install(title, cancel, save)
        title.place(24, 23, 380, 28)
        cancel.target = self
        cancel.action = #selector(abort)
        save.target = self
        save.action = #selector(commit)
        for button in [save, cancel, clear, restore] {
            button.bezelStyle = .rounded
            button.controlSize = .large
        }
        cancel.place(336, 449, 115, 36)
        save.place(460, 449, 160, 36)
        guard let action else {
            label(L("恢复全部默认快捷键和手势？"), at: 205, size: 20, bold: true)
            label(L("将重置 {0} 项自定义设置，其他偏好保持不变。", settings.customizationCount), at: 246, size: 13)
            save.title = L("全部恢复")
            return
        }

        install(display, message, clear, restore)
        restore.target = self
        restore.action = #selector(useDefault)
        restore.place(436, 17, 184, 36)
        clear.target = self
        clear.action = #selector(clearBinding)
        clear.place(20, 449, 180, 36)
        let current = settings.keys(for: action)
        label(L(action.entry.title), at: 119, size: 21, bold: true)
        let value = current.isEmpty ? L("未设置") : TwinlyLanguage.keyNames(current)
        let initial = action.entry.keys.isEmpty ? L("未设置") : TwinlyLanguage.keyNames(action.entry.keys)
        let baseline = current == action.entry.keys ? "" : L("      默认  ") + initial
        label(L("当前快捷键  ") + value + baseline, at: 159, size: 13)
        display.alignment = .center
        display.place(42, 226, 557, 38)
        message.alignment = .center
        message.font = .systemFont(ofSize: 13)
        message.place(12, 308, 617, 22)
        let aliases = action.alternates.map(TwinlyLanguage.keyNames).joined(separator: ", ")
        if !aliases.isEmpty {
            let tip = current == action.entry.keys ? L("修改后会同时释放备用键 ") : L("恢复默认时也会重新启用备用键 ")
            label(tip + aliases, at: 350, size: 12)
        }
        update()
    }

    required init?(coder: NSCoder) { fatalError("仅使用代码创建") }

    override func draw(_ dirtyRect: NSRect) {
        bounds.paint(.controlBackgroundColor)
        for y: CGFloat in [69, 438] { NSRect(x: 0, y: y, width: bounds.width, height: 1).paint(.separatorColor) }
        if action != nil {
            let box = NSRect(x: 49, y: 203, width: bounds.width - 98, height: 80)
            let color: NSColor = issue == nil ? .controlAccentColor : .systemRed
            box.paint(color.withAlphaComponent(0.72), radius: 16)
            box.insetBy(dx: 2, dy: 2).paint(.controlBackgroundColor, radius: 14)
            box.insetBy(dx: 2, dy: 2).paint(color.withAlphaComponent(0.055), radius: 14)
        } else {
            let icon = symbol("arrow.counterclockwise.circle", size: 46)
            drawIcon(icon?.withSymbolConfiguration(.init(paletteColors: [.controlAccentColor])),
                     in: NSRect(x: 229, y: 131, width: 53, height: 53))
        }
    }

    func record(_ event: NSEvent) {
        guard event.type == .keyDown, !event.isARepeat else { return }
        let plain = event.modifierFlags.intersection([.command, .control, .option, .shift]).isEmpty
        if plain && event.keyCode == 53 { abort(); return }
        guard action != nil else { return }
        if plain && [36, 76].contains(event.keyCode), save.isEnabled { commit(); return }
        proposed = KeyChord(event: event)?.keys
        update()
        if proposed == nil { message.stringValue = L("未识别此按键，请换一个组合") }
    }

    @objc func clearBinding() { proposed = []; update() }
    @objc func useDefault() { proposed = action?.entry.keys; update() }
    @objc func abort() { finish() }

    private func update() {
        guard let action else { return }
        let current = settings.keys(for: action)
        issue = proposed.flatMap { settings.issue(for: action, keys: $0) }
        display.font = .systemFont(ofSize: proposed == nil ? 17 : 25, weight: .semibold)
        display.textColor = proposed == nil ? .secondaryLabelColor : .labelColor
        display.stringValue = proposed.map { $0.isEmpty ? L("未设置") : TwinlyLanguage.keyNames($0) } ?? L("请按下新的快捷键")
        message.textColor = issue == nil ? .secondaryLabelColor : .systemRed
        save.isEnabled = proposed != nil && proposed != current && issue == nil
        clear.isEnabled = !(proposed ?? current).isEmpty
        restore.isEnabled = (proposed ?? current) != action.entry.keys
        if let issue { message.stringValue = issue }
        else if proposed == nil { message.stringValue = L("可用 ⌘、⌥、⌃ 组合键或 F1 – F20，按 Esc 取消") }
        else if proposed == current { message.stringValue = L("与当前设置相同，请换一组按键") }
        else { message.stringValue = L("按回车保存，或继续按键更换") }
        needsDisplay = true
    }

    @objc func commit() {
        if let action {
            guard let proposed, settings.set(proposed, for: action) else { update(); return }
        } else {
            settings.resetAll()
        }
        finish()
    }
}
