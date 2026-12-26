import CoreGraphics
import Foundation

// What a part of the picture can do: a clip follows somebody in it, a text or a layer sticks to a place of the video, an
// adjustment layer works only in an area, a picture is cropped. One change for the window and for a model.

extension Project {
    /// False: it is one of the others.
    mutating func changeShape(_ command: EditCommand) throws -> Bool {
        func layer(_ id: UUID) throws -> Int {
            guard let k = overlays.firstIndex(where: { $0.id == id }) else { throw EditError("the layer is not there any more") }
            return k
        }
        switch command {
        case let .track(id, t):
            guard let c = clipAnywhere(id) else { throw EditError("the clip is not on the timeline any more") }
            if let t {
                guard !c.still else { throw EditError("a picture that doesn't move has nothing to follow") }
                guard t.samples.count > 1 else { throw EditError("nothing was followed") }
            }
            editClips([id]) { $0.tracking = t }

        case let .steady(id, st):
            guard let c = clipAnywhere(id) else { throw EditError("the clip is not on the timeline any more") }
            guard st == nil || !c.still else { throw EditError("a picture that doesn't move doesn't shake") }
            editClips([id]) { $0.stabilization = st }

        case let .stick(id, pin):
            let k = try layer(id)
            if let pin, pin.samples.count < 2 { throw EditError("nothing was followed") }
            overlays[k].pin = pin

        case let .area(id, a, place):
            let k = try layer(id)
            guard overlays[k].isAdjustment else { throw EditError("only an adjustment layer works in an area, a clip has crop") }
            guard let a else { overlays[k].area = nil; break }
            guard a.feather >= 0, a.feather <= 1 else { throw EditError("the soft edge goes from 0 to 1") }
            overlays[k].area = a
            if a.shape.drawn { overlays[k].startDrawnArea() }
            if let t = place {
                guard a.shape.drawn else { throw EditError("people and the main subject are found by themselves, only a rectangle or an ellipse has a place") }
                overlays[k].transform = t
                for n in overlays[k].keys.indices { overlays[k].keys[n].transform = t }
            }

        case let .crop(id, crop):
            guard clips.contains(where: { $0.id == id && !$0.isGap }) || overlays.contains(where: { $0.id == id && $0.isMedia }) else { throw EditError("only a clip or a picture can be cropped") }
            // (the mirror lives in the crop, it stays. By keyframes: all of them have this one from now on)
            func new(_ was: CropRect?) -> CropRect? {
                var n = crop ?? CropRect()
                if crop == nil, let was { (n.flipX, n.flipY) = (was.flipX, was.flipY) }
                return n.isEmpty ? nil : n
            }
            if clipAnywhere(id) != nil {
                editClips([id]) { c in c.crop = new(c.crop ?? c.keyframes.lazy.compactMap(\.crop).first); for k in c.keyframes.indices where c.keyframes[k].crop != nil { c.keyframes[k].crop = c.crop ?? CropRect() } }
            } else {
                let k = try layer(id)
                overlays[k].crop = new(overlays[k].crop)
                for n in overlays[k].keys.indices where overlays[k].keys[n].crop != nil { overlays[k].keys[n].crop = overlays[k].crop ?? CropRect() }
            }
        default: return false
        }
        return true
    }
}

extension Tracking {
    /// What it already knows and what was just followed, in one row: the new stretch replaces the old one there.
    func joined(_ found: [TrackSample], over: ClosedRange<Double>) -> Tracking {
        var n = self
        n.samples = Self.row(samples.filter { !over.contains($0.t) } + found)
        return n
    }
    /// One place for every moment, by time.
    static func row(_ all: [TrackSample]) -> [TrackSample] {
        var out: [TrackSample] = []
        for x in all.sorted(by: { $0.t < $1.t }) where (out.last.map { x.t - $0.t > 1e-4 } ?? true) { out.append(x) }
        return out
    }
}

/// Following something through footage, the same for the window and for a model.
enum Following {
    final class Stop: @unchecked Sendable {
        private let lock = NSLock()
        private var on = false
        var isSet: Bool { lock.withLock { on } }
        func set() { lock.withLock { on = true } }
    }
    /// A small patch around a place somebody clicked on, in parts of the picture of the video.
    static func patch(_ x: CGPoint, aspect A: Double, side: Double = 0.18) -> CGRect {
        let w = A >= 1 ? side / A : side, h = A >= 1 ? side : side * A
        return CGRect(x: x.x - w / 2, y: x.y - h / 2, width: w, height: h).intersection(CGRect(x: 0, y: 0, width: 1, height: 1))
    }
    /// The seconds of a clip's footage that something lying over it from `a` to `b` can need, with room for later trims.
    static func needed(_ c: Clip, start: Double, _ a: Double, _ b: Double, anchor: Double, room: Double = 4) -> (Double, Double) {
        let rt = c.retime
        let x = rt.source(atLocal: max(0, a - room - start)), y = rt.source(atLocal: min(c.duration, max(0, b + room - start)))
        return (min(x, y, anchor), max(x, y, anchor))
    }
    /// The whole clip both ways from a moment. The model has nobody to ask, so it goes on where the window would stop.
    static func subject(_ c: Clip, anchor: Double, box: CGRect, progress: @escaping @Sendable (Double) -> Void = { _ in }) async throws -> (samples: [TrackSample], lost: [Double]) {
        var out: [TrackSample] = [], lost: [Double] = []
        for (n, end) in [c.outPoint, c.inPoint].enumerated() {
            let r = try await Analyzer.trackRun(file: c.mediaFile, from: anchor, to: end, box: box, memory: TrackMemory.frames, method: .current, stopWhenLost: true, live: { _, _ in },
                                                progress: { progress((Double(n) + $0) / 2) }, isCancelled: { Task.isCancelled })
            out += r.samples
            if let t = r.lostAt { lost.append(t) }
        }
        return (Tracking.row(out), lost)
    }
}

extension EditInput {
    static let shapeHelp = """
    FOLLOWING AND PARTS OF THE PICTURE {"do":"track","clip":"c3","at":4.2,"x":0.4,"y":0.5,"follow":"center|place|off","edges":"borders|fill|size","smooth":0.5} finds what is at this place of the \
    picture of the video ("at" seconds in the footage, x and y from the left top, 0 to 1; "w" and "h" for a box of your own) and the clip follows it: it stays in the middle, or where it was; "fill" zooms in so no edge is seen, \
    "size" keeps it equally big. Look at the frame first. Without x and y it changes what is tracked already, "follow":"none" takes it away; \
    {"do":"stick","layer":"l2","clip":"c3","at":4.2,"x":0.4,"y":0.5,"position":true,"rotation":true,"scale":true} a text, a GIF, a picture or the area of an adjustment layer goes with this place of the video, "to":"none" lets it go; \
    {"do":"area","layer":"l5","shape":"rect|ellipse|people|subject|all","x":0.5,"y":0.4,"w":0.3,"h":0.4,"turn":0,"soft":0.25,"invert":false} an adjustment layer works only there; \
    {"do":"crop","clip":"c3","left":0.1,"right":0,"top":0,"bottom":0.2,"round":0.3,"soft":0}, "ellipse":[x,y,w,h] or "points":[[x,y],...] (a shape, at least three, "smooth":true rounds it) in parts of the clip's own picture, "invert":true keeps the outside, "off":true takes the crop away ("layer" for one on a higher track); \
    {"do":"steady","clip":"c3","mode":"auto|perspective|flat|shift|tripod","strength":1,"calm":0.15,"max_zoom":0.25,"moving_zoom":false} takes the shake of the camera out (measuring takes a while), tripod only when the camera stayed in one place, "off":true takes it away. \
    "by":"auto|gyro|picture" says what it goes by on footage of a Sony camera that wrote its gyro: auto (the usual one) is the picture with the gyro where the picture gets lost, gyro is the camera's turning alone. \
    "focal":9 are millimetres of a manual lens that doesn't write them. The answer says what was used and why.
    """
    static let shapes: Set<String> = ["steady", "track", "stick", "area", "crop"]

    /// The edits above.
    mutating func shape(_ x: [String: Any], _ what: String) async throws -> [EditCommand] {
        let now = now, own = own, doc = doc
        func maybe(_ k: String) throws -> Double? {
            guard let v = x[k] else { return nil }
            guard let n = v as? NSNumber, CFGetTypeID(n) != CFBooleanGetTypeID() else { throw EditError("\"\(k)\" has to be a number in \(what)") }
            return n.doubleValue
        }
        func yes(_ k: String) throws -> Bool? {
            guard let v = x[k] else { return nil }
            guard let b = v as? Bool else { throw EditError("\"\(k)\" is true or false in \(what)") }
            return b
        }
        func id(_ k: String) throws -> UUID {
            guard let s = x[k] as? String else { throw EditError("\"\(k)\" is missing in \(what)") }
            return try own[s] ?? UUID(uuidString: s) ?? doc.id(s)
        }
        func part(_ k: String, _ usual: Double, _ a: Double = 0, _ b: Double = 1) throws -> Double {
            let v = try maybe(k) ?? usual
            guard v.isFinite, v >= a, v <= b else { throw EditError("\"\(k)\" goes from \(a.short) to \(b.short)") }
            return v
        }
        func anyClip(_ id: UUID) throws -> (Clip, Double) {
            guard let c = now.clipAnywhere(id), let s = now.placedClips.first(where: { $0.clip.id == id })?.start ?? now.overlays.first(where: { $0.id == id })?.start else { throw EditError("the clip is not on the timeline any more") }
            guard !c.still else { throw EditError("a picture that doesn't move has nothing to follow") }
            return (c, s)
        }
        /// The place named in the picture of the video at a moment of this clip's footage.
        func place(_ c: Clip, _ start: Double) throws -> (at: Double, box: CGRect, tap: Bool) {
            let at = try maybe("at") ?? (c.inPoint + c.outPoint) / 2
            guard at >= c.inPoint - 0.001, at <= c.outPoint + 0.001 else { throw EditError("the clip plays \(c.span), not \(at.short)") }
            let mid = CGPoint(x: try part("x", 0.5), y: try part("y", 0.5)), A = now.canvas.aspect
            var r = Following.patch(mid, aspect: A)
            if let w = try maybe("w"), let h = try maybe("h") { r = CGRect(x: mid.x - w / 2, y: mid.y - h / 2, width: w, height: h) }
            guard let q = now.sight(c.id, at: start + c.retime.local(atSource: at))?.own(r) else { throw EditError("this place isn't in the picture of the clip") }
            return (min(max(at, c.inPoint), c.outPoint), q, x["w"] == nil)
        }

        switch what {
        case "steady":
            let off = try yes("off") == true, word = x["mode"] as? String, way = word.flatMap(StabWay.init)
            let by = (x["by"] as? String).flatMap(SteadyGyro.By.init), focal = try maybe("focal")
            if x["by"] != nil, by == nil { throw EditError("\"by\" is auto, gyro or picture") }
            if let focal, !GyroLens.range.contains(focal) { throw EditError("\"focal\" is in millimetres, from 3 to 1200") }
            if word != nil, way == nil || way == .subject { throw EditError("\"mode\" is auto, perspective, flat, shift or tripod") }
            var out: [EditCommand] = []
            let list = try await clips(x)
            /// What can't be done on one of many is only said, the others go on.
            func sorry(_ t: String) throws { if list.count > 1 { notes.append(t) } else { throw EditError(t) } }
            for c in list {
                if off { out.append(.steady(clip: c, nil)); continue }
                guard let clip = now.clipAnywhere(c), !clip.still else { throw EditError("a picture that doesn't move doesn't shake") }
                // (all that can be known before the long measuring is said before it)
                let there = await GyroCamera.of(clip), file = GyroFile(clip), was = clip.stabilization.flatMap { $0.isNew ? $0 : nil }
                var by = by, focal = focal, swap = was
                let ready = by != nil && focal == nil && swap?.take(by!) == true
                if by != nil || focal != nil, !ready {
                    if there == nil || file == nil {
                        if by == .gyro || focal != nil { try sorry("the footage of \(doc.name(c)) has no gyro (only Sony cameras are read), or its file isn't here now. Leave \"by\" and \"focal\" out") }
                        (by, focal) = (nil, nil)
                    } else if there!.answer == .impossible, by == .gyro {
                        try sorry("the gyro can't be used on \(doc.name(c)): \(there!.reason) Use \"by\":\"auto\"")
                        by = .auto
                    }
                    if focal != nil, there?.needsFocal != true {
                        try sorry("the lens of \(doc.name(c)) wrote its focal length itself, leave \"focal\" out")
                        focal = nil
                    }
                }
                var st: Stabilization
                if let was { st = ready ? swap! : was } else {
                    let meter = Patience.meter
                    let m = try await Analyzer.cameraMotion(.file(clip.mediaFile), from: clip.inPoint, to: clip.outPoint, progress: { meter?.tell($0, "measuring the shake") }, isCancelled: { Task.isCancelled })
                    st = Stabilization(m, like: clip.stabilization)
                }
                if let file, there != nil, !ready, was == nil || by != nil || focal != nil {
                    let want = by ?? st.gyro?.by ?? .auto, before = st
                    if was == nil, by == nil, focal == nil { st = (try? await SteadyBy.add(file, to: st, by: want, typed: st.gyro?.typed)) ?? st } else {
                        st = try await SteadyBy.add(file, to: st, by: want, typed: focal ?? st.gyro?.typed)
                        if let focal { GyroLens.last = focal }
                        if want == .gyro, st.gyro?.by != .gyro { try sorry("the gyro can't be used on \(doc.name(c)), it goes \(st.gyroNote ?? "by the picture"). Use \"by\":\"auto\""); if was != nil { st = before } }
                    }
                }
                if let t = st.gyroNote { notes.append("\(doc.name(c)) goes \(t)") }
                if let way { st.steady.way = way }
                (st.steady.power, st.steady.calm, st.steady.maxZoom) = (try part("strength", st.steady.power), try part("calm", st.steady.calm), try part("max_zoom", st.steady.maxZoom, 0.03, 0.5))
                if let z = try yes("moving_zoom") { st.steady.movingZoom = z }
                out.append(.steady(clip: c, st))
            }
            return out

        case "track":
            let c = try id("clip"), word = x["follow"] as? String, modes: [String: FollowMode] = ["center": .center, "place": .inPlace, "off": .off]
            if word == "none" { return [.track(clip: c, nil)] }
            if let word, modes[word] == nil { throw EditError("\"follow\" is center, place, off or none") }
            let (clip, start) = try anyClip(c)
            var t: Tracking
            if x["x"] != nil || x["y"] != nil {
                let (at, rough, tap) = try place(clip, start), meter = Patience.meter
                var box = rough
                if tap, let found = try await Analyzer.detectSubject(file: clip.mediaFile, at: at, rough: CGRect(x: rough.midX - 0.01, y: rough.midY - 0.01, width: 0.02, height: 0.02)) { box = found }
                let r = try await Following.subject(clip, anchor: at, box: box) { meter?.tell($0, "following") }
                t = Tracking(samples: r.samples, mode: .center, smooth: clip.tracking?.smooth ?? 0.5, anchor: at, noBorders: clip.tracking?.noBorders)
                if !r.lost.isEmpty { notes.append("what \(doc.name(c)) follows was lost at \(r.lost.map(\.short).joined(separator: " and ")) of its footage, from there the picture stays where it was. Split the clip there, or track again from a place where it is seen well") }
            } else {
                guard let was = clip.tracking else { throw EditError("nothing is tracked in this clip yet, say \"at\", \"x\" and \"y\"") }
                t = was
            }
            if let word { t.mode = modes[word]! }
            if let s = try maybe("smooth") { t.smooth = try part("smooth", s) }
            switch x["edges"] as? String {
            case nil: break
            case "borders": (t.noBorders, t.retain) = (nil, nil)
            case "fill": (t.noBorders, t.retain) = (true, nil)
            case "size": t.retain = t.anchor ?? t.samples.first?.t
            default: throw EditError("\"edges\" is borders, fill or size")
            }
            return [.track(clip: c, t)]

        case "stick":
            let l = try id("layer")
            guard let o = now.overlays.first(where: { $0.id == l }) else { throw EditError("the layer is not there any more") }
            if x["to"] as? String == "none" { return [.stick(layer: l, nil)] }
            var pin: OverlayPin
            if x["clip"] != nil {
                let (clip, start) = try anyClip(try id("clip"))
                guard clip.id != l else { throw EditError("it can't stick to itself, track follows something in a clip") }
                guard !o.isAdjustment || o.hasDrawnArea else { throw EditError("an adjustment layer needs an area first, a rectangle or an ellipse") }
                let (at, box, _) = try place(clip, start), meter = Patience.meter, (a, b) = Following.needed(clip, start: start, o.start, o.end, anchor: at)
                let found = try await Analyzer.pin(file: clip.mediaFile, from: a, to: b, anchor: at, box: box, progress: { meter?.tell($0, "following") }, isCancelled: { Task.isCancelled })
                pin = OverlayPin(media: clip.mediaFile, ref: at, samples: found, box: box.size)
                if let was = o.pin { (pin.position, pin.rotation, pin.scale) = (was.position, was.rotation, was.scale) }
            } else {
                guard let was = o.pin else { throw EditError("it sticks to nothing yet, say \"clip\", \"at\", \"x\" and \"y\"") }
                pin = was
            }
            (pin.position, pin.rotation, pin.scale) = (try yes("position") ?? pin.position, try yes("rotation") ?? pin.rotation, try yes("scale") ?? pin.scale)
            return [.stick(layer: l, pin)]

        case "area":
            let l = try id("layer")
            guard let o = now.overlays.first(where: { $0.id == l }) else { throw EditError("the layer is not there any more") }
            let word = x["shape"] as? String ?? o.area?.shape.rawValue ?? "rect"
            if word == "all" { return [.area(layer: l, nil, place: nil)] }
            guard let shape = AdjustArea.Shape(rawValue: word) else { throw EditError("\"shape\" is rect, ellipse, people, subject or all") }
            var a = o.area ?? AdjustArea()
            a.shape = shape
            (a.feather, a.invert) = (try part("soft", a.feather), try yes("invert") ?? a.invert)
            var t: ClipTransform?
            if ["x", "y", "w", "h", "turn"].contains(where: { x[$0] != nil }) {
                var q = o.transform.isIdentity ? ClipTransform(x: 0, y: 0, scale: AdjustArea.startScale, rotation: 0) : o.transform
                (q.x, q.y) = (try part("x", q.x + 0.5, -1, 2) - 0.5, try part("y", q.y + 0.5, -1, 2) - 0.5)
                if let w = try maybe("w") { q.stretchX = try part("w", w, 0.01, 4) / q.scale }
                if let h = try maybe("h") { q.stretchY = try part("h", h, 0.01, 4) / q.scale }
                if let r = try maybe("turn") { q.rotation = r * .pi / 180 }
                t = q
            }
            return [.area(layer: l, a, place: t)]

        case "crop":
            let some = x["layer"] == nil ? try await clips(x) : [try id("layer")]
            if try yes("off") == true { return some.map { .crop(of: $0, nil) } }
            return try some.map { id in
                var c = now.clipAnywhere(id)?.crop ?? now.overlays.first { $0.id == id }?.crop ?? CropRect()
                func list(_ k: String) throws -> [Double]? {
                    guard let v = x[k] else { return nil }
                    guard let l = v as? [NSNumber] else { throw EditError("\"\(k)\" is a list of numbers") }
                    return l.map(\.doubleValue)
                }
                if let e = try list("ellipse") {
                    guard e.count == 4, e[2] > 0.01, e[3] > 0.01 else { throw EditError("\"ellipse\" is [x, y, width, height], x and y its middle") }
                    (c.kind, c.ellipse) = (.ellipse, CropEllipse(cx: e[0], cy: e[1], rx: e[2] / 2, ry: e[3] / 2))
                } else if let v = x["points"] {
                    guard let l = v as? [[NSNumber]], l.count >= 3, l.allSatisfy({ $0.count == 2 }) else { throw EditError("\"points\" is a list of at least three [x, y]") }
                    (c.kind, c.points, c.closed) = (.curve, l.map { CropPoint(x: $0[0].doubleValue, y: $0[1].doubleValue) }, true)
                    c.choppy = try yes("smooth") != true
                } else if ["left", "right", "top", "bottom", "round"].contains(where: { x[$0] != nil }) {
                    c.kind = .rect
                    (c.left, c.right, c.top, c.bottom) = (try part("left", c.left), try part("right", c.right), try part("top", c.top), try part("bottom", c.bottom))
                    guard c.left + c.right <= 0.95, c.top + c.bottom <= 0.95 else { throw EditError("nothing would be left of the picture") }
                    c.radius = try part("round", c.radius)
                }
                if x["soft"] != nil { if c.kind == .rect { c.softness = try part("soft", 0) } else { c.feather = try part("soft", 0) } }
                if let i = try yes("invert") { c.invert = i }
                return .crop(of: id, c)
            }
        default: throw EditError("there is no edit \"\(what)\"")
        }
    }
}
