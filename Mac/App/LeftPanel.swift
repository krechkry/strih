import SwiftUI
@testable import Bombocut

struct LeftPanel: View {
    let s: Session
    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 4) {
                ForEach(Session.Tab.allCases.filter { $0 != .guide || s.p.rig != nil }, id: \.self) { TabButton(s: s, tab: $0) }
            }.padding(10)
            switch s.tab {
            case .guide: if s.p.rig != nil { GuidePanel(s: s) } else { ShotsPanel(s: s) }
            case .shots: ShotsPanel(s: s)
            case .captions: CaptionsPanel(s: s).lit([.captions])
            case .music: MusicPanel(s: s).lit([.library])
            case .effects: EffectsPanel(s: s).lit([.filters, .effects, .transition])
            }
        }.environment(\.aim, s.aim)
        .frame(maxHeight: .infinity, alignment: .top).background(Ink.panel, ignoresSafeAreaEdges: []).clipped()
    }
}

private struct TabButton: View {
    let s: Session, tab: Session.Tab
    @State private var over = false
    private var act: Act? { switch tab { case .guide: nil; case .shots: .tabShots; case .captions: .tabCaptions; case .music: .tabMusic; case .effects: .tabEffects } }
    private var name: String { act?.title ?? (s.p.isPodcast ? Start.podcast : .vlog).title }
    private var icon: String { switch tab { case .guide: (s.p.isPodcast ? Start.podcast : .vlog).icon; case .shots: "photo.on.rectangle"; case .captions: "captions.bubble"; case .music: ToolGroup.sound.icon; case .effects: Tool.effects.icon } }
    /// The color its tools have in the bar.
    private var tint: Color { switch tab { case .guide: Ink.pick; case .shots: Ink.text; case .captions: Ink.groupText; case .music: Ink.groupSound; case .effects: Ink.groupLook } }
    var body: some View {
        Button { s.tab = tab } label: {
            VStack(spacing: 5) {
                Image(systemName: icon).font(.system(size: 14, weight: .medium)).frame(height: 17).foregroundStyle(s.tab == tab ? tint : tint.opacity(0.75))
                Text(name).font(.system(size: 12, weight: .medium)).lineLimit(1)
            }
            .foregroundStyle(s.tab == tab ? Ink.text : Ink.soft).frame(maxWidth: .infinity).frame(height: 50)
            .background(RoundedRectangle(cornerRadius: 8).fill(s.tab == tab ? Ink.raised : over ? Ink.control : .clear)).contentShape(Rectangle())
        }.buttonStyle(.plain).onHover { over = $0 }.help(act?.hint() ?? L("What to do, one after another", "Co udělat, jedno po druhém")).accessibilityLabel(name).accessibilityAddTraits(s.tab == tab ? .isSelected : [])
    }
}

/// The footage of the project: small pictures, the mouse over one plays through it, I and O pick a part.
struct ShotsPanel: View {
    let s: Session
    static let asList = "macShotsList"
    @AppStorage(asList) private var list = false
    private var used: Set<String> { s.p.mediaFiles }

    var body: some View {
        let more = AtHand.Folder.allCases.reduce(0) { $0 + (s.count($1) ?? 0) }
        let used = used, shown = s.shown, some = s.filter.isOn || !s.looked.isEmpty, n = s.shots.filter { used.contains($0.file) }.count, all = Tongue.count(s.shots.count, ("shot", "shots"), ("záběr", "záběry", "záběrů"))
        VStack(spacing: 0) {
            HStack(spacing: 2) {
                ViewThatFits(in: .horizontal) {
                    // (a search that found something only among the things of every project)
                    if some, shown.isEmpty, more > 0 { Text(L("Found: \(more)", "Nalezeno: \(more)")) }
                    else { Text(s.shots.isEmpty ? L("No footage yet", "Zatím žádné záběry") : some ? L("\(shown.count) of \(all)", "\(shown.count) z \(all)") : all + L(", \(n) in the video", ", ve videu \(n)")) }
                    Text(s.shots.isEmpty ? L("No footage yet", "Zatím žádné záběry") : some ? L("\(shown.count) of \(s.shots.count)", "\(shown.count) z \(s.shots.count)") : all)
                }.font(.system(size: 12, weight: .medium)).foregroundStyle(Ink.soft).lineLimit(1).frame(maxWidth: .infinity, alignment: .leading)
                if s.shots.count > 1 { OrderMenu(s: s) }
                if !s.shots.isEmpty {
                    Button { list.toggle() } label: { Image(systemName: list ? "square.grid.2x2" : "list.bullet") }.buttonStyle(Plain(bare: true))
                        .help(list ? L("Pictures", "Náhledy") : L("List", "Seznam")).accessibilityLabel(list ? L("Pictures", "Náhledy") : L("List", "Seznam"))
                }
                Button { FromPhotos.shared.open() } label: { Image(systemName: Act.photos.icon) }.buttonStyle(Plain(bare: true)).help(Act.photos.title).accessibilityLabel(Act.photos.title)
                Button { s.chooseFiles() } label: { Label(L("Add", "Přidat"), systemImage: "plus") }.buttonStyle(Plain()).help(Act.add.hint()).padding(.leading, 4)
            }.padding(.horizontal, 12).padding(.bottom, 8)
            if !s.shots.isEmpty || !s.doc.shelf.folders.isEmpty || !s.looked.isEmpty { ShelfTools(s: s) }
            FilterRow(s: s, used: used)
            PreparingRow(s: s)
            if shown.isEmpty, s.isNarrow, AtHand.Folder.allCases.allSatisfy({ s.count($0) == nil }) {
                VStack(spacing: 12) {
                    Spacer()
                    Text(!s.looked.isEmpty ? L("Nothing here is called that.", "Nic se tak tu nejmenuje.") : s.filter.unused ? L("Everything of this kind is in the video already.", "Všechno z toho už ve videu je.") : L("Nothing of this kind is here.", "Nic takového tu není.")).font(.body13).foregroundStyle(Ink.soft).multilineTextAlignment(.center)
                    Button(L("Show everything", "Ukázat všechno")) { s.filter = ShotFilter(); s.looked = "" }.buttonStyle(Plain())
                    Spacer()
                }.padding(.horizontal, 40)
            } else {
                ShelfView(s: s, list: list, used: used)
                // (always there: one that came only with a selection covered what was just clicked)
                HStack(spacing: 6) {
                    Button(L("Insert", "Vložit")) { s.putPicked(.insert) }.buttonStyle(Main()).help(Act.insert.hint())
                    Button(L("On top", "Navrch")) { s.putPicked(.over) }.buttonStyle(Plain()).help(Act.over.hint())
                    Button(L("At the end", "Na konec")) { s.putPicked(.end) }.buttonStyle(Plain()).disabled(s.shelfPick.contains { s.area($0) == .gifs })
                    Spacer(minLength: 0)
                    PlaceMenu(s: s)
                }.disabled(s.shelfPick.isEmpty).padding(.horizontal, 10).padding(.vertical, 8).overlay(alignment: .top) { Rectangle().fill(Ink.line).frame(height: 1) }
            }
        }
    }
}

/// In which order: by the time it was shot, by name, by length, and the other way round.
private struct OrderMenu: View {
    let s: Session
    var body: some View {
        let changed = s.order != .added || s.orderBack
        Menu {
            Picker("", selection: Binding { s.order } set: { s.order = $0 }) { ForEach(ShotOrder.allCases, id: \.self) { Text($0.title).tag($0) } }.pickerStyle(.inline).labelsHidden()
            Divider()
            Toggle(L("The other way round", "Obráceně"), isOn: Binding { s.orderBack } set: { s.orderBack = $0 })
            if !s.doc.shelf.folders.isEmpty {
                Divider()
                Button(L("Open all folders", "Otevřít všechny složky")) { s.shut = [] }
                Button(L("Close all folders", "Zavřít všechny složky")) { s.shut = Set(s.doc.shelf.folders.map(\.id)); s.shelfPick = s.shelfPick.filter { s.doc.shelf.place[$0] == nil } }
            }
        } label: { Image(systemName: "arrow.up.arrow.down").foregroundStyle(changed ? Ink.pick : Ink.soft) }
            .menuStyle(.button).menuIndicator(.hidden).buttonStyle(Plain(bare: true)).fixedSize()
            .help(L("Sort: ", "Řadit: ") + s.order.title + (s.orderBack ? L(", the other way round", ", obráceně") : "")).accessibilityLabel(L("Sort", "Řazení"))
    }
}

/// Which footage: only what is here can be picked.
private struct FilterRow: View {
    let s: Session, used: Set<String>
    var body: some View {
        let kinds = [Shot.Kind.video, .photo, .sound].filter { k in s.shots.contains { $0.kind == k } }, n = s.shots.filter { used.contains($0.file) }.count
        if s.filter.isOn || s.shots.count > 1 && (kinds.count > 1 || n > 0) {
            HStack(spacing: 4) {
                if kinds.count > 1 || s.filter.kind != nil {
                    chip(L("All", "Vše"), s.filter.kind == nil, ring: false) { s.filter.kind = nil }
                    ForEach(kinds, id: \.self) { k in chip(name(k), s.filter.kind == k) { s.filter.kind = s.filter.kind == k ? nil : k } }
                    Spacer(minLength: 0)
                } else { chip(L("All", "Vše"), !s.filter.unused, ring: false) { s.filter.unused = false } }
                if n > 0 || s.filter.unused { chip(L("Unused", "Nepoužité"), s.filter.unused) { s.filter.unused.toggle() }.help(L("Only what isn't in the video yet", "Jen to, co ještě není ve videu")) }
                Spacer(minLength: 0).layoutPriority(-1)
            }.padding(.horizontal, 12).padding(.bottom, 10)
        }
    }
    private func name(_ k: Shot.Kind) -> String { switch k { case .video: L("Video", "Video"); case .photo: L("Photos", "Fotky"); case .sound: L("Sound", "Zvuk") } }
    /// `ring`: it hides something now, so it has to be noticed.
    private func chip(_ name: String, _ on: Bool, ring: Bool = true, _ go: @escaping () -> Void) -> some View {
        Button(action: go) {
            Text(name).font(.system(size: 12)).foregroundStyle(on ? Ink.text : Ink.soft).lineLimit(1).fixedSize().padding(.horizontal, 9).frame(height: 24)
                .background(Capsule().fill(on ? Ink.raised : Ink.control)).overlay(Capsule().stroke(on && ring ? Ink.pick.opacity(0.6) : .clear)).contentShape(Capsule())
        }.buttonStyle(.plain).accessibilityAddTraits(on ? .isSelected : [])
    }
}

@MainActor
private func click(_ s: Session, _ shot: Shot) {
    let m = NSEvent.modifierFlags.union(NSApp.currentEvent?.modifierFlags ?? [])
    Keys.leaveText()
    s.picked = []
    // (footage of the project and things of every project are selected apart)
    let area = s.area(shot.file), near = s.shelfPick.allSatisfy { s.area($0) == area }
    guard near else { s.shelfPick = [shot.file]; return }
    if m.contains(.command) { if s.shelfPick.contains(shot.file) { s.shelfPick.remove(shot.file) } else { s.shelfPick.insert(shot.file) }; return }
    if m.contains(.shift) {
        let all = area == .mine ? s.ownShown : s.laid()
        if let a = all.firstIndex(where: { s.shelfPick.contains($0.file) }), let b = all.firstIndex(where: { $0.file == shot.file }) {
            s.shelfPick.formUnion(all[min(a, b)...max(a, b)].map(\.file))
            return
        }
    }
    s.shelfPick = [shot.file]
}

@MainActor
private func provider(_ s: Session, _ shot: Shot) -> NSItemProvider {
    let all = s.meant(shot).map(\.file)
    return Held.take(s.area(shot.file) == .project ? .files(all) : .always, all)
}

/// What hangs on the mouse while it is dragged.
private struct Carry: View {
    let s: Session, shot: Shot
    var body: some View {
        let n = s.meant(shot).count
        HStack(spacing: 8) {
            ShotPicture(shot: shot, at: shot.from ?? min(1, shot.length / 2)).frame(width: 64, height: 40).clipShape(RoundedRectangle(cornerRadius: 5))
            Text(n > 1 ? Tongue.count(n, ("shot", "shots"), ("záběr", "záběry", "záběrů")) : shot.name).font(.system(size: 12, weight: .semibold)).foregroundStyle(Ink.text).lineLimit(1)
        }.padding(6).frame(maxWidth: 240).background(RoundedRectangle(cornerRadius: 8).fill(Ink.raised))
    }
}

/// Where the selected footage belongs.
private struct PlaceMenu: View {
    let s: Session
    var body: some View {
        let some = s.projectPick, places = Set(some.map { s.doc.shelf.place[$0] })
        Menu {
            Button(L("New folder with the selected (\(some.count))", "Nová složka z vybraných (\(some.count))")) { s.newFolder(with: some) }
            MoveMenu(s: s, now: places.count == 1 ? places.first! : nil, files: some) { s.move(Array(some), to: $0) }
            Divider()
            Button(L("Add to My things", "Přidat do Mých věcí")) { s.toMine(s.laid(true).filter { some.contains($0.file) }) }
        } label: { Image(systemName: "folder") }
            .menuStyle(.button).menuIndicator(.hidden).buttonStyle(Plain(bare: true)).fixedSize().disabled(some.isEmpty).help(L("Put the selected into a folder", "Dát vybrané do složky")).accessibilityLabel(L("Into a folder", "Do složky"))
    }
}

private struct ShotMenu: View {
    let s: Session, shot: Shot
    var body: some View { if s.area(shot.file) == .mine { OwnMenu(s: s, shot: shot) } else { menu } }
    @ViewBuilder private var menu: some View {
        let all = s.meant(shot), n = all.count, files = Set(all.map(\.file)), places = Set(all.map { s.doc.shelf.place[$0.file] })
        Button(n > 1 ? L("Insert \(n) at the playhead", "Vložit na playhead (\(n))") : L("Insert at the playhead", "Vložit na playhead")) { s.put(all, at: s.stage.time, how: .insert) }
        if shot.kind != .sound { Button(Act.over.title) { s.put(all, at: s.stage.time, how: .over) } }
        if shot.from != nil || shot.to != nil { Button(L("Use all of it", "Použít celý")) { s.update(shot.file) { $0.from = nil; $0.to = nil } } }
        Divider()
        if n == 1 {
            Button(L("Rename (Enter)", "Přejmenovat (Enter)")) { s.naming = shot.file }
            if let was = shot.original { Button(L("Back to the name \(was)", "Zpátky na název \(was)")) { s.rename(shot.file, "") } }
        }
        Button(n > 1 ? L("New folder with the selected (\(n))", "Nová složka z vybraných (\(n))") : L("New folder with it", "Nová složka s ním")) { s.newFolder(with: files) }
        MoveMenu(s: s, now: places.count == 1 ? places.first! : nil, files: files) { s.move(all.map(\.file), to: $0) }
        Button(n > 1 ? L("Add to My things (\(n))", "Přidat do Mých věcí (\(n))") : L("Add to My things", "Přidat do Mých věcí")) { s.toMine(all) }
        if all.contains(where: { $0.kind != .sound && $0.clip?.loop == nil }) { Button(all.contains { $0.kind == .video } ? L("Make a GIF of it…", "Udělat z toho GIF…") : n > 1 ? L("Make a GIF of \(n) pictures…", "Udělat GIF z obrázků (\(n))…") : L("Make a sticker of it…", "Udělat z toho samolepku…")) { s.makeGif(of: all) } }
        if n > 1 { Button(L("Sort the selected (\(n))…", "Roztřídit vybrané (\(n))…")) { s.sort(files) } }
        Divider()
        if let r = Grants.shared.bad[shot.file] {
            if r == .locked, let t = Grants.troubles(Grants.shared.bad).first(where: { $0.files.contains(shot.file) }) { Button(L("Allow the folder…", "Povolit složku…")) { Grants.shared.allow(t) } }
            else { Button(L("Find the file…", "Najít soubor…")) { s.find(shot.file) } }
        }
        Button(L("Show in Finder", "Ukázat ve Finderu")) { NSWorkspace.shared.activateFileViewerSelecting([Paths.mediaURL(shot.file).resolvingSymlinksInPath()]) }
        Button(n > 1 ? L("Take \(n) out of the project", "Vyřadit z projektu (\(n))") : L("Take it out of the project", "Vyřadit z projektu")) { s.forget(files) }
    }
}

struct ShotCell: View {
    let s: Session, shot: Shot, used: Bool
    @State private var at: Double?
    /// Since when the mouse is over it.
    @State private var from: Date?
    @State private var width: CGFloat = 100
    var body: some View {
        let bad = Grants.shared.bad[shot.file], picked = s.shelfPick.contains(shot.file), isGif = shot.clip?.loop != nil
        VStack(alignment: .leading, spacing: 4) {
            ShotPicture(shot: shot, at: at ?? shot.from ?? min(1, shot.length / 2))
                .overlay { if isGif, let from { MovingGif(shot: shot, from: from) } }
                .frame(maxWidth: .infinity).frame(height: 62).clipped()
                .overlay(alignment: .bottomLeading) { marks }
                .overlay(alignment: .topTrailing) {
                    if used { Image(systemName: "checkmark").font(.system(size: 8, weight: .heavy)).foregroundStyle(Ink.onLime).frame(width: 16, height: 16).background(Circle().fill(Ink.lime)).padding(5) }
                }
                .overlay(alignment: .topLeading) {
                    if from != nil {
                        Button { s.put([shot], at: s.stage.time, how: .insert) } label: { Image(systemName: "plus").font(.system(size: 11, weight: .bold)).foregroundStyle(.white).frame(width: 20, height: 20).background(Circle().fill(.black.opacity(0.65))) }
                            .buttonStyle(.plain).padding(4).help(Act.insert.hint(L("Into the video at the playhead", "Do videa na playhead"))).accessibilityLabel(L("Insert", "Vložit"))
                    }
                }
                .overlay { if let bad { ZStack { Color.black.opacity(0.65); Image(systemName: bad.icon).foregroundStyle(Ink.warn) } } }
                .clipShape(RoundedRectangle(cornerRadius: 7))
                .overlay(RoundedRectangle(cornerRadius: 7).stroke(picked ? Ink.pick : Ink.line, lineWidth: picked ? 2 : 1))
                .background(GeometryReader { g in Color.clear.onAppear { width = g.size.width }.onChange(of: g.size.width) { _, w in width = w } })
                .mouseOver { from = $0 ? Date() : nil }
                .onContinuousHover { h in if case .active(let p) = h, shot.kind != .photo { at = shot.length * Double(min(max(0, p.x / width), 1)); Hovered.shot = (shot.file, at!) } else { at = nil; Hovered.shot = nil } }
            if s.naming == shot.file { NameField(name: shot.name) { s.rename(shot.file, $0) } stop: { s.naming = nil }.padding(.top, -4) } else { HStack(spacing: 4) {
                Text(shot.name).lineLimit(1).truncationMode(.middle).foregroundStyle(Ink.text)
                Spacer(minLength: 0)
                if isGif { Text("GIF").foregroundStyle(Ink.faint) } else if shot.kind == .photo { Image(systemName: "photo").foregroundStyle(Ink.faint) } else { Text((at ?? ((shot.to ?? shot.length) - (shot.from ?? 0))).clock).foregroundStyle(Ink.faint).monospacedDigit() }
            }.font(.system(size: 11)) }
        }
        .contentShape(Rectangle())
        .onTapGesture(count: 2) { s.put([shot], at: s.stage.time, how: .insert) }
        .simultaneousGesture(TapGesture().onEnded { click(s, shot) })
        .onDrag { provider(s, shot) } preview: { Carry(s: s, shot: shot) }
        .contextMenu { ShotMenu(s: s, shot: shot) }.help(shot.about)
        .accessibilityElement(children: .combine).accessibilityLabel(shot.name)
    }
    /// Where the mouse is, and the picked part.
    private var marks: some View {
        ZStack(alignment: .bottomLeading) {
            if shot.from != nil || shot.to != nil {
                let a = (shot.from ?? 0) / shot.length, b = (shot.to ?? shot.length) / shot.length
                Rectangle().fill(Ink.lime).frame(width: max(3, width * (b - a)), height: 3).offset(x: width * a)
            }
            if let at { Rectangle().fill(.white).frame(width: 1.5, height: 62).offset(x: width * at / max(0.01, shot.length)) }
        }
    }
}

/// The footage under the mouse: I and O mark its part.
@MainActor enum Hovered { static var shot: (file: String, at: Double)? }

/// A sound is known by ear: a button over its sign plays it.
struct PlaySound: View {
    let file: String, over: Bool
    var body: some View {
        let on = Listen.shared.on == file
        if over || on {
            Button { Listen.shared.toggle(file) { Paths.mediaURL(file) } } label: {
                ZStack(alignment: .bottomLeading) {
                    Ink.raised
                    Image(systemName: on ? "stop.fill" : "play.fill").font(.system(size: 11)).foregroundStyle(on ? Ink.pick : Ink.text).frame(maxWidth: .infinity, maxHeight: .infinity)
                    if on { GeometryReader { g in Rectangle().fill(Ink.pick).frame(width: g.size.width * Listen.shared.part, height: 2).frame(maxHeight: .infinity, alignment: .bottom) } }
                }.contentShape(Rectangle())
            }.buttonStyle(.plain).help(on ? L("Stop", "Zastavit") : L("Listen", "Poslechnout")).accessibilityLabel(on ? L("Stop", "Zastavit") : L("Listen", "Poslechnout"))
        }
    }
}

struct ShotRow: View {
    let s: Session, shot: Shot, used: Bool
    @State private var over = false
    var body: some View {
        let picked = s.shelfPick.contains(shot.file)
        HStack(spacing: 9) {
            ShotPicture(shot: shot, at: shot.from ?? min(1, shot.length / 2)).frame(width: 46, height: 28)
                .overlay { if shot.kind == .sound { PlaySound(file: shot.file, over: over) } }.clipShape(RoundedRectangle(cornerRadius: 4))
            if s.naming == shot.file { NameField(name: shot.name) { s.rename(shot.file, $0) } stop: { s.naming = nil } } else { Text(shot.name).font(.system(size: 12.5)).lineLimit(1).truncationMode(.middle) }
            Spacer(minLength: 0)
            if let r = Grants.shared.bad[shot.file] { Image(systemName: r.icon).foregroundStyle(Ink.warn) }
            if s.order == .taken, let d = shot.taken { Text(d.short).font(.system(size: 11).monospacedDigit()).foregroundStyle(Ink.faint).lineLimit(1) }
            if used { Image(systemName: "checkmark").font(.system(size: 9, weight: .bold)).foregroundStyle(Ink.pick) }
            if shot.clip?.loop != nil { Text("GIF").font(.system(size: 11)).foregroundStyle(Ink.faint) } else if shot.kind == .photo { Image(systemName: "photo").font(.system(size: 11)).foregroundStyle(Ink.faint) } else { Text(shot.long).font(.system(size: 11.5).monospacedDigit()).foregroundStyle(Ink.faint) }
        }
        .padding(.horizontal, 7).frame(height: 36).onHover { over = $0 }
        .background(RoundedRectangle(cornerRadius: 6).fill(picked ? Ink.raised : .clear)).contentShape(Rectangle())
        .onTapGesture(count: 2) { s.put([shot], at: s.stage.time, how: .insert) }
        .simultaneousGesture(TapGesture().onEnded { click(s, shot) })
        .onDrag { provider(s, shot) } preview: { Carry(s: s, shot: shot) }
        .contextMenu { ShotMenu(s: s, shot: shot) }.help(shot.about)
        .accessibilityElement(children: .combine).accessibilityLabel(shot.name)
    }
}

private extension Date {
    var short: String { formatted(Date.FormatStyle(locale: Locale(identifier: Tongue.czech ? "cs" : "en")).day().month(.defaultDigits).hour().minute()) }
}
extension Shot {
    /// How long the used part is. A sound of a second and a half is not "0:01".
    var long: String {
        let t = (to ?? length) - (from ?? 0)
        return kind == .sound && t < 9.95 ? max(0.1, t).formatted(.number.precision(.fractionLength(1)).locale(Locale(identifier: Tongue.czech ? "cs" : "en"))) + " s" : t.clock
    }
}
private extension Shot {
    /// For the mouse that waits over it.
    @MainActor var about: String {
        let came = original.map { L("Came as ", "Původně ") + $0 }, shot = taken.map { L("Shot ", "Natočeno ") + $0.short }
        return [name, came, shot, kind == .photo ? nil : length.clock, Grants.shared.bad[file]?.why].compactMap { $0 }.joined(separator: "\n")
    }
}
