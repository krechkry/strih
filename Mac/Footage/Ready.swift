import Foundation
import Observation

/// Footage getting ready: everything a model knows about a file (what is said, sounds, calm and good parts, when it was
/// shot, log, the beat) is measured once, in the background, as soon as the person adds it. Where the file came from
/// makes no difference: from the window, from a folder, from a project made by an older version. What was measured stays
/// (`Footage`), so closing a project or the app costs at most the file that was just being measured. What is said comes
/// first, in all the files: an hour of talk is written down in a minute, its picture takes many times longer.
@MainActor @Observable
final class Ready {
    static let shared = Ready()

    /// Waiting to be listened to, the first one next. Then waiting for their picture. And those somebody waits for whole.
    private(set) var line: [String] = []
    private(set) var looks: [String] = []
    private(set) var rush: [String] = []
    /// What couldn't be measured, and why.
    private(set) var trouble: [String: String] = [:]
    /// Goes up with every file that is done.
    private(set) var done = 0
    @ObservationIgnored private var jobs: [String: (words: Bool, task: Task<Void, Never>)] = [:]
    @ObservationIgnored private var places: [String: URL] = [:]
    static let atOnce = 2

    var works: Bool { !line.isEmpty || !looks.isEmpty || !rush.isEmpty || !jobs.isEmpty }

    private static func isNone(_ s: Spoken) -> Bool { s.media == Clip.gapFile || s.media.hasPrefix(Footage.cardName) }
    static func isDone(_ s: Spoken) -> Bool { isNone(s) || Footage.isDone(s) }
    /// What is said and heard in it is known, that is enough to cut talk.
    static func isHeard(_ s: Spoken) -> Bool { isNone(s) || Footage.isHeard(s) }

    /// Measures what isn't yet. `first`: someone waits for these, `words`: only for what is said in them. `ahead`: they
    /// belong to the project that is open, so they go before older ones (when voices can be told apart for the first
    /// time, all the older footage waits for that).
    func want(_ files: [Spoken], first: Bool = false, words: Bool = false, ahead: Bool = false) {
        var new: [String] = [], seen: [String] = []
        for s in files where jobs[s.media] == nil && !Self.isDone(s) && (first || trouble[s.media] == nil) && !new.contains(s.media) {
            let inside = Paths.mediaURL(s.media)
            places[s.media] = FileManager.default.fileExists(atPath: inside.path) ? inside : s.path.map { URL(fileURLWithPath: $0) } ?? inside
            if Self.isHeard(s) { seen.append(s.media) } else { new.append(s.media) }
        }
        // (measured by an older version, or the app was closed before its frames were chosen)
        if !first { for s in files where Self.isDone(s) && !glances.contains(s.media) {
            let inside = Paths.mediaURL(s.media)
            // (without reading all that was measured: there may be hundreds of them when the app opens)
            guard s.still != true, let k = Footage.key(s), !Storyboard.isReady(k), FileManager.default.fileExists(atPath: inside.path) else { continue }
            places[s.media] = inside
            glances.append(s.media)
        } }
        if first || ahead { line = new + line.filter { !new.contains($0) } } else { line += new.filter { !line.contains($0) } }
        looks += seen.filter { !looks.contains($0) }
        if first, !words { rush = new + seen }
        go()
    }

    /// What comes next: words before pictures. New footage doesn't wait for the picture of an hour of something else.
    private func next() -> (media: String, words: Bool)? {
        if jobs.count < Self.atOnce, let m = rush.first {
            for k in [\Ready.rush, \Ready.line, \Ready.looks] { self[keyPath: k].removeAll { $0 == m } }
            return (m, false)
        }
        if jobs.values.filter(\.words).count < Self.atOnce, !line.isEmpty { return (line.removeFirst(), true) }
        guard jobs.count < Self.atOnce, !jobs.values.contains(where: \.words), !looks.isEmpty else { return nil }
        return (looks.removeFirst(), false)
    }

    private func go() {
        while let (m, words) = next() {
            let url = places[m] ?? Paths.mediaURL(m)
            jobs[m] = (words, Task {
                do {
                    if let why = Self.why(Reading.of(url)) { throw EditError(why) }
                    try await Footage.$pace.withValue(.utility) { _ = try await Footage.measure(media: m, at: url, words: words) }
                    trouble[m] = nil
                } catch { trouble[m] = (error as? EditError)?.text ?? error.localizedDescription }
                jobs[m] = nil
                done += 1
                let s = Spoken(name: "", media: m, words: [])
                // (the model that tells voices apart came while its picture was measured)
                if trouble[m] == nil, !Self.isHeard(s) { if !line.contains(m) { line.append(m) } } else if words, Footage.isBlind(s) { if !looks.contains(m) { looks.append(m) } } else { glances.append(m) }
                go()
            })
        }
        glance()
    }

    private static func why(_ r: Reading) -> String? {
        switch r {
        case .fine, .broken: nil
        case .locked: "the app isn't allowed to read its file, the person allows its folder in the Bombocut window"
        case .away(let disk): "its disk \"\(disk)\" isn't connected"
        case .gone: "its file isn't on this Mac now, it isn't where it was"
        }
    }
    /// These can be read again: what couldn't be measured is tried once more.
    func again(_ files: [Spoken]) {
        for s in files { trouble[s.media] = nil }
        want(files)
    }

    /// Frames for the storyboard, only when everything is measured: nobody waits for them, they make the first look quick.
    @ObservationIgnored private var glances: [String] = []
    @ObservationIgnored private var glancing: Task<Void, Never>?
    private func glance() {
        guard glancing == nil, !works, !glances.isEmpty else { return }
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

    /// How far these files are together, 0 to 1 (nil: all of them are done, or can't be). `hears`: what is said comes
    /// first, `done` counts the files where it is known.
    func part(_ files: [Spoken]) -> (done: Int, all: Int, part: Double, hears: Bool)? {
        let left = files.filter { !Self.isDone($0) && trouble[$0.media] == nil }
        guard !left.isEmpty else { return nil }
        let now = InWork.now(), some = left.reduce(0.0) { $0 + max(now[$1.media] ?? 0, Self.isHeard($1) ? InWork.Meter.ear : 0) }
        let deaf = left.count { !Self.isHeard($0) }, hears = deaf > 0
        return (files.count - (hears ? deaf : left.count), files.count, (Double(files.count - left.count) + some) / Double(files.count), hears)
    }

    /// Waits until these files are measured (`words`: until what is said in them is known), but only `limit` seconds: a
    /// program with a model in it gives up when an answer takes long. What is still missing, for a model to read (nil:
    /// nothing is).
    func wait(_ files: [Spoken], _ limit: Double, words: Bool = false) async -> String? {
        func left() -> [Spoken] { files.filter { !(words ? Self.isHeard($0) : Self.isDone($0)) && trouble[$0.media] == nil } }
        for s in files where !Self.isDone(s) { trouble[s.media] = nil }
        want(files, first: true, words: words)
        let end = Date(timeIntervalSinceNow: limit)
        while !left().isEmpty, Date() < end, !Task.isCancelled { try? await Task.sleep(for: .milliseconds(60)) }
        // (nobody waits any more, the words of other files go first again)
        if !words { rush.removeAll { m in files.contains { $0.media == m } } }
        let rest = left()
        guard !rest.isEmpty else { return nil }
        let now = InWork.now(), at = rest.compactMap { s in Self.far(s, now).map { "\(s.name) at \(Int($0 * 100)) %" } }
        return "the app is still getting the footage ready: \(files.count - rest.count) of \(files.count) files are done"
            + (at.isEmpty ? "" : ", now \(at.joined(separator: ", "))") + (Gentle.isOn ? " (slowly, the person is playing the video or exporting)" : "")
            + ". It goes on by itself, ask again in a moment"
    }

    /// How far a file is that is being measured now (one from a folder goes by its own name).
    private static func far(_ s: Spoken, _ now: [String: Double]) -> Double? { now[s.media] ?? s.path.flatMap { now[($0 as NSString).lastPathComponent] } }

    /// Files whose words are known and whose picture isn't yet, for a model to read (nil: none).
    func unseen(_ files: [Spoken]) -> String? {
        let blind = files.filter { Self.isHeard($0) && !Self.isDone($0) && trouble[$0.media] == nil }
        guard !blind.isEmpty else { return nil }
        let now = InWork.now(), names = blind.prefix(8).map { s in s.name + (Self.far(s, now).map { " (\(Int($0 * 100)) %)" } ?? "") }.joined(separator: ", ")
        return "the app still measures the picture of \(names)\(blind.count > 8 ? " and \(blind.count - 8) more" : ""): calm and good parts, faces, what is in it. "
            + "For long footage that takes many minutes and comes by itself. What is said and heard in them is complete, storyboard and frames show them, so work with that now"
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
