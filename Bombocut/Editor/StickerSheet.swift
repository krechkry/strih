import SwiftUI

/// Bombo stickers (1.5): our own drawings, moving, in a grid. A tap puts one on the video at the playhead.
struct StickerSheet: View {
    @ObservedObject var model: EditorModel
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            ScrollView {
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
}
