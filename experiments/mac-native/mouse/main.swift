// THROWAWAY: can the app test its own mouse dragging without the accessibility permission? Events made and sent inside our own process.
import AppKit
final class V: NSView { var log: [String] = [], x0 = 0.0, clip = 100.0, start = 0.0
    override func mouseDown(with e: NSEvent) { x0 = e.locationInWindow.x; start = clip; log.append("down") }
    override func mouseDragged(with e: NSEvent) { clip = start + e.locationInWindow.x - x0; log.append("drag") }
    override func mouseUp(with e: NSEvent) { log.append("up") }
    override func scrollWheel(with e: NSEvent) { log.append("scroll \(Int(e.scrollingDeltaX)),\(Int(e.scrollingDeltaY)) cmd \(e.modifierFlags.contains(.command))") }
    override func keyDown(with e: NSEvent) { log.append("key \(e.charactersIgnoringModifiers ?? "")") }
    override func acceptsFirstMouse(for e: NSEvent?) -> Bool { true }
    override var acceptsFirstResponder: Bool { true } }
let app = NSApplication.shared; app.setActivationPolicy(.accessory)
let w = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 600, height: 300), styleMask: [.titled], backing: .buffered, defer: false); let v = V(); w.contentView = v; w.orderBack(nil); w.makeFirstResponder(v)
func ev(_ t: NSEvent.EventType, _ x: Double) { w.sendEvent(NSEvent.mouseEvent(with: t, location: NSPoint(x: x, y: 100), modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: w.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)!) }
ev(.leftMouseDown, 120); for i in 1...50 { ev(.leftMouseDragged, 120 + Double(i) * 3) }; ev(.leftMouseUp, 270)
app.sendEvent(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: w.windowNumber, context: nil, characters: "l", charactersIgnoringModifiers: "l", isARepeat: false, keyCode: 37)!)
let c = CGEvent(scrollWheelEvent2Source: nil, units: .pixel, wheelCount: 2, wheel1: 12, wheel2: 34, wheel3: 0)!; c.flags = .maskCommand; v.scrollWheel(with: NSEvent(cgEvent: c)!)
print("accessibility permission:", AXIsProcessTrusted(), " clip moved 100 to", v.clip, " events:", v.log.filter { $0 != "drag" }, "drags", v.log.filter { $0 == "drag" }.count)
