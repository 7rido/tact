// Local MCP server: other AI agents on this Mac (Claude Code, Claude Desktop, ...) can hand
// Antdrive a task. Off until the app turns it on (mcp_server {on: true}).
//
// Safety:
//  * Listens on 127.0.0.1 only (never the network), and answers only requests that carry the
//    token in ~/.antdrive/mcp-token (0600, made on first start), a Host of 127.0.0.1/localhost,
//    and no browser Origin header (so a web page can't reach it, DNS rebinding included).
//  * Three tools only: run_task, status, stop. A task goes to the app, which shows it, asks the
//    user before it starts, and runs it with the same risk checks and on-screen approvals as a
//    task the user gave. No tool can approve anything, read the screen, or change settings.
//
// Transport: MCP streamable HTTP, JSON responses only (POST /mcp). Each run_task call waits for
// the app's answer (up to 10 minutes).

import Foundation
import Network

final class McpServer {
    static let shared = McpServer()
    static let port: UInt16 = 47321
    static let tokenFile = Root.dir.appendingPathComponent("mcp-token")

    private var listener: NWListener?
    private let queue = DispatchQueue(label: "mcp")
    private var token = ""
    private let lock = NSLock()
    private var waiting: [String: (DispatchSemaphore, [String: Any])] = [:]
    private var seq = 0

    var isOn: Bool { listener != nil }

    func start() throws -> [String: Any] {
        token = try Self.loadToken()
        if listener == nil {
            let params = NWParameters.tcp
            params.requiredLocalEndpoint = .hostPort(host: "127.0.0.1", port: NWEndpoint.Port(rawValue: Self.port)!)
            params.allowLocalEndpointReuse = true
            let l = try NWListener(using: params)
            l.newConnectionHandler = { [weak self] c in self?.accept(c) }
            l.stateUpdateHandler = { st in if case .failed(let e) = st { log("mcp listener failed: \(e)") } }
            l.start(queue: queue)
            listener = l
        }
        return ["on": true, "url": "http://127.0.0.1:\(Self.port)/mcp", "token_file": Self.tokenFile.path]
    }

    func stop() { listener?.cancel(); listener = nil }

    /// The app's answer to a task (mcp_result {rid, ...}).
    func resolve(_ rid: String, _ result: [String: Any]) {
        lock.lock(); defer { lock.unlock() }
        guard let w = waiting[rid] else { return }
        waiting[rid] = (w.0, result)
        w.0.signal()
    }

    private static func loadToken() throws -> String {
        if let t = try? String(contentsOf: tokenFile, encoding: .utf8).trimmingCharacters(in: .whitespacesAndNewlines), t.count >= 32 { return t }
        var bytes = [UInt8](repeating: 0, count: 24)
        guard SecRandomCopyBytes(kSecRandomDefault, bytes.count, &bytes) == errSecSuccess else { throw HelperError("no random bytes") }
        let t = bytes.map { String(format: "%02x", $0) }.joined()
        try FileManager.default.createDirectory(at: tokenFile.deletingLastPathComponent(), withIntermediateDirectories: true)
        FileManager.default.createFile(atPath: tokenFile.path, contents: Data((t + "\n").utf8), attributes: [.posixPermissions: 0o600])
        return t
    }

    // MARK: HTTP

    private func accept(_ c: NWConnection) {
        c.start(queue: queue)
        read(c, Data())
    }

    private func read(_ c: NWConnection, _ buf: Data) {
        c.receive(minimumIncompleteLength: 1, maximumLength: 65536) { [weak self] data, _, done, err in
            guard let self else { return }
            var b = buf
            if let data { b.append(data) }
            if b.count > 1_000_000 || err != nil { c.cancel(); return }
            guard let hEnd = b.range(of: Data("\r\n\r\n".utf8)) else {
                if done { c.cancel() } else { self.read(c, b) }
                return
            }
            let head = String(decoding: b[..<hEnd.lowerBound], as: UTF8.self)
            var lines = head.components(separatedBy: "\r\n")
            let reqLine = lines.removeFirst().split(separator: " ")
            var h: [String: String] = [:]
            for l in lines { if let i = l.firstIndex(of: ":") { h[l[..<i].lowercased()] = l[l.index(after: i)...].trimmingCharacters(in: .whitespaces) } }
            let len = Int(h["content-length"] ?? "0") ?? 0
            let body = b[hEnd.upperBound...]
            if body.count < len { if done { c.cancel() } else { self.read(c, b) }; return }
            let method = reqLine.first.map(String.init) ?? "", path = reqLine.count > 1 ? String(reqLine[1]) : ""
            DispatchQueue.global().async { self.serve(c, method, path, h, Data(body.prefix(len))) }
        }
    }

    private func send(_ c: NWConnection, _ status: String, _ json: Any?, extra: [String: String] = [:]) {
        let data = json.flatMap { try? JSONSerialization.data(withJSONObject: $0) } ?? Data()
        var head = "HTTP/1.1 \(status)\r\nContent-Length: \(data.count)\r\nConnection: close\r\n"
        if !data.isEmpty { head += "Content-Type: application/json\r\n" }
        for (k, v) in extra { head += "\(k): \(v)\r\n" }
        var out = Data((head + "\r\n").utf8); out.append(data)
        c.send(content: out, completion: .contentProcessed { _ in c.cancel() })
    }

    private func serve(_ c: NWConnection, _ method: String, _ path: String, _ h: [String: String], _ body: Data) {
        let host = (h["host"] ?? "").split(separator: ":").first.map(String.init) ?? ""
        guard ["127.0.0.1", "localhost"].contains(host), h["origin"] == nil else { return send(c, "403 Forbidden", ["error": "local agents only"]) }
        guard h["authorization"] == "Bearer \(token)" else {
            return send(c, "401 Unauthorized", ["error": "needs the token in \(Self.tokenFile.path)"], extra: ["WWW-Authenticate": "Bearer"])
        }
        guard path.split(separator: "?").first == "/mcp" else { return send(c, "404 Not Found", nil) }
        guard method == "POST" else { return send(c, "405 Method Not Allowed", nil, extra: ["Allow": "POST"]) }
        guard let msg = (try? JSONSerialization.jsonObject(with: body)) as? [String: Any] else {
            return send(c, "400 Bad Request", rpcError(nil, -32700, "parse error"))
        }
        let id = msg["id"]
        let m = msg["method"] as? String ?? ""
        guard id != nil else { return send(c, "202 Accepted", nil) } // a notification
        let client = (msg["params"] as? [String: Any]).flatMap { $0["clientInfo"] as? [String: Any] }?["name"] as? String
        if let client { lock.lock(); clientName = String(client.prefix(40)); lock.unlock() }
        switch m {
        case "initialize":
            send(c, "200 OK", rpc(id, ["protocolVersion": (msg["params"] as? [String: Any])?["protocolVersion"] as? String ?? "2025-06-18",
                                      "capabilities": ["tools": [:]],
                                      "serverInfo": ["name": "antdrive", "version": helperVersion],
                                      "instructions": "Tact does tasks on this Mac's screen for its user. The user is asked before each task starts and before every risky step (sending, deleting, buying, submitting); you cannot approve anything. Give one plain task at a time."]))
        case "ping": send(c, "200 OK", rpc(id, [:]))
        case "tools/list": send(c, "200 OK", rpc(id, ["tools": Self.tools]))
        case "tools/call":
            let p = msg["params"] as? [String: Any] ?? [:]
            let args = p["arguments"] as? [String: Any] ?? [:]
            send(c, "200 OK", rpc(id, call(p["name"] as? String ?? "", args)))
        default: send(c, "200 OK", rpcError(id, -32601, "method not found: \(m)"))
        }
    }

    private var clientName = "an AI agent"

    private static let tools: [[String: Any]] = [
        ["name": "run_task",
         "description": "Ask Tact to do a task on the user's Mac screen (e.g. \"make a folder called Drafts on the Desktop\"). The user sees the task and must allow it; risky steps wait for their OK on screen. Returns what Tact said when it finished, or that the user declined.",
         "inputSchema": ["type": "object", "properties": ["task": ["type": "string", "description": "One plain task, at most 500 characters."]], "required": ["task"]]],
        ["name": "status", "description": "Whether Tact is busy, and its last result.",
         "inputSchema": ["type": "object", "properties": [:]]],
        ["name": "stop", "description": "Stop the task Tact is doing now.",
         "inputSchema": ["type": "object", "properties": [:]]],
    ]

    private func call(_ name: String, _ args: [String: Any]) -> [String: Any] {
        lock.lock(); seq += 1; let rid = "mcp\(seq)"; let client = clientName; lock.unlock()
        let ms: Int
        var ev: [String: Any] = ["rid": rid, "client": client]
        switch name {
        case "run_task":
            guard let t = (args["task"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines), !t.isEmpty else { return toolText("task is empty", error: true) }
            ev["kind"] = "run"; ev["task"] = String(t.prefix(500)); ms = 600_000
        case "status": ev["kind"] = "status"; ms = 5000
        case "stop": ev["kind"] = "stop"; ms = 5000
        default: return toolText("unknown tool \(name)", error: true)
        }
        let sem = DispatchSemaphore(value: 0)
        lock.lock(); waiting[rid] = (sem, [:]); lock.unlock()
        Out.event("mcp_task", ev)
        let timedOut = sem.wait(timeout: .now() + .milliseconds(ms)) == .timedOut
        lock.lock(); let r = waiting.removeValue(forKey: rid)?.1 ?? [:]; lock.unlock()
        if timedOut { return toolText("Tact didn't answer in time (is the Tact app open?).", error: true) }
        return toolText(r["text"] as? String ?? "", error: (r["ok"] as? Bool) == false)
    }

    private func toolText(_ s: String, error: Bool) -> [String: Any] {
        ["content": [["type": "text", "text": s]], "isError": error]
    }
    private func rpc(_ id: Any?, _ result: [String: Any]) -> [String: Any] { ["jsonrpc": "2.0", "id": id ?? NSNull(), "result": result] }
    private func rpcError(_ id: Any?, _ code: Int, _ m: String) -> [String: Any] {
        ["jsonrpc": "2.0", "id": id ?? NSNull(), "error": ["code": code, "message": m]]
    }
}
