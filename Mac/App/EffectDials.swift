import SwiftUI
@testable import Bombocut

/// One slider of an effect.
struct FXDial: Identifiable {
    let title: String, range: ClosedRange<Double>
    var times = 100.0, unit = "%"
    let get: (ClipFX) -> Double, put: (inout ClipFX, Double) -> Void
    var id: String { title }
}
extension ClipFX {
    /// Every slider it has, the same as on the iPhone. What is picked from a list or switched is in `EffectRows`.
    var dials: [FXDial] {
        func d<T>(_ t: String, _ at: WritableKeyPath<ClipFX, T?>, _ now: KeyPath<ClipFX, T>, _ k: WritableKeyPath<T, Double>, in r: ClosedRange<Double> = 0...1, times: Double = 100, unit: String = "%") -> FXDial {
            FXDial(title: t, range: r, times: times, unit: unit, get: { $0[keyPath: now][keyPath: k] }, put: { f, v in var x = f[keyPath: now]; x[keyPath: k] = v; f[keyPath: at] = x })
        }
        let strength = L("Strength", "Síla"), speed = L("Speed", "Rychlost"), blur = L("Softness", "Měkkost"), noise = L("Noise", "Šum"), turn = L("Angle", "Úhel"), size = L("Size", "Velikost"), sharp = L("Sharpening", "Doostření")
        switch kind {
        case .cameraShake:
            let a = d(strength, \.shake, \.shakeSettings, \.intensity), b = d(speed, \.shake, \.shakeSettings, \.frequency), c = d(L("Rotation", "Natočení"), \.shake, \.shakeSettings, \.rotation)
            return [a, b, c, d(L("Motion blur", "Rozmazání"), \.shake, \.shakeSettings, \.shutter, in: 0...360, times: 1, unit: "°")]
        case .censor:
            let c = censorSettings, own = d(c.style == .pixels ? L("Squares", "Čtverce") : strength, \.censor, \.censorSettings, \.blockSize)
            return [own] + (c.area.drawn || c.faces || c.people || c.eyeBlur ? [d(L("Soft edge", "Měkký okraj"), \.censor, \.censorSettings, \.feather)] : [])
        case .censorBar: return [d(L("Height", "Výška"), \.censor, \.censorSettings, \.barThickness), d(L("Width", "Šířka"), \.censor, \.censorSettings, \.barWidth)]
        case .vhs:
            var out = [d(strength, \.vhs, \.vhsSettings, \.intensity), d(blur, \.vhs, \.vhsSettings, \.softness)]
            out += [d(L("Color bleed", "Přetékání"), \.vhs, \.vhsSettings, \.bleed), d(L("Jitter", "Chvění"), \.vhs, \.vhsSettings, \.jitter), d(noise, \.vhs, \.vhsSettings, \.noise)]
            out += [d(L("Dropouts", "Výpadky"), \.vhs, \.vhsSettings, \.dropouts), d(L("Scanlines", "Řádky"), \.vhs, \.vhsSettings, \.scanlines)]
            if vhsSettings.tracking { out.append(d(L("Band", "Pruh"), \.vhs, \.vhsSettings, \.trackingAmount)) }
            return out
        case .dropShadow:
            return [d(strength, \.shadow, \.shadowSettings, \.opacity), d(blur, \.shadow, \.shadowSettings, \.blur), d(L("Distance", "Vzdálenost"), \.shadow, \.shadowSettings, \.distance), d(turn, \.shadow, \.shadowSettings, \.angle, in: 0...360, times: 1, unit: "°")]
        case .contactShadow:
            let a = [d(strength, \.contact, \.contactSettings, \.opacity), d(blur, \.contact, \.contactSettings, \.blur), d(L("Length", "Délka"), \.contact, \.contactSettings, \.length)]
            return a + [d(turn, \.contact, \.contactSettings, \.angle, in: ContactShadowFX.angles, times: 1, unit: "°"), d(L("Fade", "Ztrácení"), \.contact, \.contactSettings, \.fade)]
        case .stopMotion: return []
        case .slowShutter: return [d(L("Trail", "Šmouha"), \.slowShutter, \.slowShutterSettings, \.shutter, in: 0.1...1)]
        case .dadcam:
            let a = [d(strength, \.dadcam, \.dadcamSettings, \.strength), d(L("Glow", "Záře"), \.dadcam, \.dadcamSettings, \.glow), d(L("Stars", "Hvězdy"), \.dadcam, \.dadcamSettings, \.stars)]
            return a + [d(L("Lens dirt", "Špína"), \.dadcam, \.dadcamSettings, \.dirt), d(sharp, \.dadcam, \.dadcamSettings, \.sharpen)]
        case .lowQuality:
            let a = [d(L("Fewer pixels", "Méně pixelů"), \.lowQuality, \.lowQualitySettings, \.pixelation), d(L("Fewer colors", "Méně barev"), \.lowQuality, \.lowQualitySettings, \.colorLoss)]
            return a + [d(L("Blur", "Neostrost"), \.lowQuality, \.lowQualitySettings, \.blur), d(sharp, \.lowQuality, \.lowQualitySettings, \.sharpen), d(noise, \.lowQuality, \.lowQualitySettings, \.noise)]
        case .lensBlur: return [d(strength, \.lens, \.lensSettings, \.amount), d(L("Lights", "Světla"), \.lens, \.lensSettings, \.highlights), d(L("Flaws", "Vady skla"), \.lens, \.lensSettings, \.imperfections)]
        case .helios:
            return [d(strength, \.helios, \.heliosSettings, \.amount), d(L("Swirl", "Víření"), \.helios, \.heliosSettings, \.swirl), d(L("Sharp middle", "Ostrý střed"), \.helios, \.heliosSettings, \.sharpArea), d(L("Lights", "Světla"), \.helios, \.heliosSettings, \.highlights)]
        case .gaussianBlur: return [d(strength, \.gaussian, \.gaussianSettings, \.amount)]
        case .wiggle:
            let w = [d(strength, \.wiggle, \.wiggleSettings, \.amount), d(size, \.wiggle, \.wiggleSettings, \.size)]
            let hold = FXDial(title: L("Hold frames", "Držet snímky"), range: 0...Double(HoldFrames.most), times: 1, unit: "", get: { Double($0.wiggleSettings.hold) }, put: { f, v in var x = f.wiggleSettings; x.hold = Int(v.rounded()); f.wiggle = x })
            // (held drawings jump by themselves, a speed belongs only to the smooth one)
            return w + [hold] + (wiggleSettings.isSmooth ? [d(speed, \.wiggle, \.wiggleSettings, \.speed)] : [])
        case .paper:
            let hold = FXDial(title: L("Hold frames", "Držet snímky"), range: 0...Double(HoldFrames.most), times: 1, unit: "", get: { Double($0.paperSettings.hold) }, put: { f, v in var x = f.paperSettings; x.hold = Int(v.rounded()); f.paper = x })
            return [d(strength, \.paper, \.paperSettings, \.amount), d(L("Turning", "Natáčení"), \.paper, \.paperSettings, \.rotation, times: 180, unit: "°"), hold]
        case .invertColor: return []
        }
    }
}
extension Effects {
    func value(_ k: LookParam) -> Double { k.get(Bombocut.Look(effects: self)) }
    mutating func put(_ k: LookParam, _ v: Double) { var l = Bombocut.Look(effects: self); k.set(&l, v); self = l.effects }
    func isPlain(_ k: LookParam) -> Bool { abs(value(k) - k.neutral) < 0.001 }
}
