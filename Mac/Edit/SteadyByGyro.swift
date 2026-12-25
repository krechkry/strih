import AVFoundation
import Foundation
import SonyMotion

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
    var advice: GyroAdvice.Answer
    var why: String, whyCzech: String
    /// "SteadyShot Active, E 18-105mm F4 G OSS".
    var about: String
    /// The lens didn't write its focal length.
    var needsFocal: Bool

    init(_ m: SonyMotion) {
        let a = GyroAdvice(m)
        (advice, needsFocal) = (a.answer, a.needsFocal)
        (why, whyCzech) = (a.why(.english), a.why(.czech))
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
    private static let key = "macLensFocal"
    static var last: Double? {
        get { let v = UserDefaults.standard.double(forKey: key); return v > 0 ? v : nil }
        set { if let newValue { UserDefaults.standard.set(newValue, forKey: key) } else { UserDefaults.standard.removeObject(forKey: key) } }
    }
    static let range = 3.0...1200.0
}

enum SteadyBy {
    /// How it came out. Written into the project, so the names stay.
    enum Why: String {
        case helped      // the picture got lost here and there, the gyro is used on those frames
        case enough      // the picture was measured well all the way, nothing to help with
        case silent      // the camera's notes don't tell everything that moved (GyroAdvice)
        case still       // the camera hardly moved
        case differs     // the gyro doesn't go with this picture
        case focal       // the lens didn't write its focal length and the picture doesn't tell it
        case gone        // there were no notes, or the file wasn't there
    }

    /// Puts the camera's gyro next to a clip measured from the picture. `typed`: millimetres somebody gave for the lens.
    /// The file is read here, nothing is measured from the picture again, so it takes a moment.
    static func add(_ f: GyroFile, to st: Stabilization, by: SteadyGyro.By, typed: Double? = nil) async throws -> Stabilization {
        guard let picture = st.byPicture, let (shown, _, sure) = picture.frames else { throw EditError(L("The clip has to be measured first.", "Klip se musí nejdřív změřit.")) }
        guard FileManager.default.isReadableFile(atPath: f.url.path) else {
            throw EditError(L("The original of this clip isn't here now. Connect its disk and try again.", "Originál tohohle klipu tu teď není. Připoj jeho disk a zkus to znovu."))
        }
        var out = st
        func plain(_ why: Why, _ g: SteadyGyro = SteadyGyro()) -> Stabilization {
            var g = g
            (g.by, g.why, g.other, g.lost, g.lostMoves, g.lostSure) = (by == .gyro ? .auto : by, why.rawValue, nil, nil, nil, nil)
            g.typed = typed
            out.put(picture)
            g.made = picture.mark
            out.gyro = g
            return out
        }
        let pad = 0.3
        let camera: SonyMotion
        do { camera = try SonyMotion(url: f.url, part: max(0, f.from - pad)...f.to + pad) } catch { return plain(.gone) }
        let advice = GyroAdvice(camera)
        if advice.answer == .impossible { return plain(.silent) }
        if advice.answer == .notRecommended, by != .gyro { return plain(.still) }

        let asset = AVURLAsset(url: f.url)
        guard let track = try await asset.loadTracks(withMediaType: .video).first else { return plain(.gone) }
        let (turned, rate) = try await track.load(.preferredTransform, .nominalFrameRate)
        // where the frames of the analysis are in the camera's file (`Reverser` lays the last frame at 0)
        let frame = 1 / Double(rate > 0 ? rate : 30)
        let own = f.end.map { e in shown.map { e - frame - $0 } } ?? shown
        guard let g = GyroMotion(camera, times: own, orientation: FrameCompositor.orientation(for: turned), backwards: f.end != nil) else { return plain(.differs) }
        guard var fit = g.fit(to: picture, typed: advice.needsFocal ? typed : nil) else { return plain(advice.needsFocal && typed == nil ? .focal : .differs) }
        var n = SteadyGyro(by: by)
        n.found = fit.focal ?? st.gyroRecord?.found
        n.typed = advice.needsFocal ? typed : nil
        if let mm = fit.focal {
            // the same lens as the last time, most likely
            if let was = GyroLens.last, abs(was / mm - 1) < (fit.focalSure ? 0.15 : 0.5), let again = g.fit(to: picture, typed: was) { (fit, n.typed) = (again, was) }
            else if !fit.focalSure { var r = plain(.focal, n); r.gyro?.found = nil; return r }
        }
        let gyro = g.analysis(fit.options, cuts: picture.cuts, shown: shown)
        guard let mixed = picture.rescued(by: gyro) else { return plain(.differs, n) }
        // they part on many frames that the picture is sure of: something moved that the camera didn't write down
        let against = mixed.lost.filter { sure[$0] > 0.5 }.count
        if by != .gyro, Double(against) > 0.35 * Double(sure.count) { return plain(.differs, n) }
        n.other = gyro
        n.why = (mixed.lost.isEmpty ? Why.enough : .helped).rawValue
        out.put(picture)
        n.made = picture.mark
        out.gyro = n
        out.take(by)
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
        guard let lost = g.lost, !lost.isEmpty, let moves = StabMotion.unpack(g.lostMoves, 8), let sure = g.lostSure.flatMap({ Data(base64Encoded: $0) }),
              moves.count == lost.count, sure.count == lost.count, var f = m.frames else { return m }
        for (k, i) in lost.enumerated() where f.moves.indices.contains(i) { f.moves[i] = moves[k]; f.sure[i] = Double(sure[k]) / 255 }
        return StabMotion(aspect: m.aspect, t: f.t, moves: f.moves, sure: f.sure.map { $0 + 1e-6 }, cuts: m.cuts, readout: m.readout, guess: m.guess)
    }
    /// What the gyro alone says, when it was put next to the picture.
    var byGyro: StabMotion? {
        guard let m = motion else { return nil }
        return m.isGyro ? m : gyroRecord?.other.flatMap { $0.isGyro ? $0 : nil }
    }
    /// How many frames the gyro helps on now.
    var helped: Int { motion?.isGyro == true ? 0 : gyroRecord?.lost?.count ?? 0 }

    /// What it goes by, for a model. Nil: footage without a gyro.
    var gyroNote: String? {
        guard let g = gyroRecord else { return motion?.isGyro == true ? "by the gyro" : nil }
        let lens = g.typed.map { ", lens \($0.short) mm" } ?? g.found.map { ", lens \($0.short) mm by the picture" } ?? ""
        if g.by == .gyro { return "by the gyro alone" + lens }
        if helped > 0 { return "by the picture, by the gyro on \(helped) frames where the picture got lost" + lens }
        let why: String = switch g.why.flatMap(SteadyBy.Why.init) {
        case .helped: ", in quick moves it gets lost and \"by\":\"auto\" would use the gyro there"
        case .enough: ", it was measured well all the way"
        case .silent: ", the gyro can't be used: the lens or the sensor moved and the camera didn't write how"
        case .still: ", the camera hardly moved"
        case .differs: ", the gyro doesn't match it"
        case .focal: ", for the gyro say \"focal\", the lens didn't write it"
        case .gone, nil: ""
        }
        return "by the picture" + why
    }

    fileprivate mutating func put(_ m: StabMotion) {
        guard motion != m else { return }
        motion = m
        path = m.plainPath()
    }

    /// By the gyro, by the picture, or the better of them. Everything is there already: false when it isn't.
    @discardableResult
    mutating func take(_ by: SteadyGyro.By) -> Bool {
        guard var g = gyroRecord, let picture = byPicture else { return false }
        let gyro = byGyro
        if by == .gyro, gyro == nil { return false }
        g.by = by
        (g.lost, g.lostMoves, g.lostSure) = (nil, nil, nil)
        var now = picture
        switch by {
        case .gyro: (now, g.other) = (gyro!, picture)
        case .picture: g.other = gyro
        case .auto:
            g.other = gyro
            if let gyro, let mixed = picture.rescued(by: gyro), !mixed.lost.isEmpty, let f = picture.frames {
                now = mixed.motion
                g.lost = mixed.lost
                g.lostMoves = StabMotion.pack(mixed.lost.map { f.moves[$0] })
                g.lostSure = Data(mixed.lost.map { UInt8((min(max(f.sure[$0], 0), 1) * 255).rounded()) }).base64EncodedString()
            }
        }
        put(now)
        g.made = now.mark
        self.gyro = g
        return true
    }
}

private extension StabMotion {
    static func pack(_ v: [StabVec]) -> String { v.flatMap { x in (0..<8).map { Float(x[$0]) } }.withUnsafeBufferPointer { Data(buffer: $0) }.base64EncodedString() }
    static func unpack(_ s: String?, _ ways: Int) -> [StabVec]? {
        guard let d = s.flatMap({ Data(base64Encoded: $0) }), d.count % (ways * 4) == 0 else { return nil }
        return d.withUnsafeBytes { r in
            (0..<d.count / (ways * 4)).map { i in
                var v = StabVec()
                for j in 0..<ways { let x = Double(r.loadUnaligned(fromByteOffset: (i * ways + j) * 4, as: Float.self)); v[j] = x.isFinite ? x : 0 }
                return v
            }
        }
    }
}
