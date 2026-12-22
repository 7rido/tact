// Opening "Tact Helper" by hand (a double-click in Finder) sets this Mac up for the Tact app, says
// what comes next, and quits. Nothing else is needed to install it: no Terminal, no script.
//
// What it sets up, all inside ~/.antdrive:
//   bin/antdrive-helper   a link to this app's program; the Tact app (a Claude artifact) starts the
//                         helper through it, so the app never needs to know where the helper lives
//   planner/              the planner's notes that ship inside this app; a file that is already
//                         there is left alone (the person may have edited it)
//
// The Tact app starts the helper with a pipe on stdin and talks JSON lines; Finder starts it with
// /dev/null there. That difference is how the two are told apart. A terminal (tty) or a file on
// stdin behaves as before.

import AppKit
import Foundation

enum Setup {
    static func runIfOpenedByHand() {
        var st = stat()
        guard fstat(0, &st) == 0, (st.st_mode & S_IFMT) == S_IFCHR, isatty(0) == 0 else { return }
        let env = ProcessInfo.processInfo.environment
        let quiet = env["ANTDRIVE_SETUP_QUIET"] == "1"          // tests: do the work, print the outcome, show nothing
        let root = env["ANTDRIVE_SETUP_ROOT"].map { URL(fileURLWithPath: $0) } ?? Root.dir
        let (ok, title, text) = install(root: root)
        if quiet { print("{\"setup\": \(ok), \"title\": \"\(title)\"}"); exit(ok ? 0 : 1) }
        let app = NSApplication.shared
        app.setActivationPolicy(.accessory)
        app.activate(ignoringOtherApps: true)
        let alert = NSAlert()
        alert.alertStyle = ok ? .informational : .warning
        alert.messageText = title
        alert.informativeText = text
        alert.addButton(withTitle: "OK")
        alert.runModal()
        exit(ok ? 0 : 1)
    }

    static func install(root: URL) -> (Bool, String, String) {
        let fm = FileManager.default
        guard let exe = Bundle.main.executablePath else { return (false, "Tact Helper couldn't find itself", "Move Tact Helper to your Applications folder and open it again.") }
        let bundle = Bundle.main.bundlePath
        // Opened straight from the disk image or the Downloads folder, macOS runs a temporary copy:
        // a link to that would stop working. It has to sit in a folder of the person's first.
        if exe.contains("/AppTranslocation/") || bundle.hasPrefix("/Volumes/") || bundle.contains("/Downloads/") {
            return (false, "Move Tact Helper to Applications first", "Drag Tact Helper into your Applications folder, then open it from there. Opened from the disk image or from Downloads, it can't set itself up.")
        }
        do {
            let bin = root.appendingPathComponent("bin")
            try fm.createDirectory(at: bin, withIntermediateDirectories: true)
            let link = bin.appendingPathComponent("antdrive-helper").path
            if let dest = try? fm.destinationOfSymbolicLink(atPath: link) {
                if dest != exe { try fm.removeItem(atPath: link); try fm.createSymbolicLink(atPath: link, withDestinationPath: exe) }
            } else if fm.fileExists(atPath: link) {
                return (false, "Something else is in the way", "There is already a file at \(link) that isn't a link. Move it away and open Tact Helper again.")
            } else {
                try fm.createSymbolicLink(atPath: link, withDestinationPath: exe)
            }
            // The planner's notes: copied where missing, never over a file that is there.
            if let src = Bundle.main.resourceURL?.appendingPathComponent("planner"), fm.fileExists(atPath: src.path),
               let en = fm.enumerator(at: src, includingPropertiesForKeys: [.isDirectoryKey]) {
                let dst = root.appendingPathComponent("planner")
                try fm.createDirectory(at: dst, withIntermediateDirectories: true)
                for case let u as URL in en {
                    let rel = String(u.path.dropFirst(src.path.count + 1))
                    let to = dst.appendingPathComponent(rel)
                    if (try? u.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true { try fm.createDirectory(at: to, withIntermediateDirectories: true) }
                    else if !fm.fileExists(atPath: to.path) { try fm.copyItem(at: u, to: to) }
                }
            }
        } catch {
            return (false, "Tact Helper couldn't finish setting up", error.localizedDescription)
        }
        return (true, "Tact Helper is set up on this Mac",
                "Next, open Tact in the Claude app.\n\nThe first time, macOS asks whether Tact Helper may use Accessibility, Screen Recording, Input Monitoring and the Microphone. Tact needs them to see the screen, to click and type, and to hear you.\n\nIf you move Tact Helper to another folder later, open it once again from there.")
    }
}

/// Where Tact keeps its things on this Mac: ~/.antdrive. ANTDRIVE_ROOT moves it, for a test copy
/// that must not touch the real one. TACT_DATA_DIR moves it for a second install of Tact.app that
/// keeps its own things (build-app.sh with TACT_PROFILE): a real install, so its keys stay in the Keychain.
enum Root {
    static let dir: URL = (ProcessInfo.processInfo.environment["ANTDRIVE_ROOT"] ?? ProcessInfo.processInfo.environment["TACT_DATA_DIR"])
        .map { URL(fileURLWithPath: $0) } ?? URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent(".antdrive")
}

/// One Tact at a time. Tact can now be opened two ways (inside the Claude app, or as its own app);
/// two at once would each run the schedules, show a button and answer the shortcut. The helper that
/// starts first holds a lock file in the root folder for as long as it lives; a second one says so
/// when the app greets it. Test helpers (ANTDRIVE_NO_REFOCUS, as tests/tools/hdrive.py sets) don't take part.
enum Instance {
    private static var fd: Int32 = -1
    static var alreadyRunning = false
    static func claim() {
        let env = ProcessInfo.processInfo.environment
        if env["ANTDRIVE_NO_REFOCUS"] != nil || env["ANTDRIVE_NO_LOCK"] != nil { return }
        try? FileManager.default.createDirectory(at: Root.dir, withIntermediateDirectories: true)
        fd = open(Root.dir.appendingPathComponent("running.lock").path, O_CREAT | O_RDWR, 0o644)
        guard fd >= 0 else { return } // can't tell: carry on as the only one
        // When the app's page reloads, the new helper can start a moment before the old one has gone:
        // keep trying for two seconds before saying another Tact is open.
        for attempt in 0..<20 {
            if flock(fd, LOCK_EX | LOCK_NB) == 0 { return }
            if attempt < 19 { usleep(100_000) }
        }
        alreadyRunning = true
    }
}
