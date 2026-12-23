// Permissions, screen geometry, and the responsibility disclaim.

import AppKit
import ApplicationServices
import CoreGraphics
import Foundation

enum Permissions {
    static func status() -> [String: Any] {
        var s: [String: Any] = [
            // Posting CGEvents and reading the AX tree (from macOS 27.3: in every app, see allApps).
            "accessibility": Accessibility.granted(),
            // Any screenshot or ScreenCaptureKit stream.
            "screen_recording": CGPreflightScreenCaptureAccess(),
            // The listen-only event tap that detects takeover.
            "input_monitoring": CGPreflightListenEventAccess(),
            // Voice input (stt_start); null until macOS has asked.
            "microphone": Mic.status().map { $0 as Any } ?? NSNull(),
            // True when macOS charges permissions to this helper instead of Claude.
            "disclaimed": ProcessInfo.processInfo.environment["ANTDRIVE_DISCLAIMED"] == "1",
        ]
        // From macOS 27.3 only: whether access covers every app, and the pane that grants that.
        if let all = Accessibility.allApps() {
            s["accessibility_all_apps"] = all
            s["accessibility_pane"] = "System & App Protection Override"
        }
        return s
    }

    static func request(_ name: String) -> Bool {
        switch name {
        case "screen_recording": return CGRequestScreenCaptureAccess()
        case "input_monitoring": return CGRequestListenEventAccess()
        case "microphone": return Mic.request()
        case "accessibility": return Accessibility.request()
        default: return false
        }
    }
}

/// Accessibility as macOS grants it. Up to macOS 26 AXIsProcessTrusted says it all. From macOS 27.3
/// access can be given to every app or only to apps the user picks, and AXIsProcessTrusted is true for
/// either: Tact needs every app (it works in whatever app the person asks for), so from 27.3 the check
/// asks about every app. The two constants are looked up at run time (this SDK doesn't declare them);
/// if either is missing the plain check is used, as before. Nothing changes on macOS 26.
/// Idea from skyfall (MIT), AccessibilityAccess.isGrantedForAllApps.
enum Accessibility {
    static func granted() -> Bool { allApps() ?? AXIsProcessTrusted() }

    /// Whether access covers every app, on macOS 27.3 or later; nil before (or without the constants).
    static func allApps() -> Bool? { check(prompt: false) }

    /// Asks macOS for access (for every app from 27.3, where macOS may show no dialog of its own).
    static func request() -> Bool {
        if let all = check(prompt: true) { return all }
        return AXIsProcessTrustedWithOptions(["AXTrustedCheckOptionPrompt": true] as CFDictionary)
    }

    private static func check(prompt: Bool) -> Bool? {
        guard newerThan27_2, let target = constant("kAXTrustedCheckOptionTargetBundleIdentifier"),
              let all = constant("kAXTrustedCheckTargetAllApplications") else { return nil }
        let opts: [CFString: Any] = ["AXTrustedCheckOptionPrompt" as CFString: prompt, target: all]
        return AXIsProcessTrustedWithOptions(opts as CFDictionary)
    }
    private static var newerThan27_2: Bool {
        if #available(macOS 27.3, *) { return true }
        return false
    }
    /// A CFString constant of the running macOS by name, or nil (-2 is RTLD_DEFAULT).
    private static func constant(_ name: String) -> CFString? {
        guard let p = dlsym(UnsafeMutableRawPointer(bitPattern: -2), name) else { return nil }
        return p.load(as: Optional<Unmanaged<CFString>>.self)?.takeUnretainedValue()
    }
}

enum Screen {
    static func main() -> [String: Any] {
        let id = CGMainDisplayID()
        let b = CGDisplayBounds(id)
        let px = Double(CGDisplayPixelsWide(id))
        return ["width": b.width, "height": b.height, "scale": px / max(b.width, 1)]
    }
    static var bounds: CGRect { CGDisplayBounds(CGMainDisplayID()) }

    static func info(_ id: CGDirectDisplayID) -> [String: Any] {
        let b = CGDisplayBounds(id)
        let px = Double(CGDisplayPixelsWide(id))
        return ["id": Int(id), "x": b.minX, "y": b.minY, "width": b.width, "height": b.height,
                "scale": px / max(b.width, 1), "main": id == CGMainDisplayID()]
    }

    /// The display holding most of `rect` (its center), else the main display.
    static func display(containing rect: CGRect?) -> CGDirectDisplayID {
        guard let r = rect else { return CGMainDisplayID() }
        var id: CGDirectDisplayID = 0, n: UInt32 = 0
        if CGGetDisplaysWithPoint(CGPoint(x: r.midX, y: r.midY), 1, &id, &n) == .success, n > 0 { return id }
        if CGGetDisplaysWithRect(r, 1, &id, &n) == .success, n > 0 { return id }
        return CGMainDisplayID()
    }
}

/// macOS charges privacy permissions to the "responsible" process. Started by Claude,
/// that would be Claude.app, so every full-access artifact would inherit Accessibility
/// and Screen Recording. Re-exec once with the responsibility disclaimed, so the prompts
/// and the switches in System Settings name "Antdrive Helper" instead.
/// responsibility_spawnattrs_setdisclaim is private API (used by Terminal, Xcode, VS Code);
/// it is looked up at run time, and the helper simply runs as is if it is missing.
enum Disclaim {
    static func reexecIfNeeded() {
        let env = ProcessInfo.processInfo.environment
        if env["ANTDRIVE_DISCLAIMED"] != nil || env["ANTDRIVE_NO_DISCLAIM"] != nil { return }
        typealias SetDisclaim = @convention(c) (UnsafeMutablePointer<posix_spawnattr_t?>, Int32) -> Int32
        guard let sym = dlsym(UnsafeMutableRawPointer(bitPattern: -2), "responsibility_spawnattrs_setdisclaim") else {
            log("disclaim unavailable; permissions are charged to the parent app")
            return
        }
        let setDisclaim = unsafeBitCast(sym, to: SetDisclaim.self)
        var attr: posix_spawnattr_t?
        posix_spawnattr_init(&attr)
        defer { posix_spawnattr_destroy(&attr) }
        _ = setDisclaim(&attr, 1)

        guard let exe = Bundle.main.executablePath else { return }
        var argv: [UnsafeMutablePointer<CChar>?] = CommandLine.arguments.map { strdup($0) } + [nil]
        let envStrings: [String] = env.map { "\($0.key)=\($0.value)" } + ["ANTDRIVE_DISCLAIMED=1"]
        var envp: [UnsafeMutablePointer<CChar>?] = envStrings.map { strdup($0) } + [nil]
        var pid: pid_t = 0
        // stdin/stdout/stderr are inherited, so the child talks to the app directly.
        let rc = posix_spawn(&pid, exe, nil, &attr, &argv, &envp)
        if rc != 0 {
            log("disclaimed re-exec failed (\(rc)); continuing undisclaimed")
            return
        }
        // Forward termination to the child, then mirror its exit status.
        for sig in [SIGTERM, SIGINT, SIGHUP] {
            signal(sig, SIG_IGN)
            let src = DispatchSource.makeSignalSource(signal: sig)
            src.setEventHandler { kill(pid, sig) }
            src.resume()
            Disclaim.sources.append(src)
        }
        var status: Int32 = 0
        while waitpid(pid, &status, 0) == -1 && errno == EINTR {}
        // Mirror the child: its exit code, or 128 + signal when a signal ended it (as shells do),
        // so a killed helper never looks like a clean exit (0) to the app.
        let sig = status & 0x7f
        exit(sig == 0 ? (status >> 8) & 0xff : 128 + sig)
    }
    static var sources: [DispatchSourceSignal] = []
}
