import Foundation

/// Which projects this version can edit (iOS 1.5.2 41). Every project file and iCloud note says two things:
/// `format`, a number that only goes up when older versions could no longer read the file right, and `needs`, the
/// names of what the device has to know to show and edit this very project ("fx.wiggle2"). Both follow the content:
/// a project that uses nothing new stays at format 1 with no needs, so older versions keep opening it.
///
/// Adding something older versions can't show or would damage (a new effect, a new kind of layer, a changed meaning
/// of a field): give it a name in `supported` and return that name from `needed` when a project uses it. Fields
/// older versions can ignore need nothing, they are carried along (KeepUnknown). Raise `current` only when the file
/// itself changes shape.
///
/// A project this version can't edit is `sealed`: it opens to look at only, or as a copy to edit, and saving it
/// writes back exactly what was in the file.
enum ProjectFormat {
    static let current = 1
    /// Everything a project can ask for that this version knows.
    static let supported: Set<String> = [paper, lensDistortion, fisheye, shapes]
    /// Paper Texture (iOS 1.5.2 45)
    static let paper = "fx.paper"
    /// Lens distortion and Fisheye (iOS 1.6 12)
    static let lensDistortion = "fx.lensDistortion"
    static let fisheye = "fx.fisheye"
    /// A drawn mask of more than one shape (iOS 1.6 13)
    static let shapes = "crop.shapes"

    static func fits(format: Int, needs: [String]) -> Bool {
        format <= current && needs.allSatisfy(supported.contains)
    }

    /// What this project's content asks for.
    static func needed(by p: Project) -> (format: Int, needs: [String]) {
        let fxs = p.clips.flatMap(\.fxs) + p.overlays.flatMap(\.fxs) + p.stacks.flatMap(\.fxs)
        let names: [(FXKind, String)] = [(.paper, paper), (.lensDistortion, lensDistortion), (.fisheye, fisheye)]
        var needs = names.filter { n in fxs.contains { $0.kind == n.0 } }.map(\.1)
        let merged = p.clips.contains(where: mergesShapes) || p.overlays.contains(where: mergesShapes) || p.stacks.contains(where: mergesShapes)
        if merged { needs.append(shapes) }
        return (1, needs)
    }

    /// Its mask shows more than one drawn shape, all the time or on a keyframe. (Shapes put aside under a Rectangle or an
    /// Ellipse need nothing: older versions carry them along.)
    private static func mergesShapes<T: Keyframed>(_ v: T) -> Bool {
        func merges(_ c: CropRect?) -> Bool { c.map { $0.kind == .curve && $0.moreShapes?.contains(where: \.drawn) == true } ?? false }
        return merges(v.crop) || v.keyframes.contains { merges($0.crop) }
    }
}

/// What a project this version can't edit was in its file.
final class Sealed: Hashable, @unchecked Sendable {
    let raw: JSONValue
    let format: Int
    let needs: [String]

    init(raw: JSONValue, format: Int, needs: [String]) { self.raw = raw; self.format = format; self.needs = needs }

    static func == (a: Sealed, b: Sealed) -> Bool { a === b || a.raw == b.raw }
    func hash(into h: inout Hasher) { h.combine(format); h.combine(needs) }
}

extension Project {
    /// Made with something this version doesn't know: only to look at.
    var isSealed: Bool { sealed != nil }

    /// A copy this version can edit, with everything it knows. Unknown fields go along, what it can't read stays out.
    func editableCopy(name: String) -> Project? {
        guard let data = try? ProjectCoder.encode(self), var p = try? ProjectCoder.decodeCopy(Project.self, from: data) else { return nil }
        p.id = UUID()
        p.name = name
        p.created = Date()
        p.modified = Date()
        return p
    }
}
