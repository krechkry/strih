import Foundation

extension Stabilization {
    /// What it goes by, for a model. Nil: footage without a gyro.
    var gyroNote: String? {
        guard let g = gyroRecord else { return motion?.isGyro == true ? "by the gyro" : nil }
        let lens = g.typed.map { ", lens \($0.short) mm" } ?? g.found.map { ", lens \($0.short) mm by the picture" } ?? "", why = g.why.flatMap(SteadyBy.Why.init)
        if g.by == .gyro { return "by the gyro alone" + (why == .differs ? ", which doesn't match the picture" : "") + lens }
        if helped > 0 { return "by the picture, by the gyro on \(Tongue.count(helped, ("frame", "frames"), ("frame", "frames", "frames"))) where the picture got lost" + lens }
        let text: String = switch why {
        case .helped: ", in quick moves it gets lost and \"by\":\"auto\" would use the gyro there"
        case .enough: ", it was measured well all the way"
        case .silent: ", the gyro can't be used: the lens or the sensor moved and the camera didn't write how"
        case .still: ", the camera hardly moved"
        case .differs: ", the gyro doesn't match it"
        case .focal: ", for the gyro say \"focal\", the lens didn't write it"
        case .brief: ", the clip is too short for the gyro"
        case .gone, nil: ""
        }
        return "by the picture" + text
    }
}
