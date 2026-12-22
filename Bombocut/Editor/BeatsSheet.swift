import SwiftUI

/// Beats: a small panel for the selected sound and the project's own BPM. Pick which beats are marked (every bar
/// down to 1/16) and see them right away on a piece of the sound (4 bars from the playhead), the same marks the
/// timeline and the snapping use. Below: Project BPM, typed in like in a music app, as a grid on the timeline.
struct BeatsSheet: View {
    @ObservedObject var model: EditorModel
    @ObservedObject private var cache = BeatCache.shared
    @ObservedObject private var waves = WaveformCache.shared
    @State private var bpmText = ""
    @FocusState private var typing: Bool
    @State private var tapper = TapTempo()

    private var sound: AudioItem? { model.selectedAudioIndex.map { model.project.audio[$0] } }

    var body: some View {
        // follows the playhead: since 1.5 the time is on `model.clock`, which doesn't redraw the editor
        PlayheadReader(clock: model.clock) { _ in timedBody }
    }

    @ViewBuilder private var timedBody: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                if let a = sound {
                    if a.isRobo {
                        RoboPanel(model: model, item: a)
                        Divider().overlay(Color.white.opacity(0.12))
                    }
                    strip(a)
                    notes(a)
                    Text(verbatim: note(a))
                        .font(.pFootnote.weight(.semibold)).foregroundStyle(Theme.muted)
                        .fixedSize(horizontal: false, vertical: true)
                    Divider().overlay(Color.white.opacity(0.12))
                }
                projectTempo
            }
            .padding(.horizontal, 20)
            .padding(.top, 4)
            .padding(.bottom, 12)
        }
        .scrollDismissesKeyboard(.immediately)
        .onAppear { bpmText = Self.format(model.project.tempo?.bpm ?? model.musicTempo?.bpm.rounded()) }
        .onChange(of: model.project.tempo?.bpm) { if !typing { bpmText = Self.format(model.project.tempo?.bpm) } }
    }

    // MARK: Project BPM

    private var tempo: ProjectTempo? { model.project.tempo }
    private var tempoOn: Bool { tempo?.on == true }

    private static func format(_ bpm: Double?) -> String {
        guard let b = bpm else { return "" }
        return b == b.rounded() ? String(Int(b)) : String(format: "%.2f", b).replacingOccurrences(of: #"0+$"#, with: "", options: .regularExpression)
    }

    private func commitTyped() {
        let v = Double(bpmText.replacingOccurrences(of: ",", with: ".").trimmingCharacters(in: .whitespaces))
        if let v, v > 0 { model.setTempo(bpm: v) }
        bpmText = Self.format(model.project.tempo?.bpm ?? v)
    }

    @ViewBuilder
    private var projectTempo: some View {
        Toggle(isOn: Binding(get: { tempoOn }, set: { on in
            if on, tempo == nil, let v = Double(bpmText.replacingOccurrences(of: ",", with: ".")), v > 0 {
                model.setTempo(bpm: v)
            } else {
                model.setTempoOn(on)
            }
            bpmText = Self.format(model.project.tempo?.bpm ?? Double(bpmText))
        })) {
            Text("Project BPM").font(.pSubheadline.weight(.bold)).foregroundStyle(.white)
        }
        .tint(Theme.accent)

        HStack(spacing: 8) {
            Text("Enter BPM manually").font(.pFootnote.weight(.semibold)).foregroundStyle(Theme.muted)
                .lineLimit(2).minimumScaleFactor(0.8)
            Spacer(minLength: 4)
            stepButton("minus") { model.setTempo(bpm: ((tempo?.bpm ?? 120) - 1).rounded()) }
            TextField("120", text: $bpmText)
                .keyboardType(.numbersAndPunctuation)
                .submitLabel(.done)
                .focused($typing)
                .multilineTextAlignment(.center)
                .font(.pTitle3.weight(.bold).monospacedDigit())
                .foregroundStyle(.white)
                .frame(width: 84, height: 40)
                .background(Theme.panel2, in: RoundedRectangle(cornerRadius: 10))
                .onSubmit(commitTyped)
                .onChange(of: typing) { if !typing { commitTyped() } }
            stepButton("plus") { model.setTempo(bpm: ((tempo?.bpm ?? 120) + 1).rounded()) }
        }

        HStack(spacing: 6) {
            wideButton(loc("Tap"), icon: "hand.tap") {
                if let bpm = tapper.tap(CACurrentMediaTime()) {
                    model.setTempo(bpm: (bpm * 10).rounded() / 10)
                    bpmText = Self.format(model.project.tempo?.bpm)
                }
                UIImpactFeedbackGenerator(style: .light).impactOccurred()
            }
            wideButton(loc("First beat here"), icon: "arrow.right.to.line") { model.tempoFirstBeatHere() }
        }

        if tempoOn, let t = tempo {
            HStack(spacing: 6) {
                stepButton("chevron.left") { model.nudgeTempo(-t.beat / 8) }
                Text(verbatim: String(format: loc("First beat at %@"), String(format: "%.2fs", t.offset)))
                    .font(.pFootnote.weight(.semibold).monospacedDigit()).foregroundStyle(Theme.muted)
                    .frame(maxWidth: .infinity)
                stepButton("chevron.right") { model.nudgeTempo(t.beat / 8) }
            }
            HStack(spacing: 6) {
                ForEach([2, 3, 4, 6], id: \.self) { n in
                    pill("\(n)/\(n == 6 ? 8 : 4)", lit: t.beatsPerBar == n) { model.setBeatsPerBar(n) }
                }
            }
            HStack(spacing: 6) {
                ForEach(BeatGrid.notes, id: \.self) { n in
                    pill("1/\(n)", lit: (t.note ?? 4) == n) { model.setTempoNote(n) }
                }
            }
        }
        Text(verbatim: tempoNote)
            .font(.pFootnote.weight(.semibold)).foregroundStyle(Theme.muted)
            .fixedSize(horizontal: false, vertical: true)
    }

    private var tempoNote: String {
        guard tempoOn else { return loc("Project BPM is off. Turn it on for a grid of beats and bars on the timeline.") }
        if sound.map({ $0.beatsOn == true }) == true {
            return loc("Cuts, texts and sounds snap to the project grid (it wins over the beats of the music).")
        }
        return loc("Cuts, texts and sounds snap to the grid.")
    }

    private func stepButton(_ icon: String, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: icon).font(.pSubheadline.weight(.bold)).foregroundStyle(.white)
                .frame(width: 40, height: 40)
                .background(Theme.panel2, in: Circle())
        }
        .buttonStyle(.plain)
    }

    private func wideButton(_ title: String, icon: String, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Label(title, systemImage: icon)
                .font(.pSubheadline.weight(.bold))
                .lineLimit(1).minimumScaleFactor(0.7)
                .foregroundStyle(.white)
                .frame(maxWidth: .infinity, minHeight: 40)
                .background(Theme.panel2, in: Capsule())
        }
        .buttonStyle(.plain)
    }

    /// Off, then 1/1 to 1/16 (lime: the one in use).
    private func notes(_ a: AudioItem) -> some View {
        let on = a.beatsOn == true
        let current = a.beatNote ?? 4
        return HStack(spacing: 6) {
            pill(loc("Off"), lit: !on) { model.setBeats(false) }
            ForEach(BeatGrid.notes, id: \.self) { n in
                pill("1/\(n)", lit: on && current == n) { model.setBeatNote(n) }
            }
        }
    }

    private func pill(_ title: String, lit: Bool, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(verbatim: title)
                .font(.pSubheadline.weight(.bold).monospacedDigit())
                .lineLimit(1).minimumScaleFactor(Device.mac ? max(0.7, 0.9) : 0.7)
                .foregroundStyle(lit ? .black : .white)
                .frame(maxWidth: .infinity, minHeight: 40)
                .background(lit ? Theme.accent : Theme.panel2, in: Capsule())
        }
        .buttonStyle(.plain)
    }

    /// The sound from the bar at (or before) the playhead, 4 bars long, with its marks.
    private func strip(_ a: AudioItem) -> some View {
        let beats = cache.beats(a.file) ?? []
        let sp = max(a.speed, 0.01)
        // where the playhead is in the file (the sound's start when the playhead is outside it)
        let here = a.inPoint + max(0, min(model.currentTime - a.start, a.duration)) * sp
        let gap = beats.count > 1 ? (beats[beats.count - 1] - beats[0]) / Double(beats.count - 1) : 0.5
        let barStart: Double = {
            guard !beats.isEmpty else { return a.inPoint }
            let k = (beats.lastIndex { $0 <= here + 0.01 } ?? 0)
            let bar = k - k % 4
            return max(a.inPoint, beats[bar])
        }()
        let fileEnd = a.inPoint + a.duration * sp
        let length = max(0.5, min(gap * 16, fileEnd - barStart))   // file seconds shown
        return GeometryReader { g in
            let px = g.size.width / CGFloat(length / sp)
            ZStack(alignment: .topLeading) {
                Theme.accent.opacity(0.85)
                if let peaks = waves.peaks(a.file) {
                    WaveformShape(peaks: peaks, from: barStart, length: length).fill(Color.black.opacity(0.55))
                }
                if a.beatsOn == true, !beats.isEmpty {
                    BeatTicks(beats: beats, note: a.beatNote ?? 4, from: barStart, speed: sp, length: length / sp, px: px)
                        .fill(Color.black)
                        .scaleEffect(x: 1, y: 2.2, anchor: .top)   // taller notches here, easier to count
                }
                if model.currentTime >= a.start && model.currentTime <= a.end {
                    let x = CGFloat((here - barStart) / sp) * px
                    if x >= 0 && x <= g.size.width {
                        Rectangle().fill(.white).frame(width: 2).offset(x: x - 1)
                    }
                }
            }
        }
        .frame(height: 64)
        .clipShape(RoundedRectangle(cornerRadius: 10))
        .overlay {
            if a.beatsOn == true && cache.reading.contains(a.file) {
                ProgressView().tint(.black)
            }
        }
    }

    private func note(_ a: AudioItem) -> String {
        guard a.beatsOn == true else { return loc("Beats are off: no marks, nothing snaps to them.") }
        if cache.reading.contains(a.file) { return loc("Finding the beats…") }
        guard let b = cache.beats(a.file), b.count >= 4 else { return loc("No steady beat found in this sound.") }
        let bpm = 60 * Double(b.count - 1) / max(b.last! - b.first!, 0.01)
        return String(format: loc("%d BPM. Cuts, texts and sounds snap to the marks."), Int(bpm.rounded()))
    }
}
