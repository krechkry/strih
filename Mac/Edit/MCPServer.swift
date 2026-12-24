import Foundation

/// A model's line into BOMBOCUT (MCP, the Model Context Protocol, spoken by Claude and many others): JSON-RPC 2.0
/// messages, one per line. This part only understands the messages and runs the tools (`Assistant`). Nothing here talks
/// to the internet. Taken over from the Catalyst app (branch mac-tracks).
@MainActor
final class MCPServer {
    /// The protocol versions this server speaks (newest first). A client asking for one of them gets it back.
    static let versions = ["2025-06-18", "2025-03-26", "2024-11-05"]

    let tools: [BomboTool]
    private var byName: [String: BomboTool]

    /// The name the connected program introduced itself with.
    var onClient: (String) -> Void = { _ in }
    private let instructions: String

    init(tools: [BomboTool], instructions: String = "") {
        self.tools = tools
        self.instructions = instructions
        byName = Dictionary(tools.map { ($0.name, $0) }, uniquingKeysWith: { a, _ in a })
    }

    /// One incoming line: the reply line, or nil when the message needs no reply (a notification).
    func handle(_ line: Data) async -> Data? {
        guard let obj = try? JSONSerialization.jsonObject(with: line) else {
            return Self.encode(Self.error(id: NSNull(), code: -32700, message: "Parse error"))
        }
        // a batch (older clients): each message on its own, the replies together
        if let batch = obj as? [Any] {
            var out: [Any] = []
            for m in batch {
                if let r = await reply(to: m) { out.append(r) }
            }
            return out.isEmpty ? nil : Self.encode(out)
        }
        guard let r = await reply(to: obj) else { return nil }
        return Self.encode(r)
    }

    private var running: [String: Task<Void, Never>] = [:]

    /// A line as it comes. Calls sent together run together: one that takes long doesn't hold the others until the other
    /// side gives up on them. (What has to be done in order is up to the tools.)
    func take(_ line: Data, _ send: @escaping @MainActor (Data) -> Void) {
        let m = try? JSONSerialization.jsonObject(with: line) as? [String: Any]
        if m?["method"] as? String == "notifications/cancelled" {
            if let id = (m?["params"] as? [String: Any])?["requestId"] { running["\(id)"]?.cancel() }
            return
        }
        let id = m?["id"].map { "\($0)" } ?? UUID().uuidString
        running[id] = Task {
            let r = await handle(line)
            running[id] = nil
            if let r, !Task.isCancelled { send(r) }
        }
    }

    /// Until everything that runs is answered.
    func rest() async { while let t = running.values.first { await t.value } }

    private func reply(to message: Any) async -> [String: Any]? {
        guard let m = message as? [String: Any], let method = m["method"] as? String else {
            // a reply to something we never asked, or garbage: nothing to answer unless it carries an id
            if let m = message as? [String: Any], let id = m["id"], m["result"] == nil, m["error"] == nil {
                return Self.error(id: id, code: -32600, message: "Invalid request")
            }
            return nil
        }
        guard let id = m["id"] else { return nil }   // a notification (initialized, cancelled...): no reply
        let params = m["params"] as? [String: Any] ?? [:]
        switch method {
        case "initialize":
            let asked = params["protocolVersion"] as? String
            onClient((params["clientInfo"] as? [String: Any])?["name"] as? String ?? "unknown")
            let version = asked.flatMap { Self.versions.contains($0) ? $0 : nil } ?? Self.versions[0]
            return Self.result(id: id, [
                "protocolVersion": version,
                "capabilities": ["tools": ["listChanged": false]],
                "serverInfo": ["name": "bombocut", "title": "BOMBOCUT", "version": Self.appVersion],
                "instructions": instructions,
            ])
        case "ping":
            return Self.result(id: id, [:])
        case "tools/list":
            return Self.result(id: id, ["tools": tools.map(\.listing)])
        case "tools/call":
            guard let name = params["name"] as? String, let tool = byName[name] else {
                return Self.error(id: id, code: -32602, message: "Unknown tool: \(params["name"] as? String ?? "")")
            }
            let args = params["arguments"] as? [String: Any] ?? [:]
            do {
                let out = try await tool.run(args)
                return Self.result(id: id, ["content": out.content, "isError": false])
            } catch {
                let text = (error as? EditError)?.text ?? error.localizedDescription
                return Self.result(id: id, ["content": [["type": "text", "text": text]], "isError": true])
            }
        default:
            return Self.error(id: id, code: -32601, message: "Method not found: \(method)")
        }
    }

    private static var appVersion: String {
        Bundle.bombocut.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "1.0"
    }

    private static func result(id: Any, _ result: [String: Any]) -> [String: Any] {
        ["jsonrpc": "2.0", "id": id, "result": result]
    }

    private static func error(id: Any, code: Int, message: String) -> [String: Any] {
        ["jsonrpc": "2.0", "id": id, "error": ["code": code, "message": message]]
    }

    private static func encode(_ obj: Any) -> Data {
        (try? JSONSerialization.data(withJSONObject: obj, options: [.withoutEscapingSlashes])) ?? Data("{}".utf8)
    }
}

/// One thing a model can do in BOMBOCUT.
struct BomboTool {
    let name: String
    let title: String
    let description: String
    /// JSON Schema of the arguments (an object).
    let schema: [String: Any]
    /// Only looks, changes nothing.
    let readOnly: Bool
    let run: @MainActor ([String: Any]) async throws -> ToolOutput

    var listing: [String: Any] {
        [
            "name": name,
            "title": title,
            "description": description,
            "inputSchema": schema,
            "annotations": ["title": title, "readOnlyHint": readOnly, "destructiveHint": false,
                            "openWorldHint": false],
        ]
    }
}

/// What a tool hands back: JSON (sent as text), plain text, or a picture.
enum ToolOutput {
    case json(Any)
    case text(String)
    case image(Data, mime: String, note: String)

    var content: [[String: Any]] {
        switch self {
        case .json(let v):
            let d = (try? JSONSerialization.data(withJSONObject: v, options: [.sortedKeys, .withoutEscapingSlashes]))
            return [["type": "text", "text": d.flatMap { String(data: $0, encoding: .utf8) } ?? "{}"]]
        case .text(let t):
            return [["type": "text", "text": t]]
        case .image(let data, let mime, let note):
            return [["type": "image", "data": data.base64EncodedString(), "mimeType": mime],
                    ["type": "text", "text": note]]
        }
    }
}
