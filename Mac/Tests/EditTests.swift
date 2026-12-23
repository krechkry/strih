import AVFoundation
import XCTest
@testable import Bombocut

/// The command layer on the shared project model: edits, transactions, undo, proposals, locks.
final class EditTests: XCTestCase {
    /// Two files, three clips of 10 s, ten words a clip (one a second, 0.6 s long), a text, a sound.
    static func doc() -> ProjectDoc {
        var p = Project(name: "Zkouška")
        func clip(_ m: String, _ a: Double, _ b: Double) -> Clip { var c = Clip(mediaFile: m, sourceDuration: 40); c.inPoint = a; c.outPoint = b; return c }
        p.clips = [clip("a.mov", 0, 10), clip("b.mov", 5, 15), clip("a.mov", 20, 30)]
        var words: [CaptionWord] = []
        for t in 0..<30 { words.append(CaptionWord(text: "slovo\(t)", start: Double(t) + 0.2, end: Double(t) + 0.8)) }
        let cues = stride(from: 0, to: 30, by: 5).map { k -> CaptionCue in
            let w = Array(words[k..<k + 5])
            return CaptionCue(start: w[0].start, end: w[4].end, text: w.map(\.text).joined(separator: " "), words: w)
        }
        p.captionTracks = [Captions(language: "cs", words: words, cues: cues, style: CaptionStyle())]
        p.overlays = [Overlay(kind: .text("Nadpis"), start: 12, duration: 3)]
        p.audio = [AudioItem(file: "m.m4a", name: "hudba", sourceDuration: 60, start: 0, duration: 30)]
        return ProjectDoc(p)
    }

    private func same(_ a: Project, _ b: Project, _ line: UInt = #line) {
        var (x, y) = (a, b)
        x.modified = .distantPast
        y.modified = .distantPast
        XCTAssertEqual(x, y, line: line)
    }

    func testNamesAndWords() throws {
        let d = Self.doc()
        XCTAssertEqual(d.project.clips.map { d.name($0.id) }, ["c1", "c2", "c3"])
        XCTAssertEqual(d.spoken.map(\.name), ["A1", "A2"])
        XCTAssertEqual(d.spoken[0].words.count, 20)
        XCTAssertEqual(d.spoken[0].words[10].text, "slovo20")
        XCTAssertEqual(d.spoken[0].words[10].from, 20.2, accuracy: 0.01)
        XCTAssertEqual(d.spoken[1].words[0].from, 5.2, accuracy: 0.01)
    }

    func testCutClosesTheGapAndEverythingFollows() throws {
        var d = Self.doc()
        let before = d.project
        try d.perform([.cut(media: "a.mov", from: 3, to: 5)], what: "střih")
        let p = d.project
        XCTAssertEqual(p.clips.map { [$0.inPoint, $0.outPoint] }, [[0, 3], [5, 10], [5, 15], [20, 30]])
        XCTAssertEqual(p.duration, 28, accuracy: 1e-9)
        // the first piece keeps the clip's id, the second always gets the same one
        XCTAssertEqual(p.clips[0].id, before.clips[0].id)
        var again = Self.docWith(before)
        try again.perform([.cut(media: "a.mov", from: 3, to: 5)], what: "střih")
        XCTAssertEqual(again.project.clips.map(\.id), p.clips.map(\.id))
        // the text stays on its frame, the words that went are gone from the line too
        XCTAssertEqual(p.overlays[0].start, 10, accuracy: 0.01)
        XCTAssertEqual(p.captionTracks[0].cues[0].text, "slovo0 slovo1 slovo2")
        XCTAssertEqual(p.captionTracks[0].cues.count, 6)
        XCTAssertEqual(d.log.last?.touches.contains(.footage("a.mov", 3, 5)), true)
        XCTAssertEqual(try d.undo(), "střih")
        same(d.project, before)
        XCTAssertThrowsError(try d.undo())
    }

    private static func docWith(_ p: Project) -> ProjectDoc { ProjectDoc(p) }

    /// A line whose start or middle is cut stays, with the words that are still said.
    func testCaptionLinesSurviveCuts() throws {
        var d = Self.doc()
        try d.perform([.cut(media: "a.mov", from: 0, to: 1.9)], what: "začátek")
        XCTAssertEqual(d.project.captionTracks[0].cues.count, 6)
        XCTAssertEqual(d.project.captionTracks[0].cues[0].text, "slovo2 slovo3 slovo4")
        XCTAssertEqual(d.project.captionTracks[0].cues[0].start, 0.3, accuracy: 0.01)
        XCTAssertEqual(d.project.captionTracks[0].cues[0].end, 2.9, accuracy: 0.01)
        d = Self.doc()
        try d.perform([.cut(media: "a.mov", from: 2, to: 3)], what: "prostředek")
        XCTAssertEqual(d.project.captionTracks[0].cues[0].text, "slovo0 slovo1 slovo3 slovo4")
        XCTAssertEqual(d.project.captionTracks[0].cues[0].end, 3.8, accuracy: 0.01)
        // what the shared code alone does with the same two cuts (the iPhone has it so today)
        let p = Self.doc().project
        for (cut, lines, end) in [((0.0, 1.9), 5, 0.0), ((2.0, 3.0), 6, 2.0)] {
            var n = p
            let (a, b) = p.clips[0].halves(at: max(cut.0, 0.06))!, c = p.clips[0].halves(at: cut.1)!.1
            _ = b
            n.clips.replaceSubrange(0...0, with: cut.0 == 0 ? [{ var x = c; x.id = p.clips[0].id; return x }()] : [a, c])
            n.follow(from: p)
            XCTAssertEqual(n.captionTracks[0].cues.count, lines)
            if end > 0 { XCTAssertEqual(n.captionTracks[0].cues[0].end, end, accuracy: 0.01) }
        }
    }

    func testAllOrNothing() throws {
        var d = Self.doc()
        let before = d.project, c1 = before.clips[0].id
        XCTAssertThrowsError(try d.perform([.volume(clip: c1, to: 0.5), .trim(clip: c1, side: .end, to: 99)], what: "x")) {
            XCTAssertEqual(($0 as? EditError)?.text, "the footage runs from 0 to 40.00, not to 99.00")
        }
        XCTAssertEqual(d.project, before)
        XCTAssertEqual(d.rev, 1)
        for bad: EditCommand in [.volume(clip: c1, to: .nan), .speed(clip: c1, to: 0), .cut(media: "a.mov", from: 12, to: 14), .cut(media: "a.mov", from: 3, to: 3.01),
                                 .trim(clip: c1, side: .start, to: 9.95), .move(clip: c1, after: c1), .delete(clip: UUID()), .split(clip: c1, at: 0.01, new: UUID())] {
            XCTAssertThrowsError(try d.perform([bad], what: "x"), "\(bad)")
        }
        XCTAssertEqual(d.project, before)
    }

    func testTargetsAreAbsolute() throws {
        var d = Self.doc()
        let c1 = d.project.clips[0].id
        for _ in 0..<3 { try d.perform([.trim(clip: c1, side: .end, to: 8), .speed(clip: c1, to: 2), .off(clip: c1, true)], what: "x") }
        XCTAssertEqual(d.project.clips[0].outPoint, 8)
        XCTAssertEqual(d.project.clips[0].duration, 4, accuracy: 1e-9)
        XCTAssertEqual(d.project.clips.count, 3)
    }

    func testEveryCommandSurvivesJSON() throws {
        let (a, b) = (UUID(), UUID())
        let all: [EditCommand] = [.cut(media: "a", from: 1, to: 2), .split(clip: a, at: 1, new: b), .trim(clip: a, side: .start, to: 1), .delete(clip: a), .move(clip: a, after: nil),
                                  .move(clip: a, after: b), .insert(media: "a", from: 0, to: 1, length: 2, after: nil, new: b), .volume(clip: a, to: 1), .speed(clip: a, to: 1), .off(clip: a, true),
                                  .caption(line: a, text: "x"), .deleteCaption(line: a), .addText(new: a, text: "x", clip: b, at: 1, length: 2), .deleteLayer(a)]
        XCTAssertEqual(try JSONDecoder().decode([EditCommand].self, from: JSONEncoder().encode(all)), all)
    }

    func testCaptionKeepsWordTimesWhenTheCountFits() throws {
        var d = Self.doc()
        let q = d.project.captionTracks[0].cues[0]
        try d.perform([.caption(line: q.id, text: "slovo0 oprava slovo2\nslovo3 slovo4")], what: "překlep")
        XCTAssertEqual(d.project.captionTracks[0].cues[0].words.map(\.start), q.words.map(\.start))
        XCTAssertEqual(d.project.captionTracks[0].cues[0].words[1].text, "oprava")
        XCTAssertEqual(d.log.last?.touches, [.line(q.id)])
    }

    // MARK: Proposals

    func testProposalTouchesNothingUntilAccepted() throws {
        var d = Self.doc()
        let before = d.project
        let p = try d.propose("ticho", base: 1, [("a", .cut(media: "a.mov", from: 3, to: 5)), ("b", .cut(media: "b.mov", from: 6, to: 7)), ("c", .volume(clip: before.clips[2].id, to: 0.5))], by: .model("m"))
        XCTAssertEqual(d.project, before)
        XCTAssertEqual(try d.result(of: p.id).project.duration, 27, accuracy: 1e-9)
        let r = try d.accept(p.id, ["e1", "e3"])
        XCTAssertEqual(r.done, ["e1", "e3"])
        XCTAssertEqual(d.project.duration, 28, accuracy: 1e-9)
        XCTAssertEqual(try d.proposal(p.id).edits.map(\.state), [.accepted, .waiting, .accepted])
        // the rest later, also after the person did something elsewhere
        try d.perform([.volume(clip: before.clips[0].id, to: 0.2)], what: "ruka")
        XCTAssertEqual(try d.accept(p.id).done, ["e2"])
        XCTAssertEqual(d.project.duration, 27, accuracy: 1e-9)
    }

    func testThePersonsHandWins() throws {
        var d = Self.doc()
        let c1 = d.project.clips[0].id, c3 = d.project.clips[2].id
        let p = try d.propose("x", base: 1, [("c", .volume(clip: c1, to: 0.5)), ("a", .cut(media: "a.mov", from: 3, to: 5)), ("b", .trim(clip: c3, side: .end, to: 25))], by: .model("m"))
        try d.perform([.trim(clip: c1, side: .end, to: 4)], what: "můj trim")
        try d.perform([.split(clip: c3, at: 28, new: UUID())], what: "můj řez")
        let r = try d.accept(p.id)
        // cutting where the person trimmed and trimming the end the person moved: asked again. The volume is fine
        XCTAssertEqual(r.done, ["e1"])
        XCTAssertEqual(r.problems["e2"], "changed since revision 1: můj trim")
        XCTAssertEqual(r.problems["e3"], "changed since revision 1: můj řez")
        XCTAssertEqual(try d.proposal(p.id).edits.map(\.state), [.accepted, .waiting, .waiting])
        // when the person takes their own changes back, the edits fit again
        try d.undo()
        XCTAssertEqual(try d.result(of: p.id).done, ["e1"])
        try d.undo()
        XCTAssertEqual(try d.result(of: p.id).done, ["e1", "e3"])
        try d.undo()
        XCTAssertEqual(try d.result(of: p.id).done, ["e1", "e2", "e3"])
    }

    /// The person takes back something the model still saw: that is a change since its revision too.
    func testUndoBehindTheProposalConflicts() throws {
        var d = Self.doc()
        let c1 = d.project.clips[0].id
        try d.perform([.trim(clip: c1, side: .end, to: 8)], what: "trim")
        let p = try d.propose("x", base: 2, [("a", .cut(media: "a.mov", from: 7, to: 7.5)), ("b", .trim(clip: c1, side: .end, to: 7.8)), ("c", .cut(media: "b.mov", from: 6, to: 7))], by: .model("m"))
        try d.undo()
        XCTAssertEqual(try d.result(of: p.id).done, ["e1", "e3"])
        XCTAssertEqual(try d.result(of: p.id).problems["e2"], "changed since revision 2: undo: trim")
    }

    /// After a cut inside a clip its name means only the first piece: an edit of the whole clip has to come before.
    func testNamingACutClipIsRefused() throws {
        var d = Self.doc()
        let c1 = d.project.clips[0].id
        XCTAssertThrowsError(try d.propose("x", base: 1, [("a", .cut(media: "a.mov", from: 3, to: 5)), ("b", .volume(clip: c1, to: 0.5))], by: .model("m"))) {
            XCTAssertTrue(($0 as! EditError).text.contains("c1 is in two pieces after edit 1, put this edit before it"))
        }
        let p = try d.propose("x", base: 1, [("b", .volume(clip: c1, to: 0.5)), ("a", .cut(media: "a.mov", from: 3, to: 5))], by: .model("m"))
        try d.accept(p.id)
        XCTAssertEqual(d.project.clips.map(\.volume), [0.5, 0.5, 1, 1])
    }

    func testEditsThatBelongTogether() throws {
        var d = Self.doc()
        let c1 = d.project.clips[0].id, new = UUID()
        let p = try d.propose("x", base: 1, [("a", .split(clip: c1, at: 5, new: new)), ("b", .volume(clip: new, to: 0.3)), ("c", .cut(media: "b.mov", from: 6, to: 7))], by: .model("m"))
        XCTAssertEqual(p.edits.map(\.with), [[], ["e1"], []])
        // taking the second takes the first too
        XCTAssertEqual(try d.accept(p.id, ["e2"]).done, ["e1", "e2"])
        try d.undo()
        XCTAssertEqual(try d.proposal(p.id).edits.map(\.state), [.returned, .returned, .waiting])
        // refusing the first refuses the second
        try d.reject(p.id, ["e1"])
        XCTAssertEqual(try d.proposal(p.id).edits.map(\.state), [.rejected, .rejected, .waiting])
        XCTAssertEqual(try d.accept(p.id).done, ["e3"])
    }

    func testAProposalThatCannotWorkComesBackWhole() throws {
        var d = Self.doc()
        XCTAssertThrowsError(try d.propose("x", base: 1, [("a", .cut(media: "a.mov", from: 3, to: 5)), ("b", .cut(media: "a.mov", from: 12, to: 13))], by: .model("m"))) {
            XCTAssertTrue(($0 as! EditError).text.contains("edit 2: this footage is not on the timeline"))
        }
        XCTAssertTrue(d.proposals.isEmpty)
        XCTAssertThrowsError(try d.propose("x", base: 7, [("a", .cut(media: "a.mov", from: 3, to: 5))], by: .model("m")))
    }

    func testAModelTakesBackOnlyItsOwn() throws {
        var d = Self.doc()
        let c1 = d.project.clips[0].id
        XCTAssertThrowsError(try d.perform([.delete(clip: c1)], what: "x", who: .model("m")))
        try d.perform([.delete(clip: c1)], what: "x")
        XCTAssertThrowsError(try d.undo(who: .model("m")))
        let p = try d.propose("x", base: 2, [("a", .cut(media: "b.mov", from: 6, to: 7))], by: .model("m"))
        XCTAssertThrowsError(try d.withdraw(p.id, by: .model("other")))
        try d.withdraw(p.id, by: .model("m"))
        XCTAssertFalse(try d.proposal(p.id).open)
        var v = d.version(by: "m", name: "kopie")
        try v.perform([.cut(media: "b.mov", from: 6, to: 7)], what: "x", who: .model("m"))
        XCTAssertEqual(d.project.duration, 20, accuracy: 1e-9)
        XCTAssertEqual(v.project.duration, 19, accuracy: 1e-9)
        try v.undo(who: .model("m"))
        XCTAssertEqual(v.project.duration, 20, accuracy: 1e-9)
    }

    func testClearEditsHappenOnlyWhenNobodyTouchedAnything() throws {
        var d = Self.doc()
        let m = Who.model("m"), c3 = d.project.clips[2].id
        let p = try d.propose("ticho", base: 1, [("a", .cut(media: "a.mov", from: 3, to: 5)), ("b", .volume(clip: c3, to: 0))], by: m)
        // only cuts, never anything else, whatever is asked
        XCTAssertEqual(try d.takeClear(p.id, ["e1", "e2"]), ["e1"])
        XCTAssertEqual(d.log.last?.who, m)
        try d.undo()
        // taken back by the person: the same thing never happens by itself again
        let q = try d.propose("znovu", base: d.rev, [("a", .cut(media: "a.mov", from: 3.1, to: 5))], by: m)
        XCTAssertEqual(try d.takeClear(q.id, ["e1"]), [])
        // and not when the person edited meanwhile
        let base = d.rev
        try d.perform([.volume(clip: c3, to: 0.5)], what: "ruka")
        let r = try d.propose("pozdě", base: base, [("a", .cut(media: "b.mov", from: 6, to: 7))], by: m)
        XCTAssertEqual(try d.takeClear(r.id, ["e1"]), [])
        XCTAssertEqual(try d.accept(r.id).done, ["e1"])
    }

    // MARK: Locks

    func testLockedFootageStays() throws {
        var d = Self.doc()
        let c1 = d.project.clips[0].id, c2 = d.project.clips[1].id, line = d.project.captionTracks[0].cues[0].id
        let l = try d.lock("a.mov", 2, 6, why: "vtip")
        for no: EditCommand in [.cut(media: "a.mov", from: 5, to: 7), .delete(clip: c1), .trim(clip: c1, side: .end, to: 5), .volume(clip: c1, to: 0), .speed(clip: c1, to: 2), .off(clip: c1, true),
                                .move(clip: c1, after: c2), .caption(line: line, text: "jinak"), .deleteCaption(line: line), .insert(media: "a.mov", from: 3, to: 4, length: 40, after: c2, new: UUID())] {
            XCTAssertThrowsError(try d.perform([no], what: "x"), "\(no)") { XCTAssertTrue(($0 as! EditError).text.hasPrefix("locked"), "\($0)") }
        }
        // around it everything goes, also a split inside: it plays the same
        for yes: EditCommand in [.cut(media: "a.mov", from: 0, to: 1.9), .cut(media: "a.mov", from: 6.1, to: 8), .cut(media: "b.mov", from: 6, to: 7), .split(clip: c1, at: 4, new: UUID())] {
            XCTAssertNoThrow(try d.perform([yes], what: "x"), "\(yes)")
        }
        let p = try? d.propose("x", base: d.rev, [("a", .cut(media: "a.mov", from: 3, to: 4))], by: .model("m"))
        XCTAssertNil(p)
        try d.unlock(l.id)
        XCTAssertNoThrow(try d.perform([.cut(media: "a.mov", from: 3, to: 4)], what: "x"))
    }

    /// Something locked after a proposal was made holds too.
    func testLockAfterTheProposal() throws {
        var d = Self.doc()
        let p = try d.propose("x", base: 1, [("a", .cut(media: "a.mov", from: 3, to: 5)), ("b", .cut(media: "b.mov", from: 6, to: 7))], by: .model("m"))
        try d.lock("a.mov", 4, 6, why: "ne")
        let r = try d.accept(p.id)
        XCTAssertEqual(r.done, ["e2"])
        XCTAssertNotNil(r.problems["e1"])
    }

    // MARK: Another device

    func testChangesFromThePhoneAreOneStepAndConflict() throws {
        var d = Self.doc()
        let p = try d.propose("x", base: 1, [("a", .cut(media: "a.mov", from: 3, to: 5)), ("b", .cut(media: "b.mov", from: 6, to: 7))], by: .model("m"))
        var phone = d.project
        phone.clips[0].outPoint = 4
        phone.modified = Date()
        d.takeChanges(from: phone)
        XCTAssertEqual(d.log.last?.who, .elsewhere)
        XCTAssertEqual(try d.accept(p.id).done, ["e2"])
        try d.undo()
        try d.undo()
        XCTAssertEqual(d.project.clips[0].outPoint, 10)
    }

    // MARK: At random

    private struct Dice: RandomNumberGenerator {
        var s: UInt64
        mutating func next() -> UInt64 { s = s &* 6364136223846793005 &+ 1442695040888963407; var x = s; x ^= x >> 33; x = x &* 0xff51afd7ed558ccd; x ^= x >> 33; return x }
    }

    private func command(_ p: Project, _ g: inout Dice) -> EditCommand {
        func t(_ a: Double, _ b: Double, _ g: inout Dice) -> Double { (Double.random(in: a...max(a, b), using: &g) * 25).rounded() / 25 }
        let c = p.clips.randomElement(using: &g)!, other = p.clips.randomElement(using: &g)!
        switch Int.random(in: 0..<14, using: &g) {
        case 0...4:
            let a = t(c.inPoint, c.outPoint, &g)
            return .cut(media: c.mediaFile, from: a, to: a + t(0.08, 2, &g))
        case 5: return .split(clip: c.id, at: t(c.inPoint, c.outPoint, &g), new: UUID())
        case 6: return .trim(clip: c.id, side: Bool.random(using: &g) ? .start : .end, to: t(0, 40, &g))
        case 7: return p.clips.count > 3 ? .delete(clip: c.id) : .volume(clip: c.id, to: 1)
        case 8: return .move(clip: c.id, after: Bool.random(using: &g) ? nil : other.id)
        case 9: let a = t(0, 38, &g); return .insert(media: c.mediaFile, from: a, to: a + 1.2, length: 40, after: other.id, new: UUID())
        case 10: return .volume(clip: c.id, to: t(0, 2, &g))
        case 11: return .speed(clip: c.id, to: [0.5, 1, 1.5, 2].randomElement(using: &g)!)
        case 12: return p.captionTracks[0].cues.randomElement(using: &g).map { .caption(line: $0.id, text: "jiný text") } ?? .off(clip: c.id, false)
        default: return .addText(new: UUID(), text: "text", clip: c.id, at: t(c.inPoint, c.outPoint, &g), length: 1)
        }
    }

    private func sound(_ d: ProjectDoc, _ why: String) {
        let p = d.project
        XCTAssertEqual(Set(p.clips.map(\.id)).count, p.clips.count, "two clips with one id, \(why)")
        XCTAssertEqual(Set(p.overlays.map(\.id)).count, p.overlays.count, "two layers with one id, \(why)")
        for c in p.clips { XCTAssertTrue(c.inPoint >= 0 && c.outPoint <= c.sourceDuration + 1e-6 && c.outPoint - c.inPoint > 0.04, "\(c.span), \(why)") }
        let cues = p.captionTracks[0].cues
        XCTAssertTrue(zip(cues, cues.dropFirst()).allSatisfy { $0.start <= $1.start }, "captions out of order, \(why)")
        XCTAssertTrue(p.clips.allSatisfy { d.names[$0.id] != nil }, why)
        XCTAssertEqual(Set(d.names.values).count, d.names.count, "one name twice, \(why)")
    }

    /// A person edits while a model thinks: nothing breaks, locks hold, what was accepted is what was shown, and undo
    /// goes back exactly.
    func testRandomPersonAndModel() throws {
        var proposed = 0, done = 0, waits = 0, undos = 0
        for seed in 0..<(ProcessInfo.processInfo.environment["BOMBOCUT_RANDOM"].flatMap(Int.init) ?? 300) {
            var g = Dice(s: UInt64(seed) &* 7919 + 1), d = Self.doc(), steps: [Project] = []
            func person(_ n: Int) {
                for _ in 0..<n {
                    let was = d.project
                    let c = (0..<Int.random(in: 1...2, using: &g)).map { _ in command(d.project, &g) }
                    if (try? d.perform(c, what: "ruka")) != nil { steps.append(was) } else { XCTAssertEqual(d.project, was, "a failed edit left something behind, seed \(seed)") }
                }
            }
            func locked() -> [String] {
                d.locks.map { l in
                    d.project.clips.filter { $0.mediaFile == l.media && $0.inPoint < l.to - 0.002 && $0.outPoint > l.from + 0.002 }
                        .map { "\(max($0.inPoint, l.from).short)-\(min($0.outPoint, l.to).short) \($0.volume) \($0.speed)" }.joined(separator: " ")
                }
            }
            person(3)
            if let c = d.project.clips.randomElement(using: &g), c.outPoint - c.inPoint > 1 { try? d.lock(c.mediaFile, c.inPoint + 0.2, c.inPoint + 0.8, why: "x") }
            let held = locked(), base = d.rev
            var scratch = d.project, edits: [(why: String, command: EditCommand)] = []
            for _ in 0..<8 {
                let c = command(scratch, &g)
                var n = scratch
                if (try? n.apply(c)) != nil { scratch = n; edits.append(("proč", c)) }
            }
            // what the locks refuse is left out, like a model would after reading the reasons
            var pr: ProjectDoc.Proposal?
            while pr == nil, !edits.isEmpty { do { pr = try d.propose("návrh", base: base, edits, by: .model("m")) } catch { edits.removeLast() } }
            person(3)
            sound(d, "seed \(seed) before")
            if let pr {
                proposed += pr.edits.count
                let some = Set(pr.edits.filter { _ in Int.random(in: 0..<3, using: &g) > 0 }.map(\.id))
                for part in [some, Set(pr.edits.map(\.id)).subtracting(some)] where !part.isEmpty {
                    let was = d.project
                    var chosen = part, more = true
                    while more { let w = Set(pr.edits.filter { chosen.contains($0.id) }.flatMap(\.with)).subtracting(chosen); chosen.formUnion(w); more = !w.isEmpty }
                    let shown = try d.result(of: pr.id, only: chosen)
                    let r = try d.accept(pr.id, part)
                    XCTAssertEqual(r.done, shown.done)
                    if r.done.isEmpty { XCTAssertEqual(d.project, was) } else { steps.append(was); same(d.project, shown.project) }
                    done += r.done.count
                }
                waits += try d.proposal(pr.id).edits.filter { $0.state == .waiting && $0.problem != nil }.count
            }
            sound(d, "seed \(seed) after")
            XCTAssertEqual(locked().map { $0.split(separator: " ").count }.isEmpty, held.isEmpty)
            for (a, b) in zip(held, locked()) { XCTAssertEqual(Self.joined(a), Self.joined(b), "a locked part changed, seed \(seed)") }
            // back to the very start, each step exactly
            if let l = d.locks.first { try d.unlock(l.id) }
            while let was = steps.popLast() { try d.undo(); same(d.project, was); undos += 1 }
            XCTAssertThrowsError(try d.undo())
        }
        print("RANDOM proposed \(proposed), accepted \(done), left waiting with a reason \(waits), undone \(undos)")
        XCTAssertGreaterThan(done, 100)
    }

    /// Two pieces of a locked part next to each other are the same as one (a split plays the same).
    private static func joined(_ s: String) -> [String] {
        var out: [(Double, Double, String)] = []
        let w = s.split(separator: " ").map(String.init)
        for k in stride(from: 0, to: w.count, by: 3) {
            let r = w[k].split(separator: "-").compactMap { Double($0) }, look = w[k + 1] + w[k + 2]
            if let l = out.last, abs(l.1 - r[0]) < 0.011, l.2 == look { out[out.count - 1].1 = r[1] } else { out.append((r[0], r[1], look)) }
        }
        return out.map { "\($0.0) \($0.1) \($0.2)" }
    }
}
