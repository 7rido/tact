// What is installed and running on this Mac, read ahead of time so Tact knows its apps before it
// is asked: every app's name, bundle id, version, categories, the documents and links it opens and
// whether it can be scripted. Only Info.plist files are read: no app is ever launched or asked.
//
//   apps_index {}      -> {apps: [{name, names?, bundle_id, version, path, categories, types, owns,
//                          schemes, scriptable}], ms, cached, count}
//   apps_running {}    -> {apps: [{name, bundle_id, pid, version, front}]}   (regular apps only; never
//                          Tact or Claude, an always-hidden app or one private mode leaves out)
//
// The index is kept in memory: the whole list while no app folder has changed (folder mtimes), and
// each app's entry while its Info.plist is unchanged, so a second call costs a few stats.
// Password managers and the system's sign-in prompts (Privacy.alwaysHidden) are left out.

import AppKit
import Foundation
import UniformTypeIdentifiers
#if canImport(FoundationModels)
import FoundationModels
#endif

enum AppIndex {
    private static let lock = NSLock()
    private static var folderStamp: [String: Double] = [:]
    private static var whole: [[String: Any]]? = nil
    private static var perApp: [String: (stamp: Double, entry: [String: Any]?)] = [:]
    static let maxTypes = 60, maxOwns = 30, maxSchemes = 10
    /// Document types that stand for "anything": an app declaring them says nothing about a file type.
    static let wildcard: Set<String> = ["*", "****", "public.data", "public.item", "public.content", "public.folder", "public.directory",
                                        "public.composite-content", "public.file-url", "public.url", "com.apple.package"]

    static var folders: [String] {
        ["/Applications", "/Applications/Utilities", "/System/Applications", "/System/Applications/Utilities", NSHomeDirectory() + "/Applications"]
    }

    static func mtime(_ p: String) -> Double {
        var st = stat()
        return stat(p, &st) == 0 ? Double(st.st_mtimespec.tv_sec) + Double(st.st_mtimespec.tv_nsec) / 1e9 : -1
    }

    /// Every .app in the folders, plus those one folder down in /Applications and ~/Applications
    /// ("/Applications/Example Suite/Example.app"). Returns the app paths and the folders looked in.
    private static func appPaths() -> (apps: [String], dirs: [String]) {
        let fm = FileManager.default
        var apps: [String] = [], dirs: [String] = [], seen = Set<String>()
        for f in folders {
            guard let items = try? fm.contentsOfDirectory(atPath: f) else { continue }
            dirs.append(f)
            for i in items.sorted() {
                let p = f + "/" + i
                if i.hasSuffix(".app") { if seen.insert(p).inserted { apps.append(p) }; continue }
                // One level down, only in the user-installed folders (System folders hold Utilities, listed above).
                guard f == "/Applications" || f == NSHomeDirectory() + "/Applications", !i.hasPrefix("."), i != "Utilities" else { continue }
                var isDir: ObjCBool = false
                guard fm.fileExists(atPath: p, isDirectory: &isDir), isDir.boolValue,
                      let sub = try? fm.contentsOfDirectory(atPath: p) else { continue }
                if sub.contains(where: { $0.hasSuffix(".app") }) { dirs.append(p) }
                for s in sub.sorted() where s.hasSuffix(".app") { let q = p + "/" + s; if seen.insert(q).inserted { apps.append(q) } }
            }
        }
        return (apps, dirs)
    }

    /// The Info.plist of an app: a Mac app's Contents/Info.plist, or an iPhone/iPad app's wrapped one.
    private static func plistPath(_ app: String) -> String? {
        let fm = FileManager.default
        let mac = app + "/Contents/Info.plist"
        if fm.fileExists(atPath: mac) { return mac }
        let wrapped = app + "/WrappedBundle/Info.plist"
        if fm.fileExists(atPath: wrapped) { return wrapped }
        return nil
    }

    private static func entry(_ app: String, _ plist: String) -> [String: Any]? {
        guard let d = NSDictionary(contentsOfFile: plist) as? [String: Any] else { return nil }
        let bundleID = d["CFBundleIdentifier"] as? String ?? ""
        if Privacy.isAlwaysHidden(bundleID) { return nil }
        let file = ((app as NSString).lastPathComponent as NSString).deletingPathExtension
        var names: [String] = []
        for k in ["CFBundleDisplayName", "CFBundleName"] {
            if let n = d[k] as? String, !n.isEmpty, n.caseInsensitiveCompare(file) != .orderedSame, !names.contains(n) { names.append(n) }
        }
        var types: [String] = [], owns: [String] = []
        for t in d["CFBundleDocumentTypes"] as? [[String: Any]] ?? [] {
            let rank = (t["LSHandlerRank"] as? String ?? "").lowercased()
            if rank == "none" { continue } // declared, but this app doesn't open them
            let exts = (t["CFBundleTypeExtensions"] as? [String] ?? []).map { $0.lowercased() }
            let utis = (t["LSItemContentTypes"] as? [String] ?? []).map { $0.lowercased() }
            for x in exts + utis where !x.isEmpty && !wildcard.contains(x) && x.count <= 80 {
                if !types.contains(x), types.count < maxTypes { types.append(x) }
                if rank == "owner" || rank == "default", !owns.contains(x), owns.count < maxOwns { owns.append(x) }
            }
        }
        var schemes: [String] = []
        for u in d["CFBundleURLTypes"] as? [[String: Any]] ?? [] {
            for s in u["CFBundleURLSchemes"] as? [String] ?? [] where !s.isEmpty && s.count <= 40 && !schemes.contains(s.lowercased()) && schemes.count < maxSchemes {
                schemes.append(s.lowercased())
            }
        }
        var cats: [String] = []
        if let c = d["LSApplicationCategoryType"] as? String, !c.isEmpty {
            cats.append(c.replacingOccurrences(of: "public.app-category.", with: ""))
        }
        let scriptable = (d["NSAppleScriptEnabled"] as? Bool) == true || (d["NSAppleScriptEnabled"] as? String)?.lowercased() == "yes"
            || d["OSAScriptingDefinition"] != nil
        var out: [String: Any] = ["name": file, "bundle_id": bundleID, "path": app,
            "version": (d["CFBundleShortVersionString"] as? String) ?? (d["CFBundleVersion"] as? String) ?? "",
            "categories": cats, "types": types, "owns": owns, "schemes": schemes, "scriptable": scriptable]
        if !names.isEmpty { out["names"] = names }
        return out
    }

    /// The index, from memory when nothing changed. `force` reads every Info.plist again.
    static func list(force: Bool = false) -> [String: Any] {
        let t0 = Date()
        lock.lock(); defer { lock.unlock() }
        var stamp: [String: Double] = [:]
        for f in folders { stamp[f] = mtime(f) }
        // (one folder down: the stamps of the folders listed last time count too)
        for k in folderStamp.keys where stamp[k] == nil { stamp[k] = mtime(k) }
        if !force, let whole, stamp == folderStamp {
            return ["apps": whole, "count": whole.count, "cached": true, "ms": Int(Date().timeIntervalSince(t0) * 1000)]
        }
        if force { perApp = [:] }
        let (paths, dirs) = appPaths()
        var apps: [[String: Any]] = [], keep: [String: (stamp: Double, entry: [String: Any]?)] = [:]
        for p in paths {
            guard let pl = plistPath(p) else { continue }
            let m = mtime(pl)
            let e: [String: Any]?
            if let c = perApp[p], c.stamp == m { e = c.entry } else { e = entry(p, pl) }
            keep[p] = (m, e)
            if let e { apps.append(e) }
        }
        perApp = keep
        var fresh: [String: Double] = [:]
        for d in dirs { fresh[d] = mtime(d) }
        for f in folders where fresh[f] == nil { fresh[f] = mtime(f) } // (a folder that isn't there: -1, so one made later counts)
        folderStamp = fresh
        whole = apps
        return ["apps": apps, "count": apps.count, "cached": false, "ms": Int(Date().timeIntervalSince(t0) * 1000)]
    }

    /// Terminals, script runners and installers: apps that run what they are handed.
    static let runners: Set<String> = ["com.apple.terminal", "com.googlecode.iterm2", "dev.warp.warp-stable", "net.kovidgoyal.kitty", "org.alacritty",
        "com.github.wez.wezterm", "co.zeit.hyper", "com.mitchellh.ghostty", "com.apple.scripteditor2", "com.apple.automator", "com.apple.shortcuts",
        "org.python.pythonlauncher", "com.apple.installer", "com.apple.archiveutility", "com.apple.dt.xcode", "com.apple.systemevents"]
    static func runsThings(_ bundleID: String?) -> Bool { runners.contains((bundleID ?? "").lowercased()) }

    /// Whether an app names this file type itself among the documents it opens (its extension, or the
    /// type's own identifier): never by a wildcard or a whole kind such as "any text".
    static func declares(_ appURL: URL, fileExtension ext: String) -> Bool {
        let x = ext.lowercased()
        guard !x.isEmpty, let pl = plistPath(appURL.path), let d = NSDictionary(contentsOfFile: pl) as? [String: Any] else { return false }
        let uti = UTType(filenameExtension: x)?.identifier.lowercased()
        for t in d["CFBundleDocumentTypes"] as? [[String: Any]] ?? [] {
            if (t["LSHandlerRank"] as? String)?.lowercased() == "none" { continue }
            if (t["CFBundleTypeExtensions"] as? [String] ?? []).contains(where: { $0.lowercased() == x }) { return true }
            if let uti, (t["LSItemContentTypes"] as? [String] ?? []).contains(where: { $0.lowercased() == uti }) { return true }
        }
        return false
    }

    /// The regular apps running now, for learning their menus ahead of time. Never Tact or Claude, an
    /// always-hidden app, or an app private mode leaves out.
    static func running() -> [String: Any] {
        let front = NSWorkspace.shared.frontmostApplication?.processIdentifier
        var out: [[String: Any]] = []
        for a in NSWorkspace.shared.runningApplications where a.activationPolicy == .regular && !a.isTerminated {
            let b = a.bundleIdentifier
            if a.processIdentifier == getpid() || Apps.isClaude(b) || !Privacy.allows(b) { continue }
            var version = ""
            if let url = a.bundleURL, let pl = plistPath(url.path), let d = NSDictionary(contentsOfFile: pl) as? [String: Any] {
                version = [d["CFBundleShortVersionString"], d["CFBundleVersion"]].compactMap { $0 as? String }.joined(separator: " ")
            }
            out.append(["name": a.localizedName ?? "", "bundle_id": b ?? "", "pid": Int(a.processIdentifier), "version": version,
                        "front": a.processIdentifier == front])
        }
        return ["apps": out]
    }
}

/// Whether Apple's on-device model (macOS 26's FoundationModels) can answer on this Mac now. Only
/// reported, in hello; nothing uses it yet.
enum OnDeviceModel {
    static let available: Bool = {
        #if canImport(FoundationModels)
        if #available(macOS 26.0, *) {
            if case .available = SystemLanguageModel.default.availability { return true }
        }
        #endif
        return false
    }()
}
