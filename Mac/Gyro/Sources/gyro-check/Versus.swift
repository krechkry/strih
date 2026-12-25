import AVFoundation
import Foundation
import ImageIO
import simd
import SonyMotion

/// Our calculation against Gyroflow (the program itself, version 1.7.1). Its turning comes from a project it saved
/// ("processed gyro data"), its maps from "export STmap". Nothing here is taken from its source code.
enum Versus {
    struct Project: Decodable {
        var times: [Double], q: [[Double]], smooth: [[Double]], offsets: [Double], fps: Double
        var fov: [Double]?, focal: [Double]?, camera: [[Double]]?, coeffs: [Double]?

        /// Its body axes are ours turned by 180 degrees around x.
        static let axes = simd_quatd(angle: .pi, axis: SIMD3(1, 0, 0))
        var turns: [simd_quatd] { q.map { (simd_quatd(ix: $0[0], iy: $0[1], iz: $0[2], r: $0[3]) * Project.axes).normalized } }
        /// The calm camera is saved as the difference from the real one.
        var smoothTurns: [simd_quatd] { zip(q, smooth).map { (simd_quatd(ix: $0[0], iy: $0[1], iz: $0[2], r: $0[3]) * simd_quatd(ix: $1[0], iy: $1[1], iz: $1[2], r: $1[3]).inverse * Project.axes).normalized } }
        /// Seconds of the video, for a path that has the same clock as ours.
        static func load(_ url: URL) throws -> Project { try JSONDecoder().decode(Project.self, from: Data(contentsOf: url)) }
    }

    /// A map as a picture: red = x, green = y of where the pixel goes, 0 to 1.
    struct Map {
        var width = 0, height = 0
        var x: [Float] = [], y: [Float] = []
        init?(_ url: URL) {
            guard let source = CGImageSourceCreateWithURL(url as CFURL, nil), let image = CGImageSourceCreateImageAtIndex(source, 0, [kCGImageSourceShouldAllowFloat: true] as CFDictionary),
                  let data = image.dataProvider?.data as Data? else { return nil }
            width = image.width; height = image.height
            let parts = image.bitsPerPixel / image.bitsPerComponent, row = image.bytesPerRow, bits = image.bitsPerComponent
            x = [Float](repeating: 0, count: width * height); y = x
            data.withUnsafeBytes { raw in
                for j in 0..<height {
                    for i in 0..<width {
                        let at = j * row + i * parts * bits / 8
                        if bits == 16 {
                            x[j * width + i] = Float(Float16(bitPattern: raw.loadUnaligned(fromByteOffset: at, as: UInt16.self)))
                            y[j * width + i] = Float(Float16(bitPattern: raw.loadUnaligned(fromByteOffset: at + 2, as: UInt16.self)))
                        } else {
                            x[j * width + i] = raw.loadUnaligned(fromByteOffset: at, as: Float.self)
                            y[j * width + i] = raw.loadUnaligned(fromByteOffset: at + 4, as: Float.self)
                        }
                    }
                }
            }
        }
        /// The file keeps only eleven bits, one step is up to two pixels. A plane through the neighbourhood gives the rest back.
        func value(_ px: Int, _ py: Int, reach: Int = 40) -> SIMD2<Double>? {
            let i0 = max(0, px - reach), i1 = min(width - 1, px + reach), j0 = max(0, py - reach), j1 = min(height - 1, py + reach)
            var m = simd_double3x3(), a = SIMD3<Double>(), b = SIMD3<Double>()
            for j in j0...j1 { for i in i0...i1 {
                let u = Double(x[j * width + i]), v = Double(y[j * width + i])
                if u == 0 && v == 0 { return nil }
                let r = SIMD3(1, Double(i - px), Double(j - py))
                m += simd_double3x3(r * r.x, r * r.y, r * r.z); a += r * u; b += r * v
            } }
            let back = m.inverse
            return SIMD2((back * a).x, (back * b).x)
        }
    }

    struct Seen { var n: Int; var p: SIMD2<Double>; var to: SIMD2<Double> }
    struct Fit { var rms = 0.0, worst = 0.0; var zoom: [Double] = []; var rows: [SIMD2<Double>] = [], columns: [SIMD2<Double>] = []; var turn = simd_quatd(ix: 0, iy: 0, iz: 0, r: 1) }

    static func read(_ m: SonyMotion, _ files: [URL]) -> [Seen] {
        var seen: [Seen] = []
        for url in files {
            // the number of the frame is at the end of the name
            guard let map = Map(url), let n = Int(url.deletingPathExtension().lastPathComponent.split(separator: "-").last ?? "") else { continue }
            for gx in 0..<9 { for gy in 0..<7 {
                let x = 60 + gx * (map.width - 121) / 8, y = 60 + gy * (map.height - 121) / 6
                // the maps count y from the bottom
                if let v = map.value(x, y) { seen.append(Seen(n: n, p: SIMD2(Double(x), Double(y)), to: SIMD2(v.x, 1 - v.y) * SIMD2(Double(m.width), Double(m.height)) - 0.5)) }
            } }
        }
        return seen
    }

    /// The maps of the program leave the turning out, there is only the lens and the sensor in them (found by trying: with the turning
    /// between rows taken in, what is wrong is exactly that turning). What does not matter is fitted: one direction for all and a zoom of every frame.
    static func fit(_ m: SonyMotion, _ path: CameraPath, _ seen: [Seen]) -> Fit {
        let half = SIMD2(Double(m.width), Double(m.height)) / 2 - 0.5, base = m.focalPixels(m.frames[0], focal: path.focal(0)).x
        let rays = seen.map { path.ray($0.p, frame: $0.n) }
        let names = Array(Set(seen.map(\.n))).sorted(), at = Dictionary(uniqueKeysWithValues: names.enumerated().map { ($1, $0) })
        var out = Fit(); out.zoom = names.map { _ in 1 }
        func place(_ i: Int) -> SIMD2<Double> { let v = out.turn.act(rays[i]); return SIMD2(v.x, v.y) / v.z }
        for _ in 0..<12 {
            var up = names.map { _ in 0.0 }, down = up
            for (i, s) in seen.enumerated() { let k = at[s.n]!, x = place(i) * base; up[k] += (x * (s.to - half)).sum(); down[k] += (x * x).sum() }
            for k in names.indices { out.zoom[k] = up[k] / down[k] }
            var a = simd_double3x3(), b = SIMD3<Double>()
            for (i, s) in seen.enumerated() {
                let f = base * out.zoom[at[s.n]!], v = place(i), x = v.x, y = v.y, e = s.to - half - v * f
                let jx = SIMD3(-x * y, 1 + x * x, -y) * f, jy = SIMD3(-(1 + y * y), x * y, x) * f
                a += simd_double3x3(jx * jx.x + jy * jy.x, jx * jx.y + jy * jy.y, jx * jx.z + jy * jy.z); b += jx * e.x + jy * e.y
            }
            let w = a.inverse * b
            if simd_length(w) > 1e-15 { out.turn = simd_quatd(angle: simd_length(w), axis: simd_normalize(w)) * out.turn }
        }
        out.rows = [SIMD2<Double>](repeating: SIMD2(), count: 7); out.columns = [SIMD2<Double>](repeating: SIMD2(), count: 9)
        var sum = 0.0
        for (i, s) in seen.enumerated() {
            let e = s.to - half - place(i) * base * out.zoom[at[s.n]!], l = (e * e).sum()
            sum += l; out.worst = max(out.worst, l.squareRoot())
            out.rows[Int((s.p.y - 60) / (Double(m.height - 121) / 6) + 0.5)] += e / Double(9 * names.count)
            out.columns[Int((s.p.x - 60) / (Double(m.width - 121) / 8) + 0.5)] += e / Double(7 * names.count)
        }
        out.rms = (sum / Double(max(seen.count, 1))).squareRoot()
        return out
    }

    /// The path as Gyroflow has it: its turning, its focal length, its lens found from the maps. The sensor data are the same in both.
    /// `middle` = how much its straightening of the picture enlarges the middle, only a finished video shows that.
    static func theirs(_ m: SonyMotion, _ project: Project, focal: Double?, lens: SIMD3<Double>, middle: Double = 1) -> CameraPath {
        var o = CameraPath.Options(); o.focal = m.frames[0].focal == nil ? focal : nil; o.straightened = false; o.lensTable = false; o.shiftLooksLikeTurn = false
        let mine = CameraPath(m, o)
        if let f = project.camera?.first?.first ?? project.focal?.first, f > 1 { o.focalScale = f / m.focalPixels(m.frames[0], focal: mine.focal(0)).x }
        o.focalScale *= middle
        o.bend = lens.x; o.bendMore = SIMD2(lens.y, lens.z)
        return CameraPath(m, o).turning(project.turns, at: project.times)
    }

    static func lens(_ m: SonyMotion, _ path: CameraPath, _ seen: [Seen]) -> SIMD3<Double> {
        var k = SIMD3<Double>()
        func miss(_ k: SIMD3<Double>) -> [Double] {
            var p = path; p.options.bend = k.x; p.options.bendMore = SIMD2(k.y, k.z)
            let f = fit(m, p, seen), half = SIMD2(Double(m.width), Double(m.height)) / 2 - 0.5, base = m.focalPixels(m.frames[0], focal: p.focal(0)).x
            let names = Array(Set(seen.map(\.n))).sorted()
            return seen.flatMap { s -> [Double] in
                let v = f.turn.act(p.ray(s.p, frame: s.n))
                let e = s.to - half - SIMD2(v.x, v.y) / v.z * base * f.zoom[names.firstIndex(of: s.n)!]
                return [e.x, e.y]
            }
        }
        for _ in 0..<6 {
            let now = miss(k), d = 1e-4, j = (0..<3).map { i -> [Double] in var t = k; t[i] += d; return zip(miss(t), now).map { ($0 - $1) / d } }
            var a = simd_double3x3(), b = SIMD3<Double>()
            for r in now.indices { let g = SIMD3(j[0][r], j[1][r], j[2][r]); a += simd_double3x3(g * g.x, g * g.y, g * g.z); b -= g * now[r] }
            k += a.inverse * b
        }
        return k
    }

    static func checkMaps(_ m: SonyMotion, _ project: Project, _ files: [URL], focal: Double?) {
        let seen = read(m, files)
        guard !seen.isEmpty else { print("no maps"); return }
        let f = { (v: Double) in String(format: "%.2f", v) }
        func say(_ name: String, _ path: CameraPath) {
            let r = fit(m, path, seen)
            print("  ", name.padding(toLength: 26, withPad: " ", startingAt: 0), "rms", f(r.rms), "worst", f(r.worst), "| zoom", r.zoom.map { String(format: "%.4f", $0) }.joined(separator: " "),
                  "| rows y", r.rows.map { f($0.y) }.joined(separator: " "), "| rows x", r.rows.map { f($0.x) }.joined(separator: " "), "| columns x", r.columns.map { f($0.x) }.joined(separator: " "))
        }
        var o = CameraPath.Options(); o.focal = m.frames[0].focal == nil ? focal : nil
        let plain = theirs(m, project, focal: focal, lens: SIMD3()), k = lens(m, plain, seen), full = theirs(m, project, focal: focal, lens: k)
        print(m.file, "maps", Set(seen.map(\.n)).count, "| focal px: ours", f(m.focalPixels(m.frames[0], focal: CameraPath(m, o).focal(0)).x), "theirs", f(m.focalPixels(m.frames[0], focal: plain.focal(0)).x),
              "| lens \(k.x) \(k.y) \(k.z)")
        say("ours", CameraPath(m, o)); say("theirs, no lens", plain); say("theirs", full)
        func but(_ name: String, _ change: (inout CameraPath.Options) -> Void) { var p = full; change(&p.options); say("theirs, " + name, p) }
        but("no exposure offset") { $0.delay = 0 }
        but("shift as a turn") { $0.shiftLooksLikeTurn = true }
        but("no roll of sensor") { $0.sensorRoll = false }
        but("no sensor") { $0.sensorRoll = false; $0.sensorShift = false }
        but("no lens element") { $0.lensShift = false }
        for ms in stride(from: -4.0, through: 4, by: 2) where ms != 0 { but("sensor later by \(ms) ms") { $0.delay += ms / 1000 } }
    }

    struct Left { var name: String; var shake: Judge.Shake; var inside: Double }

    /// The movement itself, before any smoothing: how much of the shake is left in the picture when the calculated movement is taken away.
    /// Everybody is judged on the same points of the same frames. `inside` = how far single points are from a picture that only
    /// moves, turns and grows as a whole (rows bent by the shutter, wrong corners).
    static func movement(_ m: SonyMotion, _ pairs: [[Match]], _ paths: [(String, CameraPath?)]) -> [Left] {
        let size = SIMD2(Double(m.width), Double(m.height)), center = (size - 1) / 2
        let rest = paths.map { Judge.leftovers($0.1, pairs, center: center) }
        let good = pairs.indices.map { n in rest.allSatisfy { $0[n] != nil } }
        return zip(paths, rest).map { path, rest in
            var inside: [Double] = []
            for n in stride(from: 0, to: pairs.count, by: 3) where good[n] && n + 1 < m.frames.count {
                guard let r = rest[n] else { continue }
                var far: [Double] = []
                for g in pairs[n] {
                    let a = SIMD2(Double(g.from.x), Double(g.from.y)), b = SIMD2(Double(g.to.x), Double(g.to.y))
                    guard let to = path.1 == nil ? a : path.1!.follow(a, from: n, to: n + 1, row: b.y) else { continue }
                    let p = (path.1 == nil ? a : b) - center, e = b - to - r.move - SIMD2(r.zoom * p.x - r.turn * p.y, r.zoom * p.y + r.turn * p.x)
                    far.append(simd_length(e))
                }
                if !far.isEmpty { inside.append(Regress.median(far)) }
            }
            return Left(name: path.0, shake: Judge.shake(zip(rest, good).map { $1 ? $0 : nil }, fps: m.fps, size: size), inside: Regress.median(inside))
        }
    }

    /// Brightness of a video, 1920 x 1080, one frame after another.
    final class Frames {
        let reader: AVAssetReader, output: AVAssetReaderTrackOutput
        static let w = 1920, h = 1080
        init(_ url: URL) async throws {
            let asset = AVURLAsset(url: url), track = try await asset.loadTracks(withMediaType: .video)[0]
            reader = try AVAssetReader(asset: asset)
            output = AVAssetReaderTrackOutput(track: track, outputSettings: [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_420YpCbCr8BiPlanarFullRange,
                kCVPixelBufferWidthKey as String: Frames.w, kCVPixelBufferHeightKey as String: Frames.h])
            reader.add(output); reader.startReading()
        }
        func next(skip: Bool = false) -> [UInt8]? {
            while let sample = output.copyNextSampleBuffer() {
                guard let b = CMSampleBufferGetImageBuffer(sample) else { continue }
                if skip { return [] }
                CVPixelBufferLockBaseAddress(b, .readOnly); defer { CVPixelBufferUnlockBaseAddress(b, .readOnly) }
                let from = CVPixelBufferGetBaseAddressOfPlane(b, 0)!.assumingMemoryBound(to: UInt8.self), row = CVPixelBufferGetBytesPerRowOfPlane(b, 0)
                var out = [UInt8](repeating: 0, count: Frames.w * Frames.h)
                out.withUnsafeMutableBufferPointer { o in for y in 0..<Frames.h { memcpy(o.baseAddress! + y * Frames.w, from + y * row, Frames.w) } }
                return out
            }
            return nil
        }
    }

    /// Where a pixel of the finished picture comes from: the direction in the room and then the row that saw it.
    static func source(_ path: CameraPath, _ n: Int, _ world: SIMD3<Double>, row: Double) -> SIMD2<Double>? {
        var row = row, p: SIMD2<Double>?
        for _ in 0..<4 { p = path.pixel(path.orientation(path.time(frame: n, row: row)).inverse.act(world), frame: n, row: row); guard let p else { return nil }; row = p.y }
        return p
    }

    /// Draws the picture the program should have made, by our idea of it, and measures how far the real one is.
    static func checkRender(_ m: SonyMotion, _ project: Project, _ path: CameraPath, middle: Double, source url: URL, made: URL, every: Int) async throws {
        let w = Frames.w, h = Frames.h, size = SIMD2(Double(m.width), Double(m.height)), k = size.x / Double(w)
        let calm = path.turning(project.smoothTurns, at: project.times)
        let a = try await Frames(url), b = try await Frames(made)
        let f = { (v: Double) in String(format: "%.2f", v) }
        var n = -1, all: [Double] = [], byRow = [SIMD2<Double>](repeating: SIMD2(), count: 6), countRow = [Double](repeating: 0, count: 6), byColumn = byRow, countColumn = countRow
        print(m.file, "frame: moved x y (px of 4K) turned (px at 1000) zoom | left after that, rms | points")
        while true {
            n += 1
            let use = n % every == 0
            guard let from = a.next(skip: !use), let real = b.next(skip: !use), n < m.frames.count else { break }
            if !use { continue }
            let mid = path.time(frame: n, row: size.y / 2 - 0.5), out = calm.orientation(mid)
            let scale = m.focalPixels(m.frames[n], focal: path.focal(n)).x / middle / (project.fov?[n] ?? 1)
            let step = 8, gw = w / step + 2, gh = h / step + 2
            var grid = [SIMD2<Double>](repeating: SIMD2(-1, -1), count: gw * gh)
            grid.withUnsafeMutableBufferPointer { g in
                let g = UncheckedBox(g)
                DispatchQueue.concurrentPerform(iterations: gh) { j in for i in 0..<gw {
                    let x = ((Double(i * step) + 0.5) * k - size.x / 2) / scale, y = ((Double(j * step) + 0.5) * k - size.y / 2) / scale
                    if let p = Versus.source(path, n, out.act(SIMD3(x, y, 1)), row: Double(j * step) * k) { g.value[j * gw + i] = (p + 0.5) / k - 0.5 }
                } }
            }
            var drawn = [UInt8](repeating: 0, count: w * h)
            for y in 0..<h { for x in 0..<w {
                let i = x / step, j = y / step, u = Double(x % step) / Double(step), v = Double(y % step) / Double(step)
                let p = (grid[j * gw + i] * (1 - u) + grid[j * gw + i + 1] * u) * (1 - v) + (grid[(j + 1) * gw + i] * (1 - u) + grid[(j + 1) * gw + i + 1] * u) * v
                guard p.x >= 0, p.y >= 0, p.x < Double(w - 1), p.y < Double(h - 1) else { continue }
                let ix = Int(p.x), iy = Int(p.y), fx = p.x - Double(ix), fy = p.y - Double(iy), at = iy * w + ix
                drawn[y * w + x] = UInt8((Double(from[at]) * (1 - fx) + Double(from[at + 1]) * fx) * (1 - fy) + (Double(from[at + w]) * (1 - fx) + Double(from[at + w + 1]) * fx) * fy + 0.5)
            } }
            let pa = drawn.withUnsafeBufferPointer { Pyramid(luma: $0.baseAddress!, stride: w, w: w, h: h, depth: 6) }, pb = real.withUnsafeBufferPointer { Pyramid(luma: $0.baseAddress!, stride: w, w: w, h: h, depth: 6) }
            let points = Tracker.corners(pa.levels[0])
            var found = [Match?](repeating: nil, count: points.count)
            found.withUnsafeMutableBufferPointer { s in let s = UncheckedBox(s); DispatchQueue.concurrentPerform(iterations: points.count) { i in
                if let to = Tracker.follow(points[i], pa, pb, guess: SIMD2()), let back = Tracker.follow(to, pb, pa, guess: points[i] - to), simd_length(back - points[i]) < 0.15 { s.value[i] = Match(from: points[i] * 2 + 0.5, to: to * 2 + 0.5) }
            } }
            let good = found.compactMap { $0 }, center = size / 2 - 0.5
            guard let r = Regress.whole(good, center: center) else { print("  ", n, "nothing to hold on to", good.count); continue }
            var sum = 0.0, count = 0.0
            for g in good {
                let p = SIMD2(Double(g.from.x), Double(g.from.y)) - center, e = SIMD2(Double(g.to.x - g.from.x), Double(g.to.y - g.from.y)) - r.move - SIMD2(r.zoom * p.x - r.turn * p.y, r.zoom * p.y + r.turn * p.x)
                if (e * e).sum() > 100 { continue }
                sum += (e * e).sum(); count += 1
                let j = min(5, max(0, Int((p.y / size.y + 0.5) * 6))), i = min(5, max(0, Int((p.x / size.x + 0.5) * 6)))
                byRow[j] += e; countRow[j] += 1; byColumn[i] += e; countColumn[i] += 1
            }
            all.append((sum / count).squareRoot())
            print("  ", n, f(r.move.x), f(r.move.y), "|", f(r.turn * 1000), String(format: "| %.4f |", r.zoom), f((sum / count).squareRoot()), "|", Int(count), "of", good.count, "| fov", String(format: "%.4f", project.fov?[n] ?? 1))
        }
        print("   typical", f(all.sorted()[all.count / 2]), "| rows x", zip(byRow, countRow).map { f($0.x / max($1, 1)) }.joined(separator: " "), "| rows y", zip(byRow, countRow).map { f($0.y / max($1, 1)) }.joined(separator: " "),
              "| columns x", zip(byColumn, countColumn).map { f($0.x / max($1, 1)) }.joined(separator: " "), "| columns y", zip(byColumn, countColumn).map { f($0.y / max($1, 1)) }.joined(separator: " "))
    }

    /// The calm camera and the crop of Gyroflow, given to either calculation, so that the finished videos differ in nothing but the calculation.
    struct Calm {
        var path: CameraPath, project: Project, turns: CameraPath, middle: Double
        /// `path` is whose movement it is. The calm camera is saved as the difference from the real one, so it can be put on any of them.
        init(_ path: CameraPath, _ project: Project, middle: Double) {
            self.path = path; self.project = project; self.middle = middle
            let calm = project.times.indices.map { i -> simd_quatd in
                let s = project.smooth[i], away = Project.axes.inverse * simd_quatd(ix: s[0], iy: s[1], iz: s[2], r: s[3]) * Project.axes
                return (path.orientation(project.times[i]) * away.inverse).normalized
            }
            turns = path.turning(calm, at: project.times)
        }
        func turn(_ n: Int) -> simd_quatd { turns.orientation(path.time(frame: n, row: Double(path.motion.height) / 2 - 0.5)) }
        /// Focal length of the finished picture `width` pixels wide.
        func focal(_ n: Int, width: Int) -> Double {
            path.motion.focalPixels(path.motion.frames[n], focal: path.focal(n)).x / middle / (project.fov?[n] ?? 1) / Double(path.motion.width) * Double(width)
        }
        func zoom(_ n: Int) -> Double { 1 / middle / (project.fov?[n] ?? 1) }
    }

    /// Our finished video, 1920 x 1080.
    static func finish(_ c: Calm, source url: URL, out: URL) async throws {
        let m = c.path.motion, w = Frames.w, h = Frames.h, big = m.width, tall = m.height, size = SIMD2(Double(big), Double(tall))
        let asset = AVURLAsset(url: url), track = try await asset.loadTracks(withMediaType: .video)[0], reader = try AVAssetReader(asset: asset)
        let format = kCVPixelFormatType_422YpCbCr10BiPlanarVideoRange
        let output = AVAssetReaderTrackOutput(track: track, outputSettings: [kCVPixelBufferPixelFormatTypeKey as String: format])
        reader.add(output)
        try? FileManager.default.removeItem(at: out)
        let writer = try AVAssetWriter(url: out, fileType: .mp4)
        let input = AVAssetWriterInput(mediaType: .video, outputSettings: [AVVideoCodecKey: AVVideoCodecType.hevc, AVVideoWidthKey: w, AVVideoHeightKey: h,
            AVVideoCompressionPropertiesKey: [AVVideoAverageBitRateKey: 190_000_000, AVVideoProfileLevelKey: "HEVC_Main10_AutoLevel"]])
        let made = kCVPixelFormatType_420YpCbCr10BiPlanarVideoRange
        let adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: input, sourcePixelBufferAttributes: [kCVPixelBufferPixelFormatTypeKey as String: made, kCVPixelBufferWidthKey as String: w, kCVPixelBufferHeightKey as String: h])
        writer.add(input); reader.startReading(); writer.startWriting(); writer.startSession(atSourceTime: .zero)
        var n = -1
        while let sample = output.copyNextSampleBuffer() {
            guard let picture = CMSampleBufferGetImageBuffer(sample) else { continue }
            n += 1
            if n >= m.frames.count { break }
            let turn = c.turn(n), f = c.focal(n, width: w), step = 8, gw = w / step + 2, gh = h / step + 2
            var grid = [SIMD2<Double>](repeating: SIMD2(-9, -9), count: gw * gh)
            grid.withUnsafeMutableBufferPointer { g in
                let g = UncheckedBox(g)
                DispatchQueue.concurrentPerform(iterations: gh) { j in for i in 0..<gw {
                    let d = turn.act(SIMD3((Double(i * step) + 0.5 - Double(w) / 2) / f, (Double(j * step) + 0.5 - Double(h) / 2) / f, 1))
                    if let p = Versus.source(c.path, n, d, row: Double(j * step) / Double(h) * size.y) { g.value[j * gw + i] = p }
                } }
            }
            var fresh: CVPixelBuffer?
            CVPixelBufferPoolCreatePixelBuffer(nil, adaptor.pixelBufferPool!, &fresh)
            let frame = fresh!
            CVPixelBufferLockBaseAddress(picture, .readOnly); CVPixelBufferLockBaseAddress(frame, [])
            let places = grid
            func plane(_ k: Int, _ parts: Int, _ sw: Int, _ sh: Int, _ dw: Int, _ dh: Int, _ empty: UInt16) {
                let from = UncheckedBox(CVPixelBufferGetBaseAddressOfPlane(picture, k)!.assumingMemoryBound(to: UInt16.self)), fr = CVPixelBufferGetBytesPerRowOfPlane(picture, k) / 2
                let to = UncheckedBox(CVPixelBufferGetBaseAddressOfPlane(frame, k)!.assumingMemoryBound(to: UInt16.self)), tr = CVPixelBufferGetBytesPerRowOfPlane(frame, k) / 2
                let kx = Double(sw) / size.x, ky = Double(sh) / size.y, mx = w / dw, my = h / dh
                DispatchQueue.concurrentPerform(iterations: dh) { y in for x in 0..<dw {
                    var sum = [0.0, 0.0], seen = 0.0
                    // four looks inside every pixel, the picture is made smaller
                    for (ox, oy) in [(0.25, 0.25), (0.75, 0.25), (0.25, 0.75), (0.75, 0.75)] {
                        let px = (Double(x) + ox) * Double(mx) - 0.5, py = (Double(y) + oy) * Double(my) - 0.5
                        let gx = max(0, px) / Double(step), gy = max(0, py) / Double(step), i = Int(gx), j = Int(gy), u = gx - Double(i), v = gy - Double(j)
                        let p = (places[j * gw + i] * (1 - u) + places[j * gw + i + 1] * u) * (1 - v) + (places[(j + 1) * gw + i] * (1 - u) + places[(j + 1) * gw + i + 1] * u) * v
                        let qx = (p.x + 0.5) * kx - 0.5, qy = (p.y + 0.5) * ky - 0.5
                        guard qx >= 0, qy >= 0, qx < Double(sw - 1), qy < Double(sh - 1) else { continue }
                        let ix = Int(qx), iy = Int(qy), fx = qx - Double(ix), fy = qy - Double(iy), a = from.value + iy * fr + ix * parts
                        for part in 0..<parts {
                            sum[part] += (Double(a[part]) * (1 - fx) + Double(a[part + parts]) * fx) * (1 - fy) + (Double(a[part + fr]) * (1 - fx) + Double(a[part + fr + parts]) * fx) * fy
                        }
                        seen += 1
                    }
                    for part in 0..<parts { to.value[y * tr + x * parts + part] = seen > 0 ? UInt16(sum[part] / seen) & 0xFFC0 : empty }
                } }
            }
            plane(0, 1, big, tall, w, h, 64 << 6); plane(1, 2, big / 2, tall, w / 2, h / 2, 512 << 6)
            CVPixelBufferUnlockBaseAddress(picture, .readOnly); CVPixelBufferUnlockBaseAddress(frame, [])
            while !input.isReadyForMoreMediaData { try await Task.sleep(for: .milliseconds(3)) }
            adaptor.append(frame, withPresentationTime: CMTime(value: CMTimeValue(n) * 1001, timescale: CMTimeScale((m.fps * 1001).rounded())))
        }
        input.markAsFinished(); await writer.finishWriting()
        if writer.status != .completed { throw writer.error! }
    }

    /// Follows the same things in all the videos: found in the first one, looked up in the others, and counted only when nobody lost them.
    /// With near and far things in the picture everybody would otherwise be judged on others. Pixels of the video.
    static func follow(_ files: [URL]) async throws -> (pairs: [[[Match]]], apart: [[Match]]) {
        let w = Frames.w, h = Frames.h
        var videos: [Frames] = []
        for f in files { videos.append(try await Frames(f)) }
        func next() -> [Pyramid]? {
            var out: [Pyramid] = []
            for v in videos { guard let luma = v.next() else { return nil }; out.append(luma.withUnsafeBufferPointer { Pyramid(luma: $0.baseAddress!, stride: w, w: w, h: h, depth: 6) }) }
            return out
        }
        var pairs = [[[Match]]](repeating: [], count: files.count), apart: [[Match]] = []
        guard var last = next() else { return (pairs, apart) }
        var guess = [SIMD2<Float>](repeating: SIMD2(), count: files.count)
        while let now = next() {
            let points = Tracker.corners(last[0].levels[0]), before = last, start = guess
            var found = [[Match]?](repeating: nil, count: points.count)
            found.withUnsafeMutableBufferPointer { slots in
                let slots = UncheckedBox(slots)
                DispatchQueue.concurrentPerform(iterations: points.count) { i in
                    var list: [Match] = []
                    func there(_ p: SIMD2<Float>, _ a: Pyramid, _ b: Pyramid, _ guess: SIMD2<Float>) -> SIMD2<Float>? {
                        guard let to = Tracker.follow(p, a, b, guess: guess), let back = Tracker.follow(to, b, a, guess: p - to), simd_distance(back, p) < 0.15 else { return nil }
                        return to
                    }
                    for k in before.indices {
                        guard let from = k == 0 ? points[i] : there(points[i], before[0], before[k], SIMD2()), let to = there(from, before[k], now[k], start[k]) else { return }
                        list.append(Match(from: from, to: to))
                    }
                    slots.value[i] = list
                }
            }
            let good = found.compactMap { $0 }
            for k in files.indices {
                pairs[k].append(good.map { $0[k] })
                if good.count > 8 { guess[k] = SIMD2(Float(Regress.median(good.map { Double($0[k].to.x - $0[k].from.x) })), Float(Regress.median(good.map { Double($0[k].to.y - $0[k].from.y) }))) }
            }
            if files.count > 1 { apart.append(good.map { Match(from: $0[0].from, to: $0[1].from) }) }
            last = now
        }
        return (pairs, apart)
    }

    /// What is wrong in a finished video: the calm camera is known, so everything in the picture that is not it is a mistake (or a thing
    /// that moves, or parallax, which is the same for everybody). Pixels of a 4K picture.
    static func judge(_ c: Calm, _ pairs: [[Match]], good: [Bool]? = nil) -> (shake: Judge.Shake, inside: Double, rows: Double, edges: Double, seen: [Bool]) {
        let w = Frames.w, size = SIMD2(Double(w), Double(Frames.h)), center = (size - 1) / 2
        let rest: [[Match]] = pairs.enumerated().map { n, pair in
            guard n + 1 < c.path.motion.frames.count else { return [] }
            let turn = c.turn(n + 1).inverse * c.turn(n), f = c.focal(n, width: w), g = c.focal(n + 1, width: w)
            return pair.map { s in
                let a = (SIMD2(Double(s.from.x), Double(s.from.y)) - center) / f, v = turn.act(SIMD3(a.x, a.y, 1)), to = SIMD2(v.x, v.y) / v.z * g + center
                return Match(from: s.to, to: s.to + SIMD2<Float>(Float(Double(s.to.x) - to.x), Float(Double(s.to.y) - to.y)))
            }
        }
        let whole = rest.map { Regress.whole($0, center: center) }, use = whole.indices.map { whole[$0] != nil && (good?[$0] ?? true) }
        var inside: [Double] = [], rows: [Double] = [], edges: [Double] = []
        for n in rest.indices where use[n] {
            let r = whole[n]!
            var all: [Double] = [], far: [Double] = [], bands = [[SIMD2<Double>]](repeating: [], count: 6)
            for s in rest[n] {
                let p = SIMD2(Double(s.from.x), Double(s.from.y)) - center
                let e = SIMD2(Double(s.to.x - s.from.x), Double(s.to.y - s.from.y)) - r.move - SIMD2(r.zoom * p.x - r.turn * p.y, r.zoom * p.y + r.turn * p.x)
                all.append(simd_length(e)); bands[min(5, max(0, Int((p.y / size.y + 0.5) * 6)))].append(e)
                if abs(p.x) > 0.38 * size.x || abs(p.y) > 0.38 * size.y { far.append(simd_length(e)) }
            }
            inside.append(Regress.median(all)); if far.count > 8 { edges.append(Regress.median(far)) }
            let means = bands.filter { $0.count > 5 }.map { b in SIMD2(Regress.median(b.map(\.x)), Regress.median(b.map(\.y))) }
            if means.count > 3 { rows.append((means.map { ($0 * $0).sum() }.reduce(0, +) / Double(means.count)).squareRoot()) }
        }
        var shake = Judge.shake(zip(whole, use).map { $1 ? $0 : nil }, fps: c.path.motion.fps, size: size)
        shake.all *= 2; shake.fast *= 2; shake.perFrame *= 2
        return (shake, 2 * Regress.median(inside), 2 * Regress.median(rows), 2 * Regress.median(edges), use)
    }

    /// Finished videos next to each other, 720p each, in ordinary colours. Only for looking.
    static func together(_ files: [(String, URL)], fps: Double, start: Double, length: Double, out: URL, rate: Int) async throws {
        let w = 1280, h = 720, sw = 1920, sh = 1080
        var outputs: [(AVAssetReader, AVAssetReaderTrackOutput)] = []
        for (_, url) in files {
            let asset = AVURLAsset(url: url), reader = try AVAssetReader(asset: asset)
            let output = AVAssetReaderTrackOutput(track: try await asset.loadTracks(withMediaType: .video)[0], outputSettings: [
                kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA, kCVPixelBufferWidthKey as String: sw, kCVPixelBufferHeightKey as String: sh])
            reader.add(output); reader.startReading(); outputs.append((reader, output))
        }
        try? FileManager.default.removeItem(at: out)
        let writer = try AVAssetWriter(url: out, fileType: .mp4)
        let input = AVAssetWriterInput(mediaType: .video, outputSettings: [
            AVVideoCodecKey: AVVideoCodecType.h264, AVVideoWidthKey: w * files.count, AVVideoHeightKey: h,
            AVVideoColorPropertiesKey: [AVVideoColorPrimariesKey: AVVideoColorPrimaries_ITU_R_709_2, AVVideoTransferFunctionKey: AVVideoTransferFunction_ITU_R_709_2, AVVideoYCbCrMatrixKey: AVVideoYCbCrMatrix_ITU_R_709_2],
            AVVideoCompressionPropertiesKey: [AVVideoAverageBitRateKey: rate, AVVideoProfileLevelKey: AVVideoProfileLevelH264HighAutoLevel]])
        let adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: input, sourcePixelBufferAttributes: [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA, kCVPixelBufferWidthKey as String: w * files.count, kCVPixelBufferHeightKey as String: h])
        writer.add(input); writer.startWriting(); writer.startSession(atSourceTime: .zero)
        let stamps = files.map { Render.label($0.0) }, first = Int(start * fps), last = first + Int(length * fps)
        var n = -1, written = 0
        frames: while n + 1 < last {
            n += 1
            var pictures: [CVPixelBuffer] = [], samples: [CMSampleBuffer] = []
            for (_, output) in outputs {
                var picture: CVPixelBuffer?
                while picture == nil { guard let s = output.copyNextSampleBuffer() else { break frames }; picture = CMSampleBufferGetImageBuffer(s); samples.append(s) }
                pictures.append(picture!)
            }
            if n < first { continue }
            var made: CVPixelBuffer?
            CVPixelBufferPoolCreatePixelBuffer(nil, adaptor.pixelBufferPool!, &made)
            let frame = made!
            CVPixelBufferLockBaseAddress(frame, [])
            let to = UncheckedBox(CVPixelBufferGetBaseAddress(frame)!.assumingMemoryBound(to: UInt8.self)), tr = CVPixelBufferGetBytesPerRow(frame)
            for (k, picture) in pictures.enumerated() {
                CVPixelBufferLockBaseAddress(picture, .readOnly)
                let from = UncheckedBox(CVPixelBufferGetBaseAddress(picture)!.assumingMemoryBound(to: UInt8.self)), fr = CVPixelBufferGetBytesPerRow(picture)
                DispatchQueue.concurrentPerform(iterations: h) { y in
                    let py = (Double(y) + 0.5) * 1.5 - 0.5, iy = Int(py), fy = Float(py - Double(iy))
                    for x in 0..<w {
                        let px = (Double(x) + 0.5) * 1.5 - 0.5, ix = Int(px), fx = Float(px - Double(ix)), a = from.value + iy * fr + ix * 4, b = a + fr
                        var c = SIMD3<Float>()
                        for i in 0..<3 {
                            let top = Float(a[i]) * (1 - fx) + Float(a[i + 4]) * fx, low = Float(b[i]) * (1 - fx) + Float(b[i + 4]) * fx
                            c[i] = Render.look[min(1023, Int((top * (1 - fy) + low * fy) * 4.0118))]
                        }
                        let grey = c.x * 0.07 + c.y * 0.72 + c.z * 0.21, rich = simd_clamp(SIMD3(repeating: grey) + (c - grey) * 1.6, SIMD3(), SIMD3(repeating: 1)) * 255
                        let o = to.value + y * tr + (k * w + x) * 4
                        o[0] = UInt8(rich.x); o[1] = UInt8(rich.y); o[2] = UInt8(rich.z); o[3] = 255
                    }
                }
                CVPixelBufferUnlockBaseAddress(picture, .readOnly)
                Render.stamp(stamps[k], to.value, tr, x: k * w + 24, y: h - 24)
            }
            CVPixelBufferUnlockBaseAddress(frame, [])
            while !input.isReadyForMoreMediaData { try await Task.sleep(for: .milliseconds(3)) }
            adaptor.append(frame, withPresentationTime: CMTime(value: CMTimeValue(written) * 1001, timescale: CMTimeScale((fps * 1001).rounded())))
            written += 1
        }
        outputs.forEach { $0.0.cancelReading() }
        input.markAsFinished(); await writer.finishWriting()
        if writer.status != .completed { throw writer.error! }
    }
}
