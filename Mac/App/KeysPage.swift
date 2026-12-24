import AppKit
import SwiftUI
import UniformTypeIdentifiers
@testable import Bombocut

/// All keys in Settings: whose hands they are for, and every one can be changed.
struct KeysPage: View {
    @State private var map = Keys.map
    @State private var asked = ""
    /// The command whose key is being set.
    @State private var waits: Command?
    @State private var watch: Any?
    /// What came of the last change.
    @State private var said: (String, bad: Bool)?
    /// More presets than one in the file.
    @State private var found: [Keymap.Preset] = []

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Choice(pick: Binding { map.base } set: { b in stop(); found = []; said = nil; map = Keymap(base: b); Keys.map = map },
                       all: [(.bombocut, "Bombocut"), (.resolve, L("As in DaVinci Resolve", "Jako v DaVinci Resolve")), (.premiere, L("As in Premiere Pro", "Jako v Premiere Pro"))])
                Spacer()
                Button(L("From DaVinci…", "Načíst z DaVinci…")) { load() }.buttonStyle(Plain()).help(L("Your own keyboard preset of DaVinci Resolve on this Mac", "Tvoje vlastní předvolba kláves z DaVinci Resolve na tomhle Macu"))
            }
            if !found.isEmpty {
                VStack(alignment: .leading, spacing: 6) {
                    Text(L("Which one?", "Kterou?")).font(.small).foregroundStyle(Ink.soft)
                    HStack { ForEach(found, id: \.name) { p in Button(p.name) { take(p) }.buttonStyle(Plain()) } }
                }
            }
            HStack(spacing: 8) {
                Image(systemName: "magnifyingglass").font(.system(size: 12)).foregroundStyle(Ink.faint)
                TextField("", text: $asked, prompt: Text(L("Find a command", "Najít příkaz")).foregroundStyle(Ink.soft)).textFieldStyle(.plain).font(.body13).accessibilityLabel(L("Find a command", "Najít příkaz"))
            }.padding(.horizontal, 10).frame(height: 30).background(RoundedRectangle(cornerRadius: 8).fill(Ink.back)).overlay(RoundedRectangle(cornerRadius: 8).stroke(Ink.line))
            Text(said?.0 ?? L("Click a command and press the key you want.", "Klikni na příkaz a zmáčkni klávesu, jakou chceš.")).font(.small).foregroundStyle(said.map { $0.bad ? Ink.warn : Ink.text } ?? Ink.soft).lineLimit(2)
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 0) {
                    ForEach(shown, id: \.0) { name, some in
                        Text(name).font(.system(size: 12, weight: .semibold)).foregroundStyle(Ink.soft).padding(.top, 14).padding(.bottom, 4)
                        ForEach(some, id: \.self) { line($0) }
                    }
                }.padding(.trailing, 14)
            }.frame(height: 380)
            HStack {
                Text(L("You don't need any key: \(Act.find.keyName) finds everything.", "Klávesy nejsou nutné, všechno najde \(Act.find.keyName).")).font(.small).foregroundStyle(Ink.faint)
                Spacer()
                Button(L("Undo my changes", "Zrušit moje změny")) { stop(); said = nil; map.own = [:]; Keys.map = map }.buttonStyle(Plain()).disabled(map.own.isEmpty)
            }
        }
        .onDisappear { stop() }
    }

    private var shown: [(String, [Command])] {
        let words = Search.asked(asked)
        guard !words.isEmpty else { return Command.groups }
        return Command.groups.compactMap { g, all in
            let some = all.filter { Search.rank(title: $0.title, words: $0.words, note: g, words) != nil }
            return some.isEmpty ? nil : (g, some)
        }
    }

    private func line(_ c: Command) -> some View {
        let keys = map.table[c.id] ?? [], on = waits == c
        return HStack(spacing: 5) {
            if on {
                Text(c.title).font(.body13)
                Spacer()
                Text(L("Press a key", "Zmáčkni klávesu")).font(.system(size: 12, weight: .medium)).foregroundStyle(Ink.pick).padding(.horizontal, 8).frame(height: 22)
                    .overlay(RoundedRectangle(cornerRadius: 5).stroke(Ink.pick))
                if !keys.isEmpty { Button(L("No key", "Bez klávesy")) { set(nil, c) }.buttonStyle(Plain(bare: true)) }
                Button { stop() } label: { Image(systemName: "xmark") }.buttonStyle(Plain(bare: true)).accessibilityLabel(L("Cancel", "Zrušit"))
            } else {
                Button { start(c) } label: {
                    HStack(spacing: 5) {
                        Text(c.title).font(.body13)
                        Spacer()
                        ForEach(keys, id: \.self) { k in cap(k.name) }
                        if keys.isEmpty { cap("+").opacity(0.5) }
                    }.contentShape(Rectangle())
                }.buttonStyle(.plain).accessibilityLabel(c.title + " " + keys.map(\.name).joined(separator: " "))
            }
        }.frame(height: 30).overlay(alignment: .bottom) { Rectangle().fill(Ink.line.opacity(0.6)).frame(height: 1) }
    }
    private func cap(_ t: String) -> some View {
        Text(t).font(.system(size: 12, weight: .medium)).padding(.horizontal, 7).frame(minWidth: 26).frame(height: 21)
            .background(RoundedRectangle(cornerRadius: 5).fill(Ink.control)).overlay(RoundedRectangle(cornerRadius: 5).stroke(Ink.line))
    }

    // MARK: Setting one

    private func start(_ c: Command) {
        stop()
        App.delegate.window?.makeFirstResponder(nil)
        waits = c
        said = nil
        // before the menus: a key with Cmd would do its thing there
        watch = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { e in MainActor.assumeIsolated { press(e) } ? nil : e }
        Keys.catching = press
    }
    private func stop() {
        if let watch { NSEvent.removeMonitor(watch) }
        (watch, waits) = (nil, nil)
        Keys.catching = nil
    }
    private func press(_ e: NSEvent) -> Bool {
        guard let c = waits else { return false }
        if e.keyCode == 53 { stop(); return true }
        guard let k = Stroke.set(by: e) else { return true }
        if k.isTaken { said = (L("\(k.name) belongs to the system.", "\(k.name) patří systému."), true) } else { set(k, c) }
        return true
    }
    private func set(_ k: Stroke?, _ c: Command) {
        stop()
        let other = map.set(k, for: c.id).flatMap(Command.init)
        Keys.map = map
        said = other.map { o in
            let left = map.table[o.id]?.first?.name
            return (left.map { L("“\(o.title)” had it, now it has \($0).", "Měl ji příkaz „\(o.title)“, teď má \($0).") } ?? L("“\(o.title)” had it, now it has no key.", "Měl ji příkaz „\(o.title)“, teď je bez klávesy."), false)
        }
    }

    // MARK: From DaVinci

    private func load() {
        stop()
        let o = NSOpenPanel()
        o.allowedContentTypes = [.xml]
        // (inside the sandbox the home folder is another one)
        let home = getpwuid(getuid()).flatMap { String(validatingCString: $0.pointee.pw_dir) } ?? NSHomeDirectory()
        o.directoryURL = URL(fileURLWithPath: home + "/Library/Preferences/Blackmagic Design/DaVinci Resolve", isDirectory: true)
        o.message = L("Pick keyboard.preset.xml, DaVinci keeps your keys in it. If it isn't there, save your keys in DaVinci as a preset first.", "Vyber soubor keyboard.preset.xml, DaVinci v něm má tvoje klávesy. Když tam není, ulož si nejdřív v DaVinci klávesy jako předvolbu.")
        o.prompt = L("Load", "Načíst")
        guard o.runModal() == .OK, let u = o.url else { return }
        read(u)
    }
    func read(_ u: URL) {
        guard let all = (try? Data(contentsOf: u)).flatMap(Keymap.resolvePresets), all.contains(where: { !$0.keys.isEmpty }) else {
            said = (L("There are no DaVinci keys in this file.", "V tomhle souboru klávesy z DaVinci nejsou."), true)
            return
        }
        if all.count == 1 { take(all[0]) } else { found = all }
    }
    private func take(_ p: Keymap.Preset) {
        found = []
        map = Keymap(base: .resolve, own: p.keys)
        Keys.map = map
        said = (L("Loaded: \(p.name), \(p.keys.count) commands", "Načteno: \(p.name), \(Tongue.count(p.keys.count, ("", ""), ("příkaz", "příkazy", "příkazů")))"), false)
    }
}
