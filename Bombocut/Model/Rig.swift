import Foundation

/// What a podcast or a vlog of the Mac was filmed with (2.0): which file is which camera and which microphone, and how
/// their clocks lie on each other. Saved with the project, so one step back returns it too. A version that doesn't know
/// it plays the same video: everything it says is on the timeline as ordinary clips.
struct Rig: Codable, Hashable {
    static let podcast = "podcast", vlog = "vlog"

    var extra = Extra()
    /// "podcast" or "vlog". A text, so a kind from a newer version is kept as it is.
    var kind: String
    var parts: [Part] = []

    /// One file of a podcast.
    struct Part: Codable, Hashable {
        var extra = Extra()
        var file: String
        var name: String
        /// A microphone or a recorder, not a camera.
        var isMic = false
        /// The camera's number (1 is V1) or the microphone's.
        var number = 1
        /// The second of the common clock when its first moment was filmed. nil: nobody knows, it lies alone.
        var at: Double?
        /// How many of its own seconds pass in one second of the common clock (1.00002: its clock runs a little fast).
        var rate = 1.0
        /// How surely it was laid there by its sound, 0 to 1. nil: by hand.
        var sure: Double?
        /// Everybody is in the picture.
        var wide = false
        /// The voice this camera or microphone belongs to.
        var voice: String?

        init(file: String, name: String, isMic: Bool = false, number: Int = 1) {
            (self.file, self.name, self.isMic, self.number) = (file, name, isMic, number)
        }
        enum CodingKeys: String, CodingKey { case extra, file, name, isMic, number, at, rate, sure, wide, voice }
        init(from d: Decoder) throws {
            let c = try d.container(keyedBy: CodingKeys.self)
            file = try c.decode(String.self, forKey: .file)
            name = try c.decodeIfPresent(String.self, forKey: .name) ?? file
            isMic = try c.decodeIfPresent(Bool.self, forKey: .isMic) ?? false
            number = try c.decodeIfPresent(Int.self, forKey: .number) ?? 1
            at = try c.decodeIfPresent(Double.self, forKey: .at)
            rate = try c.decodeIfPresent(Double.self, forKey: .rate) ?? 1
            sure = try c.decodeIfPresent(Double.self, forKey: .sure)
            wide = try c.decodeIfPresent(Bool.self, forKey: .wide) ?? false
            voice = try c.decodeIfPresent(String.self, forKey: .voice)
            extra = try c.decode(Extra.self, forKey: .extra)
        }
    }

    init(_ kind: String, _ parts: [Part] = []) { (self.kind, self.parts) = (kind, parts) }
    enum CodingKeys: String, CodingKey { case extra, kind, parts }
    init(from d: Decoder) throws {
        let c = try d.container(keyedBy: CodingKeys.self)
        kind = try c.decode(String.self, forKey: .kind)
        parts = try c.decodeIfPresent([Part].self, forKey: .parts) ?? []
        extra = try c.decode(Extra.self, forKey: .extra)
    }
}

extension Project {
    var isPodcast: Bool { rig?.kind == Rig.podcast }
    var isVlog: Bool { rig?.kind == Rig.vlog }
}
