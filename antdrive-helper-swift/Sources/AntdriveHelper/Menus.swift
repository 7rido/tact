// The menu bar of the app in front as full paths ("File > Export as PDF…"), read through
// accessibility without opening a menu, and pressing a menu item by its path. The page keeps the list
// per app and version and offers it to the planner, so one step replaces open, look and click.
// (Idea from TerpPilot, github.com/OnlyTerp/TerpPilot, Apache 2.0: Window.learn / Window.known;
// written anew here.)
//
//   menus {}                 -> {app, bundle_id, version, items: [{path: [..], enabled, keys?}]}   keys: "cmd+shift+r"
//   menus {known_version}    -> {same: true, ...} without reading, when the app is still that version
//   act {action: "menu", path: ["File", "Export as PDF…"]}   presses it (exact titles, at run time)
//
// Menus that hold the user's own things (recent files, history, bookmarks, the window list) and the
// Apple and Help menus are not read. A private app is not read at all.

import AppKit
import ApplicationServices
import Foundation

enum Menus {
    static let skipTop: Set<String> = ["Help", "History", "Bookmarks", "Window", "Favorites", "Favourites", "Services",
        // Menus that list the user's own people, accounts and places (review of #84): Chrome's Profiles, Mail's
        // mailboxes, accounts and contacts. Their names would otherwise reach the model.
        "Profiles", "Profile", "People", "Accounts", "Account", "Users", "Mailbox", "Mailboxes", "Contacts", "Recents"]
    /// Submenus anywhere that list the same kind of things ("Move to", "Go to Favorite Mailbox", "Switch Profile").
    static let skipSub = ["recent", "mailbox", "move to", "copy to", "account", "profile", "people", "contact", "online status", "send to", "share with"]
    /// A single item that names a person or an address: never read.
    static func personal(_ t: String) -> Bool { t.contains("@") || t.range(of: #"\b\d{3}[\s.-]?\d{3}[\s.-]?\d{4}\b"#, options: .regularExpression) != nil }
    static let maxItems = 600, perMenu = 80, maxDepth = 2
    static let budget: TimeInterval = 1.0

    static func front(_ pid: pid_t?) -> NSRunningApplication? {
        pid.flatMap { NSRunningApplication(processIdentifier: $0) } ?? Apps.userFront()
    }

    static func read(pid: pid_t?, knownVersion: String? = nil) throws -> [String: Any] {
        guard let app = front(pid) else { throw HelperError("no app in front") }
        if app.processIdentifier == getpid() || Apps.isClaude(app.bundleIdentifier) { return ["own": true, "items": []] }
        if !Privacy.allows(app.bundleIdentifier) { return ["private": true, "items": []] }
        let info = app.bundleURL.flatMap { Bundle(url: $0) }?.infoDictionary ?? [:]
        let version = [info["CFBundleShortVersionString"], info["CFBundleVersion"]].compactMap { $0 as? String }.joined(separator: " ")
        if let knownVersion, knownVersion == version {
            return ["same": true, "app": app.localizedName ?? "", "bundle_id": app.bundleIdentifier ?? "", "version": version]
        }
        let ax = AXUIElementCreateApplication(app.processIdentifier)
        AXUIElementSetMessagingTimeout(ax, AX.messagingTimeout)
        guard let bar = AX.attr(ax, "AXMenuBar").flatMap(AX.asElement) else { throw HelperError("no menu bar") }
        var items: [[String: Any]] = []
        let end = Date().addingTimeInterval(budget)
        func walk(_ owner: AXUIElement, _ path: [String], _ depth: Int) {
            for menu in kids(owner) where AX.role(menu) == "AXMenu" {
                var n = 0
                for mi in kids(menu) where AX.role(mi) == "AXMenuItem" {
                    if items.count >= maxItems || Date() > end || n >= perMenu { return }
                    let t = name(mi)
                    if t.isEmpty || personal(t) { continue } // a separator, or someone's address
                    if let _ = kids(mi).first(where: { AX.role($0) == "AXMenu" }) {
                        if depth < maxDepth, !skipSub.contains(where: { t.localizedCaseInsensitiveContains($0) }) { walk(mi, path + [t], depth + 1) }
                        continue
                    }
                    // Its enabled state and keyboard shortcut in one accessibility call.
                    let v = many(mi, ["AXEnabled", "AXMenuItemCmdChar", "AXMenuItemCmdModifiers", "AXMenuItemCmdGlyph"])
                    var item: [String: Any] = ["path": path + [t], "enabled": (v[0] as? Bool) ?? true]
                    if let k = shortcut(char: v[1] as? String, mods: (v[2] as? NSNumber)?.intValue, glyph: (v[3] as? NSNumber)?.intValue) { item["keys"] = k }
                    items.append(item)
                    n += 1
                }
            }
        }
        for (i, top) in kids(bar).enumerated() where i > 0 { // (the first is the Apple menu)
            let t = name(top)
            if t.isEmpty || skipTop.contains(t) { continue }
            walk(top, [t], 0)
        }
        return ["app": app.localizedName ?? "", "bundle_id": app.bundleIdentifier ?? "", "version": version, "items": items]
    }

    /// Presses the item at this path (exact titles). Fails if it isn't there or is greyed out.
    static func press(_ path: [String], pid: pid_t?) throws -> [String: Any] {
        guard path.count >= 2 else { throw HelperError("a menu path needs the menu and the item, e.g. File > Export as PDF…") }
        guard let app = front(pid) else { throw HelperError("no app in front") }
        if !Privacy.allows(app.bundleIdentifier) { throw HelperError("this app is private: not shared with Tact") }
        let ax = AXUIElementCreateApplication(app.processIdentifier)
        AXUIElementSetMessagingTimeout(ax, AX.messagingTimeout)
        guard let bar = AX.attr(ax, "AXMenuBar").flatMap(AX.asElement) else { throw HelperError("no menu bar") }
        let shown = path.joined(separator: " > ")
        // Only the menus that are read are pressed: not the Apple menu, Help, History, the window list, recent items.
        let tops = kids(bar)
        if skipTop.contains(path[0]) || path.dropFirst().dropLast().contains(where: { p in skipSub.contains(where: { p.localizedCaseInsensitiveContains($0) }) })
            || path.contains(where: { $0.localizedCaseInsensitiveContains("recent") || personal($0) })
            || (tops.first.map { name($0) == path[0] } ?? false) {
            throw HelperError("\"\(shown)\" is in a menu Tact doesn't use; do it another way")
        }
        guard var at = tops.dropFirst().first(where: { name($0) == path[0] }) else { throw HelperError("no menu \"\(path[0])\" in \(app.localizedName ?? "this app")") }
        for t in path.dropFirst() {
            let items = kids(at).filter { AX.role($0) == "AXMenu" }.flatMap { kids($0) }.filter { AX.role($0) == "AXMenuItem" }
            guard let next = items.first(where: { name($0) == t }) else { throw HelperError("no menu item \"\(shown)\" (it may have another name now)") }
            at = next
        }
        if (AX.attr(at, "AXEnabled") as? Bool) == false { throw HelperError("\"\(shown)\" is greyed out right now") }
        let err = AXUIElementPerformAction(at, "AXPress" as CFString)
        // An item that opens a dialog (Export…, Print…) may hold the answer until the dialog closes:
        // the press went through, the app is busy.
        if err == .success || err == .cannotComplete { return ["pressed": shown] }
        throw HelperError("couldn't press \"\(shown)\" (accessibility error \(err.rawValue))")
    }

    /// Several attributes of one element in one call; a missing one is nil.
    static func many(_ el: AXUIElement, _ names: [String]) -> [Any?] {
        var out: CFArray?
        guard AXUIElementCopyMultipleAttributeValues(el, names as CFArray, AXCopyMultipleAttributeOptions(rawValue: 0), &out) == .success,
              let arr = out as? [Any], arr.count == names.count else { return names.map { AX.attr(el, $0) } }
        // (a value that couldn't be read comes back as an AXValue holding the error)
        return arr.map { v in CFGetTypeID(v as CFTypeRef) == AXValueGetTypeID() && AXValueGetType(v as! AXValue) == .axError ? nil : v }
    }

    /// A menu item's shortcut in the page's key form ("cmd+shift+r", "cmd+backspace"), or nil. Modifiers as in
    /// AXAttributeConstants.h: none = command only, 1 shift, 2 option, 4 control, 8 = not even command.
    static func shortcut(char: String?, mods: Int?, glyph: Int?) -> String? {
        var key: String? = nil
        if let c = char, c.unicodeScalars.count == 1, let u = c.unicodeScalars.first {
            switch u.value {
            case 0x20: key = "space"
            case 0x08, 0x7F: key = "backspace"
            case 0x0D: key = "return"
            case 0x03: key = "enter"
            case 0x09: key = "tab"
            case 0x1B: key = "escape"
            case 0xF700: key = "up"
            case 0xF701: key = "down"
            case 0xF702: key = "left"
            case 0xF703: key = "right"
            case 0xF704...0xF70F: key = "f\(u.value - 0xF704 + 1)"
            case 0xF728: key = "forwarddelete"
            case 0xF729: key = "home"
            case 0xF72B: key = "end"
            case 0xF72C: key = "pageup"
            case 0xF72D: key = "pagedown"
            case 0x21...0x7E: key = c.lowercased()
            default: key = u.value >= 0xA0 && u.value < 0xF700 ? c.lowercased() : nil
            }
        }
        if key == nil, let g = glyph {
            switch g {
            case 0x02: key = "tab"
            case 0x04: key = "enter"
            case 0x09: key = "space"
            case 0x0A: key = "forwarddelete"
            case 0x0B: key = "return"
            case 0x17: key = "backspace"
            case 0x1B: key = "escape"
            case 0x62: key = "pageup"
            case 0x64: key = "left"
            case 0x65: key = "right"
            case 0x66: key = "home"
            case 0x68: key = "up"
            case 0x69: key = "end"
            case 0x6A: key = "down"
            case 0x6B: key = "pagedown"
            case 0x6F...0x7A: key = "f\(g - 0x6F + 1)"
            default: key = nil
            }
        }
        guard let key else { return nil }
        let m = mods ?? 0
        var parts: [String] = []
        if m & 8 == 0 { parts.append("cmd") }
        if m & 4 != 0 { parts.append("ctrl") }
        if m & 2 != 0 { parts.append("alt") }
        if m & 1 != 0 { parts.append("shift") }
        return (parts + [key]).joined(separator: "+")
    }

    static func name(_ el: AXUIElement) -> String {
        (AX.attr(el, "AXTitle").flatMap(AX.asString) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
    }
    static func kids(_ el: AXUIElement) -> [AXUIElement] { AX.attr(el, "AXChildren") as? [AXUIElement] ?? [] }
}
