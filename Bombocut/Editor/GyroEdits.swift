import SwiftUI

/// The gyro of a clip's camera is being read (iOS 1.6 08): what the clip will go by then, and how to stop it.
struct GyroRead {
    let id = UUID()
    let by: SteadyGyro.By
    let flag = CancelFlag()
}

extension EditorModel {
    /// What a clip is stabilized by, or will be once it is measured. One measured by an older version goes by its picture.
    func steadyBy(of c: Clip) -> SteadyGyro.By {
        if let r = gyroReads[c.id] { return r.by }
        guard let st = c.stabilization, st.isNew else { return steadyWants[c.id]?.by ?? .auto }
        return st.gyroRecord?.by ?? .picture
    }

    /// By the gyro, by the picture or by the better of them. What was measured already only changes places, the gyro alone
    /// is read from the file.
    func setSteadyBy(_ by: SteadyGyro.By) {
        guard selectedStackIndex == nil, let i = selectedIndex else { return }
        let c = project.clips[i]
        guard steadyBy(of: c) != by else { return }
        stopGyro(c.id)
        guard var st = c.stabilization, st.isNew else { steadyWants[c.id, default: SteadyGyro()].by = by; return }
        // (it was being read, and this is what it goes by still)
        guard steadyBy(of: c) != by else { return }
        if st.take(by) { putGyro(st, on: i) } else { readGyro(c, by: by, typed: st.gyro?.typed) }
    }

    /// Millimetres of a lens that doesn't write them down. Nil: what the picture says. The next clips begin with it.
    func setSteadyLens(_ mm: Double?) {
        guard selectedStackIndex == nil, let i = selectedIndex else { return }
        let c = project.clips[i]
        GyroLens.last = mm
        guard let st = c.stabilization, st.isNew else { steadyWants[c.id, default: SteadyGyro()].typed = mm; return }
        let by = steadyBy(of: c)
        stopGyro(c.id)
        readGyro(c, by: by == .picture ? .auto : by, typed: mm)
    }

    /// Nil: all of them.
    func stopGyro(_ id: UUID? = nil) {
        for k in id.map({ [$0] }) ?? Array(gyroReads.keys) {
            gyroReads[k]?.flag.set()
            if gyroReads[k] != nil { gyroReads[k] = nil }
        }
    }

    /// The gyro next to what is measured already. Only the camera's notes are read, beside the main thread, and everything
    /// else can go on meanwhile.
    private func readGyro(_ c: Clip, by: SteadyGyro.By, typed: Double?) {
        guard let file = GyroFile(c), var st = c.stabilization else { return }
        let id = c.id, read = GyroRead(by: by), before = gyroLast
        gyroReads[id] = read
        gyroLast = Task {
            await before?.value
            defer { if gyroReads[id]?.id == read.id { gyroReads[id] = nil } }
            do {
                while !read.flag.isSet {
                    let from = st
                    let made = try await Task.detached(priority: .userInitiated) {
                        try await SteadyBy.add(file, to: from, by: by, typed: typed, stopped: { read.flag.isSet })
                    }.value
                    // a slider held just now is a step of its own
                    while editOpen, !read.flag.isSet { try await Task.sleep(for: .milliseconds(50)) }
                    guard !read.flag.isSet, let j = project.clips.firstIndex(where: { $0.id == id }), let now = project.clips[j].stabilization,
                          let there = GyroFile(project.clips[j]), there.file == file.file, there.end == file.end else { return }
                    if now.motion == from.motion {
                        putGyro(made, on: j)
                        if by == .gyro, made.gyro?.by != .gyro, let camera = await GyroCamera.of(c) { showNote(GyroWords(made, camera).why) }
                        return
                    }
                    // the wobble was straightened by hand meanwhile: once more, with that. Anything else is another footage.
                    guard let mark = now.motion?.mark, mark == from.motion?.mark else { return }
                    st = now
                }
            } catch {
                if !(error is CancellationError), !read.flag.isSet { showNote(error.localizedDescription) }
            }
        }
    }

    /// Only what the gyro changes: the sliders may have moved meanwhile.
    private func putGyro(_ st: Stabilization, on i: Int) {
        guard let was = project.clips[i].stabilization, was.motion != st.motion || was.gyro != st.gyro else { return }
        mutateLook { p in
            var n = was
            (n.motion, n.path, n.gyro) = (st.motion, st.path, st.gyro)
            p.clips[i].stabilization = n
        }
    }
}

/// What a clip is stabilized by. Only clips from a camera that writes its gyro into the file have this, for all others there
/// is nothing to choose and nothing shows, no gap either: it goes right under the text above it.
struct GyroPart: View {
    @ObservedObject var model: EditorModel
    /// A subject is held in its place: that goes by the picture whatever is picked.
    var held = false
    @State private var camera: (of: UUID, says: GyroCamera)?
    /// A Stack with footage that has a gyro.
    @State private var inside: UUID?

    private struct Key: Hashable { var id: UUID?, files: [GyroFile] }
    private var clip: Clip? { model.selectedStackIndex == nil ? model.selectedIndex.map { model.project.clips[$0] } : nil }
    private var clips: [Clip] {
        guard let s = model.selectedStack else { return clip.map { [$0] } ?? [] }
        return model.project.clips.filter { s.clipIDs.contains($0.id) }
    }
    private var key: Key { Key(id: model.selectedStack?.id ?? clip?.id, files: clips.compactMap(GyroFile.init)) }

    var body: some View {
        let id = key.id
        // (it is there also while there is nothing to show, else nobody would look)
        VStack(alignment: .leading, spacing: 0) {
            if let c = clip, let camera, camera.of == id {
                Color.clear.frame(height: 16)
                if held {
                    GyroNote("What is held in its place always goes by the image, the gyro knows nothing about it.")
                } else {
                    let st = c.stabilization.flatMap { $0.isNew ? $0 : nil }
                    GyroRows(model: model, id: c.id, camera: camera.says, motion: st?.motion, gyro: st?.gyro,
                             reading: model.gyroReads[c.id]?.id, wish: st == nil ? model.steadyWants[c.id] : nil)
                        .equatable()
                }
            } else if let id, inside == id, !held {
                Color.clear.frame(height: 16)
                GyroNote("A Stack is stabilized by its image. By the gyro only a single clip can be.")
            }
        }
        .task(id: key) { await look(key) }
    }

    private func look(_ k: Key) async {
        guard let id = k.id else { return }
        if model.selectedStack != nil {
            for c in clips { if let g = await GyroCamera.of(c), g.answer != .impossible { if !Task.isCancelled { inside = id }; return } }
            if !Task.isCancelled { inside = nil }
        } else if let c = clip {
            let g = await GyroCamera.of(c)
            if !Task.isCancelled { camera = g.map { (id, $0) } }
        }
    }
}

private struct GyroNote: View {
    let text: String
    init(_ text: String) { self.text = text }
    var body: some View {
        Text(loc(text)).font(.footnote.weight(.semibold)).foregroundStyle(Theme.muted).fixedSize(horizontal: false, vertical: true)
    }
}

/// The choice, whether the gyro is any good on this clip and why, and the lens when it didn't say. Drawn again only when
/// something of it changes: telling which analysis the record belongs to goes through all of it, too much for every move
/// of a slider.
private struct GyroRows: View, Equatable {
    let model: EditorModel
    let id: UUID
    let camera: GyroCamera
    let motion: StabMotion?
    let gyro: SteadyGyro?
    let reading: UUID?
    /// What was said before the clip is measured.
    let wish: SteadyGyro?
    @State private var asking = false
    @State private var draft = ""

    static func == (a: GyroRows, b: GyroRows) -> Bool {
        a.id == b.id && a.camera == b.camera && a.reading == b.reading && a.wish == b.wish && a.gyro == b.gyro && a.motion == b.motion
    }

    private var measured: Stabilization? {
        motion.map { m in
            var st = Stabilization(strength: 0, path: [])
            (st.motion, st.gyro) = (m, gyro)
            return st
        }
    }

    var body: some View {
        let words = GyroWords(measured, camera)
        let by = model.project.clips.first { $0.id == id }.map(model.steadyBy) ?? .auto
        VStack(alignment: .leading, spacing: 10) {
            if camera.answer != .impossible {
                Text("Go by").font(.subheadline.weight(.bold)).foregroundStyle(Theme.muted)
                HStack(spacing: 8) {
                    ForEach(SteadyGyro.By.allCases, id: \.self) { b in chip(b, on: b == by) }
                }
            }
            if let reading { GyroWait { model.stopGyro(id) }.id(reading) }
            VStack(alignment: .leading, spacing: 5) {
                HStack(spacing: 8) {
                    Text(verbatim: "Gyro").font(.footnote.weight(.bold))
                    Text(verbatim: words.label).font(.caption.weight(.bold))
                        .foregroundStyle(words.good ? .black : .white)
                        .padding(.horizontal, 8).frame(minHeight: 20)
                        .background(words.good ? Theme.accent : Theme.panel2, in: Capsule())
                    Text(verbatim: camera.about).font(.caption.weight(.semibold)).foregroundStyle(Theme.muted)
                        .lineLimit(1).minimumScaleFactor(0.7)
                }
                Text(verbatim: words.why).font(.footnote.weight(.semibold)).foregroundStyle(Theme.muted)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .accessibilityElement(children: .combine)
            if camera.needsFocal, camera.answer == .recommended && by != .picture || by == .gyro { lens }
        }
    }

    private func chip(_ b: SteadyGyro.By, on: Bool) -> some View {
        Button { model.setSteadyBy(b) } label: {
            Text(verbatim: b.title).font(.subheadline.weight(.bold)).lineLimit(1).minimumScaleFactor(0.6)
                .foregroundStyle(on ? .black : .white)
                .padding(.horizontal, 6)
                .frame(maxWidth: .infinity, minHeight: 38)
                .background(on ? Theme.accent : Theme.panel2, in: Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(on ? .isSelected : [])
    }

    // MARK: The lens

    private var typed: Double? { motion == nil ? wish?.typed : gyro?.typed }
    /// Millimetres to show when nobody typed any, and where they are from.
    private var known: (Double?, String) {
        if motion != nil { return (gyro?.found, gyro?.found == nil ? "found from the image" : "from the image") }
        return GyroLens.last.map { ($0, "as the last time") } ?? (nil, "found from the image")
    }
    private func mm(_ v: Double?) -> String { v.map { GyroWords.millimetres($0) } ?? "" }

    private var lens: some View {
        let known = known
        let from = typed == nil ? loc(known.1) : gyro?.found.map { String(format: loc("the image says %@"), mm($0)) } ?? ""
        return Button {
            draft = mm(typed)
            model.textMenuOpen = true
            asking = true
        } label: {
            HStack(spacing: 10) {
                Image(systemName: "camera.aperture").font(.body.weight(.semibold)).frame(width: 24)
                VStack(alignment: .leading, spacing: 1) {
                    Text("Focal length").font(.body.weight(.semibold))
                    if !from.isEmpty {
                        Text(verbatim: from).font(.caption.weight(.semibold)).foregroundStyle(Theme.muted)
                            .lineLimit(1).minimumScaleFactor(0.7)
                    }
                }
                Spacer(minLength: 4)
                Text(verbatim: (typed ?? known.0).map { mm($0) + " mm" } ?? "mm")
                    .font(.subheadline.weight(.bold).monospacedDigit())
                    .foregroundStyle(typed == nil ? Theme.muted : .white)
                    .padding(.horizontal, 12).frame(minWidth: 64, minHeight: 34)
                    .background(Theme.panel, in: Capsule())
            }
            .padding(.horizontal, 14).frame(height: 56)
            .background(Theme.panel2, in: RoundedRectangle(cornerRadius: 14))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(loc("Focal length in millimetres"))
        .accessibilityValue(Text(verbatim: mm(typed ?? known.0) + " " + from))
        .alert(loc("Focal length in millimetres"), isPresented: $asking) {
            TextField(mm(known.0), text: $draft).keyboardType(.decimalPad)
            Button(loc("Done")) {
                let v = GyroWords.millimetres(draft)
                // (something that is no number changes nothing)
                if v != typed, v != nil || draft.trimmingCharacters(in: .whitespaces).isEmpty { model.setSteadyLens(v) }
            }
            Button(loc("Cancel"), role: .cancel) {}
        } message: {
            Text(verbatim: loc("The lens doesn't write its focal length into the file.") + " " + loc("Leave it empty to find it from the image."))
        }
        .onChange(of: asking) { _, on in if !on { model.textMenuOpen = false } }
    }
}

/// A long clip takes a few seconds to read. A short one is done before this shows.
private struct GyroWait: View {
    let stop: () -> Void
    @State private var shown = false

    var body: some View {
        HStack(spacing: 10) {
            if shown {
                ProgressView().controlSize(.small)
                Text("Reading the gyro").font(.footnote.weight(.semibold)).foregroundStyle(Theme.muted)
                Spacer()
                Button(action: stop) { Text("Cancel").font(.footnote.weight(.bold)).frame(minHeight: 32).contentShape(Rectangle()) }
                    .buttonStyle(.plain).foregroundStyle(.white)
            }
        }
        // (no gap for something that isn't there yet)
        .padding(.top, shown ? 0 : -10)
        .task {
            try? await Task.sleep(for: .milliseconds(400))
            if !Task.isCancelled { shown = true }
        }
    }
}
