import Foundation

/// The tracks of an MP4 or MOV that matter here, the picture and the notes of the camera beside it, and single samples of
/// them. Reads the index and the samples somebody asks for, never the whole file: a shot can be tens of minutes long and
/// its sound alone has a hundred thousand samples a second.
final class CameraFile: @unchecked Sendable {
    struct Track {
        var handler = ""
        var format = ""
        var width = 0
        var height = 0
        /// How many samples there are, and how long they are together (seconds).
        var count = 0
        var duration = 0.0
        fileprivate var scale = 1.0
        // where its tables lie in the index
        fileprivate var sizes = 0, chunks = 0, rules = 0, times = 0
        fileprivate var wide = false
    }

    enum Problem: Error, CustomStringConvertible {
        case notAnMP4
        case damaged(String)

        var description: String {
            switch self {
            case .notAnMP4: return "not an MP4 or MOV file"
            case .damaged(let what): return "damaged index: \(what)"
            }
        }
    }

    /// Pictures and timed notes. Sound is left out.
    private(set) var tracks: [Track] = []
    /// The camera's own XML next to the index (model, lens, recording format), when there is one.
    private(set) var cameraXML: String?
    private let index: CameraBytes
    private let file: Int32

    init(url: URL) throws {
        file = open(url.path, O_RDONLY)
        guard file >= 0 else { throw CocoaError(.fileReadNoPermission) }
        let end = Int(lseek(file, 0, SEEK_END))
        var position = 0, moov: CameraBytes?
        while position + 8 <= end {
            guard let head = CameraFile.read(file, position, min(16, end - position)).map(CameraBytes.init) else { break }
            var size = Int(head.u32(0)), headSize = 8
            let kind = head.fourCC(4)
            if size == 1 {
                guard head.count >= 16 else { break }
                size = Int(clamping: head.u64(8))
                headSize = 16
            } else if size == 0 {
                size = end - position
            }
            guard size >= headSize, size <= end - position else { break }
            if kind == "moov" {
                moov = CameraFile.read(file, position + headSize, size - headSize).map(CameraBytes.init)
            } else if kind == "meta", size < 1 << 22, let text = CameraFile.read(file, position + headSize, size - headSize).map({ String(decoding: $0, as: UTF8.self) }) {
                if let start = text.range(of: "<?xml"), let stop = text.range(of: "</NonRealTimeMeta>") {
                    cameraXML = String(text[start.lowerBound..<stop.upperBound])
                }
            }
            position += size
        }
        guard let moov else { close(file); throw Problem.notAnMP4 }
        index = moov
        tracks = moov.boxes(0, moov.count).filter { $0.kind == "trak" }.compactMap(track)
    }

    deinit { close(file) }

    private static func read(_ file: Int32, _ offset: Int, _ count: Int) -> [UInt8]? {
        guard count >= 0, offset >= 0 else { return nil }
        var done = 0
        let bytes = [UInt8](unsafeUninitializedCapacity: count) { to, n in
            while done < count {
                let got = pread(file, to.baseAddress! + done, count - done, off_t(offset + done))
                if got <= 0 { break }
                done += got
            }
            n = done
        }
        return done == count ? bytes : nil
    }

    // MARK: Samples

    /// Goes through the samples of a track that begin in `part` (seconds, all of them when nil), at most `limit`, one after
    /// another: which one it is, when it begins, and its bytes.
    func each(_ track: Track, part: ClosedRange<Double>? = nil, limit: Int = .max, _ go: (Int, Double, [UInt8]) throws -> Void) throws {
        let chunkCount = track.chunks > 0 ? Int(index.u32(track.chunks + 4)) : 0, ruleCount = track.rules > 0 ? Int(index.u32(track.rules + 4)) : 0
        let runs = track.times > 0 ? Int(index.u32(track.times + 4)) : 0, fixed = track.sizes > 0 ? Int(index.u32(track.sizes + 4)) : 0
        guard ruleCount > 0 else { return }
        var next = 0, ticks = 0, run = 0, left = runs > 0 ? Int(index.u32(track.times + 8)) : 0, rule = 0, taken = 0
        for chunk in 0..<chunkCount {
            while rule + 1 < ruleCount, Int(index.u32(track.rules + 8 + (rule + 1) * 12)) <= chunk + 1 { rule += 1 }
            var offset = track.wide ? Int(clamping: index.u64(track.chunks + 8 + chunk * 8)) : Int(index.u32(track.chunks + 8 + chunk * 4))
            for _ in 0..<Int(index.u32(track.rules + 12 + rule * 12)) {
                guard next < track.count, taken < limit else { return }
                while left == 0, run + 1 < runs { run += 1; left = Int(index.u32(track.times + 8 + run * 8)) }
                let step = run < runs ? Int(index.u32(track.times + 12 + run * 8)) : 0
                let size = fixed != 0 ? fixed : Int(index.u32(track.sizes + 12 + next * 4)), time = Double(ticks) / track.scale
                if let part, time > part.upperBound { return }
                if part?.contains(time) ?? true {
                    guard size < 1 << 24, let bytes = CameraFile.read(file, offset, size) else { throw Problem.damaged("short read") }
                    try go(next, time, bytes)
                    taken += 1
                }
                offset += size
                ticks += step
                left -= 1
                next += 1
            }
        }
    }

    private func track(_ trak: CameraBytes.Box) -> Track? {
        let moov = index
        var track = Track()
        func walk(_ box: CameraBytes.Box) {
            for inner in moov.boxes(box.start, box.end) {
                let p = inner.start
                switch inner.kind {
                case "mdia", "minf", "stbl": walk(inner)
                case "tkhd":
                    track.width = Int(moov.u32(inner.end - 8) >> 16)
                    track.height = Int(moov.u32(inner.end - 4) >> 16)
                case "mdhd": track.scale = max(1, Double(moov.u8(p) == 1 ? moov.u32(p + 20) : moov.u32(p + 12)))
                case "hdlr" where box.kind == "mdia": track.handler = moov.fourCC(p + 8)
                case "stsd": track.format = moov.fourCC(p + 12)
                case "stsz":
                    let count = Int(moov.u32(p + 8))
                    if moov.u32(p + 4) != 0 || p + 12 + count * 4 <= inner.end { (track.sizes, track.count) = (p, count) }
                case "stco": if p + 8 + Int(moov.u32(p + 4)) * 4 <= inner.end { (track.chunks, track.wide) = (p, false) }
                case "co64": if p + 8 + Int(moov.u32(p + 4)) * 8 <= inner.end { (track.chunks, track.wide) = (p, true) }
                case "stsc": if p + 8 + Int(moov.u32(p + 4)) * 12 <= inner.end { track.rules = p }
                case "stts": if p + 8 + Int(moov.u32(p + 4)) * 8 <= inner.end { track.times = p }
                default: break
                }
            }
        }
        walk(trak)
        guard track.handler == "vide" || track.handler == "meta" else { return nil }
        var ticks = 0
        if track.times > 0 {
            for i in 0..<Int(moov.u32(track.times + 4)) { ticks += Int(moov.u32(track.times + 8 + i * 8)) * Int(moov.u32(track.times + 12 + i * 8)) }
        }
        track.duration = Double(ticks) / track.scale
        return track
    }
}

/// Big-endian reading out of a block of bytes. Out of range reads give zero, a damaged file must not crash the app.
struct CameraBytes {
    private let raw: [UInt8]
    var count: Int { raw.count }

    init(_ raw: [UInt8]) { self.raw = raw }

    struct Box {
        var kind: String
        var start: Int
        var end: Int
    }

    func u8(_ i: Int) -> UInt8 { i >= 0 && i < raw.count ? raw[i] : 0 }
    func u16(_ i: Int) -> UInt16 { UInt16(u8(i)) << 8 | UInt16(u8(i + 1)) }
    func u32(_ i: Int) -> UInt32 { UInt32(u16(i)) << 16 | UInt32(u16(i + 2)) }
    func u64(_ i: Int) -> UInt64 { UInt64(u32(i)) << 32 | UInt64(u32(i + 4)) }
    func i16(_ i: Int) -> Int16 { Int16(bitPattern: u16(i)) }
    func i32(_ i: Int) -> Int32 { Int32(bitPattern: u32(i)) }
    func f32(_ i: Int) -> Float { Float(bitPattern: u32(i)) }
    func fourCC(_ i: Int) -> String { String(decoding: (0..<4).map { u8(i + $0) }, as: Unicode.ASCII.self) }

    func boxes(_ start: Int, _ end: Int) -> [Box] {
        var found: [Box] = []
        var at = start
        while at + 8 <= end {
            var size = Int(u32(at)), head = 8
            if size == 1 { size = Int(clamping: u64(at + 8)); head = 16 }
            if size == 0 { size = end - at }
            guard size >= head, size <= end - at else { break }
            found.append(Box(kind: fourCC(at + 4), start: at + head, end: at + size))
            at += size
        }
        return found
    }
}
