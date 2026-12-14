import AppKit

/// Dialogs and menus for presets, app rules and desktop names.
@MainActor
enum PresetUI {
    private static var targetScreen: NSScreen? {
        Engine.focusedTarget(beepIfMissing: false)?.screen ?? NSScreen.underMouse ?? NSScreen.main
    }

    /// Applies preset `n` (1-based, in menu order).
    static func apply(number n: Int, on screen: NSScreen? = nil) {
        let all = Presets.shared.all
        guard all.indices.contains(n - 1) else {
            Toast.show("No preset \(n)", subtitle: "Save one with Presets → Save This Desktop as Preset…")
            return
        }
        Presets.shared.apply(all[n - 1], on: screen)
    }

    // MARK: Saving a preset

    static func saveDesktop() {
        guard let screen = targetScreen else { return }
        let space = Spaces.current(on: screen)
        let suggested = space.flatMap { Settings.shared.customName(of: $0) } ?? Settings.shared.layout(for: screen).name
            .components(separatedBy: "  ").first ?? "Preset"

        let name = NSTextField(string: suggested)
        name.placeholderString = "Preset name"
        name.frame = CGRect(x: 0, y: 0, width: 300, height: 24)
        let launch = NSButton(checkboxWithTitle: "Open apps that aren’t running", target: nil, action: nil)
        launch.state = .on
        let minimize = NSButton(checkboxWithTitle: "Minimize other windows on this desktop", target: nil, action: nil)
        let auto = NSButton(checkboxWithTitle: "Apply automatically when these displays connect", target: nil, action: nil)
        let stack = NSStackView(views: [name, launch, minimize, auto])
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 8
        stack.frame = CGRect(x: 0, y: 0, width: 320, height: 110)

        let alert = NSAlert()
        alert.messageText = "Save This Desktop as a Preset"
        alert.informativeText = "Remembers the layout and which app is in each zone. Applying it puts those apps’ windows back, on whichever desktop you’re on. A preset with the same name is replaced."
        alert.accessoryView = stack
        alert.addButton(withTitle: "Save")
        alert.addButton(withTitle: "Cancel")
        alert.window.initialFirstResponder = name
        guard run(alert) == .alertFirstButtonReturn else { return }

        let title = name.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !title.isEmpty else { return NSSound.beep() }
        guard let preset = Presets.shared.capture(name: title, on: screen, launchMissing: launch.state == .on,
                                                  minimizeOthers: minimize.state == .on, autoApply: auto.state == .on) else {
            Toast.show("No windows in zones", subtitle: "Snap some windows into this desktop’s zones first.")
            return
        }
        Presets.shared.upsert(preset)
        let n = (Presets.shared.all.firstIndex { $0.id == preset.id } ?? 0) + 1
        Toast.show("Saved “\(title)”", subtitle: "\(preset.slots.count) app\(preset.slots.count == 1 ? "" : "s")"
            + (n <= 9 ? Bindings.shortcut(for: .preset(n)).map { " · \($0.title) applies it" } ?? "" : ""))
        trace("saved preset '\(title)' with \(preset.slots.count) slots")
    }

    /// Saves without asking (from a `wingman://save-preset/<name>` link): opens missing apps, minimizes nothing.
    static func saveDesktop(named title: String) {
        guard let screen = targetScreen,
              let preset = Presets.shared.capture(name: title, on: screen, launchMissing: true, minimizeOthers: false, autoApply: false)
        else { return NSSound.beep() }
        Presets.shared.upsert(preset)
        Toast.show("Saved “\(title)”", subtitle: "\(preset.slots.count) app\(preset.slots.count == 1 ? "" : "s")")
        trace("saved preset '\(title)' with \(preset.slots.count) slots")
    }

    static func delete(_ preset: Preset) {
        let alert = NSAlert()
        alert.messageText = "Delete the preset “\(preset.name)”?"
        alert.informativeText = "This can’t be undone. Its layout stays."
        alert.addButton(withTitle: "Delete")
        alert.addButton(withTitle: "Cancel")
        alert.buttons[0].hasDestructiveAction = true
        if run(alert) == .alertFirstButtonReturn { Presets.shared.delete(preset) }
    }

    // MARK: Desktop names

    static func nameDesktop() {
        guard let screen = targetScreen, let space = Spaces.current(on: screen) else { return NSSound.beep() }
        let field = NSTextField(string: Settings.shared.customName(of: space) ?? "")
        field.placeholderString = space.displayName
        field.frame = CGRect(x: 0, y: 0, width: 260, height: 24)
        let alert = NSAlert()
        alert.messageText = "Name \(space.displayName)"
        alert.informativeText = "Shown in the zone picker, in Mission Control and in this menu. Leave it empty for “\(space.displayName)”."
        alert.accessoryView = field
        alert.addButton(withTitle: "Rename")
        alert.addButton(withTitle: "Cancel")
        alert.window.initialFirstResponder = field
        guard run(alert) == .alertFirstButtonReturn else { return }
        Settings.shared.setName(field.stringValue, of: space)
    }

    /// Runs an alert in front, then gives the focus back to the app that had it.
    private static func run(_ alert: NSAlert) -> NSApplication.ModalResponse {
        let previous = NSWorkspace.shared.frontmostApplication
        NSApp.activate(ignoringOtherApps: true)
        let response = alert.runModal()
        if let previous, previous != NSRunningApplication.current { previous.activate() }
        return response
    }

    // MARK: Menus

    static func presetsMenuItem() -> NSMenuItem {
        let item = NSMenuItem(title: "Presets", action: nil, keyEquivalent: "")
        item.image = NSImage(systemSymbolName: "square.stack.3d.up", accessibilityDescription: nil)
        let sub = NSMenu()
        sub.autoenablesItems = false
        let all = Presets.shared.all
        if all.isEmpty {
            let empty = NSMenuItem(title: "No presets yet", action: nil, keyEquivalent: "")
            empty.isEnabled = false
            sub.addItem(empty)
        }
        for (i, preset) in all.enumerated() {
            let apply = ActionMenuItem(preset.name) {
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) { MainActor.assumeIsolated { Presets.shared.apply(preset) } }
            }
            apply.image = NSImage(systemSymbolName: preset.layout.symbol, accessibilityDescription: nil)
            var notes = ["\(preset.slots.count) app\(preset.slots.count == 1 ? "" : "s") in \(preset.layout.name)"]
            if preset.launchMissing { notes.append("opens missing apps") }
            if preset.minimizeOthers { notes.append("minimizes others") }
            if preset.autoApply { notes.append("applies when these displays connect") }
            if i < 9, let key = Bindings.shortcut(for: .preset(i + 1)) { notes.append(key.title) }
            apply.toolTip = notes.joined(separator: " · ") + ". Hold ⌥ to delete."
            sub.addItem(apply)
            // Shown instead while ⌥ is held.
            let remove = ActionMenuItem("Delete “\(preset.name)”…", modifiers: .option) {
                DispatchQueue.main.async { MainActor.assumeIsolated { delete(preset) } }
            }
            remove.isAlternate = true
            sub.addItem(remove)
        }
        sub.addItem(.separator())
        sub.addItem(ActionMenuItem("Save This Desktop as Preset…") {
            DispatchQueue.main.async { MainActor.assumeIsolated { saveDesktop() } }
        })
        item.submenu = sub
        return item
    }

    static func rulesMenuItem() -> NSMenuItem {
        let item = NSMenuItem(title: "App Rules", action: nil, keyEquivalent: "")
        item.image = NSImage(systemSymbolName: "pin", accessibilityDescription: nil)
        let sub = NSMenu()
        sub.autoenablesItems = false
        let front = NSWorkspace.shared.frontmostApplication
        let frontName = front?.localizedName ?? "the Front App"
        let add = ActionMenuItem("Always Put \(frontName) in Its Current Zone") {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) { MainActor.assumeIsolated { AppRules.shared.addForFocusedWindow() } }
        }
        add.toolTip = "New \(frontName) windows, and \(frontName) windows you move to another desktop, go into the zone its front window is in now."
        add.isEnabled = front != nil && front != NSRunningApplication.current
        sub.addItem(add)
        let rules = AppRules.shared.all
        if !rules.isEmpty { sub.addItem(.separator()) }
        for rule in rules.sorted(by: { $0.appName < $1.appName }) {
            let row = NSMenuItem(title: AppRules.shared.describe(rule), action: nil, keyEquivalent: "")
            if let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: rule.bundleID) {
                let icon = NSWorkspace.shared.icon(forFile: url.path)
                icon.size = CGSize(width: 16, height: 16)
                row.image = icon
            }
            row.isEnabled = false
            row.toolTip = "Hold ⌥ to remove."
            sub.addItem(row)
            let remove = ActionMenuItem("Remove Rule for \(rule.appName)", modifiers: .option) { AppRules.shared.remove(rule) }
            remove.isAlternate = true
            sub.addItem(remove)
        }
        item.submenu = sub
        return item
    }
}
