// Finding apps by spoken name, and waiting until an opened app is really in front.

import AppKit
import Foundation

enum Apps {
    /// Tact's own windows, whichever way it runs: the Claude app and its installed artifact apps
    /// (com.anthropic.claudefordesktop.artifact-app.<hash>), or Tact.app (dev.antdrive.tact, or
    /// dev.antdrive.tact.<profile> for a second install).
    /// Never a target, never in a screenshot.
    static func isClaude(_ bundleID: String?) -> Bool {
        guard let b = bundleID else { return false }
        return b == "com.anthropic.claude" || b.hasPrefix("com.anthropic.claudefordesktop") || b == "dev.antdrive.tact" || b.hasPrefix("dev.antdrive.tact.")
    }

    /// The app the user is working in. When Antdrive's own panel has focus (the user just typed a
    /// task into it), that is the app owning the topmost normal window that is not Claude's or ours.
    static func userFront() -> NSRunningApplication? {
        let front = NSWorkspace.shared.frontmostApplication
        guard let f = front, isClaude(f.bundleIdentifier) || f.processIdentifier == getpid() else { return front }
        let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] ?? []
        for w in list where (w[kCGWindowLayer as String] as? Int) == 0 {
            guard let pid = w[kCGWindowOwnerPID as String] as? pid_t, pid != getpid(),
                  let app = NSRunningApplication(processIdentifier: pid), !isClaude(app.bundleIdentifier),
                  app.activationPolicy == .regular else { continue }
            if let b = w[kCGWindowBounds as String] as? [String: Double], (b["Width"] ?? 0) < 50 || (b["Height"] ?? 0) < 50 { continue }
            return app
        }
        // No other window on screen (all minimised or closed): the desktop, which is Finder's, never
        // Tact's own panel. (On 18 Dec a plan read Tact's own window this way and unticked its voice.)
        return NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.finder").first ?? front
    }

    /// Keys and typing go to the focused app: when that is Antdrive's panel, give focus back to
    /// the user's app first so the words don't land in Antdrive's own text field.
    static let refocus = ProcessInfo.processInfo.environment["ANTDRIVE_NO_REFOCUS"] == nil // off for test drivers
    static func refocusUserApp() {
        guard refocus, Hands.targetPid == nil, let f = NSWorkspace.shared.frontmostApplication, isClaude(f.bundleIdentifier),
              let u = userFront(), u.processIdentifier != f.processIdentifier else { return }
        u.activate(options: [.activateAllWindows])
        for _ in 0..<20 { // up to 0.4 s
            if NSWorkspace.shared.frontmostApplication?.processIdentifier == u.processIdentifier { break }
            usleep(20_000)
        }
        usleep(60_000)
    }

    struct App { let name: String; let url: URL; let bundleID: String? }

    static let folders = ["/Applications", "/Applications/Utilities", "/System/Applications",
                          "/System/Applications/Utilities", NSHomeDirectory() + "/Applications"]

    static func displayName(_ b: Bundle?) -> String? {
        guard let b else { return nil }
        return (b.localizedInfoDictionary?["CFBundleDisplayName"] ?? b.infoDictionary?["CFBundleDisplayName"]
                ?? b.infoDictionary?["CFBundleName"]) as? String
            ?? b.bundleURL.deletingPathExtension().lastPathComponent
    }

    private static func installed() -> [App] {
        var out: [App] = []
        for f in folders {
            guard let items = try? FileManager.default.contentsOfDirectory(atPath: f) else { continue }
            for i in items where i.hasSuffix(".app") {
                let url = URL(fileURLWithPath: f).appendingPathComponent(i)
                let b = Bundle(url: url)
                out.append(App(name: (i as NSString).deletingPathExtension, url: url, bundleID: b?.bundleIdentifier))
                if let d = displayName(b), d.caseInsensitiveCompare((i as NSString).deletingPathExtension) != .orderedSame {
                    out.append(App(name: d, url: url, bundleID: b?.bundleIdentifier))
                }
            }
        }
        return out
    }

    /// Exact name first (case-insensitive), then names containing every word asked for
    /// ("chrome" -> Google Chrome, "word" -> Microsoft Word), shortest name first.
    static func resolve(_ asked: String) -> App? {
        let q = asked.trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: ".app", with: "", options: .caseInsensitive).lowercased()
        guard !q.isEmpty else { return nil }
        let apps = installed()
        if let exact = apps.first(where: { $0.name.lowercased() == q }) { return exact }
        // "Chrome browser", "the Notes app": the generic words aren't part of the name.
        let generic: Set<String> = ["the", "app", "application", "browser", "web"]
        let words = q.split(whereSeparator: { !$0.isLetter && !$0.isNumber }).map(String.init).filter { !generic.contains($0) }
        guard !words.isEmpty else { return nil }
        func nameWords(_ n: String) -> [String] { n.lowercased().split(whereSeparator: { !$0.isLetter && !$0.isNumber }).map(String.init) }
        // Whole words first, then word prefixes ("calc" -> Calculator). Never inside a word:
        // "word" must not open Passwords.
        let byWord = apps.filter { a in let w = nameWords(a.name); return words.allSatisfy { w.contains($0) } }
        let pool = byWord.isEmpty
            ? apps.filter { a in let w = nameWords(a.name); return words.allSatisfy { q in q.count >= 3 && w.contains { $0.hasPrefix(q) } } }
            : byWord
        return pool.min { $0.name.count != $1.name.count ? $0.name.count < $1.name.count : $0.name < $1.name }
    }

    /// Waits (max 1.5 s) until the target is the frontmost app and one of its windows is on screen,
    /// which outlasts a Space switch to a full-screen app; then lets the screen settle.
    static func waitFront(bundleID: String?, name: String, state: HelperState) -> [String: Any] {
        let t0 = Date()
        func isTarget(_ a: NSRunningApplication?) -> Bool {
            guard let a else { return false }
            if let bundleID { return a.bundleIdentifier == bundleID }
            return a.localizedName?.caseInsensitiveCompare(name) == .orderedSame
        }
        var front = NSWorkspace.shared.frontmostApplication
        var ok = false
        var nudges = 0
        while Date().timeIntervalSince(t0) < 1.5 && !state.abort {
            front = NSWorkspace.shared.frontmostApplication
            // `open -a` sometimes launches without activating (an app whose window sits on another
            // Space or display): activate it directly, at 0.25 s and again at 0.7 s.
            let elapsed = Date().timeIntervalSince(t0)
            let due = nudges == 0 ? 0.25 : 0.7
            if !isTarget(front) && nudges < 2 && elapsed > due, let bundleID,
               let running = NSRunningApplication.runningApplications(withBundleIdentifier: bundleID).first {
                running.activate(options: [.activateAllWindows])
                nudges += 1
            }
            if isTarget(front), let pid = front?.processIdentifier, hasOnscreenWindow(pid) { ok = true; break }
            usleep(25_000)
        }
        let frontMs = Int(Date().timeIntervalSince(t0) * 1000)
        let window = ok
        ok = ok || isTarget(front) // in front but with no window open (e.g. Finder, Calculator closed)
        if window {
            // A Space switch keeps animating after the window counts as on screen.
            usleep(120_000)
            if Capture.shared.isRunning { _ = Capture.shared.waitSettled(timeoutMs: 700) { state.abort } }
        }
        return ["front": nz(front?.localizedName), "front_ok": ok, "nudged": nudges, "front_window": window, "front_ms": frontMs]
    }

    private static func hasOnscreenWindow(_ pid: pid_t) -> Bool {
        guard let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID)
                as? [[String: Any]] else { return false }
        return list.contains {
            ($0[kCGWindowOwnerPID as String] as? pid_t) == pid && ($0[kCGWindowLayer as String] as? Int) == 0
        }
    }
}
