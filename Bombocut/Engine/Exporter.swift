import AVFoundation
import QuartzCore
import VideoToolbox
import Photos
import os

/// Renders the project with exact resolution, frame rate and bitrate control
/// (AVAssetReader → custom compositor → AVAssetWriter).
final class Exporter: @unchecked Sendable {
    private let lock = NSLock()
    private var _cancelled = false
    /// The readers (the ones for a part's end card too) and the writer, from their start until the file is whole.
    /// Whoever takes them out of here lets them go: `close`.
    private var open: (readers: [AVAssetReader], writer: AVAssetWriter)?
    /// They are started, finished and cancelled one after another here, never by the thread that asks for it: with a
    /// hardware encoder that hangs, `cancelWriting` came back after 11 minutes, and all that time the export's screen
    /// and every other export waited with it (Mac, 2026-12-24).
    private let hands = DispatchQueue(label: "bombocut.export.hands", qos: .userInitiated)
    private let closing = DispatchGroup()

    private var _lowMemory = false
    private var _lowSpace = false
    /// When the last video frame came out (CACurrentMediaTime), and where the export got stuck if it did.
    private var _lastFrame = 0.0
    private var _stuck: String?
    private var _sound = 0.0
    private var _finishing = false
    /// Ends the wait for the frame pumps; cancel calls it too, because a cancelled writer stops asking for
    /// frames and the pumps would never report back (the export screen stayed stuck after Cancel).
    private var finishWait: (() -> Void)?

    var cancelled: Bool { lock.lock(); defer { lock.unlock() }; return _cancelled }

    /// The export was stopped before iOS would have closed the app for using too much memory.
    struct LowMemory: LocalizedError {
        var errorDescription: String? {
            loc("This video is too heavy for your iPhone's memory with these settings, so the export was stopped before the app could crash.")
        }
    }

    /// Below this much free memory an export stops itself (iOS ends an app that keeps going).
    private static let memoryFloor = 180 * 1024 * 1024

    /// Even out the sharpness where it is on (off: a second try after there wasn't enough memory).
    var even = true
    /// The finished video went out without it, all of it or in places.
    private(set) var evenLeftOut = false
    /// How much memory is free now (tests stand in for a small phone here). 0: it can't be told.
    var memory: @Sendable () -> Int = { os_proc_available_memory() }

    /// The frames of two clips at a time, and what drawing them takes, above what an export stops itself at.
    static func roomToEven(_ free: Int) -> Bool { free <= 0 || free > memoryFloor + 2 * SteadyEvener.need }

    private var stoppedForMemory: Bool { lock.lock(); defer { lock.unlock() }; return _lowMemory }
    private var stoppedForSpace: Bool { lock.lock(); defer { lock.unlock() }; return _lowSpace }
    private var isFinishing: Bool { lock.lock(); defer { lock.unlock() }; return _finishing }
    private var stuckAt: String? { lock.lock(); defer { lock.unlock() }; return _stuck }

    /// No new frame for this long: the export is stuck (a frame that never finishes drawing), not slow. The frame
    /// engine gives up on a frame after 2 s, so even the heaviest frames come out well within it.
    var stallLimit = 45.0

    /// Where the hardware encoder can make an export wait. A hanging one can't be had on purpose, so tests stand in for
    /// it here: what this does holds the export up at that place.
    enum Encoding { case start, frame, finish, cancel }
    var encoding: ((Encoding) -> Void)?
    /// How much is free now (tests stand in for a full phone here).
    var space: @Sendable () -> Int64? = { Exporter.freeSpace() }

    /// The export stopped itself because no frame came out for `stallLimit` seconds (it used to hang forever).
    struct Stuck: LocalizedError {
        var at: String
        var errorDescription: String? {
            String(format: loc("The export got stuck at %@ and was stopped. Try again, and if it stops at the same spot, send this message to bombocut.support@gmail.com."), at)
        }
    }

    private func frameCame() {
        let now = CACurrentMediaTime()
        lock.lock(); _lastFrame = now; lock.unlock()
    }

    private var sinceLastFrame: Double {
        lock.lock(); defer { lock.unlock() }
        return CACurrentMediaTime() - _lastFrame
    }

    /// How far the sound got (seconds): a stuck export says it too, so it's clear which of the two stopped.
    private func soundCame(_ t: Double) { lock.lock(); _sound = t; lock.unlock() }

    /// Stops a stuck export and remembers where: the timeline time and what the renderer was doing.
    private func stopForStall() {
        let probe = RenderProbe.shared.last
        let m = Int(probe.time) / 60, sec = probe.time - Double(m * 60)
        lock.lock()
        _stuck = String(format: "%d:%04.1f, %@, sound %.1f", m, sec, _finishing ? "finishing the file" : probe.step, _sound)
        lock.unlock()
        cancel()
    }

    /// Not enough free space for the video (checked before it starts, and while it's written): the export stops
    /// cleanly. Writing on with a full disk made the writer fail and the app crash (1.1.1 crash report).
    struct NoSpace: LocalizedError {
        /// What the export needs free (the video, its copy in Photos, some room to spare).
        var need: Int64
        var errorDescription: String? {
            String(format: loc("There isn't enough free space for this video (it needs about %@). Free up some space or pick a lower bitrate, then try again."),
                   ByteCountFormatter.string(fromByteCount: need, countStyle: .file))
        }
    }

    /// Room left free while writing: below this the export stops.
    private static let spaceFloor: Int64 = 150 * 1024 * 1024

    /// About how big the video will be (the bitrate is an average, so some room on top).
    static func expectedBytes(duration: Double, mbps: Double, audio: Bool) -> Int64 {
        let bits = (mbps * 1_000_000 + (audio ? 192_000 : 0)) * duration
        return Int64(bits / 8 * 1.15) + 2_000_000
    }

    /// Free space on the phone (what iOS would free up for an important write included).
    static func freeSpace() -> Int64? {
        let tmp = FileManager.default.temporaryDirectory
        return (try? tmp.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey]))?
            .volumeAvailableCapacityForImportantUsage
    }

    private static func isDiskFull(_ error: Error?) -> Bool {
        guard let e = error as NSError? else { return false }
        if e.domain == NSCocoaErrorDomain && e.code == CocoaError.Code.fileWriteOutOfSpace.rawValue { return true }
        if e.domain == AVFoundationErrorDomain && e.code == AVError.Code.diskFull.rawValue { return true }
        if e.domain == NSPOSIXErrorDomain && e.code == Int(ENOSPC) { return true }
        if let under = e.userInfo[NSUnderlyingErrorKey] as? NSError { return isDiskFull(under) }
        return false
    }

    private func stopForSpace() {
        lock.lock(); _lowSpace = true; lock.unlock()
        cancel()
    }

    /// The files this app is writing now, and how many it began.
    private static let names = NSLock()
    nonisolated(unsafe) private static var writing: Set<String> = []
    nonisolated(unsafe) private static var begun = 0

    /// A file nobody else has. Its name says which app writes it: on a Mac more of them share the folder.
    static func newFile() -> URL {
        names.lock(); defer { names.unlock() }
        begun += 1
        let name = "Bombocut_\(Int(Date().timeIntervalSince1970))_\(getpid())_\(begun).mp4"
        writing.insert(name)
        return FileManager.default.temporaryDirectory.appendingPathComponent(name)
    }
    private static func written(_ file: URL) {
        names.lock(); writing.remove(file.lastPathComponent); names.unlock()
    }
    private static func isInUse(_ name: String) -> Bool {
        let parts = name.dropLast(4).split(separator: "_")
        guard parts.count == 4, let app = Int32(parts[2]) else { return false }   // (from an older version)
        if app == getpid() { names.lock(); defer { names.unlock() }; return writing.contains(name) }
        #if os(macOS)
        return kill(app, 0) == 0 || errno == EPERM   // that app still runs
        #else
        return false
        #endif
    }

    /// Videos from earlier exports (already in Photos or shared) don't need to take space any more. One that is still
    /// being written stays.
    static func removeOldExports() {
        let fm = FileManager.default
        let tmp = fm.temporaryDirectory
        for name in (try? fm.contentsOfDirectory(atPath: tmp.path)) ?? []
        where name.hasPrefix("Bombocut_") && name.hasSuffix(".mp4") && !isInUse(name) {
            try? fm.removeItem(at: tmp.appendingPathComponent(name))
        }
    }

    private func stopForMemory() {
        lock.lock(); _lowMemory = true; lock.unlock()
        cancel()
    }

    /// Ends the export at once, whatever the encoder does. It never waits, so a button can call it.
    func cancel() {
        lock.lock()
        _cancelled = true
        let finish = finishWait
        lock.unlock()
        close()
        finish?()
        letGo()
    }

    private var holds = false

    private func hold() {
        lock.lock(); holds = true; lock.unlock()
        ExportHold.begin()
    }

    private func letGo() {
        lock.lock()
        let mine = holds
        holds = false
        lock.unlock()
        if mine { ExportHold.end() }
    }

    /// Lets the readers and the writer go and deletes the file, aside.
    private func close() {
        lock.lock()
        let o = open
        open = nil
        if o != nil { closing.enter() }
        lock.unlock()
        guard let o else { return }
        hands.async { [closing, encoding] in
            for r in o.readers where r.status == .reading { r.cancelReading() }
            encoding?(.cancel)
            // a writer that already failed or finished throws an exception on cancel (that ends the app)
            if o.writer.status == .writing { o.writer.cancelWriting() }
            try? FileManager.default.removeItem(at: o.writer.outputURL)
            Self.written(o.writer.outputURL)
            closing.leave()
        }
    }

    /// Until they are let go (the next export shouldn't meet them), but not for an encoder that hangs.
    private func closed() async {
        await withCheckedContinuation { (cont: CheckedContinuation<Void, Never>) in
            DispatchQueue.global(qos: .userInitiated).async { [closing] in
                _ = closing.wait(timeout: .now() + 2)
                cont.resume()
            }
        }
    }

    /// The file is whole: nobody cancels it any more. False when somebody already did.
    private func isWhole() -> Bool {
        lock.lock(); defer { lock.unlock() }
        guard open != nil else { return false }
        open = nil
        return true
    }

    /// Waits for a step that may hang in the encoder: `cancel`, and with it the stall guard, ends the wait at once.
    private func step(_ begin: (Once) -> Void) async {
        await withCheckedContinuation { (cont: CheckedContinuation<Void, Never>) in
            let once = Once { cont.resume() }
            setFinishWait { once.fire() }
            if cancelled { once.fire() }
            begin(once)
        }
        setFinishWait(nil)
    }

    /// Why the export was stopped.
    private func reason(_ need: Int64) -> Error {
        if stoppedForSpace { return NoSpace(need: need) }
        if stoppedForMemory { return LowMemory() }
        if let at = stuckAt { return Stuck(at: at) }
        return CancellationError()
    }

    private func setFinishWait(_ f: (() -> Void)?) {
        lock.lock(); finishWait = f; lock.unlock()
    }

    /// Runs its action once, whoever calls first.
    private final class Once: @unchecked Sendable {
        private let lock = NSLock()
        private var fired = false
        private let action: () -> Void
        init(_ action: @escaping () -> Void) { self.action = action }
        func fire() {
            lock.lock()
            let go = !fired
            fired = true
            lock.unlock()
            if go { action() }
        }
    }

    /// Suggested bitrate for a given size and frame rate, in Mbps.
    static func autoBitrate(width: Int, height: Int, fps: Double, hevc: Bool) -> Double {
        let bitsPerPixel = hevc ? 0.09 : 0.15
        let mbps = Double(width * height) * fps * bitsPerPixel / 1_000_000
        return max(0.2, (mbps * 10).rounded() / 10)
    }

    /// `endCard`: the Bombocut end card after the last clip. `light`: motion blur and smooth slow motion
    /// by simple frame blending instead of Apple's frame engine (much less memory, a softer look).
    /// `hdr`: 10-bit HEVC in HLG (BT.2100), HDR footage keeps its highlights. The frame engine's smooth cuts and
    /// motion blur work on 8-bit frames, so an HDR export uses their lighter blends.
    /// `work`: the export checklist (rows 0 getting ready, 1 building the timeline; the sheet does the rest).
    /// `range`: only that part of the timeline (In / Out, iOS 1.5), the end card after it; nil: the whole video.
    func export(project: Project, settings: ExportSettings, endCard: Bool = false, light: Bool = false, hdr: Bool = false,
                keepRobo: Bool = false, range: ExportRange? = nil, work: WorkSteps? = nil,
                progress: @escaping @Sendable (Double) -> Void) async throws -> URL {
        let lighter = light, light = light || hdr
        // robo songs are for cutting to: the export goes out without them (the real song is added on the platform),
        // unless the robo song is wanted on purpose (as a joke)
        var project = project
        if !keepRobo { project.audio.removeAll { $0.isRobo } }
        let w = Canvas.even(Double(settings.width)), h = Canvas.even(Double(settings.height))
        let hevc = settings.hevc || hdr || max(w, h) > 4096   // H.264 tops out at 4096 px; HDR needs HEVC Main 10
        // what the frames draw, from this project (an export from Home, after the trial, has no editor open)
        let drawn = project
        await MainActor.run {
            hold()
            LookStore.shared.update(drawn.clips)
            StackStore.shared.update(drawn)
            CaptionStore.shared.update(drawn.captionTracks)
            OverlayStore.shared.update(drawn)
        }
        defer { letGo() }
        // cleaned-up speech and sound effects the editor has not made yet
        let missing = await SpeechCleanup.shared.missing(in: project)
        await work?.working(0, missing.isEmpty ? loc("Checking clips and sound…")
                            : missing.contains { $0.effects == nil } ? loc("Cleaning up speech…") : loc("Making the sound effects…"))
        await SpeechCleanup.shared.prepare(project)
        // cancelled meanwhile: the shared stores are the editor's again
        if cancelled { throw stoppedForMemory ? LowMemory() as Error : CancellationError() }
        await work?.done(0)
        await work?.working(1, String(format: loc("%lld clips, effects, captions and sound"), project.footage.count))
        // evening out the sharpness needs memory for the frames before: without enough of it the video goes out without it
        // (and says so) instead of the app being closed
        let evens = EvenFrames.used(in: project), even = evens && self.even && !lighter && Self.roomToEven(memory())
        SteadyEvener.missed = 0
        let built = try await CompositionBuilder.build(project: project,
                                                       renderSize: CGSize(width: w, height: h),
                                                       fps: settings.fps, endCard: endCard, light: light, hdr: hdr, even: even)
        await work?.done(1)
        // part of the timeline: the stretches read and where they go in the file (nil: all of it, as before)
        let plan = ExportPlan.make(range: range, total: built.duration, cardStart: built.cardStart,
                                   frameDuration: built.videoComposition.frameDuration)
        let duration = max(plan?.length ?? built.duration, 0.01)

        let out = Self.newFile()
        var begun = false
        defer { if !begun { Self.written(out) } }   // (later it's in use until it is whole or let go)
        Self.removeOldExports()

        // Reader. A part: what is evened out in its first frame goes by the frames before it. They are read too and never seen.
        var first = plan?.segments[0].source, videoComposition = built.videoComposition
        if even, let part = first, let lead = EvenFrames.lead(videoComposition, part.start.seconds) {
            let fd = videoComposition.frameDuration
            videoComposition = EvenFrames.quiet(videoComposition, until: part.start.seconds)
            first = CMTimeRange(start: CMTimeMultiply(fd, multiplier: Int32((lead / fd.seconds).rounded())), end: part.end)
        }
        let vTracks = try await built.composition.loadTracks(withMediaType: .video)
        /// A reader for the frames of `range` (nil: all of it).
        func videoReader(_ range: CMTimeRange?) throws -> (AVAssetReader, AVAssetReaderVideoCompositionOutput) {
            let r = try AVAssetReader(asset: built.composition)
            if let range { r.timeRange = range }
            let o = AVAssetReaderVideoCompositionOutput(videoTracks: vTracks, videoSettings: [
                kCVPixelBufferPixelFormatTypeKey as String: hdr ? kCVPixelFormatType_420YpCbCr10BiPlanarVideoRange
                                                                : kCVPixelFormatType_32BGRA,
            ])
            o.videoComposition = videoComposition
            o.alwaysCopiesSampleData = false
            r.add(o)
            return (r, o)
        }
        let (reader, vOut) = try videoReader(first)

        var aOut: AVAssetReaderAudioMixOutput?
        var aReader: AVAssetReader?
        let aTracks = try await built.composition.loadTracks(withMediaType: .audio)
        // Auto Mix's master stage: the finished mix measured first, then turned to the platform's loudness
        // and kept under its peak ceiling while it's written (float samples, so nothing clips on the way)
        var master: MasterLimiter?
        if !aTracks.isEmpty, let target = project.autoMix?.settings.target, let lufs = target.lufs,
           let measured = await AutoMixAnalyzer.mixLoudness(built.composition, mix: built.audioMix,
                                                            range: plan?.segments[0].source) {
            let gain = max(-20, min(30, lufs - measured))
            master = MasterLimiter(gainDB: gain, ceilingDB: target.ceiling - 0.5)
        }
        /// A reader for the sound of `range` (nil: all of it).
        func soundReader(_ range: CMTimeRange?) throws -> (AVAssetReader, AVAssetReaderAudioMixOutput) {
            // float samples for the master stage, and for a part (its edges are faded so they don't click)
            let o = AVAssetReaderAudioMixOutput(audioTracks: aTracks, audioSettings: master != nil || plan != nil ? AutoMixAnalyzer.floatStereo : [
                AVFormatIDKey: kAudioFormatLinearPCM,
                AVSampleRateKey: 48_000,
                AVNumberOfChannelsKey: 2,
                AVLinearPCMBitDepthKey: 16,
                AVLinearPCMIsFloatKey: false,
                AVLinearPCMIsBigEndianKey: false,
                AVLinearPCMIsNonInterleaved: false,
            ])
            o.audioMix = built.audioMix
            o.audioTimePitchAlgorithm = .spectral
            let r = try AVAssetReader(asset: built.composition)
            if let range { r.timeRange = range }
            r.add(o)
            return (r, o)
        }
        if !aTracks.isEmpty {
            // the sound has a reader of its own, so neither can hold the other back: with one reader for both, sound
            // that waits for finished frames to be taken, and a writer that takes no more frames until it gets that
            // sound, wait for each other for good (1.4.1: exports stopped at the end card with frames ready to go)
            let (r, o) = try soundReader(plan?.segments[0].source)
            aOut = o
            aReader = r
        }
        // a part with the end card after it: the card gets readers of its own, started once the part is read (one
        // reader jumping from the part to the card got stuck at the card's end on a slower Mac)
        var vThen: [(AVAssetReader, AVAssetReaderOutput)] = []
        var aThen: [(AVAssetReader, AVAssetReaderOutput)] = []
        for seg in (plan?.segments ?? []).dropFirst() {
            vThen.append(try videoReader(seg.source))
            if aOut != nil { aThen.append(try soundReader(seg.source)) }
        }

        // Writer
        let writer = try AVAssetWriter(outputURL: out, fileType: .mp4)
        let fpsInt = Int(settings.fps.rounded())
        var compression: [String: Any] = [
            AVVideoAverageBitRateKey: Int(settings.bitrateMbps * 1_000_000),
            AVVideoExpectedSourceFrameRateKey: fpsInt,
            AVVideoMaxKeyFrameIntervalKey: max(1, fpsInt * 2),
        ]
        if !hevc { compression[AVVideoProfileLevelKey] = AVVideoProfileLevelH264HighAutoLevel }
        if hdr { compression[AVVideoProfileLevelKey] = kVTProfileLevel_HEVC_Main10_AutoLevel as String }
        let color: [String: Any] = hdr
            ? [AVVideoColorPrimariesKey: AVVideoColorPrimaries_ITU_R_2020,
               AVVideoTransferFunctionKey: AVVideoTransferFunction_ITU_R_2100_HLG,
               AVVideoYCbCrMatrixKey: AVVideoYCbCrMatrix_ITU_R_2020]
            : [AVVideoColorPrimariesKey: AVVideoColorPrimaries_ITU_R_709_2,
               AVVideoTransferFunctionKey: AVVideoTransferFunction_ITU_R_709_2,
               AVVideoYCbCrMatrixKey: AVVideoYCbCrMatrix_ITU_R_709_2]
        let vIn = AVAssetWriterInput(mediaType: .video, outputSettings: [
            AVVideoCodecKey: hevc ? AVVideoCodecType.hevc : AVVideoCodecType.h264,
            AVVideoWidthKey: w,
            AVVideoHeightKey: h,
            AVVideoCompressionPropertiesKey: compression,
            AVVideoColorPropertiesKey: color,
        ])
        vIn.expectsMediaDataInRealTime = false
        writer.add(vIn)

        var aIn: AVAssetWriterInput?
        if aOut != nil {
            let i = AVAssetWriterInput(mediaType: .audio, outputSettings: [
                AVFormatIDKey: kAudioFormatMPEG4AAC,
                AVSampleRateKey: 48_000,
                AVNumberOfChannelsKey: 2,
                AVEncoderBitRateKey: 192_000,
            ])
            i.expectsMediaDataInRealTime = false
            writer.add(i)
            aIn = i
        }

        // will it fit? the video, then its copy in Photos, and room to spare
        let video = Self.expectedBytes(duration: duration, mbps: settings.bitrateMbps, audio: aOut != nil)
        let need = video * 2 + Self.spaceFloor
        if let free = space(), free < need { throw NoSpace(need: need) }

        // cancelled while the composition was being built
        if cancelled { throw stoppedForMemory ? LowMemory() as Error : CancellationError() }
        let allReaders = [reader, aReader].compactMap { $0 } + (vThen + aThen).map(\.0)
        RenderProbe.shared.reset()
        lock.lock(); _stuck = nil; _sound = 0; _finishing = false; open = (allReaders, writer); lock.unlock()
        begun = true
        frameCame()

        // memory and space guard: stop cleanly instead of being closed by iOS or failing on a full disk
        let watchdog = Task.detached { [weak self, space] in
            var tick = 0
            var bytes = 0
            while !Task.isCancelled {
                try? await Task.sleep(for: .milliseconds(250))
                let free = os_proc_available_memory()
                if free > 0 && free < Self.memoryFloor {
                    self?.stopForMemory()
                    return
                }
                tick += 1
                if tick % 4 == 0, let disk = space(), disk < Self.spaceFloor {
                    self?.stopForSpace()
                    return
                }
                // (while the file is being finished no frames come, it only grows)
                if let me = self, me.isFinishing, let n = (try? FileManager.default.attributesOfItem(atPath: out.path))?[.size] as? Int, n != bytes {
                    bytes = n
                    me.frameCame()
                }
                if let me = self, me.sinceLastFrame > me.stallLimit {
                    me.stopForStall()
                    return
                }
            }
        }
        defer { watchdog.cancel() }

        let start = Start()
        await step { once in
            hands.async { [self] in
                encoding?(.start)
                if cancelled {
                    // (let go before it began)
                } else if !reader.startReading() {
                    start.error = reader.error ?? CompositionBuilder.err("Could not read.")
                } else if let aReader, !aReader.startReading() {
                    start.error = aReader.error ?? CompositionBuilder.err("Could not read.")
                } else if !writer.startWriting() {
                    start.error = Self.isDiskFull(writer.error) ? NoSpace(need: need)
                        : writer.error ?? CompositionBuilder.err("Could not write.")
                } else {
                    writer.startSession(atSourceTime: .zero)
                }
                once.fire()
            }
        }
        if cancelled { await closed(); throw reason(need) }
        if let e = start.error { close(); await closed(); throw e }
        frameCame()

        var masterStage: ((CMSampleBuffer) -> CMSampleBuffer?)?
        if let l = master { masterStage = { AutoMixAnalyzer.master($0, l) ?? $0 } } else { masterStage = nil }
        // a part: every sample moved to its place in the file (each pump keeps its own place in the plan)
        let vCursor = plan.map(PlanCursor.init), aCursor = plan.map(PlanCursor.init)
        var videoStage: ((CMSampleBuffer) -> CMSampleBuffer?)?
        if let vCursor { videoStage = { $0.presentationTimeStamp < vCursor.segment.source.start ? nil : ExportPlan.retimed($0, vCursor.segment) } }
        if let aCursor {
            let m = masterStage
            masterStage = { sb in
                let mastered = m?(sb) ?? sb
                return ExportPlan.retimedSound(mastered, aCursor.segment)
            }
        }
        await step { once in
            let group = DispatchGroup()
            pump(input: vIn, output: vOut, reader: reader, then: vThen, writer: writer, group: group,
                 queue: DispatchQueue(label: "bombocut.export.video"), onTime: { [weak self] t in
                self?.frameCame()
                progress(min(1, t / duration))
                self?.encoding?(.frame)
            }, transform: videoStage, cursor: vCursor)
            if let aIn, let aOut, let aReader {
                pump(input: aIn, output: aOut, reader: aReader, then: aThen, writer: writer, group: group,
                     queue: DispatchQueue(label: "bombocut.export.audio"), onTime: { [weak self] t in self?.soundCame(t) },
                     transform: masterStage, cursor: aCursor)
            }
            group.notify(queue: .global()) { once.fire() }
        }
        if cancelled { await closed(); throw reason(need) }
        if writer.status != .writing || allReaders.contains(where: { $0.status == .failed }) {
            let failed = writer.status == .failed ? writer.error : nil
            close()
            await closed()
            if Self.isDiskFull(failed) { throw NoSpace(need: need) }
            if let r = allReaders.first(where: { $0.status == .failed }) {
                throw r.error ?? CompositionBuilder.err("Reading failed.")
            }
            throw failed ?? CompositionBuilder.err("Writing failed.")
        }

        // every frame is out: from now on the stall guard watches the file instead of them
        lock.lock(); _finishing = true; _lastFrame = CACurrentMediaTime(); lock.unlock()
        await step { once in
            hands.async { [encoding] in
                encoding?(.finish)
                // a writer that failed (full disk above all) or was cancelled can't be finished: AVFoundation throws an
                // Objective-C exception for that, which ends the app
                guard writer.status == .writing else { return once.fire() }
                writer.finishWriting { once.fire() }
            }
        }
        if cancelled { await closed(); throw reason(need) }
        guard writer.status == .completed else {
            let e = writer.error
            close()
            await closed()
            if Self.isDiskFull(e) { throw NoSpace(need: need) }
            throw e ?? CompositionBuilder.err("Writing failed.")
        }
        guard isWhole() else { await closed(); throw reason(need) }
        evenLeftOut = evens && (!even || SteadyEvener.missed > 0)
        Self.written(out)
        progress(1)
        return out
    }

    /// What starting ended with (read once it is over).
    private final class Start: @unchecked Sendable { var error: Error? }

    /// `then`: readers for the stretches after the first (a part's end card), started one after another once the one
    /// before has nothing more; `cursor` follows along so each sample goes to its place in the file.
    private func pump(input: AVAssetWriterInput, output: AVAssetReaderOutput, reader: AVAssetReader,
                      then: [(AVAssetReader, AVAssetReaderOutput)] = [],
                      writer: AVAssetWriter, group: DispatchGroup, queue: DispatchQueue, onTime: ((Double) -> Void)?,
                      transform: ((CMSampleBuffer) -> CMSampleBuffer?)? = nil, cursor: PlanCursor? = nil) {
        group.enter()
        let state = PumpState()
        state.reader = reader
        state.output = output
        state.then = then
        input.requestMediaDataWhenReady(on: queue) { [weak self] in
            guard !state.done else { return }
            while input.isReadyForMoreMediaData {
                // one frame's temporary objects are freed right after it (this loop can run for the
                // whole export without returning)
                let goOn: Bool = autoreleasepool {
                    guard let reader = state.reader, let output = state.output else { return false }
                    if self?.cancelled ?? true || reader.status != .reading || writer.status != .writing { return false }
                    guard let read = output.copyNextSampleBuffer() else {
                        // the next stretch (a part's end card), if there is one
                        guard reader.status == .completed, !state.then.isEmpty else { return false }
                        let (r, o) = state.then.removeFirst()
                        _ = cursor?.advance()
                        guard r.startReading() else { return false }
                        state.reader = r
                        state.output = o
                        return true
                    }
                    // a sample a part can't place is dropped (never written at the wrong time)
                    let placed: CMSampleBuffer?
                    if let transform { placed = transform(read) } else { placed = read }
                    guard let sample = placed else { return true }
                    onTime?(sample.presentationTimeStamp.seconds)
                    if !input.append(sample) {
                        reader.cancelReading()
                        return false
                    }
                    return true
                }
                if !goOn {
                    state.done = true
                    // only a writer still writing takes this (a failed one throws an exception: the crash)
                    if writer.status == .writing { input.markAsFinished() }
                    group.leave()
                    return
                }
            }
        }
    }

    /// Only touched on its input's serial queue.
    private final class PumpState: @unchecked Sendable {
        var done = false
        var reader: AVAssetReader?
        var output: AVAssetReaderOutput?
        var then: [(AVAssetReader, AVAssetReaderOutput)] = []
    }

    static func saveToPhotos(_ url: URL) async throws {
        let status = await PHPhotoLibrary.requestAuthorization(for: .addOnly)
        guard status == .authorized || status == .limited else {
            throw CompositionBuilder.err("Allow Photos access in Settings to save videos.")
        }
        try await PHPhotoLibrary.shared().performChanges {
            PHAssetChangeRequest.creationRequestForAssetFromVideo(atFileURL: url)
        }
    }
}

/// AVFoundation throws an Objective-C exception (which ends the app) when a writer that already failed, a full
/// disk above all, is finished or cancelled. These only act while it's still writing; the caller then sees
/// `status` isn't `.completed` and reports `writer.error`.
extension AVAssetWriter {
    func finishSafely() async {
        if status == .writing { await finishWriting() }
    }

    func cancelSafely() {
        if status == .writing { cancelWriting() }
    }
}

extension AVAssetWriterInput {
    func finish(in writer: AVAssetWriter) {
        if writer.status == .writing { markAsFinished() }
    }
}

/// While a video is being exported, the looks, captions, Stacks and layers its frames are drawn from stay as they were
/// when it started. Captions, a translation or a reversed clip that finished meanwhile used to get into the finished
/// video from the middle on (audit 1.5.2): the editor now keeps them and shows them when the export ends.
enum ExportHold {
    static let ended = Notification.Name("bombocut.exportHoldEnded")
    private static let lock = NSLock()
    private nonisolated(unsafe) static var running = 0

    static var on: Bool { lock.lock(); defer { lock.unlock() }; return running > 0 }

    static func begin() { lock.lock(); running += 1; lock.unlock() }

    static func end() {
        lock.lock()
        running = max(0, running - 1)
        let free = running == 0
        lock.unlock()
        if free { NotificationCenter.default.post(name: ended, object: nil) }
    }
}
