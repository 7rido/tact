// Your own API keys: planning with a model from another provider (DeepSeek, or anything that
// speaks the same "chat completions" format).
//
// The Antdrive window is a web page and may only talk to Claude, so calls to another provider are
// made here, by the helper. The key never leaves this file's hands:
//   * key_prompt {provider, name, base_url}  the user types the key into a native macOS box that
//       this helper shows. It is saved in the Mac's Keychain, tied to the provider AND the host it
//       is for. The window never sees it, nothing logs it, no command returns it.
//   * key_status {items: [{provider, base_url}]} -> which of them have a key (true/false only)
//   * key_delete {provider, base_url}
//   * llm {rid, provider, base_url, model, prompt, images?: [file paths], extra?, max_tokens?}
//       -> events "llm_delta" {rid, text} as the answer streams in, then the result {text, ms_first,
//       ms_total, usage}. The key is looked up by provider and by the host of base_url, so a key
//       saved for api.deepseek.com can never be sent anywhere else, whatever base_url a call names.
//   * llm_cancel {rid}
// Only https addresses are called (plain http only on this Mac itself, for local models).

import AppKit
import Foundation
import Security

enum Keys {
    /// A second install of Tact.app (TACT_PROFILE) keeps its own keys, under its own service name.
    static let service = ProcessInfo.processInfo.environment["TACT_KEYS_SERVICE"].flatMap { $0.hasPrefix("dev.antdrive.keys.") ? $0 : nil } ?? "dev.antdrive.keys"
    static func account(_ provider: String, _ host: String) -> String { "\(provider)@\(host.lowercased())" }
    private static func query(_ provider: String, _ host: String) -> [String: Any] {
        [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service, kSecAttrAccount as String: account(provider, host)]
    }
    static func isLocal(_ host: String) -> Bool { ["127.0.0.1", "localhost", "::1"].contains(host.lowercased()) }

    /// A test copy (ANTDRIVE_ROOT, a stand-in home: Tact.app sets it for TACT_HOME, and test scripts do)
    /// never touches this Mac's login Keychain, not even to ask which keys exist: its keys live in memory
    /// for the run. (A hidden test copy once asked the owner's Keychain which keys exist, 20 Dec 2026.)
    static let standIn = ProcessInfo.processInfo.environment["ANTDRIVE_ROOT"] != nil
    private static var memory: [String: String] = [:]
    private static let memoryLock = NSLock()
    private static func inMemory<T>(_ f: (inout [String: String]) -> T) -> T { memoryLock.lock(); defer { memoryLock.unlock() }; return f(&memory) }

    static func get(_ provider: String, _ host: String) -> String? { read(provider, host).key }
    /// The key, or why not: errSecItemNotFound when none is saved, anything else when the Keychain
    /// has one but won't hand it over (so "no key" and "can't read the key" are told apart).
    /// `quiet` never lets macOS put up its own question; it fails instead.
    static func read(_ provider: String, _ host: String, quiet: Bool = false) -> (key: String?, status: OSStatus) {
        // Tests against a stand-in server on this Mac take their made-up key from the environment.
        if isLocal(host), let t = ProcessInfo.processInfo.environment["ANTDRIVE_TEST_KEY"] { return (t, errSecSuccess) }
        if standIn { return inMemory { m in m[account(provider, host)] }.map { ($0, errSecSuccess) } ?? (nil, errSecItemNotFound) }
        var q = query(provider, host)
        q[kSecReturnData as String] = true; q[kSecMatchLimit as String] = kSecMatchLimitOne
        if quiet { q[kSecUseAuthenticationUI as String] = kSecUseAuthenticationUIFail }
        var out: CFTypeRef?
        let s = SecItemCopyMatching(q as CFDictionary, &out)
        guard s == errSecSuccess, let d = out as? Data, let k = String(data: d, encoding: .utf8) else { return (nil, s == errSecSuccess ? errSecDecode : s) }
        return (k, errSecSuccess)
    }
    static func has(_ provider: String, _ host: String) -> Bool {
        if isLocal(host), ProcessInfo.processInfo.environment["ANTDRIVE_TEST_KEY"] != nil { return true } // a test's stand-in provider on this Mac
        if standIn { return inMemory { m in m[account(provider, host)] != nil } }
        var q = query(provider, host)
        q[kSecMatchLimit as String] = kSecMatchLimitOne
        return SecItemCopyMatching(q as CFDictionary, nil) == errSecSuccess
    }
    @discardableResult static func set(_ provider: String, _ host: String, _ key: String) -> Bool {
        if standIn { inMemory { m in m[account(provider, host)] = key }; return true }
        SecItemDelete(query(provider, host) as CFDictionary)
        var q = query(provider, host)
        q[kSecValueData as String] = Data(key.utf8)
        q[kSecAttrLabel as String] = "Tact: \(provider) API key (\(host))"
        q[kSecAttrAccessible as String] = kSecAttrAccessibleWhenUnlockedThisDeviceOnly
        return SecItemAdd(q as CFDictionary, nil) == errSecSuccess
    }
    @discardableResult static func delete(_ provider: String, _ host: String) -> Bool {
        if standIn { inMemory { m in m[account(provider, host)] = nil }; return true }
        let s = SecItemDelete(query(provider, host) as CFDictionary)
        return s == errSecSuccess || s == errSecItemNotFound
    }

    /// The native box the key is typed into. Returns "saved", "cancelled" or an error text; never the key.
    static func prompt(provider: String, name: String, host: String) -> String {
        var result = "cancelled"
        let ask = {
            let alert = NSAlert()
            alert.messageText = "\(name) API key"
            alert.informativeText = "Paste your key for \(name). It is saved in this Mac's Keychain and is only ever sent to \(host). Tact's window and its logs never see it."
            let field = NSSecureTextField(frame: NSRect(x: 0, y: 0, width: 340, height: 24))
            field.placeholderString = "API key"
            alert.accessoryView = field
            alert.addButton(withTitle: "Save")
            alert.addButton(withTitle: "Cancel")
            alert.window.initialFirstResponder = field
            NSApp.activate(ignoringOtherApps: true)
            let r = alert.runModal()
            let key = field.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
            field.stringValue = ""
            if r == .alertFirstButtonReturn {
                if key.count < 8 { result = "that doesn't look like a key (too short); nothing was saved" }
                else { result = set(provider, host, key) ? "saved" : "the Keychain refused to save it" }
            }
        }
        if Thread.isMainThread { ask() } else { DispatchQueue.main.sync(execute: ask) }
        return result
    }
}

enum Llm {
    private static let lock = NSLock()
    private static var running: [String: Task<Void, Never>] = [:]

    /// https anywhere; plain http only to this Mac (a local model). Returns the URL and its host.
    static func endpoint(_ base: String, path: String = "/chat/completions") throws -> (URL, String) {
        let trimmed = base.trimmingCharacters(in: .whitespacesAndNewlines).replacingOccurrences(of: "/+$", with: "", options: .regularExpression)
        guard let u = URL(string: trimmed), let host = u.host, let scheme = u.scheme?.lowercased() else { throw HelperError("that provider address isn't a web address") }
        guard scheme == "https" || (scheme == "http" && Keys.isLocal(host)) else { throw HelperError("only https provider addresses are called (http only for a model on this Mac)") }
        guard let full = URL(string: trimmed + path) else { throw HelperError("that provider address isn't a web address") }
        return (full, host)
    }

    private static func forget(_ rid: String) { lock.withLock { _ = running.removeValue(forKey: rid) } }
    static func cancel(_ rid: String) { lock.lock(); let t = running.removeValue(forKey: rid); lock.unlock(); t?.cancel() }

    static func start(id: Int, _ args: [String: Any]) {
        let rid = args["rid"] as? String ?? "\(id)"
        let task = Task {
            do { Out.ok(id: id, try await run(rid: rid, args)) }
            catch is CancellationError { Out.error(id: id, code: "cancelled", message: "cancelled") }
            catch let e as HelperError { Out.error(id: id, code: "llm_failed", message: e.description) }
            catch { Out.error(id: id, code: Task.isCancelled ? "cancelled" : "llm_failed", message: Task.isCancelled ? "cancelled" : "couldn't reach the provider: \(error.localizedDescription)") }
            forget(rid)
        }
        lock.lock(); running[rid] = task; lock.unlock()
    }

    private static func run(rid: String, _ args: [String: Any]) async throws -> [String: Any] {
        guard let provider = args["provider"] as? String, let base = args["base_url"] as? String, let model = args["model"] as? String,
              let prompt = args["prompt"] as? String else { throw HelperError("llm needs provider, base_url, model and prompt") }
        // "kind": "anthropic" is Claude's own Messages API (POST <base>/messages); anything else is the
        // OpenAI-style chat completions that most other providers speak.
        let claude = (args["kind"] as? String) == "anthropic"
        let (url, host) = try endpoint(base, path: claude ? "/messages" : "/chat/completions")
        let got = Keys.read(provider, host)
        guard let key = got.key else {
            if got.status == errSecItemNotFound { throw HelperError("no key is saved for \(provider) (\(host)). Say \"add \(provider) key\"") }
            throw HelperError("the Keychain has a key for \(provider) but wouldn't hand it over (\(got.status)). Say \"change \(provider) key\" to enter it again")
        }
        // Pictures: only files this helper wrote itself (its own frames and close-ups).
        var content: Any = prompt
        let paths = args["images"] as? [String] ?? [], videos = args["videos"] as? [String] ?? []
        if !paths.isEmpty || !videos.isEmpty {
            let tmp = FileManager.default.temporaryDirectory.standardizedFileURL.path
            func own(_ p: String) throws -> Data {
                let std = URL(fileURLWithPath: p).standardizedFileURL.path
                guard std.hasPrefix(tmp), std.contains("antdrive-"), let d = FileManager.default.contents(atPath: std) else { throw HelperError("that picture or clip isn't one of Tact's own") }
                return d
            }
            var parts: [[String: Any]] = []
            if claude {
                // Pictures, then the words. (No video input on this API: the film strip's stills are sent as pictures by the app.)
                for p in paths.prefix(6) { parts.append(["type": "image", "source": ["type": "base64", "media_type": "image/jpeg", "data": (try own(p)).base64EncodedString()]]) }
            } else {
            // A clip first (what just happened), then the pictures (the last one is "now"), then the words.
            for p in videos.prefix(1) {
                var v: [String: Any] = ["url": "data:video/mp4;base64," + (try own(p)).base64EncodedString()]
                for (k, x) in args["video_extra"] as? [String: Any] ?? [:] where k != "url" { v[k] = x }
                parts.append(["type": "video_url", "video_url": v])
            }
            for p in paths.prefix(6) { parts.append(["type": "image_url", "image_url": ["url": "data:image/jpeg;base64," + (try own(p)).base64EncodedString()]]) }
            }
            parts.append(["type": "text", "text": prompt])
            content = parts
        }
        var body: [String: Any] = ["model": model, "messages": [["role": "user", "content": content]], "stream": true,
                                   "max_tokens": min(max((args["max_tokens"] as? NSNumber)?.intValue ?? 2000, 16), 8000)]
        var req = URLRequest(url: url, timeoutInterval: claude ? 180 : 90)
        req.httpMethod = "POST"
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        if claude {
            // These models think before they answer, and the thinking counts toward max_tokens: leave room for it.
            body["max_tokens"] = 16000
            if let effort = args["effort"] as? String, ["low", "medium", "high", "xhigh", "max"].contains(effort) { body["output_config"] = ["effort": effort] }
            req.setValue(key, forHTTPHeaderField: "x-api-key")
            req.setValue("2026-10-21", forHTTPHeaderField: "anthropic-version")
            // If a safety check declines a request on these models, the API carries on with another one
            // inside the same call, so a declined step doesn't end the task.
            if model == "claude-opus-5-5" || model == "claude-sonnet-5-5" || model.hasPrefix("claude-fable-5") {
                body["fallbacks"] = "default"
                req.setValue("server-side-fallback-2026-07-01", forHTTPHeaderField: "anthropic-beta")
            }
        } else {
            for (k, v) in args["extra"] as? [String: Any] ?? [:] where !["model", "messages", "stream"].contains(k) { body[k] = v }
            req.setValue("Bearer " + key, forHTTPHeaderField: "Authorization")
        }
        req.httpBody = try JSONSerialization.data(withJSONObject: body)

        let t0 = Date()
        // A redirect to somewhere else would carry the request (not the key header, but the screen's
        // text) to a host nobody chose: redirects are not followed.
        let (bytes, resp) = try await session.bytes(for: req)
        let status = (resp as? HTTPURLResponse)?.statusCode ?? 0
        guard status == 200 else {
            var raw = ""
            for try await line in bytes.lines { raw += line; if raw.count > 600 { break } }
            // What the provider says about a refused key is not passed on: some repeat part of the key.
            let said = [401, 403].contains(status) ? "" : ((try? JSONSerialization.jsonObject(with: Data(raw.utf8))) as? [String: Any]).flatMap { ($0["error"] as? [String: Any])?["message"] as? String } ?? ""
            let why: String = switch status {
                case 401, 403: "the key was refused. Say \"change \(provider) key\" to enter it again"
                case 402: "the account has no balance left"
                case 404: "the address or the model name wasn't found (\(model))"
                case 429: "too many requests just now; try again in a moment"
                case 500...599: "the provider had a problem (\(status)); try again in a moment"
                case 300...399: "the provider's address redirects elsewhere, which Tact doesn't follow"
                default: "the provider answered \(status)"
            }
            throw HelperError(why + (said.isEmpty ? "" : ": \(said.prefix(160))"))
        }
        var text = "", firstMs: Int?, usage: Any = NSNull()
        for try await line in bytes.lines {
            try Task.checkCancellation()
            guard line.hasPrefix("data:") else { continue } // comment lines (": keep-alive") and blanks
            let payload = line.dropFirst(5).trimmingCharacters(in: .whitespaces)
            if payload == "[DONE]" { break }
            guard let obj = (try? JSONSerialization.jsonObject(with: Data(payload.utf8))) as? [String: Any] else { continue }
            if let u = obj["usage"] as? [String: Any] { usage = u }
            if claude {
                // Server-sent events of the Messages API: text arrives as content_block_delta / text_delta.
                // Thinking blocks and anything else are skipped; an error or a refusal ends the call.
                switch obj["type"] as? String {
                case "content_block_delta":
                    guard let d = obj["delta"] as? [String: Any], d["type"] as? String == "text_delta", let t = d["text"] as? String, !t.isEmpty else { continue }
                    if firstMs == nil { firstMs = Int(Date().timeIntervalSince(t0) * 1000) }
                    text += t
                    Out.event("llm_delta", ["rid": rid, "text": t])
                case "message_delta":
                    if ((obj["delta"] as? [String: Any])?["stop_reason"] as? String) == "refusal" { throw HelperError("the model declined this request") }
                case "error":
                    let m = (obj["error"] as? [String: Any])?["message"] as? String ?? "the provider reported an error"
                    throw HelperError(String(m.prefix(200)))
                default: break
                }
                continue
            }
            guard let delta = ((obj["choices"] as? [[String: Any]])?.first?["delta"] as? [String: Any])?["content"] as? String, !delta.isEmpty else { continue }
            if firstMs == nil { firstMs = Int(Date().timeIntervalSince(t0) * 1000) }
            text += delta
            Out.event("llm_delta", ["rid": rid, "text": delta])
        }
        return ["text": text, "ms_first": nz(firstMs), "ms_total": Int(Date().timeIntervalSince(t0) * 1000), "usage": usage, "model": model]
    }

    /// Does the provider take the saved key, and which models does it list? (GET <base>/models)
    static func check(provider: String, base: String, kind: String = "") async -> [String: Any] {
        guard let (chat, host) = try? endpoint(base, path: "/x/y") else { return ["ok": false, "why": "that provider address isn't usable"] }
        let got = Keys.read(provider, host)
        guard let key = got.key else { return ["ok": false, "why": got.status == errSecItemNotFound ? "no key is saved" : "the Keychain wouldn't hand the key over (\(got.status))"] }
        var req = URLRequest(url: chat.deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("models"), timeoutInterval: 20)
        if kind == "anthropic" { req.setValue(key, forHTTPHeaderField: "x-api-key"); req.setValue("2026-10-21", forHTTPHeaderField: "anthropic-version") }
        else { req.setValue("Bearer " + key, forHTTPHeaderField: "Authorization") }
        guard let (data, resp) = try? await session.data(for: req) else { return ["ok": false, "why": "couldn't reach \(host)"] }
        let status = (resp as? HTTPURLResponse)?.statusCode ?? 0
        if status == 401 || status == 403 { return ["ok": false, "status": status, "why": "\(host) refused the key"] }
        guard status == 200 else { return ["ok": false, "status": status, "why": "\(host) answered \(status), so the key couldn't be checked"] }
        let ids = (((try? JSONSerialization.jsonObject(with: data)) as? [String: Any])?["data"] as? [[String: Any]] ?? []).compactMap { $0["id"] as? String }
        return ["ok": true, "status": status, "models": Array(ids.prefix(200))]
    }

    /// One session for every call, so the connection to a provider is kept and reused between plans
    /// (no new DNS, TCP and TLS setup each time). Nothing is carried from one call to the next: no
    /// cookies and no cached answers (ephemeral, and both switched off). Redirects are never followed.
    /// Timeouts are set on each request; llm_cancel cancels the call's own task, not the session.
    private static let session: URLSession = {
        let c = URLSessionConfiguration.ephemeral
        c.httpCookieStorage = nil
        c.httpShouldSetCookies = false
        c.httpCookieAcceptPolicy = .never
        c.urlCache = nil
        c.requestCachePolicy = .reloadIgnoringLocalCacheData
        return URLSession(configuration: c, delegate: NoRedirect(), delegateQueue: nil)
    }()

    private final class NoRedirect: NSObject, URLSessionTaskDelegate {
        func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                        newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) { completionHandler(nil) }
    }
}
