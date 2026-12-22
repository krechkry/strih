import AVFoundation
import SwiftUI

/// Create your own GIF (iOS 1.5 26): pick the part of a video (start and length, up to 5 s), what to cut out
/// (People or Main subject, like the Mask panel), see the cut-out on a checkerboard, then Create. The GIF goes to
/// Mine and on the video at the playhead. Everything on the phone (GifMaker).
struct GifMakerView: View {
    let video: URL
    /// The finished GIF, kept in Mine.
    var done: (MyGifs.Item) -> Void

    @State private var duration = 0.0
    @State private var start = 0.0
    @State private var length = 3.0
    @State private var kind = SubjectMask.Kind.person
    @State private var preview: CGImage?
    @State private var looking = false
    @State private var progress: Double?
    @State private var failure: String?
    @State private var job: Task<Void, Never>?

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                ZStack {
                    Checkerboard()
                    if let preview {
                        Image(decorative: preview, scale: 1).resizable().scaledToFit()
                    }
                    if looking || progress != nil {
                        ProgressView().tint(.white)
                    }
                }
                .frame(maxWidth: .infinity)
                .frame(height: 260)
                .clipShape(RoundedRectangle(cornerRadius: 14))

                Picker(loc("Cut out"), selection: $kind) {
                    Text(loc("People")).tag(SubjectMask.Kind.person)
                    Text(loc("Main subject")).tag(SubjectMask.Kind.subject)
                }
                .pickerStyle(.segmented)

                row(loc("Start"), String(format: "%.1f s", start))
                BSlider(value: $start, in: 0...max(0.01, duration - 0.2)) { editing in
                    if !editing { refresh() }
                }
                .disabled(duration <= 0.2)
                row(loc("Length"), String(format: "%.1f s", length))
                BSlider(value: $length, in: 0.5...GifMaker.maxLength)

                if let failure {
                    Text(failure).font(.footnote.weight(.semibold)).foregroundStyle(.orange)
                        .fixedSize(horizontal: false, vertical: true)
                }

                Button {
                    create()
                } label: {
                    HStack {
                        if let p = progress {
                            ProgressView(value: p).tint(.black)
                            Text(String(format: "%d %%", Int(p * 100))).monospacedDigit()
                        } else {
                            Image(systemName: "wand.and.stars")
                            Text(loc("Create GIF"))
                        }
                    }
                    .font(.body.weight(.bold))
                    .foregroundStyle(.black)
                    .frame(maxWidth: .infinity, minHeight: 50)
                    .background(Theme.accent, in: RoundedRectangle(cornerRadius: 14))
                }
                .buttonStyle(.plain)
                .disabled(progress != nil || duration <= 0)

                Text(loc("Bombocut cuts the subject out of every frame on your phone. Offline, nothing leaves it."))
                    .font(.footnote).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(16)
        }
        .background(Theme.bg.ignoresSafeArea())
        .navigationTitle(loc("Create your own"))
        .navigationBarTitleDisplayMode(.inline)
        .task {
            duration = (try? await Media.probe(video).duration) ?? 0
            length = min(3, max(0.5, duration))
            refresh()
        }
        .onChange(of: kind) { refresh() }
        .onChange(of: start) { _, s in if s + length > duration { length = max(0.5, min(GifMaker.maxLength, duration - s)) } }
        .onDisappear {
            job?.cancel()
            // the video was copied in only to make the GIF
            if video.path.hasPrefix(Paths.media.path) { try? FileManager.default.removeItem(at: video) }
        }
    }

    private func row(_ title: String, _ value: String) -> some View {
        HStack {
            Text(title).font(.subheadline.weight(.semibold)).foregroundStyle(.white)
            Spacer()
            Text(value).font(.subheadline.monospacedDigit()).foregroundStyle(Theme.muted)
        }
    }

    /// The cut-out of the frame at the start.
    private func refresh() {
        let (url, t, k) = (video, start, kind)
        looking = true
        Task {
            let img = await Task.detached(priority: .userInitiated) {
                await GifMaker.cutOut(GifMaker.generator(for: url), at: t, kind: k)
            }.value
            preview = img
            looking = false
        }
    }

    private func create() {
        failure = nil
        progress = 0
        let (url, s, l, k) = (video, start, min(length, max(0.5, duration - start)), kind)
        job = Task {
            do {
                let data = try await Task.detached(priority: .userInitiated) {
                    try await GifMaker.make(from: url, start: s, length: l, kind: k) { p in
                        Task { @MainActor in if progress != nil { progress = p } }
                    }
                }.value
                progress = nil
                guard let item = MyGifs.shared.add(data: data, ext: "png", made: true) else {
                    failure = GifMaker.Failure.cantWrite.errorDescription
                    return
                }
                done(item)
            } catch is CancellationError {
                progress = nil
            } catch {
                progress = nil
                failure = error.localizedDescription
            }
        }
    }
}

/// Grey and dark squares behind a see-through picture.
struct Checkerboard: View {
    var body: some View {
        SwiftUI.Canvas { ctx, size in
            let s: CGFloat = 12
            for y in 0..<Int(size.height / s + 1) {
                for x in 0..<Int(size.width / s + 1) where (x + y) % 2 == 0 {
                    ctx.fill(Path(CGRect(x: CGFloat(x) * s, y: CGFloat(y) * s, width: s, height: s)), with: .color(.white.opacity(0.08)))
                }
            }
        }
        .background(Theme.panel2)
    }
}
