import AVFoundation
@testable import Bombocut

/// A damaged file in the project (a copy cut off by a full disk, a broken download) used to stop the whole preview.
/// Files are looked at once when they come to the timeline, and when the player stops, the one that did it is found. The
/// video goes on without it and the window says which one it is, the same as on the iPhone.
@MainActor
final class Damage {
    weak var stage: Stage?
    private var looked: Set<String> = []
    private var said: Set<String> = []
    private var busy = false

    /// The project was put together: files nobody has looked at yet are opened and asked where they end.
    func look(_ p: Project) {
        let all = p.shownFiles.union(p.audio.filter { !$0.isOff }.map(\.file)).subtracting([Clip.gapFile]), new = all.subtracting(looked)
        guard !new.isEmpty else { return }
        looked.formUnion(new)
        Task { [weak self] in
            _ = await DamagedMedia.beforeExport(p, seconds: 120)
            self?.tell(p)
        }
    }

    private func tell(_ p: Project) {
        // (a file that doesn't open at all says so in the picture and at the top of the window)
        let some = DamagedMedia.missing(in: p, opened: true).filter { !said.contains($0) }
        guard !some.isEmpty else { return }
        said.formUnion(some)
        stage?.anew()
        let list = some.prefix(3).joined(separator: ", ") + (some.count > 3 ? L(" and \(some.count - 3) more", " a další: \(some.count - 3)") : "")
        Desk.shared.say(L("A file is damaged, so it's missing in the video: \(list). Add it again.", "Některý soubor je poškozený, ve videu chybí: \(list). Přidej ho znovu."), bad: true)
    }

    /// The player stopped at `t`.
    func stopped(_ error: Error?, _ p: Project, at t: Double) {
        guard !busy, DamagedMedia.isDamage(error) else { return }
        busy = true
        Desk.shared.say(L("Looking for what stopped the preview…", "Hledám, co náhled zastavilo…"))
        Task {
            _ = await DamagedMedia.beforeExport(p, seconds: 8)
            let found = await DamagedMedia.find(in: p, near: t)
            DamagedMedia.handle(found)
            busy = false
            stage?.anew()
            if let s = DamagedMedia.stopped(at: found, export: false) { Desk.shared.say(s, bad: true) } else { tell(p) }
        }
    }
}
