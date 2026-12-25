import SwiftUI
@testable import Bombocut

/// The few things worth setting. Everything else the app decides by itself.
struct SettingsCard: View {
    let desk: Desk
    enum Page: Hashable { case app, keys, storage, claude }
    @ObservedObject private var speech = SpeechModels.shared
    @ObservedObject private var voices = VoicesModel.shared
    @State private var look = Look.current
    private let link = ClaudeLink.shared

    var body: some View {
        Card(width: 620) { desk.settings = nil } content: {
            VStack(alignment: .leading, spacing: 20) {
                HStack {
                    Text(L("Settings", "Nastavení")).font(.system(size: 20, weight: .bold)).foregroundStyle(Ink.text)
                    Spacer()
                    Choice(pick: Binding { desk.settings ?? .app } set: { desk.settings = $0 }, all: [(.app, L("General", "Obecné")), (.keys, L("Keys", "Klávesy")), (.storage, L("Storage", "Úložiště")), (.claude, "Claude")])
                    Button { desk.settings = nil } label: { Image(systemName: "xmark") }.buttonStyle(Plain(bare: true)).accessibilityLabel(L("Close", "Zavřít"))
                }
                switch desk.settings { case .claude: claude; case .keys: KeysPage(); case .storage: StoragePage(desk: desk); default: app }
            }.padding(28)
        }
    }

    private func row(_ title: String, _ note: String? = nil, @ViewBuilder _ what: () -> some View) -> some View { Self.row(title, note, what) }
    static func row(_ title: String, _ note: String? = nil, @ViewBuilder _ what: () -> some View) -> some View {
        HStack(alignment: .center, spacing: 16) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.system(size: 13.5, weight: .medium)).foregroundStyle(Ink.text)
                if let note { Text(note).font(.small).foregroundStyle(Ink.soft).fixedSize(horizontal: false, vertical: true) }
            }
            Spacer(minLength: 0)
            what()
        }.padding(.vertical, 12).overlay(alignment: .bottom) { Rectangle().fill(Ink.line).frame(height: 1) }
    }

    /// "Bombocut 2.0, build 2"
    static var version: String {
        func about(_ k: String) -> String { Bundle.main.object(forInfoDictionaryKey: k) as? String ?? "" }
        return "Bombocut \(about("CFBundleShortVersionString")), build \(about("CFBundleVersion"))"
    }

    private var app: some View {
        VStack(alignment: .leading, spacing: 0) {
            row(L("Language", "Jazyk")) {
                Choice(pick: Binding { Tongue.czech ? "cs" : "en" } set: { App.delegate.speak($0) }, all: [("cs", "Čeština"), ("en", "English")])
            }
            row(L("Appearance", "Vzhled")) {
                Choice(pick: Binding { look } set: { look = $0; Look.current = $0 }, all: Look.allCases.map { ($0, $0.title) })
            }
            row(loc("LOG footage"), L("Apple Log and Sony S-Log3. Converting puts the filter made for that log on it.", "Apple Log a Sony S-Log3. Převod na ně dá filtr udělaný přímo pro ten LOG.")) { LogSetting() }
            row(L("Writing captions from speech", "Přepis řeči na titulky"), L("25 languages, all on this Mac, without the internet.", "25 jazyků, všechno na tomhle Macu, bez internetu.")) {
                switch speech.state(.parakeet) {
                case .ready:
                    Text(L("Ready", "Připravený")).font(.body13).foregroundStyle(Ink.soft)
                    Button(L("Delete (650 MB)", "Smazat (650 MB)")) { speech.delete(.parakeet) }.buttonStyle(Plain())
                case .downloading(let d):
                    Bar(part: d).frame(width: 110)
                    Text("\(Int(d * 100)) %").font(.small.monospacedDigit()).foregroundStyle(Ink.soft)
                default:
                    Button(L("Download (650 MB)", "Stáhnout (650 MB)")) { speech.startDownload(.parakeet) }.buttonStyle(Plain())
                }
            }
            row(L("Telling voices apart", "Kdo mluví"), L("Voice 1 and voice 2 in the text of an interview, for you and for Claude. All on this Mac.", "Hlas 1 a hlas 2 v přepisu rozhovoru, pro tebe i pro Claude. Všechno na tomhle Macu.")) {
                switch voices.state {
                case .ready:
                    Text(L("Ready", "Připravené")).font(.body13).foregroundStyle(Ink.soft)
                    Button(L("Delete (\(VoicesModel.size))", "Smazat (\(VoicesModel.size))")) { voices.delete() }.buttonStyle(Plain())
                case .downloading(let d), .paused(let d):
                    Bar(part: d).frame(width: 110)
                    Text("\(Int(d * 100)) %").font(.small.monospacedDigit()).foregroundStyle(Ink.soft)
                case .missing, .failed:
                    if voices.state == .failed { Text(L("It didn't work", "Nepovedlo se")).font(.small).foregroundStyle(Ink.warn) }
                    Button(L("Download (\(VoicesModel.size))", "Stáhnout (\(VoicesModel.size))")) { voices.download() }.buttonStyle(Plain())
                }
            }
            BeginningsRows()
            HStack(alignment: .top) {
                Text(L("Your footage is never changed. Projects are only on this Mac.", "Tvoje záběry se nikdy nepřepíšou. Projekty jsou jen na tomhle Macu."))
                Spacer()
                Button(L("Write to us", "Napsat nám")) { Contact.write() }.buttonStyle(.plain).underline()
                Button(L("Privacy", "Soukromí")) { NSWorkspace.shared.open(Contact.privacy) }.buttonStyle(.plain).underline()
                Button(L("Authors and licences", "Autoři a licence")) { Credits.show() }.buttonStyle(.plain).underline()
                Text(Self.version)
            }.font(.small).foregroundStyle(Ink.faint).padding(.top, 16)
        }
    }

    private var claude: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(L("Claude is an AI helper. Tell it what the video should be and it edits right in your project: you see every step and everything can be undone.",
                   "Claude je AI pomocník. Řekneš mu, jaké má video být, a on stříhá přímo v tvém projektu: každý krok vidíš a všechno jde vrátit."))
                .font(.body13).foregroundStyle(Ink.soft).fixedSize(horizontal: false, vertical: true).padding(.bottom, 8)
            row(L("The Claude app", "Appka Claude"),
                link.isOn ? L("Connected. Write to Claude what you want, in a project it is up on the right.", "Připojeno. Napiš Claude, co chceš. V projektu ho najdeš vpravo nahoře.") : link.isKnown ? L("Connected, just not open now. Open Claude and they find each other.", "Připojeno, jen teď není otevřený. Otevři Claude a spojí se sám.") : ClaudeLink.hasClaude ? L("It asks you once whether to add Bombocut.", "Jednou se tě zeptá, jestli má Bombocut přidat.") : L("It isn't on this Mac yet. Get it at claude.com/download.", "Na tomhle Macu ještě není. Stáhneš ji na claude.com/download.")) {
                if link.isKnown { Button(L("Connect again", "Připojit znovu")) { link.connect() }.buttonStyle(Plain()).disabled(!ClaudeLink.hasClaude) } else {
                    Button(L("Connect", "Připojit")) { link.connect() }.buttonStyle(Main()).disabled(!ClaudeLink.hasClaude)
                }
            }
            row("Claude Code", L("If you use Claude in the Terminal: one command connects it.", "Když používáš Claude v Terminálu: připojí ho jeden příkaz.")) {
                Button(L("Copy the command", "Zkopírovat příkaz")) {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(ClaudeLink.command, forType: .string)
                    desk.say(L("Copied.", "Zkopírováno."))
                }.buttonStyle(Plain())
            }
            row(L("Folders with footage", "Složky se záběry"), L("Claude finds footage in them, can start a video by itself and saves the finished one there. It never changes the footage.",
                                                                "Claude v nich najde záběry, sám z nich začne video a hotové tam uloží. Záběry nikdy nezmění.")) {
                Button { link.addFolder() } label: { Label(L("Add…", "Přidat…"), systemImage: "plus") }.buttonStyle(Plain())
            }
            ForEach(link.folders) { f in
                HStack(spacing: 8) {
                    Image(systemName: "folder").foregroundStyle(Ink.soft)
                    Text(f.name).font(.body13).foregroundStyle(Ink.text).lineLimit(1).help(f.path)
                    Spacer()
                    Button { link.dropFolder(f) } label: { Image(systemName: "xmark").font(.system(size: 11)) }.buttonStyle(Plain(bare: true)).accessibilityLabel(L("Remove", "Odebrat") + " " + f.name)
                }.padding(.vertical, 5).padding(.leading, 4)
            }
            Text(L("Your videos stay on this Mac. What Claude looks at goes to it over the internet: the words that are said and single pictures. You can stop it in any project.",
                   "Videa zůstávají na tomhle Macu. Přes internet jde ke Claude jen to, na co se dívá: přepis řeči a jednotlivé snímky. V každém projektu ho můžeš zastavit."))
                .font(.small).foregroundStyle(Ink.faint).fixedSize(horizontal: false, vertical: true).padding(.top, 16)
        }
    }
}

private struct LogSetting: View {
    @State private var pick = LogFootage.choice
    var body: some View {
        Menu { ForEach(LogFootage.Choice.allCases) { c in Button(loc(c.title)) { pick = c; LogFootage.choice = c } } } label: { Pull(text: loc(pick.title)) }.menuStyle(.button).buttonStyle(Plain()).fixedSize()
    }
}
