import CoreImage
import UIKit
import CoreText

/// Captions of the open project, read by the compositor for each frame (live edits, no rebuild).
final class CaptionStore: @unchecked Sendable {
    static let shared = CaptionStore()
    private let lock = NSLock()
    private var tracks: [Captions] = []

    func update(_ c: [Captions]) {
        lock.lock()
        tracks = c
        lock.unlock()
        CaptionRenderer.shared.clearCache()
    }

    /// Every caption track, drawn first to last.
    var all: [Captions] {
        lock.lock()
        defer { lock.unlock() }
        return tracks
    }
}

/// Draws a caption cue into an image (UIKit text drawing is thread-safe) and animates it with Core Image.
final class CaptionRenderer: @unchecked Sendable {
    static let shared = CaptionRenderer()
    private let lock = NSLock()
    private var cache: [String: CIImage] = [:]
    private var rowTexts: [String: String] = [:]
    /// Bytes of the pictures in it, and the most there may be.
    private var cached = 0
    private static let cacheLimit = 160_000_000

    func clearCache() {
        lock.lock()
        cache.removeAll()
        cached = 0
        lock.unlock()
    }

    /// The caption layer for time t, already positioned on a canvas of `size` (Core Image, y-up).
    func overlay(_ caps: Captions, at t: Double, canvas size: CGSize) -> CIImage? {
        guard let at = caps.cueIndex(at: t), caps.cues[at].disabled != true, !caps.cues[at].isBlank else { return nil }
        let cue = caps.cues[at]
        let style = caps.style
        guard let look = look(cue, style: style, at: t, canvas: size, joins: caps.joins(at), fewWords: style.maxWords != nil,
                              key: "\(cue.id)", wordOffset: {
            // word colors run on along the whole track, not from the first word of each caption
            caps.cues.firstIndex(where: { $0.id == cue.id }).map { ci in caps.cues[..<ci].reduce(0) { $0 + $1.words.count } } ?? 0
        }) else { return nil }
        var out = look.picture
        let fontPixels = CGFloat(style.size) * min(size.width, size.height)
        if style.vhs == true { out = Self.vhsLook(out, t: t, fontSize: fontPixels) }

        // place: style.x from the center, style.y from the top
        let e = out.extent
        let cx = size.width / 2 + style.x * size.width, cy = size.height * (1 - style.y)
        let jitter = style.vhs == true ? Self.vhsJitter(t, fontSize: fontPixels) : 0
        out = out.transformed(by: CGAffineTransform(translationX: cx - e.width / 2 - e.minX + jitter, y: cy - e.height / 2 - e.minY))
        let alpha = look.alpha, scale = look.scale, dy = look.dy
        if abs(scale - 1) > 0.001 || dy != 0 {
            out = out.transformed(by: CGAffineTransform(translationX: -cx, y: -cy)
                .concatenating(CGAffineTransform(scaleX: scale, y: scale))
                .concatenating(CGAffineTransform(translationX: cx, y: cy - dy)))
        }
        if abs(style.rotation) > 0.0001 {
            // Core Image is y-up: a clockwise turn on screen is a negative angle
            out = out.transformed(by: CGAffineTransform(translationX: -cx, y: -cy)
                .concatenating(CGAffineTransform(rotationAngle: -style.rotation))
                .concatenating(CGAffineTransform(translationX: cx, y: cy)))
        }
        if alpha < 0.999 {
            out = out.applyingFilter("CIColorMatrix", parameters: ["inputAVector": CIVector(x: 0, y: 0, z: 0, w: max(0, alpha))])
        }
        return out
    }

    /// A text layer that moves or shows a few words at a time, `t` seconds into its text (`TextPlan`). `box`: where the
    /// text itself sits in the picture; what moves (Slide up, Pop, VHS) may reach past it. `clock`: the timeline's time.
    func text(_ plan: TextPlan, style: CaptionStyle, at t: Double, clock: Double, canvas size: CGSize) -> (picture: CIImage, box: CGRect)? {
        guard !plan.cues.isEmpty else { return nil }
        let k = plan.index(at: t)
        var cue = plan.cues[k]
        let few = plan.cues.count > 1
        let offset = plan.cues[..<k].reduce(0) { $0 + $1.words.count }
        // Pop rows goes by the rows as they are on screen, also where the frame's edge made them
        if style.anim == .popRows, style.stacked != true, !plan.fixedLines { cue.text = rows(cue.text, style: style, canvas: size) }
        let marks = cue.words.contains { $0.big != nil } ? cue.words.map { $0.big.map { $0 ? "1" : "0" } ?? "-" }.joined() : ""
        guard let look = look(cue, style: style, at: min(max(t, cue.start), cue.end - 0.0001), canvas: size,
                              joins: (k > 0, k + 1 < plan.cues.count), fewWords: few,
                              key: "text|\(cue.text)|\(marks)|\(plan.fixedLines)|\(offset)", typing: plan.typing(k),
                              wrap: !plan.fixedLines, wordOffset: { offset }) else { return nil }
        let box = look.picture.extent
        var out = look.picture
        if style.vhs == true {
            let fontPixels = CGFloat(style.size) * min(size.width, size.height)
            out = Self.vhsLook(out, t: clock, fontSize: fontPixels)
                .transformed(by: CGAffineTransform(translationX: Self.vhsJitter(clock, fontSize: fontPixels), y: 0))
        }
        if abs(look.scale - 1) > 0.001 || look.dy != 0 {
            out = out.transformed(by: CGAffineTransform(translationX: -box.midX, y: -box.midY)
                .concatenating(CGAffineTransform(scaleX: look.scale, y: look.scale))
                .concatenating(CGAffineTransform(translationX: box.midX, y: box.midY - look.dy)))
        }
        if look.alpha < 0.999 {
            out = out.applyingFilter("CIColorMatrix", parameters: ["inputAVector": CIVector(x: 0, y: 0, z: 0, w: max(0, look.alpha))])
        }
        return (out, box)
    }

    /// The text with a line break where the frame's edge makes one.
    private func rows(_ text: String, style: CaptionStyle, canvas: CGSize) -> String {
        let key = "\(text)|\(style.hashValue)|\(Int(canvas.width))x\(Int(canvas.height))"
        lock.lock()
        let known = rowTexts[key]
        lock.unlock()
        if let known { return known }
        let maxWidth = canvas.width * 0.88
        var size = CGFloat(style.size) * min(canvas.width, canvas.height)
        func width(_ s: String) -> CGFloat {
            let shown = style.caps ? s.uppercased() : s
            return (shown as NSString).size(withAttributes: [.font: Self.uiFont(style, size: size), .kern: CGFloat(style.tracking) * size]).width
        }
        let widest = text.split(whereSeparator: \.isWhitespace).map { width(String($0)) }.max() ?? 0
        if widest > maxWidth { size *= maxWidth / widest }
        let out = text.components(separatedBy: "\n").flatMap { Self.wrapped($0, maxWidth: maxWidth, width: width) }.joined(separator: "\n")
        lock.lock()
        if rowTexts.count > 60 { rowTexts.removeAll() }
        rowTexts[key] = out
        lock.unlock()
        return out
    }

    /// A caption (or a part of a text) at one moment: its picture, and how the whole of it moves.
    private struct Look {
        var picture: CIImage
        var alpha = 1.0, scale = 1.0, dy = 0.0
    }

    /// `joins`: it takes over right from the one before it, hands over right to the next. `fewWords`: made to show a few
    /// words at a time. `typing`: how long the letters take to type (nil: as long as captions do). `key`: names this text
    /// in the cache.
    private func look(_ cue: CaptionCue, style: CaptionStyle, at t: Double, canvas size: CGSize, joins: (before: Bool, after: Bool),
                      fewWords: Bool, key name: String, typing: Double? = nil, wrap: Bool = false, wordOffset: () -> Int) -> Look? {
        let local = t - cue.start
        let dur = max(cue.end - cue.start, 0.01)

        // which words are spoken / revealed
        let spoken = cue.words.lastIndex { $0.start <= t } ?? -1
        var active: Int? = nil
        var visibleWords: Int? = nil
        var visibleFraction: Double? = nil
        switch style.anim {
        case .highlight: active = max(0, spoken)
        case .words: visibleWords = max(1, spoken + 1)
        case .typewriter: visibleFraction = min(1, local / (typing ?? max(min(dur * 0.7, 1.6), 0.2)))
        case .popWords: visibleWords = max(1, spoken + 1)
        case .wordRise: visibleWords = cue.words.isEmpty ? nil : max(1, spoken + 1)
        case .popRows:
            // the row of the spoken word and the ones before it (Stacked emphasis: its rows, else the lines)
            let starts = Self.rowStarts(cue, style)
            let r = starts.lastIndex { $0 <= max(0, spoken) } ?? 0
            visibleWords = r + 1 < starts.count ? starts[r + 1] : Int.max
        default: break
        }
        // the spoken word counts for more than Highlight: its own color (Brainrot) and the second font (Mixed font)
        // (Mixed font keeps its second font on fixed words, it does not follow the spoken word: Krystof 5. 12.)
        if active == nil, style.activeColors?.isEmpty == false { active = max(0, spoken) }
        // (a long text goes letter by letter too)
        let letters = max(cue.text.count, 1)
        let typeSteps = typing == nil ? 40 : max(40, letters)
        var typeStep = visibleFraction.map { Int(($0 * Double(typeSteps)).rounded()) }
        if fewWords, style.anim == .typewriter {
            // few words at a time: typed within the time they have, with a letter there from the start
            let p = min(1, local / max(min(dur * 0.6, typing ?? 1.6), 0.03))
            typeStep = max(Int((p * Double(typeSteps)).rounded()), Int((Double(typeSteps) / Double(letters)).rounded(.up)))
        }

        // one word moving on its own: Bounce (the spoken word jumps), Pop words (the newest word pops in),
        // Highlight with a word box (box and word pop onto the spoken word)
        var fxWord: Int? = nil
        var fxStep = -1
        let boxPop = style.anim == .highlight && style.wordBox == true && style.wordBoxSlide != true
        if style.anim == .popRows, style.stacked == true {
            // Stacked emphasis: the newest row pops in (fx counts rows here, not words)
            let starts = Self.rowStarts(cue, style)
            let r = starts.lastIndex { $0 <= max(0, spoken) } ?? 0
            let since = t - (starts.indices.contains(r) && cue.words.indices.contains(starts[r]) ? cue.words[starts[r]].start : cue.start)
            if since >= 0, since < Self.popTime {
                fxWord = r
                fxStep = min(Self.fxSteps - 1, Int(since / Self.popTime * Double(Self.fxSteps)))
            }
        } else if style.anim == .bounce || style.anim == .popWords || boxPop {
            let k = max(0, spoken)
            let since = t - (spoken >= 0 && spoken < cue.words.count ? cue.words[spoken].start : cue.start)
            let length = style.anim == .bounce ? Self.bounceTime : boxPop ? Self.boxPopTime : Self.popTime
            if since >= 0, since < length {
                fxWord = k
                fxStep = min(Self.fxSteps - 1, Int(since / length * Double(Self.fxSteps)))
            }
        }

        // Box karaoke: the word box slides over from the word before
        var slideStep = -1
        if style.anim == .highlight, style.wordBox == true, style.wordBoxSlide == true, spoken >= 1, spoken < cue.words.count {
            let since = t - cue.words[spoken].start
            if since >= 0, since < Self.slideTime {
                slideStep = min(Self.fxSteps - 1, Int(since / Self.slideTime * Double(Self.fxSteps)))
            }
        }

        // Word rise: the words still on their way up, each with its own step along the rise
        var rise: [Int: Int] = [:]
        if style.anim == .wordRise, style.stacked != true {
            if cue.words.isEmpty {
                // no word timings: the whole line rises at once, word by word drawn the same
                let n = cue.text.split(whereSeparator: { $0 == " " || $0 == "\n" }).count
                let since = t - cue.start
                if since >= 0, since < Self.riseTime {
                    let st = min(Self.riseSteps - 1, Int(since / Self.riseTime * Double(Self.riseSteps)))
                    for i in 0..<n { rise[i] = st }
                }
            } else {
                for i in 0...max(0, spoken) where i < cue.words.count {
                    // the first word shows from the caption's start (like Word by word), the rest when said
                    var since = t - (i == 0 ? min(cue.start, cue.words[0].start) : cue.words[i].start)
                    // (one word right after another: a frame on its way already, or the picture would be empty for one)
                    if i == 0, joins.before { since += 1.0 / 60 }
                    if since >= 0, since < Self.riseTime {
                        rise[i] = min(Self.riseSteps - 1, Int(since / Self.riseTime * Double(Self.riseSteps)))
                    }
                }
            }
        }
        let riseKey = rise.keys.sorted().map { "\($0)@\(rise[$0]!)" }.joined(separator: ",")

        let key = "\(name)|\(style.hashValue)|\(Int(size.width))x\(Int(size.height))|\(active ?? -1)|\(visibleWords ?? -1)|\(typeStep ?? -1)|\(fxWord ?? -1)|\(fxStep)|\(slideStep)|\(riseKey)"
        lock.lock()
        var img = cache[key]
        lock.unlock()
        if img == nil {
            let offset = style.wordColors != nil || style.activeColors != nil ? wordOffset() : 0
            img = render(cue, style: style, canvas: size, active: active, visibleWords: visibleWords,
                         visibleFraction: typeStep.map { Double($0) / Double(typeSteps) },
                         fx: fxWord.map { ($0, (Double(fxStep) + 0.5) / Double(Self.fxSteps)) }, wordOffset: offset, wrap: wrap,
                         slide: slideStep >= 0 ? (spoken - 1, Double(slideStep + 1) / Double(Self.fxSteps)) : nil,
                         rise: rise.mapValues { (Double($0) + 0.5) / Double(Self.riseSteps) })
            if let img {
                lock.lock()
                // (big texts are big pictures: the cache holds so many of them, not just so many)
                let bytes = Int(img.extent.width * img.extent.height) * 4
                if cache.count > 300 || cached + bytes > Self.cacheLimit { cache.removeAll(); cached = 0 }
                cache[key] = img
                cached += bytes
                lock.unlock()
            }
        }
        guard let picture = img else { return nil }

        // entrance / exit animation
        // (few words at a time: no fading where one caption takes over from another, fast speech would blink)
        let moveIn = min(1, local / 0.18)
        let inT = joins.before ? 1 : moveIn, outT = joins.after ? 1 : min(1, (cue.end - t) / 0.12)
        var alpha = 1.0, scale = 1.0, dy = 0.0
        switch style.anim {
        case .fade, .highlight, .typewriter, .bounce:
            alpha = min(inT, outT)
        case .pop:
            let p = min(1, local / 0.22)
            scale = p < 0.6 ? 0.55 + (p / 0.6) * 0.6 : 1.15 - ((p - 0.6) / 0.4) * 0.15
            alpha = joins.before ? 1 : min(1, local / 0.08)
        case .slide:
            let p = 1 - pow(1 - moveIn, 3)
            dy = Double(size.height) * 0.035 * (1 - p)
            alpha = min(joins.before ? 1 : p, outT)
        case .words, .popWords, .popRows, .wordRise, .none:
            break
        }
        return Look(picture: picture, alpha: alpha, scale: scale, dy: dy)
    }

    /// Word rise: how long a word takes to rise into place, and in how many steps (the pictures are cached per step).
    static let riseTime = 0.6
    private static let riseSteps = 36
    /// Word rise's curve (0...1 over the rise, 0...1 out): a very fast start that settles softly into place, like a
    /// strong ease out in DaVinci (about 0.65 after the first frame, 0.9 after a quarter, then a long soft settle).
    static func riseEase(_ u: Double) -> Double {
        let x = min(max(u, 0), 1)
        let k = 30.0
        return (1 - 1 / (1 + k * x)) / (1 - 1 / (1 + k))
    }

    private static let bounceTime = 0.3
    private static let popTime = 0.24
    private static let boxPopTime = 0.26
    /// How long the Box karaoke box takes to slide to the next word.
    private static let slideTime = 0.16
    /// Stacked emphasis: the small words' size (of the big ones) and weight.
    static let stackSmallScale: CGFloat = 0.38
    static let stackSmallWeight = 500.0
    /// Stacked emphasis: how far the rows step sideways, fraction of the big letter size.
    static let stackStagger: CGFloat = 0.45
    private static let ciContext = CIContext()

    /// The first word of every row: Stacked emphasis rows, else the caption's lines.
    static func rowStarts(_ cue: CaptionCue, _ style: CaptionStyle) -> [Int] {
        if style.stacked == true {
            let words = cue.text.split(whereSeparator: { $0 == " " || $0 == "\n" }).map(String.init)
            let marks: [Bool?] = cue.words.count == words.count ? cue.words.map(\.big) : []
            return CaptionStyle.stackRows(CaptionStyle.bigWords(words, marks: marks)).compactMap(\.first)
        }
        var out: [Int] = []
        var n = 0
        for line in cue.text.components(separatedBy: "\n") {
            let c = line.split(separator: " ").count
            if c > 0 { out.append(n); n += c }
        }
        return out.isEmpty ? [0] : out
    }

    /// VHS retro's tape damage on a caption picture: a soft blur, red and blue fringes pulled apart sideways,
    /// scanlines and a little noise that changes 15 times a second (fixed by the time, so export matches preview).
    static func vhsLook(_ img: CIImage, t: Double, fontSize: CGFloat) -> CIImage {
        let e = img.extent
        let soft = img.clampedToExtent().applyingGaussianBlur(sigma: Double(fontSize) * 0.012).cropped(to: e)
        let zero = CIVector(x: 0, y: 0, z: 0, w: 0)
        func only(_ r: Bool, _ g: Bool, _ b: Bool) -> CIImage {
            soft.applyingFilter("CIColorMatrix", parameters: [
                "inputRVector": r ? CIVector(x: 1, y: 0, z: 0, w: 0) : zero,
                "inputGVector": g ? CIVector(x: 0, y: 1, z: 0, w: 0) : zero,
                "inputBVector": b ? CIVector(x: 0, y: 0, z: 1, w: 0) : zero,
                "inputAVector": CIVector(x: 0, y: 0, z: 0, w: 1),
            ])
        }
        let shift = max(1, fontSize * 0.04)
        let red = only(true, false, false).transformed(by: CGAffineTransform(translationX: shift, y: 0))
        let blue = only(false, false, true).transformed(by: CGAffineTransform(translationX: -shift, y: 0))
        var out = red.applyingFilter("CIMaximumCompositing", parameters: [kCIInputBackgroundImageKey: only(false, true, false)])
        out = blue.applyingFilter("CIMaximumCompositing", parameters: [kCIInputBackgroundImageKey: out])
        let area = out.extent
        // scanlines: thin darker rows across the letters only
        if let stripes = CIFilter(name: "CIStripesGenerator", parameters: [
            "inputColor0": CIColor(red: 1, green: 1, blue: 1), "inputColor1": CIColor(red: 0.7, green: 0.7, blue: 0.7),
            "inputWidth": max(1, fontSize * 0.045), "inputSharpness": 0.6,
        ])?.outputImage {
            let rows = stripes.transformed(by: CGAffineTransform(rotationAngle: .pi / 2)).cropped(to: area)
            out = rows.applyingFilter("CIMultiplyCompositing", parameters: [kCIInputBackgroundImageKey: out])
                .applyingFilter("CISourceInCompositing", parameters: [kCIInputBackgroundImageKey: out])
        }
        // noise, a new grain 15 times a second
        if let grain = CIFilter(name: "CIRandomGenerator")?.outputImage {
            let b = Int((t * 15).rounded(.down))
            let one = CIVector(x: 1, y: 0, z: 0, w: 0)
            let noise = grain
                .transformed(by: CGAffineTransform(translationX: CGFloat((b &* 97) % 997), y: CGFloat((b &* 61) % 991)))
                .applyingFilter("CIColorMatrix", parameters: ["inputRVector": one, "inputGVector": one, "inputBVector": one,
                                                              "inputAVector": CIVector(x: 0, y: 0, z: 0, w: 0.12)])
                .cropped(to: area)
            out = noise.applyingFilter("CISourceAtopCompositing", parameters: [kCIInputBackgroundImageKey: out])
        }
        return out.cropped(to: area)
    }

    /// VHS retro's sideways jitter at time t in pixels: a tiny wobble, now and then a bigger kick (fixed by the time).
    static func vhsJitter(_ t: Double, fontSize: CGFloat) -> CGFloat {
        let b = Int((t * 15).rounded(.down))
        var z = UInt64(bitPattern: Int64(b)) &+ 0x9E37_79B9_7F4A_7C15
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        z ^= z >> 31
        let u = Double(z % 2001) / 1000 - 1            // -1 ... 1
        let kick = z % 9 == 0 ? 0.045 : 0.01
        return CGFloat(u * kick) * fontSize
    }
    private static let fxSteps = 12
    /// The second font (Mixed font) is drawn a little bigger: serif italics look small next to a sans.
    static let mixScale: CGFloat = 1.18

    /// How far a moving word is lifted (fraction of the font size) and how big it is, at phase 0...1.
    private static func wordFx(_ anim: CaptionAnim, _ p: Double) -> (lift: Double, scale: Double) {
        switch anim {
        case .bounce:
            let s = sin(.pi * min(max(p, 0), 1))
            return (0.22 * s, 1 + 0.16 * s)
        case .highlight:
            // the word box and its word pop: quick growth past full size, then a smooth settle
            let q = min(max(p, 0), 1)
            if q < 0.4 {
                let a = q / 0.4
                return (0, 0.78 + 0.36 * (1 - (1 - a) * (1 - a)))
            }
            let b = (q - 0.4) / 0.6
            return (0, 1.14 - 0.14 * b * b * (3 - 2 * b))
        case .popWords:
            let scale = p < 0.6 ? 0.5 + (p / 0.6) * 0.65 : 1.15 - ((p - 0.6) / 0.4) * 0.15
            return (0, scale)
        default:
            return (0, 1)
        }
    }

    /// A preset's look as a still picture (the preset cards): the sample text drawn by the real renderer, the
    /// second word lit when the preset highlights the spoken word. `fontPixels` is the letter size in pixels.
    func sample(_ style: CaptionStyle, text: String, fontPixels: CGFloat = 66) -> UIImage? {
        var s = style
        s.rotation = 0
        let side = fontPixels / CGFloat(max(style.size, 0.01))
        var cue = CaptionCue(start: 0, end: 1, text: text, words: [])
        if style.stacked == true {
            // the card shows one big and one small word
            let parts = text.split(separator: " ").map(String.init)
            cue.words = parts.enumerated().map { i, w in CaptionWord(text: w, start: 0, end: 1, big: i == 0) }
        }
        let active: Int? = style.anim == .highlight || style.activeColors?.isEmpty == false ? 1 : nil
        let img = image(cue, style: s, canvas: CGSize(width: side, height: side), active: active, visibleWords: nil,
                        visibleFraction: nil, fx: nil, wordOffset: 0)
        guard style.vhs == true, let cg = img?.cgImage else { return img }
        let look = Self.vhsLook(CIImage(cgImage: cg), t: 0, fontSize: fontPixels)
        guard let out = Self.ciContext.createCGImage(look, from: look.extent) else { return img }
        return UIImage(cgImage: out)
    }

    /// A text overlay: the same drawing as captions, any text, no animation.
    func textImage(_ text: String, style: CaptionStyle, canvas: CGSize) -> CIImage? {
        let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty else { return nil }
        let cue = CaptionCue(start: 0, end: 1, text: t, words: [])
        return render(cue, style: style, canvas: canvas, active: nil, visibleWords: nil, visibleFraction: nil,
                      fx: nil, wordOffset: 0, wrap: true)
    }

    /// The style's font: a font that comes with the app when one is picked, else the built-in kind.
    static func uiFont(_ s: CaptionStyle, size: CGFloat) -> UIFont {
        if let n = s.fontName, let f = FontCatalog.font(n, weight: s.fontWeight, size: size) { return f }
        return uiFont(s.font, size: size)
    }

    static func uiFont(_ f: CaptionFont, size: CGFloat) -> UIFont {
        func named(_ n: String, _ w: UIFont.Weight) -> UIFont { UIFont(name: n, size: size) ?? .systemFont(ofSize: size, weight: w) }
        switch f {
        case .heavy: return .systemFont(ofSize: size, weight: .heavy)
        case .rounded:
            let base = UIFont.systemFont(ofSize: size, weight: .black)
            return base.fontDescriptor.withDesign(.rounded).map { UIFont(descriptor: $0, size: size) } ?? base
        case .condensed: return named("HelveticaNeue-CondensedBlack", .black)
        case .avenir: return named("AvenirNext-Heavy", .heavy)
        case .futura: return named("Futura-Bold", .bold)
        case .serif:
            let base = UIFont.systemFont(ofSize: size, weight: .bold)
            return base.fontDescriptor.withDesign(.serif).map { UIFont(descriptor: $0, size: size) } ?? base
        case .typewriter: return named("AmericanTypewriter-Bold", .bold)
        case .mono: return .monospacedSystemFont(ofSize: size, weight: .bold)
        }
    }

    /// Outlines of the visible letters of one line (hidden letters, drawn in clear, are left out),
    /// in UIKit coordinates with the line starting at x on the given baseline.
    private static func glyphPath(_ line: CTLine, x: CGFloat, baseline: CGFloat) -> CGPath? {
        let path = CGMutablePath()
        let runs = CTLineGetGlyphRuns(line) as? [CTRun] ?? []
        for run in runs {
            let attrs = CTRunGetAttributes(run) as NSDictionary
            if let c = attrs[NSAttributedString.Key.foregroundColor] as? UIColor, c.cgColor.alpha == 0 { continue }
            guard let fontRef = attrs[NSAttributedString.Key.font] else { continue }
            let font = fontRef as! CTFont
            let n = CTRunGetGlyphCount(run)
            var glyphs = [CGGlyph](repeating: 0, count: n)
            var positions = [CGPoint](repeating: .zero, count: n)
            CTRunGetGlyphs(run, CFRange(location: 0, length: n), &glyphs)
            CTRunGetPositions(run, CFRange(location: 0, length: n), &positions)
            for k in 0..<n {
                var t = CGAffineTransform(a: 1, b: 0, c: 0, d: -1, tx: x + positions[k].x, ty: baseline - positions[k].y)
                if let g = CTFontCreatePathForGlyph(font, glyphs[k], &t) { path.addPath(g) }
            }
        }
        return path.isEmpty ? nil : path
    }

    /// One line broken into lines no wider than `maxWidth`, at spaces (a word longer than that keeps its own line).
    static func wrapped(_ line: String, maxWidth: CGFloat, width: (String) -> CGFloat) -> [String] {
        let words = line.split(separator: " ", omittingEmptySubsequences: true).map(String.init)
        guard !words.isEmpty else { return [] }
        var out: [String] = []
        var current = ""
        for w in words {
            let next = current.isEmpty ? w : current + " " + w
            if current.isEmpty || width(next) <= maxWidth {
                current = next
            } else {
                out.append(current)
                current = w
            }
        }
        out.append(current)
        return out
    }

    private func color(_ c: RGBA) -> UIColor { UIColor(red: c.r, green: c.g, blue: c.b, alpha: c.a) }

    /// Where the letter at a string index starts in a line (its glyph's own position: the caret offset CoreText
    /// gives leaves out the extra room set on the space before it). Past the last letter: the line's end.
    static func glyphX(_ line: CTLine, _ index: Int) -> CGFloat {
        for run in CTLineGetGlyphRuns(line) as? [CTRun] ?? [] {
            let n = CTRunGetGlyphCount(run)
            guard n > 0 else { continue }
            var idx = [CFIndex](repeating: 0, count: n)
            var pos = [CGPoint](repeating: .zero, count: n)
            CTRunGetStringIndices(run, CFRange(location: 0, length: n), &idx)
            CTRunGetPositions(run, CFRange(location: 0, length: n), &pos)
            if let k = idx.firstIndex(of: index) { return pos[k].x }
        }
        return CGFloat(CTLineGetTypographicBounds(line, nil, nil, nil))
    }

    /// Room a tight box (Cinematic 2) leaves around the letters, fractions of the font size.
    static let tightPad = (x: CGFloat(0.18), y: CGFloat(0.1))

    /// The room a tight box leaves around the letters for this style.
    static func boxPad(_ style: CaptionStyle) -> (x: CGFloat, y: CGFloat) {
        (style.boxPadX.map { CGFloat($0) } ?? tightPad.x, style.boxPadY.map { CGFloat($0) } ?? tightPad.y)
    }

    /// A tight box around one line: from the top of its capitals (or its tallest letter, accents included) to the
    /// baseline (or its lowest descender), plus a little room. UIKit coordinates, line starting at x on the baseline.
    /// `pad`: the room around the letters (Yellow Box sets its own), else `tightPad`.
    static func tightBox(_ line: CTLine, x: CGFloat, baseline: CGFloat, font: UIFont, fontSize: CGFloat,
                         pad: (x: CGFloat, y: CGFloat) = tightPad) -> CGRect {
        let b = CTLineGetBoundsWithOptions(line, .useGlyphPathBounds)
        let up = max(b.maxY, font.capHeight), down = max(-b.minY, 0)
        let px = pad.x * fontSize, py = pad.y * fontSize
        let left = b.isEmpty ? 0 : b.minX, right = b.isEmpty ? 0 : b.maxX
        return CGRect(x: x + left - px, y: baseline - up - py, width: right - left + px * 2, height: up + down + py * 2)
    }

    /// Renders the text block (all lines, optional box per line) to a CIImage, origin at 0,0.
    /// `wrap` (text layers): the text is a box as wide as the frame (less a margin): long lines wrap onto the next
    /// line and Size makes the letters bigger, only a single word wider than the box shrinks. Without it
    /// (captions, cut into lines already) a line too wide shrinks the whole text.
    private func render(_ cue: CaptionCue, style: CaptionStyle, canvas: CGSize, active: Int?, visibleWords: Int?,
                        visibleFraction: Double?, fx: (word: Int, phase: Double)?, wordOffset: Int,
                        wrap: Bool = false, slide: (from: Int, phase: Double)? = nil,
                        rise: [Int: Double] = [:]) -> CIImage? {
        guard let cgImage = image(cue, style: style, canvas: canvas, active: active, visibleWords: visibleWords,
                                  visibleFraction: visibleFraction, fx: fx, wordOffset: wordOffset, wrap: wrap,
                                  slide: slide, rise: rise)?.cgImage
        else { return nil }
        return CIImage(cgImage: cgImage)
    }

    private func image(_ cue: CaptionCue, style: CaptionStyle, canvas: CGSize, active: Int?, visibleWords: Int?,
                       visibleFraction: Double?, fx: (word: Int, phase: Double)?, wordOffset: Int,
                       wrap: Bool = false, slide: (from: Int, phase: Double)? = nil,
                       rise: [Int: Double] = [:]) -> UIImage? {
        if style.stacked == true, !wrap || style.motion != nil {
            return stackedImage(cue, style: style, canvas: canvas, visibleWords: visibleWords,
                                rowFx: style.anim == .popRows ? fx : nil)
        }
        let short = min(canvas.width, canvas.height)
        var fontSize = CGFloat(style.size) * short
        let maxWidth = canvas.width * 0.88
        let raw0 = style.caps ? cue.text.uppercased() : cue.text
        var lines = raw0.components(separatedBy: "\n").filter { !$0.isEmpty }
        guard !lines.isEmpty else { return nil }

        var font = Self.uiFont(style, size: fontSize)
        func mixFontAt(_ size: CGFloat) -> UIFont? {
            style.mixFontName.flatMap { FontCatalog.font($0, weight: style.mixFontWeight, size: size * Self.mixScale) }
        }
        var mixFont = mixFontAt(fontSize)
        func width(_ s: String) -> CGFloat {
            (s as NSString).size(withAttributes: [.font: font, .kern: CGFloat(style.tracking) * fontSize]).width
        }
        // Mixed font: one word of the caption (counted over all its lines) in the second font: the spoken one, else
        // (text layers) the longest
        let mixAt = mixFont == nil ? nil : CaptionStyle.mixWord(lines.flatMap { $0.split(separator: " ").map(String.init) })
        /// How much wider a word gets in the second font (0 without one).
        func mixGrowth(_ word: String) -> CGFloat {
            guard let mf = mixFont else { return 0 }
            return (word as NSString).size(withAttributes: [.font: mf, .kern: CGFloat(style.tracking) * fontSize]).width - width(word)
        }
        // a word box or a word that grows needs more room between the words than the font's own space
        let spaceRoom: CGFloat = style.wordBox == true && style.anim == .highlight ? 0.3
            : (style.anim == .bounce || style.anim == .popWords) ? 0.12 : 0
        /// A whole line's width with the extra room between words, and room for whichever word of it may be in
        /// the second font (the spoken word moves on, the size must not jump with it).
        func lineWidth(_ li: Int) -> CGFloat {
            let w = width(lines[li]) + CGFloat(max(0, lines[li].split(separator: " ").count - 1)) * spaceRoom * fontSize
            guard mixFont != nil else { return w }
            return w + max(0, lines[li].split(separator: " ").map { mixGrowth(String($0)) }.max() ?? 0)
        }
        if wrap {
            // a word never breaks: only one wider than the box shrinks the text
            let widestWord = lines.flatMap { $0.split(separator: " ").map { width(String($0)) } }.max() ?? 0
            if widestWord > maxWidth {
                fontSize *= maxWidth / widestWord
                font = Self.uiFont(style, size: fontSize)
            }
            if style.motion != nil {
                // with the room the animation leaves between words, and whichever of them is in the second font
                mixFont = mixFontAt(fontSize)
                lines = lines.flatMap {
                    Self.wrapped($0, maxWidth: maxWidth) { l in
                        let ws = l.split(separator: " ").map(String.init)
                        let room = CGFloat(max(0, ws.count - 1)) * spaceRoom * fontSize
                        return width(l) + room + (mixFont == nil ? 0 : max(0, ws.map(mixGrowth).max() ?? 0))
                    }
                }
            } else {
                lines = lines.flatMap { Self.wrapped($0, maxWidth: maxWidth, width: width) }
            }
        } else {
            // shrink to fit the widest line
            let widest = lines.indices.map(lineWidth).max() ?? 0
            if widest > maxWidth {
                fontSize *= maxWidth / widest
                font = Self.uiFont(style, size: fontSize)
                mixFont = mixFontAt(fontSize)
            }
        }
        let raw = lines.joined(separator: "\n")

        // a tight box (Cinematic 2) hugs each line's letters; the usual one is roomier
        let tight = style.box && style.boxTight == true
        let roomy = style.box && !tight
        let boxPad = Self.boxPad(style)
        let padX = roomy ? fontSize * 0.35 : tight ? boxPad.x * fontSize : fontSize * 0.15
        // a tight box with its own room (Yellow Box) gets taller rows, so the boxes of two lines stay apart
        let padY = roomy ? fontSize * 0.12 : tight && style.boxPadY != nil ? (boxPad.y + 0.04) * fontSize : fontSize * 0.05
        let rowH = font.lineHeight + padY * 2                    // one line (and its box)
        let gap = roomy ? fontSize * 0.08 : 0
        let step = rowH + gap + CGFloat(style.lineSpacing - 1) * font.lineHeight
        let kern = CGFloat(style.tracking) * fontSize
        // outline line width; outside-only draws it twice as wide behind the letters, so the same amount shows
        let outline = CGFloat(style.strokeWidth) * fontSize * 0.09
        let outlineReach = style.strokeOutside ? outline : outline / 2

        // build attributed lines with per-word colors / visibility
        let totalChars = raw.count
        let visibleChars = visibleFraction.map { Int(Double(totalChars) * $0) }
        var wordIndex = 0
        var charIndex = 0
        var attributed: [NSAttributedString] = []
        // where the spoken word (its box) and the moving word sit: line, and range in that line (UTF-16)
        var activeSpot: (line: Int, range: NSRange)? = nil
        var fxSpot: (line: Int, range: NSRange)? = nil
        var fromSpot: (line: Int, range: NSRange)? = nil
        // Word rise: the words still rising (drawn on their own, over a gap the line keeps for them)
        var riseSpots: [(line: Int, range: NSRange, phase: Double)] = []
        let wordBox = style.wordBox == true && style.anim == .highlight
        let spaceExtra = spaceRoom * fontSize
        let palette = style.wordColors ?? []
        let spokenInk = active.flatMap { style.activeInk(wordOffset + $0) }
        // which word of each line is in the second font, and how much wider it made the line
        var mixGrowthOf = [CGFloat](repeating: 0, count: lines.count)
        for (li, line) in lines.enumerated() {
            let m = NSMutableAttributedString()
            let words = line.split(separator: " ", omittingEmptySubsequences: false).map(String.init)
            for (k, w) in words.enumerated() {
                var c = color(style.text)
                if !palette.isEmpty { c = color(style.wordInk(wordOffset + wordIndex)) }
                if let ink = spokenInk, active == wordIndex { c = color(ink) }
                let inMix = !w.isEmpty && mixAt == wordIndex && mixFont != nil
                let wordFont = inMix ? (mixFont ?? font) : font
                if inMix { mixGrowthOf[li] = mixGrowth(w) }
                if let a = active, a == wordIndex, style.anim == .highlight, !wordBox { c = color(style.highlight) }
                if let vw = visibleWords, wordIndex >= vw { c = .clear }
                if k > 0 {
                    var attrs: [NSAttributedString.Key: Any] = [
                        .font: font, .foregroundColor: c,
                        NSAttributedString.Key(kCTForegroundColorAttributeName as String): c.cgColor,
                    ]
                    if kern + spaceExtra != 0 { attrs[.kern] = kern + spaceExtra }
                    m.append(NSAttributedString(string: " ", attributes: attrs))
                    charIndex += 1
                }
                let wordStart = m.length
                for ch in w {
                    var cc = c
                    if let vc = visibleChars, charIndex >= vc { cc = .clear }
                    var attrs: [NSAttributedString.Key: Any] = [
                        .font: wordFont, .foregroundColor: cc,
                        NSAttributedString.Key(kCTForegroundColorAttributeName as String): cc.cgColor,
                    ]
                    if kern != 0 { attrs[.kern] = kern }
                    m.append(NSAttributedString(string: String(ch), attributes: attrs))
                    charIndex += 1
                }
                if !w.isEmpty {
                    let r = NSRange(location: wordStart, length: m.length - wordStart)
                    if wordBox, active == wordIndex { activeSpot = (li, r) }
                    if wordBox, slide?.from == wordIndex { fromSpot = (li, r) }
                    if fx?.word == wordIndex { fxSpot = (li, r) }
                    if let p = rise[wordIndex], c != .clear { riseSpots.append((li, r, p)) }
                    wordIndex += 1
                }
            }
            attributed.append(m)
        }

        // the moving word is drawn on its own (over a gap the line keeps for it)
        var fxLine: CTLine? = nil
        if let spot = fxSpot {
            let whole = attributed[spot.line]
            fxLine = CTLineCreateWithAttributedString(whole.attributedSubstring(from: spot.range) as CFAttributedString)
            let m = NSMutableAttributedString(attributedString: whole)
            m.addAttribute(.foregroundColor, value: UIColor.clear, range: spot.range)
            m.addAttribute(NSAttributedString.Key(kCTForegroundColorAttributeName as String), value: UIColor.clear.cgColor, range: spot.range)
            attributed[spot.line] = m
        }
        let motion = fx.map { Self.wordFx(style.anim, $0.phase) } ?? (lift: 0, scale: 1)
        var riseLines: [CTLine] = []
        for spot in riseSpots {
            let whole = attributed[spot.line]
            riseLines.append(CTLineCreateWithAttributedString(whole.attributedSubstring(from: spot.range) as CFAttributedString))
            let m = NSMutableAttributedString(attributedString: whole)
            m.addAttribute(.foregroundColor, value: UIColor.clear, range: spot.range)
            m.addAttribute(NSAttributedString.Key(kCTForegroundColorAttributeName as String), value: UIColor.clear.cgColor, range: spot.range)
            attributed[spot.line] = m
        }

        let ctLines = attributed.map { CTLineCreateWithAttributedString($0 as CFAttributedString) }
        let widths = ctLines.map { line -> CGFloat in
            // trailing tracking after the last letter is not part of the text
            CGFloat(CTLineGetTypographicBounds(line, nil, nil, nil)) - (kern > 0 ? kern : 0)
        }

        // room around the text for the outline and the shadow
        let shadowOn = style.shadow && style.shadowOpacity > 0
        let angle = style.shadowAngle * .pi / 180
        let shadowOffset = CGSize(width: cos(angle) * style.shadowDistance * Double(fontSize),
                                  height: sin(angle) * style.shadowDistance * Double(fontSize))
        let shadowBlur = CGFloat(style.shadowBlur) * fontSize
        let shadowReach = shadowOn ? max(abs(shadowOffset.width), abs(shadowOffset.height)) + shadowBlur * 1.5 : 0
        let moves = style.anim == .bounce || style.anim == .popWords
        let margin = fontSize * (moves ? 0.35 : wordBox ? 0.45 : 0.1) + outlineReach + shadowReach
            + (style.rules != nil ? fontSize * 0.45 : 0)
        let corner = fontSize * CGFloat(style.boxRadius ?? 0.22)
        let shadowInk = style.shadowColor.map(color) ?? .black

        // room for the second font's word on either side of the centered line, whichever word of it has it: the
        // picture keeps its size while the spoken word moves on, so nothing shifts on the video
        let contentW = (widths.indices.map { i -> CGFloat in
            guard mixFont != nil else { return widths[i] }
            let growths = lines[i].split(separator: " ").map { mixGrowth(String($0)) }
            let reach = max(growths.map(abs).max() ?? 0, abs(mixGrowthOf[i]))
            return widths[i] - mixGrowthOf[i] + reach * 2
        }.max() ?? 0) + padX * 2
        let contentH = rowH + CGFloat(lines.count - 1) * max(step, 0)
        let blockW = contentW + margin * 2
        let blockH = contentH + margin * 2
        let fmt = UIGraphicsImageRendererFormat()
        fmt.scale = 1
        fmt.opaque = false
        let renderer = UIGraphicsImageRenderer(size: CGSize(width: ceil(blockW), height: ceil(blockH)), format: fmt)
        return renderer.image { ctx in
            let cg = ctx.cgContext
            /// One line of letters with its outline and shadow, starting at x on the baseline.
            func drawLetters(_ line: CTLine, x: CGFloat, baseline: CGFloat) {
                cg.saveGState()
                if shadowOn {
                    cg.setShadow(offset: shadowOffset, blur: shadowBlur,
                                 color: shadowInk.withAlphaComponent(style.shadowOpacity).cgColor)
                    cg.beginTransparencyLayer(auxiliaryInfo: nil)
                }
                let outlinePath = outline > 0 ? Self.glyphPath(line, x: x, baseline: baseline) : nil
                func strokeOutline(_ width: CGFloat) {
                    guard let p = outlinePath else { return }
                    cg.saveGState()
                    cg.addPath(p)
                    cg.setLineWidth(width)
                    cg.setLineJoin(.round)
                    cg.setLineCap(.round)
                    cg.setStrokeColor(color(style.stroke).cgColor)
                    cg.strokePath()
                    cg.restoreGState()
                }
                if style.strokeOutside { strokeOutline(outline * 2) }
                cg.saveGState()
                cg.translateBy(x: x, y: baseline)
                cg.scaleBy(x: 1, y: -1)
                cg.textMatrix = .identity
                cg.textPosition = .zero
                CTLineDraw(line, cg)
                cg.restoreGState()
                if !style.strokeOutside { strokeOutline(outline) }
                if shadowOn { cg.endTransparencyLayer() }
                cg.restoreGState()
            }
            if let rc = style.rules {
                // VHS retro: thin lines above and below the whole caption
                let reach = (widths.max() ?? 0) / 2 + fontSize * 0.4
                let thick = max(1, fontSize * 0.055)
                let firstBase = margin + padY + font.ascender
                let lastBase = margin + CGFloat(lines.count - 1) * max(step, 0) + padY + font.ascender
                let top = firstBase - (style.caps ? font.capHeight : font.ascender) - fontSize * 0.3 - thick
                let bottom = lastBase + (style.caps ? fontSize * 0.3 : -font.descender + fontSize * 0.15)
                color(rc).setFill()
                cg.fill(CGRect(x: blockW / 2 - reach, y: top, width: reach * 2, height: thick))
                cg.fill(CGRect(x: blockW / 2 - reach, y: bottom, width: reach * 2, height: thick))
            }
            for (i, line) in ctLines.enumerated() {
                let w = widths[i]
                let y = margin + CGFloat(i) * max(step, 0)
                // a line with a word in the second font is centered as if it had none: the words already there stay
                // put while the spoken word (and its font) moves on
                let x = (blockW - (w - mixGrowthOf[i])) / 2
                let baseline = y + padY + font.ascender
                if style.box {
                    let r = tight ? Self.tightBox(line, x: x, baseline: baseline, font: font, fontSize: fontSize, pad: boxPad)
                        : CGRect(x: x - padX, y: y, width: w + padX * 2, height: rowH)
                    color(RGBA(r: style.boxColor.r, g: style.boxColor.g, b: style.boxColor.b, a: style.boxOpacity)).setFill()
                    UIBezierPath(roundedRect: r, cornerRadius: corner).fill()
                }
                if let spot = activeSpot, spot.line == i {
                    // the spoken word's own box, around the letters (capitals sit on the baseline), with a soft
                    // shadow so it reads on any picture; it pops with its word
                    var x0 = x + Self.glyphX(line, spot.range.location)
                    var x1 = x + Self.glyphX(line, spot.range.location + spot.range.length) - max(kern, 0)
                    if let sl = slide, let from = fromSpot, from.line == i {
                        // Box karaoke: on its way over from the word before (a snappy ease out)
                        let f0 = x + Self.glyphX(line, from.range.location)
                        let f1 = x + Self.glyphX(line, from.range.location + from.range.length) - max(kern, 0)
                        let e = CGFloat(1 - pow(1 - min(max(sl.phase, 0), 1), 3))
                        x0 = f0 + (x0 - f0) * e
                        x1 = f1 + (x1 - f1) * e
                    }
                    let pad = fontSize * 0.14
                    let top = baseline - (style.caps ? font.capHeight : font.ascender) - fontSize * 0.1
                    let bottom = baseline + (style.caps ? fontSize * 0.1 : -font.descender + fontSize * 0.02)
                    let popping = fxSpot?.line == i && fxSpot?.range == spot.range
                    let s = CGFloat(popping ? motion.scale : 1)
                    let cx = (x0 + x1) / 2, cy = baseline - font.capHeight / 2
                    cg.saveGState()
                    cg.translateBy(x: cx, y: cy)
                    cg.scaleBy(x: s, y: s)
                    cg.translateBy(x: -cx, y: -cy)
                    cg.setShadow(offset: CGSize(width: 0, height: fontSize * 0.05), blur: fontSize * 0.25,
                                 color: UIColor.black.withAlphaComponent(0.45).cgColor)
                    color(style.highlight).setFill()
                    UIBezierPath(roundedRect: CGRect(x: x0 - pad, y: top, width: x1 - x0 + pad * 2, height: bottom - top),
                                 cornerRadius: corner).fill()
                    cg.restoreGState()
                }
                drawLetters(line, x: x, baseline: baseline)
                if let spot = fxSpot, spot.line == i, let word = fxLine {
                    let x0 = x + Self.glyphX(line, spot.range.location)
                    let ww = CGFloat(CTLineGetTypographicBounds(word, nil, nil, nil)) - max(kern, 0)
                    let cx = x0 + ww / 2, cy = baseline - font.capHeight / 2
                    cg.saveGState()
                    cg.translateBy(x: cx, y: cy - CGFloat(motion.lift) * fontSize)
                    cg.scaleBy(x: CGFloat(motion.scale), y: CGFloat(motion.scale))
                    cg.translateBy(x: -cx, y: -cy)
                    drawLetters(word, x: x0, baseline: baseline)
                    cg.restoreGState()
                }
                for (n, spot) in riseSpots.enumerated() where spot.line == i {
                    // Word rise: the word comes up from under an invisible edge just below its line (soft, so it is
                    // revealed, not faded), on a fast-start curve, smeared a little upwards while it moves fast
                    let x0 = x + Self.glyphX(line, spot.range.location)
                    let reach = outlineReach + shadowReach
                    let ascent = max(font.ascender, mixFont?.ascender ?? 0)
                    let descent = max(-font.descender, -(mixFont?.descender ?? 0))
                    let top = baseline - ascent - reach
                    let edge = baseline + descent + padY + reach
                    let soft = fontSize * 0.22
                    let travel = edge + soft - top
                    let e = CGFloat(Self.riseEase(spot.phase))
                    let before = CGFloat(Self.riseEase(spot.phase - (1.0 / 60) / Self.riseTime))
                    let dy = (1 - e) * travel
                    let smear = min(fontSize * 0.4, (e - before) * travel * 0.6)
                    let samples = smear > 1.5 ? min(7, Int(smear / 1.5) + 1) : 1
                    cg.saveGState()
                    cg.beginTransparencyLayer(auxiliaryInfo: nil)
                    for k in 0..<samples {
                        // a running average: each copy weighs as much as the ones before it together
                        cg.saveGState()
                        cg.setAlpha(1 / CGFloat(k + 1))
                        cg.translateBy(x: 0, y: dy + (samples > 1 ? smear * CGFloat(k) / CGFloat(samples - 1) : 0))
                        drawLetters(riseLines[n], x: x0, baseline: baseline)
                        cg.restoreGState()
                    }
                    // the mask: everything above the edge stays, below it fades out over `soft`
                    cg.setBlendMode(.destinationIn)
                    let clear = UIColor.clear.cgColor, solid = UIColor.white.cgColor
                    if let g = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: [solid, clear] as CFArray,
                                          locations: [0, 1]) {
                        cg.drawLinearGradient(g, start: CGPoint(x: 0, y: edge), end: CGPoint(x: 0, y: edge + soft),
                                              options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
                    }
                    cg.endTransparencyLayer()
                    cg.restoreGState()
                }
            }
        }
    }

    /// Stacked emphasis: key words big and heavy on rows of their own, the small words between them on rows of
    /// their own, the rows stepping from left to right; a row shows once its first word is said (`visibleWords`),
    /// the newest one pops (`rowFx`). Too wide for the frame: everything shrinks together.
    private func stackedImage(_ cue: CaptionCue, style: CaptionStyle, canvas: CGSize, visibleWords: Int?,
                              rowFx: (word: Int, phase: Double)?) -> UIImage? {
        let raw = style.caps ? cue.text.uppercased() : cue.text
        let words = raw.split(whereSeparator: { $0 == " " || $0 == "\n" }).map(String.init)
        guard !words.isEmpty else { return nil }
        let marks: [Bool?] = cue.words.count == words.count ? cue.words.map(\.big) : []
        let big = CaptionStyle.bigWords(words, marks: marks)
        let rows = CaptionStyle.stackRows(big)
        let short = min(canvas.width, canvas.height)
        var bigSize = CGFloat(style.size) * short
        let maxWidth = max(canvas.width * 0.4, canvas.width * (0.88 - 2 * CGFloat(abs(style.x))))
        var light = style
        light.fontWeight = min(style.fontWeight ?? 900, Self.stackSmallWeight)
        var bigFont = Self.uiFont(style, size: bigSize)
        var smallFont = Self.uiFont(light, size: bigSize * Self.stackSmallScale)
        func size(_ r: [Int]) -> CGFloat { big[r[0]] ? bigSize : bigSize * Self.stackSmallScale }
        func font(_ r: [Int]) -> UIFont { big[r[0]] ? bigFont : smallFont }
        func text(_ r: [Int]) -> String { r.map { words[$0] }.joined(separator: " ") }
        func width(_ r: [Int]) -> CGFloat {
            (text(r) as NSString).size(withAttributes: [.font: font(r), .kern: CGFloat(style.tracking) * size(r)]).width
        }
        let stagger = rows.count > 1 ? Self.stackStagger : 0
        let need = (rows.map(width).max() ?? 0) + stagger * bigSize
        if need > maxWidth {
            bigSize *= maxWidth / need
            bigFont = Self.uiFont(style, size: bigSize)
            smallFont = Self.uiFont(light, size: bigSize * Self.stackSmallScale)
        }
        let widths = rows.map(width)
        let textW = (widths.max() ?? 0) + stagger * bigSize

        let shadowOn = style.shadow && style.shadowOpacity > 0
        let shadowReach = shadowOn ? CGFloat(style.shadowDistance + style.shadowBlur * 1.5) * bigSize : 0
        let margin = bigSize * 0.2 + CGFloat(style.strokeWidth) * bigSize * 0.09 + shadowReach

        // rows from the top: capitals (or the tallest letters) above each baseline, a gap with room for accents
        var baselines: [CGFloat] = []
        var cursor = margin + size(rows[0]) * 0.2
        for (i, r) in rows.enumerated() {
            let f = font(r)
            if i > 0 { cursor += size(r) * 0.2 * CGFloat(style.lineSpacing) }
            let base = cursor + (style.caps ? f.capHeight : f.ascender)
            baselines.append(base)
            cursor = base + (style.caps ? size(r) * 0.04 : -f.descender)
        }
        let blockW = textW + margin * 2
        let blockH = cursor + bigSize * 0.12 + margin
        func rowX(_ i: Int) -> CGFloat {
            let room = textW - widths[i]
            guard rows.count > 1 else { return margin + room / 2 }
            if i == 0 { return margin }
            if i == rows.count - 1 { return margin + room }
            return margin + min(room, room / 2 + textW * 0.08)
        }

        let fmt = UIGraphicsImageRendererFormat()
        fmt.scale = 1
        fmt.opaque = false
        let renderer = UIGraphicsImageRenderer(size: CGSize(width: ceil(blockW), height: ceil(blockH)), format: fmt)
        return renderer.image { ctx in
            let cg = ctx.cgContext
            for (i, r) in rows.enumerated() {
                if let vw = visibleWords, r[0] >= vw { continue }
                let fs = size(r)
                let ink = color(style.text)
                var attrs: [NSAttributedString.Key: Any] = [
                    .font: font(r), .foregroundColor: ink,
                    NSAttributedString.Key(kCTForegroundColorAttributeName as String): ink.cgColor,
                ]
                if style.tracking != 0 { attrs[.kern] = CGFloat(style.tracking) * fs }
                let line = CTLineCreateWithAttributedString(NSAttributedString(string: text(r), attributes: attrs) as CFAttributedString)
                let x = rowX(i), base = baselines[i]
                cg.saveGState()
                if let p = rowFx, p.word == i {
                    let s = CGFloat(Self.wordFx(.popWords, p.phase).scale)
                    let cx = x + widths[i] / 2, cy = base - font(r).capHeight / 2
                    cg.translateBy(x: cx, y: cy)
                    cg.scaleBy(x: s, y: s)
                    cg.translateBy(x: -cx, y: -cy)
                }
                if shadowOn {
                    let a = style.shadowAngle * .pi / 180
                    cg.setShadow(offset: CGSize(width: cos(a) * style.shadowDistance * Double(fs),
                                                height: sin(a) * style.shadowDistance * Double(fs)),
                                 blur: CGFloat(style.shadowBlur) * fs,
                                 color: (style.shadowColor.map(color) ?? .black).withAlphaComponent(style.shadowOpacity).cgColor)
                    cg.beginTransparencyLayer(auxiliaryInfo: nil)
                }
                let outline = CGFloat(style.strokeWidth) * fs * 0.09
                if outline > 0, let path = Self.glyphPath(line, x: x, baseline: base) {
                    cg.saveGState()
                    cg.addPath(path)
                    cg.setLineWidth(outline * 2)
                    cg.setLineJoin(.round)
                    cg.setStrokeColor(color(style.stroke).cgColor)
                    cg.strokePath()
                    cg.restoreGState()
                }
                cg.saveGState()
                cg.translateBy(x: x, y: base)
                cg.scaleBy(x: 1, y: -1)
                cg.textMatrix = .identity
                cg.textPosition = .zero
                CTLineDraw(line, cg)
                cg.restoreGState()
                if shadowOn { cg.endTransparencyLayer() }
                cg.restoreGState()
            }
        }
    }
}
