import SwiftUI
@testable import Bombocut

/// The timelines of the project in the top bar, each in a slot of its own, and a plus. The one that is seen is blue and
/// says what it is made in, the arrow in every slot opens its menu. When there isn't room for all of them, the rest waits
/// behind a number.
struct TimelineTabs: View {
    let s: Session
    /// The tab in the hand and how far it went.
    @State private var held: (id: UUID, by: Double)?
    @State private var naming: UUID?
    @State private var listing = false

    /// What the footage of each timeline is like, for the sizes nobody has picked.
    @State private var facts: [UUID: Facts] = [:]
    @AppStorage("macExport") private var usual = ""
    /// When the footage is looked at again.
    private struct Look: Equatable { var rev: Int, bad: Int, again: Int }
    @State private var again = 0

    static let most = 210.0, gap = 6.0, plus = 30.0, more = 54.0, high = 38.0
    /// Around the words of a slot: the edge, the shape and the arrow. Where slots have to be narrower than `signs`, the
    /// shape is left out in all of them, so what they are made in still fits.
    static let around = 62.0, least = 124.0, signs = 156.0

    var body: some View {
        GeometryReader { g in
            row(Double(g.size.width))
        }
        .frame(height: Self.high)
        .task(id: Look(rev: s.doc.rev, bad: Grants.shared.bad.count, again: again)) { await measure() }
        // (a file may have been changed in another app)
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in again += 1 }
        .accessibilityElement(children: .contain).accessibilityLabel(L("Timelines", "Timeliny"))
    }

    /// (in small pieces: the older compiler of the build machine gives up on a long one)
    private func row(_ room: Double) -> some View {
        let all = s.tabs, words: [[String]] = all.map { said($0.id) }
        let full: [Double] = zip(all, words).map { Self.wide($0.name, $1[0]) }
        let now = all.firstIndex { $0.id == s.timeline } ?? 0
        let fit = Self.fit(full, now: now, room: room - Self.plus - Self.gap), rest = all.count - fit.shown.count
        let goes: Int = held.flatMap { h in all.firstIndex { $0.id == h.id } }.map { target($0, fit.shown, fit.wide) } ?? -1
        let signs: Bool = zip(fit.shown, fit.wide).allSatisfy { k, w in w >= min(full[k], Self.signs) }
        return HStack(spacing: Self.gap) {
            ForEach(Array(fit.shown), id: \.self) { k in one(all[k], words[k], k, fit.shown, fit.wide, signs) }
            if rest > 0 { moreButton(all, rest) }
            PlusButton(s: s)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
        .animation(.easeOut(duration: 0.14), value: goes)
    }
    private func one(_ t: TimelineTab, _ words: [String], _ k: Int, _ shown: Range<Int>, _ wide: [Double], _ signs: Bool) -> some View {
        let inHand: Bool = held?.id == t.id, off: Double = inHand ? held!.by : step(k, shown, wide)
        let drag = DragGesture(minimumDistance: 5, coordinateSpace: .global).onChanged { d in
            guard naming == nil, s.tabs.count > 1 else { return }
            if held == nil { s.see(t.id) }
            held = (id: t.id, by: Double(d.translation.width))
        }.onEnded { _ in
            guard held != nil else { return }
            let to = target(k, shown, wide)
            held = nil
            if to != k { s.move(timeline: t.id, to: to) }
        }
        return Slot(s: s, tab: t, video: video(t.id), said: words, facts: facts[t.id], wide: wide[k - shown.lowerBound], sign: signs, naming: $naming, drag: drag).offset(x: off).zIndex(inHand ? 2 : 0)
    }

    // MARK: What it is made in

    private func video(_ id: UUID) -> Project { id == s.timeline ? s.p : s.doc.project.timelines?.others.first { $0.id == id }?.video ?? s.p }
    private func said(_ id: UUID) -> [String] { Self.said(video(id), ExportJob.usual(usual), facts[id]) }

    /// "1080p 16:9 25 fps" as the export makes it, and shorter ones for a narrow slot. What isn't known yet (the footage is
    /// just being looked at, or there is none) isn't guessed.
    static func said(_ v: Project, _ kind: ExportJob.Kind, _ f: Facts?) -> [String] {
        let known: Facts? = v.clips.isEmpty && v.overlays.isEmpty ? nil : f
        let z = ExportJob.size(v, kind, known ?? (1080, 30)), shape = v.canvas.label
        let size: String? = known == nil && kind == .best && v.videoSize?.side == nil ? nil : "\(z.short)p"
        let rate: String? = known == nil && v.videoSize?.fps == nil ? nil : ExportCard.rate(z.fps) + " fps"
        var out: [String] = [shape]
        if let size { out.insert(size + " " + shape, at: 0) }
        if let rate { out.insert(out[0] + " " + rate, at: 0) }
        return out
    }
    private func measure() async {
        var out: [UUID: Facts] = [:]
        for t in s.tabs { out[t.id] = await Delivery.known(video(t.id)) }
        guard !Task.isCancelled else { return }
        facts = out
    }

    // MARK: Room

    /// As wide as its name and what it is made in, within reason. It is as wide when it isn't seen, so nothing slides away
    /// under the mouse.
    static func wide(_ name: String, _ said: String) -> Double {
        func long(_ t: String, _ f: NSFont) -> Double { Double((t as NSString).size(withAttributes: [.font: f]).width).rounded(.up) }
        let w: Double = max(long(name, .systemFont(ofSize: 12.5, weight: .semibold)), long(said, .monospacedDigitSystemFont(ofSize: 10.5, weight: .medium)))
        return min(most, max(least, w + around + 2))
    }
    /// The tabs there is room for, the one that is seen always among them, and how wide they are. Long names get shorter
    /// before a tab has to go.
    static func fit(_ wide: [Double], now: Int, room: Double) -> (shown: Range<Int>, wide: [Double]) {
        func sum(_ w: ArraySlice<Double>) -> Double { w.reduce(0) { $0 + $1 + gap } }
        for most in stride(from: most, through: 100, by: -2) {
            let w = wide.map { min($0, most) }
            if sum(w[...]) <= room { return (0..<wide.count, w) }
        }
        let w = wide.map { min($0, 116) }, left = room - more - gap
        var a = now, b = now + 1
        while true {
            // (from the first one, as they lie in the row, until the one that is seen is there)
            if a > 0, sum(w[(a - 1)..<b]) <= left { a -= 1 } else if b < w.count, sum(w[a..<(b + 1)]) <= left { b += 1 } else { break }
        }
        let some = Array(w[a..<b])
        return (a..<b, some.count == 1 ? [max(72, min(some[0], left - gap))] : some)
    }

    // MARK: Order by hand

    /// Where the tab in the hand would go.
    private func target(_ k: Int, _ shown: Range<Int>, _ wide: [Double]) -> Int {
        guard let held, shown.contains(k) else { return k }
        var to = k, left = held.by
        while left > 0, to + 1 < shown.upperBound { let w = wide[to + 1 - shown.lowerBound] + Self.gap; if left > w / 2 { left -= w; to += 1 } else { break } }
        while left < 0, to > shown.lowerBound { let w = wide[to - 1 - shown.lowerBound] + Self.gap; if -left > w / 2 { left += w; to -= 1 } else { break } }
        return to
    }
    /// The others make room for it.
    private func step(_ k: Int, _ shown: Range<Int>, _ wide: [Double]) -> Double {
        guard let held, let from = s.tabs.firstIndex(where: { $0.id == held.id }), shown.contains(from), from != k else { return 0 }
        let to = target(from, shown, wide), w = wide[from - shown.lowerBound] + Self.gap
        return from < k && k <= to ? -w : to <= k && k < from ? w : 0
    }

    private func moreButton(_ all: [TimelineTab], _ rest: Int) -> some View {
        Button { listing.toggle() } label: { Pull(text: "+\(rest)") }.buttonStyle(Plain(bare: true)).frame(width: Self.more)
            .help(L("All timelines", "Všechny timeliny")).accessibilityLabel(L("All timelines", "Všechny timeliny"))
            .popover(isPresented: $listing, arrowEdge: .bottom) {
                ScrollView {
                    VStack(alignment: .leading, spacing: 1) {
                        ForEach(all) { t in
                            let v = s.doc.project.holding(t.id)
                            ListRow(canvas: v?.canvas ?? Canvas(), name: t.name, note: v.map { $0.duration.length } ?? "", on: t.id == s.timeline) { listing = false; s.see(t.id) }
                                .contextMenu { TabMenu(s: s, id: t.id, rename: nil) }
                        }
                    }.padding(6)
                }.frame(width: 260).frame(maxHeight: 380).fixedSize(horizontal: false, vertical: true)
            }
    }
}

/// One timeline: its name, under it what it is made in, and an arrow with its menu.
private struct Slot<D: Gesture>: View {
    let s: Session, tab: TimelineTab, video: Project, said: [String], facts: Facts?, wide: Double, sign: Bool
    @Binding var naming: UUID?
    let drag: D
    @State private var over = false
    @State private var name = ""
    @FocusState private var typing: Bool
    /// The click on the arrow of an open menu closes it, and doesn't open it once more.
    @State private var closed = Date.distantPast

    private var on: Bool { tab.id == s.timeline }
    private var tint: Color { Tool.shape.group.tint }
    private var back: Color {
        if on { return tint.opacity(over ? 0.24 : 0.18) }
        return over ? Ink.raised : Ink.control.opacity(0.6)
    }
    private var edge: Color { on ? tint.opacity(0.55) : Ink.line }

    var body: some View {
        HStack(spacing: 0) {
            label
            arrow
        }
        .frame(width: naming == tab.id ? max(wide, 170) : wide, height: TimelineTabs.high)
        .background(RoundedRectangle(cornerRadius: 9).fill(back)).overlay(RoundedRectangle(cornerRadius: 9).stroke(edge))
        .onHover { over = $0 }
        .contextMenu { TabMenu(s: s, id: tab.id, rename: rename) }
    }

    private var label: some View {
        HStack(spacing: 8) {
            if sign { ShapeSign(canvas: video.canvas, color: on ? tint : Ink.faint, side: 14) }
            VStack(alignment: .leading, spacing: 1) {
                if naming == tab.id { field } else { Text(tab.name).font(.system(size: 12.5, weight: on ? .semibold : .medium)).truncationMode(.tail).foregroundStyle(on || over ? Ink.text : Ink.soft) }
                if on { made }
            }.lineLimit(1)
        }
        .padding(.leading, 10).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
        .contentShape(Rectangle())
        .onTapGesture {
            guard naming != tab.id else { return }
            if NSApp.currentEvent?.clickCount ?? 1 > 1 { rename() } else { if !on { s.shaping = false }; s.see(tab.id) }
        }
        .simultaneousGesture(drag)
        .help(tab.name + ", " + (said.first ?? "") + L(". A double click renames it, a drag moves it.", ". Dvojklikem přejmenuješ, tažením přesuneš."))
        .accessibilityElement(children: naming == tab.id ? .contain : .ignore).accessibilityLabel(tab.name).accessibilityValue(said.first ?? "").accessibilityAddTraits(on ? [.isButton, .isSelected] : .isButton)
        .accessibilityAction { s.see(tab.id) }
    }
    private var field: some View {
        TextField("", text: $name).textFieldStyle(.plain).font(.system(size: 12.5, weight: .semibold)).focused($typing)
            .onSubmit { done() }.onExitCommand { naming = nil }.onChange(of: typing) { _, on in if !on { done() } }
            .accessibilityLabel(L("Name of the timeline", "Jméno timeline"))
    }
    private var made: some View {
        ViewThatFits(in: .horizontal) {
            ForEach(said, id: \.self) { Text($0).fixedSize() }
        }.font(.system(size: 10.5, weight: .medium).monospacedDigit()).foregroundStyle(tint)
    }
    /// (not a system menu: the one in the menu bar and Find open it too)
    private var arrow: some View {
        Button {
            let open: Bool = on && (s.shaping || Date().timeIntervalSince(closed) < 0.3)
            s.see(tab.id)
            s.shaping = !open
        } label: { Arrow(color: on ? tint : Ink.soft) }.buttonStyle(.plain)
            .help(L("Shape, resolution, frame rate and more", "Poměr stran, rozlišení, snímky za sekundu a další")).accessibilityLabel(L("Menu of the timeline \(tab.name)", "Menu timeline \(tab.name)"))
            .popover(isPresented: Binding { s.shaping && on } set: { if on { s.shaping = $0; if !$0 { closed = Date() } } }, arrowEdge: .bottom) { SlotMenu(s: s, facts: facts, rename: rename) }
    }

    private func rename() {
        guard naming != tab.id else { return }
        let open = s.shaping
        s.shaping = false
        s.see(tab.id)
        // (the menu that is just closing would take the keys away again)
        Task {
            if open { try? await Task.sleep(for: .milliseconds(250)) }
            (name, naming) = (tab.name, tab.id)
            typing = true
        }
    }
    private func done() {
        guard naming == tab.id else { return }
        naming = nil
        s.rename(timeline: tab.id, name)
    }
}

private struct Arrow: View {
    let color: Color
    @State private var over = false
    var body: some View {
        Image(systemName: "chevron.down").font(.system(size: 9, weight: .bold)).foregroundStyle(over ? Ink.text : color)
            .frame(width: 22, height: 26).background(RoundedRectangle(cornerRadius: 6).fill(over ? Ink.text.opacity(0.12) : .clear))
            .padding(.trailing, 4).frame(maxHeight: .infinity).contentShape(Rectangle()).onHover { over = $0 }
    }
}

/// What the arrow opens: everything about the timeline that is seen.
private struct SlotMenu: View {
    let s: Session, facts: Facts?, rename: () -> Void
    @AppStorage("macExport") private var usual = ""

    var body: some View {
        let c = s.p.canvas, z = s.p.videoSize
        VStack(alignment: .leading, spacing: 1) {
            Text(Tool.shape.name).font(.system(size: 11.5, weight: .medium)).foregroundStyle(Ink.soft).padding(.horizontal, 10).padding(.top, 4).padding(.bottom, 5)
            ForEach(ShapeMenu.all) { o in
                ListRow(canvas: Canvas(ratioW: o.w, ratioH: o.h), name: o.name, note: "", on: abs(o.w / o.h - c.aspect) < 0.005) { s.shaping = false; s.shape(o.w, o.h) }
            }
            line
            VStack(alignment: .leading, spacing: 4) {
                PickRow(title: L("Resolution", "Rozlišení"), value: z?.side ?? 0, all: sides) { v in pick(v == 0 ? nil : v, z?.fps) }
                PickRow(title: L("Frames per s", "Snímky za s"), value: z?.fps ?? 0, all: rates) { v in pick(z?.side, v == 0 ? nil : v) }
                Text(L("The export begins with this.", "Export to nabídne jako výchozí.")).font(.small).foregroundStyle(Ink.faint).padding(.top, 1)
            }.padding(.horizontal, 10)
            line
            ListRow(icon: "pencil", name: L("Rename", "Přejmenovat"), note: "", on: false) { rename() }
            ListRow(icon: "plus.square.on.square", name: L("Duplicate", "Duplikovat"), note: "", on: false) { s.shaping = false; s.copyTimeline(again: true) }
            Menu {
                ForEach(ShapeMenu.all) { o in Button(o.name) { s.shaping = false; s.copyTimeline(shape: Canvas(ratioW: o.w, ratioH: o.h)) } }
            } label: { ListLabel(canvas: nil, icon: "aspectratio", name: L("Copy in another shape", "Kopie v jiném poměru stran"), note: "", on: false, goes: true) }.menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden)
            ListRow(icon: "trash", name: L("Delete", "Smazat"), note: "", on: false, red: true) { s.shaping = false; s.delete(timeline: s.timeline) }
                .disabled(s.tabs.count < 2).opacity(s.tabs.count < 2 ? 0.4 : 1)
        }.padding(6).frame(width: 282)
    }
    private var line: some View { Rectangle().fill(Ink.line).frame(height: 1).padding(.vertical, 6) }

    /// What comes out when nothing is picked.
    private var byItself: Facts {
        var p = s.p
        p.videoSize = nil
        return ExportJob.size(p, ExportJob.usual(usual), facts ?? (1080, 30))
    }
    private var sides: [(Int, String)] {
        let auto = L("Automatic (\(byItself.short)p)", "Automaticky (\(byItself.short)p)")
        var all: [Int] = VideoSize.sides
        if let n = s.p.videoSize?.side, !all.contains(n) { all.append(n) }
        return [(0, auto)] + all.sorted().map { ($0, $0 == 2160 ? "2160p (4K)" : "\($0)p") }
    }
    private var rates: [(Double, String)] {
        let auto = facts != nil && s.p.duration > 0 ? L("As shot (\(ExportCard.rate(byItself.fps)))", "Jako záběry (\(ExportCard.rate(byItself.fps)))") : L("As shot", "Jako záběry")
        var all: [Double] = VideoSize.rates
        // (one that Claude or another version picked)
        if let f = s.p.videoSize?.fps, !all.contains(f) { all.append(f) }
        return [(0, auto)] + all.sorted().map { ($0, ExportCard.rate($0)) }
    }
    private func pick(_ side: Int?, _ fps: Double?) {
        s.change(L("Resolution and frame rate", "Rozlišení a snímky"), still: true) { $0.pick(size: side, fps: fps) }
    }
}

private struct TabMenu: View {
    let s: Session, id: UUID
    /// nil: in the list there is no place to write.
    let rename: (() -> Void)?
    var body: some View {
        if let rename { Button(L("Rename", "Přejmenovat")) { rename() } }
        Button(L("Duplicate", "Duplikovat")) { s.copyTimeline(id, again: true) }
        Menu(L("Copy in another shape", "Kopie v jiném poměru stran")) {
            ForEach(ShapeMenu.all) { o in Button(o.name) { s.copyTimeline(id, shape: Canvas(ratioW: o.w, ratioH: o.h)) } }
        }
        Divider()
        Button(L("Delete", "Smazat"), role: .destructive) { s.delete(timeline: id) }.disabled(s.tabs.count < 2)
    }
}

/// The shape of a video as a small frame.
struct ShapeSign: View {
    let canvas: Canvas, color: Color, side: Double
    var body: some View {
        let k = side / max(canvas.ratioW, canvas.ratioH)
        RoundedRectangle(cornerRadius: 2).stroke(color, lineWidth: 1.4).frame(width: max(5, canvas.ratioW * k), height: max(5, canvas.ratioH * k)).frame(width: side + 2, height: side + 2)
    }
}

/// A new timeline: a copy of this one or of its marked part, in the shape that is clicked, or an empty one.
private struct PlusButton: View {
    let s: Session
    @State private var onlyPart = true
    var body: some View {
        Button { onlyPart = true; s.adding.toggle() } label: { Image(systemName: "plus").font(.system(size: 13, weight: .medium)).frame(width: 16) }.buttonStyle(Plain(bare: true))
            .help(L("New timeline: a short from this cut, or the same in another shape", "Nová timeline: short z tohohle střihu nebo totéž v jiném poměru stran")).accessibilityLabel(L("New timeline", "Nová timeline"))
            .popover(isPresented: Binding { s.adding } set: { s.adding = $0 }, arrowEdge: .bottom) { list }
    }

    private var list: some View {
        let r = s.part, now = s.p.canvas, part = r != nil && onlyPart, some = s.p.duration > 0
        return VStack(alignment: .leading, spacing: 1) {
            title(L("New timeline", "Nová timeline"))
            if some {
                if let r {
                    Choice(pick: $onlyPart, all: [(true, L("Marked part, \(r.long.length)", "Označený úsek, \(r.long.length)")), (false, L("All of it", "Celá"))]).padding(.horizontal, 6).padding(.bottom, 7)
                }
                VStack(alignment: .leading, spacing: 3) {
                    Text(part ? L("The marked part in this shape:", "Označený úsek v poměru stran:") : L("A copy of this one in this shape:", "Kopie téhle v poměru stran:")).font(.small).foregroundStyle(Ink.soft)
                }.padding(.horizontal, 10).padding(.bottom, 4)
                ForEach(ShapeMenu.all) { o in
                    let same = abs(o.w / o.h - now.aspect) < 0.005, c = Canvas(ratioW: o.w, ratioH: o.h)
                    ListRow(canvas: c, name: o.name, note: same ? L("as this one", "jako tahle") : "", on: false) { s.adding = false; s.copyTimeline(part: part ? r : nil, shape: same ? nil : c) }
                }
                if r == nil {
                    Text(L("For a short, first mark a part of the video with \(Act.markIn.keyName) and \(Act.markOut.keyName).", "Na short nejdřív označ kus videa klávesami \(Act.markIn.keyName) a \(Act.markOut.keyName).")).font(.small).foregroundStyle(Ink.faint)
                        .fixedSize(horizontal: false, vertical: true).padding(.horizontal, 10).padding(.top, 5).padding(.bottom, 3)
                }
                Rectangle().fill(Ink.line).frame(height: 1).padding(.vertical, 5)
            }
            ListRow(canvas: nil, name: L("Empty timeline", "Prázdná timeline"), note: "", on: false) { s.adding = false; s.emptyTimeline() }
        }.padding(6).frame(width: 268).onAppear { if some { Face.warm() } }
    }
    private func title(_ t: String) -> some View { Text(t).font(.system(size: 11.5, weight: .medium)).foregroundStyle(Ink.soft).padding(.horizontal, 10).padding(.top, 4).padding(.bottom, 5) }
}

/// A line of a small list: a shape or a sign, a name, and something at the end.
private struct ListRow: View {
    var canvas: Canvas?, icon = "plus"
    let name: String, note: String, on: Bool
    var red = false
    let go: () -> Void
    var body: some View {
        Button(action: go) { ListLabel(canvas: canvas, icon: icon, name: name, note: note, on: on, red: red) }.buttonStyle(.plain).accessibilityLabel(name).accessibilityAddTraits(on ? .isSelected : [])
    }
}

private struct ListLabel: View {
    let canvas: Canvas?, icon: String, name: String, note: String, on: Bool
    var red = false, goes = false
    @State private var over = false
    var body: some View {
        HStack(spacing: 9) {
            if let canvas { ShapeSign(canvas: canvas, color: on ? Ink.pick : Ink.faint, side: 14).frame(width: 18) } else { Image(systemName: icon).font(.system(size: 11, weight: .medium)).foregroundStyle(red ? Ink.red : Ink.soft).frame(width: 18) }
            Text(name).font(.system(size: 13)).foregroundStyle(red ? Ink.red : Ink.text).lineLimit(1).truncationMode(.middle)
            Spacer(minLength: 6)
            if !note.isEmpty { Text(note).font(.small.monospacedDigit()).foregroundStyle(Ink.soft).lineLimit(1).fixedSize() }
            if on { Image(systemName: "checkmark").font(.system(size: 11, weight: .semibold)).foregroundStyle(Ink.pick) }
            if goes { Image(systemName: "chevron.right").font(.system(size: 9, weight: .bold)).foregroundStyle(Ink.faint) }
        }.padding(.horizontal, 8).frame(height: 28).background(RoundedRectangle(cornerRadius: 6).fill(over ? Ink.control : .clear)).contentShape(Rectangle()).onHover { over = $0 }
    }
}
