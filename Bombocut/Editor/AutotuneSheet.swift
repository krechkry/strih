import SwiftUI

// MARK: Model

extension EditorModel {
    /// The selected voice's Autotune (a clip, a Stack's first clip, a sound or a video layer), nil = off.
    var editedAutotune: AutotuneFX? { editedSound.speech?.autotune }

    /// Sets the selected voice's Autotune (nil = off); its other speech settings and its effects stay.
    func setAutotune(_ at: AutotuneFX?, play: Bool = true) {
        changeSound(play: play) { speech, _ in
            var f = speech ?? SpeechFX()
            f.autotune = at
            speech = f
        }
    }

    /// Where Auto takes the key from: the project's music when there is some (the longest other sound that isn't a
    /// tuned voice), otherwise the voice itself.
    func autotuneKeySource() -> (url: URL, from: Double, seconds: Double, music: Bool)? {
        let music = project.audio.filter { a in
            !a.isOff && a.id != selectedAudioID && a.speech?.autotune == nil && a.duration >= 5
        }.max { $0.duration < $1.duration }
        if let m = music {
            return (Paths.mediaURL(m.file), m.inPoint, m.duration * m.speed, true)
        }
        if let ai = selectedAudioIndex {
            let a = project.audio[ai]
            return (Paths.mediaURL(a.file), a.inPoint, a.duration * a.speed, false)
        }
        if let oi = selectedOverlayIndex {
            let o = project.overlays[oi]
            guard case .video(let file, _, let inPoint) = o.kind else { return nil }
            return (Paths.mediaURL(file), inPoint, o.duration * o.speed, false)
        }
        guard let i = selectedIndex ?? stackFirstIndex else { return nil }
        let c = project.clips[i]
        return (Paths.mediaURL(c.mediaFile), c.inPoint, c.outPoint - c.inPoint, false)
    }
}

// MARK: The song's key

/// Autotune's key (AUD-01): Auto (found in the project's music, or in the voice) or one picked by hand. In the Audio
/// FX panel under Vocoder and Robo.
struct AutotuneKeyRow: View {
    @ObservedObject var model: EditorModel
    let at: AutotuneFX

    private var czech: Bool { AppLanguage.current == "cs" }

    var body: some View {
        HStack {
            Text("Song key").font(.subheadline.weight(.bold)).foregroundStyle(Theme.muted)
            Spacer()
            Menu {
                Button {
                    var a = at; a.key = nil; model.setAutotune(a)
                } label: {
                    if at.key == nil { Label(autoTitle, systemImage: "checkmark") } else { Text(autoTitle) }
                }
                Divider()
                ForEach(MusicKey.all, id: \.self) { k in
                    Button {
                        var a = at; a.key = k; model.setAutotune(a)
                    } label: {
                        if at.key == k { Label(k.title(czech: czech), systemImage: "checkmark") } else { Text(k.title(czech: czech)) }
                    }
                }
            } label: {
                HStack(spacing: 6) {
                    Text(at.key.map { $0.title(czech: czech) } ?? autoTitle)
                        .font(.subheadline.weight(.bold)).lineLimit(1)
                    Image(systemName: "chevron.up.chevron.down").font(.caption.weight(.bold))
                }
                .foregroundStyle(.white)
                .padding(.horizontal, 14).frame(minHeight: 36)
                .background(Theme.panel, in: Capsule())
            }
        }
    }

    private var autoTitle: String {
        guard let k = at.found else { return loc("Auto") }
        return String(format: loc("Auto · %@"), k.title(czech: czech))
    }
}
