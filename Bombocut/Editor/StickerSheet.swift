import SwiftUI

/// Bombo stickers (1.5): our own drawings, moving, in a grid. A tap puts one on the video at the playhead.
/// On top, Dancing: the green guy dancing on the beat (BomboDance.swift, iOS 1.5 06).
struct StickerSheet: View {
    @ObservedObject var model: EditorModel
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            ScrollView {
                dancing
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 100), spacing: 12)], spacing: 12) {
                    ForEach(Sticker.all) { s in
                        Button {
                            model.addSticker(s)
                            dismiss()
                        } label: {
                            VStack(spacing: 6) {
                                StickerPreview(sticker: s)
                                    .padding(10)
                                    .frame(maxWidth: .infinity)
                                    .background(Theme.panel2, in: RoundedRectangle(cornerRadius: 14))
                                Text(loc(s.name))
                                    .font(.caption.weight(.bold))
                                    .foregroundStyle(.white)
                                    .lineLimit(1).minimumScaleFactor(0.7)
                            }
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel(loc(s.name))
                    }
                }
                .padding(16)
            }
            .background(Theme.bg.ignoresSafeArea())
            .navigationTitle(loc("Stickers"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button { dismiss() } label: { Image(systemName: "xmark").font(.body.weight(.bold)) }
                        .accessibilityLabel(loc("Close"))
                }
            }
        }
        .presentationDetents([.medium, .large])
        .presentationBackground(Theme.bg)
    }

    /// The dances: tiles playing at their tempo, a tap adds one at the playhead (on the beat with a project tempo).
    private var dancing: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(loc("Dancing")).font(.headline).foregroundStyle(.white)
            Text(loc("Dancing on the beat: 132 BPM, or your project's BPM when it has one."))
                .font(.footnote).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 100), spacing: 12)], spacing: 12) {
                ForEach(BomboDance.allCases) { dance in
                    Button {
                        dismiss()
                        Task { await model.addBomboDance(dance) }
                    } label: {
                        VStack(spacing: 6) {
                            BomboDanceTile(dance: dance)
                                .aspectRatio(1, contentMode: .fit)
                                .padding(6)
                                .frame(maxWidth: .infinity)
                                .background(Theme.panel2, in: RoundedRectangle(cornerRadius: 14))
                            Text(dance.title)
                                .font(.caption.weight(.bold))
                                .foregroundStyle(.white)
                                .lineLimit(1).minimumScaleFactor(0.7)
                        }
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(dance.title)
                }
            }
        }
        .padding(.horizontal, 16).padding(.top, 16)
    }
}
