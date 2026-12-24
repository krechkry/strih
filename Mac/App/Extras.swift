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

extension ShapeMenu {
    static var all: [Shape] {
        [Shape(w: 9, h: 16, name: L("Vertical 9:16", "Na výšku 9:16")), Shape(w: 4, h: 5, name: L("Vertical 4:5", "Na výšku 4:5")), Shape(w: 1, h: 1, name: L("Square 1:1", "Čtverec 1:1")),
         Shape(w: 16, h: 9, name: L("Horizontal 16:9", "Na šířku 16:9")), Shape(w: 21, h: 9, name: L("Cinema 21:9", "Kino 21:9"))]
    }
}

extension Session {
    static let speeds: [(Double, String)] = [(0.25, "¼×"), (0.5, "½×"), (1, "1×"), (1.5, "1.5×"), (2, "2×"), (4, "4×")]

    /// All of them, as they stand in the menus. What they work on is what the tools of the bar would take: the selected
    /// clips, or the one under the playhead.
    var extras: [SmallTool] {
        let ids = aimed, looks = p.looks(ids), clip = ids.isEmpty ? L("Select a clip", "Vyber klip") : nil
        let moving = p.footage.map(\.clip).filter { ids.contains($0.id) && !$0.still && $0.gifLoop == nil }
        let film = clip ?? (moving.isEmpty ? L("Not for a photo", "Na fotku nejde") : nil), some = Set(moving.map(\.id))
        let words = captions, noWords = words == nil ? L("There are no captions yet", "Titulky ještě nejsou") : nil
        var out: [SmallTool] = []

        let speed = L("Speed of the clip", "Rychlost klipu")
        for (v, n) in Self.speeds {
            let t = Tongue.czech ? n.replacingOccurrences(of: ".", with: ",") : n
            out.append(SmallTool(id: "speed.\(v)", group: .cut, title: Tool.speed.name + " " + t, words: "speed rychlost slow motion zpomalit zrychlit \(t) \(t.replacingOccurrences(of: "×", with: "x"))", icon: Tool.speed.icon, under: speed, short: t,
                             isOn: !moving.isEmpty && moving.allSatisfy { !$0.hasCurve && abs($0.speed - v) < 0.001 }, apart: true, why: film) { [self] in
                arrange(Tool.speed.name) { [close = closeGaps] q in try q.setSpeed(Array(some), v, close: close) }
            })
        }

        out.append(SmallTool(id: "words.line", group: .text, title: L("Add a caption at the playhead", "Přidat titulek na playhead"), words: "caption line titulek radek", icon: Tool.captions.icon, apart: true, why: noWords) { [self] in tab = .captions; writeLine() })
        let off = words?.disabled == true
        out.append(SmallTool(id: "words.off", group: .text, title: off ? L("Show the captions", "Zapnout titulky") : L("Hide the captions", "Vypnout titulky"), words: "captions hide show titulky vypnout zapnout skryt", icon: Tool.captions.icon, why: noWords) { [self] in
            _ = self.words(off ? L("Show the captions", "Zapnout titulky") : L("Hide the captions", "Vypnout titulky")) { $0.disabled = off ? nil : true }
        })
        out.append(SmallTool(id: "words.srt", group: .text, title: L("Save captions as SRT…", "Uložit titulky jako SRT…"), words: "export srt save captions ulozit titulky", icon: Tool.captions.icon, apart: true, why: noWords) { [self] in saveCaptions(srt: true) })
        out.append(SmallTool(id: "words.text", group: .text, title: L("Save captions as text…", "Uložit titulky jako text…"), words: "export text txt transcript prepis ulozit", icon: Tool.captions.icon, why: noWords) { [self] in saveCaptions(srt: false) })
        out.append(SmallTool(id: "words.load", group: .text, title: L("Load SRT…", "Nahrát SRT…"), words: "import srt captions nacist titulky", icon: Tool.captions.icon) { [self] in tab = .captions; loadSRT() })

        let mirror = loc("Mirror")
        for (id, name, k) in [("x", L("left to right", "zleva doprava"), \CropRect.flipX), ("y", L("upside down", "vzhůru nohama"), \CropRect.flipY)] {
            let on = !looks.isEmpty && looks.allSatisfy { $0.crop?[keyPath: k] == true }
            out.append(SmallTool(id: "mirror.\(id)", group: .frame, title: mirror + " " + name, words: "mirror flip zrcadlit prevratit otocit", icon: id == "x" ? "arrow.left.and.right" : "arrow.up.and.down", isOn: on, apart: id == "x", why: clip) { [self] in
                show(ids)
                change(mirror, still: true) { q in q.eachLook(ids) { l in var c = l.crop ?? CropRect(); c[keyPath: k] = !on; l.crop = c.isEmpty ? nil : c } }
            })
        }
        let moved = looks.contains { $0.transform != plainPicture }
        out.append(SmallTool(id: "frame.reset", group: .frame, title: L("Reset size and place", "Vrátit velikost a místo"), words: "reset transform puvodni vratit velikost pozice", icon: "arrow.counterclockwise", why: clip ?? (moved ? nil : L("Nothing to reset", "Není co vracet"))) { [self] in
            show(ids)
            let plain = plainPicture, t = keyTime
            change(L("Reset the picture", "Vrátit obraz"), still: true) { q in q.eachLook(ids, at: t) { $0.transform = plain } }
        })
        for (n, o) in ShapeMenu.all.enumerated() {
            out.append(SmallTool(id: "shape.\(n)", group: .frame, title: Tool.shape.name + ": " + o.name, words: "aspect ratio format pomer stran \(Int(o.w)):\(Int(o.h)) reels", icon: Tool.shape.icon, under: L("Shape of the video", "Formát videa"), short: o.name,
                             isOn: abs(o.w / o.h - p.canvas.aspect) < 0.005, apart: true) { [self] in shape(o.w, o.h) })
        }

        let every = Set(p.footage.map(\.clip.id)).subtracting(p.locked), dressed = looks.contains { $0.effects != Effects() || $0.filter != nil || !$0.fxs.isEmpty }
        out.append(SmallTool(id: "look.all", group: .look, title: L("This look on all clips", "Tenhle vzhled na všechny klipy"), words: "apply to all look colors vsechny barvy vzhled filtr pouzit",
                         why: clip ?? (every.count < 2 ? L("There is only one clip", "Klip je jen jeden") : dressed ? nil : L("The clip has no look yet", "Klip ještě žádný vzhled nemá"))) { [self] in
            guard let from = looks.first else { return }
            change(L("The look on all clips", "Vzhled na všechny klipy"), settled: true) { q in q.eachLook(every) { ($0.effects, $0.filter, $0.fxs) = (from.effects, from.filter, from.fxs) } }
            Desk.shared.say(L("All clips look like this one now.", "Všechny klipy teď vypadají jako tenhle."))
        })
        out.append(SmallTool(id: "look.reset", group: .look, title: L("Reset the look", "Vrátit vzhled na původní"), words: "reset look colors remove puvodni barvy vratit zrusit", icon: "arrow.counterclockwise", why: clip ?? (dressed || looks.contains { $0.opacity < 0.999 } ? nil : L("Nothing to reset", "Není co vracet"))) { [self] in
            show(ids)
            change(L("Reset the look", "Vrátit vzhled"), settled: true) { q in q.eachLook(ids) { ($0.effects, $0.filter, $0.fxs, $0.opacity) = (Effects(), nil, [], 1) } }
        })
        let cut = joint?.cut
        out.append(SmallTool(id: "cut.all", group: .look, title: L("This transition on all cuts", "Tenhle přechod na všechny střihy"), words: "transition all prechod vsechny strihy", icon: Tool.transition.icon,
                         why: cut == nil ? L("There is no transition at the playhead", "U playheadu žádný přechod není") : p.joints.count < 2 ? L("There is only one cut", "Střih je jen jeden") : nil) { [self] in if let cut { transitionEverywhere(cut) } })

        let quiet = !moving.isEmpty && moving.allSatisfy { $0.volume < 0.001 }
        out.append(SmallTool(id: "sound.mute", group: .sound, title: quiet ? L("Sound of the clip on", "Zapnout zvuk klipu") : L("Mute the clip", "Ztlumit klip"), words: "mute silent ztlumit vypnout zvuk", icon: "speaker.slash", apart: true, why: film) { [self] in
            change(quiet ? L("Sound on", "Zapnout zvuk") : L("Mute", "Ztlumit"), settled: true) { q in q.eachLook(some) { $0.volume = quiet ? 1 : 0 } }
        })
        return out
    }
    /// Where a picture is when nobody has moved it.
    private var plainPicture: ClipTransform { var t = ClipTransform(); if picksDrawn { t.scale = Gifs.size }; return t }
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
