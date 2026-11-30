import AVFoundation
import Speech
import UIKit

/// How the Helper hears questions on this iPhone, in the app's language. Always on the iPhone itself:
/// nothing is sent anywhere.
enum HelperEar: Equatable {
    /// iOS 26 and newer: `SpeechAnalyzer` with its speech model already on the iPhone.
    case analyzer
    /// iOS 26 and newer: the language works, but the speech model isn't on the iPhone yet. iOS downloads it
    /// (from Apple, once, like a keyboard dictation language) on the first tap of the mic.
    case analyzerAfterDownload
    /// Older iOS (or no iOS 26 model for the language): `SFSpeechRecognizer`, on-device only.
    case classic
    /// No offline speech recognition for this language (or the mic is not allowed): no mic button.
    case none
}

/// The rules of the Helper's voice, plain so they can be tested without a microphone.
@MainActor
enum HelperVoiceRules {
    /// English regions the speech models know; anything else listens as US English.
    static let englishRegions: Set<String> = ["US", "GB", "AU", "CA", "IE", "NZ", "IN", "ZA", "SG"]

    /// The locale to listen and speak in: the app's language, with the phone's region where it fits.
    static func locale(_ language: String, region: String?) -> Locale {
        switch language {
        case "cs": return Locale(identifier: "cs-CZ")
        default:
            let r = region.map { $0.uppercased() }.flatMap { englishRegions.contains($0) ? $0 : nil } ?? "US"
            return Locale(identifier: "en-" + r)
        }
    }

    /// Which way the Helper listens. Recording a voiceover owns the microphone, so then it doesn't.
    static func ear(analyzerInstalled: Bool, analyzerSupported: Bool, classicOnDevice: Bool,
                    voiceoverOpen: Bool, denied: Bool) -> HelperEar {
        if voiceoverOpen || denied { return .none }
        if analyzerInstalled { return .analyzer }
        if classicOnDevice { return .classic }
        if analyzerSupported { return .analyzerAfterDownload }
        return .none
    }

    /// Stop listening: a pause after the question, nothing said for a while, or a very long question.
    static func shouldStop(heard: String, sinceChange: TimeInterval, total: TimeInterval) -> Bool {
        let said = !heard.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        if said { return sinceChange >= 1.8 || total >= 30 }
        return total >= 8
    }

    /// What gets read out of an answer: its title and text, one line. Nothing while it's still thinking.
    static func spoken(_ a: HelperAnswer) -> String? {
        guard !a.thinking else { return nil }
        var parts: [String] = []
        if let t = a.title?.trimmingCharacters(in: .whitespacesAndNewlines), !t.isEmpty {
            parts.append(t.last.map { ".!?:".contains($0) } == true ? t : t + ".")
        }
        parts.append(a.text)
        let s = HelperAsk.clean(parts.joined(separator: " "))
            .replacingOccurrences(of: "\\s*\\n+\\s*", with: " ", options: .regularExpression)
        return s.isEmpty ? nil : s
    }

    /// A system voice as the rules see it.
    struct Voice: Equatable {
        let id: String
        /// "cs-CZ", "en-GB"...
        let language: String
        /// 1 default, 2 enhanced, 3 premium.
        let quality: Int
        /// The joke voices (Bells, Bubbles...).
        var novelty = false
    }

    /// The nicest offline voice for the language: the phone's region first, then the best quality.
    static func bestVoice(_ voices: [Voice], for locale: Locale) -> String? {
        let lang = locale.language.languageCode?.identifier ?? "en"
        let full = locale.identifier(.bcp47).lowercased()
        let fit = voices.filter { !$0.novelty && $0.language.lowercased().hasPrefix(lang) }
        return fit.max { a, b in
            let ra = a.language.lowercased() == full ? 1 : 0, rb = b.language.lowercased() == full ? 1 : 0
            return (ra, a.quality) < (rb, b.quality)
        }?.id
    }
}

/// The Helper's voice: hears a question (offline speech recognition) and reads the answer (the iPhone's own
/// voices). Nothing leaves the iPhone.
@MainActor
final class HelperVoice: NSObject, ObservableObject {
    static let shared = HelperVoice()
    static let speaksKey = "helperSpeaks"

    @Published private(set) var ear: HelperEar = .none
    @Published private(set) var listening = false
    /// Asking for permission or getting the speech model ready.
    @Published private(set) var preparing = false
    @Published private(set) var speaking = false
    /// A line under the field when listening can't start (no permission, the model failed to download).
    @Published private(set) var problem: String?
    /// Read answers out loud (the switch in the Helper's panel, remembered).
    @Published var speaks: Bool {
        didSet {
            UserDefaults.standard.set(speaks, forKey: Self.speaksKey)
            if !speaks { stopSpeaking() }
        }
    }

    private let synth = AVSpeechSynthesizer()
    private var engine: AVAudioEngine?
    private var recognizer: HelperRecognizer?
    private var watch: Task<Void, Never>?
    private var heard = ""
    private var heardAt = Date()
    private var startedAt = Date()
    private var onHeard: ((String) -> Void)?
    private var onDone: ((String) -> Void)?
    private var analyzerLocale: Locale?

    private override init() {
        speaks = UserDefaults.standard.object(forKey: Self.speaksKey) as? Bool ?? true
        super.init()
        synth.delegate = self
    }

    private var locale: Locale {
        HelperVoiceRules.locale(AppLanguage.current, region: Locale.current.region?.identifier)
    }

    // MARK: Can it listen here?

    /// Works out (again) whether the mic shows: each time the Helper opens (the language may have changed).
    func check() async {
        let locale = self.locale
        var installed = false, supported = false
        analyzerLocale = nil
        if #available(iOS 26.0, *), SpeechTranscriber.isAvailable,
           let l = await SpeechTranscriber.supportedLocale(equivalentTo: locale) {
            supported = true
            analyzerLocale = l
            let id = l.identifier(.bcp47)
            installed = await SpeechTranscriber.installedLocales.contains { $0.identifier(.bcp47) == id }
        }
        let classic = SFSpeechRecognizer(locale: locale)?.supportsOnDeviceRecognition ?? false
        let speech = SFSpeechRecognizer.authorizationStatus()
        let denied = AVAudioApplication.shared.recordPermission == .denied || speech == .denied || speech == .restricted
        ear = HelperVoiceRules.ear(analyzerInstalled: installed, analyzerSupported: supported, classicOnDevice: classic,
                                   voiceoverOpen: VoiceoverSession.open, denied: denied)
    }

    // MARK: Listening

    /// Starts listening. `heard` gets the words as they come, `done` the whole question after a pause (or when
    /// the mic is tapped again). Nothing heard: `done` isn't called.
    func listen(heard: @escaping (String) -> Void, done: @escaping (String) -> Void) {
        guard !listening, !preparing, ear != .none else { return }
        stopSpeaking()
        problem = nil
        onHeard = heard
        onDone = done
        preparing = true
        Task { await begin() }
    }

    /// Stops listening; `send` hands what was heard on, as if it was typed.
    func stopListening(send: Bool) {
        guard listening || preparing else { return }
        if !send { onDone = nil }
        watch?.cancel()
        watch = nil
        let rec = recognizer
        recognizer = nil
        engine?.inputNode.removeTap(onBus: 0)
        engine?.stop()
        engine = nil
        listening = false
        preparing = false
        Task {
            let final = await rec?.finish()
            self.restoreSession()
            let text = (final ?? self.heard).trimmingCharacters(in: .whitespacesAndNewlines)
            let done = self.onDone
            self.onDone = nil
            self.onHeard = nil
            if !text.isEmpty { done?(text) }
        }
    }

    private func begin() async {
        guard await allowed() else {
            fail(loc("Allow the microphone and speech recognition for BOMBOCUT in Settings."))
            ear = .none
            return
        }
        if ear == .analyzerAfterDownload, #available(iOS 26.0, *), let l = analyzerLocale {
            do {
                let t = SpeechTranscriber(locale: l, transcriptionOptions: [], reportingOptions: [], attributeOptions: [])
                if let r = try await AssetInventory.assetInstallationRequest(supporting: [t]) { try await r.downloadAndInstall() }
                ear = .analyzer
            } catch {
                fail(loc("Speech recognition isn't ready on this iPhone yet. Try again later."))
                return
            }
        }
        guard preparing else { return }  // closed meanwhile
        do {
            let s = AVAudioSession.sharedInstance()
            try s.setCategory(.playAndRecord, mode: .measurement, options: [.defaultToSpeaker, .allowBluetoothA2DP])
            try s.setActive(true)
            VoiceoverSession.useBuiltInMic()
            let engine = AVAudioEngine()
            let input = engine.inputNode
            let format = input.outputFormat(forBus: 0)
            guard format.sampleRate > 0, format.channelCount > 0 else { throw HelperRecognizerError.noInput }
            let update: @Sendable (String) -> Void = { text in
                Task { @MainActor in HelperVoice.shared.update(text) }
            }
            let rec: HelperRecognizer
            if ear == .analyzer, #available(iOS 26.0, *), let l = analyzerLocale {
                rec = try await AnalyzerRecognizer.make(locale: l, input: format, onText: update)
            } else if let r = ClassicRecognizer(locale: locale, onText: update) {
                rec = r
            } else {
                throw HelperRecognizerError.unavailable
            }
            input.installTap(onBus: 0, bufferSize: 2048, format: format) { buffer, _ in rec.append(buffer) }
            engine.prepare()
            try engine.start()
            guard preparing else {
                input.removeTap(onBus: 0)
                engine.stop()
                rec.cancel()
                restoreSession()
                return
            }
            self.engine = engine
            recognizer = rec
            heard = ""
            heardAt = Date()
            startedAt = Date()
            preparing = false
            listening = true
            UIImpactFeedbackGenerator(style: .light).impactOccurred()
            watch = Task { [weak self] in
                while !Task.isCancelled {
                    try? await Task.sleep(for: .milliseconds(200))
                    guard let self, self.listening else { return }
                    let now = Date()
                    if HelperVoiceRules.shouldStop(heard: self.heard, sinceChange: now.timeIntervalSince(self.heardAt),
                                                   total: now.timeIntervalSince(self.startedAt)) {
                        self.stopListening(send: true)
                        return
                    }
                }
            }
        } catch {
            restoreSession()
            fail(loc("Could not start the microphone."))
        }
    }

    private func update(_ text: String) {
        guard listening, text != heard else { return }
        heard = text
        heardAt = Date()
        onHeard?(text)
    }

    private func fail(_ message: String) {
        preparing = false
        listening = false
        onDone = nil
        onHeard = nil
        problem = message
    }

    /// Asks once for the mic and for speech recognition.
    private func allowed() async -> Bool {
        let app = AVAudioApplication.shared
        if app.recordPermission == .undetermined {
            guard await AVAudioApplication.requestRecordPermission() else { return false }
        } else if app.recordPermission != .granted {
            return false
        }
        var status = SFSpeechRecognizer.authorizationStatus()
        if status == .notDetermined {
            status = await withCheckedContinuation { c in
                SFSpeechRecognizer.requestAuthorization { c.resume(returning: $0) }
            }
        }
        return status == .authorized
    }

    /// The editor's playback session again (the voiceover mode keeps its own).
    private func restoreSession() {
        guard !VoiceoverSession.open else { return }
        AudioMix.apply()
    }

    // MARK: Speaking

    /// Reads an answer out loud, if the switch is on. With VoiceOver on, VoiceOver reads it instead.
    func say(_ answer: HelperAnswer) {
        guard speaks, !listening, let text = HelperVoiceRules.spoken(answer) else { return }
        stopSpeaking()
        if UIAccessibility.isVoiceOverRunning {
            UIAccessibility.post(notification: .announcement, argument: text)
            return
        }
        if !VoiceoverSession.open {
            AudioMix.apply()
            try? AVAudioSession.sharedInstance().setActive(true)
        }
        let u = AVSpeechUtterance(string: text)
        let locale = self.locale
        let voices = AVSpeechSynthesisVoice.speechVoices()
        let rules = voices.map {
            HelperVoiceRules.Voice(id: $0.identifier, language: $0.language, quality: $0.quality.rawValue,
                                   novelty: $0.voiceTraits.contains(.isNoveltyVoice))
        }
        u.voice = HelperVoiceRules.bestVoice(rules, for: locale).flatMap { AVSpeechSynthesisVoice(identifier: $0) }
            ?? AVSpeechSynthesisVoice(language: locale.identifier(.bcp47))
        u.prefersAssistiveTechnologySettings = true
        synth.speak(u)
    }

    func stopSpeaking() {
        if synth.isSpeaking { synth.stopSpeaking(at: .immediate) }
        speaking = false
    }

    /// The Helper closed: no more listening or reading.
    func quiet() {
        stopListening(send: false)
        stopSpeaking()
    }
}

extension HelperVoice: AVSpeechSynthesizerDelegate {
    nonisolated func speechSynthesizer(_ s: AVSpeechSynthesizer, didStart u: AVSpeechUtterance) {
        Task { @MainActor in HelperVoice.shared.speaking = true }
    }

    nonisolated func speechSynthesizer(_ s: AVSpeechSynthesizer, didFinish u: AVSpeechUtterance) {
        Task { @MainActor in HelperVoice.shared.speaking = HelperVoice.shared.synth.isSpeaking }
    }

    nonisolated func speechSynthesizer(_ s: AVSpeechSynthesizer, didCancel u: AVSpeechUtterance) {
        Task { @MainActor in HelperVoice.shared.speaking = HelperVoice.shared.synth.isSpeaking }
    }
}

// MARK: The two ways to hear

enum HelperRecognizerError: Error { case noInput, unavailable }

/// Turns mic buffers into text. `append` is called on the audio thread.
protocol HelperRecognizer: AnyObject {
    func append(_ buffer: AVAudioPCMBuffer)
    /// No more audio: the final text, once it's there (or nil, then the last words heard count).
    func finish() async -> String?
    func cancel()
}

/// iOS 18 to 25 (and languages iOS 26's new model doesn't have): the older recognizer, offline only.
final class ClassicRecognizer: HelperRecognizer {
    private let request = SFSpeechAudioBufferRecognitionRequest()
    private var task: SFSpeechRecognitionTask?
    private let lock = NSLock()
    private var latest = ""
    private var ended = false

    init?(locale: Locale, onText: @escaping @Sendable (String) -> Void) {
        guard let r = SFSpeechRecognizer(locale: locale), r.isAvailable, r.supportsOnDeviceRecognition else { return nil }
        request.requiresOnDeviceRecognition = true
        request.shouldReportPartialResults = true
        request.addsPunctuation = true
        task = r.recognitionTask(with: request) { [weak self] result, error in
            guard let self else { return }
            self.lock.lock()
            if let result {
                self.latest = result.bestTranscription.formattedString
                if result.isFinal { self.ended = true }
            }
            if error != nil { self.ended = true }
            let text = self.latest
            self.lock.unlock()
            if result != nil { onText(text) }
        }
    }

    func append(_ buffer: AVAudioPCMBuffer) { request.append(buffer) }

    func finish() async -> String? {
        request.endAudio()
        // the last words come a moment after the audio ends
        for _ in 0..<12 {
            lock.lock(); let done = ended; lock.unlock()
            if done { break }
            try? await Task.sleep(for: .milliseconds(100))
        }
        task?.finish()
        lock.lock(); defer { lock.unlock() }
        return latest
    }

    func cancel() { task?.cancel() }
}

/// iOS 26 and newer: `SpeechAnalyzer` with `SpeechTranscriber`, the model on the iPhone.
@available(iOS 26.0, *)
final class AnalyzerRecognizer: HelperRecognizer {
    private let analyzer: SpeechAnalyzer
    private let input: AsyncStream<AnalyzerInput>.Continuation
    private let format: AVAudioFormat
    private let converter: AVAudioConverter?
    private var results: Task<Void, Never>?
    private let lock = NSLock()
    private var finalized = ""
    private var volatile = ""

    private init(analyzer: SpeechAnalyzer, input: AsyncStream<AnalyzerInput>.Continuation, format: AVAudioFormat,
                 converter: AVAudioConverter?) {
        self.analyzer = analyzer
        self.input = input
        self.format = format
        self.converter = converter
    }

    static func make(locale: Locale, input natural: AVAudioFormat,
                     onText: @escaping @Sendable (String) -> Void) async throws -> AnalyzerRecognizer {
        let transcriber = SpeechTranscriber(locale: locale, transcriptionOptions: [],
                                            reportingOptions: [.volatileResults], attributeOptions: [])
        let analyzer = SpeechAnalyzer(modules: [transcriber])
        let format = await SpeechAnalyzer.bestAvailableAudioFormat(compatibleWith: [transcriber], considering: natural) ?? natural
        try await analyzer.prepareToAnalyze(in: format)
        let (stream, continuation) = AsyncStream<AnalyzerInput>.makeStream()
        let converter = format == natural ? nil : AVAudioConverter(from: natural, to: format)
        let rec = AnalyzerRecognizer(analyzer: analyzer, input: continuation, format: format, converter: converter)
        rec.results = Task { [weak rec] in
            do {
                for try await r in transcriber.results {
                    guard let rec else { return }
                    let text = String(r.text.characters)
                    rec.lock.lock()
                    if r.isFinal {
                        rec.finalized += text
                        rec.volatile = ""
                    } else {
                        rec.volatile = text
                    }
                    let now = rec.finalized + rec.volatile
                    rec.lock.unlock()
                    onText(now)
                }
            } catch {}
        }
        try await analyzer.start(inputSequence: stream)
        return rec
    }

    func append(_ buffer: AVAudioPCMBuffer) {
        guard let converter else {
            input.yield(AnalyzerInput(buffer: buffer))
            return
        }
        let ratio = format.sampleRate / buffer.format.sampleRate
        let capacity = AVAudioFrameCount(Double(buffer.frameLength) * ratio) + 32
        guard let out = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: capacity) else { return }
        var used = false
        var error: NSError?
        converter.convert(to: out, error: &error) { _, status in
            if used {
                status.pointee = .noDataNow
                return nil
            }
            used = true
            status.pointee = .haveData
            return buffer
        }
        if error == nil, out.frameLength > 0 { input.yield(AnalyzerInput(buffer: out)) }
    }

    func finish() async -> String? {
        input.finish()
        try? await analyzer.finalizeAndFinishThroughEndOfInput()
        // the last words, but never wait long for them
        let results = self.results
        await withTaskGroup(of: Void.self) { g in
            g.addTask { await results?.value }
            g.addTask { try? await Task.sleep(for: .seconds(2)) }
            await g.next()
            g.cancelAll()
        }
        lock.lock(); defer { lock.unlock() }
        return finalized + volatile
    }

    func cancel() {
        input.finish()
        results?.cancel()
        let analyzer = self.analyzer
        Task { await analyzer.cancelAndFinishNow() }
    }
}
