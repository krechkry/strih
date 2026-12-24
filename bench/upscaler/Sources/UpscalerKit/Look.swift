import Foundation

/// The colour cube of the app in the smallest form SLog3.swift needs (the file itself is linked from the app, so
/// the conversion here is the one the app does).
struct CubeLUT {
    let size: Int
    let data: [Float]

    static func parse(_ text: String) -> CubeLUT? {
        var size = 0
        var data: [Float] = []
        for line in text.split(whereSeparator: \.isNewline) {
            if line.hasPrefix("LUT_3D_SIZE") { size = Int(line.split(separator: " ")[1]) ?? 0 }
            let v = line.split(separator: " ").compactMap { Float($0) }
            if v.count == 3, line.first.map({ $0.isNumber || $0 == "-" }) == true { data += v + [1] }
        }
        return size > 1 && data.count == size * size * size * 4 ? CubeLUT(size: size, data: data) : nil
    }

    static func make(_ n: Int, _ f: ([Double]) -> (Double, Double, Double)) -> CubeLUT {
        var d: [Float] = []
        d.reserveCapacity(n * n * n * 4)
        let s = 1 / Double(n - 1)
        for b in 0..<n { for g in 0..<n { for r in 0..<n {
            let o = f([Double(r) * s, Double(g) * s, Double(b) * s])
            d += [Float(min(max(o.0, 0), 1)), Float(min(max(o.1, 0), 1)), Float(min(max(o.2, 0), 1)), 1]
        } } }
        return CubeLUT(size: n, data: d)
    }

    func sample(_ r: Double, _ g: Double, _ b: Double) -> (Double, Double, Double) {
        let o = data.withUnsafeBufferPointer { CubeLUT.read($0.baseAddress!, size, Float(r), Float(g), Float(b)) }
        return (Double(o.0), Double(o.1), Double(o.2))
    }

    static func read(_ d: UnsafePointer<Float>, _ n: Int, _ r: Float, _ g: Float, _ b: Float) -> (Float, Float, Float) {
        let top = Float(n - 1)
        let x = min(max(r, 0), 1) * top, y = min(max(g, 0), 1) * top, z = min(max(b, 0), 1) * top
        let i = min(Int(x), n - 2), j = min(Int(y), n - 2), k = min(Int(z), n - 2)
        let fx = x - Float(i), fy = y - Float(j), fz = z - Float(k)
        var o: (Float, Float, Float) = (0, 0, 0)
        for c in 0..<8 {
            let a = c & 1, bb = (c >> 1) & 1, e = c >> 2
            let weight = (a == 1 ? fx : 1 - fx) * (bb == 1 ? fy : 1 - fy) * (e == 1 ? fz : 1 - fz)
            let at = (((k + e) * n + j + bb) * n + i + a) * 4
            o.0 += weight * d[at]; o.1 += weight * d[at + 1]; o.2 += weight * d[at + 2]
        }
        return o
    }
}

/// S-Log3 (S-Gamut3.Cine) to a normal picture with one of the app's looks.
public struct LogLook: @unchecked Sendable {
    let cube: CubeLUT

    public init(cubeFile: URL) throws {
        guard let look = CubeLUT.parse(try String(contentsOf: cubeFile, encoding: .utf8)) else { throw Trouble("LUT nejde přečíst") }
        cube = SLog3.lut(.cine, look: look, neutral: cubeFile.lastPathComponent.contains("Neutral"))
    }

    public func apply(_ p: Picture) -> Picture {
        var red = p.planes[0], green = p.planes[1], blue = p.planes[2]
        let n = cube.size, w = p.w
        cube.data.withUnsafeBufferPointer { c in
            red.withUnsafeMutableBufferPointer { r in green.withUnsafeMutableBufferPointer { g in blue.withUnsafeMutableBufferPointer { b in
                nonisolated(unsafe) let c = c.baseAddress!, r = r.baseAddress!, g = g.baseAddress!, b = b.baseAddress!
                DispatchQueue.concurrentPerform(iterations: p.h) { y in
                    for i in (y * w)..<((y + 1) * w) {
                        let o = CubeLUT.read(c, n, r[i], g[i], b[i])
                        r[i] = o.0; g[i] = o.1; b[i] = o.2
                    }
                }
            } } }
        }
        return Picture(w: p.w, h: p.h, planes: [red, green, blue])
    }
}
