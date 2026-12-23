// Working on files directly (the "files" action), so the model doesn't have to click through Finder.
//
//   {"action":"files","op":"list","path":"~/Documents"}
//   {"action":"files","op":"find","name":"invoice","in":"~/Documents"}     by name; "text":"..." also inside files
//   {"action":"files","op":"read","path":"~/notes/todo.txt"}                text, PDF, Word, RTF
//   {"action":"files","op":"info","path":...}
//   {"action":"files","op":"write","path":...,"text":...}                   new file; "overwrite": true replaces one
//   {"action":"files","op":"mkdir","path":...}
//   {"action":"files","op":"move"|"copy","from":<path or list>,"to":<path> | "to_dir":<folder>}
//   {"action":"files","op":"trash","path":<path or list>}
//   {"action":"files","op":"open"|"reveal","path":...}     ("open" may name the app: "with": "Preview")
// "dry": true on write, mkdir, move, copy or trash runs every check and reports what would happen,
// and changes nothing. The app uses it to word its question to the user; tests use it to try the
// limits without anything at stake.
//
// The limits are enforced here, whatever the model or the app asks for:
//   * only inside the user's home folder (links are followed first, so a link can't lead outside)
//   * never in ~/Library, in a dot folder of the home folder (~/.ssh, ~/.antdrive ...) or on a dot file
//   * files whose name says they hold a secret (keys, passwords, wallets) are not read
//   * nothing is ever deleted: "trash" moves to the Trash, and replacing a file sends the old one to
//     the Trash first; move and copy never overwrite
//   * no commands are run (Spotlight's mdfind is the one program used, for searching), and nothing
//     that could run one is made or opened: "open" takes documents, pictures, sound, video and
//     folders only (no apps, scripts, installers, web pages or link files), and no file is written
//     or renamed to a name macOS would launch (.command, .webloc, .app ...)
//   * not in private mode
// The app asks the user before trash, before replacing a file and before large batches (stepRisk).

import AppKit
import Foundation
import PDFKit

enum Files {
    static let fm = FileManager.default
    static let home: String = fm.homeDirectoryForCurrentUser.resolvingSymlinksInPath().path
    static let readLimit = 24_000        // characters of a file handed to the model
    static let secretName = try! NSRegularExpression(pattern: #"(^\.|id_[rd]sa|id_ed25519|\.pem$|\.p12$|\.pfx$|\.keychain|\.kdbx$|wallet|passw|secret|credential|private[-_ ]?key|recovery[-_ ]?(code|key|phrase)|seed[-_ ]?phrase|2fa|\.env)"#, options: [.caseInsensitive])

    /// "open" hands these to their default app. Anything else (apps, scripts, installers, link files
    /// that open an address, web pages) is not opened: the user can, from Finder ("reveal").
    static let openable: Set<String> = ["txt", "text", "md", "markdown", "rtf", "rtfd", "pdf", "doc", "docx", "odt", "pages", "xls", "xlsx", "numbers", "csv", "tsv",
        "ppt", "pptx", "key", "json", "xml", "yaml", "yml", "log", "png", "jpg", "jpeg", "gif", "heic", "heif", "webp", "tiff", "tif", "bmp",
        "mp3", "m4a", "wav", "aiff", "flac", "mp4", "mov", "m4v", "epub", "ics", "vcf"]
    /// Names macOS would launch or follow when opened: never the name a file is written, moved or copied to.
    static let launchable: Set<String> = ["command", "app", "workflow", "action", "terminal", "tool", "pkg", "mpkg", "dmg", "webloc", "inetloc", "url", "fileloc",
        "scpt", "scptd", "applescript", "shortcut", "plist", "mobileconfig", "prefpane", "service", "osax", "jar", "sh", "zsh", "bash", "csh", "fish", "desktop", "lnk"]
    static let ownFolders = ["Desktop", "Documents", "Downloads", "Pictures", "Music", "Movies", "Applications", "Public"]
    static func isOwnFolder(_ u: URL) -> Bool { u.path == home || ownFolders.contains { u.path == home + "/" + $0 } }
    static func checkNewName(_ dst: URL, from src: URL? = nil) throws {
        let ext = dst.pathExtension.lowercased()
        if launchable.contains(ext), src?.pathExtension.lowercased() != ext { throw HelperError("files: I don't make files named .\(ext): macOS would run or follow one when it is opened") }
    }
    /// macOS keeps Desktop, Documents and Downloads behind a question of its own; say so plainly.
    static func plain(_ e: Error) -> Error {
        if e is HelperError { return e }
        let ns = e as NSError
        if ns.domain == NSCocoaErrorDomain, [257, 513].contains(ns.code) || ns.localizedDescription.contains("permission") || (ns.userInfo[NSUnderlyingErrorKey] as? NSError)?.code == 1 {
            return HelperError("files: macOS hasn't let Tact Helper into that folder yet. If macOS is asking on screen, the user has to answer it; it can also be allowed in System Settings, Privacy & Security, Files and Folders. Tell the user this, and stop.")
        }
        return HelperError("files: \(ns.localizedDescription)")
    }
    static func perform(_ a: [String: Any]) throws -> [String: Any] {
        do { return try run(a) } catch { throw plain(error) }
    }

    /// A path the model named -> a real location inside the home folder, or an error saying why not.
    static func resolve(_ raw: Any?, mustExist: Bool = true) throws -> URL {
        guard var p = (raw as? String)?.trimmingCharacters(in: .whitespacesAndNewlines), !p.isEmpty else { throw HelperError("files: a path is missing") }
        p = p.replacingOccurrences(of: "${HOME}", with: home).replacingOccurrences(of: "$HOME", with: home)
        if p == "~" { p = home } else if p.hasPrefix("~/") { p = home + p.dropFirst(1) }
        if !p.hasPrefix("/") { p = home + "/" + p }
        var url = URL(fileURLWithPath: p).standardizedFileURL
        // Follow links on the part that exists, so the check below is on where it really is.
        var tail: [String] = []
        var probe = url
        while !fm.fileExists(atPath: probe.path), probe.path != "/" { tail.insert(probe.lastPathComponent, at: 0); probe.deleteLastPathComponent() }
        url = tail.reduce(probe.resolvingSymlinksInPath()) { $0.appendingPathComponent($1) }
        let path = url.path
        guard path == home || path.hasPrefix(home + "/") else { throw HelperError("files: only the home folder is open to me, and \(p) is outside it") }
        let rel = path == home ? [] : String(path.dropFirst(home.count + 1)).split(separator: "/").map(String.init)
        if let first = rel.first, first == "Library" || first.hasPrefix(".") { throw HelperError("files: \(first) in the home folder is off limits") }
        if rel.contains(where: { $0.hasPrefix(".") }) { throw HelperError("files: hidden files and folders (names starting with a dot) are off limits") }
        if mustExist, !fm.fileExists(atPath: path) { throw HelperError("files: there is nothing at \(tilde(path))") }
        return url
    }
    static func tilde(_ path: String) -> String { path == home ? "~" : path.hasPrefix(home + "/") ? "~" + path.dropFirst(home.count) : path }
    static func isDir(_ u: URL) -> Bool { var d: ObjCBool = false; return fm.fileExists(atPath: u.path, isDirectory: &d) && d.boolValue }
    /// A name that says "keys or passwords", on the item or on any folder above it inside the home
    /// folder. Such files are not read, written, copied or moved (a copy under another name would be
    /// readable); they can be listed, revealed and, after the usual question, sent to the Trash.
    static func looksSecret(_ u: URL) -> Bool {
        let rel = u.path.hasPrefix(home + "/") ? String(u.path.dropFirst(home.count + 1)).split(separator: "/").map(String.init) : [u.lastPathComponent]
        if rel.contains(where: { n in secretName.firstMatch(in: n, range: NSRange(n.startIndex..., in: n)) != nil }) { return true }
        // ".key": a small plain file is a private key, a big one or a package is a Keynote presentation.
        if u.pathExtension.lowercased() == "key", fm.fileExists(atPath: u.path), !isDir(u) {
            let size = ((try? fm.attributesOfItem(atPath: u.path))?[.size] as? NSNumber)?.intValue ?? 0
            return size < 20_000
        }
        return false
    }
    static func describe(_ u: URL) -> [String: Any] {
        let a = try? fm.attributesOfItem(atPath: u.path)
        var d: [String: Any] = ["name": u.lastPathComponent, "kind": isDir(u) ? "folder" : "file"]
        if !isDir(u), let s = (a?[.size] as? NSNumber)?.intValue { d["size"] = s }
        if let m = a?[.modificationDate] as? Date { d["modified"] = ISO8601DateFormatter.string(from: m, timeZone: .current, formatOptions: [.withFullDate, .withTime, .withColonSeparatorInTime, .withSpaceBetweenDateAndTime]) }
        return d
    }
    static func list(_ any: Any?) throws -> [URL] {
        if let s = any as? String { return [try resolve(s)] }
        guard let arr = any as? [String], !arr.isEmpty, arr.count <= 200 else { throw HelperError("files: give one path or a list of up to 200") }
        return try arr.map { try resolve($0) }
    }

    static func run(_ a: [String: Any]) throws -> [String: Any] {
        if Privacy.isOn { throw HelperError("files: file access is off in private mode") }
        let op = (a["op"] as? String ?? "").lowercased()
        let dry = (a["dry"] as? Bool) == true
        switch op {
        case "list":
            let dir = try resolve(a["path"] ?? "~")
            guard isDir(dir) else { throw HelperError("files: \(tilde(dir.path)) is a file, not a folder") }
            let all = try fm.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles])
                .filter { !(dir.path == home && $0.lastPathComponent == "Library") }
                .sorted { $0.lastPathComponent.localizedStandardCompare($1.lastPathComponent) == .orderedAscending }
            return ["path": tilde(dir.path), "count": all.count, "items": all.prefix(300).map(describe), "more": max(0, all.count - 300)]
        case "info":
            let u = try resolve(a["path"])
            var d = describe(u); d["path"] = tilde(u.path)
            if isDir(u) { d["items"] = (try? fm.contentsOfDirectory(at: u, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles]).count) ?? 0 }
            return d
        case "find":
            let dir = try resolve(a["in"] ?? a["path"] ?? "~")
            let name = (a["name"] as? String ?? "").trimmingCharacters(in: .whitespaces), text = (a["text"] as? String ?? "").trimmingCharacters(in: .whitespaces)
            guard !name.isEmpty || !text.isEmpty else { throw HelperError("files: find needs a name or some text to look for") }
            var hits = spotlight(dir: dir, name: name, text: text)
            if hits.isEmpty, !name.isEmpty { hits = walk(dir: dir, name: name) } // Spotlight off or not caught up: look ourselves, by name
            let ok = hits.compactMap { try? resolve($0.path) }.filter { !looksSecret($0) }
            return ["in": tilde(dir.path), "count": ok.count, "items": ok.prefix(60).map { u -> [String: Any] in var d = describe(u); d["path"] = tilde(u.path); return d }, "more": max(0, ok.count - 60)]
        case "read":
            let u = try resolve(a["path"])
            guard !isDir(u) else { throw HelperError("files: \(tilde(u.path)) is a folder; list it instead") }
            guard !looksSecret(u) else { throw HelperError("files: \(u.lastPathComponent) looks like it holds a key or a password, so I don't read it") }
            let size = ((try? fm.attributesOfItem(atPath: u.path))?[.size] as? NSNumber)?.intValue ?? 0
            guard size <= 30_000_000 else { throw HelperError("files: \(u.lastPathComponent) is too large to read (\(size / 1_000_000) MB)") }
            let text = try readText(u)
            return ["path": tilde(u.path), "chars": text.count, "text": String(text.prefix(readLimit)), "cut": text.count > readLimit]
        case "write":
            let u = try resolve(a["path"], mustExist: false)
            guard let text = a["text"] as? String else { throw HelperError("files: write needs text") }
            guard text.utf8.count <= 400_000 else { throw HelperError("files: that is too much text for one file") }
            guard !looksSecret(u) else { throw HelperError("files: I don't write files named like keys or passwords") }
            try checkNewName(u)
            let exists = fm.fileExists(atPath: u.path)
            if exists {
                guard (a["overwrite"] as? Bool) == true else { throw HelperError("files: \(tilde(u.path)) already exists. Pick another name, or use \"overwrite\": true (the user is asked first)") }
                guard !isDir(u) else { throw HelperError("files: \(tilde(u.path)) is a folder") }
            }
            if dry { return ["dry": true, "would": exists ? "replace" : "write", "path": tilde(u.path), "chars": text.count] }
            if exists { try fm.trashItem(at: u, resultingItemURL: nil) } // the old version stays recoverable
            try fm.createDirectory(at: u.deletingLastPathComponent(), withIntermediateDirectories: true)
            try text.write(to: u, atomically: true, encoding: .utf8)
            return ["written": tilde(u.path), "chars": text.count]
        case "mkdir":
            let u = try resolve(a["path"], mustExist: false)
            if fm.fileExists(atPath: u.path) { guard isDir(u) else { throw HelperError("files: a file is already at \(tilde(u.path))") }; return ["folder": tilde(u.path), "existed": true] }
            if dry { return ["dry": true, "would": "mkdir", "path": tilde(u.path)] }
            try fm.createDirectory(at: u, withIntermediateDirectories: true)
            return ["folder": tilde(u.path)]
        case "move", "copy":
            let from = try list(a["from"] ?? a["path"])
            var done: [[String: String]] = []
            let toDir = try (a["to_dir"] as? String).map { try resolve($0, mustExist: false) }
            if let toDir, fm.fileExists(atPath: toDir.path), !isDir(toDir) { throw HelperError("files: \(tilde(toDir.path)) is a file, not a folder") }
            guard toDir != nil || from.count == 1 else { throw HelperError("files: several items need \"to_dir\", the folder to put them in") }
            // Every item is checked before the first one moves, so a refusal never leaves the job half done.
            var pairs: [(URL, URL)] = []
            for src in from {
                var dst = try toDir.map { $0.appendingPathComponent(src.lastPathComponent) } ?? resolve(a["to"], mustExist: false)
                if toDir == nil, isDir(dst), !isDir(src) || dst.lastPathComponent != src.lastPathComponent { dst = dst.appendingPathComponent(src.lastPathComponent) } // "to" names a folder: put it inside
                _ = try resolve(dst.path, mustExist: false)
                try checkNewName(dst, from: src)
                if looksSecret(src) || looksSecret(dst) { throw HelperError("files: \(src.lastPathComponent) looks like it holds keys or passwords (by its name or its folder's), so I don't \(op) it") }
                if op == "move", isOwnFolder(src) { throw HelperError("files: \(tilde(src.path)) is one of the home folder's own folders; I don't move those") }
                guard !fm.fileExists(atPath: dst.path), !pairs.contains(where: { $0.1.path == dst.path }) else { throw HelperError("files: \(tilde(dst.path)) already exists; nothing is ever overwritten by a \(op)") }
                guard !dst.path.hasPrefix(src.path + "/") else { throw HelperError("files: a folder can't go inside itself") }
                pairs.append((src, dst))
            }
            if dry {
                return ["dry": true, "would": op, "folders": pairs.filter { isDir($0.0) }.count,
                        "items": pairs.map { ["from": tilde($0.0.path), "to": tilde($0.1.path), "kind": isDir($0.0) ? "folder" : "file"] }]
            }
            for (src, dst) in pairs {
                try fm.createDirectory(at: dst.deletingLastPathComponent(), withIntermediateDirectories: true)
                if op == "move" { try fm.moveItem(at: src, to: dst) } else { try fm.copyItem(at: src, to: dst) }
                done.append(["from": tilde(src.path), "to": tilde(dst.path)])
            }
            return [op == "move" ? "moved" : "copied": done]
        case "trash":
            let items = try list(a["path"] ?? a["from"])
            var done: [String] = []
            for u in items {
                guard !isOwnFolder(u) else {
                    throw HelperError("files: \(tilde(u.path)) is one of the home folder's own folders; I don't trash those")
                }
            }
            if dry {
                return ["dry": true, "would": "trash", "folders": items.filter(isDir).count,
                        "items": items.map { ["path": tilde($0.path), "kind": isDir($0) ? "folder" : "file"] }]
            }
            for u in items {
                try fm.trashItem(at: u, resultingItemURL: nil)
                done.append(tilde(u.path))
            }
            return ["trashed": done]
        case "open", "reveal":
            let u = try resolve(a["path"])
            if op == "open" {
                let ext = u.pathExtension.lowercased()
                var bundle = false
                DispatchQueue.main.sync { bundle = NSWorkspace.shared.isFilePackage(atPath: u.path) }
                let folder = isDir(u) && !bundle
                guard folder || (openable.contains(ext) && !isExecutableFile(u)) else {
                    throw HelperError("files: I only open documents, pictures, sound, video and folders, not \(ext.isEmpty ? "this kind of file" : "." + ext + " files") (they can run things). Use \"reveal\" to show it in Finder for the user to open")
                }
            }
            // "with": a named app instead of the default one ("open the report with Preview"), under open_app's
            // rules: never an always-hidden app, never one private mode leaves out, only an installed app.
            if op == "open", let w = (a["with"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines), !w.isEmpty {
                if Privacy.hiddenApp(named: w) { throw HelperError("files: " + Privacy.hiddenRefusal) }
                guard let app = Apps.resolve(w) else { throw HelperError("files: no app called \"\(w)\" is installed") }
                if Privacy.isAlwaysHidden(app.bundleID) || !Privacy.allows(app.bundleID) { throw HelperError("files: \(app.name) is private: not shared with Tact") }
                // The app picks what a file does: never a terminal or a script runner, never a file marked as a
                // program (whatever its name), and only an app that names this file type itself in its Info.plist.
                if AppIndex.runsThings(app.bundleID) { throw HelperError("files: \(app.name) runs what it opens; I don't open files with it") }
                if !isDir(u), let p = (try? fm.attributesOfItem(atPath: u.path))?[.posixPermissions] as? NSNumber, p.intValue & 0o111 != 0 {
                    throw HelperError("files: \(tilde(u.path)) is marked as a program; I open it only with its default app (\"open\" without \"with\")")
                }
                if !AppIndex.declares(app.url, fileExtension: u.pathExtension) {
                    throw HelperError("files: \(app.name) doesn't list .\(u.pathExtension.lowercased()) files among those it opens")
                }
                if dry { return ["dry": true, "would": "open", "path": tilde(u.path), "with": app.name] } // (every check, nothing opened)
                let done = DispatchSemaphore(value: 0)
                var failure: Error? = nil
                NSWorkspace.shared.open([u], withApplicationAt: app.url, configuration: NSWorkspace.OpenConfiguration()) { _, e in failure = e; done.signal() }
                guard done.wait(timeout: .now() + 10) == .success, failure == nil else { throw HelperError("files: couldn't open \(tilde(u.path)) with \(app.name)") }
                return ["opened": tilde(u.path), "with": app.name]
            }
            var ok = false
            DispatchQueue.main.sync { if op == "reveal" { NSWorkspace.shared.activateFileViewerSelecting([u]); ok = true } else { ok = NSWorkspace.shared.open(u) } }
            guard ok else { throw HelperError("files: couldn't open \(tilde(u.path))") }
            return [op == "reveal" ? "revealed" : "opened": tilde(u.path)]
        default:
            throw HelperError("files: unknown op \"\(op)\". Use list, find, read, info, write, mkdir, move, copy, trash, open or reveal")
        }
    }

    /// A plain file marked as a program (documents inside packages such as .pages are folders, not this).
    static func isExecutableFile(_ u: URL) -> Bool {
        guard !isDir(u), let p = (try? fm.attributesOfItem(atPath: u.path))?[.posixPermissions] as? NSNumber else { return false }
        return p.intValue & 0o111 != 0 && !["png", "jpg", "jpeg", "pdf", "txt", "md", "doc", "docx", "xls", "xlsx", "mp3", "mp4", "mov", "csv"].contains(u.pathExtension.lowercased())
    }

    // MARK: reading and searching

    static func readText(_ u: URL) throws -> String {
        let ext = u.pathExtension.lowercased()
        if ext == "pdf" {
            guard let doc = PDFDocument(url: u) else { throw HelperError("files: couldn't open that PDF") }
            var out = ""
            for i in 0..<min(doc.pageCount, 40) { out += (doc.page(at: i)?.string ?? "") + "\n"; if out.count > readLimit { break } }
            guard !out.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { throw HelperError("files: that PDF has no text in it (it may be scanned pictures)") }
            return out
        }
        if ["rtf", "rtfd", "doc", "docx", "odt", "webarchive"].contains(ext) {
            var out: String?
            DispatchQueue.main.sync { out = (try? NSAttributedString(url: u, options: [:], documentAttributes: nil))?.string }
            guard let out else { throw HelperError("files: couldn't read that document") }
            return out
        }
        guard let data = fm.contents(atPath: u.path) else { throw HelperError("files: couldn't read \(u.lastPathComponent)") }
        let head = data.prefix(readLimit * 4)
        guard !head.prefix(4000).contains(0) else { throw HelperError("files: \(u.lastPathComponent) isn't a text file I can read (\(ext.isEmpty ? "no extension" : ext))") }
        if let s = String(data: head, encoding: .utf8) { return s }
        // A cut in the middle of a character at the end: drop up to three bytes.
        for drop in 1...3 { if let s = String(data: head.dropLast(drop), encoding: .utf8) { return s } }
        if let s = String(data: head, encoding: .isoLatin1) { return s }
        throw HelperError("files: \(u.lastPathComponent) isn't a text file I can read")
    }

    /// Spotlight, limited to one folder: by name, and by words inside when `text` is given.
    static func spotlight(dir: URL, name: String, text: String) -> [URL] {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/mdfind")
        var args = ["-onlyin", dir.path]
        if !text.isEmpty {
            let esc = { (s: String) in s.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"") }
            args.append(name.isEmpty ? "kMDItemTextContent == \"*\(esc(text))*\"cd" : "kMDItemTextContent == \"*\(esc(text))*\"cd && kMDItemFSName == \"*\(esc(name))*\"cd")
        } else { args += ["-name", name] }
        p.arguments = args
        let out = Pipe(); p.standardOutput = out; p.standardError = Pipe()
        guard (try? p.run()) != nil else { return [] }
        let killer = DispatchWorkItem { if p.isRunning { p.terminate() } }
        DispatchQueue.global().asyncAfter(deadline: .now() + 5, execute: killer)
        let data = out.fileHandleForReading.readDataToEndOfFile()
        p.waitUntilExit(); killer.cancel()
        return String(decoding: data, as: UTF8.self).split(separator: "\n").prefix(400).map { URL(fileURLWithPath: String($0)) }
    }

    /// Looking through a folder ourselves, by name: a few levels deep, a few thousand entries, 3 seconds.
    static func walk(dir: URL, name: String) -> [URL] {
        let needle = name.lowercased(), t0 = Date()
        var out: [URL] = [], seen = 0
        guard let en = fm.enumerator(at: dir, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles, .skipsPackageDescendants]) else { return [] }
        for case let u as URL in en {
            seen += 1
            if seen > 30_000 || Date().timeIntervalSince(t0) > 3 || out.count >= 120 { break }
            if en.level > 6 { en.skipDescendants(); continue }
            if dir.path == home, en.level == 1, u.lastPathComponent == "Library" { en.skipDescendants(); continue }
            if u.lastPathComponent.lowercased().contains(needle) { out.append(u) }
        }
        return out
    }
}
