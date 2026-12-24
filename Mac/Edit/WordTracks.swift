import Foundation

// More caption tracks in one project: two languages, or two looks at once.

extension Project {
    /// What a caption track is called: its language, "Čeština 2" for the second one of the same.
    func captionName(_ k: Int) -> String {
        guard captionTracks.indices.contains(k) else { return "" }
        let code = captionTracks[k].language, name = CaptionLanguage.item(code)?.name ?? TranslateLanguage.item(code)?.name ?? code.uppercased()
        let same = captionTracks.indices.filter { captionTracks[$0].language == code }
        return same.first == k ? name : "\(name) \((same.firstIndex(of: k) ?? 0) + 1)"
    }

    /// A caption track goes in: instead of number `at`, or as a new one.
    mutating func lay(_ c: Captions, at k: Int?) {
        if let k, captionTracks.indices.contains(k) { captionTracks[k] = c; activeCaption = k } else { captionTracks.append(c); activeCaption = captionTracks.count - 1 }
    }

    /// Where a track is now that was number `k` in `was`: tracks have no names of their own, their lines say which is which.
    /// nil: it is gone.
    func track(_ k: Int, of was: Project) -> Int? {
        guard was.captionTracks.indices.contains(k) else { return nil }
        let lines = Set(was.captionTracks[k].cues.map(\.id))
        func same(_ n: Int) -> Bool { captionTracks.indices.contains(n) && (lines.isEmpty ? captionTracks[n].cues.isEmpty : captionTracks[n].cues.contains { lines.contains($0.id) }) }
        return same(k) ? k : captionTracks.indices.first(where: same)
    }

    /// A height for one more track: from `y` up until it doesn't lie over another one.
    func freeHeight(_ y: Double) -> Double {
        var y = y
        for _ in 0..<8 {
            guard let t = captionTracks.first(where: { !$0.isOff && abs($0.style.y - y) < 0.075 })?.style else { return y }
            let up = Translating.above(t)
            guard up < y - 0.001 || up < t.y - 0.001, up > 0.081 else { return y }
            y = up
        }
        return y
    }

    /// The captions that say when each word is spoken: those made by listening. A translation only shares out the time of
    /// its lines, so nothing is cut by it.
    func spokenTrack(_ k: Int) -> Int {
        func heard(_ n: Int) -> Bool { captionTracks[n].words.contains { $0.confidence != nil } }
        guard captionTracks.count > 1 else { return 0 }
        if captionTracks.indices.contains(k), heard(k) { return k }
        return captionTracks.indices.first(where: heard) ?? 0
    }

    /// These captions behind the person in the clips (they get a mask that finds the person), or in front of them again.
    mutating func wordsBehind(_ k: Int, _ on: Bool) {
        guard captionTracks.indices.contains(k) else { return }
        captionTracks[k].style.behindSubject = on
        let words = captionTracks.contains { $0.style.behindSubject }, back = overlays.filter(\.behindSubject)
        for p in placedClips where !p.clip.isGap && !p.clip.isOff {
            guard let i = index(p.clip.id) else { continue }
            if on { if clips[i].mask == nil { clips[i].mask = SubjectMask() } } else if clips[i].mask == SubjectMask(), !words, !back.contains(where: { $0.start < p.end && $0.end > p.start }) { clips[i].mask = nil }
        }
    }
}
