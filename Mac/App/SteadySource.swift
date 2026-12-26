import SwiftUI
@testable import Bombocut

/// What a clip is stabilized by: the camera's gyro, the picture, or the better of them. Only clips from a camera that
/// writes its gyro have this row, for all others there is nothing to choose.
struct SteadySource: View {
    let s: Session, clips: [Steered]
    /// A subject is held: that goes by the picture whatever is picked.
    var held = false
    @State private var cameras: [UUID: GyroCamera] = [:]
    /// A Stack with footage that has a gyro in it.
    @State private var inside = false

    private struct Key: Hashable { var id: UUID, file: GyroFile? }
    private var keys: [Key] { clips.map { Key(id: $0.id, file: $0.clip.flatMap(GyroFile.init)) } }
    var body: some View {
        let some = clips.filter { cameras[$0.id] != nil }
        VStack(alignment: .leading, spacing: 6) {
            if held {
                if !some.isEmpty { note(loc("What is held in its place always goes by the image, the gyro knows nothing about it.")) }
            } else if inside {
                note(loc("A Stack is stabilized by its image. By the gyro only a single clip can be."))
            } else if let one = some.first { rows(one, some) }
        }
        .task(id: keys) { await look() }
    }

    private func look() async {
        var found: [UUID: GyroCamera] = [:]
        for c in clips { if let clip = c.clip, let k = await GyroCamera.of(clip) { found[c.id] = k } }
        var within = false
        for case .stack(let p, let id) in clips.map(\.source) {
            guard let x = p.stacks.first(where: { $0.id == id }) else { continue }
            for c in p.clips where x.clipIDs.contains(c.id) && !within { within = await GyroCamera.of(c).map { $0.answer != .impossible } ?? false }
        }
        guard !Task.isCancelled else { return }
        (cameras, inside) = (found, within)
    }

    @ViewBuilder private func rows(_ one: Steered, _ some: [Steered]) -> some View {
        let k = cameras[one.id]!, ids = Set(some.map(\.id)), st = one.stabilization
        let can = some.contains { cameras[$0.id]!.answer != .impossible }
        if can {
            Named(name: loc("Go by")) {
                Choice(pick: Binding { now(one) } set: { s.steadyBy($0, ids) }, all: SteadyGyro.By.allCases.map { ($0, $0.title) }, wide: true)
            }
        }
        if clips.count == 1 {
            let x = GyroWords(st, k)
            HStack(spacing: 6) {
                Text("Gyro").font(.system(size: 12.5)).foregroundStyle(Ink.soft)
                Text(x.label).font(.system(size: 11, weight: .semibold)).foregroundStyle(x.good ? Ink.onLime : Ink.soft)
                    .padding(.horizontal, 7).frame(height: 18).background(Capsule().fill(x.good ? Ink.lime : Ink.raised))
                Spacer(minLength: 0)
            }.accessibilityElement(children: .combine)
            note(x.why)
            if can, k.needsFocal { LensRow(typed: st == nil ? s.steady.wants[one.id].map(\.typed) ?? GyroLens.last : st?.gyro?.typed, found: st?.gyro?.found, last: st == nil && s.steady.wants[one.id] == nil) { s.steadyLens($0, ids) } }
            if !k.about.isEmpty { Text(k.about).font(.system(size: 11)).foregroundStyle(Ink.faint).lineLimit(1).truncationMode(.tail).help(k.about) }
        } else if some.count < clips.count || some.contains(where: { cameras[$0.id]!.answer == .impossible }) {
            note(loc("Clips without a gyro that can be used go by the image."))
        }
    }
    private func now(_ c: Steered) -> SteadyGyro.By {
        guard let st = c.stabilization, st.isNew else { return s.steady.wants[c.id]?.by ?? .auto }
        return st.gyroRecord?.by ?? .picture
    }
    private func note(_ t: String) -> some View { Text(t).font(.small).foregroundStyle(Ink.soft).fixedSize(horizontal: false, vertical: true) }
}

/// Millimetres of a lens that doesn't talk to the camera. Empty: what the picture says.
private struct LensRow: View {
    let typed: Double?, found: Double?
    /// The number is from the last lens, nobody said it about this clip.
    let last: Bool
    let set: (Double?) -> Void
    @State private var text = ""
    @State private var was: String?
    @State private var id = UUID()
    @FocusState private var typing: Bool

    private func shown(_ v: Double?) -> String { v.map { GyroWords.millimetres($0) } ?? "" }
    var body: some View {
        HStack(spacing: 8) {
            Text(loc("Focal length")).font(.system(size: 12.5)).foregroundStyle(Ink.soft).frame(width: 84, alignment: .leading)
            HStack(spacing: 2) {
                TextField("", text: $text, prompt: Text(shown(found))).textFieldStyle(.plain).multilineTextAlignment(.trailing).font(.system(size: 12).monospacedDigit()).focused($typing)
                    .accessibilityLabel(loc("Focal length in millimetres"))
                    .onSubmit { keep(); typing = false }.onExitCommand { was = nil; typing = false }.onChange(of: typing) { _, on in on ? begin() : end() }
                Text("mm").font(.system(size: 11)).foregroundStyle(Ink.faint)
            }.padding(.horizontal, 6).frame(width: 74, height: 22).background(RoundedRectangle(cornerRadius: 5).fill(typing ? Ink.control : .clear)).overlay(RoundedRectangle(cornerRadius: 5).stroke(typing ? Ink.pick : Ink.line))
                .contentShape(Rectangle()).onTapGesture { typing = true }
            Text(typed == nil ? loc(found == nil ? "found from the image" : "from the image") : found.map { String(format: loc("the image says %@"), shown($0)) } ?? (last ? loc("as the last time") : ""))
                .font(.small).foregroundStyle(Ink.soft).lineLimit(1).minimumScaleFactor(0.8)
            Spacer(minLength: 0)
        }.frame(minHeight: 26)
        .help(loc("The lens doesn't write its focal length into the file."))
        .onAppear { text = shown(typed) }.onChange(of: typed) { _, v in if !typing { text = shown(v) } }
    }
    private func begin() { was = text; Keys.writing = .init(id: id, leaves: true) { keep() }; Keys.pickNumber() }
    private func end() { keep(); Keys.wrote(id); was = nil; text = shown(typed) }
    private func keep() {
        guard let before = was, before != text else { return }
        was = text
        if text.trimmingCharacters(in: .whitespaces).isEmpty { set(nil) } else if let v = GyroWords.millimetres(text) { set(v) } else { text = shown(typed) }
    }
}
