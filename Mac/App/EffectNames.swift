import Foundation
@testable import Bombocut

extension CutTransition {
    /// What it is called in a project file and on the pasteboard.
    var key: String { style.map { "style." + $0.kind.rawValue } ?? kind.rawValue }
    var name: String { style.map { loc($0.kind.title) } ?? Self.names[kind].map { $0() } ?? loc(kind.title) }
    private static var names: [MotionAnim: () -> String] {
        [.fade: { loc("Crossfade") }, .smooth: { L("Smooth cut", "Plynulý střih") }, .zoomIn: { L("Zoom in", "Přiblížení") }, .zoomOut: { L("Zoom out", "Oddálení") },
         .slideLeft: { L("Push left", "Posun doleva") }, .slideRight: { L("Push right", "Posun doprava") }, .slideUp: { L("Push up", "Posun nahoru") }, .slideDown: { L("Push down", "Posun dolů") }, .pop: { L("Pop", "Vyskočí") }]
    }
    init(key: String) {
        self.init()
        if key.hasPrefix("style."), let k = CutStyleKind(rawValue: String(key.dropFirst(6))) {
            style = CutStyle(kind: k)
            duration = switch k { case .flash: 0.4; case .lightLeak: 0.9; case .shake: 0.5; default: k.needsMask ? 1 : 0.6 }
        } else { (kind, duration) = (MotionAnim(rawValue: key) ?? .fade, Defaults.transitionLength) }
    }
    static var groups: [(String, [CutTransition])] {
        [(L("Simple", "Jednoduché"), ["fade", "smooth", "zoomIn", "zoomOut", "slideLeft", "slideRight", "slideUp", "slideDown", "pop"].map(CutTransition.init(key:))),
         (L("Bold", "Výrazné"), [CutStyleKind.flash, .lightLeak, .shake, .glitch, .invertFrame].map { CutTransition(key: "style." + $0.rawValue) }),
         (L("Around a person", "Kolem člověka"), [CutStyleKind.flashMask, .subjectSlideUp, .subjectSlideDown, .subjectSlideLeft, .subjectSlideRight].map { CutTransition(key: "style." + $0.rawValue) })]
    }
}

extension FXKind {
    static var groups: [(String, [FXKind])] {
        [(L("Old cameras", "Staré kamery"), [.dadcam, .vhs, .lowQuality]), (L("Movement", "Pohyb"), [.cameraShake, .stopMotion, .slowShutter, .wiggle]),
         (L("Lens", "Objektiv"), [.lensBlur, .helios, .gaussianBlur]), (L("Colors and paper", "Barvy a papír"), [.invertColor, .paper]), (L("Shadows", "Stíny"), [.dropShadow, .contactShadow]), (L("Hide a face", "Schovat tvář"), [.censor, .censorBar])]
    }
    /// The app's name for it, in English (the catalog has the Czech one).
    var name: String { title }
}
