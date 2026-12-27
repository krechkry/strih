import Foundation
import CoreGraphics

struct CaptionWord: Codable, Hashable {
    var extra = Extra()
    var text: String
    var start: Double   // timeline seconds
    var end: Double
    var confidence: Double? = nil   // how sure the speech model was (0...1)
    /// Stacked emphasis: you made this word big (true) or small (false) by tapping it. Nil: picked on its own.
    var big: Bool? = nil
}

struct CaptionCue: Codable, Hashable, Identifiable {
    var extra = Extra()
    var id = UUID()
    var start: Double
    var end: Double
    var text: String            // may contain "\n" line breaks
    var words: [CaptionWord]    // timing per word (used by highlight / word-by-word animations)
    /// Disabled: the line keeps its place on the timeline but isn't drawn (e.g. made into a text).
    var disabled: Bool? = nil

    /// Replaces the text and spreads the words evenly over the cue (after a manual edit).
    mutating func setText(_ t: String) {
        text = t
        let tokens = t.split(whereSeparator: { $0 == " " || $0 == "\n" }).map(String.init)
        guard !tokens.isEmpty else { words = []; return }
        let total = Double(tokens.reduce(0) { $0 + $1.count })
        var cursor = start
        words = tokens.map { w in
            let d = (end - start) * Double(w.count) / max(total, 1)
            defer { cursor += d }
            return CaptionWord(text: w, start: cursor, end: cursor + d)
        }
    }

    /// Nothing is written in it: a line put in by hand (Add) that waits for its text. It has its place on the timeline,
    /// the video and the exported file go on without it.
    var isBlank: Bool { text.allSatisfy(\.isWhitespace) }
}

struct RGBA: Codable, Hashable {
    var extra = Extra()
    var r: Double, g: Double, b: Double, a: Double = 1
    static let white = RGBA(r: 1, g: 1, b: 1)
    static let black = RGBA(r: 0, g: 0, b: 0)
    static let lime = RGBA(r: 0.894, g: 1, b: 0.353)
    static let yellow = RGBA(r: 1, g: 0.86, b: 0.1)
    static let red = RGBA(r: 1, g: 0.25, b: 0.25)
    static let pink = RGBA(r: 1, g: 0.42, b: 0.75)
    static let cyan = RGBA(r: 0.3, g: 0.9, b: 1)
    static let blue = RGBA(r: 0.2, g: 0.45, b: 1)
    static let offWhite = RGBA(r: 0.9, g: 0.9, b: 0.88)
    static let skin = RGBA(r: 0.91, g: 0.76, b: 0.63)
    static let offBlack = RGBA(r: 0.1, g: 0.1, b: 0.1)
    static let subtitleYellow = RGBA(r: 1, g: 0.85, b: 0.16)
    static let vibrantRed = RGBA(r: 0.96, g: 0.14, b: 0.2)
    static let brainrotPurple = RGBA(r: 0.62, g: 0.5, b: 1)
    static let brainrotYellow = RGBA(r: 1, g: 0.84, b: 0.1)
    static let warmWhite = RGBA(r: 0.97, g: 0.93, b: 0.85)
    static let brainrotGreen = RGBA(r: 0.35, g: 0.95, b: 0.45)
    static let boxPurple = RGBA(r: 0.5, g: 0.33, b: 1)
    /// Box karaoke's box: warm brown amber (#7A5530), a little see-through.
    static let karaokeAmber = RGBA(r: 0.478, g: 0.333, b: 0.188, a: 0.85)
    static let vhsYellow = RGBA(r: 0.95, g: 0.9, b: 0.25)
    static let vhsRed = RGBA(r: 0.85, g: 0.12, b: 0.14)
    /// The quick colors under every color control (any other one: eyedropper, or hold a swatch for the spectrum).
    static let palette: [RGBA] = [.white, .offWhite, .skin, .black, .offBlack, .subtitleYellow, .vibrantRed, .lime]

    func near(_ o: RGBA) -> Bool { abs(r - o.r) < 0.01 && abs(g - o.g) < 0.01 && abs(b - o.b) < 0.01 }
    var cg: CGColor { CGColor(srgbRed: r, green: g, blue: b, alpha: a) }
}

enum CaptionFont: String, Codable, CaseIterable {
    case heavy, rounded, condensed, avenir, futura, serif, typewriter, mono
}

enum CaptionAnim: String, Codable, CaseIterable {
    case none, fade, pop, slide, highlight, words, typewriter, bounce, popWords, popRows
    /// Each word rises into place on its own time from under a soft invisible edge, with a little motion blur.
    case wordRise

    var title: String {
        switch self {
        case .none: return "None"
        case .fade: return "Fade"
        case .pop: return "Pop"
        case .slide: return "Slide up"
        case .highlight: return "Highlight"
        case .words: return "Word by word"
        case .typewriter: return "Typewriter"
        case .bounce: return "Bounce"
        case .popWords: return "Pop words"
        case .popRows: return "Pop rows"
        case .wordRise: return "Word rise"
        }
    }
}

struct CaptionStyle: Codable, Hashable {
    var extra = Extra()
    var font: CaptionFont = .heavy
    /// A font that comes with the app (FontCatalog), by PostScript name; when set it is used instead of `font`.
    var fontName: String?
    /// Where on the font's weight axis (100 thin ... 900 black) when the font file is variable; nil = the file's own.
    var fontWeight: Double?
    var size = 0.065             // fraction of the canvas' short side
    var text = RGBA.white
    var highlight = RGBA.lime
    var stroke = RGBA.black
    var strokeWidth = 0.0        // 0...1
    var strokeOutside = true     // true = the outline grows outwards only and never eats into the letters
    var tracking = 0.0           // letter spacing, fraction of the font size (-0.1...0.5)
    var lineSpacing = 1.0        // line height multiplier
    var box = false
    var boxColor = RGBA.black
    var boxOpacity = 0.7
    var shadow = true
    var shadowOpacity = 0.75
    var shadowBlur = 0.18        // fraction of the font size
    var shadowAngle = 90.0       // degrees, 90 = straight down
    var shadowDistance = 0.05    // fraction of the font size
    var caps = false
    var y = 0.72                 // vertical position, 0 = top, 1 = bottom
    var x = 0.0                  // sideways shift, fraction of the width (+ = right)
    var rotation = 0.0           // radians, clockwise on screen
    var lines = 2
    var maxChars = 32
    var anim = CaptionAnim.fade
    var punctuation = false      // false = no commas and full stops on screen (? and ! stay)
    var behindSubject = false    // captions only: drawn behind the masked subject (when the clip has a mask)
    /// Lines end where sentences and phrases do (weighed over the whole stretch of speech), not just when full.
    var naturalBreaks = true
    /// Words take these colors in turn (nil in the list = the text color), counted along the whole track.
    var wordColors: [RGBA?]?
    /// The shadow's color (nil = black); a light one with no distance reads as a glow.
    var shadowColor: RGBA?
    /// Box corners, fraction of the font size (nil = the usual soft corners, 0 = square).
    var boxRadius: Double?
    /// The Highlight animation puts a box in the highlight color behind the spoken word (the letters keep their color).
    var wordBox: Bool?
    /// A second font for one word of each caption, so two fonts mix (Mixed font): its longest word, fixed (it does
    /// not follow the spoken word). Nil: one font.
    var mixFontName: String?
    var mixFontWeight: Double?
    /// The box hugs the letters of each line (no room above or below them). Nil: the usual roomy box.
    var boxTight: Bool?
    /// The spoken word takes one of these colors (Brainrot), the others keep the text color. The pick looks random
    /// but is fixed by the word's place on the track, so preview and export match. Nil: off.
    var activeColors: [RGBA]?
    /// Room a tight box leaves around each line's letters, fractions of the font size (Yellow Box: TV subtitles).
    /// Nil: the small fixed room of Cinematic 2.
    var boxPadX: Double?
    var boxPadY: Double?
    /// Stacked emphasis: key words big and heavy on rows of their own, the words between them small, the rows
    /// staggered (first left, last right). Nil: the usual lines.
    var stacked: Bool?
    /// The box on the spoken word slides from word to word (Box karaoke). Nil: it pops onto each word.
    var wordBoxSlide: Bool?
    /// VHS tape look: color fringes, a soft blur, scanlines, a little noise and a jitter (VHS retro). Nil: off.
    var vhs: Bool?
    /// Thin lines above and below the caption in this color (VHS retro). Nil: none.
    var rules: RGBA?
    /// At most this many words on screen at once (the whole caption, not a line), together with the characters:
    /// whichever comes first ends the caption. Nil: no limit.
    var maxWords: Int?
    /// Texts only: drawn with everything a caption can do, and how it moves (iOS 1.6 15, see TextMotion.swift).
    var motion: TextMotion?

    init() {}

    enum CodingKeys: String, CodingKey {
        case extra, font, size, text, highlight, stroke, strokeWidth, strokeOutside, tracking, lineSpacing, box, boxColor, boxOpacity
        case shadow, shadowOpacity, shadowBlur, shadowAngle, shadowDistance, caps, y, x, rotation, lines, maxChars, anim, punctuation
        case behindSubject, fontName, fontWeight, naturalBreaks, wordColors, shadowColor, boxRadius, wordBox
        case mixFontName, mixFontWeight, boxTight, activeColors
        case boxPadX, boxPadY
        case stacked, wordBoxSlide, vhs, rules
        case maxWords, motion
    }

    init(from d: Decoder) throws {
        let c = try d.container(keyedBy: CodingKeys.self)
        let def = CaptionStyle()
        font = try c.decodeIfPresent(CaptionFont.self, forKey: .font) ?? def.font
        fontName = try? c.decodeIfPresent(String.self, forKey: .fontName)
        fontWeight = try? c.decodeIfPresent(Double.self, forKey: .fontWeight)
        size = try c.decodeIfPresent(Double.self, forKey: .size) ?? def.size
        text = try c.decodeIfPresent(RGBA.self, forKey: .text) ?? def.text
        highlight = try c.decodeIfPresent(RGBA.self, forKey: .highlight) ?? def.highlight
        stroke = try c.decodeIfPresent(RGBA.self, forKey: .stroke) ?? def.stroke
        strokeWidth = try c.decodeIfPresent(Double.self, forKey: .strokeWidth) ?? def.strokeWidth
        strokeOutside = try c.decodeIfPresent(Bool.self, forKey: .strokeOutside) ?? def.strokeOutside
        tracking = try c.decodeIfPresent(Double.self, forKey: .tracking) ?? def.tracking
        lineSpacing = try c.decodeIfPresent(Double.self, forKey: .lineSpacing) ?? def.lineSpacing
        box = try c.decodeIfPresent(Bool.self, forKey: .box) ?? def.box
        boxColor = try c.decodeIfPresent(RGBA.self, forKey: .boxColor) ?? def.boxColor
        boxOpacity = try c.decodeIfPresent(Double.self, forKey: .boxOpacity) ?? def.boxOpacity
        shadow = try c.decodeIfPresent(Bool.self, forKey: .shadow) ?? def.shadow
        shadowOpacity = try c.decodeIfPresent(Double.self, forKey: .shadowOpacity) ?? def.shadowOpacity
        shadowBlur = try c.decodeIfPresent(Double.self, forKey: .shadowBlur) ?? def.shadowBlur
        shadowAngle = try c.decodeIfPresent(Double.self, forKey: .shadowAngle) ?? def.shadowAngle
        shadowDistance = try c.decodeIfPresent(Double.self, forKey: .shadowDistance) ?? def.shadowDistance
        caps = try c.decodeIfPresent(Bool.self, forKey: .caps) ?? def.caps
        y = try c.decodeIfPresent(Double.self, forKey: .y) ?? def.y
        x = try c.decodeIfPresent(Double.self, forKey: .x) ?? def.x
        rotation = try c.decodeIfPresent(Double.self, forKey: .rotation) ?? def.rotation
        lines = try c.decodeIfPresent(Int.self, forKey: .lines) ?? def.lines
        maxChars = try c.decodeIfPresent(Int.self, forKey: .maxChars) ?? def.maxChars
        // an animation this version does not know yet falls back to the default instead of failing the project
        anim = ((try? c.decodeIfPresent(CaptionAnim.self, forKey: .anim)) ?? nil) ?? def.anim
        punctuation = try c.decodeIfPresent(Bool.self, forKey: .punctuation) ?? def.punctuation
        behindSubject = try c.decodeIfPresent(Bool.self, forKey: .behindSubject) ?? def.behindSubject
        naturalBreaks = try c.decodeIfPresent(Bool.self, forKey: .naturalBreaks) ?? def.naturalBreaks
        wordColors = try? c.decodeIfPresent([RGBA?].self, forKey: .wordColors)
        shadowColor = try? c.decodeIfPresent(RGBA.self, forKey: .shadowColor)
        boxRadius = try? c.decodeIfPresent(Double.self, forKey: .boxRadius)
        wordBox = try? c.decodeIfPresent(Bool.self, forKey: .wordBox)
        mixFontName = try? c.decodeIfPresent(String.self, forKey: .mixFontName)
        mixFontWeight = try? c.decodeIfPresent(Double.self, forKey: .mixFontWeight)
        boxTight = try? c.decodeIfPresent(Bool.self, forKey: .boxTight)
        activeColors = try? c.decodeIfPresent([RGBA].self, forKey: .activeColors)
        boxPadX = try? c.decodeIfPresent(Double.self, forKey: .boxPadX)
        boxPadY = try? c.decodeIfPresent(Double.self, forKey: .boxPadY)
        stacked = try? c.decodeIfPresent(Bool.self, forKey: .stacked)
        wordBoxSlide = try? c.decodeIfPresent(Bool.self, forKey: .wordBoxSlide)
        vhs = try? c.decodeIfPresent(Bool.self, forKey: .vhs)
        rules = try? c.decodeIfPresent(RGBA.self, forKey: .rules)
        maxWords = (try? c.decodeIfPresent(Int.self, forKey: .maxWords)).flatMap { $0 }.map { max(1, $0) }
        motion = try? c.decodeIfPresent(TextMotion.self, forKey: .motion)
        extra = try c.decode(Extra.self, forKey: .extra)
    }

    /// Colorful words (the Color section): mostly white, every other word purple or yellow.
    static let brainrotColors: [RGBA?] = [nil, .brainrotPurple, nil, .brainrotYellow]
    /// Brainrot before 3. 12. 2026: every word in color, yellow, green and purple in turn.
    static let brainrotLoud: [RGBA?] = [.brainrotYellow, .brainrotGreen, .brainrotPurple]
    /// The Brainrot preset's spoken word colors (and what "Spoken word in color" starts with).
    static let brainrotActive: [RGBA] = [.brainrotYellow, .brainrotGreen, .brainrotPurple]
    /// Yellow Box's room around each line, fractions of the font size (about 0.25 to 0.3 em sideways, 0.15 to 0.2 em
    /// above and below).
    static let yellowBoxPad = (x: 0.28, y: 0.17)
    /// The most words a caption can be limited to (the wheel goes 1 to this, or no limit).
    static let mostWords = 10
    /// At most this many spoken word colors.
    static let maxActiveColors = 6

    /// The color the spoken word number `index` (counted along the whole track) takes, nil when off.
    func activeInk(_ index: Int) -> RGBA? {
        guard let p = activeColors, !p.isEmpty else { return nil }
        return p[Self.activePick(index, count: p.count)]
    }

    /// Which of `count` colors word number `index` takes: looks random, never the same as the word before, and
    /// always the same for the same word (a fixed hash of the place, no dice at drawing time).
    static func activePick(_ index: Int, count: Int) -> Int {
        guard count > 1 else { return 0 }
        func hash(_ i: Int) -> Int {
            var z = UInt64(bitPattern: Int64(i)) &+ 0x9E37_79B9_7F4A_7C15
            z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
            z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
            return Int((z ^ (z >> 31)) % UInt64(count - 1))
        }
        // each word moves 1 ... count-1 colors on from the one before, so two in a row never match
        var pick = 0
        if index > 0 { for i in 1...index { pick = (pick + 1 + hash(i)) % count } }
        return pick
    }

    /// The color word number `index` (counted along the whole track) is drawn in, before any highlight.
    func wordInk(_ index: Int) -> RGBA {
        guard let p = wordColors, !p.isEmpty, let c = p[((index % p.count) + p.count) % p.count] else { return text }
        return c
    }

    /// Short filler words that stay small in Stacked emphasis (cs, sk, en).
    static let stackSmall: Set<String> = [
        "a", "i", "v", "ve", "s", "se", "z", "ze", "k", "ke", "o", "u", "na", "do", "po", "za", "pro", "od", "ode", "pod",
        "nad", "před", "při", "bez", "že", "je", "jsem", "jsi", "jsme", "jste", "jsou", "byl", "být", "to", "ten", "ta",
        "ty", "tu", "ti", "mi", "mě", "mu", "jí", "ji", "jo", "no", "ale", "aby", "když", "tak", "taky", "jak", "co",
        "už", "ani", "ne", "by", "bych", "si", "sa", "som", "sme", "ste", "sú", "pre", "vo", "zo", "so", "ako", "aj",
        "the", "an", "and", "or", "but", "of", "to", "in", "into", "on", "at", "by", "for", "from", "with", "is", "are",
        "was", "were", "be", "it", "its", "it's", "i'm", "you", "we", "he", "she", "they", "my", "your", "our", "his",
        "her", "their", "this", "that", "these", "those", "other", "some", "just", "so", "then", "than", "as", "if",
        "do", "did", "not", "no", "up", "out", "me", "him", "us", "them", "am", "has", "have", "had",
    ]

    /// Which words of a caption are big in Stacked emphasis: at most two words that are not short fillers (the
    /// longest, the first of equals), at least one; a word you tapped is big or small as you set it.
    static func bigWords(_ words: [String], marks: [Bool?] = []) -> [Bool] {
        func key(_ w: String) -> String { w.lowercased().trimmingCharacters(in: .punctuationCharacters) }
        func letters(_ w: String) -> Int { w.filter { $0.isLetter || $0.isNumber }.count }
        var cands = words.indices.filter { letters(words[$0]) >= 2 && !stackSmall.contains(key(words[$0])) }
        if cands.isEmpty, let longest = words.indices.max(by: { letters(words[$0]) < letters(words[$1]) }) { cands = [longest] }
        let picked = Set(cands.sorted { letters(words[$0]) != letters(words[$1]) ? letters(words[$0]) > letters(words[$1]) : $0 < $1 }.prefix(2))
        return words.indices.map { i in (i < marks.count ? marks[i] : nil) ?? picked.contains(i) }
    }

    /// Stacked emphasis rows: every big word on a row of its own, the small words between two big ones on one row.
    /// Word indices per row.
    static func stackRows(_ big: [Bool]) -> [[Int]] {
        var rows: [[Int]] = []
        var small: [Int] = []
        for (i, b) in big.enumerated() {
            if b {
                if !small.isEmpty { rows.append(small); small = [] }
                rows.append([i])
            } else {
                small.append(i)
            }
        }
        if !small.isEmpty { rows.append(small) }
        return rows
    }

    /// Which word of a caption gets the second font (Mixed font): the longest one, the last of equals. Nil without one.
    static func mixWord(_ words: [String]) -> Int? {
        var best: Int? = nil
        var bestLen = 0
        for (i, w) in words.enumerated() {
            let n = w.filter { $0.isLetter || $0.isNumber }.count
            if n > 0, n >= bestLen { best = i; bestLen = n }
        }
        return best
    }
}

/// Caption text settings remembered for the next captions you make (they follow the Apple ID with the
/// other settings): commas and full stops, natural line breaks.
enum CaptionPrefs {
    static let punctuationKey = "captionPunctuation"
    static let naturalKey = "captionNaturalBreaks"
    /// Characters per line of a new captions track on a tall canvas (short, one line).
    static let shortChars = 18

    static var punctuation: Bool { UserDefaults.standard.object(forKey: punctuationKey) as? Bool ?? false }
    static var naturalBreaks: Bool { UserDefaults.standard.object(forKey: naturalKey) as? Bool ?? true }

    static func remember(punctuation: Bool? = nil, natural: Bool? = nil) {
        if let punctuation { UserDefaults.standard.set(punctuation, forKey: punctuationKey) }
        if let natural { UserDefaults.standard.set(natural, forKey: naturalKey) }
    }

    /// A brand new captions track: your remembered text settings, and short one-line captions on a tall canvas
    /// (Reels, TikTok, Shorts).
    static func forNewTrack(_ style: CaptionStyle, canvas: Canvas) -> CaptionStyle {
        var s = style
        s.punctuation = punctuation
        s.naturalBreaks = naturalBreaks
        if canvas.ratioH > canvas.ratioW {
            s.lines = 1
            s.maxChars = shortChars
        }
        return s
    }
}

struct CaptionTemplate: Codable, Hashable, Identifiable {
    var extra = Extra()
    var id = UUID()
    var name: String
    var style: CaptionStyle
    var builtIn = false

    /// The presets every captions track can start from (1.4: eight looks). Clean keeps its id from the start, so
    /// captions made with it stay linked; Punch and Box (C2, C3) left the set, projects that use them keep their look
    /// (the style lives in the project).
    static let builtIns: [CaptionTemplate] = {
        var clean = CaptionStyle()
        clean.anim = .fade

        // big round comic capitals (Luckiest Guy), thick black outline, a hard drop shadow, white words, the spoken
        // word jumps in a color of its own (yellow, green or purple, picked per word, settable in Color)
        var brainrot = CaptionStyle()
        brainrot.fontName = "LuckiestGuy-Regular"
        brainrot.caps = true
        brainrot.size = 0.078
        brainrot.tracking = 0.02
        brainrot.strokeWidth = 0.7
        brainrot.shadow = true
        brainrot.shadowOpacity = 0.95
        brainrot.shadowBlur = 0
        brainrot.shadowDistance = 0.08
        brainrot.activeColors = CaptionStyle.brainrotActive
        brainrot.lines = 1
        brainrot.maxChars = 18
        brainrot.y = 0.62
        brainrot.anim = .bounce

        // white condensed capitals, a purple box with a soft shadow pops onto the spoken word (box and word pop)
        var boxHighlight = CaptionStyle()
        boxHighlight.fontName = "BarlowCondensed-ExtraBold"
        boxHighlight.caps = true
        boxHighlight.size = 0.08
        boxHighlight.highlight = .boxPurple
        boxHighlight.wordBox = true
        boxHighlight.boxRadius = 0.16
        boxHighlight.strokeWidth = 0.25
        boxHighlight.shadowOpacity = 0.55
        boxHighlight.shadowBlur = 0.14
        boxHighlight.shadowDistance = 0.04
        boxHighlight.lines = 1
        boxHighlight.maxChars = 20
        boxHighlight.y = 0.65
        boxHighlight.anim = .highlight

        // two fonts: a narrow sans in warm white, the longest word of each caption in a serif italic, a soft glow;
        // the words write on one by one as they are said (both fonts settable in Font)
        var mixed = CaptionStyle()
        mixed.fontName = "Oswald-Regular"
        mixed.fontWeight = 500
        mixed.mixFontName = "InstrumentSerif-Italic"
        mixed.size = 0.068
        mixed.text = .warmWhite
        mixed.tracking = 0.01
        mixed.shadowColor = .black
        mixed.shadowOpacity = 0.55
        mixed.shadowBlur = 0.3
        mixed.shadowDistance = 0.02
        mixed.lines = 1
        mixed.maxChars = 24
        mixed.anim = .words

        // classic yellow film subtitles: long lines, a soft shadow
        var cinematic = CaptionStyle()
        cinematic.fontName = "Inter-Regular"
        cinematic.fontWeight = 600
        cinematic.size = 0.045
        cinematic.text = .subtitleYellow
        cinematic.strokeWidth = 0.15
        cinematic.shadowOpacity = 0.85
        cinematic.shadowBlur = 0.12
        cinematic.shadowDistance = 0.06
        cinematic.lines = 2
        cinematic.maxChars = 42
        cinematic.y = 0.86
        cinematic.anim = .none

        // yellow on a solid black block that hugs the letters, square corners, another font (Barlow)
        var cinematic2 = cinematic
        cinematic2.fontName = "Barlow-Medium"
        cinematic2.fontWeight = nil
        cinematic2.size = 0.047
        cinematic2.strokeWidth = 0
        cinematic2.shadow = false
        cinematic2.box = true
        cinematic2.boxTight = true
        cinematic2.boxColor = .black
        cinematic2.boxOpacity = 1
        cinematic2.boxRadius = 0

        // SUBS-01 Yellow Box: classic TV subtitles, warm yellow regular sans (Inter, the nearest to Helvetica /
        // Arial) in the transcript's own case on a solid black box per line, square corners, no outline, no
        // shadow, no animation; the box leaves room for accents (ů, č, Ř)
        var yellowBox = CaptionStyle()
        yellowBox.fontName = "Inter-Regular"
        yellowBox.fontWeight = 400
        yellowBox.size = 0.05
        yellowBox.text = .subtitleYellow
        yellowBox.strokeWidth = 0
        yellowBox.shadow = false
        yellowBox.box = true
        yellowBox.boxTight = true
        yellowBox.boxColor = .black
        yellowBox.boxOpacity = 1
        yellowBox.boxRadius = 0
        yellowBox.boxPadX = CaptionStyle.yellowBoxPad.x
        yellowBox.boxPadY = CaptionStyle.yellowBoxPad.y
        yellowBox.lines = 2
        yellowBox.maxChars = 36
        yellowBox.y = 0.84
        yellowBox.anim = .none

        // the letters type on
        var writeOn = CaptionStyle()
        writeOn.fontName = "Inter-Regular"
        writeOn.fontWeight = 700
        writeOn.size = 0.06
        writeOn.shadowOpacity = 0.7
        writeOn.shadowBlur = 0.15
        writeOn.anim = .typewriter

        // the words pop in one by one, round and heavy (Nunito Black)
        var popping = CaptionStyle()
        popping.fontName = "Nunito-ExtraLight"
        popping.fontWeight = 900
        popping.caps = true
        popping.size = 0.074
        popping.strokeWidth = 0.35
        popping.shadowOpacity = 0.6
        popping.shadowBlur = 0.12
        popping.shadowDistance = 0.05
        popping.lines = 1
        popping.maxChars = 18
        popping.y = 0.65
        popping.anim = .popWords

        // SUBS-02: podcast kinetic type, key words huge and black, fillers small, rows staggered beside the
        // speaker; the rows pop in as they are said
        var stackedEmphasis = CaptionStyle()
        stackedEmphasis.fontName = "Montserrat-Thin"
        stackedEmphasis.fontWeight = 900
        stackedEmphasis.stacked = true
        stackedEmphasis.caps = true
        stackedEmphasis.size = 0.12
        stackedEmphasis.tracking = -0.01
        stackedEmphasis.lineSpacing = 1
        stackedEmphasis.shadow = true
        stackedEmphasis.shadowOpacity = 0.6
        stackedEmphasis.shadowBlur = 0.25
        stackedEmphasis.shadowDistance = 0.04
        stackedEmphasis.lines = 1
        stackedEmphasis.maxChars = 22
        stackedEmphasis.x = -0.18
        stackedEmphasis.y = 0.5
        stackedEmphasis.anim = .popRows

        // SUBS-03: white bold capitals, a rounded amber box slides from word to word behind the spoken one
        var boxKaraoke = CaptionStyle()
        boxKaraoke.fontName = "Inter-Regular"
        boxKaraoke.fontWeight = 800
        boxKaraoke.caps = true
        boxKaraoke.size = 0.07
        boxKaraoke.highlight = .karaokeAmber
        boxKaraoke.wordBox = true
        boxKaraoke.wordBoxSlide = true
        boxKaraoke.boxRadius = 0.25
        boxKaraoke.shadowOpacity = 0.45
        boxKaraoke.shadowBlur = 0.1
        boxKaraoke.shadowDistance = 0.03
        boxKaraoke.lines = 1
        boxKaraoke.maxChars = 18
        boxKaraoke.y = 0.74
        boxKaraoke.anim = .highlight

        // SUBS-04: 80s tape title card, heavy serif capitals in yellow, a hard black shadow down right, thin red
        // lines above and below, VHS fringes, scanlines and jitter
        var vhsRetro = CaptionStyle()
        vhsRetro.fontName = "Merriweather-Light"
        vhsRetro.fontWeight = 900
        vhsRetro.caps = true
        vhsRetro.size = 0.062
        vhsRetro.text = .vhsYellow
        vhsRetro.lineSpacing = 0.9
        vhsRetro.shadow = true
        vhsRetro.shadowColor = .black
        vhsRetro.shadowOpacity = 1
        vhsRetro.shadowBlur = 0
        vhsRetro.shadowAngle = 45
        vhsRetro.shadowDistance = 0.09
        vhsRetro.rules = .vhsRed
        vhsRetro.vhs = true
        vhsRetro.lines = 2
        vhsRetro.maxChars = 22
        vhsRetro.y = 0.5
        vhsRetro.anim = .none

        func t(_ n: Int, _ name: String, _ s: CaptionStyle) -> CaptionTemplate {
            CaptionTemplate(id: UUID(uuidString: String(format: "00000000-0000-0000-0000-0000000014%02X", n))!,
                            name: name, style: s, builtIn: true)
        }
        return [
            CaptionTemplate(id: cleanID, name: "Clean", style: clean, builtIn: true),
            t(2, "Brainrot", brainrot),
            t(3, "Box highlight", boxHighlight),
            t(4, "Mixed font", mixed),
            t(5, "Cinematic", cinematic),
            t(6, "Cinematic 2", cinematic2),
            t(7, "Write on basic", writeOn),
            t(8, "Popping", popping),
            t(0x21, "Yellow Box", yellowBox),
            t(0x10, "Stacked emphasis", stackedEmphasis),
            t(0x11, "Box karaoke", boxKaraoke),
            t(0x12, "VHS retro", vhsRetro),
        ]
    }()

    static let cleanID = UUID(uuidString: "00000000-0000-0000-0000-0000000000C1")!
    static let punchID = UUID(uuidString: "00000000-0000-0000-0000-0000000000C2")!
    static let boxID = UUID(uuidString: "00000000-0000-0000-0000-0000000000C3")!

    /// The presets before 1.4 (Clean, Punch, Box), exactly as they were: copies people never changed are tidied
    /// away when the new set comes in, changed ones stay theirs.
    static let legacyBuiltIns: [CaptionTemplate] = {
        var clean = CaptionStyle()
        clean.anim = .fade

        var punch = CaptionStyle()
        punch.font = .heavy
        punch.caps = true
        punch.size = 0.085
        punch.strokeWidth = 0.6
        punch.shadow = false
        punch.lines = 1
        punch.maxChars = 16
        punch.y = 0.62
        punch.anim = .highlight

        var box = CaptionStyle()
        box.font = .rounded
        box.box = true
        box.boxOpacity = 0.85
        box.shadow = false
        box.size = 0.055
        box.y = 0.8
        box.anim = .slide

        return [
            CaptionTemplate(id: cleanID, name: "Clean", style: clean, builtIn: true),
            CaptionTemplate(id: punchID, name: "Punch", style: punch, builtIn: true),
            CaptionTemplate(id: boxID, name: "Box", style: box, builtIn: true),
        ]
    }()
}

struct Captions: Codable, Hashable {
    var extra = Extra()
    var language: String           // "cs", "sk", "en"
    var words: [CaptionWord]
    var cues: [CaptionCue]
    var style: CaptionStyle
    var templateID: UUID?
    /// Where you split lines by hand (timeline seconds): a new cut keeps them.
    var cuts: [Double]? = nil
    /// Disabled: the track keeps its lines and place, but nothing of it shows in the video.
    var disabled: Bool? = nil
    var isOff: Bool { disabled == true }

    func cue(at t: Double) -> CaptionCue? { cueIndex(at: t).map { cues[$0] } }

    func cueIndex(at t: Double) -> Int? {
        var lo = 0, hi = cues.count - 1
        while lo <= hi {
            let mid = (lo + hi) / 2
            let c = cues[mid]
            if t < c.start { hi = mid - 1 } else if t >= c.end { lo = mid + 1 } else { return mid }
        }
        return nil
    }

    /// Few words at a time (`maxWords`): whether the caption takes over right from the one before it, and hands over
    /// right to the next one. No fading there, or fast speech would blink between the words.
    func joins(_ i: Int) -> (before: Bool, after: Bool) {
        guard style.maxWords != nil, cues.indices.contains(i) else { return (false, false) }
        func meet(_ a: Int, _ b: Int) -> Bool {
            cues.indices.contains(a) && cues.indices.contains(b) && cues[a].disabled != true && cues[b].disabled != true
                && !cues[a].isBlank && !cues[b].isBlank
                && cues[b].start - cues[a].end < 0.001
        }
        return (meet(i - 1, i), meet(i, i + 1))
    }

    /// Lines that came from elsewhere (a file, a line heard again, a translation) with more words than the style
    /// allows are cut into shorter ones in the same time.
    mutating func limitWords() {
        guard style.maxWords != nil else { return }
        cues = cues.flatMap { CaptionCutter.limited($0, style: style) }
    }

    /// A new cut (other line count or length, punctuation on / off). Edits made to the lines stay: they are written
    /// back into the words first, so the new cues are cut from what you corrected.
    mutating func recut() {
        absorbEdits()
        cutAgain()
    }

    private mutating func cutAgain() {
        // disabled lines stay disabled: a new line whose middle falls inside one is off too. Words that show and words
        // that don't never share a line, so neither takes the other along.
        let off = cues.filter { $0.disabled == true }.map { ($0.start, $0.end) }
        let sorted = off.isEmpty ? [] : cues.sorted { $0.start < $1.start }
        let borders = zip(sorted, sorted.dropFirst()).filter { ($0.disabled == true) != ($1.disabled == true) }.map(\.1.start)
        // empty lines have no words to be cut from: they stay as they are, and no line runs over one
        let blanks = cues.filter { q in
            q.isBlank && !words.contains { let m = ($0.start + $0.end) / 2; return m >= q.start && m <= q.end }
        }
        cues = CaptionCutter.cues(from: words, style: style, cuts: (cuts ?? []) + borders + blanks.map(\.start))
        if !off.isEmpty {
            for i in cues.indices {
                let m = (cues[i].start + cues[i].end) / 2
                if off.contains(where: { m >= $0.0 - 0.001 && m <= $0.1 + 0.001 }) { cues[i].disabled = true }
            }
        }
        keep(blanks)
    }

    // MARK: A line put in by hand (Add)

    /// How long a new line is, when there is room for it.
    static let newCue = 2.0
    /// The shortest a line can be trimmed to, or put in.
    static let leastCue = 0.2
    /// Between two lines (few words at a time: they follow each other with no gap).
    var room: Double { style.maxWords == nil ? 0.02 : 0 }

    /// Where a new line goes: from `t`, or right after the line that is there, as long as `newCue` or up to the next
    /// line or `end`. Nil when not even the shortest one fits. No other line moves.
    func freePlace(at t: Double, until end: Double) -> (start: Double, end: Double)? {
        let from = cues.lazy.filter { $0.start <= t }.reduce(max(0, t)) { max($0, $1.end + room) }
        let next = cues.lazy.filter { $0.start > t }.map(\.start).min()
        let to = min(next.map { $0 - room } ?? end, end)
        guard to - from >= Self.leastCue - 1e-6 else { return nil }
        return (from, min(to, from + Self.newCue))
    }

    /// Puts an empty line there. Nil when there is no room.
    @discardableResult
    mutating func addBlank(at t: Double, until end: Double) -> CaptionCue? {
        guard let place = freePlace(at: t, until: end) else { return nil }
        let cue = CaptionCue(start: place.start, end: place.end, text: "", words: [])
        cues.insert(cue, at: cues.firstIndex { $0.start > cue.start } ?? cues.count)
        return cue
    }

    /// Empty lines put back among lines that were made anew; a line that got longer ends where the empty one starts.
    mutating func keep(_ blanks: [CaptionCue]) {
        for var b in blanks {
            let at = cues.firstIndex { $0.start >= b.start } ?? cues.count
            if at < cues.count { b.end = min(b.end, cues[at].start - room) }
            guard b.end - b.start >= 0.05 else { continue }
            if at > 0 { cues[at - 1].end = max(min(cues[at - 1].end, b.start - room), cues[at - 1].start + 0.05) }
            cues.insert(b, at: at)
        }
    }

    /// Splits a line in the gap between the two words nearest to `t` (a word is never cut in half). Both parts
    /// keep their words' real timings; the split is remembered so a new cut keeps it. Returns the id of the part
    /// at `t`, nil when the line has fewer than two words.
    @discardableResult
    mutating func splitCue(_ id: UUID, at t: Double) -> UUID? {
        guard let i = cues.firstIndex(where: { $0.id == id }) else { return nil }
        let ws = cues[i].words
        guard ws.count >= 2 else { return nil }
        var k = 1
        var bestD = Double.infinity
        for j in 1..<ws.count {
            let g = (ws[j - 1].end + ws[j].start) / 2
            if abs(g - t) < bestD { bestD = abs(g - t); k = j }
        }
        absorbEdits()
        let cue = cues[i]
        let at = min(max((ws[k - 1].end + ws[k].start) / 2, cue.start + 0.05), cue.end - 0.05)
        var a = cue, b = cue
        b.id = UUID()
        a.words = Array(ws[..<k])
        b.words = Array(ws[k...])
        a.end = at
        b.start = at
        a.text = wrapped(a.words)
        b.text = wrapped(b.words)
        cues.replaceSubrange(i...i, with: [a, b])
        cuts = ((cuts ?? []) + [at]).sorted()
        return t < at ? a.id : b.id
    }

    /// Joins a line with the one after it (any split you made between them is forgotten).
    @discardableResult
    mutating func mergeCue(_ id: UUID) -> Bool {
        cues.sort { $0.start < $1.start }
        guard let i = cues.firstIndex(where: { $0.id == id }), i + 1 < cues.count else { return false }
        absorbEdits()
        var a = cues[i]
        let b = cues[i + 1]
        a.end = max(a.end, b.end)
        a.words += b.words
        a.text = wrapped(a.words)
        cues.replaceSubrange(i...(i + 1), with: [a])
        cuts?.removeAll { $0 > a.start && $0 < a.end }
        return true
    }

    /// Stacked emphasis: makes word number `k` of a line big when it is small and small when it is big. Kept on the
    /// word under the line too, so a new cut keeps it.
    mutating func toggleBig(cue id: UUID, word k: Int) {
        guard let i = cues.firstIndex(where: { $0.id == id }), cues[i].words.indices.contains(k) else { return }
        let texts = cues[i].words.map(\.text)
        let now = CaptionStyle.bigWords(texts, marks: cues[i].words.map(\.big))[k]
        cues[i].words[k].big = !now
        let w = cues[i].words[k]
        if let j = words.firstIndex(where: { abs($0.start - w.start) < 0.005 && abs($0.end - w.end) < 0.005 }) {
            words[j].big = !now
        }
    }

    /// The line before this one (for Merge).
    func previous(before id: UUID) -> CaptionCue? {
        guard let c = cues.first(where: { $0.id == id }) else { return nil }
        return cues.filter { $0.start < c.start }.max { $0.start < $1.start }
    }

    /// The line after this one (for Merge).
    func next(after id: UUID) -> CaptionCue? {
        guard let c = cues.first(where: { $0.id == id }) else { return nil }
        return cues.filter { $0.start > c.start }.min { $0.start < $1.start }
    }

    private func wrapped(_ ws: [CaptionWord]) -> String {
        CaptionCutter.wrap(ws.map(\.text).joined(separator: " "), maxChars: style.maxChars, lines: max(1, style.lines))
    }

    /// A style change that changes how the lines are cut (lines, length, punctuation). Your edits go into the
    /// words first, judged by the style the lines were cut with (with commas hidden, a line without them is not
    /// an edit); only then does the style change and the lines get cut again. Judged by the new style, every line
    /// would look edited and its words (with their punctuation) would be lost.
    mutating func restyle(_ change: (inout CaptionStyle) -> Void) {
        absorbEdits()
        change(&style)
        cutAgain()
    }

    /// One line heard again: the words under it are swapped for the new ones that fall inside it, and its text is
    /// rebuilt from them (same start and end, the other lines stay as they are). False when nothing was heard there.
    @discardableResult
    mutating func replaceWords(ofCue id: UUID, with heard: [CaptionWord]) -> Bool {
        absorbEdits()
        guard let i = cues.firstIndex(where: { $0.id == id }) else { return false }
        let lo = cues[i].start - 0.001, hi = cues[i].end + 0.001
        func inside(_ w: CaptionWord) -> Bool { let m = (w.start + w.end) / 2; return m >= lo && m <= hi }
        let fresh = heard.filter(inside)
        guard !fresh.isEmpty else { return false }
        words = (words.filter { !inside($0) } + fresh).sorted { $0.start < $1.start }
        let shown = style.punctuation ? fresh : fresh.compactMap { w -> CaptionWord? in
            var q = w
            q.text = CaptionCutter.stripPunctuation(w.text)
            return q.text.isEmpty ? nil : q
        }
        cues[i].words = shown
        cues[i].text = CaptionCutter.wrap(shown.map(\.text).joined(separator: " "),
                                          maxChars: style.maxChars, lines: max(1, style.lines))
        // more words heard than fit at once: the line becomes several
        if style.maxWords != nil { cues.replaceSubrange(i...i, with: CaptionCutter.limited(cues[i], style: style)) }
        return true
    }

    /// The lines are the truth once you touched them: a line whose words no longer match the words under it (text
    /// typed, moved, trimmed) replaces them with its own, and words no line covers any more (a deleted line) go.
    /// Untouched lines keep the full words underneath (with the punctuation a cut may have hidden).
    mutating func absorbEdits() {
        guard !cues.isEmpty else { return }
        func same(_ a: [CaptionWord], _ b: [CaptionWord]) -> Bool {
            a.count == b.count && zip(a, b).allSatisfy { $0.text == $1.text && abs($0.start - $1.start) < 0.005 && abs($0.end - $1.end) < 0.005 }
        }
        var out: [CaptionWord] = []
        for cue in cues.sorted(by: { $0.start < $1.start }) {
            let inside = words.filter { let m = ($0.start + $0.end) / 2; return m >= cue.start - 0.001 && m <= cue.end + 0.001 }
            let shown = style.punctuation ? inside : inside.compactMap { w -> CaptionWord? in
                var q = w
                q.text = CaptionCutter.stripPunctuation(w.text)
                return q.text.isEmpty ? nil : q
            }
            out += same(shown, cue.words) ? inside : cue.words
        }
        words = out.sorted { $0.start < $1.start }
    }
}

/// Turns timed words into readable subtitle cues (same rules as Titulky).
enum CaptionCutter {
    // Czech / Slovak: don't leave single-letter prepositions or conjunctions at a line end.
    private static let noEnd: Set<String> = ["a", "i", "v", "ve", "s", "se", "z", "ze", "k", "ke", "o", "u", "na", "do", "po",
                                             "za", "pro", "že", "ale", "aby", "když", "vo", "zo", "so", "pre", "ak"]

    private static func endsSentence(_ w: String) -> Bool {
        guard let last = w.trimmingCharacters(in: CharacterSet(charactersIn: "\"“”»'")).last else { return false }
        return ".?!…".contains(last)
    }

    private static func endsSoft(_ w: String) -> Bool {
        guard let last = w.last else { return false }
        return ",;:–".contains(last)
    }

    // Words that open a new clause or phrase: a good place for a new line to start (cs, sk, en).
    private static let clauseStart: Set<String> = [
        "a", "ale", "ani", "nebo", "či", "že", "protože", "proto", "takže", "když", "kdyby", "aby", "jestli", "pokud",
        "který", "která", "které", "kteří", "kterou", "kterým", "co", "kde", "jak", "až", "než", "však", "pak", "potom",
        "alebo", "ktorý", "ktorá", "ktoré", "ktorí", "pretože", "lebo", "keď", "keby", "ako",
        "and", "but", "or", "so", "because", "that", "which", "who", "when", "if", "then", "while", "although",
        "though", "until", "before", "after", "where",
    ]

    private struct Limits {
        let chars: Int, maxDur: Double, gap: Double, minDur: Double, oneRow: Bool
        /// At most this many words (nil: no limit), and what a full line is then (with few words allowed, a line is
        /// full long before its characters are).
        let words: Int?
        let full: Double
        init(_ style: CaptionStyle) {
            let lines = max(1, style.lines)
            oneRow = lines == 1
            chars = style.maxChars * lines
            words = style.maxWords.map { max(1, $0) }
            full = Double(min(chars, words.map { $0 * 6 } ?? chars))
            maxDur = lines == 1 ? 2.4 : 6.0
            gap = lines == 1 ? 0.5 : 0.8
            minDur = lines == 1 ? 0.4 : 1.0
        }
    }

    static func cues(from words: [CaptionWord], style: CaptionStyle, cuts: [Double] = []) -> [CaptionCue] {
        let lim = Limits(style)
        var out: [[CaptionWord]] = []
        for chunk in chunks(words, cuts: cuts) {
            out += style.naturalBreaks ? naturalGroups(chunk, lim) : greedyGroups(chunk, lim)
        }
        return finish(out, style: style, lim)
    }

    /// Your own splits first: the words on each side of one never share a line.
    private static func chunks(_ words: [CaptionWord], cuts: [Double]) -> [[CaptionWord]] {
        guard !cuts.isEmpty else { return [words] }
        var out: [[CaptionWord]] = []
        var cur: [CaptionWord] = []
        var next = 0
        let sorted = cuts.sorted()
        for w in words {
            let mid = (w.start + w.end) / 2
            var crossed = false
            while next < sorted.count && sorted[next] < mid { next += 1; crossed = true }
            if crossed && !cur.isEmpty { out.append(cur); cur = [] }
            cur.append(w)
        }
        if !cur.isEmpty { out.append(cur) }
        return out
    }

    /// Whether it counts as a word: a dash or a percent sign on its own stays with the word beside it.
    static func counts(_ w: String) -> Bool { w.contains { $0.isLetter || $0.isNumber } }

    private static func length(_ ws: ArraySlice<CaptionWord>) -> Int {
        ws.reduce(0) { $0 + $1.text.count } + max(0, ws.count - 1)
    }

    /// Natural breaks: every stretch of speech (between pauses) is cut where it costs least overall: lines end
    /// on full stops, then commas, then before words like "a", "že", "který", "but"; never after a one-letter
    /// preposition; a sentence ending mid-line, a lonely last word and lines far from full all cost extra.
    private static func naturalGroups(_ words: [CaptionWord], _ lim: Limits) -> [[CaptionWord]] {
        var out: [[CaptionWord]] = []
        var run: [CaptionWord] = []
        for w in words {
            if let last = run.last, w.start - last.end >= lim.gap {
                out += bestCut(run, lim)
                run = []
            }
            run.append(w)
        }
        if !run.isEmpty { out += bestCut(run, lim) }
        return out
    }

    /// The cheapest way to cut one stretch of speech into lines (dynamic programming over the gaps).
    private static func bestCut(_ ws: [CaptionWord], _ lim: Limits) -> [[CaptionWord]] {
        let n = ws.count
        guard n > 1 else { return ws.isEmpty ? [] : [ws] }
        var best = [Double](repeating: .infinity, count: n + 1)
        var from = [Int](repeating: 0, count: n + 1)
        best[0] = 0
        for j in 1...n {
            var count = 0
            for i in stride(from: j - 1, through: 0, by: -1) {
                if lim.words != nil, counts(ws[i].text) { count += 1 }
                if let most = lim.words, count > most { break }
                guard best[i] < .infinity else { continue }
                let piece = ws[i..<j]
                if j - i > 1 && length(piece) > lim.chars { break }   // longer starts only get longer
                let cost = best[i] + lineCost(piece, all: n, lim) + (j < n ? gapCost(ws, after: j - 1) : 0)
                if cost < best[j] { best[j] = cost; from[j] = i }
            }
        }
        var groups: [[CaptionWord]] = []
        var j = n
        while j > 0 { let i = from[j]; groups.insert(Array(ws[i..<j]), at: 0); j = i }
        return groups
    }

    private static func lineCost(_ piece: ArraySlice<CaptionWord>, all: Int, _ lim: Limits) -> Double {
        let len = Double(length(piece))
        let limit = lim.full
        let fill = (len - limit * 0.8) / limit
        var cost = 3 * fill * fill
        if piece.count == 1 && all > 1 && len < limit * 0.5 { cost += 3 }   // a lonely word
        else if len < limit * 0.35 { cost += 1.5 }
        let dur = piece.last!.end - piece.first!.start
        if piece.count > 1 && dur > lim.maxDur { cost += 8 + 10 * (dur - lim.maxDur) }
        if dur < lim.minDur * 0.6 { cost += 1 }
        if lim.words != nil, !piece.contains(where: { counts($0.text) }) { cost += 50 }   // a dash is no caption
        for k in piece.indices.dropLast() where endsSentence(piece[k].text) {   // a new sentence starts mid-line
            cost += lim.oneRow && staysToRead(piece, after: k) ? 9 : 2.5
        }
        return cost
    }

    /// One row on the screen ("Krištof" / "Dneska jdeme"): the end of a sentence and the start of the next one read as
    /// one there, so they go apart, unless one of them would only blink.
    private static func staysToRead(_ piece: ArraySlice<CaptionWord>, after k: Int) -> Bool {
        let next = piece[k + 1].start
        return next - piece.first!.start >= 0.3 && piece.last!.end + 0.15 - next >= 0.3
    }

    /// What a new line between word k and k + 1 costs: cheap after a full stop, a comma or a pause, or before
    /// a word that opens a clause; very expensive after a one-letter preposition or conjunction.
    private static func gapCost(_ ws: [CaptionWord], after k: Int) -> Double {
        let w = ws[k].text, next = ws[k + 1]
        var cost = 2.0
        if endsSentence(w) { cost = 0 }
        else if endsSoft(w) { cost = 0.7 }
        else if clauseStart.contains(next.text.lowercased().trimmingCharacters(in: .punctuationCharacters)) { cost = 1.0 }
        cost -= min(1, max(0, next.start - ws[k].end - 0.15) * 3)
        if noEnd.contains(w.lowercased()) { cost += 12 }
        return max(0, cost)
    }

    private static func greedyGroups(_ words: [CaptionWord], _ lim: Limits) -> [[CaptionWord]] {
        let limit = lim.chars, maxDur = lim.maxDur, gap = lim.gap
        var out: [[CaptionWord]] = []
        var cur: [CaptionWord] = []
        var len = 0
        func full(with w: CaptionWord) -> Bool {
            guard let most = lim.words, counts(w.text) else { return false }
            return cur.filter { counts($0.text) }.count >= most
        }

        func flush() {
            if !cur.isEmpty { out.append(cur) }
            cur = []
            len = 0
        }

        for w in words {
            if let last = cur.last, let first = cur.first {
                let nextLen = len + 1 + w.text.count
                if nextLen > limit || full(with: w) || w.end - first.start > maxDur {
                    // forced cut: carry a dangling preposition over to the next cue
                    var carry: [CaptionWord] = []
                    while cur.count > 1, let l = cur.last, noEnd.contains(l.text.lowercased()) {
                        carry.insert(cur.removeLast(), at: 0)
                    }
                    flush()
                    for c in carry { cur.append(c); len += (len > 0 ? 1 : 0) + c.text.count }
                } else if w.start - last.end >= gap {
                    flush()
                } else if endsSentence(last.text) && Double(len) >= min(Double(limit) * 0.3, 14) {
                    flush()
                } else if endsSoft(last.text) && Double(len) >= Double(limit) * 0.6 {
                    flush()
                }
            }
            cur.append(w)
            len += (len > 0 ? 1 : 0) + w.text.count
        }
        flush()
        return out
    }

    private static func finish(_ out: [[CaptionWord]], style: CaptionStyle, _ lim: Limits) -> [CaptionCue] {
        let lines = max(1, style.lines)
        let minDur = lim.minDur
        var cues = out.map { raw -> CaptionCue in
            let ws = style.punctuation ? raw : raw.compactMap { w -> CaptionWord? in
                var q = w
                q.text = stripPunctuation(w.text)
                return q.text.isEmpty ? nil : q
            }
            return CaptionCue(start: raw.first!.start, end: raw.last!.end,
                              text: wrap(ws.map(\.text).joined(separator: " "), maxChars: style.maxChars, lines: lines),
                              words: ws)
        }
        if lim.words != nil {
            hold(&cues)
            return cues
        }
        // readable timing: a little tail, minimum length, never overlapping the next cue
        for i in cues.indices {
            var end = cues[i].end + 0.15
            if end - cues[i].start < minDur { end = cues[i].start + minDur }
            if i + 1 < cues.count { end = min(end, cues[i + 1].start - 0.04) }
            cues[i].end = max(end, cues[i].start + 0.1)
        }
        return cues
    }

    /// Few words at a time: up to this long a gap, a caption stays until the next one (fast speech must not blink).
    static let holdGap = 0.5
    /// Every caption gets at least this long, a frame of any video.
    private static let leastShown = 0.05

    /// The timing with a word limit: each caption lasts until the next one, only a real pause stays empty.
    private static func hold(_ cues: inout [CaptionCue]) {
        for i in cues.indices.dropFirst() {
            // words the speech model stamped at the same moment: one after another, none is skipped
            cues[i].start = max(cues[i].start, cues[i - 1].start + leastShown)
        }
        for i in cues.indices {
            let end = max(cues[i].end + 0.15, cues[i].start + 0.4)
            guard i + 1 < cues.count else { cues[i].end = end; continue }
            let next = cues[i + 1].start
            cues[i].end = next - cues[i].end < holdGap ? next : min(end, next)
        }
    }

    /// A line with more words than the style allows, cut into shorter ones that follow each other with no gap, in the
    /// line's own time. The first keeps its id. A line that fits comes back as it is.
    static func limited(_ cue: CaptionCue, style: CaptionStyle) -> [CaptionCue] {
        guard let most = style.maxWords, cue.words.filter({ counts($0.text) }).count > most else { return [cue] }
        let lim = Limits(style)
        let groups = greedyGroups(cue.words, lim)
        guard groups.count > 1 else { return [cue] }
        var out: [CaptionCue] = []
        for (k, ws) in groups.enumerated() {
            var c = cue
            if k > 0 {
                c.id = UUID()
                c.start = max(ws[0].start, out[k - 1].start + leastShown)
                out[k - 1].end = c.start
            }
            c.words = ws
            c.text = wrap(ws.map(\.text).joined(separator: " "), maxChars: style.maxChars, lines: max(1, style.lines))
            c.end = max(cue.end, c.start + leastShown)
            out.append(c)
        }
        return out
    }

    /// Commas and full stops at word ends go (decimal numbers like 2.5 stay).
    static func stripPunctuation(_ w: String) -> String {
        var t = w
        while let l = t.last, ",.…;".contains(l) { t.removeLast() }
        return t
    }

    /// Balanced line breaks; never ends a line on a one-letter preposition.
    static func wrap(_ text: String, maxChars: Int, lines: Int) -> String {
        let words = text.split(separator: " ").map(String.init)
        let flat = words.joined(separator: " ")
        guard flat.count > maxChars, lines >= 2, words.count >= 2 else { return flat }
        if lines == 2 {
            var best: (score: Int, text: String)?
            for k in 1..<words.count {
                let a = words[0..<k].joined(separator: " "), b = words[k...].joined(separator: " ")
                var score = abs(a.count - b.count)
                if max(a.count, b.count) > maxChars { score += 1000 }
                if let l = words[k - 1].last, ",.;:?!…".contains(l) { score -= 6 }
                if noEnd.contains(words[k - 1].lowercased()) { score += 12 }
                if clauseStart.contains(words[k].lowercased()) { score -= 3 }
                if best == nil || score < best!.score { best = (score, a + "\n" + b) }
            }
            return best!.text
        }
        var out: [String] = []
        var line = ""
        for w in words {
            if !line.isEmpty && line.count + 1 + w.count > maxChars { out.append(line); line = w }
            else { line = line.isEmpty ? w : line + " " + w }
        }
        if !line.isEmpty { out.append(line) }
        return out.joined(separator: "\n")
    }
}

/// Your own caption templates, shared by all projects.
enum TemplateStore {
    private static let file = "caption-templates.json"

    private static let seededKey = "presetsSeeded"
    private static let seeded14Key = "presetsSeeded14"
    private static let looks2Key = "presetsLooks14b"
    /// Brainrot (white words, colored spoken word) and Mixed font (write on, spoken word in the second font), 3. 12.
    private static let looks3Key = "presetsLooks14c"
    static let looks3IDs: Set<UUID> = Set(CaptionTemplate.builtIns.filter { $0.name == "Brainrot" || $0.name == "Mixed font" }.map(\.id))
    /// Presets that came after the first 1.4 set, each added once to the list of someone who has it already
    /// (key = remembered once added). A deleted one does not come back.
    static let laterPresets: [(key: String, name: String)] = [
        ("presetsYellowBox", "Yellow Box"),
    ]
    /// Stacked emphasis, Box karaoke and VHS retro (SUBS-02 to 04, 5. 12.): added once to a list seeded before them.
    private static let subs24Key = "presetsSubs02to04"
    static let subs24IDs: [UUID] = CaptionTemplate.builtIns.filter { ["Stacked emphasis", "Box karaoke", "VHS retro"].contains($0.name) }.map(\.id)

    /// Your presets, the starting ones included: they are copied in once, so they can be updated and deleted like
    /// your own (same ids, so captions that use them stay linked).
    static func load() -> [CaptionTemplate] {
        let lists = SyncedLists.shared
        var list = lists.load(CaptionTemplate.self, file)
        let d = UserDefaults.standard
        func store(_ new: [CaptionTemplate], _ how: SyncedLists.How) {
            // one deleted here or on another device doesn't come back; a look you changed isn't touched
            list = new.filter { !lists.isDeleted($0.id.uuidString, file) }
            lists.save(list, file, how)
            CloudPrefs.fileSaved()
        }
        func untouchedOnly(_ new: [CaptionTemplate]) -> [CaptionTemplate] {
            zip(list, new).map { lists.isMarked($0.id.uuidString, file) ? $0 : $1 }
        }
        if !d.bool(forKey: seeded14Key) {
            store(seed(list, hadOldSet: d.bool(forKey: seededKey)), .seeded)
            d.set(true, forKey: seededKey)
            d.set(true, forKey: seeded14Key)
            d.set(true, forKey: looks2Key)
            d.set(true, forKey: looks3Key)
        } else if !d.bool(forKey: looks2Key) {
            store(untouchedOnly(refreshLooks(list)), .seeded)
            d.set(true, forKey: looks2Key)
            d.set(true, forKey: looks3Key)
        } else if !d.bool(forKey: looks3Key) {
            store(untouchedOnly(refreshLooks(list, only: looks3IDs)), .seeded)
            d.set(true, forKey: looks3Key)
        }
        for p in laterPresets where !d.bool(forKey: p.key) {
            store(addPreset(list, named: p.name), .added)
            d.set(true, forKey: p.key)
        }
        if !d.bool(forKey: subs24Key) {
            let more = addMissing(list, ids: subs24IDs)
            if more != list { store(more, .added) }
            d.set(true, forKey: subs24Key)
        }
        return list
    }

    /// Presets that came later, put in after the last starting preset you still have (at the end without one).
    /// A preset already in your list (or one you deleted after it came) is not added twice.
    static func addMissing(_ list: [CaptionTemplate], ids: [UUID]) -> [CaptionTemplate] {
        let adds = ids.filter { id in !list.contains { $0.id == id } }.compactMap { id -> CaptionTemplate? in
            guard var t = CaptionTemplate.builtIns.first(where: { $0.id == id }) else { return nil }
            t.builtIn = false
            return t
        }
        guard !adds.isEmpty else { return list }
        let starters = Set(CaptionTemplate.builtIns.map(\.id))
        var out = list
        let at = (out.lastIndex { starters.contains($0.id) }).map { $0 + 1 } ?? out.count
        out.insert(contentsOf: adds, at: at)
        return out
    }

    /// The 1.4 presets got new looks (fonts, colors, animations; 3. 12. 2026): copies that still carry a preset's
    /// own name take its new look. A copy you renamed keeps yours. Captions already made keep their style.
    static func refreshLooks(_ list: [CaptionTemplate], only: Set<UUID>? = nil) -> [CaptionTemplate] {
        list.map { t in
            guard t.id != CaptionTemplate.cleanID, only?.contains(t.id) ?? true,
                  let fresh = CaptionTemplate.builtIns.first(where: { $0.id == t.id }), fresh.name == t.name else { return t }
            var n = t
            n.style = fresh.style
            return n
        }
    }

    /// A preset that came later, added to your list (at the end) when it is not there yet.
    static func addPreset(_ list: [CaptionTemplate], named name: String) -> [CaptionTemplate] {
        guard var t = CaptionTemplate.builtIns.first(where: { $0.name == name }), !list.contains(where: { $0.id == t.id })
        else { return list }
        t.builtIn = false
        return list + [t]
    }

    /// The 1.4 presets merged into your list. Someone new gets all eight. Someone who had the old three keeps
    /// their own presets and any Clean / Punch / Box they changed (or Clean wherever they left it, or not at all
    /// if they deleted it); untouched Punch and Box copies go, the seven new looks come in after Clean.
    static func seed(_ list: [CaptionTemplate], hadOldSet: Bool) -> [CaptionTemplate] {
        let fresh = CaptionTemplate.builtIns.map { t -> CaptionTemplate in var c = t; c.builtIn = false; return c }
        guard hadOldSet else {
            return fresh.filter { s in !list.contains { $0.id == s.id } } + list
        }
        let legacy = CaptionTemplate.legacyBuiltIns
        let kept = list.filter { t in
            guard t.id == CaptionTemplate.punchID || t.id == CaptionTemplate.boxID,
                  let old = legacy.first(where: { $0.id == t.id }) else { return true }
            return t.style != old.style || t.name != old.name
        }
        let adds = fresh.filter { s in s.id != CaptionTemplate.cleanID && !kept.contains { $0.id == s.id } }
        if let i = kept.firstIndex(where: { $0.id == CaptionTemplate.cleanID }) {
            var out = kept
            out.insert(contentsOf: adds, at: i + 1)
            return out
        }
        return adds + kept
    }

    /// What was put in once is remembered for the Apple ID, so a new device doesn't put back what you deleted.
    static var seedKeys: [String] { [looks2Key, looks3Key, subs24Key] + laterPresets.map(\.key) }

    /// The starting presets as they come with the app, the ones `done` (a key above) says were already put in.
    static func untouched(_ done: (String) -> Bool) -> Set<String> {
        let later = Set(laterPresets.filter { !done($0.key) }.map(\.name))
        return Set(CaptionTemplate.builtIns.compactMap { t -> String? in
            guard done(seeded14Key), !later.contains(t.name), done(subs24Key) || !subs24IDs.contains(t.id) else { return nil }
            var c = t
            c.builtIn = false
            return SyncedLists.tree(c).map(MergeList.print)
        })
    }

    static func save(_ t: [CaptionTemplate]) {
        SyncedLists.shared.save(t, file)
        CloudPrefs.fileSaved()
    }

    static func delete(_ id: UUID) {
        SyncedLists.shared.delete([id.uuidString], file)
        CloudPrefs.fileSaved()
    }
}

// MARK: Captions follow their footage

extension Project {
    /// What is on screen at timeline time t: which clip, and which moment of its source. For a `held` clip (its video
    /// was swapped for another one, played backwards) the moment is its time on the timeline, not in its source.
    func locate(_ t: Double, held: Set<UUID> = []) -> (index: Int, id: UUID, media: String, src: Double)? {
        guard t >= 0, t <= duration + 0.05, let hit = clipIndex(at: min(t, max(0, duration - 1e-4))) else { return nil }
        let c = clips[hit.index]
        return (hit.index, c.id, c.mediaFile, held.contains(c.id) ? t - hit.start : c.retime.source(atLocal: t - hit.start))
    }

    /// Where that moment of footage now sits on the timeline (same clip, or a piece of it after a split).
    func timeline(id: UUID, media: String, src: Double, oldIndex: Int, held: Set<UUID> = []) -> (time: Double, clip: Int)? {
        let starts = clipStarts
        if held.contains(id), let i = clips.firstIndex(where: { $0.id == id }) {
            return (starts[i] + min(max(src, 0), clips[i].duration), i)
        }
        func fits(_ c: Clip) -> Bool { src >= c.inPoint - 0.02 && src <= c.outPoint + 0.02 }
        var pick = clips.firstIndex { $0.id == id && fits($0) }
        // (gaps have no footage: one is never a piece of another)
        if pick == nil, media != Clip.gapFile {
            pick = clips.indices.filter { clips[$0].mediaFile == media && fits(clips[$0]) }
                .min { abs($0 - oldIndex) < abs($1 - oldIndex) }
        }
        guard let i = pick else { return nil }
        let c = clips[i]
        let s = min(max(src, c.inPoint), c.outPoint)
        return (starts[i] + c.retime.local(atSource: s), i)
    }

    /// Where the moment under timeline time `t` sits in `new` (this project after an edit), nil when it was cut out.
    func moved(_ t: Double, to new: Project, held: Set<UUID> = []) -> (time: Double, clip: Int)? {
        locate(t, held: held).flatMap { new.timeline(id: $0.id, media: $0.media, src: $0.src, oldIndex: $0.index, held: held) }
    }

    /// Something that starts at `from` and lasts until `to` lost the footage under its very start: the first moment
    /// under it that is still on the timeline of `new`. Nil when its start is still there, or nothing under it is.
    func firstKept(_ from: Double, _ to: Double, in new: Project, held: Set<UUID> = []) -> Double? {
        func stays(_ t: Double) -> Bool { moved(t + 0.001, to: new, held: held) != nil }
        guard !stays(from) else { return nil }
        let starts = clipStarts
        var times: [Double] = []
        for (k, c) in clips.enumerated() where starts[k] < to && starts[k] + c.duration > from {
            // (in a transition the clip before counts until the middle of it, like in `clipIndex`)
            times.append(k == 0 ? 0 : starts[k] + (starts[k - 1] + clips[k - 1].duration - starts[k]) / 2)
            for n in new.clips where n.mediaFile == c.mediaFile && n.inPoint > c.inPoint && n.inPoint < c.outPoint {
                times.append(starts[k] + c.retime.local(atSource: n.inPoint))
            }
        }
        return times.filter { $0 > from && $0 < to - 0.05 }.sorted().first(where: stays)
    }

    /// Fingerprint of everything that decides where clips sit in time.
    var timingKey: [Double] {
        clips.indices.flatMap { k -> [Double] in
            let c = clips[k]
            return [Double(c.id.hashValue), c.inPoint, c.outPoint, c.duration, overlap(k)]
        }
    }
}

extension Captions {
    /// Moves words and cues along with the footage they belong to after clips were moved, trimmed,
    /// split, sped up or deleted. Speech whose footage is gone is dropped. Manual text edits are kept.
    ///
    /// A line stays as long as one of its words is still said: it starts with the first of them, lasts until the last
    /// one (also over a cut inside it), and the words that were cut out leave its text.
    func remapped(from old: Project, to new: Project, held: Set<UUID> = []) -> Captions {
        func map(_ s: Double, _ e: Double) -> (Double, Double, clip: Int)? {
            let mid = (s + e) / 2
            guard let a = old.locate(min(max(s, 0), mid), held: held),
                  let ns = new.timeline(id: a.id, media: a.media, src: a.src, oldIndex: a.index, held: held) else { return nil }
            // end: same clip, so a speed change stretches it the same way
            var ne = ns.time + (e - s)
            if let b = old.locate(e - 1e-4, held: held), b.id == a.id,
               let t = new.timeline(id: a.id, media: a.media, src: b.src, oldIndex: a.index, held: held), t.clip == ns.clip {
                ne = t.time
            } else {
                let c = new.clips[ns.clip]
                ne = min(ne, new.clipStarts[ns.clip] + c.duration)
            }
            return (ns.time, max(ne, ns.time + 0.04), ns.clip)
        }
        var c = self
        c.words = words.compactMap { w in map(w.start, w.end).map { CaptionWord(extra: w.extra, text: w.text, start: $0.0, end: $0.1, big: w.big) } }
            .sorted { $0.start < $1.start }
        var cues: [CaptionCue] = []
        for q in self.cues {
            let places = q.words.map { map($0.start, $0.end) }
            let kept = places.indices.filter { places[$0] != nil }
            if kept.isEmpty && !q.words.isEmpty { continue }
            var from = max(q.start, 0)
            if old.moved(from, to: new, held: held) == nil {
                guard let t = q.words.isEmpty ? old.firstKept(q.start, q.end, in: new, held: held).map({ $0 + 0.001 }) : q.words[kept[0]].start else { continue }
                from = t
            }
            guard let r = map(from, q.end) else { continue }
            var n = q
            n.start = r.0
            n.end = r.1
            n.words = kept.map { CaptionWord(extra: q.words[$0].extra, text: q.words[$0].text, start: places[$0]!.0, end: places[$0]!.1, big: q.words[$0].big) }
            n.text = q.text(keeping: kept)
            // on to its last word, clip after clip, as long as nothing else got in between
            var at = (old: from, new: r.0, clip: r.clip), whole = true
            func reach(_ was: Double, _ now: Double, _ clip: Int) -> Bool {
                guard now >= at.new - 0.001, clip == at.clip || clip == at.clip + 1 || now - at.new <= was - at.old + 0.05 else { return false }
                at = (was, now, clip)
                return true
            }
            for k in kept where q.words[k].start >= from {
                let m = places[k]!
                guard reach(q.words[k].start, m.0, m.clip) else { whole = false; break }
                n.end = max(n.end, m.1)
            }
            // and to its own end, when that is still there (a line stays a moment longer than its last word)
            if whole, let e = old.moved(q.end - 1e-4, to: new, held: held), reach(q.end, e.time, e.clip) { n.end = max(n.end, e.time) }
            cues.append(n)
        }
        cues.sort { $0.start < $1.start }
        // (few words at a time: they still follow each other with no gap)
        let room = style.maxWords == nil ? 0.02 : 0
        for i in cues.indices.dropLast() where cues[i].end > cues[i + 1].start - room {
            cues[i].end = max(cues[i].start + (room > 0 ? 0.1 : 0.001), cues[i + 1].start - room)
        }
        if style.maxWords != nil {
            for i in cues.indices.dropLast() where cues[i + 1].start - cues[i].end < 0.01 { cues[i].end = cues[i + 1].start }
        }
        c.cues = cues
        c.cuts = cuts?.compactMap { t in map(t - 0.01, t + 0.01).map { $0.0 + 0.01 } }
        return c
    }
}

extension CaptionCue {
    /// The text with only these of its words (a cut took the others). A line someone rewrote, so that it no longer
    /// goes word by word, stays as it is.
    func text(keeping kept: [Int]) -> String {
        guard kept.count < words.count else { return text }
        func plain(_ w: String) -> String { CaptionCutter.stripPunctuation(w).lowercased() }
        let lines = text.split(separator: "\n").map { $0.split(separator: " ").map(String.init) }
        let all = lines.flatMap { $0 }
        guard all.count == words.count, zip(all, words).allSatisfy({ plain($0) == plain($1.text) }) else { return text }
        var k = 0
        return lines.compactMap { line -> String? in
            let left = line.filter { _ in defer { k += 1 }; return kept.contains(k) }
            return left.isEmpty ? nil : left.joined(separator: " ")
        }.joined(separator: "\n")
    }
}

/// Captions made for some clips only (a clip's Captions, Selected clips): every word and line stays inside the
/// clips it was heard in. The speech model stamps a word a little early or late now and then; a word at the very
/// start of a clip used to land just before it and was dropped, and a line's tail ran past the clip's end.
enum CaptionFit {
    /// Ranges sorted, touching or overlapping ones joined (clips next to each other are one stretch).
    static func merged(_ ranges: [ClosedRange<Double>]) -> [ClosedRange<Double>] {
        var out: [ClosedRange<Double>] = []
        for r in ranges.sorted(by: { $0.lowerBound < $1.lowerBound }) {
            if let last = out.last, r.lowerBound <= last.upperBound + 0.01 {
                out[out.count - 1] = last.lowerBound...max(last.upperBound, r.upperBound)
            } else {
                out.append(r)
            }
        }
        return out
    }

    /// The stretch a moment belongs to: the one it overlaps most, else the nearest (nil when none is within `reach`).
    static func home(_ a: Double, _ b: Double, in ranges: [ClosedRange<Double>], reach: Double) -> ClosedRange<Double>? {
        var best: (r: ClosedRange<Double>, score: Double)?
        for r in ranges {
            let overlap = min(b, r.upperBound) - max(a, r.lowerBound)
            // overlap counts positive, a gap negative: the largest wins
            let score = overlap >= 0 ? overlap : -min(abs(r.lowerBound - b), abs(a - r.upperBound))
            if best == nil || score > best!.score { best = (r, score) }
        }
        guard let best, best.score >= -reach else { return nil }
        return best.r
    }

    /// Words kept inside the stretches: each pulled into the one it belongs to; one far from every stretch goes.
    static func words(_ words: [CaptionWord], into ranges: [ClosedRange<Double>], reach: Double = 0.5) -> [CaptionWord] {
        let rs = merged(ranges)
        guard !rs.isEmpty else { return words }
        var out: [CaptionWord] = []
        for w in words {
            guard let r = home(w.start, w.end, in: rs, reach: reach) else { continue }
            var q = w
            let span = r.upperBound - r.lowerBound
            q.start = min(max(w.start, r.lowerBound), r.upperBound - min(0.02, span))
            q.end = min(max(w.end, q.start + min(0.02, span)), r.upperBound)
            if let prev = out.last, q.start < prev.end {
                // pulled onto the word before: they share the time between them
                q.start = min(prev.end, q.end)
            }
            out.append(q)
        }
        return out
    }

    /// Lines kept inside the stretches: a line starts no earlier than its stretch and ends no later (the readable
    /// tail and minimum length never run past the clip).
    static func cues(_ cues: [CaptionCue], into ranges: [ClosedRange<Double>]) -> [CaptionCue] {
        let rs = merged(ranges)
        guard !rs.isEmpty else { return cues }
        return cues.map { c in
            var q = c
            let first = c.words.first.map { ($0.start, $0.end) } ?? (c.start, c.start)
            let last = c.words.last.map { ($0.start, $0.end) } ?? (c.end, c.end)
            if let r = home(first.0, first.1, in: rs, reach: .infinity) { q.start = max(c.start, r.lowerBound) }
            if let r = home(last.0, last.1, in: rs, reach: .infinity) { q.end = min(c.end, r.upperBound) }
            q.end = max(q.end, q.start + 0.05)
            return q
        }
    }
}
