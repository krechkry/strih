import SwiftUI
@testable import Bombocut

// Copying what one thing wears to others: Cmd C takes it along with the thing (Option Cmd C only it), Option Cmd V opens
// the choice on the right and shows at once what it does. Enter keeps it, Esc puts everything back.

extension Attribute {
    /// The tool it is set with, its name and sign are used here too.
    var tool: Tool? {
        switch self {
        case .transform: .transform; case .crop: .crop; case .zoom: .zoom; case .composite: .blend; case .colors: .adjust; case .filter: .filters; case .effects: .effects; case .mask: .mask
        case .key: .key; case .blur: .blur; case .anim, .audio: nil; case .cut: .transition; case .style: .style; case .speed: .speed; case .volume: .volume; case .speech: .speech; case .fades: .fades
        }
    }
    @MainActor var name: String {
        switch self {
        case .anim: L("Comes in and goes out", "Příchod a odchod")
        case .cut: L("Transition into it", "Přechod před ním")
        case .style: L("Look of the letters", "Vzhled písma")
        case .fades: L("Fades of the sound", "Náběh a doběh zvuku")
        case .speech: L("Cleaned voice", "Vyčištěný hlas")
        case .audio: "Audio FX"
        default: tool?.name ?? rawValue
        }
    }
}

/// What is chosen in the panel.
struct Pasting: Equatable {
    var some: Set<Attribute>, moving = true, stretch = false
}

extension Session {
    @MainActor static var worn: Attributes?

    /// The thing whose look goes out: the first selected one, or the one under the playhead.
    private var wearer: UUID? {
        // (from the top: with a text over a clip selected it is the text)
        let some = picked.isEmpty ? atHand : picked, lanes = p.overlayLanes
        return p.stacks.first { some.contains($0.id) }?.id ?? p.overlays.filter { some.contains($0.id) }.max { (lanes[$0.id] ?? 2) < (lanes[$1.id] ?? 2) }?.id
            ?? p.placedClips.first { some.contains($0.clip.id) }?.clip.id ?? p.audio.first { some.contains($0.id) }?.id
    }
    /// `quietly`: with Cmd C it goes along with the thing itself.
    func copyLook(quietly: Bool = false) {
        guard let id = wearer, var a = p.attributes(of: id, at: stage.time) else { return }
        a.name = p.stack(named: id) != nil ? L("Stack", "Skupina") : p.clipAnywhere(id).map { Files.name($0.mediaFile) } ?? p.overlays.first { $0.id == id }.map { Piece.layer($0).name } ?? p.audio.first { $0.id == id }?.name ?? ""
        Session.worn = a
        if !quietly { Desk.shared.say(L("Copied from \(a.name). Select where it should go and press \(Act.pasteStyle.keyName).", "Zkopírováno: \(a.name). Vyber, kam to má přijít, a stiskni \(Act.pasteStyle.keyName).")) }
    }

    /// Opens the choice. Over a marked part the looks go into an adjustment layer at once, as any look does there.
    func pasteLook() {
        guard let a = Session.worn else { return }
        if picked.isEmpty, let r = coat {
            let l = a.looks
            return dress(r, L("Paste attributes", "Vložit vlastnosti")) { ($0.effects, $0.filter, $0.fxs, $0.opacity) = (l.effects, l.filter, l.fxs, l.opacity) }
        }
        if picked.isEmpty { picked = atHand }
        guard let ids = free(picked), !ids.isEmpty else { return }
        let can = offered(a, ids), own = a.own.intersection(can)
        guard !can.isEmpty else { return Desk.shared.say(L("Nothing of \(a.name) fits here.", "Z \(a.name) se sem nic nehodí."), bad: true) }
        stage.pause()
        inPicture = nil
        pasting = Pasting(some: own.isEmpty ? can.subtracting([.speed, .volume]) : own)
        tryPaste()
    }
    /// What at least one of these can take.
    func offered(_ a: Attributes, _ ids: Set<UUID>) -> Set<Attribute> { ids.reduce(into: []) { out, id in out.formUnion(p.takes(a, a.there, on: id)) } }

    private func wear(_ x: Pasting, _ a: Attributes) -> (inout Project) throws -> Void {
        { [ids = picked.subtracting(p.locked), close = closeGaps] q in try q.dress(ids, in: a, x.some, moving: x.moving, stretch: x.stretch, close: close) }
    }
    /// Shows what the choice does, nothing is written yet.
    func tryPaste() {
        guard let x = pasting, let a = Session.worn else { return }
        show(picked)
        x.some.isEmpty ? dropPreview() : peek(wear(x, a))
    }
    func endPaste(_ keep: Bool) {
        guard let x = pasting, let a = Session.worn else { pasting = nil; return }
        pasting = nil
        dropPreview()
        guard keep, !x.some.isEmpty else { return }
        let n = picked.count, some = Attribute.allCases.filter(x.some.contains).map(\.name).joined(separator: ", ")
        guard arrange(L("Paste attributes", "Vložit vlastnosti"), wear(x, a)) else { return }
        Desk.shared.say(L("Pasted on \(Tongue.count(n, ("thing", "things"), ("", "", ""))): \(some).", "Vloženo na \(Tongue.count(n, ("", ""), ("věc", "věci", "věcí"))): \(some)."))
        // squares over faces belong to the footage they were found in
        for k in [FXKind.censor, .censorBar] where x.some.contains(.effects) && a.looks.fxs.contains(where: { $0.kind == k && $0.censorSettings.faces }) {
            let others = p.inside(picked).filter { id in p.clipAnywhere(id).map { $0.mediaFile != a.media } ?? false }
            if !others.isEmpty { findFaces(Set(others), k) }
        }
    }
}

/// The choice on the right, instead of the settings of what is selected.
struct PastePart: View {
    let s: Session, a: Attributes, x: Pasting
    var body: some View {
        let can = s.offered(a, s.picked), own = a.own, all = Attribute.allCases.filter(can.contains), some = x.some.intersection(can)
        VStack(alignment: .leading, spacing: 2) {
            Text(L("Paste attributes", "Vložit vlastnosti")).font(.head)
            Text(L("From \(a.name) to \(Tongue.count(s.picked.count, ("thing", "things"), ("", "", "")))", "Z „\(a.name)“ na \(Tongue.count(s.picked.count, ("", ""), ("věc", "věci", "věcí")))")).font(.small).foregroundStyle(Ink.soft).lineLimit(2)
        }.frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 14).padding(.top, 14).padding(.bottom, 10)
        .overlay(alignment: .bottom) { Rectangle().fill(Ink.line).frame(height: 1) }
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                HStack(spacing: 6) {
                    Button(L("All", "Vše")) { set { $0.some = can } }.buttonStyle(Plain())
                    Button(L("Changed", "Změněné")) { set { $0.some = own.intersection(can) } }.buttonStyle(Plain()).disabled(own.isDisjoint(with: can)).help(L("Only what \(a.name) has differently than a new clip", "Jen to, co má \(a.name) jinak než nový klip"))
                    Button(L("None", "Nic")) { set { $0.some = [] } }.buttonStyle(Plain())
                }.padding(.bottom, 8)
                if a.isMoving, !some.filter(\.moves).isEmpty {
                    SwitchRow(title: L("With keyframes", "S keyframy"), on: x.moving, note: x.moving ? L("It moves the same way.", "Pohybuje se to stejně.") : L("As it was at the playhead when it was copied.", "Tak, jak to na playheadu bylo při kopírování.")) { v in set { $0.moving = v } }
                    if x.moving { SwitchRow(title: L("Over the whole length", "Přes celou délku"), on: x.stretch, note: L("Slower on a longer clip, faster on a shorter one.", "Na delším klipu pomaleji, na kratším rychleji.")) { v in set { $0.stretch = v } } }
                    Rectangle().fill(Ink.line).frame(height: 1).padding(.vertical, 8)
                }
                ForEach(all, id: \.self) { k in
                    let on = some.contains(k), mine = own.contains(k)
                    Button { set { if on { $0.some.remove(k) } else { $0.some.insert(k) } } } label: {
                        HStack(spacing: 8) {
                            Image(systemName: on ? "checkmark.square.fill" : "square").font(.system(size: 14)).foregroundStyle(on ? Ink.pick : Ink.faint)
                            Image(systemName: k.tool?.icon ?? (k == .audio ? "waveform.path.ecg" : "arrow.right.to.line")).font(.system(size: 12)).foregroundStyle(k.tool?.group.tint ?? (k == .audio ? Tool.volume.group.tint : Ink.groupLook)).frame(width: 18)
                            Text(k.name).font(.system(size: 13)).foregroundStyle(mine || on ? Ink.text : Ink.soft)
                            Spacer(minLength: 0)
                            if mine { Circle().fill(Ink.pick).frame(width: 5, height: 5).help(L("Changed on \(a.name)", "\(a.name) to má změněné")) }
                        }.frame(height: 26).contentShape(Rectangle())
                    }.buttonStyle(.plain).accessibilityLabel(k.name).accessibilityAddTraits(on ? .isSelected : [])
                }
            }.padding(14)
        }
        HStack(spacing: 8) {
            Button { s.endPaste(false) } label: { Text(L("Cancel", "Zrušit")).frame(maxWidth: .infinity) }.buttonStyle(Plain()).help("Esc")
            Button { s.endPaste(true) } label: { Text(L("Paste", "Vložit")).frame(maxWidth: .infinity) }.buttonStyle(Main()).disabled(some.isEmpty).help("Enter")
        }.padding(14).overlay(alignment: .top) { Rectangle().fill(Ink.line).frame(height: 1) }
        .onChange(of: s.picked) { s.picked.isEmpty ? s.endPaste(false) : s.tryPaste() }
    }
    private func set(_ body: (inout Pasting) -> Void) { var n = x; body(&n); s.pasting = n; s.tryPaste() }
}
