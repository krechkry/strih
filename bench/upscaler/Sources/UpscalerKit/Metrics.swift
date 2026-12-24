import Accelerate
import Foundation

/// How close a picture is to the original, and how much a video shimmers.
public enum Measure {
    /// Likeness of two brightness planes.
    public struct Likeness: Codable {
        /// Signal to error in dB (higher = closer, dot by dot).
        public var psnr: Double
        /// Structure, 0...1 (1 = the same).
        public var ssim: Double
        /// Amount of fine detail against the original (1 = as much, more = sharpened or invented).
        public var detail: Double
        /// How much of the fine detail sits where the original has it (0...1).
        public var match: Double
    }

    public static func likeness(_ a: [Float], _ original: [Float], w: Int, h: Int) -> Likeness {
        let n = vDSP_Length(w * h)
        var d = [Float](repeating: 0, count: w * h), mse: Float = 0
        vDSP_vsub(a, 1, original, 1, &d, 1, n)
        vDSP_measqv(d, 1, &mse, n)

        // SSIM with a Gaussian window (sigma 1.5)
        func product(_ x: [Float], _ y: [Float]) -> [Float] {
            var o = x
            vDSP_vmul(x, 1, y, 1, &o, 1, n)
            return o
        }
        let ma = blurred(a, w, h, 1.5), mb = blurred(original, w, h, 1.5)
        let aa = blurred(product(a, a), w, h, 1.5), bb = blurred(product(original, original), w, h, 1.5), ab = blurred(product(a, original), w, h, 1.5)
        let c1: Float = 0.0001, c2: Float = 0.0009
        var ssim = 0.0
        for i in 0..<(w * h) {
            let sa = aa[i] - ma[i] * ma[i], sb = bb[i] - mb[i] * mb[i], sab = ab[i] - ma[i] * mb[i]
            ssim += Double(((2 * ma[i] * mb[i] + c1) * (2 * sab + c2)) / ((ma[i] * ma[i] + mb[i] * mb[i] + c1) * (sa + sb + c2)))
        }
        // fine detail: what a small blur takes away
        var fa = a, fb = original, ea: Float = 0, eb: Float = 0, e: Float = 0
        vDSP_vsub(ma, 1, a, 1, &fa, 1, n)
        vDSP_vsub(mb, 1, original, 1, &fb, 1, n)
        vDSP_measqv(fa, 1, &ea, n)
        vDSP_measqv(fb, 1, &eb, n)
        vDSP_dotpr(fa, 1, fb, 1, &e, n)
        let shared = Double(e) / Double(n) / max((Double(ea) * Double(eb)).squareRoot(), 1e-12)
        return Likeness(psnr: 10 * log10(1 / max(Double(mse), 1e-12)), ssim: ssim / Double(w * h),
                        detail: (Double(ea) / max(Double(eb), 1e-12)).squareRoot(), match: shared)
    }

    public static func blurred(_ p: [Float], _ w: Int, _ h: Int, _ sigma: Double) -> [Float] {
        let r = Int((sigma * 3).rounded(.up))
        var k = (-r...r).map { Float(exp(-Double($0 * $0) / (2 * sigma * sigma))) }
        let sum = k.reduce(0, +)
        k = k.map { $0 / sum }
        var out = p
        p.withUnsafeBufferPointer { s in
            out.withUnsafeMutableBufferPointer { d in
                var a = vImage_Buffer(data: UnsafeMutableRawPointer(mutating: s.baseAddress!), height: vImagePixelCount(h), width: vImagePixelCount(w), rowBytes: w * 4)
                var b = vImage_Buffer(data: d.baseAddress!, height: vImagePixelCount(h), width: vImagePixelCount(w), rowBytes: w * 4)
                vImageSepConvolve_PlanarF(&a, &b, nil, 0, 0, k, UInt32(k.count), k, UInt32(k.count), 0, 0, vImage_Flags(kvImageEdgeExtend))
            }
        }
        return out
    }

    /// Shimmer of a video, fed frame by frame. Only the places that stand still count: there every change between
    /// two frames is shimmer or noise, not movement. In steps of 0...255.
    public final class Shimmer {
        private let w: Int, h: Int
        private var before: [Float]?
        private var sum = 0.0, count = 0.0

        public init(w: Int, h: Int) {
            self.w = w
            self.h = h
        }

        /// `still`: 1 where the scene stands between the last frame and this one.
        public func add(_ y: [Float], still: [Float]) {
            defer { before = y }
            guard let b = before else { return }
            var s: Float = 0, c: Float = 0
            let n = vDSP_Length(w * h)
            var d = y
            vDSP_vsub(b, 1, y, 1, &d, 1, n)
            vDSP_vabs(d, 1, &d, 1, n)
            vDSP_dotpr(d, 1, still, 1, &s, n)
            vDSP_sve(still, 1, &c, n)
            sum += Double(s)
            count += Double(c)
        }

        public var value: Double { count > 0 ? sum / count * 255 : .nan }
        /// Share of the picture that stood still.
        public var share: Double { before == nil ? 0 : count }
    }

    /// Where two frames of the scene are the same apart from noise (judged on heavily blurred brightness).
    public static func still(_ a: [Float], _ b: [Float], w: Int, h: Int) -> [Float] {
        let x = blurred(a, w, h, 4), y = blurred(b, w, h, 4)
        return (0..<(w * h)).map { abs(x[$0] - y[$0]) < 0.004 ? 1 : 0 }
    }
}

/// Memory of this process, the way Xcode shows it.
public enum Memory {
    private static func info() -> task_vm_info_data_t {
        var i = task_vm_info_data_t()
        var n = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<natural_t>.size)
        _ = withUnsafeMutablePointer(to: &i) { p in
            p.withMemoryRebound(to: integer_t.self, capacity: Int(n)) { task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &n) }
        }
        return i
    }

    public static var now: Double { Double(info().phys_footprint) / 1_048_576 }
    public static var peak: Double { Double(info().ledger_phys_footprint_peak) / 1_048_576 }
}
