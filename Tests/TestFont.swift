import Foundation

/// Makes fonts for the tests out of the ones that come with the app (SIL Open Font License): another name inside,
/// and a variable font turned into a plain one. Nothing is stored in the repo.
enum TestFont {
    static func make(from data: Data, family: String, style: String, ps: String, weight: Int, italic: Bool = false,
                     variable: Bool = false) -> Data {
        let b = [UInt8](data)
        func u16(_ o: Int) -> Int { Int(b[o]) << 8 | Int(b[o + 1]) }
        func u32(_ o: Int) -> Int { u16(o) << 16 | u16(o + 2) }
        func be16(_ v: Int) -> [UInt8] { [UInt8(v >> 8 & 255), UInt8(v & 255)] }
        func be32(_ v: Int) -> [UInt8] { be16(v >> 16 & 0xFFFF) + be16(v & 0xFFFF) }

        var tables: [(tag: String, bytes: [UInt8])] = []
        for i in 0..<u16(4) {
            let r = 12 + i * 16
            let tag = String(decoding: b[r..<r + 4], as: UTF8.self)
            if !variable, ["fvar", "gvar", "avar", "cvar", "HVAR", "VVAR", "MVAR", "STAT"].contains(tag) { continue }
            if tag == "DSIG" { continue }
            let at = u32(r + 8)
            tables.append((tag, Array(b[at..<at + u32(r + 12)])))
        }
        for i in tables.indices {
            if tables[i].tag == "name", !variable {
                let names = [(1, family + " " + style), (2, "Regular"), (3, ps), (4, family + " " + style), (6, ps), (16, family), (17, style)]
                var records: [UInt8] = [], text: [UInt8] = []
                for (id, s) in names {
                    let t = s.utf16.flatMap { be16(Int($0)) }
                    records += be16(3) + be16(1) + be16(0x409) + be16(id) + be16(t.count) + be16(text.count)
                    text += t
                }
                tables[i].bytes = be16(0) + be16(names.count) + be16(6 + records.count) + records + text
            }
            if tables[i].tag == "OS/2", !variable {
                tables[i].bytes.replaceSubrange(4..<6, with: be16(weight))
                let sel = (Int(tables[i].bytes[62]) << 8 | Int(tables[i].bytes[63])) & ~0x61 | (italic ? 1 : 0x40)
                tables[i].bytes.replaceSubrange(62..<64, with: be16(sel))
            }
            if tables[i].tag == "head" {
                tables[i].bytes.replaceSubrange(8..<12, with: [0, 0, 0, 0])
                if !variable { tables[i].bytes.replaceSubrange(44..<46, with: be16(italic ? 2 : 0)) }
            }
        }
        func sum(_ x: [UInt8]) -> Int {
            var s = 0
            for i in stride(from: 0, to: x.count, by: 4) {
                for k in 0..<4 { s += (i + k < x.count ? Int(x[i + k]) : 0) << (24 - 8 * k) }
            }
            return s & 0xFFFF_FFFF
        }
        let n = tables.count
        var pow = 1, log = 0
        while pow * 2 <= n { pow *= 2; log += 1 }
        var out = Array(b[0..<4]) + be16(n) + be16(pow * 16) + be16(log) + be16(n * 16 - pow * 16)
        var at = 12 + n * 16
        var body: [UInt8] = [], headAt = 0
        for t in tables {
            if t.tag == "head" { headAt = at }
            out += Array(t.tag.utf8) + be32(sum(t.bytes)) + be32(at) + be32(t.bytes.count)
            let pad = (4 - t.bytes.count % 4) % 4
            body += t.bytes + [UInt8](repeating: 0, count: pad)
            at += t.bytes.count + pad
        }
        out += body
        out.replaceSubrange(headAt + 8..<headAt + 12, with: be32((0xB1B0_AFBA - sum(out)) & 0xFFFF_FFFF))
        return Data(out)
    }
}
