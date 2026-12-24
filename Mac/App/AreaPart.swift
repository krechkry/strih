import SwiftUI
@testable import Bombocut

// Where an adjustment layer works: the whole picture, a rectangle or an ellipse drawn in it, the people, the main thing.

extension Session {
    /// nil: the whole picture again.
    func setArea(_ shape: AdjustArea.Shape?) {
        let ids = Set(pickedLayers.filter(\.isAdjustment).map(\.id))
        guard !ids.isEmpty else { return }
        if shape != nil { show(ids) }
        change(Tool.area.name, still: true) { q in
            for id in ids {
                guard let shape else { try q.apply(.area(layer: id, nil, place: nil)); continue }
                var a = q.overlays.first { $0.id == id }?.area ?? AdjustArea()
                a.shape = shape
                try q.apply(.area(layer: id, a, place: nil))
            }
        }
    }
}

struct AreaPart: View {
    let s: Session, o: Overlay
    private func edit(_ q: inout Project, _ body: (inout AdjustArea) -> Void) { if let k = q.overlays.firstIndex(where: { $0.id == o.id }), var a = q.overlays[k].area { body(&a); q.overlays[k].area = a } }
    private func pose(_ q: inout Project, _ at: Double, _ body: (inout ClipTransform) -> Void) { if let k = q.overlays.firstIndex(where: { $0.id == o.id }) { q.overlays[k].changePose(at: at) { t, _ in body(&t) } } }

    var body: some View {
        let a = o.area ?? AdjustArea(), name = Tool.area.name
        Fold(tool: .area, remove: { s.setArea(nil) }) {
            Choice(pick: Binding { a.shape } set: { s.setArea($0) }, all: [(.rect, loc("Rectangle")), (.ellipse, loc("Ellipse"))], wide: true)
            Choice(pick: Binding { a.shape } set: { s.setArea($0) }, all: [(.people, loc("People")), (.subject, loc("Main subject"))], wide: true)
            Text(a.shape.drawn ? L("Move it, size it and turn it in the picture.", "V obraze ji posuneš, zvětšíš i otočíš.") : loc(a.shape == .people ? "Finds the people in the picture under the layer, frame by frame." : "Finds the main subject in the picture under the layer, frame by frame."))
                .font(.small).foregroundStyle(Ink.soft).fixedSize(horizontal: false, vertical: true)
            Dial(title: loc("Soft edge"), value: a.feather, range: 0...1, zero: AdjustArea().feather, unit: "%", live: { v in s.preview(still: true) { edit(&$0) { $0.feather = v } } }, done: { s.keepPreview(name, still: true) })
            SwitchRow(title: loc("Invert area"), on: a.invert, note: loc("Changes everything except the area")) { v in s.change(name, still: true) { edit(&$0) { $0.invert = v } } }
            if a.shape.drawn { place }
        }
    }
    private func dial(_ n: String, _ v: Double, _ r: ClosedRange<Double>, _ zero: Double, times: Double = 100, _ unit: String = "%", _ put: @escaping (inout ClipTransform, Double) -> Void) -> some View {
        Dial(title: n, value: v, range: r, zero: zero, times: times, unit: unit, live: { v in s.show([o.id]); let at = s.stage.time; s.preview(still: true) { pose(&$0, at) { put(&$0, v) } } }, done: { s.keepPreview(Tool.area.name, still: true) })
    }
    @ViewBuilder private var place: some View {
        let at = s.stage.time, t = o.pose(at: at).transform, k = max(0.01, abs(t.scale))
        dial(L("Width", "Šířka"), k * t.stretchX, 0.02...2, 0.5) { $0.stretchX = $1 / max(0.01, abs($0.scale)) }
        dial(L("Height", "Výška"), k * t.stretchY, 0.02...2, 0.5) { $0.stretchY = $1 / max(0.01, abs($0.scale)) }
        dial(L("Sideways", "Do strany"), t.x, -1...1, 0) { $0.x = $1 }
        dial(L("Up and down", "Nahoru a dolů"), t.y, -1...1, 0) { $0.y = $1 }
        dial(L("Rotate", "Natočení"), t.rotation, -Double.pi...Double.pi, 0, times: 180 / .pi, "°") { $0.rotation = $1 }
        Button(loc("Center the area")) { s.change(Tool.area.name, still: true) { pose(&$0, at) { $0 = ClipTransform(scale: AdjustArea.startScale) } } }.buttonStyle(Plain())
    }
}
