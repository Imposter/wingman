import AppKit
import ServiceManagement
import SwiftUI

/// The Settings window: General, Shortcuts, Layouts, Presets and App Rules.
@MainActor
final class SettingsWindow: NSObject, NSWindowDelegate {
    static let shared = SettingsWindow()
    private var window: NSWindow?
    private var tabs: NSTabViewController?
    private let model = SettingsModel()

    func show(tab: SettingsTab = .general) {
        model.reload()
        if window == nil {
            let controller = NSTabViewController()
            controller.tabStyle = .toolbar
            let pages: [(String, String, AnyView)] = [
                ("General", "gearshape", AnyView(GeneralTab(m: model.general))),
                ("Appearance", "paintpalette", AnyView(AppearanceTab(m: model.appearance))),
                ("Shortcuts", "keyboard", AnyView(ShortcutsTab(model: model))),
                ("Layouts", "rectangle.split.3x1", AnyView(LayoutsTab(model: model))),
                ("Presets", "square.stack.3d.up", AnyView(PresetsTab(model: model))),
                ("App Rules", "pin", AnyView(RulesTab(model: model))),
            ]
            for (title, symbol, view) in pages {
                let host = NSHostingController(rootView: view.padding(16).frame(width: 640, height: 500))
                host.sizingOptions = []
                host.preferredContentSize = CGSize(width: 640, height: 500)
                host.title = title
                let item = NSTabViewItem(viewController: host)
                item.label = title
                item.image = NSImage(systemSymbolName: symbol, accessibilityDescription: title)
                controller.addTabViewItem(item)
            }
            let w = NSWindow(contentViewController: controller)
            w.styleMask = [.titled, .closable, .miniaturizable]
            w.toolbarStyle = .preference
            w.setContentSize(CGSize(width: 640, height: 500))
            w.isReleasedWhenClosed = false
            w.delegate = self
            w.center()
            window = w
            tabs = controller
        }
        tabs?.selectedTabViewItemIndex = SettingsTab.allCases.firstIndex(of: tab) ?? 0
        NSApp.activate(ignoringOtherApps: true)
        window?.makeKeyAndOrderFront(nil)
    }

    /// Coming back from System Settings: pick up permission and tiling changes.
    func windowDidBecomeKey(_ notification: Notification) {
        model.general.macTiling = MacTiling.conflicting
        model.general.screenRecordingAllowed = Thumbnails.isAllowed
    }

    func windowWillClose(_ notification: Notification) {
        model.stopRecording()
    }
}

enum SettingsTab: CaseIterable { case general, appearance, shortcuts, layouts, presets, rules }

/// Copies of the stores' contents for SwiftUI, refreshed after every change.
@MainActor
final class SettingsModel: ObservableObject {
    @Published var layouts: [Layout] = []
    @Published var presets: [Preset] = []
    @Published var rules: [AppRule] = []
    @Published var shortcutVersion = 0
    @Published var recording: Action?
    @Published var message: String?
    let general = GeneralModel()
    let appearance = AppearanceModel()
    private var monitor: Any?

    func reload() {
        layouts = Layout.all
        presets = Presets.shared.all
        rules = AppRules.shared.all
        shortcutVersion += 1
        general.macTiling = MacTiling.conflicting
        general.screenRecordingAllowed = Thumbnails.isAllowed
    }

    // MARK: Recording shortcuts

    func startRecording(_ action: Action) {
        stopRecording()
        recording = action
        message = nil
        Bindings.suspend()
        monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            MainActor.assumeIsolated { self?.record(event) }
            return nil
        }
    }

    func stopRecording() {
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
        if recording != nil {
            recording = nil
            _ = Bindings.registerAll()
        }
    }

    private func record(_ event: NSEvent) {
        guard let action = recording else { return }
        let keyCode = Int(event.keyCode)
        let mods = event.modifierFlags.intersection([.command, .option, .control, .shift])
        switch keyCode {
        case 53 where mods.isEmpty: // Esc cancels
            stopRecording()
            return
        case 51 where mods.isEmpty, 117 where mods.isEmpty: // ⌫ / ⌦ turns the shortcut off
            finish(action, nil)
            return
        default: break
        }
        // A global shortcut needs ⌃, ⌥ or ⌘, or a function key; ⇧ alone would steal typing.
        guard !mods.intersection([.command, .option, .control]).isEmpty || Shortcut.isFunctionKey(keyCode) else {
            message = "Use at least one of ⌃ ⌥ ⌘, or a function key."
            NSSound.beep()
            return
        }
        finish(action, Shortcut(keyCode: keyCode, modifiers: mods))
    }

    private func finish(_ action: Action, _ shortcut: Shortcut?) {
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
        recording = nil
        if let other = Bindings.set(shortcut, for: action) {
            message = "\(shortcut?.title ?? "") is already used by “\(other.title)”."
            NSSound.beep()
            _ = Bindings.registerAll()
        } else {
            message = nil
        }
        shortcutVersion += 1
    }
}

// MARK: - Views

/// The General tab's values. (Plain observable state: SwiftUI's @State needs a compiler plugin that the
/// Command Line Tools don't ship.)
@MainActor
final class GeneralModel: ObservableObject {
    @Published var snapOnArrival = Settings.shared.snapOnArrival
    @Published var swap = Settings.shared.swapOnSnap
    @Published var dragSnap = Settings.shared.dragSnap
    @Published var dragActivation = Settings.shared.dragActivation
    @Published var macTiling = MacTiling.conflicting
    @Published var restoreOnDragOut = Settings.shared.restoreOnDragOut
    @Published var fillAssist = Settings.shared.fillAssist
    @Published var fillThumbnails = Settings.shared.fillAssistThumbnails
    @Published var screenRecordingAllowed = Thumbnails.isAllowed
    @Published var mcZones = Settings.shared.missionControlZones
    @Published var gap = Double(Settings.shared.gap)
    @Published var launchAtLogin = SMAppService.mainApp.status == .enabled
    @Published var loginError: String?
}

private struct GeneralTab: View {
    @ObservedObject var m: GeneralModel

    var body: some View {
        Form {
            Section("Snapping") {
                Toggle("Drag windows into zones", isOn: $m.dragSnap)
                    .onChange(of: m.dragSnap) { _, v in Settings.shared.dragSnap = v }
                Picker("Show zones while dragging", selection: $m.dragActivation) {
                    ForEach(Settings.DragActivation.allCases, id: \.self) { Text($0.title).tag($0) }
                }
                .disabled(!m.dragSnap)
                .onChange(of: m.dragActivation) { _, v in
                    Settings.shared.dragActivation = v
                    m.macTiling = MacTiling.conflicting
                }
                if m.dragSnap, m.dragActivation == .always, !m.macTiling.isEmpty {
                    VStack(alignment: .leading, spacing: 6) {
                        Label("macOS tiles windows on the same drags", systemImage: "exclamationmark.triangle.fill")
                            .foregroundStyle(.orange)
                        Text("Turn off “\(m.macTiling.joined(separator: "” and “"))” in Desktop & Dock → Windows, or macOS and Wingman will both react when you drag a window to the edge or the top of the screen.")
                            .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                        HStack {
                            Button("Open Desktop & Dock Settings…") { MacTiling.openSettings() }
                            Button("Check Again") { m.macTiling = MacTiling.conflicting }
                        }
                    }
                }
                Toggle("Restore a window's size when you drop it outside the zones", isOn: $m.restoreOnDragOut)
                    .onChange(of: m.restoreOnDragOut) { _, v in Settings.shared.restoreOnDragOut = v }
                Toggle("Swap windows when snapping onto one", isOn: $m.swap)
                    .onChange(of: m.swap) { _, v in Settings.shared.swapOnSnap = v }
                LabeledContent("Gaps") {
                    HStack {
                        Slider(value: $m.gap, in: 0...32, step: 2).frame(width: 220)
                        Text("\(Int(m.gap)) pt").monospacedDigit().frame(width: 44, alignment: .trailing)
                    }
                }
                .onChange(of: m.gap) { _, v in Settings.shared.gap = CGFloat(v) }
            }
            Section("Fill the rest") {
                Picker("Offer this desktop's other windows", selection: $m.fillAssist) {
                    ForEach(FillAssist.Mode.allCases, id: \.self) { Text($0.title).tag($0) }
                }
                .onChange(of: m.fillAssist) { _, v in Settings.shared.fillAssist = v }
                Toggle("Show window pictures instead of app icons", isOn: $m.fillThumbnails)
                    .onChange(of: m.fillThumbnails) { _, v in
                        Settings.shared.fillAssistThumbnails = v
                        if v, !Thumbnails.isAllowed { Thumbnails.requestAccess() }
                        m.screenRecordingAllowed = Thumbnails.isAllowed
                    }
                if m.fillThumbnails && !m.screenRecordingAllowed {
                    Text("Needs Screen Recording: allow Wingman in System Settings → Privacy & Security → Screen & System Audio Recording. macOS asks you to confirm it again each month.")
                        .font(.caption).foregroundStyle(.secondary)
                }
            }
            Section("Desktops") {
                Toggle("Snap windows moved to a desktop into a zone", isOn: $m.snapOnArrival)
                    .onChange(of: m.snapOnArrival) { _, v in Settings.shared.snapOnArrival = v }
                    .disabled(!SkyLight.isAvailable)
                Toggle("Show zones in Mission Control", isOn: $m.mcZones)
                    .onChange(of: m.mcZones) { _, v in Settings.shared.missionControlZones = v }
                    .disabled(!SkyLight.isAvailable)
            }
            Section("Startup") {
                Toggle("Launch at login", isOn: $m.launchAtLogin)
                    .onChange(of: m.launchAtLogin) { _, v in
                        do {
                            if v { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
                            m.loginError = nil
                        } catch {
                            m.loginError = error.localizedDescription
                            m.launchAtLogin = SMAppService.mainApp.status == .enabled
                        }
                    }
                if let loginError = m.loginError { Text(loginError).foregroundStyle(.red).font(.caption) }
            }
        }
        .formStyle(.grouped)
    }
}

private struct ShortcutsTab: View {
    @ObservedObject var model: SettingsModel

    private var groups: [(String, [Action])] {
        let d: [Direction] = [.left, .right, .up, .down]
        return [
            ("Moving windows", d.map { .move($0) } + d.map { .grow($0) } + d.map { .shrink($0) }
                + [.maximize, .centerStage, .undo, .restore]),
            ("Zones", (1...9).map { .zone($0) }),
            ("Layouts", [.picker, .fill, .nextLayout, .showLayout, .editLayout]),
            ("Presets", (1...9).map { .preset($0) }),
        ]
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Form {
                ForEach(groups, id: \.0) { title, actions in
                    Section(title) {
                        ForEach(actions, id: \.id) { action in
                            LabeledContent(label(action)) { recorder(action) }
                        }
                    }
                }
            }
            .formStyle(.grouped)
            HStack {
                if let message = model.message { Text(message).foregroundStyle(.secondary).font(.callout) }
                Spacer()
                Button("Restore Defaults") {
                    Bindings.resetAll()
                    model.shortcutVersion += 1
                }
                .disabled(!Bindings.isCustomized)
            }
        }
        .id(model.shortcutVersion)
    }

    private func label(_ action: Action) -> String {
        if case .preset(let n) = action, model.presets.indices.contains(n - 1) {
            return "Preset \(n): \(model.presets[n - 1].name)"
        }
        return action.title
    }

    @ViewBuilder private func recorder(_ action: Action) -> some View {
        let recording = model.recording == action
        Button {
            recording ? model.stopRecording() : model.startRecording(action)
        } label: {
            Text(recording ? "Type a shortcut…" : (Bindings.shortcut(for: action)?.title ?? "None"))
                .monospaced()
                .frame(minWidth: 110)
                .foregroundStyle(recording ? Color.accentColor : (Bindings.shortcut(for: action) == nil ? .secondary : .primary))
        }
        .help("Click, then type a new shortcut. ⌫ turns it off, Esc cancels.")
    }
}

private struct LayoutsTab: View {
    @ObservedObject var model: SettingsModel

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            List {
                ForEach(model.layouts, id: \.id) { layout in
                    HStack {
                        Image(systemName: layout.symbol).frame(width: 22)
                        VStack(alignment: .leading) {
                            Text(layout.name)
                            Text("\(layout.zones.count) zones · \(LayoutStore.shared.isCustom(layout) ? "yours" : "built in")")
                                .font(.caption).foregroundStyle(.secondary)
                        }
                        Spacer()
                        Button(LayoutStore.shared.isCustom(layout) ? "Edit…" : "Customize…") {
                            LayoutEditor.shared.edit(layout)
                        }
                        if LayoutStore.shared.isCustom(layout) {
                            Button(role: .destructive) {
                                LayoutStore.shared.delete(layout)
                                model.reload()
                            } label: { Image(systemName: "trash") }
                            .help("Delete this layout")
                        }
                    }
                    .padding(.vertical, 2)
                }
            }
            HStack {
                Text("Layouts open in the editor over the screen under the pointer.").font(.callout).foregroundStyle(.secondary)
                Spacer()
                Button("New Layout…") { LayoutEditor.shared.newLayout() }
                Button("From Window Positions…") { LayoutEditor.shared.captureArrangement() }
            }
        }
    }
}

private struct PresetsTab: View {
    @ObservedObject var model: SettingsModel

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if model.presets.isEmpty {
                Spacer()
                Text("No presets yet. Arrange a desktop, then save it as a preset.")
                    .foregroundStyle(.secondary).frame(maxWidth: .infinity)
                Spacer()
            } else {
                List {
                    ForEach(model.presets.indices, id: \.self) { i in
                        PresetRow(number: i + 1, preset: $model.presets[i], model: model)
                    }
                }
            }
            HStack {
                Text("A preset puts each app’s windows back in their zones, on whichever desktop you’re on.")
                    .font(.callout).foregroundStyle(.secondary)
                Spacer()
                Button("Save This Desktop…") {
                    PresetUI.saveDesktop()
                    model.reload()
                }
            }
        }
    }
}

private struct PresetRow: View {
    let number: Int
    @Binding var preset: Preset
    @ObservedObject var model: SettingsModel

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text(number <= 9 ? (Bindings.shortcut(for: .preset(number))?.title ?? "—") : "—")
                    .monospaced().foregroundStyle(.secondary).frame(width: 64, alignment: .leading)
                TextField("Name", text: $preset.name)
                    .textFieldStyle(.roundedBorder)
                    .frame(maxWidth: 220)
                    .onSubmit { save() }
                Spacer()
                Button("Apply") { Presets.shared.apply(preset) }
                Button(role: .destructive) {
                    Presets.shared.delete(preset)
                    model.reload()
                } label: { Image(systemName: "trash") }
                .help("Delete this preset")
            }
            Text("\(preset.layout.name) · " + preset.slots.map { "\($0.appName) → \(AppRules.describe(zones: Set($0.zones), in: preset.layout))" }
                .joined(separator: ", "))
                .font(.caption).foregroundStyle(.secondary).lineLimit(2)
            HStack(spacing: 16) {
                Toggle("Open missing apps", isOn: $preset.launchMissing)
                Toggle("Minimize other windows", isOn: $preset.minimizeOthers)
                Toggle("Apply when these displays connect", isOn: $preset.autoApply)
            }
            .toggleStyle(.checkbox)
            .font(.callout)
        }
        .padding(.vertical, 4)
        .onChange(of: preset.launchMissing) { _, _ in save() }
        .onChange(of: preset.minimizeOthers) { _, _ in save() }
        .onChange(of: preset.autoApply) { _, _ in save() }
    }

    private func save() {
        let name = preset.name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else { return }
        preset.name = name
        // Saving under a new name replaces by id, so drop any other preset with that name first.
        for other in Presets.shared.all where other.name == name && other.id != preset.id { Presets.shared.delete(other) }
        Presets.shared.upsert(preset)
    }
}

private struct RulesTab: View {
    @ObservedObject var model: SettingsModel

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if model.rules.isEmpty {
                Spacer()
                Text("No app rules yet. Snap an app’s window into a zone, then choose App Rules → Always Put … in Its Current Zone.")
                    .foregroundStyle(.secondary).multilineTextAlignment(.center).frame(maxWidth: .infinity)
                Spacer()
            } else {
                List {
                    ForEach(model.rules.sorted { $0.appName < $1.appName }, id: \.bundleID) { rule in
                        HStack {
                            if let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: rule.bundleID) {
                                Image(nsImage: NSWorkspace.shared.icon(forFile: url.path)).resizable().frame(width: 20, height: 20)
                            }
                            Text(AppRules.shared.describe(rule))
                            Spacer()
                            Button(role: .destructive) {
                                AppRules.shared.remove(rule)
                                model.reload()
                            } label: { Image(systemName: "trash") }
                            .help("Remove this rule")
                        }
                    }
                }
            }
            Text("New windows of these apps, and their windows you move to another desktop, go into these zones.")
                .font(.callout).foregroundStyle(.secondary)
        }
    }
}

#if DEBUG
extension SettingsWindow {
    /// `WINGMAN_RENDER_SETTINGS=<dir>`: writes a PNG of each Settings tab and quits (for checking the layout).
    static func renderIfRequested() {
        guard let path = ProcessInfo.processInfo.environment["WINGMAN_RENDER_SETTINGS"] else { return }
        let dir = URL(fileURLWithPath: path, isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let tabs: [(SettingsTab, String)] = [(.general, "general"), (.appearance, "appearance"), (.shortcuts, "shortcuts"), (.layouts, "layouts"),
                                             (.presets, "presets"), (.rules, "rules")]
        func shoot(_ i: Int) {
            guard i < tabs.count else { exit(0) }
            shared.show(tab: tabs[i].0)
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) {
                MainActor.assumeIsolated {
                    if let view = shared.window?.contentView?.superview,
                       let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) {
                        view.cacheDisplay(in: view.bounds, to: rep)
                        try? rep.representation(using: .png, properties: [:])?
                            .write(to: dir.appendingPathComponent("settings-\(tabs[i].1).png"))
                    }
                    shoot(i + 1)
                }
            }
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { MainActor.assumeIsolated { shoot(0) } }
    }
}
#endif
