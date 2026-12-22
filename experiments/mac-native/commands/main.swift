// lab make | serve <port> | human <port> <accept p1 e1,e2|undo|state> | golden
import Foundation
import AVFoundation
import AppKit
import Network
setvbuf(stdout, nil, _IOLBF, 0)
let dir = URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
// a made-up shoot: takes, slips, silence. (text, silence after it in frames)
let shoot: [(String, Int)] = [
 ("Ahoj já jsem Petr a dneska vám ukážu", 55), ("ehm počkej znovu", 38),
 ("Ahoj já jsem Petr a dneska vám ukážu jak natočit rozhovor jenom s jedním světlem.", 22),
 ("První věc je okno. Posaďte člověka bokem k oknu", 45), ("ne ne to řeknu líp", 30),
 ("První věc je okno. Posaďte člověka bokem k oknu ať má měkké světlo jenom z jedné strany.", 20),
 ("Druhá věc je ehm zvuk. Mikrofon dejte co nejblíž k puse.", 62), ("jo a ten ten odkaz na mikrofon dám dolů pod video.", 25),
 ("Třetí věc je pozadí. Čím dál je od člověka tím líp vypadá.", 40),
 ("Třetí věc je pozadí. Čím dál je od člověka tím líp vypadá a tím víc se rozostří.", 24),
 ("Tak to je všechno. Napište mi do komentářů co chcete příště. Čau.", 75), ("dobrý máme to", 30)]
func makeWorld() -> World {
    var f = 30, n = 1, ws: [Word] = []
    for (line, gap) in shoot { for t in line.split(separator: " ") { let d = 4 + t.count; ws.append(Word(n: n, t: String(t), a: f, b: f + d)); f += d + 2; n += 1 }; f += gap }
    let m = Media(id: "A1", file: "A1.mov", frames: f, words: ws)
    // the person already fixed the goodbye and locked it
    let bye = ws.first { $0.t == "Tak" }!, cau = ws.first { $0.t == "Čau." }!
    return World(media: [m], locks: [Lock(src: "A1", a: bye.a, b: cau.b, why: "Petr locked the goodbye (words \(bye.n) to \(cau.n))")])
}
let world = makeWorld()
func picture(_ size: CGSize, _ draw: (CGContext) -> Void) -> CGImage {
    let c = CGContext(data: nil, width: Int(size.width), height: Int(size.height), bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue)!
    NSGraphicsContext.current = NSGraphicsContext(cgContext: c, flipped: false); draw(c); NSGraphicsContext.current = nil; return c.makeImage()! }
func text(_ s: String, _ x: CGFloat, _ y: CGFloat, _ size: CGFloat, _ c: NSColor = .white) { (s as NSString).draw(at: CGPoint(x: x, y: y), withAttributes: [.font: NSFont.monospacedDigitSystemFont(ofSize: size, weight: .bold), .foregroundColor: c]) }
/// footage whose every picture says which frame and word it is, so a wrong cut can be seen (and tested) exactly
func makeMovie() async throws {
    let u = dir.appendingPathComponent("A1.mov"); try? FileManager.default.removeItem(at: u)
    let w = try AVAssetWriter(outputURL: u, fileType: .mov); let i = AVAssetWriterInput(mediaType: .video, outputSettings: [AVVideoCodecKey: AVVideoCodecType.h264, AVVideoWidthKey: 640, AVVideoHeightKey: 360])
    let ad = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: i, sourcePixelBufferAttributes: [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA]); w.add(i); w.startWriting(); w.startSession(atSourceTime: .zero)
    let m = world.media[0]
    for f in 0..<m.frames { while !i.isReadyForMoreMediaData { usleep(300) }
        var pb: CVPixelBuffer!; CVPixelBufferCreate(nil, 640, 360, kCVPixelFormatType_32BGRA, [kCVPixelBufferCGBitmapContextCompatibilityKey: true] as CFDictionary, &pb)
        CVPixelBufferLockBaseAddress(pb, []); let c = CGContext(data: CVPixelBufferGetBaseAddress(pb), width: 640, height: 360, bitsPerComponent: 8, bytesPerRow: CVPixelBufferGetBytesPerRow(pb), space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue)!
        let word = m.words.first { $0.a <= f && $0.b > f }; c.setFillColor(word == nil ? CGColor(red: 0.12, green: 0.12, blue: 0.14, alpha: 1) : CGColor(red: 0.16, green: 0.3, blue: 0.34, alpha: 1)); c.fill(CGRect(x: 0, y: 0, width: 640, height: 360))
        NSGraphicsContext.current = NSGraphicsContext(cgContext: c, flipped: false); text("A1  frame \(f)", 24, 300, 30); text(word.map { "\($0.n)  \($0.t)" } ?? "(silence)", 24, 150, 54, word == nil ? .gray : NSColor(red: 0.894, green: 1, blue: 0.353, alpha: 1)); NSGraphicsContext.current = nil
        CVPixelBufferUnlockBaseAddress(pb, []); ad.append(pb, withPresentationTime: CMTime(value: CMTimeValue(f), timescale: 25)) }
    i.markAsFinished(); await w.finishWriting(); print("A1.mov", m.frames, "frames", m.words.count, "words") }
/// timeline -> pictures, without any window
func render(_ s: Seq, at frames: [Int]) async throws -> [CGImage] {
    let g = AVAssetImageGenerator(asset: AVURLAsset(url: dir.appendingPathComponent("A1.mov"))); g.requestedTimeToleranceBefore = .zero; g.requestedTimeToleranceAfter = .zero
    var out: [CGImage] = []; for f in frames { guard let it = s.items.first(where: { $0.start <= f && $0.end > f }) else { continue }; out.append(try await g.image(at: CMTime(value: CMTimeValue(it.i + f - it.start), timescale: 25)).image) }; return out }
func sheet(_ s: Seq, _ fs: [Int], _ doc: Doc) async throws -> Data {
    let im = try await render(s, at: fs), cols = min(4, max(1, im.count)), rows = (im.count + cols - 1) / cols
    let cg = picture(CGSize(width: cols * 320, height: rows * 204)) { c in for (k, p) in im.enumerated() { let x = CGFloat(k % cols) * 320, y = CGFloat(rows - 1 - k / cols) * 204; c.draw(p, in: CGRect(x: x + 2, y: y, width: 316, height: 178)); text(doc.tc(fs[k]), x + 6, y + 182, 14) } }
    return NSBitmapImageRep(cgImage: cg).representation(using: .jpeg, properties: [.compressionFactor: 0.75])! }

let first = Seq(items: [Item(id: "c1", src: "A1", i: 0, o: world.media[0].frames, start: 0)], next: 2)
let doc = Doc(world, first)
// MARK: MCP
struct EditIn: Decodable { var why: String; var `do`: String; var src: String?; var from: Int?; var to: Int?; var item: String?; var side: String?; var by: Int?; var db: Double?; var word: Int?; var text: String? }
func command(_ e: EditIn) throws -> Command {
    func need<T>(_ v: T?, _ n: String) throws -> T { guard let v else { throw Fail("\(e.do) needs \(n)") }; return v }
    switch e.do {
    case "assemble": return .assemble(src: try need(e.src, "src"), from: try need(e.from, "from"), to: try need(e.to, "to"))
    case "cut_words": return .cutWords(src: try need(e.src, "src"), from: try need(e.from, "from"), to: try need(e.to, "to"))
    case "delete": return .delete(item: try need(e.item, "item"))
    case "trim": return .trim(item: try need(e.item, "item"), side: try need(e.side, "side"), by: try need(e.by, "by"))
    case "roll": return .roll(left: try need(e.item, "item"), by: try need(e.by, "by"))
    case "gain": return .gain(item: try need(e.item, "item"), db: try need(e.db, "db"))
    case "marker": return .marker(src: try need(e.src, "src"), word: try need(e.word, "word"), text: try need(e.text, "text"))
    default: throw Fail("no edit called \(e.do). There are: assemble, cut_words, delete, trim, roll, gain, marker") } }
func show(_ p: Proposal) -> String { var q = p; let s = doc.result(&q); let c = doc.check(s)
    return "proposal \(q.id) \"\(q.title)\", waiting for the person. Nothing on the timeline has changed.\n" + q.edits.map { "\($0.id) \($0.why)" + ($0.problem.map { "  DOES NOT WORK: \($0)" } ?? "") }.joined(separator: "\n") + "\n\nThe timeline would be \(doc.tc(s.length)) long (now \(doc.tc(doc.seq.length))):\n" + doc.text(s) + "\n\nThe app checked the result:\n" + (c.isEmpty ? "no problems found" : c.map { "- " + $0 }.joined(separator: "\n")) }
let S: (String) -> [String: Any] = { ["type": "string", "description": $0] }, I: (String) -> [String: Any] = { ["type": "integer", "description": $0] }
let toolList: [[String: Any]] = [
 ["name": "look", "description": "The project: revision, footage, the timeline as text (clip ids, times, spoken words), what the person locked, proposals and their state, and what changed since a revision you saw.", "inputSchema": ["type": "object", "properties": ["since": I("a revision you looked at before")]], "annotations": ["readOnlyHint": true]],
 ["name": "transcript", "description": "Spoken words of a source with their numbers, one sentence or breath per line, silences marked. Edits name words by these numbers.", "inputSchema": ["type": "object", "properties": ["src": S("media id")], "required": ["src"]], "annotations": ["readOnlyHint": true]],
 ["name": "pictures", "description": "A contact sheet of up to 12 frames. Of the timeline, or of a proposal before it is accepted.", "inputSchema": ["type": "object", "properties": ["seconds": ["type": "array", "items": ["type": "number"]], "proposal": S("proposal id")], "required": ["seconds"]], "annotations": ["readOnlyHint": true]],
 ["name": "propose", "description": "Puts a set of edits next to the timeline as one proposal. The person plays it and accepts or rejects each edit; you cannot accept. Returns the resulting timeline and the app's own check of it. Fix what the check finds with a new proposal. Edits: cut_words {src, from, to} takes these words out and closes the gap (silence next to them goes too); assemble {src, from, to} puts words at the end; delete {item}; trim {item, side: in|out, by: frames}; roll {item, by}; gain {item, db}; marker {src, word, text}. One edit = one decision for the person, with a short why.", "inputSchema": ["type": "object", "properties": ["base": I("the revision from look"), "title": S("what this is, a few words"), "replaces": S("an earlier proposal this one replaces"), "edits": ["type": "array", "items": ["type": "object", "properties": ["do": S("the edit"), "why": S("short reason for the person"), "src": S("media id"), "from": I("first word"), "to": I("last word"), "item": S("clip id"), "side": S("in or out"), "by": I("frames"), "db": ["type": "number"], "word": I("word number"), "text": S("marker text")], "required": ["do", "why"]]]], "required": ["base", "title", "edits"]]]]
func call(_ name: String, _ a: [String: Any]) async throws -> [[String: Any]] {
    func t(_ s: String) -> [[String: Any]] { [["type": "text", "text": s]] }
    switch name {
    case "look":
        var s = "revision \(doc.rev), 25 fps\nfootage: " + doc.world.media.map { "\($0.id) \(doc.tc($0.frames)), \($0.words.count) words" }.joined(separator: "; ") + "\nlocked: " + doc.world.locks.map(\.why).joined(separator: "; ") + "\ntimeline \(doc.tc(doc.seq.length)):\n" + doc.text(doc.seq)
        if let v = (a["since"] as? NSNumber)?.intValue { s += "\n\nsince revision \(v):\n" + (doc.log.filter { $0.rev > v }.map { "r\($0.rev) \($0.who): \($0.what)" }.joined(separator: "\n")) }
        for p in doc.proposals { s += "\nproposal \(p.id) \(p.title): " + p.edits.map { "\($0.id) \($0.state)" }.joined(separator: ", ") }
        return t(s)
    case "transcript":
        let m = try doc.world.m(a["src"] as? String ?? ""); var s = "", line: [Word] = []
        for (k, w) in m.words.enumerated() { line.append(w); let gap = k + 1 < m.words.count ? m.words[k + 1].a - w.b : 99
            if gap > 8 { s += "\(line[0].n)-\(w.n) [\(doc.tc(line[0].a))] " + line.map(\.t).joined(separator: " ") + (gap > 8 && gap < 99 ? "   (silence \(String(format: "%.1f", Double(gap) / 25)) s)" : "") + "\n"; line = [] } }
        return t(s)
    case "pictures":
        var q = doc.seq; if let id = a["proposal"] as? String { guard var p = doc.proposals.first(where: { $0.id == id }) else { throw Fail("no proposal \(id)") }; q = doc.result(&p) }
        let fs = (a["seconds"] as? [NSNumber] ?? []).prefix(12).map { min(q.length - 1, max(0, Int($0.doubleValue * 25))) }
        return [["type": "image", "mimeType": "image/jpeg", "data": try await sheet(q, fs, doc).base64EncodedString()]]
    case "propose":
        let es = try JSONDecoder().decode([EditIn].self, from: JSONSerialization.data(withJSONObject: a["edits"] ?? []))
        if let r = a["replaces"] as? String { doc.proposals.removeAll { $0.id == r && $0.edits.allSatisfy { $0.state == "waiting" } } }
        return t(show(try doc.propose(a["title"] as? String ?? "edits", base: (a["base"] as? NSNumber)?.intValue ?? 0, es.map { ($0.why, try command($0)) }, by: "Claude")))
    default: throw Fail("no tool \(name). Only the person can accept a proposal, in the app.") } }
func reply(_ m: [String: Any]) async -> [String: Any]? {
    guard let id = m["id"] else { return nil }; var r: [String: Any]
    switch m["method"] as? String ?? "" {
    case "initialize": r = ["protocolVersion": "2025-06-18", "capabilities": ["tools": [String: Any]()], "serverInfo": ["name": "bombocut-lab", "version": "0"], "instructions": "A video editor. Start with look and transcript. You propose, the person decides."]
    case "tools/list": r = ["tools": toolList]
    case "tools/call": let p = m["params"] as? [String: Any] ?? [:]
        do { r = ["content": try await call(p["name"] as? String ?? "", p["arguments"] as? [String: Any] ?? [:]), "isError": false] } catch { r = ["content": [["type": "text", "text": (error as? Fail)?.text ?? "\(error)"]], "isError": true] }
    // the person's side, NOT part of MCP: in the app these are buttons and keys
    case "person/decide": let p = m["params"] as! [String: Any]; do { try doc.decide(p["id"] as! String, accept: Set(p["accept"] as! [String])); r = ["text": doc.text(doc.seq), "length": doc.tc(doc.seq.length), "check": doc.check(doc.seq)] } catch { r = ["text": (error as? Fail)?.text ?? "\(error)"] }
    case "person/undo": doc.undo(); r = ["text": doc.text(doc.seq), "length": doc.tc(doc.seq.length)]
    default: return ["jsonrpc": "2.0", "id": id, "error": ["code": -32601, "message": "no such method"]] }
    return ["jsonrpc": "2.0", "id": id, "result": r] }
func serve(_ port: UInt16) async throws {
    let par = NWParameters.tcp; par.requiredLocalEndpoint = .hostPort(host: .ipv4(.loopback), port: .init(rawValue: port)!); par.allowLocalEndpointReuse = true
    let l = try NWListener(using: par); let q = DispatchQueue(label: "mcp")
    l.newConnectionHandler = { c in c.start(queue: q); var buf = Data()
        func rec() { c.receive(minimumIncompleteLength: 1, maximumLength: 1 << 20) { d, _, fin, e in if let d { buf.append(d) }
            var lines: [Data] = []; while let n = buf.firstIndex(of: 10) { lines.append(Data(buf[buf.startIndex..<n])); buf = Data(buf[(n + 1)...]) }
            Task { for x in lines { if let m = try? JSONSerialization.jsonObject(with: x) as? [String: Any], let r = await reply(m) { var o = try! JSONSerialization.data(withJSONObject: r, options: [.withoutEscapingSlashes]); o.append(10); c.send(content: o, completion: .contentProcessed { _ in }) } }; if !fin && e == nil { rec() } } } }
        rec() }
    l.start(queue: q); print("listening on 127.0.0.1:\(port)"); while true { try await Task.sleep(for: .seconds(60)) } }
switch CommandLine.arguments.dropFirst().first ?? "" {
case "make": try await makeMovie()
case "serve": try await serve(UInt16(CommandLine.arguments[2])!)
default: print("make | serve <port>") }
