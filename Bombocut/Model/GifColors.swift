import Foundation

// Muted colors for the drawn GIFs and a color of its own for every one of them (iOS 1.6 14, Krystof 2026-12-27: "když
// na GIF kliknu poprvé, nabídne se mi vyjíždějící okno s těmi muted barvami a zvolím si jakou barvu chci, ta zůstane
// jako default"). The defaults live on the phone (UserDefaults) like the GIF favorites, the same in every project.
// They only say how a new GIF starts: GIFs on the video keep their color.

/// A color offered for the drawn GIFs.
struct GifSwatch: Hashable, Identifiable {
    /// English name, read by VoiceOver (translated with `loc`).
    let name: String
    let color: RGBA
    var id: String { name }
}

enum GifColors {
    static let key = "gifColors"

    /// The muted colors (from the 1.5.2 carousel).
    static let muted: [GifSwatch] = [
        GifSwatch(name: "Rust", color: RGBA(r: 0.90, g: 0.31, b: 0.16)),
        GifSwatch(name: "Sand", color: RGBA(r: 0.80, g: 0.64, b: 0.36)),
        GifSwatch(name: "Sage", color: RGBA(r: 0.52, g: 0.65, b: 0.54)),
        GifSwatch(name: "Dusk", color: RGBA(r: 0.47, g: 0.62, b: 0.70)),
        GifSwatch(name: "Mauve", color: RGBA(r: 0.62, g: 0.55, b: 0.72)),
        GifSwatch(name: "Rose", color: RGBA(r: 0.78, g: 0.52, b: 0.56)),
    ]

    /// Everything offered with one tap.
    static let presets: [GifSwatch] = muted + [
        GifSwatch(name: "Pure white", color: .white),
        GifSwatch(name: "Pure black", color: .black),
    ]

    // MARK: Kept on the phone (a JSON object, sticker id to "#RRGGBB")

    static func decode(_ raw: String) -> [String: RGBA] {
        let all = (try? JSONDecoder().decode([String: String].self, from: Data(raw.utf8))) ?? [:]
        return all.compactMapValues { RGBA(hex: $0) }
    }

    static func encode(_ colors: [String: RGBA]) -> String {
        let enc = JSONEncoder()
        enc.outputFormatting = .sortedKeys
        let d = try? enc.encode(colors.mapValues(\.hex))
        return d.map { String(decoding: $0, as: UTF8.self) } ?? ""
    }

    /// The color picked for this GIF, nil until one is.
    static func picked(_ s: Sticker, _ defaults: UserDefaults = .standard) -> RGBA? {
        decode(defaults.string(forKey: key) ?? "")[s.id]
    }

    static func pick(_ c: RGBA, for s: Sticker, _ defaults: UserDefaults = .standard) {
        var all = decode(defaults.string(forKey: key) ?? "")
        all[s.id] = c
        defaults.set(encode(all), forKey: key)
    }

    /// What its tile is drawn in and a new one starts with: the picked color, else its muted one.
    static func color(of s: Sticker, _ defaults: UserDefaults = .standard) -> RGBA {
        picked(s, defaults) ?? unpicked(s)
    }

    /// One of the muted colors, always the same one for a GIF, also after more GIFs are added. (FNV-1a from the id; it
    /// starts at a number with which no two neighbors in the library have the same color.)
    static func unpicked(_ s: Sticker) -> RGBA {
        var h: UInt32 = 69705
        for byte in s.id.utf8 { h = (h ^ UInt32(byte)) &* 16_777_619 }
        return muted[Int((h >> 8) % UInt32(muted.count))].color
    }
}

/// The color window over the GIFs library: which GIF it is for, and whether the GIF goes on the video with the color
/// (the first tap) or only its default changes (hold).
struct GifColorAsk: Identifiable, Equatable {
    let sticker: Sticker
    let adds: Bool
    var id: String { sticker.id }
}

extension RGBA {
    /// Too dark to be seen on the app's dark panels.
    var isDark: Bool { 0.2126 * r + 0.7152 * g + 0.0722 * b < 0.2 }
}
