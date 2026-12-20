// Private mode: only the apps the user picked are seen.
//
//   privacy {apps: [bundle id]} -> {apps}      (empty list = off)
//
// While it's on, the screen stream draws only those apps' windows (everything else comes out
// black), observe returns no elements and no text for any other app in front, and act refuses to
// click or type there (open_app of an allowed app still works). Password fields are never read in
// any mode (AX.swift leaves AXSecureTextField values out).
//
// Always hidden, whatever the user's list says: password managers, authenticator apps and the
// system's own sign-in prompts (alwaysHidden below). They are left out of every screen capture,
// observe reports them as private, act sends them no input and open_app won't open them.

import AppKit

enum Privacy {
    private static let lock = NSLock()
    private static var allowed: Set<String> = []

    static var apps: Set<String> { lock.lock(); defer { lock.unlock() }; return allowed }
    static var isOn: Bool { !apps.isEmpty }

    static func set(_ ids: [String]) {
        lock.lock(); allowed = Set(ids.filter { !$0.isEmpty }); lock.unlock()
    }

    /// Apps whose windows hold passwords, one-time codes or the system's password prompts. Bundle ids,
    /// lowercased (compared lowercased). Checked against each app's Info.plist, the App Store or the
    /// Homebrew cask; an id that couldn't be checked is not listed.
    static let alwaysHidden: Set<String> = [
        // Apple
        "com.apple.passwords",                      // Passwords
        "com.apple.keychainaccess",                 // Keychain Access
        "com.apple.securityagent",                  // "<app> wants to make changes" password prompts
        "com.apple.localauthentication.uiagent",    // Touch ID / password sheets (coreautha)
        // Password managers
        "com.1password.1password",                  // 1Password 8
        "com.agilebits.onepassword7",               // 1Password 7
        "com.bitwarden.desktop",                    // Bitwarden
        "com.lastpass.lastpassmacdesktop",          // LastPass (download)
        "com.lastpass.lastpass",                    // LastPass (App Store)
        "org.keepassxc.keepassxc",                  // KeePassXC
        "in.sinew.enpass-desktop",                  // Enpass (download)
        "in.sinew.enpass-desktop.app",              // Enpass (App Store)
        "com.nordsec.nordpass",                     // NordPass
        "com.keepersecurity.passwordmanager",       // Keeper (download)
        "com.callpod.keepermac.lite",               // Keeper (App Store)
        "me.proton.pass.electron",                  // Proton Pass
        // Authenticators
        "com.authy.authy-mac",                      // Authy Desktop
        "me.tij.raivo-macos",                       // Raivo Receiver
        "com.neilsardesai.step-two-mac",            // Step Two (Mac App Store)
        "com.neilsardesai.step-two",                // Step Two (iPhone and iPad app on a Mac)
    ]
    static let hiddenRefusal = "that is a password manager or a sign-in prompt, which Tact never looks at or types into. Do this step yourself, then tell me to go on"

    static func isAlwaysHidden(_ bundleID: String?) -> Bool {
        guard let b = bundleID, !b.isEmpty else { return false }
        return alwaysHidden.contains(b.lowercased())
    }

    /// Whether this app may be seen and acted on now.
    static func allows(_ bundleID: String?) -> Bool {
        if isAlwaysHidden(bundleID) { return false }
        let a = apps
        return a.isEmpty || (bundleID.map { a.contains($0) } ?? false)
    }

    /// An always-hidden app the user names in open_app ("1Password", "Keychain Access"), whether or not
    /// Apps.resolve finds it (Keychain Access lives outside the folders it searches).
    static func hiddenApp(named asked: String) -> Bool {
        let q = asked.trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: ".app", with: "", options: .caseInsensitive).lowercased()
        guard !q.isEmpty else { return false }
        if alwaysHidden.contains(q) { return true } // a bundle id
        if let r = Apps.resolve(asked), isAlwaysHidden(r.bundleID) { return true }
        for id in alwaysHidden {
            guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: id) else { continue }
            let names = [url.deletingPathExtension().lastPathComponent, Apps.displayName(Bundle(url: url))].compactMap { $0?.lowercased() }
            if names.contains(q) { return true }
        }
        return false
    }
}
