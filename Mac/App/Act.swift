import AppKit
import SwiftUI
@testable import Bombocut

/// Everything that has a key or a place in the menu: one list for the menu bar, the keyboard and the table of shortcuts.
@MainActor
enum Act: String, CaseIterable {
    // the project
    case new, open, openFile, add, photos, newFolder, sortShots, export, saveFile, projects
    // editing
    case undo, redo, cut, copy, paste, split, delete, deleteClose, selectAll, copyStyle, pasteStyle, tidy, videoPart, guessParts, chapters
    case trimStart, trimEnd, nudgeBack, nudgeOn, trackUp, trackDown, duplicate, keyframe, slip, insert, overwrite, over, off, text, stack, unstack
    // playing
    case play, back, stop, forth, stepBack, stepOn, cutBack, cutOn, toStart, toEnd, markIn, markOut, markNone
    // the view
    case fit, bigger, smaller, pictures, picHigher, picLower, soundHigher, soundLower, evenTracks, snap, close, allKeys, full, wholePicture, tabShots, tabCaptions, tabMusic, tabEffects
    case keys, settings, find

    enum Part: CaseIterable {
        case project, edit, clip, play, view
        var name: String {
            switch self { case .project: L("File", "Soubor"); case .edit: L("Edit", "Upravit"); case .clip: ToolGroup.cut.name; case .play: L("Playing", "Přehrávání"); case .view: L("View", "Zobrazení") }
        }
    }

    var part: Part {
        switch self {
        case .new, .open, .openFile, .add, .photos, .newFolder, .sortShots, .export, .saveFile, .projects: .project
        case .undo, .redo, .cut, .copy, .paste, .delete, .deleteClose, .selectAll, .copyStyle, .pasteStyle, .tidy, .videoPart, .guessParts, .chapters: .edit
        case .split, .trimStart, .trimEnd, .nudgeBack, .nudgeOn, .trackUp, .trackDown, .duplicate, .keyframe, .slip, .insert, .overwrite, .over, .off, .text, .stack, .unstack: .clip
        case .play, .back, .stop, .forth, .stepBack, .stepOn, .cutBack, .cutOn, .toStart, .toEnd, .markIn, .markOut, .markNone: .play
        case .fit, .bigger, .smaller, .pictures, .picHigher, .picLower, .soundHigher, .soundLower, .evenTracks, .snap, .close, .allKeys, .full, .wholePicture, .tabShots, .tabCaptions, .tabMusic, .tabEffects, .keys, .settings, .find: .view
        }
    }
    /// A sign beside it in Find.
    var icon: String {
        switch self {
        case .new: "plus"; case .openFile, .saveFile: "doc"; case .photos: "photo.on.rectangle.angled"; case .open, .add, .newFolder: "folder.badge.plus"; case .sortShots: "wand.and.stars"; case .export: "square.and.arrow.up"; case .projects: "chevron.left"
        case .undo: "arrow.uturn.backward"; case .redo: "arrow.uturn.forward"; case .delete, .deleteClose: "trash"; case .cut: "scissors"; case .copy, .copyStyle: "doc.on.doc"; case .paste, .pasteStyle: "doc.on.clipboard"
        case .tidy: "square.3.layers.3d"
        case .stack: Tool.stack.icon; case .unstack: Tool.unstack.icon
        case .videoPart: "rectangle.split.3x1"; case .guessParts: "text.magnifyingglass"; case .chapters: "list.number"
        case .keyframe, .allKeys: "diamond"; case .slip: "arrow.left.and.line.vertical.and.arrow.right"; case .trackUp: "arrow.up"; case .trackDown: "arrow.down"; case .settings: "gearshape"; case .keys: "keyboard"
        case .pictures: "photo.on.rectangle"; case .picHigher, .soundHigher: "arrow.up.and.down"; case .picLower, .soundLower: "arrow.down.and.line.horizontal.and.arrow.up"; case .evenTracks: "arrow.counterclockwise"
        case .fit, .bigger, .smaller: "arrow.left.and.right"; case .full, .wholePicture: "arrow.up.left.and.arrow.down.right"
        default: part == .play ? "play" : part == .clip ? "scissors" : "macwindow"
        }
    }
    /// Other words people look for it by.
    var words: String {
        switch self {
        case .export: "render save share video ulozit hotove sdilet mp4"
        case .openFile: "bbc import project file iphone android soubor projekt"
        case .saveFile: "bbc share backup send project file iphone sdilet zaloha poslat soubor projekt"
        case .photos: "photos library icloud iphone import fotky knihovna fotografie nahrat"
        case .add, .open: "import media footage video nahrat vlozit"
        case .newFolder: "bin media pool kos slozky footage zabery usporadat"
        case .sortShots: "organize sort clean up bins folders rename sounds roztridit uklidit slozky prejmenovat zvuky media pool"
        case .keyframe: "animate animation animace pohyb klicovy snimek"
        case .slip: "trim edit mode content inside obsah uvnitr posunout zaber"
        case .allKeys: "keyframes show timeline klicove snimky ukazat"
        case .copyStyle, .pasteStyle: "style attributes adjustments effects speed keyframes vlastnosti upravy barvy styl efekty rychlost"
        case .snap: "magnet snap pritahovat"
        case .pictures: "previews images film strip color timeline nahledy obrazky barvy klipy"
        case .picHigher, .picLower: "video track height size bigger smaller vyska stopy velikost obraz zvetsit zmensit"
        case .soundHigher, .soundLower: "audio track height size bigger smaller vyska stopy velikost zvuk vlna zvetsit zmensit"
        case .evenTracks: "reset default track height divider vychozi vyska stop cara puvodni"
        case .close: "ripple gaps diry"
        case .tidy: "clean up arrange organize sort tracks layers colors srovnat usporadat seradit poradek stopy vrstvy barvy"
        case .videoPart: "section chapter intro end sekce kapitola uvod zaver nova"
        case .guessParts: "sections chapters suggest detect sekce kapitoly navrhnout poznat rozdelit video"
        case .chapters: "youtube timestamps description sections kapitoly popis casy sekce"
        case .markIn: "in point range"; case .markOut: "out point range"
        case .off: "hide disable skryt"
        case .keys: "keyboard hotkeys klavesnice"
        case .stack: Tool.stack.words; case .unstack: Tool.unstack.words
        case .settings: "preferences language dark light jazyk tmavy svetly"
        case .full: "fullscreen"
        default: ""
        }
    }
    /// What it waits for when it can't be used.
    var missing: String {
        switch self {
        case .undo, .redo: L("Nothing to go back to", "Není kam")
        case .pasteStyle, .paste: L("Copy something first", "Nejdřív něco zkopíruj")
        case .insert, .overwrite, .over: L("Select footage on the left", "Vyber záběr vlevo")
        case .export: L("The video is empty", "Video je prázdné")
        case .videoPart: L("The video is empty", "Video je prázdné")
        case .guessParts: s?.p.parts != nil ? L("The video already has parts", "Video už části má") : L("The video is empty", "Video je prázdné")
        case .chapters: L("Add parts of the video first", "Nejdřív přidej části videa")
        case .tidy: L("There is only one track", "Je tu jen jedna stopa")
        case .stack: s?.whyNoStack ?? ""
        case .unstack: L("Select a Stack", "Vyber skupinu")
        default: L("Select something", "Něco vyber")
        }
    }

    var title: String {
        switch self {
        case .new: L("New project", "Nový projekt")
        case .open: L("Open footage…", "Otevřít záběry…")
        case .openFile: L("Open a project from a file…", "Otevřít projekt ze souboru…")
        case .saveFile: L("Save the project as a file…", "Uložit projekt jako soubor…")
        case .add: L("Add footage…", "Přidat záběry…")
        case .photos: L("Add from Photos…", "Přidat z Fotek…")
        case .newFolder: L("New folder in Media", "Nová složka v Médiích")
        case .sortShots: L("Sort the footage into folders…", "Roztřídit záběry do složek…")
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
        case .copyStyle: L("Copy attributes", "Kopírovat vlastnosti")
        case .pasteStyle: L("Paste attributes…", "Vložit vlastnosti…")
        case .tidy: L("Tidy up the tracks", "Uklidit stopy")
        case .videoPart: L("New part from the playhead", "Nová část od playheadu")
        case .guessParts: L("Suggest the parts of the video", "Navrhnout části videa")
        case .chapters: L("Copy chapters for YouTube", "Kopírovat kapitoly pro YouTube")
        case .trimStart: L("Start of the clip to the playhead", "Začátek klipu na playhead")
        case .trimEnd: L("End of the clip to the playhead", "Konec klipu na playhead")
        case .nudgeBack: L("Move one frame back", "Posunout o snímek zpátky")
        case .nudgeOn: L("Move one frame forward", "Posunout o snímek dopředu")
        case .duplicate: Tool.duplicate.name
        case .stack: L("Make a Stack", "Seskupit")
        case .unstack: L("Take the Stack apart", "Odskupit")
        case .trackUp: L("Move up a track", "O stopu výš")
        case .trackDown: L("Move down a track", "O stopu níž")
        case .keyframe: L("Add or remove a keyframe", "Přidat nebo smazat keyframe")
        case .slip: L("Slip: move what plays inside a clip", "Slip: posouvat obsah uvnitř klipu")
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
        case .markNone: L("Clear the marks", "Zrušit označení")
        case .fit: L("See the whole video", "Vidět celé video")
        case .bigger: L("Zoom in", "Přiblížit")
        case .smaller: L("Zoom out", "Oddálit")
        case .pictures: L("Thumbnails on clips", "Náhledy na klipech")
        case .picHigher: L("Higher picture tracks", "Vyšší obrazové stopy")
        case .picLower: L("Lower picture tracks", "Nižší obrazové stopy")
        case .soundHigher: L("Higher sound tracks", "Vyšší zvukové stopy")
        case .soundLower: L("Lower sound tracks", "Nižší zvukové stopy")
        case .evenTracks: L("Usual track heights", "Vrátit výchozí výšky stop")
        case .snap: L("Snapping", "Přichytávání")
        case .close: L("Close gaps", "Zavírat mezery")
        case .allKeys: L("Keyframes on all clips", "Keyframy na všech klipech")
        case .full: L("Full screen picture", "Obraz na celou obrazovku")
        case .wholePicture: L("Whole picture in the player", "Celý obraz v přehrávači")
        case .tabShots: L("Media", "Média")
        case .tabCaptions: L("Captions", "Titulky")
        case .tabMusic: ToolGroup.sound.name
        case .tabEffects: Tool.effects.name
        case .keys: L("Keyboard shortcuts", "Klávesové zkratky")
        case .settings: L("Settings…", "Nastavení…")
        case .find: L("Find a function…", "Najít funkci…")
        }
    }

    /// Its keys, the first one is shown in the menus (see `Keymap`).
    var strokes: [Stroke] { Keys.table[rawValue] ?? [] }
    /// The key as a person reads it.
    var keyName: String { strokes.first?.name ?? "" }
    /// What a button says when the mouse waits over it. `t`: other words than its name.
    func hint(_ t: String? = nil) -> String { [t ?? title, keyName].filter { !$0.isEmpty }.joined(separator: "  ") }

    private var s: Session? { if case .edit(let s) = Desk.shared.place { s } else { nil } }

    var isPossible: Bool {
        switch self {
        case .new, .open: true
        case .photos: Desk.shared.session?.isCovered != true && FromPhotos.shared.coming == nil
        case .openFile: Desk.shared.session?.isCovered != true && ProjectFiles.shared.work == nil
        case .saveFile: Desk.shared.session.map { !$0.isCovered } == true && ProjectFiles.shared.work == nil
        case .keys, .settings, .find: Desk.shared.session?.isCovered != true
        case .projects, .undo, .redo, .play, .export, .full:
            switch self {
            case .undo: Desk.shared.session.map { $0.canUndo && !$0.isCovered } ?? false
            case .redo: Desk.shared.session.map { $0.canRedo && !$0.isCovered } ?? false
            case .projects: Desk.shared.session.map { $0.export?.running != true } ?? false
            case .export: s.map { !$0.p.clips.isEmpty || !$0.p.overlays.isEmpty } ?? false
            default: Desk.shared.session != nil
            }
        case .delete, .deleteClose: s.map { !$0.picked.isEmpty || $0.range != nil || $0.hasShelfPick } ?? false
        case .cut, .copy, .trackUp, .trackDown: s.map { !$0.picked.isEmpty } ?? false
        case .paste: s != nil && (Session.clipping != nil || Elsewhere.now != nil)
        case .insert, .overwrite, .over: s.map { !$0.shelfPick.isEmpty } ?? false
        case .sortShots: s.map { !$0.shots.isEmpty && !$0.isCovered } ?? false
        case .keyframe: s.map { $0.keyed != nil || !$0.atHand.isEmpty } ?? false
        case .duplicate: s?.why(.duplicate) == nil && s != nil
        case .stack: s.map { $0.whyNoStack == nil } ?? false
        case .unstack: s.map { !$0.pickedStacks.isEmpty || $0.stackAround != nil } ?? false
        case .pasteStyle: s != nil && Session.worn != nil
        case .videoPart: s.map { $0.p.duration > 0 } ?? false
        case .guessParts: s.map { $0.p.duration > 0 && $0.p.parts == nil } ?? false
        case .chapters: s?.p.parts != nil
        case .tidy: s.map { !$0.p.overlays.isEmpty || !$0.p.audio.isEmpty } ?? false
        default: s != nil
        }
    }
    /// The name with what it will do now: with nothing selected some of them work on the marked part.
    var titleNow: String {
        guard let s, s.picked.isEmpty, s.pickedCut == nil, s.part != nil, !s.hasShelfPick || self != .delete else { return title }
        return switch self {
        case .delete: L("Delete the marked part", "Smazat označený úsek")
        case .deleteClose: L("Delete the marked part and close the gap", "Smazat označený úsek a zavřít mezeru")
        case .off: L("Switch off or on the clips in the marked part", "Vypnout nebo zapnout klipy v označeném úseku")
        case .pasteStyle: title + L(" on the marked part", " na označený úsek")
        default: title
        }
    }
    var isOn: Bool {
        switch self { case .snap: s?.snapping == true; case .close: s?.closeGaps == true; case .slip: s?.slipping == true; case .allKeys: s?.allKeys == true; case .pictures: TrackLook.shared.pictures; default: false }
    }

    func run() {
        let desk = Desk.shared
        Keys.keepWriting()
        switch self {
        case .new: if desk.session != nil { desk.goHome() }; desk.begin(.blank, []); return
        case .open: desk.chooseAny(); return
        case .openFile: ProjectFiles.shared.choose(); return
        case .photos: FromPhotos.shared.open(); return
        case .saveFile: if let s = desk.session { ProjectFiles.shared.save([s.doc.project]) }; return
        case .keys: desk.settings = desk.settings == .keys ? nil : .keys; return
        case .find: desk.finder = desk.finder == nil ? Finder(s) : nil; return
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
        case .newFolder: s.newFolder(with: s.projectPick)
        case .sortShots: s.sort(s.projectPick)
        case .export: s.openExport()
        case .split: s.split()
        // (held down it deletes once: after a keyframe the clip would go)
        case .delete where NSApp.currentEvent.map { $0.type == .keyDown && $0.isARepeat } ?? false: break
        case .delete where s.picked.isEmpty && !s.folderPick.isEmpty: s.remove(folders: s.folderPick)
        case .delete: s.shelfPick.isEmpty || !s.picked.isEmpty ? s.removePicked() : s.removeShelfPick()
        case .deleteClose: s.removePicked(close: true)
        case .cut: s.cutPicked()
        case .copy: s.copyPicked()
        case .paste: s.paste()
        case .trackUp: s.shift(1)
        case .trackDown: s.shift(-1)
        // (in the panel when something is selected there, on the timeline otherwise)
        case .selectAll: if s.tab == .shots, s.picked.isEmpty, s.hasShelfPick { s.pickShelf() } else { s.pickAll() }
        case .copyStyle: s.copyLook()
        case .pasteStyle: s.pasteLook()
        case .trimStart: s.trimHere(leading: true)
        case .trimEnd: s.trimHere(leading: false)
        case .nudgeBack: s.nudge(-1)
        case .nudgeOn: s.nudge(1)
        case .duplicate: s.useAnywhere(.duplicate)
        case .stack: s.stackUp()
        case .unstack: s.unstack()
        case .keyframe: s.toggleKey()
        case .slip: s.slipping.toggle()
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
        case .pictures: TrackLook.shared.pictures.toggle()
        case .picHigher: s.zoom.view?.grow(sound: false, by: 1.25)
        case .picLower: s.zoom.view?.grow(sound: false, by: 1 / 1.25)
        case .soundHigher: s.zoom.view?.grow(sound: true, by: 1.25)
        case .soundLower: s.zoom.view?.grow(sound: true, by: 1 / 1.25)
        case .evenTracks: s.zoom.view?.even()
        case .snap: s.snapping.toggle()
        case .close: s.closeGaps.toggle()
        case .tidy: s.tidy()
        case .videoPart: s.addPart()
        case .guessParts: s.guessParts()
        case .chapters: s.copyChapters()
        case .allKeys: s.allKeys.toggle()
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
    static var typing: Bool { field != nil }
    private static var field: NSText? { (NSApp.keyWindow?.firstResponder as? NSText) ?? App.delegate.window?.firstResponder as? NSText }

    /// What is being written on the right and may not be in the project yet. It is kept before anything else is done, so
    /// a number or a word is never lost. `leaves`: a click elsewhere ends it (a number), words are written on.
    struct Writing { let id: UUID, leaves: Bool, keep: () -> Void }
    static var writing: Writing?
    static func keepWriting() { writing?.keep() }
    static func wrote(_ id: UUID) { if writing?.id == id { writing = nil } }
    /// A click came at this place of the window.
    static func clicked(_ at: NSPoint, in w: NSWindow) {
        guard let x = writing, let t = w.firstResponder as? NSTextView, !t.visibleRect.contains(t.convert(at, from: nil)) else { return }
        x.keep()
        if x.leaves { w.makeFirstResponder(nil) }
    }
    /// A number that was clicked is picked whole, the next key replaces it.
    static func pickNumber() {
        Task {
            try? await Task.sleep(for: .milliseconds(SelfDrive.on ? 150 : 20))
            for _ in 0..<80 where NSEvent.pressedMouseButtons & 1 != 0 { try? await Task.sleep(for: .milliseconds(20)) }
            if let t = field as? NSTextView, t.isFieldEditor, t.selectedRange().length == 0 { t.selectAll(nil) }
        }
    }
    /// Select all, undo and redo belong to the field that is being written in. (Words of a text over the video are in the
    /// project as they are written, they come back like any other step.)
    static func isForField(_ a: Act) -> Bool {
        guard let t = field as? NSTextView else { return false }
        return switch a {
        case .selectAll: true
        case .undo: writing?.leaves != false && t.undoManager?.canUndo == true
        case .redo: writing?.leaves != false && t.undoManager?.canRedo == true
        default: false
        }
    }
    static func inField(_ a: Act) {
        guard let t = field as? NSTextView else { return }
        switch a { case .selectAll: t.selectAll(nil); case .undo: t.undoManager?.undo(); case .redo: t.undoManager?.redo(); default: break }
    }

    /// Something else was clicked: keys don't go to a field any more. (Its text stays, a name just written is kept.)
    static func leaveText() { if typing { App.delegate.window?.makeFirstResponder(nil) } }

    /// A key is being chosen in Settings, everything goes there.
    static var catching: ((NSEvent) -> Bool)?
    /// A file of keys without the panel that picks one (only for the walks).
    static var fromFile: ((URL) -> Void)?

    /// true: the key did something here.
    static func press(_ e: NSEvent) -> Bool {
        if let catching { return catching(e) }
        if Voice.shared.press(e) { return true }
        let mods = e.modifierFlags.intersection([.command, .option, .shift, .control])
        let desk = Desk.shared
        if let f = desk.finder {
            switch e.keyCode {
            case 53: desk.finder = nil
            case 125: f.move(1)
            case 126: f.move(-1)
            case 36, 76: f.use()
            case 49 where mods == .shift && f.text.isEmpty: desk.finder = nil
            default: return false
            }
            return true
        }
        if e.keyCode == 53 {   // Esc: whatever is on top goes
            if desk.session?.zoom.view?.putBack() == true { return true }
            if desk.settings != nil { desk.settings = nil; return true }
            if let s = desk.session, s.showsClaude { withAnimation { s.showsClaude = false }; return true }
            if let s = desk.session, let x = s.sorter { x.close(); return true }
            if let g = desk.session?.gif { g.close(); return true }
            if let s = desk.session, let x = s.export, !s.fullPicture { if !x.running { s.export = nil }; return true }
            if LogQuestion.shared.asked != nil { LogQuestion.shared.answer(false, always: false); return true }
            if typing { return false }   // (every field knows by itself what Esc means there)
            if desk.asked != nil || desk.reel != nil { desk.asked = nil; desk.reel = nil; return true }
            if let s = desk.session {
                if s.fullPicture { s.fullPicture = false; return true }
                if s.pasting != nil { s.endPaste(false); return true }
                if s.inPicture != nil { s.inPicture = nil; return true }
                if !s.pickedKeys.isEmpty { s.pickedKeys = []; return true }
                if s.slipping { s.slipping = false; return true }
                // (in an open Stack it closes it, the Stack is selected then)
                if s.stackAround != nil || s.picked.isEmpty, s.closeOpenStack() { return true }
                if !s.picked.isEmpty { s.picked = []; return true }
                if s.opened != nil { s.opened = nil; return true }
                if s.hasShelfPick { s.unpickShelf(); return true }
                if s.range != nil { s.range = nil; return true }
            }
            return false
        }
        // Enter: what is only shown is pasted
        if [36, 76].contains(e.keyCode), !typing, let s = desk.session, s.pasting != nil, !s.isCovered { s.endPaste(true); return true }
        // Enter: the crop is done
        if [36, 76].contains(e.keyCode), !typing, let s = desk.session, s.inPicture != nil, !s.isCovered { if case .track = s.inPicture { s.goFollow() } else { s.inPicture = nil }; return true }
        // Enter on one selected piece of footage or a folder: its name, as in the Finder
        if [36, 76].contains(e.keyCode), !typing, let s = desk.session, s.tab == .shots, s.picked.isEmpty, !s.isCovered, desk.settings == nil {
            let some = s.shelfPick + s.folderPick.map(\.uuidString)
            if some.count == 1, s.area(some[0]) != .gifs { s.naming = some[0]; return true }
        }
        // (with Cmd the menu takes it first, what isn't in the menu comes here)
        guard !typing, desk.session?.isCovered != true, desk.settings == nil else { return false }
        for s in Stroke.of(e) {
            // (A goes back to the arrow in DaVinci)
            if byStroke[s] == nil, s == Stroke("a"), let one = desk.session, one.slipping { one.slipping = false; return true }
            guard let c = byStroke[s] else { continue }
            guard c.isPossible else { return false }
            c.run()
            return true
        }
        // (the number keys by their place: on a Czech keyboard they write letters)
        if mods.isEmpty, let s = desk.session, s.p.isRigged, let n = [18, 19, 20, 21, 23, 22, 26, 28, 25].firstIndex(of: Int(e.keyCode)) {
            s.look(n + 1)
            return true
        }
        return false
    }

    // MARK: Which key is which

    private static let store = "macKeys"
    static var map: Keymap = UserDefaults.standard.data(forKey: store).flatMap { try? JSONDecoder().decode(Keymap.self, from: $0) } ?? Keymap() {
        didSet {
            guard map != oldValue else { return }
            UserDefaults.standard.set(try? JSONEncoder().encode(map), forKey: store)
            read()
            if NSApp.mainMenu != nil { Menus.build() }
        }
    }
    private(set) static var table: [String: [Stroke]] = map.table
    private static var byStroke: [Stroke: Command] = turned()
    private static func read() { table = map.table; byStroke = turned() }
    private static func turned() -> [Stroke: Command] {
        var out: [Stroke: Command] = [:]
        for (id, all) in table { if let c = Command(id) { for s in all { out[s] = c } } }
        return out
    }
}

/// Anything a key can be given to: a command of the window or a tool of the bar.
@MainActor
enum Command: Hashable {
    case act(Act), tool(Tool)
    init?(_ id: String) {
        if id.hasPrefix("tool.") { guard let t = Tool(rawValue: String(id.dropFirst(5))) else { return nil }; self = .tool(t) } else { guard let a = Act(rawValue: id) else { return nil }; self = .act(a) }
    }
    var id: String { switch self { case .act(let a): a.rawValue; case .tool(let t): "tool." + t.rawValue } }
    var title: String { switch self { case .act(let a): a.title; case .tool(let t): t.name } }
    var words: String { switch self { case .act(let a): a.words; case .tool(let t): t.english + " " + t.words } }
    var strokes: [Stroke] { Keys.table[id] ?? [] }
    private var s: Session? { if case .edit(let s) = Desk.shared.place { s } else { nil } }
    var isPossible: Bool { switch self { case .act(let a): a.isPossible; case .tool(let t): s.map { $0.why(t) == nil } ?? false } }
    func run() { switch self { case .act(let a): a.run(); case .tool(let t): s?.useAnywhere(t) } }

    /// All of them as the table of keys shows them.
    static var groups: [(String, [Command])] {
        func acts(_ p: Act.Part) -> [Command] { Act.allCases.filter { $0.part == p }.map { .act($0) } }
        func tools(_ g: ToolGroup) -> [Command] { Tool.allCases.filter { $0.group == g && $0.act == nil && ![.keyframes, .merge].contains($0) }.map { .tool($0) } }
        return [(ToolGroup.cut.name, acts(.clip) + tools(.cut) + tools(.rare)), (Act.Part.play.name, acts(.play)), (Act.Part.view.name, acts(.view)), (Act.Part.edit.name, acts(.edit)), (Act.Part.project.name, acts(.project))]
            + [ToolGroup.text, .frame, .look, .sound].map { ($0.name, tools($0)) }
    }
}

extension Stroke {
    /// What was pressed, the likeliest first: as the key is written, then as it is on an American keyboard (on a Czech one
    /// the signs and digits are elsewhere), then without Shift that was only needed to write the sign.
    @MainActor static func of(_ e: NSEvent) -> [Stroke] {
        var m: Mods = []
        for (f, x) in [(NSEvent.ModifierFlags.command, Mods.cmd), (.shift, .shift), (.option, .alt), (.control, .ctrl)] where e.modifierFlags.contains(f) { m.insert(x) }
        if let n = named[e.keyCode] { return [Stroke(n, m)] }
        guard let c = e.charactersIgnoringModifiers?.lowercased(), let u = c.unicodeScalars.first else { return [] }
        if (NSF1FunctionKey...NSF20FunctionKey).contains(Int(u.value)) { return [Stroke("f\(Int(u.value) - NSF1FunctionKey + 1)", m)] }
        var out = [Stroke(c, m)]
        if let k = american[e.keyCode] { out.append(Stroke(k, m)) }
        if !c.first!.isLetter, m.contains(.shift) { out.append(Stroke(c, m.subtracting(.shift))) }
        return out
    }
    /// The one to remember when a person sets a key.
    @MainActor static func set(by e: NSEvent) -> Stroke? {
        let all = of(e)
        guard let first = all.first, let c = first.key.first else { return nil }
        return first.key.count > 1 || c.isLetter && c.isASCII || !first.mods.contains(.shift) && c.isASCII ? first : all.dropFirst().first ?? first
    }
    private static let named: [UInt16: String] = [49: "space", 51: "back", 117: "del", 123: "left", 124: "right", 125: "down", 126: "up", 115: "home", 119: "end", 116: "pageup", 121: "pagedown", 48: "tab", 36: "return", 76: "return", 53: "esc"]
    private static let american: [UInt16: String] = [18: "1", 19: "2", 20: "3", 21: "4", 23: "5", 22: "6", 26: "7", 28: "8", 25: "9", 29: "0", 27: "-", 24: "=", 33: "[", 30: "]", 39: "'", 41: ";", 42: "\\", 43: ",", 44: "/", 47: ".", 50: "`"]

    /// The key as a menu wants it.
    var menuKey: String {
        func f(_ n: Int) -> String { String(UnicodeScalar(n)!) }
        if key.count > 1, key.hasPrefix("f"), let n = Int(key.dropFirst()) { return f(NSF1FunctionKey + n - 1) }
        return switch key {
        case "space": " "; case "back": "\u{8}"; case "del": f(NSDeleteFunctionKey); case "return": "\r"; case "tab": "\t"
        case "left": f(NSLeftArrowFunctionKey); case "right": f(NSRightArrowFunctionKey); case "up": f(NSUpArrowFunctionKey); case "down": f(NSDownArrowFunctionKey)
        case "home": f(NSHomeFunctionKey); case "end": f(NSEndFunctionKey); case "pageup": f(NSPageUpFunctionKey); case "pagedown": f(NSPageDownFunctionKey)
        default: key
        }
    }
    var flags: NSEvent.ModifierFlags {
        var m: NSEvent.ModifierFlags = []
        if mods.contains(.cmd) { m.insert(.command) }
        if mods.contains(.shift) { m.insert(.shift) }
        if mods.contains(.alt) { m.insert(.option) }
        if mods.contains(.ctrl) { m.insert(.control) }
        return m
    }
}

@MainActor
enum Menus {
    static func act(_ a: Act, title: String? = nil) -> NSMenuItem {
        let i = NSMenuItem(title: title ?? a.title, action: #selector(AppDelegate.act), keyEquivalent: "")
        key(a.strokes.first, i)
        i.target = App.delegate
        i.representedObject = a.rawValue
        return i
    }
    /// The key of a command written beside its item.
    static func key(_ s: Stroke?, _ i: NSMenuItem) {
        guard let s else { return i.keyEquivalent = "" }
        // (a letter with Shift has to be written as a capital here)
        let k = s.menuKey, capital = s.mods.contains(.shift) && k.first?.isLetter == true && k.count == 1
        i.keyEquivalent = capital ? k.uppercased() : k
        i.keyEquivalentModifierMask = capital ? s.flags.subtracting(.shift) : s.flags
        if SelfDrive.on { i.allowsAutomaticKeyEquivalentLocalization = false }   // the walk types by letters, not by keys
    }

    /// The same groups as the bar, so what isn't found there is looked for here. Playing, single frames and trimming by
    /// keys aren't in it (Krystof, 2026-12-24): their keys are in the table of shortcuts and in Find.
    private static var searches = false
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
        func group(_ g: ToolGroup, _ title: String? = nil, _ more: @escaping () -> [NSMenuItem] = { [] }) {
            let top = NSMenuItem()
            top.submenu = ToolMenu.menu(g, title ?? g.name, more: more)
            main.addItem(top)
        }
        ToolMenu.forget()
        let line = { NSMenuItem.separator() }
        menu("Bombocut", [
            ClosureItem(L("About Bombocut", "O aplikaci Bombocut")) { Credits.show() }, line(), act(.settings), line(),
            plain(L("Hide Bombocut", "Skrýt Bombocut"), #selector(NSApplication.hide), "h"),
            plain(L("Hide others", "Skrýt ostatní"), #selector(NSApplication.hideOtherApplications), "h", [.command, .option]), line(),
            plain(L("Quit Bombocut", "Ukončit Bombocut"), #selector(NSApplication.terminate), "q"),
        ])
        menu(L("File", "Soubor"), [act(.new), act(.open), act(.openFile), line(), act(.add), act(.photos), act(.newFolder), act(.sortShots), line(), act(.export), act(.saveFile), Glance.item(), line(), act(.projects)])
        let parts = NSMenuItem(title: L("Video parts", "Části videa"), action: nil, keyEquivalent: ""), pm = NSMenu()
        for a in [Act.videoPart, .guessParts, .chapters] { pm.addItem(act(a)) }
        parts.submenu = pm
        menu(Act.Part.edit.name, [
            act(.undo), act(.redo), line(),
            // (a text that is being written takes these for itself, otherwise they come to AppDelegate, see below)
            plain(Act.cut.title, #selector(NSText.cut(_:)), "x"), plain(Act.copy.title, #selector(NSText.copy(_:)), "c"), plain(Act.paste.title, #selector(NSText.paste(_:)), "v"), line(),
            act(.delete), act(.deleteClose), act(.selectAll), line(), act(.tidy), parts, line(), act(.find),
        ])
        group(.cut, L("Clip", "Klip")) { [line(), act(.keyframe), act(.off, title: Desk.shared.session?.isPickedOff == true ? loc("Enable") : Tool.off.name)] }
        group(.text)
        group(.frame)
        group(.look) { [line(), act(.copyStyle), act(.pasteStyle)] }
        group(.sound)
        let heights = NSMenuItem(title: L("Track heights", "Výška stop"), action: nil, keyEquivalent: ""), hm = NSMenu()
        for i in [act(.picHigher), act(.picLower), line(), act(.soundHigher), act(.soundLower), line(), act(.evenTracks)] { hm.addItem(i) }
        heights.submenu = hm
        let looks = NSMenuItem(title: L("Light or dark", "Světlé nebo tmavé"), action: nil, keyEquivalent: ""), lm = NSMenu()
        for l in Look.allCases {
            let i = ClosureItem(l.title) { Look.current = l }
            i.on = { Look.current == l }
            lm.addItem(i)
        }
        looks.submenu = lm
        menu(L("View", "Zobrazení"), [act(.tabShots), act(.tabCaptions), act(.tabEffects), act(.tabMusic), line(), act(.fit), act(.bigger), act(.smaller), line(), act(.pictures), heights, line(), act(.snap), act(.close), act(.allKeys), line(), looks, act(.full), act(.wholePicture),
                                      plain(L("Full screen window", "Okno na celou obrazovku"), #selector(NSWindow.toggleFullScreen), "f", [.command, .control])])
        menu(L("Window", "Okno"), [plain(L("Minimize", "Minimalizovat"), #selector(NSWindow.performMiniaturize), Keys.table.values.contains { $0.contains(Stroke("cmd+m")) } ? "" : "m"), plain(L("Zoom", "Zvětšit"), #selector(NSWindow.performZoom)),
                                   plain(L("Close window", "Zavřít okno"), #selector(NSWindow.performClose), "w", [.command, .shift])])
        menu(L("Help", "Nápověda"), [act(.keys)])
        NSApp.mainMenu = main
        NSApp.windowsMenu = main.items[main.items.count - 2].submenu
        NSApp.helpMenu = main.items.last?.submenu
        if !searches { NSApp.registerUserInterfaceItemSearchHandler(HelpSearch.shared); searches = true }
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
