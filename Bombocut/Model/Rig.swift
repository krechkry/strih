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
        var length = 0.0
        /// A microphone or a recorder, not a camera.
        var isMic = false
        /// The camera's number (1 is V1) or the microphone's. A camera that cut its recording into more files has one
        /// number for all of them.
        var number = 1
        /// The second of the common clock when its first moment was filmed. nil: nobody knows.
        var at: Double?
        /// How many of its own seconds pass in one second of the common clock (1.00002: its clock runs a little fast).
        var rate = 1.0
        /// How it got its place, one of the words below. A text for the same reason as `kind`.
        var how: String?
        /// How surely, 0 to 1.
        var sure = 0.0
        /// Its sound is the one that is heard.
        var heard = false
        /// It was stopped and went on in one file: only a part of it lies right.
        var torn = false
        /// Quiet moments of it, in its own seconds: there a clock that runs wrong is put right by a hair, so nobody hears it.
        var rests: [Double]?
        /// Everybody is in the picture.
        var wide = false
        /// The voice this camera or microphone belongs to.
        var voice: String?

        /// By its sound; the same recorder as one that was found; right after another file of the same camera; by hand;
        /// nothing was found; the person doesn't want it in the podcast.
        static let sound = "sound", same = "same", next = "next", hand = "hand", lost = "lost", aside = "aside"

        init(file: String, name: String, length: Double, isMic: Bool = false, number: Int = 1) {
            (self.file, self.name, self.length, self.isMic, self.number) = (file, name, length, isMic, number)
        }
        enum CodingKeys: String, CodingKey { case extra, file, name, length, isMic, number, at, rate, how, sure, heard, torn, rests, wide, voice }
        init(from d: Decoder) throws {
            let c = try d.container(keyedBy: CodingKeys.self)
            file = try c.decode(String.self, forKey: .file)
            name = try c.decodeIfPresent(String.self, forKey: .name) ?? file
            length = try c.decodeIfPresent(Double.self, forKey: .length) ?? 0
            isMic = try c.decodeIfPresent(Bool.self, forKey: .isMic) ?? false
            number = try c.decodeIfPresent(Int.self, forKey: .number) ?? 1
            at = try c.decodeIfPresent(Double.self, forKey: .at)
            rate = try c.decodeIfPresent(Double.self, forKey: .rate) ?? 1
            how = try c.decodeIfPresent(String.self, forKey: .how)
            sure = try c.decodeIfPresent(Double.self, forKey: .sure) ?? 0
            heard = try c.decodeIfPresent(Bool.self, forKey: .heard) ?? false
            torn = try c.decodeIfPresent(Bool.self, forKey: .torn) ?? false
            rests = try c.decodeIfPresent([Double].self, forKey: .rests)
            wide = try c.decodeIfPresent(Bool.self, forKey: .wide) ?? false
            voice = try c.decodeIfPresent(String.self, forKey: .voice)
            extra = try c.decode(Extra.self, forKey: .extra)
        }

        /// Where it ends on the common clock.
        var end: Double? { at.map { $0 + length / rate } }
        /// The second of the common clock of a second of this file, and back.
        func clock(_ own: Double) -> Double { (at ?? 0) + own / rate }
        func own(_ clock: Double) -> Double { (clock - (at ?? 0)) * rate }
    }

    init(_ kind: String, _ parts: [Part] = []) { (self.kind, self.parts) = (kind, parts) }
    enum CodingKeys: String, CodingKey { case extra, kind, parts }
    init(from d: Decoder) throws {
        let c = try d.container(keyedBy: CodingKeys.self)
        kind = try c.decode(String.self, forKey: .kind)
        parts = try c.decodeIfPresent([Part].self, forKey: .parts) ?? []
        extra = try c.decode(Extra.self, forKey: .extra)
    }

    subscript(file: String) -> Part? { parts.first { $0.file == file } }
    /// The numbers of the cameras that lie on the common clock.
    var cameras: [Int] { Set(parts.filter { !$0.isMic && $0.at != nil }.map(\.number)).sorted() }
    func camera(_ n: Int) -> [Part] { parts.filter { !$0.isMic && $0.number == n && $0.at != nil }.sorted { $0.at! < $1.at! } }
}

extension Project {
    var isPodcast: Bool { rig?.kind == Rig.podcast }
    var isVlog: Bool { rig?.kind == Rig.vlog }
    /// Filmed by more than one thing at once, laid on one clock: what is cut out goes from all of them.
    var isRigged: Bool { rig.map { r in r.parts.count > 1 && r.parts.contains { $0.at != nil } } ?? false }
}
