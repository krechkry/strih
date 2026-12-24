import SwiftUI
@testable import Bombocut

/// The right side: what is selected and what can be done with it. With captions open it is their style.
struct Inspector: View {
    let s: Session
    var body: some View {
        let p = s.p, ids = s.picked
        let looks = p.looks(ids, at: s.keyTime).filter { l in !(p.overlays.first { $0.id == l.id }?.isText ?? false) }
        VStack(spacing: 0) {
            if s.tab == .captions, !ids.isEmpty, ids == s.brought { StylesPanel(s: s).lit([.style]) }
            else if let o = p.overlays.first(where: { ids.contains($0.id) && $0.isText }) { TextPart(s: s, o: o).id(o.id) }
            else if !looks.isEmpty { LooksPart(s: s, all: looks) }
            else if p.audio.contains(where: { ids.contains($0.id) }) { SoundPart(s: s, all: p.audio.filter { ids.contains($0.id) }) }
            else if let id = s.pickedCut, let j = p.joints.first(where: { $0.id == id }) { CutPart(s: s, j: j) }
            else if s.tab == .captions { StylesPanel(s: s).lit([.style]) }
            else { VideoPart(s: s) }
        }.frame(maxHeight: .infinity, alignment: .top).environment(\.aim, s.aim)
    }
}

private struct Head: View {
    let title: String
    var note: String?
    /// The things it is about: when they aren't in the picture now, it says so.
    var s: Session?, ids: Set<UUID> = []
    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title).font(.head).lineLimit(1)
            if let s { Away(s: s, ids: ids, note: note) } else if let note { Text(note).font(.small).foregroundStyle(Ink.soft).lineLimit(2) }
        }.frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 14).padding(.top, 14).padding(.bottom, 10)
        .overlay(alignment: .bottom) { Rectangle().fill(Ink.line).frame(height: 1) }
    }
}

/// What is selected lies somewhere else than the playhead: a way to it. (A view of its own, it looks at the time.)
private struct Away: View {
    let s: Session, ids: Set<UUID>, note: String?
    var body: some View {
        if !s.stage.playing, s.isAway(ids) {
            Button { s.show(ids) } label: {
                HStack(spacing: 4) { Text(L("Not in the picture now.", "Teď není v obraze.")).foregroundStyle(Ink.soft); Text(L("Show", "Ukázat")).foregroundStyle(Ink.pick).underline() }.font(.small)
            }.buttonStyle(.plain).help(L("The playhead goes to it", "Playhead na něj skočí"))
        } else if let note { Text(note).font(.small).foregroundStyle(Ink.soft).lineLimit(2) }
    }
}

/// How loud, in decibels: 0 is as recorded, all the way down is silence.
private struct LoudDial: View {
    let value: Double
    let live: (Double) -> Void
    let done: () -> Void
    static let low = -36.0
    var body: some View {
        Dial(title: L("Volume", "Hlasitost"), value: value < 0.016 ? Self.low : max(Self.low, 20 * log10(value)), range: Self.low...12, zero: 0, times: 1, unit: "dB",
             live: { live($0 <= Self.low + 0.2 ? 0 : pow(10, $0 / 20)) }, done: done)
    }
}

/// Cleaning a voice: one switch, how much, and what it is just doing.
private struct CleanRows: View {
    let speech: SpeechFX?
    let set: (Double?) -> Void
    let live: (Double) -> Void
    let done: () -> Void
    @ObservedObject private var work = SpeechCleanup.shared
    var body: some View {
        let on = (speech?.denoise ?? 0) > 0.001
        SwitchRow(title: L("Clean the voice", "Vyčistit hlas"), on: on, note: L("Takes away noise, wind and hum.", "Odstraní šum, vítr a hučení.")) { set($0 ? 0.85 : nil) }
        if on {
            Dial(title: L("How much", "Jak moc"), value: speech?.denoise ?? 0, range: 0.1...1, unit: "%", live: live, done: done)
            if !work.progress.isEmpty { HStack(spacing: 6) { ProgressView().controlSize(.mini); Text(L("Cleaning…", "Čistím…")).font(.small).foregroundStyle(Ink.soft) } }
        }
    }
}

// MARK: A cut

/// A cut that was clicked on: its transition, or that there can be one.
private struct CutPart: View {
    let s: Session, j: Project.Joint
    var body: some View {
        Head(title: j.cut?.name ?? L("Cut", "Střih"), note: L("Between \(Files.name(j.before.mediaFile)) and \(Files.name(j.after.mediaFile)).", "Mezi \(Files.name(j.before.mediaFile)) a \(Files.name(j.after.mediaFile))."))
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                if let cut = j.cut { TransitionRows(s: s, id: j.id, cut: cut) } else {
                    VStack(alignment: .leading, spacing: 10) {
                        Text(L("Drag it to move it, the video stays as long as it is.", "Tažením ho posuneš, video zůstane stejně dlouhé.")).font(.small).foregroundStyle(Ink.soft)
                        Button(L("Add a transition", "Přidat přechod")) { s.use(.transition) }.buttonStyle(Plain())
                    }.padding(14)
                }
            }
        }
    }
}
private struct TransitionRows: View {
    let s: Session, id: UUID, cut: CutTransition
    var body: some View {
        Fold(tool: .transition, remove: { s.transition(nil, at: id) }) {
            HStack { Button(cut.name) { s.use(.transition) }.buttonStyle(Plain()).help(L("Pick another one", "Vybrat jiný")); Text(L("at its start", "na začátku klipu")).font(.small).foregroundStyle(Ink.soft) }
            Dial(title: L("Length", "Délka"), value: cut.duration, range: 0.1...2.5, zero: 0.5, times: 1, unit: "s", digits: 1,
                 live: { v in var n = cut; n.duration = v; let new = n; s.peek { try $0.setCut(id, new) } }, done: { s.keepPreview(L("Length of the transition", "Délka přechodu"), settled: true) })
        }
    }
}

// MARK: Clips and pictures over them

private struct LooksPart: View {
    let s: Session, all: [Looks]
    private var ids: Set<UUID> { Set(all.map(\.id)) }
    private var one: Looks { all[0] }
    private var clips: [Clip] { s.pickedClips }

    private func live(_ body: @escaping (inout Looks) -> Void) { let i = ids; s.show(i); let t = s.keyTime; s.preview(still: true) { $0.eachLook(i, at: t, body) } }
    private func set(_ what: String, _ body: @escaping (inout Looks) -> Void) { let i = ids; s.show(i); let t = s.keyTime; s.change(what, still: true) { $0.eachLook(i, at: t, body) } }
    private func keep(_ what: String) -> () -> Void { { s.keepPreview(what, still: true) } }

    var body: some View {
        let c = clips.first { $0.id == one.id }, layer = c == nil ? s.p.overlays.first { $0.id == one.id } : nil
        Head(title: all.count > 1 ? Tongue.count(all.count, ("clip", "clips"), ("klip", "klipy", "klipů")) : layer?.isAdjustment == true ? L("Adjustment layer", "Vrstva úprav") : layer?.kind.isSticker == true ? loc(layer!.title) : Files.name(c?.mediaFile ?? layer?.kind.mediaFile ?? ""),
             note: s.picksLayer && all.count == 1 ? (layer?.duration ?? 0).secs + ", " + L("changes everything under it", "mění všechno, co je pod ní") : all.count > 1 ? L("What you change here changes on all of them.", "Co tady změníš, změní se u všech.") : (c?.duration ?? layer?.duration ?? 0).secs + ", " + s.p.trackName(s.p.overlayLanes[one.id] ?? 1), s: s, ids: ids)
        let sounds = clips.contains { !$0.still && $0.gifLoop == nil } || s.p.overlays.contains { ids.contains($0.id) && $0.kind.isVideo && $0.clip?.clip.still != true }
        Rows {
            if all.count == 1, let c, let cut = c.cut { transition(c, cut) }
            if one.filter != nil { filter }
            ForEach(one.fxs.indices, id: \.self) { k in effect(one.fxs[k], k) }
            let some = clips.filter { !$0.still && $0.gifLoop == nil }
            if all.count == 1, let c = c ?? s.pickedClips.first, c.canSlip { SlipPart(s: s, c: c).id(c.id) }
            if !some.isEmpty { SpeedPart(s: s, some: some) }
            if let id = s.keyed { KeysPart(s: s, id: id) }
            if s.picksLayer { colors; opacity } else if s.picksDrawn {
                if all.count == 1, let layer { DrawnColor(s: s, o: layer) }
                picture(false)
                zoom
                colors
                opacity
                if one.blend != nil { blend }
            } else {
                CropPart(s: s, one: one, ids: ids, live: live, set: set)
                picture(layer != nil)
                zoom
                colors
                MaskPart(s: s, one: one, ids: ids, live: live, set: set, clip: c != nil, over: one.blend != nil)
                KeyPart(s: s, one: one, ids: ids, live: live, set: set)
                if clips.contains(where: { !$0.still }) { motionBlur }
                opacity
                if one.blend != nil { blend }
            }
            if sounds { sound }
        }
    }

    private func picture(_ over: Bool) -> some View {
        let t = one.transform, plain = { var x = ClipTransform(); if s.picksDrawn { x.scale = Clip.markSize }; return x }()
        return Fold(tool: .transform, changed: t != plain, reset: { set(L("Reset the picture", "Vrátit obraz")) { $0.transform = plain } }) {
            if let fill = one.fill, clips.contains(where: { abs(($0.aspect ?? s.p.canvas.aspect) - s.p.canvas.aspect) > 0.02 }) {
                HStack {
                    Text(L("In the frame", "Do rámu")).font(.system(size: 12.5)).foregroundStyle(Ink.soft).frame(width: 84, alignment: .leading)
                    Choice(pick: Binding { fill } set: { v in set(L("Fill the frame", "Vyplnit rám")) { $0.fill = v } }, all: [(true, L("Fill", "Vyplnit")), (false, L("Whole shot", "Celý záběr"))])
                    Spacer(minLength: 0)
                }.frame(height: 30).place(.fill)
            }
            // a layer is a part of the picture to begin with; 100 % is the whole of it, as with a clip
            let whole = over ? 1 / 0.7 : 1.0, usual = s.picksDrawn ? Clip.markSize : whole
            if over, let a = s.p.overlays.first(where: { $0.id == one.id && $0.kind.mediaFile != nil })?.aspect {
                let r = a / s.p.canvas.aspect, full = whole * max(r, 1 / r), still = abs(t.x) + abs(t.y) + abs(t.rotation) < 0.001
                HStack {
                    Text(L("In the frame", "Do rámu")).font(.system(size: 12.5)).foregroundStyle(Ink.soft).frame(width: 84, alignment: .leading)
                    Choice(pick: Binding { still && abs(t.scale - full) < 0.01 ? 1 : still && abs(t.scale - whole) < 0.01 ? 0 : -1 } set: { v in
                        set(L("Fill the frame", "Vyplnit rám")) { ($0.transform.x, $0.transform.y, $0.transform.rotation, $0.transform.scale) = (0, 0, 0, v == 1 ? full : whole) }
                    }, all: [(1, L("Fill", "Vyplnit")), (0, L("Whole shot", "Celý záběr"))])
                    Spacer(minLength: 0)
                }.frame(height: 30).place(.fill)
            }
            Dial(title: L("Size", "Velikost"), value: t.scale, range: 0.1...4 * whole, zero: usual, times: 100 / whole, unit: "%", live: { v in live { $0.transform.scale = v } }, done: keep(L("Size", "Velikost")))
            Dial(title: L("Sideways", "Do strany"), value: t.x, range: -1...1, zero: 0, unit: "%", live: { v in live { $0.transform.x = v } }, done: keep(L("Move", "Posunout")))
            Dial(title: L("Up and down", "Nahoru a dolů"), value: t.y, range: -1...1, zero: 0, unit: "%", live: { v in live { $0.transform.y = v } }, done: keep(L("Move", "Posunout")))
            Dial(title: L("Rotate", "Natočení"), value: t.rotation, range: -Double.pi...Double.pi, zero: 0, times: 180 / .pi, unit: "°", live: { v in live { $0.transform.rotation = v } }, done: keep(L("Rotate", "Natočit")))
            HStack(spacing: 6) {
                Text(loc("Mirror")).font(.system(size: 12.5)).foregroundStyle(Ink.soft).frame(width: 84, alignment: .leading)
                flip("arrow.left.and.right", L("Left to right", "Zleva doprava"), \.flipX)
                flip("arrow.up.and.down", L("Upside down", "Vzhůru nohama"), \.flipY)
                Spacer(minLength: 0)
            }.frame(height: 28)
        }
    }
    /// (kept with the crop, as on the iPhone)
    private func flip(_ icon: String, _ name: String, _ k: WritableKeyPath<CropRect, Bool>) -> some View {
        let on = one.crop?[keyPath: k] == true
        return Button { set(loc("Mirror")) { l in var c = l.crop ?? CropRect(); c[keyPath: k] = !on; l.crop = c.isEmpty ? nil : c } } label: { Image(systemName: icon).foregroundStyle(on ? Ink.pick : Ink.text).frame(width: 22) }
            .buttonStyle(Plain()).help(name).accessibilityLabel(name).accessibilityAddTraits(on ? .isSelected : [])
    }

    private var opacity: some View {
        let name = Tool.opacity.name
        return Fold(tool: .opacity, changed: one.opacity < 0.999, reset: { set(name) { $0.opacity = 1 } }) {
            Dial(title: L("How much", "Jak moc"), value: one.opacity, range: 0...1, zero: 1, unit: "%", live: { v in live { $0.opacity = v } }, done: keep(name))
        }
    }

    private var blend: some View {
        let name = Tool.blend.name, now = one.blend ?? .normal
        return Fold(tool: .blend, changed: now != .normal, open: false, reset: { set(name) { $0.blend = .normal } }) {
            PickRow(title: L("How", "Jak"), value: now, all: Blend.words) { v in set(name) { $0.blend = v } }
        }
    }

    /// A slow move closer or away over the whole length.
    private var zoom: some View {
        let z = one.autoZoom, name = Tool.zoom.name, how = z.map { $0.end.zoom >= $0.start.zoom ? 1 : 2 } ?? 0, much = z.map { max($0.start.zoom, $0.end.zoom) } ?? 1.12
        func made(_ how: Int, _ much: Double, _ was: AutoZoom?) -> AutoZoom? {
            guard how > 0 else { return nil }
            var n = was ?? AutoZoom()
            if was == nil { n.start.zoom = 1 }
            if how == 1 { if n.end.zoom < n.start.zoom { swap(&n.start, &n.end) }; n.end.zoom = much } else { if n.end.zoom >= n.start.zoom { swap(&n.start, &n.end) }; n.start.zoom = much }
            return n
        }
        return Fold(tool: .zoom, changed: z != nil, open: false) {
            Choice(pick: Binding { how } set: { v in set(name) { $0.autoZoom = made(v, much, $0.autoZoom) } }, all: [(0, L("Off", "Vypnuto")), (1, L("Closer", "Přiblížit")), (2, L("Away", "Oddálit"))], wide: true)
            if z != nil { Dial(title: L("How much", "Jak moc"), value: much - 1, range: 0.02...0.6, zero: 0.12, unit: "%", live: { v in live { $0.autoZoom = made(how, 1 + v, $0.autoZoom) } }, done: keep(name)) }
        }
    }

    private var filter: some View {
        Fold(tool: .filters, remove: { set(L("Look off", "Look pryč")) { $0.filter = nil } }) {
            if let f = one.filter {
                Button(FilterLibrary.def(f.id).map { loc($0.name) } ?? "Look") { s.use(.filters) }.buttonStyle(Plain()).help(L("Pick another one", "Vybrat jiný"))
                Dial(title: L("Strength", "Síla"), value: f.strength, range: 0...1, zero: 1, unit: "%", live: { v in live { $0.filter?.strength = v } }, done: keep(L("Strength of the look", "Síla looku")))
            }
        }
    }

    private var colors: some View {
        let every = Session.light + Session.film
        return Fold(tool: .adjust, changed: every.contains { !one.effects.isPlain($0) }, open: s.picksLayer, reset: { set(L("Reset the colors", "Vrátit barvy")) { l in for k in every { l.effects.put(k, k.neutral) } } }) {
            ForEach(Session.light) { dial($0) }
            Text("Film").font(.system(size: 11.5, weight: .medium)).foregroundStyle(Ink.faint).padding(.top, 6)
            ForEach(Session.film) { dial($0) }
        }
    }
    private func dial(_ k: LookParam) -> some View {
        Dial(title: loc(k.title), value: one.effects.value(k), range: k.range, zero: k.neutral, live: { v in live { $0.effects.put(k, v) } }, done: keep(loc(k.title)))
    }

    private var volume: some View {
        Fold(tool: .volume, changed: abs(one.volume - 1) > 0.001, reset: { set(Tool.volume.name) { $0.volume = 1 } }) {
            LoudDial(value: one.volume, live: { v in live { $0.volume = v } }, done: keep(Tool.volume.name))
        }
    }
    @ViewBuilder private var sound: some View {
        if let c = clips.first(where: { !$0.still }) {
            Fold(tool: .speech, changed: one.speech != nil, open: false) {
                CleanRows(speech: one.speech, set: { v in set(L("Clean the voice", "Vyčistit hlas")) { l in l.speech = v.map { d in var f = l.speech ?? SpeechFX(); f.denoise = d; return f } } },
                          live: { v in live { $0.speech?.denoise = v } }, done: keep(L("Clean the voice", "Vyčistit hlas")))
            }
            volume
            QuietPart(s: s, clips: clips.filter { !$0.still })
            Fold(tool: .fades, changed: c.fades.in + c.fades.out > 0.001, open: false) {
                fade(L("Fade in", "Nástup"), c.fades.in, \.fadeIn)
                fade(L("Fade out", "Doznění"), c.fades.out, \.fadeOut)
            }
        } else { volume }
    }
    private func fade(_ t: String, _ v: Double, _ k: WritableKeyPath<Clip, Double>) -> some View {
        let i = ids
        return Dial(title: t, value: v, range: 0...Fade.most, zero: 0, times: 1, unit: "s", digits: 1, live: { n in s.preview(still: true) { q in q.editClips(i) { $0[keyPath: k] = n } } }, done: keep(t))
    }

    private var motionBlur: some View {
        let c = clips[0], i = ids, name = Tool.blur.name
        func set(_ body: @escaping (inout Clip) -> Void) { s.change(name, still: true) { $0.editClips(i, body) } }
        return Fold(tool: .blur, changed: c.motionBlurOn, open: false, reset: { set { ($0.motionBlurOn, $0.motionBlur) = (false, 0.5) } }) {
            SwitchRow(title: L("On", "Zapnuto"), on: c.motionBlurOn, note: L("What moves gets a soft trail, as with a slow shutter.", "Co se hýbe, nechá za sebou měkkou stopu jako při delší závěrce.")) { v in set { $0.motionBlurOn = v } }
            if c.motionBlurOn {
                Dial(title: L("How much", "Jak moc"), value: c.motionBlur, range: 0.01...1, zero: 0.5, unit: "%", live: { v in s.preview(still: true) { $0.editClips(i) { $0.motionBlur = v } } }, done: keep(name))
                PickRow(title: L("Which way", "Kam"), value: c.blurDirection, all: BlurDirection.allCases.map { ($0, loc($0.title)) }) { v in set { $0.blurDirection = v } }
            }
        }
    }

    private func transition(_ c: Clip, _ cut: CutTransition) -> some View { TransitionRows(s: s, id: c.id, cut: cut) }

    private func effect(_ f: ClipFX, _ n: Int) -> some View {
        let kind = f.kind, name = loc(kind.name)
        func live(_ body: @escaping (inout ClipFX) -> Void) { self.live { l in for k in l.fxs.indices where l.fxs[k].kind == kind { body(&l.fxs[k]) } } }
        func set(_ body: @escaping (inout ClipFX) -> Void) { self.set(name) { l in for k in l.fxs.indices where l.fxs[k].kind == kind { body(&l.fxs[k]) } } }
        return Fold(title: name, remove: { set2(name, kind) }) {
            ForEach(f.dials) { d in Dial(title: d.title, value: d.get(f), range: d.range, times: d.times, unit: d.unit, live: { v in live { d.put(&$0, v) } }, done: keep(name)) }
            switch kind {
            case .cameraShake:
                PickRow(title: L("Kind", "Druh"), value: f.shakeSettings.style, all: ShakeStyle.allCases.map { ($0, loc($0.title)) }) { v in set { var x = $0.shakeSettings; x.style = v; $0.shake = x } }
            case .vhs:
                PickRow(title: L("On the tape", "Nápis"), value: f.vhsSettings.text, all: VHSText.allCases.map { ($0, loc($0.title)) }) { v in set { var x = $0.vhsSettings; x.text = v; $0.vhs = x } }
                SwitchRow(title: L("Date", "Datum"), on: f.vhsSettings.date) { v in set { var x = $0.vhsSettings; x.date = v; $0.vhs = x } }
            case .censor:
                PickRow(title: L("Cover", "Zakrýt"), value: f.censorSettings.faces, all: [(true, L("Faces", "Tváře")), (false, L("Whole picture", "Celý obraz"))]) { v in
                    set { var x = $0.censorSettings; x.faces = v; x.area = v ? .none : .whole; $0.censor = x }
                    if v { s.findFaces(ids, .censor) }
                }
                PickRow(title: L("With", "Čím"), value: f.censorSettings.style, all: CensorStyle.allCases.map { ($0, loc($0.title)) }) { v in set { var x = $0.censorSettings; x.style = v; $0.censor = x } }
            default: EmptyView()
            }
            if kind == .censor || kind == .censorBar, let h = s.hunting {
                VStack(alignment: .leading, spacing: 4) { Text(L("Finding faces…", "Hledám tváře…")).font(.small).foregroundStyle(Ink.soft); Bar(part: h) }
            }
        }
    }
    private func set2(_ name: String, _ k: FXKind) { set(L("Effect off", "Efekt pryč")) { $0.fxs.removeAll { $0.kind == k } } }
}

/// One slider of an effect.
struct FXDial: Identifiable {
    let title: String, range: ClosedRange<Double>
    var times = 100.0, unit = "%"
    let get: (ClipFX) -> Double, put: (inout ClipFX, Double) -> Void
    var id: String { title }
}
extension ClipFX {
    /// The few sliders that matter. The rest stays as it came (or as it was set on the iPhone).
    var dials: [FXDial] {
        func d<T>(_ t: String, _ at: WritableKeyPath<ClipFX, T?>, _ now: KeyPath<ClipFX, T>, _ k: WritableKeyPath<T, Double>, in r: ClosedRange<Double> = 0...1, times: Double = 100, unit: String = "%") -> FXDial {
            FXDial(title: t, range: r, times: times, unit: unit, get: { $0[keyPath: now][keyPath: k] }, put: { f, v in var x = f[keyPath: now]; x[keyPath: k] = v; f[keyPath: at] = x })
        }
        let strength = L("Strength", "Síla"), speed = L("Speed", "Rychlost"), blur = L("Softness", "Měkkost")
        switch kind {
        case .cameraShake: return [d(strength, \.shake, \.shakeSettings, \.intensity), d(speed, \.shake, \.shakeSettings, \.frequency)]
        case .censor: return [d(strength, \.censor, \.censorSettings, \.blockSize)]
        case .censorBar: return [d(L("Height", "Výška"), \.censor, \.censorSettings, \.barThickness), d(L("Width", "Šířka"), \.censor, \.censorSettings, \.barWidth)]
        case .vhs: return [d(strength, \.vhs, \.vhsSettings, \.intensity), d(L("Noise", "Šum"), \.vhs, \.vhsSettings, \.noise)]
        case .dropShadow: return [d(strength, \.shadow, \.shadowSettings, \.opacity), d(blur, \.shadow, \.shadowSettings, \.blur), d(L("Distance", "Vzdálenost"), \.shadow, \.shadowSettings, \.distance)]
        case .contactShadow: return [d(strength, \.contact, \.contactSettings, \.opacity), d(blur, \.contact, \.contactSettings, \.blur), d(L("Length", "Délka"), \.contact, \.contactSettings, \.length)]
        case .stopMotion: return [d(L("Pictures a second", "Obrázků za s"), \.stopMotion, \.stopMotionSettings, \.fps, in: 4...15, times: 1, unit: "")]
        case .slowShutter: return [d(L("Pictures a second", "Obrázků za s"), \.slowShutter, \.slowShutterSettings, \.fps, in: 4...15, times: 1, unit: ""), d(L("Trail", "Šmouha"), \.slowShutter, \.slowShutterSettings, \.shutter, in: 0.1...1)]
        case .dadcam: return [d(strength, \.dadcam, \.dadcamSettings, \.strength), d(L("Glow", "Záře"), \.dadcam, \.dadcamSettings, \.glow)]
        case .lowQuality: return [d(L("Fewer pixels", "Méně pixelů"), \.lowQuality, \.lowQualitySettings, \.pixelation), d(L("Fewer colors", "Méně barev"), \.lowQuality, \.lowQualitySettings, \.colorLoss), d(L("Noise", "Šum"), \.lowQuality, \.lowQualitySettings, \.noise)]
        case .lensBlur: return [d(strength, \.lens, \.lensSettings, \.amount), d(L("Lights", "Světla"), \.lens, \.lensSettings, \.highlights)]
        case .helios: return [d(strength, \.helios, \.heliosSettings, \.amount), d(L("Swirl", "Víření"), \.helios, \.heliosSettings, \.swirl), d(L("Sharp middle", "Ostrý střed"), \.helios, \.heliosSettings, \.sharpArea)]
        case .gaussianBlur: return [d(strength, \.gaussian, \.gaussianSettings, \.amount)]
        case .wiggle: return [d(strength, \.wiggle, \.wiggleSettings, \.amount), d(L("Size", "Velikost"), \.wiggle, \.wiggleSettings, \.size), d(speed, \.wiggle, \.wiggleSettings, \.speed)]
        case .invertColor: return []
        }
    }
}
extension Effects {
    func value(_ k: LookParam) -> Double { k.get(Bombocut.Look(effects: self)) }
    mutating func put(_ k: LookParam, _ v: Double) { var l = Bombocut.Look(effects: self); k.set(&l, v); self = l.effects }
    func isPlain(_ k: LookParam) -> Bool { abs(value(k) - k.neutral) < 0.001 }
}

// MARK: A text over the video

private struct TextPart: View {
    let s: Session, o: Overlay
    @State private var text = ""
    @State private var wait: Task<Void, Never>?
    @FocusState private var typing: Bool

    private func edit(_ q: inout Project, _ body: (inout Overlay) -> Void) { if let k = q.overlays.firstIndex(where: { $0.id == o.id }) { body(&q.overlays[k]) } }
    private func write() {
        wait?.cancel()
        let t = text
        guard case .text(let was) = s.doc.project.overlays.first(where: { $0.id == o.id })?.kind, was != t else { return }
        s.change(L("Text", "Text"), still: true) { q in edit(&q) { $0.kind = .text(t) } }
    }
    var body: some View {
        Head(title: "Text", note: L("Drag it in the picture to where you want it.", "V obraze ho chytni a dej, kam chceš."), s: s, ids: [o.id])
        Rows {
            Group {
                VStack(alignment: .leading, spacing: 8) {
                    TextField(L("Your text", "Tvůj text"), text: $text, axis: .vertical).textFieldStyle(.plain).font(.system(size: 14)).lineLimit(2...6).focused($typing)
                        .padding(9).background(RoundedRectangle(cornerRadius: 8).fill(Ink.back)).overlay(RoundedRectangle(cornerRadius: 8).stroke(typing ? Ink.pick : Ink.line))
                        .accessibilityLabel(L("Your text", "Tvůj text")).onExitCommand { typing = false }
                        .onChange(of: text) { _, t in
                            guard typing else { return }
                            s.preview(still: true) { q in edit(&q) { $0.kind = .text(t) } }
                            wait?.cancel()
                            wait = Task { try? await Task.sleep(for: .milliseconds(900)); if !Task.isCancelled { write() } }
                        }
                        .onChange(of: typing) { _, on in if !on { write() } else if s.newText != o.id { s.show([o.id]) } }
                    LazyVGrid(columns: [GridItem(.flexible(), spacing: 6), GridItem(.flexible(), spacing: 6), GridItem(.flexible())], spacing: 6) {
                        ForEach(TextLook.all) { l in
                            let on = l.fits(o.style)
                            Button { dress(l) } label: {
                                Text(l.name).font(.system(size: 12, weight: on ? .semibold : .regular)).lineLimit(1).minimumScaleFactor(0.8).padding(.horizontal, 5).frame(maxWidth: .infinity).frame(height: 28).background(RoundedRectangle(cornerRadius: 6).fill(Ink.control))
                                    .overlay(RoundedRectangle(cornerRadius: 6).stroke(on ? Ink.pick : Ink.line, lineWidth: on ? 1.5 : 1)).contentShape(Rectangle())
                            }.buttonStyle(.plain).accessibilityAddTraits(on ? .isSelected : [])
                        }
                    }
                }.padding(14).overlay(alignment: .bottom) { Rectangle().fill(Ink.line).frame(height: 1) }.place(.style, round: 0)
                KeysPart(s: s, id: o.id)
                StyleEditor(style: o.style, text: true, live: { n in s.show([o.id]); s.preview(still: true) { q in edit(&q) { $0.style = n } } }, done: { s.keepPreview(L("Style of the text", "Vzhled textu"), still: true) })
                Fold(title: L("In and out", "Příchod a odchod")) {
                    PickRow(title: L("Comes in", "Přijde"), value: o.anim.inAnim, all: MotionAnim.texts) { v in s.change(L("Movement of the text", "Pohyb textu"), still: true) { q in edit(&q) { $0.anim.inAnim = v } } }
                    PickRow(title: L("Goes out", "Odejde"), value: o.anim.outAnim, all: MotionAnim.texts) { v in s.change(L("Movement of the text", "Pohyb textu"), still: true) { q in edit(&q) { $0.anim.outAnim = v } } }
                }
                let now = s.keyTime
                Fold(tool: .blend, changed: o.opacity < 0.999 || o.blend != .normal || o.behindSubject) {
                    Dial(title: Tool.opacity.name, value: now == nil ? o.opacity : o.pose(at: now!).opacity, range: 0...1, zero: 1, unit: "%", live: { v in s.preview(still: true) { q in q.eachLook([o.id], at: now) { $0.opacity = v } } }, done: { s.keepPreview(Tool.opacity.name, still: true) })
                    PickRow(title: Tool.blend.name, value: o.blend, all: Blend.words) { v in s.change(Tool.blend.name, still: true) { q in edit(&q) { $0.blend = v } } }
                    SwitchRow(title: L("Behind the person", "Za postavou"), on: o.behindSubject, note: L("The person in the shot covers the text.", "Člověk v záběru text zakryje.")) { v in s.change(L("Text behind the person", "Text za postavou"), still: true) { q in q.behind(o.id, v) } }
                }
            }
        }
        .onAppear { if case .text(let t) = o.kind { text = t }; if s.newText == o.id { s.newText = nil
                Task {
                    try? await Task.sleep(for: .milliseconds(30))
                    typing = true
                    try? await Task.sleep(for: .milliseconds(60))
                    NSApp.sendAction(#selector(NSText.selectAll(_:)), to: nil, from: nil)
                }
            } }
        .onChange(of: s.aim) { _, a in if a?.tool == .words { typing = true } }
        .onDisappear { wait?.cancel() }
        .onChange(of: o.kind) { _, k in if !typing, case .text(let t) = k { text = t } }
    }
    private func dress(_ l: TextLook) {
        s.show([o.id])
        s.change(L("Style of the text", "Vzhled textu"), still: true) { q in edit(&q) { o in var n = l.style; n.size = o.style.size; o.style = n } }
    }
}

/// Ready looks of a text, the same letters as the caption styles.
struct TextLook: Identifiable {
    let name: String, style: CaptionStyle
    var id: String { name }
    /// The text wears it now (its size is its own).
    func fits(_ s: CaptionStyle) -> Bool { var n = style; n.size = s.size; return n == s }
    @MainActor static var all: [TextLook] {
        func made(_ name: String, _ from: String?, _ change: (inout CaptionStyle) -> Void = { _ in }) -> TextLook {
            var st = Overlay.defaultTextStyle
            if let from, let t = Styles.shared.all.first(where: { $0.name == from }) {
                let c = t.style
                (st.fontName, st.fontWeight, st.caps, st.text) = (c.fontName, c.fontWeight, c.caps, c.text)
                (st.strokeWidth, st.stroke, st.shadow, st.shadowOpacity, st.shadowBlur, st.shadowDistance, st.shadowColor) = (c.strokeWidth, c.stroke, c.shadow, c.shadowOpacity, c.shadowBlur, c.shadowDistance, c.shadowColor)
                (st.box, st.boxColor, st.boxOpacity, st.boxRadius, st.boxTight, st.tracking) = (c.box, c.boxColor, c.boxOpacity, c.boxRadius, c.boxTight, c.tracking)
            }
            change(&st)
            return TextLook(name: name, style: st)
        }
        return [made(L("Plain", "Čistý"), nil), made(L("With shadow", "Se stínem"), nil) { $0.shadow = true }, made(L("In a box", "V rámečku"), nil) { $0.box = true; $0.boxTight = true; $0.boxColor = .black; $0.boxOpacity = 0.75 }]
            + ["Hype", "Comic", "Serif"].compactMap { n in Styles.shared.all.contains { $0.name == n } ? made(n, n) : nil }
    }
}
extension MotionAnim {
    static var texts: [(MotionAnim, String)] {
        [(.none, L("At once", "Hned")), (.fade, L("Fade", "Prolnutí")), (.pop, L("Pop", "Vyskočí")), (.slideUp, L("From below", "Zespodu")), (.slideDown, L("From above", "Shora")), (.slideLeft, L("From the right", "Zprava")), (.slideRight, L("From the left", "Zleva")), (.zoomIn, L("Zoom", "Zoom"))]
    }
}

// MARK: Music and sounds

private struct SoundPart: View {
    let s: Session, all: [AudioItem]
    @ObservedObject private var beats = BeatCache.shared
    private var one: AudioItem { all[0] }
    private func each(_ q: inout Project, _ body: (inout AudioItem) -> Void) { let i = Set(all.map(\.id)); for k in q.audio.indices where i.contains(q.audio[k].id) { body(&q.audio[k]) } }
    private func live(_ body: @escaping (inout AudioItem) -> Void) { s.preview(still: true) { each(&$0, body) } }
    private func set(_ what: String, _ body: @escaping (inout AudioItem) -> Void) { s.change(what, still: true) { each(&$0, body) } }

    var body: some View {
        let end = s.p.duration
        Head(title: all.count > 1 ? Tongue.count(all.count, ("sound", "sounds"), ("zvuk", "zvuky", "zvuků")) : one.name, note: one.duration.secs)
        Rows {
            Group {
                if all.count == 1, one.canSlip { SlipSound(s: s, a: one) }
                Fold(tool: .speech, changed: one.speech != nil, open: false) {
                    CleanRows(speech: one.speech, set: { v in set(L("Clean the voice", "Vyčistit hlas")) { a in a.speech = v.map { d in var f = a.speech ?? SpeechFX(); f.denoise = d; return f } } },
                              live: { v in live { $0.speech?.denoise = v } }, done: { s.keepPreview(L("Clean the voice", "Vyčistit hlas"), still: true) })
                }
                Fold(tool: .volume, changed: abs(one.volume - 1) > 0.001) {
                    LoudDial(value: one.volume, live: { v in live { $0.volume = v } }, done: { s.keepPreview(L("Volume", "Hlasitost"), still: true) })
                    if let d = s.p.autoMix?.duck(for: one.id), !d.spans.isEmpty { Text(L("Goes down by \(Int(d.depthDB.rounded())) dB when someone talks.", "Když někdo mluví, sama se ztiší o \(Int(d.depthDB.rounded())) dB.")).font(.small).foregroundStyle(Ink.soft).fixedSize(horizontal: false, vertical: true) }
                    if all.count == 1, abs(one.end - end) > 0.05, one.start < end - 0.5, one.sourceDuration - one.inPoint >= (end - one.start) * one.speed - 0.05 || one.end > end {
                        Button(one.end > end ? L("End with the video", "Skončit s videem") : L("Play to the end of the video", "Hrát do konce videa")) {
                            set(L("Length of the sound", "Délka zvuku")) { $0.duration = min(end - $0.start, ($0.sourceDuration - $0.inPoint) / $0.speed); if $0.fadeOut == nil { $0.fadeOut = min(1.5, $0.duration / 4) } }
                        }.buttonStyle(Plain()).padding(.top, 2)
                    }
                }
                Fold(tool: .fades, changed: one.fades.in + one.fades.out > 0.001) {
                    Dial(title: L("Fade in", "Nástup"), value: one.fades.in, range: 0...Fade.most, zero: 0, times: 1, unit: "s", digits: 1, live: { v in live { $0.fadeIn = v > 0.01 ? v : nil } }, done: { s.keepPreview(L("Fade in", "Nástup"), still: true) })
                    Dial(title: L("Fade out", "Doznění"), value: one.fades.out, range: 0...Fade.most, zero: 0, times: 1, unit: "s", digits: 1, live: { v in live { $0.fadeOut = v > 0.01 ? v : nil } }, done: { s.keepPreview(L("Fade out", "Doznění"), still: true) })
                }
                Fold(tool: .beats, changed: one.beatsOn == true) {
                    SwitchRow(title: L("Show the beats", "Ukázat rytmus"), on: one.beatsOn == true, note: L("Marks on the timeline that cuts snap to.", "Značky na timeline, střihy se na ně chytají.")) { v in set(L("Beats", "Rytmus")) { $0.beatsOn = v ? true : nil } }
                    if one.beatsOn == true {
                        if let b = beats.known(one.file) {
                            if b.isEmpty { Text(L("I can't hear a steady beat in it.", "Pravidelný rytmus v tom neslyším.")).font(.small).foregroundStyle(Ink.soft) } else {
                                PickRow(title: L("How often", "Jak hustě"), value: one.beatNote ?? 4, all: [(1, L("Every bar", "Každý takt")), (2, L("Every other beat", "Každá druhá doba")), (4, L("Every beat", "Každá doba"))]) { v in set(L("Beats", "Rytmus")) { $0.beatNote = v == 4 ? nil : v } }
                            }
                        } else { HStack(spacing: 6) { ProgressView().controlSize(.mini); Text(L("Listening for the beat…", "Hledám rytmus…")).font(.small).foregroundStyle(Ink.soft) }.task { _ = beats.beats(one.file) } }
                    }
                }
            }
        }
    }
}

// MARK: Nothing selected: the video itself

private struct VideoPart: View {
    let s: Session
    var body: some View {
        let p = s.p, n = p.footage.count
        if let r = s.part { MarkedHead(s: s, r: r) } else { Head(title: L("The video", "Video"), note: n == 0 ? nil : [p.duration.clock, Tongue.count(n, ("clip", "clips"), ("klip", "klipy", "klipů"))].joined(separator: ", ")) }
        Rows {
            Group {
                Fold(tool: .back, changed: p.background != nil) {
                    ColorRow(title: L("Color", "Barva"), color: p.background.map { RGBA(r: $0[0], g: $0[1], b: $0[2]) } ?? .black,
                             live: { c in s.preview(still: true) { $0.background = c.near(.black) ? nil : [c.r, c.g, c.b] } }, done: { s.keepPreview(L("Background", "Pozadí"), still: true) })
                    if s.part != nil { Text(L("For the whole video, also outside the marked part.", "Pro celé video, i mimo označený úsek.")).font(.small).foregroundStyle(Ink.soft) }
                }
                if let m = p.autoMix {
                    Fold(tool: .mix, changed: true, reset: { s.level(off: true) }) {
                        if !m.setsLoudness {
                            // (a mix of a part leaves the loudness of the rest, so there is no target for the whole)
                            Text(L("Only the part you leveled. The rest of the video stayed as it was.", "Jen ve vyrovnaném úseku. Zbytek videa zůstal, jak byl.")).font(.small).foregroundStyle(Ink.soft).fixedSize(horizontal: false, vertical: true)
                        } else { PickRow(title: L("Made for", "Pro"), value: m.settings.target, all: [(.instagram, "Instagram, TikTok"), (.youtube, "YouTube"), (.podcast, "Podcast"), (.tv, "TV"), (.none, L("Only leveled", "Jen vyrovnat"))]) { v in level { $0.target = v } } }
                        SwitchRow(title: L("Music down under speech", "Hudba pod řečí tišeji"), on: m.settings.duckMusic) { v in level { $0.duckMusic = v } }
                        if m.settings.duckMusic { DuckDial(s: s, value: m.settings.duckDB) }
                    }
                }
                if !s.talking.isEmpty, p.rig == nil { QuietPart(s: s, clips: s.talking, part: s.part) }
                if n > 0 {
                    VStack(alignment: .leading, spacing: 10) {
                        tip("hand.tap", L("Click a clip to change its size, colors, sound and speed here.", "Klikni na klip a tady mu změníš velikost, barvy, zvuk a rychlost."))
                        if let cut = Act.split.strokes.last?.name { tip("scissors", s.part == nil ? L("The \(cut) key cuts at the playhead, \(Act.delete.keyName) deletes the selected clip.", "Klávesa \(cut) střihne tam, kde je playhead, \(Act.delete.keyName) smaže vybraný klip.") : L("The \(cut) key cuts at the playhead, \(Act.delete.keyName) deletes the whole marked part.", "Klávesa \(cut) střihne tam, kde je playhead, \(Act.delete.keyName) smaže celý označený úsek.")) }
                        tip("magnifyingglass", L("Looking for something? \(Act.find.keyName) finds it.", "Něco hledáš? \(Act.find.keyName) to najde."))
                    }.padding(14)
                }
            }
        }
    }
    private func level(_ change: (inout AutoMixSettings) -> Void) { var n = s.p.autoMix?.settings ?? AutoMixSettings(); change(&n); s.level(n) }
    private func tip(_ icon: String, _ t: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 9) { Image(systemName: icon).font(.system(size: 12)).foregroundStyle(Ink.faint).frame(width: 16); Text(t).font(.small).foregroundStyle(Ink.soft).fixedSize(horizontal: false, vertical: true) }
    }
}
/// A part of the video is marked and nothing is selected: tools work only there, and it says so.
private struct MarkedHead: View {
    let s: Session, r: ClosedRange<Double>
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                RoundedRectangle(cornerRadius: 2).fill(Ink.pick).frame(width: 4, height: 16)
                Text(L("Marked part", "Označený úsek")).font(.head)
                Spacer(minLength: 0)
                Text(r.long.length).font(.system(size: 13).monospacedDigit()).foregroundStyle(Ink.soft)
            }
            Text(L("With nothing selected, tools work only between In and Out. For the whole video, clear the marks.", "Když není nic vybrané, nástroje pracují jen mezi In a Out. Pro celé video označení zruš.")).font(.body13).foregroundStyle(Ink.soft).fixedSize(horizontal: false, vertical: true)
            Button(Act.markNone.title) { s.range = nil }.buttonStyle(Plain()).help(Act.markNone.hint())
        }.padding(14).frame(maxWidth: .infinity, alignment: .leading).overlay(alignment: .bottom) { Rectangle().fill(Ink.line).frame(height: 1) }
    }
}
private struct DuckDial: View {
    let s: Session, value: Double
    @State private var now: Double?
    var body: some View {
        Dial(title: L("How much", "O kolik"), value: now ?? value, range: 3...20, zero: 10, times: 1, unit: "dB", live: { now = $0 }) { if let n = now { var m = s.p.autoMix?.settings ?? AutoMixSettings(); m.duckDB = n; s.level(m) }; now = nil }
    }
}

extension Session {
    /// A text over the video, at the playhead or for the whole marked part, ready to be written.
    func addText(_ words: String? = nil, look: TextLook? = nil) {
        let r = part, t = r?.lowerBound ?? stage.grid(min(stage.time, max(0, p.duration - 0.5))), long = r?.long ?? (p.duration > 0.6 ? min(3, max(0.5, p.duration - t)) : 3), id = UUID()
        let ok = change(L("Add a text", "Přidat text"), still: true) { q in
            var o = Overlay(kind: .text(words ?? L("Your text", "Tvůj text")), start: t, duration: long)
            o.id = id
            o.style = look?.style ?? { var st = Overlay.defaultTextStyle; st.shadow = true; return st }()
            if q.captions?.cues.isEmpty == false { o.transform.y = -0.22 }   // out of the way of the captions
            (o.anim.inAnim, o.anim.inDur) = (.fade, 0.25)
            q.placeNewOverlay(&o)
            q.overlays.append(o)
            q.sortIn([id])
        }
        guard ok else { return }
        (newText, picked) = (id, [id])
        stage.pause()
        if stage.time < t + 0.3 || stage.time > t + long { stage.seek(min(t + 0.3, t + long / 2)) }
        if let r { sayOver(r, L("The text", "Text")) }
    }
}
