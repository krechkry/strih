import SwiftUI
@testable import Bombocut

/// The timelines of the project in the top bar, and a plus. With one timeline there is only the plus, so the bar stays
/// calm. When there isn't room for all of them, the rest waits behind a number.
struct TimelineTabs: View {
    let s: Session
    /// The tab in the hand and how far it went.
    @State private var held: (id: UUID, by: Double)?
    @State private var naming: UUID?
    @State private var listing = false

    static let most = 150.0, gap = 3.0, plus = 30.0, more = 54.0

    var body: some View {
        GeometryReader { g in
            row(Double(g.size.width))
        }
        .frame(height: 30)
        .accessibilityElement(children: .contain).accessibilityLabel(L("Timelines", "Timeliny"))
    }

    /// (in small pieces: the older compiler of the build machine gives up on a long one)
    private func row(_ room: Double) -> some View {
        let all = s.tabs, fit = placed(all, room), rest = all.count > 1 ? all.count - fit.shown.count : 0
        let goes: Int = held.flatMap { h in all.firstIndex { $0.id == h.id } }.map { target($0, fit.shown, fit.wide) } ?? -1
        return HStack(spacing: Self.gap) {
            ForEach(Array(fit.shown), id: \.self) { k in one(all[k], k, fit.shown, fit.wide) }
            if rest > 0 { moreButton(all, rest) }
            PlusButton(s: s)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
        .animation(.easeOut(duration: 0.14), value: goes)
    }
    private func placed(_ all: [TimelineTab], _ room: Double) -> (shown: Range<Int>, wide: [Double]) {
        guard all.count > 1 else { return (0..<0, []) }
        let left: Double = room - Self.plus - Self.gap, wide: [Double] = all.map { Self.wide($0.name) }
        return Self.fit(wide, now: all.firstIndex { $0.id == s.timeline } ?? 0, room: left)
    }
    private func one(_ t: TimelineTab, _ k: Int, _ shown: Range<Int>, _ wide: [Double]) -> some View {
        let inHand: Bool = held?.id == t.id, off: Double = inHand ? held!.by : step(k, shown, wide)
        let drag = DragGesture(minimumDistance: 5, coordinateSpace: .global).onChanged { d in
            guard naming == nil else { return }
            if held == nil { s.see(t.id) }
            held = (id: t.id, by: Double(d.translation.width))
        }.onEnded { _ in
            let to = target(k, shown, wide)
            held = nil
            if to != k { s.move(timeline: t.id, to: to) }
        }
        return Tab(s: s, tab: t, wide: wide[k - shown.lowerBound], naming: $naming).offset(x: off).zIndex(inHand ? 2 : 0).simultaneousGesture(drag)
    }

    // MARK: Room

    /// As wide as its name, within reason.
    static func wide(_ name: String) -> Double {
        let w = (name as NSString).size(withAttributes: [.font: NSFont.systemFont(ofSize: 12.5, weight: .medium)]).width
        return min(most, max(52, Double(w).rounded(.up) + 38))
    }
    /// The tabs there is room for, the one that is seen always among them, and how wide they are. Long names get shorter
    /// before a tab has to go.
    static func fit(_ wide: [Double], now: Int, room: Double) -> (shown: Range<Int>, wide: [Double]) {
        func sum(_ w: ArraySlice<Double>) -> Double { w.reduce(0) { $0 + $1 + gap } }
        for most in [most, 120, 96] {
            let w = wide.map { min($0, most) }
            if sum(w[...]) <= room { return (0..<wide.count, w) }
        }
        let w = wide.map { min($0, 110) }, left = room - more - gap
        var a = now, b = now + 1
        while true {
            // (from the first one, as they lie in the row, until the one that is seen is there)
            if a > 0, sum(w[(a - 1)..<b]) <= left { a -= 1 } else if b < w.count, sum(w[a..<(b + 1)]) <= left { b += 1 } else { break }
        }
        let some = Array(w[a..<b])
        return (a..<b, some.count == 1 ? [max(60, min(some[0], left - gap))] : some)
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

/// One timeline.
private struct Tab: View {
    let s: Session, tab: TimelineTab, wide: Double
    @Binding var naming: UUID?
    @State private var over = false
    @State private var name = ""
    @FocusState private var typing: Bool

    var body: some View {
        let on = tab.id == s.timeline, canvas = on ? s.p.canvas : s.doc.project.timelines?.others.first { $0.id == tab.id }?.video.canvas ?? s.p.canvas
        HStack(spacing: 6) {
            ShapeSign(canvas: canvas, on: on, side: 12)
            if naming == tab.id {
                TextField("", text: $name).textFieldStyle(.plain).font(.system(size: 12.5, weight: .medium)).focused($typing)
                    .onSubmit { done() }.onExitCommand { naming = nil }.onChange(of: typing) { _, on in if !on { done() } }
                    .accessibilityLabel(L("Name of the timeline", "Jméno timeline"))
            } else {
                Text(tab.name).font(.system(size: 12.5, weight: .medium)).lineLimit(1).truncationMode(.tail).foregroundStyle(on || over ? Ink.text : Ink.soft)
            }
        }
        .padding(.leading, 9).padding(.trailing, 8).frame(width: naming == tab.id ? max(wide, 130) : wide, height: 28, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 7).fill(on ? Ink.raised : over ? Ink.control : .clear))
        .contentShape(Rectangle()).onHover { over = $0 }
        .onTapGesture {
            guard naming != tab.id else { return }
            if NSApp.currentEvent?.clickCount ?? 1 > 1 { rename() } else { s.see(tab.id) }
        }
        .contextMenu { TabMenu(s: s, id: tab.id, rename: rename) }
        .help(tab.name + L(". A double click renames it, a drag moves it.", ". Dvojklikem přejmenuješ, tažením přesuneš."))
        .accessibilityElement(children: naming == tab.id ? .contain : .ignore).accessibilityLabel(tab.name).accessibilityAddTraits(on ? [.isButton, .isSelected] : .isButton)
        .accessibilityAction { s.see(tab.id) }
    }
    private func rename() { s.see(tab.id); name = tab.name; naming = tab.id; typing = true }
    private func done() {
        guard naming == tab.id else { return }
        naming = nil
        s.rename(timeline: tab.id, name)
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
    let canvas: Canvas, on: Bool, side: Double
    var body: some View {
        let k = side / max(canvas.ratioW, canvas.ratioH)
        RoundedRectangle(cornerRadius: 2).stroke(on ? Ink.pick : Ink.faint, lineWidth: 1.4).frame(width: max(5, canvas.ratioW * k), height: max(5, canvas.ratioH * k)).frame(width: side + 2, height: side + 2)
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

/// A line of a small list: a shape, a name, and something at the end.
private struct ListRow: View {
    let canvas: Canvas?, name: String, note: String, on: Bool, go: () -> Void
    @State private var over = false
    var body: some View {
        Button(action: go) {
            HStack(spacing: 9) {
                if let canvas { ShapeSign(canvas: canvas, on: on, side: 14).frame(width: 18) } else { Image(systemName: "plus").font(.system(size: 11, weight: .medium)).foregroundStyle(Ink.soft).frame(width: 18) }
                Text(name).font(.system(size: 13)).foregroundStyle(Ink.text).lineLimit(1).truncationMode(.middle)
                Spacer(minLength: 6)
                if !note.isEmpty { Text(note).font(.small.monospacedDigit()).foregroundStyle(Ink.soft).lineLimit(1).fixedSize() }
                if on { Image(systemName: "checkmark").font(.system(size: 11, weight: .semibold)).foregroundStyle(Ink.pick) }
            }.padding(.horizontal, 8).frame(height: 28).background(RoundedRectangle(cornerRadius: 6).fill(over ? Ink.control : .clear)).contentShape(Rectangle())
        }.buttonStyle(.plain).onHover { over = $0 }.accessibilityLabel(name).accessibilityAddTraits(on ? .isSelected : [])
    }
}
