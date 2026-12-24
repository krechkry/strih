import XCTest
@testable import Bombocut

/// What the steps of a vlog and a podcast count with: the talk that stays, what can be cleaned out of it, shots over it.
final class VlogTests: XCTestCase {
    /// Words said one after another from `at`, half a second each. "|" is a pause of a second.
    private func say(_ text: String, at: Double = 0) -> [Spoken.Word] {
        var t = at, out: [Spoken.Word] = []
        for w in text.split(separator: " ") { if w == "|" { t += 1; continue }; out.append(.init(text: String(w), from: t, to: t + 0.4)); t += 0.5 }
        return out
    }
    private func line(_ w: [Spoken.Word]) -> [CaptionWord] { w.map { CaptionWord(text: $0.text, start: $0.from, end: $0.to) } }

    func testWhoTalks() {
        let long = say("tak jsem konečně tady a řeknu vám, jak to celé bylo od začátku až do konce")
        XCTAssertTrue(Vlog.talks(.init(media: "a", length: 12, words: long)))
        XCTAssertFalse(Vlog.talks(.init(media: "a", length: 60, words: say("jé hele pojď sem"))), "a few words shouted on the way")
        XCTAssertFalse(Vlog.talks(.init(media: "a", length: 8)))
        XCTAssertTrue(Vlog.talks(.init(media: "a", length: 60, words: say("jé hele pojď sem"), talk: [.init(from: 1, to: 5)])), "but looking into the camera")
    }

    func testOnlyTheTalkStays() {
        var w = say("tak jsme tady", at: 3)
        w += say("a jdeme zpátky", at: 20)
        let r = Vlog.spans(.init(media: "a", length: 30, words: w))
        XCTAssertEqual(r.count, 2)
        XCTAssertEqual(r[0].lowerBound, 2.7, accuracy: 0.001)
        XCTAssertEqual(r[0].upperBound, 4.9, accuracy: 0.001)
        XCTAssertEqual(r[1].upperBound, 21.9, accuracy: 0.001)
        // the shot ends with the last word
        XCTAssertEqual(Vlog.spans(.init(media: "a", length: 21.5, words: w)).last?.upperBound, 21.5)
    }

    func testCleaningCountsFirst() {
        let w = line(say("dobrý den ehm vítejte | | u nás doma"))
        let c = Cleaning.find(w, end: 8)
        XCTAssertEqual(c.pauses.count, 1)
        XCTAssertEqual(c.fillers.count, 1)
        XCTAssertTrue(c.again.isEmpty)
        // a pause stays a short breath
        XCTAssertEqual(Cleaning.length(c.pauses), 2.1 - 0.25, accuracy: 0.001)
        XCTAssertEqual(Cleaning.find(w, end: 8, pause: 3).pauses.count, 0)
        XCTAssertTrue(Cleaning.find([], end: 0).all().isEmpty)
    }

    func testTheLastWholeTryStays() throws {
        let w = line(say("cesta na vrchol trvá asi dvě hodiny. | cesta na vrchol trvá. | cesta na vrchol trvá asi dvě hodiny a je prudká. | potom jsme šli domů"))
        let c = Cleaning.find(w, end: 40)
        let a = try XCTUnwrap(c.again.first)
        XCTAssertEqual(c.again.count, 1)
        XCTAssertEqual(a.goes.count, 2)
        XCTAssertTrue(a.text.hasSuffix("prudká."))
        // nothing of the one that stays goes
        XCTAssertFalse(a.goes.contains { $0.overlaps(a.stays) })
        // the same words a long time later are said on purpose
        let far = line(say("cesta na vrchol trvá asi dvě hodiny.") + say("cesta na vrchol trvá asi dvě hodiny.", at: 200))
        XCTAssertTrue(Cleaning.find(far, end: 300).again.isEmpty)
        // left out by the person
        XCTAssertEqual(c.all(pauses: false, fillers: false, except: [a.id]), [])
    }

    /// Two shots right after each other without a pause: what ends one isn't the start of the sentence in the next.
    func testASentenceEndsWithItsClip() {
        let one = say("hledala jsem klíče"), two = say("cesta na vrchol trvá asi dvě hodiny", at: 1.5), three = say("cesta na vrchol trvá asi dvě hodiny a je prudká", at: 5)
        let c = Cleaning.find(line(one + two + three), end: 12, cuts: [0, 1.45, 4.9])
        XCTAssertEqual(c.again.count, 1)
        XCTAssertEqual(c.again.first?.goes.count, 1)
        XCTAssertEqual(c.again.first?.goes.first?.lowerBound ?? 0, 1.45, accuracy: 0.06)
    }

    /// The first try goes as a whole: neither the breath before its first word nor the silence between two tries stays.
    func testNoCrumbsStay() {
        let w = [10.3, 14.6, 19].flatMap { line(say("cesta na vrchol trvá asi dvě hodiny.", at: $0)) }
        let c = Cleaning.find(w, end: 30, cuts: [0, 10])
        XCTAssertEqual(c.again.first?.goes.count, 2)
        for all in [c.all(), c.all(pauses: false)] {
            XCTAssertEqual(all.first?.lowerBound ?? 0, 10, accuracy: 0.001, "the start of the clip goes with it")
            XCTAssertEqual(all.count, 1, "nothing flashes between the tries")
            XCTAssertLessThan(all.last?.upperBound ?? 99, 19, "and the one that stays is whole")
        }
        // in a marked part nothing goes outside of it
        XCTAssertGreaterThanOrEqual(c.only(in: [10.1...17]).all().first?.lowerBound ?? 0, 10.1 - 0.001)
        // a breath before a word that stays isn't a crumb
        XCTAssertEqual(Cleaning.crumbless([5...6], kept: [4.8...4.9, 6.3...6.5], cuts: [4.6, 6.8]), [5...6])
    }

    /// A shot between two talks isn't a pause, whether nobody speaks in it or nobody has written it down yet.
    func testAShotIsNoPause() {
        let words = line(say("tak jsem tady a začínáme") + say("a zase zpátky doma u nás", at: 23))
        let late = Vlog.Film(media: "late", length: 10, words: say("tohle ještě v textu není a přitom se tu mluví celou dobu", at: 1)), view = Vlog.Film(media: "view", length: 10)
        let a = Vlog.Film(media: "a", length: 40, words: say("tak jsem tady a začínáme") + say("a zase zpátky doma u nás", at: 23))
        func clip(_ m: String, _ from: Double, _ to: Double) -> Clip { var c = Clip(mediaFile: m, sourceDuration: 40); (c.inPoint, c.outPoint) = (from, to); return c }
        var p = Project(name: "Vlog")
        p.clips = [clip("a", 0, 3), clip("late", 0, 10), clip("view", 0, 10), clip("a", 23, 26)]
        let film = { (m: String) in [a, late, view].first { $0.media == m } }, some = p.wordless(words, film: film)
        XCTAssertEqual(some.map(\.at), [3...13, 13...23])
        XCTAssertEqual(some.map(\.untold), [true, false])
        XCTAssertEqual(Cleaning.find(words, end: 26, cuts: p.clipStarts).pauses.count, 1)
        XCTAssertTrue(Cleaning.find(words, end: 26, cuts: p.clipStarts, shots: some.map(\.at)).pauses.isEmpty)
        // a silent piece of a talk is a pause as before
        p.clips = [clip("a", 0, 3), clip("a", 5, 15), clip("a", 23, 26)]
        XCTAssertTrue(p.wordless(line(say("tak jsem tady a začínáme") + say("a zase zpátky doma u nás", at: 13)), film: film).isEmpty)
    }

    /// A shot whose time is full waits, it doesn't go to a talk about something else.
    func testAShotWithoutRoomWaits() {
        let day = Date(timeIntervalSince1970: 1_800_000_000), text = "první věta je tady. druhá věta je tady. třetí věta je tady. čtvrtá věta je tady."
        let talks = (0..<3).map { Vlog.Film(media: "t\($0)", length: 8.5, taken: day + Double($0) * 3600, words: say(text)) }
        let shots = (0..<5).map { Vlog.Film(media: "s\($0)", length: 10, taken: day + 60 + Double($0)) }
        var p = Project(name: "Vlog")
        p.clips = talks.map { Clip(mediaFile: $0.media, sourceDuration: 8.5) }
        var words: [CaptionWord] = []
        for (k, t) in talks.enumerated() {
            let start: Double = Double(k) * 8.5
            for w in t.words { words.append(CaptionWord(text: w.text, start: w.from + start, end: w.to + start)) }
        }
        let o = Vlog.offers(talks + shots, in: p, words: words)
        XCTAssertFalse(o.isEmpty)
        XCTAssertLessThan(o.count, 5)
        XCTAssertTrue(o.allSatisfy { $0.at + $0.length < 17 && $0.near }, "not to the talk two hours later")
        XCTAssertLessThan(o.first?.at ?? 99, 8.5)
        // nobody knows when it was shot: anywhere, and it is said
        var some = shots[0]
        some.taken = nil
        XCTAssertEqual(Vlog.offers(talks + [some], in: p, words: words).map(\.near), [false])
    }

    func testAShotGoesWithItsWords() {
        var p = Project(name: "Vlog")
        p.clips = [Clip(mediaFile: "a", sourceDuration: 30)]
        func over(_ at: Double) -> Overlay { Overlay(kind: .video(file: "x\(at)", sourceDuration: 20, inPoint: 0), start: at, duration: 3) }
        p.overlays = [over(5), over(12), over(20)]
        XCTAssertEqual(p.leftAlone([4...7]), [p.overlays[0].id])
        XCTAssertEqual(p.leftAlone([12...12.5, 14...14.4]), [], "most of it is still there")
        XCTAssertEqual(p.leftAlone([12...13, 14...14.8]), [p.overlays[1].id])
    }

    func testStretchesDontTouch() {
        XCTAssertEqual(Cleaning.merged([5...6, 1...2, 1.5...3, 3.05...4]), [1...4, 5...6])
    }

    func testShotsGoOverTheTalkFilmedAround() throws {
        let day = Date(timeIntervalSince1970: 1_800_000_000)
        let text = "první věta je tady. druhá věta je tady. třetí věta je tady. čtvrtá věta je tady. pátá věta je tady. šestá věta je tady."
        let a = Vlog.Film(media: "a", length: 13, taken: day, words: say(text)), b = Vlog.Film(media: "b", length: 13, taken: day + 3600, words: say(text))
        let x = Vlog.Film(media: "x", length: 20, taken: day + 60, good: [.init(from: 2, to: 6, score: 40), .init(from: 10, to: 14, score: 90)])
        let y = Vlog.Film(media: "y", length: 2, taken: day + 4000), z = Vlog.Film(media: "z", length: 5, taken: day - 60, still: true)
        var p = Project(name: "Vlog")
        p.clips = [Clip(mediaFile: "a", sourceDuration: 13), Clip(mediaFile: "b", sourceDuration: 13)]
        let words = line(a.words) + line(b.words).map { CaptionWord(text: $0.text, start: $0.start + 13, end: $0.end + 13) }
        let o = Vlog.offers([z, a, x, b, y], in: p, words: words)
        XCTAssertEqual(Set(o.map(\.media)), ["x", "y", "z"])
        for q in o {
            XCTAssertTrue(q.at >= 2 && !(q.at < 15 && q.at > 12.9), "the face is seen first")
            XCTAssertTrue(words.contains { abs($0.start - q.at) < 0.01 }, "it starts with a sentence")
        }
        let ox = try XCTUnwrap(o.first { $0.media == "x" }), oy = try XCTUnwrap(o.first { $0.media == "y" })
        XCTAssertLessThan(ox.at, 13)
        XCTAssertGreaterThanOrEqual(oy.at, 15)
        XCTAssertTrue(ox.from >= 10 && ox.to <= 14, "its best part")
        XCTAssertLessThanOrEqual(oy.length, 2)
        for (l, r) in zip(o, o.dropFirst()) { XCTAssertGreaterThan(r.at, l.at + l.length + 1, "the face comes back between them") }
        // what is in the video isn't offered again
        p.overlays = [Overlay(kind: .video(file: "x", sourceDuration: 20, inPoint: 10), start: 4, duration: 3)]
        XCTAssertFalse(Vlog.offers([a, x, b], in: p, words: words).contains { $0.media == "x" })
        // nobody talks: nothing to go over
        XCTAssertTrue(Vlog.offers([x, y], in: Project(name: ""), words: []).isEmpty)
    }

    /// What a project was filmed with is saved with it, a version that doesn't know it keeps it, and old projects are as
    /// they were.
    func testTheRigIsSaved() throws {
        var p = Project(name: "Podcast")
        XCTAssertNil(try ProjectCoder.encode(p).range(of: Data("\"rig\"".utf8)))
        p.rig = Rig(Rig.podcast, [.init(file: "a.mov", name: "A", length: 60), .init(file: "z.wav", name: "Z", length: 70, isMic: true)])
        p.rig!.parts[1].at = 12.5
        p.rig!.parts[1].rate = 1.00002
        var q = try ProjectCoder.decode(Project.self, from: try ProjectCoder.encode(p))
        XCTAssertEqual(q.rig, p.rig)
        XCTAssertNil(q.sealed)
        // from a newer version
        var text = String(decoding: try ProjectCoder.encode(p), as: UTF8.self)
        text = text.replacingOccurrences(of: "\"kind\":\"podcast\"", with: "\"kind\":\"podcast\",\"mood\":3")
        q = try ProjectCoder.decode(Project.self, from: Data(text.utf8))
        XCTAssertTrue(q.isPodcast)
        XCTAssertTrue(String(decoding: try ProjectCoder.encode(q), as: UTF8.self).contains("\"mood\":3"))
    }
}
