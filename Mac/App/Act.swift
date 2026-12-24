import AppKit
import SwiftUI
@testable import Bombocut

/// Everything that has a key or a place in the menu: one list for the menu bar, the keyboard and the table of shortcuts.
@MainActor
enum Act: String, CaseIterable {
    // the project
    case new, open, add, export, projects
    // editing
    case undo, redo, cut, copy, paste, split, delete, deleteClose, selectAll, copyStyle, pasteStyle
    case trimStart, trimEnd, trimStart2, trimEnd2, nudgeBack, nudgeOn, trackUp, trackDown, duplicate, keyframe, insert, overwrite, over, off, text
    // playing
    case play, back, stop, forth, stepBack, stepOn, cutBack, cutOn, toStart, toEnd, markIn, markOut, markNone
    // the view
    case fit, bigger, smaller, snap, close, full, wholePicture, tabShots, tabCaptions, tabMusic, tabEffects
    case keys, settings

    enum Part: CaseIterable { case project, edit, clip, play, view }

    var part: Part {
        switch self {
        case .new, .open, .add, .export, .projects: .project
        case .undo, .redo, .cut, .copy, .paste, .delete, .deleteClose, .selectAll, .copyStyle, .pasteStyle: .edit
        case .split, .trimStart, .trimEnd, .trimStart2, .trimEnd2, .nudgeBack, .nudgeOn, .trackUp, .trackDown, .duplicate, .keyframe, .insert, .overwrite, .over, .off, .text: .clip
        case .play, .back, .stop, .forth, .stepBack, .stepOn, .cutBack, .cutOn, .toStart, .toEnd, .markIn, .markOut, .markNone: .play
        case .fit, .bigger, .smaller, .snap, .close, .full, .wholePicture, .tabShots, .tabCaptions, .tabMusic, .tabEffects, .keys, .settings: .view
        }
    }

    var title: String {
        switch self {
        case .new: L("New project", "Nový projekt")
        case .open: L("Open footage…", "Otevřít záběry…")
        case .add: L("Add footage…", "Přidat záběry…")
        case .export: L("Export…", "Export…")
        case .projects: L("Back to projects", "Zpátky na projekty")
        case .undo: L("Undo", "Krok zpět")
        case .redo: L("Redo", "Krok vpřed")
        case .split: L("Cut at the playhead", "Rozdělit na playheadu")
        case .delete: L("Delete", "Smazat")
        case .deleteClose: L("Delete and close the gap", "Smazat a zavřít mezeru")
        case .cut: L("Cut out", "Vyjmout")
        case .copy: L("Copy", "Kopírovat")
        case .paste: L("Paste", "Vložit")
        case .selectAll: L("Select all", "Vybrat všechno")
        case .copyStyle: L("Copy the look", "Kopírovat vzhled")
        case .pasteStyle: L("Paste the look", "Vložit vzhled")
        case .trimStart, .trimStart2: L("Start of the clip to the playhead", "Začátek klipu na playhead")
        case .trimEnd, .trimEnd2: L("End of the clip to the playhead", "Konec klipu na playhead")
        case .nudgeBack: L("Move a frame back", "Posunout o snímek zpátky")
        case .nudgeOn: L("Move a frame on", "Posunout o snímek dopředu")
        case .duplicate: Tool.duplicate.name
        case .trackUp: L("A track up", "O stopu výš")
        case .trackDown: L("A track down", "O stopu níž")
        case .keyframe: L("Add or remove a keyframe", "Přidat nebo smazat keyframe")
        case .insert: L("Insert at the playhead", "Vložit na playhead")
        case .overwrite: L("Overwrite at the playhead", "Přepsat na playheadu")
        case .over: L("Place on top", "Dát navrch, na vyšší stopu")
        case .off: L("Switch the clip off or on", "Vypnout nebo zapnout klip")
        case .text: L("Add a text", "Přidat text")
        case .play: L("Play or pause", "Přehrát nebo zastavit")
        case .back: L("Play backwards (again: faster)", "Přehrávat zpátky (znovu: rychleji)")
        case .stop: L("Stop", "Zastavit")
        case .forth: L("Play (again: faster)", "Přehrávat (znovu: rychleji)")
        case .stepBack: L("A frame back", "O snímek zpátky")
        case .stepOn: L("A frame on", "O snímek dopředu")
        case .cutBack: L("To the cut before", "Na předchozí střih")
        case .cutOn: L("To the next cut", "Na další střih")
        case .toStart: L("To the start", "Na začátek")
        case .toEnd: L("To the end", "Na konec")
        case .markIn: L("Mark the start of a part", "Začátek úseku")
        case .markOut: L("Mark the end of a part", "Konec úseku")
        case .markNone: L("Clear the marked part", "Zrušit úsek")
        case .fit: L("See the whole video", "Vidět celé video")
        case .bigger: L("Zoom in", "Přiblížit")
        case .smaller: L("Zoom out", "Oddálit")
        case .snap: L("Snapping", "Přichytávání")
        case .close: L("Close gaps", "Zavírat mezery")
        case .full: L("Full screen picture", "Obraz na celou obrazovku")
        case .wholePicture: L("Whole picture in the player", "Celý obraz v přehrávači")
        case .tabShots: L("Footage", "Záběry")
        case .tabCaptions: L("Captions", "Titulky")
        case .tabMusic: L("Music", "Hudba")
        case .tabEffects: L("Effects", "Efekty")
        case .keys: L("Keyboard shortcuts", "Klávesové zkratky")
        case .settings: L("Settings…", "Nastavení…")
        }
    }

    /// The key as a menu wants it.
    var key: String {
        func f(_ n: Int) -> String { String(UnicodeScalar(n)!) }
        return switch self {
        case .new: "n"
        case .open: "o"
        case .add: "i"
        case .export: "e"
        case .projects: "w"
        case .undo, .redo: "z"
        case .split: "b"
        case .delete, .deleteClose: "\u{8}"
        case .selectAll: "a"
        case .cut: "x"
        case .copy, .copyStyle: "c"
        case .paste, .pasteStyle: "v"
        case .trimStart: "["
        case .trimEnd: "]"
        case .trimStart2: "q"
        case .trimEnd2: "w"
        case .nudgeBack: ","
        case .nudgeOn: "."
        case .insert: f(NSF9FunctionKey)
        case .overwrite: f(NSF10FunctionKey)
        case .over: f(NSF12FunctionKey)
        case .off, .duplicate: "d"
        case .text: "t"
        case .play: " "
        case .back: "j"
        case .stop, .keyframe: "k"
        case .forth: "l"
        case .stepBack: f(NSLeftArrowFunctionKey)
        case .stepOn: f(NSRightArrowFunctionKey)
        case .cutBack, .trackUp: f(NSUpArrowFunctionKey)
        case .cutOn, .trackDown: f(NSDownArrowFunctionKey)
        case .toStart: f(NSHomeFunctionKey)
        case .toEnd: f(NSEndFunctionKey)
        case .markIn: "i"
        case .markOut: "o"
        case .markNone: "x"
        case .fit: "z"
        case .bigger: "+"
        case .smaller: "-"
        case .snap: "n"
        case .full: "f"
        case .wholePicture: "0"
        case .tabShots: "1"
        case .tabCaptions: "2"
        case .tabMusic: "3"
        case .tabEffects: "4"
        case .keys: "/"
        case .settings: ","
        case .close: ""
        }
    }

    var mods: NSEvent.ModifierFlags {
        switch self {
        case .new, .open, .add, .export, .projects, .undo, .cut, .copy, .paste, .split, .duplicate, .selectAll, .bigger, .smaller, .wholePicture, .tabShots, .tabCaptions, .tabMusic, .tabEffects, .keys, .settings: .command
        case .copyStyle, .pasteStyle: [.command, .option]
        case .redo: [.command, .shift]
        case .deleteClose, .trimStart, .trimEnd, .fit: .shift
        case .markNone, .trackUp, .trackDown, .keyframe: .option
        default: []
        }
    }

    /// The key as a person reads it.
    var keyName: String {
        var s = ""
        if mods.contains(.option) { s += "⌥" }
        if mods.contains(.shift) { s += "⇧" }
        if mods.contains(.command) { s += "⌘" }
        let names: [Act: String] = [.play: L("space", "mezerník"), .delete: "⌫", .deleteClose: "⌫", .insert: "F9", .overwrite: "F10", .over: "F12", .stepBack: "←", .stepOn: "→",
                                    .cutBack: "↑", .cutOn: "↓", .trackUp: "↑", .trackDown: "↓", .toStart: "Home", .toEnd: "End"]
        return s + (names[self] ?? key.uppercased())
    }

    private var s: Session? { if case .edit(let s) = Desk.shared.place { s } else { nil } }

    var isPossible: Bool {
        switch self {
        case .new, .open, .keys, .settings: true
        case .projects, .undo, .redo, .play, .export, .full:
            switch self {
            case .undo: Desk.shared.session.map { $0.canUndo && $0.export == nil } ?? false
            case .redo: Desk.shared.session.map { $0.canRedo && $0.export == nil } ?? false
            case .projects: Desk.shared.session.map { $0.export?.running != true } ?? false
            case .export: s.map { !$0.p.clips.isEmpty || !$0.p.overlays.isEmpty } ?? false
            default: Desk.shared.session != nil
            }
        case .delete, .deleteClose: s.map { !$0.picked.isEmpty || $0.range != nil || !$0.shelfPick.isEmpty } ?? false
        case .cut, .copy, .trackUp, .trackDown: s.map { !$0.picked.isEmpty } ?? false
        case .paste: s != nil && Session.clipping != nil
        case .insert, .overwrite, .over: s.map { !$0.shelfPick.isEmpty } ?? false
        case .keyframe: s.map { $0.keyed != nil || !$0.aimed.isEmpty } ?? false
        case .duplicate: s.map { s in s.kind != .none && s.kind != .words } ?? false
        case .pasteStyle: s != nil && Session.copied != nil
        default: s != nil
        }
    }
    var isOn: Bool {
        switch self { case .snap: s?.snapping == true; case .close: s?.closeGaps == true; default: false }
    }

    func run() {
        let desk = Desk.shared
        switch self {
        case .new: if desk.session != nil { desk.goHome() }; desk.begin(.blank, []); return
        case .open: desk.chooseAny(); return
        case .keys: desk.showsKeys.toggle(); return
        case .settings: desk.settings = desk.settings == nil ? .app : nil; return
        case .projects: desk.goHome(); return
        case .undo: desk.session?.undo(); return
        case .redo: desk.session?.redo(); return
        case .play: desk.session?.stage.toggle(); return
        default: break
        }
        guard let s else { return }
        switch self {
        case .add: s.chooseFiles()
        case .export: s.openExport()
        case .split: s.split()
        case .delete: s.shelfPick.isEmpty || !s.picked.isEmpty ? s.removePicked() : s.forget(s.shelfPick)
        case .deleteClose: s.removePicked(close: true)
        case .cut: s.cutPicked()
        case .copy: s.copyPicked()
        case .paste: s.paste()
        case .trackUp: s.shift(1)
        case .trackDown: s.shift(-1)
        case .selectAll: s.pickAll()
        case .copyStyle: s.copyLook()
        case .pasteStyle: s.pasteLook()
        case .trimStart, .trimStart2: s.trimHere(leading: true)
        case .trimEnd, .trimEnd2: s.trimHere(leading: false)
        case .nudgeBack: s.nudge(-1)
        case .nudgeOn: s.nudge(1)
        case .duplicate: s.duplicate()
        case .keyframe: s.toggleKey()
        case .insert: s.putPicked(.insert)
        case .overwrite: s.putPicked(.overwrite)
        case .over: s.putPicked(.over)
        case .off: s.toggleOff()
        case .text: s.addText()
        case .back: s.stage.shuttle(-1)
        case .stop: s.stage.shuttle(0)
        case .forth: s.stage.shuttle(1)
        case .stepBack: s.stage.step(-1)
        case .stepOn: s.stage.step(1)
        case .cutBack: s.jump(-1)
        case .cutOn: s.jump(1)
        case .toStart: s.stage.pause(); s.stage.seek(0)
        case .toEnd: s.stage.pause(); s.stage.seek(s.stage.length)
        // over a shot in the panel they pick its part, elsewhere a part of the video
        case .markIn: if let h = Hovered.shot { s.update(h.file) { $0.from = h.at; if let b = $0.to, b < h.at + 0.1 { $0.to = nil } } } else { s.mark(start: true) }
        case .markOut: if let h = Hovered.shot { s.update(h.file) { $0.to = h.at; if let a = $0.from, a > h.at - 0.1 { $0.from = nil } } } else { s.mark(start: false) }
        case .markNone: s.range = nil
        case .fit: s.zoom.fit()
        case .bigger: s.zoom.by(1.5)
        case .smaller: s.zoom.by(1 / 1.5)
        case .snap: s.snapping.toggle()
        case .close: s.closeGaps.toggle()
        case .full: s.fullPicture.toggle()
        case .wholePicture: s.lens.reset()
        case .tabShots: s.tab = .shots
        case .tabCaptions: s.tab = .captions
        case .tabMusic: s.tab = .music
        case .tabEffects: s.tab = .effects
        default: break
        }
    }
}

@MainActor
enum Keys {
    /// Text is being written: plain keys are letters.
    static var typing: Bool { NSApp.keyWindow?.firstResponder is NSText || App.delegate.window?.firstResponder is NSText }

    /// true: the key did something here.
    static func press(_ e: NSEvent) -> Bool {
        let mods = e.modifierFlags.intersection([.command, .option, .shift, .control])
        let desk = Desk.shared
        if e.keyCode == 53 {   // Esc: whatever is on top goes
            if desk.showsKeys { desk.showsKeys = false; return true }
            if desk.settings != nil { desk.settings = nil; return true }
            if let s = desk.session, s.showsClaude { withAnimation { s.showsClaude = false }; return true }
            if typing { return false }
            if desk.asked != nil || desk.reel != nil { desk.asked = nil; desk.reel = nil; return true }
            if let s = desk.session {
                if s.fullPicture { s.fullPicture = false; return true }
                if s.export != nil { if s.export?.running != true { s.export = nil }; return true }
                if s.inPicture != nil { s.inPicture = nil; return true }
                if !s.picked.isEmpty { s.picked = []; return true }
                if s.range != nil { s.range = nil; return true }
            }
            return false
        }
        // Enter: the crop is done
        if [36, 76].contains(e.keyCode), !typing, let s = desk.session, s.inPicture != nil, s.export == nil { s.inPicture = nil; return true }
        // with Cmd it comes through the menu
        guard !typing, !mods.contains(.command), !mods.contains(.control), desk.session?.export == nil, !desk.showsKeys, desk.settings == nil else { return false }
        guard var c = e.charactersIgnoringModifiers?.lowercased() else { return false }
        // the same physical keys on a Czech keyboard, where they write something else
        switch e.keyCode { case 33: c = "["; case 30: c = "]"; case 43: c = ","; case 47: c = "."; case 51: c = "\u{8}"; case 117: c = "\u{8}"; default: break }
        if e.keyCode == 117 { Act.deleteClose.run(); return Act.deleteClose.isPossible }
        for a in Act.allCases where !a.key.isEmpty && a.key == c && a.mods == mods {
            guard a.isPossible else { return false }
            a.run()
            return true
        }
        // a second set for hands used to Resolve
        if mods.isEmpty, c == "b" { Act.split.run(); return true }
        return false
    }
}

@MainActor
enum Menus {
    static func build() {
        let main = NSMenu()
        func menu(_ title: String, _ items: [NSMenuItem]) {
            let top = NSMenuItem(), m = NSMenu(title: title)
            items.forEach(m.addItem)
            top.submenu = m
            main.addItem(top)
        }
        func plain(_ t: String, _ s: Selector?, _ k: String = "", _ mods: NSEvent.ModifierFlags = .command) -> NSMenuItem {
            let i = NSMenuItem(title: t, action: s, keyEquivalent: k)
            i.keyEquivalentModifierMask = mods
            return i
        }
        func act(_ a: Act) -> NSMenuItem {
            // (a letter with Shift has to be written as a capital here)
            let capital = a.mods.contains(.shift) && a.key.first?.isLetter == true
            let i = NSMenuItem(title: a.title, action: #selector(AppDelegate.act), keyEquivalent: capital ? a.key.uppercased() : a.key)
            i.keyEquivalentModifierMask = capital ? a.mods.subtracting(.shift) : a.mods
            if SelfDrive.on { i.allowsAutomaticKeyEquivalentLocalization = false }   // the walk types by letters, not by keys
            i.target = App.delegate
            i.representedObject = a.rawValue
            return i
        }
        let line = { NSMenuItem.separator() }
        menu("Bombocut", [
            plain(L("About Bombocut", "O aplikaci Bombocut"), #selector(NSApplication.orderFrontStandardAboutPanel(_:))), line(), act(.settings), line(),
            plain(L("Hide Bombocut", "Skrýt Bombocut"), #selector(NSApplication.hide), "h"),
            plain(L("Hide others", "Skrýt ostatní"), #selector(NSApplication.hideOtherApplications), "h", [.command, .option]), line(),
            plain(L("Quit Bombocut", "Ukončit Bombocut"), #selector(NSApplication.terminate), "q"),
        ])
        menu(L("File", "Soubor"), [act(.new), act(.open), line(), act(.add), act(.export), Glance.item(), line(), act(.projects)])
        menu(L("Edit", "Úpravy"), [
            act(.undo), act(.redo), line(),
            // (a text that is being written takes these for itself, otherwise they come to AppDelegate, see below)
            plain(Act.cut.title, #selector(NSText.cut(_:)), "x"), plain(Act.copy.title, #selector(NSText.copy(_:)), "c"), plain(Act.paste.title, #selector(NSText.paste(_:)), "v"), line(),
            act(.copyStyle), act(.pasteStyle), line(), act(.delete), act(.deleteClose), act(.selectAll),
        ])
        menu(L("Clip", "Klip"), [act(.split), act(.trimStart), act(.trimEnd), line(), act(.nudgeBack), act(.nudgeOn), act(.trackUp), act(.trackDown), act(.duplicate), act(.keyframe), act(.off), line(), act(.text), line()] + ToolMenu.items() + [line(), act(.insert), act(.overwrite), act(.over)])
        menu(L("Play", "Přehrávání"), [act(.play), act(.back), act(.stop), act(.forth), line(), act(.stepBack), act(.stepOn), act(.cutBack), act(.cutOn), act(.toStart), act(.toEnd),
                                       line(), act(.markIn), act(.markOut), act(.markNone)])
        let looks = NSMenuItem(title: L("Appearance", "Vzhled"), action: nil, keyEquivalent: ""), lm = NSMenu()
        for l in Look.allCases {
            let i = ClosureItem(l.title) { Look.current = l }
            i.on = { Look.current == l }
            lm.addItem(i)
        }
        looks.submenu = lm
        menu(L("View", "Zobrazení"), [act(.tabShots), act(.tabCaptions), act(.tabMusic), act(.tabEffects), line(), act(.fit), act(.bigger), act(.smaller), line(), act(.snap), act(.close), line(), looks, act(.full), act(.wholePicture),
                                      plain(L("Full screen window", "Okno na celou obrazovku"), #selector(NSWindow.toggleFullScreen), "f", [.command, .control])])
        menu(L("Window", "Okno"), [plain(L("Minimize", "Minimalizovat"), #selector(NSWindow.performMiniaturize), "m"), plain(L("Zoom", "Zvětšit"), #selector(NSWindow.performZoom)),
                                   plain(L("Close window", "Zavřít okno"), #selector(NSWindow.performClose), "w", [.command, .shift])])
        menu(L("Help", "Nápověda"), [act(.keys)])
        NSApp.mainMenu = main
        NSApp.windowsMenu = main.items[main.items.count - 2].submenu
        NSApp.helpMenu = main.items.last?.submenu
    }
}

/// Cut, copy and paste for the timeline, when no text is being written.
extension AppDelegate {
    @objc func cut(_ x: Any?) { Act.cut.run() }
    @objc func copy(_ x: Any?) { Act.copy.run() }
    @objc func paste(_ x: Any?) { Act.paste.run() }
    static let clippings: [Selector: Act] = [#selector(NSText.cut(_:)): .cut, #selector(NSText.copy(_:)): .copy, #selector(NSText.paste(_:)): .paste]
}

/// A menu item that does what its closure says.
final class ClosureItem: NSMenuItem, NSMenuItemValidation {
    private let go: () -> Void
    var on: (() -> Bool)?
    var can: (() -> Bool)?
    init(_ title: String, key: String = "", _ go: @escaping () -> Void) {
        self.go = go
        super.init(title: title, action: #selector(run), keyEquivalent: key)
        target = self
    }
    required init(coder: NSCoder) { fatalError() }
    @objc private func run() { go() }
    func validateMenuItem(_ i: NSMenuItem) -> Bool { state = on?() == true ? .on : .off; return can?() ?? true }
}

struct KeysCard: View {
    let desk: Desk
    private let columns: [[(String, [Act])]] = [
        [(L("Playing", "Přehrávání"), [.play, .back, .stop, .forth, .stepBack, .stepOn, .cutBack, .cutOn]), (L("View", "Zobrazení"), [.fit, .bigger, .smaller, .snap, .full, .wholePicture])],
        [(L("Editing", "Střih"), [.split, .delete, .deleteClose, .trimStart, .trimEnd, .nudgeBack, .nudgeOn, .trackUp, .trackDown, .cut, .copy, .paste, .off, .text, .markIn, .markOut]), (L("From the footage", "Ze záběrů"), [.insert, .overwrite, .over])],
    ]
    var body: some View {
        Card(width: 780) { desk.showsKeys = false } content: {
            VStack(alignment: .leading, spacing: 20) {
                Text(Act.keys.title).font(.system(size: 20, weight: .bold))
                HStack(alignment: .top, spacing: 36) {
                    ForEach(columns.indices, id: \.self) { c in
                        VStack(alignment: .leading, spacing: 20) {
                            ForEach(columns[c].indices, id: \.self) { g in
                                VStack(alignment: .leading, spacing: 8) {
                                    Text(columns[c][g].0).font(.system(size: 12, weight: .semibold)).foregroundStyle(Ink.soft)
                                    ForEach(columns[c][g].1, id: \.self) { a in
                                        HStack {
                                            Text(a.title).font(.body13)
                                            Spacer()
                                            Text(a.keyName).font(.system(size: 12, weight: .medium)).padding(.horizontal, 7).frame(minWidth: 26).frame(height: 21)
                                                .background(RoundedRectangle(cornerRadius: 5).fill(Ink.control)).overlay(RoundedRectangle(cornerRadius: 5).stroke(Ink.line))
                                        }
                                    }
                                }
                            }
                        }.frame(maxWidth: .infinity)
                    }
                }
            }.padding(30)
        }
    }
}
