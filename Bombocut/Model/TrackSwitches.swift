import Foundation

/// The switches at the head of a track on the Mac's timeline (2.0): hidden, silent, alone, locked. The tracks are named
/// as they show there, "V1" the lowest picture, "A1" the first sound.
///
/// What a switch does is written into the things on the track themselves (switched off, or their volume at 0), so an app
/// that doesn't know tracks plays the same video. Here is what they were before, to give it back.
struct TrackSwitches: Codable, Hashable {
    var extra = Extra()
    var hidden: [String] = []
    var silent: [String] = []
    var alone: [String] = []
    var locked: [String] = []
    /// Switched off by their track, not by hand.
    var off: [UUID] = []
    /// How loud the clips were that their track made silent.
    var volumes: [String: Double] = [:]

    var isPlain: Bool { hidden.isEmpty && silent.isEmpty && alone.isEmpty && locked.isEmpty && off.isEmpty && volumes.isEmpty }

    init() {}

    enum CodingKeys: String, CodingKey { case extra, hidden, silent, alone, locked, off, volumes }

    init(from d: Decoder) throws {
        let c = try d.container(keyedBy: CodingKeys.self)
        hidden = try c.decodeIfPresent([String].self, forKey: .hidden) ?? []
        silent = try c.decodeIfPresent([String].self, forKey: .silent) ?? []
        alone = try c.decodeIfPresent([String].self, forKey: .alone) ?? []
        locked = try c.decodeIfPresent([String].self, forKey: .locked) ?? []
        off = try c.decodeIfPresent([UUID].self, forKey: .off) ?? []
        volumes = try c.decodeIfPresent([String: Double].self, forKey: .volumes) ?? [:]
        extra = try c.decode(Extra.self, forKey: .extra)
    }
}
