import AppKit
import ServiceManagement

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate {
    private var statusItem: NSStatusItem!
    private let menu = NSMenu()
    private var trustTimer: Timer?
    private var displayWork: DispatchWorkItem?

    func applicationDidFinishLaunching(_ notification: Notification) {
        buildMainMenu()
        trace("Wingman \(Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") ?? "?") started; accessibility \(Accessibility.isTrusted ? "granted" : "not granted"), SkyLight \(SkyLight.isAvailable ? "available" : "unavailable")")

        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        if let button = statusItem.button {
            let image = NSImage(systemSymbolName: "rectangle.split.3x1", accessibilityDescription: "Wingman")
            image?.isTemplate = true
            button.image = image
        }
        menu.delegate = self
        menu.autoenablesItems = false
        statusItem.menu = menu

        let failed = Bindings.registerAll()
        if !failed.isEmpty {
            NSApp.activate(ignoringOtherApps: true)
            let alert = NSAlert()
            alert.messageText = "Some shortcuts are unavailable"
            alert.informativeText = "Another app is already using \(failed.joined(separator: ", ")). Those Wingman shortcuts won't work until it lets them go."
            alert.runModal()
        }

        // Profiles: presets saved for a display arrangement apply when it connects. Displays settle in
        // stages, so wait for the notifications to stop.
        NotificationCenter.default.addObserver(forName: NSApplication.didChangeScreenParametersNotification, object: nil,
                                               queue: .main) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.displayWork?.cancel()
                let work = DispatchWorkItem { MainActor.assumeIsolated { Presets.shared.displaysChanged() } }
                self?.displayWork = work
                DispatchQueue.main.asyncAfter(deadline: .now() + 2, execute: work)
            }
        }

        if Accessibility.isTrusted {
            startServices()
        } else {
            askForAccessibility()
        }
    }

    // MARK: URL scheme

    /// `open -g wingman://move/right` · `grow/left` · `shrink/up` · `zone/2` · `maximize` · `center` · `undo`
    /// · `next-layout` · `show-layout` · `edit-layout` · `new-layout` · `capture-layout` · `layout/<id>`
    /// · `preset/<name or number>` · `save-preset` · `add-rule` (ids: see Layout.all). `-g` keeps the front app in front.
    func application(_ application: NSApplication, open urls: [URL]) {
        for url in urls where url.scheme == "wingman" {
            let arg = url.pathComponents.dropFirst().first ?? ""
            let dir: Direction? = ["left": .left, "right": .right, "up": .up, "down": .down][arg]
            switch url.host ?? "" {
            case "move": if let dir { Engine.move(dir) }
            case "grow": if let dir { Engine.grow(dir) }
            case "shrink": if let dir { Engine.shrink(dir) }
            case "zone": if let n = Int(arg) { Engine.snapToZone(n) }
            case "maximize": Engine.toggleMaximize()
            case "center": Engine.centerStage()
            case "undo": Engine.undo()
            case "next-layout": Engine.cycleLayout()
            case "show-layout": Engine.showLayout()
            case "picker": ZonePicker.shared.toggle()
            case "edit-layout": LayoutEditor.shared.editCurrent()
            case "new-layout": LayoutEditor.shared.newLayout()
            case "capture-layout": LayoutEditor.shared.captureArrangement()
            case "preset":
                let name = arg.removingPercentEncoding ?? arg
                if let n = Int(name), Presets.shared.named(name) == nil { PresetUI.apply(number: n) }
                else if let preset = Presets.shared.named(name) { Presets.shared.apply(preset) }
                else { trace("no preset named \(name)") }
            case "save-preset":
                let name = arg.removingPercentEncoding ?? arg
                if name.isEmpty { PresetUI.saveDesktop() } else { PresetUI.saveDesktop(named: name) }
            case "add-rule": AppRules.shared.addForFocusedWindow()
            case "layout":
                let screen = AXWindow.focused()?.frame.flatMap { NSScreen.best(for: $0) } ?? NSScreen.underMouse
                if let layout = Layout.byID(arg), let screen { Engine.setLayout(layout, on: screen) }
            default: trace("unknown URL \(url)")
            }
        }
    }

    // MARK: Accessibility onboarding

    private func askForAccessibility() {
        NSApp.activate(ignoringOtherApps: true)
        let alert = NSAlert()
        alert.messageText = "Wingman needs Accessibility access"
        alert.informativeText = "macOS only lets apps move and resize other apps' windows with Accessibility access. Turn on Wingman in Privacy & Security → Accessibility. Wingman starts working as soon as you do."
        alert.addButton(withTitle: "Open System Settings")
        alert.addButton(withTitle: "Later")
        if alert.runModal() == .alertFirstButtonReturn {
            Accessibility.requestTrust()
            Accessibility.openSettings()
        }
        trustTimer?.invalidate()
        trustTimer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] timer in
            MainActor.assumeIsolated {
                guard Accessibility.isTrusted else { return }
                timer.invalidate()
                self?.trustTimer = nil
                self?.startServices()
                Toast.show("Wingman is ready", subtitle: "⌃⌥← / ⌃⌥→ moves a window between zones")
            }
        }
    }

    private func startServices() {
        ArrivalWatcher.shared.start()
        EventTap.shared.start()
        MissionControlOverlay.shared.start()
    }

    // MARK: Menus

    private func buildMainMenu() {
        let main = NSMenu()
        let appItem = NSMenuItem()
        main.addItem(appItem)
        let appMenu = NSMenu()
        appMenu.addItem(withTitle: "Quit Wingman", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        appItem.submenu = appMenu
        NSApp.mainMenu = main
    }

    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        let trusted = Accessibility.isTrusted

        if !trusted {
            let grant = ActionMenuItem("Grant Accessibility Access…") { [weak self] in self?.askForAccessibility() }
            grant.image = NSImage(systemSymbolName: "exclamationmark.triangle.fill", accessibilityDescription: nil)
            menu.addItem(grant)
            menu.addItem(.separator())
        }

        // The screen the front window is on, or the one under the mouse.
        let screen = (trusted ? AXWindow.focused()?.frame.flatMap { NSScreen.best(for: $0) } : nil) ?? NSScreen.underMouse
        if let screen {
            let space = Spaces.current(on: screen)
            let header = NSMenuItem(title: [space.map { Settings.shared.name(of: $0) }, screen.localizedName].compactMap { $0 }.joined(separator: " — "),
                                    action: nil, keyEquivalent: "")
            header.isEnabled = false
            menu.addItem(header)
            menu.addItem(ActionMenuItem("Name This Desktop…") {
                DispatchQueue.main.async { MainActor.assumeIsolated { PresetUI.nameDesktop() } }
            })

            let layout = Settings.shared.layout(for: screen)
            menu.addItem(layoutMenuItem(current: layout, screen: screen))
            menu.addItem(snapMenuItem(layout: layout))
            menu.addItem(PresetUI.presetsMenuItem())
            menu.addItem(PresetUI.rulesMenuItem())
        }
        menu.addItem(shortcutsMenuItem())

        menu.addItem(.separator())
        let arrive = ActionMenuItem("Snap Windows Moved to a Desktop") { Settings.shared.snapOnArrival.toggle() }
        arrive.state = Settings.shared.snapOnArrival ? .on : .off
        arrive.toolTip = "When you move a window to another desktop (Mission Control, dragging, ⌃← / ⌃→), place it in the first free zone of that desktop's layout."
        arrive.isEnabled = SkyLight.isAvailable
        menu.addItem(arrive)
        let swap = ActionMenuItem("Swap Windows When Snapping onto One") { Settings.shared.swapOnSnap.toggle() }
        swap.state = Settings.shared.swapOnSnap ? .on : .off
        menu.addItem(swap)
        let drag = ActionMenuItem("Shift-Drag Windows into Zones") { Settings.shared.dragSnap.toggle() }
        drag.state = Settings.shared.dragSnap ? .on : .off
        drag.toolTip = "Hold ⇧ while dragging a window to see the zones and drop it into one. Add ⌥ to span zones."
        menu.addItem(drag)
        let mc = ActionMenuItem("Show Zones in Mission Control") { Settings.shared.missionControlZones.toggle() }
        mc.state = Settings.shared.missionControlZones ? .on : .off
        mc.isEnabled = SkyLight.isAvailable
        menu.addItem(mc)
        menu.addItem(gapMenuItem())

        menu.addItem(.separator())
        let login = ActionMenuItem("Launch at Login") { Self.toggleLaunchAtLogin() }
        login.state = SMAppService.mainApp.status == .enabled ? .on : .off
        menu.addItem(login)
        menu.addItem(ActionMenuItem("About Wingman") {
            NSApp.activate(ignoringOtherApps: true)
            NSApp.orderFrontStandardAboutPanel(nil)
        })
        menu.addItem(ActionMenuItem("Quit Wingman", key: "q", modifiers: .command) { NSApp.terminate(nil) })
    }

    private func layoutMenuItem(current: Layout, screen: NSScreen) -> NSMenuItem {
        let item = NSMenuItem(title: "Layout: \(current.name)", action: nil, keyEquivalent: "")
        item.image = NSImage(systemSymbolName: current.symbol, accessibilityDescription: nil)
        let sub = NSMenu()
        let custom = LayoutStore.shared.custom
        for layout in Layout.all {
            if layout.id == custom.first?.id { sub.addItem(.separator()) }
            let entry = ActionMenuItem(layout.name) { Engine.setLayout(layout, on: screen) }
            entry.image = NSImage(systemSymbolName: layout.symbol, accessibilityDescription: nil)
            entry.state = layout == current ? .on : .off
            sub.addItem(entry)
        }
        sub.addItem(.separator())
        let editTitle = LayoutStore.shared.isCustom(current) ? "Edit “\(current.name)”…" : "Customize “\(current.name)”…"
        sub.addItem(menuItem(editTitle, .editLayout))
        sub.addItem(ActionMenuItem("New Layout…") { LayoutEditor.shared.newLayout() })
        sub.addItem(ActionMenuItem("New Layout from Window Positions…") { LayoutEditor.shared.captureArrangement() })
        sub.addItem(.separator())
        sub.addItem(menuItem("Next Layout", .nextLayout))
        sub.addItem(menuItem("Show Layout", .showLayout))
        item.submenu = sub
        return item
    }

    private func snapMenuItem(layout: Layout) -> NSMenuItem {
        let item = NSMenuItem(title: "Snap Front Window", action: nil, keyEquivalent: "")
        item.image = NSImage(systemSymbolName: "macwindow", accessibilityDescription: nil)
        let sub = NSMenu()
        sub.addItem(menuItem("Zone Picker…", .picker))
        sub.addItem(.separator())
        for (i, zone) in layout.zones.enumerated() {
            sub.addItem(menuItem("\(i + 1)  \(zone.name)", .zone(i + 1)))
        }
        sub.addItem(.separator())
        sub.addItem(menuItem("Fill Screen", .maximize))
        sub.addItem(menuItem("Center Stage", .centerStage))
        sub.addItem(menuItem("Undo Last Move", .undo))
        item.submenu = sub
        return item
    }

    private func shortcutsMenuItem() -> NSMenuItem {
        let item = NSMenuItem(title: "Keyboard Shortcuts", action: nil, keyEquivalent: "")
        item.image = NSImage(systemSymbolName: "keyboard", accessibilityDescription: nil)
        let sub = NSMenu()
        let rows: [(String, String)] = [
            ("Zone picker", "⌃⌥Space"),
            ("Move to the next zone", "⌃⌥ ← → ↑ ↓"),
            ("Grow into the next zone", "⌃⌥⇧ ← → ↑ ↓"),
            ("Shrink from that side", "⌃⌥⇧⌘ ← → ↑ ↓"),
            ("Snap to zone 1–9", "⌃⌥ 1…9"),
            ("Fill screen / restore", "⌃⌥↩"),
            ("Center stage", "⌃⌥C"),
            ("Undo last move", "⌃⌥Z"),
            ("Next layout for this desktop", "⌃⌥L"),
            ("Show layout", "⌃⌥/"),
            ("Edit this desktop's layout", "⌃⌥E"),
            ("Apply preset 1–9", "⌃⌥⇧ 1…9"),
            ("Drop into a zone while dragging", "hold ⇧ (⌥ spans)"),
            ("Split a zone in half while dragging", "pause over it"),
        ]
        for (title, keys) in rows {
            let row = NSMenuItem(title: "", action: nil, keyEquivalent: "")
            row.attributedTitle = Self.shortcutRow(title, keys)
            row.isEnabled = false
            sub.addItem(row)
        }
        item.submenu = sub
        return item
    }

    private static func shortcutRow(_ title: String, _ keys: String) -> NSAttributedString {
        let style = NSMutableParagraphStyle()
        style.tabStops = [NSTextTab(textAlignment: .right, location: 330)]
        let s = NSMutableAttributedString(string: "\(title)\t\(keys)", attributes: [
            .font: NSFont.menuFont(ofSize: 0), .foregroundColor: NSColor.labelColor, .paragraphStyle: style,
        ])
        s.addAttribute(.foregroundColor, value: NSColor.secondaryLabelColor,
                       range: NSRange(location: title.utf16.count + 1, length: keys.utf16.count))
        return s
    }

    private func gapMenuItem() -> NSMenuItem {
        let item = NSMenuItem(title: "Gaps", action: nil, keyEquivalent: "")
        let sub = NSMenu()
        for g: CGFloat in [0, 4, 8, 12, 16, 24] {
            let entry = ActionMenuItem(g == 0 ? "None" : "\(Int(g)) pt") { Settings.shared.gap = g }
            entry.state = Settings.shared.gap == g ? .on : .off
            sub.addItem(entry)
        }
        item.submenu = sub
        return item
    }

    private func menuItem(_ title: String, _ action: Action) -> NSMenuItem {
        let shortcut = Bindings.shortcut(for: action)
        let item = ActionMenuItem(title, key: shortcut?.keyEquivalent ?? "", modifiers: shortcut?.modifiers ?? []) {
            // Let the menu close so the front window is focused again.
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) { MainActor.assumeIsolated { action.perform() } }
        }
        return item
    }

    private static func toggleLaunchAtLogin() {
        do {
            if SMAppService.mainApp.status == .enabled {
                try SMAppService.mainApp.unregister()
            } else {
                try SMAppService.mainApp.register()
            }
        } catch {
            NSApp.activate(ignoringOtherApps: true)
            NSAlert(error: error).runModal()
        }
    }
}
