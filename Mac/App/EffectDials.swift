import Foundation
@testable import Bombocut

// Every setting of every effect, one after another as the iPhone's panel of that effect has them: the same ones, with
// the same names (keys of the shared catalog), ranges and notes. `EffectSettingsTests` reads this list, so a new
// setting of the shared model can't be forgotten here.

struct FXRow: Identifiable {
    enum Kind {
        case dial(range: ClosedRange<Double>, unit: Unit, get: (ClipFX) -> Double, put: (inout ClipFX, Double) -> Void)
        case pick([String], get: (ClipFX) -> Int, put: (inout ClipFX, Int) -> Void)
        case flip(note: String?, get: (ClipFX) -> Bool, put: (inout ClipFX, Bool) -> Void)
        case color(get: (ClipFX) -> RGBA, put: (inout ClipFX, RGBA) -> Void)
        case button(icon: String, (inout ClipFX) -> Void)
        case note
        /// A part of censoring, drawn by `CensorRows`.
        case censor(CensorPart)
    }
    enum CensorPart { case area, found, eyes }
    enum Unit: Equatable {
        case percent, degrees
        /// 0 to 1, shown as degrees up to this many.
        case turned(Double)
        /// Whole frames. What it is called at 0.
        case frames(String)
        /// Only these numbers of lines.
        case lines([Double])
    }
    /// The key of its name in the shared catalog.
    let title: String
    /// What it changes in the effect's own settings.
    let fields: [String]
    let kind: Kind
    var id: String { title + fields.joined() }
}

/// Rows of one effect: `now` reads its settings, `at` is where they are kept.
private struct FXRows<T> {
    let at: WritableKeyPath<ClipFX, T?>, now: KeyPath<ClipFX, T>
    private func put<V>(_ k: WritableKeyPath<T, V>) -> (inout ClipFX, V) -> Void { { [at, now] f, v in var x = f[keyPath: now]; x[keyPath: k] = v; f[keyPath: at] = x } }
    private func get<V>(_ k: KeyPath<T, V>) -> (ClipFX) -> V { { [now] in $0[keyPath: now][keyPath: k] } }

    func dial(_ t: String, _ field: String, _ k: WritableKeyPath<T, Double>, _ r: ClosedRange<Double> = 0...1, _ unit: FXRow.Unit = .percent) -> FXRow {
        let put = put(k)
        // (whole degrees, as on the iPhone)
        return FXRow(title: t, fields: [field], kind: .dial(range: r, unit: unit, get: get(k)) { put(&$0, unit == .degrees ? $1.rounded() : $1) })
    }
    func frames(_ t: String, _ field: String, _ k: WritableKeyPath<T, Int>, off: String) -> FXRow {
        let get = get(k), put = put(k)
        return FXRow(title: t, fields: [field], kind: .dial(range: 0...Double(HoldFrames.most), unit: .frames(off), get: { Double(get($0)) }) { put(&$0, Int($1.rounded())) })
    }
    func pick<V: Equatable>(_ t: String, _ field: String, _ k: WritableKeyPath<T, V>, _ all: [V], _ name: (V) -> String) -> FXRow {
        let get = get(k), put = put(k)
        return FXRow(title: t, fields: [field], kind: .pick(all.map(name), get: { f in all.firstIndex(of: get(f)) ?? -1 }) { put(&$0, all[$1]) })
    }
    func flip(_ t: String, _ field: String, _ k: WritableKeyPath<T, Bool>, _ note: String? = nil) -> FXRow { FXRow(title: t, fields: [field], kind: .flip(note: note, get: get(k), put: put(k))) }
    func color(_ t: String, _ field: String, _ k: WritableKeyPath<T, RGBA>) -> FXRow { FXRow(title: t, fields: [field], kind: .color(get: get(k), put: put(k))) }
    /// The rates of held pictures. One from elsewhere shows as the nearest.
    func rate(_ k: WritableKeyPath<T, Double>) -> FXRow {
        let all = StopMotionFX.rates, get = get(k), put = put(k)
        return FXRow(title: "Frame rate", fields: ["fps"], kind: .pick(all.map { "\(Int($0)) fps" }, get: { f in all.indices.min { abs(all[$0] - get(f)) < abs(all[$1] - get(f)) } ?? 0 }) { put(&$0, all[$1]) })
    }
}

extension FXRow {
    fileprivate static func note(_ t: String) -> FXRow { FXRow(title: t, fields: [], kind: .note) }
}

extension ClipFX {
    /// Its settings now: some only show once another one is on, as on the iPhone.
    /// `edges`: it shakes a whole picture, not a text or a sticker (those have no edges to hide).
    func rows(edges: Bool = true, underLayer: Bool = false) -> [FXRow] {
        switch kind {
        case .cameraShake:
            let r = FXRows(at: \.shake, now: \.shakeSettings)
            var out = [r.pick("Style", "style", \.style, ShakeStyle.allCases) { $0.title }, r.dial("Intensity", "intensity", \.intensity), r.dial("Speed", "frequency", \.frequency), r.dial("Rotation", "rotation", \.rotation)]
            out.append(r.dial("Motion blur", "shutter", \.shutter, 0...360, .degrees))
            if edges { out.append(r.flip("Hide edges", "autoZoom", \.autoZoom, "Zooms in just enough that the frame's edges never show")) }
            out.append(FXRow(title: "Shuffle", fields: ["seed"], kind: .button(icon: "dice") { var n = $0.shakeSettings; n.seed += 1; $0.shake = n }))
            return out
        case .vhs:
            let r = FXRows(at: \.vhs, now: \.vhsSettings)
            var out = [r.dial("Intensity", "intensity", \.intensity), r.dial("Softness", "softness", \.softness), r.dial("Color bleed", "bleed", \.bleed), r.dial("Jitter", "jitter", \.jitter)]
            out += [r.dial("Noise", "noise", \.noise), r.dial("Dropouts", "dropouts", \.dropouts), r.dial("Scanlines", "scanlines", \.scanlines)]
            out.append(r.flip("Tracking band", "tracking", \.tracking, "The noisy, torn strip near the bottom of the picture"))
            if vhsSettings.tracking { out.append(r.dial("Tracking", "trackingAmount", \.trackingAmount)) }
            out.append(r.flip("Torn bottom", "bottomNoise", \.bottomNoise, "The noisy strip at the very bottom, like a VCR's head switching"))
            out.append(r.flip("Dark edges", "edges", \.edges, "Ragged black edges left and right, like a tape on a TV"))
            out.append(r.pick("Screen text", "text", \.text, VHSText.allCases) { $0.title })
            out.append(r.flip("Clock", "time", \.time, "When the clip was shot, under SP, like 3:48 PM"))
            out.append(r.flip("Date stamp", "date", \.date, "The day the clip was shot, bottom right, like a camcorder"))
            out.append(r.flip("Timecode", "timecode", \.timecode, "A running timecode in a black box"))
            return out
        case .dropShadow:
            let r = FXRows(at: \.shadow, now: \.shadowSettings)
            return [.note("Shows where the picture doesn't fill the frame: cropped, zoomed out or moving."), r.color("Shadow color", "color", \.color), r.dial("Shadow opacity", "opacity", \.opacity), r.dial("Shadow blur", "blur", \.blur),
                    r.dial("Shadow distance", "distance", \.distance), r.dial("Shadow angle", "angle", \.angle, 0...360, .degrees)]
        case .contactShadow:
            let r = FXRows(at: \.contact, now: \.contactSettings)
            return [.note("The picture stands on its bottom edge. Follows a cut-out, a GIF or a crop."), r.pick("Shadow direction", "behind", \.behind, [false, true]) { $0 ? "Behind" : "In front" }, r.dial("Shadow angle", "angle", \.angle, ContactShadowFX.angles, .degrees),
                    r.dial("Shadow length", "length", \.length), r.dial("Shadow opacity", "opacity", \.opacity), r.dial("Shadow blur", "blur", \.blur), r.dial("Shadow fade", "fade", \.fade)]
        case .stopMotion:
            return [.note("Each picture is held, the keyframes step with it. Nothing slows down."), FXRows(at: \.stopMotion, now: \.stopMotionSettings).rate(\.fps)]
        case .slowShutter:
            let r = FXRows(at: \.slowShutter, now: \.slowShutterSettings)
            return [.note("A long exposure for every picture, then held like stop motion."), r.rate(\.fps), r.dial("Exposure", "shutter", \.shutter, 0.1...1)]
        case .dadcam:
            let r = FXRows(at: \.dadcam, now: \.dadcamSettings), all = DadcamResolution.allCases
            // (a slider that snaps to the standard qualities)
            let lines = FXRow(title: "Resolution", fields: ["resolution"], kind: .dial(range: Double(all[0].rawValue)...Double(all.last!.rawValue), unit: .lines(all.map { Double($0.rawValue) }), get: { Double($0.dadcamSettings.resolution.rawValue) }) { f, v in
                var n = f.dadcamSettings; n.resolution = all.min { abs(Double($0.rawValue) - v) < abs(Double($1.rawValue) - v) } ?? .r360; f.dadcam = n
            })
            return [r.dial("Strength", "strength", \.strength), lines, r.dial("Glow", "glow", \.glow), r.dial("Stars", "stars", \.stars), r.dial("Lens dirt", "dirt", \.dirt), r.dial("Sharpening", "sharpen", \.sharpen), r.pick("Color", "color", \.color, DadcamColor.allCases) { $0.title }]
        case .lowQuality:
            let r = FXRows(at: \.lowQuality, now: \.lowQualitySettings)
            return [r.dial("Pixelation", "pixelation", \.pixelation), r.dial("Color loss", "colorLoss", \.colorLoss), r.dial("Sharpness loss", "blur", \.blur), r.dial("Sharpening", "sharpen", \.sharpen), r.dial("Noise", "noise", \.noise),
                    .note("Put the same Low Quality on a text or a GIF over the clip: it gets the same blocks, so it matches.")]
        case .lensBlur:
            let r = FXRows(at: \.lens, now: \.lensSettings)
            let out = [r.dial("Amount", "amount", \.amount), r.pick("Blades", "blades", \.blades, BokehBlades.allCases) { $0.title }, r.dial("Imperfections", "imperfections", \.imperfections), r.dial("Highlights", "highlights", \.highlights),
                       r.flip("Use subject", "useSubject", \.useSubject, "The subject stays sharp, only the background blurs, like a shallow focus")]
            return out + (lensSettings.useSubject ? [r.pick("Subject", "subject", \.subject, BokehSubject.allCases) { $0.title }] : [])
        case .helios:
            let r = FXRows(at: \.helios, now: \.heliosSettings)
            let out = [r.dial("Amount", "amount", \.amount), r.dial("Swirl", "swirl", \.swirl), r.dial("Sharp area", "sharpArea", \.sharpArea), r.dial("Highlights", "highlights", \.highlights),
                       r.flip("Keep the subject sharp", "useSubject", \.useSubject, "The subject stays sharp anywhere in the frame, not only in the middle")]
            return out + (heliosSettings.useSubject ? [r.pick("Subject", "subject", \.subject, BokehSubject.allCases) { $0.title }] : [])
        case .gaussianBlur:
            return [FXRows(at: \.gaussian, now: \.gaussianSettings).dial("Amount", "amount", \.amount), .note("Softens the whole picture. On a GIF, a cut-out or a text its edge blurs too.")]
        case .invertColor:
            let r = FXRows(at: \.invert, now: \.invertSettings)
            return [r.flip("Red", "red", \.red), r.flip("Green", "green", \.green), r.flip("Blue", "blue", \.blue),
                    .note("Turns the colors to their negative. Switch R, G or B off to keep that channel as it is. On a GIF, a cut-out or a text the see-through parts stay see-through.")]
        case .wiggle:
            let r = FXRows(at: \.wiggle, now: \.wiggleSettings)
            let out = [r.dial("Amount", "amount", \.amount), r.dial("Size", "size", \.size), r.frames("Hold frames", "hold", \.hold, off: "Smooth")]
            // (held drawings jump by themselves, a speed belongs only to the smooth one)
            return out + (wiggleSettings.isSmooth ? [r.dial("Speed", "speed", \.speed)] : [])
                + [.note("Moves the picture a little, like a hand drawn animation. Hold frames is how long one drawing stays before it jumps to the next, all the way left it flows smoothly. On a GIF, a cut-out or a text the edge wobbles too.")]
        case .paper:
            let r = FXRows(at: \.paper, now: \.paperSettings)
            return [r.pick("Paper", "kind", \.kind, PaperKind.allCases) { $0.title }, r.dial("Amount", "amount", \.amount), r.dial("Random rotation", "rotation", \.rotation, 0...1, .turned(180)), r.frames("Hold frames", "hold", \.hold, off: "Still"),
                    .note("Lays the flaws of real paper over the picture: grain, folds and stains. Hold frames is how long one sheet stays before the next one comes, all the way left it is always the same one. Random rotation is how far each new sheet may turn. The flaws only darken, so they don't show on black.")]
        case .censor:
            let r = FXRows(at: \.censor, now: \.censorSettings), c = censorSettings
            var out = [r.pick("Look", "style", \.style, CensorStyle.allCases) { $0.title }, r.dial(c.style == .pixels ? "Block size" : "Blur strength", "blockSize", \.blockSize)]
            out.append(FXRow(title: "Area", fields: ["area", "box", "anchor", "track", "target", "boxAt", "scale", "areaTrack"], kind: .censor(.area)))
            if c.area.drawn || c.faces || c.people || c.eyeBlur { out.append(r.dial("Soft edge", "feather", \.feather)) }
            out.append(FXRow(title: "Quick", fields: ["faces", "people", "eyeBlur", "faceTrack", "eyeTrack"], kind: .censor(.found)))
            // (a project from the first test build of 1.5 may still have the bar here: it can be set and turned off)
            if c.eyes { out += [r.flip("Bar over the eyes", "eyes", \.eyes, "A bar over the eyes of every person, cat and dog, as they move")] + Self.bar(r) }
            return out
        case .censorBar:
            let r = FXRows(at: \.censor, now: \.censorSettings)
            return [.note(underLayer ? "A bar over the eyes of every person, cat and dog in the picture under the layer, found frame by frame" : "A bar over the eyes of every person, cat and dog, as they move"),
                    FXRow(title: "Find eyes again", fields: ["eyeTrack"], kind: .censor(.eyes))] + Self.bar(r)
        }
    }
    private static func bar(_ r: FXRows<CensorFX>) -> [FXRow] {
        [r.dial("Bar thickness", "barThickness", \.barThickness), r.dial("Bar width", "barWidth", \.barWidth), r.color("Bar color", "barColor", \.barColor)]
    }
}
