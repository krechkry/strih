import AVFoundation
import CoreImage
import Vision

// A copy of a timeline in another shape: the picture fills it and stays on whoever is in it, captions and texts stay
// inside. The person then moves a clip by hand like any other.

/// Where a person is in the picture.
enum Face {
    /// The middle of the biggest face over a few frames, from the left top (0 to 1). nil: nobody is there.
    nonisolated static func spot(_ file: URL, _ at: [Double]) async -> CGPoint? {
        let g = AVAssetImageGenerator(asset: AVURLAsset(url: file))
        g.appliesPreferredTrackTransform = true
        g.maximumSize = CGSize(width: 640, height: 640)
        (g.requestedTimeToleranceBefore, g.requestedTimeToleranceAfter) = (CMTime(seconds: 0.5, preferredTimescale: 600), CMTime(seconds: 0.5, preferredTimescale: 600))
        var some: [CGPoint] = []
        for t in at {
            guard !Task.isCancelled, let i = try? await g.image(at: CMTime(seconds: t, preferredTimescale: 600)).image else { continue }
            let r = VNDetectFaceRectanglesRequest()
            try? VNImageRequestHandler(cgImage: i).perform([r])
            if let f = r.results?.filter({ $0.confidence > 0.5 }).max(by: { $0.boundingBox.width < $1.boundingBox.width }) { some.append(CGPoint(x: f.boundingBox.midX, y: 1 - f.boundingBox.midY)) }
        }
        return middle(some)
    }
    /// The system takes seconds to get ready for the first look, so that begins while the person is still choosing.
    nonisolated static func warm() {
        Task.detached(priority: .utility) { try? VNImageRequestHandler(ciImage: CIImage(color: .gray).cropped(to: CGRect(x: 0, y: 0, width: 64, height: 64))).perform([VNDetectFaceRectanglesRequest()]) }
    }
    nonisolated static func middle(_ p: [CGPoint]) -> CGPoint? {
        guard !p.isEmpty else { return nil }
        let xs: [CGFloat] = p.map(\.x).sorted(), ys: [CGFloat] = p.map(\.y).sorted(), k = p.count / 2
        return CGPoint(x: xs[k], y: ys[k])
    }
    /// A few moments of a stretch, one is enough for a very short one.
    nonisolated static func moments(_ from: Double, _ to: Double) -> [Double] {
        let long: Double = to - from
        var n = 5
        if long < 0.6 { n = 1 } else if long < 2 { n = 3 }
        // (in small steps, here and below: the older compiler of the build machine gives up on long sums)
        let step: Double = long / Double(n)
        return (0..<n).map { (k: Int) -> Double in
            let at: Double = Double(k) + 0.5
            return from + step * at
        }
    }

    /// A clip nobody has moved yet, filling a narrower picture with the face in the middle.
    static func centered(_ c: Clip, canvas: Double) async -> Clip {
        guard c.transform.isIdentity, c.keyframes.isEmpty, let a = c.aspect, a > canvas * 1.05 else { return c }
        return Refit(from: a, to: canvas).clip(c, face: await spot(Paths.mediaURL(c.mediaFile), moments(c.inPoint, c.outPoint)))
    }
}

/// From one shape of the video to another.
struct Refit {
    /// The shapes, width / height.
    let from: Double, to: Double

    /// Whether a picture of this size covers the whole video, or is as big as fits into it: the main picture, not a small
    /// one in a corner.
    private static func isMain(_ size: CGSize, _ t: ClipTransform) -> Bool {
        let w: Double = Double(size.width) * t.scale, h: Double = Double(size.height) * t.scale
        if w >= 0.97, h >= 0.97 { return true }
        return max(w, h) >= 0.97 && abs(t.x) < 0.02 && abs(t.y) < 0.02
    }

    func clip(_ c: Clip, face: CGPoint?) -> Clip {
        guard !c.isGap else { return c }
        let was = c.baseFraction(canvasAspect: from), first = c.keyframes.first?.look.transform ?? c.transform
        guard Self.isMain(was, first) else { return c.keepingIn(self) }
        var n = c
        n.fill = true
        let now = n.baseFraction(canvasAspect: to)
        // (a picture that filled the video zoomed in stays as close)
        func fit(_ t: ClipTransform, _ face: CGPoint?) -> ClipTransform {
            var x = t
            x.scale = max(1, t.scale)
            let w0: Double = max(Double(was.width) * t.scale, 0.01), h0: Double = max(Double(was.height) * t.scale, 0.01)
            let w: Double = Double(now.width) * x.scale, h: Double = Double(now.height) * x.scale
            // what is in the middle stays there, or the face comes there (a little above the middle of the height)
            x.x = t.x * (w / w0)
            x.y = t.y * (h / h0)
            if let face {
                let left: Double = 0.5 - Double(face.x), up: Double = 0.5 - Double(face.y)
                if w > 1.01 { x.x = left * w }
                if h > 1.01 { x.y = up * h - 0.08 }
            }
            if abs(t.rotation) < 0.001, !t.hasExtras {
                let across: Double = max(0, (w - 1) / 2), down: Double = max(0, (h - 1) / 2)
                x.x = min(max(x.x, -across), across)
                x.y = min(max(x.y, -down), down)
            }
            return x
        }
        n.transform = fit(c.transform, face)
        // (a move the person made between keyframes stays a move, only over the other shape)
        for k in n.keyframes.indices { n.keyframes[k].look.transform = fit(c.keyframes[k].look.transform, nil) }
        return n
    }

    /// Pictures and videos over the video that aren't clips.
    func layer(_ o: Overlay) -> Overlay {
        var n = o
        let was = o.baseFraction(canvasAspect: from), now = o.baseFraction(canvasAspect: to)
        let w0: Double = Double(was.width) * o.transform.scale, h0: Double = Double(was.height) * o.transform.scale
        let w: Double = Double(now.width), h: Double = Double(now.height), covers = w0 >= 0.97 && h0 >= 0.97
        func fit(_ t: ClipTransform) -> ClipTransform {
            var x = t
            if covers { x.scale = max(t.scale, max(1 / w, 1 / h)) }
            return x.inside(w * x.scale, h * x.scale)
        }
        n.transform = fit(o.transform)
        for k in n.keys.indices { n.keys[k].transform = fit(o.keys[k].transform) }
        return n
    }
}

private extension Clip {
    /// A small picture in a corner stays small and in the corner.
    func keepingIn(_ r: Refit) -> Clip {
        var n = self
        let b = baseFraction(canvasAspect: r.to)
        let w: Double = Double(b.width), h: Double = Double(b.height)
        func fit(_ t: ClipTransform) -> ClipTransform { t.inside(w * t.scale, h * t.scale) }
        n.transform = fit(transform)
        for k in n.keyframes.indices { n.keyframes[k].look.transform = fit(keyframes[k].look.transform) }
        return n
    }
}

private extension ClipTransform {
    /// Moved so all of it is in the picture, when there is room for all of it.
    func inside(_ w: Double, _ h: Double, margin: Double = 0) -> ClipTransform {
        var t = self
        func side(_ v: Double, _ s: Double) -> Double {
            let half: Double = (1 - s) / 2, room: Double = max(0, half - margin)
            return min(max(v, -room), room)
        }
        if w < 1 { t.x = side(x, w) }
        if h < 1 { t.y = side(y, h) }
        return t
    }
}

extension Project {
    /// Everything on it has an id of its own from now on, so a copy is no other timeline's thing. Ids are written in many
    /// places (stacks, the mix, switches of tracks), so they are changed in what the project would be saved as.
    func renewed() -> Project {
        guard timelines == nil, let d = try? ProjectCoder.encode(self), let text = String(data: d, encoding: .utf8) else { return self }
        let one = "\"[0-9A-Fa-f]{8}(?:-[0-9A-Fa-f]{4}){3}-[0-9A-Fa-f]{12}\""
        guard let ids = try? NSRegularExpression(pattern: "\"id\":(" + one + ")"), let any = try? NSRegularExpression(pattern: one) else { return self }
        let t = text as NSString, all = NSRange(location: 0, length: t.length)
        var new: [String: String] = [:]
        for m in ids.matches(in: text, range: all) { new[t.substring(with: m.range(at: 1))] = "\"" + UUID().uuidString + "\"" }
        var out = "", at = 0
        for m in any.matches(in: text, range: all) {
            guard let n = new[t.substring(with: m.range)] else { continue }
            out += t.substring(with: NSRange(location: at, length: m.range.location - at)) + n
            at = m.range.location + m.range.length
        }
        out += t.substring(from: at)
        guard var p = try? ProjectCoder.decode(Project.self, from: Data(out.utf8)) else { return self }
        p.id = id
        return p
    }

    /// Only this part of the timeline, from every track. What was locked is a copy here, so it is cut like the rest.
    func part(_ r: ClosedRange<Double>) throws -> Project {
        var q = self
        let shut = q.tracks?.locked
        q.tracks?.locked = []
        try q.edit(settled: true) { p in
            if p.isRigged { p.leaveRig(only: r); p.flattenRig(); return }
            let layers: Double = p.overlays.map(\.end).max() ?? 0, sounds: Double = p.audio.map(\.end).max() ?? 0
            let end: Double = max(p.duration, max(layers, sounds)) + 1
            // (the end first, so the start still lies where it was)
            var out: [ClosedRange<Double>] = [r.upperBound...max(end, r.upperBound)]
            if r.lowerBound > Self.gapMin { out.append(0...r.lowerBound) }
            for x in out {
                let was = p
                p.takeOut(x, close: true)
                p.captionTracks = p.captions(p.captionTracks, since: was)
            }
            if let first = p.clips.first, first.cut != nil { p.clips[0].cut = nil }
        }
        if let shut { q.tracks?.locked = shut }
        // (a short piece is no podcast any more)
        q.rig = nil
        q.exportRange = nil
        return q
    }

    /// In another shape: the picture fills it with whoever is there in it, captions and texts stay inside.
    /// `spoken`: what is known about the footage already. `how`: how far it is, 0 to 1.
    @MainActor
    func reshaped(_ c: Canvas, spoken: [Spoken], how: (Double) -> Void = { _ in }) async throws -> Project {
        let was = canvas.aspect, to = c.aspect
        guard abs(was - to) > 0.005 else { return self }
        let some = footage.map(\.clip).filter { (c: Clip) -> Bool in
            guard !c.isGap, c.keyframes.isEmpty, let a = c.aspect else { return false }
            return abs(a - to) > 0.02 * to
        }
        let faces = try await Self.faces(in: some, spoken: spoken, how: how)
        try Task.checkCancellation()
        let r = Refit(from: was, to: to)
        var q = self
        for k in q.clips.indices { q.clips[k] = r.clip(q.clips[k], face: faces[q.clips[k].id]) }
        for k in q.overlays.indices {
            let o = q.overlays[k]
            if case .text = o.kind { continue }
            if o.isAdjustment { continue }
            if let c = o.asClip(canvas: was) {
                var n = Overlay.of(r.clip(c, face: faces[o.id]), at: o.start, canvas: to, was: o)
                (n.start, n.duration, n.disabled) = (o.start, o.duration, o.disabled)
                q.overlays[k] = n
            } else { q.overlays[k] = r.layer(o) }
        }
        // (the names of people have a rule of their own, see `LowerThird`)
        try q.apply(.canvas(c))
        q.keepTextsInside()
        q.keepCaptionsShort()
        return q
    }

    /// Who is where in these clips, by the clip.
    @MainActor
    private static func faces(in clips: [Clip], spoken: [Spoken], how: (Double) -> Void) async throws -> [UUID: CGPoint] {
        /// Clips that are looked at together: these moments of this file say where somebody is in all of them.
        struct Look { var clips: [UUID], media: String, at: [Double] }
        var spots: [String: [UUID: CGPoint]] = [:], looks: [Look] = []
        for (media, some) in Dictionary(grouping: clips, by: \.mediaFile).sorted(by: { $0.key < $1.key }) {
            let s = spoken.first { $0.media == media }
            var blind: [Clip] = []
            for c in some {
                guard c.reversed == nil, let s, let f = Footage.known(s), f.unseen != true, f.moments.contains(where: { $0.who != nil }) else { blind.append(c); continue }
                let a: Double = c.inPoint - 0.15, b: Double = c.outPoint + 0.15
                let here = f.moments.filter { $0.at >= a && $0.at <= b }
                let who = here.compactMap { (m: FootageFile.Moment) -> CGPoint? in
                    guard let big = m.who?.max(by: { $0.size < $1.size }) else { return nil }
                    return CGPoint(x: big.x, y: big.y)
                }
                // (someone passing by isn't who the clip is about)
                if who.count * 4 >= here.count, var p = Face.middle(who) {
                    if let x = f.speaker(c.inPoint, c.outPoint) { p.x = x }
                    spots[media, default: [:]][c.id] = p
                }
            }
            if blind.count > 6 {
                // many pieces of one shot: a look at some of them is enough
                var at: [Double] = []
                for k in stride(from: 0, to: blind.count, by: blind.count / 6) { at.append((blind[k].inPoint + blind[k].outPoint) / 2) }
                looks.append(Look(clips: blind.map(\.id), media: media, at: at))
            } else { for c in blind { looks.append(Look(clips: [c.id], media: media, at: Face.moments(c.inPoint, c.outPoint))) } }
        }
        // (a few files at a time)
        try await withThrowingTaskGroup(of: (Look, CGPoint?).self) { g in
            var rest = looks.makeIterator(), done = 0
            func next() { if let l = rest.next() { g.addTask { (l, await Face.spot(Paths.mediaURL(l.media), l.at)) } } }
            for _ in 0..<6 { next() }
            for try await (l, p) in g {
                try Task.checkCancellation()
                if let p { for id in l.clips { spots[l.media, default: [:]][id] = p } }
                done += 1
                how(Double(done) / Double(looks.count))
                next()
            }
        }
        var out: [UUID: CGPoint] = [:]
        for (_, some) in spots {
            // somebody who sits still: the picture must not jump a little at every cut
            let xs: [CGFloat] = some.values.map(\.x)
            guard let low = xs.min(), let high = xs.max() else { continue }
            let still: CGPoint? = high - low < 0.15 ? Face.middle(Array(some.values)) : nil
            for (id, p) in some { out[id] = CGPoint(x: still?.x ?? p.x, y: p.y) }
        }
        return out
    }

    /// Texts that would run out of the picture come back into it, smaller when there isn't room.
    private mutating func keepTextsInside() {
        let full = canvas.size(shortSide: 360), ctx = CIContext(options: [.cacheIntermediates: false])
        for k in overlays.indices where overlays[k].tag == nil {
            guard case let .text(t) = overlays[k].kind, let img = CaptionRenderer.shared.textImage(t, style: overlays[k].style, canvas: full), let box = Review.drawn(img, around: full, ctx) else { continue }
            let w: Double = max(0.01, Double(box.width / full.width)), h: Double = max(0.01, Double(box.height / full.height)), most = min(0.94 / w, 0.94 / h)
            func fit(_ t: ClipTransform) -> ClipTransform {
                var x = t
                x.scale = min(t.scale, most)
                return x.inside(w * x.scale, h * x.scale, margin: 0.03)
            }
            overlays[k].transform = fit(overlays[k].transform)
            for i in overlays[k].keys.indices { overlays[k].keys[i].transform = fit(overlays[k].keys[i].transform) }
        }
    }

    /// Long lines made for a wide picture would shrink in a tall one: they are cut into shorter ones, and stand above the
    /// buttons of the apps it is made for.
    private mutating func keepCaptionsShort() {
        guard canvas.aspect < 0.9 else { return }
        for k in captionTracks.indices {
            var s = captionTracks[k].style
            if canvas.aspect < 0.7 { s.y = min(s.y, 0.76) }
            let short = s.stacked != true && s.maxChars > CaptionPrefs.shortChars
            if short { (s.maxChars, s.lines) = (CaptionPrefs.shortChars, 1) }
            captionTracks[k].style = s
            guard short else { continue }
            if captionTracks[k].words.isEmpty {
                for i in captionTracks[k].cues.indices {
                    let t = captionTracks[k].cues[i].text.replacingOccurrences(of: "\n", with: " ")
                    captionTracks[k].cues[i].text = CaptionCutter.wrap(t, maxChars: s.maxChars, lines: 3)
                }
            } else { captionTracks[k].recut() }
        }
    }
}

/// How a new timeline is made. It is made aside and only then put into the project: finding faces takes a while and the
/// person goes on editing.
@MainActor
enum NewTimeline {
    /// A copy of a timeline (`doc` holds it), all of it or a part, in this shape or another.
    static func copy(of doc: ProjectDoc, part r: ClosedRange<Double>? = nil, shape: Canvas? = nil, name: String? = nil, how: (Double) -> Void = { _ in }) async throws -> OtherTimeline {
        var p = doc.project.alone
        if let r {
            guard p.marked(r) != nil else { throw EditError(L("There is nothing in the marked part.", "V označeném úseku nic není.")) }
            p = try p.part(r)
            guard p.duration > 0.05 else { throw EditError(L("There is nothing in the marked part.", "V označeném úseku nic není.")) }
        }
        p = p.renewed()
        if let shape { p = try await p.reshaped(shape, spoken: doc.spoken, how: how) }
        return OtherTimeline(tab: tab(p, doc.project, name, short: r != nil), video: p)
    }
    static func empty(in doc: ProjectDoc, shape: Canvas? = nil, name: String? = nil) -> OtherTimeline {
        var p = Project(name: "")
        p.canvas = shape ?? doc.project.canvas
        p.videoSize = doc.project.videoSize
        return OtherTimeline(tab: tab(p, doc.project, name, short: false), video: p)
    }
    private static func tab(_ p: Project, _ among: Project, _ name: String?, short: Bool) -> TimelineTab {
        let own = name?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        // (a part of a video standing is a short, and stays one also in another shape)
        let kind = short ? (p.canvas.aspect < 1.02 ? "Short" : L("Part", "Úsek")) : nil
        return TimelineTab(id: UUID(), name: among.freeName(own.isEmpty ? kind ?? Project.shapeName(p.canvas) : own), named: !own.isEmpty || kind != nil)
    }
}
