import AppKit

/// 与改键按钮并列，系统菜单负责键盘操作和读屏。收起时只显示当前手势。
final class GesturePicker: NSPopUpButton {
    let command: ShortcutAction
    private let settings: ShortcutSettings

    init(_ command: ShortcutAction, settings: ShortcutSettings) {
        self.command = command
        self.settings = settings
        super.init(frame: .zero, pullsDown: false)
        let current = settings.gestures[command]
        let label = L("修改「{0}」的手势", L(command.entry.title))
        setAccessibilityLabel(label)
        toolTip = label
        font = .systemFont(ofSize: 13)
        for gesture in TrackpadGesture.allCases {
            var text = L(gesture.title)
            if let other = settings.action(for: gesture), other != command {
                let name = L(other.entry.title)
                text = current == nil ? L("{0}（从「{1}」移到这里）", text, name) : L("{0}（与「{1}」交换）", text, name)
            }
            addItem(withTitle: text)
            lastItem?.representedObject = gesture.rawValue
            lastItem?.image = symbol(gesture.symbolName, size: 13)
            if gesture == current { select(lastItem) }
        }
        menu?.addItem(.separator())
        addItem(withTitle: L("不使用手势"))
        if current == nil { select(lastItem) }
        target = self
        action = #selector(changeGesture)
    }

    required init?(coder: NSCoder) { fatalError("仅使用代码创建") }

    @objc private func changeGesture() {
        let gesture = (selectedItem?.representedObject as? String).flatMap(TrackpadGesture.init(rawValue:))
        settings.setGesture(gesture, for: command)
    }
}

private extension TrackpadGesture {
    var symbolName: String {
        switch self {
        case .pinchIn: return "arrow.down.right.and.arrow.up.left"
        case .pinchOut: return "arrow.up.left.and.arrow.down.right"
        case .swipeRight: return "arrow.right"
        case .swipeLeft: return "arrow.left"
        }
    }
}
