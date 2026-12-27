import Foundation

// Texts with everything captions can do (iOS 1.6 15): their animations, a few words at a time, stacked words, VHS.
//
// A text layer always kept a whole `CaptionStyle`, also the parts nothing drew on a text (its animation, stacked words,
// the VHS look: a caption dragged into the layers brought them along). Those must not come alive in projects made before,
// so a style that is drawn in full says so with `motion`. Without it a text is drawn as it always was. The first change
// in the text's panel switches it over (`editText`), with the parts nobody saw until then cleared away.

/// How a text layer moves and how it is cut, in its style (so presets and Apply to take it along). Nil in every caption
/// track and in texts from before iOS 1.6 15.
struct TextMotion: Codable, Hashable {
    var extra = Extra()
    /// (not in the style's own `anim`: versions before this one would leave odd gaps between the words)
    var anim = CaptionAnim.none
    /// Words a second, for the animations that bring the words in one after another.
    var pace = TextMotion.usualPace
    /// 1 or 2 lines like captions; nil: as typed.
    var lines: Int?
    /// Characters per line; nil: as wide as the frame.
    var chars: Int?

    static let usualPace = 3.0
    static let paces = 0.5...10.0

    init(anim: CaptionAnim = .none) { self.anim = anim }

    enum CodingKeys: String, CodingKey { case extra, anim, pace, lines, chars }

    init(from d: Decoder) throws {
        let c = try d.container(keyedBy: CodingKeys.self)
        anim = ((try? c.decodeIfPresent(CaptionAnim.self, forKey: .anim)) ?? nil) ?? .none
        pace = ((try? c.decodeIfPresent(Double.self, forKey: .pace)) ?? nil) ?? Self.usualPace
        lines = (try? c.decodeIfPresent(Int.self, forKey: .lines)) ?? nil
        chars = (try? c.decodeIfPresent(Int.self, forKey: .chars)) ?? nil
        extra = try c.decode(Extra.self, forKey: .extra)
    }
}

extension CaptionAnim {
    /// The words come in one after another, at the text's pace.
    var bringsWords: Bool {
        switch self {
        case .words, .typewriter, .popWords, .popRows, .wordRise: return true
        case .none, .fade, .pop, .slide, .highlight, .bounce: return false
        }
    }

    /// Goes from word to word over words that are all there: through the whole text while it is on.
    var goesThroughWords: Bool { self == .highlight || self == .bounce }
}

extension CaptionStyle {
    /// A text's style as its panel shows it and as it is drawn: the same as a caption's, with the animation in `anim`.
    var asText: CaptionStyle {
        var s = self
        if let m = motion {
            s.anim = m.anim
            return s
        }
        s.motion = TextMotion()
        s.anim = .none
        s.stacked = nil
        s.vhs = nil
        s.activeColors = nil
        s.wordBox = nil
        s.wordBoxSlide = nil
        s.maxWords = nil
        return s
    }

    /// A change in a text's panel. Nothing changed: the style stays exactly as it was.
    mutating func editText(_ change: (inout CaptionStyle) -> Void) {
        let was = asText
        var s = was
        change(&s)
        guard s != was else { return }
        s.motion = s.motion ?? TextMotion()
        s.motion?.anim = s.anim
        s.anim = .none
        self = s
    }

    /// A caption look on a text: everything but where the text sits, how it is cut and its pace.
    mutating func wear(_ look: CaptionStyle) {
        let own = asText
        editText { s in
            s = look
            s.x = own.x
            s.y = own.y
            s.rotation = own.rotation
            s.behindSubject = own.behindSubject
            s.punctuation = own.punctuation
            s.naturalBreaks = own.naturalBreaks
            s.lines = own.lines
            s.maxChars = own.maxChars
            s.maxWords = own.maxWords
            s.motion = own.motion
        }
    }
}

/// What one text layer knows about its own words (not in the style: another text has other words).
struct TextWords: Codable, Hashable {
    var extra = Extra()
    /// When each word was said, seconds from the start of the layer (a caption dragged into the layers), and how long
    /// the layer was then.
    var starts: [Double]?
    var length: Double?
    /// Stacked words: the ones you made big (true) or small (false) by tapping them.
    var big: [Bool?]?
    /// A piece of a cut text goes on where the piece before it ended: how far into the whole it starts, and how long the
    /// whole is.
    var offset: Double?
    var span: Double?

    var isEmpty: Bool { starts == nil && big == nil && offset == nil && span == nil && extra.isEmpty }
}

extension Overlay {
    /// The text typed again. The words' own times and sizes hold as long as there are as many of them; a piece of a cut
    /// text with new words starts its animation from the beginning.
    mutating func retype(_ text: String) {
        guard case .text(let old) = kind, old != text else { return }
        kind = .text(text)
        guard var w = textWords else { return }
        if TextPlan.words(old).count != TextPlan.words(text).count {
            w.starts = nil
            w.length = nil
            w.big = nil
        }
        w.offset = nil
        w.span = nil
        textWords = w.isEmpty ? nil : w
    }

    /// A change in the text's panel. Another animation starts from the beginning in a piece of a cut text, and a pace
    /// you set takes over from the times the words were said at.
    mutating func restyle(_ change: (inout CaptionStyle) -> Void) {
        let was = style.asText.motion
        style.editText(change)
        restyled(from: was)
    }

    /// A caption preset on the text (see `CaptionStyle.wear`).
    mutating func wear(_ look: CaptionStyle) {
        let was = style.asText.motion
        style.wear(look)
        restyled(from: was)
    }

    /// After the style changed: what the words' times have to do with it.
    mutating func restyled(from was: TextMotion?) {
        let now = style.asText.motion
        if now?.anim != was?.anim { restartWords() }
        if now?.pace != was?.pace, var w = textWords, w.starts != nil {
            w.starts = nil
            w.length = nil
            textWords = w.isEmpty ? nil : w
        }
    }

    /// Another animation: a piece of a cut text plays it from the beginning.
    mutating func restartWords() {
        guard var w = textWords, w.span != nil else { return }
        w.starts = nil
        w.length = nil
        w.offset = nil
        w.span = nil
        textWords = w.isEmpty ? nil : w
    }

    /// The layer now starts `by` seconds later in its own time (cut, or trimmed at the start). `whole`: it was cut out of
    /// a text this long, which goes on over all its pieces.
    mutating func moveWords(by: Double, whole: Double? = nil) {
        guard isText, style.motion != nil, abs(by) > 1e-6 || whole != nil else { return }
        // (without times of its own and not cut before, the words spread over whatever length the layer has)
        guard whole != nil || textWords?.span != nil || textWords?.starts != nil else { return }
        // (nothing in it moves: every piece is simply the text)
        if textWords?.span == nil, textWords?.starts == nil, case .text(let t) = kind,
           TextPlan(t, style: style.asText, words: textWords, duration: duration).still { return }
        var w = textWords ?? TextWords()
        if let whole, w.span == nil { w.span = (w.offset ?? 0) + whole }
        w.offset = (w.offset ?? 0) + by
        textWords = w
    }
}

/// When a text's words come: the text cut into the parts shown one after another, each word with its moment, in seconds
/// from the start of the layer. The parts are captions, so the caption renderer draws them.
struct TextPlan: Hashable {
    var cues: [CaptionCue]
    /// Seconds between two words.
    var step: Double
    /// How far into the text the layer starts (a piece of a cut one).
    var offset: Double
    /// Lines given by the panel (1 or 2): too wide ones shrink instead of wrapping.
    var fixedLines: Bool
    /// Nothing in it ever changes: drawn once, as texts always were.
    var still: Bool

    static func words(_ text: String) -> [String] {
        text.split(whereSeparator: \.isWhitespace).map(String.init)
    }

    /// `style` as `asText` gives it.
    init(_ text: String, style: CaptionStyle, words own: TextWords? = nil, duration: Double) {
        let motion = style.motion ?? TextMotion()
        let text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        // the words, and whether you broke the line in front of each one
        var tokens: [(text: String, newLine: Bool)] = []
        for line in text.components(separatedBy: "\n") {
            for (k, w) in Self.words(line).enumerated() { tokens.append((w, k == 0 && !tokens.isEmpty)) }
        }
        let parts = Self.parts(tokens, most: style.maxWords, motion)
        offset = own?.offset ?? 0
        let total = max(own?.span ?? duration + offset, 0.05)
        let n = tokens.count

        // when each word comes
        let colors = style.activeColors?.isEmpty == false && !style.anim.bringsWords && parts.count == 1
        let through = style.anim.goesThroughWords || colors
        let room = through || parts.count > 1 ? total : total * 0.8
        var step = room / Double(max(n, 1))
        if !through { step = min(step, 1 / max(motion.pace, 0.05)) }
        var starts = (0..<n).map { Double($0) * step }
        if let said = own?.starts, said.count == n, n > 0 {
            // as they were said; a layer made shorter since plays them faster, so they all fit
            let k = own?.length.map { min(1, total / max($0, 0.05)) } ?? 1
            starts = said.map { $0 * k }
            step = min(step, 0.3)
        }
        self.step = step

        let big = own?.big.flatMap { $0.count == n ? $0 : nil }
        var out: [CaptionCue] = []
        for (k, r) in parts.enumerated() {
            let from = k == 0 ? 0 : max(starts[r.lowerBound], out[k - 1].start + 0.02)
            if k > 0 { out[k - 1].end = from }
            let ws = r.map { i in
                CaptionWord(text: tokens[i].text, start: i == r.lowerBound ? from : starts[i], end: starts[i] + step, big: big?[i])
            }
            out.append(CaptionCue(id: Self.noID, start: from, end: max(total, from + 0.05), text: Self.laid(Array(tokens[r]), motion), words: ws))
        }
        cues = out
        fixedLines = motion.lines != nil
        still = parts.count <= 1 && style.anim == .none && !colors && style.vhs != true
    }

    private static let noID = UUID(uuidString: "00000000-0000-0000-0000-000000000000")!

    /// The part on screen `t` seconds into the text.
    func index(at t: Double) -> Int { max(0, cues.lastIndex { $0.start <= t } ?? 0) }

    /// How long the letters of a part take to type.
    func typing(_ k: Int) -> Double {
        let c = cues[k]
        return min(c.end - c.start, max((c.words.last?.start ?? c.start) - c.start + step, 0.05))
    }

    /// When everything of the part at `t` is there (the panel shows the text then), seconds into the text.
    func shown(at t: Double, _ anim: CaptionAnim) -> ClosedRange<Double> {
        let c = cues[index(at: t)]
        let mid = (c.start + c.end) / 2
        var lo = c.start + (anim == .none ? 0 : 0.25), hi = c.end - 0.15
        if anim.bringsWords { lo = (c.words.last?.start ?? mid) + (anim == .wordRise ? CaptionRenderer.riseTime : anim == .typewriter ? step : 0.3) }
        if lo > hi { lo = min(lo, c.end - 0.01); hi = lo }
        return lo...hi
    }

    // MARK: Cutting

    /// The text's words in the parts that show one after another: as many as the panel allows at once, and with 1 or 2
    /// lines as many characters as fit in them.
    private static func parts(_ tokens: [(text: String, newLine: Bool)], most: Int?, _ m: TextMotion) -> [Range<Int>] {
        guard !tokens.isEmpty else { return [] }
        let chars = m.lines.flatMap { l in m.chars.map { $0 * l } }
        guard most != nil || chars != nil else { return [0..<tokens.count] }
        var out: [Range<Int>] = []
        var from = 0, words = 0, length = 0
        for (i, t) in tokens.enumerated() {
            let counts = CaptionCutter.counts(t.text)
            let tooMany = counts && words >= (most ?? .max)
            let tooLong = length + 1 + t.text.count > (chars ?? .max)
            if i > from, tooMany || tooLong {
                out.append(from..<i)
                from = i
                words = 0
                length = 0
            }
            if counts { words += 1 }
            length += (length > 0 ? 1 : 0) + t.text.count
        }
        out.append(from..<tokens.count)
        return out
    }

    /// A part's words on their lines.
    private static func laid(_ tokens: [(text: String, newLine: Bool)], _ m: TextMotion) -> String {
        if let lines = m.lines {
            let flat = tokens.map(\.text).joined(separator: " ")
            // (two lines and no length given: always two)
            return CaptionCutter.wrap(flat, maxChars: m.chars ?? (lines == 1 ? .max : 1), lines: lines)
        }
        var lines: [String] = []
        for (k, t) in tokens.enumerated() {
            if let last = lines.last, k > 0, !t.newLine, last.count + 1 + t.text.count <= m.chars ?? .max {
                lines[lines.count - 1] = last + " " + t.text
            } else {
                lines.append(t.text)
            }
        }
        return lines.joined(separator: "\n")
    }
}
