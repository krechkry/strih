import AVFoundation
import CoreImage
import ImageIO

/// A GIF of the person's own, made on this Mac: a part of a video (at most 5 s, as on the iPhone) or pictures one after
/// another, whole or with a person or the main thing cut out. It is an animated PNG with full see-through edges, and
/// goes into the project the same way as any other GIF.
enum OwnGif {
    /// nil: the whole picture stays.
    typealias Cut = SubjectMask.Kind

    static let steps = 0.05...2.0

    static func film(_ url: URL, from: Double, length: Double, cut: Cut?, how: @escaping @Sendable (Double) -> Void = { _ in }) async throws -> Data {
        if let cut { return try await GifMaker.make(from: url, start: from, length: length, kind: cut, progress: how) }
        let gen = GifMaker.generator(for: url), times = GifMaker.times(start: from, length: length)
        var all: [CGImage] = []
        for (k, t) in times.enumerated() {
            try Task.checkCancellation()
            if let i = try? await gen.image(at: CMTime(seconds: t, preferredTimescale: 600)).image { all.append(i) }
            how(Double(k + 1) / Double(times.count))
        }
        guard !all.isEmpty else { throw GifMaker.Failure.noVideo }
        return try packed(all, 1 / GifMaker.fps)
    }

    /// `each`: how long one picture stays.
    static func pictures(_ urls: [URL], each: Double, cut: Cut?, how: @escaping @Sendable (Double) -> Void = { _ in }) async throws -> Data {
        var all: [CGImage] = []
        for (k, u) in urls.enumerated() {
            try Task.checkCancellation()
            guard let i = picture(u) else { throw EditError(L("\(u.lastPathComponent) can't be opened.", "\(u.lastPathComponent) nejde otevřít.")) }
            all.append(cut.flatMap { GifMaker.cutOut(CIImage(cgImage: i), kind: $0) } ?? i)
            how(Double(k + 1) / Double(urls.count))
        }
        guard !all.isEmpty else { throw GifMaker.Failure.noVideo }
        all = sameSize(all)
        if cut != nil {
            guard let box = GifMaker.subjectBox(all) else { throw GifMaker.Failure.nothingFound }
            all = all.compactMap { $0.cropping(to: box) }
        }
        return try packed(all, min(max(each, steps.lowerBound), steps.upperBound))
    }

    static func picture(_ u: URL, side: CGFloat = GifMaker.maxSide) -> CGImage? {
        let o: [CFString: Any] = [kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceCreateThumbnailWithTransform: true, kCGImageSourceThumbnailMaxPixelSize: side]
        return CGImageSourceCreateWithURL(u as CFURL, nil).flatMap { CGImageSourceCreateThumbnailAtIndex($0, 0, o as CFDictionary) }
    }

    /// Pictures of different shapes: each whole in the middle of one frame, see-through around.
    static func sameSize(_ all: [CGImage]) -> [CGImage] {
        let w = all.map(\.width).max() ?? 1, h = all.map(\.height).max() ?? 1
        guard all.contains(where: { $0.width != w || $0.height != h }) else { return all }
        return all.compactMap { i in
            guard let c = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
            let k = min(Double(w) / Double(i.width), Double(h) / Double(i.height)), size = CGSize(width: Double(i.width) * k, height: Double(i.height) * k)
            c.interpolationQuality = .high
            c.draw(i, in: CGRect(x: (Double(w) - size.width) / 2, y: (Double(h) - size.height) / 2, width: size.width, height: size.height))
            return c.makeImage()
        }
    }

    private static func packed(_ all: [CGImage], _ delay: Double) throws -> Data {
        // (one picture doesn't move, but it is still a sticker: two of the same make it a film that lasts)
        guard let d = GifMaker.apng(all.count == 1 ? all + all : all, delay: delay) else { throw GifMaker.Failure.cantWrite }
        return d
    }

    /// Written down under this name, so what is made of it is called so.
    static func file(_ d: Data, name: String) throws -> URL {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("gif-" + UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let clean = name.components(separatedBy: CharacterSet(charactersIn: "/:")).joined(separator: "-"), u = dir.appendingPathComponent((clean.isEmpty ? "GIF" : clean) + ".png")
        try d.write(to: u)
        return u
    }

    /// What was made for one place in a video isn't footage: the panel doesn't list it, and it is called only a GIF.
    static let madeName = "gif-made-"

    /// As a clip of a project, a film that goes round and round.
    static func clip(_ d: Data) async throws -> Clip {
        let u = try file(d, name: "GIF")
        defer { try? FileManager.default.removeItem(at: u.deletingLastPathComponent()) }
        var gif = try await GifVideo.make(from: u)
        let to = Paths.mediaURL(madeName + gif.url.lastPathComponent.dropFirst(4))
        try FileManager.default.moveItem(at: gif.url, to: to)
        gif.url = to
        return Media.gifClip(gif, duration: try await Media.probe(gif.url).duration)
    }
}

extension EditInput {
    /// {"do":"gif","src":"A3","from":2,"to":4.5,"cut":"person"}: a GIF made of footage right here, over the picture.
    func ownGif(_ src: String, _ x: [String: Any]) async throws -> Clip {
        let s = try doc.file(src), url = Paths.mediaURL(try await bring(s))
        var long = s.length ?? 0
        if long <= 0 { long = (try? await Media.probe(url).duration) ?? 0 }
        func number(_ k: String) -> Double? { (x[k] as? NSNumber)?.doubleValue }
        var cut: OwnGif.Cut?
        switch x["cut"] as? String ?? "person" {
        case "person": cut = .person
        case "subject": cut = .subject
        case "none": cut = nil
        default: throw EditError("\"cut\" is person, subject (the main thing) or none (the whole picture)")
        }
        if s.still == true { return try await OwnGif.clip(OwnGif.pictures([url], each: 0.5, cut: cut)) }
        guard let a = number("from"), let b = number("to") else { throw EditError("say which part of \(src): \"from\" and \"to\" in its seconds, at most \(Int(GifMaker.maxLength)) s") }
        guard a >= -0.001, b <= long + 0.05, b - a >= 0.2, b - a <= GifMaker.maxLength + 0.001 else { throw EditError("a GIF is 0.2 to \(Int(GifMaker.maxLength)) s of footage, \(src) runs from 0 to \(long.short)") }
        do { return try await OwnGif.clip(OwnGif.film(url, from: max(0, a), length: b - a, cut: cut)) } catch GifMaker.Failure.nothingFound {
            throw EditError("there is nothing to cut out in that part of \(src). Try another part, \"cut\":\"subject\" or \"none\"")
        }
    }
}
