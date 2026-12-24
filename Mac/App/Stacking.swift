import AppKit
import SwiftUI
@testable import Bombocut

// Stacks in the window: several clips and layers that act as one thing. The rules are in Mac/Edit/Stacks.swift, the look
// in StackLooks.swift, the blocks on the timeline in StackBoxes.swift.
//
// A closed Stack is selected by its own id. Selecting anything in it selects the whole of it (`Session.picked`), so its
// clips are changed one by one only when it is open.

extension Session {
    var pickedStacks: [ClipStack] { p.stacks.isEmpty ? [] : p.stacks.filter { picked.contains($0.id) } }
    /// One Stack and nothing else.
    var pickedStack: ClipStack? { picked.count == 1 ? pickedStacks.first : nil }
    /// The open Stack that what is selected belongs to.
    var stackAround: ClipStack? { picked.lazy.compactMap { [p] in p.stack(with: $0) }.first { self.openStacks.contains($0.id) } }
    /// Clips of the selected Stacks, with their sound or without.
    var stackedClips: [Clip] { let own = Set(pickedStacks.flatMap(\.clipIDs)); return own.isEmpty ? [] : p.clips.filter { own.contains($0.id) && !$0.isGap } }
    /// What the hand means: whole Stacks as the things in them.
    func held(_ ids: Set<UUID>) -> Set<UUID>? { free(ids).map(p.inside) }

    /// Why a Stack can't be made of what is selected. nil: it can.
    var whyNoStack: String? {
        if p.isRigged { return L("The cameras of a podcast hold together already", "Kamery podcastu už drží pohromadě samy") }
        let ids = p.folded(picked), some = p.inside(ids), whole = p.stacks.filter { ids.contains($0.id) }
        guard p.footage.count + p.overlays.count > 1 else { return L("It needs at least two things", "Jsou potřeba aspoň dvě věci") }
        if whole.count == 1, ids.count == 1 { return picked.count > 1 ? L("They are in one Stack already", "Už ve skupině jsou") : L("Select something to add to the Stack too", "Vyber k tomu i to, co má do skupiny přijít") }
        let own = Set(p.footage.map(\.clip.id) + p.overlays.map(\.id)), there = some.intersection(own)
        if there.count < 2 {
            return some.count > 1 ? L("Sounds and captions don't go into a Stack, select another clip, text or picture", "Zvuky a titulky do skupiny nejdou, vyber ještě klip, text nebo obrázek") : L("Select at least two things: clips, texts or pictures", "Vyber aspoň dvě věci: klipy, texty nebo obrázky")
        }
        return p.stackOf(there) == nil ? L("The text or picture has to lie over the clip", "Text nebo obrázek musí ležet nad klipem") : nil
    }

    func stackUp() {
        if let why = whyNoStack { return Desk.shared.say(why + ".", bad: true) }
        guard let ids = free(picked) else { return }
        let was = p.folded(ids), old = p.stacks.filter { was.contains($0.id) }
        let id = UUID(), one = old.count == 1 ? old[0].id : id, many = old.filter { $0.hasLayer || abs($0.speed - 1) > 0.001 || abs($0.volume - 1) > 0.001 || $0.fadeIn + $0.fadeOut > 0.001 }.count
        let sounds = p.audio.contains { ids.contains($0.id) }
        var made: (id: UUID, reached: Bool, dropped: Int)?
        guard arrange(old.count == 1 ? L("Add to the Stack", "Přidat do skupiny") : L("Make a Stack", "Seskupit"), { made = try $0.stackUp(ids, id: id) }) else { return }
        openStacks.remove(one)
        stage.pause()
        picked = [one]
        // what came along or stayed out isn't left without a word
        if made?.dropped ?? 0 > 0 { Desk.shared.say(L("Only what lies over the clips of the Stack can be in it, the rest stayed where it is.", "Ve skupině může být jen to, co leží nad jejími klipy. Zbytek zůstal, kde je.")) }
        else if made?.reached == true { Desk.shared.say(L("The clips between are in the Stack too.", "Klipy mezi nimi jsou ve skupině taky.")) }
        else if many > 0, one == id { Desk.shared.say(L("It is one new Stack. What the old ones did to their clips is gone, \(Act.undo.keyName) returns it.", "Je z toho jedna nová skupina. Co s klipy dělaly ty původní, je pryč, vrátí to \(Act.undo.keyName).")) }
        else if sounds { Desk.shared.say(L("The sound stays by itself, a Stack holds only the picture and the sound in its clips.", "Zvuk zůstal zvlášť, skupina drží jen obraz a zvuk ve svých klipech.")) }
        else if UserDefaults.standard.object(forKey: "macToldStack") == nil {
            UserDefaults.standard.set(true, forKey: "macToldStack")
            Desk.shared.say(L("Now it acts as one clip. A double click opens it, Esc closes it.", "Teď se to chová jako jeden klip. Dvojklik skupinu otevře, Esc ji zavře."))
        }
    }

    func unstack() {
        let some = pickedStacks.isEmpty ? [stackAround].compactMap { $0 } : pickedStacks
        guard !some.isEmpty, free(Set(some.map(\.id))) != nil else { return }
        let ids = some.map(\.id), inside = p.inside(Set(ids)), close = closeGaps
        guard arrange(L("Take the Stack apart", "Odskupit"), { q in for id in ids { try q.unstack(id, close: close) } }) else { return }
        picked = inside
    }

    /// Its clips and layers can be changed one by one, it still holds them. `at`: what lies there is selected.
    func open(stack id: UUID, at t: Double? = nil) {
        guard let s = p.stack(named: id) else { return }
        openStacks.insert(id)
        let here = t.flatMap { t in p.placedClips.first { s.clipIDs.contains($0.clip.id) && t >= $0.start && t < $0.end }?.clip.id ?? p.overlays.first { s.layerIDs.contains($0.id) && t >= $0.start && t < $0.end }?.id }
        picked = here.map { [$0] } ?? []
        keepShots()
    }
    func close(stack id: UUID) {
        guard openStacks.contains(id) else { return }
        openStacks.remove(id)
        if p.stack(named: id) != nil { picked = [id] }
        keepShots()
    }
    /// Esc: the open Stack that is worked in, otherwise any that is open. False: none is.
    func closeOpenStack() -> Bool {
        let open = p.stacks.filter { openStacks.contains($0.id) }
        guard let s = stackAround ?? open.min(by: { a, b in far(a) < far(b) }) else { return false }
        close(stack: s.id)
        return true
    }
    private func far(_ s: ClipStack) -> Double { p.stackTime(s).map { max(0, $0.start - stage.time, stage.time - $0.end) } ?? .infinity }

    /// The selected clip or layer goes out of its open Stack and stays where it is.
    func leaveStack(_ ids: Set<UUID>) {
        guard let some = free(ids) else { return }
        let all = p.clips.map(\.id)
        // (from the ends inwards, so more clips at an end can go at once)
        let order = some.sorted { a, b in (all.firstIndex(of: a) ?? -1) > (all.firstIndex(of: b) ?? -1) }
        arrange(L("Take out of the Stack", "Vyndat ze skupiny")) { q in
            var rest = order
            while !rest.isEmpty {
                guard let k = rest.firstIndex(where: { q.whyStays($0) == nil }) else { throw EditError((q.whyStays(rest[0]) ?? "")) }
                try q.leaveStack(rest.remove(at: k))
            }
        }
    }

    /// Everything in it fills the frame or is seen whole.
    func fitStack(_ fill: Bool) {
        let ids = pickedStacks.map(\.id)
        change(fill ? L("Fill the frame", "Vyplnit rám") : L("Whole in the frame", "Celé do rámu"), still: true) { q in for id in ids { q.fitStack(id, fill: fill) } }
    }

    // MARK: Speed

    func tryStackSpeed(_ ids: [UUID], _ v: Double) { peek { [close = closeGaps] q in for id in ids { q.setStackSpeed(id, v, close: close) } } }
    func setStackSpeed(_ ids: [UUID], _ v: Double) { arrange(Tool.speed.name) { [close = closeGaps] q in for id in ids { q.setStackSpeed(id, v, close: close) } } }

    // MARK: The right button

    func stackMenu(_ id: UUID, at t: Double) -> NSMenu {
        let m = NSMenu(), open = openStacks.contains(id)
        func add(_ a: Act) { let i = ClosureItem(a.titleNow) { a.run() }; i.can = { a.isPossible }; i.on = { a.isOn }; m.addItem(i) }
        func add(_ title: String, _ can: Bool = true, _ go: @escaping () -> Void) { let i = ClosureItem(title, go); i.can = { can }; m.addItem(i) }
        let line = { m.addItem(.separator()) }
        add(open ? L("Close the Stack", "Zavřít skupinu") : L("Open the Stack", "Otevřít skupinu")) { [self] in open ? close(stack: id) : self.open(stack: id) }
        add(.unstack)
        line()
        add(L("Cut here", "Rozdělit tady")) { [self] in split([id], at: t) }
        add(.duplicate)
        add(.off)
        line()
        add(L("Fill the frame with all clips", "Vyplnit rám všemi klipy"), !stackedClips.isEmpty) { [self] in fitStack(true) }
        add(L("Show all clips whole", "Ukázat všechny klipy celé"), !stackedClips.isEmpty) { [self] in fitStack(false) }
        if stackedClips.contains(where: { !$0.still && $0.volume > 0 && $0.reversed == nil }) { add(L("Sound of the clips on its own", "Oddělit zvuk klipů")) { [self] in splitStackSound() } }
        line()
        add(.cut); add(.copy); add(.paste)
        line()
        add(.copyStyle); add(.pasteStyle)
        line()
        add(.delete)
        if closeGaps { add(L("Delete and leave a gap", "Smazat a nechat mezeru")) { [self] in removePicked(close: false) } } else { add(.deleteClose) }
        return m
    }
    /// For more things at once, and for one in an open Stack.
    func stackItems(_ id: UUID) -> [NSMenuItem] {
        var out: [NSMenuItem] = []
        func add(_ title: String, _ go: @escaping () -> Void) { out.append(ClosureItem(title, go)) }
        if picked.count > 1, whyNoStack == nil { add(pickedStacks.count == 1 ? L("Add to the Stack", "Přidat do skupiny") : L("Make a Stack", "Seskupit") + "  " + Act.stack.keyName) { [self] in stackUp() } }
        if let s = p.stack(with: id), openStacks.contains(s.id) {
            let some = picked.contains(id) ? picked : [id]
            if p.whyStays(id) == nil || some.count > 1 { add(L("Take out of the Stack", "Vyndat ze skupiny")) { [self] in leaveStack(some) } }
            add(L("Close the Stack", "Zavřít skupinu")) { [self] in close(stack: s.id) }
        }
        return out
    }

    /// The sound of every clip in the Stack as a thing of its own under it, as loud as the Stack plays it.
    func splitStackSound() {
        let stacks = pickedStacks, loud = Dictionary(stacks.flatMap { s in s.clipIDs.map { ($0, s.volume) } }, uniquingKeysWith: { a, _ in a })
        let some = p.placedClips.filter { loud[$0.clip.id] != nil && !$0.clip.still && $0.clip.volume > 0.001 && !$0.clip.hasCurve && $0.clip.reversed == nil }
        guard !some.isEmpty, free(Set(stacks.map(\.id))) != nil else { return }
        let left = p.clips.filter { c in loud[c.id] != nil && !some.contains { $0.clip.id == c.id } && !c.still && c.volume > 0.001 }.map(\.id)
        change(L("Sound on its own", "Oddělit zvuk"), settled: true) { q in
            for x in some {
                let c = x.clip
                var a = AudioItem(file: c.mediaFile, name: Files.name(c.mediaFile), sourceDuration: c.sourceDuration, start: x.start, duration: c.duration)
                a.id = .made(from: c.id.uuidString, "sound")
                (a.inPoint, a.speed, a.volume, a.speech, a.audioFX) = (c.inPoint, c.rate, c.volume * (loud[c.id] ?? 1), c.speech, c.audioFX)
                q.audio.append(a)
                q.editClips([c.id]) { $0.volume = 0 }
                q.sortIn([a.id])
            }
            // (what stays in its clip is as loud as it was)
            q.editClips(Set(left)) { $0.volume = min(40, $0.volume * (loud[$0.id] ?? 1)) }
            q.editStacks(Set(stacks.map(\.id))) { $0.volume = 1 }
        }
        if !left.isEmpty { Desk.shared.say(L("Clips with a speed curve or played backwards keep their sound.", "Klipům s rychlostní křivkou a pozpátku zůstal zvuk v nich.")) }
    }
}

// MARK: - The right panel

/// Following a subject and holding still, set on the phone: they go on working here and can be switched off.
struct StackFollowPart: View {
    let s: Session, x: ClipStack
    var body: some View {
        let id: Set<UUID> = [x.id]
        if let t = x.tracking {
            Fold(tool: .track, remove: { s.change(L("Remove", "Odebrat") + ": " + Tool.track.name, still: true) { $0.editStacks(id) { $0.tracking = nil } } }) {
                PickRow(title: loc("Follow"), value: t.mode, all: [(.center, loc("Keep centered")), (.inPlace, loc("Keep in place")), (.off, loc("Off"))]) { v in s.change(Tool.track.name, still: true) { $0.editStacks(id) { $0.tracking?.mode = v } } }
                Dial(title: loc("Smoothness"), value: t.smooth, range: 0...1, zero: 0.5, unit: "%", live: { v in s.preview(still: true) { $0.editStacks(id) { $0.tracking?.smooth = v } } }, done: { s.keepPreview(Tool.track.name, still: true) })
            }
        }
        if x.stabilization != nil {
            Fold(title: loc("Stabilize"), remove: { s.change(L("Remove", "Odebrat") + ": " + loc("Stabilize"), still: true) { $0.editStacks(id) { $0.stabilization = nil } } }) {
                Text(L("Set on the iPhone, it plays the same here.", "Nastavené na iPhonu, tady hraje stejně.")).font(.small).foregroundStyle(Ink.soft)
            }
        }
    }
}

/// What the Stack holds, and the way in and out of it. The first thing on its first tab.
struct StackPart: View {
    let s: Session, all: [ClipStack]
    var body: some View {
        let p = s.p, one = all[0]
        Fold(title: L("In the Stack", "Ve skupině"), fixed: true) {
            if all.count == 1 {
                VStack(alignment: .leading, spacing: 3) {
                    ForEach(rows(one, p)) { r in
                        HStack(spacing: 7) {
                            RoundedRectangle(cornerRadius: 2).fill(Color(nsColor: r.tint)).frame(width: 4, height: 16)
                            Text(r.name).font(.system(size: 12.5)).foregroundStyle(Ink.text).lineLimit(1).truncationMode(.middle)
                            Spacer(minLength: 4)
                            Text(r.long.secs).font(.small.monospacedDigit()).foregroundStyle(Ink.faint)
                            let why = p.whyStays(r.id)
                            Button { s.leaveStack([r.id]) } label: { Image(systemName: "xmark").font(.system(size: 9, weight: .bold)).frame(width: 16) }.buttonStyle(Plain(bare: true)).disabled(why != nil).opacity(why == nil ? 1 : 0.25)
                                .help(why ?? L("Take out of the Stack", "Vyndat ze skupiny")).accessibilityLabel(L("Take \(r.name) out of the Stack", "Vyndat \(r.name) ze skupiny"))
                        }.frame(height: 22)
                    }
                }
            }
            HStack(spacing: 6) {
                if all.count == 1 { Button { s.open(stack: one.id) } label: { Text(L("Open", "Otevřít")).frame(maxWidth: .infinity) }.buttonStyle(Plain()).help(L("Change its clips one by one. A double click on the timeline does the same, Esc closes it.", "Upravovat klipy po jednom. Totéž dvojklik na timeline, Esc zavře.")) }
                Button { s.unstack() } label: { Text(L("Take apart", "Odskupit")).frame(maxWidth: .infinity) }.buttonStyle(Plain()).help(Act.unstack.hint())
            }.padding(.top, 2)
            if !s.stackedClips.isEmpty {
                HStack(spacing: 6) {
                    Button { s.fitStack(true) } label: { Text(L("Fill with all", "Vyplnit všemi")).frame(maxWidth: .infinity) }.buttonStyle(Plain()).help(L("Every clip in it fills the frame", "Každý klip ve skupině vyplní rám"))
                    Button { s.fitStack(false) } label: { Text(L("All whole", "Všechny celé")).frame(maxWidth: .infinity) }.buttonStyle(Plain()).help(L("Every clip in it is seen whole", "Každý klip ve skupině je vidět celý"))
                }.place(.fill)
            }
        }
    }
    private struct Row: Identifiable { var id: UUID, name: String, long: Double, tint: NSColor }
    private func rows(_ x: ClipStack, _ p: Project) -> [Row] {
        let own = Set(x.clipIDs), layers = Set(x.layerIDs), lane = p.overlayLanes
        return p.overlays.filter { layers.contains($0.id) }.sorted { (lane[$0.id] ?? 2, $1.start) > (lane[$1.id] ?? 2, $0.start) }.map { o in
            Row(id: o.id, name: Piece.layer(o).name, long: o.duration, tint: Ink.kind(o.isText ? .texts : o.isAdjustment ? .changes : .pictures, gif: o.kind.isSticker))
        } + p.placedClips.filter { own.contains($0.clip.id) }.map { Row(id: $0.clip.id, name: Files.name($0.clip.mediaFile), long: $0.clip.duration, tint: Ink.kind(.video)) }
    }
}

/// How fast a whole Stack goes, on top of the speeds of its clips.
struct StackSpeedPart: View {
    let s: Session, all: [ClipStack]
    var body: some View {
        let one = all[0], ids = all.map(\.id), mixed = all.contains { abs($0.speed - one.speed) > 0.004 }
        Fold(tool: .speed, changed: all.contains { abs($0.speed - 1) > 0.001 }, reset: { s.setStackSpeed(ids, 1) }, fixed: true) {
            Choice(pick: Binding { mixed ? -1 : one.speed } set: { s.setStackSpeed(ids, $0) }, all: [(0.25, "¼"), (0.5, "½"), (1, "1×"), (1.5, L("1.5×", "1,5×")), (2, "2×"), (4, "4×")], wide: true)
            Dial(title: L("Exactly", "Přesně"), value: one.speed, range: 0.05...15, zero: 1, unit: "%", mixed: mixed, scale: .stack, live: { s.tryStackSpeed(ids, $0) }, done: { s.keepPreview(Tool.speed.name, settled: true) })
            if all.count == 1, let long = s.p.stackLength(one.id) {
                SecondsRow(title: L("Length", "Délka"), value: long, note: L("The speed changes to fit it.", "Rychlost se jí přizpůsobí.")) { v in s.setStackSpeed(ids, one.speed * long / v) }
            }
            Text(L("Everything in the Stack goes faster or slower, on top of the speed of each clip.", "Zrychlí nebo zpomalí celou skupinu, k vlastní rychlosti klipů navíc.")).font(.small).foregroundStyle(Ink.soft).fixedSize(horizontal: false, vertical: true)
        }
    }
}

/// How the sound of a whole Stack comes in and goes out, and how its picture smears.
struct StackFadesPart: View {
    let s: Session, all: [ClipStack]
    var body: some View {
        let one = all[0], ids = Set(all.map(\.id))
        func fade(_ t: String, _ k: WritableKeyPath<ClipStack, Double>) -> some View {
            Dial(title: t, value: one[keyPath: k], range: 0...Fade.most, zero: 0, times: 1, unit: "s", digits: 1, mixed: all.contains { abs($0[keyPath: k] - one[keyPath: k]) > 0.04 },
                 live: { n in s.preview(still: true) { $0.editStacks(ids) { $0[keyPath: k] = n < 0.05 ? 0 : n } } }, done: { s.keepPreview(t, still: true) })
        }
        return Fold(tool: .fades, remove: { s.drop(.fades) { $0.editStacks(ids) { ($0.fadeIn, $0.fadeOut) = (0, 0) } } }) {
            fade(L("Fade in", "Nástup"), \.fadeIn)
            fade(L("Fade out", "Doznění"), \.fadeOut)
        }
    }
}
struct StackBlurPart: View {
    let s: Session, all: [ClipStack]
    var body: some View {
        let on = all.filter(\.motionBlurOn), one = on.first ?? all[0], ids = Set(all.map(\.id)), name = Tool.blur.name
        Fold(tool: .blur, remove: { s.drop(.blur) { $0.editStacks(ids) { ($0.motionBlurOn, $0.motionBlur) = (false, 0.5) } } }) {
            Dial(title: L("How much", "Jak moc"), value: one.motionBlur, range: 0.01...1, zero: 0.5, unit: "%", mixed: on.contains { abs($0.motionBlur - one.motionBlur) > 0.004 }, live: { v in s.preview(still: true) { $0.editStacks(ids) { $0.motionBlur = v } } }, done: { s.keepPreview(name, still: true) })
            PickRow(title: L("Which way", "Kam"), value: one.blurDirection, all: BlurDirection.allCases.map { ($0, loc($0.title)) }) { v in s.change(name, still: true) { $0.editStacks(ids) { $0.blurDirection = v } } }
        }
    }
}
