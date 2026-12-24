import SwiftUI
@testable import Bombocut

/// Footage shot in LOG looks grey until it is converted. When it comes into the app it is asked once for all of it, the
/// way the iPhone does, and the answer goes with the shot: every clip made of it is converted, or stays grey.
@MainActor @Observable
final class LogQuestion {
    static let shared = LogQuestion()
    struct Asked { var kinds: [LogFootage.Kind] }
    private(set) var asked: Asked?
    @ObservationIgnored private var waiting: CheckedContinuation<Bool, Never>?

    /// Shots that say which log they are in, and with the filter that converts them when it is wanted.
    func treat(_ all: [Shot]) async -> [Shot] {
        var found: [String: LogFootage.Kind] = [:]
        for x in all where x.kind == .video && x.clip == nil {
            let u = Paths.mediaURL(x.file)
            if let k = await Task.detached(priority: .userInitiated, operation: { await LogFootage.kind(u) }).value { found[x.file] = k }
        }
        guard !found.isEmpty else { return all }
        let convert: Bool = switch LogFootage.choice { case .convert: true; case .keep: false; case .ask: await ask(all.compactMap { found[$0.file] }) }
        return all.map { x in
            guard let k = found[x.file] else { return x }
            var x = x
            x.converted = convert ? k.filter : nil
            return x
        }
    }
    private func ask(_ k: [LogFootage.Kind]) async -> Bool {
        // (more footage came before the first question was answered: it waits, each has an answer of its own)
        while asked != nil { try? await Task.sleep(for: .milliseconds(150)) }
        if LogFootage.choice != .ask { return LogFootage.choice == .convert }
        return await withCheckedContinuation { c in
            waiting = c
            withAnimation(.easeOut(duration: 0.18)) { asked = Asked(kinds: k) }
        }
    }
    func answer(_ convert: Bool, always: Bool) {
        if always { LogFootage.choice = convert ? .convert : .keep }
        withAnimation(.easeOut(duration: 0.18)) { asked = nil }
        waiting?.resume(returning: convert)
        waiting = nil
    }
}

struct LogCard: View {
    let kinds: [LogFootage.Kind]
    @State private var always = false
    private var title: String { kinds.count == 1 ? loc("This clip was shot in LOG") : String(format: loc("%lld clips were shot in LOG"), kinds.count) }
    private var what: String {
        let sony = kinds.contains(where: \.isSony), apple = kinds.contains(.appleLog)
        return sony && apple ? loc("Apple Log and Sony S-Log3 look flat and grey until they're graded. BOMBOCUT can turn them into normal colours for you, each clip with the conversion made for it.")
            : sony ? loc("Sony S-Log3 looks flat and grey until it's graded. BOMBOCUT can turn it into normal colours for you.") : loc("Apple Log looks flat and grey until it's graded. BOMBOCUT can turn it into normal colours for you.")
    }
    private var filters: String {
        var ids: [String] = []
        for k in kinds where !ids.contains(k.filter) { ids.append(k.filter) }
        return ids.map { FilterLibrary.def($0).map { loc($0.name) } ?? $0 }.joined(separator: ", ")
    }
    private func answer(_ v: Bool) { LogQuestion.shared.answer(v, always: always) }
    var body: some View {
        // (closed without an answer: it stays as it is and is asked again next time)
        Card(width: 460) { LogQuestion.shared.answer(false, always: false) } content: {
            VStack(alignment: .leading, spacing: 14) {
                Text(title).font(.system(size: 18, weight: .bold))
                Text(what).font(.body13).foregroundStyle(Ink.soft).fixedSize(horizontal: false, vertical: true)
                Text(L("Filter: \(filters). You can change it any time, the footage itself stays as it is.", "Filtr: \(filters). Kdykoliv ho změníš, samotné záběry zůstanou, jak jsou.")).font(.small).foregroundStyle(Ink.soft).fixedSize(horizontal: false, vertical: true)
                Toggle(loc("Don't ask me again"), isOn: $always).toggleStyle(.checkbox).font(.body13)
                HStack(spacing: 10) {
                    Spacer(minLength: 0)
                    Button(loc("Don't convert, I'll grade it myself")) { answer(false) }.buttonStyle(Plain(big: true))
                    Button(loc("Convert to Rec.709")) { answer(true) }.buttonStyle(Main(big: true)).keyboardShortcut(.defaultAction)
                }
            }.padding(24)
        }
    }
}
