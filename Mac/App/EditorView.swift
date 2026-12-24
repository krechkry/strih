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
    /// The narrowest the player gets.
    private static let player = 506.0

    var body: some View {
        GeometryReader { g in
            let tall = Double(g.size.height), wide = Double(g.size.width), auto: Double = min(346, max(284, tall * 0.37)), wish: Double = down == 0 ? auto : down
            let low: Double = min(max(206, wish), tall - 312)
            // (as wide as they are from the start they give way to the picture in a small window),
            // and it always keeps the room Play and what is around it need.
            let l0: Double = left == 350 ? min(left, wide * 0.27) : left, r0: Double = right == 312 ? min(right, wide * 0.24) : right
            let l: Double = max(300, min(l0, wide * 0.4, wide - 272 - Self.player)), r: Double = max(270, min(r0, wide * 0.34, wide - l - 2 - Self.player))
            let narrow: Bool = wide < 1240 && s.tabs.count > 1
            VStack(spacing: 0) {
                TopBar(s: s, narrow: narrow)
                TroubleBar(s: s)
                HStack(spacing: 0) {
                    LeftPanel(s: s).frame(width: l)
                    Divide(value: $left, across: true, sign: 1, range: 300...560)
                    VStack(spacing: 0) {
                        // (over the picture, away from its edges and gone while one is dragged: Play stays free)
                        Picture(s: s).overlay(alignment: .bottom) { PictureLine(s: s).padding(.bottom, 44) }
                            .overlay { VoiceSign(s: s) }
                        PlayBar(s: s)
                    }.background(Ink.back, ignoresSafeAreaEdges: [])
                    Divide(value: $right, across: true, sign: -1, range: 270...460)
                    Inspector(s: s).frame(width: r)
                }.frame(maxHeight: .infinity)
                Divide(value: Binding { low } set: { down = $0 }, across: false, sign: -1, range: 206...700)
                ToolBar(s: s)
                ZStack {
                    TimelineHost(s: s).id(s.timeline)
                    if s.p.clips.isEmpty && s.p.overlays.isEmpty && !s.waitsForCameras {
                        Text(L("Drop footage here, or press \"+\" on a shot", "Přetáhni sem záběry, nebo na záběru klikni na plus"))
                            .font(.system(size: 14)).foregroundStyle(Ink.faint).allowsHitTesting(false)
                    }
                }.frame(height: low - ToolBar.high)
            }
        }
        .background(Ink.panel, ignoresSafeAreaEdges: [])
        .overlay(alignment: .topTrailing) { if s.showsClaude { ClaudePanel(s: s).padding(.top, 58).padding(.trailing, 14).transition(.opacity) } }
        .overlay(alignment: .bottom) { if let w = s.work { WorkLine(s: s, w: w).padding(.bottom, Desk.shared.says == nil ? 26 : 78).transition(.opacity) } }
        .overlay { if s.fullPicture { FullPicture(s: s) } }
        .overlay { if let e = s.export { ExportCard(s: s, e: e) } }
        .overlay { if let x = s.sorter { SortCard(s: s, x: x) } }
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
    /// More timelines in a small window: what is beside them is shorter.
    var narrow = false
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
                Button { Desk.shared.goHome() } label: { Label(L("Projects", "Projekty"), systemImage: "chevron.left") }.buttonStyle(Plain(bare: true)).help(Act.projects.hint())
                VStack(alignment: .leading, spacing: 0) {
                    if naming {
                        TextField("", text: $name).textFieldStyle(.plain).font(.system(size: 13, weight: .semibold)).frame(width: 220).focused($typing)
                            .onSubmit { done() }.onExitCommand { naming = false }.onChange(of: typing) { _, on in if !on { done() } }
                    } else {
                        Text(s.p.name).font(.system(size: 13, weight: .semibold)).lineLimit(1).frame(maxWidth: narrow ? 170 : 260, alignment: .leading).fixedSize(horizontal: true, vertical: false)
                            .onTapGesture { name = s.p.name; naming = true; typing = true }.help(L("Click to rename", "Kliknutím přejmenuješ"))
                    }
                    Text(s.saved ? L("Saved", "Uloženo") : L("Saving…", "Ukládám…")).font(.system(size: 10.5)).foregroundStyle(Ink.faint)
                }.padding(.trailing, 4)
                ShapeMenu(s: s, short: narrow)
                TimelineTabs(s: s).layoutPriority(-1)
                if !s.picks.isEmpty || !s.aside.isEmpty {
                    Button { Desk.shared.talkInstead() } label: { if narrow { Image(systemName: "text.quote") } else { Text(L("Clips from the interview", "Klipy z rozhovoru")) } }.buttonStyle(Plain())
                        .help((narrow ? L("Clips from the interview", "Klipy z rozhovoru") + ". " : "") + L("Back to the text with what is marked", "Zpátky k textu s označenými místy")).accessibilityLabel(L("Clips from the interview", "Klipy z rozhovoru"))
                }
                Button { Act.find.run() } label: { Image(systemName: "magnifyingglass") }.buttonStyle(Plain(bare: true)).help(Act.find.hint()).accessibilityLabel(Act.find.title)
                ClaudeButton(s: s)
                Button { s.openExport() } label: { Label("Export", systemImage: "square.and.arrow.up") }.buttonStyle(Main()).disabled(s.p.duration < 0.1).help(Act.export.hint())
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
    /// Only the shape, without what it is.
    var short = false
    struct Shape: Identifiable { var w: Double; var h: Double; var name: String; var id: String { name } }
    private var now: String {
        let c = s.p.canvas
        return Self.all.first { abs($0.w / $0.h - c.aspect) < 0.005 }?.name ?? TopBar.shape(c)
    }
    private var tint: Color { Tool.shape.group.tint }
    var body: some View {
        // (not a system menu: the one in the menu bar and Find open it too)
        Button { s.shaping.toggle() } label: {
            HStack(spacing: 6) {
                ToolIcon(tool: .shape, size: 12)
                if !short { Text(Tool.shape.name) }
                Pull(text: now).foregroundStyle(Ink.text).padding(.leading, short ? 0 : 2)
            }.foregroundStyle(tint)
        }.buttonStyle(Tinted(tint: tint)).fixedSize().help(Tool.shape.note).accessibilityLabel(Tool.shape.name + ", " + now)
            .popover(isPresented: Binding { s.shaping } set: { s.shaping = $0 }, arrowEdge: .bottom) {
                VStack(alignment: .leading, spacing: 1) {
                    Text(Tool.shape.name).font(.system(size: 11.5, weight: .medium)).foregroundStyle(Ink.soft).padding(.horizontal, 10).padding(.top, 4).padding(.bottom, 5)
                    ForEach(Self.all) { o in ShapeRow(shape: o, on: o.name == now) { s.shaping = false; s.shape(o.w, o.h) } }
                }.padding(6).frame(width: 190)
            }
    }
}

/// A button in the color of its group.
private struct Tinted: ButtonStyle {
    let tint: Color
    @State private var over = false
    func makeBody(configuration c: Configuration) -> some View {
        c.label.font(.system(size: 13, weight: .medium)).lineLimit(1).padding(.horizontal, 10).frame(height: 28)
            .background(RoundedRectangle(cornerRadius: 7).fill(tint.opacity(c.isPressed ? 0.28 : over ? 0.2 : 0.11))).overlay(RoundedRectangle(cornerRadius: 7).stroke(tint.opacity(0.35)))
            .contentShape(Rectangle()).onHover { over = $0 }
    }
}

private struct ShapeRow: View {
    let shape: ShapeMenu.Shape, on: Bool, go: () -> Void
    @State private var over = false
    var body: some View {
        Button(action: go) {
            HStack(spacing: 9) {
                let k = 15 / max(shape.w, shape.h)
                RoundedRectangle(cornerRadius: 2).stroke(on ? Ink.pick : Ink.soft, lineWidth: 1.4).frame(width: shape.w * k, height: shape.h * k).frame(width: 18, height: 18)
                Text(shape.name).font(.system(size: 13)).foregroundStyle(Ink.text)
                Spacer(minLength: 0)
                if on { Image(systemName: "checkmark").font(.system(size: 11, weight: .semibold)).foregroundStyle(Ink.pick) }
            }.padding(.horizontal, 8).frame(height: 28).background(RoundedRectangle(cornerRadius: 6).fill(over ? Ink.control : .clear)).contentShape(Rectangle())
        }.buttonStyle(.plain).onHover { over = $0 }.accessibilityLabel(shape.name).accessibilityAddTraits(on ? .isSelected : [])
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
                if !s.fullPicture { StageHost(s: s, picture: r, lens: s.lens) }
                if let k = s.peek { PeekPicture(s: s, peek: k).frame(width: g.size.width, height: g.size.height) }
                if s.waitsForCameras {
                    if !s.cameras.runs { Button(L("Line up by the sound", "Srovnat podle zvuku")) { s.cameras.begin(s) }.buttonStyle(Main(big: true)).frame(width: r.width, height: r.height).offset(x: r.minX, y: r.minY) }
                } else if s.p.clips.isEmpty && s.p.overlays.isEmpty {
                    let ready = s.sorted.filter { $0.kind != .sound }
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
            side(peek.left, s.frames.left, peek.whole ? L("starts like this", "bude začínat takhle") : L("ends here", "končí tady"))
            side(peek.right, s.frames.right, peek.whole ? L("ends like this", "bude končit takhle") : L("starts here", "začíná tady"))
        }.padding(16).frame(maxWidth: .infinity, maxHeight: .infinity).background(Ink.back, ignoresSafeAreaEdges: [])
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
    private enum Size { static let play = 34.0, key = 26.0, pair = 57.0, diamonds = 74.0 }

    var body: some View {
        GeometryReader { g in
            // Play has one place that nothing moves: not what is selected or marked, not how long the video is. In the
            // middle, unless what stands beside it needs the room.
            let w = Double(g.size.width), gap: Double = w > 640 ? 14 : 8
            let before: Double = Size.play / 2 + 2 * Size.key + gap + Size.pair + gap, after: Double = Size.play / 2 + 2 * Size.key + gap + Size.diamonds + 6
            let guide: Double = s.p.canvas.aspect < 0.8 ? 32 : 0, most: Double = w - after - 124 - guide
            let middle: Double = max(before + 76, min(w / 2, most))
            HStack(spacing: 0) {
                left.frame(width: middle - before, alignment: .leading)
                Color.clear.frame(width: gap, height: 1)
                UndoPair(s: s).frame(width: Size.pair)
                Color.clear.frame(width: gap, height: 1)
                mark(.markIn, start: true)
                key("backward.frame.fill", Act.stepBack)
                Button { s.stage.toggle() } label: { Image(systemName: s.stage.playing ? "pause.fill" : "play.fill").font(.system(size: 19)).frame(width: Size.play, height: 30).contentShape(Rectangle()) }
                    .buttonStyle(.plain).help(Act.play.hint()).accessibilityLabel(s.stage.playing ? L("Pause", "Zastavit") : L("Play", "Přehrát"))
                key("forward.frame.fill", Act.stepOn)
                mark(.markOut, start: false)
                Color.clear.frame(width: gap, height: 1)
                KeyButtons(s: s).frame(width: Size.diamonds, alignment: .leading)
                right.frame(maxWidth: .infinity, alignment: .trailing)
            }.frame(maxHeight: .infinity)
        }.padding(.horizontal, 16).frame(height: 44)
    }

    // MARK: Where it is and what is marked

    private var left: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 0) {
                time + Text(" ") + total
                if s.stage.building { ProgressView().controlSize(.mini).padding(.leading, 6) }
                if let r = s.range { marked(r, L("Marked", "Označeno") + " " + r.long.length).padding(.leading, 8) }
            }.lineLimit(1).fixedSize()
            ForEach(s.range == nil ? [false] : [true, false], id: \.self) { word in
                VStack(alignment: .leading, spacing: 1) {
                    time
                    if let r = s.range { marked(r, (word ? L("Marked", "Označeno") + " " : "") + r.long.length) } else { total }
                }.lineLimit(1).fixedSize()
            }
        }
    }
    private static let digits = Font.system(size: 12.5, weight: .medium).monospacedDigit()
    private var time: Text { (Text(s.stage.time.clock).foregroundStyle(Ink.text) + Text(s.stage.playing ? "" : s.stage.inSecond).foregroundStyle(Ink.soft)).font(Self.digits) }
    private var total: Text { Text("/ " + s.stage.length.clock).foregroundStyle(Ink.faint).font(Self.digits) }
    private func marked(_ r: ClosedRange<Double>, _ words: String) -> some View {
        HStack(spacing: 5) {
            RoundedRectangle(cornerRadius: 1.5).fill(Ink.pick).frame(width: 3, height: 12)
            Text(words).font(.system(size: 12, weight: .medium).monospacedDigit()).foregroundStyle(Ink.text).lineLimit(1).fixedSize()
            Button { s.range = nil } label: { Image(systemName: "xmark").font(.system(size: 9, weight: .bold)).foregroundStyle(Ink.soft).padding(3).contentShape(Rectangle()) }
                .buttonStyle(.plain).help(Act.markNone.hint()).accessibilityLabel(Act.markNone.title)
        }.padding(.leading, 6).padding(.trailing, 3).frame(height: 21).background(RoundedRectangle(cornerRadius: 6).fill(Ink.control))
            .help(L("The marked part. With nothing selected, the tools work only in it. Delete takes it out of the video.", "Označený úsek. Když není nic vybrané, nástroje pracují jen v něm. Delete ho z videa vystřihne."))
    }

    // MARK: Around Play

    /// Whether this end was set by hand, or is the end of the video.
    private func isSet(start: Bool) -> Bool {
        guard let r = s.range else { return false }
        let e = s.stage.frame / 2, from = r.lowerBound > e, to = r.upperBound < s.p.duration - e
        return from || to ? (start ? from : to) : true
    }
    private func mark(_ a: Act, start: Bool) -> some View {
        let on = isSet(start: start)
        return Button { a.run() } label: {
            Bracket(start: start).stroke(on ? Ink.pick : Ink.soft, style: StrokeStyle(lineWidth: on ? 2.2 : 1.7, lineCap: .round, lineJoin: .round)).frame(width: 5, height: 13).frame(width: Size.key, height: 28)
        }.buttonStyle(Square(on: on)).help(a.hint()).accessibilityLabel(a.title).accessibilityAddTraits(on ? .isSelected : [])
    }
    private func key(_ icon: String, _ a: Act) -> some View {
        Button { a.run() } label: { Image(systemName: icon).font(.system(size: 13)).frame(width: Size.key, height: 28) }.buttonStyle(Square()).help(a.hint()).accessibilityLabel(a.title)
    }

    // MARK: How it is seen and heard here

    private var right: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 4) { LensButton(lens: s.lens); LoudMenu(s: s); GuideButton(s: s); full }
            HStack(spacing: 2) { More(s: s); LoudMenu(s: s); full }
        }
    }
    private var full: some View {
        Button { s.fullPicture = true } label: { Image(systemName: "arrow.up.left.and.arrow.down.right") }.buttonStyle(Plain(bare: true)).help(Act.full.hint()).accessibilityLabel(Act.full.title)
    }
}

/// "[" and "]", what I and O do.
private struct Bracket: Shape {
    let start: Bool
    func path(in r: CGRect) -> Path {
        var p = Path()
        let back = start ? r.minX : r.maxX, tip = start ? r.maxX : r.minX
        p.move(to: CGPoint(x: tip, y: r.minY)); p.addLine(to: CGPoint(x: back, y: r.minY)); p.addLine(to: CGPoint(x: back, y: r.maxY)); p.addLine(to: CGPoint(x: tip, y: r.maxY))
        return p
    }
}

/// A bare button that is exactly as big as what is in it.
private struct Square: ButtonStyle {
    var on = false
    @Environment(\.isEnabled) private var enabled
    @State private var over = false
    func makeBody(configuration c: Configuration) -> some View {
        c.label.foregroundStyle(over && enabled ? Ink.text : Ink.soft).background(RoundedRectangle(cornerRadius: 7).fill(c.isPressed ? Ink.raised : over && enabled ? Ink.control : on ? Ink.pick.opacity(0.13) : .clear))
            .opacity(enabled ? 1 : 0.4).contentShape(Rectangle()).onHover { over = $0 }
    }
}

/// One step back and one forward, in a frame of their own next to Play, as on the iPhone.
struct UndoPair: View {
    let s: Session
    var body: some View {
        HStack(spacing: 0) {
            step(.undo, "arrow.uturn.backward", s.undoName, s.canUndo)
            Rectangle().fill(Ink.line).frame(width: 1, height: 14)
            step(.redo, "arrow.uturn.forward", s.redoName, s.canRedo)
        }.background(RoundedRectangle(cornerRadius: 7).fill(Ink.control.opacity(0.6))).overlay(RoundedRectangle(cornerRadius: 7).stroke(Ink.line))
    }
    private func step(_ a: Act, _ icon: String, _ what: String?, _ can: Bool) -> some View {
        Button { a.run() } label: { Image(systemName: icon).font(.system(size: 12.5, weight: .medium)).frame(width: 28, height: 26) }
            .buttonStyle(Square()).disabled(!can).help(a.hint([a.title, what].compactMap { $0 }.joined(separator: ": "))).accessibilityLabel(a.title)
    }
}

/// What has no room beside Play in a narrow player.
private struct More: View {
    let s: Session
    @State private var open = false
    var body: some View {
        Button { open.toggle() } label: { Image(systemName: "ellipsis").foregroundStyle(s.lens.isWhole && !s.guides ? Ink.soft : Ink.pick).frame(height: 14) }.buttonStyle(Plain(bare: true))
            .help(LensButton.help).accessibilityLabel(L("Zoom of the picture", "Přiblížení obrazu"))
            .popover(isPresented: $open, arrowEdge: .top) { HStack(spacing: 4) { LensButton(lens: s.lens); GuideButton(s: s) }.padding(8) }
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
            }.onTop("full").padding(24)
        }.ignoresSafeArea()
    }
}

// MARK: The timeline's zoom

/// How much of the timeline is seen. The timeline itself knows the numbers.
@MainActor @Observable
final class Zoom {
    fileprivate(set) var px = 80.0
    @ObservationIgnored weak var view: TimelineView?
    func set(_ p: Double) { px = p }
    /// How high the tracks are now, also when they fit themselves to the room.
    private var tall = (pic: Lanes.pic, sound: Lanes.sound)
    func set(pic: Double, sound: Double) { if tall != (pic, sound) { tall = (pic, sound) } }
    func high(sound: Bool) -> Double { sound ? tall.sound : tall.pic }
    /// 0: all of it, 1: single frames
    var level: Double {
        // (the number is read first: whoever shows it has to be told when it changes, also when the timeline comes later)
        get { let px = px; guard let v = view else { return 0 }; let r = v.pxRange; return max(0, min(1, log(px / r.lowerBound) / log(max(1.01, r.upperBound / r.lowerBound)))) }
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
    /// It does nothing now.
    var grey = false
    var body: some View {
        Capsule().fill(on && !grey ? Ink.lime : grey ? Ink.control : Ink.raised).frame(width: 30, height: 17)
            .overlay { if grey { Capsule().strokeBorder(Ink.faint.opacity(0.45)) } }
            .overlay(alignment: on ? .trailing : .leading) { Circle().fill(grey ? Ink.faint.opacity(0.6) : on ? Ink.onLime : Ink.text).padding(2.5) }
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
