// THROWAWAY: the smallest honest version of the command layer from docs/mac-native.md.
import Foundation

struct Fail: Error { let text: String; init(_ t: String) { text = t } }
struct Word: Codable { var n: Int; var t: String; var a: Int; var b: Int }          // source frames, 25 fps
struct Media: Codable { var id: String; var file: String; var frames: Int; var words: [Word] }
struct Item: Codable, Equatable { var id: String; var src: String; var i: Int; var o: Int; var start: Int; var gain = 0.0; var len: Int { o - i }; var end: Int { start + len } }
struct Marker: Codable, Equatable { var at: Int; var text: String }
struct Lock: Codable, Equatable { var src: String; var a: Int; var b: Int; var why: String }
struct Seq: Codable, Equatable { var items: [Item] = []; var markers: [Marker] = []; var next = 1
    var length: Int { items.map(\.end).max() ?? 0 } }

/// Every edit in the app is one of these, whoever makes it: mouse, key, menu or Claude.
/// Things are named by id and by spoken word, never by position, so edits don't depend on each other's order.
enum Command: Codable, Equatable {
    case assemble(src: String, from: Int, to: Int)                // words from...to at the end
    case cutWords(src: String, from: Int, to: Int)                // these words out, wherever they are used, close the gap
    case delete(item: String)
    case trim(item: String, side: String, by: Int)                // ripple, frames
    case roll(left: String, by: Int)
    case gain(item: String, db: Double)
    case marker(src: String, word: Int, text: String)
}

struct World { var media: [Media]; var locks: [Lock]
    func m(_ id: String) throws -> Media { guard let m = media.first(where: { $0.id == id }) else { throw Fail("no media \(id)") }; return m }
    func w(_ id: String, _ n: Int) throws -> Word { let m = try m(id); guard m.words.indices.contains(n - 1) else { throw Fail("\(id) has words 1 to \(m.words.count), not \(n)") }; return m.words[n - 1] }
}

extension Seq {
    /// The one place where a sequence changes. Throws with a sentence that says what to do instead.
    mutating func apply(_ c: Command, _ w: World) throws {
        let before = self
        func pack(from k: Int) { }
        func close() { var t = 0; for k in items.indices { items[k].start = t; t += items[k].len } }
        func idx(_ id: String) throws -> Int { guard let k = items.firstIndex(where: { $0.id == id }) else { throw Fail("no clip \(id) on the timeline") }; return k }
        switch c {
        case let .assemble(s, f, t):
            let a = try w.w(s, f), b = try w.w(s, t); guard f <= t else { throw Fail("from is after to") }
            let m = try w.m(s), prev = f > 1 ? m.words[f - 2].b : 0, nxt = t < m.words.count ? m.words[t].a : m.frames
            // room for a breath: up to 4 frames before, 6 after, never into the neighbour word
            items.append(Item(id: "c\(next)", src: s, i: max(a.a - 4, (prev + a.a) / 2), o: min(b.b + 6, (nxt + b.b + 1) / 2), start: length)); next += 1
        case let .cutWords(s, f, t):
            let a = try w.w(s, f), b = try w.w(s, t); guard f <= t else { throw Fail("from is after to") }
            let m = try w.m(s), x = f > 1 ? min(m.words[f - 2].b + 3, a.a) : 0, y = t < m.words.count ? max(m.words[t].a - 3, b.b) : m.frames
            var out: [Item] = [], hit = false
            for it in items {
                guard it.src == s, it.i < y, it.o > x else { out.append(it); continue }
                hit = true
                if x - it.i > 2 { var l = it; l.o = x; out.append(l) }
                if it.o - y > 2 { var r = it; r.i = y; if x - it.i > 2 { r.id = "c\(next)"; next += 1 }; out.append(r) }
            }
            guard hit else { throw Fail("words \(f) to \(t) of \(s) are not on the timeline") }
            items = out; close()
        case let .delete(id): items.remove(at: try idx(id)); close()
        case let .trim(id, side, by):
            let k = try idx(id); let m = try w.m(items[k].src)
            if side == "in" { items[k].i = max(0, items[k].i + by) } else { items[k].o = min(m.frames, items[k].o + by) }
            guard items[k].len > 2 else { throw Fail("clip \(id) would be empty") }; close()
        case let .roll(id, by):
            let k = try idx(id); guard k + 1 < items.count else { throw Fail("no clip after \(id)") }
            items[k].o += by; items[k + 1].i += by; guard items[k].len > 2, items[k + 1].len > 2 else { throw Fail("too far") }; close()
        case let .gain(id, db): items[try idx(id)].gain = db
        case let .marker(s, n, text):
            let f = try w.w(s, n); guard let it = items.first(where: { $0.src == s && $0.i <= f.a && $0.o > f.a }) else { throw Fail("word \(n) of \(s) is not on the timeline") }
            markers.append(Marker(at: it.start + f.a - it.i, text: text))
        }
        // locked: what the person fixed must come out exactly as it was, whoever edits
        for l in w.locks { guard before.played(l.src, l.a, l.b) == played(l.src, l.a, l.b) else { self = before; throw Fail("locked: \(l.why)") } }
    }
    /// which source frames of a range the sequence plays
    func played(_ s: String, _ a: Int, _ b: Int) -> [Int] { items.filter { $0.src == s }.flatMap { max($0.i, a)..<max(max($0.i, a), min($0.o, b)) }.sorted() }
}

struct Edit: Codable { var id: String; var why: String; var command: Command; var state = "waiting"; var problem: String? }
struct Proposal: Codable { var id: String; var title: String; var base: Int; var edits: [Edit]; var by: String }
struct LogLine: Codable { var rev: Int; var who: String; var what: String }

/// The open project: the live sequence, one undo stack, proposals next to it (never in it until the person says yes).
final class Doc {
    var world: World; var seq: Seq; var rev = 1; var undoStack: [(Seq, String)] = []; var proposals: [Proposal] = []; var log: [LogLine] = []; var history: [Int: Seq] = [:]
    init(_ w: World, _ s: Seq) { world = w; seq = s; history[1] = s }
    private func commit(_ s: Seq, _ who: String, _ what: String) { undoStack.append((seq, what)); seq = s; rev += 1; history[rev] = s; log.append(.init(rev: rev, who: who, what: what)) }
    /// one transaction: all or nothing
    func perform(_ cs: [Command], who: String, what: String) throws { var s = seq; for c in cs { try s.apply(c, world) }; commit(s, who, what) }
    func undo() { guard let (s, w) = undoStack.popLast() else { return }; seq = s; rev += 1; history[rev] = s; log.append(.init(rev: rev, who: "person", what: "undo: " + w)) }
    /// the sequence as it would be with these edits (nil: all still possible ones). Edits that no longer fit are marked, the rest still works.
    func result(_ p: inout Proposal, only: Set<String>? = nil) -> Seq {
        var s = seq
        for k in p.edits.indices where only?.contains(p.edits[k].id) ?? (p.edits[k].state != "rejected") {
            do { try s.apply(p.edits[k].command, world); p.edits[k].problem = nil } catch { p.edits[k].problem = (error as? Fail)?.text ?? "\(error)" } }
        return s
    }
    func propose(_ title: String, base: Int, _ edits: [(String, Command)], by: String) throws -> Proposal {
        guard base == rev else { throw Fail("the project is at revision \(rev) now, you looked at \(base). Call look again first.") }
        var p = Proposal(id: "p\(proposals.count + 1)", title: title, base: base, edits: edits.enumerated().map { Edit(id: "e\($0.offset + 1)", why: $0.element.0, command: $0.element.1) }, by: by)
        _ = result(&p); proposals.append(p); return p
    }
    /// ONLY the app's own buttons and keys call this. There is no MCP tool for it.
    func decide(_ id: String, accept: Set<String>) throws {
        guard let k = proposals.firstIndex(where: { $0.id == id }) else { throw Fail("no proposal \(id)") }
        for e in proposals[k].edits.indices { proposals[k].edits[e].state = accept.contains(proposals[k].edits[e].id) ? "accepted" : "rejected" }
        let s = result(&proposals[k], only: accept); commit(s, "person", "accepted \(accept.count) of \(proposals[k].edits.count) from \(id) \(proposals[k].title)")
    }
    // what the LLM reads
    func text(_ s: Seq) -> String {
        s.items.map { it in let m = try! world.m(it.src); let ws = m.words.filter { $0.a < it.o && $0.b > it.i }
            let t = ws.count > 12 ? ws.prefix(6).map(\.t).joined(separator: " ") + " ... " + ws.suffix(4).map(\.t).joined(separator: " ") : ws.map(\.t).joined(separator: " ")
            return "\(it.id) \(tc(it.start))-\(tc(it.end)) \(it.src) words \(ws.first?.n ?? 0)-\(ws.last?.n ?? 0)\(it.gain != 0 ? " gain \(it.gain) dB" : "") \"\(t)\"" }.joined(separator: "\n")
    }
    func tc(_ f: Int) -> String { String(format: "%d:%02d.%02d", f / 1500, f / 25 % 60, f % 25) }
    /// The app measures, not the LLM: cuts inside words, repeated sentences, long silence, what is locked.
    func check(_ s: Seq) -> [String] {
        var out: [String] = []
        for it in s.items { let m = try! world.m(it.src)
            for w in m.words where (w.a < it.i && w.b > it.i) || (w.a < it.o && w.b > it.o) { out.append("clip \(it.id) cuts inside the word \"\(w.t)\" (\(it.src) word \(w.n))") } }
        var said: [(String, String)] = []
        for it in s.items { let m = try! world.m(it.src); let ws = m.words.filter { $0.a >= it.i && $0.b <= it.o }; said += ws.map { ($0.t.lowercased().trimmingCharacters(in: .punctuationCharacters), "\(it.src) word \($0.n)") }
            for (x, y) in zip(ws, ws.dropFirst()) where y.a - x.b > 20 { out.append("\(String(format: "%.1f", Double(y.a - x.b) / 25)) s of silence inside \(it.id) after \(it.src) word \(x.n) \"\(x.t)\"") } }
        var seen: [String: String] = [:]; if said.count > 4 { for k in 0...(said.count - 4) { let g = said[k..<k + 4].map(\.0).joined(separator: " "); if let f = seen[g] { out.append("said twice: \"\(g)\" at \(f) and \(said[k].1)") } else { seen[g] = said[k].1 } } }
        for f in ["ehm", "eee"] { for w in said where w.0 == f { out.append("filler \"\(f)\" at \(w.1)") } }
        return out
    }
}
