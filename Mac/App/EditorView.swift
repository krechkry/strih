import AVFoundation
import SwiftUI
@testable import Bombocut

/// The editor: footage, captions, music and effects on the left, the picture in the middle, what is selected on the
/// right, the timeline under it all.
struct EditorView: View {
    let s: Session
    @AppStorage("macLeft") private var left = 350.0
    @AppStorage("macRight") private var right = 312.0
    /// 0: a part of the window, until the line is dragged
    @AppStorage("macTimeline") private var down = 0.0

    var body: some View {
        GeometryReader { g in
            let tall = Double(g.size.height), wide = Double(g.size.width), auto: Double = min(330, max(236, tall * 0.36)), wish: Double = down == 0 ? auto : down
            let low: Double = min(max(190, wish), tall - 312)
            VStack(spacing: 0) {
                TopBar(s: s)
                HStack(spacing: 0) {
                    LeftPanel(s: s).frame(width: min(max(300, left), wide * 0.4))
                    Divide(value: $left, across: true, sign: 1, range: 300...560)
                    VStack(spacing: 0) {
                        Picture(s: s)
                        PlayBar(s: s)
                    }.background(Ink.back, ignoresSafeAreaEdges: [])
                    Divide(value: $right, across: true, sign: -1, range: 270...460)
                    Inspector(s: s).frame(width: min(max(270, right), wide * 0.34))
                }.frame(maxHeight: .infinity)
                Divide(value: Binding { low } set: { down = $0 }, across: false, sign: -1, range: 190...700)
                TimelineBar(s: s)
                ZStack {
                    TimelineHost(s: s)
                    if s.p.clips.isEmpty {
                        Text(L("Drop footage here, or press \"+\" on a shot", "Přetáhni sem záběry, nebo na záběru klikni na plus"))
                            .font(.system(size: 14)).foregroundStyle(Ink.faint).allowsHitTesting(false)
                    }
                }.frame(height: low - 42)
            }
        }
        .background(Ink.panel, ignoresSafeAreaEdges: [])
        .overlay(alignment: .topTrailing) { if s.showsClaude { ClaudePanel(s: s).padding(.top, 58).padding(.trailing, 14).transition(.opacity) } }
        .overlay { if s.fullPicture { FullPicture(s: s) } }
        .overlay { if let e = s.export { ExportCard(s: s, e: e) } }
    }
}

/// The line between two panels, draggable.
struct Divide: View {
    @Binding var value: Double
    let across: Bool, sign: Double, range: ClosedRange<Double>
    @State private var began: Double?
    var body: some View {
        Rectangle().fill(Ink.line).frame(width: across ? 1 : nil, height: across ? nil : 1)
            .overlay {
                Color.clear.frame(width: across ? 9 : nil, height: across ? nil : 9).contentShape(Rectangle())
                    .onHover { $0 ? (across ? NSCursor.resizeLeftRight : .resizeUpDown).push() : NSCursor.pop() }
                    .gesture(DragGesture(minimumDistance: 1, coordinateSpace: .global).onChanged { d in
                        let b = began ?? value
                        began = b
                        value = range.clamp(b + sign * (across ? d.translation.width : d.translation.height))
                    }.onEnded { _ in began = nil })
            }
            .zIndex(5)
    }
}

// MARK: The top

struct TopBar: View {
    let s: Session
    @State private var naming = false
    @State private var name = ""
    @FocusState private var typing: Bool

    static func shape(_ c: Canvas) -> String {
        c.aspect < 0.98 ? L("Vertical", "Na výšku") : c.aspect > 1.02 ? L("Horizontal", "Na šířku") : L("Square", "Čtverec")
    }

    var body: some View {
        ZStack {
            DragStrip()
            HStack(spacing: 10) {
                Button { Desk.shared.goHome() } label: { Label(L("Projects", "Projekty"), systemImage: "chevron.left") }.buttonStyle(Plain(bare: true)).help("⌘W")
                VStack(alignment: .leading, spacing: 0) {
                    if naming {
                        TextField("", text: $name).textFieldStyle(.plain).font(.system(size: 13, weight: .semibold)).frame(width: 220).focused($typing)
                            .onSubmit { done() }.onExitCommand { naming = false }.onChange(of: typing) { _, on in if !on { done() } }
                    } else {
                        Text(s.p.name).font(.system(size: 13, weight: .semibold)).lineLimit(1).frame(maxWidth: 260, alignment: .leading).fixedSize(horizontal: true, vertical: false)
                            .onTapGesture { name = s.p.name; naming = true; typing = true }.help(L("Click to rename", "Kliknutím přejmenuješ"))
                    }
                    Text(s.saved ? L("Saved", "Uloženo") : L("Saving…", "Ukládám…")).font(.system(size: 10.5)).foregroundStyle(Ink.faint)
                }.padding(.trailing, 4)
                ShapeMenu(s: s)
                Button { s.undo() } label: { Image(systemName: "arrow.uturn.backward") }.buttonStyle(Plain(bare: true)).disabled(!s.canUndo)
                    .help([Act.undo.title, s.undoName].compactMap { $0 }.joined(separator: ": ")).accessibilityLabel(Act.undo.title)
                Button { s.redo() } label: { Image(systemName: "arrow.uturn.forward") }.buttonStyle(Plain(bare: true)).disabled(!s.canRedo).help([Act.redo.title, s.redoName].compactMap { $0 }.joined(separator: ": ")).accessibilityLabel(Act.redo.title)
                Spacer(minLength: 20).allowsHitTesting(false)
                if !s.picks.isEmpty || !s.aside.isEmpty {
                    Button(L("Clips from the interview", "Klipy z rozhovoru")) { Desk.shared.talkInstead() }.buttonStyle(Plain()).help(L("Back to the text with what is marked", "Zpátky k textu s označenými místy"))
                }
                ClaudeButton(s: s)
                Button { s.openExport() } label: { Label("Export", systemImage: "square.and.arrow.up") }.buttonStyle(Main()).disabled(s.p.clips.isEmpty).help("⌘E")
            }
            .padding(.leading, 86).padding(.trailing, 14)
        }
        .frame(height: 52)
        .overlay(alignment: .bottom) { Rectangle().fill(Ink.line).frame(height: 1) }
    }
    private func done() {
        guard naming else { return }
        naming = false
        let n = name.trimmingCharacters(in: .whitespacesAndNewlines)
        if !n.isEmpty, n != s.p.name { s.change(L("Rename", "Přejmenovat")) { $0.name = n } }
    }
}

struct ShapeMenu: View {
    let s: Session
    private struct Shape: Identifiable { var w: Double; var h: Double; var name: String; var id: String { name } }
    private var all: [Shape] {
        [Shape(w: 9, h: 16, name: L("Vertical 9:16", "Na výšku 9:16")), Shape(w: 4, h: 5, name: L("Vertical 4:5", "Na výšku 4:5")), Shape(w: 1, h: 1, name: L("Square 1:1", "Čtverec 1:1")),
         Shape(w: 16, h: 9, name: L("Horizontal 16:9", "Na šířku 16:9")), Shape(w: 21, h: 9, name: L("Cinema 21:9", "Kino 21:9"))]
    }
    private var now: String {
        let c = s.p.canvas
        return all.first { abs($0.w / $0.h - c.aspect) < 0.005 }?.name ?? TopBar.shape(c)
    }
    var body: some View {
        Menu {
            ForEach(all) { o in
                Button(o.name) { s.shape(o.w, o.h) }
            }
        } label: { Pull(text: now) }.menuStyle(.button).buttonStyle(Plain()).fixedSize()
    }
}

// MARK: The picture

struct Picture: View {
    let s: Session
    static func place(_ p: Project, in size: CGSize) -> CGRect { AVMakeRect(aspectRatio: CGSize(width: p.canvas.aspect, height: 1), insideRect: CGRect(origin: .zero, size: size).insetBy(dx: 18, dy: 14)) }
    var body: some View {
        GeometryReader { g in
            let r = Self.place(s.p, in: g.size)
            ZStack(alignment: .topLeading) {
                Color.clear
                Rectangle().fill(.black).frame(width: r.width, height: r.height).offset(x: r.minX, y: r.minY)
                if !s.fullPicture { StageHost(s: s, picture: r) }
                if let k = s.peek { PeekPicture(s: s, peek: k).frame(width: g.size.width, height: g.size.height) }
                if s.p.clips.isEmpty && s.p.overlays.isEmpty {
                    let ready = s.shots.filter { $0.kind != .sound }
                    VStack(spacing: 14) {
                        if ready.isEmpty {
                            Text(L("Nothing here yet", "Zatím tu nic není")).font(.head).foregroundStyle(.white)
                            Button(L("Add footage…", "Přidat záběry…")) { s.chooseFiles() }.buttonStyle(Main(big: true))
                        } else {
                            Text(L("Drag footage down to the timeline", "Přetáhni záběry dolů na timeline")).font(.head).foregroundStyle(.white).multilineTextAlignment(.center)
                            Button(ready.count == 1 ? L("Put it into the video", "Dát ho do videa") : L("Put all \(ready.count) into the video", "Dát do videa všechny (\(ready.count))")) { s.put(ready, at: 0, how: .end) }.buttonStyle(Main(big: true))
                        }
                    }.padding(12).frame(width: r.width, height: r.height).offset(x: r.minX, y: r.minY)
                }
                if let why = s.stage.problem {
                    Label(why, systemImage: "exclamationmark.triangle.fill").font(.body13).foregroundStyle(.white).padding(12)
                        .background(RoundedRectangle(cornerRadius: 8).fill(.black.opacity(0.7))).frame(width: g.size.width, height: g.size.height)
                }
            }
        }
    }
}

/// While an edge is dragged: the two frames that meet at the cut.
struct PeekPicture: View {
    let s: Session, peek: Peek
    var body: some View {
        HStack(spacing: 10) {
            side(peek.left, s.frames.left, L("ends here", "končí tady"))
            side(peek.right, s.frames.right, L("starts here", "začíná tady"))
        }.padding(16).background(Ink.back, ignoresSafeAreaEdges: [])
    }
    private func side(_ f: Peek.Side?, _ i: CGImage?, _ what: String) -> some View {
        VStack(spacing: 8) {
            ZStack {
                Color.black
                if f != nil, let i { Image(decorative: i, scale: 1).resizable().aspectRatio(contentMode: .fit) }
            }.aspectRatio(s.p.canvas.aspect, contentMode: .fit).clipShape(RoundedRectangle(cornerRadius: 4))
                .overlay(RoundedRectangle(cornerRadius: 4).stroke(f?.moves == true ? Ink.pick : .clear, lineWidth: 2))
            Text(f.map { "\($0.name) \(what)" } ?? " ").font(.small).foregroundStyle(Ink.soft).lineLimit(1)
        }.frame(maxWidth: .infinity)
    }
}

struct PlayBar: View {
    let s: Session
    var body: some View {
        ZStack {
            HStack {
                (Text(s.stage.time.clock).foregroundStyle(Ink.text) + Text(s.stage.playing ? "" : s.stage.inSecond).foregroundStyle(Ink.soft) + Text(" / " + s.stage.length.clock).foregroundStyle(Ink.faint))
                    .font(.system(size: 12.5, weight: .medium).monospacedDigit())
                if s.stage.building { ProgressView().controlSize(.mini).padding(.leading, 6) }
                Spacer()
                LoudMenu(s: s)
                GuideButton(s: s)
                Button { s.fullPicture = true } label: { Image(systemName: "arrow.up.left.and.arrow.down.right") }.buttonStyle(Plain(bare: true))
                    .help(Act.full.title + " (F)").accessibilityLabel(Act.full.title)
            }
            HStack(spacing: 6) {
                key("backward.frame.fill", Act.stepBack)
                Button { s.stage.toggle() } label: { Image(systemName: s.stage.playing ? "pause.fill" : "play.fill").font(.system(size: 19)).frame(width: 34, height: 30).contentShape(Rectangle()) }
                    .buttonStyle(.plain).help(Act.play.title + " (" + Act.play.keyName + ")").accessibilityLabel(s.stage.playing ? L("Pause", "Zastavit") : L("Play", "Přehrát"))
                key("forward.frame.fill", Act.stepOn)
            }
        }.padding(.horizontal, 16).frame(height: 44)
    }
    private func key(_ icon: String, _ a: Act) -> some View {
        Button { a.run() } label: { Image(systemName: icon).font(.system(size: 13)) }.buttonStyle(Plain(bare: true)).help("\(a.title) (\(a.keyName))").accessibilityLabel(a.title)
    }
}

private struct LoudMenu: View {
    let s: Session
    @State private var open = false
    var body: some View {
        Button { open.toggle() } label: { Image(systemName: s.stage.volume == 0 ? "speaker.slash.fill" : "speaker.wave.2.fill") }.buttonStyle(Plain(bare: true))
            .help(L("How loud it plays here (the video itself doesn't change)", "Jak nahlas to hraje tady (video se nemění)")).accessibilityLabel(L("Volume", "Hlasitost"))
            .popover(isPresented: $open, arrowEdge: .top) {
                Slide(value: Binding { Double(s.stage.volume) } set: { s.stage.volume = Float($0) }, range: 0...1).frame(width: 140).padding(12)
            }
    }
}

/// Where Instagram, TikTok and YouTube put their buttons and texts over a vertical video.
private struct GuideButton: View {
    let s: Session
    var body: some View {
        if s.p.canvas.aspect < 0.8 {
            Button { s.guides.toggle() } label: { Image(systemName: "rectangle.portrait.inset.filled").foregroundStyle(s.guides ? Ink.pick : Ink.soft) }.buttonStyle(Plain(bare: true))
                .help(L("Show what the buttons on Instagram and TikTok cover", "Ukázat, co na Instagramu a TikToku zakryjí tlačítka")).accessibilityLabel(L("Safe zones", "Bezpečná zóna"))
        }
    }
}

struct FullPicture: View {
    let s: Session
    var body: some View {
        ZStack(alignment: .bottom) {
            Color.black
            GeometryReader { g in
                StageHost(s: s, picture: AVMakeRect(aspectRatio: CGSize(width: s.p.canvas.aspect, height: 1), insideRect: CGRect(origin: .zero, size: g.size)))
            }
            HStack(spacing: 14) {
                Button { s.stage.toggle() } label: { Image(systemName: s.stage.playing ? "pause.fill" : "play.fill") }.buttonStyle(Plain(big: true))
                Button(L("Back", "Zpátky")) { s.fullPicture = false }.buttonStyle(Plain(big: true)).help("Esc")
            }.padding(24)
        }.ignoresSafeArea()
    }
}

// MARK: Over the timeline

struct TimelineBar: View {
    let s: Session
    var body: some View {
        HStack(spacing: 8) {
            Button { s.split() } label: { Label(L("Cut", "Rozdělit"), systemImage: "scissors") }.buttonStyle(Plain()).help("\(Act.split.title) (\(Act.split.keyName))").accessibilityLabel(Act.split.title).disabled(s.p.clips.isEmpty)
            Button { s.addText() } label: { Label("Text", systemImage: "textformat") }.buttonStyle(Plain()).help("\(Act.text.title) (\(Act.text.keyName))").accessibilityLabel(Act.text.title)
            Button { s.snapping.toggle() } label: {
                HStack(spacing: 7) { Text(Act.snap.title).font(.system(size: 12.5)).foregroundStyle(Ink.soft); Knob(on: s.snapping) }.contentShape(Rectangle())
            }.buttonStyle(.plain).accessibilityAddTraits(s.snapping ? .isSelected : []).padding(.leading, 10).help(L("Things snap to cuts and to the playhead (N)", "Věci se přichytávají ke střihům a k playheadu (N)")).accessibilityLabel(Act.snap.title)
            Button { s.closeGaps.toggle() } label: {
                HStack(spacing: 7) { Text(Act.close.title).font(.system(size: 12.5)).foregroundStyle(Ink.soft); Knob(on: s.closeGaps) }.contentShape(Rectangle())
            }.buttonStyle(.plain).accessibilityLabel(Act.close.title).accessibilityAddTraits(s.closeGaps ? .isSelected : []).padding(.leading, 10).help(L("When you delete or shorten something, the rest moves up. Music stays.", "Když něco smažeš nebo zkrátíš, zbytek se dosune. Hudba zůstane stát."))
            if s.range != nil {
                HStack(spacing: 6) {
                    Text(L("Marked \(((s.range!.upperBound - s.range!.lowerBound)).secs)", "Označeno \(((s.range!.upperBound - s.range!.lowerBound)).secs)")).font(.system(size: 12.5)).foregroundStyle(Ink.soft)
                    Button { s.range = nil } label: { Image(systemName: "xmark") }.buttonStyle(Plain(bare: true)).accessibilityLabel(Act.markNone.title)
                }.padding(.leading, 12)
            }
            Spacer()
            Slide(value: Binding { s.zoom.level } set: { s.zoom.level = $0 }, range: 0...1).frame(width: 130).accessibilityLabel(L("Zoom", "Přiblížení"))
            Button(L("Fit", "Celé")) { s.zoom.fit() }.buttonStyle(Plain(bare: true)).help("\(Act.fit.title) (\(Act.fit.keyName))")
        }
        .padding(.horizontal, 12).frame(height: 42)
        .overlay(alignment: .bottom) { Rectangle().fill(Ink.line).frame(height: 1) }
    }
}

/// How much of the timeline is seen. The timeline itself knows the numbers.
@MainActor @Observable
final class Zoom {
    fileprivate(set) var px = 80.0
    @ObservationIgnored weak var view: TimelineView?
    func set(_ p: Double) { px = p }
    /// 0: all of it, 1: single frames
    var level: Double {
        get { guard let v = view else { return 0 }; let r = v.pxRange; return max(0, min(1, log(px / r.lowerBound) / log(max(1.01, r.upperBound / r.lowerBound)))) }
        set { guard let v = view else { return }; let r = v.pxRange; v.zoom(to: r.lowerBound * pow(r.upperBound / r.lowerBound, newValue), about: nil) }
    }
    func fit() { view?.fit() }
    func by(_ f: Double) { view?.zoom(to: px * f, about: nil) }
}

// MARK: Small parts

struct Flip: ToggleStyle {
    func makeBody(configuration c: Configuration) -> some View {
        Button { c.isOn.toggle() } label: { Knob(on: c.isOn) }.buttonStyle(.plain).accessibilityAddTraits(c.isOn ? .isSelected : [])
    }
}

/// What a switch looks like.
struct Knob: View {
    let on: Bool
    var body: some View {
        Capsule().fill(on ? Ink.lime : Ink.raised).frame(width: 30, height: 17)
            .overlay(alignment: on ? .trailing : .leading) { Circle().fill(on ? Ink.onLime : Ink.text).padding(2.5) }
            .animation(.easeOut(duration: 0.12), value: on)
    }
}

/// A slider in the window's look. `began`/`ended`: one step back for one drag.
struct Slide: View {
    @Binding var value: Double
    let range: ClosedRange<Double>
    /// the value a double click goes back to, and the one the line fills from
    var zero: Double?
    var ended: (() -> Void)?
    @State private var over = false
    var body: some View {
        GeometryReader { g in
            let w = g.size.width - 14, span = range.upperBound - range.lowerBound
            let x = w * (range.clamp(value) - range.lowerBound) / span, z = w * ((zero.map { range.clamp($0) } ?? range.lowerBound) - range.lowerBound) / span
            ZStack(alignment: .leading) {
                Capsule().fill(Ink.raised).frame(height: 4)
                Capsule().fill(Ink.soft).frame(width: abs(x - z), height: 4).offset(x: 7 + min(x, z))
                Circle().fill(Ink.text).frame(width: over ? 15 : 14, height: over ? 15 : 14).offset(x: x)
            }
            .frame(maxHeight: .infinity).contentShape(Rectangle())
            .onHover { over = $0 }
            .gesture(DragGesture(minimumDistance: 0).onChanged { d in
                var v = range.lowerBound + span * Double(min(max(0, d.location.x - 7), w) / w)
                if let zero, abs(v - zero) < span * 0.02 { v = zero }
                value = v
            }.onEnded { _ in ended?() })
            .simultaneousGesture(TapGesture(count: 2).onEnded { if let zero { value = zero; ended?() } })
        }.frame(height: 20)
        .accessibilityElement().accessibilityValue(String(format: "%.2f", value))
        .accessibilityAdjustableAction { d in value = range.clamp(value + (d == .increment ? 1 : -1) * (range.upperBound - range.lowerBound) / 20); ended?() }
    }
}
