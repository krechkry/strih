import SwiftUI

/// While a voice change you just made is being made (Remove noise, Enhance voice, Audio Mix): the editor waits.
/// Nothing behind the card takes touches (playing or moving things meanwhile made the work fight the preview for the
/// phone and look stuck); Stop undoes the change. Closes by itself when the sound is ready.
struct SpeechWaitCard: View {
    @ObservedObject var model: EditorModel
    let wait: EditorModel.SpeechWait
    @ObservedObject private var cleanup = SpeechCleanup.shared

    /// Done share of all the sounds this change needs (a finished one counts as 1).
    private var share: Double {
        guard !wait.keys.isEmpty else { return 1 }
        let sum = wait.keys.reduce(0.0) { $0 + (cleanup.progress[$1] ?? 1) }
        return min(1, sum / Double(wait.keys.count))
    }

    private var left: Int { wait.keys.filter { cleanup.progress[$0] != nil }.count }

    var body: some View {
        ZStack {
            Color.black.opacity(0.45).ignoresSafeArea()
                .contentShape(Rectangle())
                .onTapGesture {}
            VStack(spacing: 14) {
                ProgressView().tint(Theme.accent).scaleEffect(1.2)
                Text(loc("Working on the voice")).font(.pHeadline.weight(.heavy))
                if wait.keys.count > 1 {
                    Text(String(format: loc("%lld of %lld sounds left"), left, wait.keys.count))
                        .font(.pSubheadline.weight(.semibold).monospacedDigit()).foregroundStyle(Theme.muted)
                }
                ProgressView(value: share).tint(Theme.accent)
                Text(loc("It runs right on your iPhone. Playback and editing wait until it's done."))
                    .font(.pFootnote.weight(.semibold)).foregroundStyle(Theme.muted)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
                Button { model.stopSpeechWait() } label: {
                    Text(loc("Stop"))
                        .font(.pSubheadline.weight(.bold)).foregroundStyle(.white)
                        .lineLimit(1).minimumScaleFactor(Device.mac ? max(0.7, 0.9) : 0.7)
                        .frame(maxWidth: .infinity).frame(height: 44)
                        .background(Theme.panel2, in: Capsule())
                }
                .buttonStyle(.plain)
            }
            .padding(20)
            .frame(maxWidth: 320)
            .background(Theme.panel, in: RoundedRectangle(cornerRadius: 24))
            .overlay(RoundedRectangle(cornerRadius: 24).stroke(Theme.line))
            .shadow(color: .black.opacity(0.5), radius: 20, y: 8)
        }
        .onAppear(perform: closeIfDone)
        .onChange(of: cleanup.progress) { _, _ in closeIfDone() }
        .onChange(of: cleanup.failed) { _, _ in closeIfDone() }
        // a look every second as well: the sound can be ready (or gone from Caches) without the progress changing,
        // and a sound nobody is making any more is started again
        .task {
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(1))
                if Task.isCancelled { break }
                model.reviveSpeechWait()
                closeIfDone()
            }
        }
    }

    private func closeIfDone() {
        guard model.speechWait == wait, model.speechWaitDone(wait) else { return }
        withAnimation(.easeOut(duration: 0.2)) { model.speechWait = nil }
        UINotificationFeedbackGenerator().notificationOccurred(.success)
    }
}
