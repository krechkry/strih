import AVFoundation
import AppKit
import simd
import SonyMotion

/// Original on the left, straightened by the recorded movement on the right, 720p each. A plain drawing for looking, not the app's engine.
enum Render {
    struct Settings {
        var smooth = 0.6            // seconds, how lazy the new camera is
        var maxZoom = 1.35
        var start = 0.0
        var length = 8.0
        var title = "Gyro"
    }

    /// The way the picture itself looked: the camera's turning together with what the sensor already took away.
    static func pictureTurn(_ path: CameraPath, _ n: Int) -> simd_quatd {
        let middle = SIMD2(Double(path.motion.width) - 1, Double(path.motion.height) - 1) / 2
        let t = path.time(frame: n, row: middle.y)
        let align = simd_quatd(from: SIMD3(0, 0, 1), to: path.ray(middle, frame: n))
        return path.orientation(t) * align * simd_quatd(angle: path.sensor(t).roll, axis: SIMD3(0, 0, 1))
    }

    static func smooth(_ q: [simd_quatd], sigma: Double) -> [simd_quatd] {
        let r = Int((3 * sigma).rounded(.up))
        return q.indices.map { i in
            var sum = SIMD4<Double>()
            for j in -r...r {
                // past the ends the path goes on as its mirror image
                let at = i + j < 0 ? -(i + j) : i + j >= q.count ? 2 * (q.count - 1) - (i + j) : i + j
                guard q.indices.contains(at) else { continue }
                var v = q[at]
                if i + j < 0 { v = q[0] * (q[at].inverse * q[0]) } else if i + j >= q.count { v = q[q.count - 1] * (q[at].inverse * q[q.count - 1]) }
                let w = exp(-0.5 * Double(j * j) / (sigma * sigma))
                sum += (simd_dot(v.vector, q[i].vector) < 0 ? -v.vector : v.vector) * w
            }
            return simd_quatd(vector: simd_normalize(sum))
        }
    }

    struct Plan { var turns: [simd_quatd]; var zoom: Double; var kept: Double }

    static func rowMatrix(_ path: CameraPath, _ n: Int, row: Double) -> simd_double3x3 {
        let m = path.motion, f = m.frames[n]
        let t = path.time(frame: n, row: row), (shift, roll) = path.sensor(t)
        let c = cos(roll), s = sin(roll), k = m.scale(f) / f.pitch, mm = path.focal(n)
        let half = SIMD2(Double(m.width), Double(m.height)) / 2 - 0.5
        let toSensor = simd_double3x3(rows: [SIMD3(c * mm, s * mm, -(c * shift.x + s * shift.y)), SIMD3(-s * mm, c * mm, -(-s * shift.x + c * shift.y)), SIMD3(0, 0, 1)])
        let toPixel = simd_double3x3(rows: [SIMD3(k.x, 0, half.x), SIMD3(0, k.y, half.y), SIMD3(0, 0, 1)])
        return toPixel * toSensor * simd_double3x3(path.orientation(t).inverse)
    }

    static func plan(_ path: CameraPath, _ s: Settings) -> Plan {
        let m = path.motion, size = SIMD2(Double(m.width), Double(m.height))
        let own = m.frames.indices.map { pictureTurn(path, $0) }
        var border: [SIMD2<Double>] = []
        for i in 0...8 { let k = Double(i) / 8 - 0.5; border += [SIMD2(k, -0.5), SIMD2(k, 0.5), SIMD2(-0.5, k), SIMD2(0.5, k)] }
        let rows = m.frames.indices.map { n in [0.0, 0.5, 1].map { rowMatrix(path, n, row: $0 * (size.y - 1)) } }
        func fits(_ n: Int, _ q: simd_quatd, _ zoom: Double) -> Bool {
            let f = path.focal(n) / m.frames[n].pitch.x * m.scale(m.frames[n]).x * zoom
            for b in border {
                let d = q.act(SIMD3(b.x * size.x / f, b.y * size.y / f, 1))
                let r = rows[n][b.y < -0.2 ? 0 : b.y > 0.2 ? 2 : 1] * d
                let p = SIMD2(r.x, r.y) / r.z
                if p.x < 2 || p.y < 2 || p.x > size.x - 3 || p.y > size.y - 3 { return false }
            }
            return true
        }
        // Where the calm path does not fit, a livelier one is taken, never the shaky original: it follows a fast pan and still holds the tremble.
        let lively = [0.0, 0.05, 0.1, 0.17, 0.28, 0.45, 0.7, 1.0].map { $0 * s.smooth }
        let paths = lively.map { $0 == 0 ? own : smooth(own, sigma: $0 * m.fps) }
        func at(_ n: Int, _ level: Double) -> simd_quatd {
            let i = min(Int(level), paths.count - 2)
            return simd_slerp(paths[i][n], paths[i + 1][n], level - Double(i))
        }
        let top = Double(paths.count - 1)
        var level = m.frames.indices.map { n -> Double in
            var l = top
            while l > 0, !fits(n, at(n, l), s.maxZoom) { l -= 0.1 }
            return max(0, l)
        }
        // give way slowly before and after a place that does not fit
        let r = Int(0.4 * m.fps)
        let least = level.indices.map { i in level[max(0, i - r)...min(level.count - 1, i + r)].min()! }
        level = least.indices.map { i in let w = least[max(0, i - r)...min(least.count - 1, i + r)]; return w.reduce(0, +) / Double(w.count) }
        let turns = m.frames.indices.map { at($0, level[$0]) }
        var zoom = 1.0
        for n in m.frames.indices { while zoom < s.maxZoom, !fits(n, turns[n], zoom) { zoom += 0.005 } }
        return Plan(turns: turns, zoom: zoom, kept: level.reduce(0, +) / Double(level.count) / top)
    }

    /// S-Log3 to something for a normal screen, only for looking.
    static let look: [Float] = (0..<1024).map { i in
        let v = Double(i) / 1023
        let light = v >= 171.2102946929 / 1023 ? pow(10, (v * 1023 - 420) / 261.5) * (0.18 + 0.01) - 0.01 : (v * 1023 - 95) * 0.01125 / (171.2102946929 - 95)
        let x = max(0, light) * 1.5
        return Float(pow(min(1, x * (1 + x / 16) / (1 + x) * 1.25), 1 / 2.2))
    }

    static func run(_ m: SonyMotion, _ options: CameraPath.Options, source: URL, out: URL, _ s: Settings) async throws -> Plan {
        let path = CameraPath(m, options)
        let plan = plan(path, s)
        let asset = AVURLAsset(url: source)
        let track = try await asset.loadTracks(withMediaType: .video)[0]
        let reader = try AVAssetReader(asset: asset)
        let sw = 1920, sh = 1080, w = 1280, h = 720
        let output = AVAssetReaderTrackOutput(track: track, outputSettings: [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA, kCVPixelBufferWidthKey as String: sw, kCVPixelBufferHeightKey as String: sh])
        reader.add(output)
        try? FileManager.default.removeItem(at: out)
        let writer = try AVAssetWriter(url: out, fileType: .mp4)
        let input = AVAssetWriterInput(mediaType: .video, outputSettings: [
            AVVideoCodecKey: AVVideoCodecType.h264, AVVideoWidthKey: w * 2, AVVideoHeightKey: h,
            AVVideoColorPropertiesKey: [AVVideoColorPrimariesKey: AVVideoColorPrimaries_ITU_R_709_2, AVVideoTransferFunctionKey: AVVideoTransferFunction_ITU_R_709_2, AVVideoYCbCrMatrixKey: AVVideoYCbCrMatrix_ITU_R_709_2],
            AVVideoCompressionPropertiesKey: [AVVideoAverageBitRateKey: 16_000_000, AVVideoProfileLevelKey: AVVideoProfileLevelH264HighAutoLevel]])
        let adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: input, sourcePixelBufferAttributes: [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA, kCVPixelBufferWidthKey as String: w * 2, kCVPixelBufferHeightKey as String: h])
        writer.add(input)
        reader.startReading(); writer.startWriting(); writer.startSession(atSourceTime: .zero)
        let left = label("Originál"), right = label(s.title)
        let first = Int(s.start * m.fps), last = min(m.frames.count, first + Int(s.length * m.fps))
        var n = -1, written = 0
        while let sample = output.copyNextSampleBuffer() {
            guard let picture = CMSampleBufferGetImageBuffer(sample) else { continue }
            n += 1
            if n < first { continue }
            if n >= last { break }
            var made: CVPixelBuffer?
            CVPixelBufferPoolCreatePixelBuffer(nil, adaptor.pixelBufferPool!, &made)
            let frame = made!
            CVPixelBufferLockBaseAddress(picture, .readOnly); CVPixelBufferLockBaseAddress(frame, [])
            let src = UncheckedBox(CVPixelBufferGetBaseAddress(picture)!.assumingMemoryBound(to: UInt8.self)), sRow = CVPixelBufferGetBytesPerRow(picture)
            let dst = UncheckedBox(CVPixelBufferGetBaseAddress(frame)!.assumingMemoryBound(to: UInt8.self)), dRow = CVPixelBufferGetBytesPerRow(frame)
            // one matrix for every fourth row of the full picture
            let every = 4, count = m.height / every + 1
            let rows = UncheckedBox((0..<count).map { rowMatrix(path, n, row: Double($0 * every)) })
            let turn = simd_double3x3(plan.turns[n])
            let f = path.focal(n) / m.frames[n].pitch.x * m.scale(m.frames[n]).x * plan.zoom / Double(m.width) * Double(w)
            let small = Double(sw) / Double(m.width)
            DispatchQueue.concurrentPerform(iterations: h) { y in
                let line = dst.value + y * dRow
                func put(_ x: Int, _ px: Double, _ py: Double) {
                    let out = line + x * 4
                    guard px >= 0, py >= 0, px < Double(sw - 1), py < Double(sh - 1) else { out[0] = 0; out[1] = 0; out[2] = 0; out[3] = 255; return }
                    let ix = Int(px), iy = Int(py), fx = Float(px - Double(ix)), fy = Float(py - Double(iy))
                    let a = src.value + iy * sRow + ix * 4, b = a + sRow
                    var c = SIMD3<Float>()
                    for k in 0..<3 {
                        let top = Float(a[k]) * (1 - fx) + Float(a[k + 4]) * fx, low = Float(b[k]) * (1 - fx) + Float(b[k + 4]) * fx
                        c[k] = look[min(1023, Int((top * (1 - fy) + low * fy) * 4.0118))]
                    }
                    let grey = c.x * 0.07 + c.y * 0.72 + c.z * 0.21
                    let rich = simd_clamp(SIMD3(repeating: grey) + (c - grey) * 1.6, SIMD3(), SIMD3(repeating: 1)) * 255
                    out[0] = UInt8(rich.x); out[1] = UInt8(rich.y); out[2] = UInt8(rich.z); out[3] = 255
                }
                for x in 0..<w { put(x, (Double(x) + 0.5) * 1.5 - 0.5, (Double(y) + 0.5) * 1.5 - 0.5) }
                for x in 0..<w {
                    let d = turn * SIMD3((Double(x) + 0.5 - Double(w) / 2) / f, (Double(y) + 0.5 - Double(h) / 2) / f, 1)
                    var row = (Double(y) + 0.5) * Double(m.height) / Double(h)
                    var p = SIMD2<Double>()
                    for _ in 0..<3 {
                        let q = rows.value[min(count - 1, max(0, Int(row) / every))] * d
                        p = SIMD2(q.x, q.y) / q.z
                        row = p.y
                    }
                    put(w + x, (p.x + 0.5) * small - 0.5, (p.y + 0.5) * small - 0.5)
                }
            }
            stamp(left, dst.value, dRow, x: 24, y: h - 24)
            stamp(right, dst.value, dRow, x: w + 24, y: h - 24)
            CVPixelBufferUnlockBaseAddress(picture, .readOnly); CVPixelBufferUnlockBaseAddress(frame, [])
            while !input.isReadyForMoreMediaData { try await Task.sleep(for: .milliseconds(3)) }
            adaptor.append(frame, withPresentationTime: CMTime(value: CMTimeValue(written) * 1001, timescale: CMTimeScale((m.fps * 1001).rounded())))
            written += 1
        }
        reader.cancelReading()
        input.markAsFinished()
        await writer.finishWriting()
        if writer.status != .completed { throw writer.error! }
        return plan
    }

    struct Stamp { var w: Int; var h: Int; var alpha: [UInt8] }

    static func label(_ text: String) -> Stamp {
        let words = NSAttributedString(string: text, attributes: [.font: NSFont.systemFont(ofSize: 30, weight: .semibold), .foregroundColor: NSColor.white])
        let size = words.size(), w = Int(size.width) + 24, h = Int(size.height) + 12
        let context = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        NSGraphicsContext.current = NSGraphicsContext(cgContext: context, flipped: false)
        words.draw(at: CGPoint(x: 12, y: 6))
        let raw = context.data!.assumingMemoryBound(to: UInt8.self)
        return Stamp(w: w, h: h, alpha: (0..<(w * h)).map { raw[$0 * 4 + 3] })
    }

    static func stamp(_ s: Stamp, _ px: UnsafeMutablePointer<UInt8>, _ rowBytes: Int, x: Int, y: Int) {
        for j in 0..<s.h {
            for i in 0..<s.w {
                let out = px + (y - s.h + j) * rowBytes + (x + i) * 4, a = Float(s.alpha[j * s.w + i]) / 255
                for k in 0..<3 { out[k] = UInt8(Float(out[k]) * 0.45 * (1 - a) + 255 * a) }
            }
        }
    }
}
