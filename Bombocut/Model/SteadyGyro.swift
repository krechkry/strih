import Foundation

/// What the Mac knows about the camera's gyro for a stabilized clip (Mac 2.0 18, `Mac/Edit/SteadyByGyro.swift`). The clip is
/// always drawn by `Stabilization.motion`, whoever measured it, so a version that knows nothing of this draws it the same
/// way and keeps this as it is.
struct SteadyGyro: Codable, Hashable {
    /// What the person wants the clip stabilized by.
    enum By: String, Codable, CaseIterable { case auto, gyro, picture }

    var extra = Extra()
    var by = By.auto
    /// Why it came out like that, for the panel (`SteadyBy.Why` on the Mac).
    var why: String?
    /// While the clip goes by the gyro alone: what was measured from the picture, so going back measures nothing again.
    var other: StabMotion?
    /// Automatic goes by the picture and takes the gyro's moves where the picture got lost. Those frames, and what isn't in
    /// use on them now (`mixed`: the picture's own moves, else the gyro's), packed like `StabMotion.moves` and `sure`.
    var lost: [Int]?
    var lostMoves: String?
    var lostSure: String?
    var mixed: Bool?
    /// Which `Stabilization.motion` all this belongs to. A phone that measured the clip again keeps this record, but it
    /// is no longer true then.
    var made: String?
    /// Millimetres somebody typed for a lens that doesn't write its focal length, and those the picture says.
    var typed: Double?
    var found: Double?

    /// What stays when the clip is measured again: what the person said, not what came out.
    var wish: SteadyGyro {
        var g = SteadyGyro(by: by, typed: typed)
        g.extra = extra
        return g
    }
}

extension StabMotion {
    /// It comes from a gyro.
    var isGyro: Bool { within != nil }

    /// Tells two analyses apart (FNV-1a over the moves).
    var mark: String {
        var h: UInt64 = 0xcbf2_9ce4_8422_2325
        for c in moves.utf8 { h = (h ^ UInt64(c)) &* 0x100_0000_01b3 }
        return String(h, radix: 36)
    }
}
