import AVFoundation
import AppKit
import SwiftUI
@testable import Bombocut

/// Walks through the app by itself: real mouse and key events sent into its own window, pictures of the window drawn by
/// the app. For tests at a Mac nobody sits at: it needs no permission and never takes the screen or the mouse.
/// Only in the debug build, `BOMBOCUT_DRIVE` names the script.
@MainActor
enum SelfDrive {
    #if DEBUG
    nonisolated static let script = ProcessInfo.processInfo.environment["BOMBOCUT_DRIVE"]
    #else
    nonisolated static let script: String? = nil
    #endif
    nonisolated static var on: Bool { script != nil }

    private static var w: MainWindow!
    private static var out = URL(fileURLWithPath: "/tmp")
    private static var number = 0

    /// How long the timeline takes for one move of the mouse and for drawing itself, in milliseconds.
    private static var took: [String: [Double]] = [:]
    static func timed(_ what: String, _ go: () -> Void) {
        guard on else { return go() }
        let t = CACurrentMediaTime()
        go()
        took[what, default: []].append((CACurrentMediaTime() - t) * 1000)
    }
    private static func sayTimes() {
        for (k, t) in took.sorted(by: { $0.key < $1.key }) { let s = t.sorted(); log("  \(k): \(s.count) times, middle \(String(format: "%.1f", s[s.count / 2])) ms, worst \(String(format: "%.1f", s.last!)) ms") }
        took = [:]
    }

    /// Every walk starts with the settings a new person has.
    static func forget() {
        for k in UserDefaults.standard.dictionaryRepresentation().keys where k.hasPrefix("mac") { UserDefaults.standard.removeObject(forKey: k) }
    }

    /// A question of the system over the window: nobody is there to answer it.
    static var yes = true
    static func asked(_ a: NSAlert) -> Bool? {
        guard on else { return nil }
        log("  asks: \(a.messageText) \(a.informativeText) [\(a.buttons.map(\.title).joined(separator: " | "))] \(yes ? "yes" : "no")")
        return yes
    }

    static func begin(_ window: MainWindow) {
        w = window
        out = URL(fileURLWithPath: ProcessInfo.processInfo.environment["BOMBOCUT_SHOTS"] ?? NSTemporaryDirectory())
        try? FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)
        // SwiftUI only makes its elements when somebody reads them
        NSApp.perform(NSSelectorFromString("accessibilitySetValue:forAttribute:"), with: true, with: "AXEnhancedUserInterface")
        // off the screen nobody sees it, and it draws all the same
        w.setFrame(NSRect(x: 60, y: 60, width: 1440, height: 900), display: true)
        w.orderFrontRegardless()
        Task {
            await wait(0.6)
            let text = (try? String(contentsOfFile: script!, encoding: .utf8)) ?? ""
            for line in text.split(separator: "\n") where !line.hasPrefix("#") {
                do { try await run(String(line)) } catch { log("FAILED \(line): \(error.localizedDescription)"); if !line.hasPrefix("?") { exit(1) } }
            }
            await Desk.shared.session?.written()
            if let t = Desk.shared.session?.frames.times.sorted(), !t.isEmpty { log("frames while trimming: \(t.count), middle \(Int(t[t.count / 2])) ms, worst \(Int(t.last!)) ms") }
            log("done")
            exit(0)
        }
    }

    /// Files the system hands over while a script waits for them.
    private static var handed: [URL]?
    static func takes(_ urls: [URL]) -> Bool { guard on, handed != nil else { return false }; handed = urls; return true }

    static func log(_ s: String) { FileHandle.standardError.write(Data((s + "\n").utf8)) }
    static func wait(_ s: Double) async { try? await Task.sleep(for: .seconds(s)) }

    /// One line of a script: a word and what belongs to it.
    private static func run(_ line: String) async throws {
        let line = line.hasPrefix("?") ? String(line.dropFirst()) : line
        let word = line.prefix { $0 != " " }, rest = line.dropFirst(word.count).trimmingCharacters(in: .whitespaces)
        let n = rest.split(separator: " ").compactMap { Double($0) }
        let desk = Desk.shared
        switch word {
        case "wait": await wait(n.first ?? 0.5)
        case "times": sayTimes()   // and from now on again
        case "size": w.setFrame(NSRect(x: 60, y: 60, width: n[0], height: n[1]), display: true); await wait(0.3)
        case "order": if let s = Desk.shared.session { s.order = ShotOrder(rawValue: String(rest.split(separator: " ")[0])) ?? .added; s.orderBack = rest.hasSuffix("back"); log("  order " + s.shown.map(\.name).joined(separator: ", ")) }   // the menu can't be opened here
        case "zoom": NSApp.sendAction(#selector(NSWindow.performZoom), to: w, from: nil); await wait(0.6)   // as the menu does
        case "frame": print("window", w.frame, "zoomed", w.isZoomed, "screen", w.screen?.visibleFrame ?? .zero)
        case "look": Look.current = Look(rawValue: rest) ?? .system; await wait(0.3)
        case "tongue": App.delegate.speak(rest); w = App.delegate.window; await wait(0.3)
        case "shot": await shot(rest)
        case "click": try await click(at(rest))
        case "double": try await click(at(rest), count: 2)
        case "right": try await click(at(rest), right: true)
        case "hover":
            let p = try at(rest)
            mouse(.mouseMoved, p)
            // (the system only tells SwiftUI about a real mouse)
            let e = NSEvent.mouseEvent(with: .mouseMoved, location: CGPoint(x: p.x, y: w.contentView!.bounds.height - p.y), modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: w.windowNumber, context: nil, eventNumber: 0, clickCount: 0, pressure: 0)!
            func hosts(_ v: NSView) -> [NSView] { (String(describing: type(of: v)).contains("HostingView") ? [v] : []) + v.subviews.flatMap(hosts) }
            for v in hosts(w.contentView!) { v.mouseMoved(with: e) }
            if let t = desk.session?.zoom.view, t.bounds.contains(t.convert(e.locationInWindow, from: nil)) { t.mouseMoved(with: e) }
            // what it comes over hears of it before what it leaves: SwiftUI promises no order either
            for into in [true, false] { for (id, u) in under where u.0.contains(p) == into && u.1 != into { under[id]?.1 = into; u.2(into) } }
            await wait(0.25)
        #if DEBUG
        case "tips": try await tips(rest)   // "tips", "tips TrackHeads": shows every tool tip there, one after another
        case "tip":   // "tip 14 250": the mouse has come to a stop there, the tool tip is on its way. "tip": what it says.
            if rest.isEmpty { await wait(1.2); log("  tip: \(Tips.seen.joined(separator: " | "))") } else { try Tips.start(at(rest), in: w) }
        #endif
        case "drag":   // x y x y [steps], or a place on the timeline: see `at`
            let parts = rest.components(separatedBy: " -> ")
            try await drag(at(parts[0]), at(parts[1]))
        case "hold": holding = true; defer { holding = false }   // a drag that stays in the hand, until "let go"
            let parts = rest.components(separatedBy: " -> ")
            held = try at(parts[1])
            try await drag(at(parts[0]), held)
        case "letgo": mouse(.leftMouseUp, held); await wait(0.35)
        case "key": await key(rest)
        case "type": for c in rest { await key(String(c), text: true) }
        case "drop":   // files as if dropped on the window
            let urls = rest.components(separatedBy: "|").map { URL(fileURLWithPath: $0) }
            if let s = desk.session { s.bring(urls) } else { desk.drop(urls) }
            await wait(0.4)
        case "bbc":   // "bbc FILE": the open project saved as a file, as if picked in the panel ("drop FILE" opens one)
            if let p = desk.session?.doc.project { ProjectFiles.shared.save(p, to: URL(fileURLWithPath: rest)) }
            for _ in 0..<400 where ProjectFiles.shared.work != nil { await wait(0.05) }
        case "carry":   // "carry bombocut-add:cut:fade -> clip 2 0.1": a thing from a panel held over the timeline and let go
            let parts = rest.components(separatedBy: " -> ")
            guard let t = desk.session?.zoom.view else { throw EditError("no timeline") }
            // "carry shot Reka -> V 2 5": footage from the panel by its name
            let shots = parts[0].hasPrefix("shot ") ? parts[0].dropFirst(5).components(separatedBy: "|") : []
            let f = Carried(shots.isEmpty ? parts[0] : ShelfDrag.text(shots.compactMap(inPanel)), try at(parts[1]), w)
            guard t.draggingEntered(f) != [] else { throw EditError("nothing takes it there") }
            if parts.count > 2 { try await run("shot " + parts[2]) }
            guard t.performDragOperation(f) else { throw EditError("it was not taken") }
            t.draggingEnded(f)
            await wait(0.4)
        case "into":   // "into shot Reka|Most -> @Zvuky -> name": footage (or "folder Zvuky", or files by their path) let go over the panel
            let parts = rest.components(separatedBy: " -> "), p = try at(parts[1])
            guard let s = desk.session, let c = w.contentView else { throw EditError("no project") }
            // the system asks every view under the mouse that takes drags, from the inner one out
            func takers(_ v: NSView, _ q: CGPoint) -> [NSView] {
                guard !v.isHidden, v.bounds.contains(v.convert(q, from: nil)) else { return [] }
                return v.subviews.reversed().flatMap { takers($0, q) } + (v.registeredDraggedTypes.isEmpty ? [] : [v])
            }
            let f: Carried
            if parts[0].hasPrefix("/") { f = Carried(parts[0], p, w) } else if parts[0].hasPrefix("folder ") {
                guard let x = s.doc.shelf.folders.first(where: { $0.name == parts[0].dropFirst(7) }) else { throw EditError("no such folder") }
                _ = Held.take(.folders([x.id]), s.doc.shelf.all(s.shots.map(\.file), in: x.id))
                f = Carried(Held.text, p, w)
            } else {
                let some = parts[0].dropFirst(5).components(separatedBy: "|").compactMap(inPanel)
                _ = Held.take(some.contains { s.area($0) != .project } ? .always : .files(some), some)
                f = Carried(Held.text, p, w)
            }
            let all = takers(c, f.draggingLocation)
            var first: NSDragOperation = []
            guard let v = all.first(where: { first = $0.draggingEntered(f); return first != [] }) else { throw EditError("nothing takes it there, asked \(all.map { type(of: $0) })") }
            for _ in 0..<3 { f._lastDragDestinationOperation = v.draggingUpdated(f); await wait(0.05) }
            log("  into: \(first.rawValue), landing \(s.landing.map { "\($0)" } ?? "nowhere")")
            if parts.count > 2 { try await run("shot " + parts[2]) }
            guard v.prepareForDragOperation(f), v.performDragOperation(f) else { throw EditError("it was not taken") }
            v.concludeDragOperation(f)
            v.draggingEnded(f)
            await wait(0.5)
        case "reply": yes = rest != "no"   // what is answered to a question of the system
        case "own":   // what lies in the two folders that are in every project
            log("  GIFs \(desk.session?.gifsShown.reduce(0) { $0 + $1.some.count } ?? 0), own: " + AtHand.shared.things.map { "\($0.call) \($0.name) (\($0.kind.rawValue)\(Clip.isClear($0.file) ? ", see-through" : "")\(FileManager.default.fileExists(atPath: Paths.mediaURL($0.file).path) ? "" : ", NO FILE"))" }.joined(separator: ", "))
        case "tree": for l in desk.session?.lines ?? [] { if case .folder(let f, let d, let n, let o) = l { log("  " + String(repeating: "  ", count: d) + f.name + " \(n)" + (o ? "" : " +")) } }; log("  loose: " + (desk.session?.shots.filter { desk.session?.doc.shelf.place[$0.file] == nil }.count).map(String.init)!)
        case "access":   // what the app may read: the folders for Claude and the footage of the open project
            for f in ClaudeLink.shared.folders {
                var stale = false
                do {
                    let u = try URL(resolvingBookmarkData: f.mark, options: [.withSecurityScope, .withoutUI, .withoutMounting], bookmarkDataIsStale: &stale)
                    let ok = u.startAccessingSecurityScopedResource()
                    log("  folder \(f.name): \(ok ? "let in" : "NOT let in")\(stale ? ", stale" : ""), \((try? FileManager.default.contentsOfDirectory(atPath: u.path).count).map(String.init) ?? "NOTHING") files")
                } catch { log("  folder \(f.name): LOST, \(error.localizedDescription)") }
            }
            for x in desk.session?.shots ?? [] {
                let u = Paths.mediaURL(x.file), n = (try? FileHandle(forReadingFrom: u))?.readData(ofLength: 16).count ?? 0
                log("  shot \(x.name): \(n == 16 ? "can be read" : "CAN'T be read") at \(u.resolvingSymlinksInPath().path)")
            }
        case "folder": ClaudeLink.shared.letIn(URL(fileURLWithPath: rest))
        case "reach":   // what the window knows about the footage, without opening anything
            log("  can't read \(Grants.shared.bad.count), folders \(ClaudeLink.shared.folders.count) + \(Grants.own().count)")
            for g in Reading.groups(Grants.shared.bad) { log("    \(g.why.why): \(Grants.names(g.files, 20))") }
        case "pick":   // "pick FOLDER": as if picked in the panel the button opens. "pick": the one the system hands over (open -a), nothing else lets a sandbox in
            guard let t = Grants.troubles(Grants.shared.bad).first else { throw EditError("there is nothing to pick a folder for") }
            log("  asks for \(t.folder)")
            if rest.isEmpty { handed = []; for _ in 0..<300 where handed!.isEmpty { await wait(0.1) } }
            guard let u = rest.isEmpty ? handed?.first : URL(fileURLWithPath: rest) else { throw EditError("no folder came") }
            handed = nil
            await Grants.shared.give(u, t)
        case "claude":   // "claude edit {...}": what Claude would do, through the same line. PROJECT is the open one. "claude quit" hangs up.
            let i = rest.firstIndex(of: " ") ?? rest.endIndex
            try await claude(String(rest[..<i]), rest[i...].trimmingCharacters(in: .whitespaces).replacingOccurrences(of: "PROJECT", with: (desk.session?.id ?? desk.projects.first?.id)?.uuidString ?? "").replacingOccurrences(of: "REV", with: String(desk.session?.doc.rev ?? 0)))
        case "later":   // "later 2 click @Text": meanwhile the next lines go on
            Task { await wait(n.first ?? 1); do { try await run(rest.drop { $0.isNumber || $0 == "." || $0 == " " }.description) } catch { log("FAILED later \(rest): \(error.localizedDescription)"); exit(1) } }
        case "answer": guard answered.contains(rest) else { throw EditError("Claude was not told: \(rest)") }
        case "speech":   // "speech FOLDER": the speech model from there, in a sandbox that has none
            let to = SpeechModel.parakeet.folder
            try FileManager.default.createDirectory(at: to.deletingLastPathComponent(), withIntermediateDirectories: true)
            if !FileManager.default.fileExists(atPath: to.path) { try FileManager.default.copyItem(at: URL(fileURLWithPath: rest), to: to) }
        case "encoder":   // "encoder hangs 2": the next 2 exports get stuck, "encoder goes": it answers again
            Hang.shared.set(rest == "goes" ? nil : Int(n.first ?? 1))
        case "busy":   // "busy Reka": Claude is making that video, "busy": it is done
            if waitsFor == nil {
                Drawing.lock = Folders.support.appendingPathComponent("export.lock")
                waitsFor = open(Drawing.lock.path, O_CREAT | O_RDWR, 0o600)
            }
            if rest.isEmpty { ftruncate(waitsFor!, 0); flock(waitsFor!, LOCK_UN); return }
            flock(waitsFor!, LOCK_EX | LOCK_NB)
            let d = try JSONEncoder().encode(Drawing.Turn(video: rest, claude: true))
            _ = d.withUnsafeBytes { pwrite(waitsFor!, $0.baseAddress, d.count, 0) }
        case "plays":   // "plays 5": plays that many seconds from the playhead and says how many pictures there were to see
            guard let st = desk.session?.stage, let item = st.player.currentItem else { throw EditError("nothing to play") }
            let look = AVPlayerItemVideoOutput(pixelBufferAttributes: nil), long = n.first ?? 4
            item.add(look)
            st.play()
            let began = CACurrentMediaTime()
            var last = -1.0, seen: [(at: Double, shows: Double)] = []
            while CACurrentMediaTime() - began < long {
                let t = look.itemTime(forHostTime: CACurrentMediaTime())
                var at = CMTime.zero
                if look.hasNewPixelBuffer(forItemTime: t), look.copyPixelBuffer(forItemTime: t, itemTimeForDisplay: &at) != nil, at.seconds > last + 0.0005 {
                    last = at.seconds
                    seen.append((CACurrentMediaTime() - began, last))
                }
                try? await Task.sleep(for: .milliseconds(4))
            }
            st.pause()
            item.remove(look)
            let stopped = CACurrentMediaTime()
            await st.rested()
            // (the player gets going first: smooth is what comes after the first half a second)
            let on = seen.filter { $0.at > 0.5 }, gaps = zip(on.dropFirst(), on).map { ($0.at - $1.at) * 1000 }
            let all = on.isEmpty ? 0 : Int(((on.last!.shows - on.first!.shows) / st.frame).rounded()) + 1
            log(String(format: "  played: the first picture after %.0f ms, then %d of %d, waits over 80 ms: %@, the exact one %.0f ms after the stop", (seen.first?.at ?? 0) * 1000, on.count, all,
                       gaps.filter { $0 > 80 }.map { String(Int($0)) }.joined(separator: " "), (CACurrentMediaTime() - stopped) * 1000))
        case "scrubs":   // "scrubs 40": the playhead goes that many places, one every 1/60 s, and how many pictures it drew
            guard let st = desk.session?.stage else { throw EditError("nothing to scrub") }
            var waits: [Double] = []
            for k in 0..<Int(n.first ?? 40) {
                let t = CACurrentMediaTime()
                st.seek(st.length * Double((k * 7) % 97) / 97)
                while !st.isThere { try? await Task.sleep(for: .milliseconds(1)) }
                waits.append((CACurrentMediaTime() - t) * 1000)
            }
            waits.sort()
            log(String(format: "  scrubbed: a picture after %.0f ms, the slowest %.0f ms", waits[waits.count / 2], waits.last!))
        case "home": desk.goHome(); await wait(0.5)
        case "settled":
            for _ in 0..<400 where desk.bringing != nil { await wait(0.05) }
            await wait(0.2)
            await desk.session?.stage.rested()
            await desk.session?.written()
            await wait(0.25)
        case "until":   // text on the screen
            for _ in 0..<Int((n.first ?? 60) * 5) { if !find(rest.drop { $0.isNumber || $0 == " " }.description).isEmpty { return }; await wait(0.2) }
            throw EditError("never came: \(rest)")
        case "say": say()
        case "scroll":   // "scroll x y down"
            let v = w.contentView!.hitTest(CGPoint(x: n[0], y: w.contentView!.bounds.height - n[1]))
            guard let q = v as? NSScrollView ?? v?.enclosingScrollView else { throw EditError("nothing scrolls there") }
            q.contentView.scroll(to: q.contentView.constrainBoundsRect(q.contentView.bounds.offsetBy(dx: 0, dy: n[2])).origin)   // (not past the end, as by hand)
            q.reflectScrolledClipView(q.contentView)
            await wait(0.3)
        case "glide":   // "glide x y 40 200": 200 frames, 40 points each, and how long each of them took to make
            let v = w.contentView!.hitTest(CGPoint(x: n[0], y: w.contentView!.bounds.height - n[1]))
            guard let q = v as? NSScrollView ?? v?.enclosingScrollView else { throw EditError("nothing scrolls there") }
            var took: [Double] = [], down = n[2]
            for _ in 0..<Int(n[3]) {
                let from = CACurrentMediaTime(), was = q.contentView.bounds.origin.y
                q.contentView.scroll(to: q.contentView.constrainBoundsRect(q.contentView.bounds.offsetBy(dx: 0, dy: down)).origin)
                q.reflectScrolledClipView(q.contentView)
                w.contentView!.layoutSubtreeIfNeeded(); w.displayIfNeeded(); CATransaction.flush()
                RunLoop.main.run(mode: .default, before: Date())
                took.append((CACurrentMediaTime() - from) * 1000)
                if q.contentView.bounds.origin.y == was { down = -down }
                await wait(0.004)
            }
            took.sort()
            log(String(format: "  a frame: half of them under %.1f ms, 95 of 100 under %.1f ms, the longest %.1f ms, over 16.7 ms: ", took[took.count / 2], took[took.count * 95 / 100], took.last ?? 0) + "\(took.filter { $0 > 16.7 }.count) of \(took.count)")
        case "with": hands = rest.contains("alt") ? .option : rest.contains("cmd") ? .command : rest.contains("shift") ? .shift : []   // "with alt": held until the next "with"
        case "space":   // "space down PLACE", "space up": held over something while the mouse does something
            if rest.hasPrefix("down") { let p = try at(String(rest.dropFirst(5))); wheelAt = CGPoint(x: p.x, y: w.contentView!.bounds.height - p.y) }
            await space(down: rest.hasPrefix("down"))
            wheelAt = nil
        case "wheel":   // "wheel PLACE -> 12 [cmd] [x 5]": the wheel over something
            let parts = rest.components(separatedBy: " -> "), p = try at(parts[0]), more = parts[1].split(separator: " ").map(String.init)
            guard let v = w.contentView!.hitTest(CGPoint(x: p.x, y: w.contentView!.bounds.height - p.y)),
                  let c = CGEvent(scrollWheelEvent2Source: nil, units: .pixel, wheelCount: 2, wheel1: Int32(more[0])!, wheel2: more.count > 1 ? Int32(more.last!) ?? 0 : 0, wheel3: 0) else { throw EditError("nothing there") }
            for (k, f) in [("cmd", CGEventFlags.maskCommand), ("alt", .maskAlternate), ("shift", .maskShift)] where more.contains(k) { c.flags = f }
            let at = w.convertPoint(toScreen: CGPoint(x: p.x, y: w.contentView!.bounds.height - p.y))
            c.location = CGPoint(x: at.x, y: (NSScreen.screens.first?.frame.height ?? 0) - at.y)
            guard let e = NSEvent(cgEvent: c) else { throw EditError("no wheel") }
            wheelAt = CGPoint(x: p.x, y: w.contentView!.bounds.height - p.y)
            v.scrollWheel(with: e)
            wheelAt = nil
            await wait(0.3)
        case "who": log("  writes in: \(w.firstResponder.map { String(describing: $0).prefix(60) } ?? "nobody")" + (n.count < 2 ? "" : ", under the mouse: " + String(describing: w.contentView!.hitTest(CGPoint(x: n[0], y: w.contentView!.bounds.height - n[1])) as Any).prefix(90)))
        case "lines": for t in desk.session?.p.captionTracks ?? [] { log("  \(t.style.fontName ?? "system") lines \(t.style.lines)x\(t.style.maxChars): " + t.cues.map { String(format: "%.2f-%.2f ", $0.start, $0.end) + $0.text.replacingOccurrences(of: "\n", with: "/") + ($0.disabled == true ? " (off)" : "") }.joined(separator: " | ")) }
        case "state": state(rest)
        case "expect": try expect(rest)
        case "over":   // "over name": a picture of the list that has opened from a button
            let all = NSApp.windows.filter { $0 !== w && $0.isVisible && $0.frame.width > 60 && $0.frame.height > 30 }
            log("  over: " + all.map { "\(type(of: $0)) \(Int($0.frame.width))x\(Int($0.frame.height))" }.joined(separator: ", "))
            if let v = all.first?.contentView?.superview ?? all.first?.contentView, let dir = ProcessInfo.processInfo.environment["BOMBOCUT_SHOTS"], let rep = v.bitmapImageRepForCachingDisplay(in: v.bounds) {
                v.cacheDisplay(in: v.bounds, to: rep)
                try? rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: dir).appendingPathComponent(rest + ".png"))
            }
        case "press":   // "press Text": a button in what has opened over the window (a popover is a window of its own)
            let all = NSApp.windows.filter { $0 !== w && $0.isVisible && $0.contentView != nil }
            guard let (o, e) = all.lazy.compactMap({ o in elements(o).first { $0.label.localizedCaseInsensitiveContains(rest) }.map { (o, $0) } }).first else { throw EditError("not in what is open: \(rest)") }
            let p = NSPoint(x: e.frame.midX, y: o.contentView!.bounds.height - e.frame.midY)
            for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
                number += 1
                guard let x = NSEvent.mouseEvent(with: type, location: p, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: o.windowNumber, context: nil, eventNumber: number, clickCount: 1, pressure: 1) else { continue }
                NSApp.postEvent(x, atStart: false)
                await wait(0.05)
            }
            await wait(0.4)
        case "seek": desk.session?.stage.seek(n[0]); await wait(0.25)
        case "menu": for m in NSApp.mainMenu!.items { m.submenu!.delegate?.menuNeedsUpdate?(m.submenu!); log("  \(m.submenu!.title): " + m.submenu!.items.filter { !$0.isSeparatorItem && !$0.isHidden && !$0.isAlternate }.map { "\($0.title) [\($0.keyEquivalent)]\(($0.target as? NSMenuItemValidation)?.validateMenuItem($0) == false ? " off" : "")" }.joined(separator: ", ")) }
        case "choose":   // a menu item by its name, as if picked with the mouse
            for m in NSApp.mainMenu!.items { m.submenu!.delegate?.menuNeedsUpdate?(m.submenu!) }
            let all = NSApp.mainMenu!.items.flatMap { $0.submenu!.items }.flatMap { [$0] + ($0.submenu?.items ?? []) }
            guard let i = all.first(where: { $0.title == rest }), let a = i.action else { throw EditError("no such item: \(rest)") }
            guard (i.target as? NSMenuItemValidation)?.validateMenuItem(i) != false else { throw EditError("it can't be picked now: \(rest)") }
            NSApp.sendAction(a, to: i.target, from: i)
            await wait(0.4)
        case "keysfrom": Keys.fromFile?(URL(fileURLWithPath: rest)); await wait(0.3)   // a file of keys, as if picked in the panel
        case "help":   // what the search field in the Help menu would find
            HelpSearch.shared.searchForItems(withSearch: rest, resultLimit: 8) { all in for x in all { log("  help: " + HelpSearch.shared.localizedTitles(forItem: x).joined(separator: " > ")) } }
        case "helpdo":
            var first: Any?
            HelpSearch.shared.searchForItems(withSearch: rest, resultLimit: 8) { first = $0.first }
            guard let first else { throw EditError("Help finds nothing for \(rest)") }
            HelpSearch.shared.performAction(forItem: first)
        case "list": for e in elements() { log("  \(e.label) \(e.frame)") }
        default: throw EditError("no such step: \(word)")
        }
    }

    // MARK: Things on the screen

    private struct Element { var label: String; var frame: CGRect; var role: String; var seen = true }
    /// What assistive technology would read, with places in the window (from the top left).
    private static func elements(_ other: NSWindow? = nil) -> [Element] {
        let w: NSWindow = other ?? Self.w
        var out: [Element] = []
        let high = w.contentView!.bounds.height, origin = w.contentRect(forFrameRect: w.frame).origin
        func get(_ o: NSObject, _ k: String) -> Any? { o.responds(to: NSSelectorFromString(k)) ? o.value(forKey: k) : nil }
        func walk(_ o: Any, _ deep: Int, _ room: CGRect) {
            guard deep < 80, let e = o as? NSObject else { return }
            let f = (get(e, "accessibilityFrame") as? NSValue)?.rectValue ?? .zero
            let texts = ["accessibilityLabel", "accessibilityTitle", "accessibilityValue"].compactMap { get(e, $0) as? String }.filter { !$0.isEmpty }
            let role = get(e, "accessibilityRole") as? String ?? ""
            // (what is scrolled out of its panel has a place too, but the mouse can't reach it there)
            let room = role == NSAccessibility.Role.scrollArea.rawValue && f.width > 0 ? room.intersection(f) : room
            if let t = texts.first, f.width > 0 {
                out.append(Element(label: t, frame: CGRect(x: f.minX - origin.x, y: high - (f.maxY - origin.y), width: f.width, height: f.height), role: role, seen: room.contains(CGPoint(x: f.midX, y: f.midY))))
            }
            for c in get(e, "accessibilityChildren") as? [Any] ?? [] { walk(c, deep + 1, room) }
        }
        walk(w, 0, .infinite)
        return out
    }
    /// Footage, a thing of the person or a GIF by its name.
    private static func inPanel(_ name: String) -> String? {
        let s = Desk.shared.session
        return s?.shots.first { $0.name == name }?.file ?? AtHand.shared.shots.first { $0.name == name }?.file ?? GifItem.app.first { $0.name == name }?.file
    }

    private static func find(_ t: String) -> [Element] {
        let all = elements()
        let same = all.filter { $0.label == t }
        return same.isEmpty ? all.filter { $0.label.localizedCaseInsensitiveContains(t) } : same
    }

    /// "120 300" a point from the top left, "@Text" the thing with this text ("@Text#2" the second one), "clip 2 0.5" half way through the second
    /// clip, "edge 2 start", "cut 2", "time 3.5" on the ruler, "V 2 3.5" on a track, "track 3.5 over" above the highest one.
    private static func at(_ t: String) throws -> CGPoint {
        if t.hasPrefix("@") {
            // ("@Sound#2": the second thing with this text)
            let part = t.dropFirst().split(separator: "#", maxSplits: 1).map(String.init), name = part[0], n = part.count > 1 ? Int(part[1]) ?? 1 : 1, all = find(name).filter(\.seen)
            guard all.count >= n else { throw EditError("not on the screen: \(name)") }
            let e = all[n - 1]
            return CGPoint(x: e.frame.midX, y: e.frame.midY)
        }
        let w0 = t.split(separator: " ").map(String.init), n = w0.compactMap { Double($0) }
        guard let first = w0.first else { throw EditError("no place") }
        if first == "pic", let s = Desk.shared.session {   // a part of the picture, 0 to 1
            func stage(_ v0: NSView) -> StageView? { if let x = v0 as? StageView { return x }; for q in v0.subviews { if let x = stage(q) { return x } }; return nil }
            guard let st = stage(w.contentView!) else { throw EditError("no picture") }
            _ = s
            let p = st.convert(CGPoint(x: st.picture.minX + n[0] * st.picture.width, y: st.picture.minY + n[1] * st.picture.height), to: nil)
            return CGPoint(x: p.x, y: w.contentView!.bounds.height - p.y)
        }
        if Double(first) != nil, n.count >= 2 { return CGPoint(x: n[0], y: n[1]) }
        if first == "word" {   // the n-th word of a transcript
            func text(_ v: NSView) -> TranscriptScroll? { if let x = v as? TranscriptScroll { return x }; for q in v.subviews { if let x = text(q) { return x } }; return nil }
            guard let p = text(w.contentView!)?.place(Int(n[0]) - 1) else { throw EditError("no such word") }
            return CGPoint(x: p.x, y: w.contentView!.bounds.height - p.y)
        }
        guard let s = Desk.shared.session, let v = s.zoom.view else { throw EditError("no timeline") }
        let o = v.convert(CGPoint.zero, to: w.contentView), top = CGPoint(x: o.x, y: w.contentView!.isFlipped ? o.y : w.contentView!.bounds.height - o.y)
        func spot(_ time: Double, _ y: CGFloat, _ dx: CGFloat = 0) -> CGPoint { CGPoint(x: top.x + TimelineView.head + CGFloat(time * v.px) - v.ox + dx, y: top.y + y) }
        let video = v.rows.first { $0.kind == .pic(1) }!, highest = v.rows.first { $0.kind.isPic }!, lowest = v.rows.last!
        let mid = v.top(video) + min(30, video.h * 0.6)
        let clips = v.items.filter { $0.kind == .pic(1) }.sorted { $0.start < $1.start }
        switch first {
        case "clip": let i = clips[Int(n[0]) - 1]; return spot(i.start + (i.end - i.start) * (n.count > 1 ? n[1] : 0.5), mid)
        case "edge": let i = clips[Int(n[0]) - 1]; return w0[2] == "start" ? spot(i.start, mid, 5) : spot(i.end, mid, -5)
        case "cut": return spot(clips[Int(n[0]) - 1].end, mid)
        case "time": return spot(n[0], 12)
        case "join", "diamond", "bend", "plus", "slipoff":   // "join 1 start", "diamond 2", "bend 3 2" (clip, point), "plus all"
            guard let q = v.place(of: "\(first)", n.map { Int($0) }, "\(w0.last ?? "")") else { throw EditError("not on the timeline: \(t)") }
            return CGPoint(x: top.x + TimelineView.head + q.x, y: top.y + q.y)
        case "part":   // "part 2", "part 2 start"
            guard let q = v.strip.place(Int(n[0]), edge: w0.last == "start") else { throw EditError("no such part: \(t)") }
            return CGPoint(x: top.x + q.x, y: top.y + TimelineView.ruler + q.y)
        case "track":
            let y: CGFloat = switch w0.last { case "over": v.top(highest) - 20; case "under": v.top(lowest) + lowest.h + 14; default: mid }
            return spot(n[0], y)
        case "line": return CGPoint(x: top.x + (n.first ?? 300), y: top.y + v.split)   // between pictures and sounds, "line 40": in the heads
        case "head", "headedge":   // "head V2": the name of a track, "headedge V2": what changes its height
            guard w0.count > 1, let r = v.rows.first(where: { $0.kind.key == w0[1] }) else { throw EditError("no such track: \(t)") }
            return CGPoint(x: top.x + 30, y: top.y + v.top(r) + (first == "head" ? r.h / 2 : r.kind.isSound ? r.h : 0))
        case "V", "A":   // "V 2 3.5": the track V2 at 3.5 s
            let kind: TimelineView.Kind = first == "V" ? .pic(Int(n[0])) : .sound(Int(n[0]))
            guard let r = v.rows.first(where: { $0.kind == kind }) else { throw EditError("no such track: \(t)") }
            return spot(n[1], v.top(r) + r.h * 0.6)
        case "item":   // the n-th thing on the k-th row
            let row = v.items.filter { $0.row == Int(n[0]) - 1 && !$0.isGap }.sorted { $0.start < $1.start }
            guard row.indices.contains(Int(n[1]) - 1) else { throw EditError("nothing there: \(t)") }
            let i = row[Int(n[1]) - 1]
            return spot(i.start + (i.end - i.start) * (n.count > 2 ? n[2] : 0.5), v.top(v.rows[i.row]) + v.rows[i.row].h / 2, w0.contains("start") ? 4 : w0.contains("end") ? -4 : 0)
        default: throw EditError("no such place: \(t)")
        }
    }

    // MARK: Mouse and keys

    private static func mouse(_ type: NSEvent.EventType, _ p: CGPoint, count: Int = 1, flags: NSEvent.ModifierFlags = []) {
        number += 1
        let e = NSEvent.mouseEvent(with: type, location: CGPoint(x: p.x, y: w.contentView!.bounds.height - p.y), modifierFlags: flags.union(hands), timestamp: ProcessInfo.processInfo.systemUptime,
                                   windowNumber: w.windowNumber, context: nil, eventNumber: number, clickCount: count, pressure: type == .leftMouseUp ? 0 : 1)!
        // SwiftUI follows its own events through the application's queue
        NSApp.postEvent(e, atStart: false)
    }
    private static func click(_ p: CGPoint, count: Int = 1, right: Bool = false) async {
        mouse(.mouseMoved, p)
        await wait(0.05)
        if right {
            // a menu would wait for a hand: its items are only listed
            var v = w.contentView!.hitTest(CGPoint(x: p.x, y: w.contentView!.bounds.height - p.y)), m: NSMenu?
            let e = NSEvent.mouseEvent(with: .rightMouseDown, location: CGPoint(x: p.x, y: w.contentView!.bounds.height - p.y), modifierFlags: [], timestamp: 0, windowNumber: w.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)!
            while let some = v, m == nil { m = some.menu(for: e); v = some.superview }
            if let m { m.delegate?.menuNeedsUpdate?(m) }
            log("  menu: " + (m?.items.map { $0.isSeparatorItem ? "-" : $0.title }.joined(separator: " | ") ?? "none"))
            return
        }
        for k in 1...count {
            mouse(.leftMouseDown, p, count: k)
            await wait(0.04)
            mouse(.leftMouseUp, p, count: k)
            await wait(0.04)
        }
        await wait(0.3)
    }
    private static func drag(_ a: CGPoint, _ b: CGPoint) async {
        mouse(.mouseMoved, a)
        await wait(0.05)
        mouse(.leftMouseDown, a)
        await wait(0.05)
        for k in 1...12 {
            let t = CGFloat(k) / 12
            mouse(.leftMouseDragged, CGPoint(x: a.x + (b.x - a.x) * t, y: a.y + (b.y - a.y) * t))
            await wait(0.03)
        }
        if holding { return }
        mouse(.leftMouseUp, b)
        await wait(0.35)
    }
    private static var holding = false, held = CGPoint.zero, hands: NSEvent.ModifierFlags = []
    /// Where the mouse of a walk is in the window, for what asks the system about the real one.
    static var wheelAt: CGPoint?
    private static func space(down: Bool) async {
        number += 1
        let e = NSEvent.keyEvent(with: down ? .keyDown : .keyUp, location: .zero, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: w.windowNumber, context: nil,
                                 characters: " ", charactersIgnoringModifiers: " ", isARepeat: false, keyCode: 49)!
        NSApp.postEvent(e, atStart: false)
        await wait(0.2)
    }

    private static func key(_ t: String, text: Bool = false) async {
        var flags: NSEvent.ModifierFlags = [], c = t
        if !text {
            for (n, f) in [("cmd+", NSEvent.ModifierFlags.command), ("shift+", .shift), ("alt+", .option), ("ctrl+", .control)] where c.contains(n) { flags.insert(f); c = c.replacingOccurrences(of: n, with: "") }
        }
        let named: [String: (String, UInt16)] = [
            "space": (" ", 49), "return": ("\r", 36), "escape": ("\u{1b}", 53), "esc": ("\u{1b}", 53), "back": ("\u{7f}", 51), "delete": ("\u{F728}", 117), "left": ("\u{F702}", 123), "right": ("\u{F703}", 124),
            "up": ("\u{F700}", 126), "down": ("\u{F701}", 125), "f9": ("\u{F70C}", 101), "f10": ("\u{F70D}", 109), "f12": ("\u{F70F}", 111), "[": ("[", 33), "]": ("]", 30), ",": (",", 43), ".": (".", 47), "tab": ("\t", 48),
        ]
        let letters: [Character: UInt16] = ["a": 0, "s": 1, "d": 2, "f": 3, "h": 4, "g": 5, "z": 6, "x": 7, "c": 8, "v": 9, "b": 11, "q": 12, "w": 13, "e": 14, "r": 15, "y": 16, "t": 17, "1": 18, "2": 19, "3": 20,
                                            "4": 21, "o": 31, "u": 32, "i": 34, "p": 35, "l": 37, "j": 38, "k": 40, "n": 45, "m": 46, "/": 44, "-": 27, "=": 24, "+": 24]
        let (chars, code) = text ? (c, UInt16(0xFF)) : named[c] ?? (c, c.count == 1 ? letters[c.first!] ?? 0xFF : 0xFF)
        if code >= 123 && code <= 126 || chars.unicodeScalars.first!.value >= 0xF700 { flags.insert(.function) }
        for type in [NSEvent.EventType.keyDown, .keyUp] {
            let e = NSEvent.keyEvent(with: type, location: .zero, modifierFlags: flags, timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: w.windowNumber, context: nil,
                                     characters: flags.contains(.shift) ? chars.uppercased() : chars, charactersIgnoringModifiers: flags.contains(.shift) ? chars.uppercased() : chars, isARepeat: false, keyCode: code)!
            // menus only listen while the app is in front, which it never is here
            if Keys.catching != nil { NSApp.sendEvent(e); continue }   // (the whole way, as from a keyboard)
            if type == .keyDown, flags.contains(.command), NSApp.mainMenu?.performKeyEquivalent(with: e) == true { break }
            NSApp.sendEvent(e)
        }
        await wait(text ? 0.02 : 0.2)
    }

    // MARK: Looking

    /// A picture of the window. The player's picture is drawn into its place, the system doesn't put it in a snapshot.
    /// The card over the window, for its picture.
    static var card: CGRect?

    static func shot(_ name: String) async {
        await wait(0.2)
        let v = w.contentView!.superview!   // with the three buttons
        w.displayIfNeeded()
        guard let rep = v.bitmapImageRepForCachingDisplay(in: v.bounds) else { return log("no picture") }
        v.cacheDisplay(in: v.bounds, to: rep)
        guard let ctx = NSGraphicsContext(bitmapImageRep: rep) else { return }
        // layers (the timeline, the player) aren't in it: they are drawn over their places
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = ctx
        let c = ctx.cgContext, high = v.bounds.height
        c.saveGState()
        if let s = Desk.shared.session {
            if let t = s.zoom.view, t.window != nil, !s.isCovered, !s.fullPicture {
                let f = t.convert(t.bounds, to: v), y = v.isFlipped ? high - f.maxY : f.minY
                c.saveGState()
                c.translateBy(x: f.minX, y: y + f.height)
                c.scaleBy(x: 1, y: -1)
                c.clip(to: CGRect(origin: .zero, size: f.size))
                t.layer!.render(in: c)
                c.restoreGState()
            }
            func stage(_ v0: NSView) -> StageView? { if let x = v0 as? StageView { return x }; for q in v0.subviews { if let x = stage(q) { return x } }; return nil }
            if s.peek == nil, !s.isCovered, let st = stage(v), let i = st.isFine ? await s.stage.fine(side: 2160) : await s.stage.picture(side: 1400) {
                let f = st.convert(st.picture, to: v), b = st.convert(st.bounds, to: v)
                c.saveGState()
                c.clip(to: CGRect(x: b.minX, y: v.isFlipped ? high - b.maxY : b.minY, width: b.width, height: b.height))
                c.draw(i, in: CGRect(x: f.minX, y: v.isFlipped ? high - f.maxY : f.minY, width: f.width, height: f.height))
                c.restoreGState()
                c.saveGState()
                c.translateBy(x: b.minX, y: (v.isFlipped ? high - b.maxY : b.minY) + b.height)
                c.scaleBy(x: 1, y: -1)
                st.marks.render(in: c)
                c.restoreGState()
            }
        }
        c.restoreGState()
        // a card lies over all of it
        if let f = card, Desk.shared.session != nil, let plain = v.bitmapImageRepForCachingDisplay(in: v.bounds) {
            v.cacheDisplay(in: v.bounds, to: plain)
            func dim(_ q: NSView) { c.setFillColor(CGColor(gray: 0, alpha: 0.5)); let r = q.convert(q.bounds, to: v); c.fill(CGRect(x: r.minX, y: v.isFlipped ? high - r.maxY : r.minY, width: r.width, height: r.height)) }
            func each(_ q: NSView) { if q is StageView || q is TimelineView { dim(q) } else { q.subviews.forEach(each) } }
            each(v)
            c.saveGState()
            c.addPath(CGPath(roundedRect: CGRect(x: f.minX, y: high - f.maxY, width: f.width, height: f.height), cornerWidth: 18, cornerHeight: 18, transform: nil))
            c.clip()
            if let i = plain.cgImage { c.draw(i, in: CGRect(origin: .zero, size: v.bounds.size)) }
            c.restoreGState()
        }
        if !above.isEmpty, Desk.shared.session != nil, let plain = v.bitmapImageRepForCachingDisplay(in: v.bounds) {   // and so do small panels
            v.cacheDisplay(in: v.bounds, to: plain)
            for f in above.values {
                c.saveGState()
                c.addPath(CGPath(roundedRect: CGRect(x: f.minX, y: high - f.maxY, width: f.width, height: f.height), cornerWidth: 11, cornerHeight: 11, transform: nil))
                c.clip()
                if let i = plain.cgImage { c.draw(i, in: CGRect(origin: .zero, size: v.bounds.size)) }
                c.restoreGState()
            }
        }
        NSGraphicsContext.restoreGraphicsState()
        try? rep.representation(using: .png, properties: [:])?.write(to: out.appendingPathComponent(name + ".png"))
        log("picture \(name)")
    }

    /// Where what came from the disk isn't what the window has.
    static func differ(_ a: Project, _ b: Project) {
        func lines(_ x: Any) -> [String] { var s = ""; dump(x, to: &s, maxDepth: 6); return s.components(separatedBy: "\n") }
        let d = zip(lines(a), lines(b)).filter { $0 != $1 }.prefix(6)
        log("  someone else changed: " + d.map { "\($0.trimmingCharacters(in: .whitespaces)) <> \($1.trimmingCharacters(in: .whitespaces))" }.joined(separator: "; "))
    }

    /// Small panels over the picture and the timeline.
    static var above: [String: CGRect] = [:]
    /// What listens to the mouse over it: where it is, whether the mouse is there, whom to tell.
    static var under: [UUID: (CGRect, Bool, (Bool) -> Void)] = [:]
    private static var line: (run: Process, to: FileHandle, from: FileHandle)?
    private static func claude(_ tool: String, _ args: String) async throws {
        if tool == "quit" { try? line?.to.close(); line = nil; await wait(0.6); return }
        func ask(_ s: String, answer: Bool = true) async throws -> String {
            try line!.to.write(contentsOf: Data((s + "\n").utf8))
            guard answer else { return "" }
            let from = line!.from
            return await Task.detached { var d = Data(); while let b = try? from.read(upToCount: 1), !b.isEmpty, b != Data([10]) { d += b }; return String(data: d, encoding: .utf8) ?? "" }.value
        }
        if line == nil {
            let r = Process(), i = Pipe(), o = Pipe()
            r.executableURL = Bundle.main.executableURL
            r.arguments = ["mcp"]
            (r.standardInput, r.standardOutput, r.standardError) = (i, o, FileHandle.nullDevice)
            r.environment = ProcessInfo.processInfo.environment.filter { !$0.key.hasPrefix("BOMBOCUT_DRIVE") && !$0.key.hasPrefix("BOMBOCUT_SHOTS") }
            try r.run()
            line = (r, i.fileHandleForWriting, o.fileHandleForReading)
            _ = try await ask(#"{"jsonrpc":"2.0","id":1,"method":"initialize","params":{"protocolVersion":"2025-06-18","capabilities":{},"clientInfo":{"name":"claude-ai","version":"1"}}}"#)
            _ = try await ask(#"{"jsonrpc":"2.0","method":"notifications/initialized"}"#, answer: false)
        }
        let a = try await ask(#"{"jsonrpc":"2.0","id":2,"method":"tools/call","params":{"name":"\#(tool)","arguments":\#(args.isEmpty ? "{}" : args)}}"#)
        answered = a
        log("  claude \(tool): " + a.prefix(3000))
        await wait(0.5)
    }
    private static var answered = ""
    private static var waitsFor: Int32?

    /// A hardware encoder that hangs can't be had on purpose.
    private final class Hang: @unchecked Sendable {
        static let shared = Hang()
        private let lock = NSCondition()
        private var hangs = false, frames = 0
        @MainActor func set(_ exports: Int?) {
            lock.lock()
            (hangs, frames) = (exports != nil, 0)
            lock.broadcast()
            lock.unlock()
            var left = exports ?? 0
            Delivery.exporter = {
                let e = Exporter()
                guard left > 0 else { return e }
                left -= 1
                e.stallLimit = 4
                e.encoding = { [self] at in
                    lock.lock(); defer { lock.unlock() }
                    if at == .frame { frames += 1 }
                    while hangs, at == .cancel || at == .frame && frames > 60 { lock.wait() }
                }
                return e
            }
        }
    }
    private static func say() { log("  says: " + (Desk.shared.says?.text ?? "nothing")) }

    private static func state(_ note: String) {
        guard let s = Desk.shared.session else { return log("  home, \(Desk.shared.projects.count) projects") }
        let p = s.p
        func n(_ v: Double, _ digits: Int = 2) -> String { String(format: "%.\(digits)f", v) }
        var out = "  \(note) \(n(p.duration, 3)) s, playhead \(n(s.stage.time, 3)), clips "
        out += p.starts.map { x -> String in (x.clip.isGap ? "gap" : Files.name(x.clip.mediaFile)) + "@" + n(x.start) + "+" + n(x.clip.duration) }.joined(separator: " ")
        if !p.overlays.isEmpty { out += ", layers " + p.overlays.map { o -> String in n(o.start) + "+" + n(o.duration) + "r\(o.track ?? -1)" }.joined(separator: " ") }
        if !p.audio.isEmpty { out += ", sounds " + p.audio.map { a -> String in n(a.start) + "+" + n(a.duration) }.joined(separator: " ") }
        if !p.captionTracks.isEmpty { out += ", lines \(p.captionTracks.map(\.cues.count))" }
        if let r = s.range { out += ", marked \(n(r.lowerBound))...\(n(r.upperBound))" }
        out += ", picked \(s.picked.count), edit took \(Int(s.stage.took)) ms"
        log(out)
    }

    /// "clips 3", "length 12.5", "picked 1", "text Something", "none Something"
    private static func expect(_ t: String) throws {
        let word = t.prefix { $0 != " " }, rest = t.dropFirst(word.count + 1).description
        let s = Desk.shared.session
        func same(_ a: Double, _ b: Double, _ e: Double = 0.02) throws { if abs(a - b) > e { throw EditError("\(word) is \(a), not \(b)") } }
        switch word {
        case "clips": try same(Double(s?.p.clips.filter { !$0.isGap }.count ?? -1), Double(rest)!)
        case "gaps": try same(Double(s?.p.clips.filter(\.isGap).count ?? -1), Double(rest)!)
        case "layers": try same(Double(s?.p.overlays.count ?? -1), Double(rest)!)
        case "sounds": try same(Double(s?.p.audio.count ?? -1), Double(rest)!)
        case "length": try same(s?.p.duration ?? -1, Double(rest)!, 0.06)
        case "time": try same(s?.stage.time ?? -1, Double(rest)!, 0.05)
        case "picked": try same(Double(s?.picked.count ?? -1), Double(rest)!)
        case "projects": try same(Double(Desk.shared.projects.count), Double(rest)!)
        case "lines": try same(Double(s?.p.captionTracks.first?.cues.count ?? 0), Double(rest)!)
        case "text": if find(rest).isEmpty { throw EditError("not on the screen: \(rest)") }
        case "none": if !find(rest).isEmpty { throw EditError("still on the screen: \(rest)") }
        default: throw EditError("can't expect \(word)")
        }
    }
}

/// Something in the hand of a drag, for the walk-through.
private final class Carried: NSObject, NSDraggingInfo {
    let draggingPasteboard = NSPasteboard(name: .init("cz.krechler.bombocut.walk"))
    let draggingLocation: NSPoint
    weak var draggingDestinationWindow: NSWindow?
    @MainActor init(_ what: String, _ at: CGPoint, _ w: NSWindow) {
        draggingDestinationWindow = w
        draggingLocation = CGPoint(x: at.x, y: w.contentView!.bounds.height - at.y)
        super.init()
        draggingPasteboard.clearContents()
        if what.hasPrefix("/") { draggingPasteboard.writeObjects(what.components(separatedBy: "|").map { URL(fileURLWithPath: $0) as NSURL }) } else { draggingPasteboard.setString(what, forType: .string) }
    }
    var draggingSourceOperationMask: NSDragOperation { [.copy, .move, .generic] }
    var draggedImageLocation: NSPoint { draggingLocation }
    var draggedImage: NSImage? { nil }
    var draggingSource: Any? { nil }
    var draggingSequenceNumber: Int { 1 }
    var draggingFormation: NSDraggingFormation = .default
    var animatesToDestination = false
    var numberOfValidItemsForDrop = 1
    var springLoadingHighlight: NSSpringLoadingHighlight { .none }
    func slideDraggedImage(to p: NSPoint) {}
    func enumerateDraggingItems(options: NSDraggingItemEnumerationOptions = [], for v: NSView?, classes: [AnyClass], searchOptions: [NSPasteboard.ReadingOptionKey: Any] = [:], using block: @escaping (NSDraggingItem, Int, UnsafeMutablePointer<ObjCBool>) -> Void) {
        var stop: ObjCBool = false
        for (n, i) in (draggingPasteboard.pasteboardItems ?? []).enumerated() where !stop.boolValue { block(NSDraggingItem(pasteboardWriter: i), n, &stop) }
    }
    func resetSpringLoading() {}
    /// What the window's own view asks a drag that comes from the system.
    @objc var _lastDragDestinationOperation: NSDragOperation = []
}

#if DEBUG
/// The tool tips AppKit keeps by itself. The system shows them only to a real mouse that waits, so this goes the way its
/// timer goes: whoever was to answer for a tool tip and is gone by then brings the app down here as well.
@MainActor
private enum Tips {
    static let boss = (NSClassFromString("NSToolTipManager") as! NSObject.Type).perform(NSSelectorFromString("sharedToolTipManager")).takeUnretainedValue() as! NSObject
    static func of(_ v: NSView) -> [NSObject] {
        let x = boss.perform(NSSelectorFromString("_toolTipsForView:"), with: v)?.takeUnretainedValue()
        return (x as? [NSObject]) ?? (x as? NSObject).map { [$0] } ?? []
    }
    static func all(_ v: NSView) -> [(view: NSView, tip: NSObject)] { of(v).map { (v, $0) } + v.subviews.flatMap(all) }
    static func place(_ t: NSObject) -> CGRect { (t.value(forKey: "trackingRect") as? NSValue)?.rectValue ?? .zero }
    static func show(_ t: NSObject) { boss.perform(NSSelectorFromString("displayToolTip:"), with: t) }
    static func away() { boss.perform(NSSelectorFromString("abortToolTip")) }
    /// The system asks whether the mouse is over the window: the window goes to the mouse, not the mouse to the window.
    static func under(_ w: NSWindow) {
        let m = NSEvent.mouseLocation
        w.allowsToolTipsWhenApplicationIsInactive = true
        w.setFrameOrigin(CGPoint(x: m.x - 200, y: m.y - 200))
    }
    static var seen: [String] { NSApp.windows.filter { $0.isVisible && $0.className == "NSToolTipPanel" }.map { said($0.contentView) ?? "?" } }
    private static func said(_ v: NSView?) -> String? { (v?.className == "NSCustomToolTipDrawView" ? v?.value(forKey: "attributedString") as? NSAttributedString : nil)?.string ?? v?.subviews.lazy.compactMap(said).first }
    /// The system's own timer, as when the mouse stops over something.
    static func start(_ p: CGPoint, in w: NSWindow) throws {
        let at = CGPoint(x: p.x, y: w.contentView!.bounds.height - p.y)
        guard let t = all(w.contentView!).last(where: { place($0.tip).contains($0.view.convert(at, from: nil)) })?.tip else { throw EditError("no tool tip there") }
        away()
        under(w)
        typealias Start = @convention(c) (AnyObject, Selector, Double, AnyObject) -> Void
        let go = NSSelectorFromString("startTimer:userInfo:")
        unsafeBitCast(boss.method(for: go), to: Start.self)(boss, go, 0.8, t)
    }
}
extension SelfDrive {
    fileprivate static func tips(_ name: String) async throws {
        let w = App.delegate.window!
        let was = w.frame.origin
        Tips.under(w)
        defer { Tips.away(); w.setFrameOrigin(was) }
        let all = Tips.all(w.contentView!).filter { name.isEmpty || $0.view.className.contains(name) }
        var shown = 0
        for (v, t) in all {
            let r = Tips.place(t)
            log("  \(v.className.suffix(28)) \(Int(r.minX)) \(Int(r.minY))")
            Tips.show(t)
            await wait(0.03)
            let s = Tips.seen
            if !s.isEmpty { shown += 1; log("    says: \(s.joined(separator: " | "))") }
            Tips.away()
        }
        log("  \(all.count) tool tips, \(shown) shown")
    }
}
#endif
