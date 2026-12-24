import Foundation
import Observation

/// Footage getting ready: everything a model knows about a file (what is said, sounds, calm and good parts, when it was
/// shot, log, the beat) is measured once, in the background, as soon as the person adds it. Where the file came from
/// makes no difference: from the window, from a folder, from a project made by an older version. What was measured stays
/// (`Footage`), so closing a project or the app costs at most the file that was just being measured.
@MainActor @Observable
final class Ready {
    static let shared = Ready()

    /// Waiting to be measured here, the first one next.
    private(set) var line: [String] = []
    /// What couldn't be measured, and why.
    private(set) var trouble: [String: String] = [:]
    /// Goes up with every file that is done.
    private(set) var done = 0
    @ObservationIgnored private var jobs: [String: Task<Void, Never>] = [:]
    @ObservationIgnored private var places: [String: URL] = [:]
    /// Two at once: one listens while the other looks.
    static let atOnce = 2

    var works: Bool { !line.isEmpty || !jobs.isEmpty }

    static func isDone(_ s: Spoken) -> Bool { s.media == Clip.gapFile || s.media.hasPrefix(Footage.cardName) || Footage.isDone(s) }

    /// Measures what isn't yet. `first`: someone waits for these.
    func want(_ files: [Spoken], first: Bool = false) {
        var new: [String] = []
        for s in files where jobs[s.media] == nil && !Self.isDone(s) && (first || trouble[s.media] == nil) && !new.contains(s.media) {
            let inside = Paths.mediaURL(s.media)
            places[s.media] = FileManager.default.fileExists(atPath: inside.path) ? inside : s.path.map { URL(fileURLWithPath: $0) } ?? inside
            new.append(s.media)
        }
        // (measured by an older version, or the app was closed before its frames were chosen)
        if !first { for s in files where Self.isDone(s) && !glances.contains(s.media) {
            let inside = Paths.mediaURL(s.media)
            // (without reading all that was measured: there may be hundreds of them when the app opens)
            guard s.still != true, let k = Footage.key(s), !Storyboard.isReady(k), FileManager.default.fileExists(atPath: inside.path) else { continue }
            places[s.media] = inside
            glances.append(s.media)
        } }
        if first { line = new + line.filter { !new.contains($0) } } else { line += new.filter { !line.contains($0) } }
        go()
    }

    private func go() {
        while jobs.count < Self.atOnce, !line.isEmpty {
            let m = line.removeFirst(), url = places[m] ?? Paths.mediaURL(m)
            jobs[m] = Task {
                do {
                    guard FileManager.default.fileExists(atPath: url.path) else { throw EditError("its file isn't on this Mac now (is its disk connected?)") }
                    try await Footage.$pace.withValue(.utility) { _ = try await Footage.measure(media: m, at: url) }
                    trouble[m] = nil
                } catch { trouble[m] = (error as? EditError)?.text ?? error.localizedDescription }
                jobs[m] = nil
                done += 1
                glances.append(m)
                go()
            }
        }
        glance()
    }

    /// Frames for the storyboard, only when everything is measured: nobody waits for them, they make the first look quick.
    @ObservationIgnored private var glances: [String] = []
    @ObservationIgnored private var glancing: Task<Void, Never>?
    private func glance() {
        guard glancing == nil, line.isEmpty, jobs.isEmpty, !glances.isEmpty else { return }
        let m = glances.removeFirst(), url = places[m] ?? Paths.mediaURL(m)
        glancing = Task {
            if let f = Footage.known(Spoken(name: "", media: m, words: [])), !Storyboard.isReady(f) {
                await Footage.$pace.withValue(.utility) {
                    _ = try? await Storyboard.board(url, f)
                    try? await Storyboard.readSigns(url, f)
                }
            }
            glancing = nil
            glance()
        }
    }

    /// How far these files are together, 0 to 1 (nil: all of them are done, or can't be).
    func part(_ files: [Spoken]) -> (done: Int, all: Int, part: Double)? {
        let left = files.filter { !Self.isDone($0) && trouble[$0.media] == nil }
        guard !left.isEmpty else { return nil }
        let now = InWork.now(), some = left.reduce(0) { $0 + (now[$1.media] ?? 0) }
        return (files.count - left.count, files.count, (Double(files.count - left.count) + some) / Double(files.count))
    }

    /// Waits until these files are measured, but only `limit` seconds: a program with a model in it gives up when an
    /// answer takes long. What is still missing, for a model to read (nil: nothing is).
    func wait(_ files: [Spoken], _ limit: Double) async -> String? {
        func left() -> [Spoken] { files.filter { !Self.isDone($0) && trouble[$0.media] == nil } }
        for s in files { trouble[s.media] = nil }
        want(files, first: true)
        let end = Date(timeIntervalSinceNow: limit)
        while !left().isEmpty, Date() < end, !Task.isCancelled { try? await Task.sleep(for: .milliseconds(60)) }
        let rest = left()
        guard !rest.isEmpty else { return nil }
        let now = InWork.now(), at = rest.compactMap { s in now[s.media].map { "\(s.name) at \(Int($0 * 100)) %" } }
        return "the app is still getting the footage ready: \(files.count - rest.count) of \(files.count) files are done"
            + (at.isEmpty ? "" : ", now \(at.joined(separator: ", "))") + (Gentle.isOn ? " (slowly, the person is playing the video or exporting)" : "")
            + ". It goes on by itself, ask again in a moment"
    }

    /// What will never come by itself, for a model to read and tell the person (nil: nothing).
    func missing(_ files: [Spoken]) -> String? {
        var out: [String] = []
        for s in files { if let t = trouble[s.media] { out.append("\(s.name)\(s.title.map { " \"\($0)\"" } ?? "") can't be measured: \(t)") } }
        let mute = files.filter(Footage.isMute)
        if !mute.isEmpty, !Footage.hears() { out.append("someone speaks in \(mute.map(\.name).joined(separator: ", ")), but " + Self.noModel) }
        return out.isEmpty ? nil : out.joined(separator: "\n")
    }

    static let noModel = """
    there is no transcript: the part of the app that writes down speech isn't on this Mac yet. Tell the person to download it once \
    (about 650 MB) in the Bombocut window: Settings, General, "Writing captions from speech" (in Czech: Nastavení, Obecné, "Přepis řeči na titulky", \
    Stáhnout). Then ask again, the words come by themselves. Everything else about the footage is measured and works without it
    """
}
