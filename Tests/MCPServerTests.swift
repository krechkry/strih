import XCTest
@testable import Bombocut

/// Claude's connection (MCP): the messages, and cutting a part out of the timeline (docs/mac.md 2c, 2026-11-30).
@MainActor
final class MCPServerTests: XCTestCase {
    private func send(_ s: MCPServer, _ msg: [String: Any]) async throws -> [String: Any]? {
        let line = try JSONSerialization.data(withJSONObject: msg)
        guard let out = await s.handle(line) else { return nil }
        return try JSONSerialization.jsonObject(with: out) as? [String: Any]
    }

    private var echo: BomboTool {
        BomboTool(name: "echo", title: "Echo", description: "Says it back.",
                  schema: BomboTools.object(["text": BomboTools.prop("string", "What to say.")]), readOnly: true) { args in
            guard let t = args["text"] as? String else { throw ToolError("text is missing.") }
            return .text(t)
        }
    }

    func testInitializeAgreesOnAVersion() async throws {
        let s = MCPServer(tools: [])
        let r = try await send(s, ["jsonrpc": "2.0", "id": 1, "method": "initialize",
                                   "params": ["protocolVersion": "2025-03-26", "capabilities": [:]]])
        let result = r?["result"] as? [String: Any]
        XCTAssertEqual(result?["protocolVersion"] as? String, "2025-03-26")
        XCTAssertEqual((result?["serverInfo"] as? [String: Any])?["name"] as? String, "bombocut")
        // an unknown version: ours
        let r2 = try await send(s, ["jsonrpc": "2.0", "id": 2, "method": "initialize",
                                    "params": ["protocolVersion": "1999-01-01"]])
        XCTAssertEqual((r2?["result"] as? [String: Any])?["protocolVersion"] as? String, MCPServer.versions[0])
    }

    func testNotificationsGetNoReply() async throws {
        let s = MCPServer(tools: [])
        let r = try await send(s, ["jsonrpc": "2.0", "method": "notifications/initialized"])
        XCTAssertNil(r)
    }

    func testToolsListAndCall() async throws {
        let s = MCPServer(tools: [echo])
        let list = try await send(s, ["jsonrpc": "2.0", "id": 1, "method": "tools/list"])
        let tools = (list?["result"] as? [String: Any])?["tools"] as? [[String: Any]]
        XCTAssertEqual(tools?.first?["name"] as? String, "echo")
        XCTAssertNotNil(tools?.first?["inputSchema"])

        let ok = try await send(s, ["jsonrpc": "2.0", "id": 2, "method": "tools/call",
                                    "params": ["name": "echo", "arguments": ["text": "ahoj"]]])
        let r = ok?["result"] as? [String: Any]
        XCTAssertEqual(r?["isError"] as? Bool, false)
        XCTAssertEqual(((r?["content"] as? [[String: Any]])?.first)?["text"] as? String, "ahoj")

        // the tool says no: an error result Claude can read, not a protocol error
        let bad = try await send(s, ["jsonrpc": "2.0", "id": 3, "method": "tools/call",
                                     "params": ["name": "echo", "arguments": [:]]])
        let b = bad?["result"] as? [String: Any]
        XCTAssertEqual(b?["isError"] as? Bool, true)
        XCTAssertEqual(((b?["content"] as? [[String: Any]])?.first)?["text"] as? String, "text is missing.")
    }

    func testUnknownThingsAreErrors() async throws {
        let s = MCPServer(tools: [echo])
        let m = try await send(s, ["jsonrpc": "2.0", "id": 1, "method": "nope"])
        XCTAssertEqual((m?["error"] as? [String: Any])?["code"] as? Int, -32601)
        let t = try await send(s, ["jsonrpc": "2.0", "id": 2, "method": "tools/call", "params": ["name": "nope"]])
        XCTAssertEqual((t?["error"] as? [String: Any])?["code"] as? Int, -32602)
        let garbage = await s.handle(Data("not json".utf8))
        let g = try JSONSerialization.jsonObject(with: garbage!) as? [String: Any]
        XCTAssertEqual((g?["error"] as? [String: Any])?["code"] as? Int, -32700)
    }

    // MARK: remove_range

    private func project(_ lengths: [Double]) -> Project {
        var p = Project(name: "cut")
        p.clips = lengths.enumerated().map { i, d in Clip(mediaFile: "c\(i).mp4", sourceDuration: d, inPoint: 0, outPoint: d) }
        return p
    }

    func testCutOutInsideOneClip() {
        let p = project([6, 4])
        let out = BomboTools.cutOut(p, from: 2, to: 3)!
        XCTAssertEqual(out.count, 3)
        XCTAssertEqual(out[0].outPoint, 2, accuracy: 0.001)
        XCTAssertEqual(out[1].inPoint, 3, accuracy: 0.001)
        XCTAssertEqual(out[1].mediaFile, "c0.mp4")
        XCTAssertEqual(out[2].mediaFile, "c1.mp4")
        XCTAssertEqual(out.reduce(0) { $0 + $1.duration }, 9, accuracy: 0.001)
    }

    func testCutOutAcrossACut() {
        let p = project([6, 4, 5])
        let out = BomboTools.cutOut(p, from: 5, to: 11)!
        // the end of clip 0, all of clip 1, the start of clip 2
        XCTAssertEqual(out.map(\.mediaFile), ["c0.mp4", "c2.mp4"])
        XCTAssertEqual(out[0].outPoint, 5, accuracy: 0.001)
        XCTAssertEqual(out[1].inPoint, 1, accuracy: 0.001)
    }

    func testCutOutAWholeClipAndNothing() {
        let p = project([6, 4, 5])
        XCTAssertEqual(BomboTools.cutOut(p, from: 6, to: 10)?.map(\.mediaFile), ["c0.mp4", "c2.mp4"])
        XCTAssertNil(BomboTools.cutOut(p, from: 20, to: 30))
    }

    func testCutOutFollowsSpeed() {
        var p = project([6])
        p.clips[0].speed = 2   // 3 s on the timeline
        let out = BomboTools.cutOut(p, from: 1, to: 2)!
        XCTAssertEqual(out.count, 2)
        XCTAssertEqual(out[0].outPoint, 2, accuracy: 0.001)   // 1 s on the timeline = 2 s of source
        XCTAssertEqual(out[1].inPoint, 4, accuracy: 0.001)
    }
}
