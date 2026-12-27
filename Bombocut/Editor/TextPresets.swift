import SwiftUI

/// A saved look for text layers: everything in Style (layout, font, colors, outline, shadow, box, animation). Where the
/// text sits stays its own.
struct TextPreset: Codable, Hashable, Identifiable {
    var extra = Extra()
    var id = UUID()
    var name: String
    var style: CaptionStyle

    /// The look without the placement, so two texts in different places can match.
    static func look(_ s: CaptionStyle) -> CaptionStyle {
        var l = s.asText
        l.x = 0
        l.y = 0
        l.rotation = 0
        l.behindSubject = false
        return l
    }
}

/// Your text presets, shared by all projects.
enum TextPresetStore {
    private static let file = "text-presets.json"

    static func load() -> [TextPreset] { SyncedLists.shared.load(TextPreset.self, file) }

    static func save(_ list: [TextPreset]) {
        SyncedLists.shared.save(list, file)
        CloudPrefs.fileSaved()
    }

    static func delete(_ id: UUID) {
        SyncedLists.shared.delete([id.uuidString], file)
        CloudPrefs.fileSaved()
    }
}

/// The Presets tab of a text layer: the looks captions come with, then yours. Tap one to give the text its look, Save
/// makes one from the text, hold one of yours to update it with the text's look, rename it or delete it.
struct TextPresetsTab: View {
    @ObservedObject var model: EditorModel
    let style: CaptionStyle

    @State private var presets: [TextPreset] = TextPresetStore.load()
    @State private var saving = false
    @State private var renaming: TextPreset?
    @State private var name = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            LazyVGrid(columns: Device.grid(4, spacing: 10, padMin: 150), spacing: 10) {
                ForEach(CaptionTemplate.builtIns) { t in ready(t) }
                ForEach(presets) { p in card(p) }
                SavePresetTile { name = ""; saving = true }
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: CloudPrefs.presetsChanged)) { _ in presets = TextPresetStore.load() }
        .alert("Save preset", isPresented: $saving) {
            TextField("Name", text: $name)
            Button("Save") { save() }
            Button("Cancel", role: .cancel) {}
        }
        .alert("Rename", isPresented: Binding(get: { renaming != nil }, set: { if !$0 { renaming = nil } })) {
            TextField("Name", text: $name)
            Button("Save") { rename() }
            Button("Cancel", role: .cancel) { renaming = nil }
        }
    }

    /// One of the looks captions come with.
    private func ready(_ t: CaptionTemplate) -> some View {
        var worn = style
        worn.wear(t.style)
        let on = TextPreset.look(worn) == TextPreset.look(style)
        return Button {
            model.setOverlay { $0.wear(t.style) }
            UISelectionFeedbackGenerator().selectionChanged()
        } label: {
            PresetCard(name: t.name, style: t.style, selected: on)
        }
        .buttonStyle(.plain)
    }

    private func card(_ p: TextPreset) -> some View {
        let st = p.style
        let on = TextPreset.look(st) == TextPreset.look(style)
        return Button { apply(p) } label: {
            PresetCard(name: p.name, style: st.asText, selected: on)
        }
        .buttonStyle(.plain)
        .contextMenu {
            Button { update(p) } label: {
                Label(loc("Update with current look"), systemImage: "arrow.triangle.2.circlepath")
            }
            Button {
                name = p.name
                renaming = p
            } label: { Label(loc("Rename"), systemImage: "pencil") }
            Button(role: .destructive) { delete(p) } label: { Label(loc("Delete"), systemImage: "trash") }
        }
    }

    // MARK: Actions

    /// The text takes the preset's look; it stays where it is.
    private func apply(_ p: TextPreset) {
        model.setOverlay { o in
            var st = p.style
            st.x = o.style.x
            st.y = o.style.y
            st.rotation = o.style.rotation
            st.behindSubject = o.style.behindSubject
            let was = o.style.asText.motion
            o.style = st
            o.restyled(from: was)
        }
        UISelectionFeedbackGenerator().selectionChanged()
    }

    private func save() {
        let n = name.trimmingCharacters(in: .whitespaces)
        presets.append(TextPreset(name: n.isEmpty ? "\(loc("Preset")) \(presets.count + 1)" : n, style: style))
        TextPresetStore.save(presets)
        UINotificationFeedbackGenerator().notificationOccurred(.success)
    }

    private func update(_ p: TextPreset) {
        guard let i = presets.firstIndex(where: { $0.id == p.id }) else { return }
        presets[i].style = style
        TextPresetStore.save(presets)
        UINotificationFeedbackGenerator().notificationOccurred(.success)
    }

    private func rename() {
        guard let p = renaming, let i = presets.firstIndex(where: { $0.id == p.id }) else { return }
        let n = name.trimmingCharacters(in: .whitespaces)
        if !n.isEmpty { presets[i].name = n }
        TextPresetStore.save(presets)
        renaming = nil
    }

    private func delete(_ p: TextPreset) {
        presets.removeAll { $0.id == p.id }
        TextPresetStore.delete(p.id)
    }
}
