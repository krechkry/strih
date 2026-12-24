import AppKit
import AVFoundation
import SwiftUI
import UniformTypeIdentifiers
@testable import Bombocut

/// A GIF of the person's own being made: which part of a video (or which pictures), what is cut out, and how it will move.
@MainActor @Observable
final class GifMaking {
    enum From { case film(URL), pictures([URL]) }
    enum What: Hashable { case person, subject, whole
        var cut: OwnGif.Cut? { switch self { case .person: .person; case .subject: .subject; case .whole: nil } }
    }
    let s: Session, from: From, name: String
    /// The part of the video it can be made of, and how long that is.
    private(set) var span: ClosedRange<Double> = 0...0
    var start = 0.0 { didSet { if start != oldValue { look() } } }
    var length = 3.0 { didSet { if length != oldValue { look() } } }
    /// How long one picture stays.
    var each = 0.4 { didSet { if each != oldValue { look() } } }
    var what = What.person { didSet { if what != oldValue { look() } } }
    /// Small frames for the preview, and how long they take together.
    private(set) var frames: [CGImage] = []
    private(set) var round = 1.0
    private(set) var looking = false
    private(set) var part: Double?
    private(set) var failed: String?
    /// The strip under it.
    private(set) var strip: [CGImage] = []
    /// What the strip shows of a long video.
    private(set) var seen: ClosedRange<Double> = 0...1
    @ObservationIgnored private var task: Task<Void, Never>?
    @ObservationIgnored private var making: Task<Void, Never>?
    @ObservationIgnored private var stripes: Task<Void, Never>?
    private static let wide = 20.0

    var most: Double { min(GifMaker.maxLength, span.upperBound - start) }
    var isFilm: Bool { if case .film = from { true } else { false } }
    var count: Int { if case .pictures(let l) = from { l.count } else { 0 } }

    init(_ s: Session, _ from: From, name: String, span: ClosedRange<Double>? = nil, at: Double? = nil) {
        (self.s, self.from, self.name) = (s, from, name)
        switch from {
        case .pictures(let l):
            what = .whole
            if l.count == 1 { what = .person }
            look()
        case .film(let u):
            Task {
                let long = (try? await Media.probe(u).duration) ?? 0
                guard long > 0.2 else { failed = L("This video can't be opened.", "Tohle video nejde otevřít."); return }
                self.span = span.map { max(0, $0.lowerBound)...min(long, max($0.upperBound, $0.lowerBound + 0.2)) } ?? 0...long
                length = min(3, self.span.long)
                start = min(max(at ?? self.span.lowerBound, self.span.lowerBound), self.span.upperBound - length)
                see(around: start)
                look()
            }
        }
    }

    /// A long video: the strip shows only some seconds around the place, so the part can be taken by hand.
    func see(around t: Double) {
        let w = min(Self.wide, span.long), a = min(max(span.lowerBound, t + length / 2 - w / 2), span.upperBound - w)
        seen = a...(a + w)
        guard case .film(let u) = from else { return }
        stripes?.cancel()
        stripes = Task {
            let g = AVAssetImageGenerator(asset: AVURLAsset(url: u)), n = 12
            g.appliesPreferredTrackTransform = true
            g.maximumSize = CGSize(width: 160, height: 160)
            var out: [CGImage] = []
            for k in 0..<n {
                guard !Task.isCancelled else { return }
                if let i = try? await g.image(at: CMTime(seconds: a + w * (Double(k) + 0.5) / Double(n), preferredTimescale: 600)).image { out.append(i) }
            }
            if !Task.isCancelled { strip = out }
        }
    }

    /// The preview again, a moment after the hand has stopped.
    private func look() {
        task?.cancel()
        failed = nil
        let (from, start, length, each, cut) = (from, start, length, each, what.cut)
        if case .film = from, span.long == 0 { return }
        looking = true
        task = Task {
            try? await Task.sleep(for: .milliseconds(180))
            guard !Task.isCancelled else { return }
            let step = 0.125
            let job = Task.detached(priority: .userInitiated) { () -> [CGImage] in
                var out: [CGImage] = []
                switch from {
                case .film(let u):
                    let g = GifMaker.generator(for: u)
                    g.maximumSize = CGSize(width: 300, height: 300)
                    for k in 0..<max(1, Int(length / step)) {
                        if Task.isCancelled { return [] }
                        guard let i = try? await g.image(at: CMTime(seconds: start + Double(k) * step, preferredTimescale: 600)).image else { continue }
                        out.append(cut.flatMap { GifMaker.cutOut(CIImage(cgImage: i), kind: $0) } ?? i)
                    }
                case .pictures(let l):
                    for u in l { if Task.isCancelled { return [] }; if let i = OwnGif.picture(u, side: 300) { out.append(cut.flatMap { GifMaker.cutOut(CIImage(cgImage: i), kind: $0) } ?? i) } }
                    out = OwnGif.sameSize(out)
                }
                // cut as the finished one will be: only where something is
                if cut != nil { guard let box = GifMaker.subjectBox(out) else { return [] }; out = out.compactMap { $0.cropping(to: box) } }
                return out
            }
            // (a detached one doesn't hear by itself that nobody waits for it)
            let made = await withTaskCancellationHandler { await job.value } onCancel: { job.cancel() }
            guard !Task.isCancelled else { return }
            looking = false
            frames = made
            if case .pictures = from { round = each * Double(max(1, made.count)) } else { round = step * Double(max(1, made.count)) }
            if made.isEmpty { failed = nothing(what) }
        }
    }

    private func nothing(_ w: What) -> String {
        if !isFilm { return L("I can't find anything to cut out there. Try another picture, or All of it.", "Nic k vystřižení tam nevidím. Zkus jiný obrázek, nebo Celý obraz.") }
        return w == .person ? L("I can't see a person there. Try another part, or The main thing.", "Člověka tam nevidím. Zkus jiný kus, nebo Hlavní věc.") : L("I can't find anything to cut out there. Try another part, or All of it.", "Nic k vystřižení tam nevidím. Zkus jiný kus, nebo Celý obraz.")
    }

    func close() {
        for t in [task, making, stripes] { t?.cancel() }
        s.gif = nil
        // (photos were taken out of the project's films only for this)
        if case .pictures(let l) = from { for u in l where u.path.hasPrefix(FileManager.default.temporaryDirectory.path) { try? FileManager.default.removeItem(at: u.deletingLastPathComponent()) } }
    }

    /// Into My things, and over the video when the person wants it there.
    func make(put: Bool) {
        guard part == nil else { return }
        (failed, part) = (nil, 0)
        let (from, start, length, each, cut, name) = (from, start, min(length, most), each, what.cut, name)
        let tell: @Sendable (Double) -> Void = { f in Task { @MainActor [weak self] in if self?.part != nil { self?.part = f } } }
        making = Task {
            do {
                let job = Task.detached(priority: .userInitiated) { () -> URL in
                    let d: Data = switch from {
                    case .film(let u): try await OwnGif.film(u, from: start, length: length, cut: cut, how: tell)
                    case .pictures(let l): try await OwnGif.pictures(l, each: each, cut: cut, how: tell)
                    }
                    try Task.checkCancellation()
                    return try OwnGif.file(d, name: name)
                }
                let url = try await withTaskCancellationHandler { try await job.value } onCancel: { job.cancel() }
                defer { try? FileManager.default.removeItem(at: url.deletingLastPathComponent()) }
                try Task.checkCancellation()
                let new = try await AtHand.shared.add([url])
                part = nil
                guard let t = new.first else { failed = GifMaker.Failure.cantWrite.errorDescription; return }
                AtHand.shared.open.insert(.mine)
                close()
                Desk.shared.say(L("\(t.name) is in My things, in every project.", "\(t.name) je v Mých věcech, v každém projektu."))
                if put, let x = AtHand.shared.shots.first(where: { $0.file == t.file }) { s.put([x], at: s.stage.time, how: .over) }
            } catch is CancellationError { part = nil } catch { part = nil; failed = if case GifMaker.Failure.nothingFound = error { nothing(what) } else { inWords(error) } }
        }
    }
}

extension Session {
    /// Of a file from this Mac: a video, or more pictures.
    func makeGif() {
        guard !isCovered else { return }
        let o = NSOpenPanel()
        o.allowsMultipleSelection = true
        o.allowedContentTypes = [.movie, .video, .image]
        o.message = L("Choose a video, or pictures that will take turns.", "Vyber video, nebo obrázky, které se budou střídat.")
        o.prompt = L("Choose", "Vybrat")
        guard o.runModal() == .OK else { return }
        makeGif(of: o.urls)
    }
    func makeGif(of urls: [URL]) {
        let films = urls.filter { Bringing.kind($0) == .video }, pictures = urls.filter { Bringing.kind($0) == .photo }.sorted { $0.lastPathComponent.localizedStandardCompare($1.lastPathComponent) == .orderedAscending }
        if let u = films.first { gif = GifMaking(self, .film(u), name: u.deletingPathExtension().lastPathComponent + " GIF") } else if let u = pictures.first { gif = GifMaking(self, .pictures(pictures), name: u.deletingPathExtension().lastPathComponent + " GIF") }
    }
    /// Of footage in the panel.
    func makeGif(of some: [Shot]) {
        guard !isCovered else { return }
        if let f = some.first(where: { $0.kind == .video }) {
            gif = GifMaking(self, .film(Paths.mediaURL(f.file)), name: f.name + " GIF", span: f.from.map { $0...(f.to ?? f.length) })
        } else { Task {
            // (a photo is kept as a film that stands still)
            var files: [URL] = []
            for x in some where x.kind == .photo { if let u = await Self.still(x) { files.append(u) } }
            if !files.isEmpty { gif = GifMaking(self, .pictures(files), name: some[0].name + " GIF") }
        } }
    }
    private static func still(_ x: Shot) async -> URL? {
        let u = Paths.mediaURL(x.file)
        if Bringing.kind(u) == .photo { return u }
        guard let i = await Task.detached(operation: { () -> CGImage? in
            let g = AVAssetImageGenerator(asset: AVURLAsset(url: u))
            g.maximumSize = CGSize(width: 960, height: 960)
            return try? await g.image(at: .zero).image
        }).value, let d = GifMaker.apng([i], delay: 1) else { return nil }
        return try? OwnGif.file(d, name: x.name)
    }
    /// The clip that is selected or under the playhead, the part that is marked or that begins at the playhead.
    var gifClip: (clip: Clip, start: Double)? {
        let some = p.footage.filter { !$0.clip.still && !$0.clip.isGap && $0.clip.gifLoop == nil }
        let under = p.clip(seenAt: stage.time)?.clip.id
        return (some.first { picked.contains($0.clip.id) } ?? some.first { $0.clip.id == under }).map { ($0.clip, $0.start) }
    }
    func makeGifOfClip() {
        guard !isCovered, let (c, start) = gifClip else { return }
        let r = c.retime, now = min(max(0, (part?.lowerBound ?? stage.time) - start), c.duration)
        let g = GifMaking(self, .film(Paths.mediaURL(c.mediaFile)), name: Files.name(c.mediaFile) + " GIF", span: c.inPoint...c.outPoint, at: r.source(atLocal: now))
        gif = g
    }
}

/// The card over the window.
struct GifCard: View {
    let s: Session, g: GifMaking
    var body: some View {
        @Bindable var g = g
        Card(width: 720, close: g.close) {
            VStack(alignment: .leading, spacing: 16) {
                HStack {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(L("Your own GIF", "Vlastní GIF")).font(.system(size: 20, weight: .bold))
                        Text(L("Made on your Mac, nothing leaves it.", "Vznikne na tvém Macu, nic nikam neodchází.")).font(.body13).foregroundStyle(Ink.soft)
                    }
                    Spacer()
                    Button { g.close() } label: { Image(systemName: "xmark") }.buttonStyle(Plain(bare: true)).accessibilityLabel(L("Close", "Zavřít"))
                }
                HStack(alignment: .top, spacing: 20) {
                    preview.frame(width: 300, height: 300)
                    VStack(alignment: .leading, spacing: 14) {
                        VStack(alignment: .leading, spacing: 6) {
                            Text(L("What stays", "Co zůstane")).font(.system(size: 13, weight: .semibold))
                            Choice(pick: $g.what, all: [(.person, L("A person", "Člověk")), (.subject, L("The main thing", "Hlavní věc")), (.whole, L("All of it", "Celý obraz"))], wide: true)
                            Text(g.what == .whole ? L("The picture as it is.", "Obraz tak, jak je.") : L("The rest is see-through, so it can lie over a video.", "Zbytek bude průhledný, takže jde položit přes video.")).font(.small).foregroundStyle(Ink.soft)
                        }
                        if g.isFilm {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(L("Which part", "Který kus")).font(.system(size: 13, weight: .semibold))
                                Dial(title: L("From", "Od"), value: g.start, range: g.span.lowerBound...max(g.span.lowerBound + 0.01, g.span.upperBound - 0.2), times: 1, unit: "s", digits: 1, live: { v in g.start = v; g.length = min(g.length, max(0.2, g.most)) }, done: { g.see(around: g.start) })
                                Dial(title: L("How long", "Jak dlouho"), value: g.length, range: 0.2...max(0.3, min(GifMaker.maxLength, g.span.long)), times: 1, unit: "s", digits: 1, live: { v in g.length = v; if g.start + v > g.span.upperBound { g.start = max(g.span.lowerBound, g.span.upperBound - v) } }, done: {})
                            }
                        } else {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(Tongue.count(g.count, ("picture", "pictures"), ("obrázek", "obrázky", "obrázků"))).font(.system(size: 13, weight: .semibold))
                                if g.count > 1 { Dial(title: L("Each stays", "Každý trvá"), value: g.each, range: OwnGif.steps, zero: 0.4, times: 1, unit: "s", digits: 2, live: { g.each = $0 }, done: {}) }
                                Text(g.count > 1 ? L("They take turns by their names.", "Střídají se podle jména.") : L("One picture makes a sticker that stands still.", "Z jednoho obrázku bude samolepka, která stojí.")).font(.small).foregroundStyle(Ink.soft)
                            }
                        }
                        if let f = g.failed { Label(f, systemImage: "exclamationmark.triangle.fill").font(.small).foregroundStyle(Ink.warn).fixedSize(horizontal: false, vertical: true) }
                        Spacer(minLength: 0)
                    }
                }.frame(height: 300)
                if g.isFilm { GifStrip(g: g).frame(height: 54) }
                HStack(spacing: 10) {
                    if let f = g.part {
                        Text(L("Making it…", "Vyrábím…")).font(.body13).foregroundStyle(Ink.soft)
                        Bar(part: f).frame(maxWidth: 220)
                    }
                    Spacer()
                    Button(L("Only into My things", "Jen do Mých věcí")) { g.make(put: false) }.buttonStyle(Plain(big: true)).disabled(g.part != nil || g.frames.isEmpty)
                    Button(L("Make it and put it in the video", "Vytvořit a dát do videa")) { g.make(put: true) }.buttonStyle(Main(big: true)).disabled(g.part != nil || g.frames.isEmpty || s.p.duration < 0.1)
                }
            }.padding(24)
        }
    }
    private var preview: some View {
        ZStack {
            Checks()
            if !g.frames.isEmpty {
                SwiftUI.TimelineView(.animation(minimumInterval: 1.0 / 20)) { t in
                    let at = t.date.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: g.round) / g.round
                    Image(decorative: g.frames[min(g.frames.count - 1, Int(at * Double(g.frames.count)))], scale: 1).resizable().aspectRatio(contentMode: .fit).padding(6)
                }.opacity(g.looking ? 0.45 : 1)
            }
            if g.looking { ProgressView().controlSize(.small) }
        }.clipShape(RoundedRectangle(cornerRadius: 12)).overlay(RoundedRectangle(cornerRadius: 12).stroke(Ink.line)).accessibilityLabel(L("Preview", "Náhled"))
    }
}

/// Squares behind what is see-through.
private struct Checks: View {
    var body: some View {
        SwiftUI.Canvas { c, z in
            let n = 14.0
            for y in 0...Int(z.height / n) { for x in 0...Int(z.width / n) where (x + y) % 2 == 0 { c.fill(Path(CGRect(x: Double(x) * n, y: Double(y) * n, width: n, height: n)), with: .color(Color(white: 0.42))) } }
        }.background(Color(white: 0.3))
    }
}

/// Pictures of the video with the part that will be the GIF: it is dragged whole or by its edges.
private struct GifStrip: View {
    let g: GifMaking
    @State private var grab: (what: Int, start: Double, length: Double)?
    var body: some View {
        GeometryReader { r in
            let wide = Double(r.size.width), px = wide / max(0.1, g.seen.long), x = (g.start - g.seen.lowerBound) * px, w = max(14, g.length * px)
            ZStack(alignment: .leading) {
                HStack(spacing: 0) { ForEach(Array(g.strip.enumerated()), id: \.offset) { _, i in Image(decorative: i, scale: 1).resizable().aspectRatio(contentMode: .fill).frame(width: wide / Double(max(1, g.strip.count)), height: r.size.height).clipped() } }
                Color.black.opacity(0.5)
                HStack(spacing: 0) { ForEach(Array(g.strip.enumerated()), id: \.offset) { _, i in Image(decorative: i, scale: 1).resizable().aspectRatio(contentMode: .fill).frame(width: wide / Double(max(1, g.strip.count)), height: r.size.height).clipped() } }
                    .mask(alignment: .leading) { Rectangle().frame(width: w).offset(x: x) }
                RoundedRectangle(cornerRadius: 5).strokeBorder(Ink.lime, lineWidth: 3).frame(width: w).offset(x: x)
            }
            .clipShape(RoundedRectangle(cornerRadius: 7)).contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 0).onChanged { v in
                if grab == nil {
                    let a = Double(v.startLocation.x)
                    grab = (abs(a - x) < 9 ? 0 : abs(a - x - w) < 9 ? 2 : a > x && a < x + w ? 1 : 3, g.start, g.length)
                    if grab?.what == 3 { grab?.start = g.seen.lowerBound + a / px - g.length / 2 }
                }
                guard let k = grab else { return }
                let d = Double(v.translation.width) / px, end = k.start + k.length
                switch k.what {
                case 0: let a = min(max(g.span.lowerBound, k.start + d, end - GifMaker.maxLength), end - 0.2); (g.start, g.length) = (a, end - a)
                case 2: g.length = min(max(0.2, k.length + d), GifMaker.maxLength, g.span.upperBound - g.start)
                default: g.start = min(max(g.span.lowerBound, k.start + d), g.span.upperBound - g.length)
                }
            }.onEnded { _ in grab = nil; if g.span.long > g.seen.long + 0.01 { g.see(around: g.start) } })
        }
        .accessibilityElement().accessibilityLabel(L("The part of the video", "Kus videa")).accessibilityValue("\(g.start.secs), \(g.length.secs)")
    }
}
