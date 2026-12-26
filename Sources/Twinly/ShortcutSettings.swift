import AppKit

/// 偏好按稳定的命令标识保存。修改中文标题或调整分类顺序不会改变绑定。
enum ShortcutAction: String, CaseIterable {
    case up, enter, back, forward, open, path, reload, terminal, newFolder, newFile, rename, selectAll, trash, undo
    case copyPath, copy, cut, paste, moveHere, copyAcross, moveAcross
    case preview, dual, sidebar, list, grid, columns, info, hidden
    case search, filter, clear, pane, newTab, closeTab, reopen, newWindow, favorite, settings

    // 保留原有的备用按键。自定义或清除该命令后，原来的按键一并释放。
    var alternates: [[String]] {
        switch self {
        case .open: return [["⌘", "O"], ["⌘", "↓"]]
        case .up: return [["⌫"]]
        case .back: return [["⌥", "←"]]
        case .forward: return [["⌥", "→"]]
        case .path: return [["F4"]]
        case .newFolder: return [["F7"]]
        case .trash: return [["F8"], ["⌦"]]
        default: return []
        }
    }

    func bindings(_ overrides: [ShortcutAction: [String]]) -> [[String]] {
        if let custom = overrides[self] { return custom.isEmpty ? [] : [custom] }
        return entry.keys.isEmpty ? alternates : [entry.keys] + alternates
    }

    static let entries = Dictionary(uniqueKeysWithValues: Shortcut.all.compactMap { entry in
        entry.action.map { ($0, entry) }
    })
    var entry: Shortcut { Self.entries[self]! }
}

/// 手势与键盘各有一份绑定。仅目录导航中的四个命令允许接收触控板手势。
enum TrackpadGesture: String, CaseIterable {
    case pinchIn, pinchOut, swipeRight, swipeLeft

    var title: String {
        switch self {
        case .pinchIn: return "双指向内捏合"
        case .pinchOut: return "双指向外张开"
        case .swipeRight: return "双指右滑"
        case .swipeLeft: return "双指左滑"
        }
    }

    static let defaults = Dictionary(uniqueKeysWithValues: Shortcut.all.compactMap { item -> (ShortcutAction, TrackpadGesture)? in
        guard let action = item.action, let gesture = item.trackpad else { return nil }
        return (action, gesture)
    })
}

/// 录入和触发使用同样的按键表示，忽略大小写锁定、数字键盘和 Fn 状态。
struct KeyChord: Hashable {
    let keys: [String]
    private static let modifiers: [(String, NSEvent.ModifierFlags)] = [
        ("⌃", .control), ("⌥", .option), ("⇧", .shift), ("⌘", .command)
    ]
    private static let special: [UInt16: String] = [
        36: "回车", 76: "回车", 48: "Tab", 49: "空格", 51: "⌫", 53: "Esc", 117: "⌦",
        123: "←", 124: "→", 125: "↓", 126: "↑", 115: "Home", 119: "End", 116: "PgUp", 121: "PgDn"
    ]
    private static let functionCodes: [UInt16] = [
        122, 120, 99, 118, 96, 97, 98, 100, 101, 109, 103, 111, 105, 107, 113, 106, 64, 79, 80, 90
    ]
    private static let equivalents = [
        "↑": "\u{f700}", "↓": "\u{f701}", "←": "\u{f702}", "→": "\u{f703}", "⌫": "\u{8}",
        "⌦": "\u{f728}", "空格": " ", "回车": "\r", "Tab": "\t", "Esc": "\u{1b}",
        "Home": "\u{f729}", "End": "\u{f72b}", "PgUp": "\u{f72c}", "PgDn": "\u{f72d}"
    ]
    private static let functions = (1...20).map { "F" + String($0) }

    init(_ keys: [String]) { self.keys = keys }

    init?(event: NSEvent) {
        guard event.type == .keyDown else { return nil }
        let key: String
        if let name = Self.special[event.keyCode] {
            key = name
        } else if let index = Self.functionCodes.firstIndex(of: event.keyCode) {
            key = Self.functions[index]
        } else {
            // Shift 会把数字、标点变为另一字符，显示和匹配均以原键为准。
            let raw = event.modifierFlags.contains(.shift) ? event.characters(byApplyingModifiers: []) : nil
            guard let value = (raw ?? event.charactersIgnoringModifiers)?.uppercased(),
                  value.count == 1, Self.printable(value) else { return nil }
            key = value
        }
        keys = Self.modifiers.compactMap { event.modifierFlags.contains($0.1) ? $0.0 : nil } + [key]
    }

    private static func printable(_ value: String) -> Bool {
        guard value.count == 1, let code = value.utf8.first else { return false }
        return value.utf8.count == 1 && (33...126).contains(code) && value == value.uppercased()
    }

    var flags: NSEvent.ModifierFlags {
        Self.modifiers.reduce(into: NSEvent.ModifierFlags()) { if keys.contains($1.0) { $0.insert($1.1) } }
    }

    var equivalent: String {
        guard let key = keys.last else { return "" }
        if let index = Self.functions.firstIndex(of: key), let scalar = UnicodeScalar(0xf704 + index) {
            return String(scalar)
        }
        return Self.equivalents[key] ?? key.lowercased()
    }

    var problem: String? {
        guard let key = keys.last else { return nil }
        let prefix = Self.modifiers.compactMap { flags.contains($0.1) ? $0.0 : nil }
        guard prefix + [key] == keys, Self.printable(key) || Self.equivalents[key] != nil || Self.functions.contains(key)
        else { return L("无法识别此组合，请换一组按键") }
        if flags.intersection([.command, .option, .control]).isEmpty,
           !Self.functions.contains(key), !["空格", "回车", "Tab"].contains(key) {
            return L("请加上 ⌘、⌥ 或 ⌃，也可以单独使用功能键")
        }
        if ["⌘Q", "⌘H", "⌘M", "⌘Tab", "⇧⌘Tab", "⌘空格", "⌃空格", "⌘`", "⌥⌘Esc", "⌃⌘Q",
            "⇧⌘3", "⇧⌘4", "⇧⌘5", "⇧⌘6"].contains(keys.joined()) {
            return L("此组合已用于系统或窗口操作，请换一组按键")
        }
        return nil
    }
}

@MainActor
final class ShortcutSettings: NSObject {
    static let changed = Notification.Name("Twinly.ShortcutsChanged")
    private static let preference = "customShortcuts.v1"
    private static let gesturePreference = "trackpadGestures.v1"
    private let defaults: UserDefaults
    private(set) var overrides: [ShortcutAction: [String]] = [:]
    private(set) var gestures = TrackpadGesture.defaults
    private var actions: [KeyChord: ShortcutAction] = [:]
    private final class Binding {
        let action: ShortcutAction
        let contextual: Bool
        init(_ action: ShortcutAction, contextual: Bool) {
            self.action = action
            self.contextual = contextual
        }
    }
    private let items = NSMapTable<NSMenuItem, Binding>.weakToStrongObjects()

    init(_ defaults: UserDefaults) {
        self.defaults = defaults
        super.init()
        // 只保存与默认值不同的手势。空字符串表示用户明确关闭，缺失的条目沿用默认值。
        if let saved = defaults.dictionary(forKey: Self.gesturePreference) as? [String: String] {
            var loaded = gestures
            for action in TrackpadGesture.defaults.keys {
                guard let value = saved[action.rawValue] else { continue }
                if value.isEmpty { loaded[action] = nil }
                else if let gesture = TrackpadGesture(rawValue: value) { loaded[action] = gesture }
            }
            // 同一个手势不能触发两个命令。损坏的映射整组回退，不影响按键。
            if Set(loaded.values).count == loaded.count { gestures = loaded }
        }
        let saved = defaults.dictionary(forKey: Self.preference) ?? [:]
        for action in ShortcutAction.allCases {
            guard let keys = saved[action.rawValue] as? [String], keys != action.entry.keys,
                  KeyChord(keys).problem == nil else { continue }
            overrides[action] = keys
        }
        // 新增默认键时，旧版本中用户给其他命令的自定义绑定优先。
        for action in [ShortcutAction.newFile, .terminal]
            where overrides[action] == nil && overrides.values.contains(action.entry.keys) {
            overrides[action] = []
        }
        // 校验整份偏好，兼容两个命令交换按键的情况。损坏或冲突的数据不参与分发。
        while let invalid = ShortcutAction.allCases.first(where: { action in
            guard let keys = overrides[action] else { return false }
            return issue(for: action, keys: keys) != nil
        }) {
            overrides[invalid] = nil
        }
        rebuild()
    }

    func keys(for action: ShortcutAction) -> [String] { overrides[action] ?? action.entry.keys }

    func action(for gesture: TrackpadGesture) -> ShortcutAction? {
        gestures.first { $0.value == gesture }?.key
    }

    private var gestureChanges: [String: String] {
        var changes = [String: String]()
        for (action, initial) in TrackpadGesture.defaults where gestures[action] != initial {
            changes[action.rawValue] = gestures[action]?.rawValue ?? ""
        }
        return changes
    }

    var customizationCount: Int { overrides.count + gestureChanges.count }

    /// 一个手势至多对应一个命令。占用时一次交换两项，其他窗口只会看到交换后的完整结果。
    func setGesture(_ gesture: TrackpadGesture?, for action: ShortcutAction) {
        guard action.entry.trackpad != nil, gestures[action] != gesture else { return }
        if let gesture, let other = self.action(for: gesture) { gestures[other] = gestures[action] }
        gestures[action] = gesture
        saveGestures()
    }

    func resetGestures() {
        gestures = TrackpadGesture.defaults
        saveGestures()
    }

    // 只动手势时不重写旧版本或其他进程保存的键位，也无需重建主菜单。
    private func saveGestures() {
        let changes = gestureChanges
        if changes.isEmpty { defaults.removeObject(forKey: Self.gesturePreference) }
        else { defaults.set(changes, forKey: Self.gesturePreference) }
        NotificationCenter.default.post(name: Self.changed, object: self)
    }

    func action(for event: NSEvent) -> ShortcutAction? {
        guard let chord = KeyChord(event: event) else { return nil }
        return actions[chord]
    }

    func issue(for action: ShortcutAction, keys: [String]) -> String? {
        let restoring = keys == action.entry.keys
        if !restoring, let error = KeyChord(keys).problem { return error }
        let proposed = restoring ? [keys] + action.alternates : [keys]
        for other in ShortcutAction.allCases where other != action {
            if let conflict = other.bindings(overrides).first(where: { proposed.contains($0) }) {
                return L("{0} 已用于「{1}」", TwinlyLanguage.keyNames(conflict), L(other.entry.title))
            }
        }
        return nil
    }

    @discardableResult
    func set(_ keys: [String], for action: ShortcutAction) -> Bool {
        guard issue(for: action, keys: keys) == nil else { return false }
        overrides[action] = keys == action.entry.keys ? nil : keys
        saveKeys()
        return true
    }

    func resetAll() {
        gestures = TrackpadGesture.defaults
        defaults.removeObject(forKey: Self.gesturePreference)
        overrides.removeAll()
        saveKeys()
    }

    private func saveKeys() {
        if overrides.isEmpty { defaults.removeObject(forKey: Self.preference) }
        else { defaults.set(Dictionary(uniqueKeysWithValues: overrides.map { ($0.key.rawValue, $0.value) }), forKey: Self.preference) }
        rebuild()
        NotificationCenter.default.post(name: Self.changed, object: self)
    }

    private func rebuild() {
        actions.removeAll()
        for action in ShortcutAction.allCases {
            for keys in action.bindings(overrides) { actions[KeyChord(keys)] = action }
        }
        for case let item as NSMenuItem in items.keyEnumerator() {
            if let binding = items.object(forKey: item) { apply(binding, to: item) }
        }
    }

    func bind(_ action: ShortcutAction, to item: NSMenuItem, contextual: Bool = false) {
        let binding = Binding(action, contextual: contextual)
        items.setObject(binding, forKey: item)
        apply(binding, to: item)
    }

    private func apply(_ binding: Binding, to item: NSMenuItem) {
        let action = binding.action
        let keys = action == .open && overrides[action] == nil ? action.alternates[0] : keys(for: action)
        let chord = KeyChord(keys)
        // 右键菜单仅在展开时接收按键，可显示回车等改绑。常驻主菜单不能截走文本输入。
        let local = chord.flags.intersection([.command, .option, .control]).isEmpty
            && ["Tab", "空格", "回车", "Esc"].contains(keys.last ?? "")
        item.keyEquivalent = local && !binding.contextual ? "" : chord.equivalent
        item.keyEquivalentModifierMask = chord.flags
    }
}
