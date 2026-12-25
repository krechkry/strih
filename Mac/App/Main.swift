import AppKit
import SwiftUI
import UniformTypeIdentifiers
@testable import Bombocut

@main
enum App {
    @MainActor static let delegate = AppDelegate()
    @MainActor static func main() {
        // Claude starts the same program without a window
        if CommandLine.arguments.dropFirst().first == "mcp" {
            Task { await ClaudeLink.serve(); exit(0) }
            RunLoop.main.run()
        }
        let app = NSApplication.shared
        app.delegate = delegate
        app.setActivationPolicy(SelfDrive.on ? .accessory : .regular)
        app.run()
    }
}

/// Light, dark, or as the Mac is.
enum Look: String, CaseIterable {
    case system, dark, light
    static var current: Look {
        get { Look(rawValue: UserDefaults.standard.string(forKey: "macLook") ?? "") ?? .system }
        set { UserDefaults.standard.set(newValue.rawValue, forKey: "macLook"); newValue.apply() }
    }
    func apply() {
        NSApp.appearance = switch self { case .system: nil; case .dark: NSAppearance(named: .darkAqua); case .light: NSAppearance(named: .aqua) }
    }
    var title: String {
        switch self { case .system: L("Like the Mac", "Podle Macu"); case .dark: L("Dark", "Tmavý"); case .light: L("Light", "Světlý") }
    }
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, NSWindowDelegate, NSMenuItemValidation {
    private(set) var window: MainWindow!

    func applicationDidFinishLaunching(_ n: Notification) {
        if SelfDrive.on { SelfDrive.forget() }
        // the system's own items in the menus: dictation and emoji aren't editing, the full screen is there already
        UserDefaults.standard.register(defaults: ["NSDisabledDictationMenuItem": true, "NSDisabledCharacterPaletteMenuItem": true, "NSFullScreenMenuItemEverywhere": false])
        Look.current.apply()
        FontCatalog.register()
        Grants.shared.begin()
        Desk.shared.refresh()
        Menus.build()
        ClaudeLink.shared.begin()
        window = MainWindow()
        window.delegate = self
        window.makeKeyAndOrderFront(nil)
        if SelfDrive.on { SelfDrive.begin(window) } else { NSApp.activate() }
    }

    /// Another language: every text is read again.
    func speak(_ code: String) {
        Tongue.pick(code)
        Menus.build()
        window.fill()
    }

    func applicationShouldHandleReopen(_ a: NSApplication, hasVisibleWindows v: Bool) -> Bool {
        if !v { window.makeKeyAndOrderFront(nil) }
        return true
    }

    /// A video opened from the Finder, or dropped on the icon in the Dock.
    func application(_ a: NSApplication, open urls: [URL]) {
        if SelfDrive.takes(urls) { return }
        window?.makeKeyAndOrderFront(nil)
        if let s = Desk.shared.session { s.bring(urls) } else { Desk.shared.drop(urls) }
    }

    func applicationShouldTerminate(_ a: NSApplication) -> NSApplication.TerminateReply {
        guard let s = Desk.shared.session else { return .terminateNow }
        if s.export?.running == true {
            let q = NSAlert()
            q.messageText = L("The video isn't finished yet", "Video ještě není hotové")
            q.informativeText = L("If you quit now, the export stops.", "Když teď appku ukončíš, export se zastaví.")
            q.addButton(withTitle: L("Keep going", "Nechat dojet"))
            q.addButton(withTitle: L("Quit", "Ukončit"))
            if q.runModal() == .alertFirstButtonReturn { return .terminateCancel }
        }
        Voice.shared.close()   // (a take that was just being recorded is kept)
        s.stage.pause()
        Task {
            await s.written()
            if Grants.shared.isWhole(s), let i = await s.stage.picture() { Posters.shared.put(s.id, i) }
            NSApp.reply(toApplicationShouldTerminate: true)
        }
        return .terminateLater
    }

    func windowShouldClose(_ w: NSWindow) -> Bool {
        // the red button closes the window, the app stays (as on any Mac)
        // (nobody sees any more that the microphone listens)
        if let s = Desk.shared.session, s.opened == .voice { s.opened = nil }
        Voice.shared.close()
        Desk.shared.session?.stage.pause()
        return true
    }

    @objc func act(_ i: NSMenuItem) {
        guard let a = (i.representedObject as? String).flatMap(Act.init) else { return }
        if Keys.isForField(a) { Keys.inField(a) } else { a.run() }
    }
    func validateMenuItem(_ i: NSMenuItem) -> Bool {
        guard let a = (i.representedObject as? String).flatMap(Act.init) else { return i.action.flatMap { Self.clippings[$0] }?.isPossible ?? true }
        i.state = a.isOn ? .on : .off
        if Keys.isForField(a) { i.title = a.title; return true }
        if a == .delete || a == .deleteClose || a.titleNow != a.title { i.title = a.titleNow }
        if a == .undo { i.title = [a.title, Desk.shared.session?.undoName].compactMap { $0 }.joined(separator: ": ") }
        // plain keys belong to the text that is being written
        if Keys.typing, a.strokes.first?.mods.contains(.cmd) != true { return false }
        return a.isPossible
    }
}

final class MainWindow: NSWindow {
    init() {
        super.init(contentRect: NSRect(x: 0, y: 0, width: 1440, height: 900), styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
                   backing: .buffered, defer: false)
        title = "Bombocut"
        titleVisibility = .hidden
        titlebarAppearsTransparent = true
        // an empty toolbar makes the title bar as tall as ours and centers the three buttons in it
        toolbar = NSToolbar()
        toolbarStyle = .unified
        titlebarSeparatorStyle = .none
        minSize = NSSize(width: 1080, height: 680)
        isReleasedWhenClosed = false
        backgroundColor = Ink.nsBack
        tabbingMode = .disallowed
        fill()
        let free = (NSScreen.main ?? NSScreen.screens.first)?.visibleFrame.size ?? NSSize(width: 1600, height: 1000)
        setContentSize(NSSize(width: min(1440, free.width * 0.94), height: min(900, free.height * 0.94)))
        center()
        if !SelfDrive.on { setFrameAutosaveName("main") }
    }

    // MARK: As large as the screen

    /// Where it was before it grew.
    private var small: NSRect?
    private var grew = Date.distantPast
    private var free: NSRect? { (screen ?? NSScreen.main)?.visibleFrame }
    override var isZoomed: Bool { free.map { f in abs(frame.minX - f.minX) + abs(frame.minY - f.minY) + abs(frame.width - f.width) + abs(frame.height - f.height) < 8 } ?? false }

    /// Fills everything the menu bar and the Dock leave free, the next time it goes back to what it was. A double click on
    /// the top, the menu Window and the green button with Option all come here.
    override func performZoom(_ sender: Any?) { zoom(sender) }
    override func zoom(_ sender: Any?) {
        // (one double click can come twice, from the system and from the strip)
        guard let free, !styleMask.contains(.fullScreen), Date().timeIntervalSince(grew) > 0.5 else { return }
        grew = Date()
        if isZoomed {
            let w = min(1440, free.width * 0.85), h = min(900, free.height * 0.85)
            var to = small ?? NSRect(x: free.midX - w / 2, y: free.midY - h / 2, width: w, height: h)
            if !free.insetBy(dx: -40, dy: -40).contains(to) { to = to.intersection(free) }   // another screen meanwhile
            if to.width < minSize.width || to.height < minSize.height { to = NSRect(x: free.midX - w / 2, y: free.midY - h / 2, width: max(minSize.width, w), height: max(minSize.height, h)) }
            setFrame(to, display: true, animate: true)
        } else {
            small = frame
            setFrame(free, display: true, animate: true)
        }
    }

    func fill() {
        let v = NSHostingView(rootView: Root().allowsWindowActivationEvents(SelfDrive.on ? true : nil))   // a walk also drags in a window that isn't active
        v.sizingOptions = []
        v.safeAreaRegions = []   // the title bar is ours: a list must not reach under it and take its clicks
        contentView = v
    }

    override func sendEvent(_ e: NSEvent) {
        if e.type == .keyDown, Keys.press(e) { return }
        if e.type == .leftMouseDown || e.type == .rightMouseDown { Keys.clicked(e.locationInWindow, in: self) }
        super.sendEvent(e)
    }

    /// A click anywhere else ends writing.
    func endTyping() { if Keys.typing { makeFirstResponder(nil) } }
}

/// Everything in the window.
struct Root: View {
    private let desk = Desk.shared
    @State private var over = false

    var body: some View {
        ZStack(alignment: .bottom) {
            switch desk.place {
            case .home: HomeView(desk: desk).transition(.opacity)
            case .edit(let s): EditorView(s: s).id(ObjectIdentifier(s)).transition(.opacity)
            case .talk(let s): TalkView(s: s).id(s.id).transition(.opacity)
            }
            if over { DropGlow().allowsHitTesting(false) }
            if let u = desk.asked { AskCard(desk: desk, urls: u) }
            if let r = desk.reel { ReelCard(desk: desk, shots: r) }
            if let v = desk.vlog { VlogCard(desk: desk, shots: v) }
            if let b = desk.bringing { BringCard(b: b) }
            if ProjectFiles.shared.work != nil { ProjectFilesCard() }
            FolderQuestion()
            if let q = LogQuestion.shared.asked { LogCard(kinds: q.kinds) }
            if let f = desk.finder { FinderView(f: f) }
            if desk.settings != nil { SettingsCard(desk: desk) }
            if let s = desk.says { SayLine(say: s).padding(.bottom, 26).transition(.move(edge: .bottom).combined(with: .opacity)) }
        }
        .ignoresSafeArea()
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .foregroundStyle(Ink.text)
        .modifier(FromPhotosLayer())
        .onDrop(of: [.fileURL, .movie, .image], isTargeted: $over) { items in
            Task { @MainActor in
                let urls = await Dropped.urls(items)
                if let s = desk.session { s.bring(urls) } else { desk.drop(urls) }
            }
            return true
        }
    }
}

enum Dropped {
    static func urls(_ items: [NSItemProvider]) async -> [URL] {
        var out: [URL] = []
        for i in items {
            if i.canLoadObject(ofClass: URL.self) {
                if let u = await withCheckedContinuation({ (c: CheckedContinuation<URL?, Never>) in _ = i.loadObject(ofClass: URL.self) { u, _ in c.resume(returning: u) } }) { out.append(u) }
            } else if let t = [UTType.movie, .image].first(where: { i.hasItemConformingToTypeIdentifier($0.identifier) }) {
                // (dragged out of an app that has no file for it, Photos for one)
                if let u = await withCheckedContinuation({ (c: CheckedContinuation<URL?, Never>) in _ = i.loadFileRepresentation(forTypeIdentifier: t.identifier) { u, _ in c.resume(returning: u.flatMap { try? FromPhotos.keep($0) }) } }) { out.append(u) }
            }
        }
        return out
    }
}

private struct DropGlow: View {
    var body: some View {
        RoundedRectangle(cornerRadius: 10).stroke(Ink.pick, lineWidth: 3).padding(5)
            .background(Ink.back.opacity(0.35))
    }
}

private struct SayLine: View {
    let say: Desk.Say
    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 9) {
            Image(systemName: say.bad ? "exclamationmark.triangle.fill" : "checkmark.circle.fill").foregroundStyle(say.bad ? Ink.warn : Ink.pick)
            // (a number and its unit stay on one line)
            Text(say.text.replacingOccurrences(of: "(\\d) (s|dB|%|MB|GB)(?=[ .,)]|$)", with: "$1\u{00A0}$2", options: .regularExpression)).font(.body13).foregroundStyle(Ink.text).fixedSize(horizontal: false, vertical: true)
        }
        .padding(.horizontal, 16).padding(.vertical, 11)
        .background(RoundedRectangle(cornerRadius: 11).fill(Ink.control)).overlay(RoundedRectangle(cornerRadius: 11).stroke(Ink.line)).onTop("says")
        .shadow(color: .black.opacity(0.25), radius: 14, y: 6).frame(maxWidth: 560)
        .onTapGesture { withAnimation { Desk.shared.says = nil } }
    }
}
