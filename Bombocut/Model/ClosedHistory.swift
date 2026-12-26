import Combine
import Foundation
#if canImport(UIKit)
import UIKit
#endif

/// Undo and redo of projects closed a moment ago: opened again within five minutes, they go on as if they were never
/// closed (iOS 1.6 08). Only in memory, never in a file and never in iCloud. When iOS ends the app, it is gone.
///
/// Until then the media only these steps mention stays (`ProjectStore.mediaInUse`), so an undone delete plays.
@MainActor
final class ClosedHistory {
    struct Steps {
        var undo: [Project], redo: [Project]
        var isEmpty: Bool { undo.isEmpty && redo.isEmpty }
    }

    private struct Entry {
        /// The project as it was saved when it closed. The steps lead from exactly this one.
        var project: Project
        var steps: Steps
        var until: ContinuousClock.Instant
    }

    var life = Duration.seconds(300)
    /// 4 GB iPhones: the last few projects are enough.
    static let most = 3

    /// The time (tests move it). It goes on while the app is in the background, and no clock change touches it.
    var now: () -> ContinuousClock.Instant = { .now }
    /// Some steps are gone, and with them the reason to keep their media.
    var freed: () -> Void = {}

    /// The one closed last is at the end.
    private var entries: [Entry] = []
    var isEmpty: Bool { entries.isEmpty }
    private var timer: Task<Void, Never>?
    private var memory: AnyCancellable?

    init() {
        #if canImport(UIKit)
        memory = NotificationCenter.default.publisher(for: UIApplication.didReceiveMemoryWarningNotification)
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in MainActor.assumeIsolated { self?.clear() } }
        #endif
    }

    deinit { timer?.cancel() }

    /// The project was closed, the five minutes start.
    func keep(_ project: Project, _ steps: Steps) {
        forget(project.id)
        guard !steps.isEmpty else { return }
        entries.append(Entry(project: project, steps: steps, until: now() + life))
        let over = entries.count - Self.most
        if over > 0 {
            entries.removeFirst(over)
            freed()
        }
        wait()
    }

    /// Work of the closed editor (captions, a translation, tracking) ended and was saved: it is one more step. The five
    /// minutes still count from the closing.
    func update(_ project: Project, _ steps: Steps) {
        expire()
        guard let i = entries.firstIndex(where: { $0.project.id == project.id }) else { return }
        entries[i].project = project
        entries[i].steps = steps
    }

    /// Renamed on Home. A name is no step: undo keeps the new one.
    func renamed(_ old: Project, to new: Project) {
        guard let i = entries.firstIndex(where: { $0.project.id == old.id }), entries[i].project == old else { return }
        entries[i].project = new
        for k in entries[i].steps.undo.indices { entries[i].steps.undo[k].name = new.name }
        for k in entries[i].steps.redo.indices { entries[i].steps.redo[k].name = new.name }
    }

    /// The project opens. Nil when it was closed too long ago, or isn't the one that was closed any more (iCloud brought
    /// a newer one): undo would take that change away without a word.
    func take(_ project: Project) -> Steps? {
        expire()
        guard let i = entries.firstIndex(where: { $0.project.id == project.id }) else { return nil }
        let e = entries.remove(at: i)
        guard e.project == project else {
            freed()
            return nil
        }
        return e.steps
    }

    /// The project was deleted.
    func forget(_ id: UUID) { entries.removeAll { $0.project.id == id } }

    /// iOS is short of memory.
    func clear() {
        guard !entries.isEmpty else { return }
        entries = []
        timer?.cancel()
        freed()
    }

    func expire() {
        let t = now(), before = entries.count
        entries.removeAll { $0.until <= t }
        if entries.count != before { freed() }
    }

    var mediaFiles: Set<String> {
        let t = now()
        return entries.reduce(into: []) { all, e in
            guard e.until > t else { return }
            for p in e.steps.undo { all.formUnion(p.mediaFiles) }
            for p in e.steps.redo { all.formUnion(p.mediaFiles) }
        }
    }

    /// Steps nobody came back for leave memory by themselves.
    private func wait() {
        timer?.cancel()
        guard let next = entries.map(\.until).min() else { return }
        let left = now().duration(to: next)
        timer = Task { [weak self] in
            try? await Task.sleep(for: left)
            guard !Task.isCancelled, let self else { return }
            self.expire()
            self.wait()
        }
    }
}
