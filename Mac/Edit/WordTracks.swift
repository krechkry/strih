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
