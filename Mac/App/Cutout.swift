import AppKit
import SwiftUI
@testable import Bombocut

/// The masked person as a file for another app: a video you can see through, or white on black.
struct CutoutButton: View {
    let s: Session, id: UUID
    var body: some View {
        Menu {
            Button(L("Only the person, see-through around (.mov)", "Jen člověk, okolí průhledné (.mov)")) { s.cutout(id, .cutout) }
            Button(L("White on black, for a mask elsewhere", "Bíle na černém, jako maska jinam")) { s.cutout(id, .matte) }
        } label: { Pull(text: L("Save the cut-out", "Uložit výřez")) }.menuStyle(.button).buttonStyle(Plain()).fixedSize()
            .help(L("Exactly as the clip looks here, for DaVinci Resolve, Final Cut or Keynote", "Přesně jak klip vypadá tady, pro DaVinci Resolve, Final Cut nebo Keynote"))
    }
}
extension Session {
    func cutout(_ id: UUID, _ mode: MaskExporter.Mode) {
        guard let c = p.clipAnywhere(id), work == nil else { return }
        let to = NSSavePanel(), A = p.canvas.aspect
        to.allowedContentTypes = [.quickTimeMovie]
        to.nameFieldStringValue = Files.name(c.mediaFile) + (mode == .cutout ? L(" cut-out", " výřez") : L(" mask", " maska"))
        to.prompt = loc("Save")
        guard to.runModal() == .OK, let place = to.url else { return }
        work(mode == .cutout ? L("Cutting out", "Vyřezávám") : L("Making the mask", "Dělám masku")) { w in
            let x = MaskExporter()
            let made = try await withTaskCancellationHandler {
                try await Task.detached(priority: .userInitiated) { try await x.run(clip: c, canvasAspect: A, mode: mode) { f in Task { @MainActor in w.part = f } } }.value
            } onCancel: { x.cancel() }
            defer { try? FileManager.default.removeItem(at: made) }
            try Task.checkCancellation()
            // (asked by the panel already whether the old one can go)
            if FileManager.default.fileExists(atPath: place.path) { _ = try FileManager.default.replaceItemAt(place, withItemAt: made) } else { try FileManager.default.copyItem(at: made, to: place) }
            Desk.shared.say(L("Saved: \(place.lastPathComponent)", "Uloženo: \(place.lastPathComponent)"))
        }
    }
}
