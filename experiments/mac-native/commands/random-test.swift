// THROWAWAY: the person keeps cutting while a proposal waits. Does accepting it later still work? 20,000 random runs.
import Foundation
var rng = SystemRandomNumberGenerator()
func r(_ a: Int, _ b: Int) -> Int { Int.random(in: a...b, using: &rng) }
var stale = 0, fine = 0, edits = 0, bad: [String] = [], refused: [String: Int] = [:]
for run in 0..<20_000 {
    var words: [Word] = [], t = 10; for n in 1...80 { let l = r(4, 14); words.append(Word(n: n, t: "w\(n)", a: t, b: t + l)); t += l + (r(0, 9) == 0 ? r(20, 60) : r(1, 4)) }
    let m = Media(id: "A1", file: "", frames: t + 20, words: words); let lk = r(10, 70)
    let w = World(media: [m], locks: [Lock(src: "A1", a: words[lk - 1].a, b: words[lk + 1].b, why: "test")])
    var s = Seq(); try s.apply(.assemble(src: "A1", from: 1, to: 80), World(media: [m], locks: [])); let d = Doc(w, s)
    // Claude's proposal: cuts by words
    var cs: [(String, Command)] = []; for _ in 0..<r(2, 8) { let f = r(1, 78); cs.append(("x", .cutWords(src: "A1", from: f, to: min(80, f + r(0, 5))))) }
    let p = try d.propose("p", base: d.rev, cs, by: "Claude")
    let ok0 = Set(p.edits.filter { $0.problem == nil }.map(\.id))
    // meanwhile the person cuts by hand
    for _ in 0..<r(1, 6) { let it = d.seq.items[r(0, d.seq.items.count - 1)]
        let c: Command = [.cutWords(src: "A1", from: r(1, 40), to: r(41, 44)), .trim(item: it.id, side: r(0, 1) == 0 ? "in" : "out", by: r(-20, 20)), .roll(left: it.id, by: r(-8, 8)), .delete(item: it.id), .gain(item: it.id, db: -3)][r(0, 4)]
        if case .delete = c, d.seq.items.count < 3 { continue }; if case let .cutWords(_, a, b) = c, r(0, 3) > 0 || b < a { continue }
        try? d.perform([c], who: "person", what: "hand") }
    let before = d.seq, locked = before.played("A1", w.locks[0].a, w.locks[0].b)
    var acc = Set<String>(); for e in p.edits where r(0, 3) > 0 { acc.insert(e.id) }
    try d.decide(p.id, accept: acc)
    for e in d.proposals[0].edits where acc.contains(e.id) && ok0.contains(e.id) { edits += 1; if let q = e.problem { stale += 1; refused[q.contains("not on the timeline") ? "words already gone" : q.contains("locked") ? "locked" : q, default: 0] += 1 } else { fine += 1 } }
    // what must always hold
    var at = 0; for i in d.seq.items { if i.start != at || i.len < 1 || i.i < 0 || i.o > m.frames { bad.append("run \(run): broken clip \(i)") }; at = i.end }
    if d.seq.played("A1", w.locks[0].a, w.locks[0].b) != locked { bad.append("run \(run): lock broken") }
    if Set(d.seq.items.map(\.id)).count != d.seq.items.count { bad.append("run \(run): two clips with one id") }
    d.undo(); if d.seq != before { bad.append("run \(run): undo differs") }
    while !d.undoStack.isEmpty { d.undo() }; if d.seq != s { bad.append("run \(run): undo to the start differs") }
}
print("accepted edits \(edits): still worked \(fine) (\(100 * fine / edits) %), no longer possible \(stale) \(refused); broken states: \(bad.count)"); bad.prefix(5).forEach { print($0) }
