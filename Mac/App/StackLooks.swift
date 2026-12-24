import Foundation
@testable import Bombocut

// The look of a whole Stack, read and changed the same way as the look of a clip, also while it moves by keyframes. Its
// keyframes are kept in seconds from its start. Plain arithmetic (see StackLooksTests).

extension Looks {
    /// `at`: a moment of the Stack's own time when it moves by keyframes.
    init(_ s: ClipStack, at: Double? = nil) {
        let now = at.map { s.look(at: $0) } ?? s.keyframes.first?.look ?? s.look
        (id, filter, fxs, effects, transform, opacity) = (s.id, s.filter, s.fxs, now.effects, now.transform, now.opacity)
        (volume, anim, autoZoom) = (s.volume, s.anim, s.autoZoom)
        (crop, key, mask) = (at.map { s.crop(at: $0) } ?? s.keyframes.lazy.compactMap(\.crop).first ?? s.crop, s.key, s.mask)
    }
}

extension Project {
    /// The Stack's own time under `t` when it moves by keyframes and is there then.
    private func keyed(_ s: ClipStack, at t: Double) -> Double? {
        guard !s.keyframes.isEmpty, let r = stackTime(s), t > r.start - 0.001, t < r.end + 0.001 else { return nil }
        return min(max(0, t - r.start), r.end - r.start)
    }
    func stackLooks(_ ids: Set<UUID>, at: Double? = nil) -> [Looks] {
        stacks.isEmpty ? [] : stacks.filter { ids.contains($0.id) }.map { s in
            var l = Looks(s, at: at.flatMap { keyed(s, at: $0) })
            // (a voice is cleaned clip by clip, the first of them says how)
            let one = clips.first { s.clipIDs.contains($0.id) && !$0.still }
            (l.speech, l.audioFX) = (one?.speech, one?.audioFX)
            return l
        }
    }
    mutating func eachStackLook(_ ids: Set<UUID>, at: Double? = nil, _ body: (inout Looks) -> Void) {
        for k in stacks.indices where ids.contains(stacks[k].id) {
            let now = at.flatMap { keyed(stacks[k], at: $0) }, voices = clips.indices.filter { stacks[k].clipIDs.contains(clips[$0].id) && !clips[$0].still }
            var was = Looks(stacks[k], at: now)
            (was.speech, was.audioFX) = (voices.first.flatMap { clips[$0].speech }, voices.first.flatMap { clips[$0].audioFX })
            var n = was, s = stacks[k]
            body(&n)
            if n.speech != was.speech { for i in voices { clips[i].speech = n.speech } }
            if n.audioFX != was.audioFX { for i in voices { clips[i].audioFX = n.audioFX } }
            (s.filter, s.volume, s.anim, s.autoZoom, s.key, s.mask) = (n.filter, n.volume, n.anim, n.autoZoom, n.key, n.mask)
            if n.fxs != was.fxs { s.fxs = n.fxs.filter { $0.kind.fitsStack } }
            if let now {
                if n.effects != was.effects || n.opacity != was.opacity || n.transform != was.transform || n.crop != was.crop {
                    let i = s.setKey(at: now, id: .made(from: s.id.uuidString, "key", String(Int((now * 1000).rounded()))))
                    s.keyframes[i].look = Bombocut.Look(transform: n.transform, opacity: n.opacity, effects: n.effects)
                    if n.crop != was.crop {
                        for j in s.keyframes.indices where s.keyframes[j].crop == nil { s.keyframes[j].crop = s.crop ?? CropRect() }
                        s.keyframes[i].crop = n.crop ?? CropRect()
                    }
                }
                stacks[k] = s
                continue
            }
            if n.effects != was.effects { s.effects = n.effects; for i in s.keyframes.indices { s.keyframes[i].look.effects = n.effects } }
            if n.opacity != was.opacity { s.opacity = n.opacity; for i in s.keyframes.indices { s.keyframes[i].look.opacity = n.opacity } }
            if n.crop != was.crop { s.crop = n.crop; for i in s.keyframes.indices where s.keyframes[i].crop != nil { s.keyframes[i].crop = n.crop } }
            if n.transform != was.transform {
                s.transform = s.transform.moved(from: was.transform, to: n.transform)
                for i in s.keyframes.indices { s.keyframes[i].look.transform = s.keyframes[i].look.transform.moved(from: was.transform, to: n.transform) }
            }
            stacks[k] = s
        }
    }
    /// What only a Stack has (its fades, its motion blur), the same for more of them.
    mutating func editStacks(_ ids: Set<UUID>, _ body: (inout ClipStack) -> Void) {
        for k in stacks.indices where ids.contains(stacks[k].id) { body(&stacks[k]) }
        syncStackSpeeds()
    }

    // MARK: Keyframes

    func stackMarks(_ s: ClipStack) -> [KeyMark] {
        guard !s.keyframes.isEmpty, let r = stackTime(s) else { return [] }
        return s.keyframes.filter { $0.t >= -0.001 && $0.t <= r.end - r.start + 0.001 }.map { KeyMark(id: $0.id, at: r.start + $0.t, ease: $0.ease, dir: $0.easeDir) }
    }
    /// True: it was a Stack, `body` had it in its hand. The second value is its own time under `t`.
    mutating func stackKeys(_ id: UUID, at t: Double = 0, _ body: (inout ClipStack, Double) -> Void) -> Bool {
        guard let k = stacks.firstIndex(where: { $0.id == id }) else { return false }
        let r = stackTime(stacks[k]) ?? (0, 0)
        body(&stacks[k], min(max(0, t - r.start), r.end - r.start))
        return true
    }
}

extension ClipStack {
    /// The keyframe at a moment of its time, a new one that changes nothing when there is none.
    @discardableResult mutating func setKey(at t: Double, id: UUID) -> Int {
        if let k = keyframes.firstIndex(where: { abs($0.t - t) < 0.025 }) { return k }
        var n = Keyframe(t: t, look: look(at: t))
        n.id = id
        if keyframes.contains(where: { $0.crop != nil }) || crop != nil { n.crop = crop(at: t) ?? CropRect() }
        if n.crop != nil { for k in keyframes.indices where keyframes[k].crop == nil { keyframes[k].crop = crop ?? CropRect() } }
        keyframes.append(n)
        keyframes.sort { $0.t < $1.t }
        return keyframes.firstIndex { $0.id == id }!
    }
    /// The last one gone: it stays as it was there.
    mutating func removeKey(_ key: UUID) {
        guard let k = keyframes.firstIndex(where: { $0.id == key }) else { return }
        let gone = keyframes.remove(at: k)
        if keyframes.isEmpty { rest(gone.look, gone.crop) }
    }
    mutating func rest(_ l: Bombocut.Look, _ c: CropRect?) {
        look = l
        if let c { crop = c.isEmpty ? nil : c }
    }
}
