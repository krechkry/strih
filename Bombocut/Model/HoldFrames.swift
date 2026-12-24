import Foundation

/// Hold frames (iOS 1.5.2 45, Krystof 2026-12-23: "I'd like Wiggle to be more like stop motion than this smooth
/// one"): one drawing stands for a few frames, then the next one is there at once, like an animation drawn by hand.
///
/// The frames are the editor's, 30 a second (the ones the arrow keys step by), whatever the footage was shot at and
/// whatever the export runs at: the jumps are moments of the clip, so the preview and a 24, 30 or 60 fps export jump
/// at the same ones. They count from the clip's or layer's own start on the timeline, so a cut, a speed change or
/// Reverse only starts them again there.
enum HoldFrames {
    /// Frames a second the hold is counted in (`EditorModel.fps`).
    static let fps = 30.0
    /// The longest hold on offer (2.5 new drawings a second).
    static let most = 12
    /// What a new effect starts with: 10 new drawings a second.
    static let usual = 3
    /// A frame this close before a jump is already after it: clips and layers start a hair (a few hundredths of a
    /// millisecond) beside the frames they start on.
    private static let slack = 1e-3

    /// Which drawing stands at `local` seconds since the clip or layer starts (0 the first; negative in a
    /// transition's handle before the clip), each held for `hold` frames.
    ///
    /// `steps`: Stop Motion (or Slow Shutter) on the same clip or layer already holds its picture. Then the drawing
    /// changes only together with that picture: it is held for whole pictures, as many as come closest to `hold`
    /// (at least one). They count from where the clip's footage starts, `lead` seconds before the clip's own start
    /// (a transition's handle).
    static func index(_ local: Double, hold: Int, steps: FrameSteps? = nil, lead: Double = 0) -> Int {
        guard local.isFinite else { return 0 }
        let n = min(max(hold, 1), most)
        if let steps {
            let pictures = max(Int((Double(n) / fps * steps.fps).rounded()), 1)
            return steps.index(local + lead) / pictures
        }
        return Int(((local + slack) * fps / Double(n)).rounded(.down))
    }
}
