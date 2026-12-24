import AppKit
import SwiftUI
@testable import Bombocut

/// Footage gets ready as soon as it is in the window: what is said, calm places, sounds, when it was shot. Claude then
/// knows it at once, and needs no folder let in. Quietly: cutting and playing come first, and what isn't finished when
/// the app closes goes on the next time.
@MainActor
enum Preparing {
    private static var ticks: Task<Void, Never>?
    private static var could = false, told = false

    static func begin() {
        Footage.language = { WordsJob.language }
        (could, told) = (WordsJob.isReady, VoicesModel.isHere)
        ticks = Task {
            try? await Task.sleep(for: .seconds(2))
            rest()
            while !Task.isCancelled {
                try? await Task.sleep(for: .milliseconds(Ready.shared.works || ClaudeLink.shared.isOn ? 250 : 1500))
                Gentle.set(busy)
                // the speech model has just come: the words of everything that waited for it
                if WordsJob.isReady != could { could.toggle(); if could { rest() } }
                if VoicesModel.isHere != told { told.toggle(); if told { rest() } }
            }
        }
    }

    /// The person needs the Mac for something else now.
    private static var busy: Bool {
        guard let s = Desk.shared.session else { return NSEvent.pressedMouseButtons != 0 }
        if s.stage.playing || s.words.runs || s.work != nil { return true }
        return s.export?.running == true || NSEvent.pressedMouseButtons != 0
    }

    static func files(_ shots: [Shot]) -> [Spoken] { shots.map { Spoken(name: $0.name, media: $0.file, words: [], still: $0.clip?.still, taken: $0.taken) } }

    static func take(_ shots: [Shot], ahead: Bool = true) { Ready.shared.want(files(shots), ahead: ahead) }
    /// They can be read again.
    static func again(_ shots: [Shot]) { Ready.shared.again(files(shots)) }

    /// The cameras of a podcast saw and heard the same talk: it is enough to listen to what is heard of it.
    static func worth(_ shots: [Shot], _ p: Project) -> [Shot] {
        guard p.isPodcast, shots.filter({ $0.kind != .photo }).count > 1 else { return shots }
        let heard = Set((p.rig?.parts ?? []).filter(\.heard).map(\.file))
        return shots.filter { $0.kind == .photo || (heard.isEmpty ? $0.kind == .sound : heard.contains($0.file)) }
    }

    /// What was left from the last time, the project worked on last comes first.
    private static func rest() {
        let desk = Desk.shared
        if let s = desk.session { take(worth(s.shots, s.p)) }
        guard !ProcessInfo.processInfo.isLowPowerModeEnabled else { return }
        for p in desk.store.projects() where p.modified > Date(timeIntervalSinceNow: -30 * 86_400) { take(worth(ShotList.load(p.id).shots, p), ahead: false) }
    }
}

/// One quiet line above the footage while it gets ready.
struct PreparingRow: View {
    let s: Session
    @ObservedObject private var speech = SpeechModels.shared
    private var ready: Ready { .shared }

    var body: some View {
        _ = ready.done
        let files = Preparing.files(Preparing.worth(s.shots, s.p))
        return Group {
            if ready.works, ready.part(files) != nil {
                SwiftUI.TimelineView(.periodic(from: .now, by: 0.5)) { _ in
                    if let x = ready.part(files) {
                        HStack(spacing: 8) {
                            Text(x.hears ? L("Listening to footage, \(x.done) of \(x.all)", "Poslouchám záběry, \(x.done) z \(x.all)") : L("Looking at footage, \(x.done) of \(x.all)", "Prohlížím záběry, \(x.done) z \(x.all)")).font(.system(size: 11.5)).foregroundStyle(Ink.soft).lineLimit(1).monospacedDigit().layoutPriority(1)
                            Bar(part: x.part).frame(minWidth: 40, maxWidth: .infinity)
                        }.padding(.horizontal, 12).padding(.bottom, 10)
                            .help(L("The app first writes down what is said, then finds calm places and faces in the picture, so Claude knows what is in the footage. You can go on cutting.",
                                    "Appka si nejdřív přepíše, co se říká, pak v obraze hledá klidná místa a obličeje, aby Claude věděl, co v záběrech je. Stříhat můžeš dál."))
                    }
                }
            } else if ClaudeLink.shared.isKnown, !speech.isReady(.parakeet), files.contains(where: Footage.isMute) {
                VStack(alignment: .leading, spacing: 8) {
                    Text(L("Somebody speaks in the footage. Claude can only read it once writing down speech is on this Mac.", "V záběrech někdo mluví. Claude si to přečte, až bude na tomhle Macu přepis řeči."))
                        .font(.system(size: 12)).foregroundStyle(Ink.text).fixedSize(horizontal: false, vertical: true)
                    if case .downloading(let d) = speech.state(.parakeet) { Bar(part: d) } else {
                        Button(L("Download (650 MB)", "Stáhnout (650 MB)")) { speech.startDownload(.parakeet) }.buttonStyle(Plain())
                    }
                }.frame(maxWidth: .infinity, alignment: .leading).padding(10).background(RoundedRectangle(cornerRadius: 8).fill(Ink.raised)).padding(.horizontal, 12).padding(.bottom, 10)
            }
        }
    }
}

/// Everything in the footage as one file (pictures, times, what is said), for a model that isn't connected to the app
/// or for somebody without it.
@MainActor
enum Glance {
    private static var works = false

    static func item() -> NSMenuItem {
        let i = ClosureItem(L("Save an overview for AI", "Uložit přehled záběrů pro AI")) { if let s = Desk.shared.session { Task { await save(s) } } }
        i.toolTip = L("A PDF with pictures, times and everything that is said. You can give it to any AI.", "PDF s obrázky, časy a vším, co se říká. Můžeš ho dát jakékoliv AI.")
        i.can = { !works && Desk.shared.session?.shots.isEmpty == false }
        return i
    }

    static func save(_ s: Session) async {
        works = true
        defer { works = false }
        let desk = Desk.shared, name = s.p.name
        do {
            // (what the project knows: the names Claude uses, and the words as the person corrected them)
            await s.written()
            var files = Assistant.offered(try await desk.store.copy(s.id))
            if !files.allSatisfy(Ready.isDone) { desk.say(L("Getting the footage ready first, then I save the overview.", "Nejdřív připravím záběry, pak přehled uložím.")) }
            _ = await Ready.shared.wait(files, 4 * 3600)
            let doc = try await desk.store.copy(s.id)
            files = Assistant.offered(doc)
            var list: [Overview.Shown] = []
            for f in files { if let x = await Overview.shown(f) { list.append(x) } }
            list = Overview.named(Overview.voices(list, Assistant.cast(doc)), in: doc)
            desk.say(L("Saving the overview…", "Ukládám přehled…"))
            let u = try await Overview.save(list, name, to: Where.folder)
            desk.say(L("The overview is saved: \(u.lastPathComponent)", "Přehled je uložený: \(u.lastPathComponent)"))
            if !SelfDrive.on { NSWorkspace.shared.activateFileViewerSelecting([u]) }
        } catch { desk.say((error as? EditError)?.text ?? error.localizedDescription, bad: true) }
    }
}
