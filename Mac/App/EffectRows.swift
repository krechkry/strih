import SwiftUI
@testable import Bombocut

// What of an effect isn't a slider, the order of more effects on one thing, and what a filter can change.

/// A section for every effect that is on what is selected.
struct EffectsPart: View {
    let s: Session, all: [Looks]
    let live: (@escaping (inout Looks) -> Void) -> Void, set: (String, @escaping (inout Looks) -> Void) -> Void
    /// Every kind once, as it is on the first that has it.
    private var effects: [ClipFX] { var seen: Set<FXKind> = []; return all.flatMap(\.fxs).filter { seen.insert($0.kind).inserted } }
    var body: some View {
        if all.count == 1, all[0].fxs.count > 1 { EffectOrder(s: s, all: all[0].fxs, set: set) }
        ForEach(effects, id: \.kind) { effect($0) }
    }
    private func effect(_ f: ClipFX) -> some View {
        let kind = f.kind, name = loc(kind.name), ids = Set(all.map(\.id))
        func live(_ body: @escaping (inout ClipFX) -> Void) { self.live { l in for k in l.fxs.indices where l.fxs[k].kind == kind { body(&l.fxs[k]) } } }
        func set(_ body: @escaping (inout ClipFX) -> Void) { self.set(name) { l in for k in l.fxs.indices where l.fxs[k].kind == kind { body(&l.fxs[k]) } }; s.remember(kind) }
        let same = all.flatMap(\.fxs).filter { $0.kind == kind }, usual = ClipFX.factory(kind)
        // (what was found in this clip isn't a setting)
        let plain = f.isCensor ? f.censorSettings.remembered == usual.censorSettings.remembered && !f.censorSettings.isAimed : f == usual
        func mixed(_ d: FXDial) -> Bool { same.contains { abs(d.get($0) - d.get(f)) > 0.004 } }
        return Fold(title: name, changed: !plain, reset: { set { $0 = usual } }, remove: { self.set(L("Effect off", "Efekt pryč")) { $0.fxs.removeAll { $0.kind == kind } } }, some: onSome(all.filter { $0.fxs.contains { $0.kind == kind } }.count, of: all.count)) {
            if kind == .censor || kind == .censorBar { CensorRows(s: s, f: f, ids: ids, set: set) }
            ForEach(f.dials) { d in Dial(title: d.title, value: d.get(f), range: d.range, times: d.times, unit: d.unit, mixed: mixed(d), live: { v in live { d.put(&$0, v) } }, done: { s.keepPreview(name, still: true); s.remember(kind) }) }
            EffectRows(f: f, set: set, layer: s.picksLayer)
        }
    }
}

struct EffectRows: View {
    let f: ClipFX
    let set: (@escaping (inout ClipFX) -> Void) -> Void
    /// It lies on an adjustment layer.
    let layer: Bool
    private func note(_ t: String) -> some View { Text(t).font(.small).foregroundStyle(Ink.soft).fixedSize(horizontal: false, vertical: true) }

    var body: some View {
        switch f.kind {
        case .cameraShake:
            let x = f.shakeSettings
            func put(_ b: @escaping (inout CameraShakeFX) -> Void) { set { var n = $0.shakeSettings; b(&n); $0.shake = n } }
            return AnyView(Group {
                PickRow(title: L("Kind", "Druh"), value: x.style, all: ShakeStyle.allCases.map { ($0, loc($0.title)) }) { v in put { $0.style = v } }
                SwitchRow(title: loc("Hide edges"), on: x.autoZoom, note: loc("Zooms in just enough that the frame's edges never show")) { v in put { $0.autoZoom = v } }
                Button { put { $0.seed += 1 } } label: { Label(loc("Shuffle"), systemImage: "dice") }.buttonStyle(Plain())
            })
        case .vhs:
            let x = f.vhsSettings
            func put(_ b: @escaping (inout VHSFX) -> Void) { set { var n = $0.vhsSettings; b(&n); $0.vhs = n } }
            return AnyView(Group {
                PickRow(title: L("On the tape", "Nápis"), value: x.text, all: VHSText.allCases.map { ($0, loc($0.title)) }) { v in put { $0.text = v } }
                SwitchRow(title: loc("Date stamp"), on: x.date) { v in put { $0.date = v } }
                SwitchRow(title: loc("Clock"), on: x.time) { v in put { $0.time = v } }
                SwitchRow(title: loc("Timecode"), on: x.timecode) { v in put { $0.timecode = v } }
                SwitchRow(title: loc("Tracking band"), on: x.tracking, note: loc("The noisy, torn strip near the bottom of the picture")) { v in put { $0.tracking = v } }
                SwitchRow(title: loc("Torn bottom"), on: x.bottomNoise) { v in put { $0.bottomNoise = v } }
                SwitchRow(title: loc("Dark edges"), on: x.edges) { v in put { $0.edges = v } }
            })
        case .dropShadow:
            let x = f.shadowSettings
            return AnyView(Group {
                ShadowColor(color: x.color) { c in set { var n = $0.shadowSettings; n.color = c; $0.shadow = n } }
                note(loc("Shows where the picture doesn't fill the frame: cropped, zoomed out or moving."))
            })
        case .contactShadow:
            let x = f.contactSettings
            return AnyView(Group {
                Choice(pick: Binding { x.behind } set: { v in set { var n = $0.contactSettings; n.behind = v; $0.contact = n } }, all: [(false, loc("In front")), (true, loc("Behind"))], wide: true)
                note(loc("The picture stands on its bottom edge. Follows a cut-out, a GIF or a crop."))
            })
        case .stopMotion:
            return AnyView(rates(f.stopMotionSettings.fps) { r in set { var n = $0.stopMotionSettings; n.fps = r; $0.stopMotion = n } })
        case .slowShutter:
            return AnyView(rates(f.slowShutterSettings.fps) { r in set { var n = $0.slowShutterSettings; n.fps = r; $0.slowShutter = n } })
        case .dadcam:
            let x = f.dadcamSettings
            func put(_ b: @escaping (inout DadcamFX) -> Void) { set { var n = $0.dadcamSettings; b(&n); $0.dadcam = n } }
            return AnyView(Group {
                PickRow(title: loc("Resolution"), value: x.resolution, all: DadcamResolution.allCases.map { ($0, $0.title) }) { v in put { $0.resolution = v } }
                PickRow(title: loc("Color"), value: x.color, all: DadcamColor.allCases.map { ($0, loc($0.title)) }) { v in put { $0.color = v } }
            })
        case .lensBlur:
            let x = f.lensSettings
            func put(_ b: @escaping (inout LensBlurFX) -> Void) { set { var n = $0.lensSettings; b(&n); $0.lens = n } }
            return AnyView(Group {
                PickRow(title: loc("Blades"), value: x.blades, all: BokehBlades.allCases.map { ($0, loc($0.title)) }) { v in put { $0.blades = v } }
                SwitchRow(title: loc("Use subject"), on: x.useSubject, note: loc("The subject stays sharp, only the background blurs, like a shallow focus")) { v in put { $0.useSubject = v } }
                if x.useSubject { PickRow(title: loc("Subject"), value: x.subject, all: BokehSubject.allCases.map { ($0, loc($0.title)) }) { v in put { $0.subject = v } } }
            })
        case .helios:
            let x = f.heliosSettings
            func put(_ b: @escaping (inout HeliosFX) -> Void) { set { var n = $0.heliosSettings; b(&n); $0.helios = n } }
            return AnyView(Group {
                SwitchRow(title: loc("Keep the subject sharp"), on: x.useSubject, note: loc("The subject stays sharp anywhere in the frame, not only in the middle")) { v in put { $0.useSubject = v } }
                if x.useSubject { PickRow(title: loc("Subject"), value: x.subject, all: BokehSubject.allCases.map { ($0, loc($0.title)) }) { v in put { $0.subject = v } } }
            })
        case .invertColor:
            let x = f.invertSettings
            func put(_ b: @escaping (inout InvertColorFX) -> Void) { set { var n = $0.invertSettings; b(&n); $0.invert = n } }
            return AnyView(Group {
                SwitchRow(title: loc("Red"), on: x.red) { v in put { $0.red = v } }
                SwitchRow(title: loc("Green"), on: x.green) { v in put { $0.green = v } }
                SwitchRow(title: loc("Blue"), on: x.blue) { v in put { $0.blue = v } }
            })
        case .paper:
            let x = f.paperSettings
            return AnyView(Group {
                PickRow(title: loc("Paper"), value: x.kind, all: PaperKind.allCases.map { ($0, loc($0.title)) }) { v in set { var n = $0.paperSettings; n.kind = v; $0.paper = n } }
                note(L("Folds, stains and grain of a real sheet. Hold frames says how long one sheet stays, at 0 it is always the same one. It only darkens, so nothing shows on black.", "Přehyby, skvrny a zrno skutečného papíru. Držet snímky říká, jak dlouho leží jeden list, na 0 je pořád stejný. Jen ztmavuje, takže na černé není vidět."))
            })
        case .wiggle: return AnyView(note(L("Hold frames: how long one drawing stays before it jumps to the next one, at 0 it flows smoothly.", "Držet snímky: jak dlouho stojí jedna kresba, než skočí na další. Na 0 se vlní plynule.")))
        default: return AnyView(EmptyView())
        }
    }
    /// (every rate builds the video again, so no slider)
    private func rates(_ now: Double, _ go: @escaping (Double) -> Void) -> some View {
        let all = StopMotionFX.rates, near = all.min { abs($0 - now) < abs($1 - now) } ?? now
        return PickRow(title: L("Pictures a second", "Obrázků za s"), value: near, all: all.map { ($0, "\(Int($0))") }, set: go)
    }
}
private struct ShadowColor: View {
    let color: RGBA, set: (RGBA) -> Void
    @State private var now: RGBA?
    var body: some View { ColorRow(title: L("Color", "Barva"), color: now ?? color, live: { now = $0 }, done: { if let c = now { set(c) }; now = nil }) }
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
                ForEach(Array(shown.enumerated()), id: \.element.kind) { n, f in
                    let mine = held?.k == f.kind
                    HStack(spacing: 8) {
                        Image(systemName: f.kind.icon).font(.system(size: 11)).foregroundStyle(Ink.groupLook).frame(width: 18)
                        Text(loc(f.kind.name)).font(.system(size: 12.5)).lineLimit(1)
                        Spacer(minLength: 0)
                        Image(systemName: "line.3.horizontal").font(.system(size: 11)).foregroundStyle(Ink.faint)
                    }
                    .padding(.horizontal, 8).frame(height: high).background(RoundedRectangle(cornerRadius: 6).fill(mine ? Ink.raised : .clear)).contentShape(Rectangle())
                    .offset(y: mine ? held!.by : 0).zIndex(mine ? 1 : 0)
                    .gesture(DragGesture(minimumDistance: 2).onChanged { held = (f.kind, $0.translation.height) }.onEnded { v in
                        held = nil
                        move(shown.map(\.kind), n, n + Int((v.translation.height / high).rounded()))
                    })
                    .accessibilityElement(children: .combine).accessibilityLabel(loc(f.kind.name))
                    .accessibilityAdjustableAction { d in move(shown.map(\.kind), n, d == .increment ? n - 1 : n + 1) }
                }
            }.background(RoundedRectangle(cornerRadius: 7).fill(Ink.back)).overlay(RoundedRectangle(cornerRadius: 7).stroke(Ink.line))
            Text(loc("Drag to change the order. The top one goes on last, on top of the others.")).font(.small).foregroundStyle(Ink.soft).fixedSize(horizontal: false, vertical: true)
            if let w = FXStack.warning(all) { Label(loc(w), systemImage: "exclamationmark.triangle").font(.small).foregroundStyle(Ink.warn).fixedSize(horizontal: false, vertical: true) }
            Button { if saved.add(all, title: { loc($0.name) }) != nil { Desk.shared.say(loc("Saved to Favorites in Effects")) } } label: { Label(loc(kept ? "In Favorites" : "Save to Favorites"), systemImage: kept ? "heart.fill" : "heart") }
                .buttonStyle(Plain(on: kept)).disabled(kept)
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
