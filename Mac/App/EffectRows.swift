import SwiftUI
@testable import Bombocut

// The settings of effects (what there is comes from `EffectDials`), their order, and what a filter can change.

/// A section for every effect that is on what is selected.
struct EffectsPart: View {
    let s: Session, all: [Looks]
    let live: (@escaping (inout Looks) -> Void) -> Void, set: (String, @escaping (inout Looks) -> Void) -> Void
    /// Every kind once, as it is on the first that has it.
    private var effects: [ClipFX] { var seen: Set<FXKind> = []; return all.flatMap(\.fxs).filter { seen.insert($0.kind).inserted } }
    var body: some View {
        if all.count == 1, all[0].fxs.count > 1 { EffectOrder(s: s, all: all[0].fxs, set: set) }
        let shown = effects
        ForEach(shown, id: \.kind) { f in
            // (the one that was just added is the last one: its settings come into view)
            if f.kind == shown.last?.kind { Color.clear.frame(height: 0).id(Tool.effects) }
            effect(f)
        }
    }
    private func effect(_ f: ClipFX) -> some View {
        let kind = f.kind, name = loc(kind.name), ids = Set(all.map(\.id))
        func live(_ body: @escaping (inout ClipFX) -> Void) { self.live { l in for k in l.fxs.indices where l.fxs[k].kind == kind { body(&l.fxs[k]) } } }
        func set(_ body: @escaping (inout ClipFX) -> Void) { self.set(name) { l in for k in l.fxs.indices where l.fxs[k].kind == kind { body(&l.fxs[k]) } }; s.remember(kind) }
        let same = all.flatMap(\.fxs).filter { $0.kind == kind }, usual = ClipFX.factory(kind)
        // (what was found in this clip isn't a setting)
        let plain = f.isCensor ? f.censorSettings.remembered == usual.censorSettings.remembered && !f.censorSettings.isAimed : f == usual
        // (a text or a sticker has no edges to hide)
        let small = s.pickedLayers.filter { !$0.isAdjustment && $0.clip == nil }.map(\.id), edges = !ids.isSubset(of: small)
        return Fold(title: name, changed: !plain, reset: { set { $0 = usual } }, remove: { self.set(L("Effect off", "Efekt pryč")) { $0.fxs.removeAll { $0.kind == kind } } }, some: onSome(all.filter { $0.fxs.contains { $0.kind == kind } }.count, of: all.count)) {
            ForEach(f.rows(edges: edges, underLayer: s.picksLayer)) { r in
                EffectRow(row: r, f: f, usual: usual, same: same, live: live, set: set, done: { s.keepPreview(name, still: true); s.remember(kind) }, censor: { part in AnyView(CensorRows(s: s, f: f, ids: ids, part: part, set: set)) })
            }.environment(\.nameWidth, 104)
        }
    }
}

/// One setting of an effect.
struct EffectRow: View {
    let row: FXRow, f: ClipFX, usual: ClipFX
    /// The same effect on everything selected.
    let same: [ClipFX]
    let live: (@escaping (inout ClipFX) -> Void) -> Void, set: (@escaping (inout ClipFX) -> Void) -> Void
    let done: () -> Void
    let censor: (FXRow.CensorPart) -> AnyView

    var body: some View {
        let name = loc(row.title)
        switch row.kind {
        case let .dial(range, unit, get, put):
            let how: (times: Double, sign: String, scale: DialScale?, zero: String?) = switch unit {
            case .percent: (100, "%", nil, nil)
            case .degrees: (1, "°", nil, nil)
            case .turned(let most): (most, "°", nil, nil)
            case .frames(let off): (1, "", .steps(Array(0...Int(range.upperBound)).map(Double.init)), loc(off))
            case .lines(let all): (1, "p", .steps(all), nil)
            }
            Dial(title: name, value: get(f), range: range, zero: range.lowerBound < 0 ? 0 : nil, usual: get(usual), times: how.times, unit: how.sign, atZero: how.zero, mixed: same.contains { abs(get($0) - get(f)) > 0.004 }, scale: how.scale, live: { v in live { put(&$0, v) } }, done: done)
        case let .pick(all, get, put):
            // (a few short ones lie next to each other, as on the iPhone)
            if all.count < 4, all.map({ loc($0).count }).reduce(0, +) < 25 {
                HStack(spacing: 8) {
                    Text(name).font(.system(size: 12.5)).foregroundStyle(Ink.soft).fixedSize()
                    Choice(pick: Binding { get(f) } set: { v in set { put(&$0, v) } }, all: all.indices.map { ($0, loc(all[$0])) }, wide: true)
                }.frame(height: 30)
            } else { PickRow(title: name, value: get(f), all: all.indices.map { ($0, loc(all[$0])) }) { v in set { put(&$0, v) } } }
        case let .flip(note, get, put): SwitchRow(title: name, on: get(f), note: note.map { loc($0) }) { v in set { put(&$0, v) } }
        case let .color(get, put): ColorRow(title: name, color: get(f), live: { c in live { put(&$0, c) } }, done: done)
        case let .button(icon, go): Button { set(go) } label: { Label(name, systemImage: icon) }.buttonStyle(Plain())
        case .note: Text(name).font(.small).foregroundStyle(Ink.soft).fixedSize(horizontal: false, vertical: true)
        case let .censor(part): censor(part)
        }
    }
}

extension Session {
    /// The next one starts as this one was set, as on the iPhone.
    func remember(_ k: FXKind) { p.looks(picked).lazy.flatMap(\.fxs).first { $0.kind == k }?.remember() }
}

// MARK: - More effects at once

/// The one on top goes on last. Dragged up and down, and the whole set can be kept for every project.
struct EffectOrder: View {
    let s: Session, all: [ClipFX], set: (String, @escaping (inout Looks) -> Void) -> Void
    @ObservedObject private var saved = FXFavoriteStacks.shared
    @State private var held: (k: FXKind, by: Double)?
    private let high = 28.0

    var body: some View {
        let shown = Array(all.reversed()), kept = saved.all.contains { $0.matches(all) }
        Fold(title: loc("Order"), open: false) {
            VStack(spacing: 0) {
                ForEach(Array(shown.enumerated()), id: \.element.kind) { n, f in row(shown.map(\.kind), n, f.kind) }
            }.background(RoundedRectangle(cornerRadius: 7).fill(Ink.back)).overlay(RoundedRectangle(cornerRadius: 7).stroke(Ink.line))
            Text(loc("Drag to change the order. The top one goes on last, on top of the others.")).font(.small).foregroundStyle(Ink.soft).fixedSize(horizontal: false, vertical: true)
            if let w = FXStack.warning(all) { Label(loc(w), systemImage: "exclamationmark.triangle").font(.small).foregroundStyle(Ink.warn).fixedSize(horizontal: false, vertical: true) }
            Button { if saved.add(all, title: { loc($0.name) }) != nil { Desk.shared.say(loc("Saved to Favorites in Effects")) } } label: { Label(loc(kept ? "In Favorites" : "Save to Favorites"), systemImage: kept ? "heart.fill" : "heart") }
                .buttonStyle(Plain(on: kept)).disabled(kept)
        }
    }
    /// One effect (by itself: the older compiler of the build machine gives up on the whole list at once).
    private func row(_ kinds: [FXKind], _ n: Int, _ k: FXKind) -> some View {
        let mine: Bool = held?.k == k
        let down: Double = mine ? held?.by ?? 0 : 0
        let back: Color = mine ? Ink.raised : .clear
        let drag = DragGesture(minimumDistance: 2).onChanged { v in held = (k: k, by: Double(v.translation.height)) }.onEnded { v in
            held = nil
            let by = Int((Double(v.translation.height) / high).rounded())
            move(kinds, n, n + by)
        }
        return face(k).padding(.horizontal, 8).frame(height: high)
            .background(RoundedRectangle(cornerRadius: 6).fill(back)).contentShape(Rectangle())
            .offset(y: down).zIndex(mine ? 1 : 0)
            .gesture(drag)
            .accessibilityElement(children: .combine).accessibilityLabel(loc(k.name))
            .accessibilityAdjustableAction { d in move(kinds, n, d == .increment ? n - 1 : n + 1) }
    }
    private func face(_ k: FXKind) -> some View {
        HStack(spacing: 8) {
            Image(systemName: k.icon).font(.system(size: 11)).foregroundStyle(Ink.groupLook).frame(width: 18)
            Text(loc(k.name)).font(.system(size: 12.5)).lineLimit(1)
            Spacer(minLength: 0)
            Image(systemName: "line.3.horizontal").font(.system(size: 11)).foregroundStyle(Ink.faint)
        }
    }
    /// `kinds` from the top, as they are seen.
    private func move(_ kinds: [FXKind], _ from: Int, _ to: Int) {
        let to = min(max(0, to), kinds.count - 1)
        guard from != to else { return }
        var n = kinds
        n.insert(n.remove(at: from), at: to)
        let order = Array(n.reversed())
        set(loc("Order")) { l in l.fxs = order.compactMap { k in l.fxs.first { $0.kind == k } } + l.fxs.filter { !order.contains($0.kind) } }
    }
}

// MARK: - A filter

/// Its strength, and the sliders it came with: grain or a vignette of a ready one, what was picked when a filter of
/// one's own was saved.
struct FilterRows: View {
    let s: Session, f: LookFilter, mixed: Bool
    let live: (@escaping (inout Looks) -> Void) -> Void, set: (String, @escaping (inout Looks) -> Void) -> Void
    private var name: String { f.own?.name ?? FilterLibrary.def(f.id).map { loc($0.name) } ?? Tool.oneFilter }
    private func put(_ k: WritableKeyPath<FilterFX, Double>) -> (inout LookFilter, Double) -> Void { { x, v in var n = x.shownFX ?? FilterFX(); n[keyPath: k] = v; x.fx = n } }
    private func dial(_ t: String, _ v: Double, _ zero: Double, _ r: ClosedRange<Double> = 0...1, _ put: @escaping (inout LookFilter, Double) -> Void) -> some View {
        Dial(title: t, value: v, range: r, zero: zero, live: { n in live { l in if var x = l.filter, x.id == f.id { put(&x, n); l.filter = x } } }, done: { s.keepPreview(Tool.oneFilter, still: true) })
    }
    var body: some View {
        Button(name) { s.use(.filters) }.buttonStyle(Plain()).help(L("Pick another one", "Vybrat jiný"))
        Dial(title: L("Strength", "Síla"), value: f.strength, range: 0...1, zero: 1, unit: "%", mixed: mixed, live: { v in live { $0.filter?.strength = v } }, done: { s.keepPreview(L("Strength of the filter", "Síla filtru"), still: true) })
        if let own = f.own {
            ForEach(own.params.flatMap { [$0] + $0.subParams }) { k in
                let was: Double = { var l = Bombocut.Look(); l.effects = own.effects; return k.get(l) }()
                dial(loc(k.title), f.ownValue(k) ?? k.neutral, was, k.range) { x, v in var t = x.tweaks ?? [:]; t[k.rawValue] = v; x.tweaks = t }
            }
        } else {
            let own = FilterLibrary.def(f.id)?.fx ?? FilterFX(), now = f.shownFX ?? own, uses = own.uses
            if uses.grain {
                dial(loc("Grain"), now.grain, own.grain, 0...1, put(\.grain))
                dial(loc("Grain size"), now.grainSize, own.grainSize, 0...1, put(\.grainSize))
            }
            if uses.vignette { dial(loc("Vignette"), now.vignette, own.vignette, 0...1, put(\.vignette)) }
            if uses.halation { dial(loc("Halation"), now.halation, own.halation, 0...1, put(\.halation)) }
        }
    }
}
