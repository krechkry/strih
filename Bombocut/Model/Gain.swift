import Foundation

/// Volume in decibels. Projects keep a plain gain (1 = 0 dB, 0.5 ≈ -6 dB, 0 = silent), so older projects
/// open exactly as they were; the panels show and set it in dB, from silence to +32 dB.
/// Above 0 dB the sound is made louder by GainTap (playback and export alike) and may clip: that is allowed.
enum Gain {
    static let maxDB = 32.0
    static let minDB = -32.0
    /// Gain at +32 dB (about 39.8).
    static let max = gain(db: maxDB)
    /// Below this it counts as silent.
    static let silent = 0.001

    /// dB from a gain (-infinity for silence).
    static func db(_ gain: Double) -> Double {
        gain <= silent ? -.infinity : 20 * log10(gain)
    }

    /// Gain from dB (-infinity: 0).
    static func gain(db: Double) -> Double {
        db.isFinite ? pow(10, db / 20) : 0
    }

    /// The label next to the slider: "0 dB", "+6 dB", "-3.5 dB", "-∞ dB".
    static func label(_ gain: Double) -> String {
        let d = db(gain)
        guard d.isFinite else { return "-∞ dB" }
        let r = step(d)
        if abs(r) < 0.05 { return "0 dB" }
        let text = abs(r) < 10 && r != r.rounded() ? String(format: "%.1f", abs(r)) : String(Int(abs(r).rounded()))
        return (r > 0 ? "+" : "-") + text + " dB"
    }

    /// Rounded to the slider's steps: half a dB near 0, whole dB further out.
    static func step(_ db: Double) -> Double {
        abs(db) < 6 ? (db * 2).rounded() / 2 : db.rounded()
    }

    // MARK: Slider

    /// The very left of the slider (up to here) is silence.
    static let silentEnd = 0.01
    /// Bend of the slider: values near 0 dB get more room than the far ends.
    private static let curve = 1.6

    /// Slider position (0...1) for a gain: middle = 0 dB, left end = silence, right end = +32 dB.
    static func position(_ gain: Double) -> Double {
        let d = db(gain)
        guard d.isFinite else { return 0 }
        let c = Swift.min(Swift.max(d, minDB), maxDB) / maxDB          // -1...1
        let x = (c < 0 ? -1 : 1) * pow(abs(c), 1 / curve)
        return silentEnd + (x + 1) / 2 * (1 - silentEnd)
    }

    /// Gain for a slider position, on the slider's steps (snaps to 0 dB around the middle).
    static func gain(position p: Double) -> Double {
        guard p > silentEnd * 0.5 else { return 0 }
        let x = Swift.min(Swift.max((p - silentEnd) / (1 - silentEnd), 0), 1) * 2 - 1   // -1...1
        let d = step((x < 0 ? -1 : 1) * pow(abs(x), curve) * maxDB)
        return abs(d) < 0.05 ? 1 : gain(db: d)
    }
}
