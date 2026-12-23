import Foundation

/// Finds the timed metadata track of an MP4 and hands over its samples, without touching the picture.
/// Reads only the index and the metadata bytes, so it is quick even with files of many gigabytes.
struct MP4Samples {
    struct Sample {
        var offset: UInt64
        var size: Int
        var time: Double
        var duration: Double
    }

    struct Track {
        var handler = ""
        var format = ""
        var width = 0
        var height = 0
        var samples: [Sample] = []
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

    let tracks: [Track]
    /// The camera's own XML next to the index (model, lens, recording format), when there is one.
    let cameraXML: String?
    private let file: FileHandle

    init(url: URL) throws {
        file = try FileHandle(forReadingFrom: url)
        let end = try file.seekToEnd()
        var position: UInt64 = 0
        var index: Data?
        var xml: String?
        while position + 8 <= end {
            let head = Bytes(try MP4Samples.read(file, position, min(16, Int(end - position))))
            var size = UInt64(head.u32(0))
            let kind = head.fourCC(4)
            var headSize: UInt64 = 8
            if size == 1 {
                guard head.count >= 16 else { break }
                size = head.u64(8)
                headSize = 16
            } else if size == 0 {
                size = end - position
            }
            guard size >= headSize, position + size <= end else { break }
            if kind == "moov" {
                index = try MP4Samples.read(file, position + headSize, Int(size - headSize))
            } else if kind == "meta", size < 1 << 22 {
                let text = String(decoding: try MP4Samples.read(file, position + headSize, Int(size - headSize)), as: UTF8.self)
                if let start = text.range(of: "<?xml"), let stop = text.range(of: "</NonRealTimeMeta>") {
                    xml = String(text[start.lowerBound..<stop.upperBound])
                }
            }
            position += size
        }
        guard let index else { throw Problem.notAnMP4 }
        cameraXML = xml
        let moov = Bytes(index)
        tracks = try moov.boxes(0, moov.count).filter { $0.kind == "trak" }.map { try MP4Samples.track(moov, $0) }
    }

    func data(_ sample: Sample) throws -> Data {
        try MP4Samples.read(file, sample.offset, sample.size)
    }

    private static func read(_ file: FileHandle, _ offset: UInt64, _ count: Int) throws -> Data {
        try file.seek(toOffset: offset)
        guard let data = try file.read(upToCount: count), data.count == count else { throw Problem.damaged("short read") }
        return data
    }

    private static func track(_ moov: Bytes, _ trak: Bytes.Box) throws -> Track {
        var track = Track()
        var scale = 1.0
        var sizes: [Int] = []
        var chunks: [UInt64] = []
        var perChunk: [(first: Int, count: Int)] = []
        var durations: [(count: Int, ticks: Int)] = []

        func walk(_ box: Bytes.Box) {
            for inner in moov.boxes(box.start, box.end) {
                let p = inner.start
                switch inner.kind {
                case "mdia", "minf", "stbl":
                    walk(inner)
                case "tkhd":
                    track.width = Int(moov.u32(inner.end - 8) >> 16)
                    track.height = Int(moov.u32(inner.end - 4) >> 16)
                case "mdhd":
                    scale = Double(moov.u8(p) == 1 ? moov.u32(p + 20) : moov.u32(p + 12))
                case "hdlr" where box.kind == "mdia":
                    track.handler = moov.fourCC(p + 8)
                case "stsd":
                    track.format = moov.fourCC(p + 12)
                case "stsz":
                    let fixed = Int(moov.u32(p + 4)), count = Int(moov.u32(p + 8))
                    guard fixed != 0 || p + 12 + count * 4 <= inner.end else { break }
                    sizes = (0..<count).map { fixed != 0 ? fixed : Int(moov.u32(p + 12 + $0 * 4)) }
                case "stco":
                    let count = Int(moov.u32(p + 4))
                    guard p + 8 + count * 4 <= inner.end else { break }
                    chunks = (0..<count).map { UInt64(moov.u32(p + 8 + $0 * 4)) }
                case "co64":
                    let count = Int(moov.u32(p + 4))
                    guard p + 8 + count * 8 <= inner.end else { break }
                    chunks = (0..<count).map { moov.u64(p + 8 + $0 * 8) }
                case "stsc":
                    let count = Int(moov.u32(p + 4))
                    guard p + 8 + count * 12 <= inner.end else { break }
                    perChunk = (0..<count).map { (Int(moov.u32(p + 8 + $0 * 12)), Int(moov.u32(p + 12 + $0 * 12))) }
                case "stts":
                    let count = Int(moov.u32(p + 4))
                    guard p + 8 + count * 8 <= inner.end else { break }
                    durations = (0..<count).map { (Int(moov.u32(p + 8 + $0 * 8)), Int(moov.u32(p + 12 + $0 * 8))) }
                default:
                    break
                }
            }
        }
        walk(trak)

        var next = 0
        var ticks = 0
        var run = 0, left = durations.first?.count ?? 0
        var rule = 0
        for (number, start) in chunks.enumerated() {
            while rule + 1 < perChunk.count, perChunk[rule + 1].first <= number + 1 { rule += 1 }
            guard rule < perChunk.count else { break }
            var offset = start
            for _ in 0..<perChunk[rule].count where next < sizes.count {
                while left == 0, run + 1 < durations.count { run += 1; left = durations[run].count }
                let step = run < durations.count ? durations[run].ticks : 0
                track.samples.append(Sample(offset: offset, size: sizes[next],
                                            time: Double(ticks) / max(scale, 1), duration: Double(step) / max(scale, 1)))
                offset += UInt64(sizes[next])
                ticks += step
                left -= 1
                next += 1
            }
        }
        return track
    }
}

/// Big-endian reading out of a block of bytes. Out of range reads give zero, a damaged file must not crash the app.
struct Bytes {
    private let raw: [UInt8]
    var count: Int { raw.count }

    init(_ data: Data) { raw = [UInt8](data) }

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
            guard size >= head, at + size <= end else { break }
            found.append(Box(kind: fourCC(at + 4), start: at + head, end: at + size))
            at += size
        }
        return found
    }
}
