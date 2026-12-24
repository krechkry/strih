import AppKit
@testable import Bombocut

/// What was copied in another app and Cmd V puts into the video: files from the Finder, a picture, words. What was copied
/// last counts, here or there.
enum Elsewhere {
    case files([URL]), picture(NSImage), words(String), tooLong
    /// (a walk through the app by itself leaves the person's own clipboard alone)
    @MainActor static let board = SelfDrive.on ? NSPasteboard(name: .init("cz.krechler.bombocut.walk")) : .general
    /// The state of the pasteboard when something was copied here.
    @MainActor static var ours: Int?

    @MainActor static var now: Elsewhere? {
        let b = board
        guard b.changeCount != ours else { return nil }
        if let u = b.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL], !u.isEmpty { return .files(u) }
        if b.canReadItem(withDataConformingToTypes: [NSPasteboard.PasteboardType.png.rawValue, NSPasteboard.PasteboardType.tiff.rawValue]), let i = NSImage(pasteboard: b) { return .picture(i) }
        guard let t = b.string(forType: .string)?.trimmingCharacters(in: .whitespacesAndNewlines), !t.isEmpty,
              !t.hasPrefix(ShelfDrag.mark), PanelDrag.read(t) == nil else { return nil }
        return t.count > 2000 ? .tooLong : .words(t)
    }
}

extension Session {
    func paste(_ x: Elsewhere) {
        switch x {
        case .files(let u): bring(u, at: stage.time, how: .over)
        case .tooLong: Desk.shared.say(L("What you copied last is too long for a text in the picture. Copy the clip again to paste it.", "Naposled zkopírovaný text je na text do obrazu moc dlouhý. Klip zkopíruj znovu a vlož ho."), bad: true)
        case .words(let t): addText(t)
        case .picture(let i):
            guard let d = i.tiffRepresentation.flatMap(NSBitmapImageRep.init(data:))?.representation(using: .png, properties: [:]) else { return }
            let name = L("Pasted picture", "Vložený obrázek") + ".png", at = FileManager.default.temporaryDirectory.appendingPathComponent("pasted-" + UUID().uuidString, isDirectory: true), u = at.appendingPathComponent(name)
            do {
                try FileManager.default.createDirectory(at: at, withIntermediateDirectories: true)
                try d.write(to: u)
            } catch { return Desk.shared.say(inWords(error), bad: true) }
            bring([u], at: stage.time, how: .over)
        }
    }
}
