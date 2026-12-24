import AppKit
import SwiftUI
@testable import Bombocut

/// Footage gets ready as soon as it is in the window: what is said, calm places, sounds, when it was shot. Claude then
/// knows it at once, and needs no folder let in. Quietly: cutting and playing come first, and what isn't finished when
/// the app closes goes on the next time.
@MainActor
enum Preparing {
    private static var ticks: Task<Void, Never>?
    private static var could = false

    static func begin() {
        Footage.language = { WordsJob.language }
        could = WordsJob.isReady
        ticks = Task {
            try? await Task.sleep(for: .seconds(2))
            rest()
            while !Task.isCancelled {
                try? await Task.sleep(for: .milliseconds(Ready.shared.works || ClaudeLink.shared.isOn ? 250 : 1500))
                Gentle.set(busy)
                // the speech model has just come: the words of everything that waited for it
                if WordsJob.isReady != could { could.toggle(); if could { rest() } }
            }
        }
    }

    /// The person needs the Mac for something else now.
    private static var busy: Bool {
        guard let s = Desk.shared.session else { return NSEvent.pressedMouseButtons != 0 }
        return s.stage.playing || s.words.runs || s.export?.running == true || NSEvent.pressedMouseButtons != 0
    }

    static func files(_ shots: [Shot]) -> [Spoken] { shots.map { Spoken(name: $0.name, media: $0.file, words: [], still: $0.clip?.still, taken: $0.taken) } }

    static func take(_ shots: [Shot]) { Ready.shared.want(files(shots)) }

    /// What was left from the last time, the project worked on last comes first.
    private static func rest() {
        let desk = Desk.shared
        if let s = desk.session { take(s.shots) }
        guard !ProcessInfo.processInfo.isLowPowerModeEnabled else { return }
        for p in desk.store.projects() where p.modified > Date(timeIntervalSinceNow: -30 * 86_400) { take(ShotList.load(p.id).shots) }
    }
}

/// One quiet line above the footage while it gets ready.
struct PreparingRow: View {
    let s: Session
    @ObservedObject private var speech = SpeechModels.shared
    private var ready: Ready { .shared }

    var body: some View {
        _ = ready.done
        let files = Preparing.files(s.shots)
        return Group {
            if ready.works, ready.part(files) != nil {
                SwiftUI.TimelineView(.periodic(from: .now, by: 0.5)) { _ in
                    if let x = ready.part(files) {
                        HStack(spacing: 8) {
                            Text(L("Getting footage ready, \(x.done) of \(x.all)", "Připravuju záběry, \(x.done) z \(x.all)")).font(.system(size: 11.5)).foregroundStyle(Ink.soft).lineLimit(1).monospacedDigit()
                            Bar(part: x.part).frame(maxWidth: .infinity)
                        }.padding(.horizontal, 12).padding(.bottom, 10)
                            .help(L("The app writes down what is said and finds calm places and sounds, so Claude knows what is in the footage. You can go on cutting.",
                                    "Appka si přepisuje, co se říká, a hledá klidná místa a zvuky, aby Claude věděl, co v záběrech je. Stříhat můžeš dál."))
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
