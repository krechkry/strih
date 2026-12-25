import SwiftUI
import SonyMotion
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
                if !some.isEmpty { note(L("What is held in its place always goes by the picture, the gyro knows nothing about it.", "Co se drží na místě, jde vždycky podle obrazu. Gyro o tom nic neví.")) }
            } else if inside {
                note(L("A Stack is stabilized by its picture. By the gyro only a single clip can be.", "Skupina se stabilizuje podle obrazu. Podle gyra jde jen jednotlivý klip."))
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
            for c in p.clips where x.clipIDs.contains(c.id) && !within { within = await GyroCamera.of(c).map { $0.advice != .impossible } ?? false }
        }
        guard !Task.isCancelled else { return }
        (cameras, inside) = (found, within)
    }

    @ViewBuilder private func rows(_ one: Steered, _ some: [Steered]) -> some View {
        let k = cameras[one.id]!, ids = Set(some.map(\.id)), st = one.stabilization
        let can = some.contains { cameras[$0.id]!.advice != .impossible }
        if can {
            Named(name: L("Go by", "Podle čeho")) {
                Choice(pick: Binding { now(one) } set: { s.steadyBy($0, ids) }, all: [(.auto, L("Automatic", "Automaticky")), (.gyro, "Gyro"), (.picture, L("Picture", "Obraz"))], wide: true)
            }
        }
        if clips.count == 1 {
            let x = Self.says(st, k)
            HStack(spacing: 6) {
                Text("Gyro").font(.system(size: 12.5)).foregroundStyle(Ink.soft)
                Text(x.label).font(.system(size: 11, weight: .semibold)).foregroundStyle(x.good ? Ink.onLime : Ink.soft)
                    .padding(.horizontal, 7).frame(height: 18).background(Capsule().fill(x.good ? Ink.lime : Ink.raised))
                Spacer(minLength: 0)
            }.accessibilityElement(children: .combine)
            note(st?.motion?.isGyro == true && st?.gyroRecord?.why != SteadyBy.Why.differs.rawValue ? L("It goes by the turning of the camera alone. When you walk, near things still move.", "Jede se jen podle natočení kamery. Při chůzi se blízké věci dál hýbou.") : x.why)
            if can, k.needsFocal { LensRow(typed: st == nil ? s.steady.wants[one.id].map(\.typed) ?? GyroLens.last : st?.gyro?.typed, found: st?.gyro?.found) { s.steadyLens($0, ids) } }
            if !k.about.isEmpty { Text(k.about).font(.system(size: 11)).foregroundStyle(Ink.faint).lineLimit(1).truncationMode(.tail).help(k.about) }
        } else if some.count < clips.count || some.contains(where: { cameras[$0.id]!.advice == .impossible }) {
            note(L("Clips without a gyro that can be used go by the picture.", "Klipy, u kterých gyro použít nejde, zůstanou podle obrazu."))
        }
    }
    private func now(_ c: Steered) -> SteadyGyro.By {
        guard let st = c.stabilization, st.isNew else { return s.steady.wants[c.id]?.by ?? .auto }
        return st.gyroRecord?.by ?? .picture
    }
    private func note(_ t: String) -> some View { Text(t).font(.small).foregroundStyle(Ink.soft).fixedSize(horizontal: false, vertical: true) }

    /// The label and one sentence why.
    static func says(_ st: Stabilization?, _ k: GyroCamera?) -> (label: String, why: String, good: Bool) {
        let yes = L("Recommended", "Doporučeno"), idle = L("Not needed", "Není potřeba"), no = L("Not possible", "Nejde")
        let camera = L(k?.why ?? "", k?.whyCzech ?? ""), picture = L(" It goes by the picture.", " Jede se podle obrazu.")
        switch k?.advice {
        case .impossible: return (no, camera + picture, false)
        case .notRecommended where st?.motion?.isGyro != true: return (idle, camera, false)
        default: break
        }
        switch st?.gyroRecord?.why.flatMap(SteadyBy.Why.init) {
        case .helped where st?.gyroRecord?.by == .auto:
            let n = st?.helped ?? 0
            return (yes, L("The picture got lost on \(Tongue.count(n, ("frame", "frames"), ("", "", ""))), the gyro is used there.", "Obraz se ztratil na \(Tongue.count(n, ("", ""), ("snímku", "snímcích", "snímcích"))), tam se použilo gyro."), true)
        case .helped: return (yes, L("In quick moves the picture gets lost and the gyro doesn't.", "V rychlém pohybu se obraz ztrácí, gyro ne."), true)
        case .enough: return (idle, L("The picture was measured well all the way, the gyro has nothing to improve.", "Obraz se změřil dobře celý, gyro nemá co zlepšit."), false)
        case .differs where st?.motion?.isGyro == true: return (no, L("The gyro doesn't match this picture. See if the picture alone isn't calmer.", "Gyro na tenhle obraz nesedí. Zkus, jestli není klidnější Obraz."), false)
        case .differs: return (no, L("The gyro doesn't match this picture.", "Gyro na tenhle obraz nesedí.") + picture, false)
        case .brief: return (idle, L("The clip is too short to line the gyro up.", "Klip je moc krátký, gyro se nemá podle čeho srovnat."), false)
        case .focal: return (no, L("The lens didn't write its focal length and the picture doesn't tell it. Type it in.", "Objektiv nezapsal ohnisko a z obrazu se nepoznalo. Napiš ho."), false)
        case .silent, .gone: return (no, L("The gyro can't be used on this clip.", "Gyro u tohohle klipu použít nejde.") + picture, false)
        case .still: return (idle, L("The camera hardly moved.", "Kamera se skoro nehýbala."), false)
        case nil: return (yes, camera, true)
        }
    }
}

/// Millimetres of a lens that doesn't talk to the camera. Empty: what the picture says.
private struct LensRow: View {
    let typed: Double?, found: Double?
    let set: (Double?) -> Void
    @State private var text = ""
    @State private var was: String?
    @State private var id = UUID()
    @FocusState private var typing: Bool

    private func shown(_ v: Double?) -> String {
        guard let v else { return "" }
        let t = String(format: "%.1f", locale: Locale(identifier: Tongue.czech ? "cs" : "en"), v)
        return t.hasSuffix(",0") || t.hasSuffix(".0") ? String(t.dropLast(2)) : t
    }
    var body: some View {
        HStack(spacing: 8) {
            Text(L("Focal length", "Ohnisko")).font(.system(size: 12.5)).foregroundStyle(Ink.soft).frame(width: 84, alignment: .leading)
            HStack(spacing: 2) {
                TextField("", text: $text, prompt: Text(shown(found))).textFieldStyle(.plain).multilineTextAlignment(.trailing).font(.system(size: 12).monospacedDigit()).focused($typing)
                    .accessibilityLabel(L("Focal length in millimetres", "Ohnisko v milimetrech"))
                    .onSubmit { keep(); typing = false }.onExitCommand { was = nil; typing = false }.onChange(of: typing) { _, on in on ? begin() : end() }
                Text("mm").font(.system(size: 11)).foregroundStyle(Ink.faint)
            }.padding(.horizontal, 6).frame(width: 74, height: 22).background(RoundedRectangle(cornerRadius: 5).fill(typing ? Ink.control : .clear)).overlay(RoundedRectangle(cornerRadius: 5).stroke(typing ? Ink.pick : Ink.line))
                .contentShape(Rectangle()).onTapGesture { typing = true }
            Text(typed == nil ? found == nil ? L("found from the picture", "pozná se z obrazu") : L("from the picture", "z obrazu") : found.map { L("the picture says \(shown($0))", "z obrazu vychází \(shown($0))") } ?? "")
                .font(.small).foregroundStyle(Ink.soft).lineLimit(1).minimumScaleFactor(0.8)
            Spacer(minLength: 0)
        }.frame(minHeight: 26)
        .help(L("The lens doesn't write its focal length into the file.", "Objektiv svoje ohnisko do souboru nezapisuje."))
        .onAppear { text = shown(typed) }.onChange(of: typed) { _, v in if !typing { text = shown(v) } }
    }
    private func begin() { was = text; Keys.writing = .init(id: id, leaves: true) { keep() }; Keys.pickNumber() }
    private func end() { keep(); Keys.wrote(id); was = nil; text = shown(typed) }
    private func keep() {
        guard let before = was, before != text else { return }
        was = text
        let t = text.replacingOccurrences(of: ",", with: ".").replacingOccurrences(of: "mm", with: "").trimmingCharacters(in: .whitespaces)
        if t.isEmpty { set(nil) } else if let v = Double(t), v > 0 { set(v) } else { text = shown(typed) }
    }
}
