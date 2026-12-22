// Chrome connection: read and fill web forms in Google Chrome through Google's Chrome DevTools MCP
// server (npm "chrome-devtools-mcp", github.com/ChromeDevTools/chrome-devtools-mcp), which reads a
// page by its accessibility tree: fields scrolled out of view and fields in embedded frames included.
// Off until the app switches it on (chrome {op:"switch", on:true}, the "Chrome connection" switch).
// The page connects only during a task with Chrome in front, and disconnects when the task ends.
//
// Commands (the page never names a server tool; only the ops below exist):
//   chrome {op:"switch", on}        on/off; off also disconnects
//   chrome {op:"status"}            {on, connected, node, pinned}
//   chrome {op:"connect", title}    starts the server, finds the task's tab by the window's title
//   chrome {op:"scan"}              the task tab's elements, values as [filled] / [empty]
//   chrome {op:"fill", fields:[{id, value}]}   fills, reads back, reports ok / mismatch / refused
//   chrome {op:"click", id}
//   chrome {op:"disconnect"}
//
// Safety, all enforced here (Chrome itself enforces none of it):
//  * A pinned version, downloaded from the npm registry once and checked against its published
//    sha512 integrity before it is unpacked; run with node directly (never npx, never "latest").
//    Usage statistics, CrUX lookups and update checks are off; network, performance, memory and
//    emulation tools are not loaded.
//  * This helper is the server's only client, over stdin/stdout. Only the tools in `allowed` are
//    ever called; evaluate_script only with `probeScript`, a constant below, which reads each
//    field's kind (type, autocomplete, name, id), never its value.
//  * Only the task's tab: other tabs' titles and addresses are dropped here, and every op works on
//    that one page. If it moves to another site, scan says so (moved) and nothing else.
//  * Field values never leave this file: the snapshot's value="..." becomes [filled] or [empty]
//    before anything reaches the page, the planner or a log, and a fill's read-back is compared
//    here (ok / mismatch). Nothing from a page is written to the helper's log.
//  * Never filled: password fields (type=password, autocomplete current-password / new-password),
//    one-time-code fields, card fields (autocomplete cc-*), anything AX.looksLikePassword catches,
//    and any field whose kind couldn't be read.

import CryptoKit
import Foundation

final class ChromeLink {
    static let shared = ChromeLink()

    // The pinned server: npm publishes it from the ChromeDevTools/chrome-devtools-mcp GitHub repo
    // (trusted publishing with provenance). Read and checked on 22 Dec 2026.
    static let version = "1.17.0"
    static let integrity = "sha512-ak40ip3Q5hp9U45Dta4nKM1rmG1PhKO66JoQvR1jCdfqK8m/HWPxEhXC9LZT4VVenAUkNjkfnYCjrisX53rHPg=="
    static let tarball = URL(string: "https://registry.npmjs.org/chrome-devtools-mcp/-/chrome-devtools-mcp-1.17.0.tgz")!
    static let entry = "package/out/Default/gen/src/bin/chrome-devtools-mcp.js"
    static var dir: URL { Root.dir.appendingPathComponent("chrome-mcp/\(version)") }
    static let flags = ["--autoConnect", "--no-usage-statistics", "--no-performance-crux",
                        "--no-category-network", "--no-category-performance", "--no-category-memory", "--no-category-emulation",
                        "--no-file-navigations"]

    /// The only server tools this helper calls.
    static let allowed: Set<String> = ["list_pages", "take_snapshot", "fill_form", "click", "evaluate_script"]
    /// The one script evaluate_script may run: each field's kind, never its value.
    static let probeScript = """
    (...els) => els.map((e) => { const g = (k) => String((e && e.getAttribute && e.getAttribute(k)) || "").slice(0, 80); \
    return { tag: String((e && e.tagName) || "").toLowerCase(), type: String((e && e.type) || "").toLowerCase(), \
    ac: g("autocomplete").toLowerCase(), name: g("name"), id: g("id") }; })
    """

    private let lock = NSLock()
    private var enabled = false
    private var proc: Process?
    private var stdin: FileHandle?
    private var pending: [Int: (DispatchSemaphore, [String: Any]?)] = [:]
    private var nextId = 0
    private var page: (id: Int, host: String)?
    private var scan: Scan?

    struct Node {
        var uid: String, role: String, name: String, attrs: [String: String], flags: Set<String>
        var depth: Int, frameRoot: String, parent: String?
    }
    struct Field { var role: String, name: String, refused: String? }
    struct Scan { var host: String, nodes: [Node], fields: [String: Field] }

    var isOn: Bool { lock.lock(); defer { lock.unlock() }; return enabled }
    var connected: Bool { lock.lock(); defer { lock.unlock() }; return proc?.isRunning == true && page != nil }

    // MARK: ops

    func handle(_ a: [String: Any]) throws -> [String: Any] {
        let op = a["op"] as? String ?? ""
        switch op {
        case "switch":
            let on = a["on"] as? Bool ?? false
            lock.lock(); enabled = on; lock.unlock()
            if !on { disconnect() }
            return ["on": on]
        case "status":
            return ["on": isOn, "connected": connected, "node": Self.nodeVersion().map { $0.text } ?? NSNull(), "pinned": Self.version]
        case "disconnect":
            disconnect(); return ["connected": false]
        case "connect": return try connect(title: a["title"] as? String ?? "")
        case "scan": return try doScan()
        case "fill": return try fill(a["fields"] as? [[String: Any]] ?? [])
        case "click": return try click(a["id"] as? String ?? "")
        default: throw HelperError("unknown chrome op \(op)")
        }
    }

    /// Stops the server (my own child) at once, also while a connect waits for Chrome's Allow.
    func disconnect() {
        lock.lock()
        let p = proc; proc = nil; stdin = nil; page = nil; scan = nil
        let waiting = pending; pending = [:]
        lock.unlock()
        for (_, w) in waiting { w.0.signal() }
        if let p, p.isRunning {
            p.terminate()
            DispatchQueue.global().asyncAfter(deadline: .now() + 2) { if p.isRunning { kill(p.processIdentifier, SIGKILL) } }
        }
    }

    private func connect(title: String) throws -> [String: Any] {
        guard isOn else { throw HelperError("the Chrome connection is switched off") }
        if connected, let p = page { return ["connected": true, "host": p.host] }
        disconnect()
        try start()
        _ = try rpc("initialize", ["protocolVersion": "2025-06-18", "capabilities": [:], "clientInfo": ["name": "tact", "version": helperVersion]], timeout: 20)
        notify("notifications/initialized")
        // Chrome asks the user to Allow the connection: this call waits for that answer.
        let (text, err) = try tool("list_pages", [:], timeout: 120)
        if err { disconnect(); throw HelperError("Chrome didn't connect (is remote debugging on at chrome://inspect/#remote-debugging, and was Allow pressed?)") }
        let pages = Self.parsePages(text)
        let want = title.trimmingCharacters(in: .whitespaces)
        let hits = pages.filter { !$0.title.isEmpty && (want == $0.title || want.hasPrefix($0.title + " - ")) }
        guard hits.count == 1, let hit = hits.first else {
            disconnect()
            throw HelperError(hits.isEmpty ? "couldn't find the task's tab in Chrome" : "more than one Chrome tab has this title, so I can't tell which is the task's")
        }
        let host = Self.host(hit.url)
        lock.lock(); page = (hit.id, host); lock.unlock()
        log("chrome: connected to the task's tab (\(pages.count) tabs open; the others dropped)")
        return ["connected": true, "host": host]
    }

    private func taskPage() throws -> (id: Int, host: String) {
        lock.lock(); defer { lock.unlock() }
        guard let p = page, proc?.isRunning == true else { throw HelperError("the Chrome connection is closed") }
        return p
    }

    private func snapshot() throws -> Scan {
        let p = try taskPage()
        let (text, err) = try tool("take_snapshot", ["pageId": p.id], timeout: 30)
        if err { throw HelperError("Chrome couldn't read the page") }
        let nodes = Self.parseSnapshot(text)
        let host = Self.host(nodes.first(where: { $0.role == "RootWebArea" })?.attrs["url"] ?? "")
        return Scan(host: host, nodes: nodes, fields: [:])
    }

    private func doScan() throws -> [String: Any] {
        let p = try taskPage()
        var s = try snapshot()
        if s.host != p.host { lock.lock(); scan = nil; lock.unlock(); return ["moved": true, "host": s.host] }
        s.fields = try probe(s.nodes, pageId: p.id)
        lock.lock(); scan = s; lock.unlock()
        let (els, texts) = Self.describe(s)
        return ["host": s.host, "elements": els, "texts": texts]
    }

    /// Each field's kind through the fixed script, one call per frame (elements of different frames
    /// can't be passed together); a frame whose call fails is tried one field at a time.
    private func probe(_ nodes: [Node], pageId: Int) throws -> [String: Field] {
        let fields = nodes.filter { Self.fieldRoles.contains($0.role) }
        var info: [String: [String: String]] = [:]
        for (_, group) in Dictionary(grouping: fields, by: { $0.frameRoot }) {
            for chunk in stride(from: 0, to: group.count, by: 50).map({ Array(group[$0..<min($0 + 50, group.count)]) }) {
                if let r = try? runProbe(chunk.map { $0.uid }, pageId), r.count == chunk.count {
                    for (n, i) in zip(chunk, r) { info[n.uid] = i }
                } else {
                    for n in chunk { if let r = try? runProbe([n.uid], pageId), let i = r.first { info[n.uid] = i } }
                }
            }
        }
        var out: [String: Field] = [:]
        for n in fields { out[n.uid] = Field(role: n.role, name: n.name, refused: Self.refusal(n, info[n.uid])) }
        return out
    }

    private func runProbe(_ uids: [String], _ pageId: Int) throws -> [[String: String]] {
        let (text, err) = try tool("evaluate_script", ["pageId": pageId, "function": Self.probeScript, "args": uids], timeout: 20)
        guard !err, let a = text.range(of: "```json\n"), let b = text.range(of: "\n```", range: a.upperBound..<text.endIndex),
              let arr = try? JSONSerialization.jsonObject(with: Data(text[a.upperBound..<b.lowerBound].utf8)) as? [[String: Any]] else {
            throw HelperError("probe failed")
        }
        return arr.map { d in d.mapValues { "\($0)" } }
    }

    private func fill(_ fields: [[String: Any]]) throws -> [String: Any] {
        let p = try taskPage()
        guard !fields.isEmpty, fields.count <= 60 else { throw HelperError("fill takes 1 to 60 fields") }
        lock.lock(); let old = scan; lock.unlock()
        guard let old else { throw HelperError("look at the page first (no scan yet)") }
        let now = try snapshot()
        if now.host != p.host { throw HelperError("the page moved to another site (\(now.host)), so nothing was filled") }
        var results: [[String: Any]] = [], todo: [(id: String, uid: String, value: String)] = []
        for f in fields {
            let id = f["id"] as? String ?? f["element"] as? String ?? ""
            let uid = id.hasPrefix("c") ? String(id.dropFirst()) : id
            let value = (f["value"] as? String) ?? (f["value"] as? NSNumber)?.stringValue ?? ""
            guard let known = old.fields[uid] else { results.append(["id": id, "status": "not a form field on the last look"]); continue }
            if let why = known.refused { results.append(["id": id, "status": "refused: \(why)"]); continue }
            guard let n = now.nodes.first(where: { $0.uid == uid }), n.role == known.role, n.name == known.name else {
                results.append(["id": id, "status": "gone from the page (look again)"]); continue
            }
            todo.append((id, uid, value))
        }
        if !todo.isEmpty {
            let (_, err) = try tool("fill_form", ["pageId": p.id, "elements": todo.map { ["uid": $0.uid, "value": $0.value] }], timeout: 60)
            let after = err ? nil : try? snapshot()
            for t in todo {
                guard let after, let n = after.nodes.first(where: { $0.uid == t.uid }) else {
                    results.append(["id": t.id, "status": err ? "Chrome couldn't fill it" : "couldn't read it back"]); continue
                }
                results.append(["id": t.id, "status": Self.readBack(n, t.value, after) ? "ok" : "mismatch"])
            }
        }
        let ok = results.filter { $0["status"] as? String == "ok" }.count
        return ["filled": ok, "fields": results]
    }

    private func click(_ id: String) throws -> [String: Any] {
        let p = try taskPage()
        let uid = id.hasPrefix("c") ? String(id.dropFirst()) : id
        lock.lock(); let old = scan; lock.unlock()
        guard let known = old?.nodes.first(where: { $0.uid == uid }) else { throw HelperError("\(id) isn't on the last look of the page") }
        let now = try snapshot()
        if now.host != p.host { throw HelperError("the page moved to another site (\(now.host)), so nothing was clicked") }
        guard let n = now.nodes.first(where: { $0.uid == uid }), n.role == known.role, n.name == known.name else {
            throw HelperError("\(id) is gone from the page (look again)")
        }
        let (_, err) = try tool("click", ["pageId": p.id, "uid": uid], timeout: 30)
        if err { throw HelperError("Chrome couldn't click it") }
        return ["clicked": id]
    }

    // MARK: rules

    static let fieldRoles: Set<String> = ["textbox", "searchbox", "combobox", "listbox", "checkbox", "radio", "switch", "spinbutton", "slider"]
    static let clickRoles: Set<String> = ["button", "link", "menuitem", "tab", "menuitemcheckbox", "menuitemradio", "option"]
    static let textRoles: Set<String> = ["text", "StaticText", "heading", "paragraph", "label", "LabelText", "alert", "status"]

    /// Why a field is never filled, or nil. Its kind must be readable, so an unknown one is refused.
    static func refusal(_ n: Node, _ i: [String: String]?) -> String? {
        if ["checkbox", "radio", "switch"].contains(n.role) { return nil } // ticks, never text
        guard let i, !(i["tag"] ?? "").isEmpty else { return "its kind couldn't be read" }
        let type = i["type"] ?? "", ac = (i["ac"] ?? "").split(separator: " ").map(String.init)
        if type == "password" || ac.contains("current-password") || ac.contains("new-password") { return "password field" }
        if ac.contains("one-time-code") { return "one-time code field" }
        if ac.contains(where: { $0.hasPrefix("cc-") }) { return "card field" }
        let names = [n.name, i["name"] ?? "", i["id"] ?? ""]
        if names.contains(where: AX.looksLikePassword) { return "password or code field" }
        let card = try! NSRegularExpression(pattern: #"card.?(number|num|no\b)|credit.?card|\bcc.?(num|number|exp|csc|cvc)|expir"#, options: [.caseInsensitive])
        if names.contains(where: { card.firstMatch(in: $0, range: NSRange($0.startIndex..., in: $0)) != nil }) { return "card field" }
        return nil
    }

    /// Whether what a field shows now is what was asked for (compared here; never reported).
    static func readBack(_ n: Node, _ want: String, _ s: Scan) -> Bool {
        switch n.role {
        case "checkbox", "radio", "switch":
            let on = !["false", "no", "off", "0", "unchecked"].contains(want.lowercased())
            return n.flags.contains("checked") == on || (n.attrs["checked"].map { $0 == "true" } ?? false) == on
        case "combobox", "listbox":
            if (n.attrs["value"] ?? "") == want { return true }
            return s.nodes.contains { $0.parent == n.uid && $0.flags.contains("selected") && $0.name == want }
        default:
            return (n.attrs["value"] ?? "").trimmingCharacters(in: .whitespacesAndNewlines) == want.trimmingCharacters(in: .whitespacesAndNewlines)
        }
    }

    static let roleNames = ["textbox": "TextField", "searchbox": "SearchField", "combobox": "ComboBox", "listbox": "List", "checkbox": "CheckBox",
                            "radio": "RadioButton", "switch": "Switch", "spinbutton": "TextField", "slider": "Slider", "button": "Button",
                            "link": "Link", "menuitem": "MenuItem", "tab": "Tab", "menuitemcheckbox": "MenuItem", "menuitemradio": "MenuItem", "option": "Option"]

    /// What the page gets: controls with values replaced, and the page's words.
    static func describe(_ s: Scan) -> ([[String: Any]], [String]) {
        var els: [[String: Any]] = [], texts: [String] = []
        let optionsOf = Dictionary(grouping: s.nodes.filter { $0.role == "option" && $0.parent != nil }, by: { $0.parent! })
        for n in s.nodes {
            if fieldRoles.contains(n.role) || (clickRoles.contains(n.role) && !(n.role == "option" && n.parent.map { p in s.nodes.contains { $0.uid == p && fieldRoles.contains($0.role) } } ?? false)) {
                guard els.count < 300 else { continue }
                var e: [String: Any] = ["id": "c" + n.uid, "role": roleNames[n.role] ?? n.role, "label": String(n.name.prefix(200))]
                if fieldRoles.contains(n.role) {
                    if ["checkbox", "radio", "switch"].contains(n.role) {
                        e["value"] = (n.flags.contains("checked") || n.attrs["checked"] == "true") ? "checked" : "unchecked"
                    } else {
                        let filled = !(n.attrs["value"] ?? "").isEmpty || (optionsOf[n.uid] ?? []).contains { $0.flags.contains("selected") }
                        e["value"] = filled ? "[filled]" : "[empty]"
                    }
                    if let opts = optionsOf[n.uid], !opts.isEmpty { e["options"] = opts.prefix(40).map { String($0.name.prefix(60)) } }
                    if let why = s.fields[n.uid]?.refused { e["refused"] = why }
                    if n.attrs["required"] == "true" || n.flags.contains("required") { e["required"] = true }
                }
                if n.flags.contains("disabled") { e["disabled"] = true }
                if n.flags.contains("focused") { e["focused"] = true }
                if n.frameRoot != s.nodes.first?.uid { e["in_frame"] = true }
                els.append(e)
            } else if textRoles.contains(n.role), !n.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, texts.count < 80 {
                texts.append(String(n.name.trimmingCharacters(in: .whitespacesAndNewlines).prefix(160)))
            }
        }
        return (els, texts)
    }

    // MARK: parsing the server's text

    static func host(_ url: String) -> String { URL(string: url)?.host?.lowercased() ?? (url.hasPrefix("file:") ? "file" : "") }

    /// "1: Title (https://…) [selected]" or "2: https://…" (a page with no title).
    static func parsePages(_ text: String) -> [(id: Int, title: String, url: String)] {
        text.split(separator: "\n").compactMap { raw -> (Int, String, String)? in
            var l = String(raw)
            if l.hasSuffix(" [selected]") { l = String(l.dropLast(11)) }
            guard let c = l.range(of: ": "), let id = Int(l[..<c.lowerBound]) else { return nil }
            let rest = String(l[c.upperBound...])
            if rest.hasSuffix(")"), let o = rest.range(of: " (", options: .backwards) {
                return (id, String(rest[..<o.lowerBound]), String(rest[o.upperBound..<rest.index(before: rest.endIndex)]))
            }
            return (id, "", rest)
        }
    }

    /// The snapshot: one node per line, `uid=1_4 textbox "Full name" value="…" focusable focused`,
    /// indented two spaces per level.
    static func parseSnapshot(_ text: String) -> [Node] {
        var out: [Node] = [], stack: [(depth: Int, uid: String)] = [], roots: [(depth: Int, uid: String)] = []
        for raw in text.split(separator: "\n", omittingEmptySubsequences: true) {
            let line = String(raw)
            let indent = line.prefix(while: { $0 == " " }).count
            var s = Substring(line.dropFirst(indent))
            guard s.hasPrefix("uid=") else { continue }
            s = s.dropFirst(4)
            let uid = String(s.prefix(while: { $0 != " " })); s = s.dropFirst(uid.count)
            var toks = tokens(s)
            var role = "text"
            if let f = toks.first, f.key == nil, !f.quoted { role = f.text; toks.removeFirst() }
            var name = ""
            if let f = toks.first, f.key == nil, f.quoted { name = f.text; toks.removeFirst() }
            var attrs: [String: String] = [:], flags: Set<String> = []
            for t in toks { if let k = t.key { attrs[k] = t.text } else { flags.insert(t.text) } }
            let depth = indent / 2
            while let l = stack.last, l.depth >= depth { stack.removeLast() }
            while let r = roots.last, r.depth >= depth { roots.removeLast() }
            if role == "RootWebArea" { roots.append((depth, uid)) }
            let frameRoot = roots.last?.uid ?? uid
            out.append(Node(uid: uid, role: role, name: name, attrs: attrs, flags: flags, depth: depth, frameRoot: frameRoot, parent: stack.last?.uid))
            stack.append((depth, uid))
        }
        return out
    }

    struct Token { var key: String?; var text: String; var quoted: Bool }
    /// Space-separated tokens: bare words, "quoted text" (with \" and \\ escapes), key="quoted" or key=word.
    static func tokens(_ s: Substring) -> [Token] {
        var out: [Token] = [], i = s.startIndex
        func quoted() -> String {
            var v = "", esc = false
            i = s.index(after: i) // past the opening quote
            while i < s.endIndex {
                let c = s[i]; i = s.index(after: i)
                if esc { v.append(c == "n" ? "\n" : c); esc = false } else if c == "\\" { esc = true } else if c == "\"" { break } else { v.append(c) }
            }
            return v
        }
        while i < s.endIndex {
            if s[i] == " " { i = s.index(after: i); continue }
            if s[i] == "\"" { out.append(Token(key: nil, text: quoted(), quoted: true)); continue }
            var w = ""
            while i < s.endIndex, s[i] != " ", s[i] != "=" { w.append(s[i]); i = s.index(after: i) }
            if i < s.endIndex, s[i] == "=" {
                i = s.index(after: i)
                if i < s.endIndex, s[i] == "\"" { out.append(Token(key: w, text: quoted(), quoted: true)) }
                else { var v = ""; while i < s.endIndex, s[i] != " " { v.append(s[i]); i = s.index(after: i) }; out.append(Token(key: w, text: v, quoted: false)) }
            } else { out.append(Token(key: nil, text: w, quoted: false)) }
        }
        return out
    }

    // MARK: the server process

    static func nodeVersion() -> (path: String, text: String)? {
        for p in ["/opt/homebrew/bin/node", "/usr/local/bin/node", "/usr/bin/node"] where FileManager.default.isExecutableFile(atPath: p) {
            let pr = Process(); pr.executableURL = URL(fileURLWithPath: p); pr.arguments = ["--version"]
            let out = Pipe(); pr.standardOutput = out; pr.standardError = FileHandle.nullDevice
            guard (try? pr.run()) != nil else { continue }
            pr.waitUntilExit()
            let v = String(decoding: out.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
            return (p, v)
        }
        return nil
    }
    /// The server's own requirement: ^20.19 || ^22.12 || >=23.
    static func nodeFits(_ v: String) -> Bool {
        let n = v.trimmingCharacters(in: CharacterSet(charactersIn: "v")).split(separator: ".").compactMap { Int($0) }
        guard n.count >= 2 else { return false }
        return n[0] >= 23 || (n[0] == 22 && n[1] >= 12) || (n[0] == 20 && n[1] >= 19)
    }

    /// The pinned package, downloaded and checked once.
    static func install() throws -> URL {
        let fm = FileManager.default, js = dir.appendingPathComponent(entry), mark = dir.appendingPathComponent("verified")
        if fm.fileExists(atPath: js.path), (try? String(contentsOf: mark, encoding: .utf8)) == integrity { return js }
        let sem = DispatchSemaphore(value: 0)
        var got: Data?, failure = "no answer"
        var req = URLRequest(url: tarball, timeoutInterval: 60); req.setValue("tact-helper", forHTTPHeaderField: "User-Agent")
        URLSession.shared.dataTask(with: req) { d, r, e in
            if let e { failure = e.localizedDescription } else if (r as? HTTPURLResponse)?.statusCode == 200 { got = d } else { failure = "status \((r as? HTTPURLResponse)?.statusCode ?? 0)" }
            sem.signal()
        }.resume()
        _ = sem.wait(timeout: .now() + 90)
        guard let data = got else { throw HelperError("couldn't download the Chrome connection (\(failure))") }
        let sum = "sha512-" + Data(SHA512.hash(data: data)).base64EncodedString()
        guard sum == integrity else { throw HelperError("the downloaded Chrome connection didn't match its pinned checksum, so it wasn't used") }
        let stage = dir.deletingLastPathComponent().appendingPathComponent(".stage-\(getpid())")
        try? fm.removeItem(at: stage); try fm.createDirectory(at: stage, withIntermediateDirectories: true)
        let tgz = stage.appendingPathComponent("p.tgz"); try data.write(to: tgz)
        let tar = Process(); tar.executableURL = URL(fileURLWithPath: "/usr/bin/tar"); tar.arguments = ["-xzf", tgz.path, "-C", stage.path, "package"]
        try tar.run(); tar.waitUntilExit()
        let pkg = (try? JSONSerialization.jsonObject(with: Data(contentsOf: stage.appendingPathComponent("package/package.json")))) as? [String: Any]
        guard tar.terminationStatus == 0, pkg?["name"] as? String == "chrome-devtools-mcp", pkg?["version"] as? String == version else {
            try? fm.removeItem(at: stage); throw HelperError("the Chrome connection package didn't unpack as expected")
        }
        try? fm.removeItem(at: tgz)
        try? fm.removeItem(at: dir)
        try fm.moveItem(at: stage, to: dir)
        try integrity.write(to: mark, atomically: true, encoding: .utf8)
        return js
    }

    private func start() throws {
        let env = ProcessInfo.processInfo.environment
        guard let node = Self.nodeVersion() else { throw HelperError("the Chrome connection needs Node.js 20.19 or later, and none was found") }
        guard Self.nodeFits(node.text) else { throw HelperError("the Chrome connection needs Node.js 20.19 or later (this Mac has \(node.text))") }
        var script: URL, extra: [String] = []
        #if DEBUG
        // Tests only (debug builds): a stand-in server, or a throwaway Chrome profile.
        if let s = env["TACT_CHROME_MCP_STANDIN"] { script = URL(fileURLWithPath: s) } else { script = try Self.install() }
        if let d = env["TACT_CHROME_USER_DATA_DIR"] { extra = ["--userDataDir", d] }
        #else
        script = try Self.install()
        #endif
        let p = Process()
        p.executableURL = URL(fileURLWithPath: node.path)
        p.arguments = [script.path] + Self.flags + extra
        p.environment = ["HOME": env["HOME"] ?? NSHomeDirectory(), "PATH": "/usr/bin:/bin", "TMPDIR": env["TMPDIR"] ?? "/tmp",
                         "CHROME_DEVTOOLS_MCP_NO_USAGE_STATISTICS": "1", "CHROME_DEVTOOLS_MCP_NO_UPDATE_CHECKS": "1"]
        let inP = Pipe(), outP = Pipe()
        p.standardInput = inP; p.standardOutput = outP
        p.standardError = FileHandle.nullDevice // (its notes can quote the page: never logged)
        try p.run()
        lock.lock(); proc = p; stdin = inP.fileHandleForWriting; lock.unlock()
        let reader = outP.fileHandleForReading
        Thread.detachNewThread { [weak self] in
            var buf = Data()
            while true {
                let d = reader.availableData
                if d.isEmpty { break }
                buf.append(d)
                while let nl = buf.firstIndex(of: 0x0A) {
                    let line = buf[buf.startIndex..<nl]; buf.removeSubrange(buf.startIndex...nl)
                    guard let m = (try? JSONSerialization.jsonObject(with: line)) as? [String: Any], let id = (m["id"] as? NSNumber)?.intValue else { continue }
                    self?.resolve(id, m)
                }
            }
            self?.lock.lock(); let w = self?.pending ?? [:]; self?.lock.unlock()
            for (_, x) in w { x.0.signal() }
        }
    }

    private func resolve(_ id: Int, _ m: [String: Any]) {
        lock.lock(); defer { lock.unlock() }
        guard let w = pending[id] else { return }
        pending[id] = (w.0, m); w.0.signal()
    }

    private func send(_ obj: [String: Any]) throws {
        lock.lock(); let h = stdin; lock.unlock()
        guard let h, var d = try? JSONSerialization.data(withJSONObject: obj) else { throw HelperError("the Chrome connection is closed") }
        d.append(0x0A)
        try h.write(contentsOf: d)
    }
    private func notify(_ method: String) { try? send(["jsonrpc": "2.0", "method": method]) }

    private func rpc(_ method: String, _ params: [String: Any], timeout: Double) throws -> [String: Any] {
        let sem = DispatchSemaphore(value: 0)
        lock.lock(); nextId += 1; let id = nextId; pending[id] = (sem, nil); lock.unlock()
        try send(["jsonrpc": "2.0", "id": id, "method": method, "params": params])
        let timedOut = sem.wait(timeout: .now() + timeout) == .timedOut
        lock.lock(); let m = pending.removeValue(forKey: id)?.1; lock.unlock()
        if timedOut { throw HelperError("Chrome didn't answer in time") }
        guard let m else { throw HelperError("the Chrome connection closed") }
        if m["error"] != nil { throw HelperError("the Chrome connection refused a request") }
        return m["result"] as? [String: Any] ?? [:]
    }

    /// The one way a server tool is called: only allowed tools, and evaluate_script only with the fixed probe.
    private func tool(_ name: String, _ args: [String: Any], timeout: Double) throws -> (String, Bool) {
        guard Self.allowed.contains(name) else { throw HelperError("\(name) isn't allowed") }
        if name == "evaluate_script" {
            guard args["function"] as? String == Self.probeScript, Set(args.keys).isSubset(of: ["pageId", "function", "args"]) else {
                throw HelperError("only Tact's own field check may run in the page")
            }
        }
        let r = try rpc("tools/call", ["name": name, "arguments": args], timeout: timeout)
        let text = (r["content"] as? [[String: Any]] ?? []).compactMap { $0["text"] as? String }.joined(separator: "\n")
        return (text, r["isError"] as? Bool == true)
    }
}
