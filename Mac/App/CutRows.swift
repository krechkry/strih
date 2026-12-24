import SwiftUI
@testable import Bombocut

// The settings of a transition with a look of its own (a flash, a light leak, a person who slides in), the same as on the
// iPhone. What a look was last used with is what it starts with the next time.

extension CutTransition {
    /// As a person picks it: with the settings its look had the last time.
    var remembered: CutTransition { var n = self; if let k = style?.kind { n.style = CutStyle.remembered(k) }; return n }
}

/// One slider of a transition.
struct CutDial: Identifiable {
    let title: String, range: ClosedRange<Double>
    var times = 100.0, unit = "%"
    let get: (CutStyle) -> Double, put: (inout CutStyle, Double) -> Void
    var id: String { title }
}
extension CutStyle {
    var dials: [CutDial] {
        func d<T>(_ t: String, _ at: WritableKeyPath<CutStyle, T?>, _ now: KeyPath<CutStyle, T>, _ k: WritableKeyPath<T, Double>, in r: ClosedRange<Double> = 0...1, times: Double = 100, unit: String = "%") -> CutDial {
            CutDial(title: loc(t), range: r, times: times, unit: unit, get: { $0[keyPath: now][keyPath: k] }, put: { s, v in var x = s[keyPath: now]; x[keyPath: k] = v; s[keyPath: at] = x })
        }
        switch kind {
        case .flash:
            return [d("Intensity", \.flash, \.flashSettings, \.intensity), d("Glow", \.flash, \.flashSettings, \.glow), d("Peak", \.flash, \.flashSettings, \.peak, in: 0.1...0.9)]
        case .shake:
            let a = [d("Intensity", \.shake, \.shakeSettings, \.intensity), d("Speed", \.shake, \.shakeSettings, \.frequency)]
            return a + [d("Rotation", \.shake, \.shakeSettings, \.rotation), d("Motion blur", \.shake, \.shakeSettings, \.shutter, in: 0...360, times: 1, unit: "°")]
        case .lightLeak:
            let count = CutDial(title: loc("Leaks"), range: 1...6, times: 1, unit: "", get: { Double($0.leakSettings.count) }, put: { s, v in var x = s.leakSettings; x.count = Int(v.rounded()); s.leak = x })
            return [d("Intensity", \.leak, \.leakSettings, \.intensity), d("Speed", \.leak, \.leakSettings, \.speed), count]
        case .glitch:
            return [d("Block size", \.glitch, \.glitchSettings, \.blockSize), d("Randomness", \.glitch, \.glitchSettings, \.randomness), d("RGB split", \.glitch, \.glitchSettings, \.rgbSplit)]
        case .flashMask:
            let a = [d("Glow", \.flashMask, \.flashMaskSettings, \.glow), d("Mask hold", \.flashMask, \.flashMaskSettings, \.hold, in: 0.2...0.85), d("Mask fade in", \.flashMask, \.flashMaskSettings, \.fadeIn)]
            return a + [d("Flash", \.flashMask, \.flashMaskSettings, \.flash), d("Flash length", \.flashMask, \.flashMaskSettings, \.flashLength, in: 0.1...1)]
        case .invertFrame:
            return [d("Negative length", \.invert, \.invertSettings, \.hold, in: 0.15...1), d("Softness", \.invert, \.invertSettings, \.soft), d("Tint amount", \.invert, \.invertSettings, \.tintAmount)]
        case .subjectSlideUp, .subjectSlideDown, .subjectSlideLeft, .subjectSlideRight:
            let a = [d("Slide time", \.slideIn, \.slideInSettings, \.slide, in: 0.3...0.9), d("Snappiness", \.slideIn, \.slideInSettings, \.snap)]
            return a + [d("Motion blur", \.slideIn, \.slideInSettings, \.shutter, in: 0...360, times: 1, unit: "°")]
        }
    }
    /// Another roll of the dice for what is random in it. nil: nothing is.
    var shuffled: CutStyle? {
        var n = self
        switch kind {
        case .shake: n.shake = { var x = shakeSettings; x.seed += 1; return x }()
        case .lightLeak: n.leak = { var x = leakSettings; x.seed += 1; return x }()
        case .glitch: n.glitch = { var x = glitchSettings; x.seed += 1; return x }()
        default: return nil
        }
        return n
    }
}

struct CutStyleRows: View {
    let s: Session, ids: [UUID], style: CutStyle
    private var name: String { loc(style.kind.title) }
    private func change(_ q: inout Project, _ body: (inout CutStyle) -> Void) throws {
        for id in ids {
            guard var c = q.joints.first(where: { $0.id == id })?.cut, var x = c.style, x.kind == style.kind else { continue }
            body(&x)
            c.style = x
            // (only how it looks: nothing on the timeline moves)
            q.editClips([id]) { $0.cut = c }
        }
    }
    private func live(_ body: @escaping (inout CutStyle) -> Void) { s.preview(settled: true) { try change(&$0, body) } }
    private func set(_ body: @escaping (inout CutStyle) -> Void) {
        guard s.change(name, settled: true, { try change(&$0, body) }) else { return }
        remember()
    }
    private func remember() { s.p.joints.first { $0.id == ids.first }?.cut?.style?.remember(); again() }
    /// A look at it with the new settings.
    private func again() {
        guard let j = s.p.joints.first(where: { $0.id == ids.first }), let r = j.span else { return }
        Task { await s.stage.settled(); s.stage.play(from: max(0, r.lowerBound - 0.4), to: r.upperBound + 0.4) }
    }

    var body: some View {
        switch style.kind {
        case .flash: color(loc("Color"), style.flashSettings.color) { c, x in var n = x.flashSettings; n.color = c; x.flash = n }
        case .lightLeak:
            PickRow(title: loc("Color"), value: style.leakSettings.palette, all: LeakPalette.allCases.map { ($0, loc($0.title)) }) { v in set { x in var n = x.leakSettings; n.palette = v; x.leak = n } }
        case .flashMask:
            subject(style.flashMaskSettings.subject) { k, x in var n = x.flashMaskSettings; n.subject = k; x.flashMask = n }
            color(loc("Color"), style.flashMaskSettings.color) { c, x in var n = x.flashMaskSettings; n.color = c; x.flashMask = n }
        case .invertFrame:
            color(loc("Tint"), style.invertSettings.tint) { c, x in var n = x.invertSettings; n.tint = c; if n.tintAmount < 0.05 { n.tintAmount = 0.5 }; x.invert = n }
        case .subjectSlideUp, .subjectSlideDown, .subjectSlideLeft, .subjectSlideRight:
            subject(style.slideInSettings.subject) { k, x in var n = x.slideInSettings; n.subject = k; x.slideIn = n }
        default: EmptyView()
        }
        ForEach(style.dials) { d in
            Dial(title: d.title, value: d.get(style), range: d.range, times: d.times, unit: d.unit, live: { v in live { d.put(&$0, v) } }, done: { if s.keepPreview(name, settled: true) { remember() } })
        }
        if style.kind == .glitch { SwitchRow(title: loc("Flash at the switch"), on: style.glitchSettings.flash) { v in set { x in var n = x.glitchSettings; n.flash = v; x.glitch = n } } }
        if style.kind == .flashMask { SwitchRow(title: loc("Pop in"), on: style.flashMaskSettings.pop) { v in set { x in var n = x.flashMaskSettings; n.pop = v; x.flashMask = n } } }
        HStack(spacing: 6) {
            if let new = style.shuffled { Button { set { $0 = new } } label: { Label(loc("Shuffle"), systemImage: "dice") }.buttonStyle(Plain()) }
            Button(loc("Reset")) { set { [k = style.kind] in $0 = CutStyle.factory(k) } }.buttonStyle(Plain()).disabled(style == CutStyle.factory(style.kind))
        }.padding(.top, 2)
    }
    private func color(_ t: String, _ c: RGBA, _ put: @escaping (RGBA, inout CutStyle) -> Void) -> some View {
        ColorRow(title: t, color: c, live: { c in live { put(c, &$0) } }, done: { if s.keepPreview(name, settled: true) { remember() } })
    }
    private func subject(_ k: SubjectMask.Kind, _ put: @escaping (SubjectMask.Kind, inout CutStyle) -> Void) -> some View {
        PickRow(title: loc("Subject"), value: k, all: SubjectMask.Kind.offered.map { ($0, loc($0.title)) }) { v in set { put(v, &$0) } }
    }
}
