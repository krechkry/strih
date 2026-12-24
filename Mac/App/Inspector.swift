import SwiftUI
@testable import Bombocut

/// The right side: what is selected and what can be done with it, in tabs. With captions open it is their style. Nothing
/// selected: empty, unless something of the whole video was opened or a part is marked.
struct Inspector: View {
    let s: Session
    var body: some View {
        let p = s.p, ids = s.picked
        let several = s.kind == .mixed, looks = p.looks(ids, at: s.keyTime).filter { l in several || !(p.overlays.first { $0.id == l.id }?.isText ?? false) }
        VStack(spacing: 0) {
            if s.tab == .captions, !ids.isEmpty, ids == s.brought { StylesPanel(s: s).lit([.style]) }
            else if !several, let o = p.overlays.first(where: { ids.contains($0.id) && $0.isText }) { TextPart(s: s, o: o).id(o.id) }
            else if !looks.isEmpty { LooksPart(s: s, all: looks) }
            else if p.audio.contains(where: { ids.contains($0.id) }) { SoundPart(s: s, all: p.audio.filter { ids.contains($0.id) }) }
            else if let id = s.pickedCut, let j = p.joints.first(where: { $0.id == id }) { CutPart(s: s, j: j) }
            else if let t = s.opened { WholePart(s: s, tool: t) }
            else if s.tab == .captions || s.kind == .words { StylesPanel(s: s).lit([.style]) }
            else if let r = s.part { MarkedHead(s: s, r: r) }
        }.frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top).environment(\.aim, s.aim)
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

/// How loud, in decibels: 0 is as recorded, all the way down is silence. When each of the selected things is as loud as
/// another, the slider makes all of them louder or quieter by the same, so what was leveled stays leveled.
private struct LoudDial: View {
    let all: [Double]
    /// What a volume becomes.
    let live: (@escaping (Double) -> Double) -> Void
    let done: () -> Void
    static let low = -36.0
    private static func dB(_ v: Double) -> Double { v < 0.016 ? low : max(low, 20 * log10(v)) }
    private static func loud(_ d: Double) -> Double { d <= low + 0.2 ? 0 : pow(10, min(12, d) / 20) }
    var body: some View {
        let d = all.map(Self.dB), name = L("Volume", "Hlasitost")
        if let a = d.min(), let b = d.max(), b - a > 0.4 {
            Dial(title: name, value: 0, range: -24...max(0.5, 12 - b), zero: 0, times: 1, unit: "dB", mixed: true,
                 written: { v in live { _ in Self.loud(max(Self.low, v)) } }, live: { v in live { was in was < 0.001 ? was : Self.loud(Self.dB(was) + v) } }, done: done)
            Text(L("Each stays as loud against the others as it is.", "Rozdíly mezi nimi zůstanou.")).font(.small).foregroundStyle(Ink.soft).fixedSize(horizontal: false, vertical: true)
        } else {
            Dial(title: name, value: d.first ?? 0, range: Self.low...12, zero: 0, times: 1, unit: "dB", live: { v in live { _ in Self.loud(v) } }, done: done)
        }
    }
}

/// Cleaning a voice: how much, and what it is just doing.
private struct CleanRows: View {
    let speech: SpeechFX?
    let live: (Double) -> Void
    let done: () -> Void
    @ObservedObject private var work = SpeechCleanup.shared
    var body: some View {
        Dial(title: L("How much", "Jak moc"), value: speech?.denoise ?? 0, range: 0...1, zero: 0.85, unit: "%", live: live, done: done)
        Text(L("Takes away noise, wind and hum.", "Odstraní šum, vítr a hučení.")).font(.small).foregroundStyle(Ink.soft)
        if !work.progress.isEmpty { HStack(spacing: 6) { ProgressView().controlSize(.mini); Text(L("Cleaning…", "Čistím…")).font(.small).foregroundStyle(Ink.soft) } }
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
                if let cut = j.cut { TransitionRows(s: s, ids: [j.id], cut: cut) } else {
                    VStack(alignment: .leading, spacing: 10) {
                        Text(L("Drag it to move it, the video stays as long as it is.", "Tažením ho posuneš, video zůstane stejně dlouhé.")).font(.small).foregroundStyle(Ink.soft)
                        Button(L("Add a transition", "Přidat přechod")) { s.use(.transition) }.buttonStyle(Plain())
                    }.padding(14)
                }
            }
        }
    }
}
/// `ids`: the cuts it is set on, `cut`: what the first of them has.
private struct TransitionRows: View {
    let s: Session, ids: [UUID], cut: CutTransition
    var some: String?
    var body: some View {
        // (as long as the footage allows, the same as pulling its edge on the timeline)
        let pulls = s.doc.project.joints.filter { ids.contains($0.id) }.compactMap { JoinPull($0) }, one = pulls.first
        let least = pulls.map(\.least).max() ?? 0.1, most = max(least + 0.05, pulls.map(\.most).max() ?? 2.5), now = one?.seen(cut.duration) ?? cut.duration
        Fold(tool: .transition, remove: { off() }, some: some) {
            HStack { Button(cut.name) { s.use(.transition) }.buttonStyle(Plain()).help(L("Pick another one", "Vybrat jiný")); if ids.count == 1, s.pickedCut == nil { Text(L("at its start", "na začátku klipu")).font(.small).foregroundStyle(Ink.soft) } }
            Dial(title: L("Length", "Délka"), value: now, range: least...most, zero: 0.5, times: 1, unit: "s", digits: 1,
                 live: { v in s.peek { q in for x in pulls { var n = x.cut; n.duration = min(max(v, x.least), x.most); try q.setCut(x.joint.id, n) } } },
                 done: { s.keepPreview(L("Length of the transition", "Délka přechodu"), settled: true) })
            if let one, ids.count == 1, now > one.most - 0.02, let why = one.whyNoLonger { Text(why + ".").font(.small).foregroundStyle(Ink.soft).fixedSize(horizontal: false, vertical: true) }
        }
    }
    private func off() {
        if ids.count == 1 { return s.transition(nil, at: ids[0]) }
        s.arrange(L("Transitions off", "Přechody pryč")) { [ids] q in let there = Set(q.joints.map(\.id)); for id in ids where there.contains(id) { try q.setCut(id, nil) } }
    }
}

// MARK: Clips and pictures over them

private struct LooksPart: View {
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
        Head(title: many != nil || all.count > 1 ? many?.title ?? Tongue.count(all.count, ("clip", "clips"), ("klip", "klipy", "klipů")) : layer?.isAdjustment == true ? L("Adjustment layer", "Vrstva úprav") : layer?.kind.isSticker == true ? loc(layer!.title) : Files.name(c?.mediaFile ?? layer?.kind.mediaFile ?? ""),
             note: s.picksLayer && all.count == 1 ? (layer?.duration ?? 0).secs + ", " + L("changes everything under it", "mění všechno, co je pod ní") : many != nil || all.count > 1 ? (many.map { $0.note.isEmpty ? "" : $0.note + ". " } ?? "") + L("What you change here changes on all of them.", "Co tady změníš, změní se u všech.") : (c?.duration ?? layer?.duration ?? 0).secs + ", " + s.p.trackName(s.p.overlayLanes[one.id] ?? 1), s: s, ids: ids)
        PageTabs(s: s)
        let page = s.shownPage
        Rows {
            switch page {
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
        picture(layer != nil)
        if !s.picksDrawn, s.kind != .mixed { CropPart(s: s, one: one, ids: ids, live: live, set: set) }
        if s.has(.zoom) { zoom }
        if let id = s.keyed { KeysPart(s: s, id: id) }
    }
    @ViewBuilder private func adjustments(_ c: Clip?, _ layer: Overlay?) -> some View {
        if all.count == 1, let layer, layer.kind.isSticker { DrawnColor(s: s, o: layer) }
        CompositePart(s: s, all: all, live: live, set: set)
        if s.kind != .mixed {
            let cuts = clips.filter { $0.cut != nil }
            if let cut = cuts.first?.cut { TransitionRows(s: s, ids: cuts.map(\.id), cut: cut, some: onSome(cuts.count, of: all.count)) }
            if s.isOn(.filters) { filter(having { $0.filter != nil }) }
            ForEach(effects, id: \.kind) { effect($0) }
            if s.has(.mask) { MaskPart(s: s, one: having { $0.mask != nil }, ids: ids, some: some { $0.mask != nil }, live: live, set: set, clip: c != nil, over: over) }
            if s.has(.key) { KeyPart(s: s, one: having { $0.key != nil }, ids: ids, some: some { $0.key != nil }, over: over, live: live, set: set) }
            if s.has(.blur) { motionBlur }
            colors
        }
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
        if !some.isEmpty, s.kind != .mixed {
            if s.has(.speech) {
                Fold(tool: .speech, remove: { s.drop(.speech) { [ids] in $0.eachLook(ids) { $0.speech = nil } } }, some: self.some { $0.speech != nil }) {
                    CleanRows(speech: having { $0.speech != nil }.speech, live: { v in live { $0.speech?.denoise = v } }, done: keep(L("Clean the voice", "Vyčistit hlas")))
                }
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

/// Size, place and rotation, the same for a clip and for a text.
private struct PlaceDials: View {
    let t: ClipTransform
    /// Of everything that is selected.
    var all: [ClipTransform] = []
    var whole = 1.0, usual = 1.0
    let live: (@escaping (inout Looks) -> Void) -> Void, keep: (String) -> () -> Void
    private func mix(_ get: (ClipTransform) -> Double) -> Bool { all.contains { abs(get($0) - get(t)) > 0.004 } }
    var body: some View {
        Dial(title: L("Size", "Velikost"), value: t.scale, range: 0.1...4 * whole, zero: usual, times: 100 / whole, unit: "%", mixed: mix(\.scale), live: { v in live { $0.transform.scale = v } }, done: keep(L("Size", "Velikost")))
        Dial(title: L("Sideways", "Do strany"), value: t.x, range: -1...1, zero: 0, unit: "%", mixed: mix(\.x), live: { v in live { $0.transform.x = v } }, done: keep(L("Move", "Posunout")))
        Dial(title: L("Up and down", "Nahoru a dolů"), value: t.y, range: -1...1, zero: 0, unit: "%", mixed: mix(\.y), live: { v in live { $0.transform.y = v } }, done: keep(L("Move", "Posunout")))
        Dial(title: L("Rotate", "Natočení"), value: t.rotation, range: -Double.pi...Double.pi, zero: 0, times: 180 / .pi, unit: "°", mixed: mix(\.rotation), live: { v in live { $0.transform.rotation = v } }, done: keep(L("Rotate", "Natočit")))
    }
}

/// Opacity and the way it mixes with what is under it: one section, on every track.
private struct CompositePart: View {
    let s: Session, all: [Looks]
    let live: (@escaping (inout Looks) -> Void) -> Void, set: (String, @escaping (inout Looks) -> Void) -> Void
    var body: some View {
        let one = all[0], name = Tool.blend.name, see = loc("Opacity"), mode = one.blend ?? .normal, texts = s.pickedLayers.filter(\.isText), text = all.count == 1 ? texts.first : nil
        let modes = Set(all.map { $0.blend ?? .normal })
        let changed = all.contains { $0.opacity < 0.999 || $0.blend ?? .normal != .normal } || text?.behindSubject == true
        Fold(tool: .blend, changed: changed, reset: { set(name) { $0.opacity = 1; if $0.blend != nil { $0.blend = .normal } }; if let text, text.behindSubject { behind(text.id, false) } }) {
            if !s.picksLayer {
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
        case .paper: return [d(strength, \.paper, \.paperSettings, \.amount), d(L("Turning", "Natáčení"), \.paper, \.paperSettings, \.rotation)]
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
    /// The last words that went from the box to the video.
    @State private var sent: String?
    @FocusState private var typing: Bool

    private func edit(_ q: inout Project, _ body: (inout Overlay) -> Void) { if let k = q.overlays.firstIndex(where: { $0.id == o.id }) { body(&q.overlays[k]) } }
    private func write() {
        wait?.cancel()
        let t = text
        guard case .text(let was) = s.doc.project.overlays.first(where: { $0.id == o.id })?.kind, was != t else { return }
        s.change(L("Text", "Text"), still: true) { q in edit(&q) { $0.kind = .text(t) } }
    }
    private func live(_ body: @escaping (inout Looks) -> Void) { let i: Set = [o.id]; s.show(i); let t = s.keyTime; s.preview(still: true) { $0.eachLook(i, at: t, body) } }
    private func set(_ what: String, _ body: @escaping (inout Looks) -> Void) { let i: Set = [o.id]; s.show(i); let t = s.keyTime; s.change(what, still: true) { $0.eachLook(i, at: t, body) } }

    var body: some View {
        let page = s.shownPage
        Head(title: loc("Text"), note: L("Drag it in the picture to where you want it.", "V obraze ho chytni a dej, kam chceš."), s: s, ids: [o.id])
        PageTabs(s: s)
        Rows {
            Group {
                if page == .transform { place } else if page == .adjust { CompositePart(s: s, all: s.p.looks([o.id], at: s.keyTime), live: live, set: set) } else {
                VStack(alignment: .leading, spacing: 8) {
                    TextField(L("Your text", "Tvůj text"), text: $text, axis: .vertical).textFieldStyle(.plain).font(.system(size: 14)).lineLimit(2...6).focused($typing)
                        .padding(9).background(RoundedRectangle(cornerRadius: 8).fill(Ink.back)).overlay(RoundedRectangle(cornerRadius: 8).stroke(typing ? Ink.pick : Ink.line))
                        .accessibilityLabel(L("Your text", "Tvůj text")).onExitCommand { typing = false }
                        .onChange(of: text) { _, t in
                            guard typing, t != inVideo else { return }
                            sent = t
                            s.preview(still: true) { q in edit(&q) { $0.kind = .text(t) } }
                            wait?.cancel()
                            wait = Task { try? await Task.sleep(for: .milliseconds(900)); if !Task.isCancelled { write() } }
                        }
                        .onChange(of: typing) { _, on in
                            if on { Keys.writing = .init(id: o.id, leaves: false) { write() } } else { write(); Keys.wrote(o.id) }
                            if on, s.newText != o.id { s.show([o.id]) }
                        }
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
                StyleEditor(style: o.style, text: true, live: { n in s.show([o.id]); s.preview(still: true) { q in edit(&q) { $0.style = n } } }, done: { s.keepPreview(L("Style of the text", "Vzhled textu"), still: true) })
                Fold(title: L("In and out", "Příchod a odchod")) {
                    PickRow(title: L("Comes in", "Přijde"), value: o.anim.inAnim, all: MotionAnim.texts) { v in s.change(L("Movement of the text", "Pohyb textu"), still: true) { q in edit(&q) { $0.anim.inAnim = v } } }
                    PickRow(title: L("Goes out", "Odejde"), value: o.anim.outAnim, all: MotionAnim.texts) { v in s.change(L("Movement of the text", "Pohyb textu"), still: true) { q in edit(&q) { $0.anim.outAnim = v } } }
                }
                }
            }
        }.id(page)
        .onChange(of: page) { write() }
        .onAppear { if case .text(let t) = o.kind { text = t }; if s.newText == o.id { s.newText = nil
                Task {
                    try? await Task.sleep(for: .milliseconds(30))
                    typing = true
                    try? await Task.sleep(for: .milliseconds(60))
                    NSApp.sendAction(#selector(NSText.selectAll(_:)), to: nil, from: nil)
                }
            } }
        .onChange(of: s.aim) { _, a in if a?.tool == .words { typing = true } }
        .onDisappear { wait?.cancel(); Keys.wrote(o.id) }
        // (a step back, or Claude: the box says what the picture says. What comes from the box itself is left alone.)
        .onChange(of: o.kind) { if let t = inVideo, t != text, !typing || t != sent { wait?.cancel(); (sent, text) = (nil, t) } }
    }
    private var inVideo: String? { if case .text(let t) = s.p.overlays.first(where: { $0.id == o.id })?.kind { t } else { nil } }
    @ViewBuilder private var place: some View {
        let t = s.p.looks([o.id], at: s.keyTime).first?.transform ?? o.transform, what = L("Reset the picture", "Vrátit obraz")
        Fold(tool: .transform, changed: t != ClipTransform(), reset: { set(what) { $0.transform = ClipTransform() } }) {
            PlaceDials(t: t, live: live) { name in { s.keepPreview(name, still: true) } }
        }
        KeysPart(s: s, id: o.id)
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
        Head(title: all.count > 1 ? Tongue.count(all.count, ("sound", "sounds"), ("zvuk", "zvuky", "zvuků")) : one.name, note: all.count > 1 ? L("What you change here changes on all of them.", "Co tady změníš, změní se u všech.") : one.duration.secs)
        Rows {
            Group {
                Fold(tool: .volume, changed: s.isOn(.volume)) {
                    LoudDial(all: all.map(\.volume), live: { to in live { $0.volume = to($0.volume) } }, done: { s.keepPreview(L("Volume", "Hlasitost"), still: true) })
                    if all.count == 1, let d = s.p.autoMix?.duck(for: one.id), !d.spans.isEmpty { Text(L("Goes down by \(Int(d.depthDB.rounded())) dB when someone talks.", "Když někdo mluví, sama se ztiší o \(Int(d.depthDB.rounded())) dB.")).font(.small).foregroundStyle(Ink.soft).fixedSize(horizontal: false, vertical: true) }
                    if all.count == 1, abs(one.end - end) > 0.05, one.start < end - 0.5, one.sourceDuration - one.inPoint >= (end - one.start) * one.speed - 0.05 || one.end > end {
                        Button(one.end > end ? L("End with the video", "Skončit s videem") : L("Play to the end of the video", "Hrát do konce videa")) {
                            set(L("Length of the sound", "Délka zvuku")) { $0.duration = min(end - $0.start, ($0.sourceDuration - $0.inPoint) / $0.speed); if $0.fadeOut == nil { $0.fadeOut = min(1.5, $0.duration / 4) } }
                        }.buttonStyle(Plain()).padding(.top, 2)
                    }
                }
                if s.has(.speech) {
                    Fold(tool: .speech, remove: { off(.speech) { $0.speech = nil } }, some: some { $0.speech != nil }) {
                        CleanRows(speech: having { $0.speech != nil }.speech, live: { v in live { $0.speech?.denoise = v } }, done: { s.keepPreview(L("Clean the voice", "Vyčistit hlas"), still: true) })
                    }
                }
                if s.has(.fades) {
                    let f = having { $0.fades.in + $0.fades.out > 0.001 }.fades
                    Fold(tool: .fades, remove: { off(.fades) { ($0.fadeIn, $0.fadeOut) = (nil, nil) } }, some: some { $0.fades.in + $0.fades.out > 0.001 }) {
                        Dial(title: L("Fade in", "Nástup"), value: f.in, range: 0...Fade.most, zero: 0, times: 1, unit: "s", digits: 1, mixed: mix { $0.fades.in }, live: { v in live { $0.fadeIn = v > 0.01 ? v : nil } }, done: { s.keepPreview(L("Fade in", "Nástup"), still: true) })
                        Dial(title: L("Fade out", "Doznění"), value: f.out, range: 0...Fade.most, zero: 0, times: 1, unit: "s", digits: 1, mixed: mix { $0.fades.out }, live: { v in live { $0.fadeOut = v > 0.01 ? v : nil } }, done: { s.keepPreview(L("Fade out", "Doznění"), still: true) })
                    }
                }
                if s.has(.beats) {
                    let b = having { $0.beatsOn == true }
                    Fold(tool: .beats, remove: { off(.beats) { $0.beatsOn = nil } }, some: some { $0.beatsOn == true }) { beat(b) }
                }
            }
        }
    }
    private func having(_ has: (AudioItem) -> Bool) -> AudioItem { all.first(where: has) ?? one }
    private func some(_ has: (AudioItem) -> Bool) -> String? { onSome(all.filter(has).count, of: all.count) }
    private func mix(_ get: (AudioItem) -> Double) -> Bool { all.contains { abs(get($0) - get(one)) > 0.04 } }
    private func off(_ t: Tool, _ body: @escaping (inout AudioItem) -> Void) { s.drop(t) { each(&$0, body) } }
    @ViewBuilder private func beat(_ a: AudioItem) -> some View {
        Text(L("Marks on the timeline that cuts snap to.", "Značky na timeline, střihy se na ně chytají.")).font(.small).foregroundStyle(Ink.soft).fixedSize(horizontal: false, vertical: true)
        if let b = beats.known(a.file) {
            if b.isEmpty { Text(L("I can't hear a steady beat in it.", "Pravidelný rytmus v tom neslyším.")).font(.small).foregroundStyle(Ink.soft) } else {
                PickRow(title: L("How often", "Jak hustě"), value: a.beatNote ?? 4, all: [(1, L("Every bar", "Každý takt")), (2, L("Every other beat", "Každá druhá doba")), (4, L("Every beat", "Každá doba"))]) { v in set(L("Beats", "Rytmus")) { $0.beatNote = v == 4 ? nil : v } }
            }
        } else { HStack(spacing: 6) { ProgressView().controlSize(.mini); Text(L("Listening for the beat…", "Hledám rytmus…")).font(.small).foregroundStyle(Ink.soft) }.task { _ = beats.beats(a.file) } }
    }
}

// MARK: Nothing selected: what belongs to the whole video

/// The background, the mix or the pauses of the whole video, once somebody opened them. The cross closes it again.
private struct WholePart: View {
    let s: Session, tool: Tool
    var body: some View {
        let p = s.p
        if let r = s.part { MarkedHead(s: s, r: r) }
        Rows {
            Group {
                switch tool {
                case .mix: mix
                case .silence: if !s.talking.isEmpty { QuietPart(s: s, clips: s.talking, part: s.part) }
                default:
                    Fold(tool: .back, changed: p.background != nil, reset: { s.change(Tool.back.name, still: true) { $0.background = nil } }, fixed: true) {
                        ColorRow(title: L("Color", "Barva"), color: p.background.map { RGBA(r: $0[0], g: $0[1], b: $0[2]) } ?? .black,
                                 live: { c in s.preview(still: true) { $0.background = c.near(.black) ? nil : [c.r, c.g, c.b] } }, done: { s.keepPreview(Tool.back.name, still: true) })
                        Text(s.part == nil ? L("Shows where no picture is.", "Je vidět tam, kde není obraz.") : L("For the whole video, also outside the marked part.", "Pro celé video, i mimo označený úsek.")).font(.small).foregroundStyle(Ink.soft)
                    }
                }
            }
        }.environment(\.shut) { s.opened = nil }
    }
    private var mix: some View {
        let m = s.p.autoMix
        return Fold(tool: .mix, changed: m != nil, reset: { s.level(off: true) }, fixed: true) {
            if let m {
                if !m.setsLoudness {
                    // (a mix of a part leaves the loudness of the rest, so there is no target for the whole)
                    Text(L("Only the part you leveled. The rest of the video stayed as it was.", "Jen ve vyrovnaném úseku. Zbytek videa zůstal, jak byl.")).font(.small).foregroundStyle(Ink.soft).fixedSize(horizontal: false, vertical: true)
                } else { PickRow(title: L("Made for", "Pro"), value: m.settings.target, all: [(.instagram, "Instagram, TikTok"), (.youtube, "YouTube"), (.podcast, "Podcast"), (.tv, "TV"), (.none, L("Only leveled", "Jen vyrovnat"))]) { v in level { $0.target = v } } }
                SwitchRow(title: L("Music down under speech", "Hudba pod řečí tišeji"), on: m.settings.duckMusic) { v in level { $0.duckMusic = v } }
                if m.settings.duckMusic { DuckDial(s: s, value: m.settings.duckDB) }
            } else { Text(L("Voices equally loud, music quieter under them.", "Hlasy stejně nahlas, hudba se pod nimi ztiší.")).font(.small).foregroundStyle(Ink.soft).fixedSize(horizontal: false, vertical: true) }
            if s.leveling { HStack(spacing: 6) { ProgressView().controlSize(.mini); Text(L("Listening to the sound…", "Poslouchám zvuk…")).font(.small).foregroundStyle(Ink.soft) } } else {
                Button { s.level() } label: { Text((m == nil ? L("Even out the sound", "Vyrovnat zvuk") : L("Even out again", "Vyrovnat znovu")) + (s.part.map { Scope.part($0).ending } ?? "")) }.buttonStyle(Plain())
            }
        }
    }
    private func level(_ change: (inout AutoMixSettings) -> Void) { var n = s.p.autoMix?.settings ?? AutoMixSettings(); change(&n); s.level(n) }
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
