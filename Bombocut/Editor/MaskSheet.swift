import SwiftUI

/// Subject cut-out for the selected clip: what to find, its edge, what happens to the background,
/// and the cut-out or matte as files for other apps.
struct MaskSheet: View {
    @ObservedObject var model: EditorModel
    @State private var exporting: MaskExporter.Mode?
    @State private var progress = 0.0
    @State private var result: URL?
    @State private var lastMode: MaskExporter.Mode = .cutout
    @State private var failure: String?
    @State private var exporter: MaskExporter?
    @State private var askWhat = false
    @State private var saved: String?
    @State private var askMobile = false
    @ObservedObject private var magicModel = MagicMaskModel.shared

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                if let oi = model.selectedOverlayIndex {
                    overlayMask(model.project.overlays[oi])
                    if model.project.overlays[oi].isMedia { keySection(model.editedKey) }
                } else if let st = model.selectedStack {
                    stackMask(st)
                    keySection(model.editedKey)
                } else if let i = model.selectedIndex {
                    clipMask(i)
                    keySection(model.editedKey)
                }
            }
            .padding(20)
            .padding(.bottom, 20)
        }
        .onDisappear { exporter?.cancel() }
        .onChange(of: magicModel.isReady) { _, ready in if ready { model.magicStart() } }
        .alert("Download on mobile data?", isPresented: $askMobile) {
            Button("Download anyway") { magicModel.start() }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text(String(format: loc("The Magic Mask model is %@. Wi-Fi is better."), MagicMask.sizeLabel))
        }
        .confirmationDialog(resultTitle, isPresented: $askWhat, titleVisibility: .visible) {
            Button("Save to Photos") { saveToPhotos() }
            Button("Use as overlay") { useAsOverlay() }
            Button("Later", role: .cancel) {}
        }
    }

    @ViewBuilder
    private func clipMask(_ i: Int) -> some View {
        Text("Subject mask").font(.title3.weight(.heavy))
        let m = model.project.clips[i].mask
        kindRow(m)
        if let m {
            if m.kind == .custom { customRow(m) }
            if m.kind == .magic { magicRow(m) }
            group("Edge") { edge(m) }
            group("Background") {
                slider("Blur", m.blur) { v in model.editMask { $0.blur = v } }
                slider("Darken", m.dim) { v in model.editMask { $0.dim = v } }
                slider("Black & white", m.desaturate) { v in model.editMask { $0.desaturate = v } }
            }
            Text("Overlays set to “Behind subject” go between the background and the subject.")
                .font(.footnote.weight(.semibold)).foregroundStyle(Theme.muted)
                .fixedSize(horizontal: false, vertical: true)
            ApplyRow(model: model, kind: .mask)
            group("Use the cut-out elsewhere") {
                filesRow(i)
            }
        } else {
            Text("Finds people (fast) or the main subject in every frame, on your iPhone. Then blur, darken or drain the color from everything else, put text behind the subject, or save the cut-out as a transparent video.")
                .font(.subheadline.weight(.semibold)).foregroundStyle(Theme.muted)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    /// A Stack: the subject found in its whole picture (all its clips), on top of anything the clips do.
    @ViewBuilder
    private func stackMask(_ st: ClipStack) -> some View {
        Text("Subject mask").font(.title3.weight(.heavy))
        let m = st.mask
        kindRow(m)
        if let m {
            group("Edge") { edge(m) }
            group("Background") {
                slider("Blur", m.blur) { v in model.editMask { $0.blur = v } }
                slider("Darken", m.dim) { v in model.editMask { $0.dim = v } }
                slider("Black & white", m.desaturate) { v in model.editMask { $0.desaturate = v } }
            }
            Text("Overlays set to “Behind subject” go between the background and the subject.")
                .font(.footnote.weight(.semibold)).foregroundStyle(Theme.muted)
                .fixedSize(horizontal: false, vertical: true)
        } else {
            Text("Finds people or the main subject in the whole stack, on top of what its clips do. Then blur, darken or drain the color from everything else, or put text behind the subject.")
                .font(.subheadline.weight(.semibold)).foregroundStyle(Theme.muted)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    /// Pictures and videos above the clips: a cut-out, only the subject stays and the rest is see-through.
    @ViewBuilder
    private func overlayMask(_ o: Overlay) -> some View {
        Text("Cut-out").font(.title3.weight(.heavy))
        if o.isMedia {
            let m = o.mask
            kindRow(m)
            if let m {
                if m.kind == .custom { customRow(m) }
                if m.kind == .magic { magicRow(m) }
                group("Edge") { edge(m) }
                if model.project.overlays.filter(\.isMedia).count > 1 { ApplyRow(model: model, kind: .overlayMask) }
            } else {
                Text("Keeps only the people or the main subject, and makes the rest of the overlay see-through. Nothing is removed for good: switch it off any time.")
                    .font(.subheadline.weight(.semibold)).foregroundStyle(Theme.muted)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private func kindRow(_ m: SubjectMask?) -> some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                pill("Off", on: m == nil) { setKind(nil) }
                ForEach(SubjectMask.Kind.offered + (m?.kind == .custom ? [.custom] : [])
                        + (model.magicOffered || m?.kind == .magic ? [.magic] : []), id: \.self) { k in
                    pill(k.title, on: m?.kind == k) { setKind(k) }
                }
            }
        }
    }

    private func setKind(_ k: SubjectMask.Kind?) {
        if model.selectedOverlayIndex != nil { model.setOverlayMask(k) } else { model.setClipMask(k) }
    }

    @ViewBuilder
    private func edge(_ m: SubjectMask) -> some View {
        slider("Softness", m.feather, def: 0) { v in model.editMask { $0.feather = v } }
        slider("Shrink / grow", m.grow, range: -1...1, center: true) { v in model.editMask { $0.grow = v } }
        Toggle(isOn: Binding(get: { m.invert }, set: { v in model.maskOutlineHidden = true; model.setMask { $0.invert = v } })) {
            Text("Invert (swap subject and background)").font(.subheadline.weight(.bold))
        }
        .tint(Theme.accent)
    }

    /// Custom: paint over objects on the preview, then they are followed through moving footage.
    @ViewBuilder
    private func customRow(_ m: SubjectMask) -> some View {
        let picks = m.picks
        let painted = !(picks?.isEmpty ?? true)
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                action(model.maskPaint ? "Painting…" : (painted ? "Paint more" : "Paint"), "paintbrush.pointed.fill") {
                    if model.maskPaint { model.finishPaint() } else { model.startPaint() }
                }
                if picks != nil {
                    action("Clear", "trash") { model.clearStrokes() }
                }
            }
            if !painted {
                note("Paint over the objects to keep on the preview. Each object you touch is picked whole.")
            } else if model.maskMoves {
                if picks?.followed == true {
                    Label(loc("Followed through the clip"), systemImage: "checkmark.circle.fill")
                        .font(.subheadline.weight(.bold)).foregroundStyle(Theme.accent)
                } else if !model.maskPaint {
                    HStack(spacing: 8) {
                        note("Only the painted frame so far.")
                        Spacer(minLength: 4)
                        action("Follow", "point.topleft.down.to.point.bottomright.curvepath") { model.followPicks() }
                    }
                }
            }
            if painted && model.maskMoves {
                note("Painting on another frame starts over there.")
            }
        }
    }

    /// Magic Mask: the model download first, then paint or tap on one frame, check the mask, and analyze the clip.
    @ViewBuilder
    private func magicRow(_ m: SubjectMask) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            if !MagicMask.supported {
                note("Magic Mask needs an iPhone with 6 GB of memory or more (iPhone 12 Pro, 13 Pro, 14 and newer). People and Main subject work on every iPhone.")
            } else if !magicModel.isReady {
                note("Tap or paint over anything, and Magic Mask follows it through the whole clip, even when it leaves the picture and comes back. It runs on your iPhone, nothing is uploaded.")
                magicDownload
            } else {
                let painted = !(m.picks?.isEmpty ?? true)
                HStack(spacing: 8) {
                    action(model.maskPaint ? "Painting…" : (painted ? "Paint more" : "Paint"), "paintbrush.pointed.fill") {
                        if model.maskPaint { model.finishPaint() } else { model.startPaint() }
                    }
                    if m.picks != nil {
                        action("Clear", "trash") { model.clearStrokes() }
                    }
                }
                if !painted {
                    note("Tap or paint over what to keep on the preview. The minus brush takes parts away.")
                } else if model.magicBusy {
                    HStack(spacing: 8) {
                        ProgressView().controlSize(.small).tint(Theme.accent)
                        note("Finding it… The first time Magic Mask also gets ready on this iPhone, that can take a minute.")
                    }
                } else {
                    switch model.magicState {
                    case .ready:
                        Label(loc("Analyzed through the clip"), systemImage: "checkmark.circle.fill")
                            .font(.subheadline.weight(.bold)).foregroundStyle(Theme.accent)
                    case .stale:
                        note("The clip or the painting changed since the analysis.")
                        analyzeButton
                    case .none:
                        note("Check the mask on this frame, fix it with + and − strokes, then analyze the clip.")
                        analyzeButton
                    }
                }
            }
        }
    }

    private var analyzeButton: some View {
        Button { model.analyzeMagic() } label: {
            Label(loc("Analyze clip"), systemImage: "wand.and.stars")
                .font(.subheadline.weight(.bold)).foregroundStyle(.black)
                .lineLimit(1).minimumScaleFactor(0.7)
                .frame(maxWidth: .infinity, minHeight: 40)
                .background(Theme.accent, in: Capsule())
        }
        .buttonStyle(.plain)
        .disabled(model.analysis != nil)
    }

    /// The Magic Mask model isn't on the phone yet: its size, then progress with pause / resume.
    @ViewBuilder
    private var magicDownload: some View {
        switch magicModel.state {
        case .downloading(let f), .paused(let f):
            let paused: Bool = { if case .paused = magicModel.state { return true }; return false }()
            HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 6) {
                    Text(paused ? String(format: loc("Paused at %lld %%"), Int(f * 100))
                         : magicModel.waitingForNetwork ? String(format: loc("Waiting for the network · %lld %%"), Int(f * 100))
                         : String(format: loc("Downloading %lld %%"), Int(f * 100)))
                        .font(.subheadline.weight(.bold)).monospacedDigit()
                        .lineLimit(1).minimumScaleFactor(0.7)
                    ProgressView(value: f).tint(Theme.accent)
                }
                Button { paused ? magicModel.start() : magicModel.pause() } label: {
                    Image(systemName: paused ? "play.fill" : "pause.fill").font(.subheadline.weight(.heavy))
                        .foregroundStyle(paused ? .black : .white)
                        .frame(width: 36, height: 36)
                        .background(paused ? Theme.accent : Theme.panel, in: Circle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(loc(paused ? "Resume download" : "Pause download"))
            }
        case .preparing:
            HStack(spacing: 8) {
                ProgressView().controlSize(.small).tint(Theme.accent)
                Text("Preparing the model…").font(.subheadline.weight(.bold)).foregroundStyle(Theme.muted)
                    .lineLimit(1).minimumScaleFactor(0.7)
            }
        default:
            Button {
                if NetworkWatch.shared.onMobileData { askMobile = true } else { magicModel.start() }
            } label: {
                Label(String(format: loc("Download Magic Mask (%@)"), MagicMask.sizeLabel), systemImage: "arrow.down")
                    .font(.subheadline.weight(.bold)).foregroundStyle(.black)
                    .lineLimit(1).minimumScaleFactor(0.7)
                    .frame(maxWidth: .infinity, minHeight: 40)
                    .background(Theme.accent, in: Capsule())
            }
            .buttonStyle(.plain)
            if magicModel.state == .failed {
                Text("Download failed. Tap to try again, it continues where it stopped.")
                    .font(.caption.weight(.semibold)).foregroundStyle(.orange)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private func note(_ s: String) -> some View {
        Text(loc(s)).font(.footnote.weight(.semibold)).foregroundStyle(Theme.muted)
            .fixedSize(horizontal: false, vertical: true)
    }

    // MARK: Files

    @ViewBuilder
    private func filesRow(_ i: Int) -> some View {
        if let mode = exporting {
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Text(mode == .cutout ? "Making the transparent video…" : "Making the matte…")
                        .font(.subheadline.weight(.bold))
                    Spacer()
                    Button("Cancel") { exporter?.cancel() }.font(.subheadline.weight(.bold)).tint(.white)
                }
                ProgressView(value: progress).tint(Theme.accent)
            }
        } else if let url = result {
            if let saved {
                Label(saved, systemImage: "checkmark.circle.fill")
                    .font(.subheadline.weight(.bold)).foregroundStyle(Theme.accent)
            }
            HStack(spacing: 10) {
                Button { askWhat = true } label: {
                    Text("Save / use").font(.subheadline.weight(.bold)).foregroundStyle(.white)
                        .padding(.horizontal, 14).frame(height: 38)
                        .background(Theme.panel2, in: Capsule())
                }
                .buttonStyle(.plain)
                ShareLink(item: url) {
                    Label("Save or share", systemImage: "square.and.arrow.up")
                        .font(.subheadline.weight(.heavy)).foregroundStyle(.black)
                        .padding(.horizontal, 14).frame(height: 38)
                        .background(Theme.accent, in: Capsule())
                }
                Button { result = nil } label: {
                    Text("Done").font(.subheadline.weight(.bold)).foregroundStyle(.white)
                        .padding(.horizontal, 14).frame(height: 38)
                        .background(Theme.panel2, in: Capsule())
                }
                .buttonStyle(.plain)
            }
        } else {
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 8) {
                    action("Transparent video", "person.crop.square.filled.and.at.rectangle") { start(.cutout, i) }
                    action("Matte", "circle.lefthalf.filled") { start(.matte, i) }
                }
                Text("Exactly as the clip looks here: placement, tracking, crop, effects and speed included. Transparent video: the subject only, HEVC with alpha (.mov), for Final Cut, DaVinci Resolve, Keynote and other editors. Matte: white subject on black, to use as a mask anywhere.")
                    .font(.caption.weight(.semibold)).foregroundStyle(Theme.muted)
                    .fixedSize(horizontal: false, vertical: true)
                if let failure {
                    Text(failure).font(.caption.weight(.semibold)).foregroundStyle(.red)
                }
            }
        }
    }

    private func start(_ mode: MaskExporter.Mode, _ i: Int) {
        let clip = model.project.clips[i]
        let aspect = model.project.canvas.aspect
        let ex = MaskExporter()
        exporter = ex
        exporting = mode
        progress = 0
        failure = nil
        model.pause()
        saved = nil
        Task {
            do {
                // the heavy work runs off the main thread so the editor stays smooth
                let url = try await Task.detached(priority: .userInitiated) {
                    try await ex.run(clip: clip, canvasAspect: aspect, mode: mode) { p in
                        Task { @MainActor in progress = p }
                    }
                }.value
                result = url
                lastMode = mode
                askWhat = true
            } catch is CancellationError {
            } catch {
                failure = error.localizedDescription
            }
            exporting = nil
            exporter = nil
        }
    }

    private var resultTitle: String {
        loc(lastMode == .cutout ? "The transparent video is ready" : "The matte is ready")
    }

    private func saveToPhotos() {
        guard let url = result else { return }
        Task {
            do {
                try await Exporter.saveToPhotos(url)
                saved = loc("Saved to Photos")
            } catch {
                failure = error.localizedDescription
            }
        }
    }

    /// The cut-out / matte goes back into the project as a video overlay over its clip.
    private func useAsOverlay() {
        guard let url = result, let i = model.selectedIndex else { return }
        Paths.ensure()
        let dest = Paths.mediaURL(UUID().uuidString + ".mov")
        guard (try? FileManager.default.copyItem(at: url, to: dest)) != nil else { return }
        let start = model.project.clipStarts[i]
        Task {
            await model.addMediaOverlay(url: dest, isVideo: true, at: start, fitCanvas: true,
                                        blend: lastMode == .matte ? .multiply : .normal)
            saved = loc("Added as an overlay")
        }
    }

    // MARK: Chroma key

    /// Green / blue screen: a color made see-through, with the usual keyer controls.
    @ViewBuilder
    private func keySection(_ k: ChromaKey?) -> some View {
        Text("Chroma key").font(.title3.weight(.heavy)).padding(.top, 10)
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                pill("Off", on: k == nil) { model.setKey(nil) }
                pill("Green", on: k?.screen == .green) { model.setKey(ChromaKey.green) }
                pill("Blue", on: k?.screen == .blue) { model.setKey(ChromaKey.blue) }
                pickPill(k)
            }
        }
        if let k {
            let def = ChromaKey()
            group("Key") {
                slider("Strength", k.strength, def: def.strength) { v in model.editKey { $0.strength = v } }
                slider("Softness", k.softness, def: def.softness) { v in model.editKey { $0.softness = v } }
                slider("Spill removal", k.spill, def: def.spill) { v in model.editKey { $0.spill = v } }
            }
            group("Edge") {
                slider("Shrink / grow", k.edge, range: -1...1, center: true) { v in model.editKey { $0.edge = v } }
                slider("Feather", k.feather) { v in model.editKey { $0.feather = v } }
                slider("Fill holes", k.fillHoles) { v in model.editKey { $0.fillHoles = v } }
            }
            Toggle(isOn: Binding(get: { model.keyMatteOn }, set: { model.keyMatteOn = $0 })) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Show matte").font(.subheadline.weight(.bold))
                    Text("White stays, black goes. Grey is see-through.")
                        .font(.caption.weight(.semibold)).foregroundStyle(Theme.muted)
                }
            }
            .tint(Theme.accent)
        } else {
            Text("Makes a green or blue screen see-through, so whatever is under it shows: the clips below, a layer under it, or the background. Pick any other color with the eyedropper.")
                .font(.subheadline.weight(.semibold)).foregroundStyle(Theme.muted)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    /// The eyedropper chip: a color picked from the video (the key is off while picking).
    private func pickPill(_ k: ChromaKey?) -> some View {
        let picked = k?.screen == .picked
        return Button { model.pickKeyColor() } label: {
            HStack(spacing: 6) {
                if let k, picked {
                    Circle().fill(k.color.color).frame(width: 16, height: 16)
                        .overlay(Circle().strokeBorder(.white, lineWidth: 1.5))
                }
                Image(systemName: "eyedropper")
                Text(loc("Pick")).lineLimit(1).minimumScaleFactor(0.7)
            }
            .font(.subheadline.weight(.bold))
            .foregroundStyle(picked ? .black : .white)
            .padding(.horizontal, 14).frame(height: 36)
            .background(picked ? Theme.accent : Theme.panel2, in: Capsule())
        }
        .buttonStyle(.plain)
    }

    // MARK: Parts

    private func group<C: View>(_ title: String, @ViewBuilder _ content: () -> C) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(loc(title)).font(.footnote.weight(.semibold)).textCase(.uppercase).foregroundStyle(Theme.muted)
            content()
        }
    }

    private func action(_ title: String, _ icon: String, _ run: @escaping () -> Void) -> some View {
        Button(action: run) {
            Label(loc(title), systemImage: icon)
                .lineLimit(1).minimumScaleFactor(0.7)
                .font(.subheadline.weight(.bold)).foregroundStyle(.white)
                .padding(.horizontal, 12).frame(height: 38)
                .background(Theme.panel2, in: Capsule())
        }
        .buttonStyle(.plain)
    }

    private func pill(_ title: String, on: Bool, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(loc(title)).font(.subheadline.weight(.bold))
                .lineLimit(1).minimumScaleFactor(0.7)
                .foregroundStyle(on ? .black : .white)
                .padding(.horizontal, 14).frame(height: 36)
                .background(on ? Theme.accent : Theme.panel2, in: Capsule())
        }
        .buttonStyle(.plain)
    }

    private func slider(_ title: String, _ value: Double, range: ClosedRange<Double> = 0...1, center: Bool = false,
                        def: Double = 0, _ set: @escaping (Double) -> Void) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text(loc(title)).font(.subheadline.weight(.bold)).foregroundStyle(Theme.muted)
                Spacer()
                Text(center && value > 0.005 ? "+\(Int((value * 100).rounded()))" : "\(Int((value * 100).rounded()))")
                    .font(.subheadline.weight(.bold).monospacedDigit())
                    .doubleTapNumberReset { model.maskOutlineHidden = true; model.liveEditBegan(); set(def); model.liveEditEnded() }
            }
            BSlider(value: Binding(get: { value }, set: { v in set(center && abs(v) < 0.04 ? 0 : v) }), in: range,
                   onEditingChanged: { e in
                // tuning the mask: the outline steps aside so the result shows
                if e { model.maskOutlineHidden = true; model.liveEditBegan() } else { model.liveEditEnded() }
            })
            .doubleTapReset { model.maskOutlineHidden = true; model.liveEditBegan(); set(def); model.liveEditEnded() }
        }
    }
}
