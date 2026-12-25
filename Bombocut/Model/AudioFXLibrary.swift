import Foundation

// Audio FX as the library shows them (iOS 1.6, Krystof 2026-12-24): names, icons, categories, what the sliders are
// called and what they say. The sound itself is in Engine/AudioFX.

/// A tile of the Audio FX library: Autotune (kept with the voice settings, `SpeechFX.autotune`, always the first one
/// the voice goes through) or one of the effects.
enum AudioFXTile: Hashable, Identifiable {
    case autotune
    case fx(AudioFXKind)

    /// Kept in Favorites.
    var id: String {
        switch self {
        case .autotune: return "autotune"
        case .fx(let k): return k.rawValue
        }
    }

    static let library: [AudioFXTile] = [.autotune] + AudioFXKind.allCases.map { .fx($0) }

    static let categories: [LibraryCategory] = [
        LibraryCategory(id: "voice", title: "Voice"),
        LibraryCategory(id: "space", title: "Space"),
        LibraryCategory(id: "device", title: "Devices"),
    ]

    var categories: [String] {
        switch self {
        case .autotune: return ["voice"]
        case .fx(let k):
            switch k {
            case .mosquito, .buzzer, .pitch, .robot, .fan, .stutter: return ["voice"]
            case .echo, .reverb, .underwater, .wall, .orbit, .pan: return ["space"]
            case .fried, .phone, .megaphone, .tape, .brake: return ["device"]
            }
        }
    }

    /// English key, translated in Localizable.
    var title: String {
        switch self {
        case .autotune: return "Autotune"
        case .fx(let k): return k.title
        }
    }

    var icon: String {
        switch self {
        case .autotune: return "music.mic"
        case .fx(let k): return k.icon
        }
    }
}

extension AudioFXKind {
    /// English key, translated in Localizable.
    var title: String {
        switch self {
        case .mosquito: return "Mosquito"
        case .buzzer: return "Buzzer"
        case .fried: return "Fried"
        case .echo: return "Echo"
        case .reverb: return "Reverb"
        case .pitch: return "Voice pitch"
        case .phone: return "Phone"
        case .megaphone: return "Megaphone"
        case .underwater: return "Underwater"
        case .wall: return "Next door"
        case .robot: return "Robot"
        case .tape: return "Cassette"
        case .orbit: return "8D"
        case .fan: return "Fan"
        case .stutter: return "Stutter"
        case .brake: return "Power cut"
        case .pan: return "Panning"
        }
    }

    var icon: String {
        switch self {
        case .mosquito: return "ant.fill"
        case .buzzer: return "waveform"
        case .fried: return "flame.fill"
        case .echo: return "dot.radiowaves.right"
        case .reverb: return "building.columns.fill"
        case .pitch: return "arrow.up.arrow.down"
        case .phone: return "phone.fill"
        case .megaphone: return "megaphone.fill"
        case .underwater: return "drop.fill"
        case .wall: return "square.split.bottomrightquarter.fill"
        case .robot: return "cpu"
        case .tape: return "recordingtape"
        case .orbit: return "headphones"
        case .fan: return "fan.fill"
        case .stutter: return "repeat"
        case .brake: return "powerplug.fill"
        case .pan: return "hifispeaker.2.fill"
        }
    }

    /// The main slider (English key), nil: the effect's own name says it.
    var amountTitle: String? {
        switch self {
        case .pitch, .pan: return nil
        case .brake: return "How long it takes"
        default: return "Strength"
        }
    }

    /// The other slider (English key), nil: there is none.
    var secondTitle: String? {
        switch self {
        case .mosquito, .buzzer: return "Pitch"
        case .fried: return "Bass"
        case .echo: return "Time"
        case .reverb: return "Size"
        case .pitch: return "Natural"
        case .megaphone: return "Street"
        case .tape: return "Noise"
        case .orbit, .fan: return "Speed"
        case .stutter: return "Piece length"
        case .phone, .underwater, .wall, .robot, .brake, .pan: return nil
        }
    }

    /// The second number is a yes or no (English key), nil: it isn't.
    var switchTitle: String? { self == .robot ? "One note" : nil }

    /// Words under the ends of the sliders (English keys).
    var amountEnds: (String, String)? {
        switch self {
        case .pitch: return ("Octave down", "Octave up")
        case .pan: return ("Far left", "Far right")
        default: return nil
        }
    }
    var secondEnds: (String, String)? { self == .reverb ? ("Room", "Church") : nil }

    /// What the main slider says at `v`.
    func amountText(_ v: Double) -> String {
        switch self {
        case .pitch:
            let n = (v - 0.5) * 24
            let r = (n * 2).rounded() / 2
            if abs(r) < 0.25 { return "0" }
            let whole = r == r.rounded()
            return (r > 0 ? "+" : "\u{2212}") + String.localizedStringWithFormat(whole ? "%.0f" : "%.1f", abs(r))
        case .pan:
            // 100 is one ear only
            let n = Int(((v - 0.5) * 200).rounded())
            return n == 0 ? "0" : String(format: loc(n < 0 ? "Left %lld %%" : "Right %lld %%"), abs(n))
        case .brake: return String.localizedStringWithFormat("%.1f s", Brake.seconds(v))
        default: return Self.percent(v)
        }
    }

    /// What the other slider says at `v` (Reverb: the place, an English key, see `secondIsWord`).
    func secondText(_ v: Double) -> String {
        switch self {
        case .echo: return String.localizedStringWithFormat("%.2f s", Echo.gap(v))
        case .reverb: return v < 1.0 / 3 ? "Room" : v < 2.0 / 3 ? "Hall" : "Church"
        default: return Self.percent(v)
        }
    }

    /// `secondText` is a word to translate, not a number.
    var secondIsWord: Bool { self == .reverb }

    private static func percent(_ v: Double) -> String { "\(Int((v * 100).rounded())) %" }
}

extension Brake.Place {
    /// English key, translated in Localizable.
    var title: String {
        switch self {
        case .start: return "Power up"
        case .end: return "Power down"
        case .both: return "Both"
        }
    }

    var note: String {
        switch self {
        case .start: return "The sound starts from a stop and gets up to speed."
        case .end: return "The sound slows down to a stop at the very end."
        case .both: return "The sound gets up to speed at the start and slows down to a stop at the end."
        }
    }
}

// MARK: The effects of one sound

extension Array where Element == AudioFXItem {
    /// The ones this version knows, in their order (the others stay in the file, are not shown and play nothing).
    var known: [AudioFXItem] { filter { $0.kind != nil } }

    /// The known ones in a new order, or some of them taken off; the unknown ones keep their place.
    func reordered(_ new: [AudioFXItem]) -> [AudioFXItem] {
        var rest = new[...]
        var out: [AudioFXItem] = []
        for f in self {
            if f.kind == nil { out.append(f) } else if let next = rest.popFirst() { out.append(next) }
        }
        return out + rest
    }

    /// The effect put on, last, with the settings it had the last time; or taken off when it is on.
    mutating func toggle(_ kind: AudioFXKind) {
        if contains(where: { $0.kind == kind }) { removeAll { $0.kind == kind } } else { append(AudioFXMemory.last(kind)) }
    }
}

/// The settings each effect was last used with (kept on the phone, in every project, like the picture effects').
enum AudioFXMemory {
    private static func key(_ kind: AudioFXKind) -> String { "audioFXLast." + kind.rawValue }

    static func last(_ kind: AudioFXKind) -> AudioFXItem {
        guard let v = UserDefaults.standard.array(forKey: key(kind)) as? [Double], v.count == 2 else { return AudioFXItem(kind) }
        var f = AudioFXItem(kind, amount: v[0], second: v[1])
        // turned all the way down the last time: a tap must be heard, so it starts where a new one does
        if f.idle { f.amount = kind.defaults.amount }
        return f
    }

    static func keep(_ f: AudioFXItem) {
        guard let kind = f.kind else { return }
        UserDefaults.standard.set([f.a, f.b], forKey: key(kind))
    }
}
