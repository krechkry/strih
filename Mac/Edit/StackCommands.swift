import Foundation

// Stacks for a model: several things held together, and what goes over the whole of one (see Stacks.swift).

extension EditCommand {
    /// The new look, speed and loudness of a whole Stack. What is nil stays as it is.
    struct StackSet: Codable, Equatable {
        var opacity: Double?, zoom: Double?, x: Double?, y: Double?
        var volume: Double?, speed: Double?, fadeIn: Double?, fadeOut: Double?
        var filter: LookFilter?, bare = false
        var effects: Effects?, fxs: [ClipFX]?
    }
}

extension Project {
    /// The commands for Stacks. False: it is one of the others.
    mutating func changeStack(_ command: EditCommand) throws -> Bool {
        switch command {
        case let .stack(new, of):
            guard stack(named: new) == nil else { throw EditError("this Stack is already there") }
            for id in of where !clips.contains(where: { $0.id == id && !$0.isGap }) && !overlays.contains(where: { $0.id == id }) { throw EditError("a Stack is made of clips and layers that are on the timeline, sounds and captions don't go into it") }
            guard gathered(Set(of)) != nil else { throw EditError("a Stack needs two things or more: clips, or layers that lie over them") }
            try stackUp(Set(of), id: new)
        case let .unstack(id):
            guard stack(named: id) != nil else { throw EditError("this Stack is not there any more") }
            try unstack(id, close: true)
        case let .stackLook(id, s):
            guard let k = stacks.firstIndex(where: { $0.id == id }) else { throw EditError("this Stack is not there any more") }
            func between(_ v: Double?, _ a: Double, _ b: Double, _ name: String) throws { if let v, !(v.isFinite && v >= a - 1e-9 && v <= b + 1e-9) { throw EditError("\(name) goes from \(a.short) to \(b.short)") } }
            try between(s.opacity, 0, 1, "opacity"); try between(s.zoom, 0.05, 20, "the zoom"); try between(s.x, -5, 5, "x"); try between(s.y, -5, 5, "y")
            try between(s.volume, 0, 4, "the volume"); try between(s.speed, 0.05, 15, "the speed of a Stack"); try between(s.fadeIn, 0, 10, "a fade"); try between(s.fadeOut, 0, 10, "a fade")
            try between(s.filter?.strength, 0, 1, "strength")
            if s.speed != nil || s.volume != nil || s.fadeIn != nil || s.fadeOut != nil, stacks[k].isLayersOnly { throw EditError("this Stack has only layers in it, so it has no speed and no sound of its own") }
            func look(_ l: inout Look) {
                if let v = s.opacity { l.opacity = v }
                if let v = s.effects { l.effects = v }
                if let v = s.zoom { l.transform.scale = v }
                if let v = s.x { l.transform.x = v }
                if let v = s.y { l.transform.y = v }
            }
            look(&stacks[k].look)
            for n in stacks[k].keyframes.indices { look(&stacks[k].keyframes[n].look) }
            if s.bare { stacks[k].filter = nil } else if let f = s.filter { stacks[k].filter = f }
            if let v = s.volume { stacks[k].volume = v }
            if let v = s.fadeIn { stacks[k].fadeIn = v }
            if let v = s.fadeOut { stacks[k].fadeOut = v }
            if let l = s.fxs {
                if let bad = l.first(where: { !$0.kind.fitsStack }) { throw EditError("the effect \(bad.kind) doesn't go on a whole Stack, put it on its clips") }
                stacks[k].fxs = l
            }
            if let v = s.speed { setStackSpeed(id, v, close: true) }
        default: return false
        }
        return true
    }
}

extension ProjectDoc {
    /// The Stacks as a model reads them.
    func stackLines(_ p: Project) -> [String] {
        p.stacks.compactMap { s in
            guard let t = p.stackTime(s) else { return nil }
            var own: [String] = []
            if abs(s.speed - 1) > 1e-6 { own.append("speed \(s.speed.short)") }
            if s.look.opacity < 0.999 { own.append("opacity \(s.look.opacity.short)") }
            if s.look.transform != ClipTransform() { own.append("zoom \(s.look.transform.scale.short) x \(s.look.transform.x.short) y \(s.look.transform.y.short)") }
            if abs(s.volume - 1) > 0.001 { own.append("volume \(s.volume.short)") }
            if let f = s.filter { own.append("filter \(f.id)") }
            if !s.fxs.isEmpty { own.append("effects " + s.fxs.map { "\($0.kind)" }.joined(separator: " ")) }
            if !s.keyframes.isEmpty { own.append("moves") }
            let clips = p.clips.filter { s.clipIDs.contains($0.id) && !$0.isGap }.map { name($0.id) }, layers = s.layerIDs.map { name($0) }
            return "\(name(s.id)) \(t.start.short)-\(t.end.short) a Stack that acts as one clip, in it \((clips + layers).joined(separator: " "))" + (own.isEmpty ? "" : ": " + own.joined(separator: ", "))
        }
    }
}
