import ImageIO
import SwiftUI

/// Bombo dances (1.5, iOS 1.5 06): the cast dancing at 132 BPM on see-through, as animated stickers. Each one is
/// an animated PNG in the app (made by art/bombo-dance/dance.swift), one loop = 4 beats (the arm wave 8). Added like a GIF (a looping
/// video layer, see GifVideo), with the loop's exact length so it stays on the beat, and at the project's own tempo
/// when it has one (BPM tool).
enum BomboDance: String, CaseIterable, Identifiable {
    case deadpanWave = "bombo-deadpan-wave"
    case squat = "bombo-deadpan-squat"
    case camera = "bombo-deadpan-camera"
    case armWave = "bombo-deadpan-armwave"

    var id: String { rawValue }

    var title: String {
        switch self {
        case .deadpanWave: return loc("Deadpan wave")
        case .squat: return loc("Squat")
        case .camera: return loc("On camera")
        case .armWave: return loc("Arm wave")
        }
    }

    static let bpm = 132.0
    /// Beats in one loop.
    var beats: Int { self == .armWave ? 8 : 4 }
    /// One loop in seconds: 4 beats at 132 BPM = 20/11 s (8 beats: 40/11 s).
    var loop: Double { Double(beats) * 60 / Self.bpm }

    var url: URL? { Bundle.main.url(forResource: rawValue, withExtension: "apng") }

    /// Playback speed that puts the dance on the project's tempo: its BPM over 132, halved or doubled to stay
    /// nearest the drawn speed (a 66 BPM project gets the dance as drawn, one move every other beat of it). 1 with no tempo.
    static func speed(for tempo: ProjectTempo?) -> Double {
        guard let t = tempo, t.on, t.bpm > 0 else { return 1 }
        let r = t.bpm / bpm
        return [r / 2, r, r * 2].min { abs(log($0)) < abs(log($1)) } ?? 1
    }
}

extension EditorModel {
    /// A dance at the playhead (on the nearest beat when the project has a tempo), as a looping layer.
    func addBomboDance(_ dance: BomboDance) async {
        guard let url = dance.url else { return }
        var start = onFrame(min(currentTime, max(0, duration - 0.5)))
        if let t = project.tempo, t.on {
            let b = t.nearest(start)
            if b >= 0, b < duration - 0.1 { start = onFrame(b) }
        }
        showNote(loc("Turning the GIF into a clip…"))
        let made = try? await GifVideo.make(from: url, exactLoop: dance.loop)
        hideNote()
        guard let gif = made, let info = try? await Media.probe(gif.url), info.duration > 0.05 else { return }
        let speed = BomboDance.speed(for: project.tempo)
        let room = max(0.5, duration - start)
        let most = min(room, info.duration / speed)
        var o = Overlay(kind: .video(file: gif.url.lastPathComponent, sourceDuration: info.duration, inPoint: 0), start: start,
                        duration: GifLoop.startLength(loop: gif.loop / speed, atLeast: min(Defaults.layerLength, room), most: most))
        o.loop = gif.loop
        o.speed = speed
        o.volume = 0
        if gif.size.height > 0 { o.aspect = gif.size.width / gif.size.height }
        let new = o
        mutate { p in var n = new; p.placeNewOverlay(&n); p.overlays.append(n) }
        selectOverlay(o.id)
    }
}

/// The sticker picker: every dance playing on a tile, tap one to put it at the playhead.
struct BomboDanceSheet: View {
    @ObservedObject var model: EditorModel
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    Text(loc("Dancing on the beat: 132 BPM, or your project's BPM when it has one."))
                        .font(.footnote).foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 140), spacing: 12)], spacing: 12) {
                        ForEach(BomboDance.allCases) { dance in
                            Button {
                                dismiss()
                                Task { await model.addBomboDance(dance) }
                            } label: {
                                VStack(spacing: 6) {
                                    BomboDanceTile(dance: dance)
                                        .aspectRatio(1, contentMode: .fit)
                                        .background(Color.white.opacity(0.06), in: RoundedRectangle(cornerRadius: 14))
                                    Text(dance.title).font(.subheadline.weight(.semibold)).foregroundStyle(.white)
                                }
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
                .padding(16)
            }
            .navigationTitle(loc("Stickers"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button(loc("Close")) { dismiss() } }
            }
        }
        .presentationDetents([.medium, .large])
    }
}

/// One dance looping by the clock (the frame for the time now), so it plays at its real tempo.
struct BomboDanceTile: View {
    let dance: BomboDance
    @State private var frames: [CGImage] = []

    var body: some View {
        SwiftUI.TimelineView(.animation) { tl in
            if frames.isEmpty {
                Color.clear
            } else {
                let t = tl.date.timeIntervalSinceReferenceDate
                let i = Int((t / dance.loop * Double(frames.count)).rounded(.down)) % frames.count
                Image(decorative: frames[i], scale: 1).resizable().scaledToFit()
            }
        }
        .task {
            guard frames.isEmpty, let url = dance.url, let src = CGImageSourceCreateWithURL(url as CFURL, nil) else { return }
            frames = (0..<CGImageSourceGetCount(src)).compactMap { CGImageSourceCreateImageAtIndex(src, $0, nil) }
        }
    }
}
