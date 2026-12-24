import AppKit
import CoreText

/// Footage at one glance: frames where the picture changes, and beside each what is said there, what is heard and what
/// can be measured about how it is said. One picture and one text for a model, or a file to read anywhere.
@MainActor
enum Overview {
    /// One file, with the words as they are in the project (the person may have corrected them).
    struct Shown {
        var name: String, url: URL, file: FootageFile, words: [Spoken.Word], signs: [Sign]
        /// Whose words they are.
        var cast = Cast(), runs: [FileVoices.Run] = []
    }

    /// The voices of all these files together.
    static func voices(_ all: [Shown], _ cast: Cast) -> [Shown] {
        all.map { s in
            var s = s
            (s.cast, s.runs) = (cast, cast.isMore ? cast.runs(s.file.key, s.words) : [])
            return s
        }
    }

    /// Footage called what the person or the sorting called it.
    static func named(_ all: [Shown], in doc: ProjectDoc) -> [Shown] {
        guard !doc.shelf.names.isEmpty else { return all }
        return all.map { s in
            var s = s
            if let m = doc.spoken.first(where: { $0.name == s.name })?.media, let n = doc.shelf.names[m] { s.file.name = n }
            return s
        }
    }

    /// As many pictures as can still be seen well in one answer.
    static let most = 24
    /// The answer as a whole has to fit into the app the model runs in.
    private static let letters = 15_000

    static func shown(_ s: Spoken) async -> Shown? {
        guard let f = Footage.known(s) else { return nil }
        let inside = Paths.mediaURL(s.media)
        let url = FileManager.default.fileExists(atPath: inside.path) ? inside : s.path.map { URL(fileURLWithPath: $0) } ?? inside
        return Shown(name: s.name, url: url, file: f, words: s.words, signs: Sign.of(s.words, levels: s.words.isEmpty ? [] : await Footage.levels(s), sounds: f.song == nil ? f.sounds : []))
    }

    /// Footage of a folder that is no project yet.
    static func shown(_ x: Footage.Found) async -> Shown {
        let words = x.file.words, levels = words.isEmpty ? [] : await Footage.levels(Spoken(name: x.file.name, media: "", words: [], key: x.file.key))
        return Shown(name: x.file.name, url: x.url, file: x.file, words: words, signs: Sign.of(words, levels: levels, sounds: x.file.song == nil ? x.file.sounds : []))
    }

    // MARK: For a model

    /// All of these files, or a part of them when there are too many (`page`, from 1).
    static func whole(_ all: [Shown], page: Int = 1, pictures: Bool = true, tell: (Double, String) -> Void = { _, _ in }) async throws -> (image: Data?, text: String) {
        let pages = max(1, (all.count + most - 1) / most)
        guard page >= 1, page <= pages else { throw EditError("there are \(pages) pages") }
        let here = Array(all[((page - 1) * most)..<min(all.count, page * most)])
        var boards: [[PictureBoard.Cell]] = [], broken: [Int: String] = [:]
        for (k, s) in here.enumerated() {
            tell(Double(k) / Double(here.count), s.name)
            // (one file that can't be read doesn't take the others with it)
            do {
                var c = try await cells(s)
                // (a program with a model in it doesn't wait until the Mac has its reading ready, a command in a terminal does)
                if Storyboard.canRead || Patience.limit > 100, s.file.kind == .video {
                    try? await Storyboard.readSigns(s.url, s.file)
                    c = try await cells(s)
                }
                boards.append(c)
            } catch {
                broken[k] = (error as? EditError)?.text ?? error.localizedDescription
                boards.append([])
            }
        }
        let unread = here.indices.filter { broken[$0] == nil && !Storyboard.isReady(here[$0].file) }.map { here[$0] }
        if !unread.isEmpty { Task(priority: .utility) { for s in unread { try? await Storyboard.readSigns(s.url, s.file) } } }
        boards = PictureBoard.fewer(boards, most)
        let count = boards.reduce(0) { $0 + $1.count }
        // (a song or a file that can't be used has no picture, and a line of its own)
        let room = max(60, letters / max(1, count) - 90)
        var text: [String] = []
        for (n, (s, c)) in zip(here, boards).enumerated() {
            text.append(head(s))
            if let b = broken[n] { text.append("  its picture can't be read: \(b)") }
            if let l = names(s) { text.append(l) }
            if s.cast.isMore, let v = s.cast.about(s.file.key) { text.append("  voices: \(v)") }
            for x in c where s.file.kind == .video { text.append(line(s, x.from, x.to, "picture \(x.at.short)" + (x.reads.map { " reads \"\($0)\"" } ?? ""), room)) }
        }
        if here.contains(where: { !$0.runs.isEmpty }) { text.append("(\(Cast.legend))") }
        if pages > 1 { text.append(page < pages ? "(page \(page) of \(pages), go on with page \(page + 1))" : "(page \(page) of \(pages), the last one)") }
        if !unread.isEmpty { text.append("(what is written in the pictures is being read now, ask again in a minute if you look for a name or a sign)") }
        guard pictures, count > 0 else { return (nil, text.joined(separator: "\n")) }
        var frames: [(image: CGImage, text: String)] = []
        for (s, c) in zip(here, boards) {
            for x in c { if let i = try? await Storyboard.frame(s.url, s.file, x.at) { frames.append((i, s.file.kind == .photo ? s.name : "\(s.name)  \(x.at.short)")) } }
        }
        guard !frames.isEmpty else { return (nil, text.joined(separator: "\n")) }
        return (try sheet(frames), text.joined(separator: "\n"))
    }

    /// A part of one file from near: a picture every half a second, or as often as fits.
    static func near(_ s: Shown, from a: Double, to b: Double, every: Double? = nil, pictures: Bool = true) async throws -> (image: Data?, text: String) {
        guard s.file.kind == .video, s.file.problem == nil else { throw EditError("\(s.name) has no moving picture, see footage") }
        let a = max(0, a), b = min(s.file.length, b)
        guard b - a >= 0.1 else { throw EditError("\(s.name) is \(s.file.length.short) s long, \"from\" has to be less than \"to\"") }
        let step = max(every.map { max(0.04, $0) } ?? 0.5, (b - a) / Double(most))
        let times = stride(from: a + step / 2, to: b, by: step).prefix(most).map { $0 }
        let at = times.isEmpty ? [(a + b) / 2] : times
        var text = ["\(s.name) \(a.short)-\(b.short), a picture every \(step.short) s"], frames: [(image: CGImage, text: String)] = [], bad: Error?
        for t in at {
            let (from, to) = (max(a, t - step / 2), min(b, t + step / 2))
            text.append(line(s, from, to, "picture \(t.short)", 200))
            if pictures { do { frames.append((try await Storyboard.frame(s.url, s.file, t), "\(s.name)  \(t.short)")) } catch { bad = error } }
        }
        if let bad, frames.isEmpty { throw bad }
        return (pictures ? try sheet(frames) : nil, text.joined(separator: "\n"))
    }

    private static func cells(_ s: Shown) async throws -> [PictureBoard.Cell] {
        guard s.file.kind != .sound, s.file.problem == nil else { return [] }
        return try await Storyboard.board(s.url, s.file).cells
    }

    /// One line about a file: what it is and how it looks.
    private static func head(_ s: Shown) -> String {
        let f = s.file, lines = f.text(s.name == f.name ? nil : s.name, words: 0).components(separatedBy: "\n")
        // (its words, the sounds and the talk are said part by part)
        let keep = f.kind == .video && f.problem == nil ? ["  picture:", "  good parts:"] : ["  picture:", "  song:", "  it gets loud", "  CAN'T"]
        return ([lines[0]] + lines.dropFirst().filter { l in keep.contains { l.hasPrefix($0) } }.map { $0.trimmingCharacters(in: .whitespaces) } + (f.unheard == true ? ["someone speaks, not written down yet"] : [])).joined(separator: " | ")
    }

    /// Where to put a name to somebody, and where one may be said.
    private static func names(_ s: Shown) -> String? {
        guard s.file.kind == .video, s.file.problem == nil else { return nil }
        var out: [String] = []
        if let m = Meeting.first(s.file, s.words) { out.append("a face is first seen well\(m.speaks ? " while someone speaks" : ", nobody speaks then,") at \(m.at.short) \(m.side)") }
        for r in Meeting.introductions(s.words).prefix(3) {
            out.append("maybe a name at \(s.words[r.lowerBound].from.short): w\(r.lowerBound + 1)-\(r.upperBound + 1) \"\(s.words[r].map(\.text).joined(separator: " "))\"")
        }
        return out.isEmpty ? nil : "  " + out.joined(separator: " | ")
    }

    /// "  0.00-8.56 picture 3.20 | louder +6 dB 3.4-5.0 | w1-12 "..."".
    private static func line(_ s: Shown, _ a: Double, _ b: Double, _ what: String, _ room: Int) -> String {
        var out = ["  \(a.short)-\(b.short) \(what)"]
        let signs = s.signs.filter { $0.from >= a && $0.from < b }
        if !signs.isEmpty { out.append(signs.prefix(8).map { "\($0.text) \($0.from.short)-\($0.to.short)" }.joined(separator: ", ")) }
        let said = s.words.indices.filter { k in let m = (s.words[k].from + s.words[k].to) / 2; return m >= a && m < b }
        if let i = said.first, let j = said.last { out.append((i == j ? "w\(i + 1)" : "w\(i + 1)-\(j + 1)") + " \"" + short(s.cast.say(s.runs, s.words, i..<(j + 1)), room) + "\"") }
        return out.joined(separator: " | ")
    }

    /// The beginning and the end of a long text.
    nonisolated static func short(_ t: String, _ room: Int) -> String {
        guard t.count > room else { return t }
        return t.prefix(room * 2 / 3).trimmingCharacters(in: .whitespaces) + " ... " + t.suffix(room / 3).trimmingCharacters(in: .whitespaces)
    }

    /// Pictures side by side, as big as they can be on a sheet that a model still sees whole, their times under them.
    static func sheet(_ frames: [(image: CGImage, text: String)]) throws -> Data {
        guard !frames.isEmpty else { throw EditError("there are no pictures") }
        // how high each is when it is 1 wide. A row is as high as its highest picture
        let high = frames.map { Double($0.image.height) / Double(max(1, $0.image.width)) }, limit = 1540.0, strip = 24.0
        let most = Double(frames.map(\.image.width).max() ?? 1)
        var best = (columns: 1, width: 0.0)
        for c in 1...frames.count {
            let rows = stride(from: 0, to: high.count, by: c).map { high[$0..<min($0 + c, high.count)].max() ?? 1 }
            let room: Double = limit - Double(rows.count) * strip
            let w = min(limit / Double(c) - 6, room / rows.reduce(0, +), most)
            if w > best.width { best = (c, w) }
        }
        let size = CGSize(width: max(1, best.width.rounded(.down)), height: max(1, (best.width * (high.max() ?? 1)).rounded(.down)))
        var quality = 0.72, out = Data()
        repeat {
            out = try FrameMaker.lay(frames, size, columns: best.columns, quality: quality)
            quality -= 0.14
        } while out.count > 650_000 && quality > 0.25
        return out
    }
}
