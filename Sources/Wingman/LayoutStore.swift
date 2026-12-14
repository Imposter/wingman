import AppKit

/// Custom layouts, saved as JSON in ~/Library/Application Support/Wingman/layouts.json
/// (easy to back up, sync or edit by hand).
@MainActor
final class LayoutStore {
    static let shared = LayoutStore()

    private(set) var custom: [Layout] = []
    private let url: URL

    private init() {
        let dir = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Wingman", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        url = dir.appendingPathComponent("layouts.json")
        load()
    }

    private func load() {
        guard let data = try? Data(contentsOf: url) else { return }
        do {
            custom = try JSONDecoder().decode([Layout].self, from: data)
        } catch {
            trace("couldn't read \(url.path): \(error)")
        }
    }

    private func save() {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        do {
            try encoder.encode(custom).write(to: url, options: .atomic)
        } catch {
            trace("couldn't save \(url.path): \(error)")
        }
    }

    func isCustom(_ layout: Layout) -> Bool { custom.contains { $0.id == layout.id } }

    /// Adds a new layout, or replaces the one with the same id.
    func upsert(_ layout: Layout) {
        if let i = custom.firstIndex(where: { $0.id == layout.id }) {
            custom[i] = layout
        } else {
            custom.append(layout)
        }
        save()
    }

    func delete(_ layout: Layout) {
        custom.removeAll { $0.id == layout.id }
        save()
    }

    /// "Custom 1", "Custom 2", … the first name not taken.
    func nextName(base: String = "Custom") -> String {
        let names = Set(Layout.all.map(\.name))
        var n = 1
        while names.contains("\(base) \(n)") { n += 1 }
        return "\(base) \(n)"
    }
}

extension Layout {
    /// Built-in layouts, then your own.
    @MainActor static var all: [Layout] { builtIns + LayoutStore.shared.custom }

    @MainActor static func byID(_ id: String) -> Layout? { all.first { $0.id == id } }

    static func newID() -> String { "custom-" + UUID().uuidString.prefix(8).lowercased() }
}
