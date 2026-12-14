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
        case .nextLayout: Engine.cycleLayout()
        case .showLayout: Engine.showLayout()
        case .picker: ZonePicker.shared.toggle()
        case .editLayout: LayoutEditor.shared.isOpen ? LayoutEditor.shared.close() : LayoutEditor.shared.editCurrent()
        case .preset(let n): PresetUI.apply(number: n)
        }
    }
}

struct Shortcut {
    let keyCode: Int
    let modifiers: NSEvent.ModifierFlags

    var carbonModifiers: UInt32 {
        var m: UInt32 = 0
        if modifiers.contains(.command) { m |= UInt32(cmdKey) }
        if modifiers.contains(.option) { m |= UInt32(optionKey) }
        if modifiers.contains(.control) { m |= UInt32(controlKey) }
        if modifiers.contains(.shift) { m |= UInt32(shiftKey) }
        return m
    }

    /// The key as a menu key equivalent.
    var keyEquivalent: String {
        switch keyCode {
        case kVK_LeftArrow: String(Character(UnicodeScalar(NSLeftArrowFunctionKey)!))
        case kVK_RightArrow: String(Character(UnicodeScalar(NSRightArrowFunctionKey)!))
        case kVK_UpArrow: String(Character(UnicodeScalar(NSUpArrowFunctionKey)!))
        case kVK_DownArrow: String(Character(UnicodeScalar(NSDownArrowFunctionKey)!))
        case kVK_Return: "\r"
        case kVK_Space: " "
        default: Shortcut.characters[keyCode] ?? ""
        }
    }

    var title: String {
        var s = ""
        if modifiers.contains(.control) { s += "⌃" }
        if modifiers.contains(.option) { s += "⌥" }
        if modifiers.contains(.shift) { s += "⇧" }
        if modifiers.contains(.command) { s += "⌘" }
        switch keyCode {
        case kVK_LeftArrow: s += "←"
        case kVK_RightArrow: s += "→"
        case kVK_UpArrow: s += "↑"
        case kVK_DownArrow: s += "↓"
        case kVK_Return: s += "↩"
        case kVK_Space: s += "Space"
        default: s += (Shortcut.characters[keyCode] ?? "?").uppercased()
        }
        return s
    }

    static let digitKeys = [kVK_ANSI_1, kVK_ANSI_2, kVK_ANSI_3, kVK_ANSI_4, kVK_ANSI_5,
                            kVK_ANSI_6, kVK_ANSI_7, kVK_ANSI_8, kVK_ANSI_9]
    private static let characters: [Int: String] = {
        var map: [Int: String] = [kVK_ANSI_C: "c", kVK_ANSI_Z: "z", kVK_ANSI_L: "l", kVK_ANSI_Slash: "/", kVK_ANSI_E: "e"]
        for (i, k) in digitKeys.enumerated() { map[k] = "\(i + 1)" }
        return map
    }()
}

/// The default bindings. Everything is on ⌃⌥ so it stays clear of macOS's own ⌃-arrow Spaces
/// shortcuts and the Globe+⌃ tiling shortcuts.
enum Bindings {
    static let hyper: NSEvent.ModifierFlags = [.control, .option]

    static let all: [(Action, Shortcut)] = {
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
        list.append((.nextLayout, Shortcut(keyCode: kVK_ANSI_L, modifiers: hyper)))
        list.append((.picker, Shortcut(keyCode: kVK_Space, modifiers: hyper)))
        list.append((.showLayout, Shortcut(keyCode: kVK_ANSI_Slash, modifiers: hyper)))
        list.append((.editLayout, Shortcut(keyCode: kVK_ANSI_E, modifiers: hyper)))
        for (i, key) in Shortcut.digitKeys.enumerated() {
            list.append((.preset(i + 1), Shortcut(keyCode: key, modifiers: hyper.union(.shift))))
        }
        return list
    }()

    static func shortcut(for action: Action) -> Shortcut? {
        all.first { $0.0 == action }?.1
    }

    /// Registers every binding; returns the shortcuts another app already owns.
    @MainActor
    static func registerAll() -> [String] {
        var failed: [String] = []
        for (i, (action, shortcut)) in all.enumerated() {
            let ok = HotKeyCenter.shared.register(id: UInt32(i + 1), keyCode: UInt32(shortcut.keyCode),
                                                  modifiers: shortcut.carbonModifiers) {
                MainActor.assumeIsolated { action.perform() }
            }
            if !ok { failed.append(shortcut.title) }
        }
        return failed
    }
}
