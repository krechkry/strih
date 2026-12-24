import SwiftUI
import AVFoundation
import StoreKit

// MARK: Canvas (aspect ratio)

/// One row of shapes. Tap one and the panel slides away.
struct CanvasSheet: View {
    @ObservedObject var model: EditorModel
    @Environment(\.closePanel) private var dismiss

    private let presets: [(Double, Double)] = [(9, 16), (4, 5), (1, 1), (4, 3), (16, 9), (2.39, 1)]

    var body: some View {
        shapes
            .padding(.horizontal, 16)
            .padding(.top, 20)
            .frame(maxHeight: .infinity, alignment: .top)
            .presentationBackground(Theme.panel)
            .presentationDragIndicator(.hidden)
    }

    private var shapes: some View {
        HStack(spacing: 8) {
            ForEach(presets.indices, id: \.self) { i in
                let p = presets[i]
                let on = abs(model.project.canvas.aspect - p.0 / p.1) < 0.005
                Button {
                    if !on { model.setCanvas(Canvas(ratioW: p.0, ratioH: p.1)) }
                    dismiss()
                } label: {
                    VStack(spacing: 7) {
                        RoundedRectangle(cornerRadius: 3)
                            .fill(on ? Theme.accent.opacity(0.25) : Color.clear)
                            .overlay(RoundedRectangle(cornerRadius: 3).strokeBorder(on ? Theme.accent : .white.opacity(0.8), lineWidth: 2))
                            .aspectRatio(p.0 / p.1, contentMode: .fit)
                            .frame(width: 30, height: 30)
                        Text(verbatim: Canvas(ratioW: p.0, ratioH: p.1).label)
                            .font(.system(size: 13, weight: .heavy).monospacedDigit())
                            .foregroundStyle(on ? Theme.accent : .white)
                            .lineLimit(1)
                            .minimumScaleFactor(0.8)
                    }
                    .frame(maxWidth: .infinity, minHeight: 74)
                    .background(on ? Theme.accent.opacity(0.1) : Theme.panel2, in: RoundedRectangle(cornerRadius: 12))
                }
                .buttonStyle(.plain)
            }
        }
    }
}

// MARK: Background

/// The empty space around and behind the clips: a few colors, or any color. (More background options can join it.)
struct BackgroundSheet: View {
    @ObservedObject var model: EditorModel

    var body: some View {
        let cur = model.project.background ?? [0, 0, 0]
        let rgba = RGBA(r: cur[0], g: cur[1], b: cur[2])
        // its own scroll view, like the caption and text panels: the color menu opens from the bubble the same way
        ScrollView(.vertical) {
            content(rgba)
        }
        .scrollIndicators(.hidden)
        .scrollBounceBehavior(.basedOnSize)
    }

    private func content(_ rgba: RGBA) -> some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("Background").font(.title3.weight(.heavy))
            Text("Color").font(.subheadline.weight(.bold)).foregroundStyle(Theme.muted)
            ColorControl(current: rgba, set: { c in model.setBackground([c.r, c.g, c.b]) },
                         began: { model.liveEditBegan() },
                         live: { c in model.editBackground([c.r, c.g, c.b]) },
                         ended: { model.liveEditEnded() })
            Text("Shows wherever no clip covers the frame: borders, moved or smaller clips, and behind transitions.")
                .font(.footnote.weight(.semibold)).foregroundStyle(Theme.muted)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(20)
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

// MARK: Volume

struct VolumeSheet: View {
    @ObservedObject var model: EditorModel

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            if let v = model.editedVolume {
                HStack {
                    Text("Volume").font(.title3.weight(.heavy))
                    Spacer()
                    Text(Gain.label(v)).monospacedDigit().foregroundStyle(Theme.muted)
                        .doubleTapNumberReset { model.setVolume(1, live: false) }
                }
                HStack(spacing: 14) {
                    Button { model.setVolume(v < 0.01 ? 1 : 0, live: false) } label: {
                        Image(systemName: v < 0.01 ? "speaker.slash.fill" : "speaker.wave.2.fill").frame(width: 28)
                    }
                    // in dB: left end silent, middle 0 dB, right end +32 dB (see Gain)
                    BSlider(value: Binding(get: { Gain.position(v) },
                                           set: { model.setVolume(Gain.gain(position: $0), live: true) }), in: 0...1,
                           onEditingChanged: { editing in model.volumeEditing(editing) })
                        .doubleTapReset { model.volumeEditing(true); model.setVolume(1, live: true); model.volumeEditing(false) }
                }
                if model.selectedVideoLayerIndex != nil {
                    EmptyView()   // a video layer: just its volume
                } else if let st = model.selectedStack, let t = model.project.stackTime(st) {
                    FadeSliders(fadeIn: st.fadeIn, fadeOut: st.fadeOut, length: t.end - t.start,
                                set: { fin, fout in model.setClipFade(in: fin, out: fout) },
                                done: { model.volumeEditing(false) },
                                began: { model.volumeEditing(true) })
                } else if let i = model.selectedIndex {
                    let c = model.project.clips[i]
                    FadeSliders(fadeIn: c.fadeIn, fadeOut: c.fadeOut, length: c.duration,
                                set: { fin, fout in model.setClipFade(in: fin, out: fout) },
                                done: { model.volumeEditing(false) },
                                began: { model.volumeEditing(true) })
                }
                if UIMode.isPro && model.selectedStackIndex == nil && model.selectedVideoLayerIndex == nil {
                    ApplyRow(model: model, kind: .volume)
                }
            } else {
                Text("Select a clip first.").foregroundStyle(Theme.muted)
            }
        }
        .padding(20)
        .presentationBackground(Theme.panel)
    }
}

// MARK: Export

/// One-tap exports for socials, H.264 in an .mp4. The bitrates are on the generous side of what YouTube
/// recommends (1080p 8 / 12 Mbps, 4K 35-45 / 53-68 Mbps at 30 / 60 fps) and above Instagram's usual
/// 8-15 Mbps, so the upload is clean and the platforms' own re-encode has the least to throw away.
struct ExportPreset: Identifiable, Equatable {
    let id: String
    let title: String
    let shortSide: Int
    let fps: Double
    let mbps: Double

    var detail: String { "\(shortSide == 2160 ? "2160p" : "\(shortSide)p") · \(String(format: "%g", mbps)) Mbps" }

    static let all: [ExportPreset] = [
        ExportPreset(id: "fhd30", title: "Full HD · 30 fps", shortSide: 1080, fps: 30, mbps: 16),
        ExportPreset(id: "fhd60", title: "Full HD · 60 fps", shortSide: 1080, fps: 60, mbps: 24),
        ExportPreset(id: "uhd30", title: "4K · 30 fps", shortSide: 2160, fps: 30, mbps: 45),
        ExportPreset(id: "uhd60", title: "4K · 60 fps", shortSide: 2160, fps: 60, mbps: 68),
    ]
}

struct ExportSheet: View {
    let project: Project
    @Environment(\.dismiss) private var dismiss
    @Environment(\.requestReview) private var requestReview
    /// The App Store rating prompt comes once, on the done screen of the first finished export.
    @AppStorage("review.askedAfterFirstExport") private var askedForReview = false
    @FocusState private var typing: Bool
    /// It came with this video, so nothing else does.
    @State private var ratingShown = false
    /// Where the mascot sits on the done screen (the confetti comes out of it).
    @State private var memeFrame: CGRect = .zero

    // Size, frame rate and codec start from the first clip every time the page opens.
    @State private var shortSide = 1080          // 0 = custom
    @AppStorage("export.customW") private var customW = 1920
    @AppStorage("export.customH") private var customH = 1080
    @State private var fps = 30.0
    @State private var hevc = false
    // Remembered between exports
    @AppStorage("export.autoBitrate") private var autoBitrate = true
    @AppStorage("export.bitrate") private var bitrate = 12.0
    @AppStorage("export.endCard") private var endCard = true
    @AppStorage("export.hdr") private var hdr = false
    /// What the export is doing, step by step (under the progress bar).
    @State private var work: WorkSteps?
    /// Basic shows only the presets (always H.264 in an .mp4, it plays everywhere).
    @AppStorage(UIMode.key) private var uiMode = UIMode.pro.rawValue
    private var pro: Bool { uiMode == UIMode.pro.rawValue }
    /// A social preset while nothing was changed by hand (it sets its own bitrate).
    @State private var preset: ExportPreset.ID?
    @ObservedObject private var purchases = Purchases.shared
    /// Everyone can switch the card off. Only the full version remembers it: in the trial and after it,
    /// every export starts with the card on again.
    private var cardForgotten: Bool { !purchases.fullVersion }
    /// Switched off for this export only (trial, after the trial).
    @State private var cardOffOnce = false
    private var withEndCard: Bool { cardForgotten ? !cardOffOnce : endCard }

    @State private var customFPS = ""
    /// Export with the robo song on purpose (off: no music, the real song is added on the platform).
    @State private var withRobo = false
    /// A part is set (start / end marks) but this export takes the whole video (picked in the question).
    @State private var wholeVideo = false
    /// The question before exporting a part.
    @State private var askPart = false
    /// The part set in the editor (In / Out), when it is still inside the video.
    private var part: ExportRange? { project.exportPart }
    /// What this export takes: the part, or nil for the whole video.
    private var usedPart: ExportRange? { wholeVideo ? nil : part }
    /// How long the exported video is without the end card.
    private var outLength: Double { usedPart?.length ?? project.duration }
    /// What the first clip was, while the settings still match it.
    @State private var matched: (short: Int, fps: Double, hevc: Bool)?
    @State private var phase: Phase = .setup
    /// Picked when the export finishes, by how much of the editor went into the project.
    @State private var doneMeme = Meme.absoluteCinema
    @State private var exporter = Exporter()
    @State private var task: Task<Void, Never>?
    /// Where the Deadpan, the percent and the bar sit while exporting (he plays on them).
    @State private var stage = DeadpanStage()
    /// Starting the 7 free days, before a video or after the first one (`TrialGate`).
    @State private var offer: TrialOffer?
    /// "You're getting good at this" (`ModeNudge`).
    @State private var nudge = false
    /// Where to go once one of the two is answered (true: videos can go out).
    @State private var after: ((Bool) -> Void)?

    /// What the video would go without (damaged files), asked about before it is made.
    @State private var damaged: String?
    @State private var checking = false
    @State private var check: Task<Void, Never>?

    enum Phase: Equatable {
        case setup
        case exporting(Double)
        case done(URL, saved: Bool, note: String?)
        case failed(String)
        case tooHeavy                    // stopped before running out of memory
    }

    private static let sizes: [(String, Int)] = [("144p", 144), ("240p", 240), ("360p", 360), ("480p", 480),
                                                 ("720p", 720), ("1080p", 1080), ("1440p", 1440), ("4K", 2160)]
    private static let rates: [Double] = [12, 15, 23.976, 24, 25, 29.97, 30, 48, 50, 59.94, 60, 120]

    private var outSize: (w: Int, h: Int) {
        if shortSide == 0 {
            return (Canvas.even(Double(min(max(customW, 16), 8192))), Canvas.even(Double(min(max(customH, 16), 8192))))
        }
        let s = project.canvas.size(shortSide: shortSide)
        return (Int(s.width), Int(s.height))
    }

    private var tooBigForH264: Bool { max(outSize.w, outSize.h) > 4096 }
    private var effectiveHEVC: Bool { (hevc && pro && preset == nil) || tooBigForH264 || hdr }

    private var mbps: Double {
        if let p = ExportPreset.all.first(where: { $0.id == preset }) { return p.mbps }
        return autoBitrate ? Exporter.autoBitrate(width: outSize.w, height: outSize.h, fps: fps, hevc: effectiveHEVC) : bitrate
    }

    private var estimatedMB: Double {
        (mbps * 1_000_000 + 192_000) * (outLength + (withEndCard ? EndCard.length : 0)) / 8 / 1_000_000
    }

    private var isMatched: Bool {
        guard let m = matched else { return false }
        // the codec counts only where it is yours to pick: Basic always writes H.264, HDR and sizes over 4096 px
        // always HEVC (switching HDR put this out for good, inbox 2026-12-23)
        return m.short == shortSide && m.fps == fps && (!pro || hdr || tooBigForH264 || m.hevc == hevc)
    }

    var body: some View {
        VStack(spacing: 0) {
            header
            Group {
                switch phase {
                case .setup: setupForm
                case .exporting(let p): progressView(p)
                case .done(let url, let saved, let note): doneView(url, saved, note)
                case .failed(let msg): failedView(msg)
                case .tooHeavy: tooHeavyView
                }
            }
            .frame(maxHeight: .infinity)
        }
        .overlay { if askPart { partPopup } }
        .alert(loc("Something will be missing"), isPresented: Binding(get: { damaged != nil }, set: { if !$0 { damaged = nil } })) {
            Button(loc("Export anyway")) { askAboutPart() }
            Button(loc("Cancel"), role: .cancel) {}
        } message: {
            Text(verbatim: (damaged ?? "") + "\n\n" + loc("Add it again and it will be there."))
        }
        .animation(.easeOut(duration: 0.18), value: askPart)
        // after the first video OK and Back lead to the 7 free days, a swipe would go around them
        .interactiveDismissDisabled(isExporting || (isDone && TrialGate.asksNow))
        .presentationBackground(Theme.panel)
        .trialOffer($offer, then: answered)
        .sheet(isPresented: $nudge, onDismiss: { answered(true) }) { ModeNudgeView { nudge = false } }
        .onDisappear { if isExporting { exporter.cancel() } }
        .task {
            await matchFirstClip()
            // Basic with nothing to match (only photos): Full HD 30 for socials
            if !pro && matched == nil && preset == nil { apply(ExportPreset.all[0]) }
        }
        .onAppear {
            if Demo.mode == "done" {
                doneMeme = EditEffort.doneMeme(for: project)
                phase = .done(URL(fileURLWithPath: "/dev/null"), saved: true, note: nil)
            }
            if Demo.mode == "exporting" { phase = .exporting(0.42) }
            if Demo.mode == "tooheavy" { phase = .tooHeavy }
            if Demo.mode == "exportinglate" { phase = .exporting(0.96) }
        }
    }

    private var header: some View {
        ZStack {
            Text("Export").font(.headline.weight(.bold))
            HStack {
                if showsClose {
                    Button { dismiss() } label: {
                        Image(systemName: "xmark")
                            .font(.system(size: 15, weight: .bold))
                            .foregroundStyle(.white.opacity(0.8))
                            .frame(width: 36, height: 36)
                            .background(Theme.panel2, in: Circle())
                    }
                    .buttonStyle(.plain)
                }
                Spacer()
            }
        }
        .padding(.horizontal, 20)
        .frame(height: 60)
    }

    private var showsClose: Bool {
        switch phase {
        case .setup, .failed, .tooHeavy: return true
        default: return false
        }
    }

    private var isExporting: Bool { if case .exporting = phase { return true }; return false }
    private var isDone: Bool { if case .done = phase { return true }; return false }

    private func answered(_ free: Bool) {
        let go = after
        after = nil
        go?(free)
    }

    /// OK and Back on the done screen. The video is saved and could be shared, so now is the time to ask: about the
    /// 7 free days after the first one, or (never both) about Advanced.
    private func leaveDone(_ go: @escaping () -> Void) {
        after = { _ in go() }
        if TrialGate.asksNow {
            offer = .first
        } else if !ratingShown && ModeNudge.dueNow {
            nudge = true
        } else {
            answered(true)
        }
    }

    // MARK: Setup

    private var setupForm: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 26) {
                partGroup
                group("Presets", footer: pro ? nil : String.localizedStringWithFormat(loc("About %.0f MB for %@."), estimatedMB, Fmt.duration(outLength))) {
                    presetGrid
                }
                .helperAnchor(HelperAnchor.exportPresets)
                if pro { proSettings }
                hdrGroup
                endCardGroup
                roboNote
            }
            .padding(.horizontal, 20)
            .padding(.top, 4)
            .padding(.bottom, 20)
        }
        .scrollIndicators(.hidden)
        .scrollDismissesKeyboard(.immediately)
        .safeAreaInset(edge: .bottom) { exportButton }
    }

    /// Always there (it never pops in or out, so the page doesn't jump): the first clip's settings on top,
    /// then the social presets. The one in use is lime.
    private var presetGrid: some View {
        VStack(spacing: 8) {
            presetTile(title: loc("Same as your first clip"), detail: firstClipDetail,
                       on: preset == nil && isMatched, icon: "film") { useFirstClip() }
                .disabled(matched == nil)
                .opacity(matched == nil ? 0.45 : 1)
            LazyVGrid(columns: [GridItem(.flexible(), spacing: 8), GridItem(.flexible(), spacing: 8)], spacing: 8) {
                ForEach(ExportPreset.all) { p in
                    presetTile(title: p.title, detail: p.detail, on: preset == p.id, icon: nil) { apply(p) }
                }
            }
        }
    }

    private var firstClipDetail: String {
        guard let m = matched else { return " " }
        let size = Self.sizes.first { $0.1 == m.short }?.0 ?? "\(m.short)p"
        return "\(size) · \(String(format: "%g", m.fps)) fps"
    }

    private func presetTile(title: String, detail: String, on: Bool, icon: String?, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(spacing: 2) {
                HStack(spacing: 6) {
                    if let icon { Image(systemName: icon).font(.footnote.weight(.bold)) }
                    Text(verbatim: title).font(.subheadline.weight(.bold))
                }
                .lineLimit(1).minimumScaleFactor(0.7)
                Text(verbatim: detail)
                    .font(.caption.weight(.semibold).monospacedDigit())
                    .lineLimit(1).minimumScaleFactor(0.7)
                    .opacity(0.65)
            }
            .foregroundStyle(on ? .black : .white)
            .padding(.horizontal, 10)
            .frame(maxWidth: .infinity, minHeight: 54)
            .background(on ? Theme.accent : Theme.panel2, in: RoundedRectangle(cornerRadius: 14))
        }
        .buttonStyle(.plain)
    }

    private func apply(_ p: ExportPreset) {
        typing = false
        preset = p.id
        shortSide = p.shortSide
        fps = p.fps
        customFPS = ""
        hevc = false
    }

    private func useFirstClip() {
        guard let m = matched else { return }
        typing = false
        preset = nil
        shortSide = m.short
        fps = m.fps
        customFPS = ""
        hevc = m.hevc
        autoBitrate = true
    }

    @ViewBuilder
    private var proSettings: some View {
        group("Resolution") {
            ChipRow(items: Self.sizes + [(loc("Custom"), 0)], selected: shortSide) { shortSide = $0; preset = nil }
            if shortSide == 0 { customSize }
        }

        group("Frame rate") {
            ChipRow(items: Self.rates.map { (String(format: "%g", $0), $0) }, selected: fps) { fps = $0; customFPS = ""; preset = nil }
            card {
                HStack {
                    Text("Custom fps").font(.body.weight(.semibold))
                    Spacer()
                    TextField("e.g. 18", text: $customFPS)
                        .keyboardType(.decimalPad)
                        .multilineTextAlignment(.trailing)
                        .font(.body.weight(.semibold).monospacedDigit())
                        .focused($typing)
                        .frame(width: 90)
                        .onChange(of: customFPS) { applyCustomFPS() }
                }
            }
        }

        group("Bitrate", footer: String.localizedStringWithFormat(loc("About %.0f MB for %@."), estimatedMB, Fmt.duration(outLength))) {
            card {
                VStack(spacing: 12) {
                    OnOffRow(title: "Automatic", isOn: autoBitrate && preset == nil) { autoBitrate = $0; preset = nil }
                    HStack(spacing: 12) {
                        BSlider(value: Binding(
                            get: { log(max(mbps, 0.1) / 0.1) / log(2000) },
                            set: { bitrate = ((0.1 * pow(2000, $0)) * 10).rounded() / 10; autoBitrate = false; preset = nil }
                        ), in: 0...1)
                        .tint(Theme.accent)
                        .doubleTapReset { autoBitrate = true; preset = nil }
                        TextField("Mbps", value: Binding(get: { (mbps * 10).rounded() / 10 },
                                                         set: { bitrate = min(max($0, 0.1), 200); autoBitrate = false; preset = nil }),
                                  format: .number.precision(.fractionLength(0...1)))
                            .keyboardType(.decimalPad)
                            .multilineTextAlignment(.trailing)
                            .font(.body.weight(.semibold).monospacedDigit())
                            .focused($typing)
                            .frame(width: 56)
                        Text(verbatim: "Mbps").font(.subheadline.weight(.semibold)).foregroundStyle(Theme.muted)
                    }
                }
            }
        }

        group("Codec", footer: loc(hdr ? "HDR is always 10-bit HEVC." : tooBigForH264 ? "Above 4096 px only HEVC works." :
                                   "H.264 plays everywhere. HEVC is about 40% smaller at the same quality.")) {
            ChipRow(items: [("H.264", false), ("HEVC", true)], selected: effectiveHEVC) { hevc = $0; preset = nil }
                .disabled(tooBigForH264 || hdr)
        }
    }

    /// A part of the timeline is set (start / end marks in the editor): an orange note at the top, nothing to set.
    /// Taking the whole video instead is offered in the question before exporting.
    @ViewBuilder private var partGroup: some View {
        if let r = part {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Image(systemName: "exclamationmark.triangle.fill")
                Text(String(format: loc("Exporting only part: %@ to %@ (%@)"), Fmt.time(r.start), Fmt.time(r.end),
                            Fmt.seconds(r.length)))
                    .fixedSize(horizontal: false, vertical: true)
            }
            .font(.subheadline.weight(.bold))
            .foregroundStyle(Color.orange)
            .padding(.horizontal, 14).padding(.vertical, 11)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Color.orange.opacity(0.13), in: RoundedRectangle(cornerRadius: 14))
            .overlay(RoundedRectangle(cornerRadius: 14).strokeBorder(Color.orange.opacity(0.4), lineWidth: 1))
        }
    }

    /// The question before exporting a part: what goes out on one line, then green "Export the part", grey
    /// "Export all", red "Cancel".
    private var partPopup: some View {
        ZStack {
            Color.black.opacity(0.55).ignoresSafeArea()
                .onTapGesture { askPart = false }
            VStack(spacing: 16) {
                VStack(spacing: 6) {
                    Text("Exporting only part").font(.headline.weight(.bold)).foregroundStyle(.white)
                    if let r = part {
                        Text(String(format: loc("%@ to %@ · %@ of %@"), Fmt.time(r.start), Fmt.time(r.end),
                                    Fmt.seconds(r.length), Fmt.seconds(project.duration)))
                            .font(.subheadline.weight(.semibold).monospacedDigit())
                            .foregroundStyle(.white.opacity(0.7))
                            .lineLimit(1).minimumScaleFactor(0.7)
                    }
                }
                VStack(spacing: 8) {
                    popupButton("Export the part", fill: Theme.accent, text: .black) { askPart = false; start() }
                    popupButton("Export all", fill: Color.white.opacity(0.12), text: .white) {
                        askPart = false; wholeVideo = true; start()
                    }
                    popupButton("Cancel", fill: Color.red.opacity(0.85), text: .white) { askPart = false }
                }
            }
            .padding(18)
            .frame(maxWidth: 330)
            .background(Theme.panel2, in: RoundedRectangle(cornerRadius: 24))
            .overlay(RoundedRectangle(cornerRadius: 24).strokeBorder(Color.white.opacity(0.08), lineWidth: 1))
            .shadow(color: .black.opacity(0.5), radius: 24, y: 8)
            .padding(.horizontal, 28)
            .transition(.scale(scale: 0.92).combined(with: .opacity))
        }
    }

    private func popupButton(_ title: String, fill: Color, text: Color, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(loc(title)).font(.body.weight(.bold)).foregroundStyle(text)
                .frame(maxWidth: .infinity, minHeight: 48)
                .background(fill, in: RoundedRectangle(cornerRadius: 14))
        }
        .buttonStyle(.plain)
    }

    /// HDR export: 10-bit HEVC in HLG, the iPhone's own HDR. Remembered for the next export.
    private var hdrGroup: some View {
        group("HDR", footer: hdr ? loc("Filters and LUTs are SDR looks: on HDR footage they can flatten the brightest highlights.") : nil) {
            card {
                OnOffRow(title: "HDR export",
                         subtitle: "10-bit HEVC in HLG, like the iPhone films. HDR footage keeps its bright highlights on HDR screens.",
                         isOn: hdr) { hdr = $0 }
            }
        }
    }

    /// A robo song on the timeline: the export goes out without it, then the real song is added on the platform,
    /// started where the cut needs it.
    @ViewBuilder private var roboNote: some View {
        if MusicFeature.robo, let a = project.audio.first(where: { $0.isRobo }), let hint = RoboText.startHint(a) {
            group("Music", footer: withRobo ? loc("The robo song goes into the video, the real song can't be added on top.") : hint) {
                card {
                    OnOffRow(title: "With the robo song",
                             subtitle: "Off: no music, add the real song when you post. On: the silly robo version stays in, as a joke.",
                             isOn: withRobo) { withRobo = $0 }
                }
            }
        }
    }

    private var endCardGroup: some View {
        group("End card", footer: cardForgotten
              ? loc("You can turn it off for this export. The full version remembers your choice.")
              : nil) {
            card {
                // one card: without the stack every row (even the line between them) got a card of its own
                VStack(spacing: 8) {
                    OnOffRow(title: "BOMBOCUT end card",
                             subtitle: "A short Made with BOMBOCUT card after your last clip. Thanks for spreading the word!",
                             isOn: withEndCard) { on in
                        if cardForgotten { cardOffOnce = !on } else { endCard = on }
                    }
                    if cardForgotten && !purchases.isBeta {
                        Divider().overlay(Color.white.opacity(0.08))
                        Button {
                            Task {
                                await purchases.buyFull()
                                // bought from here to lose the card: it goes off right away, and stays off
                                if purchases.fullVersion { endCard = false }
                            }
                        } label: {
                            HStack(spacing: 8) {
                                if purchases.busy { ProgressView().tint(.black) }
                                Text(String(format: loc("Buy for %@ to keep it off"), purchases.price))
                                    .font(.subheadline.weight(.heavy))
                            }
                            .foregroundStyle(.black)
                            .frame(maxWidth: .infinity).frame(height: 40)
                            .background(Theme.accent, in: Capsule())
                        }
                        .buttonStyle(.plain)
                        .disabled(purchases.busy)
                        .padding(.vertical, 6)
                    }
                }
            }
        }
        .alert("BOMBOCUT", isPresented: Binding(get: { purchases.error != nil && cardForgotten && offer == nil },
                                                set: { if !$0 { purchases.error = nil } })) {
            Button("OK", role: .cancel) {}
        } message: { Text(purchases.error ?? "") }
    }

    private var customSize: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                numberField("Width", $customW)
                Text(verbatim: "×").font(.headline).foregroundStyle(Theme.muted)
                numberField("Height", $customH)
                Button {
                    customH = Canvas.even(Double(customW) / project.canvas.aspect)
                } label: {
                    Text("Aspect").font(.subheadline.weight(.bold)).foregroundStyle(.white)
                        .padding(.horizontal, 14).frame(height: 44)
                        .background(Theme.panel2, in: Capsule())
                }
                .buttonStyle(.plain)
            }
            if abs(Double(outSize.w) / Double(outSize.h) - project.canvas.aspect) > 0.01 {
                Text("Different shape than the canvas (\(project.canvas.label)). Clips fit or fill this frame instead.")
                    .font(.footnote.weight(.semibold)).foregroundStyle(Theme.muted)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private func numberField(_ title: String, _ value: Binding<Int>) -> some View {
        TextField(loc(title), value: value, format: .number.grouping(.never))
            .keyboardType(.numberPad)
            .multilineTextAlignment(.center)
            .font(.body.weight(.semibold).monospacedDigit())
            .focused($typing)
            .frame(maxWidth: .infinity, minHeight: 44)
            .background(Theme.panel2, in: RoundedRectangle(cornerRadius: 12))
    }

    private var exportButton: some View {
        Button {
            typing = false
            if TrialGate.asksNow {
                after = { free in if free { ask() } }
                offer = .next
            } else {
                ask()
            }
        } label: {
            VStack(spacing: 2) {
                Text(checking ? loc("Checking clips and sound…") : loc("Export")).font(.headline.weight(.bold))
                Text(verbatim: "\(outSize.w) × \(outSize.h) · \(String(format: "%g", fps)) fps · \(String(format: "%.1f", mbps)) Mbps · \(effectiveHEVC ? "HEVC" : "H.264")")
                    .font(.caption.weight(.semibold).monospacedDigit())
                    .opacity(0.65)
            }
            .foregroundStyle(.black)
            .frame(maxWidth: .infinity, minHeight: 58)
            .background(Theme.accent, in: RoundedRectangle(cornerRadius: 16))
        }
        .buttonStyle(.plain)
        .helperAnchor(HelperAnchor.exportStart)
        .padding(.horizontal, 20)
        .padding(.top, 10)
        .padding(.bottom, 8)
        .background(Theme.panel)
    }

    private func group<C: View>(_ title: String, footer: String? = nil, @ViewBuilder _ content: () -> C) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(loc(title)).font(.footnote.weight(.semibold)).textCase(.uppercase).foregroundStyle(Theme.muted)
            content()
            if let footer {
                Text(verbatim: footer).font(.footnote.weight(.semibold)).foregroundStyle(Theme.muted)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private func card<C: View>(@ViewBuilder _ content: () -> C) -> some View {
        content()
            .padding(.horizontal, 14).padding(.vertical, 12)
            .background(Theme.panel2, in: RoundedRectangle(cornerRadius: 14))
    }

    private func applyCustomFPS() {
        if let v = Double(customFPS.replacingOccurrences(of: ",", with: ".")), v >= 1, v <= 240 { fps = v; preset = nil }
    }

    /// Start from the first clip: its size (as the short side of the canvas), frame rate and codec.
    private func matchFirstClip() async {
        // photos and freeze frames say nothing about frame rate: match the first real video
        guard let c = project.clips.first(where: { !$0.still }) else { return }
        let asset = AVURLAsset(url: Paths.mediaURL(c.mediaFile))
        guard let track = try? await asset.loadTracks(withMediaType: .video).first,
              let loaded = try? await track.load(.naturalSize, .preferredTransform, .nominalFrameRate, .formatDescriptions)
        else { return }
        let (natural, t, rate, formats) = loaded
        let r = CGRect(origin: .zero, size: natural).applying(t)
        let short = Int(min(abs(r.width), abs(r.height)).rounded())
        guard short > 0 else { return }
        let side = Self.sizes.min { abs($0.1 - short) < abs($1.1 - short) }?.1 ?? 1080
        let f = Double(rate)
        let fr = f > 0 ? (Self.rates.min { abs($0 - f) < abs($1 - f) } ?? 30) : fps
        let isHEVC = formats.contains { CMFormatDescriptionGetMediaSubType($0) == kCMVideoCodecType_HEVC }
        guard case .setup = phase else { return }
        shortSide = side
        fps = fr
        hevc = isHEVC
        customFPS = ""
        preset = nil
        matched = (side, fr, isHEVC)
    }

    // MARK: Export run

    /// Damaged files first: what the video would go without is said before it is made, not after.
    private func ask() {
        guard check == nil else { return }
        check = Task {
            // (it mostly takes no time: the button says so only when it does)
            let slow = Task { try? await Task.sleep(for: .milliseconds(400)); if !Task.isCancelled { checking = true } }
            let without = await DamagedMedia.beforeExport(project)
            slow.cancel()
            checking = false
            check = nil
            guard case .setup = phase else { return }
            if without != nil { damaged = without } else { askAboutPart() }
        }
    }

    private func askAboutPart() {
        // a part: asked once more, so a forgotten In / Out never cuts the video short by surprise
        wholeVideo = false
        if part != nil { askPart = true } else { start() }
    }

    /// `light`: motion blur and smooth slow motion by simple blending (after an export ran short of memory).
    private func start(light: Bool = false) {
        // Bombo's practice project: nothing is rendered or saved to Photos, the practice just ends here
        if HelperAnchors.shared.practice { dismiss(); return }
        let settings = ExportSettings(width: outSize.w, height: outSize.h, fps: fps, bitrateMbps: mbps, hevc: effectiveHEVC)
        let withCard = withEndCard
        let keepRobo = MusicFeature.robo && withRobo
        let range = usedPart
        let exp = Exporter()
        exporter = exp
        let w = WorkSteps(title: "Exporting", steps: ["Getting clips and sound ready", "Building the timeline",
                                                      "Rendering the video", "Saving to Photos"])
        work = w
        let frames = Int((outLength + (withCard ? EndCard.length : 0)) * fps)
        phase = .exporting(0)
        KeepAwake.begin()
        task = Task {
            defer { KeepAwake.end() }
            do {
                let url = try await exp.export(project: project, settings: settings, endCard: withCard, light: light,
                                               hdr: hdr, keepRobo: keepRobo, range: range, work: w) { p in
                    Task { @MainActor in
                        if case .exporting = phase { phase = .exporting(p) }
                        w.working(2, String(format: loc("Frame %lld of %lld"), min(frames, Int(p * Double(frames))), frames),
                                  progress: p)
                    }
                }
                // cancelled: the screen already went back to the settings
                if Task.isCancelled || exp.cancelled { return }
                w.done(2, String(format: loc("%lld frames"), frames))
                w.working(3, loc("Copying the video into your library…"))
                doneMeme = EditEffort.doneMeme(for: project)
                let raw = await SpeechCleanup.shared.leftOut(in: project)
                    ? loc("Some of the sound couldn't be cleaned up, enhanced or autotuned: it's in the video as it was recorded.") : nil
                let without = DamagedMedia.leftOut(in: project)
                let note = [raw, without].compactMap { $0 }.joined(separator: "\n\n")
                do {
                    try await Exporter.saveToPhotos(url)
                    w.done(3)
                    phase = .done(url, saved: true, note: note.isEmpty ? nil : note)
                } catch {
                    phase = .done(url, saved: false, note: [error.localizedDescription, note].filter { !$0.isEmpty }.joined(separator: "\n\n"))
                }
                UINotificationFeedbackGenerator().notificationOccurred(.success)
                // whatever changed goes to the other devices now (Settings > iCloud > Sync projects)
                CloudBackup.shared.exported()
                // the first one leads to the 7 free days (one that couldn't be saved only once it's shared)
                if case .done(_, saved: true, _) = phase { TrialGate.videoIsOut() }
            } catch is CancellationError {
                if !Task.isCancelled { phase = .setup }
            } catch let e as Exporter.Stuck {
                // stopped by its own stall guard (it counts as cancelled, so it must come before the general catch)
                UINotificationFeedbackGenerator().notificationOccurred(.error)
                phase = .failed(e.localizedDescription)
            } catch is Exporter.LowMemory {
                UINotificationFeedbackGenerator().notificationOccurred(.warning)
                phase = .tooHeavy
            } catch {
                // a cancel can surface as a writer / reader error: the screen already went back
                if Task.isCancelled || exp.cancelled { return }
                // a damaged file in the project: found, put out of the way and named, so the next try goes through
                if DamagedMedia.isDamage(error) {
                    w.working(2, loc("Looking for what stopped it…"))
                    let found = await DamagedMedia.find(in: project, near: nil, seconds: 30)
                    if Task.isCancelled || exp.cancelled { return }
                    DamagedMedia.handle(found)
                    if let said = DamagedMedia.text(found) {
                        phase = .failed(said + "\n\n" + loc("Then export again."))
                        return
                    }
                }
                phase = .failed(error.localizedDescription)
            }
        }
    }

    /// Cancel: the export stops and the screen goes straight back to the settings (it never waits for the
    /// renderer to wind down).
    private func cancelExport() {
        exporter.cancel()
        task?.cancel()
        task = nil
        phase = .setup
    }

    /// Export progress to how much the Deadpan smiles: flat until 30 %, then an ease-in curve, so by 70 % it is
    /// only about a quarter of the way there and the rest arrives near the end.
    static func smile(_ p: Double) -> Double {
        let u = min(max((p - 0.3) / 0.7, 0), 1)
        return pow(u, 2.5)
    }

    private static let play = "deadpanPlay"

    private func progressView(_ p: Double) -> some View {
        VStack(spacing: 18) {
            Spacer(minLength: 0)
            // The Deadpan stands here until he is knocked loose (DeadpanPlayground draws him).
            // Stays deadpan until 30 %, then cheers up slowly, most of the smile coming in the last 30 %
            Color.clear
                .frame(width: 230, height: 230)
                .onGeometryChange(for: CGRect.self, of: { $0.frame(in: .named(Self.play)) }) { stage.home = $0 }
            Text(verbatim: "\(Int(p * 100)) %")
                .font(.system(size: 40, weight: .heavy).monospacedDigit())
                .contentTransition(.numericText())
                .animation(.snappy, value: Int(p * 100))
                .onGeometryChange(for: CGRect.self, of: { $0.frame(in: .named(Self.play)) }) { stage.percent = $0 }
            progressBar(p)
            if let work { WorkStepsView(work: work, compact: true) }
            Text("Keep the app open while exporting.")
                .font(.footnote.weight(.semibold))
                .foregroundStyle(Theme.muted)
            RotatingTip()
            Spacer(minLength: 0)
            Button { cancelExport() } label: {
                Text("Cancel")
                    .font(.headline.weight(.bold))
                    .foregroundStyle(.white.opacity(0.85))
                    .frame(maxWidth: .infinity, minHeight: 54)
                    .background(Theme.panel2, in: RoundedRectangle(cornerRadius: 16))
            }
            .buttonStyle(.plain)
            .padding(.bottom, 24)
        }
        .padding(.horizontal, 20)
        .frame(maxWidth: .infinity)
        .coordinateSpace(.named(Self.play))
        .overlay { DeadpanPlayground(progress: p, stage: stage) }
    }

    private func progressBar(_ p: Double) -> some View {
        Capsule().fill(Theme.panel2)
            .frame(height: 8)
            .overlay(alignment: .leading) {
                GeometryReader { g in
                    Capsule().fill(Theme.accent)
                        .frame(width: max(8, g.size.width * min(max(p, 0), 1)))
                        .animation(.linear(duration: 0.2), value: p)
                }
            }
            .frame(maxWidth: 260)
            .onGeometryChange(for: CGRect.self, of: { $0.frame(in: .named(Self.play)) }) { stage.bar = $0 }
    }

    private func doneView(_ url: URL, _ saved: Bool, _ note: String?) -> some View {
        VStack(spacing: 14) {
            Spacer(minLength: 0)
            MemeView(meme: doneMeme)
                .frame(width: 250, height: 250)
                .onGeometryChange(for: CGRect.self, of: { $0.frame(in: .named(Self.done)) }) { memeFrame = $0 }
            Text(verbatim: loc(saved ? "Saved to Photos" : "Export finished"))
                .font(.title3.weight(.heavy))
            if let note {
                Text(verbatim: note)
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(Theme.muted)
                    .multilineTextAlignment(.center)
            }
            if MusicFeature.robo, !withRobo, let a = project.audio.first(where: { $0.isRobo }), let hint = RoboText.startHint(a) {
                // exported without the robo song: which song, and where to start it
                Text(verbatim: hint)
                    .font(.subheadline.weight(.bold))
                    .foregroundStyle(Theme.accent)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
            }
            ShareLink(item: url) {
                Label(loc("Share"), systemImage: "square.and.arrow.up")
                    .font(.subheadline.weight(.bold))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 18).frame(height: 40)
                    .background(Theme.panel2, in: Capsule())
            }
            // it couldn't be saved to Photos: this is how it gets out
            .simultaneousGesture(TapGesture().onEnded { TrialGate.videoIsOut() })
            Spacer(minLength: 0)
            HStack(spacing: 12) {
                Button { leaveDone { phase = .setup } } label: {
                    Text("Back")
                        .font(.headline.weight(.bold))
                        .foregroundStyle(.white.opacity(0.85))
                        .frame(maxWidth: .infinity, minHeight: 54)
                        .background(Theme.panel2, in: RoundedRectangle(cornerRadius: 16))
                }
                Button { leaveDone { dismiss() } } label: {
                    Text("OK")
                        .font(.headline.weight(.bold))
                        .foregroundStyle(.black)
                        .frame(maxWidth: .infinity, minHeight: 54)
                        .background(Theme.accent, in: RoundedRectangle(cornerRadius: 16))
                }
            }
            .buttonStyle(.plain)
            .padding(.bottom, 24)
        }
        .padding(.horizontal, 20)
        .coordinateSpace(.named(Self.done))
        // the more of the editor went into it, the bigger the party
        .overlay { MascotConfetti(origin: memeFrame, effort: EditEffort.share(of: project)) }
        .task { await askForReviewOnce() }
    }

    private static let done = "exportDone"

    /// Apple's own rating prompt (it decides whether to show it, at most three times a year;
    /// never in TestFlight). A moment after the done screen lands, so the meme gets seen first.
    /// Not with the video that leads to the 7 free days: one thing at a time, so it comes with the next one.
    private func askForReviewOnce() async {
        guard !askedForReview, Demo.mode == nil, !TrialGate.asksNow else { return }
        try? await Task.sleep(for: .seconds(1.5))
        guard !Task.isCancelled, isDone, offer == nil, !nudge else { return }
        askedForReview = true
        ratingShown = true
        requestReview()
    }

    /// The export stopped itself before the phone ran out of memory: offer a lighter way.
    private var tooHeavyView: some View {
        let heavyFrames = project.clips.contains { $0.needsNeighbours }
        return VStack(spacing: 14) {
            Spacer()
            MemeView(meme: .shocked)
                .frame(width: 200, height: 200)
            Text("Too heavy for this iPhone").font(.title3.weight(.heavy))
            Text(heavyFrames
                 ? "Motion blur or smooth slow motion at this length and size needs more memory than your iPhone has free, so the export stopped before the app could crash. The lighter version blends frames in a simpler way and uses far less memory."
                 : "This export needs more memory than your iPhone has free, so it stopped before the app could crash. A lower resolution or frame rate uses less.")
                .font(.footnote.weight(.semibold)).foregroundStyle(Theme.muted)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
            Spacer()
            if heavyFrames {
                Button { start(light: true) } label: {
                    Text("Export the lighter version")
                        .font(.headline.weight(.bold))
                        .foregroundStyle(.black)
                        .frame(maxWidth: .infinity, minHeight: 54)
                        .background(Theme.accent, in: RoundedRectangle(cornerRadius: 16))
                }
                .buttonStyle(.plain)
            }
            Button { phase = .setup } label: {
                Text("Back to settings")
                    .font(.headline.weight(.bold))
                    .foregroundStyle(heavyFrames ? .white.opacity(0.85) : .black)
                    .frame(maxWidth: .infinity, minHeight: 54)
                    .background(heavyFrames ? Theme.panel2 : Theme.accent, in: RoundedRectangle(cornerRadius: 16))
            }
            .buttonStyle(.plain)
            .padding(.bottom, 24)
        }
        .padding(.horizontal, 20)
    }

    private func failedView(_ msg: String) -> some View {
        VStack(spacing: 14) {
            Spacer()
            Image(systemName: "exclamationmark.triangle.fill").font(.system(size: 44)).foregroundStyle(.orange)
            Text("Export failed").font(.title3.weight(.heavy))
            Text(loc(msg)).font(.footnote.weight(.semibold)).foregroundStyle(Theme.muted).multilineTextAlignment(.center)
            Spacer()
            Button { phase = .setup } label: {
                Text("Back to settings")
                    .font(.headline.weight(.bold))
                    .foregroundStyle(.black)
                    .frame(maxWidth: .infinity, minHeight: 54)
                    .background(Theme.accent, in: RoundedRectangle(cornerRadius: 16))
            }
            .buttonStyle(.plain)
            .padding(.bottom, 24)
        }
        .padding(.horizontal, 20)
    }
}

/// Horizontal row of selectable pills.
struct ChipRow<V: Equatable>: View {
    let items: [(String, V)]
    let selected: V
    let pick: (V) -> Void

    var body: some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 66), spacing: 8)], spacing: 8) {
                ForEach(items.indices, id: \.self) { i in
                    let on = items[i].1 == selected
                    Button { pick(items[i].1) } label: {
                        Text(items[i].0)
                            .font(.subheadline.weight(on ? .bold : .regular))
                            .foregroundStyle(on ? .black : .white)
                            .lineLimit(1).minimumScaleFactor(0.8)
                            .frame(maxWidth: .infinity).frame(height: 32)
                            .background(on ? Theme.accent : Theme.panel2, in: Capsule())
                    }
                    .buttonStyle(.plain)
                }
        }
        .padding(.vertical, 2)
    }
}

// MARK: Stabilize

struct StabilizeSheet: View {
    @ObservedObject var model: EditorModel
    @Environment(\.closePanel) private var dismiss

    var body: some View {
        ScrollView {
        PanelStack(spacing: 16, span: 1) {
            Text("Stabilize").font(.title3.weight(.heavy))
            if model.selectedIndex != nil || model.selectedStackIndex != nil {
                let stack = model.selectedStackIndex != nil
                if let st = model.editedStabilization {
                    HStack(spacing: 8) {
                        ForEach(StabMode.allCases, id: \.self) { m in
                            Button { model.liveEditBegan(); model.editStabilization { $0.mode = m }; model.liveEditEnded() } label: {
                                Text(loc(m.title)).font(.subheadline.weight(.bold))
                                    .lineLimit(1).minimumScaleFactor(0.7)
                                    .foregroundStyle(st.mode == m ? .black : .white)
                                    .frame(maxWidth: .infinity, minHeight: 38)
                                    .background(st.mode == m ? Theme.accent : Theme.panel2, in: Capsule())
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    if st.mode == .smooth {
                        HStack(alignment: .firstTextBaseline) {
                            Text("Strength").font(.subheadline.weight(.bold)).foregroundStyle(Theme.muted)
                            Spacer()
                            Text("\(Int((st.strength * 100).rounded()))").font(.subheadline.weight(.bold).monospacedDigit())
                        }
                        BSlider(value: Binding(get: { st.strength }, set: { v in
                            model.editStabilization { $0.strength = v }
                        }), in: 0...1, onEditingChanged: { e in
                            if e { model.liveEditBegan() } else { model.liveEditEnded() }
                        })
                        .tint(Theme.accent)
                        .doubleTapReset { model.liveEditBegan(); model.editStabilization { $0.strength = 0.6 }; model.liveEditEnded() }
                    } else {
                        Text("Holds the shot still as if on a tripod. Where the camera really moves, it follows as little as the zoom allows.")
                            .font(.footnote.weight(.semibold)).foregroundStyle(Theme.muted)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    PanelBreak()
                    HStack(alignment: .firstTextBaseline) {
                        Text("Max zoom").font(.subheadline.weight(.bold)).foregroundStyle(Theme.muted)
                        Spacer()
                        Text(verbatim: "\(Int((st.maxZoom * 100).rounded())) %").font(.subheadline.weight(.bold).monospacedDigit())
                    }
                    BSlider(value: Binding(get: { st.maxZoom }, set: { v in
                        model.editStabilization { $0.maxZoom = v }
                    }), in: 0.03...0.4, onEditingChanged: { e in
                        if e { model.liveEditBegan() } else { model.liveEditEnded() }
                    })
                    .tint(Theme.accent)
                    .doubleTapReset { model.liveEditBegan(); model.editStabilization { $0.maxZoom = 0.15 }; model.liveEditEnded() }
                    if let curve = st.curve(aspect: model.editedAspect) {
                        Text("Zoomed in \(Int(((curve.crop - 1) * 100).rounded())) % to hide the moving edges. More zoom lets it take out bigger shakes.")
                            .font(.footnote.weight(.semibold)).foregroundStyle(Theme.muted)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    if !st.path.contains(where: { $0.a != 0 || $0.z != 0 }) {
                        Text("Analyzed by an older version (shake only). Analyze again to also straighten tilting and zoom wobble.")
                            .font(.footnote.weight(.semibold)).foregroundStyle(.orange)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    HStack(spacing: 10) {
                        Button { model.analyzeStabilization(); dismiss() } label: {
                            Label("Analyze again", systemImage: "arrow.clockwise").font(.subheadline.weight(.bold))
                                .padding(.horizontal, 14).frame(height: 38).background(Theme.panel2, in: Capsule())
                        }
                        Button(role: .destructive) { model.removeStabilization() } label: {
                            Label("Remove", systemImage: "trash").font(.subheadline.weight(.bold))
                                .padding(.horizontal, 14).frame(height: 38).background(Theme.panel2, in: Capsule())
                        }
                    }
                    .buttonStyle(.plain)
                    .foregroundStyle(.white)
                } else {
                    Text(loc(stack ? "BOMBOCUT measures how the picture of the whole stack shakes, tilts and wobbles (each shot on its own), then smooths it out on top of its clips and zooms in slightly to hide the edges."
                         : "BOMBOCUT measures how the camera shakes, tilts and wobbles in this clip (things moving in the shot are ignored), then smooths it out and zooms in slightly to hide the edges."))
                        .font(.subheadline.weight(.semibold)).foregroundStyle(Theme.muted)
                    Button { model.analyzeStabilization(); dismiss() } label: {
                        Label("Analyze & stabilize", systemImage: "gyroscope")
                            .font(.headline.weight(.bold)).foregroundStyle(.black)
                            .frame(maxWidth: .infinity, minHeight: 54)
                            .background(Theme.accent, in: RoundedRectangle(cornerRadius: 16))
                    }
                    .buttonStyle(.plain)
                }
            }
        }
        .padding(20)
        }
        .scrollIndicators(.hidden)
        .presentationBackground(Theme.panel)
    }

}

// MARK: Track

struct TrackSheet: View {
    @ObservedObject var model: EditorModel
    @Environment(\.closePanel) private var dismiss

    private func edgePill(_ title: String, on: Bool, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(loc(title)).font(.subheadline.weight(.bold))
                .lineLimit(1).minimumScaleFactor(0.7)
                .foregroundStyle(on ? .black : .white)
                .padding(.horizontal, 12).frame(height: 36)
                .background(on ? Theme.accent : Theme.panel2, in: Capsule())
        }
        .buttonStyle(.plain)
    }

    /// Retain size: lime when on and the playhead is on its reference frame, a lime outline when the reference is
    /// another frame (tapping it there takes this frame instead).
    private func retainPill(on: Bool, here: Bool) -> some View {
        Button { model.setRetainSize() } label: {
            Text(loc("Retain size")).font(.subheadline.weight(.bold))
                .lineLimit(1).minimumScaleFactor(0.7)
                .foregroundStyle(on ? (here ? Color.black : Theme.accent) : .white)
                .padding(.horizontal, 12).frame(height: 36)
                .background(on && here ? Theme.accent : Theme.panel2, in: Capsule())
                .overlay(Capsule().strokeBorder(Theme.accent, lineWidth: on && !here ? 2 : 0))
        }
        .buttonStyle(.plain)
    }

    var body: some View {
        // follows the playhead: since 1.5 the time is on `model.clock`, which doesn't redraw the editor
        PlayheadReader(clock: model.clock) { _ in timedBody }
    }

    @ViewBuilder private var timedBody: some View {
        PanelStack(spacing: 18, span: 1) {
            HStack(spacing: 10) {
                Text("Track subject").font(.title3.weight(.heavy))
                Spacer(minLength: 8)
                if model.editedTracking != nil {
                    // pick again / remove, next to the title
                    Button { model.startTrackPick() } label: {
                        Label("Pick again", systemImage: "viewfinder").font(.subheadline.weight(.bold))
                            .lineLimit(1).minimumScaleFactor(0.7)
                            .padding(.horizontal, 12).frame(height: 36).background(Theme.panel2, in: Capsule())
                    }
                    Button(role: .destructive) { model.removeTracking() } label: {
                        Image(systemName: "trash").font(.system(size: 15, weight: .bold))
                            .frame(width: 36, height: 36).background(Theme.panel2, in: Circle())
                    }
                    .accessibilityLabel(loc("Remove"))
                }
            }
            .buttonStyle(.plain)
            .foregroundStyle(.white)
            if let tr = model.editedTracking {
                Text("Follow").font(.subheadline.weight(.bold)).foregroundStyle(Theme.muted)
                HStack(spacing: 8) {
                    ForEach(FollowMode.allCases, id: \.self) { m in
                        Button { model.setFollow(m) } label: {
                            Text(loc(m.title)).font(.subheadline.weight(.bold))
                                .lineLimit(1).minimumScaleFactor(0.7)
                                .foregroundStyle(tr.mode == m ? .black : .white)
                                .padding(.horizontal, 12).frame(height: 36)
                                .background(tr.mode == m ? Theme.accent : Theme.panel2, in: Capsule())
                        }
                        .buttonStyle(.plain)
                    }
                }
                // Bombo's tracking guide: the clip is tracked, and how it follows
                .helperAnchor(HelperAnchor.panelTrackFollow)
                if tr.mode != .off {
                    Text("Edges").font(.subheadline.weight(.bold)).foregroundStyle(Theme.muted)
                    HStack(spacing: 8) {
                        edgePill("Keep borders", on: tr.retain == nil && tr.noBorders != true) { model.setNoBorders(false) }
                        edgePill("Fill, no borders", on: tr.retain == nil && tr.noBorders == true) { model.setNoBorders(true) }
                        retainPill(on: tr.retain != nil, here: model.onRetainFrame)
                    }
                    if tr.retain != nil {
                        Text(model.onRetainFrame ? "The subject keeps its size from this frame" : "Tap Retain size to keep the size from this frame instead")
                            .font(.caption.weight(.semibold)).foregroundStyle(Theme.muted)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                PanelBreak()
                Text("Smoothness").font(.subheadline.weight(.bold)).foregroundStyle(Theme.muted)
                BSlider(value: Binding(get: { tr.smooth }, set: { v in
                    model.editTracking { $0.smooth = v }
                }), in: 0...1, onEditingChanged: { e in
                    if e { model.liveEditBegan() } else { model.liveEditEnded() }
                })
                .doubleTapReset { model.liveEditBegan(); model.editTracking { $0.smooth = 0.5 }; model.liveEditEnded() }
            } else {
                // no tracking yet: picking the subject happens on the player (this panel is only for a tracked clip)
                Color.clear.frame(height: 1).onAppear { model.startTrackPick() }
            }
        }
        .padding(20)
        .frame(maxHeight: .infinity, alignment: .top)
        .presentationBackground(Theme.panel)
    }
}

// MARK: Track (overlay)

/// Sticks the selected overlay to a point of the clip under it: pick the point, then choose what it follows.
struct OverlayTrackSheet: View {
    @ObservedObject var model: EditorModel

    /// Track on an adjustment layer moves its drawn area (iOS 1.5.2 28).
    private var adjustment: Bool { model.selectedAdjustmentIndex != nil }

    private func chip(_ title: String, on: Bool, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(loc(title)).font(.subheadline.weight(.bold))
                .lineLimit(1).minimumScaleFactor(0.7)
                .foregroundStyle(on ? .black : .white)
                .padding(.horizontal, 14).frame(height: 38)
                .background(on ? Theme.accent : Theme.panel2, in: Capsule())
        }
        .buttonStyle(.plain)
    }

    var body: some View {
        PanelStack(spacing: 18, span: 1) {
            Text("Track").font(.title3.weight(.heavy))
            if let i = model.selectedOverlayIndex, let pin = model.project.overlays[i].pin {
                Text("Follow").font(.subheadline.weight(.bold)).foregroundStyle(Theme.muted)
                HStack(spacing: 8) {
                    chip("Position", on: pin.position) { model.setPinFollows(position: !pin.position) }
                    chip("Rotation", on: pin.rotation) { model.setPinFollows(rotation: !pin.rotation) }
                    chip("Scale", on: pin.scale) { model.setPinFollows(scale: !pin.scale) }
                }
                // Bombo's tracking guide: the overlay sticks to its point
                .helperAnchor(HelperAnchor.panelPinFollow)
                PanelBreak()
                Text(loc(adjustment ? "Move, turn or size the area on the preview any time: it keeps following the point."
                         : "Move, turn or scale the overlay on the preview any time: it keeps sticking to the point."))
                    .font(.subheadline.weight(.semibold)).foregroundStyle(Theme.muted)
                    .fixedSize(horizontal: false, vertical: true)
                HStack(spacing: 10) {
                    Button { model.startPinPick() } label: {
                        Label("Pick again", systemImage: "viewfinder").font(.subheadline.weight(.bold))
                            .lineLimit(1).minimumScaleFactor(0.7)
                            .padding(.horizontal, 14).frame(height: 38).background(Theme.panel2, in: Capsule())
                    }
                    Button(role: .destructive) { model.removePin() } label: {
                        Label("Remove", systemImage: "trash").font(.subheadline.weight(.bold))
                            .lineLimit(1).minimumScaleFactor(0.7)
                            .padding(.horizontal, 14).frame(height: 38).background(Theme.panel2, in: Capsule())
                    }
                }
                .buttonStyle(.plain)
                .foregroundStyle(.white)
            } else {
                Text(loc(adjustment ? "Place the area where it should be (Area tool), then tap Select point and tap or roughly box the spot in the video it should follow. BOMBOCUT follows that spot through the clip, with its turn and size."
                         : "Place the overlay where it should sit, then tap Select point and tap or roughly box the spot in the video it should stick to. BOMBOCUT follows that spot through the clip, with its turn and size."))
                    .font(.subheadline.weight(.semibold)).foregroundStyle(Theme.muted)
                    .fixedSize(horizontal: false, vertical: true)
                PanelBreak()
                Button { model.startPinPick() } label: {
                    Label("Select point", systemImage: "viewfinder")
                        .font(.headline.weight(.bold)).foregroundStyle(.black)
                        .frame(maxWidth: .infinity, minHeight: 54)
                        .background(Theme.accent, in: RoundedRectangle(cornerRadius: 16))
                }
                .buttonStyle(.plain)
                .helperAnchor(HelperAnchor.panelPinSelect)
            }
        }
        .padding(20)
        .frame(maxHeight: .infinity, alignment: .top)
        .presentationBackground(Theme.panel)
    }
}
