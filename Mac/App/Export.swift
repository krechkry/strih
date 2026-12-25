import AppKit
import AVFoundation
import SwiftUI
import UniformTypeIdentifiers
@testable import Bombocut

/// One export: what is picked, how far it is, what came out.
@MainActor @Observable
final class ExportJob {
    enum Kind: String, CaseIterable { case social, best, small, own }
    /// What an export begins with: how it was made the last time. A small preview or own settings are for once.
    static func usual(_ saved: String?) -> Kind { saved == Kind.best.rawValue ? .best : .social }
    var kind = usual(UserDefaults.standard.string(forKey: "macExport")) 
    var name: String
    var folder = Where.folder
    var captions = true
    var srt = UserDefaults.standard.bool(forKey: "macExportSRT")
    var part = false
    /// Every timeline of the project, each into a file of its own.
    var all = false { didSet { if all != oldValue, let s = Desk.shared.session, name == Self.name(s, all: oldValue) { name = Self.name(s, all: all) } } }
    // its own settings (0: as the timeline has it), and the kind they began from
    var side = 0
    var fps = 0.0
    var from = Kind.social
    var hevc = false
    var mbps = 0.0
    /// Own size to the pixel, when `side` says so (`Own.pixels`).
    var wide = 1920
    var high = 1080
    /// 10-bit HEVC in HLG, like the iPhone films. Remembered, as on the iPhone.
    var hdr = UserDefaults.standard.bool(forKey: "macExportHDR") { didSet { UserDefaults.standard.set(hdr, forKey: "macExportHDR") } }
    /// What the video would go without (damaged files), said before it is made.
    private(set) var missing: [String] = []
    /// The clips and sounds are being looked through.
    private(set) var checking = false
    /// What went into the video another way than it should (said when it is done).
    private(set) var remarks: [String] = []

    /// The footage of the timeline that is seen, and of all of them.
    private(set) var facts: Facts = (1080, 30)
    private(set) var each: [UUID: Facts] = [:]
    private(set) var running = false
    private(set) var done = 0.0
    private(set) var left: Double?
    private(set) var files: [URL] = []
    /// How long the marked part is, when only that was made.
    private(set) var partMade: Double?
    private(set) var problem: String?
    /// Which of more videos is being made: "2 of 3, Short".
    private(set) var which: String?
    /// What it waits for, or that it tries once more.
    private(set) var note: String?
    private(set) var stopping = false
    private(set) var picture: CGImage?
    @ObservationIgnored private var work: Task<Void, Never>?
    @ObservationIgnored private var began = Date()

    init(_ name: String) { self.name = name }
    /// What the file is called: like the project, and like the timeline when there are more.
    static func name(_ s: Session, all: Bool) -> String { s.tabs.count > 1 && !all ? "\(s.p.name) \(s.doc.project.timelineName)" : s.p.name }
    /// Timelines with something in them, in their order.
    static func videos(_ s: Session) -> [(tab: TimelineTab, video: Project)] {
        var out: [(tab: TimelineTab, video: Project)] = []
        for t in s.tabs {
            guard let v = s.doc.project.holding(t.id)?.alone, v.duration > 0.1 else { continue }
            if v.footage.contains(where: { !$0.clip.isOff }) || v.overlays.contains(where: { !$0.isOff }) { out.append((t, v)) }
        }
        return out
    }

    func ready(_ s: Session) {
        part = s.part != nil
        Task {
            facts = await Delivery.footage(of: s.p)
            for t in s.tabs { if let v = s.doc.project.holding(t.id) { each[t.id] = await Delivery.footage(of: v) } }
            picture = await s.stage.picture(side: 1200)
        }
    }
    /// The same picture with or without captions.
    func look(_ s: Session) { Task { picture = await s.stage.picture(side: 1200) } }

    /// What a timeline is made in: what was picked for it goes first, then its footage. The bar at the top says the same.
    static func size(_ v: Project, _ k: Kind, _ f: Facts) -> Facts {
        let side: Int = switch k { case .small: 720; case .best: v.videoSize?.side ?? VideoSize.most(f.short); default: v.videoSize?.side ?? 1080 }
        return (side, v.videoSize?.fps ?? f.fps)
    }
    func settings(_ v: Project, _ k: Kind? = nil, facts: Facts? = nil) -> ExportSettings {
        let k = k ?? kind
        var z = Self.size(v, k == .own ? from : k, facts ?? self.facts)
        if k == .own, side > 0 { z.short = side }
        if k == .own, fps > 0 { z.fps = fps }
        let size = k == .own && side == Own.pixels ? CGSize(width: Canvas.even(Double(wide)), height: Canvas.even(Double(high))) : v.canvas.size(shortSide: z.short)
        // (HDR is always HEVC, and H.264 ends at 4096 points)
        let h265: Bool = hdr || max(size.width, size.height) > 4096 || (k == .own ? hevc : k == .best && z.short > 1080)
        var x = ExportSettings(width: Int(size.width), height: Int(size.height), fps: z.fps, hevc: h265)
        let times: Double = k == .small ? 1 : k == .best ? 3 : 2
        x.bitrateMbps = k == .own && mbps > 0 ? mbps : Exporter.autoBitrate(width: x.width, height: x.height, fps: z.fps, hevc: h265) * times
        return x
    }
    /// Own settings begin with what was picked.
    func takeOver(_ v: Project) {
        guard kind != .own else { return }
        let x = settings(v)
        (wide, high) = (x.width, x.height)
        (from, side, fps, hevc) = (kind, 0, 0, x.hevc)
        kind = .own
    }
    func length(_ s: Session) -> Double { all ? Self.videos(s).reduce(0) { $0 + $1.video.duration } : part ? s.part?.long ?? s.p.duration : s.p.duration }
    func bytes(_ s: Session, _ k: Kind? = nil) -> Double {
        func one(_ v: Project, _ f: Facts?, _ long: Double) -> Double { (settings(v, k, facts: f).bitrateMbps * 1_000_000 + 192_000) * long / 8 }
        return all ? Self.videos(s).reduce(0) { $0 + one($1.video, each[$1.tab.id], $1.video.duration) } : one(s.p, nil, length(s))
    }


    /// Damaged files first: what the video would go without is said before it is made, not after.
    func start(_ s: Session) {
        guard !running, !checking else { return }
        guard missing.isEmpty else { missing = []; make(s, anyway: true); return }
        (checking, problem) = (true, nil)
        let list = all ? Self.videos(s).map(\.video) : [s.p]
        work = Task {
            var out: [String] = []
            for v in list {
                _ = await DamagedMedia.beforeExport(v)
                for m in DamagedMedia.missing(in: v) where !out.contains(m) { out.append(m) }
            }
            (checking, work) = (false, nil)
            // (the card was closed meanwhile)
            guard !Task.isCancelled, s.export === self else { return }
            if out.isEmpty { make(s) } else { missing = out }
        }
    }
    private func make(_ s: Session, anyway: Bool = false) {
        if kind == .social || kind == .best { UserDefaults.standard.set(kind.rawValue, forKey: "macExport") }
        let range = part && !all ? s.part.map { ExportRange(start: $0.lowerBound, end: $0.upperBound) } : nil
        let clean = name.components(separatedBy: CharacterSet(charactersIn: "/:")).joined(separator: "-").trimmingCharacters(in: .whitespacesAndNewlines), name = clean.isEmpty ? s.p.name : clean
        let list: [(name: String, tab: String, video: Project)] = all ? Self.videos(s).map { ("\(name) \($0.tab.name)", $0.tab.name, $0.video) } : [(name, "", s.p)]
        (running, problem, note, done, left, files, remarks) = (true, nil, nil, 0, nil, [], [])
        partMade = range?.length
        s.stage.hold()
        // the Mac stays awake until it is done
        let awake = ProcessInfo.processInfo.beginActivity(options: [.userInitiated, .idleSystemSleepDisabled], reason: "Export")
        work = Task {
            defer { ProcessInfo.processInfo.endActivity(awake); s.stage.release(); (running, stopping, note, which, work) = (false, false, nil, nil, nil) }
            let total = list.reduce(0) { $0 + $1.video.duration }
            var before = 0.0, wrong: [String] = []
            for (k, x) in list.enumerated() {
                if list.count > 1 { which = L("\(k + 1) of \(list.count): \(x.tab)", "\(k + 1) z \(list.count): \(x.tab)") }
                do { files += try await make(x.name, x.video, s, range, anyway: anyway, from: before / max(total, 0.01), share: x.video.duration / max(total, 0.01)) } catch {
                    if Task.isCancelled { return }
                    // (one that can't be made doesn't stop the others)
                    wrong.append((list.count > 1 ? x.tab + ": " : "") + inWords(error))
                }
                if Task.isCancelled { return }
                before += x.video.duration
            }
            problem = wrong.isEmpty ? nil : wrong.joined(separator: "\n")
            guard !files.isEmpty else { return }
            done = 1
            if !NSApp.isActive { NSApp.requestUserAttention(.informationalRequest) }
        }
    }
    /// One video, with its captions as a file when they are wanted. `from`, `share`: its part of all that is being made.
    private func make(_ name: String, _ video: Project, _ s: Session, _ range: ExportRange?, anyway: Bool, from: Double, share: Double) async throws -> [URL] {
        var q = await Session.leveled(video, spoken: s.doc.spoken)
        let bad = await Reading.check(q).filter { !anyway || $0.value != .broken }
        if !bad.isEmpty { Grants.shared.look(); throw EditError(Grants.words(bad)) }
        let track = all ? q.captions : s.captions
        if !captions { for k in q.captionTracks.indices { q.captionTracks[k].disabled = true } } else if !all, track?.disabled == true, let k = q.captionTracks.firstIndex(where: { $0 == track }) { q.captionTracks[k].disabled = nil }
        // (known before an hour of work, not after it)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        guard FileManager.default.isWritableFile(atPath: folder.path) else {
            throw EditError(L("Nothing can be saved in the folder \(folder.lastPathComponent). Pick another one.", "Do složky \(folder.lastPathComponent) se nedá ukládat. Vyber jinou."))
        }
        let project = q, footage = all ? await Delivery.footage(of: q) : facts, set = settings(q, facts: footage)
        (note, left, done) = (nil, nil, from)
        let url: URL = try await Drawing.alone(.init(video: name), waits: { note = $0 }) {
            began = Date()
            return try await Delivery.film(project, set, hdr: hdr, range: range, stuck: { (done, left, note, began) = (from, nil, Delivery.again, Date()) }) { f in
                Task { @MainActor in
                    self.done = max(self.done, from + share * f)
                    let t = Date().timeIntervalSince(self.began)
                    if f > 0.04, t > 3 { self.left = t / (share * f) * (1 - from - share * f) }
                }
            }
        }
        // (stopped just as it was done)
        if Task.isCancelled { try? FileManager.default.removeItem(at: url); return [] }
        for m in DamagedMedia.missing(in: project) { remark(L("Left out because the file is damaged: \(m).", "Chybí ve videu, soubor je poškozený: \(m).")) }
        if await SpeechCleanup.shared.leftOut(in: project) { remark(L("Some of the sound couldn't be cleaned or changed by its effects, it is in the video as it was recorded.", "Některý zvuk se nepodařilo vyčistit nebo upravit efekty, ve videu je tak, jak se nahrál.")) }
        var folder = folder, out = Delivery.free(name, "mp4", in: folder)
        do { try await Self.move(url, out) } catch {
            // the disk went away or is full: the finished video isn't lost
            let home = Where.movies
            guard folder != home, (try? FileManager.default.createDirectory(at: home, withIntermediateDirectories: true)) != nil else { throw error }
            remark(L("It couldn't be saved in \(folder.lastPathComponent), so it is in \(home.lastPathComponent).", "Do složky \(folder.lastPathComponent) se video uložit nedalo, je ve složce \(home.lastPathComponent)."))
            (folder, out) = (home, Delivery.free(name, "mp4", in: home))
            try await Self.move(url, out)
            self.folder = home
        }
        guard srt, let track, !track.cues.isEmpty else { return [out] }
        let text = range.map { r in CaptionExport.srt(track.cut(r), duration: r.length) } ?? CaptionExport.srt(track, duration: project.duration)
        let to = out.deletingPathExtension().appendingPathExtension("srt"), free = FileManager.default.fileExists(atPath: to.path) ? Delivery.free(name, "srt", in: folder) : to
        try Data(text.utf8).write(to: free, options: .atomic)
        return [out, free]
    }
    /// (to another disk it is a copy, the window goes on meanwhile)
    private nonisolated static func move(_ a: URL, _ b: URL) async throws {
        try await Task.detached(priority: .userInitiated) {
            do { try FileManager.default.moveItem(at: a, to: b) } catch { try? FileManager.default.removeItem(at: b); throw error }
        }.value
    }
    private func remark(_ s: String) { if !remarks.contains(s) { remarks.append(s) } }
    /// Never waits, not even for an encoder that hangs.
    func stop() { stopping = true; work?.cancel() }
}

extension Captions {
    /// The lines of a part of the video, counted from its start.
    func cut(_ r: ExportRange) -> Captions {
        var c = self
        c.cues = cues.filter { $0.end > r.start + 0.05 && $0.start < r.end - 0.05 }.map { q in
            var n = q
            n.start = max(0, q.start - r.start)
            n.end = min(r.length, q.end - r.start)
            for k in n.words.indices { n.words[k].start = max(0, n.words[k].start - r.start); n.words[k].end = max(0, n.words[k].end - r.start) }
            return n
        }
        return c
    }
}

/// Where finished videos go: Movies, or the folder the person picked last.
enum Where {
    private static let key = "macExportFolder"
    nonisolated(unsafe) private static var open: URL?
    static var folder: URL {
        if let open { return open }
        if let d = UserDefaults.standard.data(forKey: key) {
            var stale = false
            if let u = try? URL(resolvingBookmarkData: d, options: [.withSecurityScope, .withoutUI, .withoutMounting], bookmarkDataIsStale: &stale), u.startAccessingSecurityScopedResource(), FileManager.default.fileExists(atPath: u.path) { open = u; return u }
        }
        return movies
    }
    static var movies: URL { SelfDrive.on ? Folders.support.appendingPathComponent("Movies", isDirectory: true) : FileManager.default.urls(for: .moviesDirectory, in: .userDomainMask)[0].resolvingSymlinksInPath() }
    @MainActor static func choose() -> URL? {
        let o = NSOpenPanel()
        (o.canChooseFiles, o.canChooseDirectories, o.canCreateDirectories) = (false, true, true)
        o.directoryURL = folder
        o.prompt = L("Save here", "Ukládat sem")
        guard o.runModal() == .OK, let u = o.url else { return nil }
        if let b = try? u.bookmarkData(options: .withSecurityScope) { UserDefaults.standard.set(b, forKey: key) }
        open = u
        return u
    }
}

struct ExportCard: View {
    let s: Session
    @Bindable var e: ExportJob
    @State private var more = false
    private var box: CGSize {
        let a = s.p.canvas.aspect
        return a < 1 ? CGSize(width: 470 * a, height: 470) : CGSize(width: 440, height: 440 / a)
    }
    var body: some View {
        Card(width: box.width + 28 * 3 + 400, close: e.running ? nil : { s.export = nil }) {
            HStack(alignment: .top, spacing: 28) {
                ZStack {
                    Color.black
                    if let i = e.picture { Image(decorative: i, scale: 2).resizable().aspectRatio(contentMode: .fit) }
                    if !e.running, let u = e.files.first {
                        Button { NSWorkspace.shared.open(u) } label: { Image(systemName: "play.fill").font(.system(size: 26)).foregroundStyle(.white).frame(width: 68, height: 68).background(Circle().fill(.black.opacity(0.55))) }.buttonStyle(.plain).accessibilityLabel(L("Play the finished video", "Pustit hotové video"))
                    }
                }.frame(width: box.width, height: box.height).clipShape(RoundedRectangle(cornerRadius: 10))
                    .onDrag { e.files.first.flatMap { NSItemProvider(contentsOf: $0) } ?? NSItemProvider() }
                VStack(alignment: .leading, spacing: 0) {
                    if e.running { going } else if !e.files.isEmpty { finished } else { choose }
                }.frame(width: 400).frame(minHeight: min(box.height, 440), alignment: .top)
            }.padding(28).fixedSize(horizontal: false, vertical: true)
        }
        .onAppear { e.ready(s) }
    }

    // MARK: Before

    private var choose: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(e.all ? L("Export the videos", "Uložit hotová videa") : L("Export the video", "Uložit hotové video")).font(.system(size: 20, weight: .bold)).padding(.bottom, s.tabs.count > 1 ? 12 : 16)
            if s.tabs.count > 1 {
                Choice(pick: $e.all, all: which, wide: true).padding(.bottom, 12)
            }
            VStack(spacing: 8) {
                row(.social, L("For social media", "Na sítě"), s.p.canvas.aspect > 1.02 ? L("YouTube, Facebook, the web", "YouTube, Facebook, web") : "Instagram, TikTok, YouTube")
                row(.best, L("Best quality", "Nejvyšší kvalita"), L("To keep, for TV or a big screen", "Do archivu, na televizi nebo plátno"))
                row(.small, L("Small preview", "Malý náhled"), L("Quick to send to someone", "Rychle poslat někomu na podívání"))
            }
            Button { withAnimation(.easeOut(duration: 0.12)) { more.toggle(); if more { e.takeOver(s.p) } else if e.kind == .own { e.kind = e.from } } } label: {
                HStack(spacing: 6) { Image(systemName: "chevron.right").font(.system(size: 9, weight: .bold)).rotationEffect(.degrees(open ? 90 : 0)); Text(L("My own settings", "Vlastní nastavení")) }.font(.system(size: 12.5)).foregroundStyle(Ink.soft).contentShape(Rectangle())
            }.buttonStyle(.plain).padding(.top, 12)
            if open { own.padding(.top, 8) }
            VStack(alignment: .leading, spacing: 9) {
                if hasCaptions {
                    Tick(title: L("Captions in the picture", "Titulky v obraze"), on: $e.captions)
                    Tick(title: L("Captions as a file too (SRT)", "Titulky i jako soubor (SRT)"), on: Binding { e.srt } set: { e.srt = $0; UserDefaults.standard.set($0, forKey: "macExportSRT") }, note: L("For YouTube and for another editor", "Pro YouTube nebo jinou střižnu"))
                }
                Tick(title: "HDR", on: $e.hdr, note: L("10-bit HEVC in HLG, like the iPhone films. HDR footage keeps its bright lights on HDR screens.", "10bitové HEVC v HLG, jako natáčí iPhone. HDR záběry si na HDR displejích nechají jasná světla."))
                if e.hdr, flattens { Text(L("Filters and LUTs are made for ordinary colors: on HDR footage they can flatten the brightest lights.", "Filtry a LUT jsou dělané pro běžné barvy: u HDR záběrů můžou srazit nejjasnější světla.")).font(.small).foregroundStyle(Ink.soft).fixedSize(horizontal: false, vertical: true).padding(.leading, 24) }
                if e.all { if s.part != nil { Text(L("Every timeline is made whole, the marked part doesn't count here.", "Každá timeline se uloží celá, označený úsek tady neplatí.")).font(.small).foregroundStyle(Ink.soft) } }
                else if let r = s.part { Tick(title: L("Only the marked part (\(r.long.length))", "Jen označený úsek (\(r.long.length))"), on: $e.part) }
            }.padding(.top, 18)
            VStack(spacing: 8) {
                line(L("Name", "Jméno")) { TextField("", text: $e.name).textFieldStyle(.plain).font(.body13).padding(.horizontal, 9).frame(height: 28).background(RoundedRectangle(cornerRadius: 7).fill(Ink.back)).overlay(RoundedRectangle(cornerRadius: 7).stroke(Ink.line)).accessibilityLabel(L("Name", "Jméno")) }
                line(L("Where", "Kam")) { Button { if let u = Where.choose() { e.folder = u } } label: { HStack { Image(systemName: "folder"); Text(FileManager.default.displayName(atPath: e.folder.path)).lineLimit(1).truncationMode(.middle); Spacer(minLength: 0); Text(L("Change…", "Změnit…")).foregroundStyle(Ink.soft) } }.buttonStyle(Plain()) }
                if e.all {
                    Text(filesNamed).font(.small).foregroundStyle(Ink.soft)
                        .fixedSize(horizontal: false, vertical: true).frame(maxWidth: .infinity, alignment: .leading).padding(.leading, 58)
                }
            }.padding(.top, 18)
            if !e.missing.isEmpty { MissingNote(e: e) }
            else if let p = e.problem { Label(p, systemImage: "exclamationmark.triangle.fill").font(.small).foregroundStyle(Ink.warn).padding(.top, 12).fixedSize(horizontal: false, vertical: true) }
            else if let free = Exporter.freeSpace(), Double(free) < e.bytes(s) * 1.3 + 300_000_000 { Label(L("There is little free space on the disk for this.", "Na disku je na to málo místa."), systemImage: "exclamationmark.triangle.fill").font(.small).foregroundStyle(Ink.warn).padding(.top, 12) }
            Spacer(minLength: 20)
            HStack {
                Button(L("Cancel", "Zrušit")) { s.export = nil }.buttonStyle(Plain(big: true))
                Spacer()
                Button(!e.missing.isEmpty ? L("Export anyway", "Přesto exportovat") : e.checking ? L("Checking clips and sound…", "Kontroluju záběry a zvuk…") : e.all ? L("Export all, \(e.length(s).length)", "Exportovat všechny, \(e.length(s).length)") : e.part && s.part != nil ? L("Export the marked part, \(e.length(s).length)", "Exportovat označený úsek, \(e.length(s).length)") : L("Export", "Exportovat")) { e.start(s) }.buttonStyle(Main(big: true)).keyboardShortcut(.defaultAction).disabled(e.checking)
            }
        }
    }
    private var open: Bool { more || e.kind == .own }
    private var flattens: Bool {
        let all = e.all ? ExportJob.videos(s).map(\.video) : [s.p]
        return all.contains { v in v.footage.contains { $0.clip.filter != nil && !$0.clip.isOff } || v.overlays.contains { $0.filter != nil && !$0.isOff } || v.stacks.contains { $0.filter != nil } }
    }
    private var which: [(Bool, String)] {
        let n = ExportJob.videos(s).count
        return [(false, L("This timeline", "Tahle timeline")), (true, L("All timelines (\(n))", "Všechny timeliny (\(n))"))]
    }
    private var hasCaptions: Bool {
        if s.captions?.cues.isEmpty == false { return true }
        return e.all && ExportJob.videos(s).contains { x in x.video.captionTracks.contains { !$0.cues.isEmpty } }
    }
    private var filesNamed: String {
        let first = ExportJob.videos(s).first?.tab.name ?? ""
        return L("Each file has the name of its timeline: \(e.name) \(first).mp4", "Každý soubor dostane i jméno timeliny: \(e.name) \(first).mp4")
    }
    private func row(_ k: ExportJob.Kind, _ title: String, _ note: String) -> some View {
        let on = e.kind == k, x = e.settings(s.p, k)
        return Button { e.kind = k; more = false } label: {
            HStack(spacing: 11) {
                Circle().stroke(on ? Ink.pick : Ink.faint, lineWidth: on ? 5 : 1.5).frame(width: on ? 12 : 15, height: on ? 12 : 15).frame(width: 17)
                VStack(alignment: .leading, spacing: 1) { Text(title).font(.system(size: 13.5, weight: .semibold)); Text(note).font(.small).foregroundStyle(Ink.soft) }
                Spacer(minLength: 6)
                VStack(alignment: .trailing, spacing: 1) { Text(verbatim: said(k, x)); Text((e.hdr ? "HEVC HDR" : x.hevc ? "HEVC" : "H.264") + ", ≈ " + Self.size(e.bytes(s, k))) }.font(.system(size: 11.5).monospacedDigit()).foregroundStyle(Ink.soft)
            }.padding(.horizontal, 12).frame(height: 54).background(RoundedRectangle(cornerRadius: 10).fill(on ? Ink.raised : Ink.control)).overlay(RoundedRectangle(cornerRadius: 10).stroke(on ? Ink.pick : Ink.line, lineWidth: on ? 1.5 : 1)).contentShape(Rectangle())
        }.buttonStyle(.plain).accessibilityElement(children: .ignore).accessibilityLabel(title).accessibilityAddTraits(on ? [.isButton, .isSelected] : .isButton)
    }
    /// "1920 × 1080, 25 fps". For all timelines what they have in common, each is made in its own.
    private func said(_ k: ExportJob.Kind, _ x: ExportSettings) -> String {
        guard e.all else { return "\(x.width) × \(x.height), \(Self.rate(x.fps)) fps" }
        let all: [Facts] = ExportJob.videos(s).map { ExportJob.size($0.video, k, e.each[$0.tab.id] ?? e.facts) }
        let sides: [Int] = all.map(\.short).sorted(), rates: [Double] = all.map(\.fps).sorted()
        guard let small = sides.first, let big = sides.last, let slow = rates.first, let fast = rates.last else { return "" }
        let size: String = small == big ? "\(big)p" : "\(small)-\(big)p", rate: String = slow == fast ? Self.rate(fast) : Self.rate(slow) + "-" + Self.rate(fast)
        return size + ", " + rate + " fps"
    }
    /// (the first one is what the timeline has, for all of them each its own)
    private var ownSides: [(Int, String)] {
        func said(_ n: Int) -> String {
            let z = s.p.canvas.size(shortSide: n)
            return e.all ? "\(n)p" : "\(Int(z.width)) × \(Int(z.height))"
        }
        let its: Facts = ExportJob.size(s.p, e.from, e.facts), auto = e.all ? "" : " (\(said(its.short)))"
        return [(0, L("As the timeline", "Jako timeline") + auto)] + Own.sides.map { ($0, said($0)) } + [(Own.pixels, L("Own…", "Vlastní…"))]
    }
    private var ownRates: [(Double, String)] {
        let its: Facts = ExportJob.size(s.p, e.from, e.facts), auto = e.all ? "" : " (\(Self.rate(its.fps)))"
        return [(0, L("As the timeline", "Jako timeline") + auto)] + Own.rates(with: e.fps).map { ($0, VideoSize.rate($0, czech: Tongue.czech)) }
    }
    private var own: some View {
        VStack(spacing: 4) {
            PickRow(title: L("Size", "Velikost"), value: e.side, all: ownSides) { e.side = $0 }
            if e.side == Own.pixels { OwnPixels(e: e, shape: s.p.canvas) }
            HStack(spacing: 8) {
                PickRow(title: L("Frames", "Snímků za s"), value: e.fps, all: ownRates) { e.fps = $0 }
                NumberBox(name: L("Own frames a second", "Vlastní počet snímků za s"), value: e.settings(s.p).fps, range: 1...240, digits: 3) { e.fps = $0 }
            }
            PickRow(title: L("Format", "Formát"), value: e.settings(s.p).hevc, all: e.hdr ? [(true, L("HEVC, 10 bits for HDR", "HEVC, 10 bitů pro HDR"))] : e.settings(s.p).hevc && !e.hevc ? [(true, L("HEVC, H.264 isn't for pictures this big", "HEVC, na tak velký obraz H.264 nestačí"))] : [(false, L("H.264, plays everywhere", "H.264, přehraje se všude")), (true, L("HEVC, half the size", "HEVC, poloviční velikost"))]) { e.hevc = $0; e.mbps = 0 }
            Dial(title: L("Data", "Datový tok"), value: e.settings(s.p).bitrateMbps, range: 0.1...200, times: 1, unit: "Mb", digits: 1, scale: Own.data, live: { e.mbps = $0 }, done: {})
        }
    }
    private func line<V: View>(_ t: String, @ViewBuilder _ v: () -> V) -> some View { HStack(spacing: 8) { Text(t).font(.system(size: 12.5)).foregroundStyle(Ink.soft).frame(width: 50, alignment: .leading); v() } }
    static func rate(_ f: Double) -> String { VideoSize.rate(f, czech: Tongue.czech) }
    static func size(_ b: Double) -> String {
        let l = Locale(identifier: Tongue.czech ? "cs" : "en")
        return b >= 1_000_000_000 ? String(format: "%.1f GB", locale: l, b / 1_000_000_000) : String(format: b < 10_000_000 ? "%.1f MB" : "%.0f MB", locale: l, max(0.1, b / 1_000_000))
    }

    // MARK: While it goes, and after

    private var going: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(e.which == nil ? L("Making the video…", "Dělám video…") : L("Making the videos…", "Dělám videa…")).font(.system(size: 20, weight: .bold))
            if let w = e.which { Text(w).font(.system(size: 13, weight: .medium)).lineLimit(1).truncationMode(.middle) }
            Bar(part: e.done > 0.001 ? e.done : nil)
            HStack {
                Text(e.done > 0.001 ? "\(Int(e.done * 100)) %" : e.note ?? L("Getting ready", "Připravuju")).monospacedDigit().fixedSize(horizontal: false, vertical: true)
                Spacer()
                if let t = e.left { Text(t < 60 ? L("less than a minute left", "zbývá méně než minuta") : Tongue.count(Int((t / 60).rounded(.up)), ("minute left", "minutes left"), ("minuta zbývá", "minuty zbývají", "minut zbývá"))) }
            }.font(.body13).foregroundStyle(Ink.soft)
            if e.done > 0.001, let n = e.note { Text(n).font(.small).foregroundStyle(Ink.soft) }
            Text(L("You can go and do something else, the Mac stays awake.", "Můžeš zatím dělat něco jiného, Mac neusne.")).font(.small).foregroundStyle(Ink.faint)
            Spacer()
            Button(e.stopping ? L("Stopping…", "Zastavuju…") : L("Stop", "Zastavit")) { e.stop() }.buttonStyle(Plain(big: true)).disabled(e.stopping)
        }
    }
    private var finished: some View {
        let films = e.files.filter { $0.pathExtension == "mp4" }, b = films.reduce(0.0) { $0 + Double((try? $1.resourceValues(forKeys: [.fileSizeKey]))?.fileSize ?? 0) }
        let many = L("\(films.count) videos are ready", Tongue.count(films.count, ("", ""), ("video je hotové", "videa jsou hotová", "videí je hotových")))
        return VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 9) { Image(systemName: "checkmark.circle.fill").foregroundStyle(Ink.pick); Text(films.count > 1 ? many : e.partMade.map { L("The marked part is ready, \($0.length)", "Označený úsek je hotový, \($0.length)") } ?? L("Your video is ready", "Video je hotové")) }.font(.system(size: 20, weight: .bold))
            VStack(alignment: .leading, spacing: 3) {
                ForEach(e.files.prefix(8), id: \.self) { Text($0.lastPathComponent).font(.system(size: 13, weight: .medium)).lineLimit(1).truncationMode(.middle) }
                if e.files.count > 8 { Text(L("and \(e.files.count - 8) more", "a další: \(e.files.count - 8)")).font(.small).foregroundStyle(Ink.soft) }
                Text(L("In \(FileManager.default.displayName(atPath: e.folder.path)), ", "Ve složce \(FileManager.default.displayName(atPath: e.folder.path)), ") + Self.size(b)).font(.small).foregroundStyle(Ink.soft)
            }
            if let p = e.problem { Label(p, systemImage: "exclamationmark.triangle.fill").font(.small).foregroundStyle(Ink.warn).fixedSize(horizontal: false, vertical: true) }
            ForEach(e.remarks, id: \.self) { Label($0, systemImage: "exclamationmark.triangle").font(.small).foregroundStyle(Ink.soft).fixedSize(horizontal: false, vertical: true) }
            VStack(spacing: 8) {
                Button { NSSharingService(named: .sendViaAirDrop)?.perform(withItems: e.files) } label: { Label(L("Send to an iPhone (AirDrop)", "Poslat do iPhonu (AirDrop)"), systemImage: "iphone").frame(maxWidth: .infinity) }.buttonStyle(Plain(big: true))
                Button { NSWorkspace.shared.activateFileViewerSelecting(e.files) } label: { Label(L("Show in Finder", "Ukázat ve Finderu"), systemImage: "folder").frame(maxWidth: .infinity) }.buttonStyle(Plain(big: true))
            }.padding(.top, 4)
            Text(L("You can also drag the picture on the left straight into a message.", "Obrázek vlevo můžeš taky rovnou přetáhnout do zprávy.")).font(.small).foregroundStyle(Ink.faint)
            Spacer()
            HStack { Spacer(); Button(L("Done", "Zavřít")) { s.export = nil }.buttonStyle(Main(big: true)).keyboardShortcut(.defaultAction) }
        }
    }
}

extension Session {
    func openExport() {
        guard export == nil, p.footage.contains(where: { !$0.clip.isOff }) || p.overlays.contains(where: { !$0.isOff }) else { return }
        stage.pause()
        inPicture = nil
        if !steady.part.isEmpty || hunting != nil { Desk.shared.say(L("Something is still being measured. Wait for it, or it won't be in the exported video.", "Něco se ještě měří. Počkej na to, jinak to v exportu nebude.")) }
        App.delegate.window?.makeFirstResponder(nil)   // the keys belong to the card now
        fullPicture = false
        let job = ExportJob(ExportJob.name(self, all: false))
        // (what is seen is what comes out, until the person says otherwise)
        job.captions = captions?.disabled != true
        export = job
    }
}
