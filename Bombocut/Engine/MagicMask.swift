import Combine
import Compression
import CoreImage
import CoreML
import Foundation
import ZIPFoundation

/// Magic Mask: tap or paint over anything on one frame, and it is followed through the whole clip with a memory of
/// the frames before (it comes back after leaving the picture or hiding behind something). The model is EdgeTAM
/// (Meta, Apache 2.0) converted to Core ML for BOMBOCUT (bench/magicmask), an optional download of about 28 MB from
/// our GitHub release (krechkry/bombo-models), checked by size and SHA-256. Nothing leaves the phone.
///
/// The clip is analyzed once (`MagicAnalysis`), the masks go to a cache file (`MagicMaskStore`), and the preview
/// and the export read them from there by source time, so speed changes and keyframes never need a new analysis.
enum MagicMask {
    nonisolated static let version = "edgetam-v1"
    /// Shown in the app. Off in 1.5 (Krystof 2026-12-14: "Magic mask dej zatím pryč. Není to blízko hotovému."):
    /// no Magic Mask pill, no download, no Storage row, no credit. The code stays for 1.6. A project that
    /// already has a Magic Mask keeps showing its analyzed mask and can switch it to another kind or off.
    nonisolated static let enabled = false
    nonisolated static let manifestURL =
        URL(string: "https://github.com/krechkry/bombo-models/releases/download/magicmask-edgetam-v1/manifest.json")!
    static var sizeLabel: String { loc("about 28 MB") }
    nonisolated static let parts = ["encoder", "heads", "memory_encoder", "memory_attention"]

    nonisolated static var folder: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("MagicMask", isDirectory: true)
    }
    /// Where the download lands; unpacked, compiled and removed once it's complete.
    nonisolated static var downloads: URL { folder.appendingPathComponent("download", isDirectory: true) }
    nonisolated static var compiled: URL { folder.appendingPathComponent("compiled", isDirectory: true) }
    nonisolated static func modelURL(_ part: String) -> URL { compiled.appendingPathComponent("\(part).mlmodelc", isDirectory: true) }
    nonisolated static var constantsURL: URL { compiled.appendingPathComponent("constants.json") }

    /// The model is on the phone, complete, and usable.
    nonisolated static var available: Bool {
        let fm = FileManager.default
        return !DownloadSpec.magicMask.unfinished && fm.fileExists(atPath: constantsURL.path)
            && parts.allSatisfy { fm.fileExists(atPath: modelURL($0).path) }
    }

    /// iPhones with 4 GB of memory (iPhone 12, 13, 13 mini, SE) can't hold the model next to the editor: Magic Mask
    /// is offered from 6 GB (iPhone 12 Pro, 13 Pro, 14 and newer). They report a little under their size.
    nonisolated static var supported: Bool { supported(memory: ProcessInfo.processInfo.physicalMemory) }
    nonisolated static func supported(memory: UInt64) -> Bool { memory >= 5_000_000_000 }

    /// The last step of the download: unpacks the zip, compiles the four parts for this phone, keeps the constants.
    @MainActor
    static func install() async throws {
        try await Task.detached(priority: .userInitiated) {
            let fm = FileManager.default
            let zip = downloads.appendingPathComponent("\(version).zip")
            let unpacked = downloads.appendingPathComponent("unpacked", isDirectory: true)
            try? fm.removeItem(at: unpacked)
            try fm.createDirectory(at: unpacked, withIntermediateDirectories: true)
            try fm.unzipItem(at: zip, to: unpacked)
            try fm.createDirectory(at: compiled, withIntermediateDirectories: true)
            for part in parts {
                let pkg = unpacked.appendingPathComponent("\(part).mlpackage", isDirectory: true)
                let tmp = try await MLModel.compileModel(at: pkg)
                let dest = modelURL(part)
                try? fm.removeItem(at: dest)
                do { try fm.moveItem(at: tmp, to: dest) } catch { try fm.copyItem(at: tmp, to: dest); try? fm.removeItem(at: tmp) }
            }
            try? fm.removeItem(at: constantsURL)
            try fm.copyItem(at: unpacked.appendingPathComponent("constants.json"), to: constantsURL)
            _ = try MagicConstants.load(constantsURL)   // a broken file fails here, not on first use
            try? fm.removeItem(at: downloads)
            var root = folder
            var v = URLResourceValues()
            v.isExcludedFromBackup = true
            try? root.setResourceValues(v)
        }.value
        MagicTracker.shared.unload()
    }

    /// Delete the model (Storage). Masks already analyzed stay: they live in the cache, not in the model.
    @MainActor
    static func remove() {
        ModelDownload.magicMask.discard()
        MagicTracker.shared.unload()
        try? FileManager.default.removeItem(at: folder)
        MagicMaskModel.shared.refresh()
    }
}

/// The download's state for the Mask panel and Storage.
@MainActor
final class MagicMaskModel: ObservableObject {
    static let shared = MagicMaskModel()

    enum State: Equatable {
        case missing, ready
        case downloading(Double)
        case preparing
        case paused(Double)
        case failed
    }

    @Published private(set) var state: State = .missing
    @Published private(set) var waitingForNetwork = false
    private var watch: AnyCancellable?

    private init() {
        refresh()
        let d = ModelDownload.magicMask
        watch = d.$phase.combineLatest(d.$fraction).receive(on: RunLoop.main).sink { [weak self] phase, f in
            self?.follow(phase, f)
        }
    }

    func refresh() { state = MagicMask.available ? .ready : .missing }

    private func follow(_ phase: ModelDownload.Phase, _ f: Double) {
        waitingForNetwork = phase == .waitingForNetwork
        switch phase {
        case .idle: refresh()
        case .listing, .running, .waitingForNetwork: state = .downloading(f)
        case .finishing: state = .preparing
        case .paused: state = .paused(f)
        case .done: refresh()
        case .failed: state = .failed
        }
    }

    var isReady: Bool { state == .ready }
    var inProgress: Bool {
        switch state {
        case .downloading, .paused, .preparing: return true
        default: return false
        }
    }

    func start() {
        if case .paused = state { ModelDownload.magicMask.resume(); return }
        if case .failed = state { ModelDownload.magicMask.resume(); return }
        Task { try? await ModelDownload.magicMask.run() }
    }

    func pause() { ModelDownload.magicMask.pause() }
}

// MARK: The analysis a mask keeps

/// What was analyzed for a Magic Mask: which footage, from which strokes, which source seconds. The masks themselves
/// are in the cache file `id`.
struct MagicTrack: Codable, Hashable {
    var extra = Extra()
    var id: String
    var file: String
    var prompt: String          // `MagicTrack.promptKey` of the strokes it started from
    var t0: Double              // source seconds analyzed
    var t1: Double
    var frames: Int

    enum State: Equatable {
        case none       // not analyzed yet
        case ready      // the masks cover what plays
        case stale      // painted again, other footage, or trimmed longer than what was analyzed
    }

    /// Half a frame of slack at both ends (the first frame read can start a little after the in point).
    static let reach = 0.08

    static func state(_ track: MagicTrack?, file: String, t0: Double, t1: Double, prompt: String) -> State {
        guard let track else { return .none }
        if track.file != file || track.prompt != prompt { return .stale }
        if t0 < track.t0 - reach || t1 > track.t1 + reach { return .stale }
        return .ready
    }

    /// The strokes as a short stable key (anchor frame and every point): painting again makes a new key.
    static func promptKey(_ picks: MaskPicks?) -> String {
        guard let picks, !picks.isEmpty else { return "" }
        var s = String(format: "%.3f", picks.anchor)
        for st in picks.strokes {
            s += st.add ? "+" : "-"
            s += st.xy.map { String(format: "%.4f", $0) }.joined(separator: ",")
        }
        // FNV-1a, 64 bit: stable across launches (Swift's hashValue is not)
        var h: UInt64 = 0xcbf29ce484222325
        for b in s.utf8 { h = (h ^ UInt64(b)) &* 0x100000001b3 }
        return String(format: "%016llx", h)
    }

    /// The two analyzed frames around source time s and how far between them (0 = the first). nil when s is
    /// outside what was analyzed.
    static func lookup(_ times: [Double], _ s: Double) -> (lo: Int, hi: Int, f: Double)? {
        guard let first = times.first, let last = times.last, s >= first - reach, s <= last + reach else { return nil }
        if s <= first { return (0, 0, 0) }
        if s >= last { return (times.count - 1, times.count - 1, 0) }
        var lo = 0, hi = times.count - 1
        while hi - lo > 1 {
            let mid = (lo + hi) / 2
            if times[mid] <= s { lo = mid } else { hi = mid }
        }
        let span = times[hi] - times[lo]
        return (lo, hi, span > 0 ? (s - times[lo]) / span : 0)
    }

    /// Prompt points for the model from the strokes: x, y in 0...1 on the upright picture, keep or remove. At most
    /// `limit` (evenly picked, keep and remove alike).
    static func points(_ picks: MaskPicks, limit: Int = 64) -> [(x: Double, y: Double, keep: Bool)] {
        var all: [(Double, Double, Bool)] = []
        for st in picks.strokes {
            for i in stride(from: 0, to: st.xy.count - 1, by: 2) { all.append((st.xy[i], st.xy[i + 1], st.add)) }
        }
        guard all.count > limit else { return all.map { (x: $0.0, y: $0.1, keep: $0.2) } }
        return (0..<limit).map { k in
            let p = all[Int((Double(k) + 0.5) * Double(all.count) / Double(limit))]
            return (x: p.0, y: p.1, keep: p.2)
        }
    }
}

// MARK: The cache of analyzed masks

/// Analyzed masks on disk (Application Support, kept like the project: the system never clears it), one file per
/// analysis: "BMM1", count, side, the source times, then every 256 × 256 mask compressed (LZFSE). Masks are kept
/// compressed in memory too (a minute of video is a few MB) and opened per frame.
final class MagicMaskStore: @unchecked Sendable {
    static let shared = MagicMaskStore()
    static let side = 256

    private let lock = NSLock()
    private var loaded: [String: Entry] = [:]
    private var order: [String] = []
    private var prompts: [String: [UInt8]] = [:]   // the mask on the painted frame, before any analysis

    struct Entry {
        var times: [Double]
        var blobs: [Data]
    }

    static var folder: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("MagicMaskCache", isDirectory: true)
    }

    static func url(_ id: String) -> URL { folder.appendingPathComponent("\(id).bmm") }

    // MARK: Writing and reading

    static func encode(times: [Double], masks: [[UInt8]]) -> Data {
        var d = Data("BMM1".utf8)
        func put<T>(_ v: T) { withUnsafeBytes(of: v) { d.append(contentsOf: $0) } }
        put(UInt32(times.count).littleEndian)
        put(UInt32(side).littleEndian)
        for t in times { put(t.bitPattern.littleEndian) }
        let blobs = masks.map { compress($0) }
        for b in blobs { put(UInt32(b.count).littleEndian) }
        for b in blobs { d.append(b) }
        return d
    }

    static func decode(_ d: Data) -> Entry? {
        guard d.count >= 12, d.prefix(4) == Data("BMM1".utf8) else { return nil }
        var at = 4
        func get32() -> UInt32? {
            guard at + 4 <= d.count else { return nil }
            var v: UInt32 = 0
            _ = withUnsafeMutableBytes(of: &v) { d.copyBytes(to: $0, from: (d.startIndex + at)..<(d.startIndex + at + 4)) }
            at += 4
            return UInt32(littleEndian: v)
        }
        guard let n = get32(), let s = get32(), s == UInt32(side), n < 1_000_000 else { return nil }
        var times: [Double] = []
        for _ in 0..<n {
            guard at + 8 <= d.count else { return nil }
            var v: UInt64 = 0
            _ = withUnsafeMutableBytes(of: &v) { d.copyBytes(to: $0, from: (d.startIndex + at)..<(d.startIndex + at + 8)) }
            at += 8
            times.append(Double(bitPattern: UInt64(littleEndian: v)))
        }
        var sizes: [Int] = []
        for _ in 0..<n { guard let c = get32() else { return nil }; sizes.append(Int(c)) }
        var blobs: [Data] = []
        for c in sizes {
            guard at + c <= d.count else { return nil }
            blobs.append(d.subdata(in: (d.startIndex + at)..<(d.startIndex + at + c)))
            at += c
        }
        return Entry(times: times, blobs: blobs)
    }

    static func compress(_ m: [UInt8]) -> Data {
        (try? (Data(m) as NSData).compressed(using: .lzfse) as Data) ?? Data(m)
    }

    static func decompress(_ b: Data) -> [UInt8]? {
        let count = side * side
        if b.count == count { return [UInt8](b) }
        guard let d = try? (b as NSData).decompressed(using: .lzfse) as Data, d.count == count else { return nil }
        return [UInt8](d)
    }

    func save(id: String, times: [Double], masks: [[UInt8]]) throws {
        let fm = FileManager.default
        try fm.createDirectory(at: Self.folder, withIntermediateDirectories: true)
        try Self.encode(times: times, masks: masks).write(to: Self.url(id), options: .atomic)
        lock.lock()
        loaded[id] = nil
        lock.unlock()
    }

    private func entry(_ id: String) -> Entry? {
        lock.lock()
        defer { lock.unlock() }
        if let e = loaded[id] { return e }
        guard let d = try? Data(contentsOf: Self.url(id), options: .mappedIfSafe), let e = Self.decode(d) else { return nil }
        loaded[id] = e
        order.removeAll { $0 == id }
        order.append(id)
        while order.count > 6 { loaded[order.removeFirst()] = nil }
        return e
    }

    func has(_ id: String) -> Bool { FileManager.default.fileExists(atPath: Self.url(id).path) }

    func setPrompt(_ key: String, _ mask: [UInt8]) {
        lock.lock()
        prompts[key] = mask
        if prompts.count > 8 { prompts.removeValue(forKey: prompts.keys.first { $0 != key } ?? key) }
        lock.unlock()
    }

    func hasPrompt(_ key: String) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        return prompts[key] != nil
    }

    // MARK: The mask for a frame

    /// The 256 × 256 mask (0...255) of a Magic Mask at source time s: from the analysis when it covers s and comes
    /// from the current strokes, otherwise the painted frame's own mask. nil when there is none for this moment.
    func bytes(_ m: SubjectMask, at s: Double) -> [UInt8]? {
        guard let picks = m.picks, !picks.isEmpty else { return nil }
        let key = MagicTrack.promptKey(picks)
        if let t = m.magic, t.prompt == key, let e = entry(t.id), let (lo, hi, f) = MagicTrack.lookup(e.times, s) {
            guard let a = Self.decompress(e.blobs[lo]) else { return nil }
            if hi == lo || f < 0.02 { return a }
            guard let b = Self.decompress(e.blobs[hi]) else { return a }
            if f > 0.98 { return b }
            var out = a
            let w = Float(f)
            for i in 0..<out.count { out[i] = UInt8(Float(a[i]) + (Float(b[i]) - Float(a[i])) * w + 0.5) }
            return out
        }
        guard abs(s - picks.anchor) < 0.05 else { return nil }
        lock.lock()
        defer { lock.unlock() }
        return prompts[key]
    }

    /// The mask stretched over `frame` (the upright source picture), like Vision's masks.
    func mask(_ m: SubjectMask, at s: Double, frame: CGRect) -> CIImage? {
        guard let b = bytes(m, at: s), let pb = Self.buffer(b) else { return nil }
        return SubjectMasker.fitted(pb, frame: frame)
    }

    static func buffer(_ b: [UInt8]) -> CVPixelBuffer? {
        var pb: CVPixelBuffer?
        let attrs = [kCVPixelBufferIOSurfacePropertiesKey as String: [:] as [String: Any]] as CFDictionary
        guard CVPixelBufferCreate(nil, side, side, kCVPixelFormatType_OneComponent8, attrs, &pb) == kCVReturnSuccess,
              let pb else { return nil }
        CVPixelBufferLockBaseAddress(pb, [])
        defer { CVPixelBufferUnlockBaseAddress(pb, []) }
        guard let base = CVPixelBufferGetBaseAddress(pb) else { return nil }
        let bpr = CVPixelBufferGetBytesPerRow(pb)
        b.withUnsafeBytes { src in
            for y in 0..<side { memcpy(base + y * bpr, src.baseAddress! + y * side, side) }
        }
        return pb
    }
}
