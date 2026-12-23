import AVFoundation
import SwiftUI

/// LOG footage: Apple Log (from the iPhone camera or the Blackmagic Camera app, spotted by the tag in the file) and
/// Sony S-Log3 (spotted by the camera's metadata in the file, `SonyLog`). The app asks once per import whether to
/// convert it to normal colours (Rec.709, the filter made for that log, still changeable in Filters) or leave it flat
/// to grade by hand. Settings > Defaults: ask, always convert, never convert ("Don't ask me again" picks one of the
/// last two).
enum LogFootage {
    /// Which log a clip was shot in.
    enum Kind: Hashable {
        case appleLog
        case sLog3(SLog3.Gamut)

        /// The filter a conversion puts on the clip, made for this very log.
        var filter: String {
            switch self {
            case .appleLog: return "logNeutral"
            case .sLog3(.cine): return "sLog3Neutral"
            case .sLog3(.full): return "sGamut3Neutral"
            }
        }

        var isSony: Bool { self != .appleLog }
    }

    enum Choice: String, CaseIterable, Identifiable {
        case ask, convert, keep
        var id: String { rawValue }

        var title: String {
            switch self {
            case .ask: return "Ask on import"
            case .convert: return "Convert to Rec.709"
            case .keep: return "Don't convert"
            }
        }
    }

    static let settingKey = "logFootage"

    static var choice: Choice {
        get { UserDefaults.standard.string(forKey: settingKey).flatMap(Choice.init(rawValue:)) ?? .ask }
        set { UserDefaults.standard.set(newValue.rawValue, forKey: settingKey) }
    }

    /// The video track is tagged Apple Log (the log curve the Log filters are made for; Apple Log 2 from newer
    /// iPhones is a different curve and isn't treated yet).
    static func isAppleLog(_ url: URL) async -> Bool {
        let asset = AVURLAsset(url: url)
        guard let track = try? await asset.loadTracks(withMediaType: .video).first,
              let formats = try? await track.load(.formatDescriptions) else { return false }
        let appleLog = kCMFormatDescriptionLogTransferFunction_AppleLog as String
        return formats.contains { f in
            (CMFormatDescriptionGetExtension(f, extensionKey: kCMFormatDescriptionExtension_LogTransferFunction) as? String) == appleLog
        }
    }

    /// Block 29: files already read (Find a feature offers the Log filters only for Log footage).
    @MainActor static var known: [String: Bool] = [:]

    /// Reads the files not known yet, in the background.
    @MainActor static func preload(_ files: [String]) {
        let todo = Set(files).filter { known[$0] == nil }
        guard !todo.isEmpty else { return }
        for f in todo { known[f] = false }
        Task {
            for f in todo {
                let log = await kind(Paths.mediaURL(f)) != nil
                await MainActor.run { known[f] = log }
            }
        }
    }

    /// The log a video was shot in (nil: none, or one the app has no conversion for).
    static func kind(_ url: URL) async -> Kind? {
        if await isAppleLog(url) { return .appleLog }
        return SonyLog.gamut(url).map(Kind.sLog3)
    }

    /// The new clips shot in LOG and which one (videos without a filter yet; a reused file is read once).
    static func logClips(_ clips: [Clip]) async -> [UUID: Kind] {
        var known: [String: Kind?] = [:]
        var found: [UUID: Kind] = [:]
        for c in clips where !c.still && c.filter == nil {
            let log: Kind?
            if let k = known[c.mediaFile] {
                log = k
            } else {
                log = await kind(Paths.mediaURL(c.mediaFile))
                known[c.mediaFile] = .some(log)
            }
            if let log { found[c.id] = log }
        }
        return found
    }
}

/// Asks about LOG clips on import and waits for the answer (one per view that imports: Home and the editor).
@MainActor
final class LogAsk: ObservableObject {
    /// The LOG clips the open question is about, one entry each (nil: no question).
    @Published var asking: [LogFootage.Kind]?
    private var waiting: CheckedContinuation<Bool, Never>?

    /// New clips as they go into a project: the LOG ones converted when the setting or the answer says so.
    /// `beforeAsking` runs just before the question shows (the editor closes its import card there, so nothing
    /// is left over the question and the screen never locks up).
    /// `detect` finds the LOG clips (tests hand in their own). Each gets the conversion made for its own log, also
    /// when an iPhone and a Sony clip come in together (one question for all).
    func treat(_ clips: [Clip], beforeAsking: () -> Void = {},
               detect: ([Clip]) async -> [UUID: LogFootage.Kind] = LogFootage.logClips) async -> [Clip] {
        let choice = LogFootage.choice
        guard choice != .keep, !clips.isEmpty else { return clips }
        let logs = await detect(clips)
        guard !logs.isEmpty else { return clips }
        var convert = true
        if choice == .ask {
            beforeAsking()
            convert = await ask(clips.compactMap { logs[$0.id] })
            // the card slides away first, so a question that comes next (naming the project) can show
            try? await Task.sleep(for: .milliseconds(350))
        }
        guard convert else { return clips }
        return clips.map { c in
            guard let log = logs[c.id] else { return c }
            var c = c
            c.filter = LookFilter(id: log.filter)
            return c
        }
    }

    private func ask(_ logs: [LogFootage.Kind]) async -> Bool {
        answer(false, remember: false)   // an older question still open: left as it was
        return await withCheckedContinuation { c in
            waiting = c
            asking = logs
        }
    }

    /// The answer (closing the question without one = don't convert, ask next time).
    func answer(_ convert: Bool, remember: Bool) {
        if remember { LogFootage.choice = convert ? .convert : .keep }
        asking = nil
        waiting?.resume(returning: convert)
        waiting = nil
    }
}

extension View {
    /// Shows the LOG question of `ask` when there is one: a card over the screen (not a sheet, so it can't clash
    /// with a picker that is still closing).
    func logAsk(_ ask: LogAsk) -> some View {
        overlay { LogAskLayer(ask: ask) }
    }
}

private struct LogAskLayer: View {
    @ObservedObject var ask: LogAsk

    var body: some View {
        ZStack(alignment: .bottom) {
            if let logs = ask.asking {
                // a tap outside = don't convert, ask next time
                Color.black.opacity(0.6).ignoresSafeArea()
                    .onTapGesture { ask.answer(false, remember: false) }
                    .transition(.opacity)
                LogAskCard(logs: logs) { convert, remember in ask.answer(convert, remember: remember) }
                    .frame(maxWidth: 480)
                    .background(Theme.panel, in: RoundedRectangle(cornerRadius: 24))
                    .overlay(RoundedRectangle(cornerRadius: 24).stroke(Theme.line))
                    .padding(12)
                    .transition(.move(edge: .bottom).combined(with: .opacity))
            }
        }
        .animation(.spring(duration: 0.32, bounce: 0.08), value: ask.asking)
    }
}

/// The question: convert the LOG clips to Rec.709, or leave them flat; "Don't ask me again" keeps the answer.
private struct LogAskCard: View {
    let logs: [LogFootage.Kind]
    let done: (_ convert: Bool, _ remember: Bool) -> Void
    @State private var remember = false

    /// Which log it is, in the user's words.
    private var what: String {
        let sony = logs.contains(where: \.isSony)
        if sony, logs.contains(.appleLog) {
            return loc("Apple Log and Sony S-Log3 look flat and grey until they're graded. BOMBOCUT can turn them into normal colours for you, each clip with the conversion made for it.")
        }
        return sony ? loc("Sony S-Log3 looks flat and grey until it's graded. BOMBOCUT can turn it into normal colours for you.")
            : loc("Apple Log looks flat and grey until it's graded. BOMBOCUT can turn it into normal colours for you.")
    }

    /// The filters a conversion puts on the clips.
    private var filters: String {
        var ids: [String] = []
        for l in logs where !ids.contains(l.filter) { ids.append(l.filter) }
        guard ids.count > 1 else {
            return ids.first == LogFootage.Kind.appleLog.filter ? loc("The Log Neutral filter, you can change it in Filters")
                : String(format: loc("The %@ filter, you can change it in Filters"), name(ids.first ?? ""))
        }
        return String(format: loc("The filters %@, you can change them in Filters"), ids.map(name).joined(separator: ", "))
    }

    private func name(_ id: String) -> String { FilterLibrary.def(id).map { loc($0.name) } ?? id }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(logs.count == 1 ? loc("This clip was shot in LOG")
                 : String(format: loc("%lld clips were shot in LOG"), logs.count))
                .font(.pTitle3.weight(.heavy))
            Text(what)
                .font(.pSubheadline.weight(.semibold)).foregroundStyle(Theme.muted)
                .fixedSize(horizontal: false, vertical: true)
            Button { done(true, remember) } label: {
                VStack(spacing: 2) {
                    Text(loc("Convert to Rec.709")).font(.pBody.weight(.bold))
                    Text(filters).font(.pCaption.weight(.semibold)).opacity(0.7)
                        .multilineTextAlignment(.center)
                }
                .foregroundStyle(.black)
                .frame(maxWidth: .infinity, minHeight: 58)
                .background(Theme.accent, in: RoundedRectangle(cornerRadius: 14))
            }
            .buttonStyle(.plain)
            Button { done(false, remember) } label: {
                Text(loc("Don't convert, I'll grade it myself")).font(.pBody.weight(.bold))
                    .foregroundStyle(.white)
                    .frame(maxWidth: .infinity, minHeight: 52)
                    .background(Theme.panel2, in: RoundedRectangle(cornerRadius: 14))
            }
            .buttonStyle(.plain)
            Button { remember.toggle() } label: {
                HStack(spacing: 10) {
                    Image(systemName: remember ? "checkmark.square.fill" : "square")
                        .font(.pTitle3.weight(.semibold))
                        .foregroundStyle(remember ? Theme.accent : Theme.muted)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(loc("Don't ask me again")).font(.pSubheadline.weight(.bold)).foregroundStyle(.white)
                        Text(loc("You can change it in Settings, Defaults.")).font(.pCaption.weight(.semibold)).foregroundStyle(Theme.muted)
                    }
                    Spacer()
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 22)
    }
}

/// Settings > Defaults row: what happens to LOG clips on import.
struct LogFootageSetting: View {
    @State private var choice = LogFootage.choice

    var body: some View {
        HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 2) {
                Text(loc("LOG footage")).font(.pBody.weight(.semibold))
                Text(loc("Clips shot in Apple Log (also from the Blackmagic Camera app) or Sony S-Log3. Converting puts the filter made for that log on them."))
                    .font(.pCaption.weight(.semibold)).foregroundStyle(Theme.muted)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 6)
            Menu {
                Picker(selection: Binding(get: { choice }, set: { choice = $0; LogFootage.choice = $0 })) {
                    ForEach(LogFootage.Choice.allCases) { Text(loc($0.title)).tag($0) }
                } label: { EmptyView() }
            } label: {
                HStack(spacing: 4) {
                    Text(loc(choice.title)).font(.pSubheadline.weight(.bold)).lineLimit(1)
                    Image(systemName: "chevron.up.chevron.down").font(.pCaption.weight(.bold))
                }
                .foregroundStyle(Theme.accent)
            }
        }
        .padding(.vertical, 10)
        .onAppear { choice = LogFootage.choice }
    }
}
