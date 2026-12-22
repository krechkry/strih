import Foundation

/// Finds out from the file itself that a Sony camera shot it in S-Log3. Sony doesn't tag the video track: the only
/// sign is the camera's metadata XML ("NonRealTimeMeta") inside the MP4 / MOV, with the lines CaptureGammaEquation
/// and CaptureColorPrimaries. Only those two are read (never the serial number or anything else), and the picture
/// itself is never guessed from: no XML, S-Log2 or anything unknown = no log.
///
/// Fast on big files: the walk jumps from box to box, so a 100 GB clip costs a few small reads. When there is no XML
/// where it belongs, the start and the end of the file are searched, half a megabyte each.
enum SonyLog {
    /// The S-Log3 gamut of a clip (nil: not S-Log3, or the file doesn't say).
    static func gamut(_ url: URL) -> SLog3.Gamut? {
        guard let f = try? FileHandle(forReadingFrom: url) else { return nil }
        defer { try? f.close() }
        guard let end = try? f.seekToEnd(), end >= 16 else { return nil }
        var boxes = 0
        if let xml = xmlBox(f, from: 0, to: end, depth: 0, seen: &boxes) { return gamut(xml: xml) }
        let part = min(end, 512 * 1024)
        for start in end > part ? [end - part, 0] : [0] {
            if let d = read(f, at: start, Int(part)), let xml = cut(d) { return gamut(xml: xml) }
        }
        return nil
    }

    /// What the XML says: S-Log3 with one of its two gamuts, each named exactly once or always the same.
    static func gamut(xml: Data) -> SLog3.Gamut? {
        let text = String(decoding: xml, as: UTF8.self)
        var curve: Set<String> = [], colors: Set<String> = []
        for item in text.matches(of: /<Item\s[^<>]*>/) {
            let tag = String(item.output)
            guard let value = attribute("value", tag)?.lowercased() else { continue }
            switch attribute("name", tag) {
            case "CaptureGammaEquation": curve.insert(value)
            case "CaptureColorPrimaries": colors.insert(value)
            default: break
            }
        }
        guard curve == ["s-log3-cine"] || curve == ["s-log3"] else { return nil }
        if colors == ["s-gamut3-cine"] { return .cine }
        if colors == ["s-gamut3"] { return .full }
        return nil
    }

    private static func attribute(_ name: String, _ tag: String) -> String? {
        guard let from = tag.range(of: " " + name + "=\"") else { return nil }
        let rest = tag[from.upperBound...]
        return rest.firstIndex(of: "\"").map { String(rest[..<$0]) }
    }

    private static let root = Data("<NonRealTimeMeta".utf8), close = Data("</NonRealTimeMeta>".utf8)

    /// The camera's XML out of a piece of the file.
    private static func cut(_ d: Data) -> Data? {
        guard let a = d.range(of: root), let b = d.range(of: close, in: a.upperBound..<d.endIndex) else { return nil }
        return d.subdata(in: a.lowerBound..<b.upperBound)
    }

    private static func read(_ f: FileHandle, at offset: UInt64, _ count: Int) -> Data? {
        guard (try? f.seek(toOffset: offset)) != nil else { return nil }
        return try? f.read(upToCount: count)
    }

    /// The camera's XML from the metadata box (`meta` / `xml `), which Sony puts at the end of the file; also looked
    /// for inside `moov` and `udta`. A broken size stops the walk, and it never looks at more than 4000 boxes.
    private static func xmlBox(_ f: FileHandle, from: UInt64, to end: UInt64, depth: Int, seen: inout Int) -> Data? {
        var at = from
        while at < end, end - at >= 8, seen < 4000 {
            seen += 1
            guard let head = read(f, at: at, 16).map({ [UInt8]($0) }), head.count >= 8 else { return nil }
            func number(_ r: Range<Int>) -> UInt64 { head[r].reduce(0) { $0 << 8 | UInt64($1) } }
            var size = number(0..<4), header: UInt64 = 8
            if size == 1 {
                guard head.count == 16 else { return nil }
                size = number(8..<16)
                header = 16
            } else if size == 0 {
                size = end - at   // the last box: up to the end
            }
            guard size >= header, size <= end - at else { return nil }
            let body = at + header, stop = at + size
            switch String(decoding: head[4..<8], as: UTF8.self) {
            case "xml " where size - header <= 1 << 20:
                if let d = read(f, at: body, Int(size - header)), let xml = cut(d) { return xml }
            case "meta" where depth < 4:
                // MP4 has 4 bytes of version before the boxes inside, QuickTime doesn't
                let plain = read(f, at: body, 8).map { $0.count == 8 && $0.suffix(4) == Data("hdlr".utf8) } ?? false
                if let xml = xmlBox(f, from: min(plain ? body : body + 4, stop), to: stop, depth: depth + 1, seen: &seen) { return xml }
            case "moov" where depth < 4, "udta" where depth < 4:
                if let xml = xmlBox(f, from: body, to: stop, depth: depth + 1, seen: &seen) { return xml }
            default: break
            }
            at = stop
        }
        return nil
    }
}
