import Foundation

/// What the Stabilize panel says about the gyro, the same on the iPhone and on the Mac: a label, whether it is a good one,
/// and one sentence why. `camera` nil: the clip has no gyro, then the panel shows none of it and has nothing to choose.
struct GyroWords: Equatable {
    var label: String
    var why: String
    var good = false

    init(_ st: Stabilization?, _ camera: GyroCamera) {
        let yes = loc("Recommended"), idle = loc("Not needed"), no = loc("Not possible"), image = loc("It goes by the image.")
        let record = st?.gyroRecord, alone = st?.motion?.isGyro == true
        switch camera.answer {
        case .impossible: (label, why) = (no, camera.why + " " + image); return
        case .notRecommended where !alone: (label, why) = (idle, camera.why); return
        default: break
        }
        switch record?.why.flatMap(SteadyBy.Why.init) {
        case .differs where alone: (label, why) = (no, loc("The gyro doesn't match this image. See if Image isn't calmer."))
        case .differs: (label, why) = (no, loc("The gyro doesn't match this image.") + " " + image)
        case .helped where alone: (label, why, good) = (yes, Self.turning, true)
        case .helped where record?.by == .auto:
            (label, why, good) = (yes, loc("The image got lost in places, the gyro is used there.") + " " + String(format: loc("Frames: %lld."), st?.helped ?? 0), true)
        case .helped: (label, why, good) = (yes, loc("In quick moves the image gets lost and the gyro doesn't."), true)
        case .enough: (label, why) = (idle, alone ? Self.turning : loc("The image was measured well all the way, the gyro has nothing to improve."))
        case .focal: (label, why) = (no, loc("The lens didn't write its focal length and the image doesn't tell it. Type it in."))
        case .brief: (label, why) = (idle, loc("The clip is too short to line the gyro up."))
        case .silent, .gone: (label, why) = (no, loc("The gyro can't be used on this clip.") + " " + image)
        case .still: (label, why) = (idle, loc("The camera hardly moved, there is nothing to fix."))
        case nil: (label, why, good) = (yes, camera.why, true)
        }
    }

    private static var turning: String { loc("It goes by the turning of the camera alone. When you walk, near things still move.") }

    /// Millimetres the way they are written: "9", "9.2" or "9,2".
    static func millimetres(_ v: Double) -> String {
        v.formatted(.number.precision(.fractionLength(0...1)).grouping(.never).locale(Locale(identifier: AppLanguage.current)))
    }
    /// The same read back. Nil: that is no number.
    static func millimetres(_ t: String) -> Double? {
        let t = t.lowercased().replacingOccurrences(of: ",", with: ".").replacingOccurrences(of: "mm", with: "").trimmingCharacters(in: .whitespaces)
        return Double(t).flatMap { $0 > 0 && $0.isFinite ? min(max($0, GyroLens.range.lowerBound), GyroLens.range.upperBound) : nil }
    }
}

extension SteadyGyro.By {
    var title: String {
        switch self {
        case .auto: return loc("Automatic")
        case .gyro: return "Gyro"
        case .picture: return loc("Image")
        }
    }
}
