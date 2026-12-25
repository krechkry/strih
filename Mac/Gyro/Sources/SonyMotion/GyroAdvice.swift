import Foundation
import simd

/// Whether it makes sense to straighten a clip by the gyro, and one sentence saying why.
///
/// The name of the menu setting decides nothing: Standard and Active both work when the movement of the sensor is in the
/// file. What spoils it is a lens that stabilizes and keeps its movement to itself (checked on 310 clips, see README).
public struct GyroAdvice: Equatable, Sendable {
    public enum Answer: String, Sendable { case recommended, notRecommended, impossible }
    public enum Reason: String, Sendable {
        /// No stabilization in the camera, the gyro knows everything.
        case everythingRecorded
        /// The sensor stabilized and wrote down how.
        case sensorRecorded
        /// The sensor and the lens stabilized and both wrote down how. Not seen on real footage yet.
        case lensRecorded
        case lensSilent
        case sensorSilent
        case noGyro
        /// There is so little shake that the gyro would add as much as it takes away.
        case stoodStill
    }
    /// What the lens did by itself.
    public enum LensWork: String, Sendable { case still, recorded, silent, unknown }
    public enum Engine: String, Sendable { case gyro, picture, none }

    public var answer: Answer
    public var reason: Reason
    /// What to straighten the clip with.
    public var use: Engine
    public var steadyShot: SonyMotion.SteadyShot
    public var lens: LensWork
    /// The lens did not write its focal length, somebody has to say it before the gyro can be used.
    public var needsFocal: Bool
    /// The camera model was checked against the picture. The hidden correction in Active is known from FX30 only.
    public var cameraChecked: Bool
    /// Shake of the picture by the gyro and the sensor, a share of its width. Nil when it cannot be known.
    public var shake: Double?

    /// Two pixels of a 4K picture: what is left behind by the calculation itself on the measured clips (0.6 to 1.7 px).
    public static let smallestShake = 0.0005

    /// `focal` in millimetres for a lens that does not talk to the camera, when it is known.
    public init(_ motion: SonyMotion, focal: Double? = nil) {
        let frames = motion.frames
        steadyShot = motion.steadyShot
        lens = frames.contains(where: \.lensShiftMissing) ? .silent : frames.contains { !$0.lensShift.isEmpty } ? .recorded : .still
        let written = frames.contains { $0.focal != nil }
        needsFocal = !written && focal == nil
        cameraChecked = motion.model == "ILME-FX30"
        answer = .impossible
        use = .picture
        shake = nil
        reason = .noGyro
        guard frames.contains(where: { !$0.gyro.isEmpty }) else { return }
        if lens == .silent { reason = .lensSilent; return }
        if steadyShot != .off, frames.allSatisfy(\.sensorShift.isEmpty) { reason = .sensorSilent; return }

        var o = CameraPath.Options()
        // a lens that nobody knows counts as a normal one here, only to tell a tripod from a hand
        if !written { o.focal = focal ?? 24 }
        let moved = CameraPath(motion, o).shake()
        shake = moved
        if moved < GyroAdvice.smallestShake { answer = .notRecommended; reason = .stoodStill; use = .none; return }
        answer = .recommended
        use = .gyro
        reason = lens == .recorded ? .lensRecorded : steadyShot == .off ? .everythingRecorded : .sensorRecorded
    }

    private init() {
        answer = .impossible; reason = .noGyro; use = .picture; steadyShot = .unknown; lens = .unknown
        needsFocal = false; cameraChecked = false; shake = nil
    }

    /// For any video. One without movement data (another camera, an iPhone, an exported file) is not an error.
    public static func of(_ url: URL, focal: Double? = nil) throws -> GyroAdvice {
        do { return GyroAdvice(try SonyMotion(url: url), focal: focal) } catch SonyMotion.Problem.noMotion { return GyroAdvice() }
    }

    public enum Language: Sendable { case czech, english }

    /// The word on the label.
    public func label(_ language: Language) -> String {
        switch (answer, language) {
        case (.recommended, .czech): "Doporučeno"
        case (.recommended, .english): "Recommended"
        case (.notRecommended, .czech): "Není potřeba"
        case (.notRecommended, .english): "Not needed"
        case (.impossible, .czech): "Nejde"
        case (.impossible, .english): "Not possible"
        }
    }

    /// Why, in one short sentence.
    public func why(_ language: Language) -> String {
        switch (reason, language) {
        case (.everythingRecorded, .czech): "Stabilizace v kameře byla vypnutá, gyro zná celý pohyb."
        case (.everythingRecorded, .english): "Stabilization in the camera was off, so the gyro knows the whole movement."
        case (.sensorRecorded, .czech): "Stabilizoval jen čip a jeho pohyb je v souboru zapsaný."
        case (.sensorRecorded, .english): "Only the sensor was stabilizing and its movement is in the file."
        case (.lensRecorded, .czech): "Stabilizoval čip i objektiv a pohyb obou je v souboru zapsaný."
        case (.lensRecorded, .english): "The sensor and the lens were stabilizing and both movements are in the file."
        case (.lensSilent, .czech): "Stabilizoval i objektiv a jeho pohyb v souboru chybí."
        case (.lensSilent, .english): "The lens was stabilizing too and its movement is not in the file."
        case (.sensorSilent, .czech): "Kamera stabilizovala, ale pohyb čipu v souboru chybí."
        case (.sensorSilent, .english): "The camera was stabilizing, but the movement of the sensor is not in the file."
        case (.noGyro, .czech): "Klip nemá zapsaná data z gyra."
        case (.noGyro, .english): "The clip has no gyro data."
        case (.stoodStill, .czech): "Kamera se skoro nehýbala, není co opravovat."
        case (.stoodStill, .english): "The camera hardly moved, there is nothing to fix."
        }
    }

    /// What to do next, when there is something to do.
    public func next(_ language: Language) -> String? {
        switch (use, needsFocal, language) {
        case (.picture, _, .czech): "Použij stabilizaci z obrazu."
        case (.picture, _, .english): "Use stabilization from the picture."
        case (.gyro, true, .czech): "Objektiv nezapsal ohnisko, zadej ho v milimetrech."
        case (.gyro, true, .english): "The lens did not write its focal length, type it in millimetres."
        default: nil
        }
    }
}

extension CameraPath {
    /// Shake of the picture that the recorded movement predicts, without looking at the picture: what is faster than about
    /// a second, on nine places of the picture, as a share of its width.
    public func shake() -> Double {
        let count = motion.frames.count
        guard count > 2, focal(0) > 0 else { return 0 }
        let size = SIMD2(Double(motion.width), Double(motion.height)), middle = (size - 1) / 2
        let places = [-0.4, 0, 0.4].flatMap { x in [-0.4, 0, 0.4].map { SIMD2(x, $0) * size + middle } }
        var ways = places.map { _ in [SIMD2<Double>()] }
        for n in 0..<(count - 1) {
            let h = homography(from: n, to: n + 1)
            for (i, p) in places.enumerated() {
                let v = h * SIMD3(p.x, p.y, 1)
                ways[i].append(ways[i][n] + SIMD2(v.x, v.y) / v.z - p)
            }
        }
        var sum = 0.0
        for way in ways {
            let slow = CameraPath.smooth(way, sigma: 0.25 * motion.fps)
            for i in way.indices { let d = way[i] - slow[i]; sum += (d * d).sum() }
        }
        return (sum / Double(count * places.count)).squareRoot() / size.x
    }

    /// Slow part of a path. A straight line fitted under a bell, so that the ends do not lie. Sigma in frames.
    public static func smooth(_ v: [SIMD2<Double>], sigma: Double) -> [SIMD2<Double>] {
        let r = Int((3 * sigma).rounded(.up))
        let bell = (-r...r).map { exp(-0.5 * Double($0 * $0) / (sigma * sigma)) }
        return v.indices.map { i in
            var s0 = 0.0, s1 = 0.0, s2 = 0.0, a = SIMD2<Double>(), b = SIMD2<Double>()
            for at in max(0, i - r)...min(v.count - 1, i + r) {
                let x = Double(at - i), w = bell[at - i + r]
                s0 += w; s1 += w * x; s2 += w * x * x; a += w * v[at]; b += w * x * v[at]
            }
            let det = s0 * s2 - s1 * s1
            return det > 1e-9 ? (s2 * a - s1 * b) / det : a / s0
        }
    }
}
