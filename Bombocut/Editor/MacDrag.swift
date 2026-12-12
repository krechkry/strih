import SwiftUI

/// Mac (block 29, Krystof 2026-12-02): things dragged out of the workspace and the Assets onto the timeline. A drag
/// carries a short text: a media file of the project as it is (the Media tab already dragged those into folders),
/// or a tagged item for an effect, a transition, a filter, a sound or a picture. Dropped on a clip, an effect or a
/// filter goes on that clip, a transition on the cut nearest the spot (left or right half of the clip); dropped
/// anywhere on the timeline, media lands at the cut nearest the spot (clips), or at that time (sounds, pictures).
enum DragItem {
    case effect(String)
    case transition(String)
    case cutStyle(String)
    case filter(String)
    /// A picture or a sound outside the project (My library), by its full path.
    case libraryPicture(String)
    case librarySound(String)
    /// A sound of the Sound library (Bombo Library, block 35), by its id.
    case bomboSound(String)
    /// A file of the project (Media tab, Assets "In this project").
    case media(String)

    private static let tag = "bombocut-drag:"

    /// What the drag carries.
    var text: String {
        switch self {
        case .effect(let s): return Self.tag + "effect:" + s
        case .transition(let s): return Self.tag + "transition:" + s
        case .cutStyle(let s): return Self.tag + "cutStyle:" + s
        case .filter(let s): return Self.tag + "filter:" + s
        case .libraryPicture(let s): return Self.tag + "libraryPicture:" + s
        case .librarySound(let s): return Self.tag + "librarySound:" + s
        case .bomboSound(let s): return Self.tag + "bomboSound:" + s
        case .media(let s): return s
        }
    }

    /// A dropped text back to what it was (an untagged text is a media file of the project).
    init?(_ text: String) {
        guard text.hasPrefix(Self.tag) else {
            // a file from the Finder can come as its path: not ours (see `MacDropBridge`)
            if text.isEmpty || text.contains("\n") || text.hasPrefix("/") || text.hasPrefix("file:") { return nil }
            self = .media(text)
            return
        }
        let rest = text.dropFirst(Self.tag.count)
        guard let colon = rest.firstIndex(of: ":") else { return nil }
        let kind = String(rest[..<colon]), value = String(rest[rest.index(after: colon)...])
        switch kind {
        case "effect": self = .effect(value)
        case "transition": self = .transition(value)
        case "cutStyle": self = .cutStyle(value)
        case "filter": self = .filter(value)
        case "libraryPicture": self = .libraryPicture(value)
        case "librarySound": self = .librarySound(value)
        case "bomboSound": self = .bomboSound(value)
        default: return nil
        }
    }

    /// Goes on a clip (an effect, a filter, a transition): dropped on empty timeline it needs a clip under it.
    var forClip: Bool {
        switch self {
        case .effect, .filter: return true
        default: return false
        }
    }
}

/// Files from the Finder dropped on the timeline land in the timeline's own drop first (it takes text): they are
/// handed on to the editor's Finder import, as if they had been dropped anywhere else in the window.
enum MacDropBridge {
    @MainActor static var files: (([URL]) -> Void)?

    /// The texts that are files (a path or a file URL).
    static func fileURLs(_ texts: [String]) -> [URL] {
        texts.compactMap { t in
            if t.hasPrefix("file:") { return URL(string: t) }
            if t.hasPrefix("/") { return URL(fileURLWithPath: t) }
            return nil
        }
    }

    /// Hands Finder files on; true when there were some.
    @MainActor static func pass(_ texts: [String]) -> Bool {
        let urls = fileURLs(texts)
        guard !urls.isEmpty, let files else { return false }
        files(urls)
        return true
    }
}

extension EditorModel {
    /// Something dropped on clip `id`. `side`: where on the clip, 0 = its left edge, 1 = its right edge.
    @discardableResult
    func macDrop(_ texts: [String], onClip id: UUID, side: Double) -> Bool {
        guard let i = project.clips.firstIndex(where: { $0.id == id }) else { return false }
        if MacDropBridge.pass(texts) { return true }
        var done = false
        for t in texts {
            guard let item = DragItem(t) else { continue }
            switch item {
            case .effect(let raw):
                guard let k = FXKind(rawValue: raw) else { continue }
                selectForDrop(id)
                if project.clips[i].fx?.kind != k { setFX(k) }
                done = true
            case .filter(let fid):
                selectForDrop(id)
                setFilter(FilterLibrary.pick(fid))
                done = true
            case .transition, .cutStyle:
                // the left half: the cut into this clip, the right half: the cut after it
                let cut = side < 0.5 ? i - 1 : i
                done = dropTransition(item, cut: cut) || done
            default:
                // media and pictures and sounds: at the cut on that side of the clip
                let starts = project.clipStarts
                let at = side < 0.5 ? starts[i] : starts[i] + project.clips[i].duration
                done = macDrop([t], at: at) || done
            }
        }
        return done
    }

    /// Something dropped on layer `id` (a text, picture or video in an upper row), `x` seconds into it: effects and
    /// filters go on the layer itself, everything else lands on the timeline at that time, as beside the layer.
    @discardableResult
    func macDrop(_ texts: [String], onLayer id: UUID, at x: Double) -> Bool {
        if MacDropBridge.pass(texts) { return true }
        guard let o = project.overlays.first(where: { $0.id == id }) else { return false }
        var done = false
        for t in texts {
            switch DragItem(t) {
            case .effect(let raw):
                guard let k = FXKind(rawValue: raw) else { continue }
                pause()
                macSelectOverlay(id)
                guard k.fits(o) else {
                    showToast(loc(o.isAdjustment ? "Drop it on a clip" : "This effect doesn't go on texts"))
                    continue
                }
                if o.fx?.kind != k { setFX(k) }
                done = true
            case .filter(let fid):
                guard o.takesFilter else { showToast(loc("Drop it on a clip")); continue }
                pause()
                macSelectOverlay(id)
                setFilter(FilterLibrary.pick(fid))
                done = true
            default:
                done = macDrop([t], at: o.start + x) || done
            }
        }
        return done
    }

    /// Something dropped on the timeline at time `t` (not on a clip).
    @discardableResult
    func macDrop(_ texts: [String], at t: Double) -> Bool {
        if MacDropBridge.pass(texts) { return true }
        var done = false
        for text in texts {
            guard let item = DragItem(text) else { continue }
            switch item {
            case .effect, .filter:
                // on empty timeline: the clip at that time, if there is one
                if let i = clipIndex(at: t) {
                    done = macDrop([text], onClip: project.clips[i].id, side: 0.5) || done
                } else {
                    showToast(loc("Drop it on a clip"))
                }
            case .transition, .cutStyle:
                done = dropTransition(item, cut: nearestCut(to: t) - 1) || done
            case .media(let file):
                done = dropMedia(file, at: t) || done
            case .librarySound(let path):
                pause()
                scrub(to: t)
                Task { await addAudioFile(URL(fileURLWithPath: path)) }
                done = true
            case .bomboSound(let id):
                // a Sound library sound: where it was dropped (downloaded first if it isn't on this Mac)
                guard let item = SoundLibrary.shared.items.first(where: { $0.id == id }) else { continue }
                LibraryPreview.shared.stop()
                pause()
                scrub(to: t)
                Task { await addLibrarySound(item) }
                done = true
            case .libraryPicture(let path):
                pause()
                scrub(to: t)
                Task {
                    guard let copy = try? Media.copyIn(URL(fileURLWithPath: path)) else { return }
                    await addMediaOverlay(url: copy, isVideo: false)
                }
                done = true
            }
        }
        return done
    }

    /// The clip playing at time `t`.
    private func clipIndex(at t: Double) -> Int? {
        let starts = project.clipStarts
        return project.clips.indices.first { t >= starts[$0] && t < starts[$0] + project.clips[$0].duration }
    }

    private func selectForDrop(_ id: UUID) {
        pause()
        if selectedClipID != id { macSelectClip(id) }
    }

    private func dropTransition(_ item: DragItem, cut k: Int) -> Bool {
        guard k >= 0, k + 1 < project.clips.count else {
            showToast(loc("A transition needs a cut between two clips"))
            return false
        }
        switch item {
        case .transition(let raw):
            guard let a = MotionAnim(rawValue: raw) else { return false }
            macTransition(cut: k) { setCutTransition(a) }
        case .cutStyle(let raw):
            guard let s = CutStyleKind(rawValue: raw) else { return false }
            macTransition(cut: k) { setCutStyle(s) }
        default:
            return false
        }
        return true
    }

    /// A file of the project used once more: a video or picture as a new clip at the cut nearest `t` (a copy of how
    /// the project already uses it, without its edits), a sound at `t`, a picture only used on top as a layer at `t`.
    private func dropMedia(_ file: String, at t: Double) -> Bool {
        pause()
        if let from = project.clips.first(where: { $0.mediaFile == file }) {
            var c = Clip(mediaFile: from.mediaFile, sourceDuration: from.sourceDuration)
            c.aspect = from.aspect
            c.still = from.still
            c.asset = from.asset
            c.desqueeze = from.desqueeze
            // the cut nearest the spot: 0 = before the first clip, count = after the last
            let k = min(max(0, nearestCut(to: t)), project.clips.count)
            mutate { $0.clips.insert(c, at: min(k, $0.clips.count)) }
            selectedClipID = c.id
            if let i = project.clips.firstIndex(where: { $0.id == c.id }) { scrub(to: project.clipStarts[i]) }
            return true
        }
        if let s = project.soundFiles.first(where: { $0.file == file }) {
            placeAudio(file: s.file, name: s.name, sourceDuration: s.length, at: t)
            return true
        }
        if project.overlays.contains(where: { $0.kind.mediaFile == file }) {
            let url = Paths.mediaURL(file)
            let video = project.overlays.first(where: { $0.kind.mediaFile == file })?.kind.isVideo ?? false
            scrub(to: t)
            Task { await addMediaOverlay(url: url, isVideo: video) }
            return true
        }
        return false
    }
}

/// The lime frame on the clip something is dragged over.
struct DropMark: View {
    let inset: CGFloat

    var body: some View {
        RoundedRectangle(cornerRadius: 6)
            .strokeBorder(Theme.accent, style: StrokeStyle(lineWidth: 3, dash: [7, 4]))
            .background(Theme.accent.opacity(0.18), in: RoundedRectangle(cornerRadius: 6))
            .padding(.trailing, inset)
            .allowsHitTesting(false)
    }
}
