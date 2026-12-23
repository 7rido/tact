// System prompts: a password or permission question from macOS itself is the person's to answer.
//
// While one is on screen (an admin password prompt, Touch ID, "<app> would like to access ...", a
// Gatekeeper warning, log out or shut down), act refuses every step that sends input: clicks, keys,
// typing, scrolling, drags, opening apps. Waiting and looking still work. Reading is already blocked
// (Privacy.alwaysHidden). Tact's own button is in this process, so it never counts.
// Idea from skyfall (MIT): the same owners, matched by bundle id or, for a process that runs as
// another user and has no bundle id to read, by its exact process name.

import AppKit
import CoreGraphics

enum SystemPrompts {
    /// Bundle ids of the processes that draw these prompts (compared lowercased, exactly).
    static let owners: Set<String> = [
        "com.apple.securityagent",                       // "<app> wants to make changes": admin password
        "com.apple.localauthentication.uiagent",         // Touch ID / password sheets (coreautha)
        "com.apple.tcc.authorizationpromptservice",      // "<app> would like to access ..."
        "com.apple.usernotificationcenter",              // system alerts (older permission questions)
        "com.apple.coreservices.uiagent",                // Gatekeeper: "downloaded from the internet"
        "com.apple.accessibility.universalaccessauthwarn", // "<app> would like to control this computer"
        "com.apple.loginwindow",                         // log out, restart, shut down; the lock screen
    ]
    /// The same by window owner name (exact, lowercased).
    static let names: Set<String> = [
        "securityagent", "coreautha", "authorizationpromptservice", "usernotificationcenter",
        "coreservicesuiagent", "universalaccessauthwarn", "loginwindow",
    ]
    static let refusal = "system_prompt: a macOS password or permission prompt is on screen. That is yours to answer: type the password or choose Allow or Don't Allow yourself, then tell me to go on"
    /// Steps that send no input and may run while a prompt shows.
    static let allowedSteps: Set<String> = ["wait", "zoom", "cursor_position", "screenshot"]

    /// Whether a window of this owner is such a prompt: owner matched exactly, and big enough and
    /// visible (an owner's tiny or transparent helper windows are not a question on screen).
    static func isPrompt(bundleID: String?, name: String?, width: Double, height: Double, alpha: Double) -> Bool {
        guard width >= 100, height >= 60, alpha > 0 else { return false }
        let b = bundleID?.lowercased() ?? "", n = name?.lowercased() ?? ""
        guard owners.contains(b) || names.contains(n) else { return false }
        // The log-out and shut-down questions are small; a window of loginwindow as big as a display
        // is its shield (the lock screen), which takes no input from Tact anyway.
        if b == "com.apple.loginwindow" || n == "loginwindow" { return width < 1000 || height < 700 }
        return true
    }

    /// True while a password or permission prompt of macOS is on screen. ANTDRIVE_TEST_SYSTEM_PROMPT=1
    /// makes it always true (tests of the refusal: it can only make Tact refuse more).
    static func isShowing() -> Bool {
        if ProcessInfo.processInfo.environment["ANTDRIVE_TEST_SYSTEM_PROMPT"] == "1" { return true }
        guard let windows = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] else { return false }
        let me = getpid()
        return windows.contains { w in
            let pid = (w[kCGWindowOwnerPID as String] as? NSNumber)?.int32Value ?? 0
            guard pid != me else { return false }
            let b = w[kCGWindowBounds as String] as? [String: Double] ?? [:]
            return isPrompt(bundleID: NSRunningApplication(processIdentifier: pid)?.bundleIdentifier,
                            name: w[kCGWindowOwnerName as String] as? String,
                            width: b["Width"] ?? 0, height: b["Height"] ?? 0,
                            alpha: (w[kCGWindowAlpha as String] as? NSNumber)?.doubleValue ?? 1)
        }
    }
}
