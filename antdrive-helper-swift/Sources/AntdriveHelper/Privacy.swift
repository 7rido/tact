// Private mode: only the apps the user picked are seen.
//
//   privacy {apps: [bundle id]} -> {apps}      (empty list = off)
//
// While it's on, the screen stream draws only those apps' windows (everything else comes out
// black), observe returns no elements and no text for any other app in front, and act refuses to
// click or type there (open_app of an allowed app still works). Password fields are never read in
// any mode (AX.swift leaves AXSecureTextField values out).

import AppKit

enum Privacy {
    private static let lock = NSLock()
    private static var allowed: Set<String> = []

    static var apps: Set<String> { lock.lock(); defer { lock.unlock() }; return allowed }
    static var isOn: Bool { !apps.isEmpty }

    static func set(_ ids: [String]) {
        lock.lock(); allowed = Set(ids.filter { !$0.isEmpty }); lock.unlock()
    }

    /// Whether this app may be seen and acted on now.
    static func allows(_ bundleID: String?) -> Bool {
        let a = apps
        return a.isEmpty || (bundleID.map { a.contains($0) } ?? false)
    }
}
