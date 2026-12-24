import SwiftUI
@testable import Bombocut

// The BPM of the project and the beats of music (Beats on the iPhone): a grid on the timeline that everything catches at.

/// The BPM of the whole project, on the right when nothing is selected.
struct TempoPart: View {
    let s: Session
    var body: some View {
        Fold(tool: .tempo, changed: s.p.tempo?.on == true, reset: { s.change(Tool.tempo.name, still: true) { $0.tempo = nil } }, fixed: true) { TempoRows(s: s) }
    }
}

/// `of`: the sounds that are selected, their music comes first.
struct TempoRows: View {
    let s: Session
    var of: Set<UUID> = []
    @ObservedObject private var beats = BeatCache.shared
    @State private var taps = TapTempo()

    private func set(_ body: @escaping (inout ProjectTempo) -> Void) {
        let new = made
        s.change(Tool.tempo.name, still: true) { q in var t = q.tempo ?? new; body(&t); q.tempo = t }
    }
    /// The first grid of a project: that of its music, or 120.
    private var made: ProjectTempo { s.p.songTempo(of).map { .on($0) } ?? ProjectTempo(bpm: 120, offset: 0) }

    var body: some View {
        let t = s.p.tempo, on = t?.on == true, song = s.p.songTempo(of), first = s.p.songs(of).first
        SwitchRow(title: L("Grid of beats on the timeline", "Mřížka dob na timeline"), on: on, note: on ? L("Cuts, texts and sounds catch at it.", "Střihy, texty a zvuky se na ni přichytí.") : nil) { v in set { $0.on = v } }
        HStack(spacing: 6) {
            Text("BPM").font(.system(size: 12.5)).foregroundStyle(Ink.soft)
            Spacer(minLength: 4)
            step("minus", L("Slower by 1", "O 1 pomaleji")) { set { $0.bpm = ProjectTempo.clamped(($0.bpm - 1).rounded()); $0.on = true } }
            BPMField(value: t?.bpm ?? song?.bpm.rounded() ?? 120) { v in set { $0.bpm = v; $0.on = true } }
            step("plus", L("Faster by 1", "O 1 rychleji")) { set { $0.bpm = ProjectTempo.clamped(($0.bpm + 1).rounded()); $0.on = true } }
        }.frame(height: 30)
        HStack(spacing: 6) {
            wide(loc("Tap"), "hand.tap", L("Click in the rhythm of the music and it counts the BPM", "Klikej do rytmu hudby a BPM se spočítá")) { if let v = taps.tap(CACurrentMediaTime()) { set { $0.bpm = (v * 10).rounded() / 10; $0.on = true } } }
            wide(loc("First beat here"), "arrow.right.to.line", L("A bar begins at the playhead", "Takt začne na playheadu")) { let at = s.stage.time; set { $0.offset = ProjectTempo.tidyOffset(at, bpm: $0.bpm, beatsPerBar: $0.beatsPerBar); $0.on = true } }
        }.frame(height: 32)
        if let song, let x = song.bpm.rounded() == t?.bpm && on && lies(song, t!) ? nil : song {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text("\(x.name): \(ProjectTempo.written(x.bpm.rounded())) BPM").font(.small).foregroundStyle(Ink.soft).lineLimit(1).truncationMode(.middle)
                Spacer(minLength: 4)
                Button(L("By the music", "Podle hudby")) { set { $0 = .on(x, like: $0) } }.buttonStyle(Plain()).help(L("The grid lies on the beats of this music", "Mřížka se položí na doby téhle hudby"))
            }
        } else if song == nil, let first {
            if beats.known(first.file) == nil { HStack(spacing: 6) { ProgressView().controlSize(.mini); Text(L("Listening to the rhythm of the music…", "Poslouchám rytmus hudby…")).font(.small).foregroundStyle(Ink.soft) } } else {
                Text(loc("No steady beat found in this sound.")).font(.small).foregroundStyle(Ink.soft).fixedSize(horizontal: false, vertical: true)
            }
        }
        if on, let t {
            HStack(spacing: 6) {
                Text(L("First beat", "První doba")).font(.system(size: 12.5)).foregroundStyle(Ink.soft)
                Spacer(minLength: 4)
                step("chevron.left", L("A little earlier", "Kousek dřív")) { nudge(-1) }
                Text(String(format: "%.2f s", locale: Locale(identifier: Tongue.czech ? "cs" : "en"), t.offset)).font(.system(size: 12).monospacedDigit()).foregroundStyle(Ink.text).frame(minWidth: 46)
                step("chevron.right", L("A little later", "Kousek později")) { nudge(1) }
            }.frame(height: 30)
            Named(name: L("Bar", "Takt")) { Choice(pick: Binding { t.beatsPerBar } set: { v in set { $0.beatsPerBar = v } }, all: [2, 3, 4, 6].map { ($0, "\($0)/\($0 == 6 ? 8 : 4)") }, wide: true) }
            Named(name: L("Marks", "Značky")) { NotePick(note: t.note ?? 4) { v in set { $0.note = v == 4 ? nil : v } } }
        }
        Color.clear.frame(height: 0).task(id: first?.file) { if let f = first?.file { _ = BeatCache.shared.beats(f) } }
    }
    private func nudge(_ d: Double) { set { $0.offset = ProjectTempo.tidyOffset($0.offset + d * $0.beat / 8, bpm: $0.bpm, beatsPerBar: $0.beatsPerBar) } }
    /// The grid is on this music already.
    private func lies(_ x: SongTempo, _ t: ProjectTempo) -> Bool { abs(t.nearest(x.first, note: 1) - x.first) < 0.02 }

    /// Half of the panel.
    private func wide(_ name: String, _ icon: String, _ help: String, _ go: @escaping () -> Void) -> some View {
        Button(action: go) { Label(name, systemImage: icon).minimumScaleFactor(0.75).frame(maxWidth: .infinity) }.buttonStyle(Plain()).help(help)
    }
    private func step(_ icon: String, _ name: String, _ go: @escaping () -> Void) -> some View {
        Button(action: go) { Image(systemName: icon).font(.system(size: 11, weight: .semibold)).frame(width: 12, height: 14) }.buttonStyle(Plain(bare: true)).help(name).accessibilityLabel(name)
    }
}

/// A name with something wide under it.
struct Named<Content: View>: View {
    let name: String
    @ViewBuilder let content: Content
    var body: some View { VStack(alignment: .leading, spacing: 4) { Text(name).font(.system(size: 12.5)).foregroundStyle(Ink.soft); content }.padding(.top, 2) }
}

/// How often there is a mark, in notes: 1/1 is a bar, 1/4 every beat.
struct NotePick: View {
    /// nil: they don't have the same.
    let note: Int?
    let set: (Int) -> Void
    var body: some View { Choice(pick: Binding { note ?? 0 } set: { set($0) }, all: BeatGrid.notes.map { ($0, "1/\($0)") }, wide: true) }
}

/// The number of a tempo, to be written over.
private struct BPMField: View {
    let value: Double, set: (Double) -> Void
    @State private var text = ""
    @State private var was: String?
    @State private var id = UUID()
    @FocusState private var typing: Bool
    var body: some View {
        TextField("", text: $text).textFieldStyle(.plain).multilineTextAlignment(.center).font(.system(size: 14, weight: .semibold).monospacedDigit()).focused($typing)
            .frame(width: 58, height: 26).background(RoundedRectangle(cornerRadius: 6).fill(typing ? Ink.control : .clear)).overlay(RoundedRectangle(cornerRadius: 6).stroke(typing ? Ink.pick : Ink.line))
            .contentShape(Rectangle()).onTapGesture { typing = true }.accessibilityLabel("BPM")
            .onAppear { text = shown }.onChange(of: value) { if !typing { text = shown } }
            .onSubmit { keep(); typing = false }.onExitCommand { was = nil; typing = false }
            .onChange(of: typing) { _, on in
                if on { was = text; Keys.writing = .init(id: id, leaves: true) { keep() }; Keys.pickNumber() } else { keep(); Keys.wrote(id); was = nil; text = shown }
            }
    }
    private var shown: String { ProjectTempo.written(value).replacingOccurrences(of: ".", with: Tongue.czech ? "," : ".") }
    private func keep() {
        guard let before = was, before != text else { return }
        was = text
        if let v = Double(text.replacingOccurrences(of: ",", with: ".").trimmingCharacters(in: .whitespaces)), v > 0 { set(ProjectTempo.clamped(v)) }
    }
}

/// The marks of the music that is selected, and under them the BPM of the project, as on the iPhone.
struct BeatRows: View {
    let s: Session, all: [AudioItem]
    let set: (@escaping (inout AudioItem) -> Void) -> Void
    @ObservedObject private var beats = BeatCache.shared
    var body: some View {
        let on = all.filter { $0.beatsOn == true }, a = on.first ?? all[0], notes = Set(on.map { $0.beatNote ?? 4 })
        if let b = beats.known(a.file) {
            if b.count < 4 { Text(loc("No steady beat found in this sound.")).font(.small).foregroundStyle(Ink.soft).fixedSize(horizontal: false, vertical: true) } else {
                Named(name: L("Marks", "Značky")) { NotePick(note: notes.count == 1 ? notes.first : nil) { v in set { $0.beatNote = v == 4 ? nil : v } } }
                let bpm = Int(Project.tempo(of: a, b).bpm.rounded())
                Text(s.p.tempo?.on == true ? L("\(bpm) BPM. The grid of the project is on, so things catch at that one.", "\(bpm) BPM. Mřížka projektu je zapnutá, věci se teď chytají na ni.") : L("\(bpm) BPM. Cuts, texts and sounds catch at the marks.", "\(bpm) BPM. Střihy, texty i zvuky se na značky přichytí."))
                    .font(.small).foregroundStyle(Ink.soft).fixedSize(horizontal: false, vertical: true)
            }
        } else { HStack(spacing: 6) { ProgressView().controlSize(.mini); Text(loc("Finding the beats…")).font(.small).foregroundStyle(Ink.soft) }.task(id: a.file) { _ = beats.beats(a.file) } }
        Text(loc("Project BPM")).font(.system(size: 11.5, weight: .medium)).foregroundStyle(Ink.faint).padding(.top, 8)
        TempoRows(s: s, of: Swift.Set(all.map(\.id)))
    }
}

// MARK: - On the timeline

/// The grid of the project: a faint line on every beat, a stronger one on bars, and a small notch over each bar on the
/// ruler. Seen from afar the finer ones go away first.
final class TempoGrid {
    let lines = CALayer(), notches = CAShapeLayer()
    private let levels = [CAShapeLayer(), CAShapeLayer(), CAShapeLayer()]
    private var was: (ProjectTempo, CGFloat, Double, CGSize, Double)?

    init() {
        for l in [lines, notches] + levels as [CALayer] { l.actions = Box.still }
        levels.forEach(lines.addSublayer)
        (lines.isHidden, notches.isHidden) = (true, true)
    }
    func show(_ t: ProjectTempo?, ox: CGFloat, px: Double, size: CGSize, from top: CGFloat, end: Double) {
        let least = t.map { $0.on ? $0.least(px: px) : 3 } ?? 3
        (lines.isHidden, notches.isHidden) = (least > 2, least > 2)
        guard let t, least < 3 else { return }
        for (k, l) in levels.enumerated() { l.fillColor = Ink.nsText.withAlphaComponent([0.05, 0.1, 0.24][k]).cgColor }
        notches.fillColor = Ink.nsPick.cgColor
        if let w = was, w.0 == t, w.1 == ox, w.2 == px, w.3 == size, w.4 == end { return }
        was = (t, ox, px, size, end)
        let paths = [CGMutablePath(), CGMutablePath(), CGMutablePath()], top2 = CGMutablePath()
        for m in t.marks(from: max(0, Double(ox) / px), to: min(end, Double(ox + size.width) / px)) where m.level >= least {
            let x = (CGFloat(m.t * px) - ox).rounded()
            paths[m.level].addRect(CGRect(x: x, y: top, width: 1, height: max(0, size.height - top)))
            if m.level == 2 { top2.addRect(CGRect(x: x - 0.5, y: 0, width: 2, height: 6)) }
        }
        for (k, l) in levels.enumerated() { l.path = paths[k] }
        notches.path = top2
    }
}

extension CGMutablePath {
    /// The beats of a sound along the bottom of its box: a bar the highest, what is between beats the lowest. From afar only
    /// beats, then only bars.
    @MainActor func add(beatsOf a: AudioItem, shifted by: Double, px: Double, seen: ClosedRange<CGFloat>, high: CGFloat) {
        guard let found = BeatCache.shared.known(a.file), found.count > 1 else { return }
        let sp = max(a.speed, 0.01), note = a.beatNote ?? 4, one = (found.last! - found.first!) / Double(found.count - 1) / sp * px
        let least = one / Double(max(1, note / 4)) >= 5 ? 0 : one >= 5 ? 1 : 2
        for m in BeatGrid.marks(found, note: note) where m.level >= least {
            let t = a.start + (m.s - a.inPoint) / sp, x = CGFloat((t - by) * px)
            guard t >= a.start - 1e-6, t <= a.end + 1e-6, seen.contains(x) else { continue }
            let w: CGFloat = m.level == 2 ? 2.5 : m.level == 1 ? 1.5 : 1, h: CGFloat = m.level == 2 ? 11 : m.level == 1 ? 7 : 4
            addRect(CGRect(x: x - w / 2, y: high - h, width: w, height: h))
        }
    }
}
