import AVFoundation
import Foundation

// Stabilizing by the picture, by the camera's gyro, or by the better of the two on every frame. The same for the window
// and for a model.

/// The camera's own file behind a clip, and how the clip's seconds lie in it. A reversed clip plays a copy without the
/// gyro, a light copy for playing has none either: this is always the original.
struct GyroFile: Hashable, Sendable {
    let file: String
    let from: Double, to: Double
    /// The clip plays a copy made backwards: this second of the original comes first in it.
    let end: Double?

    init?(_ c: Clip) {
        guard !c.still, !c.isGap, c.gifLoop == nil, c.stack == nil else { return nil }
        if let o = c.reversed { (file, from, to, end) = (o.mediaFile, max(0, o.outPoint - c.outPoint), max(0, o.outPoint - c.inPoint), o.outPoint) }
        else { (file, from, to, end) = (c.mediaFile, c.inPoint, c.outPoint, nil) }
        guard to > from else { return nil }
    }

    var url: URL { Paths.mediaURL(file) }
}

/// What the camera wrote about a clip, for a person: may the gyro be used and why.
struct GyroCamera: Hashable, Sendable {
    var answer: GyroAdvice.Answer
    /// One sentence, in English (a key of the catalog).
    var reason: String
    var why: String { loc(reason) }
    /// "SteadyShot Active, E 18-105mm F4 G OSS".
    var about: String
    /// The lens didn't write its focal length.
    var needsFocal: Bool

    init(_ m: SonyMotion) {
        let a = GyroAdvice(m)
        (answer, reason, needsFocal) = (a.answer, a.why(.english), a.needsFocal)
        let mode: String? = switch a.steadyShot { case .off: "SteadyShot Off"; case .standard: "SteadyShot Standard"; case .active: "SteadyShot Active"; case .unknown: nil }
        about = [mode, m.lensName.flatMap { $0.isEmpty ? nil : $0 }].compactMap { $0 }.joined(separator: ", ")
    }

    private static let lock = NSLock()
    private static var known: [GyroFile: GyroCamera?] = [:]

    /// Nil: another camera, a phone, an exported video, or a file that isn't there now. Quick, only the camera's notes are
    /// read, a minute of them at most.
    static func of(_ c: Clip) async -> GyroCamera? {
        guard let f = GyroFile(c) else { return nil }
        let part = f.from.rounded(.down)...max(f.from.rounded(.down) + 1, min(f.to.rounded(.up), f.from.rounded(.down) + 60))
        let key = GyroFile(file: f.file, from: part.lowerBound, to: part.upperBound)
        if let k = lock.withLock({ known[key] }) { return k }
        return await Task.detached(priority: .userInitiated) {
            guard FileManager.default.isReadableFile(atPath: f.url.path) else { return nil }
            let found: GyroCamera?
            do { found = GyroCamera(try SonyMotion(url: f.url, part: part)) } catch { found = nil }
            lock.withLock { if known.count > 500 { known = [:] }; known[key] = .some(found) }
            return found
        }.value
    }
}

private extension GyroFile {
    init(file: String, from: Double, to: Double) { (self.file, self.from, self.to, end) = (file, from, to, nil) }
}

/// Focal lengths of lenses that don't talk to the camera, as somebody typed them.
enum GyroLens {
    private static let key = "gyroLensFocal"
    static var last: Double? {
        get { let v = UserDefaults.standard.double(forKey: key); return v > 0 ? v : nil }
        set { if let newValue { UserDefaults.standard.set(newValue, forKey: key) } else { UserDefaults.standard.removeObject(forKey: key) } }
    }
    static let range = 3.0...1200.0
}

enum SteadyBy {
    enum Problem: LocalizedError {
        case notMeasured, noOriginal
        var errorDescription: String? {
            switch self {
            case .notMeasured: return loc("The clip has to be measured first.")
            case .noOriginal: return loc("The original of this clip isn't here now, its gyro can't be read.")
            }
        }
    }

    /// How it came out. Written into the project, so the names stay.
    enum Why: String {
        case helped      // the picture got lost here and there, the gyro is used on those frames
        case enough      // the picture was measured well all the way, nothing to help with
        case silent      // the camera's notes don't tell everything that moved (GyroAdvice)
        case still       // the camera hardly moved
        case differs     // the gyro doesn't go with this picture
        case focal       // the lens didn't write its focal length and the picture doesn't tell it
        case brief       // too short a clip to line them up
        case gone        // there were no notes, or the file wasn't there
    }

    /// A clip just measured from the picture, with the gyro next to it when its camera wrote one. `wish`: what the person
    /// wanted before (`Stabilization.gyro`), nil means automatic. It never fails: without a gyro, or when the original has
    /// gone meanwhile, it is the clip as it was measured.
    static func lined(_ c: Clip, _ st: Stabilization, wish: SteadyGyro? = nil, stopped: @escaping @Sendable () -> Bool = { Task.isCancelled }) async -> Stabilization {
        guard let f = GyroFile(c), await GyroCamera.of(c) != nil else { return st }
        return await Task.detached(priority: .userInitiated) { try? await add(f, to: st, by: wish?.by ?? .auto, typed: wish?.typed, stopped: stopped) }.value ?? st
    }

    /// Puts the camera's gyro next to a clip measured from the picture. `typed`: millimetres somebody gave for the lens.
    /// The file is read here, nothing is measured from the picture again, so it takes a moment.
    static func add(_ f: GyroFile, to st: Stabilization, by: SteadyGyro.By, typed: Double? = nil, stopped: @Sendable () -> Bool = { Task.isCancelled }) async throws -> Stabilization {
        guard let picture = st.byPicture, let (shown, _, sure) = picture.frames else { throw Problem.notMeasured }
        guard FileManager.default.isReadableFile(atPath: f.url.path) else {
            throw Problem.noOriginal
        }
        func check() throws { if stopped() { throw CancellationError() } }
        var note = SteadyGyro(by: by, typed: typed)
        note.found = st.gyroRecord?.found
        /// By the picture alone, and why.
        func plain(_ why: Why) -> Stabilization {
            var out = st, g = note
            (g.by, g.why, g.made) = (by == .gyro ? .auto : by, why.rawValue, picture.mark)
            out.put(picture)
            out.gyro = g
            return out
        }
        let asset = AVURLAsset(url: f.url)
        guard let track = try await asset.loadTracks(withMediaType: .video).first else { return plain(.gone) }
        let (turned, rate) = try await track.load(.preferredTransform, .nominalFrameRate)
        // Where the frames of the analysis are in the camera's file (`Reverser` lays the last frame at 0). All of them: a clip
        // that was trimmed or cut since keeps the whole analysis.
        let frame = 1 / Double(rate > 0 ? rate : 30)
        let own = f.end.map { e in shown.map { e - frame - $0 } } ?? shown
        guard let first = own.min(), let last = own.max() else { return plain(.gone) }
        let camera: SonyMotion
        do { camera = try SonyMotion(url: f.url, part: max(0, first - 0.1)...max(0, last) + 0.1, stopped: stopped) } catch { try check(); return plain(.gone) }
        try check()
        let advice = GyroAdvice(camera)
        if advice.answer == .impossible { return plain(.silent) }
        if advice.answer == .notRecommended, by != .gyro { return plain(.still) }
        if !advice.needsFocal { note.typed = nil }
        guard shown.count > 12 else { return plain(.brief) }
        guard let g = GyroMotion(camera, times: own, orientation: FrameCompositor.orientation(for: turned), backwards: f.end != nil) else { return plain(.differs) }
        guard var fit = g.fit(to: picture, typed: note.typed) else { return plain(advice.needsFocal && typed == nil ? .focal : .differs) }
        try check()
        if let mm = fit.focal {
            note.found = mm
            // the same lens as the last time, most likely
            if let was = GyroLens.last, abs(was / mm - 1) < (fit.focalSure ? 0.15 : 0.5), let again = g.fit(to: picture, typed: was) { (fit, note.typed) = (again, was) }
            else if !fit.focalSure { note.found = nil; return plain(.focal) }
        }
        let gyro = g.analysis(fit.options, cuts: picture.cuts, shown: shown)
        try check()
        guard let mixed = picture.rescued(by: gyro), let now = mixed.motion.frames else { return plain(.differs) }
        // They part on many frames that the picture is sure of, or the quick shake isn't the same one: something moved that
        // the camera didn't write down, or its clock isn't the video's (slow motion made in the camera).
        let against = mixed.lost.filter { sure[$0] > 0.5 }.count, left = GyroMotion.leaves(gyro, in: picture, without: mixed.lost)
        let differs = Double(against) > 0.35 * Double(sure.count) || left.map { $0 > 0.6 } ?? false
        if differs, by != .gyro { return plain(.differs) }
        var out = st
        out.put(picture)
        note.why = (differs ? Why.differs : mixed.lost.isEmpty ? .enough : .helped).rawValue
        note.made = picture.mark
        if !differs, !mixed.lost.isEmpty {
            note.lost = mixed.lost
            note.lostMoves = StabMotion.pack(mixed.lost.map { now.moves[$0] })
            note.lostSure = StabMotion.pack(mixed.lost.map { now.sure[$0] })
            note.mixed = false
        }
        out.gyro = note
        if by == .gyro { out.goByGyro(gyro) } else { out.take(by) }
        return out
    }
}

extension Stabilization {
    /// The record of the gyro belongs to the analysis that is in use.
    var gyroRecord: SteadyGyro? { gyro.flatMap { g in motion.flatMap { g.made == $0.mark ? g : nil } } }

    /// What the picture alone says, whatever is in use now.
    var byPicture: StabMotion? {
        guard let m = motion else { return nil }
        guard let g = gyroRecord else { return m.isGyro ? nil : m }
        if m.isGyro { return g.other }
        return g.mixed == true ? m.swapping(g)?.motion : m
    }
    /// How many frames the gyro helps on now.
    var helped: Int { motion?.isGyro != true && gyroRecord?.mixed == true ? gyro?.lost?.count ?? 0 : 0 }

    fileprivate mutating func put(_ m: StabMotion) {
        // (how sharp the frames are comes from the picture, whoever tells how they move)
        var m = m
        if m.sharp == nil { m.sharp = motion?.sharp }
        guard motion != m else { return }
        motion = m
        path = m.plainPath()
    }
    fileprivate mutating func goByGyro(_ m: StabMotion) {
        guard m.isGyro, let picture = byPicture, var g = gyroRecord, take(.picture) else { return }
        (g.lost, g.lostMoves, g.lostSure, g.mixed) = (gyro?.lost, gyro?.lostMoves, gyro?.lostSure, gyro?.mixed)
        (g.by, g.other, g.made) = (.gyro, picture, m.mark)
        put(m)
        gyro = g
    }

    /// By the picture, or by the better of the two, when that is only a change of places. False: the gyro has to be read
    /// (`SteadyBy.add`). That is so for the gyro alone too: its analysis is long and quick to get, so a project keeps it only
    /// while it is in use.
    @discardableResult
    mutating func take(_ by: SteadyGyro.By) -> Bool {
        guard var g = gyroRecord, let picture = byPicture else { return false }
        if by == .gyro { return motion?.isGyro == true }
        var now = picture
        if motion?.isGyro != true, g.mixed == true, let back = motion?.swapping(g) { g = back.record }
        if by == .auto, let there = picture.swapping(g) { (now, g) = there }
        (g.by, g.other) = (by, nil)
        put(now)
        g.made = now.mark
        gyro = g
        return true
    }
}

extension StabMotion {
    /// The frames of the record change places with those of this analysis. Nil: there are none.
    fileprivate func swapping(_ g: SteadyGyro) -> (motion: StabMotion, record: SteadyGyro)? {
        guard let lost = g.lost, !lost.isEmpty, let moves = Self.ways(g.lostMoves), let certain = Self.shares(g.lostSure), moves.count == lost.count, certain.count == lost.count,
              var f = frames, lost.allSatisfy(f.moves.indices.contains) else { return nil }
        var g = g
        (g.lostMoves, g.lostSure, g.mixed) = (Self.pack(lost.map { f.moves[$0] }), Self.pack(lost.map { f.sure[$0] }), g.mixed != true)
        for (k, i) in lost.enumerated() { (f.moves[i], f.sure[i]) = (moves[k], certain[k]) }
        // (a hair more, so what is a whole byte stays the same one)
        var m = StabMotion(aspect: aspect, t: f.t, moves: f.moves, sure: f.sure.map { $0 + 1e-6 }, cuts: cuts, readout: readout, guess: guess)
        m.extra = extra
        m.sharp = sharp
        return (m, g)
    }
    fileprivate static func pack(_ v: [StabVec]) -> String { v.flatMap { x in (0..<8).map { Float(x[$0]) } }.withUnsafeBufferPointer { Data(buffer: $0) }.base64EncodedString() }
    fileprivate static func pack(_ v: [Double]) -> String { Data(v.map { UInt8((min(max($0, 0), 1) * 255).rounded()) }).base64EncodedString() }
    private static func shares(_ s: String?) -> [Double]? { s.flatMap { Data(base64Encoded: $0) }.map { $0.map { Double($0) / 255 } } }
    private static func ways(_ s: String?) -> [StabVec]? {
        guard let d = s.flatMap({ Data(base64Encoded: $0) }), d.count % 32 == 0 else { return nil }
        return d.withUnsafeBytes { r in
            (0..<d.count / 32).map { i in
                var v = StabVec()
                for j in 0..<8 { let x = Double(r.loadUnaligned(fromByteOffset: (i * 8 + j) * 4, as: Float.self)); v[j] = x.isFinite ? x : 0 }
                return v
            }
        }
    }
}

extension Stabilization {
    /// What the drawing evens the sharpness out by; nil: it doesn't.
    var even: EvenSource? {
        guard evenSharp == true, isNew, let m = byPicture ?? motion, m.hasSharpness else { return nil }
        return EvenSource(motion: m, ends: path.count > 1 ? [path[0].t, path[path.count - 1].t] : [])
    }
}
