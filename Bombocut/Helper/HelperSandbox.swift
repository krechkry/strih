import AVFoundation
import SwiftUI
import UIKit

/// Bombo's practice project ("simulace", Krystof 2026-12-15). Hands-on guides need things the user's own
/// project may not have (two clips for a cut, a song for the sound tools), so they run in a project of Bombo's
/// own: an editor like the real one, in its own window over the app, with a few small made-up clips. The user's
/// project stays exactly as it was: the practice project lives only in memory (`ProjectStore(persist: false)`),
/// its clips are Bombo's own files, and nothing is exported.
///
/// In: a lime curtain grows out of Bombo, he bounces on it, then it fades gently into the practice editor.
/// A soft lime line around the screen shows you're practising. Out: the curtain once more, then the user's own
/// screen, untouched.
@MainActor
final class HelperSandbox: ObservableObject {
    static let shared = HelperSandbox()
    /// Posted once the practice editor is gone: the user's own editor (if open) takes the shared stores back.
    static let ended = Notification.Name("HelperSandbox.ended")

    enum Phase: Equatable {
        case off
        /// The curtain is coming up (or the practice clips are still being made under it).
        case entering
        /// Practising: the practice editor is on screen.
        case on
        /// The curtain is up again on the way out.
        case leaving
    }

    @Published private(set) var phase: Phase = .off
    /// The lime curtain: 0 gone, 1 the whole screen.
    @Published private(set) var curtain: CGFloat = 0 {
        // dark clock and battery while the lime is up (white ones get lost on it)
        didSet { if (curtain > 0.5) != (oldValue > 0.5) { Helper.shared.statusBarDark(curtain > 0.5) } }
    }
    /// Where the curtain grows from (Bombo).
    private(set) var origin = CGPoint(x: 200, y: 120)
    /// The curtain says goodbye instead of hello.
    @Published private(set) var goodbye = false
    /// The guide got to its end: the goodbye says well done.
    @Published private(set) var praise = false

    private var window: UIWindow?
    private(set) var model: EditorModel?
    private var job: Task<Void, Never>?

    /// The practice editor's window, while it's up (the Helper follows it instead of the app's).
    var appWindow: UIWindow? { window.flatMap { $0.isHidden ? nil : $0 } }
    var active: Bool { phase != .off }

    /// How long the curtain takes to cover the screen, and to fade away.
    static let coverTime = 0.55
    static let fadeTime = 0.6

    /// Opens the practice project for `guide`, then `ready` starts the guide in it.
    func enter(from point: CGPoint?, ready: @escaping () -> Void) {
        job?.cancel()
        if phase == .on, window != nil { ready(); return }
        origin = point ?? CGPoint(x: UIScreen.main.bounds.width - 40, y: 90)
        goodbye = false
        phase = .entering
        withAnimation(.spring(response: Self.coverTime, dampingFraction: 0.72)) { curtain = 1 }
        UIImpactFeedbackGenerator(style: .medium).impactOccurred()
        job = Task { [weak self] in
            let made = await HelperPractice.project()
            // the curtain covers the screen and Bombo lands on it before the practice editor shows
            try? await Task.sleep(for: .seconds(Self.coverTime + (Demo.mode == nil ? 0.55 : 3)))
            guard let self, !Task.isCancelled, self.phase == .entering else { return }
            self.show(made)
            // the editor lays itself out (and marks its controls) under the curtain
            try? await Task.sleep(for: .seconds(0.5))
            guard !Task.isCancelled, self.phase == .entering else { return }
            self.phase = .on
            withAnimation(.easeInOut(duration: Self.fadeTime)) { self.curtain = 0 }
            ready()
        }
    }

    /// Back to the user's own screen: the curtain once more, the practice editor goes, the curtain fades.
    func leave(done: Bool = false, quick: Bool = false) {
        guard phase != .off, phase != .leaving else { return }
        job?.cancel()
        goodbye = true
        praise = done
        if quick || window == nil {
            close()
            withAnimation(.easeOut(duration: 0.3)) { curtain = 0 }
            phase = .off
            return
        }
        phase = .leaving
        withAnimation(.easeIn(duration: 0.3)) { curtain = 1 }
        job = Task { [weak self] in
            // long enough to read the goodbye and see Bombo hop (the screenshot robot needs longer to catch it)
            try? await Task.sleep(for: .seconds(Demo.mode == nil ? 1.2 : 3.5))
            guard let self, !Task.isCancelled else { return }
            self.close()
            withAnimation(.easeInOut(duration: Self.fadeTime)) { self.curtain = 0 }
            try? await Task.sleep(for: .seconds(Self.fadeTime))
            guard !Task.isCancelled else { return }
            self.phase = .off
        }
    }

    private func show(_ project: Project) {
        guard let scene = UIApplication.shared.connectedScenes.compactMap({ $0 as? UIWindowScene })
            .first(where: { $0.activationState == .foregroundActive }) ?? UIApplication.shared.connectedScenes
            .compactMap({ $0 as? UIWindowScene }).first else { return }
        let store = ProjectStore(persist: false)
        store.save(project)
        let m = EditorModel(project: project, store: store)
        model = m
        let root = HelperSandboxRoot(model: m)
            .environment(\.helperPractice, true)
            .smallScreenText()
            .preferredColorScheme(.dark)
            .tint(Theme.accent)
            .fontWeight(.medium)
        let host = UIHostingController(rootView: root)
        host.view.backgroundColor = UIColor(Theme.bg)
        let w = UIWindow(windowScene: scene)
        // over the app, under the Helper (`Helper.attach` puts its window at .normal + 1)
        w.windowLevel = .normal + 0.5
        w.rootViewController = host
        HelperAnchors.shared.practice = true
        w.makeKeyAndVisible()
        window = w
    }

    private func close() {
        let had = window != nil
        defer {
            if had {
                Task {
                    // after the practice editor's own goodbye (its onDisappear clears the shared stores)
                    try? await Task.sleep(for: .milliseconds(300))
                    NotificationCenter.default.post(name: Self.ended, object: nil)
                }
            }
        }
        model?.pause()
        HelperAnchors.shared.practice = false
        window?.isHidden = true
        window?.rootViewController = nil
        window = nil
        model = nil
        // the keyboard and taps go back to the user's own screen
        UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
            .flatMap(\.windows).first { $0.windowLevel == .normal && !$0.isHidden }?.makeKey()
    }
}

/// The practice editor: the real editor on Bombo's own project. Back (the arrow) ends the practice.
private struct HelperSandboxRoot: View {
    let model: EditorModel

    var body: some View {
        NavigationStack {
            EditorView(model: model) { Helper.shared.close() }
                .toolbar(.hidden, for: .navigationBar)
        }
    }
}

/// The lime curtain in and out of the practice project, in Bombo's style: a lime circle shoots out of Bombo
/// and fills the screen, Bombo drops onto it, squashes and hops, then it all fades gently.
struct HelperCurtain: View {
    @ObservedObject var sandbox: HelperSandbox
    let size: CGSize

    var body: some View {
        let k = sandbox.curtain
        let o = sandbox.origin
        // far enough to cover the furthest corner from where it grows
        let reach = [CGPoint.zero, CGPoint(x: size.width, y: 0), CGPoint(x: 0, y: size.height), CGPoint(x: size.width, y: size.height)]
            .map { hypot($0.x - o.x, $0.y - o.y) }.max() ?? 1000
        ZStack {
            if k <= 0.001 {
                Color.clear
            } else if sandbox.phase == .leaving || sandbox.goodbye {
                // out: the whole screen goes lime, softly (no circle: the editor is left, not entered)
                Theme.accent.opacity(Double(k))
            } else {
                Circle()
                    .fill(Theme.accent)
                    .frame(width: reach * 2 * k, height: reach * 2 * k)
                    .position(o)
                    .opacity(Double(min(1, k * 3)))
            }
            if k > 0.02 {
                VStack(spacing: 18) {
                    BomboJump(goodbye: sandbox.goodbye)
                        .id(sandbox.goodbye ? "out" : "in")
                    VStack(spacing: 6) {
                        Text(loc(!sandbox.goodbye ? "Practice time!"
                                 : sandbox.praise ? "Nice work! Back we go." : "Back we go."))
                            .font(.title2.weight(.heavy))
                        if !sandbox.goodbye {
                            Text(loc("This is my practice project, try anything. Your own project stays just as it is."))
                                .font(.subheadline.weight(.semibold))
                                .multilineTextAlignment(.center)
                                .fixedSize(horizontal: false, vertical: true)
                                .opacity(0.75)
                        }
                    }
                    .foregroundStyle(.black)
                    .padding(.horizontal, 36)
                }
                .opacity(Double(min(1, max(0, (k - 0.55) / 0.45))))
            }
        }
        .frame(width: size.width, height: size.height)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

/// Bombo, big, on the lime curtain: drops in, squashes on landing and hops twice.
private struct BomboJump: View {
    var goodbye = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    /// Flips once he's on screen: the keyframes play on a change of their trigger.
    @State private var go = false

    private struct Pose {
        var y: CGFloat = -260
        var squash: CGFloat = 0
    }

    var body: some View {
        if reduceMotion {
            face
        } else {
            face
                .keyframeAnimator(initialValue: Pose(y: goodbye ? 0 : -260), trigger: go) { v, p in
                    v.scaleEffect(x: 1 + p.squash, y: 1 - p.squash, anchor: .bottom)
                        .offset(y: p.y)
                } keyframes: { _ in
                    KeyframeTrack(\.y) {
                        CubicKeyframe(0, duration: goodbye ? 0.05 : 0.42)
                        SpringKeyframe(-46, duration: 0.26, spring: .bouncy)
                        CubicKeyframe(0, duration: 0.22)
                        SpringKeyframe(-18, duration: 0.18, spring: .bouncy)
                        CubicKeyframe(0, duration: 0.16)
                    }
                    KeyframeTrack(\.squash) {
                        LinearKeyframe(goodbye ? 0 : -0.12, duration: goodbye ? 0.05 : 0.38)
                        SpringKeyframe(0.24, duration: 0.08)
                        SpringKeyframe(-0.1, duration: 0.2)
                        SpringKeyframe(0, duration: 0.2)
                        SpringKeyframe(0.14, duration: 0.08)
                        SpringKeyframe(0, duration: 0.3, spring: .bouncy)
                    }
                }
                .onAppear { go = true }
        }
    }

    /// The ball with its eyes (happy ones), drawn like the Helper's own ball, with a dark outline to stand out on lime.
    private var face: some View {
        ZStack {
            // a flat comic shadow under the ball only (not under the eyes)
            Circle().fill(.black.opacity(0.22)).offset(y: 8)
            // a lighter lime than the curtain, so he reads as a ball on it, not a ring
            Circle().fill(Color(red: 0.96, green: 1.0, blue: 0.72))
            Circle().stroke(.black.opacity(0.85), lineWidth: 4)
            HStack(spacing: 22) {
                ForEach(0..<2, id: \.self) { _ in
                    Path { p in
                        p.move(to: CGPoint(x: 0, y: 12))
                        p.addQuadCurve(to: CGPoint(x: 22, y: 12), control: CGPoint(x: 11, y: -8))
                    }
                    .stroke(.black.opacity(0.85), style: StrokeStyle(lineWidth: 6, lineCap: .round))
                    .frame(width: 22, height: 14)
                }
            }
            .offset(y: -10)
        }
        .frame(width: 120, height: 120)
    }
}

/// Bombo's practice material: a few short clips and a beat, made on the iPhone the first time (no real footage,
/// nothing downloaded), kept in the media folder under their own names (`ProjectStore.cleanupMedia` leaves them).
enum HelperPractice {
    static let prefix = "bombo-practice-"
    /// Bumped when the clips change, so old ones are made again.
    static let version = 3

    private static let clipColors: [(UIColor, UIColor)] = [
        (UIColor(red: 0.13, green: 0.36, blue: 0.62, alpha: 1), UIColor(red: 0.05, green: 0.16, blue: 0.32, alpha: 1)),
        (UIColor(red: 0.55, green: 0.22, blue: 0.62, alpha: 1), UIColor(red: 0.24, green: 0.07, blue: 0.30, alpha: 1)),
        (UIColor(red: 0.85, green: 0.43, blue: 0.16, alpha: 1), UIColor(red: 0.42, green: 0.15, blue: 0.05, alpha: 1)),
    ]
    static let clipLength = 4.0
    static let songLength = 12.0

    static func clipName(_ n: Int) -> String { prefix + "v\(version)-clip\(n + 1).mp4" }
    static var songName: String { prefix + "v\(version)-beat.m4a" }
    /// The first clip with Bombo speaking over it (in the app's language), for the captions guide.
    static func talkName(_ lang: String) -> String { prefix + "v\(version)-clip1-talk-\(lang).mp4" }

    /// What Bombo says in the first clip, so making captions has something to write (Krystof 2026-12-16:
    /// "Tutorial na titulky potřebuje nějaký speech"). Spoken by the iPhone's own voice, nothing recorded.
    static func line(_ lang: String) -> String {
        lang == "cs" ? "Ahoj, já jsem Bombo. Pojďme spolu udělat titulky!" : "Hi, I'm Bombo. Let's make some captions together!"
    }

    /// The practice project: three clips and a beat under them, 9:16. Made fresh every time (only in memory).
    static func project() async -> Project {
        let urls = await Task.detached(priority: .userInitiated) { () -> (clips: [URL], song: URL?) in
            Paths.ensure()
            // clips of an older version go (made again in the new look)
            let lang = AppLanguage.current
            let current = Set((0..<clipColors.count).map(clipName) + [songName, talkName(lang)])
            for f in (try? FileManager.default.contentsOfDirectory(atPath: Paths.media.path)) ?? []
            where f.hasPrefix(prefix) && !current.contains(f) {
                try? FileManager.default.removeItem(at: Paths.mediaURL(f))
            }
            var clips: [URL] = []
            for n in 0..<clipColors.count {
                let url = Paths.mediaURL(clipName(n))
                if !FileManager.default.fileExists(atPath: url.path) {
                    try? FileManager.default.removeItem(at: url)
                    guard (try? await makeClip(n, to: url)) != nil else { continue }
                }
                clips.append(url)
            }
            // Bombo speaks over the first clip; without a voice on this iPhone the clip stays silent
            if let first = clips.first {
                let talk = Paths.mediaURL(talkName(lang))
                if !FileManager.default.fileExists(atPath: talk.path) {
                    await makeTalk(over: first, lang: lang, to: talk)
                }
                if FileManager.default.fileExists(atPath: talk.path) { clips[0] = talk }
            }
            let song = Paths.mediaURL(songName)
            if !FileManager.default.fileExists(atPath: song.path) {
                try? FileManager.default.removeItem(at: song)
                if (try? makeBeat(to: song)) == nil { return (clips, nil) }
            }
            return (clips, song)
        }.value
        var p = Project(name: loc("Bombo's practice"))
        for u in urls.clips {
            let (c, _) = await Media.videoClip(u)
            p.clips += c.map { var c = $0; c.fill = true; return c }
        }
        p.canvas = Canvas(ratioW: 9, ratioH: 16)
        if let s = urls.song {
            let len = min(songLength, p.duration > 0 ? p.duration : songLength)
            p.audio = [AudioItem(file: s.lastPathComponent, name: loc("Bombo beat"), sourceDuration: songLength,
                                 start: 0, duration: len)]
        }
        return p
    }

    /// The first clip again, with Bombo's line spoken over it by the iPhone's built-in voice
    /// (`AVSpeechSynthesizer`, offline). Nothing is written when there's no voice or it fails.
    private static func makeTalk(over clip: URL, lang: String, to url: URL) async {
        let speech = Paths.mediaURL(prefix + "speech-tmp.m4a")
        try? FileManager.default.removeItem(at: speech)
        try? FileManager.default.removeItem(at: url)
        defer { try? FileManager.default.removeItem(at: speech) }
        guard await speak(line(lang), lang: lang, to: speech) else { return }
        do {
            let comp = AVMutableComposition()
            let video = AVURLAsset(url: clip), voice = AVURLAsset(url: speech)
            guard let vt = try await video.loadTracks(withMediaType: .video).first,
                  let at = try await voice.loadTracks(withMediaType: .audio).first,
                  let cv = comp.addMutableTrack(withMediaType: .video, preferredTrackID: kCMPersistentTrackID_Invalid),
                  let ca = comp.addMutableTrack(withMediaType: .audio, preferredTrackID: kCMPersistentTrackID_Invalid)
            else { return }
            let length = try await video.load(.duration)
            try cv.insertTimeRange(CMTimeRange(start: .zero, duration: length), of: vt, at: .zero)
            // a short breath before he speaks, and never longer than the clip
            let start = CMTime(seconds: 0.3, preferredTimescale: 600)
            let said = CMTimeMinimum(try await voice.load(.duration), length - start)
            try ca.insertTimeRange(CMTimeRange(start: .zero, duration: said), of: at, at: start)
            guard let ex = AVAssetExportSession(asset: comp, presetName: AVAssetExportPresetPassthrough) else { return }
            try await ex.export(to: url, as: .mp4)
        } catch {
            try? FileManager.default.removeItem(at: url)
        }
    }

    /// Speaks `text` into an AAC file with the iPhone's own voice for `lang`. false when there's no voice or nothing came out.
    private static func speak(_ text: String, lang: String, to url: URL) async -> Bool {
        let voiceID = lang == "cs" ? "cs-CZ" : "en-US"
        guard let voice = AVSpeechSynthesisVoice(language: voiceID) else { return false }
        let u = AVSpeechUtterance(string: text)
        u.voice = voice
        u.rate = AVSpeechUtteranceDefaultSpeechRate
        let synth = AVSpeechSynthesizer()
        final class Out: @unchecked Sendable {
            let lock = NSLock()
            var file: AVAudioFile?
            var frames: AVAudioFramePosition = 0
            var done: CheckedContinuation<Void, Never>?
            var closed = false
            func finish() {
                lock.lock(); let k = done; done = nil; closed = true; lock.unlock()
                k?.resume()
            }
        }
        let out = Out()
        await withCheckedContinuation { (k: CheckedContinuation<Void, Never>) in
            out.done = k
            synth.write(u) { buffer in
                guard let pcm = buffer as? AVAudioPCMBuffer, !out.closed else { return }
                // an empty buffer: he's finished
                if pcm.frameLength == 0 { out.finish(); return }
                if out.file == nil {
                    out.file = try? AVAudioFile(forWriting: url, settings: [
                        AVFormatIDKey: kAudioFormatMPEG4AAC, AVSampleRateKey: pcm.format.sampleRate,
                        AVNumberOfChannelsKey: 1, AVEncoderBitRateKey: 64_000,
                    ], commonFormat: pcm.format.commonFormat, interleaved: pcm.format.isInterleaved)
                }
                if (try? out.file?.write(from: pcm)) != nil { out.frames += AVAudioFramePosition(pcm.frameLength) }
            }
            // some iOS versions never send the last empty buffer: stop waiting after a while
            DispatchQueue.global().asyncAfter(deadline: .now() + 8) { out.finish() }
        }
        _ = synth
        out.file = nil   // closes the file
        return out.frames > 0 && FileManager.default.fileExists(atPath: url.path)
    }

    /// One practice clip: a colored background, the clip's number and Bombo bouncing across, 4 s at 24 fps.
    private static func makeClip(_ n: Int, to url: URL) async throws {
        let w = 720, h = 1280, fps: Int32 = 24
        let frames = Int(clipLength * Double(fps))
        let writer = try AVAssetWriter(outputURL: url, fileType: .mp4)
        let input = AVAssetWriterInput(mediaType: .video, outputSettings: [
            AVVideoCodecKey: AVVideoCodecType.h264, AVVideoWidthKey: w, AVVideoHeightKey: h,
            AVVideoCompressionPropertiesKey: [AVVideoAverageBitRateKey: 2_500_000],
        ])
        input.expectsMediaDataInRealTime = false
        let adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: input, sourcePixelBufferAttributes: [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
            kCVPixelBufferWidthKey as String: w, kCVPixelBufferHeightKey as String: h,
        ])
        writer.add(input)
        guard writer.startWriting() else { throw writer.error ?? CocoaError(.fileWriteUnknown) }
        writer.startSession(atSourceTime: .zero)
        let (top, bottom) = clipColors[n % clipColors.count]
        for f in 0..<frames {
            while !input.isReadyForMoreMediaData { try await Task.sleep(for: .milliseconds(2)) }
            guard let pool = adaptor.pixelBufferPool else { break }
            var pb: CVPixelBuffer?
            CVPixelBufferPoolCreatePixelBuffer(nil, pool, &pb)
            guard let pb else { break }
            CVPixelBufferLockBaseAddress(pb, [])
            if let ctx = CGContext(data: CVPixelBufferGetBaseAddress(pb), width: w, height: h, bitsPerComponent: 8,
                                   bytesPerRow: CVPixelBufferGetBytesPerRow(pb), space: CGColorSpaceCreateDeviceRGB(),
                                   bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue) {
                drawFrame(ctx, w: CGFloat(w), h: CGFloat(h), t: Double(f) / Double(fps), number: n + 1, top: top, bottom: bottom)
            }
            CVPixelBufferUnlockBaseAddress(pb, [])
            adaptor.append(pb, withPresentationTime: CMTime(value: CMTimeValue(f), timescale: fps))
        }
        input.markAsFinished()
        await writer.finishWriting()
        if writer.status != .completed { throw writer.error ?? CocoaError(.fileWriteUnknown) }
    }

    private static func drawFrame(_ ctx: CGContext, w: CGFloat, h: CGFloat, t: Double, number: Int, top: UIColor, bottom: UIColor) {
        // CoreGraphics draws from the bottom up; flip so y goes down like UIKit
        ctx.translateBy(x: 0, y: h)
        ctx.scaleBy(x: 1, y: -1)
        UIGraphicsPushContext(ctx)
        defer { UIGraphicsPopContext() }
        let k = w / 360
        let grad = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: [top.cgColor, bottom.cgColor] as CFArray, locations: [0, 1])!
        ctx.drawLinearGradient(grad, start: .zero, end: CGPoint(x: 0, y: h), options: [])
        // soft stripes sliding by, so the picture moves
        ctx.setFillColor(UIColor.white.withAlphaComponent(0.06).cgColor)
        let shift = CGFloat(t * 40 * k).truncatingRemainder(dividingBy: 80 * k)
        var y = -80 * k + shift
        while y < h { ctx.fill(CGRect(x: 0, y: y, width: w, height: 40 * k)); y += 80 * k }
        // the big number
        let num = "\(number)" as NSString
        num.draw(at: CGPoint(x: 26 * k, y: 30 * k), withAttributes: [
            .font: UIFont.systemFont(ofSize: 120 * k, weight: .black),
            .foregroundColor: UIColor.white.withAlphaComponent(0.9),
        ])
        // a white ball bounces across (not Bombo: he's the one pointing at things)
        let r: CGFloat = 40 * k
        let x = r + 20 * k + (w - 2 * r - 40 * k) * CGFloat(0.5 + 0.5 * sin(t * 1.3 + Double(number)))
        let bounce = abs(sin(t * 3.4)) * 150 * k
        let floor = h * 0.74
        let cy = floor - r - bounce
        let squash = bounce < 12 * k ? (12 * k - bounce) / (12 * k) * 0.2 : 0
        ctx.setFillColor(UIColor.black.withAlphaComponent(0.25).cgColor)
        let shadow = 0.6 + 0.4 * (1 - bounce / (150 * k))
        ctx.fillEllipse(in: CGRect(x: x - r * shadow, y: floor - 5 * k, width: 2 * r * shadow, height: 10 * k))
        let rect = CGRect(x: x - r * (1 + squash), y: floor - 2 * r * (1 - squash) - bounce, width: 2 * r * (1 + squash), height: 2 * r * (1 - squash))
        ctx.setFillColor(UIColor.white.withAlphaComponent(0.92).cgColor)
        ctx.fillEllipse(in: rect)
        _ = cy
        // a caption-like line so the picture reads as "a video"
        let label = "CLIP \(number)" as NSString
        label.draw(at: CGPoint(x: 28 * k, y: h - 80 * k), withAttributes: [
            .font: UIFont.systemFont(ofSize: 26 * k, weight: .heavy),
            .foregroundColor: UIColor.white.withAlphaComponent(0.7),
        ])
    }

    /// A simple beat: a kick on every beat at 120 BPM, a hi-hat between, a little bass line. 12 s, mono AAC.
    private static func makeBeat(to url: URL) throws {
        let rate = 44_100.0
        let frames = AVAudioFrameCount(songLength * rate)
        guard let format = AVAudioFormat(standardFormatWithSampleRate: rate, channels: 1),
              let buf = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: frames),
              let data = buf.floatChannelData?[0] else { throw CocoaError(.fileWriteUnknown) }
        buf.frameLength = frames
        let beat = 0.5
        let bass: [Double] = [55, 55, 65.4, 49]
        var noise: UInt32 = 12345
        for i in 0..<Int(frames) {
            let t = Double(i) / rate
            let inBeat = t.truncatingRemainder(dividingBy: beat)
            // kick: a falling sine with a fast decay
            let kf = 50 + 90 * exp(-inBeat * 30)
            var v = sin(2 * .pi * kf * inBeat) * exp(-inBeat * 9) * 0.8
            // hi-hat on the off beat
            let off = (t + beat / 2).truncatingRemainder(dividingBy: beat)
            noise = noise &* 1_664_525 &+ 1_013_904_223
            let n = Double(Int32(bitPattern: noise)) / Double(Int32.max)
            v += n * exp(-off * 60) * 0.18
            // bass, one note a bar
            let f = bass[Int(t / (beat * 4)) % bass.count]
            v += sin(2 * .pi * f * t) * 0.16 * (0.6 + 0.4 * exp(-inBeat * 4))
            data[i] = Float(max(-1, min(1, v * 0.8)))
        }
        let file = try AVAudioFile(forWriting: url, settings: [
            AVFormatIDKey: kAudioFormatMPEG4AAC, AVSampleRateKey: rate, AVNumberOfChannelsKey: 1, AVEncoderBitRateKey: 96_000,
        ])
        try file.write(from: buf)
    }
}
