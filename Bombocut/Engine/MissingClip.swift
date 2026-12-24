import AVFoundation
#if canImport(UIKit)
import UIKit
#else
import AppKit
import os
#endif

/// What plays where a clip's video isn't on this device (a project from another device whose clips haven't come
/// from iCloud Photos yet, or a file that's gone): a dark picture saying so, as long as the clip. The rest of the
/// project still plays and exports, and the clip plays again by itself once its video is back.
enum MissingClip {
    /// The stand-in video (a held picture, made once per app language and kept in Caches).
    static func url() async -> URL? { await Maker.shared.url() }

    /// One at a time: the preview and an export asking together wait for the same file.
    private actor Maker {
        static let shared = Maker()
        private var making: Task<URL?, Never>?

        func url() async -> URL? {
            if let making { return await making.value }
            let t = Task { await MissingClip.make() }
            making = t
            let u = await t.value
            making = nil
            return u
        }
    }

    private static func make() async -> URL? {
        let text = loc("Clip missing")
        let tag = text.unicodeScalars.map { String($0.value, radix: 16) }.joined().prefix(48)
        let out = Folders.caches
            .appendingPathComponent("missing-v1-\(tag).mov")
        if await usable(out) { return out }
        guard let image = await picture(text) else { return nil }
        // written under another name and moved when it is whole: a file left half written (the app quit meanwhile)
        // was taken for the finished one ever after, and no project that needed it opened again
        let part = out.deletingLastPathComponent().appendingPathComponent("missing-\(UUID().uuidString).mov")
        defer { try? FileManager.default.removeItem(at: part) }
        do {
            _ = try await StillVideo.make(from: image, to: part)
            try? FileManager.default.removeItem(at: out)
            try FileManager.default.moveItem(at: part, to: out)
            return out
        } catch {
            return nil
        }
    }

    /// There and whole: a leftover from an older build can be most of the file and still not open.
    private static func usable(_ u: URL) async -> Bool {
        guard FileManager.default.fileExists(atPath: u.path) else { return false }
        return (try? await AVURLAsset(url: u).loadTracks(withMediaType: .video))?.isEmpty == false
    }

    /// Whether this clip's video is missing on this device.
    static func isMissing(_ clip: Clip) -> Bool {
        #if os(macOS)
        // (on the Mac footage may be a link to a file the app isn't allowed to open: that one is there all the same)
        if !clip.isGap { return Reading.of(clip.mediaFile) != .fine }
        #endif
        return !FileManager.default.fileExists(atPath: Paths.mediaURL(clip.mediaFile).path)
    }

    /// What plays instead of a clip whose video can't be had or is there and doesn't open (nil: it plays). On the Mac it
    /// also says which clip it is and why (`words`, drawn by the compositor).
    static func stand(for clip: Clip, open: (URL) -> AVURLAsset) async -> (Clip, URL, Words?)? {
        #if os(macOS)
        if !clip.isGap {
            var r = Reading.of(clip.mediaFile)
            if r == .fine, await !Reading.plays(open(Paths.mediaURL(clip.mediaFile))) { r = .broken }
            Reading.miss(clip.mediaFile, r)
            guard r != .fine, let u = await url() else { return nil }
            let words = Words(name: Reading.name(clip.mediaFile), why: r.why, shape: clip.aspect ?? 16.0 / 9)
            return (standIn(for: clip, file: u.lastPathComponent), u, words)
        }
        #endif
        var out = isMissing(clip)
        if !out { out = await DamagedMedia.wontOpen(open(Paths.mediaURL(clip.mediaFile))) }
        guard out, let u = await url() else { return nil }
        return (standIn(for: clip, file: u.lastPathComponent), u, nil)
    }

    /// The clip, playing the stand-in for as long as it lasts on the timeline (its look and transition stay).
    static func standIn(for clip: Clip, file: String) -> Clip {
        var c = clip
        let length = max(0.1, clip.duration)
        c.mediaFile = file
        c.sourceDuration = StillVideo.length
        c.inPoint = 0
        c.outPoint = min(StillVideo.length, length)
        c.speed = length > StillVideo.length ? StillVideo.length / length : 1
        c.outerSpeed = 1   // its length is already counted in
        c.speedCurve = nil
        c.reversed = nil
        c.stack = nil
        c.still = true
        c.aspect = 1
        c.keyframes = []
        c.stabilization = nil
        c.tracking = nil
        c.mask = nil
        c.smoothSlowMo = false
        c.motionBlurOn = false
        return c
    }

    /// Which clip it is and why it isn't there, and the shape its picture has.
    struct Words: Hashable, Sendable { var name: String, why: String, shape: Double }

    #if os(macOS)
    private static let cards = OSAllocatedUnfairLock<[String: CIImage]>(uncheckedState: [:])
    /// Black with the words in the middle, `size` pixels.
    static func card(_ w: Words, _ size: CGSize) -> CIImage {
        let key = "\(w.name)|\(w.why)|\(Int(size.width))x\(Int(size.height))"
        if let c = cards.withLockUnchecked({ $0[key] }) { return c }
        let frame = CGRect(origin: .zero, size: size), k = min(size.width, size.height * 1.2)
        let f = UIGraphicsImageRendererFormat()
        f.scale = 1
        let i = UIGraphicsImageRenderer(size: size, format: f).image { ctx in
            UIColor.black.setFill()
            ctx.fill(frame)
            let style = NSMutableParagraphStyle()
            style.alignment = .center
            style.lineBreakMode = .byTruncatingMiddle
            let small = style.mutableCopy() as! NSMutableParagraphStyle
            small.lineBreakMode = .byWordWrapping
            let a = NSAttributedString(string: w.name, attributes: [.font: UIFont.systemFont(ofSize: k * 0.06, weight: .bold), .foregroundColor: UIColor(white: 1, alpha: 0.92), .paragraphStyle: style])
            let b = NSAttributedString(string: w.why, attributes: [.font: UIFont.systemFont(ofSize: k * 0.036, weight: .medium), .foregroundColor: UIColor(white: 1, alpha: 0.6), .paragraphStyle: small])
            a.draw(in: CGRect(x: size.width * 0.06, y: size.height / 2 - k * 0.075, width: size.width * 0.88, height: k * 0.078))
            b.draw(in: CGRect(x: size.width * 0.06, y: size.height / 2 + k * 0.012, width: size.width * 0.88, height: k * 0.14))
        }
        guard let cg = i.cgImage else { return CIImage(color: .black).cropped(to: frame) }
        let c = CIImage(cgImage: cg)
        cards.withLockUnchecked { if $0.count > 400 { $0 = [:] }; $0[key] = c }
        return c
    }
    #endif

    @MainActor
    private static func picture(_ text: String) -> CGImage? {
        let side: CGFloat = 1080
        let f = UIGraphicsImageRendererFormat()
        f.scale = 1
        let img = UIGraphicsImageRenderer(size: CGSize(width: side, height: side), format: f).image { ctx in
            UIColor(red: 0.09, green: 0.095, blue: 0.105, alpha: 1).setFill()
            ctx.fill(CGRect(x: 0, y: 0, width: side, height: side))
            let grey = UIColor(white: 1, alpha: 0.55)
            let cfg = UIImage.SymbolConfiguration(pointSize: 110, weight: .bold)
            if let icon = UIImage(systemName: "icloud.slash", withConfiguration: cfg)?.withTintColor(grey, renderingMode: .alwaysOriginal) {
                icon.draw(at: CGPoint(x: (side - icon.size.width) / 2, y: side / 2 - icon.size.height - 20))
            }
            let style = NSMutableParagraphStyle()
            style.alignment = .center
            let attrs: [NSAttributedString.Key: Any] = [
                .font: UIFont.systemFont(ofSize: 64, weight: .heavy),
                .foregroundColor: grey,
                .paragraphStyle: style,
            ]
            (text as NSString).draw(in: CGRect(x: 60, y: side / 2 + 10, width: side - 120, height: 200), withAttributes: attrs)
        }
        return img.cgImage
    }
}
