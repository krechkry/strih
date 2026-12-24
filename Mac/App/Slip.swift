import SwiftUI
@testable import Bombocut

/// Which part of the footage plays, without moving the clip. While it is held, the picture shows how it will start and end.
struct SlipPart: View {
    let s: Session, c: Clip
    @State private var held: Double?
    var body: some View {
        let long = c.outPoint - c.inPoint, id = c.id
        Fold(tool: .slip, open: false) {
            Dial(title: L("Plays from", "Hraje od"), value: held ?? c.inPoint, range: 0...max(0.01, c.sourceDuration - long), times: 1, unit: "s", digits: 1, live: { v in
                held = v
                s.stage.pause()
                var n = c
                n.slip(to: v)
                let name = Files.name(c.mediaFile)
                s.show(Peek(left: .init(clip: n, at: n.inPoint, name: name, moves: true), right: .init(clip: n, at: max(n.inPoint, n.outPoint - s.stage.frame * c.speed), name: name, moves: true), whole: true))
            }, done: {
                guard let v = held else { return }
                held = nil
                s.peek = nil
                s.arrange(Tool.slip.name) { $0.editClips([id]) { $0.slip(to: v) } }
            })
            Text(L("Another part of the shot. The clip stays in its place and just as long.", "Jiná část záběru. Klip zůstane na svém místě a bude stejně dlouhý.")).font(.small).foregroundStyle(Ink.soft).fixedSize(horizontal: false, vertical: true)
        }
        .onDisappear { if held != nil { s.peek = nil } }
    }
}

/// The same for a sound: which part of the song plays.
struct SlipSound: View {
    let s: Session, a: AudioItem
    var body: some View {
        let id = a.id
        Fold(tool: .slip, changed: false) {
            Dial(title: L("Plays from", "Hraje od"), value: a.inPoint, range: 0...max(0.01, a.sourceDuration - a.duration * a.speed), times: 1, unit: "s", digits: 1,
                 live: { v in s.preview(settled: true) { if let k = $0.audio.firstIndex(where: { $0.id == id }) { $0.audio[k].inPoint = v } } }, done: { s.keepPreview(Tool.slip.name, settled: true) })
            Text(L("Another part of the sound in the same place.", "Jiná část zvuku na stejném místě.")).font(.small).foregroundStyle(Ink.soft).fixedSize(horizontal: false, vertical: true)
        }
    }
}

extension Session {
    /// An adjustment layer at the playhead, over everything that is there: colors, filters and effects for more clips at once.
    func addLayer() {
        // (over the marked part when there is one)
        let r = part, t = r?.lowerBound ?? stage.grid(min(stage.time, max(0, p.duration - 0.5))), long = r?.long ?? min(Defaults.layerLength, max(0.5, p.duration - t)), id = UUID()
        let ok = change(Tool.layer.name, still: true) { q in
            var o = Overlay(kind: .adjustment, start: t, duration: long)
            o.id = id
            q.placeNewOverlay(&o)
            q.overlays.append(o)
        }
        if ok { stage.pause(); picked = [id]; point(.adjust); if let r { come(into: r); sayOver(r, L("The adjustment layer", "Vrstva úprav")) } }
    }
    /// Only adjustment layers are selected: they have no picture of their own to move, crop or mask.
    var picksLayer: Bool { let some = p.overlays.filter { picked.contains($0.id) }; return !some.isEmpty && some.count == picked.count && some.allSatisfy(\.isAdjustment) }
}
