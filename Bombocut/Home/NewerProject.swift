import SwiftUI

/// A project with something this version doesn't know (made in a newer BOMBOCUT, see ProjectFormat): it plays here,
/// but nothing on this screen changes it. Editing goes into a copy without the new parts (iOS 1.5.2 41).
struct NewerProjectView: View {
    let project: Project
    /// Nil: no new projects (the trial is over).
    var editCopy: (() -> Void)?
    let close: () -> Void
    @StateObject private var model: EditorModel

    init(project: Project, editCopy: (() -> Void)?, close: @escaping () -> Void) {
        self.project = project
        self.editCopy = editCopy
        self.close = close
        // a store of its own, only in memory: whatever the player does with the project never gets to the file
        let store = ProjectStore(persist: false)
        store.save(project)
        _model = StateObject(wrappedValue: EditorModel(project: project, store: store))
    }

    var body: some View {
        VStack(spacing: 14) {
            HStack(spacing: 12) {
                Button(action: close) {
                    Image(systemName: "chevron.left").font(.title3.weight(.bold))
                        .frame(width: 44, height: 44).contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(loc("Back"))
                Text(verbatim: project.name).font(.headline.weight(.bold)).lineLimit(1)
                Spacer()
            }
            VStack(alignment: .leading, spacing: 6) {
                Label("Made in a newer BOMBOCUT", systemImage: "eye").font(.subheadline.weight(.bold)).foregroundStyle(Theme.accent)
                Text("This project uses something this version doesn't know yet, so here you can only look at it. Update the app to edit it, or edit a copy without the new parts. The original stays as it is.")
                    .font(.footnote.weight(.medium)).foregroundStyle(.white.opacity(0.85))
                    .fixedSize(horizontal: false, vertical: true)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(14)
            .background(Theme.panel, in: RoundedRectangle(cornerRadius: 14))

            ZStack {
                PlayerLayerView(player: model.player)
                if !model.isPlaying {
                    Image(systemName: "play.fill").font(.system(size: 26, weight: .bold)).foregroundStyle(.white)
                        .frame(width: 68, height: 68).background(.black.opacity(0.55), in: Circle())
                }
            }
            .aspectRatio(model.project.canvas.aspect, contentMode: .fit)
            .clipShape(RoundedRectangle(cornerRadius: 6))
            .contentShape(Rectangle())
            .onTapGesture { model.togglePlay() }
            .accessibilityElement()
            .accessibilityAddTraits(.isButton)
            .accessibilityLabel(loc(model.isPlaying ? "Pause" : "Play"))
            .frame(maxWidth: .infinity, maxHeight: .infinity)

            PlayheadReader(clock: model.clock) { now in
                VStack(spacing: 2) {
                    Slider(value: Binding(get: { min(now, model.duration) }, set: { model.scrub(to: $0) }), in: 0...max(model.duration, 0.1)) { on in
                        model.isScrubbing = on
                    }
                    .tint(Theme.accent)
                    HStack {
                        Text(Fmt.time(now))
                        Spacer()
                        Text(Fmt.time(model.duration)).foregroundStyle(Theme.muted)
                    }
                    .font(.footnote.monospacedDigit().weight(.semibold))
                }
            }
            if let editCopy {
                Button {
                    model.pause()
                    editCopy()
                } label: {
                    Text("Edit a copy").font(.headline.weight(.bold)).foregroundStyle(.black)
                        .frame(maxWidth: .infinity, minHeight: 50)
                        .background(Theme.accent, in: Capsule())
                }
                .buttonStyle(.plain)
            }
        }
        .padding(16)
        .readableWidth()
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Theme.bg)
        // the sync leaves it alone while it is up
        .onAppear { CloudBackup.shared.editing = project.id }
        .onDisappear {
            model.tearDown()
            if CloudBackup.shared.editing == project.id { CloudBackup.shared.editing = nil }
        }
    }
}

/// Project files this version can't read at all: said on Home instead of vanishing. They and the videos they mention
/// stay until you delete them.
struct UnreadableRows: View {
    @EnvironmentObject private var store: ProjectStore
    @State private var deleting: ProjectStore.Unreadable?

    var body: some View {
        ForEach(store.unreadable) { u in
            HStack(spacing: 14) {
                ZStack {
                    Theme.panel2
                    Image(systemName: "questionmark").font(.title3.weight(.bold)).foregroundStyle(Theme.muted)
                }
                .frame(width: 56, height: 72)
                .clipShape(RoundedRectangle(cornerRadius: 8))
                VStack(alignment: .leading, spacing: 4) {
                    Text(verbatim: u.name ?? loc("Project")).font(.body.weight(.semibold)).lineLimit(1)
                    Text("This version can't open it. Update BOMBOCUT and look again. Until then the project and its videos stay here.")
                        .font(.footnote).foregroundStyle(Theme.muted)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer()
                Button { deleting = u } label: {
                    Image(systemName: "trash").font(.body.weight(.semibold)).foregroundStyle(Theme.muted)
                        .frame(width: 44, height: 44).contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(loc("Delete"))
            }
            .padding(10)
            .background(Theme.panel, in: RoundedRectangle(cornerRadius: 14))
        }
        .alert("Delete this project?", isPresented: Binding(get: { deleting != nil }, set: { if !$0 { deleting = nil } }), presenting: deleting) { u in
            Button("Delete forever", role: .destructive) { store.deleteUnreadable(u) }
            Button("Cancel", role: .cancel) {}
        } message: { _ in
            Text("It disappears forever, together with its imported videos. There is no trash bin. Your originals in Photos stay.")
        }
    }
}
