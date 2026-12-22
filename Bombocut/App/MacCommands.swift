import SwiftUI
import UIKit

/// Mac: the menus with the editing keys of desktop editors (docs/mac.md "Audit 1.5.2"). Every key is also in a menu, so
/// it can be found, and macOS lets anyone change it in System Settings > Keyboard > Keyboard Shortcuts > App Shortcuts.
struct MacTimelineCommands: Commands {
    let keys: EditorKeys?

    var body: some Commands {
        CommandMenu(loc("Timeline")) {
            Group {
                Picker(loc("Tool"), selection: Binding(get: { keys?.tool ?? .select }, set: { keys?.run(.mac(.tool($0))) })) {
                    ForEach(MacTool.allCases) { t in
                        Text(loc(t.title)).tag(t).keyboardShortcut(KeyEquivalent(t.key), modifiers: [])
                    }
                }
                .pickerStyle(.inline)
                .disabled(!on)
                Divider()
            }
            Group {
                item("Trim start to playhead", "[", .shift, .trimStart(ripple: false))
                item("Trim end to playhead", "]", .shift, .trimEnd(ripple: false))
                item("Trim start and close the gap", "[", [.shift, .command], .trimStart(ripple: true))
                item("Trim end and close the gap", "]", [.shift, .command], .trimEnd(ripple: true))
                Divider()
                item("Move one frame left", ",", [], .nudge(-1))
                item("Move one frame right", ".", [], .nudge(1))
                item("Move five frames left", ",", .shift, .nudge(-5))
                item("Move five frames right", ".", .shift, .nudge(5))
            }
            Group {
                Divider()
                item("Delete and close the gap", .deleteForward, [], .rippleDelete)
                item("Close all gaps", nil, [], .closeGaps)
                Divider()
                item("Enable or disable", "d", [], .enable)
                item("Add transition", "t", .command, .transition)
                Divider()
                item("Select the clip under the playhead", "v", .shift, .selectAtPlayhead)
                item("Select everything after", "y", [], .selectForward)
                item("Select everything before", "y", .command, .selectBackward)
            }
        }
        CommandMenu(loc("Mark")) {
            item("Mark In", "i", [], .markIn)
            item("Mark Out", "o", [], .markOut)
            item("Mark clip", "x", [], .markClip)
            item("Mark selection", "a", .shift, .markSelection)
            Divider()
            item("Clear In", "i", .option, .clearIn)
            item("Clear Out", "o", .option, .clearOut)
            item("Clear In and Out", "x", .option, .clearMarks)
            Divider()
            item("Go to In", "i", .shift, .goIn)
            item("Go to Out", "o", .shift, .goOut)
        }
    }

    private var on: Bool { (keys?.enabled ?? false) && (keys?.hasClips ?? false) }

    @ViewBuilder
    private func item(_ title: String, _ key: KeyEquivalent?, _ mods: EventModifiers, _ k: MacKey) -> some View {
        let b = Button(loc(title)) { keys?.run(.mac(k)) }.disabled(!on)
        if let key { b.keyboardShortcut(key, modifiers: mods) } else { b }
    }
}

/// Mac: the Edit menu's Cut, Copy, Paste and Select all. In the editor they work on what is selected on the timeline;
/// while typing (or anywhere else) the text has them, like in every app.
struct MacPasteboardCommands: Commands {
    let keys: EditorKeys?

    var body: some Commands {
        CommandGroup(replacing: .pasteboard) {
            item("Cut (clipboard)", "x", .command, .cut, #selector(UIResponderStandardEditActions.cut(_:)))
            item("Copy", "c", .command, .copy, #selector(UIResponderStandardEditActions.copy(_:)))
            item("Paste", "v", .command, .paste(insert: false), #selector(UIResponderStandardEditActions.paste(_:)))
            item("Paste and insert", "v", [.command, .shift], .paste(insert: true), nil)
            item("Paste look", "v", .option, .pasteLook, nil)
            Divider()
            item("Select all", "a", .command, .selectAll, #selector(UIResponderStandardEditActions.selectAll(_:)))
            item("Deselect", nil, [], .deselect, nil)
        }
    }

    @ViewBuilder
    private func item(_ title: String, _ key: KeyEquivalent?, _ mods: EventModifiers, _ k: MacKey, _ text: Selector?) -> some View {
        let timeline = keys?.enabled ?? false
        let b = Button(loc(title)) {
            if timeline { keys?.run(.mac(k)) } else if let text { UIApplication.shared.sendAction(text, to: nil, from: nil, for: nil) }
        }
        .disabled(!timeline && text == nil)
        if let key { b.keyboardShortcut(key, modifiers: mods) } else { b }
    }
}
