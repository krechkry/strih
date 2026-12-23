import AVFoundation
import Foundation

/// What the picture did between two neighbouring frames, measured on corners all over the picture.
/// Positions are in pixels of the full picture, the middle of the first pixel is 0.
struct Match {
    var from: SIMD2<Float>
    var to: SIMD2<Float>
}

/// One picture and its smaller copies.
final class Pyramid: @unchecked Sendable {
    struct Level { var w: Int; var h: Int; var px: UnsafeMutablePointer<Float> }
    var levels: [Level] = []

    init(luma: UnsafePointer<UInt8>, stride: Int, w: Int, h: Int, depth: Int) {
        let base = UnsafeMutablePointer<Float>.allocate(capacity: w * h)
        for y in 0..<h { for x in 0..<w { base[y * w + x] = Float(luma[y * stride + x]) } }
        levels.append(Level(w: w, h: h, px: base))
        for _ in 1..<depth {
            let up = levels.last!
            let nw = up.w / 2, nh = up.h / 2
            let small = UnsafeMutablePointer<Float>.allocate(capacity: nw * nh)
            for y in 0..<nh {
                let a = up.px + 2 * y * up.w, b = a + up.w
                for x in 0..<nw { small[y * nw + x] = 0.25 * (a[2 * x] + a[2 * x + 1] + b[2 * x] + b[2 * x + 1]) }
            }
            levels.append(Level(w: nw, h: nh, px: small))
        }
    }

    deinit { for l in levels { l.px.deallocate() } }
}

enum Tracker {
    static let radius = 10

    /// The strongest corner of every square of a grid, so that points cover the whole picture.
    static func corners(_ level: Pyramid.Level, columns: Int = 26, rows: Int = 15) -> [SIMD2<Float>] {
        let w = level.w, h = level.h, p = level.px
        var found: [(SIMD2<Float>, Float)] = []
        let cw = w / columns, ch = h / rows
        for row in 0..<rows {
            for column in 0..<columns {
                var best: Float = 0, at = SIMD2<Float>()
                var y = max(row * ch, 16)
                while y < min((row + 1) * ch, h - 16) {
                    var x = max(column * cw, 16)
                    while x < min((column + 1) * cw, w - 16) {
                        var xx: Float = 0, yy: Float = 0, xy: Float = 0
                        for j in stride(from: -4, through: 4, by: 2) {
                            for i in stride(from: -4, through: 4, by: 2) {
                                let c = p + (y + j) * w + x + i
                                let gx = c[1] - c[-1], gy = c[w] - c[-w]
                                xx += gx * gx; yy += gy * gy; xy += gx * gy
                            }
                        }
                        let small = 0.5 * (xx + yy - ((xx - yy) * (xx - yy) + 4 * xy * xy).squareRoot())
                        if small > best { best = small; at = SIMD2(Float(x), Float(y)) }
                        x += 3
                    }
                    y += 3
                }
                if best > 60 { found.append((at, best)) }
            }
        }
        return found.map(\.0)
    }

    /// Finds where a point went, from the smallest picture to the full one. Nil when it cannot be trusted.
    static func follow(_ point: SIMD2<Float>, _ a: Pyramid, _ b: Pyramid, guess: SIMD2<Float>) -> SIMD2<Float>? {
        let r = radius, side = 2 * r + 1, n = side * side
        return withUnsafeTemporaryAllocation(of: Float.self, capacity: n * 3) { buffer -> SIMD2<Float>? in
            let patch = buffer.baseAddress!, dx = patch + n, dy = dx + n
            var move = guess / Float(1 << (a.levels.count - 1))
            for l in stride(from: a.levels.count - 1, through: 0, by: -1) {
                let la = a.levels[l], lb = b.levels[l]
                let s = 1 / Float(1 << l)
                let px = (point.x + 0.5) * s - 0.5, py = (point.y + 0.5) * s - 0.5
                func inside(_ x: Float, _ y: Float, _ v: Pyramid.Level) -> Bool {
                    x >= Float(r + 2) && y >= Float(r + 2) && x < Float(v.w - r - 3) && y < Float(v.h - r - 3)
                }
                guard inside(px, py, la) else { if l > 0 { move *= 2; continue }; return nil }
                let ix = Int(px), iy = Int(py), fx = px - Float(ix), fy = py - Float(iy)
                let w00 = (1 - fx) * (1 - fy), w10 = fx * (1 - fy), w01 = (1 - fx) * fy, w11 = fx * fy
                var xx: Float = 0, yy: Float = 0, xy: Float = 0, mean: Float = 0
                @inline(__always) func at(_ x: Int, _ y: Int) -> Float {
                    let c = la.px + y * la.w + x
                    return w00 * c[0] + w10 * c[1] + w01 * c[la.w] + w11 * c[la.w + 1]
                }
                var k = 0
                for j in -r...r {
                    for i in -r...r {
                        let x = ix + i, y = iy + j
                        let v = at(x, y)
                        let gx = 0.5 * (at(x + 1, y) - at(x - 1, y)), gy = 0.5 * (at(x, y + 1) - at(x, y - 1))
                        patch[k] = v; dx[k] = gx; dy[k] = gy; mean += v
                        xx += gx * gx; yy += gy * gy; xy += gx * gy
                        k += 1
                    }
                }
                mean /= Float(n)
                let det = xx * yy - xy * xy
                guard det > 1e-3 * (xx + yy) * (xx + yy), xx + yy > 1 else { if l > 0 { move *= 2; continue }; return nil }
                var left: Float = 0
                for _ in 0..<15 {
                    let qx = px + move.x, qy = py + move.y
                    guard inside(qx, qy, lb) else { if l > 0 { break }; return nil }
                    let jx = Int(qx), jy = Int(qy), gx = qx - Float(jx), gy = qy - Float(jy)
                    let u00 = (1 - gx) * (1 - gy), u10 = gx * (1 - gy), u01 = (1 - gx) * gy, u11 = gx * gy
                    var bx: Float = 0, by: Float = 0, sum: Float = 0, sx: Float = 0, sy: Float = 0
                    var k = 0
                    left = 0
                    for j in -r...r {
                        let c = lb.px + (jy + j) * lb.w + jx - r
                        for i in 0..<side {
                            let v = u00 * c[i] + u10 * c[i + 1] + u01 * c[lb.w + i] + u11 * c[lb.w + i + 1]
                            let d = patch[k] - v
                            bx += d * dx[k]; by += d * dy[k]; sum += d; sx += dx[k]; sy += dy[k]
                            left += d * d
                            k += 1
                        }
                    }
                    let shift = sum / Float(n)          // the light may change between frames
                    bx -= shift * sx; by -= shift * sy
                    left = left / Float(n) - shift * shift
                    let step = SIMD2((yy * bx - xy * by) / det, (xx * by - xy * bx) / det)
                    move += step
                    if step.x * step.x + step.y * step.y < 0.0004 * 0.0004 * 100 { break }
                }
                if l == 0 {
                    var spread: Float = 0
                    for k in 0..<n { spread += (patch[k] - mean) * (patch[k] - mean) }
                    guard left < 0.25 * spread / Float(n) + 2 else { return nil }
                    return point + move
                }
                move *= 2
            }
            return nil
        }
    }

    /// `shrink` 2 measures on a half size copy, which is enough for 4K. 1 for a small finished video.
    static func run(_ url: URL, limit: Int = .max, shrink: Int = 2) async throws -> (size: SIMD2<Double>, pairs: [[Match]]) {
        let asset = AVURLAsset(url: url)
        guard let track = try await asset.loadTracks(withMediaType: .video).first else { return (SIMD2(), []) }
        let size = try await track.load(.naturalSize)
        let w = Int(size.width) / shrink, h = Int(size.height) / shrink, back = Float(shrink), middle = (back - 1) / 2
        let reader = try AVAssetReader(asset: asset)
        let output = AVAssetReaderTrackOutput(track: track, outputSettings: [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_420YpCbCr8BiPlanarFullRange,
            kCVPixelBufferWidthKey as String: w, kCVPixelBufferHeightKey as String: h,
        ])
        output.alwaysCopiesSampleData = false
        reader.add(output)
        reader.startReading()
        var last: Pyramid?
        var guess = SIMD2<Float>()
        var pairs: [[Match]] = []
        var count = 0
        while count < limit, let sample = output.copyNextSampleBuffer() {
            guard let buffer = CMSampleBufferGetImageBuffer(sample) else { continue }
            CVPixelBufferLockBaseAddress(buffer, .readOnly)
            let now = Pyramid(luma: CVPixelBufferGetBaseAddressOfPlane(buffer, 0)!.assumingMemoryBound(to: UInt8.self),
                              stride: CVPixelBufferGetBytesPerRowOfPlane(buffer, 0), w: w, h: h, depth: 6)
            CVPixelBufferUnlockBaseAddress(buffer, .readOnly)
            if let last {
                let points = corners(last.levels[0])
                var found = [Match?](repeating: nil, count: points.count)
                let start = guess
                found.withUnsafeMutableBufferPointer { slots in
                    let slots = UncheckedBox(slots)
                    DispatchQueue.concurrentPerform(iterations: points.count) { i in
                        guard let there = follow(points[i], last, now, guess: start),
                              let again = follow(there, now, last, guess: points[i] - there) else { return }
                        let miss = again - points[i]
                        guard miss.x * miss.x + miss.y * miss.y < 0.15 * 0.15 else { return }
                        // to pixels of the full picture
                        slots.value[i] = Match(from: points[i] * back + middle, to: there * back + middle)
                    }
                }
                let good = found.compactMap { $0 }
                if good.count > 8 {
                    let xs = good.map { ($0.to.x - $0.from.x) / back }.sorted(), ys = good.map { ($0.to.y - $0.from.y) / back }.sorted()
                    guess = SIMD2(xs[xs.count / 2], ys[ys.count / 2])
                }
                pairs.append(good)
            }
            last = now
            count += 1
        }
        if reader.status == .failed { throw reader.error! }
        return (SIMD2(Double(size.width), Double(size.height)), pairs)
    }

    static func save(_ pairs: [[Match]], to url: URL) throws {
        var data = Data()
        for pair in pairs {
            withUnsafeBytes(of: Int32(pair.count)) { data.append(contentsOf: $0) }
            pair.withUnsafeBytes { data.append(contentsOf: $0) }
        }
        try data.write(to: url)
    }

    static func load(_ url: URL) throws -> [[Match]] {
        let data = try Data(contentsOf: url)
        var pairs: [[Match]] = [], at = 0
        while at + 4 <= data.count {
            let n = Int(data.withUnsafeBytes { $0.loadUnaligned(fromByteOffset: at, as: Int32.self) })
            at += 4
            pairs.append((0..<n).map { i in data.withUnsafeBytes { $0.loadUnaligned(fromByteOffset: at + i * 16, as: Match.self) } })
            at += n * 16
        }
        return pairs
    }
}

struct UncheckedBox<T>: @unchecked Sendable { let value: T; init(_ value: T) { self.value = value } }
