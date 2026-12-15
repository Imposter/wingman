import AppKit
import Carbon.HIToolbox

enum Action: Hashable {
    case move(Direction)
    case grow(Direction)
    case shrink(Direction)
    case zone(Int)
    case maximize
    case centerStage
    case undo
    case restore
    case fill
    case nextLayout
    case showLayout
    case picker
    case editLayout
    case preset(Int)

    @MainActor
    func perform() {
        switch self {
        case .move(let d): Engine.move(d)
        case .grow(let d): Engine.grow(d)
        case .shrink(let d): Engine.shrink(d)
        case .zone(let n): Engine.snapToZone(n)
        case .maximize: Engine.toggleMaximize()
        case .centerStage: Engine.centerStage()
        case .undo: Engine.undo()
        case .restore: Engine.restore()
        case .fill: FillAssist.shared.openForFocusedScreen()
        case .nextLayout: Engine.cycleLayout()
        case .showLayout: Engine.showLayout()
        case .picker: ZonePicker.shared.toggle()
        case .editLayout: LayoutEditor.shared.isOpen ? LayoutEditor.shared.close() : LayoutEditor.shared.editCurrent()
        case .preset(let n): PresetUI.apply(number: n)
        }
    }
}

extension Action {
    /// A stable name, for saving custom shortcuts.
    var id: String {
        switch self {
        case .move(let d): "move.\(d)"
        case .grow(let d): "grow.\(d)"
        case .shrink(let d): "shrink.\(d)"
        case .zone(let n): "zone.\(n)"
        case .maximize: "maximize"
        case .centerStage: "center"
        case .undo: "undo"
        case .restore: "restore"
        case .fill: "fill"
        case .nextLayout: "next-layout"
        case .showLayout: "show-layout"
        case .picker: "picker"
        case .editLayout: "edit-layout"
        case .preset(let n): "preset.\(n)"
        }
    }

    var title: String {
        switch self {
        case .move(let d): "Move \(d)"
        case .grow(let d): "Grow \(d)"
        case .shrink(let d): "Shrink from the \(d)"
        case .zone(let n): "Zone \(n)"
        case .maximize: "Fill screen / restore"
        case .centerStage: "Center stage"
        case .undo: "Undo last move"
        case .restore: "Take out of zone (original size)"
        case .fill: "Fill the rest of this desktop"
        case .nextLayout: "Next layout for this desktop"
        case .showLayout: "Show layout"
        case .picker: "Zone picker"
        case .editLayout: "Edit this desktop's layout"
        case .preset(let n): "Preset \(n)"
        }
    }
}

struct Shortcut: Equatable {
    let keyCode: Int
    let modifiers: NSEvent.ModifierFlags

    init(keyCode: Int, modifiers: NSEvent.ModifierFlags) {
        self.keyCode = keyCode
        self.modifiers = modifiers.intersection([.command, .option, .control, .shift])
    }

    static func == (a: Shortcut, b: Shortcut) -> Bool { a.keyCode == b.keyCode && a.modifiers == b.modifiers }

    /// "123:1572864" — key code and modifier flags, for saving.
    var stored: String { "\(keyCode):\(modifiers.rawValue)" }

    init?(stored: String) {
        let parts = stored.split(separator: ":").compactMap { UInt(String($0)) }
        guard parts.count == 2 else { return nil }
        self.init(keyCode: Int(parts[0]), modifiers: NSEvent.ModifierFlags(rawValue: parts[1]))
    }

    var carbonModifiers: UInt32 {
        var m: UInt32 = 0
        if modifiers.contains(.command) { m |= UInt32(cmdKey) }
        if modifiers.contains(.option) { m |= UInt32(optionKey) }
        if modifiers.contains(.control) { m |= UInt32(controlKey) }
        if modifiers.contains(.shift) { m |= UInt32(shiftKey) }
        return m
    }

    var modifierSymbols: String {
        var s = ""
        if modifiers.contains(.control) { s += "⌃" }
        if modifiers.contains(.option) { s += "⌥" }
        if modifiers.contains(.shift) { s += "⇧" }
        if modifiers.contains(.command) { s += "⌘" }
        return s
    }

    var keyName: String { Self.name(of: keyCode) }

    var title: String { modifierSymbols + keyName }

    /// The key as a menu key equivalent ("" when a menu can't show it).
    var keyEquivalent: String {
        if let special = Self.menuKeys[keyCode] { return special }
        let name = keyName
        return name.count == 1 ? name.lowercased() : ""
    }

    static let digitKeys = [kVK_ANSI_1, kVK_ANSI_2, kVK_ANSI_3, kVK_ANSI_4, kVK_ANSI_5,
                            kVK_ANSI_6, kVK_ANSI_7, kVK_ANSI_8, kVK_ANSI_9]

    private static let menuKeys: [Int: String] = [
        kVK_LeftArrow: String(Character(UnicodeScalar(NSLeftArrowFunctionKey)!)),
        kVK_RightArrow: String(Character(UnicodeScalar(NSRightArrowFunctionKey)!)),
        kVK_UpArrow: String(Character(UnicodeScalar(NSUpArrowFunctionKey)!)),
        kVK_DownArrow: String(Character(UnicodeScalar(NSDownArrowFunctionKey)!)),
        kVK_Return: "\r", kVK_Space: " ", kVK_Tab: "\t",
    ]

    private static let specialNames: [Int: String] = {
        var map: [Int: String] = [
            kVK_LeftArrow: "←", kVK_RightArrow: "→", kVK_UpArrow: "↑", kVK_DownArrow: "↓",
            kVK_Return: "↩", kVK_ANSI_KeypadEnter: "⌤", kVK_Space: "Space", kVK_Tab: "⇥", kVK_Delete: "⌫",
            kVK_ForwardDelete: "⌦", kVK_Escape: "⎋", kVK_Home: "↖", kVK_End: "↘", kVK_PageUp: "⇞", kVK_PageDown: "⇟",
        ]
        let fKeys = [kVK_F1, kVK_F2, kVK_F3, kVK_F4, kVK_F5, kVK_F6, kVK_F7, kVK_F8, kVK_F9, kVK_F10,
                     kVK_F11, kVK_F12, kVK_F13, kVK_F14, kVK_F15, kVK_F16, kVK_F17, kVK_F18, kVK_F19, kVK_F20]
        for (i, k) in fKeys.enumerated() { map[k] = "F\(i + 1)" }
        return map
    }()

    static func isFunctionKey(_ keyCode: Int) -> Bool { specialNames[keyCode]?.hasPrefix("F") == true }

    /// The key's name on the current keyboard layout ("A", "/", "Ö"…).
    static func name(of keyCode: Int) -> String {
        if let special = specialNames[keyCode] { return special }
        guard let source = TISCopyCurrentKeyboardLayoutInputSource()?.takeRetainedValue(),
              let raw = TISGetInputSourceProperty(source, kTISPropertyUnicodeKeyLayoutData) else { return "#\(keyCode)" }
        let data = Unmanaged<CFData>.fromOpaque(raw).takeUnretainedValue() as Data
        var dead: UInt32 = 0
        var chars = [UniChar](repeating: 0, count: 4)
        var length = 0
        let status = data.withUnsafeBytes { buffer -> OSStatus in
            guard let layout = buffer.baseAddress?.assumingMemoryBound(to: UCKeyboardLayout.self) else { return -1 }
            return UCKeyTranslate(layout, UInt16(keyCode), UInt16(kUCKeyActionDisplay), 0, UInt32(LMGetKbdType()),
                                  OptionBits(kUCKeyTranslateNoDeadKeysBit), &dead, chars.count, &length, &chars)
        }
        guard status == noErr, length > 0 else { return "#\(keyCode)" }
        return String(utf16CodeUnits: chars, count: length).uppercased()
    }
}

/// The shortcuts. Everything defaults to ⌃⌥ so it stays clear of macOS's own ⌃-arrow Spaces shortcuts
/// and the Globe+⌃ tiling shortcuts; any of them can be changed (or turned off) in Settings.
enum Bindings {
    static let hyper: NSEvent.ModifierFlags = [.control, .option]

    static let defaults: [(Action, Shortcut)] = {
        var list: [(Action, Shortcut)] = []
        let arrows: [(Direction, Int)] = [(.left, kVK_LeftArrow), (.right, kVK_RightArrow), (.up, kVK_UpArrow), (.down, kVK_DownArrow)]
        for (d, key) in arrows {
            list.append((.move(d), Shortcut(keyCode: key, modifiers: hyper)))
            list.append((.grow(d), Shortcut(keyCode: key, modifiers: hyper.union(.shift))))
            list.append((.shrink(d), Shortcut(keyCode: key, modifiers: hyper.union([.shift, .command]))))
        }
        for (i, key) in Shortcut.digitKeys.enumerated() {
            list.append((.zone(i + 1), Shortcut(keyCode: key, modifiers: hyper)))
        }
        list.append((.maximize, Shortcut(keyCode: kVK_Return, modifiers: hyper)))
        list.append((.centerStage, Shortcut(keyCode: kVK_ANSI_C, modifiers: hyper)))
        list.append((.undo, Shortcut(keyCode: kVK_ANSI_Z, modifiers: hyper)))
        list.append((.restore, Shortcut(keyCode: kVK_Delete, modifiers: hyper)))
        list.append((.fill, Shortcut(keyCode: kVK_ANSI_F, modifiers: hyper)))
        list.append((.nextLayout, Shortcut(keyCode: kVK_ANSI_L, modifiers: hyper)))
        list.append((.picker, Shortcut(keyCode: kVK_Space, modifiers: hyper)))
        list.append((.showLayout, Shortcut(keyCode: kVK_ANSI_Slash, modifiers: hyper)))
        list.append((.editLayout, Shortcut(keyCode: kVK_ANSI_E, modifiers: hyper)))
        for (i, key) in Shortcut.digitKeys.enumerated() {
            list.append((.preset(i + 1), Shortcut(keyCode: key, modifiers: hyper.union(.shift))))
        }
        return list
    }()

    static var actions: [Action] { defaults.map(\.0) }

    /// Custom shortcuts by action id; "" means turned off.
    private static var custom: [String: String] {
        get { UserDefaults.standard.dictionary(forKey: "shortcuts") as? [String: String] ?? [:] }
        set { UserDefaults.standard.set(newValue, forKey: "shortcuts") }
    }

    static func defaultShortcut(for action: Action) -> Shortcut? {
        defaults.first { $0.0 == action }?.1
    }

    static func shortcut(for action: Action) -> Shortcut? {
        if let stored = custom[action.id] { return Shortcut(stored: stored) }
        return defaultShortcut(for: action)
    }

    static var isCustomized: Bool { !custom.isEmpty }

    /// Changes one shortcut (nil turns it off). Returns the action already using it, if any, and changes nothing.
    @MainActor
    @discardableResult
    static func set(_ shortcut: Shortcut?, for action: Action) -> Action? {
        if let shortcut, let other = actions.first(where: { $0 != action && self.shortcut(for: $0) == shortcut }) {
            return other
        }
        var map = custom
        map[action.id] = shortcut == defaultShortcut(for: action) ? nil : (shortcut?.stored ?? "")
        custom = map
        _ = registerAll()
        return nil
    }

    @MainActor
    static func resetAll() {
        custom = [:]
        _ = registerAll()
    }

    /// Lets go of every hotkey while you record a new one, so pressing it doesn't run it.
    @MainActor
    static func suspend() {
        for i in actions.indices { HotKeyCenter.shared.unregister(id: UInt32(i + 1)) }
    }

    /// Registers every binding; returns the shortcuts another app already owns.
    @MainActor
    static func registerAll() -> [String] {
        var failed: [String] = []
        for (i, action) in actions.enumerated() {
            let id = UInt32(i + 1)
            HotKeyCenter.shared.unregister(id: id)
            guard let shortcut = shortcut(for: action) else { continue }
            let ok = HotKeyCenter.shared.register(id: id, keyCode: UInt32(shortcut.keyCode), modifiers: shortcut.carbonModifiers) {
                MainActor.assumeIsolated { action.perform() }
            }
            if !ok { failed.append(shortcut.title) }
        }
        return failed
    }

    /// "⌃⌥ ← → ↑ ↓" for a group sharing modifiers, otherwise each shortcut in turn.
    static func groupTitle(_ group: [Action]) -> String {
        let shortcuts = group.compactMap { shortcut(for: $0) }
        guard !shortcuts.isEmpty else { return "off" }
        if shortcuts.count == group.count, Set(shortcuts.map(\.modifiers.rawValue)).count == 1 {
            let keys = shortcuts.map(\.keyName)
            if keys == (1...keys.count).map({ "\($0)" }) { return "\(shortcuts[0].modifierSymbols) 1…\(keys.count)" }
            return "\(shortcuts[0].modifierSymbols) " + keys.joined(separator: " ")
        }
        return shortcuts.map(\.title).joined(separator: "  ")
    }
}
