import AppKit
import CoreImage
import SwiftUI
@testable import Bombocut

/// Caption styles: the person's own and those that came with the app.
@MainActor @Observable
final class Styles {
    static let shared = Styles()
    private(set) var own: [CaptionTemplate] = MoreStyles.own()
    var all: [CaptionTemplate] { own + MoreStyles.starters.filter { s in !own.contains { $0.id == s.id } } }
    func named(_ id: UUID?) -> CaptionTemplate? { id.flatMap { i in all.first { $0.id == i } } }

    /// The style used last: a new video starts with it.
    static var last: CaptionTemplate {
        shared.named(UserDefaults.standard.string(forKey: "macStyle").flatMap(UUID.init)) ?? CaptionTemplate.builtIns[0]
    }
    static func use(_ t: CaptionTemplate) { UserDefaults.standard.set(t.id.uuidString, forKey: "macStyle") }

    func reload() { own = MoreStyles.own() }

    @discardableResult
    func add(_ name: String, _ style: CaptionStyle) -> CaptionTemplate {
        let t = CaptionTemplate(name: free(name), style: style)
        write { $0.append(t) }
        return t
    }
    func update(_ id: UUID, _ change: (inout CaptionTemplate) -> Void) { write { l in if let k = l.firstIndex(where: { $0.id == id }) { change(&l[k]) } } }
    func remove(_ id: UUID) {
        // a starting one that was changed goes back to how it came
        write { l in
            if let k = l.firstIndex(where: { $0.id == id }) { if let was = MoreStyles.starters.first(where: { $0.id == id }) { l[k] = was } else { l.remove(at: k) } }
        }
    }
    private func write(_ body: (inout [CaptionTemplate]) -> Void) {
        var l = TemplateStore.load()
        body(&l)
        TemplateStore.save(l)
        reload()
    }
    func free(_ name: String) -> String {
        let n = name.trimmingCharacters(in: .whitespacesAndNewlines), base = n.isEmpty ? L("My style", "Můj styl") : n, have = Set(own.map(\.name))
        return have.contains(base) ? (2...).lazy.map { "\(base) \($0)" }.first { !have.contains($0) }! : base
    }
}

/// Small pictures of a style, drawn by the same code as the video, so nothing on them lies.
enum StyleShot {
    private static let ctx = CIContext(options: [.cacheIntermediates: false])
    nonisolated(unsafe) private static let cache = { let c = NSCache<NSString, CGImage>(); c.totalCostLimit = 160 << 20; return c }()

    /// `at`: seconds in a line that lasts 2 s. `size` in pixels.
    static func image(_ style: CaptionStyle, _ words: [String], at t: Double = 1.6, size: CGSize, letters: CGFloat = 0.24) -> CGImage? {
        let key = "\(style.hashValue)|\(words)|\(t)|\(size)|\(letters)" as NSString
        if let i = cache.object(forKey: key) { return i }
        var s = style
        (s.x, s.y, s.rotation, s.lines, s.maxChars) = (0, 0.5, 0, 1, 60)
        // letters big enough to read, the same for all styles, narrower for a wide font
        var font = size.height * letters
        let text = s.caps ? words.joined(separator: " ").uppercased() : words.joined(separator: " ")
        let wide = (text as NSString).size(withAttributes: [.font: CaptionRenderer.uiFont(s, size: font)]).width * (1 + s.tracking)
        if s.stacked != true, wide > size.width * 0.84 { font *= size.width * 0.84 / wide }
        // a big word above and under a small one
        if s.stacked == true { font = min(size.height * 0.2, size.width * 0.5 / CGFloat(max(4, words.map(\.count).max() ?? 4))) }
        let side = max(size.width * 1.02, font / CGFloat(max(0.01, s.size)))
        s.size = Double(font / side)
        let each = 1.2 / Double(max(1, words.count))
        let said = words.enumerated().map { CaptionWord(text: $1, start: Double($0) * each, end: Double($0 + 1) * each, big: $0 == words.count - 1 ? true : nil) }
        let caps = Captions(language: "", words: said, cues: [CaptionCue(start: 0, end: 2, text: words.joined(separator: " "), words: said)], style: s)
        guard let o = CaptionRenderer.shared.overlay(caps, at: t, canvas: CGSize(width: side, height: side)) else { return nil }
        let r = CGRect(x: (side - size.width) / 2, y: (side - size.height) / 2, width: size.width, height: size.height)
        guard let i = ctx.createCGImage(o, from: r) else { return nil }
        cache.setObject(i, forKey: key, cost: i.bytesPerRow * i.height)
        return i
    }
}

/// One style in a gallery. Under the mouse it moves.
struct StyleTile: View {
    let template: CaptionTemplate, words: [String]
    var picture: CGImage?
    var picked = false
    var height: CGFloat = 88
    /// How big the letters are, a part of the height.
    var letters: CGFloat = 0.24
    @State private var from: Date?
    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            GeometryReader { g in
                ZStack {
                    if let picture { Image(decorative: picture, scale: 1).resizable().aspectRatio(contentMode: .fill).frame(width: g.size.width, height: g.size.height).clipped().overlay(Color.black.opacity(0.28)) } else {
                        LinearGradient(colors: [Color(white: 0.42), Color(white: 0.2)], startPoint: .topLeading, endPoint: .bottomTrailing)
                    }
                    let px = CGSize(width: (g.size.width * 2).rounded(), height: (g.size.height * 2).rounded())
                    if let from {
                        SwiftUI.TimelineView(.animation(minimumInterval: 1.0 / 30)) { t in
                            let at = (t.date.timeIntervalSince(from) * 30).rounded() / 30
                            if let i = StyleShot.image(template.style, words, at: at.truncatingRemainder(dividingBy: 2.1), size: px, letters: letters) { Image(decorative: i, scale: 2) }
                        }
                    } else if px.width > 4, let i = StyleShot.image(template.style, words, size: px, letters: letters) { Image(decorative: i, scale: 2) }
                }.frame(width: g.size.width, height: g.size.height)
            }
            .frame(height: height).clipShape(RoundedRectangle(cornerRadius: 9))
            .overlay(RoundedRectangle(cornerRadius: 9).stroke(picked ? Ink.pick : Ink.line, lineWidth: picked ? 2 : 1))
            Text(template.name).font(.system(size: 12, weight: picked ? .semibold : .regular)).foregroundStyle(picked ? Ink.text : Ink.soft).lineLimit(1)
        }
        .contentShape(Rectangle())
        .onHover { from = $0 ? Date() : nil }
        .accessibilityElement(children: .ignore).accessibilityLabel(template.name).accessibilityAddTraits(picked ? [.isButton, .isSelected] : .isButton)
    }
    static func sample(_ c: Captions?) -> [String] {
        if let q = c?.cues.first(where: { $0.words.count >= 2 && $0.text.count < 40 }) { return Array(q.words.prefix(3).map(\.text)) }
        return Tongue.czech ? ["že", "to", "celý"] : ["this", "is", "it"]
    }
}

extension MoreStyles.Mood {
    var title: String { switch self { case .loud: L("Loud, for reels", "Výrazné, na reels"); case .calm: L("Calm", "Klidné"); case .film: L("Film", "Filmové"); case .playful: L("Playful", "Hravé") } }
}

/// The gallery on the right: a click puts the style on all captions, the mouse over it shows it in the video.
struct StylesPanel: View {
    let s: Session
    @State private var picture: CGImage?
    @State private var editing = false
    private let styles = Styles.shared

    var body: some View {
        if editing, let c = s.captions {
            StyleEditor(style: c.style, template: styles.named(c.templateID), live: { n in s.preview(still: true) { p in p.captionTracks[index].keepingIDs { $0.setStyle(n) } } }, done: { keep() },
                        save: { save($0) }, update: { t in styles.update(t.id) { $0.style = c.style }; Desk.shared.say(L("Style \(t.name) is saved.", "Styl \(t.name) je uložený.")) }, close: { editing = false }, moved: { playLine() },
                        behind: { v in s.change(L("Captions behind the person", "Titulky za postavou"), still: true) { [k = index] in $0.wordsBehind(k, v) } })
        } else {
            VStack(alignment: .leading, spacing: 6) {
                    HStack {
                        VStack(alignment: .leading, spacing: 1) {
                            Text(L("Caption style", "Styl titulků")).font(.head)
                            if let c = s.captions { Text(styles.named(c.templateID)?.name ?? L("Your own changes", "Tvoje vlastní úprava")).font(.small).foregroundStyle(Ink.soft) }
                            if s.captions != nil, s.part != nil { Text(L("A style is for all captions, also outside the marked part.", "Styl platí pro všechny titulky, i mimo označený úsek.")).font(.small).foregroundStyle(Ink.soft).fixedSize(horizontal: false, vertical: true) }
                        }
                        Spacer()
                        Button(L("Edit", "Upravit")) { s.dropPreview(); editing = true }.buttonStyle(Plain()).disabled(s.captions == nil)
                    }.padding(.bottom, 4)
                    if let c = s.captions {
                        quick(L("Size", "Velikost"), c.style, \.size, 0.02...0.2, 1000, "")
                        quick(L("Up and down", "Nahoru a dolů"), c.style, \.y, 0.05...0.95, 100, "%")
                    }
            }.padding(.horizontal, 14).padding(.top, 14).padding(.bottom, 10).overlay(alignment: .bottom) { Rectangle().fill(Ink.line).frame(height: 1) }
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    if !styles.own.isEmpty { group(L("My styles", "Moje styly"), styles.own) }
                    ForEach(MoreStyles.Mood.allCases, id: \.self) { m in
                        group(m.title, MoreStyles.starters.filter { t in MoreStyles.mood(t) == m && !styles.own.contains { $0.id == t.id } })
                    }
                }.padding(14)
            }
            .task(id: s.stage.building) { // (the shot itself: the picture of the video has the captions of today in it)
                let t = s.captions?.cues.first.map { ($0.start + $0.end) / 2 } ?? s.stage.time
                guard !s.stage.building, let x = s.p.clip(seenAt: t) ?? s.p.footage.first else { return }
                let c = x.clip, at = min(max(c.inPoint, c.retime.source(atLocal: t - (s.p.clipStart(c.id) ?? 0))), c.outPoint)
                if let i = await LookShot.raw(c.mediaFile, at) { picture = LookShot.make(i) }
            }
            .onHover { if !$0 { s.dropPreview() } }
        }
    }
    /// What people change most, without opening the whole editor of the style.
    private func quick(_ title: String, _ now: CaptionStyle, _ k: WritableKeyPath<CaptionStyle, Double>, _ range: ClosedRange<Double>, _ times: Double, _ unit: String) -> some View {
        Dial(title: title, value: now[keyPath: k], range: range, times: times, unit: unit, live: { v in s.preview(still: true) { p in p.captionTracks[index].keepingIDs { var n = $0.style; n[keyPath: k] = v; $0.setStyle(n) } } }, done: { keep() })
    }
    /// The line under the playhead (or the first one) once, so the movement is seen in the video.
    private func playLine() {
        guard let c = s.captions, let q = c.cue(at: s.stage.time) ?? c.cues.first(where: { $0.start >= s.stage.time }) ?? c.cues.first else { return }
        let back = min(q.end - 0.02, (q.start + q.end) / 2)
        s.playOnce(max(0, q.start - 0.05), q.end, back: back)
    }
    private var index: Int { min(s.track, max(0, s.p.captionTracks.count - 1)) }
    private func group(_ title: String, _ list: [CaptionTemplate]) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title).font(.system(size: 12, weight: .medium)).foregroundStyle(Ink.faint)
            LazyVGrid(columns: [GridItem(.flexible(), spacing: 10), GridItem(.flexible())], spacing: 12) {
                ForEach(list) { t in
                    Button { use(t) } label: { StyleTile(template: t, words: StyleTile.sample(s.captions), picture: picture, picked: s.captions?.templateID == t.id) }.buttonStyle(.plain)
                        .onHover { on in on ? show(t) : s.dropPreview() }
                        .contextMenu {
                            if styles.own.contains(where: { $0.id == t.id }) {
                                if let c = s.captions { Button(L("Update to match these captions", "Přepsat podle titulků tady")) { styles.update(t.id) { $0.style = c.style } } }
                                Button(MoreStyles.starters.contains { $0.id == t.id } ? L("Reset to the original", "Vrátit na původní") : L("Delete the style", "Smazat styl")) { styles.remove(t.id) }
                            }
                        }
                }
            }
        }
    }
    private func show(_ t: CaptionTemplate) {
        guard s.captions != nil, !s.stage.playing else { return }
        let tall = s.p.canvas.aspect < 1
        s.preview(still: true) { p in p.captionTracks[index].keepingIDs { $0.dress(t, tall: tall) } }
    }
    private func use(_ t: CaptionTemplate) {
        Styles.use(t)
        guard s.captions != nil else { return }
        let tall = s.p.canvas.aspect < 1
        s.words(L("Style \(t.name)", "Styl \(t.name)")) { $0.dress(t, tall: tall) }
    }
    private func keep() {
        s.keepPreview(L("Caption style", "Styl titulků"), still: true)
    }
    private func save(_ name: String) {
        guard let c = s.captions else { return }
        let t = styles.add(name, c.style)
        Styles.use(t)
        s.words(L("Save the style", "Uložit styl")) { $0.templateID = t.id }
        Desk.shared.say(L("Style \(t.name) is in My styles.", "Styl \(t.name) je v Moje styly."))
    }
}

/// Everything a style is made of. The video (or the big sample) shows it while a slider moves.
struct StyleEditor: View {
    let style: CaptionStyle
    var template: CaptionTemplate?
    /// A text over the video has no spoken words and no lines to cut.
    var text = false
    let live: (CaptionStyle) -> Void
    let done: () -> Void
    var save: ((String) -> Void)?
    var update: ((CaptionTemplate) -> Void)?
    var close: (() -> Void)?
    /// A movement was picked: the video shows it once.
    var moved: (() -> Void)?
    /// Behind the person in the shot: it changes the clips too, so it isn't only a part of the style.
    var behind: ((Bool) -> Void)?
    @State private var fonts = false
    @State private var fonts2 = false
    @State private var naming = false
    @State private var name = ""

    private func set(_ change: (inout CaptionStyle) -> Void) { var n = style; change(&n); live(n); done() }
    private func dial(_ t: String, _ k: WritableKeyPath<CaptionStyle, Double>, _ r: ClosedRange<Double>, zero: Double? = nil, times: Double = 100, unit: String = "%", digits: Int = 0) -> some View {
        Dial(title: t, value: style[keyPath: k], range: r, zero: zero, times: times, unit: unit, digits: digits, live: { v in var n = style; n[keyPath: k] = v; live(n) }, done: done)
    }
    private func color(_ t: String, _ get: (CaptionStyle) -> RGBA, _ put: @escaping (inout CaptionStyle, RGBA) -> Void) -> some View {
        ColorRow(title: t, color: get(style), live: { c in var n = style; put(&n, c); live(n) }, done: done)
    }

    var body: some View {
        VStack(spacing: 0) {
            if close != nil || save != nil {
                HStack(spacing: 6) {
                    if let close { Button { close() } label: { Label(L("Styles", "Styly"), systemImage: "chevron.left") }.buttonStyle(Plain(bare: true)) }
                    Spacer()
                    if let update, let template, Styles.shared.own.contains(where: { $0.id == template.id }), template.style != style { Button(L("Update \(template.name)", "Přepsat \(template.name)")) { update(template) }.buttonStyle(Plain()) }
                    if save != nil { Button(L("Save as my style…", "Uložit jako můj…")) { name = Styles.shared.free(L("My style", "Můj styl")); naming = true }.buttonStyle(Main())
                        .popover(isPresented: $naming, arrowEdge: .bottom) {
                            VStack(alignment: .leading, spacing: 10) {
                                Text(L("Name of the style", "Jméno stylu")).font(.head)
                                TextField("", text: $name).textFieldStyle(.roundedBorder).frame(width: 220).onSubmit { naming = false; save?(name) }
                                HStack { Spacer(); Button(L("Save", "Uložit")) { naming = false; save?(name) }.buttonStyle(Main()) }
                            }.padding(16)
                        }
                    }
                }.padding(.horizontal, 10).frame(height: 48).overlay(alignment: .bottom) { Rectangle().fill(Ink.line).frame(height: 1) }
            }
            ScrollView {
                VStack(spacing: 0) {
                    letters
                    colors
                    shade
                    frame
                    if !text { motion }
                    if !text { lines }
                }.padding(.bottom, 20)
            }
        }
    }

    private var letters: some View {
        Fold(title: L("Font", "Písmo")) {
            let now = FontCatalog.lookup(style.fontName, weight: style.fontWeight)
            HStack(spacing: 8) {
                Button { fonts = true } label: {
                    HStack { Text(now?.family.title ?? L("System", "Systémové")); Spacer(); Image(systemName: "chevron.up.chevron.down").font(.system(size: 9)) }
                }.buttonStyle(Plain()).popover(isPresented: $fonts, arrowEdge: .leading) { FontList(picked: now?.family.id) { f in set { s in let r = f.resolve(weight: f.defaultWeight, italic: false); s.fontName = r.face.ps; s.fontWeight = r.weight } } }
                if let now, now.family.hasItalic {
                    Button { set { s in let r = now.family.resolve(weight: now.weight, italic: !now.italic); s.fontName = r.face.ps; s.fontWeight = r.weight } } label: { Image(systemName: "italic") }.buttonStyle(Plain(on: now.italic)).help(L("Italic", "Kurzíva")).accessibilityLabel(L("Italic", "Kurzíva"))
                }
                Button("AA") { set { $0.caps.toggle() } }.buttonStyle(Plain(on: style.caps)).help(L("Capitals", "Verzálky")).accessibilityLabel(L("Capitals", "Verzálky"))
            }
            if let now {
                let w = now.family.weights(italic: now.italic)
                if w.count > 1 {
                    Dial(title: L("Weight", "Tučnost"), value: now.weight, range: w.first!...w.last!, times: 1, live: { v in
                        var n = style
                        let near = w.min { abs($0 - v) < abs($1 - v) } ?? v, r = now.family.resolve(weight: near, italic: now.italic)
                        n.fontName = r.face.ps
                        n.fontWeight = r.weight
                        live(n)
                    }, done: done)
                }
            }
            dial(L("Size", "Velikost"), \.size, text ? 0.02...0.4 : 0.02...0.28, times: 1000, unit: "")
            dial(L("Spacing", "Mezery"), \.tracking, -0.2...1, zero: 0)
            dial(L("Line height", "Řádkování"), \.lineSpacing, 0.2...4, zero: 1)
            if !text { second }
        }
    }
    /// The longest word of each caption in another font.
    @ViewBuilder private var second: some View {
        SwitchRow(title: L("Two fonts", "Dvě písma"), on: style.mixFontName != nil, note: L("The longest word of each caption in another one.", "Nejdelší slovo každého titulku jiným písmem.")) { v in
            set { s in (s.mixFontName, s.mixFontWeight) = v ? Self.mixed : (nil, nil) }
        }
        if let mix = style.mixFontName {
            let now = FontCatalog.lookup(mix, weight: style.mixFontWeight)
            HStack(spacing: 8) {
                Button { fonts2 = true } label: {
                    HStack { Text(now?.family.title ?? mix); Spacer(); Image(systemName: "chevron.up.chevron.down").font(.system(size: 9)) }
                }.buttonStyle(Plain()).accessibilityLabel(L("The other font", "Druhé písmo")).popover(isPresented: $fonts2, arrowEdge: .leading) { FontList(picked: now?.family.id) { f in set { s in let r = f.resolve(weight: f.defaultWeight, italic: false); (s.mixFontName, s.mixFontWeight) = (r.face.ps, r.weight) } } }
                if let now, now.family.hasItalic {
                    Button { set { s in let r = now.family.resolve(weight: now.weight, italic: !now.italic); (s.mixFontName, s.mixFontWeight) = (r.face.ps, r.weight) } } label: { Image(systemName: "italic") }.buttonStyle(Plain(on: now.italic)).help(L("Italic", "Kurzíva")).accessibilityLabel(L("Italic", "Kurzíva"))
                }
            }
            if let now {
                let w = now.family.weights(italic: now.italic)
                if w.count > 1 {
                    Dial(title: L("Weight", "Tučnost"), value: now.weight, range: w.first!...w.last!, times: 1, live: { v in
                        var n = style
                        let r = now.family.resolve(weight: w.min { abs($0 - v) < abs($1 - v) } ?? v, italic: now.italic)
                        (n.mixFontName, n.mixFontWeight) = (r.face.ps, r.weight)
                        live(n)
                    }, done: done)
                }
            }
        }
    }
    private static let mixed: (String?, Double?) = {
        let m = CaptionTemplate.builtIns.first { $0.name == "Mixed font" }?.style
        return (m?.mixFontName ?? "InstrumentSerif-Italic", m?.mixFontWeight)
    }()
    private var colors: some View {
        Fold(title: L("Colors", "Barvy")) {
            // (a set of colors without a place for the text's own one would hide it)
            color(L("Text", "Text"), { $0.text }) { $0.text = $1; if $0.wordColors?.contains(nil) == false { $0.wordColors = nil } }
            if !text {
                if style.anim == .highlight || style.wordBox == true { color(L("Spoken word", "Řečené slovo"), { $0.highlight }) { $0.highlight = $1 } }
                SwitchRow(title: L("Box behind the spoken word", "Rámeček za řečeným slovem"), on: style.wordBox == true) { v in set { $0.wordBox = v ? true : nil; if v { $0.anim = .highlight; if $0.boxRadius == nil { $0.boxRadius = 0.25 } } } }
                if style.wordBox == true { SwitchRow(title: L("The box slides to the next word", "Rámeček přejíždí na další slovo"), on: style.wordBoxSlide == true) { v in set { $0.wordBoxSlide = v ? true : nil } } }
                SwitchRow(title: L("Every other word in color", "Každé druhé slovo barevně"), on: style.wordColors != nil) { v in set { $0.wordColors = v ? CaptionStyle.brainrotColors : nil } }
                SwitchRow(title: L("Spoken words in many colors", "Řečená slova různými barvami"), on: style.activeColors != nil) { v in set { $0.activeColors = v ? CaptionStyle.brainrotActive : nil } }
                if let some = style.activeColors { many(some) }
            }
        }
    }
    private func many(_ some: [RGBA]) -> some View {
        VStack(spacing: 0) {
            ForEach(some.indices, id: \.self) { i in
                HStack(spacing: 2) {
                    color(L("Color \(i + 1)", "Barva \(i + 1)"), { $0.activeColors.flatMap { $0.indices.contains(i) ? $0[i] : nil } ?? .white }) { s, c in if s.activeColors?.indices.contains(i) == true { s.activeColors?[i] = c } }
                    if some.count > 1 {
                        Button { set { s in if s.activeColors?.indices.contains(i) == true { s.activeColors?.remove(at: i) } } } label: { Image(systemName: "minus").font(.system(size: 10, weight: .bold)).frame(width: 12) }
                            .buttonStyle(Plain(bare: true)).help(L("Remove the color", "Odebrat barvu")).accessibilityLabel(L("Remove the color", "Odebrat barvu"))
                    }
                }
            }
            if some.count < CaptionStyle.maxActiveColors {
                Button(L("Add a color", "Přidat barvu")) { set { s in
                    let next = (CaptionStyle.brainrotActive + [.pink, .cyan, .red]).first { c in !(s.activeColors ?? []).contains { $0.near(c) } } ?? .white
                    s.activeColors = (s.activeColors ?? []) + [next]
                } }.buttonStyle(Plain()).frame(maxWidth: .infinity, alignment: .leading).padding(.top, 4)
            }
        }
    }
    private var shade: some View {
        Fold(title: L("Outline and shadow", "Obrys a stín")) {
            dial(L("Outline", "Obrys"), \.strokeWidth, 0...2, zero: 0)
            if style.strokeWidth > 0 {
                color(L("Its color", "Barva obrysu"), { $0.stroke }) { $0.stroke = $1 }
                SwitchRow(title: L("Only outside the letters", "Jen vně písmen"), on: style.strokeOutside) { v in set { $0.strokeOutside = v } }
            }
            SwitchRow(title: L("Shadow", "Stín"), on: style.shadow) { v in set { $0.shadow = v } }
            if style.shadow {
                dial(L("Strength", "Síla"), \.shadowOpacity, 0...1)
                dial(L("Blur", "Rozmazání"), \.shadowBlur, 0...1.2)
                dial(L("Distance", "Vzdálenost"), \.shadowDistance, 0...0.6)
                dial(L("Direction", "Směr"), \.shadowAngle, 0...360, zero: 90, times: 1, unit: "°")
                color(L("Its color", "Barva stínu"), { $0.shadowColor ?? .black }) { $0.shadowColor = $1 }
            }
        }
    }
    private var frame: some View {
        Fold(title: L("Box", "Rámeček")) {
            SwitchRow(title: L("Box behind the text", "Rámeček za textem"), on: style.box) { v in set { $0.box = v; if v { $0.boxTight = true } } }
            if style.box {
                color(L("Its color", "Barva"), { $0.boxColor }) { $0.boxColor = $1 }
                dial(L("Opacity", "Krytí"), \.boxOpacity, 0...1)
                Dial(title: L("Corners", "Zaoblení"), value: style.boxRadius ?? 0.2, range: 0...0.5, live: { v in var n = style; n.boxRadius = v; live(n) }, done: done)
            }
            if !text {
                SwitchRow(title: L("Lines above and below", "Linky nad a pod"), on: style.rules != nil) { v in set { $0.rules = v ? .vhsRed : nil } }
                if style.rules != nil { color(L("Their color", "Barva linek"), { $0.rules ?? .vhsRed }) { $0.rules = $1 } }
            }
        }
    }
    private static var moves: [(CaptionAnim, String)] {
        [(.none, L("None", "Žádný")), (.fade, L("Fade", "Prolnutí")), (.pop, L("Pop", "Vyskočí")), (.bounce, L("Bounce", "Poskočí")), (.slide, L("Slide up", "Vyjede")), (.highlight, L("Highlight the word", "Zvýrazní slovo")),
         (.words, L("Word by word", "Slovo po slovu")), (.popWords, L("Words pop in", "Slova vyskakují")), (.popRows, L("Rows pop in", "Řádky vyskakují")), (.wordRise, L("Words rise", "Slova vyjíždějí")), (.typewriter, L("Typewriter", "Psací stroj"))]
    }
    private var motion: some View {
        Fold(title: L("Movement", "Pohyb")) {
            LazyVGrid(columns: [GridItem(.flexible(), spacing: 8), GridItem(.flexible())], spacing: 8) {
                ForEach(Self.moves, id: \.0) { a, n in
                    Button { set { $0.anim = a }; moved?() } label: { StyleTile(template: CaptionTemplate(name: n, style: tile(a)), words: StyleTile.sample(nil), picked: style.anim == a, height: 50, letters: 0.32) }.buttonStyle(.plain)
                }
            }
            SwitchRow(title: L("Old video tape", "Jako z VHS"), on: style.vhs == true, note: L("Color fringes, stripes and a little jitter.", "Barevné okraje, proužky a lehké cukání.")) { v in set { $0.vhs = v ? true : nil } }
        }
    }
    private func tile(_ a: CaptionAnim) -> CaptionStyle { var s = style; s.anim = a; return s }
    private var lines: some View {
        Fold(title: L("Lines and place", "Řádky a místo")) {
            HStack {
                Text(L("Lines", "Řádky")).font(.system(size: 12.5)).foregroundStyle(Ink.soft).frame(width: 84, alignment: .leading)
                Choice(pick: Binding { style.lines } set: { v in set { $0.lines = v } }, all: [(1, "1"), (2, "2"), (3, "3")])
                Spacer()
            }.frame(height: 30)
            Dial(title: L("Line length", "Znaků na řádek"), value: Double(style.maxChars), range: 8...50, times: 1, live: { v in var n = style; n.maxChars = Int(v.rounded()); live(n) }, done: done)
            dial(L("Up and down", "Nahoru a dolů"), \.y, 0.05...0.95)
            dial(L("Sideways", "Do strany"), \.x, -0.4...0.4, zero: 0)
            SwitchRow(title: L("Commas and full stops", "Čárky a tečky"), on: style.punctuation) { v in set { $0.punctuation = v }; CaptionPrefs.remember(punctuation: v) }
            SwitchRow(title: L("Natural line breaks", "Přirozené konce řádků"), on: style.naturalBreaks, note: L("Lines end where sentences and phrases do.", "Řádky končí tam, kde věty a jejich části.")) { v in set { $0.naturalBreaks = v }; CaptionPrefs.remember(natural: v) }
            SwitchRow(title: L("Big and small words", "Velká a malá slova"), on: style.stacked == true, note: L("Key words big on rows of their own. Click a word in the text to change it.", "Důležitá slova velká na vlastním řádku. Změníš je kliknutím na slovo v textu.")) { v in set { $0.stacked = v ? true : nil } }
            if let behind { SwitchRow(title: L("Behind the person", "Za postavou"), on: style.behindSubject, note: L("The person in the shot covers the captions.", "Člověk v záběru titulky zakryje.")) { behind($0) } }
        }
    }
}

/// All fonts, each written in itself.
struct FontList: View {
    let picked: String?
    let use: (FontFamily) -> Void
    @State private var find = ""
    @State private var love = false
    @AppStorage(FontPicking.likedKey) private var likedRaw = ""
    /// Families somebody likes, the same list as on the iPhone (older likes there were single files).
    private var liked: [String] {
        likedRaw.split(separator: ",").map(String.init).reduce(into: []) { out, k in
            let id = FontCatalog.families.contains { $0.id == k } ? k : FontCatalog.lookup(k, weight: nil)?.family.id ?? k
            if !out.contains(id) { out.append(id) }
        }
    }
    private func flip(_ id: String) { likedRaw = LibraryShelf.toggling(id, in: liked).joined(separator: ",") }
    var body: some View {
        let liked = liked, all = FontCatalog.families.filter { (find.isEmpty || $0.title.localizedCaseInsensitiveContains(find)) && (!love || liked.contains($0.id)) }
        VStack(spacing: 0) {
            HStack { Image(systemName: "magnifyingglass").foregroundStyle(Ink.faint); TextField(L("Find a font", "Najít písmo"), text: $find).textFieldStyle(.plain)
                Button { love.toggle() } label: { Image(systemName: love ? "heart.fill" : "heart").font(.system(size: 12)).foregroundStyle(love ? Ink.pick : Ink.soft) }.buttonStyle(Plain(bare: true)).help(L("Only the ones you like", "Jen oblíbená")).accessibilityLabel(L("Only the ones you like", "Jen oblíbená")).accessibilityAddTraits(love ? .isSelected : [])
            }.padding(.leading, 10).padding(.vertical, 6).padding(.trailing, 4)
            if love, all.isEmpty { Text(L("Nothing here yet. The heart on a font puts it here.", "Zatím nic. Srdíčko u písma ho sem dá.")).font(.small).foregroundStyle(Ink.soft).padding(12) }
            ScrollViewReader { r in
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 0) {
                        ForEach(all) { f in
                            let face = f.resolve(weight: f.defaultWeight, italic: false)
                            Button { use(f) } label: {
                                HStack {
                                    Text(f.title).font(FontCatalog.font(face.face.ps, weight: face.weight, size: 19).map { Font($0 as CTFont) } ?? .system(size: 19)).lineLimit(1)
                                    Spacer()
                                    if f.id == picked { Image(systemName: "checkmark").foregroundStyle(Ink.pick) }
                                }.padding(.leading, 12).padding(.trailing, 34).frame(height: 36).contentShape(Rectangle())
                            }.buttonStyle(.plain).id(f.id).modifier(FontHeart(on: liked.contains(f.id), name: f.title) { flip(f.id) })
                        }
                    }
                }.onAppear { if let picked { r.scrollTo(picked, anchor: .center) } }
            }
            Divider()
            Button(L("Add a font from a file…", "Přidat písmo ze souboru…")) {
                let o = NSOpenPanel()
                o.allowedContentTypes = [.font]
                o.allowsMultipleSelection = true
                if o.runModal() == .OK { _ = FontLibrary.shared.add(o.urls) }
            }.buttonStyle(Plain(bare: true)).padding(8)
        }.frame(width: 270, height: 420)
    }
}

/// A heart at the end of a font's row: always there on what is liked, otherwise under the mouse.
private struct FontHeart: ViewModifier {
    let on: Bool, name: String, flip: () -> Void
    @State private var over = false
    func body(content: Content) -> some View {
        content.background(over ? Ink.control : .clear).overlay(alignment: .trailing) {
            if on || over { Button(action: flip) { Image(systemName: on ? "heart.fill" : "heart").font(.system(size: 11)).foregroundStyle(on ? Ink.pick : Ink.soft).frame(width: 30, height: 34).contentShape(Rectangle()) }.buttonStyle(.plain).accessibilityLabel((on ? L("Take out of Favorites", "Vyndat z Oblíbených") : L("Add to Favorites", "Přidat do Oblíbených")) + " " + name) }
        }.mouseOver { over = $0 }
    }
}

// MARK: The gallery on the home screen

/// All styles at once, big enough to choose from, and a place to make one's own without opening a video.
struct StylesHome: View {
    @State private var pick: UUID?
    @State private var draft: CaptionStyle?
    @State private var naming = false
    @State private var name = ""
    private let styles = Styles.shared
    private var one: CaptionTemplate? { styles.named(pick) }
    private var isMine: Bool { styles.own.contains { $0.id == pick } }

    var body: some View {
        HStack(spacing: 0) {
            ScrollView {
                VStack(alignment: .leading, spacing: 26) {
                    HStack(alignment: .firstTextBaseline) {
                        VStack(alignment: .leading, spacing: 4) {
                            Text(L("Caption styles", "Styly titulků")).font(.system(size: 26, weight: .bold))
                            Text(L("They're in every project. The one with the star is used for new videos.", "Máš je v každém projektu. Ten s hvězdičkou dostanou nová videa.")).font(.body13).foregroundStyle(Ink.soft)
                        }
                        Spacer()
                        Button { make(from: one ?? Styles.last) } label: { Label(L("New style", "Nový styl"), systemImage: "plus") }.buttonStyle(Main())
                    }
                    group(L("My styles", "Moje styly"), styles.own)
                    ForEach(MoreStyles.Mood.allCases, id: \.self) { m in group(m.title, MoreStyles.starters.filter { t in MoreStyles.mood(t) == m && !styles.own.contains { $0.id == t.id } }) }
                }.padding(.horizontal, 60).padding(.vertical, 26)
            }
            if let t = one {
                Rectangle().fill(Ink.line).frame(width: 1)
                side(t).frame(width: 380).background(Ink.panel, ignoresSafeAreaEdges: [])
            }
        }
        .id(star)
    }
    @State private var star = 0

    @ViewBuilder private func group(_ title: String, _ list: [CaptionTemplate]) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(title).font(.head)
            if list.isEmpty {
                Text(L("Nothing here yet. Pick a style below and make it yours.", "Zatím nic. Vyber styl níž a uprav si ho podle sebe.")).font(.body13).foregroundStyle(Ink.soft)
            } else {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 170, maximum: 240), spacing: 16)], alignment: .leading, spacing: 18) {
                    ForEach(list) { t in
                        Button { pick = t.id; draft = nil } label: { StyleTile(template: t, words: StyleTile.sample(nil), picked: pick == t.id, height: 112) }.buttonStyle(.plain)
                            .overlay(alignment: .topTrailing) { if Styles.last.id == t.id { Image(systemName: "star.fill").font(.system(size: 11)).foregroundStyle(Ink.lime).padding(8).allowsHitTesting(false) } }
                    }
                }
            }
        }
    }

    private func side(_ t: CaptionTemplate) -> some View {
        VStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 10) {
                Sample(style: draft ?? t.style).frame(height: 190).clipShape(RoundedRectangle(cornerRadius: 10))
                HStack {
                    if naming { TextField("", text: $name).textFieldStyle(.roundedBorder).onSubmit { styles.update(t.id) { $0.name = styles.free(name) }; naming = false }.onExitCommand { naming = false } } else { Text(t.name).font(.head) }
                    Spacer()
                    Button { Styles.use(t); star += 1 } label: { Image(systemName: Styles.last.id == t.id ? "star.fill" : "star") }.buttonStyle(Plain(on: Styles.last.id == t.id)).help(L("Use for new videos", "Používat pro nová videa")).accessibilityLabel(L("Use for new videos", "Používat pro nová videa"))
                    if isMine {
                        Menu {
                            Button(L("Rename", "Přejmenovat")) { name = t.name; naming = true }
                            Button(L("Duplicate", "Duplikovat")) { make(from: t) }
                            Divider()
                            Button(L("Delete the style", "Smazat styl")) { styles.remove(t.id); pick = nil }
                        } label: { Image(systemName: "ellipsis") }.menuStyle(.button).menuIndicator(.hidden).buttonStyle(Plain()).fixedSize().accessibilityLabel(L("More", "Další"))
                    }
                    Button { pick = nil } label: { Image(systemName: "xmark") }.buttonStyle(Plain(bare: true)).accessibilityLabel(L("Close", "Zavřít"))
                }
            }.padding(14).overlay(alignment: .bottom) { Rectangle().fill(Ink.line).frame(height: 1) }
            if isMine {
                StyleEditor(style: draft ?? t.style, template: t, live: { draft = $0 }, done: { if let d = draft { styles.update(t.id) { $0.style = d }; draft = nil } })
            } else {
                VStack(alignment: .leading, spacing: 12) {
                    Text(L("This one came with Bombocut. Make a copy and change anything.", "Tenhle přišel s Bombocutem. Udělej si kopii a změň, co chceš.")).font(.body13).foregroundStyle(Ink.soft).fixedSize(horizontal: false, vertical: true)
                    Button(L("Make it mine", "Upravit podle sebe")) { make(from: t) }.buttonStyle(Main(big: true, wide: true))
                    Spacer()
                }.padding(16)
            }
        }
    }
    private func make(from t: CaptionTemplate) {
        let n = styles.add(isMine || styles.own.contains { $0.name == t.name } ? t.name : L("My \(t.name)", "Můj \(t.name)"), t.style)
        pick = n.id
        draft = nil
    }
}

/// A style big, moving as it will in a video.
private struct Sample: View {
    let style: CaptionStyle
    private var words: [String] { Tongue.czech ? ["takhle", "to", "bude"] : ["how", "it", "looks"] }
    var body: some View {
        GeometryReader { g in
            ZStack {
                LinearGradient(colors: [Color(red: 0.55, green: 0.5, blue: 0.47), Color(red: 0.22, green: 0.22, blue: 0.27)], startPoint: .topLeading, endPoint: .bottomTrailing)
                SwiftUI.TimelineView(.animation(minimumInterval: 1.0 / 30)) { t in
                    let at = ((t.date.timeIntervalSinceReferenceDate * 30).rounded() / 30).truncatingRemainder(dividingBy: 2.4)
                    if let i = StyleShot.image(style, words, at: at, size: CGSize(width: g.size.width * 2, height: g.size.height * 2), letters: 0.2) { Image(decorative: i, scale: 2) }
                }
            }
        }
    }
}
