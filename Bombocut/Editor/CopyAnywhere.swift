import Foundation

// Copy properties anywhere (iOS 1.5 24, Krystof 2026-12-15: "mělo by jít kopírovat cokoliv kamkoliv pokud příjemce
// má možnost to aplikovat", e.g. a clip's effects onto an adjustment layer). Apply to between clips, layers (texts,
// pictures, videos, adjustment layers) and Stacks: each target takes what it can, the rest is skipped with a note.
// Between items of the same type the panels keep their own, richer copies (keyframed moves, crops by footage...);
// this is the copy from one type to another (and between Stacks).

/// What one Apply to carries from one item type to another.
enum CopyProp: String, CaseIterable {
    case fx, adjust, filter, crop, transform, anim, mask, motionBlur, volume, autoZoom, audioFX
}

/// One item on the timeline that can give or take properties.
enum ItemRef: Hashable {
    case clip(UUID), overlay(UUID), stack(UUID)

    var id: UUID {
        switch self {
        case .clip(let id), .overlay(let id), .stack(let id): return id
        }
    }

    /// The same kind of item (clips with clips, layers with layers, Stacks with Stacks).
    func sameType(_ o: ItemRef) -> Bool {
        switch (self, o) {
        case (.clip, .clip), (.overlay, .overlay), (.stack, .stack): return true
        default: return false
        }
    }
}

extension EditorModel.ApplyKind {
    /// The property this Apply to carries between item types (nil: it stays within its own type, like speed,
    /// sounds, captions, fonts or transitions on a cut).
    var copyProp: CopyProp? {
        switch self {
        case .fx, .overlayFX: return .fx
        case .adjust, .overlayAdjust: return .adjust
        case .filter, .overlayFilter: return .filter
        case .crop, .overlayCrop: return .crop
        case .transform, .overlayTransform: return .transform
        case .animation: return .anim
        case .mask, .overlayMask: return .mask
        case .motionBlur: return .motionBlur
        case .volume: return .volume
        case .autoZoom: return .autoZoom
        case .audioFX: return .audioFX
        default: return nil
        }
    }
}

/// What a source gives: its property as it is at the playhead (a keyframed look gives what you see now).
struct CopyPayload: Equatable {
    var prop: CopyProp
    var fxs: [ClipFX] = []
    var effects = Effects()
    var opacity = 1.0
    var filter: LookFilter?
    var crop: CropRect?
    var transform = ClipTransform()
    var anim = AnimPair()
    var mask: SubjectMask?
    var motionBlur = 0.5
    var motionBlurOn = false
    var blurDirection = BlurDirection.both
    var volume = 1.0
    var autoZoom: AutoZoom?
    /// Audio FX and Autotune (iOS 1.6).
    var audioFX: [AudioFXItem]?
    var speech: SpeechFX?
    /// The media the mask was painted on (a painted mask only fits that footage).
    var maskMedia: String?
}

enum CrossCopy {
    /// Which item an id is.
    static func ref(_ id: UUID, in p: Project) -> ItemRef? {
        if p.clips.contains(where: { $0.id == id }) { return .clip(id) }
        if p.overlays.contains(where: { $0.id == id }) { return .overlay(id) }
        if p.stacks.contains(where: { $0.id == id }) { return .stack(id) }
        return nil
    }

    /// Every item on the timeline (clips, layers, Stacks).
    static func all(in p: Project) -> [ItemRef] {
        p.footage.map { .clip($0.id) } + p.overlays.map { .overlay($0.id) } + p.stacks.map { .stack($0.id) }
    }

    /// The property of `ref` at timeline time `time`.
    static func take(_ prop: CopyProp, from ref: ItemRef, in p: Project, at time: Double) -> CopyPayload? {
        var out = CopyPayload(prop: prop)
        switch ref {
        case .clip(let id):
            guard let i = p.clips.firstIndex(where: { $0.id == id }) else { return nil }
            let c = p.clips[i]
            let local = min(max(time - p.clipStarts[i], 0), c.duration)
            let src = c.retime.source(atLocal: local)
            let look = c.look(atSource: src)
            out.fxs = c.fxs
            out.effects = look.effects
            out.opacity = look.opacity
            out.filter = c.filter
            out.crop = c.crop(atSource: src)
            out.transform = look.transform
            out.anim = c.anim
            out.mask = c.mask
            out.maskMedia = c.mediaFile
            out.motionBlur = c.motionBlur
            out.motionBlurOn = c.motionBlurOn
            out.blurDirection = c.blurDirection
            out.volume = c.volume
            out.autoZoom = c.autoZoom
            (out.audioFX, out.speech) = (c.audioFX, c.speech)
        case .overlay(let id):
            guard let o = p.overlays.first(where: { $0.id == id }) else { return nil }
            let pose = o.pose(at: min(max(time, o.start), o.end))
            out.fxs = o.fxs
            out.effects = o.effects
            out.opacity = pose.opacity
            out.filter = o.filter
            out.crop = o.crop(at: min(max(time, o.start), o.end))
            out.transform = pose.transform
            out.anim = o.anim
            out.mask = o.mask
            out.maskMedia = o.kind.mediaFile
            out.volume = o.volume
            out.autoZoom = o.autoZoom
            (out.audioFX, out.speech) = (o.audioFX, o.speech)
        case .stack(let id):
            guard let s = p.stacks.first(where: { $0.id == id }) else { return nil }
            let start = p.stackTime(s)?.start ?? 0
            let local = max(0, time - start)
            let look = s.look(at: local)
            out.fxs = s.fxs
            out.effects = look.effects
            out.opacity = look.opacity
            out.filter = s.filter
            out.crop = s.crop(at: local)
            out.transform = look.transform
            out.anim = s.anim
            out.mask = s.mask
            out.motionBlur = s.motionBlur
            out.motionBlurOn = s.motionBlurOn
            out.blurDirection = s.blurDirection
            out.volume = s.volume
            out.autoZoom = s.autoZoom
            if let c = p.clips.first(where: { s.clipIDs.contains($0.id) && !$0.still }) { (out.audioFX, out.speech) = (c.audioFX, c.speech) }
        }
        return out
    }

    /// Whether `ref` can take the payload at all (an effect list: at least one of them, or none to take them off).
    static func canTake(_ x: CopyPayload, _ ref: ItemRef, in p: Project) -> Bool {
        switch ref {
        case .clip(let id):
            guard let c = p.clips.first(where: { $0.id == id }) else { return false }
            if x.prop == .mask, paintedElsewhere(x, media: c.mediaFile) { return false }
            if x.prop == .audioFX, c.still { return false }
            return true
        case .overlay(let id):
            guard let o = p.overlays.first(where: { $0.id == id }) else { return false }
            switch x.prop {
            case .fx: return x.fxs.isEmpty || x.fxs.contains { $0.kind.fits(o) }
            case .adjust: return true
            case .filter: return o.takesFilter
            case .crop: return o.isMedia
            case .transform, .autoZoom: return !o.isAdjustment
            case .anim: return true
            case .mask: return o.isMedia && !paintedElsewhere(x, media: o.kind.mediaFile)
            case .motionBlur: return false
            case .volume: return o.kind.isVideo
            case .audioFX: return o.hasSound
            }
        case .stack(let id):
            guard let s = p.stacks.first(where: { $0.id == id }) else { return false }
            switch x.prop {
            case .audioFX: return p.clips.contains { s.clipIDs.contains($0.id) && !$0.still }
            case .fx: return x.fxs.isEmpty || x.fxs.contains { $0.kind.fitsStack }
            case .mask: return x.mask?.kind.painted != true
            default: return true
            }
        }
    }

    /// A painted cut-out (custom picks) belongs to the footage it was painted on.
    private static func paintedElsewhere(_ x: CopyPayload, media: String?) -> Bool {
        guard let m = x.mask, m.kind.painted, m.picks != nil else { return false }
        return media != x.maskMedia
    }

    /// Puts the payload on `ref`. Returns how many parts it had to leave out (effects that don't fit there).
    @discardableResult
    static func give(_ x: CopyPayload, to ref: ItemRef, in p: inout Project) -> Int {
        guard canTake(x, ref, in: p) else { return 0 }
        var skipped = 0
        switch ref {
        case .clip(let id):
            guard let i = p.clips.firstIndex(where: { $0.id == id }) else { return 0 }
            var c = p.clips[i]
            switch x.prop {
            case .fx: c.fxs = x.fxs
            case .adjust:
                c.effects = x.effects
                c.opacity = x.opacity
                c.filter = x.filter
                for k in c.keyframes.indices {
                    c.keyframes[k].look.effects = x.effects
                    c.keyframes[k].look.opacity = x.opacity
                }
            case .filter: c.filter = x.filter
            case .crop:
                c.crop = x.crop
                for k in c.keyframes.indices { c.keyframes[k].crop = nil }
            case .transform:
                c.transform = x.transform
                for k in c.keyframes.indices { c.keyframes[k].look.transform = x.transform }
            case .anim: c.anim = x.anim
            case .mask: c.mask = x.mask
            case .motionBlur:
                c.motionBlur = x.motionBlur
                c.motionBlurOn = x.motionBlurOn
                c.blurDirection = x.blurDirection
            case .volume: c.volume = x.volume
            case .autoZoom: c.autoZoom = x.autoZoom
            case .audioFX:
                c.audioFX = x.audioFX
                c.speech = SpeechFX.tuneCopy(x.speech, onto: c.speech)
            }
            p.clips[i] = c
        case .overlay(let id):
            guard let j = p.overlays.firstIndex(where: { $0.id == id }) else { return 0 }
            var o = p.overlays[j]
            switch x.prop {
            case .fx:
                let fit = x.fxs.filter { $0.kind.fits(o) }
                skipped = x.fxs.count - fit.count
                o.fxs = fit
            case .adjust:
                o.effects = x.effects
                o.opacity = x.opacity
                for k in o.keys.indices { o.keys[k].opacity = x.opacity }
                if o.takesFilter { o.filter = x.filter }
            case .filter: o.filter = x.filter
            case .crop:
                o.crop = x.crop
                for k in o.keys.indices { o.keys[k].crop = nil }
            case .transform:
                o.transform = x.transform
                for k in o.keys.indices { o.keys[k].transform = x.transform }
            case .anim: o.anim = x.anim
            case .mask: o.mask = x.mask
            case .motionBlur: break
            case .volume: o.volume = x.volume
            case .autoZoom: o.autoZoom = x.autoZoom
            case .audioFX:
                o.audioFX = x.audioFX
                o.speech = SpeechFX.tuneCopy(x.speech, onto: o.speech)
            }
            p.overlays[j] = o
        case .stack(let id):
            guard let k = p.stacks.firstIndex(where: { $0.id == id }) else { return 0 }
            var s = p.stacks[k]
            switch x.prop {
            case .fx:
                let fit = x.fxs.filter { $0.kind.fitsStack }
                skipped = x.fxs.count - fit.count
                s.fxs = fit
            case .adjust:
                s.effects = x.effects
                s.opacity = x.opacity
                s.filter = x.filter
                for f in s.keyframes.indices {
                    s.keyframes[f].look.effects = x.effects
                    s.keyframes[f].look.opacity = x.opacity
                }
            case .filter: s.filter = x.filter
            case .crop:
                s.crop = x.crop
                for f in s.keyframes.indices { s.keyframes[f].crop = nil }
            case .transform:
                s.transform = x.transform
                for f in s.keyframes.indices { s.keyframes[f].look.transform = x.transform }
            case .anim: s.anim = x.anim
            case .mask: s.mask = x.mask
            case .motionBlur:
                s.motionBlur = x.motionBlur
                s.motionBlurOn = x.motionBlurOn
                s.blurDirection = x.blurDirection
            case .volume: s.volume = x.volume
            case .autoZoom: s.autoZoom = x.autoZoom
            case .audioFX:
                for i in p.clips.indices where s.clipIDs.contains(p.clips[i].id) && !p.clips[i].still {
                    p.clips[i].audioFX = x.audioFX
                    p.clips[i].speech = SpeechFX.tuneCopy(x.speech, onto: p.clips[i].speech)
                }
            }
            p.stacks[k] = s
        }
        return skipped
    }

    /// The items (of any type) that can take `source`'s property, the source itself left out.
    static func takers(_ prop: CopyProp, from source: UUID, in p: Project, at time: Double) -> [ItemRef] {
        guard let src = ref(source, in: p), let x = take(prop, from: src, in: p, at: time) else { return [] }
        return all(in: p).filter { $0.id != source && canTake(x, $0, in: p) }
    }

    /// Copies `source`'s property to `targets` (ids of any type). Returns how many effects had to be left out.
    @discardableResult
    static func copy(_ prop: CopyProp, from source: UUID, to targets: Set<UUID>, in p: inout Project, at time: Double) -> Int {
        guard let src = ref(source, in: p), let x = take(prop, from: src, in: p, at: time) else { return 0 }
        var skipped = 0
        for r in all(in: p) where targets.contains(r.id) && r.id != source {
            skipped += give(x, to: r, in: &p)
        }
        return skipped
    }
}
