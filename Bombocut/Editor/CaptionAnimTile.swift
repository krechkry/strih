import SwiftUI

/// One caption animation as a small live preview: a short line in your caption font and colors,
/// playing that animation on a loop, with its name underneath.
struct CaptionAnimTile: View {
    let anim: CaptionAnim
    let style: CaptionStyle
    let selected: Bool

    private static let period = 2.2

    var body: some View {
        VStack(spacing: 0) {
            SwiftUI.TimelineView(.animation(minimumInterval: 1.0 / 30, paused: anim == .none)) { ctx in
                let t = ctx.date.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: Self.period) / Self.period
                preview(t)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            .frame(height: 64)
            .clipped()
            Text(loc(anim.title))
                .font(.pCaption.weight(.bold))
                .foregroundStyle(selected ? Theme.accent : .white.opacity(0.75))
                .lineLimit(1)
                .minimumScaleFactor(0.75)
                .padding(.horizontal, 6)
                .padding(.bottom, 10)
        }
        .frame(maxWidth: .infinity)
        .background(
            LinearGradient(colors: [Color(white: 0.11), Color(white: 0.04)], startPoint: .top, endPoint: .bottom),
            in: RoundedRectangle(cornerRadius: 16)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 16)
                .strokeBorder(selected ? Theme.accent : .white.opacity(0.08), lineWidth: selected ? 2.5 : 1)
        )
        .contentShape(RoundedRectangle(cornerRadius: 16))
    }

    // MARK: The line

    private var words: [String] {
        let w = loc("Ride with us").split(separator: " ").map(String.init)
        return style.caps ? w.map { $0.uppercased() } : w
    }

    private var font: Font { Font(CaptionRenderer.uiFont(style, size: 16) as CTFont) }
    /// Mixed font: the spoken word in the second font, like on the video (the longest one while nothing is said).
    private func mixIndex(_ spoken: Int?) -> Int? {
        style.mixFontName == nil ? nil : CaptionStyle.mixWord(words)
    }
    private func font(_ i: Int, spoken: Int?) -> Font {
        guard i == mixIndex(spoken), let n = style.mixFontName,
              let f = FontCatalog.font(n, weight: style.mixFontWeight, size: 16 * CaptionRenderer.mixScale) else { return font }
        return Font(f as CTFont)
    }
    private var ink: Color { Color(red: style.text.r, green: style.text.g, blue: style.text.b) }
    private var accent: Color { Color(red: style.highlight.r, green: style.highlight.g, blue: style.highlight.b) }

    /// The line at loop position t (0...1): comes in, holds, and slips away just before the loop restarts.
    @ViewBuilder
    private func preview(_ t: Double) -> some View {
        let out = t > 0.88 ? max(0, 1 - (t - 0.88) / 0.1) : 1
        let inP = min(1, t / 0.28)
        // the word being said: one after another (Highlight, Bounce), the newest one (Word by word, Pop words)
        let said = min(words.count - 1, Int(t / 0.82 * Double(words.count)))
        let newest = min(words.count - 1, Int(t / 0.2))
        let spoken: Int? = anim == .words || anim == .popWords || anim == .wordRise ? newest
            : anim == .highlight || anim == .bounce ? said : nil
        switch anim {
        case .none:
            line { _ in ink }
        case .fade:
            line { _ in ink }.opacity(smooth(inP) * out)
        case .pop:
            line { _ in ink }
                .scaleEffect(0.55 + 0.45 * backOut(inP))
                .opacity(min(1, inP * 2.5) * out)
        case .slide:
            line { _ in ink }
                .offset(y: (1 - smooth(inP)) * 16)
                .opacity(smooth(inP) * out)
        case .highlight:
            // the spoken word lights up, one after another
            let k = min(words.count - 1, Int(t / 0.82 * Double(words.count)))
            if style.wordBox == true {
                // a box pops onto the spoken word, the word pops with it
                let local = t / 0.82 * Double(words.count) - Double(k)
                let pop = t < 0.82 ? boxPop(min(1, local / 0.45)) : 1
                line(spoken: spoken, color: { _ in ink }, scale: { i in i == k && t < 0.82 ? pop : 1 },
                     box: { i in i == k && t < 0.82 ? pop : nil }).opacity(out)
            } else {
                line(spoken: spoken, color: { i in i == k && t < 0.82 ? accent : wordColor(i, spoken: spoken) }).opacity(out)
            }
        case .words:
            line(spoken: spoken, color: { i in wordColor(i, spoken: spoken) }, visible: { i in t >= Double(i) * 0.2 }).opacity(out)
        case .bounce:
            // the spoken word jumps, one after another
            let k = min(words.count - 1, Int(t / 0.82 * Double(words.count)))
            let local = t / 0.82 * Double(words.count) - Double(k)
            let jump = t < 0.82 ? sin(.pi * min(1, local / 0.45)) : 0
            line(spoken: spoken, color: { i in wordColor(i, spoken: spoken) }, lift: { i in i == k ? jump * 7 : 0 },
                 scale: { i in i == k ? 1 + 0.12 * jump : 1 }).opacity(out)
        case .popWords:
            // each word pops in when it is said
            line(spoken: spoken, color: { i in wordColor(i, spoken: spoken) }, visible: { i in t >= Double(i) * 0.2 },
                 scale: { i in
                     let p = (t - Double(i) * 0.2) / 0.16
                     return p >= 1 ? 1 : 0.5 + 0.5 * backOut(max(0, p))
                 }).opacity(out)
        case .wordRise:
            // each word rises into place from under a soft edge when it is said
            HStack(spacing: 5) {
                ForEach(Array(words.enumerated()), id: \.offset) { i, w in
                    let u = (t - Double(i) * 0.2) * Self.period / CaptionRenderer.riseTime
                    let e = CaptionRenderer.riseEase(u)
                    let speed = e - CaptionRenderer.riseEase(u - (1.0 / 60) / CaptionRenderer.riseTime)
                    Text(verbatim: w)
                        .font(font(i, spoken: spoken))
                        .foregroundStyle(wordColor(i, spoken: spoken))
                        .shadow(color: .black.opacity(0.6), radius: 2, y: 1)
                        .blur(radius: min(2.5, speed * 8))
                        .offset(y: (1 - e) * 24)
                        .opacity(u > 0 ? 1 : 0)
                        .padding(.vertical, 4)
                        .mask(LinearGradient(stops: [.init(color: .white, location: 0), .init(color: .white, location: 0.82),
                                                     .init(color: .clear, location: 1)],
                                             startPoint: .top, endPoint: .bottom))
                }
            }
            .lineLimit(1)
            .minimumScaleFactor(0.6)
            .padding(.horizontal, 8)
            .opacity(out)
        case .popRows:
            // the whole row pops in at once (Stacked emphasis: one row after another)
            line(spoken: spoken, color: { i in wordColor(i, spoken: spoken) })
                .scaleEffect(0.5 + 0.5 * backOut(min(1, t / 0.16)))
                .opacity(min(1, t / 0.06) * out)
        case .typewriter:
            let text = words.joined(separator: " ")
            let n = Int((min(1, t / 0.7)) * Double(text.count))
            ZStack(alignment: .leading) {
                Text(verbatim: text).font(font).foregroundStyle(.clear)     // keeps the line in place
                Text(verbatim: String(text.prefix(n)) + (t < 0.7 && Int(t * 12) % 2 == 0 ? "▏" : ""))
                    .font(font).foregroundStyle(ink)
            }
            .lineLimit(1).minimumScaleFactor(0.6)
            .padding(.horizontal, 8)
            .opacity(out)
        }
    }

    /// A word in the style's own word colors (Colorful words), else the text color; the spoken word in its own
    /// color when the style has spoken word colors (Brainrot).
    private func wordColor(_ i: Int, spoken: Int?) -> Color {
        if i == spoken, let c = style.activeInk(i) { return Color(red: c.r, green: c.g, blue: c.b) }
        guard let p = style.wordColors, !p.isEmpty, let c = p[i % p.count] else { return ink }
        return Color(red: c.r, green: c.g, blue: c.b)
    }

    /// The words side by side, each in its own color (and only once it is visible), optionally lifted or scaled.
    private func line(spoken: Int? = nil, color: @escaping (Int) -> Color, visible: @escaping (Int) -> Bool = { _ in true },
                      lift: @escaping (Int) -> Double = { _ in 0 },
                      scale: @escaping (Int) -> Double = { _ in 1 },
                      box: @escaping (Int) -> Double? = { _ in nil }) -> some View {
        HStack(spacing: 5) {
            ForEach(Array(words.enumerated()), id: \.offset) { i, w in
                Text(verbatim: w)
                    .font(font(i, spoken: spoken))
                    .foregroundStyle(color(i))
                    .background {
                        if let b = box(i) {
                            RoundedRectangle(cornerRadius: 4).fill(accent)
                                .padding(.horizontal, -3).padding(.vertical, -1)
                                .scaleEffect(b)
                                .shadow(color: .black.opacity(0.45), radius: 3, y: 1)
                        }
                    }
                    .opacity(visible(i) ? 1 : 0)
                    .scaleEffect(visible(i) ? scale(i) : 0.8)
                    .offset(y: -lift(i))
            }
        }
        .lineLimit(1)
        .minimumScaleFactor(0.6)
        .shadow(color: .black.opacity(0.6), radius: 2, y: 1)
        .padding(.horizontal, 8)
    }

    private func smooth(_ x: Double) -> Double { x * x * (3 - 2 * x) }

    /// The word box pop: quick growth past full size, then a smooth settle (as on the video).
    private func boxPop(_ q: Double) -> Double {
        if q < 0.4 { let a = q / 0.4; return 0.78 + 0.36 * (1 - (1 - a) * (1 - a)) }
        let b = (q - 0.4) / 0.6
        return 1.14 - 0.14 * smooth(b)
    }

    /// Overshoots a little before settling (a pop).
    private func backOut(_ x: Double) -> Double {
        let c = 1.9
        let p = x - 1
        return 1 + (c + 1) * p * p * p + c * p * p
    }
}
