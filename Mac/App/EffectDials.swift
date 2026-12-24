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
    /// The few sliders that matter. The rest stays as it came (or as it was set on the iPhone).
    var dials: [FXDial] {
        func d<T>(_ t: String, _ at: WritableKeyPath<ClipFX, T?>, _ now: KeyPath<ClipFX, T>, _ k: WritableKeyPath<T, Double>, in r: ClosedRange<Double> = 0...1, times: Double = 100, unit: String = "%") -> FXDial {
            FXDial(title: t, range: r, times: times, unit: unit, get: { $0[keyPath: now][keyPath: k] }, put: { f, v in var x = f[keyPath: now]; x[keyPath: k] = v; f[keyPath: at] = x })
        }
        let strength = L("Strength", "Síla"), speed = L("Speed", "Rychlost"), blur = L("Softness", "Měkkost")
        switch kind {
        case .cameraShake: return [d(strength, \.shake, \.shakeSettings, \.intensity), d(speed, \.shake, \.shakeSettings, \.frequency)]
        case .censor: return [d(strength, \.censor, \.censorSettings, \.blockSize)]
        case .censorBar: return [d(L("Height", "Výška"), \.censor, \.censorSettings, \.barThickness), d(L("Width", "Šířka"), \.censor, \.censorSettings, \.barWidth)]
        case .vhs: return [d(strength, \.vhs, \.vhsSettings, \.intensity), d(L("Noise", "Šum"), \.vhs, \.vhsSettings, \.noise)]
        case .dropShadow: return [d(strength, \.shadow, \.shadowSettings, \.opacity), d(blur, \.shadow, \.shadowSettings, \.blur), d(L("Distance", "Vzdálenost"), \.shadow, \.shadowSettings, \.distance)]
        case .contactShadow: return [d(strength, \.contact, \.contactSettings, \.opacity), d(blur, \.contact, \.contactSettings, \.blur), d(L("Length", "Délka"), \.contact, \.contactSettings, \.length)]
        case .stopMotion: return [d(L("Pictures a second", "Obrázků za s"), \.stopMotion, \.stopMotionSettings, \.fps, in: 4...15, times: 1, unit: "")]
        case .slowShutter: return [d(L("Pictures a second", "Obrázků za s"), \.slowShutter, \.slowShutterSettings, \.fps, in: 4...15, times: 1, unit: ""), d(L("Trail", "Šmouha"), \.slowShutter, \.slowShutterSettings, \.shutter, in: 0.1...1)]
        case .dadcam: return [d(strength, \.dadcam, \.dadcamSettings, \.strength), d(L("Glow", "Záře"), \.dadcam, \.dadcamSettings, \.glow)]
        case .lowQuality: return [d(L("Fewer pixels", "Méně pixelů"), \.lowQuality, \.lowQualitySettings, \.pixelation), d(L("Fewer colors", "Méně barev"), \.lowQuality, \.lowQualitySettings, \.colorLoss), d(L("Noise", "Šum"), \.lowQuality, \.lowQualitySettings, \.noise)]
        case .lensBlur: return [d(strength, \.lens, \.lensSettings, \.amount), d(L("Lights", "Světla"), \.lens, \.lensSettings, \.highlights)]
        case .helios: return [d(strength, \.helios, \.heliosSettings, \.amount), d(L("Swirl", "Víření"), \.helios, \.heliosSettings, \.swirl), d(L("Sharp middle", "Ostrý střed"), \.helios, \.heliosSettings, \.sharpArea)]
        case .gaussianBlur: return [d(strength, \.gaussian, \.gaussianSettings, \.amount)]
        case .wiggle: return [d(strength, \.wiggle, \.wiggleSettings, \.amount), d(L("Size", "Velikost"), \.wiggle, \.wiggleSettings, \.size), d(speed, \.wiggle, \.wiggleSettings, \.speed)]
        case .paper: return [d(strength, \.paper, \.paperSettings, \.amount), d(L("Turning", "Natáčení"), \.paper, \.paperSettings, \.rotation)]
        case .invertColor: return []
        }
    }
}
extension Effects {
    func value(_ k: LookParam) -> Double { k.get(Bombocut.Look(effects: self)) }
    mutating func put(_ k: LookParam, _ v: Double) { var l = Bombocut.Look(effects: self); k.set(&l, v); self = l.effects }
    func isPlain(_ k: LookParam) -> Bool { abs(value(k) - k.neutral) < 0.001 }
}
