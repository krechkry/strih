import CoreImage
import CoreML
import Foundation
import os

/// Numbers that go with the model (constants.json from bench/magicmask/app_models.py): how tap and stroke points
/// become the model's prompt, and the time stamps of the memory.
struct MagicConstants: Decodable {
    let gaussian: [[Float]]          // 2 × 128
    let point_pos: [Float]           // 256
    let point_neg: [Float]
    let not_a_point: [Float]
    let maskmem_tpos: [[Float]]      // 7 × 64
    let mem_frames: Int              // 7
    let mem_tokens: Int              // 512
    let ptrs: Int                    // 16
    let ptr_tokens: Int              // 4
    let max_ptrs: Int                // 16

    static func load(_ url: URL) throws -> MagicConstants {
        let c = try JSONDecoder().decode(MagicConstants.self, from: Data(contentsOf: url))
        guard c.gaussian.count == 2, c.gaussian.allSatisfy({ $0.count == 128 }), c.point_pos.count == 256,
              c.point_neg.count == 256, c.not_a_point.count == 256, c.maskmem_tpos.count == c.mem_frames,
              c.maskmem_tpos.allSatisfy({ $0.count == 64 }), c.mem_tokens > 0, c.ptr_tokens * 64 == 256
        else { throw MagicTracker.Failure.broken }
        return c
    }

    var memLength: Int { mem_frames * mem_tokens + ptrs * ptr_tokens }

    /// One prompt point as the model sees it (x, y in 1024 space; label 1 keep, 0 remove, -1 none).
    func embed(x: Float, y: Float, label: Int) -> [Float] {
        if label == -1 { return not_a_point }
        let cx = (x + 0.5) / 1024 * 2 - 1, cy = (y + 0.5) / 1024 * 2 - 1
        var out = [Float](repeating: 0, count: 256)
        for j in 0..<128 {
            let v = (cx * gaussian[0][j] + cy * gaussian[1][j]) * 2 * .pi
            out[j] = sin(v)
            out[128 + j] = cos(v)
        }
        let add = label == 1 ? point_pos : point_neg
        for j in 0..<256 { out[j] += add[j] }
        return out
    }
}

/// EdgeTAM on Core ML, frame by frame: the same loop as `MagicTracker` in bench/magicmask/app_models.py (checked
/// there against Meta's own predictor: 98 to 99.9 % the same masks). One tracking run at a time.
final class MagicTracker: @unchecked Sendable {
    static let shared = MagicTracker()

    enum Failure: LocalizedError {
        case missing, broken, unsupported, memory
        var errorDescription: String? {
            switch self {
            case .missing: return loc("The Magic Mask model isn't downloaded.")
            case .broken: return loc("The Magic Mask model could not be loaded. Delete it in Storage and download it again.")
            case .unsupported: return loc("Magic Mask needs an iPhone with 6 GB of memory or more (iPhone 12 Pro, 13 Pro, 14 and newer).")
            case .memory: return loc("Not enough free memory for Magic Mask right now. Close other apps and try again.")
            }
        }
    }

    private let lock = NSLock()
    private let running = NSLock()   // one frame at a time (the painted-frame preview and an analysis never overlap)
    private var models: [String: MLModel] = [:]
    private var constants: MagicConstants?
    private let ctx = CIContext(options: [.cacheIntermediates: false])
    private var pool: CVPixelBufferPool?

    func unload() {
        lock.lock()
        models = [:]
        constants = nil
        lock.unlock()
    }

    /// Loads the four parts (first time on a phone: Core ML prepares them for the chip, can take a while).
    func load() throws -> ([String: MLModel], MagicConstants) {
        lock.lock()
        defer { lock.unlock() }
        if let constants, models.count == MagicMask.parts.count { return (models, constants) }
        guard MagicMask.supported else { throw Failure.unsupported }
        guard MagicMask.available else { throw Failure.missing }
        // the parts take about 300 MB while running: don't start without room for them (0: the Mac, where apps have
        // no such limit)
        let free = os_proc_available_memory()
        if free > 0, free < 450_000_000 { throw Failure.memory }
        do {
            let c = try MagicConstants.load(MagicMask.constantsURL)
            var m: [String: MLModel] = [:]
            for part in MagicMask.parts {
                let cfg = MLModelConfiguration()
                // the memory attention and the prompt heads (any number of points) run best on the GPU
                cfg.computeUnits = (part == "memory_attention" || part == "heads") ? .cpuAndGPU : .all
                m[part] = try MLModel(contentsOf: MagicMask.modelURL(part), configuration: cfg)
            }
            models = m
            constants = c
            return (m, c)
        } catch {
            models = [:]
            constants = nil
            throw Failure.broken
        }
    }

    // MARK: State of one tracking run

    /// What the model remembers: the painted frame (index 0) and the frames since, counted away from it.
    final class Memory {
        var mems: [Int: (mem: [Float], pos: [Float])] = [:]
        var ptrs: [Int: [Float]] = [:]
        func copy() -> Memory { let m = Memory(); m.mems = mems; m.ptrs = ptrs; return m }
    }

    // MARK: Steps

    /// The painted frame: the mask from the points (x, y in 0...1 on the upright picture), and the start of the memory.
    func prompt(_ image: CGImage, points: [(x: Double, y: Double, keep: Bool)], memory: Memory) throws -> [UInt8] {
        running.lock()
        defer { running.unlock() }
        let (m, c) = try load()
        let enc = try encode(image, m)
        var rows: [[Float]] = points.map { c.embed(x: Float($0.x * 1024), y: Float($0.y * 1024), label: $0.keep ? 1 : 0) }
        rows.append(c.embed(x: 0, y: 0, label: -1))
        let multi: Float = points.count == 1 ? 1 : 0
        let h = try heads(m, feat: enc.feat, enc: enc, sparse: rows, cond: 1, multi: multi)
        memory.mems[0] = try memEncode(m, feat: enc.feat, mask: h.mask, score: h.score, binarize: 1)
        memory.ptrs[0] = h.ptr
        return Self.bytes(h.mask)
    }

    /// Frame i (1, 2, … away from the painted frame) of a run of `total` frames.
    func step(_ image: CGImage, index i: Int, total: Int, memory: Memory) throws -> [UInt8] {
        running.lock()
        defer { running.unlock() }
        let (m, c) = try load()
        let enc = try encode(image, m)
        let L = c.memLength
        let mem = try MLMultiArray(shape: [NSNumber(value: L), 1, 64], dataType: .float32)
        let pos = try MLMultiArray(shape: [NSNumber(value: L), 1, 64], dataType: .float32)
        let bias = try MLMultiArray(shape: [1, 1, 1, NSNumber(value: L)], dataType: .float32)
        let mp = mem.dataPointer.assumingMemoryBound(to: Float.self)
        let pp = pos.dataPointer.assumingMemoryBound(to: Float.self)
        let bp = bias.dataPointer.assumingMemoryBound(to: Float.self)
        memset(mp, 0, L * 64 * 4)
        memset(pp, 0, L * 64 * 4)
        for k in 0..<L { bp[k] = -10000 }
        // the painted frame, then the last frames before this one (the oldest first)
        let slots = Self.memorySlots(index: i, frames: c.mem_frames)
        for (k, slot) in slots.enumerated() {
            guard let j = slot, let e = memory.mems[j] else { continue }
            let tpos = c.maskmem_tpos[c.mem_frames - Self.tpos(k) - 1]
            let a = k * c.mem_tokens
            for t in 0..<c.mem_tokens {
                for d in 0..<64 {
                    mp[(a + t) * 64 + d] = e.mem[t * 64 + d]
                    pp[(a + t) * 64 + d] = e.pos[t * 64 + d] + tpos[d]
                }
                bp[a + t] = 0
            }
        }
        // object pointers: the painted frame's, then the last frames' (newest first), 4 tokens each
        let a0 = c.mem_frames * c.mem_tokens
        for (k, j) in Self.pointerFrames(index: i, total: total, maxPtrs: c.max_ptrs).enumerated() where k < c.ptrs {
            guard let ptr = memory.ptrs[j] else { continue }
            let a = a0 + k * c.ptr_tokens
            for t in 0..<c.ptr_tokens {
                for d in 0..<64 { mp[(a + t) * 64 + d] = ptr[t * 64 + d] }
                bp[a + t] = 0
            }
        }
        let attn = try m["memory_attention"]!.prediction(from: MLDictionaryFeatureProvider(dictionary: [
            "feat": enc.feat, "memory": mem, "memory_pos": pos, "bias": bias]))
        guard let cf = attn.featureValue(for: "feat_mem")?.multiArrayValue else { throw Failure.broken }
        let h = try heads(m, feat: cf, enc: enc, sparse: [c.embed(x: 0, y: 0, label: -1), c.embed(x: 0, y: 0, label: -1)],
                          cond: 0, multi: 1)
        memory.mems[i] = try memEncode(m, feat: enc.feat, mask: h.mask, score: h.score, binarize: 0)
        memory.ptrs[i] = h.ptr
        // keep only what later frames can still use
        for j in memory.mems.keys where j > 0 && j < i - c.mem_frames { memory.mems[j] = nil }
        for j in memory.ptrs.keys where j > 0 && j < i - c.max_ptrs { memory.ptrs[j] = nil }
        return Self.bytes(h.mask)
    }

    /// Which remembered frame goes in each of the 7 memory slots for frame i: slot 0 the painted frame, slots 1...6
    /// the frames i-6 ... i-1 (nil: not there, like the first frames after the painted one).
    static func memorySlots(index i: Int, frames: Int = 7) -> [Int?] {
        [0] + (1..<frames).map { tpos in
            let j = i - (frames - tpos)
            return j > 0 ? j : nil
        }
    }

    static func tpos(_ slot: Int) -> Int { slot }

    /// Frames whose object pointer frame i sees: the painted one, then up to 15 before it (newest first).
    static func pointerFrames(index i: Int, total: Int, maxPtrs: Int = 16) -> [Int] {
        let maxp = min(total, maxPtrs)
        return [0] + (1..<max(1, maxp)).compactMap { d in i - d > 0 ? i - d : nil }
    }

    // MARK: Parts

    private struct Encoded { let feat: MLMultiArray; let hr0: MLMultiArray; let hr1: MLMultiArray }

    private func encode(_ image: CGImage, _ m: [String: MLModel]) throws -> Encoded {
        guard let pb = square(image) else { throw Failure.memory }
        let out = try m["encoder"]!.prediction(from: MLDictionaryFeatureProvider(dictionary: ["image": MLFeatureValue(pixelBuffer: pb)]))
        guard let f = out.featureValue(for: "feat")?.multiArrayValue, let a = out.featureValue(for: "hr0")?.multiArrayValue,
              let b = out.featureValue(for: "hr1")?.multiArrayValue else { throw Failure.broken }
        return Encoded(feat: f, hr0: a, hr1: b)
    }

    private func heads(_ m: [String: MLModel], feat: MLMultiArray, enc: Encoded, sparse rows: [[Float]], cond: Float,
                       multi: Float) throws -> (mask: [Float], ptr: [Float], score: Float) {
        let sp = try MLMultiArray(shape: [1, NSNumber(value: rows.count), 256], dataType: .float32)
        let p = sp.dataPointer.assumingMemoryBound(to: Float.self)
        for (r, row) in rows.enumerated() { for j in 0..<256 { p[r * 256 + j] = row[j] } }
        let out = try m["heads"]!.prediction(from: MLDictionaryFeatureProvider(dictionary: [
            "feat": feat, "hr0": enc.hr0, "hr1": enc.hr1, "sparse": sp,
            "cond": try Self.scalar(cond), "multi": try Self.scalar(multi)]))
        guard let mask = out.featureValue(for: "mask")?.multiArrayValue, let ptr = out.featureValue(for: "ptr")?.multiArrayValue,
              let score = out.featureValue(for: "score")?.multiArrayValue else { throw Failure.broken }
        return (Self.floats(mask), Self.floats(ptr), Self.floats(score).first ?? 0)
    }

    private func memEncode(_ m: [String: MLModel], feat: MLMultiArray, mask: [Float], score: Float,
                           binarize: Float) throws -> (mem: [Float], pos: [Float]) {
        let side = MagicMaskStore.side
        let ma = try MLMultiArray(shape: [1, 1, NSNumber(value: side), NSNumber(value: side)], dataType: .float32)
        let mp = ma.dataPointer.assumingMemoryBound(to: Float.self)
        for k in 0..<(side * side) { mp[k] = mask[k] }
        let sa = try MLMultiArray(shape: [1, 1], dataType: .float32)
        sa[0] = NSNumber(value: score)
        let out = try m["memory_encoder"]!.prediction(from: MLDictionaryFeatureProvider(dictionary: [
            "feat": feat, "mask": ma, "score": sa, "binarize": try Self.scalar(binarize)]))
        guard let mem = out.featureValue(for: "mem")?.multiArrayValue, let pos = out.featureValue(for: "mem_pos")?.multiArrayValue
        else { throw Failure.broken }
        return (Self.floats(mem), Self.floats(pos))
    }

    /// The frame squeezed to 1024 × 1024 (the model's own input: the whole picture, not cropped).
    private func square(_ image: CGImage) -> CVPixelBuffer? {
        if pool == nil {
            let attrs: [String: Any] = [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
                                        kCVPixelBufferWidthKey as String: 1024, kCVPixelBufferHeightKey as String: 1024,
                                        kCVPixelBufferIOSurfacePropertiesKey as String: [:] as [String: Any]]
            CVPixelBufferPoolCreate(nil, nil, attrs as CFDictionary, &pool)
        }
        guard let pool else { return nil }
        var pb: CVPixelBuffer?
        CVPixelBufferPoolCreatePixelBuffer(nil, pool, &pb)
        guard let pb else { return nil }
        let img = CIImage(cgImage: image)
        let e = img.extent
        let fitted = img.transformed(by: CGAffineTransform(scaleX: 1024 / e.width, y: 1024 / e.height))
        ctx.render(fitted, to: pb, bounds: CGRect(x: 0, y: 0, width: 1024, height: 1024), colorSpace: CGColorSpaceCreateDeviceRGB())
        return pb
    }

    // MARK: Helpers

    static func scalar(_ v: Float) throws -> MLMultiArray {
        let a = try MLMultiArray(shape: [1], dataType: .float32)
        a[0] = NSNumber(value: v)
        return a
    }

    static func floats(_ a: MLMultiArray) -> [Float] {
        let n = a.count
        switch a.dataType {
        case .float32:
            let p = a.dataPointer.assumingMemoryBound(to: Float.self)
            return Array(UnsafeBufferPointer(start: p, count: n))
        case .float16:
            let p = a.dataPointer.assumingMemoryBound(to: Float16.self)
            return (0..<n).map { Float(p[$0]) }
        default:
            return (0..<n).map { a[$0].floatValue }
        }
    }

    /// Mask logits to 0...255 (the model's own soft edge).
    static func bytes(_ logits: [Float]) -> [UInt8] {
        logits.map { x in
            let p = 1 / (1 + exp(-min(max(x, -30), 30)))
            return UInt8(min(255, max(0, (p * 255).rounded())))
        }
    }
}

// MARK: Analysis of a clip

enum MagicAnalysis {
    /// Frames are read this big (long side) and squeezed to 1024 × 1024 for the model.
    static let readSide: CGFloat = 1440
    static let rate = 30.0

    /// The mask on the painted frame only (shown while painting, before the clip is analyzed).
    static func promptMask(file: String, picks: MaskPicks) async throws -> [UInt8] {
        let image = try await Analyzer.still(file: file, at: picks.anchor, maxSide: readSide)
        return try MagicTracker.shared.prompt(image, points: MagicTrack.points(picks), memory: MagicTracker.Memory())
    }

    /// Follows the painted object from the painted frame to t1, then back to t0. Writes the cache file and returns
    /// what the mask keeps.
    static func analyze(file: String, from t0: Double, to t1: Double, picks: MaskPicks,
                        progress: @escaping @Sendable (Double) -> Void,
                        isCancelled: @escaping @Sendable () -> Bool) async throws -> MagicTrack {
        let tracker = MagicTracker.shared
        _ = try tracker.load()
        let anchor = min(max(picks.anchor, t0), t1)
        let points = MagicTrack.points(picks)
        let expected = max(1.0, (t1 - t0) * rate)
        var done = 0.0
        var out: [(Double, [UInt8])] = []

        // forward from the painted frame (its own frame first: the prompt)
        let forward = MagicTracker.Memory()
        var start: MagicTracker.Memory?
        var i = 0
        let totalFwd = Int(((t1 - anchor) * rate).rounded()) + 1
        try await Analyzer.readFrames(file: file, from: max(t0, anchor - 0.5 / rate), to: t1, maxSide: readSide, rate: rate,
                                      isCancelled: isCancelled) { t, cg in
            if start == nil {
                guard t + 0.5 / rate >= anchor else { return }
                out.append((t, try tracker.prompt(cg, points: points, memory: forward)))
                start = forward.copy()
            } else {
                i += 1
                out.append((t, try tracker.step(cg, index: i, total: totalFwd, memory: forward)))
            }
            done += 1
            progress(min(0.99, done / expected))
        }
        guard let first = out.first, let back = start else { throw CompositionBuilder.err("Could not read the clip.") }
        // backward, half a second at a time (read forward, followed in reverse)
        let totalBack = Int(((first.0 - t0) * rate).rounded()) + 1
        var j = 0
        var chunkEnd = first.0
        while chunkEnd - t0 > 0.5 / rate {
            let chunkStart = max(t0, chunkEnd - 0.5)
            var frames: [(Double, CGImage)] = []
            try await Analyzer.readFrames(file: file, from: chunkStart, to: chunkEnd, maxSide: readSide, rate: rate,
                                          isCancelled: isCancelled) { t, cg in
                if t < chunkEnd - 1e-3 { frames.append((t, cg)) }
            }
            if frames.isEmpty { break }
            for (t, cg) in frames.reversed() {
                if isCancelled() { throw CancellationError() }
                j += 1
                out.append((t, try autoreleasepool { try tracker.step(cg, index: j, total: totalBack, memory: back) }))
                done += 1
                progress(min(0.99, done / expected))
            }
            chunkEnd = frames[0].0
            if chunkStart <= t0 { break }
        }
        out.sort { $0.0 < $1.0 }
        let id = UUID().uuidString
        try MagicMaskStore.shared.save(id: id, times: out.map(\.0), masks: out.map(\.1))
        progress(1)
        return MagicTrack(id: id, file: file, prompt: MagicTrack.promptKey(picks), t0: t0, t1: t1, frames: out.count)
    }
}
