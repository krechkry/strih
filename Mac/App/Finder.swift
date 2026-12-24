import AppKit
import SwiftUI
@testable import Bombocut

/// One thing the window can do, as Find shows it.
@MainActor
struct Found: Identifiable {
    let id: String, title: String
    /// A line under it: what it does.
    var note = ""
    /// Where it is in the window.
    var place = ""
    var icon: AnyView
    var tint = Ink.text
    /// Other words people look for it by, in both languages.
    var words = ""
    var key = ""
    var isOn = false
    /// Why it can't be used now. nil: it can.
    var why: String?
    let go: () -> Void
}

/// Find a function (Shift and space): a few letters, and it is used right away on what is selected.
@MainActor @Observable
final class Finder {
    var text = "" { didSet { if text != oldValue { at = 0; found = look() } } }
    private(set) var found: [Found] = []
    private(set) var at = 0
    @ObservationIgnored private let all: [Found]
    let aim: String?
    static let recentKey = "macFound"

    init(_ s: Session?) {
        all = Self.everything(s)
        aim = s?.aimName
        found = look()
    }

    /// The first `recent` of the list were used lately.
    var recent: Int { text.isEmpty ? min(found.count, lately.count) : 0 }
    private var lately: [Found] { (UserDefaults.standard.stringArray(forKey: Self.recentKey) ?? []).compactMap { id in all.first { $0.id == id && $0.why == nil } } }

    private func look() -> [Found] {
        let asked = Search.asked(text)
        guard !asked.isEmpty else {
            let some = lately, tools = all.contains { $0.id.hasPrefix("tool.") }   // (none on the first screen)
            return some + all.filter { x in x.why == nil && (!tools || x.id.hasPrefix("tool.")) && !some.contains { $0.id == x.id } }
        }
        func some(_ loose: Bool) -> [Found] {
            all.enumerated().compactMap { n, x in Search.rank(title: x.title, words: x.words, note: x.note + " " + x.place, asked, loose: loose).map { (x, $0 + (x.why == nil ? 0 : 100), n) } }
                .sorted { ($0.1, $0.2) < ($1.1, $1.2) }.prefix(40).map(\.0)
        }
        // (mistakes are forgiven only when nothing fits as it is written)
        let exact = some(false)
        return exact.isEmpty ? some(true) : exact
    }

    func move(_ d: Int) {
        guard !found.isEmpty else { return }
        at = (at + d + found.count) % found.count
    }
    func use(_ n: Int? = nil) {
        guard found.indices.contains(n ?? at) else { return }
        let x = found[n ?? at]
        guard x.why == nil else { return }
        var some = (UserDefaults.standard.stringArray(forKey: Self.recentKey) ?? []).filter { $0 != x.id }
        some.insert(x.id, at: 0)
        UserDefaults.standard.set(Array(some.prefix(4)), forKey: Self.recentKey)
        Desk.shared.finder = nil
        x.go()
    }

    // MARK: What there is

    private static func symbol(_ name: String) -> AnyView { AnyView(Image(systemName: name).font(.system(size: 14, weight: .medium))) }

    private static func everything(_ s: Session?) -> [Found] {
        var out: [Found] = []
        if let s {
            for t in Tool.allCases where t != .merge || s.kind == .words {
                out.append(Found(id: "tool.\(t.rawValue)", title: t == .off && s.isPickedOff ? loc("Enable") : t.name, note: t.note, place: t.group == .other ? "" : t.group == .rare ? ToolGroup.cut.name : t.group.name, icon: AnyView(ToolIcon(tool: t, size: 14)), tint: t.group.tint,
                                 words: t.english + " " + Tongue.inCzech(t.english) + " " + t.words, key: (t.act.map { Command.act($0) } ?? .tool(t)).strokes.first?.name ?? "", isOn: s.isOn(t), why: s.why(t)) { s.useAnywhere(t) })
            }
            let aimed = s.aimed, looks = s.worn, none = aimed.isEmpty && s.coat == nil ? L("Select a clip", "Vyber klip") : nil
            for p in Session.light + Session.film {
                out.append(Found(id: "param.\(p.rawValue)", title: loc(p.title), place: Tool.adjust.name, icon: symbol(Tool.adjust.icon), tint: ToolGroup.look.tint, words: p.title + " " + Tongue.inCzech(p.title), why: none) { s.useAnywhere(.adjust) })
            }
            for x in s.extras {
                out.append(Found(id: "extra.\(x.id)", title: x.title, place: x.group.name, icon: symbol(x.icon ?? x.group.icon), tint: x.group.tint, words: x.words, isOn: x.isOn, why: x.why, go: x.go))
            }
            for k in FXKind.groups.flatMap(\.1) {
                out.append(Found(id: "effect.\(k.rawValue)", title: loc(k.name), place: Tool.effects.name, icon: symbol(Tool.effects.icon), tint: ToolGroup.look.tint, words: k.name + " " + Tongue.inCzech(k.name) + " efekt effect",
                                 isOn: !looks.isEmpty && looks.allSatisfy { $0.fxs.contains { $0.kind == k } }, why: none) { s.effect(k) })
            }
            for g in Gifs.groups.flatMap(\.1) {
                out.append(Found(id: "gif.\(g.id)", title: g.name, place: AtHand.Folder.gifs.name, icon: symbol(Tool.gifs.icon), tint: Tool.gifs.group.tint, words: "gif sticker samolepka", why: s.why(.gifs)) { s.addGif(g) })
            }
            for x in AtHand.shared.shots {
                let icon = x.kind == .sound ? "waveform" : x.kind == .photo ? "photo" : "film"
                out.append(Found(id: "own.\(x.file)", title: x.name, place: AtHand.Folder.mine.name, icon: symbol(icon), tint: Ink.soft, words: "my things moje veci logo") { s.put([x], at: s.stage.time, how: .insert) })
            }
            let cut = s.joint, some = s.cutsInPart, no = some?.isEmpty == true ? L("There is no cut in the marked part", "V označeném úseku žádný střih není") : cut == nil ? L("Needs two clips", "Potřebuje dva klipy") : nil
            for c in CutTransition.groups.flatMap(\.1) {
                out.append(Found(id: "cut.\(c.key)", title: c.name, note: some != nil ? L("On all cuts in the marked part", "Na všechny střihy v označeném úseku") : cut == nil ? "" : s.pickedCut != nil ? L("On the picked cut", "Na vybraný střih") : L("On the cut nearest the playhead", "Na střih nejblíž playheadu"), place: Tool.transition.name, icon: symbol(Tool.transition.icon), tint: ToolGroup.look.tint, words: "prechod transition",
                                 isOn: some.map { !$0.isEmpty && $0.allSatisfy { $0.cut?.key == c.key } } ?? (cut?.cut?.key == c.key), why: no) { s.transition(c) })
            }
            let mine = MyFilterStore.load().map { ($0.id, $0.name) } + LUTLibrary.files().map { (FilterLibrary.lutID($0), LUTLibrary.title($0)) }
            for (id, name) in mine + (FilterLibrary.builtIn + FilterLibrary.log).map({ ($0.id, loc($0.name)) }) {
                out.append(Found(id: "look.\(id)", title: name, place: Tool.filters.name, icon: symbol(Tool.filters.icon), tint: ToolGroup.look.tint, words: "filtr filter look lut", isOn: !looks.isEmpty && looks.allSatisfy { $0.filter?.id == id }, why: none) { s.look(id) })
            }
        }
        let shown = Set(Tool.allCases.compactMap(\.act))
        for a in Act.allCases where a != .find && (s == nil || !shown.contains(a)) && (s != nil || a.isPossible) {
            out.append(Found(id: "act.\(a.rawValue)", title: a.titleNow, place: a.part.name, icon: symbol(a.icon), tint: Ink.soft, words: a.words + " " + Tongue.other { a.title }, key: a.keyName, isOn: a.isOn, why: a.isPossible ? nil : a.missing) { a.run() })
        }
        return out
    }
}

extension Session {
    /// What a tool would work on, in words.
    var aimName: String? {
        switch kind {
        case .stack: return pickedStacks.count == 1 ? L("Stack", "Skupina") : pickedWords?.title
        case .clips, .layers:
            if picked.count > 1 { return Tongue.count(picked.count, ("clip", "clips"), ("klip", "klipy", "klipů")) }
            return pickedClips.first.map { Files.name($0.mediaFile) } ?? p.overlays.first { picked.contains($0.id) }?.kind.mediaFile.map { Files.name($0) }
        case .text: return loc("Text")
        case .mixed: return pickedWords?.title
        case .words: return L("Caption", "Titulek")
        case .sounds: return p.audio.first { picked.contains($0.id) }?.name
        case .none where part != nil: return L("the marked part, \(part!.long.length)", "označený úsek, \(part!.long.length)")
        case .none: return p.clip(seenAt: stage.time).map { L("\(Files.name($0.clip.mediaFile)), under the playhead", "\(Files.name($0.clip.mediaFile)), pod playheadem") }
        }
    }

    /// Tools of the whole video, there when nothing is selected.
    private static let whole: Set<Tool> = [.shape, .layer, .nameTag, .gifs, .back, .addSound, .library, .voice, .tempo, .mix]
    /// Tools that work at the playhead, or inside one clip.
    private static let oneClip: Set<Tool> = [.freeze, .crop, .keyframes, .split]
    /// The clips a tool of clips takes while nothing is selected: those in the marked part, or the one that is seen under
    /// the playhead.
    private func reached(_ t: Tool) -> [Clip] {
        guard kind == .none else { return [] }
        if let r = coat, !Self.oneClip.contains(t) { return pictures(in: r) }
        return p.clip(seenAt: stage.time).map { [$0.clip] } ?? []
    }

    /// A tool from a menu or from Find. The bar only has those for what is selected; here the clip under the playhead is
    /// taken when nothing is, and a tool of the whole video lets go of what is.
    func useAnywhere(_ t: Tool) {
        guard why(t) == nil else { return }
        if t == .slip { return use(t) }   // (a way of dragging, for every clip)
        if t == .adjust, kind == .none, let r = coat { dress(r, Tool.layer.name) { _ in }; return use(t) }
        guard !tools.contains(t), kind == .none || Self.whole.contains(t) else { return use(t) }
        if Self.whole.contains(t) { picked = []; return use(t) }
        if t == .stack || t == .openStack { return use(t) }
        let some = reached(t), r = Self.oneClip.contains(t) ? nil : coat
        if !some.isEmpty { picked = Set(some.map(\.id)) }
        if let r, !some.isEmpty { Desk.shared.say(L("Selected: \(Tongue.count(some.count, ("clip", "clips"), ("", "", ""))) in the marked part, \(r.long.length). This always holds for whole clips.", "Vybráno v označeném úseku (\(r.long.length)): \(Tongue.count(some.count, ("", ""), ("klip", "klipy", "klipů"))). Tohle platí vždycky pro celý klip.")) }
        use(t)
    }
    /// Why the tool can't be used now. nil: it can.
    func why(_ t: Tool) -> String? {
        if t == .stack { return whyNoStack }
        if t == .openStack { return pickedStack == nil && stackAround == nil ? L("Select a Stack", "Vyber skupinu") : nil }
        if t == .unstack { return pickedStacks.isEmpty && stackAround == nil ? L("Select a Stack", "Vyber skupinu") : nil }
        if t == .slip { return p.footage.isEmpty && p.audio.isEmpty ? L("Put a shot on the timeline first", "Nejdřív dej na timeline záběr") : nil }
        if tools.contains(t) || Self.whole.contains(t) {
            if can(t) { return nil }
            return switch t {
            case .transition: L("Needs two clips", "Potřebuje dva klipy")
            case .soundOut: L("It has no sound", "Nemá zvuk")
            case .mix: L("Add a sound first", "Nejdřív přidej zvuk")
            case .voice: L("Put a shot on the timeline first", "Nejdřív dej na timeline záběr")
            default: L("Not for this one", "Na tohle nejde")
            }
        }
        let under = reached(t)
        if t == .adjust, kind == .none, coat != nil { return nil }
        if under.count == 1, let x = p.stack(with: under[0].id), !openStacks.contains(x.id) { return stackTools([x]).contains(t) ? nil : L("Open the Stack first", "Nejdřív otevři skupinu") }
        if !under.isEmpty, clipTools(under).contains(t) { return can(t, under) ? nil : L("Not for this one", "Na tohle nejde") }
        if kind == .stack { return L("Open the Stack first", "Nejdřív otevři skupinu") }
        return switch t {
        case .fill where kind != .none || !under.isEmpty: L("Fills the frame already", "Obraz už vyplňuje")
        case .speed, .freeze, .reverse, .volume, .speech, .audioFX, .silence, .fades, .soundOut, .blur: kind == .clips || !under.isEmpty ? L("Not for a photo", "Na fotku nejde") : L("Select a clip", "Vyber klip")
        case .words, .style: L("Select a text", "Vyber text")
        case .merge: L("Select a caption", "Vyber titulek")
        case .beats: L("Select music", "Vyber hudbu")
        default: L("Select a clip", "Vyber klip")
        }
    }
}

// MARK: - How it looks

struct FinderView: View {
    @Bindable var f: Finder
    @FocusState private var typing: Bool
    private static let row = 42.0

    var body: some View {
        ZStack(alignment: .top) {
            Color.black.opacity(0.18).contentShape(Rectangle()).onTapGesture { Desk.shared.finder = nil }
            VStack(spacing: 0) {
                HStack(spacing: 10) {
                    Image(systemName: "magnifyingglass").font(.system(size: 16, weight: .medium)).foregroundStyle(Ink.soft)
                    TextField("", text: $f.text, prompt: Text(L("What do you want to do?", "Co chceš udělat?")).foregroundStyle(Ink.soft)).textFieldStyle(.plain).font(.system(size: 17)).focused($typing)
                    if let a = f.aim {
                        Text(L("For", "Pro") + " " + a).font(.system(size: 11.5, weight: .medium)).foregroundStyle(Ink.soft).lineLimit(1).truncationMode(.middle).padding(.horizontal, 8).frame(height: 22).frame(maxWidth: 220).fixedSize(horizontal: true, vertical: false)
                            .background(Capsule().fill(Ink.control)).help(L("What it will be used on", "Na co se to použije"))
                    }
                }.padding(.horizontal, 16).frame(height: 52)
                Rectangle().fill(Ink.line).frame(height: 1)
                if f.found.isEmpty {
                    Text(L("Nothing like that here. Try another word, for example crop, music or slow.", "Nic takového tu není. Zkus jiné slovo, třeba oříznout, hudba nebo zpomalit.")).font(.body13).foregroundStyle(Ink.soft)
                        .multilineTextAlignment(.center).padding(24).frame(maxWidth: .infinity)
                } else {
                    ScrollViewReader { r in
                        ScrollView {
                            LazyVStack(alignment: .leading, spacing: 0) {
                                if f.recent > 0 { title(L("Used lately", "Naposledy použité")) }
                                ForEach(Array(f.found.enumerated()), id: \.element.id) { n, x in
                                    if n == f.recent, f.text.isEmpty { title(Desk.shared.session == nil ? L("From here", "Odsud") : L("Tools", "Nástroje")) }
                                    line(x, n)
                                }
                            }.padding(6)
                        }
                        .frame(height: min(430, Double(f.found.count) * Self.row + 12 + (f.text.isEmpty ? f.recent > 0 ? 52 : 26 : 0)))
                        .onChange(of: f.at) { _, n in if f.found.indices.contains(n) { r.scrollTo(f.found[n].id) } }
                    }
                }
                Rectangle().fill(Ink.line).frame(height: 1)
                HStack(spacing: 14) {
                    hint("↑↓", L("choose", "vybrat")); hint("↩", L("use", "použít")); hint("esc", L("close", "zavřít"))
                    Spacer()
                }.padding(.horizontal, 16).frame(height: 32)
            }
            .frame(width: 600)
            .background(RoundedRectangle(cornerRadius: 14).fill(Ink.panel).shadow(color: .black.opacity(0.4), radius: 28, y: 12))
            .overlay(RoundedRectangle(cornerRadius: 14).stroke(Ink.line))
            .clipShape(RoundedRectangle(cornerRadius: 14))
            .onTop("finder")
            .padding(.top, 74)
        }
        .onAppear { typing = true }
        .transition(.opacity)
    }

    private func title(_ t: String) -> some View { Text(t).font(.system(size: 11.5, weight: .semibold)).foregroundStyle(Ink.faint).padding(.horizontal, 10).frame(height: 26, alignment: .bottom).padding(.bottom, 2) }
    private func hint(_ k: String, _ t: String) -> some View { HStack(spacing: 5) { Text(k).font(.system(size: 11.5, weight: .semibold)).foregroundStyle(Ink.soft); Text(t).font(.system(size: 11.5)).foregroundStyle(Ink.faint) } }

    private func line(_ x: Found, _ n: Int) -> some View {
        Button { f.use(n) } label: {
            HStack(spacing: 11) {
                x.icon.foregroundStyle(x.isOn ? Ink.pick : x.tint).frame(width: 24)
                VStack(alignment: .leading, spacing: 1) {
                    HStack(spacing: 6) {
                        Text(x.title).font(.system(size: 13, weight: .medium)).lineLimit(1)
                        if x.isOn { Image(systemName: "checkmark").font(.system(size: 10, weight: .bold)).foregroundStyle(Ink.pick) }
                    }
                    if !x.note.isEmpty { Text(x.note).font(.small).foregroundStyle(Ink.soft).lineLimit(1) }
                }
                Spacer(minLength: 8)
                if let w = x.why { Text(w).font(.small).foregroundStyle(Ink.soft).padding(.horizontal, 7).frame(height: 19).background(Capsule().fill(Ink.control)) }
                else if !x.key.isEmpty { Text(x.key).font(.system(size: 11.5, weight: .medium)).foregroundStyle(Ink.soft) }
                if !x.place.isEmpty { Text(x.place).font(.small).foregroundStyle(Ink.faint).lineLimit(1).frame(minWidth: 70, alignment: .trailing) }
            }
            .padding(.horizontal, 10).frame(height: Self.row).opacity(x.why == nil ? 1 : 0.5)
            .background(RoundedRectangle(cornerRadius: 8).fill(n == f.at ? Ink.control : .clear))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain).id(x.id).accessibilityLabel(x.title).accessibilityAddTraits(n == f.at ? .isSelected : [])
    }
}
