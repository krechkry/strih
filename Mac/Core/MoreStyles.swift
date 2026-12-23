import Foundation

/// The Mac's own caption styles next to the ones from the iPhone, sorted by what they are good for. A project keeps the
/// whole style, so a video made with one of them opens anywhere.
enum MoreStyles {
    enum Mood: String, CaseIterable { case loud, calm, film, playful }

    static let all: [(mood: Mood, template: CaptionTemplate)] = {
        var n = 0
        func make(_ mood: Mood, _ name: String, _ font: String, _ weight: Double? = nil, italic: Bool = false, _ size: Double, _ set: (inout CaptionStyle) -> Void) -> (Mood, CaptionTemplate) {
            var s = CaptionStyle()
            if let f = FontCatalog.bundled.first(where: { $0.id == font }) {
                let r = f.resolve(weight: weight ?? f.defaultWeight, italic: italic)
                s.fontName = r.face.ps
                s.fontWeight = r.weight
            }
            s.size = size
            set(&s)
            n += 1
            return (mood, CaptionTemplate(id: UUID(uuidString: String(format: "00000000-0000-0000-0000-0000000020%02X", n))!, name: name, style: s, builtIn: true))
        }
        func short(_ s: inout CaptionStyle, _ chars: Int = 18, y: Double = 0.66) { s.lines = 1; s.maxChars = chars; s.y = y }
        func hard(_ s: inout CaptionStyle, _ d: Double = 0.07) { s.shadowBlur = 0; s.shadowDistance = d; s.shadowOpacity = 1 }
        let orange = RGBA(r: 1, g: 0.55, b: 0.16), red = RGBA(r: 0.93, g: 0.2, b: 0.18), mint = RGBA(r: 0.55, g: 0.98, b: 0.8), sky = RGBA(r: 0.45, g: 0.78, b: 1)
        let cream = RGBA(r: 0.98, g: 0.94, b: 0.84), ink = RGBA(r: 0.09, g: 0.09, b: 0.11), rose = RGBA(r: 1, g: 0.62, b: 0.72)
        return [
            make(.loud, "Hype", "Anton", nil, 0.095) { s in s.caps = true; s.highlight = .yellow; s.strokeWidth = 0.35; s.anim = .highlight; hard(&s, 0.05); short(&s, 16) },
            make(.loud, "Kick", "Montserrat", 900, italic: true, 0.08) { s in s.caps = true; s.highlight = .lime; s.strokeWidth = 0.5; s.anim = .highlight; short(&s, 16) },
            make(.loud, "Red tag", "Poppins", 900, 0.072) { s in s.caps = true; s.highlight = red; s.wordBox = true; s.boxRadius = 0.2; s.anim = .highlight; s.shadowOpacity = 0.5; short(&s) },
            make(.loud, "Lime tag", "Inter", 800, 0.068) { s in s.highlight = RGBA(r: 0.42, g: 0.55, b: 0.02); s.wordBox = true; s.wordBoxSlide = true; s.boxRadius = 0.3; s.anim = .highlight; short(&s, 20) },
            make(.loud, "One word", "ArchivoBlack", nil, 0.12) { s in s.caps = true; s.anim = .bounce; s.strokeWidth = 0.3; short(&s, 9, y: 0.55) },
            make(.loud, "Three colors", "Rubik", 900, 0.08) { s in s.caps = true; s.wordColors = [.white, orange, mint]; s.strokeWidth = 0.5; s.anim = .popWords; short(&s) },
            make(.loud, "Headline", "BebasNeue", nil, 0.1) { s in s.caps = true; s.tracking = 0.02; s.anim = .slide; s.shadowOpacity = 0.6; short(&s, 20) },
            make(.loud, "Sport", "Teko", 700, 0.1) { s in s.caps = true; s.text = .white; s.highlight = orange; s.anim = .highlight; s.strokeWidth = 0.2; short(&s, 20) },

            make(.calm, "Soft", "Figtree", 700, 0.055) { s in s.shadowOpacity = 0.5; s.shadowBlur = 0.35; s.y = 0.78 },
            make(.calm, "Small", "Inter", 500, 0.038) { s in s.shadowOpacity = 0.6; s.shadowBlur = 0.3; s.y = 0.82; s.maxChars = 38 },
            make(.calm, "Round", "Nunito", 800, 0.06) { s in s.anim = .pop; s.shadowOpacity = 0.5; s.y = 0.75 },
            make(.calm, "Dark label", "DMSans", 600, 0.048) { s in s.box = true; s.boxTight = true; s.boxColor = ink; s.boxOpacity = 0.82; s.boxRadius = 0.28; s.shadow = false; s.y = 0.8 },
            make(.calm, "White label", "DMSans", 700, 0.05) { s in s.text = ink; s.box = true; s.boxTight = true; s.boxColor = .white; s.boxOpacity = 1; s.boxRadius = 0.28; s.shadow = false; s.y = 0.78 },
            make(.calm, "Rise", "Manrope", 800, 0.062) { s in s.anim = .wordRise; s.shadowOpacity = 0.5; s.shadowBlur = 0.3; s.y = 0.72 },
            make(.calm, "Quiet capitals", "Outfit", 600, 0.042) { s in s.caps = true; s.tracking = 0.14; s.shadowOpacity = 0.55; s.y = 0.82; s.maxChars = 28 },

            make(.film, "Serif italic", "PlayfairDisplay", 600, italic: true, 0.066) { s in s.text = cream; s.shadowOpacity = 0.6; s.shadowBlur = 0.3; s.y = 0.75 },
            make(.film, "Editorial", "InstrumentSerif", nil, 0.088) { s in s.text = .white; s.shadowOpacity = 0.45; s.shadowBlur = 0.35; s.anim = .words; s.lineSpacing = 0.92; s.maxChars = 22; s.y = 0.6 },
            make(.film, "Essay", "EBGaramond", 500, 0.056) { s in s.text = cream; s.shadowOpacity = 0.7; s.y = 0.84; s.maxChars = 40 },
            make(.film, "Documentary", "BarlowCondensed", 600, 0.05) { s in s.caps = true; s.tracking = 0.06; s.shadowOpacity = 0.7; s.y = 0.86; s.maxChars = 38; s.anim = .none },
            make(.film, "Typed", "SpaceMono", 700, 0.044) { s in s.text = cream; s.anim = .typewriter; s.shadowOpacity = 0.7; s.maxChars = 28; s.y = 0.78 },
            make(.film, "Old film", "Spectral", 500, italic: true, 0.056) { s in s.text = .subtitleYellow; s.strokeWidth = 0.15; s.shadowOpacity = 0.8; s.y = 0.86; s.maxChars = 38; s.anim = .none },
            make(.film, "Title card", "BodoniModa", 700, 0.08) { s in s.caps = true; s.tracking = 0.04; s.anim = .fade; s.shadowOpacity = 0.4; s.maxChars = 18; s.y = 0.5 },

            make(.playful, "Comic", "Bangers", nil, 0.092) { s in s.caps = true; s.text = .yellow; s.strokeWidth = 0.6; hard(&s, 0.08); s.anim = .bounce; short(&s, 17) },
            make(.playful, "Bubble", "TitanOne", nil, 0.078) { s in s.text = .white; s.stroke = RGBA(r: 0.95, g: 0.3, b: 0.55); s.strokeWidth = 0.8; s.shadow = false; s.anim = .popWords; short(&s) },
            make(.playful, "By hand", "Caveat", 700, 0.09) { s in s.shadowOpacity = 0.5; s.anim = .words; s.maxChars = 24; s.y = 0.72 },
            make(.playful, "Diary", "DancingScript", 700, 0.078) { s in s.text = rose; s.shadowOpacity = 0.6; s.anim = .fade; s.maxChars = 24; s.y = 0.7 },
            make(.playful, "Seventies", "Shrikhand", nil, 0.082) { s in s.text = orange; s.shadowColor = RGBA(r: 0.45, g: 0.12, b: 0.05); hard(&s, 0.07); s.anim = .pop; short(&s) },
            // (Press Start 2P presses letters with a caron or an acute under the height of the others)
            make(.playful, "Arcade", "Jersey10", nil, 0.1) { s in s.caps = true; s.text = mint; s.shadowColor = RGBA(r: 0.1, g: 0.25, b: 0.6); hard(&s, 0.08); s.anim = .typewriter; short(&s, 18) },
            make(.playful, "Neon", "Righteous", nil, 0.074) { s in s.text = .white; s.shadowColor = sky; s.shadowOpacity = 1; s.shadowBlur = 0.5; s.shadowDistance = 0; s.anim = .fade; short(&s, 20) },
            make(.playful, "Future", "Unbounded", 800, 0.056) { s in s.caps = true; s.highlight = sky; s.anim = .highlight; s.shadowOpacity = 0.5; short(&s, 16) },
        ]
    }()

    /// Where the iPhone's own styles belong.
    static func mood(_ t: CaptionTemplate) -> Mood {
        if let m = all.first(where: { $0.template.id == t.id }) { return m.mood }
        switch t.name {
        case "Brainrot", "Box highlight", "Popping", "Stacked emphasis", "Box karaoke": return .loud
        case "Cinematic", "Cinematic 2", "Yellow Box", "VHS retro", "Mixed font": return .film
        default: return .calm
        }
    }

    /// Everything the app came with.
    static var starters: [CaptionTemplate] { CaptionTemplate.builtIns + all.map(\.template) }

    /// The person's own: made here, or a starting one they changed.
    static func own() -> [CaptionTemplate] {
        TemplateStore.load().filter { t in
            guard let was = starters.first(where: { $0.id == t.id }) else { return true }
            return was.style != t.style || was.name != t.name
        }
    }
}
