import SwiftUI

/// First launch (and Settings): which languages you caption, and the one speech model that covers them.
struct LanguageSetupView: View {
    @Environment(\.dismiss) private var dismiss
    @ObservedObject private var speech = SpeechModels.shared
    @State private var askCellular = false
    @State private var picked: Set<String> = Prefs.languages
    var firstLaunch = false
    /// Mac first launch: Back in the setup bar.
    var back: (() -> Void)? = nil
    /// Onboarding: called instead of closing.
    var onDone: (() -> Void)? = nil

    /// Your languages on top (as they were when the screen opened), then the rest.
    @State private var order: [CaptionLanguage.Item] = {
        let mine = Prefs.languages
        return CaptionLanguage.all.filter { mine.contains($0.code) } + CaptionLanguage.all.filter { !mine.contains($0.code) }
    }()

    private func finish() {
        if let onDone { onDone() } else { dismiss() }
    }

    private var model: SpeechModel { SpeechModel.needed(for: picked) }

    private func toggle(_ code: String) {
        if picked.contains(code) { if picked.count > 1 { picked.remove(code) } } else { picked.insert(code) }
    }

    /// Download now / Done: saves the languages and starts the model (asks first on mobile data).
    private func download() {
        Prefs.languages = picked
        if !speech.isReady(model) && NetworkWatch.shared.onMobileData {
            askCellular = true
        } else {
            speech.startDownload(model)
            finish()
        }
    }

    private func later() {
        Prefs.languages = picked
        finish()
    }

    var body: some View {
        Group {
            if Device.mac && firstLaunch { macBody } else { phoneBody }
        }
        .task {
            // first time: English + the language of the country the app came from
            guard UserDefaults.standard.string(forKey: "captionLanguages") == nil else { return }
            let s = await CaptionLanguage.suggestedSet()
            picked = s
            order = CaptionLanguage.all.filter { s.contains($0.code) } + CaptionLanguage.all.filter { !s.contains($0.code) }
        }
        .alert("Download on mobile data?", isPresented: $askCellular) {
            Button("Download anyway") { speech.startDownload(model); finish() }.macDefaultAction()
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("The speech model is about 650 MB. Wi-Fi is better.")
        }
    }

    /// Mac first launch: all 25 as a grid in the setup window (three columns, no scrolling), the speech model
    /// in one line under it, Download and Later in the bar.
    private var macBody: some View {
        let ready = speech.isReady(model)
        return MacSetupPage(step: 3, back: back,
                            secondary: ready ? nil : MacSetupButton(title: loc("Later"), action: later),
                            primary: MacSetupButton(title: loc(ready ? "Done" : "Download now"), action: download)) {
            VStack(alignment: .leading, spacing: 16) {
                MacSetupTitle(title: loc("Your preferred languages"),
                              subtitle: loc("Pick the languages you speak in your videos. It's only a preference: they come first when you make captions, and you can still use any of the 25. One speech model covers them all, offline on your iPhone."))
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 8), count: 3), spacing: 6) {
                    ForEach(order, id: \.code) { o in
                        let on = picked.contains(o.code)
                        Button { toggle(o.code) } label: {
                            HStack(spacing: 8) {
                                Text(o.flag)
                                Text(verbatim: o.name).font(.pSubheadline.weight(.bold)).lineLimit(1).minimumScaleFactor(0.8)
                                Spacer(minLength: 4)
                                Image(systemName: on ? "checkmark.circle.fill" : "circle")
                                    .font(.pBody.weight(.semibold))
                                    .foregroundStyle(on ? Theme.accent : Theme.muted)
                            }
                            .padding(.horizontal, 12).frame(height: 36)
                            .background(Theme.panel2, in: RoundedRectangle(cornerRadius: 10))
                            .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(on ? Theme.accent : .clear, lineWidth: 1.5))
                            .contentShape(RoundedRectangle(cornerRadius: 10))
                        }
                        .buttonStyle(.plain)
                    }
                }
                HStack(spacing: 10) {
                    Image(systemName: "waveform.badge.mic").font(.pBody.weight(.semibold)).foregroundStyle(Theme.accent)
                    Text(verbatim: model.title).font(.pSubheadline.weight(.bold))
                    modelState.font(.pFootnote.weight(.semibold)).foregroundStyle(Theme.muted)
                }
                .lineLimit(1)
            }
            .padding(MacSetup.pad)
        }
    }

    private var modelState: some View {
        Group {
            switch speech.state(model) {
            case .ready: Text("On your iPhone")
            case .downloading(let f): Text("Downloading \(Int(f * 100)) %")
            case .paused(let f): Text(String(format: loc("Paused at %lld %%"), Int(f * 100)))
            case .failed(let e): Text("Download failed: \(e)")
            case .missing: Text("\(model.sizeLabel), downloaded once. Wi-Fi recommended.")
            }
        }
    }

    private var phoneBody: some View {
        VStack(alignment: .leading, spacing: 20) {
            HStack {
                Text(firstLaunch ? "Your preferred languages" : "Captions").font(.pTitle2.weight(.heavy))
                Spacer()
                if !firstLaunch {
                    Button { dismiss() } label: {
                        Image(systemName: "xmark").font(.pBody.weight(.bold))
                            .frame(width: 36, height: 36)
                            .background(Theme.panel2, in: Circle())
                    }
                    .buttonStyle(.plain)
                }
            }
            Text("Pick the languages you speak in your videos. It's only a preference: they come first when you make captions, and you can still use any of the 25. One speech model covers them all, offline on your iPhone.")
                .font(.pSubheadline.weight(.semibold))
                .foregroundStyle(Theme.muted)

            ScrollView {
                VStack(spacing: 8) {
                    ForEach(order, id: \.code) { o in
                        let on = picked.contains(o.code)
                        Button { toggle(o.code) } label: {
                            HStack(spacing: 12) {
                                Text(o.flag).font(.pTitle3)
                                Text(verbatim: o.name).font(.pHeadline.weight(.bold))
                                Spacer()
                                Image(systemName: on ? "checkmark.circle.fill" : "circle")
                                    .font(.pTitle3.weight(.semibold))
                                    .foregroundStyle(on ? Theme.accent : Theme.muted)
                            }
                            .padding(.horizontal, 16).frame(height: 50)
                            .background(Theme.panel2, in: RoundedRectangle(cornerRadius: 14))
                            .overlay(RoundedRectangle(cornerRadius: 14).strokeBorder(on ? Theme.accent : .clear, lineWidth: 2))
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
            .scrollIndicators(.hidden)

            modelCard

            Button(action: download) {
                Text(speech.isReady(model) ? "Done" : "Download now")
                    .font(.pHeadline.weight(.bold))
                    .foregroundStyle(.black)
                    .frame(maxWidth: .infinity, minHeight: 54)
                    .background(Theme.accent, in: RoundedRectangle(cornerRadius: 16))
            }
            .buttonStyle(.plain)
            .macDefaultAction()
            if !speech.isReady(model) {
                Button(action: later) {
                    Text("Later")
                        .font(.pHeadline.weight(.bold))
                        .foregroundStyle(.white.opacity(0.75))
                        .frame(maxWidth: .infinity, minHeight: 50)
                        .background(Theme.panel2, in: RoundedRectangle(cornerRadius: 16))
                }
                .buttonStyle(.plain)
            }
        }
        .padding(22)
        .background(Theme.panel.ignoresSafeArea())
        .interactiveDismissDisabled(firstLaunch)
    }

    private var modelCard: some View {
        HStack(spacing: 12) {
            Image(systemName: "waveform.badge.mic")
                .font(.pTitle2.weight(.semibold))
                .foregroundStyle(Theme.accent)
            VStack(alignment: .leading, spacing: 3) {
                Text(verbatim: model.title).font(.pSubheadline.weight(.bold))
                modelState
                .font(.pFootnote.weight(.semibold))
                .foregroundStyle(Theme.muted)
            }
            Spacer()
            if case .ready = speech.state(model), !firstLaunch {
                Button(role: .destructive) { speech.delete(model) } label: {
                    Image(systemName: "trash").font(.pBody.weight(.semibold))
                }
                .tint(.red)
            }
        }
        .padding(16)
        .background(Theme.panel2, in: RoundedRectangle(cornerRadius: 14))
    }
}
