import XCTest
@testable import Bombocut

/// The Mac has every setting of every effect that the iPhone has: the same ones, in its order, with its names and
/// ranges. When a new setting comes to the shared model, `testNothingIsMissing` says which one has no row yet.
final class EffectSettingsTests: XCTestCase {
    /// What of the model has no row of this effect, and why. A new one goes here only with its reason.
    private static let left: [FXKind: [String: String]] = [
        // one model keeps both ways of censoring
        .censor: Dictionary(uniqueKeysWithValues: ["barThickness", "barWidth", "barColor", "eyes"].map { ($0, "belongs to Censor Bar, shows only in old projects") }),
        .censorBar: Dictionary(uniqueKeysWithValues: ["blockSize", "style", "area", "box", "anchor", "track", "target", "boxAt", "scale", "feather", "faces", "people", "eyes", "eyeBlur", "areaTrack", "faceTrack"].map { ($0, "belongs to Censor Blur") }),
    ]
    /// The iPhone's panels (1.5.2, FXSheet and the Controls of the effects), written down by hand.
    private static let iPhone: [FXKind: [String]] = [
        .cameraShake: ["Style", "Intensity 0...1", "Speed 0...1", "Rotation 0...1", "Motion blur 0...360", "Hide edges", "Shuffle"],
        .vhs: ["Intensity 0...1", "Softness 0...1", "Color bleed 0...1", "Jitter 0...1", "Noise 0...1", "Dropouts 0...1", "Scanlines 0...1", "Tracking band", "Tracking 0...1", "Torn bottom", "Dark edges", "Screen text", "Clock", "Date stamp", "Timecode"],
        .dropShadow: ["Shadow color", "Shadow opacity 0...1", "Shadow blur 0...1", "Shadow distance 0...1", "Shadow angle 0...360"],
        .contactShadow: ["Shadow direction", "Shadow angle -75...75", "Shadow length 0...1", "Shadow opacity 0...1", "Shadow blur 0...1", "Shadow fade 0...1"],
        .stopMotion: ["Frame rate"],
        .slowShutter: ["Frame rate", "Exposure 0.1...1"],
        .dadcam: ["Strength 0...1", "Resolution 144...720", "Glow 0...1", "Stars 0...1", "Lens dirt 0...1", "Sharpening 0...1", "Color"],
        .lowQuality: ["Pixelation 0...1", "Color loss 0...1", "Sharpness loss 0...1", "Sharpening 0...1", "Noise 0...1"],
        .lensBlur: ["Amount 0...1", "Blades", "Imperfections 0...1", "Highlights 0...1", "Use subject", "Subject"],
        .helios: ["Amount 0...1", "Swirl 0...1", "Sharp area 0...1", "Highlights 0...1", "Keep the subject sharp", "Subject"],
        .gaussianBlur: ["Amount 0...1"],
        .invertColor: ["Red", "Green", "Blue"],
        .wiggle: ["Amount 0...1", "Size 0...1", "Hold frames 0...12", "Speed 0...1"],
        .paper: ["Paper", "Amount 0...1", "Random rotation 0...1", "Hold frames 0...12"],
        .censor: ["Look", "Block size 0...1", "Area", "Soft edge 0...1", "Quick"],
        .censorBar: ["Find eyes again", "Bar thickness 0...1", "Bar width 0...1", "Bar color"],
    ]
    /// The effect with everything on that brings out more rows.
    private func open(_ k: FXKind) -> ClipFX {
        var f = ClipFX.factory(k)
        f.lens?.useSubject = true
        f.wiggle?.hold = 0
        if k == .censor { f.censor?.area = .rect }
        return f
    }
    private func line(_ r: FXRow) -> String? {
        func n(_ v: Double) -> String { String(format: "%g", v) }
        switch r.kind {
        case .dial(let range, _, _, _): return "\(r.title) \(n(range.lowerBound))...\(n(range.upperBound))"
        case .note: return nil
        default: return r.title
        }
    }
    /// The settings of this effect by name, as they are in memory.
    private func fields(_ f: ClipFX) -> [String: String] {
        for c in Mirror(reflecting: f).children where c.label != "kind" && c.label != "extra" {
            let m = Mirror(reflecting: c.value)
            guard m.displayStyle == .optional, let own = m.children.first?.value else { continue }
            return Dictionary(uniqueKeysWithValues: Mirror(reflecting: own).children.compactMap { x in x.label.flatMap { $0 == "extra" ? nil : ($0, String(describing: x.value)) } })
        }
        return [:]
    }

    func testAsOnTheIPhone() {
        for k in FXKind.allCases { XCTAssertEqual(open(k).rows().compactMap(line), Self.iPhone[k], "\(k)") }
    }
    func testNothingIsMissing() {
        for k in FXKind.allCases {
            let all = Set(fields(open(k)).keys), left = Self.left[k] ?? [:], there = Set(open(k).rows().flatMap(\.fields))
            XCTAssertFalse(all.isEmpty, "\(k)")
            XCTAssertEqual(all.subtracting(there).subtracting(left.keys).sorted(), [], "\(k) has settings the Mac doesn't offer")
            XCTAssertEqual(there.subtracting(all).sorted(), [], "\(k) has rows for nothing")
        }
    }
    /// Every row reads what it writes and leaves the rest alone.
    func testEachRowChangesItsOwn() {
        for k in FXKind.allCases {
            let was = open(k)
            for r in was.rows() {
                var f = was
                switch r.kind {
                case let .dial(range, unit, get, put):
                    let to: Double = switch unit { case .lines: 480; case .frames: 7; case .degrees: 33; default: get(was) > 0.5 ? 0.2 : 0.8 }
                    XCTAssertTrue(range.contains(get(was)), "\(k) \(r.title)")
                    put(&f, to)
                    XCTAssertEqual(get(f), to, accuracy: 0.0001, "\(k) \(r.title)")
                case let .pick(all, get, put):
                    XCTAssertTrue(all.indices.contains(get(was)), "\(k) \(r.title)")
                    for n in all.indices { put(&f, n); XCTAssertEqual(get(f), n, "\(k) \(r.title)") }
                    put(&f, get(was) == 0 ? 1 : 0)
                case let .flip(_, get, put): put(&f, !get(was)); XCTAssertNotEqual(get(f), get(was), "\(k) \(r.title)")
                case let .color(get, put): put(&f, RGBA(r: 0.1, g: 0.2, b: 0.3)); XCTAssertEqual(get(f), RGBA(r: 0.1, g: 0.2, b: 0.3), "\(k) \(r.title)")
                case let .button(_, go): go(&f)
                case .note, .censor: continue
                }
                let a = fields(was), b = fields(f)
                XCTAssertEqual(b.filter { a[$0.key] != $0.value }.map(\.key), r.fields, "\(k) \(r.title)")
            }
        }
    }
    func testRowsThatComeAndGo() {
        func has(_ f: ClipFX, _ t: String) -> Bool { f.rows().contains { $0.title == t } }
        var f = ClipFX.factory(.vhs)
        f.vhs?.tracking = false
        XCTAssertFalse(has(f, "Tracking"))
        XCTAssertFalse(has(.factory(.wiggle), "Speed"))
        XCTAssertFalse(has(.factory(.lensBlur), "Subject"))
        XCTAssertFalse(has(.factory(.censor), "Soft edge"))
        XCTAssertFalse(ClipFX.factory(.cameraShake).rows(edges: false).contains { $0.title == "Hide edges" })
        f = .factory(.censor)
        f.censor?.style = .blur
        XCTAssertTrue(has(f, "Blur strength"))
        f.censor?.eyes = true
        XCTAssertTrue(has(f, "Bar over the eyes") && has(f, "Bar color"))
        // a rate from elsewhere shows as the nearest one
        f = .factory(.stopMotion)
        f.stopMotion?.fps = 10.5
        if case let .pick(all, get, _)? = f.rows().last?.kind { XCTAssertEqual(all[get(f)], "12 fps") } else { XCTFail("no rates") }
    }
    /// Every name and note is in the shared catalog in Czech.
    func testInCzech() throws {
        let url = try XCTUnwrap(Bundle.bombocut.path(forResource: "cs", ofType: "lproj")), cs = try XCTUnwrap(Bundle(path: url))
        for k in FXKind.allCases {
            for r in open(k).rows(underLayer: true) + open(k).rows() {
                var all = [r.title]
                if case .flip(let note?, _, _) = r.kind { all.append(note) }
                for t in all where NSLocalizedString(t, tableName: nil, bundle: cs, value: "-", comment: "") == "-" { XCTFail("\(k): \(t)") }
            }
        }
    }
}
