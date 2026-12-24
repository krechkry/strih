import AVFoundation
import SwiftUI
@testable import Bombocut

/// Records a voice while the video plays (Voiceover on the iPhone). It lives as long as its place on the right is open:
/// that is when the microphone listens.
@MainActor @Observable
final class Voice {
    static let shared = Voice()
    enum Phase: Equatable { case closed, asking, denied, noMic, broken, ready, counting(Int), recording }
    private(set) var phase = Phase.closed
    private(set) var mics: [Microphone.Known] = []
    private(set) var mic: String?
    /// How loud it is now, 0 to 1, and whether it was too loud a moment ago.
    private(set) var level: Float = 0
    private(set) var over = false
    /// The microphone gives nothing at all: it is switched off somewhere.
    private(set) var dead = false
    /// The video is silent while recording. Without headphones it would come back through the microphone.
    var mutes = true { didSet { if phase == .recording { hush(mutes) } } }
    var counts = UserDefaults.standard.object(forKey: "macVoiceCount") as? Bool ?? true { didSet { UserDefaults.standard.set(counts, forKey: "macVoiceCount") } }
    /// Where the picture started and where the take has to end.
    private(set) var from = 0.0
    private(set) var to = 0.0
    /// The sound track it will lie on.
    private(set) var lane = 1
    /// How loud it was from the start of the take on, piece by piece.
    @ObservationIgnored private(set) var levels: [Float] = []

    struct Last: Equatable { var id: UUID, name: String, from: Double, to: Double, quiet: Bool }
    /// The take made last, as long as it is on the timeline.
    var last: Last? { made.flatMap { m in s?.p.audio.contains { $0.id == m.id } == true ? m : nil } }
    private var made: Last?

    var busy: Bool { switch phase { case .counting, .recording: true; default: false } }
    var isOpen: Bool { phase != .closed }

    private weak var s: Session?
    @ObservationIgnored private var line: UUID?
    @ObservationIgnored private var input: VoiceInput?
    @ObservationIgnored private var going: Task<Void, Never>?
    @ObservationIgnored private var watching: [NSObjectProtocol] = []
    @ObservationIgnored private var clock: Timer?
    @ObservationIgnored private var anchor: (item: Double, clock: Double, rate: Double)?
    @ObservationIgnored private var silent = 0
    @ObservationIgnored private var loudAt = 0.0
    /// The take that is just being replaced.
    @ObservationIgnored private var old: UUID?
    /// What comes late from a microphone that isn't used any more is let go.
    @ObservationIgnored private var turn = 0

    // MARK: The microphone

    func open(_ s: Session) {
        if self.s !== s { made = nil }
        self.s = s
        mutes = !SoundOut.headphones
        let nc = NotificationCenter.default
        if watching.isEmpty {
            func again(_ n: Notification.Name, _ go: @escaping @MainActor () -> Void) -> NSObjectProtocol { nc.addObserver(forName: n, object: nil, queue: .main) { _ in MainActor.assumeIsolated { go() } } }
            watching = [
                again(AVCaptureDevice.wasConnectedNotification) { [weak self] in self?.look() },
                again(AVCaptureDevice.wasDisconnectedNotification) { [weak self] in self?.look() },
                // (allowed in System Settings meanwhile)
                again(NSApplication.didBecomeActiveNotification) { [weak self] in if self?.phase == .denied { self?.ask() } },
            ]
        }
        ask()
    }

    private func ask() {
        phase = .asking
        turn += 1
        let now = turn
        Task {
            let ok = await Self.allowed()
            guard now == turn else { return }
            if ok { listen() } else { phase = .denied }
        }
    }
    private static func allowed() async -> Bool {
        #if DEBUG
        if let m = VoiceMadeUp.mode { return m != "denied" }
        #endif
        return switch AVCaptureDevice.authorizationStatus(for: .audio) {
        case .authorized: true
        case .notDetermined: await AVCaptureDevice.requestAccess(for: .audio)
        default: false
        }
    }
    /// Something was plugged in or out.
    private func look() {
        guard isOpen, ![.asking, .denied].contains(phase), !busy else { return }
        let all = Self.there()
        if all != mics || phase == .noMic { listen() }
    }
    private static func there() -> [Microphone.Known] {
        #if DEBUG
        if let m = VoiceMadeUp.mode { return m == "none" ? [] : VoiceMadeUp.mics }
        #endif
        return Microphone.all
    }

    func pick(_ id: String) {
        guard !busy, id != mic else { return }
        UserDefaults.standard.set(id, forKey: "macMicrophone")
        listen()
    }

    private func listen() {
        drop()
        mics = Self.there()
        guard !mics.isEmpty else { (mic, phase) = (nil, .noMic); return }
        let ids = mics.map(\.id), kept = UserDefaults.standard.string(forKey: "macMicrophone")
        // (headphones over Bluetooth sound like a telephone as soon as their microphone is used, so it is never picked by
        // itself when there is another one)
        let good = mics.filter { !$0.wireless }.map(\.id), usual = Microphone.usual.flatMap { u in good.isEmpty || good.contains(u) ? u : nil }
        let id = [kept, usual, good.first].compactMap { $0 }.first { ids.contains($0) } ?? ids[0]
        (mic, phase) = (id, .asking)
        let now = turn, player = { [weak self] in self?.s?.stage.player.currentItem }
        Task {
            // (starting it takes a while, the window goes on)
            var made: VoiceSource?
            #if DEBUG
            if VoiceMadeUp.mode != nil { made = VoiceMadeUp(player) }
            #endif
            let source = made ?? Microphone(id)
            let i = source.map { VoiceInput($0) }
            i?.onLevel = { [weak self] l, top in if self?.turn == now { self?.hear(l, top) } }
            i?.onLost = { [weak self] in if self?.turn == now { self?.lost() } }
            let ok = await Task.detached { (try? i?.start()) != nil }.value
            guard now == turn else { Task.detached { i?.stop() }; return }
            (input, phase) = ok ? (i, .ready) : (nil, .broken)
        }
    }
    func again() { ask() }

    private func drop() {
        turn += 1
        let old = input
        input = nil
        (level, over, dead, silent) = (0, false, false, 0)
        if let old { Task.detached { old.stop() } }
    }

    private func hear(_ l: Float, _ top: Float) {
        // (up at once, down slowly: that is how a meter is read)
        level = max(l, level * 0.88)
        let now = CACurrentMediaTime()
        if top > 0.98 { loudAt = now }
        if over != (now - loudAt < 1.2) { over.toggle() }
        silent = top < 0.00002 ? silent + 1 : 0
        if dead != (silent > 90) { dead.toggle() }
        if phase == .recording { levels.append(l) }
    }

    /// Unplugged: what was recorded stays.
    private func lost() {
        if busy { stop(keep: true) }
        listen()
    }

    /// Its place on the right is closed.
    func close() {
        guard isOpen else { return }
        stop(keep: true)
        drop()
        for o in watching { NotificationCenter.default.removeObserver(o) }
        watching = []
        phase = .closed
    }

    func openSettings() {
        if let u = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Microphone") { NSWorkspace.shared.open(u) }
    }

    // MARK: A take

    /// The red button and its key.
    func toggle() { if busy { stop(keep: true) } else { record() } }

    /// `again`: the take that is made once more, in its own place. It goes when the new one comes.
    func record(again: Last? = nil) {
        guard phase == .ready, let s, s.p.duration > 0.3, s.export?.running != true else { return }
        Listen.shared.stop()
        s.stage.pause()
        line = s.timeline
        old = again?.id
        let part = again.map { $0.from...max($0.from + 0.3, $0.to) } ?? s.part, end = min(part?.upperBound ?? .infinity, s.p.duration)
        // from the playhead, or a marked part from its start to its end. At the very end there is nothing left: from the start.
        let begin = part?.lowerBound ?? (s.stage.time > s.stage.lastFrame - 0.3 ? 0 : s.stage.time)
        s.stage.seek(begin)
        (from, to, levels, anchor) = (begin, end, [], nil)
        lane = s.p.freeSoundLane(begin...min(end, begin + 0.5))
        phase = counts ? .counting(3) : .counting(0)
        // (the one that is being replaced isn't heard meanwhile)
        if let old { s.preview(still: true) { q in for k in q.audio.indices where q.audio[k].id == old { q.audio[k].disabled = true } } }
        going = Task {
            if counts {
                for n in [3, 2, 1] {
                    phase = .counting(n)
                    try? await Task.sleep(for: .seconds(1))
                    if Task.isCancelled { return }
                }
            }
            // (somebody may have moved the playhead during the countdown: it starts where they see it, a part at its start)
            if part == nil { from = min(s.stage.time, max(0, end - 0.3)) }
            s.stage.seek(from)
            await s.stage.settled()
            guard !Task.isCancelled, busy, let input else { return }
            // (written from a moment before the picture moves, that moment is skipped later)
            input.arm()
            hush(mutes)
            phase = .recording
            s.stage.play()
            guard s.stage.playing else { return stop(keep: false) }
            run()
        }
    }

    /// Looks thirty times a second at where the video is.
    private func run() {
        clock?.invalidate()
        let began = CACurrentMediaTime()
        var n = 0
        let t = Timer(timeInterval: 1 / 30, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self, self.phase == .recording, let s = self.s else { return }
                // the player's clock against the Mac's, once it really moves (the first pictures can take a moment)
                if CACurrentMediaTime() - began < 1.5 || self.anchor == nil, let a = VoiceoverTiming.anchor(s.stage.player.currentItem) { self.anchor = a }
                n += 1
                if n % 6 == 0 { self.lane = s.p.freeSoundLane(self.from...max(self.from + 0.3, min(self.to, s.stage.now))) }
                if !s.stage.playing || s.stage.now >= self.to || s.timeline != self.line { self.stop(keep: true) }
            }
        }
        RunLoop.main.add(t, forMode: .common)
        clock = t
    }

    private func hush(_ on: Bool) { s?.stage.deck.forEach { $0.player.isMuted = on } }

    /// The end of the countdown or of the take. `keep`: it goes on the timeline.
    func stop(keep: Bool) {
        guard busy, let s else { return }
        let was = phase, a = anchor ?? VoiceoverTiming.anchor(s.stage.player.currentItem)
        phase = .ready
        going?.cancel()
        clock?.invalidate()
        (going, clock) = (nil, nil)
        // (closed before the player stops: what is heard after it isn't in the take)
        var take: VoiceInput.Take?
        var why: String?
        if was == .recording, keep {
            do { take = try input?.finish() } catch { why = L("The recording can't be written to the disk.", "Nahrávku nejde zapsat na disk.") }
        } else { input?.cancel() }
        if s.stage.playing { s.stage.pause() }
        hush(false)
        let again = old
        old = nil
        // (a change shows by itself, without one the replaced take is heard again)
        defer { if again != nil { s.dropPreview() } }
        guard was == .recording, keep else { if s.timeline == line { s.stage.seek(from) }; return }
        if let why { return Desk.shared.say(why, bad: true) }
        guard let take else { return Desk.shared.say(L("Nothing came from the microphone, so there is no recording.", "Z mikrofonu nic nepřišlo, nahrávka není."), bad: true) }
        func forget(_ w: String) { try? FileManager.default.removeItem(at: take.url); Desk.shared.say(w, bad: true) }
        guard let a else { return forget(L("The video wasn't playing, so I don't know where the recording belongs. Try it once more.", "Video se nerozběhlo, takže nevím, kam nahrávka patří. Zkus to ještě jednou.")) }
        let first = VoiceoverTiming.timeline(atHost: take.firstHeard, anchorItem: a.item, anchorClock: a.clock, rate: a.rate)
        guard let spot = VoiceoverTiming.place(firstTimeline: first, from: from, takeLength: take.duration, projectDuration: to) else {
            return forget(L("That was too short for a recording.", "Na nahrávku to bylo moc krátké."))
        }
        let names = Set((s.doc.project.holding(line ?? s.timeline) ?? s.p).audio.filter { $0.id != again }.map(\.name)), n = (1...).first { !names.contains(String(format: loc("Voice %lld"), $0)) } ?? 1
        var x = AudioItem(file: take.url.lastPathComponent, name: String(format: loc("Voice %lld"), n), sourceDuration: take.duration, start: spot.start, duration: spot.duration)
        x.inPoint = spot.inPoint
        x.said = .voice
        Files.note(x.file, name: x.name)
        let new = x
        guard Session.$home.withValue(line == s.timeline ? nil : line, operation: { s.change(Tool.voice.name) { q in if let again { q.audio.removeAll { $0.id == again } }; q.bringSounds([new]) } }) else { return }
        made = Last(id: new.id, name: new.name, from: new.start, to: new.end, quiet: take.peak < 0.02)
    }

    /// The last take goes, one step back returns it.
    func discard() {
        guard let l = last, let s, !busy else { return }
        s.change(L("Discard the recording", "Zahodit nahrávku")) { $0.audio.removeAll { $0.id == l.id } }
        s.stage.pause()
        s.stage.seek(l.from)
    }
    /// The same place once more.
    func retry() {
        guard phase == .ready, let l = last else { return }
        record(again: l)
    }
    func hearLast() { if let l = last, let s, !busy { s.stage.play(from: l.from, to: l.to) } }

    /// Keys while it counts or records: Esc, space, Enter and its own key end it. The others wait: faster playing or a jump
    /// would put the voice elsewhere than the picture it belongs to.
    func press(_ e: NSEvent) -> Bool {
        guard busy, !e.modifierFlags.contains(.command) else { return false }
        let mine = Command.tool(.voice).strokes
        if [53, 49, 36, 76].contains(e.keyCode) || Stroke.of(e).contains(where: { mine.contains($0) }) { if !e.isARepeat { stop(keep: true) } }
        return true
    }
}

// MARK: - Its place on the right

struct VoicePart: View {
    let s: Session
    private let v = Voice.shared

    var body: some View {
        Fold(tool: .voice, fixed: true) {
            Group {
                switch v.phase {
                case .denied:
                    said(L("Bombocut isn't allowed to use the microphone.", "Bombocut nesmí použít mikrofon."), L("Switch it on in System Settings, Privacy & Security, Microphone. Then come back here.", "Zapni ho v Nastavení systému, Soukromí a zabezpečení, Mikrofon. Pak se vrať sem."))
                    Button(L("Open System Settings", "Otevřít Nastavení systému")) { v.openSettings() }.buttonStyle(Main())
                case .noMic:
                    said(L("There is no microphone.", "Není tu žádný mikrofon."), L("Connect one, or headphones that have it, and it shows up here by itself.", "Připoj ho, nebo sluchátka s mikrofonem, a objeví se tu samo."))
                case .broken:
                    said(L("The microphone doesn't answer.", "Mikrofon neodpovídá."), L("Unplug it and plug it in again, or pick another one.", "Odpoj ho a znovu připoj, nebo vyber jiný."))
                    if v.mics.count > 1 { mics }
                    Button(L("Try again", "Zkusit znovu")) { v.again() }.buttonStyle(Plain())
                case .closed, .asking:
                    if v.mics.isEmpty { said(L("Waiting for the microphone…", "Čekám na mikrofon…"), L("The Mac asks once whether Bombocut may use it.", "Mac se jednou zeptá, jestli ho Bombocut smí použít.")) } else { ready }
                default: ready
                }
            }
        }
        .onAppear { v.open(s) }
        .onDisappear { v.close() }
    }

    private func said(_ a: String, _ b: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(a).font(.system(size: 12.5, weight: .medium)).foregroundStyle(Ink.text)
            Text(b).font(.small).foregroundStyle(Ink.soft)
        }.fixedSize(horizontal: false, vertical: true).padding(.bottom, 4)
    }

    private var mics: some View {
        // (names of microphones are long, the menu has the whole width)
        VStack(alignment: .leading, spacing: 4) {
            Text(L("Microphone", "Mikrofon")).font(.system(size: 12.5)).foregroundStyle(Ink.soft)
            Menu { ForEach(v.mics) { m in Button(m.name) { v.pick(m.id) } } } label: { Pull(text: v.mics.first { $0.id == v.mic }?.name ?? "") }.menuStyle(.button).buttonStyle(Plain()).disabled(v.busy)
                .accessibilityLabel(L("Microphone", "Mikrofon"))
        }
    }

    @ViewBuilder private var ready: some View {
        mics
        if v.mics.first(where: { $0.id == v.mic })?.wireless == true { Text(L("Over Bluetooth the voice and the video sound worse. A microphone with a cable is better.", "Přes Bluetooth zní hlas i video hůř. Lepší je mikrofon s kabelem.")).font(.small).foregroundStyle(Ink.soft).fixedSize(horizontal: false, vertical: true) }
        Meter()
        RecordButton(s: s).padding(.vertical, 6)
        SwitchRow(title: loc("Countdown"), on: v.counts) { v.counts = $0 }
        SwitchRow(title: L("Mute the video meanwhile", "Ztlumit přitom video"), on: v.mutes, note: v.mutes ? nil : L("Only with headphones, or it records itself too.", "Jen se sluchátky, jinak se nahraje taky.")) { v.mutes = $0 }
        if let l = v.last, !v.busy { LastTake(l: l) }
    }
}

/// How loud the microphone is.
private struct Meter: View {
    private let v = Voice.shared
    var body: some View {
        let l = Double(v.level)
        VStack(alignment: .leading, spacing: 4) {
            GeometryReader { g in
                let w = Double(g.size.width)
                ZStack(alignment: .leading) {
                    Capsule().fill(Ink.control)
                    // (green where a voice should be, then too much)
                    LinearGradient(stops: [.init(color: Ink.pick, location: 0), .init(color: Ink.pick, location: 0.82), .init(color: Ink.warn, location: 0.9), .init(color: Ink.red, location: 1)], startPoint: .leading, endPoint: .trailing)
                        .mask(alignment: .leading) { Capsule().frame(width: max(0, w * l)) }
                }
            }.frame(height: 8)
            Text(v.over ? L("Too loud, move away a little.", "Moc nahlas, kousek se vzdal.") : v.dead ? L("Nothing comes from it. Isn't it switched off?", "Nic z něj nejde. Není vypnutý?") : " ").font(.small).foregroundStyle(v.over || v.dead ? Ink.warn : Ink.soft)
        }.padding(.top, 4).accessibilityElement().accessibilityLabel(L("Loudness of the microphone", "Hlasitost mikrofonu")).accessibilityValue("\(Int(l * 100)) %")
    }
}

private struct RecordButton: View {
    let s: Session
    private let v = Voice.shared
    @State private var over = false
    var body: some View {
        let busy = v.busy, key = Command.tool(.voice).strokes.first?.name ?? ""
        VStack(alignment: .leading, spacing: 6) {
            Button { v.toggle() } label: {
                HStack(spacing: 9) {
                    if busy { RoundedRectangle(cornerRadius: 3).fill(.white).frame(width: 12, height: 12) } else { Circle().fill(.white).frame(width: 12, height: 12) }
                    Text(busy ? v.phase == .recording ? L("Stop", "Zastavit") : L("Cancel", "Zrušit") : L("Record", "Nahrávat")).font(.system(size: 14, weight: .semibold)).foregroundStyle(.white)
                }.frame(maxWidth: .infinity).frame(height: 38).background(RoundedRectangle(cornerRadius: 9).fill(Color(red: 0.84, green: 0.16, blue: 0.15).opacity(v.phase == .ready || busy ? 1 : 0.4))).brightness(over ? 0.06 : 0).contentShape(Rectangle())
            }.buttonStyle(.plain).disabled(v.phase != .ready && !busy).onHover { over = $0 }.help(Tool.voice.name + (key.isEmpty ? "" : "  " + key))
            Text(note(key)).font(.small).foregroundStyle(Ink.soft).fixedSize(horizontal: false, vertical: true)
        }
    }
    private func note(_ key: String) -> String {
        if v.phase == .recording { return L("Space or Esc ends it. The recording stays on the timeline.", "Skončí to mezerníkem nebo Esc. Nahrávka zůstane na timeline.") }
        if v.busy { return loc("Get ready…") }
        let keys = key.isEmpty ? "" : L(" The key \(key) starts and ends it.", " Začne a skončí i klávesou \(key).")
        if let r = s.part { return L("The marked part plays, \(r.long.length), and you speak over it.", "Přehraje se označený úsek, \(r.long.length), a ty k němu mluvíš.") + keys }
        return L("The video plays from the playhead and you speak over it.", "Video se přehraje od playheadu a ty k němu mluvíš.") + keys
    }
}

private struct LastTake: View {
    let l: Voice.Last
    private let v = Voice.shared
    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            HStack(spacing: 7) {
                Image(systemName: "checkmark.circle.fill").font(.system(size: 13)).foregroundStyle(Ink.pick)
                Text(l.name).font(.system(size: 12.5, weight: .medium)).lineLimit(1)
                Spacer(minLength: 4)
                Text((l.to - l.from).secs).font(.system(size: 12).monospacedDigit()).foregroundStyle(Ink.soft)
            }
            if l.quiet { Text(L("Almost nothing is heard in it. Check the microphone.", "Skoro nic v ní není slyšet. Zkontroluj mikrofon.")).font(.small).foregroundStyle(Ink.warn).fixedSize(horizontal: false, vertical: true) }
            HStack(spacing: 6) {
                Button { v.hearLast() } label: { Image(systemName: "play.fill") }.buttonStyle(Plain()).help(L("Play it with the video", "Pustit s videem")).accessibilityLabel(L("Play the recording", "Pustit nahrávku"))
                Button(L("Once more", "Znovu")) { v.retry() }.buttonStyle(Plain()).help(L("Records the same place again, the new one replaces this one", "Nahraje znovu to samé místo, nová nahrávka tuhle nahradí"))
                Button(L("Discard", "Zahodit")) { v.discard() }.buttonStyle(Plain()).help(L("One step back returns it", "Krok zpět ji vrátí"))
            }
        }
        .padding(10).background(RoundedRectangle(cornerRadius: 8).fill(Ink.control.opacity(0.6))).overlay(RoundedRectangle(cornerRadius: 8).stroke(Ink.line)).padding(.top, 6)
    }
}

// MARK: - Over the picture

/// 3, 2, 1, and then a red sign with how long it is.
struct VoiceSign: View {
    let s: Session
    private let v = Voice.shared
    var body: some View {
        switch v.phase {
        case .counting(let n) where n > 0:
            Text("\(n)").font(.system(size: 110, weight: .heavy, design: .rounded)).foregroundStyle(.white).shadow(color: .black.opacity(0.55), radius: 14)
                .contentTransition(.numericText(countsDown: true)).animation(.spring(duration: 0.3), value: n).padding(.horizontal, 20).onTop("voice").allowsHitTesting(false)
        case .recording:
            VStack {
                HStack(spacing: 8) {
                    Circle().fill(Color(red: 1, green: 0.23, blue: 0.2)).frame(width: 9, height: 9)
                    Text("REC").font(.system(size: 13, weight: .heavy))
                    Text(max(0, s.stage.time - v.from).clock).font(.system(size: 13, weight: .semibold).monospacedDigit())
                }.foregroundStyle(.white).padding(.horizontal, 13).padding(.vertical, 7).background(Capsule().fill(.black.opacity(0.75))).onTop("voice").padding(.top, 26)
                Spacer()
            }.allowsHitTesting(false)
        default: EmptyView()
        }
    }
}

// MARK: - On the timeline

/// The take as it grows, where it will lie.
final class VoiceBand: CALayer {
    private let wave = CAShapeLayer(), sign = CATextLayer()
    override init() {
        super.init()
        for l in [self, wave, sign] as [CALayer] { l.actions = Box.still }
        cornerRadius = 5
        masksToBounds = true
        zPosition = 5
        isHidden = true
        wave.fillColor = NSColor.black.withAlphaComponent(0.42).cgColor
        sign.fontSize = 11
        sign.font = NSFont.systemFont(ofSize: 11, weight: .bold)
        sign.foregroundColor = NSColor.white.cgColor
        sign.string = "REC"
        addSublayer(wave)
        addSublayer(sign)
    }
    override init(layer: Any) { super.init(layer: layer) }
    required init?(coder: NSCoder) { fatalError() }

    /// `x`: where a time is, `room`: the sound tracks, `row`: a track that is there already, `end`: under the last of them.
    @MainActor func show(_ now: Double, _ scale: CGFloat, x: (Double) -> CGFloat, room: CGRect, row: (Int) -> CGRect?, end: CGFloat) {
        let v = Voice.shared, on = v.phase == .recording
        if isHidden == on { isHidden = !on }
        guard on else { return }
        let a = x(v.from), b = max(a + 3, x(now)), high: CGFloat = 34
        var f = row(v.lane) ?? CGRect(x: 0, y: end + 3, width: 0, height: high)
        // (no room for another track: over the lowest one, it has to be seen)
        f.size.height = max(16, min(f.height, room.height))
        f.origin.y = max(room.minY, min(f.minY, room.maxY - f.height))
        frame = CGRect(x: a, y: f.minY, width: b - a, height: f.height)
        backgroundColor = NSColor(srgbRed: 0.84, green: 0.16, blue: 0.15, alpha: 1).cgColor
        sign.contentsScale = scale
        sign.isHidden = b - a < 34
        sign.frame = CGRect(x: 6, y: 3, width: 40, height: 14)
        let all = v.levels, p = CGMutablePath(), w = b - a, n = Int(w / 3)
        if !all.isEmpty, n > 0 {
            for k in 0..<n {
                let i = k * all.count / n, j = max(i + 1, (k + 1) * all.count / n), top = all[i..<min(j, all.count)].max() ?? 0, h = max(1, CGFloat(top) * f.height * 0.75)
                p.addRect(CGRect(x: CGFloat(k) * 3, y: f.height - h, width: 2, height: h))
            }
        }
        wave.path = p
    }
}

#if DEBUG
/// A made up sound instead of the microphone, for walks through the app: nobody's room is ever recorded in a test. It
/// beeps on every whole second of the timeline, so the take shows whether it lies where it belongs.
final class VoiceMadeUp: VoiceSource, @unchecked Sendable {
    /// "tone", "denied" or "none". A walk never opens a real microphone.
    static let mode: String? = ProcessInfo.processInfo.environment["BOMBOCUT_VOICE"] ?? (SelfDrive.on ? "tone" : nil)
    static let mics = [Microphone.Known(id: "a", name: "Studio Microphone USB"), Microphone.Known(id: "b", name: "Headphones")]
    var heard: ((AVAudioPCMBuffer, Double) -> Void)?
    var lost: (() -> Void)?
    private let player: @MainActor () -> AVPlayerItem?
    private var timer: DispatchSourceTimer?, item: AVPlayerItem?
    init(_ player: @escaping @MainActor () -> AVPlayerItem?) { self.player = player }

    func start() throws {
        let q = DispatchQueue(label: "bombocut.beep"), t = DispatchSource.makeTimerSource(queue: q), f = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: 48_000, channels: 1, interleaved: false)!
        var sent = CMClockGetTime(CMClockGetHostTimeClock()).seconds
        t.schedule(deadline: .now(), repeating: .milliseconds(10))
        t.setEventHandler { [weak self] in
            guard let self else { return }
            DispatchQueue.main.async { MainActor.assumeIsolated { self.item = self.player() } }
            let a = VoiceoverTiming.anchor(self.item)
            while sent + 1024 / 48_000 < CMClockGetTime(CMClockGetHostTimeClock()).seconds {
                let b = AVAudioPCMBuffer(pcmFormat: f, frameCapacity: 1024)!
                b.frameLength = 1024
                for i in 0..<1024 {
                    let host = sent + Double(i) / 48_000, at = a.map { VoiceoverTiming.timeline(atHost: host, anchorItem: $0.item, anchorClock: $0.clock, rate: $0.rate) }
                    let beep = at.map { $0 >= 0 && $0 - $0.rounded(.down) < 0.1 } ?? false
                    b.floatChannelData![0][i] = Float(sin(host * 2 * .pi * 880)) * (beep ? 0.5 : 0.02)
                }
                self.heard?(b, sent)
                sent += 1024 / 48_000
            }
        }
        t.resume()
        timer = t
    }
    func stop() { timer?.cancel(); timer = nil }
}
#endif
