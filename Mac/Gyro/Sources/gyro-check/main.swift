import Foundation
import SonyMotion

let args = Array(CommandLine.arguments.dropFirst())
switch args.first {
case "tags":
    try Peek.tags(URL(fileURLWithPath: args[1]), frame: args.count > 2 ? Int(args[2])! : 0)
case "clocks":
    for f in args.dropFirst() { try Peek.clocks(URL(fileURLWithPath: f), frames: 6) }
case "kind":
    try Kind.run(args.dropFirst().map { URL(fileURLWithPath: $0) })
case "scan":
    Scan.run(args.dropFirst().map { URL(fileURLWithPath: $0) })
case "track":
    // gyro-check track OUTFOLDER FILES: slow part, kept on disk outside the project
    for path in args.dropFirst(2) {
        let url = URL(fileURLWithPath: path), start = Date()
        let result = try await Tracker.run(url)
        try Tracker.save(result.pairs, to: URL(fileURLWithPath: args[1]).appendingPathComponent(url.deletingPathExtension().lastPathComponent + ".flow"))
        let n = result.pairs.map(\.count).sorted()
        print(url.lastPathComponent, "pairs", n.count, "points median", n.isEmpty ? 0 : n[n.count / 2], "min", n.first ?? 0, String(format: "%.1f s", Date().timeIntervalSince(start)))
    }
case "regress", "judge":
    // gyro-check regress FLOWFOLDER FILES [f=MM]
    let focal = args.last!.hasPrefix("f=") ? Double(args.last!.dropFirst(2)) : nil
    for path in args.dropFirst(2) where !path.hasPrefix("f=") {
        let url = URL(fileURLWithPath: path)
        let flow = URL(fileURLWithPath: args[1]).appendingPathComponent(url.deletingPathExtension().lastPathComponent + ".flow")
        if args[0] == "judge" { Judge.run(try SonyMotion(url: url), try Tracker.load(flow), focal: focal) }
        else { Regress.run(try SonyMotion(url: url), try Tracker.load(flow), focal: focal) }
    }
case "fit":
    // what the picture says about the focal length, the delay and the gyro's zero, reading speed as written
    let focal = args.last!.hasPrefix("f=") ? Double(args.last!.dropFirst(2)) : nil
    for path in args.dropFirst(2) where !path.hasPrefix("f=") {
        let url = URL(fileURLWithPath: path), m = try SonyMotion(url: url)
        let pairs = try Tracker.load(URL(fileURLWithPath: args[1]).appendingPathComponent(url.deletingPathExtension().lastPathComponent + ".flow"))
        var o = CameraPath.Options(); o.focal = focal
        let best = Judge.settle(m, pairs, o)
        let f = m.frames[m.frames.count / 2]
        var text = ""
        if let lens = f.lens, let mm = f.focal {
            let half = f.sensor * f.pitch / 2
            func k(_ r: Double) -> Double { r / tan(CameraPath.angle(lens, r)) / mm }
            text = String(format: "written %.1f mm, table: middle x%.3f side x%.3f top x%.3f corner x%.3f", mm, k(lens.reach / 10), k(half.x), k(half.y), k((half * half).sum().squareRoot()))
        }
        print(url.lastPathComponent, String(format: "fit focal x%.3f delay %.2f ms exp %.1f bias %.2f %.2f %.2f cost %.3f |", best.focalScale, best.delay * 1000, f.exposure * 1000, best.bias.x * 180 / .pi, best.bias.y * 180 / .pi, best.bias.z * 180 / .pi, Judge.cost(CameraPath(m, best), pairs, every: max(1, pairs.count / 120))), text)
    }
case "verdict":
    // gyro-check verdict FLOWFOLDER JSONFOLDER|- f=MM FILES: the table of the test, and the data for the other engine
    let focal = Double(args[3].dropFirst(2))
    print("clip fps mode lens focal kept | shake px: picture, gyro only, gyro + sensor | fast px: picture, gyro only, gyro + sensor | without roll | gyro zero deg/s")
    for path in args.dropFirst(4) {
        let url = URL(fileURLWithPath: path), m = try SonyMotion(url: url), name = url.deletingPathExtension().lastPathComponent
        let pairs = try Tracker.load(URL(fileURLWithPath: args[1]).appendingPathComponent(name + ".flow"))
        let v = Judge.verdict(m, pairs, focal: focal), f = m.frames[0]
        print(name, String(format: "%.2f %@ %@ %.0f %.0f%% | %6.1f %6.1f %6.1f = %3.0f%% %3.0f%% | %6.2f %6.2f %6.2f = %3.0f%% %3.0f%% | %.1f | %.2f %.2f %.2f",
                           m.fps, Export.mode(f), f.lensShiftMissing ? "silent" : "ok", f.focal ?? focal!, v.kept * 100,
                           v.raw.all, v.gyro.all, v.all.all, 100 * v.gyro.all / v.raw.all, 100 * v.all.all / v.raw.all,
                           v.raw.fast, v.gyro.fast, v.all.fast, 100 * v.gyro.fast / v.raw.fast, 100 * v.all.fast / v.raw.fast,
                           v.noRoll.all, v.bias.x * 180 / .pi, v.bias.y * 180 / .pi, v.bias.z * 180 / .pi))
        if args[2] != "-" {
            let coder = JSONEncoder()
            coder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
            try coder.encode(Export.clip(m, Judge.asWritten(m, pairs, focal: focal))).write(to: URL(fileURLWithPath: args[2]).appendingPathComponent(name + ".json"))
        }
    }
case "render":
    // gyro-check render FLOWFOLDER FILE OUT start= length= smooth= zoom= f= title=
    let url = URL(fileURLWithPath: args[2]), m = try SonyMotion(url: url)
    var s = Render.Settings(), focal = 9.2
    for word in args.dropFirst(4) {
        let part = word.split(separator: "=", maxSplits: 1).map(String.init)
        switch part[0] {
        case "start": s.start = Double(part[1])!
        case "length": s.length = Double(part[1])!
        case "smooth": s.smooth = Double(part[1])!
        case "zoom": s.maxZoom = Double(part[1])!
        case "f": focal = Double(part[1])!
        case "title": s.title = part[1]
        default: break
        }
    }
    let pairs = try Tracker.load(URL(fileURLWithPath: args[1]).appendingPathComponent(url.deletingPathExtension().lastPathComponent + ".flow"))
    let plan = try await Render.run(m, Judge.asWritten(m, pairs, focal: focal), source: url, out: URL(fileURLWithPath: args[3]), s)
    print(m.file, String(format: "zoom %.2f, smoothing kept %.0f %%", plan.zoom, plan.kept * 100))
case "planned":
    // the same shake without drawing: tracked points sent through the plan
    for path in args.dropFirst(2) where !path.hasPrefix("zoom=") {
        let url = URL(fileURLWithPath: path), m = try SonyMotion(url: url)
        let pairs = try Tracker.load(URL(fileURLWithPath: args[1]).appendingPathComponent(url.deletingPathExtension().lastPathComponent + ".flow"))
        let camera = CameraPath(m, Judge.asWritten(m, pairs, focal: 9.2))
        var s = Render.Settings(); s.maxZoom = args.last!.hasPrefix("zoom=") ? Double(args.last!.dropFirst(5))! : 1.3
        let plan = Render.plan(camera, s), size = SIMD2(Double(m.width), Double(m.height))
        func send(_ p: SIMD2<Float>, _ n: Int) -> SIMD2<Float> {
            let q = SIMD2(Double(p.x), Double(p.y))
            let d = plan.turns[n].inverse.act(camera.orientation(camera.time(frame: n, row: q.y)).act(camera.ray(q, frame: n)))
            let f = camera.focal(n) / m.frames[n].pitch.x * m.scale(m.frames[n]).x
            return SIMD2(Float(d.x / d.z * f + size.x / 2 - 0.5), Float(d.y / d.z * f + size.y / 2 - 0.5))
        }
        let after = pairs.enumerated().map { n, pair in pair.map { Match(from: send($0.from, n), to: send($0.to, n + 1)) } }
        let a = Judge.shake(pairs.map { Regress.whole($0, center: size / 2) }, fps: m.fps, size: size), b = Judge.shake(after.map { Regress.whole($0, center: size / 2) }, fps: m.fps, size: size)
        print(m.file, String(format: "4K px: %.1f -> %.1f, fast %.2f -> %.2f, zoom %.2f kept %.2f", a.all, b.all, a.fast, b.fast, plan.zoom, plan.kept))
        // second by second
        let one = Int(m.fps)
        for list in [pairs, after] {
            let whole = list.map { Regress.whole($0, center: size / 2) }
            print("    ", stride(from: 0, to: whole.count - one / 2, by: one).map { String(format: "%5.1f", Judge.shake(Array(whole[$0..<min(whole.count, $0 + one)]), fps: m.fps, size: size).fast) }.joined(separator: " "))
        }
    }
case "sides":
    // shake of both halves of a finished comparison, measured from the finished picture itself
    for path in args.dropFirst() {
        let r = try await Tracker.run(URL(fileURLWithPath: path)), half = Float(r.size.x / 2), size = SIMD2(r.size.x / 2, r.size.y)
        let fps = try await Sheet.fps(URL(fileURLWithPath: path))
        let sides = [false, true].map { right in
            Judge.shake(r.pairs.map { pair in
                Regress.whole(pair.filter { ($0.from.x > half + 4) == right && ($0.from.y < 640 || $0.from.x > (right ? half + 330 : 330)) }.map { right ? Match(from: $0.from - SIMD2(half, 0), to: $0.to - SIMD2(half, 0)) : $0 }, center: size / 2)
            }, fps: fps, size: size)
        }
        print(URL(fileURLWithPath: path).lastPathComponent, String(format: "720p px: shake %.2f -> %.2f (%.0f %%), fast %.2f -> %.2f (%.0f %%), unusable %d %d of %d", sides[0].all, sides[1].all, 100 * sides[1].all / sides[0].all,
              sides[0].fast, sides[1].fast, 100 * sides[1].fast / sides[0].fast, sides[0].bad, sides[1].bad, r.pairs.count))
    }
case "strip":
    // gyro-check strip VIDEO OUT.jpg COUNT
    try await Sheet.strip(URL(fileURLWithPath: args[1]), to: URL(fileURLWithPath: args[2]), count: Int(args[3])!)
case "sheet":
    try await Sheet.run(args.dropFirst(2).map { URL(fileURLWithPath: $0) }, to: URL(fileURLWithPath: args[1]))
default:
    print("""
    gyro-check: what a Sony file knows about the movement of the camera, and how well it fits the picture

    tags FILE [frame]                  all tags of one metadata packet
    clocks FILES                       clocks of the first frames
    kind FILES                         which stabilization was on and whether its movement is recorded
    scan FILES                         table of the material: length, focal length, shutter, movement
    track FOLDER FILES                 movement of points in the picture, saved to FOLDER (slow)
    regress | judge | fit FOLDER FILES [f=MM]      gyro against the tracked picture
    verdict FOLDER JSON|- f=MM FILES   the table of the test, with a folder also the data for the other engine
    render FOLDER FILE OUT [start= length= smooth= zoom= f= title=]     original next to the stabilized picture
    planned FOLDER FILES [zoom=]       what the stabilization would do, without drawing
    sides FILES                        shake of both halves of a finished comparison
    strip VIDEO OUT.jpg COUNT, sheet OUT.jpg FILES                      stills to look at

    f=MM is the focal length for a lens that does not talk to the camera.
    """)
}
