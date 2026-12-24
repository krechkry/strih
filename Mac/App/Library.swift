import SwiftUI
@testable import Bombocut

// The sound library in the panel Sound, the same list and the same order as on the iPhone (the curator's, from its manifest).
// First tiles of all categories, then the sounds of one of them grouped by kind.

/// Free music and sounds that come with the app, the person's own files, and one button that levels it all.
struct MusicPanel: View {
    let s: Session
    @ObservedObject private var lib = SoundLibrary.shared
    @AppStorage("macLibrary") private var kind = SoundLibrary.Tab.sfx.rawValue
    @State private var category: String?
    @State private var likes = false
    @State private var search = ""
    @State private var asking = false
    private var tab: SoundLibrary.Tab { kind == SoundLibrary.Tab.music.rawValue ? .music : .sfx }

    /// The whole list. Its server sometimes answers with an empty file and goes on sending it over the same connection,
    /// so the next tries go over new ones (a second library over the same folder has its own).
    private func getList() async {
        guard !asking else { return }
        asking = true
        defer { asking = false }
        await lib.refresh()
        for wait in [0.4, 1.2, 3] where !lib.haveFullList {
            do { try await Task.sleep(for: .seconds(wait)) } catch { return }
            let again = SoundLibrary()
            await again.refresh()
            if again.haveFullList { lib.loadLocal() }
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            VStack(spacing: 8) {
                Choice(pick: Binding { tab } set: { if $0 != tab { kind = $0.rawValue; category = nil } }, all: [(.music, loc("Music")), (.sfx, loc("Sound effects"))], wide: true)
                HStack(spacing: 6) {
                    HStack(spacing: 5) {
                        Image(systemName: "magnifyingglass").font(.system(size: 11)).foregroundStyle(Ink.faint)
                        TextField("", text: $search, prompt: Text(L("Search", "Hledat")).foregroundStyle(Ink.soft)).textFieldStyle(.plain).font(.system(size: 12.5)).onExitCommand { App.delegate.window?.makeFirstResponder(nil) }
                        if !search.isEmpty { Button { search = "" } label: { Image(systemName: "xmark.circle.fill").font(.system(size: 11)).foregroundStyle(Ink.faint) }.buttonStyle(.plain).accessibilityLabel(L("Clear", "Smazat hledání")) }
                    }.padding(.horizontal, 8).frame(height: 28).background(RoundedRectangle(cornerRadius: 7).fill(Ink.back)).overlay(RoundedRectangle(cornerRadius: 7).stroke(Ink.line))
                    Button { likes.toggle() } label: { Image(systemName: likes ? "heart.fill" : "heart").foregroundStyle(likes ? Ink.pick : Ink.soft) }.buttonStyle(Plain(on: likes))
                        .help(L("Only the liked ones", "Jen oblíbené")).accessibilityLabel(loc("Liked")).accessibilityAddTraits(likes ? .isSelected : [])
                    Button { s.chooseSound() } label: { Label(L("My file", "Můj soubor"), systemImage: "plus") }.buttonStyle(Plain()).help(L("Music or a sound from this Mac", "Hudba nebo zvuk z tohohle Macu"))
                }
                if category != nil || likes || !search.isEmpty { chips }
            }.padding(.horizontal, 12).padding(.bottom, 8)
            if category == nil, !likes, search.isEmpty, !lib.categories(tab).isEmpty { tiles } else { list }
            if s.p.audio.contains(where: { !$0.isOff }) || s.p.footage.count > 1 { LevelBar(s: s) }
        }
        .task { await getList() }
        .onDisappear { Listen.shared.stop() }
    }

    // MARK: Categories

    private var chips: some View {
        ScrollViewReader { r in
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 5) {
                    chip(nil).id("")
                    ForEach(lib.categories(tab), id: \.self) { chip($0).id($0) }
                }
            }.onChange(of: category, initial: true) { _, c in r.scrollTo(c ?? "", anchor: .center) }
        }
    }
    private func chip(_ c: String?) -> some View {
        let on = category == c
        return Button { category = c } label: {
            HStack(spacing: 5) {
                Image(systemName: c.map(lib.icon(category:)) ?? "square.grid.2x2").font(.system(size: 10.5, weight: .medium))
                Text(c.map(lib.categoryName) ?? loc("All")).font(.system(size: 12))
            }.foregroundStyle(on ? Ink.text : Ink.soft).padding(.horizontal, 9).frame(height: 24)
                .background(Capsule().fill(on ? Ink.raised : Ink.control)).contentShape(Capsule())
        }.buttonStyle(.plain).accessibilityAddTraits(on ? .isSelected : [])
    }

    private var tiles: some View {
        ScrollView {
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 132), spacing: 8)], spacing: 8) {
                ForEach(lib.categories(tab), id: \.self) { c in CategoryTile(lib: lib, id: c, count: lib.list(tab, category: c, search: "").count) { category = c } }
            }.padding(.horizontal, 12).padding(.vertical, 2)
            VStack(alignment: .leading, spacing: 0) { rest; free }.padding(.horizontal, 6).padding(.bottom, 10)
        }
    }

    // MARK: Sounds

    private var list: some View {
        let some = lib.list(tab, category: category, search: search, likedOnly: likes), gone = likes && search.isEmpty && category == nil ? lib.goneLiked : []
        return ScrollView {
            LazyVStack(alignment: .leading, spacing: 1) {
                if some.isEmpty, gone.isEmpty {
                    Text(likes && search.isEmpty ? L("Click the heart on a sound and it stays here.", "Klikni u zvuku na srdíčko a zůstane tady.") : loc("Nothing found."))
                        .font(.body13).foregroundStyle(Ink.soft).multilineTextAlignment(.center).frame(maxWidth: .infinity).padding(.top, 60).padding(.horizontal, 30)
                }
                if likes { ForEach(some) { SoundRow(s: s, lib: lib, item: $0) } } else {
                    ForEach(lib.sections(some, category: category)) { g in
                        if let t = g.title {
                            HStack(spacing: 6) {
                                if let i = icon(g) { Image(systemName: i).font(.system(size: 10.5, weight: .medium)).foregroundStyle(Ink.groupSound).frame(width: 14) }
                                Text(t).font(.system(size: 12, weight: .medium)).foregroundStyle(Ink.soft)
                            }.padding(.leading, 8).padding(.top, 10).padding(.bottom, 4).accessibilityElement(children: .combine).accessibilityAddTraits(.isHeader)
                        }
                        ForEach(g.items) { SoundRow(s: s, lib: lib, item: $0, kind: category == nil && !search.isEmpty) }
                    }
                }
                ForEach(gone, id: \.id) { GoneRow(lib: lib, id: $0.id, title: $0.title) }
                rest
                if !some.isEmpty { free }
            }.padding(.horizontal, 8).padding(.bottom, 10)
        }.id("\(kind)\(category ?? "")\(likes)")   // (another category begins at its top)
    }
    private func icon(_ g: SoundLibrary.Section) -> String? {
        guard let x = g.items.first else { return nil }
        if category != nil, let sub = x.subtype { return lib.icon(category: x.category, subtype: sub) }
        return lib.icon(category: x.category)
    }

    /// Only what is inside the app is here yet.
    @ViewBuilder private var rest: some View {
        if !lib.haveFullList, !likes {
            HStack(spacing: 8) {
                if asking { ProgressView().controlSize(.mini) }
                Text(asking ? L("Getting the rest…", "Načítám zbytek…") : L("The rest comes from the internet and I can't reach it now.", "Zbytek se bere z internetu a teď se k němu nedostanu.")).font(.small).foregroundStyle(Ink.soft).fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
                if !asking { Button(L("Try again", "Zkusit znovu")) { Task { await getList() } }.buttonStyle(Plain()) }
            }.padding(8).padding(.top, 4)
        }
    }
    private var free: some View {
        Text(L("Everything here is free to use, also in videos you earn from. No credits needed.", "Všechno tady můžeš použít zadarmo, i ve videích, na kterých vyděláváš. Autora uvádět nemusíš."))
            .font(.small).foregroundStyle(Ink.faint).fixedSize(horizontal: false, vertical: true).padding(8).padding(.top, 8)
    }
}

/// A category: its sign, its name, how many sounds and what kinds of them.
private struct CategoryTile: View {
    let lib: SoundLibrary, id: String, count: Int, go: () -> Void
    @State private var over = false
    var body: some View {
        let kinds = lib.category(id)?.subtypes?.map(\.displayName) ?? []
        Button(action: go) {
            VStack(alignment: .leading, spacing: 5) {
                HStack(spacing: 7) {
                    Image(systemName: lib.icon(category: id)).font(.system(size: 14, weight: .medium)).foregroundStyle(Ink.groupSound).frame(width: 19)
                    Text(lib.categoryName(id)).font(.system(size: 12.5, weight: .semibold)).foregroundStyle(Ink.text).lineLimit(1).minimumScaleFactor(0.8)
                }.frame(height: 18)
                Text(([String(format: loc("Sounds: %lld"), count)] + kinds).joined(separator: ", ")).font(.system(size: 11)).foregroundStyle(Ink.faint).lineLimit(2).multilineTextAlignment(.leading)
                Spacer(minLength: 0)
            }.padding(9).frame(maxWidth: .infinity, alignment: .topLeading).frame(height: 70)
                .background(RoundedRectangle(cornerRadius: 9).fill(over ? Ink.raised : Ink.control)).overlay(RoundedRectangle(cornerRadius: 9).stroke(Ink.line)).contentShape(Rectangle())
        }.buttonStyle(.plain).onHover { over = $0 }.help(kinds.joined(separator: ", ")).accessibilityLabel(lib.categoryName(id))
    }
}

private struct SoundRow: View {
    let s: Session
    @ObservedObject var lib: SoundLibrary
    let item: LibraryItem
    /// Its kind is written under it (in a category the title over it says so).
    var kind = true
    @State private var over = false
    @State private var tells = false
    var body: some View {
        let plays = Listen.shared.on == item.id, busy = lib.downloading.contains(item.id), liked = lib.isLiked(item)
        HStack(spacing: 9) {
            Button { Listen.shared.toggle(item.id) { try await lib.file(item) } } label: {
                ZStack {
                    RoundedRectangle(cornerRadius: 6).fill(plays ? Ink.lime : Ink.control)
                    if busy { ProgressView().controlSize(.mini) } else {
                        // (what kind of a sound it is, and under the mouse what a click does)
                        Image(systemName: plays ? "stop.fill" : over ? "play.fill" : lib.icon(item)).font(.system(size: 12, weight: .medium)).foregroundStyle(plays ? Ink.onLime : over ? Ink.text : Ink.soft)
                    }
                }.frame(width: 30, height: 30)
            }.buttonStyle(.plain).accessibilityLabel((plays ? L("Stop", "Zastavit") : L("Play", "Pustit")) + " " + item.displayTitle)
            VStack(alignment: .leading, spacing: 1) {
                Text(item.displayTitle).font(.system(size: 12.5)).foregroundStyle(Ink.text).lineLimit(1)
                HStack(spacing: 5) {
                    Text(under).font(.system(size: 11).monospacedDigit()).foregroundStyle(Ink.faint).lineLimit(1)
                    if !busy, lib.localFile(item) == nil { Image(systemName: "icloud.and.arrow.down").font(.system(size: 9.5)).foregroundStyle(Ink.faint).help(L("Comes from the internet when you play or add it", "Stáhne se, až ho pustíš nebo přidáš")).accessibilityLabel(loc("Not downloaded")) }
                    if item.mayGetFlagged { Image(systemName: "exclamationmark.triangle").font(.system(size: 9.5)).foregroundStyle(Ink.warn).help(loc("Platforms may flag it by mistake")).accessibilityLabel(loc("Platforms may flag it by mistake")) }
                }
            }
            Spacer(minLength: 0)
            if over || tells { Button { tells = true } label: { Image(systemName: "info.circle").foregroundStyle(Ink.soft) }.buttonStyle(.plain).help(L("Who made it and the license", "Autor a licence")).accessibilityLabel(loc("License")).popover(isPresented: $tells, arrowEdge: .trailing) { SoundInfo(item: item) } }
            if over || liked || tells {
                Button { lib.toggleLike(item) } label: { Image(systemName: liked ? "heart.fill" : "heart").foregroundStyle(liked ? Ink.pick : Ink.soft) }.buttonStyle(.plain).help(loc(liked ? "Unlike" : "Like")).accessibilityLabel(loc(liked ? "Unlike" : "Like") + " " + item.displayTitle)
            }
            Button { s.add(item) } label: { Image(systemName: "plus") }.buttonStyle(Plain(bare: !over)).help(item.isMusic ? L("Add to the video", "Do videa") : L("Add to the video at the playhead", "Do videa na playhead")).accessibilityLabel(L("Add", "Přidat") + " " + item.displayTitle)
        }
        .padding(.leading, 6).padding(.trailing, 4).frame(height: 40)
        .background(alignment: .leading) {
            ZStack(alignment: .leading) {
                RoundedRectangle(cornerRadius: 7).fill(over || plays ? Ink.control.opacity(0.6) : .clear)
                if plays { GeometryReader { g in Ink.raised.frame(width: g.size.width * Listen.shared.part) }.clipShape(RoundedRectangle(cornerRadius: 7)) }
            }
        }
        .contentShape(Rectangle()).mouseOver { over = $0 }
        .onTapGesture(count: 2) { s.add(item) }
        .onDrag { NSItemProvider(object: PanelDrag.text(.sound, item.id) as NSString) }
        .accessibilityElement(children: .contain).accessibilityLabel(item.displayTitle)
    }
    private var under: String {
        [item.isMusic || !kind ? nil : lib.subtypeName(item) ?? lib.categoryName(item.category), item.duration < 10 ? item.duration.secs : item.duration.clock, item.isMusic ? item.bpm.map { "\(Int($0.rounded())) BPM" } : nil].compactMap { $0 }.joined(separator: ", ")
    }
}

/// A liked sound that left the library: it can't be played any more, the heart takes it away.
private struct GoneRow: View {
    let lib: SoundLibrary, id: String, title: String?
    var body: some View {
        HStack(spacing: 9) {
            RoundedRectangle(cornerRadius: 6).fill(Ink.control).frame(width: 30, height: 30).overlay { Image(systemName: "speaker.slash").font(.system(size: 12)).foregroundStyle(Ink.faint) }
            VStack(alignment: .leading, spacing: 1) {
                Text(title ?? loc("Sound")).font(.system(size: 12.5)).foregroundStyle(Ink.soft).lineLimit(1)
                Text(loc("No longer in the library")).font(.system(size: 11)).foregroundStyle(Ink.faint)
            }
            Spacer(minLength: 0)
            Button { lib.forget(id) } label: { Image(systemName: "heart.fill").foregroundStyle(Ink.faint) }.buttonStyle(.plain).help(loc("Unlike")).accessibilityLabel(loc("Unlike"))
        }.padding(.leading, 6).padding(.trailing, 12).frame(height: 40)
    }
}

/// Where a sound comes from and why it may be used.
private struct SoundInfo: View {
    let item: LibraryItem
    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            Text(item.displayTitle).font(.system(size: 13.5, weight: .semibold))
            line("License", item.licenseName)
            line("Author", item.author)
            if let p = item.pack { line("Pack", p) }
            if let c = item.checked { line("Checked", c) }
            if let u = URL(string: item.source) { Button(loc("Source page")) { NSWorkspace.shared.open(u) }.buttonStyle(Plain()).help(u.absoluteString) }
            if item.mayGetFlagged { note("This piece is public domain, so you may use it. Famous classical music is still sometimes flagged by platform bots (Content ID and similar) by mistake; you can dispute such a claim.").foregroundStyle(Ink.warn) }
            note("CC0 and public domain: free to use in your videos, also commercially, no credits needed.").foregroundStyle(Ink.soft)
        }.padding(14).frame(width: 280, alignment: .leading)
    }
    private func note(_ t: String) -> some View { Text(loc(t)).font(.small).fixedSize(horizontal: false, vertical: true) }
    private func line(_ a: String, _ b: String) -> some View {
        HStack(alignment: .top, spacing: 8) { Text(loc(a)).foregroundStyle(Ink.soft).frame(width: 62, alignment: .leading); Text(b).foregroundStyle(Ink.text).textSelection(.enabled) }.font(.system(size: 12))
    }
}
