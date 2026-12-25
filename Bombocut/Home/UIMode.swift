import SwiftUI

/// How much of the editor shows. Basic: the few things most people do (cut, text, music, subtitles,
/// speed, export). Pro: everything.
enum UIMode: String, CaseIterable {
    case basic, pro

    static let key = "uiMode"
    /// Existing users had everything, so Pro is the default until someone picks.
    static var current: UIMode { UIMode(rawValue: UserDefaults.standard.string(forKey: key) ?? "pro") ?? .pro }
    static var isPro: Bool { current == .pro }

    /// "Advanced", not "Pro": nothing here is a paid tier, it's only how much of the editor shows.
    var title: String { self == .basic ? "Basic" : "Advanced" }

    var summary: String {
        switch self {
        case .basic:
            return "Cut and arrange clips, add text and music, automatic subtitles, speed, volume and the video shape. Nothing else in the way."
        case .pro:
            return "Everything: keyframes, transitions, overlays and blend modes, masks, tracking, stabilization, motion blur, speed curves, animations and social layouts."
        }
    }
}

/// Basic | Advanced as one sliding pill switch (`TwoSideToggle`), the way Captions > Translate picks
/// Add as a new track | Replace.
struct UIModeSwitch: View {
    @Binding var mode: String

    var body: some View {
        TwoSideToggle(left: ("Basic", "square.grid.2x2"), right: ("Advanced", "slider.horizontal.3"),
                      leftOn: Binding(get: { mode == UIMode.basic.rawValue },
                                      set: { mode = ($0 ? UIMode.basic : UIMode.pro).rawValue }))
    }
}

/// Settings: interface, buying, iCloud, languages, defaults, the clip quick menu, sound, subtitles.
struct SettingsView: View {
    @Environment(\.dismiss) private var dismiss
    @AppStorage(UIMode.key) private var mode = UIMode.pro.rawValue
    @ObservedObject private var purchases = Purchases.shared
    @State private var language = AppLanguage.current
    @State private var showLanguages = false
    @AppStorage(AudioMix.key) private var mixAudio = false
    @AppStorage(Proxies.settingKey) private var smoothPlayback = true
    @AppStorage(PowerSaver.settingKey) private var batterySaver = PowerSaver.defaultOn

    var body: some View {
        NavigationStack {
            ScrollViewReader { scroller in
            ScrollView {
                VStack(alignment: .leading, spacing: 26) {
                    group("Interface") {
                        UIModeSwitch(mode: $mode)
                            .helperAnchor(HelperAnchor.settingsMode)
                            .id(HelperAnchor.settingsMode)
                        Text(loc((UIMode(rawValue: mode) ?? .pro).summary))
                            .font(.footnote.weight(.semibold)).foregroundStyle(Theme.muted)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    // after the 7 days Home itself has buying and restoring, right on top
                    if purchases.access != .expired { group("Your BOMBOCUT") { PurchaseSettings() } }
                    group("iCloud") { CloudSettings { dismiss() } }
                        .helperAnchor(HelperAnchor.settingsICloud)
                        .id(HelperAnchor.settingsICloud)
                    group("App language") {
                        HStack(spacing: 10) {
                            ForEach(AppLanguage.options, id: \.code) { o in
                                let on = language == o.code
                                Button {
                                    language = o.code
                                    AppLanguage.set(o.code)
                                } label: {
                                    Text(verbatim: "\(o.flag) \(o.name)").font(.subheadline.weight(.bold))
                                        .foregroundStyle(on ? .black : .white)
                                        .frame(maxWidth: .infinity, minHeight: 44)
                                        .background(on ? Theme.accent : Theme.panel2, in: RoundedRectangle(cornerRadius: 12))
                                }
                                .buttonStyle(.plain)
                            }
                        }
                        .helperAnchor(HelperAnchor.settingsLanguage)
                        .id(HelperAnchor.settingsLanguage)
                    }
                    group("Defaults") { DefaultsSettings() }
                        .helperAnchor(HelperAnchor.settingsDefaults)
                        .id(HelperAnchor.settingsDefaults)
                    group("Quick menu") { QuickMenuSettings() }
                    group("Playback") {
                        OnOffRow(title: "Smooth playback",
                                 subtitle: "4K, 10-bit (S-Log) and ProRes clips play from a light HD copy while you edit, made once in the background. Exports always use your originals.",
                                 isOn: smoothPlayback) { v in smoothPlayback = v }
                        .padding(14)
                        .background(Theme.panel, in: RoundedRectangle(cornerRadius: 14))
                        OnOffRow(title: "Battery saver",
                                 subtitle: "A lighter preview: 720p, and smooth slow motion and motion blur show only in the export. Less heat, longer battery. It also turns on by itself when the phone is hot or in Low Power Mode. Exports are always full quality.",
                                 isOn: batterySaver) { v in batterySaver = v }
                        .padding(14)
                        .background(Theme.panel, in: RoundedRectangle(cornerRadius: 14))
                    }
                    group("Sound") {
                        OnOffRow(title: "Keep music from other apps playing",
                                 subtitle: "Spotify, Apple Music and others keep playing while you edit. The editor's sound plays on top.",
                                 isOn: mixAudio) { v in
                            mixAudio = v
                            AudioMix.apply()
                        }
                        .padding(14)
                        .background(Theme.panel, in: RoundedRectangle(cornerRadius: 14))
                    }
                    group("Subtitles") {
                        Button { showLanguages = true } label: {
                            HStack {
                                VStack(alignment: .leading, spacing: 3) {
                                    Text("Subtitle languages").font(.body.weight(.bold))
                                    Text(verbatim: Prefs.languages.sorted().map { CaptionLanguage.name($0) }.joined(separator: ", "))
                                        .font(.footnote.weight(.semibold)).foregroundStyle(Theme.muted).lineLimit(2)
                                }
                                Spacer()
                                Image(systemName: "chevron.right").foregroundStyle(Theme.muted)
                            }
                            .padding(14)
                            .background(Theme.panel, in: RoundedRectangle(cornerRadius: 14))
                        }
                        .buttonStyle(.plain)
                    }
                    .helperAnchor(HelperAnchor.settingsSubtitles)
                    .id(HelperAnchor.settingsSubtitles)
                }
                .padding(20)
            }
            // the Helper points at a part further down: the list scrolls to it
            .onReceive(HelperRouter.shared.reveals) { id in
                guard id.hasPrefix("settings.") else { return }
                withAnimation(.snappy(duration: 0.4)) { scroller.scrollTo(id, anchor: .center) }
            }
            }
            .background(Theme.bg)
            .navigationTitle(loc("Settings"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    // what's switched in here holds at once
                    EndButton(end: .done, inBar: true) { dismiss() }
                        .helperAnchor(HelperAnchor.settingsDone)
                }
            }
            .sheet(isPresented: $showLanguages) { LanguageSetupView().presentationDetents([.large]) }
        }
    }

    private func group<C: View>(_ title: String, @ViewBuilder _ content: () -> C) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(loc(title)).font(.footnote.weight(.semibold)).textCase(.uppercase).foregroundStyle(Theme.muted)
            content()
        }
    }
}
