import SwiftUI
import UIKit

/// What a key on a hardware keyboard (iPad Magic Keyboard, any Bluetooth keyboard) does in the editor.
enum EditorKey {
    case play
    case shuttle(Int)        // J back, K stop, L forward (pressed again: faster)
    case frame(Int)          // one frame back / forward
    case second(Int)         // one second back / forward
    case cut(Int)            // to the previous / next cut
    case start, end
    case undo, redo
    case split, duplicate, delete
    case keyframe
    case done                // Return: finish what is open (a panel, slipping, picking, the selection)
    case close               // Escape: back out of it
    case zoom(Int)           // timeline in / out
    case zoomFit             // Mac: the whole project in view (Shift+Z, 1.4.1 02)
    case export, fullscreen
    case importClips         // the same as the timeline's add button
    case animation           // Mac: the Animation band under the clips (block 22)
    case findFeature         // Mac: Shift+Space, the Find a feature window (block 27)
    case addSound            // Mac: Clip > Add sound > From Files (block 35)
    case addSoundVideo       // Mac: Clip > Add sound > From a video in Photos
    case music               // Mac: Clip > Add sound > Music (only with MusicFeature.robo)
    case soundLibrary        // Mac: Clip > Sound library, the workspace's Sounds tab
    case mac(MacKey)         // Mac: the editing keys of desktop editors ("Audit 1.5.2")
}

/// Mac: what the Timeline and Mark menus do (the keys are DaVinci Resolve's own where it has one).
enum MacKey {
    case tool(MacTool)
    case rippleDelete, closeGaps
    case trimStart(ripple: Bool), trimEnd(ripple: Bool)
    case nudge(Int)
    case enable, transition
    case selectAll, deselect, selectAtPlayhead, selectForward, selectBackward
    case cut, copy, paste(insert: Bool), pasteLook
    case markIn, markOut, clearIn, clearOut, clearMarks, markClip, markSelection, goIn, goOut
    case playAround, playInOut
    case importPhotos
}

/// Mac: the modifier keys held right now. Catalyst has no AppKit to import, so AppKit's NSEvent is asked by name
/// (like the cursor in `MacPointer`). Empty on iPhone and iPad.
/// Mac (block 28): snapping on the timeline (View > Snapping, N), remembered. Held ⌘ while dragging: off for that
/// moment, like in other editors. iPhone and iPad always snap.
enum Snapping {
    static let key = "macSnapping"
    static var on: Bool {
        guard Device.mac else { return true }
        let d = UserDefaults.standard
        let saved = d.object(forKey: key) == nil ? true : d.bool(forKey: key)
        return saved && !MacKeys.held.contains(.command)
    }
}

enum MacKeys {
    static var held: UIKeyModifierFlags {
        guard Device.mac, let cls = NSClassFromString("NSEvent") as? NSObject.Type,
              cls.responds(to: NSSelectorFromString("modifierFlags")),
              let raw = (cls.value(forKey: "modifierFlags") as? NSNumber)?.uintValue else { return [] }
        var f: UIKeyModifierFlags = []
        if raw & (1 << 17) != 0 { f.insert(.shift) }
        if raw & (1 << 18) != 0 { f.insert(.control) }
        if raw & (1 << 19) != 0 { f.insert(.alternate) }
        if raw & (1 << 20) != 0 { f.insert(.command) }
        return f
    }
}

/// The open editor's keys, handed to the app's menus (iPad menu bar, the list that shows when ⌘ is held).
struct EditorKeys {
    /// Off while typing or while something covers the editor (export, the gallery).
    var enabled: Bool
    var hasClips: Bool
    var canUndo: Bool
    var canRedo: Bool
    var canSplit: Bool
    var canDuplicate: Bool
    var canDelete: Bool
    var canKeyframe: Bool
    /// Mac: the Animation band can open (Pro mode).
    var canAnimation = false
    /// Mac: the tool bar's tools for what is selected now (the Clip menu lists them all, block 25a).
    var tools: [ToolItem] = []
    /// Mac: the timeline's tool (A, T, B), for the check in the menu.
    var tool: MacTool = .select
    let run: (EditorKey) -> Void
}

private struct EditorKeysKey: FocusedValueKey {
    typealias Value = EditorKeys
}

/// What the File menu and ⌘, do outside the editor (handed over by the home screen, which stays under the editor).
struct HomeKeys {
    /// Off while something covers home (a picker, an import, a sheet).
    var enabled: Bool
    /// The trial is over: nothing new gets made.
    var canCreate: Bool
    /// The Photos gallery for a new project (an open editor closes first, like its back button).
    let newProject: () -> Void
    /// The Files picker for a new project (videos, pictures, or a .bbc project).
    let importFiles: () -> Void
    let settings: () -> Void
    /// Mac: the Find a feature window with the app's own actions (block 27).
    var findFeature: (() -> Void)? = nil
}

private struct HomeKeysKey: FocusedValueKey {
    typealias Value = HomeKeys
}

extension FocusedValues {
    var editorKeys: EditorKeys? {
        get { self[EditorKeysKey.self] }
        set { self[EditorKeysKey.self] = newValue }
    }
    var homeKeys: HomeKeys? {
        get { self[HomeKeysKey.self] }
        set { self[HomeKeysKey.self] = newValue }
    }
}

/// The editor's menus and keyboard shortcuts. On iPad they show in the menu bar and in the list that appears
/// while ⌘ is held; the keys work on iPhone too with a keyboard connected.
struct EditorCommands: Commands {
    @FocusedValue(\.editorKeys) private var keys
    @FocusedValue(\.homeKeys) private var home
    @AppStorage(Snapping.key) private var snapping = true

    /// Home can act: nothing covers it, and an open editor isn't busy (typing, a picker or export on top).
    private var homeFree: Bool { (home?.enabled ?? false) && (keys?.enabled ?? true) }

    var body: some Commands {
        // the app's own Settings (on the Mac in the app menu, where Settings always is)
        CommandGroup(replacing: .appSettings) {
            Button(loc("Settings") + "\u{2026}") { home?.settings() }
                .keyboardShortcut(",", modifiers: .command)
                .disabled(!homeFree)
        }
        // File: a new project, import (into the open project, or a new one from Files), export
        CommandGroup(replacing: .newItem) {
            Button(loc("New project")) { home?.newProject() }
                .keyboardShortcut("n", modifiers: .command)
                .disabled(!homeFree || !(home?.canCreate ?? false))
            Button(loc("Import") + "\u{2026}") {
                if keys != nil { keys?.run(.importClips) } else { home?.importFiles() }
            }
            .keyboardShortcut("i", modifiers: .command)
            .disabled(keys.map { !$0.enabled } ?? (!homeFree || !(home?.canCreate ?? false)))
            if Device.mac { item("Import from Photos", "i", [.command, .shift], .mac(.importPhotos), true) }
            Divider()
            item("Export", "e", .command, .export, keys?.hasClips)
        }
        CommandGroup(replacing: .undoRedo) {
            item("Undo", "z", .command, .undo, keys?.canUndo)
            item("Redo", "z", [.command, .shift], .redo, keys?.canRedo)
        }
        // Mac: Cut, Copy, Paste and Select all work on the timeline (while typing, on the text like everywhere)
        if Device.mac { MacPasteboardCommands(keys: keys) }
        CommandGroup(after: .undoRedo) {
            Divider()
            item("Split", "b", .command, .split, keys?.canSplit)
            item("Duplicate", "d", .command, .duplicate, keys?.canDuplicate)
            item("Delete", .delete, [], .delete, keys?.canDelete)
            item("Add or delete keyframe", "k", .command, .keyframe, keys?.canKeyframe)
            // Mac: every effect, transition, filter and tool for what is selected, in one search (block 27)
            if Device.mac {
                Divider()
                Button(loc("Find a feature") + "\u{2026}") {
                    if let keys { keys.run(.findFeature) } else { home?.findFeature?() }
                }
                .keyboardShortcut(.space, modifiers: .shift)
                .disabled(keys.map { !$0.enabled } ?? (!homeFree || home?.findFeature == nil))
            }
        }
        // Mac: View > Control size (Normal, Larger, Largest), empty on iPhone and iPad
        CommandGroup(after: .toolbar) {
            MacSizeMenu()
            MacPreviewMenu()
            // Mac (block 28): blocks snap to the playhead and to each other's edges, N switches it (like DaVinci)
            if Device.mac {
                Toggle(loc("Snapping"), isOn: $snapping)
                    .keyboardShortcut("n", modifiers: [])
                    .disabled(!(keys?.enabled ?? false))
            }
        }
        // Mac: every tool of the tool bar, also those inside its categories (block 25a K-1, 26). They change with
        // what is selected, like the bar. iPhone and iPad have no such menu.
        if Device.mac {
            CommandMenu(loc("Clip")) {
                // block 22: like Final Cut's Clip > Show Video Animation
                item("Show or hide animation", "v", .control, .animation, keys?.canAnimation)
                Divider()
                // block 35: adding sound works whatever is selected, so it sits here with its keys (not in the
                // list of the bar's tools below, which only has it with nothing selected)
                Menu {
                    if MusicFeature.robo { item("Music", "m", [.command, .shift], .music, true) }
                    item("From Files", "a", [.command, .shift], .addSound, true)
                    item("From a video in Photos", "a", [.command, .option], .addSoundVideo, true)
                } label: {
                    Label(loc("Add sound"), systemImage: "music.note")
                }
                .disabled(!(keys?.enabled ?? false))
                if SoundLibraryFeature.on { item("Sound library", "l", [.command, .shift], .soundLibrary, true) }
                Divider()
                if let tools = keys?.tools.filter({ !Self.fixed.contains($0.label) }), keys?.enabled == true, !tools.isEmpty {
                    ToolMenuSections(items: tools)
                } else {
                    Button(loc("Select something on the timeline")) {}.disabled(true)
                }
            }
        }
        if Device.mac { MacTimelineCommands(keys: keys) }
        CommandMenu(loc("Playback")) {
            item("Play / Pause", .space, [], .play, keys?.hasClips)
            item("Play backwards", "j", [], .shuttle(-1), keys?.hasClips)
            item("Stop", "k", [], .shuttle(0), keys?.hasClips)
            item("Play forward", "l", [], .shuttle(1), keys?.hasClips)
            Divider()
            item("Previous frame", .leftArrow, [], .frame(-1), keys?.hasClips)
            item("Next frame", .rightArrow, [], .frame(1), keys?.hasClips)
            item("Back 1 second", .leftArrow, .shift, .second(-1), keys?.hasClips)
            item("Forward 1 second", .rightArrow, .shift, .second(1), keys?.hasClips)
            item("Previous cut", .upArrow, [], .cut(-1), keys?.hasClips)
            item("Next cut", .downArrow, [], .cut(1), keys?.hasClips)
            item("Go to start", .home, [], .start, keys?.hasClips)
            item("Go to end", .end, [], .end, keys?.hasClips)
            if Device.mac {
                Divider()
                item("Play around the playhead", "/", [], .mac(.playAround), keys?.hasClips)
                item("Play from In to Out", "/", .option, .mac(.playInOut), keys?.hasClips)
            }
            Divider()
            item("Zoom timeline in", "=", .command, .zoom(1), keys?.hasClips)
            item("Zoom timeline out", "-", .command, .zoom(-1), keys?.hasClips)
            if Device.mac { item("Zoom to fit", "z", .shift, .zoomFit, keys?.hasClips) }
            item("Full screen", "f", [], .fullscreen, keys?.hasClips)
            Divider()
            item("Done", .return, [], .done, true)
            item("Close", .escape, [], .close, true)
        }
    }

    /// Tools of the bar that the Clip menu already has at its top.
    private static let fixed: Set<String> = ["Add sound", "Sound library"]

    private func item(_ title: String, _ key: KeyEquivalent, _ mods: EventModifiers, _ k: EditorKey,
                      _ can: Bool?) -> some View {
        // in the app's language (set in Settings), like the rest of the UI
        Button(loc(title)) { keys?.run(k) }
            .keyboardShortcut(key, modifiers: mods)
            .disabled(!(keys?.enabled ?? false) || !(can ?? false))
    }
}
