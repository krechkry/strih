import AppKit
@testable import Bombocut

/// A smaller thing than a tool: no place in the bar, but in the menu of its group and in Find.
@MainActor
struct SmallTool {
    let id: String, group: ToolGroup, title: String
    /// Other words people look for it by, in both languages.
    var words = ""
    /// nil: that of its group.
    var icon: String?
    /// Goes into a menu of its own under this name. `short`: what is written there.
    var under: String?, short: String?
    var isOn = false
    /// A line above it in the menu.
    var apart = false
    /// Why it can't be used now. nil: it can.
    var why: String?
    let go: () -> Void
}

/// The shapes a video can have.
enum ShapeMenu {
    struct Shape: Identifiable { var w: Double; var h: Double; var name: String; var id: String { name } }
    static var all: [Shape] {
        [Shape(w: 9, h: 16, name: L("Vertical 9:16", "Na výšku 9:16")), Shape(w: 4, h: 5, name: L("Vertical 4:5", "Na výšku 4:5")), Shape(w: 1, h: 1, name: L("Square 1:1", "Čtverec 1:1")), Shape(w: 4, h: 3, name: L("Old TV 4:3", "Stará televize 4:3")),
         Shape(w: 16, h: 9, name: L("Horizontal 16:9", "Na šířku 16:9")), Shape(w: 21, h: 9, name: L("Wide 21:9", "Široké 21:9")), Shape(w: 2.39, h: 1, name: L("Cinema 2.39:1", "Kino 2,39:1"))]
    }
    static func name(_ c: Canvas) -> String { all.first { abs($0.w / $0.h - c.aspect) < 0.005 }?.name ?? c.label }
}

extension Session {
    static let speeds: [(Double, String)] = [(0.25, "¼×"), (0.5, "½×"), (1, "1×"), (1.5, "1.5×"), (2, "2×"), (4, "4×")]

    /// All of them, as they stand in the menus. What they work on is what the tools of the bar would take: the selected
    /// clips, those in the marked part, or the one under the playhead.
    var extras: [SmallTool] {
        let marked = coat, within = marked == nil ? "" : Scope.part(marked!).ending, ids = aimed, looks = p.looks(ids), clip = ids.isEmpty ? L("Select a clip", "Vyber klip") : nil
        let moving = p.footage.map(\.clip).filter { ids.contains($0.id) && !$0.still && $0.gifLoop == nil }
        // (a whole Stack has a speed and a loudness of its own)
        let whole = p.stacks.filter { ids.contains($0.id) && !$0.isLayersOnly }, stacked = whole.map(\.id)
        let film = clip ?? (moving.isEmpty && whole.isEmpty ? L("Not for a photo", "Na fotku nejde") : nil), some = Set(moving.map(\.id))
        let words = captions, noWords = words == nil ? L("There are no captions yet", "Titulky ještě nejsou") : nil
        var out: [SmallTool] = []

        let speed = marked == nil ? L("Speed of the clip", "Rychlost klipu") : L("Speed of the clips", "Rychlost klipů") + within
        for (v, n) in Self.speeds {
            let t = Tongue.czech ? n.replacingOccurrences(of: ".", with: ",") : n
            out.append(SmallTool(id: "speed.\(v)", group: .cut, title: Tool.speed.name + " " + t + within, words: "speed rychlost slow motion zpomalit zrychlit \(t) \(t.replacingOccurrences(of: "×", with: "x"))", icon: Tool.speed.icon, under: speed, short: t,
                             isOn: moving.count + whole.count > 0 && moving.allSatisfy { !$0.hasCurve && abs($0.speed - v) < 0.001 } && whole.allSatisfy { abs($0.speed - v) < 0.001 }, apart: true, why: film) { [self] in
                following { arrange(Tool.speed.name) { [close = closeGaps, shut = p.locked] q in let was = q; for id in stacked { q.setStackSpeed(id, v, close: close) }; try q.setSpeed(Array(some), v, close: close); q.keepLooks(since: was, but: shut) } }
                sayWhole(some, marked)
            })
        }

        let one = picked.count == 1 ? zoom.view?.item(picked.first!) : nil, still = one.map(\.isGap) ?? true
        out.append(SmallTool(id: "length", group: .cut, title: L("Exact length…", "Přesná délka…"), words: "duration trim precise seconds frames number trvani delka presne vteriny snimky cislo zkratit", icon: "ruler", apart: true, why: still ? L("Select one thing on the timeline", "Vyber na timeline jednu věc") : nil) { [self] in
            if let one { zoom.view?.write(one, leading: false) }
        })

        out.append(SmallTool(id: "words.line", group: .text, title: L("Add a caption at the playhead", "Přidat titulek na playhead"), words: "caption line titulek radek", icon: Tool.captions.icon, apart: true, why: noWords) { [self] in tab = .captions; writeLine() })
        let off = words?.disabled == true
        out.append(SmallTool(id: "words.off", group: .text, title: off ? L("Show the captions", "Zapnout titulky") : L("Hide the captions", "Vypnout titulky"), words: "captions hide show titulky vypnout zapnout skryt", icon: Tool.captions.icon, why: noWords) { [self] in
            _ = self.words(off ? L("Show the captions", "Zapnout titulky") : L("Hide the captions", "Vypnout titulky")) { $0.disabled = off ? nil : true }
        })
        out.append(SmallTool(id: "words.srt", group: .text, title: part == nil ? L("Save captions as SRT…", "Uložit titulky jako SRT…") : L("Save captions of the marked part as SRT…", "Uložit titulky z označeného úseku jako SRT…"), words: "export srt save captions ulozit titulky", icon: Tool.captions.icon, apart: true, why: noWords) { [self] in saveCaptions(srt: true) })
        out.append(SmallTool(id: "words.text", group: .text, title: part == nil ? L("Save captions as text…", "Uložit titulky jako text…") : L("Save captions of the marked part as text…", "Uložit titulky z označeného úseku jako text…"), words: "export text txt transcript prepis ulozit", icon: Tool.captions.icon, why: noWords) { [self] in saveCaptions(srt: false) })
        out.append(SmallTool(id: "words.load", group: .text, title: L("Load SRT…", "Nahrát SRT…"), words: "import srt captions nacist titulky", icon: Tool.captions.icon) { [self] in tab = .captions; loadSRT() })
        out.append(SmallTool(id: "words.translate", group: .text, title: L("Translate captions…", "Přeložit titulky…"), words: "translate translation language prelozit preklad jazyk anglicky", icon: "character.bubble", why: noWords) { [self] in translate() })
        out.append(SmallTool(id: "words.drop", group: .text, title: part == nil ? dropName : L("Delete captions in the marked part", "Smazat titulky v označeném úseku"), words: "delete remove captions smazat odstranit titulky", icon: Tool.captions.icon, why: noWords) { [self] in dropCaptions() })

        out.append(SmallTool(id: "gif.clip", group: .text, title: L("GIF of this clip…", "GIF z tohohle klipu…"), words: "gif sticker samolepka vyriznout postava cut out make vlastni vytvorit", icon: Tool.gifs.icon, apart: true, why: gifClip == nil ? L("Select a clip", "Vyber klip") : nil) { [self] in makeGifOfClip() })
        out.append(SmallTool(id: "gif.file", group: .text, title: L("GIF of a video or pictures…", "GIF z videa nebo obrázků…"), words: "gif sticker samolepka obrazky fotky pictures vlastni vytvorit make", icon: Tool.gifs.icon) { [self] in makeGif() })

        let mirror = loc("Mirror")
        for (id, name, k) in [("x", L("left to right", "zleva doprava"), \CropRect.flipX), ("y", L("upside down", "vzhůru nohama"), \CropRect.flipY)] {
            let on = !looks.isEmpty && looks.allSatisfy { $0.crop?[keyPath: k] == true }
            out.append(SmallTool(id: "mirror.\(id)", group: .frame, title: mirror + " " + name + within, words: "mirror flip zrcadlit prevratit otocit", icon: id == "x" ? "arrow.left.and.right" : "arrow.up.and.down", isOn: on, apart: id == "x", why: clip) { [self] in
                show(ids)
                change(mirror, still: true) { q in q.eachLook(ids) { l in var c = l.crop ?? CropRect(); c[keyPath: k] = !on; l.crop = c.isEmpty ? nil : c } }
                sayWhole(ids, marked)
            })
        }
        let moved = looks.contains { $0.transform != plainPicture }
        out.append(SmallTool(id: "frame.reset", group: .frame, title: L("Reset size and place", "Vrátit velikost a místo") + within, words: "reset transform puvodni vratit velikost pozice", icon: "arrow.counterclockwise", why: clip ?? (moved ? nil : L("Nothing to reset", "Není co vracet"))) { [self] in
            show(ids)
            let plain = plainPicture, t = keyTime
            change(L("Reset the picture", "Vrátit obraz"), still: true) { q in q.eachLook(ids, at: t) { $0.transform = plain } }
            sayWhole(ids, marked)
        })
        for (n, o) in ShapeMenu.all.enumerated() {
            out.append(SmallTool(id: "shape.\(n)", group: .frame, title: Tool.shape.name + ": " + o.name, words: "aspect ratio format pomer stran \(Int(o.w)):\(Int(o.h)) reels", icon: Tool.shape.icon, under: L("Shape of the video", "Formát videa"), short: o.name,
                             isOn: abs(o.w / o.h - p.canvas.aspect) < 0.005, apart: true) { [self] in shape(o.w, o.h) })
        }

        let timelines = L("Timelines", "Timeliny"), alone = tabs.count < 2 ? L("There is only one timeline", "Timeline je jen jedna") : nil
        out.append(SmallTool(id: "line.new", group: .frame, title: L("New timeline…", "Nová timeline…"), words: "timeline sequence sekvence short reels kopie copy pomer stran varianta verze", icon: "plus.rectangle.on.rectangle", under: timelines, short: L("New…", "Nová…"), apart: true) { [self] in adding = true })
        out.append(SmallTool(id: "line.copy", group: .frame, title: L("Duplicate this timeline", "Duplikovat tuhle timeline"), words: "timeline sequence sekvence duplikovat kopie copy", icon: "plus.square.on.square", under: timelines, short: L("Duplicate", "Duplikovat")) { [self] in copyTimeline(again: true) })
        out.append(SmallTool(id: "line.size", group: .frame, title: L("Resolution and frame rate…", "Rozlišení a snímky za sekundu…"), words: "timeline resolution fps size 1080p 4k rozliseni velikost snimky", icon: "rectangle.badge.checkmark", under: timelines, short: L("Resolution and frame rate…", "Rozlišení a snímky za sekundu…")) { [self] in shaping = true })
        out.append(SmallTool(id: "line.next", group: .frame, title: L("Next timeline", "Další timeline"), words: "timeline sequence sekvence prepnout switch dalsi", icon: "arrow.right.square", under: timelines, short: L("Next", "Další"), why: alone) { [self] in
            if let k = tabs.firstIndex(where: { $0.id == timeline }) { see(tabs[(k + 1) % tabs.count].id) }
        })
        out.append(SmallTool(id: "line.drop", group: .frame, title: L("Delete this timeline", "Smazat tuhle timeline"), words: "timeline sequence sekvence smazat delete odstranit", icon: "trash", under: timelines, short: L("Delete", "Smazat"), why: alone) { [self] in delete(timeline: timeline) })

        // (the look is taken from one clip, the picked one or the one that is seen, and goes on all or on those in the marked part)
        let here = p.looks(atHand), every = part.map { Set(pictures(in: $0).map(\.id)) } ?? p.folded(Set(p.footage.map(\.clip.id)), open: openStacks).subtracting(p.locked)
        func dressed(_ l: Looks) -> Bool { l.effects != Effects() || l.filter != nil || !l.fxs.isEmpty }
        let few = every.subtracting(here.map(\.id)).isEmpty
        out.append(SmallTool(id: "look.all", group: .look, title: part == nil ? L("These adjustments on all clips", "Tyhle úpravy na všechny klipy") : L("These adjustments on all clips in the marked part", "Tyhle úpravy na všechny klipy v označeném úseku"), words: "apply to all look colors vsechny barvy vzhled filtr pouzit",
                         why: here.isEmpty ? L("Select a clip", "Vyber klip") : few ? part == nil ? L("There is only one clip", "Klip je jen jeden") : L("There is no other clip in the marked part", "V označeném úseku jiný klip není") : here.contains(where: dressed) ? nil : L("The clip has no adjustments yet", "Klip ještě žádné úpravy nemá")) { [self] in
            guard let from = here.first(where: dressed) else { return }
            change(L("Adjustments on all clips", "Úpravy na všechny klipy"), settled: true) { q in q.eachLook(every) { ($0.effects, $0.filter, $0.fxs) = (from.effects, from.filter, from.fxs) } }
            if part == nil { Desk.shared.say(L("All clips look like this one now.", "Všechny klipy teď vypadají jako tenhle.")) } else { sayWhole(every, part) }
        })
        let layer = coatLayer, bare = layer.map { p.looks([$0.id]) } ?? looks
        out.append(SmallTool(id: "look.reset", group: .look, title: L("Reset adjustments", "Vrátit úpravy na původní") + within, words: "reset look vzhled colors remove puvodni barvy vratit zrusit", icon: "arrow.counterclockwise", why: clip ?? (bare.contains { dressed($0) || $0.opacity < 0.999 || $0.blend ?? .normal != .normal } ? nil : L("Nothing to reset", "Není co vracet"))) { [self] in
            if let layer { return undress([layer.id], L("Reset adjustments", "Vrátit úpravy")) { ($0.effects, $0.filter, $0.fxs, $0.opacity) = (Effects(), nil, [], 1) } }
            show(ids)
            change(L("Reset adjustments", "Vrátit úpravy"), settled: true) { q in q.eachLook(ids) { ($0.effects, $0.filter, $0.fxs, $0.opacity, $0.blend) = (Effects(), nil, [], 1, .normal) } }
            sayWhole(ids, marked)
        })
        let empty = ends == nil ? L("Put a shot into the video first", "Nejdřív dej do videa záběr") : nil
        for atEnd in [false, true] {
            out.append(SmallTool(id: "black.\(atEnd)", group: .look, title: Self.blackName(atEnd), words: "fade from to black cerna zacatek konec zatmivacka roztmivacka", icon: atEnd ? "circle.righthalf.filled" : "circle.lefthalf.filled", isOn: isBlack(atEnd: atEnd), apart: !atEnd, why: empty) { [self] in black(atEnd: atEnd) })
        }
        let cut = joint?.cut
        let cuts = part.map { self.cuts(in: $0).count } ?? openJoints.count
        out.append(SmallTool(id: "cut.all", group: .look, title: part == nil ? L("This transition on all cuts", "Tenhle přechod na všechny střihy") : L("This transition on all cuts in the marked part", "Tenhle přechod na všechny střihy v označeném úseku"), words: "transition all prechod vsechny strihy", icon: Tool.transition.icon,
                         why: cut == nil ? L("There is no transition at the playhead", "U playheadu žádný přechod není") : cuts == 0 ? L("There is no cut in the marked part", "V označeném úseku žádný střih není") : cuts < 2 && part == nil ? L("There is only one cut", "Střih je jen jeden") : nil) { [self] in if let cut { transitionEverywhere(cut) } })

        let quiet = moving.count + whole.count > 0 && moving.allSatisfy { $0.volume < 0.001 } && whole.allSatisfy { $0.volume < 0.001 }
        out.append(SmallTool(id: "sound.mute", group: .sound, title: marked != nil ? (quiet ? L("Sound of the clips on", "Zapnout zvuk klipů") : L("Mute the clips", "Ztlumit klipy")) + within : quiet ? L("Sound of the clip on", "Zapnout zvuk klipu") : L("Mute the clip", "Ztlumit klip"), words: "mute silent ztlumit vypnout zvuk", icon: "speaker.slash", apart: true, why: film) { [self] in
            change(quiet ? L("Sound on", "Zapnout zvuk") : L("Mute", "Ztlumit"), settled: true) { q in q.eachLook(some.union(stacked)) { $0.volume = quiet ? 1 : 0 } }
            sayWhole(some, marked)
        })
        return out
    }
    /// Where a picture is when nobody has moved it.
    private var plainPicture: ClipTransform { var t = ClipTransform(); if picksDrawn { t.scale = Clip.markSize }; return t }
}

/// The search field in the Help menu: it looks through the same things as Find, in both languages. (Names of the items in
/// the menus the system finds by itself, so those are left out here.)
@MainActor
final class HelpSearch: NSObject, @preconcurrency NSUserInterfaceItemSearching {
    static let shared = HelpSearch()
    private var last: [String: Found] = [:]

    func searchForItems(withSearch t: String, resultLimit: Int, matchedItemHandler: @escaping ([Any]) -> Void) {
        let s: Session? = if case .edit(let s) = Desk.shared.place { s } else { nil }
        let f = Finder(s)
        f.text = t
        let asked = Search.plain(t)
        let some = f.found.filter { x in x.why == nil && !(["tool.", "act.", "extra."].contains { x.id.hasPrefix($0) } && Search.plain(x.title).contains(asked)) }.prefix(max(1, resultLimit))
        last = Dictionary(some.map { ($0.id, $0) }) { a, _ in a }
        matchedItemHandler(some.map(\.id))
    }
    func localizedTitles(forItem i: Any) -> [String] {
        guard let x = (i as? String).flatMap({ last[$0] }) else { return [] }
        return x.place.isEmpty ? [x.title] : [x.place, x.title]
    }
    func performAction(forItem i: Any) { (i as? String).flatMap { last[$0] }?.go() }
    func showAllHelpTopics(forSearch t: String) { Act.find.run(); Desk.shared.finder?.text = t }
}
