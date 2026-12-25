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
case "advice":
    // gyro-check advice [f=MM] FILES
    let focal = args.count > 1 && args[1].hasPrefix("f=") ? Double(args[1].dropFirst(2)) : nil
    Advice.run(args.dropFirst().filter { !$0.hasPrefix("f=") }.map { URL(fileURLWithPath: $0) }, focal: focal)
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
                           m.fps, m.steadyShot.rawValue, f.lensShiftMissing ? "silent" : "ok", f.focal ?? focal!, v.kept * 100,
                           v.raw.all, v.gyro.all, v.all.all, 100 * v.gyro.all / v.raw.all, 100 * v.all.all / v.raw.all,
                           v.raw.fast, v.gyro.fast, v.all.fast, 100 * v.gyro.fast / v.raw.fast, 100 * v.all.fast / v.raw.fast,
                           v.noRoll.all, v.bias.x * 180 / .pi, v.bias.y * 180 / .pi, v.bias.z * 180 / .pi))
        if args[2] != "-" {
            let coder = JSONEncoder()
            coder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
            let camera = CameraPath(m, Judge.asWritten(m, pairs, focal: focal)), clip = Export.clip(m, camera.options)
            try coder.encode(clip).write(to: URL(fileURLWithPath: args[2]).appendingPathComponent(name + ".json"))
            print("      formula against the program: worst", String(format: "%.3f px", Export.miss(clip, camera)))
        }
    }
case "split", "splittest":
    // gyro-check split FLOWFOLDER f=MM [bend=] FILES: what is left, divided into sliding of near things and mistakes of the turning
    let focal = Double(args[2].dropFirst(2))!, bend = args[3].hasPrefix("bend=") ? Double(args[3].dropFirst(5))! : 0
    print("clip fps mode | shake px raw, left, mistake, travel, far quarter | % left, mistake, travel, far | fast px raw, left, mistake, far | % left, mistake, far | across px, near slides (widths/s) | travel, straightness, steps g, shake g")
    for path in args.dropFirst(3) where !path.hasPrefix("bend=") {
        let url = URL(fileURLWithPath: path), m = try SonyMotion(url: url), name = url.deletingPathExtension().lastPathComponent
        let pairs = try Tracker.load(URL(fileURLWithPath: args[1]).appendingPathComponent(name + ".flow"))
        var o = Judge.asWritten(m, pairs, focal: focal); o.bend = bend
        // TURN=0|1 in the environment tries the other idea about Active
        if let t = ProcessInfo.processInfo.environment["TURN"] { o.shiftLooksLikeTurn = t == "1" }
        let camera = CameraPath(m, o)
        func show(_ title: String, _ s: Parallax.Split) {
            print(title, String(format: "%.2f %@ | %6.1f %5.1f %5.1f %5.1f %5.1f | %3.0f %3.0f %3.0f %3.0f | %6.2f %5.2f %5.2f %5.2f | %3.0f %3.0f %3.0f | %.2f %.3f", m.fps, m.steadyShot.rawValue,
                                s.raw.all, s.total.all, s.mistake.all, s.travel.all, s.far.all, 100 * s.total.all / s.raw.all, 100 * s.mistake.all / s.raw.all, 100 * s.travel.all / s.raw.all, 100 * s.far.all / s.raw.all,
                                s.raw.fast, s.total.fast, s.mistake.fast, s.far.fast, 100 * s.total.fast / s.raw.fast, 100 * s.mistake.fast / s.raw.fast, 100 * s.far.fast / s.raw.fast, s.across, s.speed),
                  { let w = s.travelled; return String(format: "| %.2f %.2f %.3f %.3f", w.net, w.net / max(w.sum, 1e-9), Kind.steps(m).steps, Kind.steps(m).rate) }())
        }
        if args[0] == "split" { show(name, Parallax.split(camera, pairs)) } else {
            for (what, speed, wrong) in [("stands, right", 0.0, 0.0), ("walks, right", 0.8, 0.0), ("walks, wrong", 0.8, 0.001), ("stands, wrong", 0.0, 0.001)] {
                let r = Parallax.selfTest(camera, pairs, noise: 0.2, speed: speed, wrong: SIMD3(wrong, wrong, wrong * 0.5))
                show(name + " made up, " + what, r.0)
                print(String(format: "      true mistake %.1f px, fast %.2f px", r.truth.all, r.truth.fast))
            }
        }
    }
case "lens":
    // gyro-check lens FLOWFOLDER FILES: focal length and bending of a lens without its own numbers, all files are the same lens
    let focals = stride(from: 8.6, through: 9.81, by: 0.1).map { $0 }, bends = [-0.06, -0.04, -0.02, -0.01, 0, 0.01, 0.02, 0.04, 0.06]
    var sum = focals.map { _ in bends.map { _ in 0.0 } }, used = 0
    for path in args.dropFirst(2) {
        let url = URL(fileURLWithPath: path), m = try SonyMotion(url: url), name = url.deletingPathExtension().lastPathComponent
        let pairs = try Tracker.load(URL(fileURLWithPath: args[1]).appendingPathComponent(name + ".flow"))
        let r = Parallax.lensCosts(m, pairs, focals: focals, bends: bends)
        guard !r.costs.isEmpty else { print(name, "turns too little"); continue }
        used += 1
        var best = (Double.infinity, 0, 0), straight = (Double.infinity, 0)
        for i in focals.indices { for j in bends.indices {
            sum[i][j] += r.costs[i][j]
            if r.costs[i][j] < best.0 { best = (r.costs[i][j], i, j) }
            if bends[j] == 0, r.costs[i][j] < straight.0 { straight = (r.costs[i][j], i) }
        } }
        print(name, m.steadyShot.rawValue, String(format: "turn %.2f deg/frame | best f %.1f bend %.2f miss %.3f px | straight f %.1f miss %.3f", r.turning * 180 / .pi, focals[best.1], bends[best.2], best.0, focals[straight.1], straight.0))
    }
    print("all together, rows focal, columns bend", bends)
    for i in focals.indices { print(String(format: "%.1f", focals[i]), sum[i].map { String(format: "%.3f", $0 / Double(max(used, 1))) }.joined(separator: " ")) }
case "rings":
    // gyro-check rings FLOWFOLDER f=MM bend=B FILES: is the miss bigger near the edges
    for path in args.dropFirst(4) {
        let url = URL(fileURLWithPath: path), m = try SonyMotion(url: url), name = url.deletingPathExtension().lastPathComponent
        let pairs = try Tracker.load(URL(fileURLWithPath: args[1]).appendingPathComponent(name + ".flow"))
        var o = Judge.asWritten(m, pairs, focal: Double(args[2].dropFirst(2))!); o.bend = Double(args[3].dropFirst(5))!
        print(name, Parallax.rings(CameraPath(m, o), pairs).map { String(format: "%.2f", $0) }.joined(separator: " "))
    }
case "field":
    // gyro-check field FLOWFOLDER f=MM FILES: what is left at every place of the picture when the sensor moves by one pixel, a hidden warp would show here
    for path in args.dropFirst(3) {
        let url = URL(fileURLWithPath: path), m = try SonyMotion(url: url), name = url.deletingPathExtension().lastPathComponent
        let pairs = try Tracker.load(URL(fileURLWithPath: args[1]).appendingPathComponent(name + ".flow"))
        let camera = CameraPath(m, Judge.asWritten(m, pairs, focal: Double(args[2].dropFirst(2))!))
        print(name, m.steadyShot.rawValue)
        Parallax.field(camera, pairs)
    }
case "maps":
    // gyro-check maps FILE PROJECT.json f=MM MAPS: does our idea of what Gyroflow does agree with the maps it saved
    Versus.checkMaps(try SonyMotion(url: URL(fileURLWithPath: args[1])), try Versus.Project.load(URL(fileURLWithPath: args[2])), args.dropFirst(4).map { URL(fileURLWithPath: $0) }, focal: Double(args[3].dropFirst(2)))
case "made":
    // gyro-check made FILE PROJECT.json f=MM MADE.mp4 every=N middle=1.0 [MAP]: does our idea of Gyroflow agree with the picture it made
    do {
        let m = try SonyMotion(url: URL(fileURLWithPath: args[1])), project = try Versus.Project.load(URL(fileURLWithPath: args[2])), focal = Double(args[3].dropFirst(2)), middle = Double(args[6].dropFirst(7))!
        let k = args.count > 7 ? Versus.lens(m, Versus.theirs(m, project, focal: focal, lens: SIMD3()), Versus.read(m, [URL(fileURLWithPath: args[7])])) : SIMD3()
        try await Versus.checkRender(m, project, Versus.theirs(m, project, focal: focal, lens: k, middle: middle), middle: middle, source: URL(fileURLWithPath: args[1]), made: URL(fileURLWithPath: args[4]), every: Int(args[5].dropFirst(6))!)
    }
case "finish":
    // gyro-check finish FILE FLOW PROJECT.json f=MM middle=1.0 OUT.mp4: our finished video with the calm camera and the crop of Gyroflow
    do {
        let url = URL(fileURLWithPath: args[1]), m = try SonyMotion(url: url), pairs = try Tracker.load(URL(fileURLWithPath: args[2])), project = try Versus.Project.load(URL(fileURLWithPath: args[3]))
        let path = CameraPath(m, Judge.asWritten(m, pairs, focal: Double(args[4].dropFirst(2))))
        try await Versus.finish(Versus.Calm(path, project, middle: Double(args[5].dropFirst(7))!), source: url, out: URL(fileURLWithPath: args[6]))
    }
case "finished":
    // gyro-check finished FILE FLOW PROJECT.json f=MM middle=1.0 OURS.mp4 GYROFLOW.mp4 [MORE.mp4]: what is wrong in the finished videos
    do {
        let m = try SonyMotion(url: URL(fileURLWithPath: args[1])), pairs = try Tracker.load(URL(fileURLWithPath: args[2])), project = try Versus.Project.load(URL(fileURLWithPath: args[3]))
        let focal = Double(args[4].dropFirst(2)), middle = Double(args[5].dropFirst(7))!
        let ours = Versus.Calm(CameraPath(m, Judge.asWritten(m, pairs, focal: focal)), project, middle: middle)
        let theirs = Versus.Calm(Versus.theirs(m, project, focal: focal, lens: SIMD3(), middle: middle), project, middle: middle)
        let zooms = m.frames.indices.map { ours.zoom($0) }
        print(m.file, String(format: "crop: enlarged %.2f to %.2f times, usually %.2f", zooms.min()!, zooms.max()!, Regress.median(zooms)))
        let files = args.dropFirst(6).map { URL(fileURLWithPath: $0) }, both = try await Versus.follow(files)
        let all = files.enumerated().map { i, url in (url.deletingPathExtension().lastPathComponent, i == 0 ? ours : theirs, both.pairs[i]) }
        // the same moment in the first two videos, put on each other as a whole: what stays different is the shape of the picture, how the difference changes is the movement
        let center = SIMD2(Double(Versus.Frames.w), Double(Versus.Frames.h)) / 2 - 0.5, apart = both.apart.map { Regress.whole($0, center: center) }
        if apart.contains(where: { $0 != nil }) {
            var step: [Double] = []
            for (a, b) in zip(apart, apart.dropFirst()) { if let a, let b { let d = b.move - a.move; step.append((d * d).sum().squareRoot() * 2) } }
            print(m.file, String(format: "the two videos against each other: from frame to frame %.2f px typically, %.2f px at most in 95 %% of frames", Regress.median(step), step.sorted()[step.count * 95 / 100]))
        }
        let seen = all.map { Versus.judge($0.1, $0.2).seen }, count = seen.map(\.count).min()!
        let good = (0..<count).map { n in seen.allSatisfy { $0[n] } }
        for a in all {
            let r = Versus.judge(a.1, Array(a.2.prefix(count)), good: good)
            print(m.file, "|", a.0, String(format: "| all %.2f | fast %.2f | inside %.3f | rows %.3f | edges %.3f | frames %d", r.shake.all, r.shake.fast, r.inside, r.rows, r.edges, good.filter { $0 }.count))
        }
    }
case "together":
    // gyro-check together fps= start= length= rate=MBIT OUT.mp4 TITLE FILE [TITLE FILE ...]: finished videos next to each other
    do {
        func number(_ i: Int) -> Double { Double(args[i].split(separator: "=")[1])! }
        let files = stride(from: 6, to: args.count - 1, by: 2).map { (args[$0], URL(fileURLWithPath: args[$0 + 1])) }
        try await Versus.together(files, fps: number(1), start: number(2), length: number(3), out: URL(fileURLWithPath: args[5]), rate: Int(number(4) * 1_000_000))
    }
case "empty":
    // gyro-check empty VIDEOS: frames with an empty (black) edge and the deepest one, pixels of 1080p
    for path in args.dropFirst() {
        let v = try await Versus.Frames(URL(fileURLWithPath: path)), w = Versus.Frames.w, h = Versus.Frames.h
        var n = 0, bad: [Int] = [], deep = 0, at = 0
        while let luma = v.next() {
            // S-Log3 never goes this low, only what nobody drew
            func none(_ x: Int, _ y: Int) -> Bool { luma[y * w + x] < 3 }
            var most = 0
            for x in stride(from: 60, to: w - 60, by: 40) { var d = 0; while d < h / 2, none(x, d) { d += 1 }; var e = 0; while e < h / 2, none(x, h - 1 - e) { e += 1 }; most = max(most, d, e) }
            for y in stride(from: 60, to: h - 60, by: 40) { var d = 0; while d < w / 2, none(d, y) { d += 1 }; var e = 0; while e < w / 2, none(w - 1 - e, y) { e += 1 }; most = max(most, d, e) }
            if most > 1 { bad.append(n) }
            if most > deep { deep = most; at = n }
            n += 1
        }
        print(URL(fileURLWithPath: path).lastPathComponent, "frames", n, "with an empty edge", bad.count, "deepest", deep, "px at frame", at, bad.prefix(20))
    }
case "tables":
    // gyro-check tables FLOWFOLDER FILES: one focal length against the table of the lens, and what the file says about the camera's own correction
    for path in args.dropFirst(2) {
        let url = URL(fileURLWithPath: path), m = try SonyMotion(url: url), name = url.deletingPathExtension().lastPathComponent
        guard m.frames[0].lens != nil else { continue }
        let pairs = try Tracker.load(URL(fileURLWithPath: args[1]).appendingPathComponent(name + ".flow"))
        let list = [false, true].map { table -> (String, CameraPath?) in
            var o = CameraPath.Options(); o.lensTable = table
            for _ in 0..<3 { o.bias = Judge.bias(m, pairs, o) }
            return (table ? "table" : "one focal", CameraPath(m, o))
        }
        let out = Versus.movement(m, pairs, [("raw", nil)] + list), f = m.frames[0]
        print(name, f.lensShiftMissing ? "silent" : "ok", m.steadyShot.rawValue, String(format: "%.1f mm", f.focal ?? 0), "straightened", f.straightened.map { $0 ? "yes" : "no" } ?? "?", String(format: "factor %.3f", CameraPath.straightening(f)), "|",
              out.map { String(format: "%@ %.2f / %.2f / %.3f", $0.name, $0.shake.all, $0.shake.fast, $0.inside) }.joined(separator: " | "))
    }
case "versus":
    // gyro-check versus FILE FLOW PROJECT.json f=MM middle=1.0 [MAP]: what is left of the shake after our movement and after Gyroflow's
    do {
        let m = try SonyMotion(url: URL(fileURLWithPath: args[1])), pairs = try Tracker.load(URL(fileURLWithPath: args[2])), project = try Versus.Project.load(URL(fileURLWithPath: args[3]))
        let focal = Double(args[4].dropFirst(2)), middle = Double(args[5].dropFirst(7))!
        let k = args.count > 6 ? Versus.lens(m, Versus.theirs(m, project, focal: focal, lens: SIMD3()), Versus.read(m, [URL(fileURLWithPath: args[6])])) : SIMD3()
        let o = Judge.asWritten(m, pairs, focal: focal)
        var plain = o; plain.bias = SIMD3()
        let theirs = Versus.theirs(m, project, focal: focal, lens: k, middle: middle)
        var late = theirs; late.options.delay = 0
        var turned = theirs; turned.options.shiftLooksLikeTurn = nil
        var list: [(String, CameraPath?)] = [("raw", nil), ("ours", CameraPath(m, o)), ("ours, no zero", CameraPath(m, plain)), ("gyroflow", theirs), ("gyroflow, no offset", late), ("gyroflow, drawn turn", turned)]
        if m.frames[0].lens != nil {
            for table in [true, false] { var t = o; t.lensTable = table; t.bias = SIMD3(); for _ in 0..<3 { t.bias = Judge.bias(m, pairs, t) }; list.append((table ? "ours, lens table" : "ours, one focal", CameraPath(m, t))) }
        }
        let out = Versus.movement(m, pairs, list)
        for l in out { print(m.file, "|", l.name, String(format: "| all %.2f | fast %.2f | left %.1f %% | inside %.3f | frames %d", l.shake.all, l.shake.fast, l.shake.all / max(out[0].shake.all, 1e-9) * 100, l.inside, pairs.count - l.shake.bad)) }
    }
case "ends":
    // gyro-check ends OUT.jpg FILES: first and last picture of every clip side by side
    try await Sheet.ends(args.dropFirst(2).map { URL(fileURLWithPath: $0) }, to: URL(fileURLWithPath: args[1]))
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
              sides[0].fast, sides[1].fast, 100 * sides[1].fast / sides[0].fast, sides[0].bad, sides[1].bad, r.pairs.count), "black borders", try await Sheet.blackBorders(URL(fileURLWithPath: path)))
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
    advice [f=MM] FILES                is the gyro worth using, why, and how many clips end where
    scan FILES                         table of the material: length, focal length, shutter, movement
    track FOLDER FILES                 movement of points in the picture, saved to FOLDER (slow)
    regress | judge | fit FOLDER FILES [f=MM]      gyro against the tracked picture
    verdict FOLDER JSON|- f=MM FILES   the table of the test, with a folder also the data for the other engine
    split | splittest FOLDER f=MM FILES             what is left: near things sliding, or a mistake; the test is made up
    lens FOLDER FILES                  focal length and bending of a lens without its own numbers
    rings FOLDER f=MM bend=B FILES     the miss from the middle to the edges
    field FOLDER f=MM FILES            what is left at each place when the sensor moves (a hidden warp shows here)
    render FOLDER FILE OUT [start= length= smooth= zoom= f= title=]     original next to the stabilized picture
    planned FOLDER FILES [zoom=]       what the stabilization would do, without drawing
    sides FILES                        shake of both halves of a finished comparison
    versus | maps | made | finish | finished | tables                    comparison with Gyroflow, usage at each command in main.swift
    together fps= start= length= rate= OUT.mp4 TITLE FILE [TITLE FILE ...]       videos next to each other, 720p each
    empty VIDEOS                       frames where the stabilized picture does not reach the edge
    strip VIDEO OUT.jpg COUNT, sheet | ends OUT.jpg FILES               stills to look at

    f=MM is the focal length for a lens that does not talk to the camera.
    """)
}
