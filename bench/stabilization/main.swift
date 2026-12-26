import Foundation
import CoreGraphics
import AVFoundation

// Bombocut stabilizer bench (docs/stabilizace.md).
//   stabbench synth [part of a name]      made-up shots with a known shake
//   stabbench clip FILE --from S --to S   a real clip, measured by itself. --truth FOLDER: against the camera's gyro,
//                                         --far: shake of distant things by the gyro, --readout, --ways: errors against it
//                                         --zooms 0.05,0.1: less and less room for the zoom (--picture: from the picture),
//                                         --blind: from the finished picture, --brief: one line, --cache FOLDER: keeps
//                                         the measured motion for the next run
//   stabbench gyro FILE [--focal MM]      the camera's gyro (Sony) and the picture, both drawn by the app's stabilizer and
//                                         measured again from the finished picture
//   stabbench long FILE [--from S --to S]  time and memory of the gyro's part of the work on a long shot
//   stabbench video FILE OUT --from S --to S   original, before and new next to each other
// Footage and numbers of a client's clips never go to git.

setvbuf(stdout, nil, _IOLBF, 0)
let args = Array(CommandLine.arguments.dropFirst())

func gray(_ p: UnsafePointer<Float>, _ w: Int, _ h: Int) -> CGImage {
    var b = [UInt8](repeating: 0, count: w * h)
    for i in 0..<(w * h) { b[i] = UInt8(min(max(p[i], 0), 255)) }
    let d = CGDataProvider(data: Data(b) as CFData)!
    return CGImage(width: w, height: h, bitsPerComponent: 8, bitsPerPixel: 8, bytesPerRow: w, space: CGColorSpaceCreateDeviceGray(),
                   bitmapInfo: CGBitmapInfo(rawValue: 0), provider: d, decode: nil, shouldInterpolate: false, intent: .defaultIntent)!
}

func half(_ p: UnsafePointer<Float>, _ w: Int, _ h: Int) -> [Float] {
    var o = [Float](repeating: 0, count: (w / 2) * (h / 2))
    for y in 0..<(h / 2) { for x in 0..<(w / 2) {
        o[y * (w / 2) + x] = (p[2 * y * w + 2 * x] + p[2 * y * w + 2 * x + 1] + p[(2 * y + 1) * w + 2 * x] + p[(2 * y + 1) * w + 2 * x + 1]) / 4
    } }
    return o
}

let quick = CommandLine.arguments.contains("--quick")
func synth(_ only: String?, _ list: [SynthShot] = Shots.all) {
    let w = 960, h = 540, A = 960.0 / 540
    let basis = StabBasis(aspect: A)
    for s in list where only == nil || s.name.contains(only!) {
        let n = s.frames
        let paint = Painter(s, w: w, h: h)
        let m = SteadyMeasure(w: w, h: h)
        let buf = UnsafeMutablePointer<Float>.allocate(capacity: w * h)
        var old: [PathSample] = [], acc = PathSample(t: 0, x: 0, y: 0)
        var prev: CGImage?
        var spent = 0.0, spentOld = 0.0
        var oldT = -1.0
        for i in 0..<n {
            paint.draw(i, into: buf)
            var t0 = CFAbsoluteTimeGetCurrent()
            m.add(s.time(i)) { $0.update(from: buf, count: w * h) }
            spent += CFAbsoluteTimeGetCurrent() - t0
            // the old one: half the size, at most 30 a second
            if s.time(i) + 1e-4 >= oldT {
                oldT = s.time(i) + 1.0 / 30
                let g = half(buf, w, h)
                let cg = gray(g, w / 2, h / 2)
                t0 = CFAbsoluteTimeGetCurrent()
                if let p = prev, let q = CameraMotion.estimate(from: p, to: cg) {
                    acc.x -= q.dx / Double(w / 2); acc.y -= q.dy / Double(h / 2); acc.a -= q.angle; acc.z -= q.logScale
                }
                spentOld += CFAbsoluteTimeGetCurrent() - t0
                acc.t = s.time(i)
                old.append(acc)
                prev = cg
            }
        }
        buf.deallocate()
        var t0 = CFAbsoluteTimeGetCurrent()
        let motion = m.finish()
        let (_, moves, _) = motion.frames!
        print("\n== \(s.name): \(n) snimku, klicu \(m.keys), mereni \(String(format: "%.1f ms na snimek (dnesni %.1f)", spent / Double(n) * 1000, spentOld / Double(old.count) * 1000)), cteni \(motion.readout.map { String(format: "%.1f", $0 * 1000) }) ms (skutecne \(-s.readout * 1000)), strihy \(motion.cuts)")

        // how exactly the motion was measured (without the readout, which is in the picture but not in the camera)
        let r = (x: motion.readout[0], y: motion.readout[1])
        let lens = StabMotion.lens(moves, sure: motion.frames!.sure, shots: motion.shots(n), basis: basis)
        let camera = StabBasis(aspect: A, lens: lens)
        let clean = StabMotion.straightened(moves.map { camera.strengths(basis.matrix($0)) }, t: motion.frames!.t, shots: motion.shots(n), basis: camera, readout: r).moves.map { basis.strengths(camera.matrix($0)) }
        var e = 0.0, far = 0.0
        var P = Mat3.identity
        for i in 1..<n {
            let truth = s.view(s.moment(i)).times(s.view(s.moment(i - 1)).inverse)
            let d = basis.strengths(ofMove: basis.move(clean[i]).times(truth.inverse))
            e += pow(d.size, 2)
            P = basis.move(clean[i]).times(P)
            let T = s.view(s.moment(i)).times(s.view(s.moment(0)).inverse)
            far = max(far, basis.strengths(ofMove: P.times(T.inverse)).first(4).size)
        }
        print(String(format: "   chyba mereni %.3f px na snimek, ujeti za cely klip %.2f px (z 1080)", (e / Double(n - 1)).squareRoot() * 1080, far * 1080))
        do {
            func slope(_ x: [Double], _ y: [Double]) -> String {
                let xx = zip(x, x).reduce(0) { $0 + $1.0 * $1.1 }, xy = zip(x, y).reduce(0) { $0 + $1.0 * $1.1 }, yy = zip(y, y).reduce(0) { $0 + $1.0 * $1.1 }
                return String(format: "%.2f (r %.2f)", xy / xx, xy / (xx * yy).squareRoot())
            }
            // the picture's own moves, lines included
            let real = seen(n, A) { i, p in s.seen(s.scene(p, s.moment(i - 1)), s.moment(i)) }
            print("   sila mereno/opravdu:" + (0..<8).map { j in " \(j): " + slope(real.map { $0[j] }, moves.map { $0[j] }) }.joined())
        }
        func follow(_ i: Int, _ p: (x: Double, y: Double)) -> (x: Double, y: Double) { s.seen(s.scene(p, s.moment(i - 1)), s.moment(i)) }
        let dt = 1 / s.fps
        print("   " + row("original", Scorer.score(untouched(n), frames: n, dt: dt, aspect: A, follow: follow)))
        if let b = before(old, aspect: A, n: n, times: (0..<n).map(s.time)) {
            print("   " + row("dnesni", Scorer.score(b, frames: n, dt: dt, aspect: A, follow: follow)))
        }
        if let b = before(old, aspect: A, n: n, times: (0..<n).map(s.time), locked: true) {
            print("   " + row("dnesni Zamknout", Scorer.score(b, frames: n, dt: dt, aspect: A, follow: follow)))
        }
        print(String(format: "   ohnisko odhad %.2f (skutecne %.2f)", 1 / max(lens, 1e-9).squareRoot(), s.focal))
        for (name, set) in sets where !quick || ["auto", "stativ", "perspektiva bez vlneni", "bez perspektivy"].contains(name) {
            t0 = CFAbsoluteTimeGetCurrent()
            guard let c = motion.curve(set) else { print("   \(name): nic"); continue }
            let ms = (CFAbsoluteTimeGetCurrent() - t0) * 1000
            print("   " + row("nova " + name, Scorer.score(after(c), frames: n, dt: dt, aspect: A, follow: follow)) + String(format: "  %.0f ms", ms))
        }
    }
}

var sets: [(String, SteadySettings)] = {
    var out: [(String, SteadySettings)] = [("auto", SteadySettings())]
    var s = SteadySettings(); s.way = .perspective; out.append(("perspektiva", s))
    s.fixWobble = false; out.append(("perspektiva bez vlneni", s)); s.fixWobble = true
    s.way = .flat; out.append(("bez perspektivy", s))
    s.way = .shift; out.append(("jen posun", s))
    s.way = .tripod; out.append(("stativ", s))
    s = SteadySettings(); s.movingZoom = true; out.append(("plynuly zoom", s))
    for c in [0.15, 0.3, 0.5, 0.8, 1.0] { s = SteadySettings(); s.way = .perspective; s.calm = c; out.append(("hladkost \(c)", s)) }
    return out
}()

func option(_ name: String) -> String? {
    guard let i = args.firstIndex(of: "--" + name), i + 1 < args.count else { return nil }
    return args[i + 1]
}
func real() -> (URL, Double, Double) {
    let url = URL(fileURLWithPath: args[1])
    let len = wait { try await AVURLAsset(url: url).load(.duration).seconds }
    return (url, Double(option("from") ?? "") ?? 0, min(Double(option("to") ?? "") ?? len, len))
}

switch args.first {
case "again":
    // a made-up scene with the shake of a real clip: again CLIP --truth DIR
    let g = Truth(URL(fileURLWithPath: option("truth")!).appendingPathComponent(args[1] + ".json"), from: 0)!
    synth(nil, [g.shot(args[1], exposure: Double(option("shutter") ?? "") ?? 0.0156)])
case "synth": synth(args.dropFirst().first { !$0.hasPrefix("--") })
case "clip":
    let (u, a, b) = real()
    let c = kept(u, from: a, to: b, in: option("cache"), fresh: args.contains("--fresh"))
    let truth = option("truth").flatMap { Truth(URL(fileURLWithPath: $0).appendingPathComponent(u.deletingPathExtension().lastPathComponent + ".json"), from: a) }
    if args.contains("--scan") {
        var l: [(String, SteadySettings)] = []
        for z in [0.15, 0.2, 0.25, 0.4] { for q in [0.3, 0.4, 0.5, 0.6] { var s = SteadySettings(); s.way = .perspective; s.calm = q; s.maxZoom = z; l.append(("\(z) \(q)", s)) } }
        scan(c, l); break
    }
    if args.contains("--readout") {
        let (t, m, sure) = c.motion.frames!
        let r = SteadyMeasure.readout(m, sure: sure, t: t, cuts: c.motion.cuts, basis: StabBasis(aspect: c.motion.aspect))
        // what it is worth: the error against the truth without it, with what was found, with the real one
        print(String(format: "%@ found %5.1f ms, really %4.1f", u.deletingPathExtension().lastPathComponent, -(abs(r.x) > 0 ? r.x : r.y) * 1000, (truth?.f.readoutSeconds ?? 0) * 1000)
              + (truth.map { g in String(format: " | missed: without %.2f, found %.2f, the real one %.2f", missed(c, g, (0, 0)), missed(c, g, r), missed(c, g, (0, -g.f.readoutSeconds))) } ?? "")); break
    }
    if args.contains("--ways"), let g = truth {
        for ms in [0, 0.5, 1, 1.5] { print(u.deletingPathExtension().lastPathComponent, String(format: "%4.1f ms", ms * g.f.readoutSeconds * 1000), missedWays(c, g, (0, -ms * g.f.readoutSeconds))) }
        break
    }
    if args.contains("--far"), let g = truth {
        // what the shake of distant things is, by the gyro (near ones move differently when the camera travels)
        let n = c.t.count, A = c.motion.aspect, dt = (c.t[n - 1] - c.t[0]) / Double(n - 1)
        func s(_ r: Result) -> String { let q = Scorer.score(r, frames: n, dt: dt, aspect: A, follow: g.follow); return String(format: "%6.2f/%5.2f", q.shake, q.jerk) }
        var out = u.deletingPathExtension().lastPathComponent + " daleke veci: orig " + s(untouched(n)) + " | dnes " + (before(c.old, aspect: A, n: n, times: c.t).map(s) ?? "")
        for (name, set) in sets where ["auto", "bez perspektivy"].contains(name) { if let k = c.motion.curve(set) { out += " | \(name) " + s(after(k)) } }
        print(out); break
    }
    if args.contains("--blind") {
        var l = [untouched(c.t.count)]
        if let b = before(c.old, aspect: c.motion.aspect, n: c.t.count, times: c.t) { l.append(b) }
        for (name, set) in sets where (option("sets") ?? "auto,bez perspektivy").components(separatedBy: ",").contains(name) {
            if let k = c.motion.curve(set) { l.append(after(k, name: "nova " + name)) }
        }
        blind(c, l); break
    }
    if let z = option("zooms") {
        // the same clip with less and less room: what is left, and the worst half a second of it
        rooms(c, z.components(separatedBy: ",").compactMap(Double.init), blindly: args.contains("--picture")); break
    }
    if args.contains("--brief") { brief(c, sets.filter { ["auto", "bez perspektivy", "stativ"].contains($0.0) }, truth: truth); break }
    if args.contains("--lines"), let g = truth { readoutCheck(c, g); break }
    if args.contains("--frames"), let g = truth { frames(c, g); break }
    report(c, sets.filter { !quick || ["auto", "bez perspektivy", "stativ"].contains($0.0) }, truth: truth)
case "long":
    long(URL(fileURLWithPath: args[1]), from: Double(option("from") ?? "") ?? 0, to: Double(option("to") ?? "") ?? 1e6)
case "gyro":
    let (u, a, b) = real()
    var c = kept(u, from: a, to: b, in: option("cache"), fresh: args.contains("--fresh"), oldToo: false)
    let picture = c.motion!
    guard let (_, g) = gyro(c, focal: option("focal").flatMap(Double.init), sets: sets) else { break }
    if args.contains("--fit") { break }
    if args.contains("--moments") { moments(c, g); break }
    let some = sets.filter { (option("sets") ?? "auto").components(separatedBy: ",").contains($0.0) }
    if args.contains("--rulers") { rulers(c, g, some); break }
    if let out = option("film"), let r = picture.rescued(by: g) {
        // original, by the picture, by the gyro, the better of them
        let x = SteadySettings(), part = (Double(option("start") ?? "") ?? 0)...(Double(option("stop") ?? "") ?? .infinity)
        film(c, to: URL(fileURLWithPath: out), log: args.contains("--log"), label: "", sets: [("Podle obrazu", x), ("Podle gyra", x), ("Automaticky", x)], by: [picture, g, r.motion], span: part)
        break
    }
    if let dir = option("flow") {
        var l = [untouched(c.t.count)]
        for (name, set) in some {
            if let k = picture.curve(set) { l.append(after(k, name: "obraz " + name)) }
            if let k = g.curve(set) { l.append(after(k, name: "gyro " + name)) }
            if let r = picture.rescued(by: g), let k = r.motion.curve(set) { l.append(after(k, name: "spolu " + name)) }
        }
        flows(c, URL(fileURLWithPath: dir).appendingPathComponent(u.deletingPathExtension().lastPathComponent + ".flow"), l)
        break
    }
    var l = [untouched(c.t.count)]
    for (name, set) in sets where (option("sets") ?? "auto").components(separatedBy: ",").contains(name) {
        if let k = picture.curve(set) { l.append(after(k, name: "obraz " + name + " " + k.way.rawValue)) }
        if let k = g.curve(set) { l.append(after(k, name: "gyro " + name + " " + k.way.rawValue)) }
        if args.contains("--both"), let r = picture.rescued(by: g), let k = r.motion.curve(set) { l.append(after(k, name: "spolu " + name + " \(r.lost.count)")) }
        if args.contains("--without") { var h = g; h.within = nil; if let k = h.curve(set) { l.append(after(k, name: "gyro bez radku " + name)) } }
    }
    c.motion = picture
    blind(c, l)
case "video":
    let (u, a, b) = real()
    let c = kept(u, from: a, to: b, in: option("cache"), fresh: args.contains("--fresh"))
    var last = SteadySettings()
    let wide = args.contains("--wide")
    if wide { last.maxZoom = 0.5 } else { last.way = .tripod }
    film(c, to: URL(fileURLWithPath: args[2]), log: args.contains("--log"), label: "", sets: [("Nová", SteadySettings()), (wide ? "Nová, max. zoom 50 %" : "Nová, Stativ", last)])
default: print("synth | clip | video")
}
