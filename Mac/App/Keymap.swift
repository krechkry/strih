import Foundation
@testable import Bombocut

/// A key with what is held: "cmd+shift+b", "space", "f9", "alt+up".
struct Stroke: Hashable, Codable {
    struct Mods: OptionSet, Hashable, Codable { let rawValue: Int; static let cmd = Mods(rawValue: 1), shift = Mods(rawValue: 2), alt = Mods(rawValue: 4), ctrl = Mods(rawValue: 8) }
    /// A letter, a digit or a sign as it is without Shift, or a name: space, back, del, left, right, up, down, home, end,
    /// pageup, pagedown, tab, return, f1 to f20.
    var key: String
    var mods: Mods = []

    init(_ key: String, _ mods: Mods = []) { self.key = key; self.mods = mods }
    init(_ t: String) {
        var rest = Substring(t), m: Mods = []
        for (n, f) in [("ctrl+", Mods.ctrl), ("alt+", .alt), ("shift+", .shift), ("cmd+", .cmd), ("ctrl+", .ctrl), ("alt+", .alt), ("shift+", .shift)] where rest.hasPrefix(n) && rest.count > n.count { m.insert(f); rest = rest.dropFirst(n.count) }
        self.init(String(rest), m)
    }
    static func list(_ t: String) -> [Stroke] { t.split(separator: " ").map { Stroke(String($0)) } }

    /// As a person reads it.
    var name: String {
        let names = ["space": L("space", "mezerník"), "back": "⌫", "del": "⌦", "left": "←", "right": "→", "up": "↑", "down": "↓", "home": "Home", "end": "End", "pageup": "Page Up", "pagedown": "Page Down", "tab": "⇥", "return": "↩"]
        return (mods.contains(.ctrl) ? "⌃" : "") + (mods.contains(.alt) ? "⌥" : "") + (mods.contains(.shift) ? "⇧" : "") + (mods.contains(.cmd) ? "⌘" : "") + (key == "space" && !mods.isEmpty ? " " : "") + (names[key] ?? key.uppercased())
    }
    /// The system or the window itself needs these.
    var isTaken: Bool { ["cmd+q", "cmd+h", "alt+cmd+h", "cmd+tab", "esc", "return", "tab"].contains { Stroke($0) == self } }
}

/// Which key does what. A command is known by a name: that of an `Act`, or "tool." and that of a `Tool`.
struct Keymap: Codable, Equatable {
    enum Base: String, Codable, CaseIterable { case bombocut, resolve, premiere }
    var base = Base.bombocut
    /// What the person changed, over the base. An empty list: no key.
    var own: [String: [Stroke]] = [:]

    /// Every command that has a key now. A key does one thing: what the person set goes first, then the base, then what
    /// Bombocut has by itself for the rest.
    var table: [String: [Stroke]] {
        var out: [String: [Stroke]] = [:], taken: Set<Stroke> = []
        func lay(_ some: [String: [Stroke]]) {
            // (first keys before second ones, so a second one never takes the only key of another command)
            let mine = some.filter { out[$0.key] == nil }.sorted { $0.key < $1.key }
            for (id, _) in mine { out[id] = [] }
            for n in 0..<(mine.map(\.value.count).max() ?? 0) { for (id, all) in mine where all.count > n && taken.insert(all[n]).inserted { out[id]!.append(all[n]) } }
        }
        lay(own)
        if base != .bombocut { lay(Self.read(base == .resolve ? Self.resolve : Self.premiere)) }
        lay(Self.read(Self.standard))
        return out.filter { !$0.value.isEmpty }
    }

    /// The commands that would have other keys.
    func changes(to new: Keymap) -> [String: (from: [Stroke], to: [Stroke])] {
        let a = table, b = new.table
        return Set(a.keys).union(b.keys).reduce(into: [:]) { out, id in if Set(a[id] ?? []) != Set(b[id] ?? []) { out[id] = (a[id] ?? [], b[id] ?? []) } }
    }

    /// One key for one command. The one that had it loses it. Returns that one.
    @discardableResult
    mutating func set(_ s: Stroke?, for id: String) -> String? {
        let now = table
        own[id] = s.map { [$0] } ?? []
        guard let s, let other = now.first(where: { $0.key != id && $0.value.contains(s) }) else { return nil }
        own[other.key] = other.value.filter { $0 != s }
        return other.key
    }

    static func read(_ t: [String: String]) -> [String: [Stroke]] { t.mapValues(Stroke.list) }

    static let standard: [String: String] = [
        "new": "cmd+n", "open": "cmd+o", "add": "cmd+i", "newFolder": "shift+cmd+n", "export": "cmd+e", "projects": "cmd+w",
        "undo": "cmd+z", "redo": "shift+cmd+z", "cut": "cmd+x", "copy": "cmd+c", "paste": "cmd+v", "selectAll": "cmd+a", "copyStyle": "alt+cmd+c", "pasteStyle": "alt+cmd+v",
        "split": "cmd+b b", "delete": "back", "deleteClose": "shift+back del", "trimStart": "shift+[ q", "trimEnd": "shift+] w", "nudgeBack": ",", "nudgeOn": ".", "trackUp": "alt+up", "trackDown": "alt+down",
        "duplicate": "cmd+d", "keyframe": "alt+k", "insert": "f9", "overwrite": "f10", "over": "f12", "off": "d", "slip": "t", "text": "shift+t", "stack": "cmd+g", "unstack": "shift+cmd+g",
        "play": "space", "back": "j", "stop": "k", "forth": "l", "stepBack": "left", "stepOn": "right", "cutBack": "up", "cutOn": "down", "toStart": "home", "toEnd": "end", "markIn": "i", "markOut": "o", "markNone": "alt+x",
        "fit": "shift+z", "bigger": "cmd++ cmd+=", "smaller": "cmd+-", "snap": "n", "full": "f", "wholePicture": "cmd+0", "tabShots": "cmd+1", "tabCaptions": "cmd+2", "tabEffects": "cmd+3", "tabMusic": "cmd+4",
        "keys": "cmd+/", "settings": "cmd+,", "find": "shift+space", "tool.voice": "r alt+r",
    ]
    /// What DaVinci Resolve has from the start and differs from ours.
    static let resolve: [String: String] = [
        "split": "cmd+b cmd+\\ b", "trimStart": "shift+[", "trimEnd": "shift+]", "pasteStyle": "alt+v", "full": "cmd+f p", "wholePicture": "z", "keys": "alt+cmd+k", "keyframe": "cmd+[",
        "tool.speed": "r cmd+r", "tool.freeze": "shift+r", "tool.transition": "cmd+t",
    ]
    /// And Premiere Pro.
    static let premiere: [String: String] = [
        "split": "cmd+k", "newFolder": "cmd+b", "delete": "back", "deleteClose": "shift+del alt+back", "trimStart": "q", "trimEnd": "w", "nudgeBack": "cmd+left", "nudgeOn": "cmd+right", "insert": ",", "overwrite": ".",
        "off": "shift+cmd+e", "export": "cmd+m", "pasteStyle": "alt+cmd+v", "snap": "s", "fit": "\\", "bigger": "=", "smaller": "-", "tool.speed": "cmd+r", "tool.transition": "cmd+d", "tool.freeze": "shift+k",
        "duplicate": "shift+cmd+d", "text": "cmd+t", "slip": "y", "selectAll": "cmd+a", "keys": "alt+cmd+k", "full": "ctrl+`",
    ]

    // MARK: A preset of DaVinci Resolve

    /// What Resolve calls the commands Bombocut has too. The first key of the first name leads.
    static let resolveNames: [(String, String)] = [
        ("editBladeRazor", "split"), ("editM2SplitClip", "split"), ("editBlade", "split"), ("editUndo", "undo"), ("editRedo", "redo"), ("editCut", "cut"), ("editCopy", "copy"), ("editPaste", "paste"), ("editPasteAttributes", "pasteStyle"),
        ("editBackspace", "delete"), ("editDelete", "deleteClose"), ("editSelectAll", "selectAll"), ("editNudgeTrimStepTrimStart", "trimStart"), ("editNudgeTrimStepTrimEnd", "trimEnd"),
        ("editNudgeTrimStepNudgeReverse", "nudgeBack"), ("editNudgeTrimStepNudgeForward", "nudgeOn"), ("editMoveClipsUp", "trackUp"), ("editMoveClipsDown", "trackDown"), ("editClipEnabled", "off"), ("markKeyframeAdd", "keyframe"),
        ("editInsertOverwriteActionInsert", "insert"), ("editInsertOverwriteActionOverwrite", "overwrite"), ("editInsertOverwriteActionPlaceOnTop", "over"),
        ("controlPlayToggle", "play"), ("controlPlayReverse", "back"), ("controlStop", "stop"), ("controlPlayForward", "forth"), ("controlStepReverse", "stepBack"), ("controlStepForward", "stepOn"),
        ("controlClipPrev", "cutBack"), ("controlClipNext", "cutOn"), ("controlTimelineStart", "toStart"), ("controlTimelineEnd", "toEnd"), ("markIn", "markIn"), ("markOut", "markOut"), ("markResetInOut", "markNone"),
        ("viewZoomSubZoomToFit", "fit"), ("viewZoomSubZoomIn", "bigger"), ("viewZoomSubZoomOut", "smaller"), ("viewZoomViewerToFit", "wholePicture"), ("editSnapping", "snap"), ("workspaceViewerModeCinemaViewer", "full"),
        ("editSearchInEffects", "find"), ("resolvePreferences", "settings"), ("resolveCustomizedActions", "keys"), ("fileImportMedia", "add"),
        ("clipChangeClipSpeed", "tool.speed"), ("clipRetimeControls", "tool.speed"), ("clipFreezeFrame", "tool.freeze"), ("editAddTransition", "tool.transition"),
    ]

    /// `others`: how many commands with a key are there that Bombocut doesn't have.
    struct Preset: Equatable { var name: String, keys: [String: [Stroke]], others = 0 }
    /// The presets in Resolve's own file (keyboard.preset.xml): a list written the way Qt writes one, as hexadecimal
    /// digits in an XML. nil: it isn't such a file.
    static func resolvePresets(_ data: Data) -> [Preset]? {
        guard let t = String(data: data, encoding: .utf8), let a = t.range(of: "<PresetListBA>"), let b = t.range(of: "</PresetListBA>", range: a.upperBound..<t.endIndex) else { return nil }
        let hex = Array(t[a.upperBound..<b.lowerBound].utf8.filter { $0 > 32 })
        func nibble(_ c: UInt8) -> UInt8? { switch c { case 48...57: c - 48; case 97...102: c - 87; case 65...70: c - 55; default: nil } }
        guard hex.count % 2 == 0, hex.count > 16 else { return nil }
        var bytes: [UInt8] = []
        bytes.reserveCapacity(hex.count / 2)
        for n in stride(from: 0, to: hex.count, by: 2) { guard let h = nibble(hex[n]), let l = nibble(hex[n + 1]) else { return nil }; bytes.append(h << 4 | l) }
        var at = 0
        func number() -> Int? {
            guard at + 4 <= bytes.count else { return nil }
            defer { at += 4 }
            return bytes[at..<at + 4].reduce(0) { $0 << 8 | Int($1) }
        }
        func word() -> String? {
            guard let n = number() else { return nil }
            if n == 0xFFFF_FFFF { return "" }
            guard n % 2 == 0, n <= 4096, at + n <= bytes.count else { return nil }
            defer { at += n }
            return String(decoding: stride(from: at, to: at + n, by: 2).map { UInt16(bytes[$0]) << 8 | UInt16(bytes[$0 + 1]) }, as: UTF16.self)
        }
        guard number() != nil, let count = number(), (1...200).contains(count) else { return nil }
        var out: [Preset] = []
        for _ in 0..<count {
            guard let name = word(), let size = number(), at + size <= bytes.count else { return nil }
            let end = at + size
            guard number() != nil, let n = number(), n < 100_000 else { return nil }
            var theirs: [String: [Stroke]] = [:]
            for _ in 0..<n {
                guard let command = word(), let some = number(), some < 100 else { return nil }
                for _ in 0..<some {
                    guard let chords = number(), chords < 10 else { return nil }
                    let codes = (0..<chords).compactMap { _ in number() }
                    if codes.count == 1, let s = stroke(qt: codes[0]) { theirs[command, default: []].append(s) }
                }
            }
            at = end
            var keys: [String: [Stroke]] = [:]
            for (theirName, id) in resolveNames { for s in theirs[theirName] ?? [] where !(keys[id] ?? []).contains(s) { keys[id, default: []].append(s) } }
            let known = Set(resolveNames.map(\.0))
            out.append(Preset(name: name, keys: keys, others: theirs.keys.filter { !known.contains($0) }.count))
        }
        return out
    }

    /// A key as Qt numbers it (on a Mac its Control is Cmd).
    static func stroke(qt n: Int) -> Stroke? {
        var m: Stroke.Mods = []
        if n & 0x0200_0000 != 0 { m.insert(.shift) }
        if n & 0x0400_0000 != 0 { m.insert(.cmd) }
        if n & 0x0800_0000 != 0 { m.insert(.alt) }
        if n & 0x1000_0000 != 0 { m.insert(.ctrl) }
        let c = n & 0x01FF_FFFF
        if c & 0x0100_0000 != 0 {
            let named = [0x01: "tab", 0x03: "back", 0x04: "return", 0x07: "del", 0x10: "home", 0x11: "end", 0x12: "left", 0x13: "up", 0x14: "right", 0x15: "down", 0x16: "pageup", 0x17: "pagedown"]
            let k = c & 0xFF_FFFF
            return (named[k] ?? ((0x30..<0x44).contains(k) ? "f\(k - 0x2F)" : nil)).map { Stroke($0, m) }
        }
        guard c >= 32, c != 127, let u = UnicodeScalar(c) else { return nil }
        return Stroke(c == 32 ? "space" : String(Character(u)).lowercased(), m)
    }
}
