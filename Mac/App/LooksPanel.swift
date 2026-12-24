import SwiftUI
@testable import Bombocut

// MARK: Clips and pictures over them

struct LooksPart: View {
    let s: Session, all: [Looks]
    private var ids: Set<UUID> { Set(all.map(\.id)) }
    private var one: Looks { all[0] }
    private var clips: [Clip] { s.pickedClips }
    /// They don't all have the same value.
    private func mix(_ get: (Looks) -> Double) -> Bool { all.contains { abs(get($0) - get(one)) > 0.004 } }
    private func mix<T>(_ some: [T], _ get: (T) -> Double) -> Bool { some.first.map { a in some.contains { abs(get($0) - get(a)) > 0.004 } } ?? false }
    private func some(_ has: (Looks) -> Bool) -> String? { onSome(all.filter(has).count, of: all.count) }

    private func live(_ body: @escaping (inout Looks) -> Void) { let i = ids; s.show(i); let t = s.keyTime; s.preview(still: true) { $0.eachLook(i, at: t, body) } }
    private func set(_ what: String, _ body: @escaping (inout Looks) -> Void) { let i = ids; s.show(i); let t = s.keyTime; s.change(what, still: true) { $0.eachLook(i, at: t, body) } }
    private func keep(_ what: String) -> () -> Void { { s.keepPreview(what, still: true) } }

    var body: some View {
        let c = clips.first { $0.id == one.id }, layer = c == nil ? s.p.overlays.first { $0.id == one.id } : nil
        let many = s.pickedWords
        Head(title: s.pickedStack != nil ? L("Stack", "Skupina") : many != nil || all.count > 1 ? many?.title ?? Tongue.count(all.count, ("clip", "clips"), ("klip", "klipy", "klipů")) : layer?.isAdjustment == true ? L("Adjustment layer", "Vrstva úprav") : layer?.kind.isSticker == true ? loc(layer!.title) : Files.name(c?.mediaFile ?? layer?.kind.mediaFile ?? ""),
             note: s.picksLayer && all.count == 1 ? (layer?.duration ?? 0).secs + ", " + L("changes everything under it", "mění všechno, co je pod ní") : many != nil || all.count > 1 ? (many.map { $0.note.isEmpty ? "" : $0.note + ". " } ?? "") + L("What you change here changes on all of them.", "Co tady změníš, změní se u všech.") : (c?.duration ?? layer?.duration ?? s.p.stackLength(one.id) ?? 0).secs + ", " + s.p.trackName(s.p.overlayLanes[one.id] ?? 1), s: s, ids: ids)
        PageTabs(s: s)
        let page = s.shownPage
        Rows {
            switch page {
            case .speed where s.kind == .stack: StackSpeedPart(s: s, all: s.pickedStacks)
            case .speed: SpeedPart(s: s, some: clips.filter { !$0.still && $0.gifLoop == nil })
            case .sound: sound
            case .adjust: adjustments(c, layer)
            default: place(layer)
            }
        }.id(page)   // (another clip stays where the last one was: colors are set clip by clip)
    }

    /// The first of the selected things that has it: what is added is set on all that have it.
    private func having(_ has: (Looks) -> Bool) -> Looks { all.first(where: has) ?? one }
    private var over: Bool { s.p.overlays.contains { $0.id == one.id } }

    @ViewBuilder private func place(_ layer: Overlay?) -> some View {
        if s.kind == .stack { StackPart(s: s, all: s.pickedStacks) }
        picture(layer != nil)
        if !s.picksDrawn, s.kind != .mixed { CropPart(s: s, one: one, ids: ids, live: live, set: set) }
        if s.has(.zoom) { zoom }
        if all.count == 1 { FollowPart(s: s, id: one.id) }
        if let id = s.keyed { KeysPart(s: s, id: id) }
    }
    @ViewBuilder private func adjustments(_ c: Clip?, _ layer: Overlay?) -> some View {
        if all.count == 1, let layer, layer.kind.isSticker { DrawnColor(s: s, o: layer) }
        if s.picksLayer, all.count == 1, let layer {
            if layer.area != nil { AreaPart(s: s, o: layer) }
            FollowPart(s: s, id: layer.id)
        }
        CompositePart(s: s, all: all, live: live, set: set)
        if s.kind != .mixed {
            let cuts = clips.filter { $0.cut != nil }
            if let cut = cuts.first?.cut { TransitionRows(s: s, ids: cuts.map(\.id), cut: cut, some: onSome(cuts.count, of: all.count)) }
            if s.isOn(.filters) { filter(having { $0.filter != nil }) }
            ForEach(effects, id: \.kind) { effect($0) }
            if s.has(.mask) { MaskPart(s: s, one: having { $0.mask != nil }, ids: ids, some: some { $0.mask != nil }, live: live, set: set, clip: c != nil, over: over) }
            if s.has(.key) { KeyPart(s: s, one: having { $0.key != nil }, ids: ids, some: some { $0.key != nil }, over: over, live: live, set: set) }
            if s.has(.blur) { if s.kind == .stack { StackBlurPart(s: s, all: s.pickedStacks) } else { motionBlur } }
            colors
        }
        if s.picksLayer, let id = s.keyed { KeysPart(s: s, id: id) }
    }
    /// Every kind once, as it is on the first that has it.
    private var effects: [ClipFX] { var seen: Set<FXKind> = []; return all.flatMap(\.fxs).filter { seen.insert($0.kind).inserted } }

    private func picture(_ over: Bool) -> some View {
        let t = one.transform, plain = s.usual(one.id)
        return Fold(tool: .transform, changed: t != plain, reset: { set(L("Reset the picture", "Vrátit obraz")) { $0.transform = plain } }) {
            if let fill = one.fill, clips.contains(where: { abs(($0.aspect ?? s.p.canvas.aspect) - s.p.canvas.aspect) > 0.02 }) {
                HStack {
                    Text(L("In the frame", "Do rámu")).font(.system(size: 12.5)).foregroundStyle(Ink.soft).frame(width: 84, alignment: .leading)
                    Choice(pick: Binding { fill } set: { v in set(L("Fill the frame", "Vyplnit rám")) { $0.fill = v } }, all: [(true, L("Fill", "Vyplnit")), (false, L("Whole", "Celý"))])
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
                    }, all: [(1, L("Fill", "Vyplnit")), (0, L("Whole", "Celý"))])
                    Spacer(minLength: 0)
                }.frame(height: 30).place(.fill)
            }
            PlaceDials(t: t, all: all.map(\.transform), whole: whole, usual: usual, live: live, keep: keep)
            if s.kind != .mixed { HStack(spacing: 6) {
                Text(loc("Mirror")).font(.system(size: 12.5)).foregroundStyle(Ink.soft).frame(width: 84, alignment: .leading)
                flip("arrow.left.and.right", L("Left to right", "Zleva doprava"), \.flipX)
                flip("arrow.up.and.down", L("Upside down", "Vzhůru nohama"), \.flipY)
                Spacer(minLength: 0)
            }.frame(height: 28) }
        }
    }
    /// (kept with the crop, as on the iPhone)
    private func flip(_ icon: String, _ name: String, _ k: WritableKeyPath<CropRect, Bool>) -> some View {
        let on = one.crop?[keyPath: k] == true
        return Button { set(loc("Mirror")) { l in var c = l.crop ?? CropRect(); c[keyPath: k] = !on; l.crop = c.isEmpty ? nil : c } } label: { Image(systemName: icon).foregroundStyle(on ? Ink.pick : Ink.text).frame(width: 22) }
            .buttonStyle(Plain()).help(name).accessibilityLabel(name).accessibilityAddTraits(on ? .isSelected : [])
    }

    /// A slow move closer or away over the whole length.
    private var zoom: some View {
        let z = having { $0.autoZoom != nil }.autoZoom, name = Tool.zoom.name, closer = z.map { $0.end.zoom >= $0.start.zoom } ?? true, much = z.map { max($0.start.zoom, $0.end.zoom) } ?? 1.12
        return Fold(tool: .zoom, remove: { s.drop(.zoom) { [ids] in $0.eachLook(ids) { $0.autoZoom = nil } } }, some: some { $0.autoZoom != nil }) {
            Choice(pick: Binding { closer } set: { v in set(name) { $0.autoZoom = .slow(closer: v, much, was: $0.autoZoom) } }, all: [(true, L("Closer", "Přiblížit")), (false, L("Away", "Oddálit"))], wide: true)
            Dial(title: L("How much", "Jak moc"), value: much - 1, range: 0.02...0.6, zero: 0.12, unit: "%", live: { v in live { if let was = $0.autoZoom { $0.autoZoom = .slow(closer: closer, 1 + v, was: was) } } }, done: keep(name))
        }
    }

    private func filter(_ l: Looks) -> some View {
        Fold(tool: .filters, remove: { set(L("Filter off", "Filtr pryč")) { $0.filter = nil } }, some: some { $0.filter != nil }) {
            if let f = l.filter {
                Button(FilterLibrary.def(f.id).map { loc($0.name) } ?? Tool.oneFilter) { s.use(.filters) }.buttonStyle(Plain()).help(L("Pick another one", "Vybrat jiný"))
                Dial(title: L("Strength", "Síla"), value: f.strength, range: 0...1, zero: 1, unit: "%", mixed: mix(all.compactMap(\.filter), \.strength), live: { v in live { $0.filter?.strength = v } }, done: keep(L("Strength of the filter", "Síla filtru")))
            }
        }
    }

    private var colors: some View {
        let every = Session.light + Session.film
        return Fold(tool: .adjust, changed: s.isOn(.adjust), reset: { set(L("Reset the colors", "Vrátit barvy")) { l in for k in every { l.effects.put(k, k.neutral) } } }) {
            ForEach(Session.light) { dial($0) }
            Text("Film").font(.system(size: 11.5, weight: .medium)).foregroundStyle(Ink.faint).padding(.top, 6)
            ForEach(Session.film) { dial($0) }
        }
    }
    private func dial(_ k: LookParam) -> some View {
        Dial(title: loc(k.title), value: one.effects.value(k), range: k.range, zero: k.neutral, mixed: mix { $0.effects.value(k) }, live: { v in live { $0.effects.put(k, v) } }, done: keep(loc(k.title)))
    }

    private var volume: some View {
        // (sounds selected with the clips go along)
        let name = Tool.volume.name, at = s.keyTime, silent = Set(clips.filter(\.still).map(\.id) + s.pickedLayers.filter { !$0.kind.isVideo }.map(\.id)), i = ids.subtracting(silent), sounds = Set(s.p.audio.filter { s.picked.contains($0.id) }.map(\.id))
        func each(_ q: inout Project, _ to: (Double) -> Double) {
            q.eachLook(i, at: at) { $0.volume = to($0.volume) }
            for k in q.audio.indices where sounds.contains(q.audio[k].id) { q.audio[k].volume = to(q.audio[k].volume) }
        }
        let now = all.filter { i.contains($0.id) }.map(\.volume) + s.p.audio.filter { sounds.contains($0.id) }.map(\.volume)
        return Fold(tool: .volume, changed: s.isOn(.volume), reset: { s.change(name, still: true) { each(&$0) { _ in 1 } } }) {
            LoudDial(all: now, live: { to in s.show(ids); s.preview(still: true) { each(&$0, to) } }, done: keep(name))
        }
    }
    @ViewBuilder private var sound: some View {
        let some = clips.filter { !$0.still }
        volume
        if s.kind == .stack, s.has(.fades) { StackFadesPart(s: s, all: s.pickedStacks) }
        if s.kind == .stack, s.has(.speech) { cleaned }
        if !some.isEmpty, s.kind != .mixed {
            if s.has(.speech) {
                cleaned
            }
            if s.has(.fades) {
                let f = (some.first { $0.fades.in + $0.fades.out > 0.001 } ?? some[0]).fades
                Fold(tool: .fades, remove: { s.drop(.fades) { [ids] in $0.editClips(ids) { ($0.fadeIn, $0.fadeOut) = (0, 0) } } }, some: onSome(some.filter { $0.fades.in + $0.fades.out > 0.001 }.count, of: all.count)) {
                    fade(L("Fade in", "Nástup"), f.in, \.fadeIn, mix(some) { $0.fades.in })
                    fade(L("Fade out", "Doznění"), f.out, \.fadeOut, mix(some) { $0.fades.out })
                }
            }
            if s.has(.silence) { QuietPart(s: s, clips: some).environment(\.shut) { s.drop(.silence) } }
        }
    }
    private var cleaned: some View {
        Fold(tool: .speech, remove: { s.drop(.speech) { [ids] in $0.eachLook(ids) { $0.speech = nil } } }, some: self.some { $0.speech != nil }) {
            CleanRows(speech: having { $0.speech != nil }.speech, live: { v in live { $0.speech?.denoise = v } }, done: keep(L("Clean the voice", "Vyčistit hlas")))
        }
    }
    private func fade(_ t: String, _ v: Double, _ k: WritableKeyPath<Clip, Double>, _ mixed: Bool) -> some View {
        let i = ids
        return Dial(title: t, value: v, range: 0...Fade.most, zero: 0, times: 1, unit: "s", digits: 1, mixed: mixed, live: { n in s.preview(still: true) { q in q.editClips(i) { $0[keyPath: k] = n } } }, done: keep(t))
    }

    private var motionBlur: some View {
        let c = clips.first { $0.motionBlurOn } ?? clips[0], i = ids, name = Tool.blur.name
        let on = clips.filter(\.motionBlurOn)
        return Fold(tool: .blur, remove: { s.drop(.blur) { [i] in $0.editClips(i) { ($0.motionBlurOn, $0.motionBlur) = (false, 0.5) } } }, some: onSome(on.count, of: all.count)) {
            Dial(title: L("How much", "Jak moc"), value: c.motionBlur, range: 0.01...1, zero: 0.5, unit: "%", mixed: mix(on, \.motionBlur), live: { v in s.preview(still: true) { $0.editClips(i) { $0.motionBlur = v } } }, done: keep(name))
            PickRow(title: L("Which way", "Kam"), value: c.blurDirection, all: BlurDirection.allCases.map { ($0, loc($0.title)) }) { v in s.change(name, still: true) { $0.editClips(i) { $0.blurDirection = v } } }
        }
    }

    private func effect(_ f: ClipFX) -> some View {
        let kind = f.kind, name = loc(kind.name)
        func live(_ body: @escaping (inout ClipFX) -> Void) { self.live { l in for k in l.fxs.indices where l.fxs[k].kind == kind { body(&l.fxs[k]) } } }
        func set(_ body: @escaping (inout ClipFX) -> Void) { self.set(name) { l in for k in l.fxs.indices where l.fxs[k].kind == kind { body(&l.fxs[k]) } } }
        let same = all.flatMap(\.fxs).filter { $0.kind == kind }
        return Fold(title: name, remove: { set2(name, kind) }, some: some { $0.fxs.contains { $0.kind == kind } }) {
            ForEach(f.dials) { d in Dial(title: d.title, value: d.get(f), range: d.range, times: d.times, unit: d.unit, mixed: mix(same, d.get), live: { v in live { d.put(&$0, v) } }, done: keep(name)) }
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

/// Opacity and the way it mixes with what is under it: one section, on every track.
struct CompositePart: View {
    let s: Session, all: [Looks]
    let live: (@escaping (inout Looks) -> Void) -> Void, set: (String, @escaping (inout Looks) -> Void) -> Void
    var body: some View {
        let one = all[0], name = Tool.blend.name, see = loc("Opacity"), mode = one.blend ?? .normal, texts = s.pickedLayers.filter(\.isText), text = all.count == 1 ? texts.first : nil
        let modes = Set(all.map { $0.blend ?? .normal })
        let changed = all.contains { $0.opacity < 0.999 || $0.blend ?? .normal != .normal } || text?.behindSubject == true
        Fold(tool: .blend, changed: changed, reset: { set(name) { $0.opacity = 1; if $0.blend != nil { $0.blend = .normal } }; if let text, text.behindSubject { behind(text.id, false) } }) {
            // (a whole Stack has no mode of its own, as an adjustment layer)
            if all.contains(where: { $0.blend != nil }) {
                PickRow(title: L("Mode", "Režim"), value: modes.count > 1 ? nil : mode, all: (modes.count > 1 ? [(nil, L("mixed", "různé"))] : []) + Blend.words.map { ($0.0, $0.1) }) { v in if let v { set(name) { if $0.blend != nil { $0.blend = v } } } }
                if mode != .normal, all.count == 1, !s.p.overlays.contains(where: { $0.id == one.id }) {
                    Text(L("On the first track it mixes with the background of the video.", "Na první stopě se míchá s pozadím videa.")).font(.small).foregroundStyle(Ink.soft).fixedSize(horizontal: false, vertical: true)
                }
            }
            Dial(title: see, value: one.opacity, range: 0...1, zero: 1, unit: "%", mixed: all.contains { abs($0.opacity - one.opacity) > 0.004 }, live: { v in live { $0.opacity = v } }, done: { s.keepPreview(see, still: true) })
            if let text {
                SwitchRow(title: L("Behind the person", "Za postavou"), on: text.behindSubject, note: L("The person in the shot covers the text.", "Člověk v záběru text zakryje.")) { behind(text.id, $0) }
            }
        }
    }
    private func behind(_ id: UUID, _ v: Bool) { s.change(L("Text behind the person", "Text za postavou"), still: true) { $0.behind(id, v) } }
}
