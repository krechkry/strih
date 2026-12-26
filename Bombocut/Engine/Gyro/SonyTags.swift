import Foundation

/// One metadata packet of a Sony file split to its tags. The meaning of the tags is described in telemetry-parser
/// (MIT / Apache 2.0, https://github.com/AdrianEddy/telemetry-parser), this code is our own.
struct SonyTags {
    private(set) var ranges: [UInt16: Range<Int>] = [:]
    private(set) var order: [UInt16] = []
    let bytes: CameraBytes

    init?(_ data: [UInt8]) {
        bytes = CameraBytes(data)
        guard bytes.count > 0x1C, bytes.u16(0) == 0x001C else { return nil }
        read(0x1C, bytes.count, depth: 0)
    }

    private mutating func read(_ start: Int, _ end: Int, depth: Int) {
        var at = start
        while at + 4 <= end {
            let tag = bytes.u16(at)
            if tag == 0x060E { at += 16; continue }
            if tag == 0 || tag == 0xFFFF { return }
            let size = Int(bytes.u16(at + 2))
            at += 4
            guard at + size <= end else { return }
            if tag == 0x8300 {
                if depth < 8 { read(at, at + size, depth: depth + 1) }
            } else {
                if ranges[tag] == nil { order.append(tag) }
                ranges[tag] = at..<(at + size)
            }
            at += size
        }
    }

    func has(_ tag: UInt16) -> Bool { ranges[tag] != nil }
    func size(_ tag: UInt16) -> Int { ranges[tag]?.count ?? 0 }

    func u8(_ tag: UInt16) -> UInt8? { ranges[tag].flatMap { $0.count >= 1 ? bytes.u8($0.lowerBound) : nil } }
    func u16(_ tag: UInt16, _ i: Int = 0) -> UInt16? { ranges[tag].flatMap { $0.count >= i * 2 + 2 ? bytes.u16($0.lowerBound + i * 2) : nil } }
    func i16(_ tag: UInt16, _ i: Int = 0) -> Int16? { u16(tag, i).map { Int16(bitPattern: $0) } }
    func u32(_ tag: UInt16, _ i: Int = 0) -> UInt32? { ranges[tag].flatMap { $0.count >= i * 4 + 4 ? bytes.u32($0.lowerBound + i * 4) : nil } }
    func i32(_ tag: UInt16, _ i: Int = 0) -> Int32? { u32(tag, i).map { Int32(bitPattern: $0) } }
    func f32(_ tag: UInt16) -> Float? { u32(tag).map { Float(bitPattern: $0) } }

    /// A table: number of rows, size of a row, rows. An empty one says 0xFFFFFFFF rows.
    func table(_ tag: UInt16, row: Int, header: Int = 0) -> [Int] {
        guard let range = ranges[tag], range.count >= header + 8 else { return [] }
        let start = range.lowerBound + header
        let count = bytes.u32(start), size = bytes.u32(start + 4)
        guard count != 0xFFFF_FFFF, Int(size) == row else { return [] }
        let room = (range.upperBound - start - 8) / row
        return (0..<min(Int(count), room)).map { start + 8 + $0 * row }
    }

    /// For looking around: the tag's bytes as hex.
    func hex(_ tag: UInt16, limit: Int = 48) -> String {
        guard let range = ranges[tag] else { return "" }
        let shown = range.prefix(limit).map { String(format: "%02x", bytes.u8($0)) }.joined()
        return shown + (range.count > limit ? "..." : "")
    }
}
