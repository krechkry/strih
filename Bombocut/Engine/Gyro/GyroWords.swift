import Foundation

/// What the Stabilize panel says about the gyro, the same on the iPhone and on the Mac: a label, whether it is a good one,
/// and one short sentence why, only when the gyro can't be used (else it is empty and nothing shows). `camera` nil: the clip
/// has no gyro, then the panel shows none of it and has nothing to choose.
struct GyroWords: Equatable {
    var label: String
    var why = ""
    var good = false

    init(_ st: Stabilization?, _ camera: GyroCamera) {
        let yes = loc("Recommended"), idle = loc("Not needed"), no = loc("Not possible")
        switch camera.answer {
        case .impossible: (label, why) = (no, camera.why); return
        case .notRecommended where st?.motion?.isGyro != true: label = idle; return
        default: break
        }
        switch st?.gyroRecord?.why.flatMap(SteadyBy.Why.init) {
        case .differs: (label, why) = (no, loc("The gyro doesn't match this image."))
        case .focal: (label, why) = (no, loc("The focal length is missing, type it in."))
        case .brief: (label, why) = (no, loc("The clip is too short for the gyro."))
        case .silent, .gone: (label, why) = (no, loc("The gyro can't be used on this clip."))
        case .enough, .still: label = idle
        case .helped, nil: (label, good) = (yes, true)
        }
    }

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
