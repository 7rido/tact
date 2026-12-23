// Accessibility tree: the "text first" half of observe.
//
// One walk of the frontmost window:
//   * frontmost app from NSWorkspace (the system-wide AXFocusedApplication lookup fails
//     with -25204 on some Macs, measured on the M1 Pro), then AXFocusedWindow
//   * AXUIElementCopyMultipleAttributeValues per node (one IPC instead of ~11)
//   * 0.25 s messaging timeout, so a hung app cannot hang the helper
//   * node and time budgets, so a huge web page cannot either
//   * AXManualAccessibility on Chromium/Electron apps, or their web content has no tree
// The AXUIElement refs of the last walk are kept so set_value and AXPress act on the
// element itself (no mouse, no keystrokes) while its id is valid.

import AppKit
import ApplicationServices
import Carbon
import Foundation

enum AX {
    static let maxDepth = 30
    static let maxNodes = 4000
    static let timeBudget: TimeInterval = 0.3
    static let messagingTimeout: Float = 0.25

    static let actionable: Set<String> = [
        "AXButton", "AXLink", "AXTextField", "AXTextArea", "AXSearchField", "AXSecureTextField",
        "AXCheckBox", "AXRadioButton", "AXPopUpButton", "AXComboBox", "AXMenuItem", "AXMenuButton",
        "AXMenuBarItem", "AXTab", "AXSlider", "AXIncrementor", "AXDisclosureTriangle", "AXCell",
        "AXRow", "AXSwitch", "AXSegmentedControl", "AXColorWell", "AXDateField", "AXToggle", "AXDateTimeArea",
    ]
    /// Chromium browsers: their web content needs AXEnhancedUserInterface (see snapshot()).
    static let chromium: Set<String> = [
        "com.google.Chrome", "com.google.Chrome.beta", "com.google.Chrome.canary", "org.chromium.Chromium",
        "com.brave.Browser", "com.microsoft.edgemac", "company.thebrowser.Browser", "com.vivaldi.Vivaldi",
        "com.operasoftware.Opera",
    ]
    static let skipChildren: Set<String> = ["AXStaticText", "AXImage", "AXValueIndicator", "AXScrollBar"]
    static let attrs = [
        "AXRole", "AXSubrole", "AXTitle", "AXDescription", "AXValue", "AXPlaceholderValue",
        "AXPosition", "AXSize", "AXEnabled", "AXFocused", "AXChildren", "AXSelected",
    ] as CFArray
    enum I { static let role = 0, title = 2, desc = 3, value = 4, placeholder = 5, pos = 6, size = 7,
             enabled = 8, focused = 9, children = 10, selected = 11 }

    private static let lock = NSLock()
    private static var refs: [AXUIElement] = []
    /// Chromium pids already given AXEnhancedUserInterface (their web tree takes ~1 s to appear).
    private static var enabled: Set<pid_t> = []

    struct Snapshot {
        var app: [String: Any]?
        var window: [String: Any]?
        var windowFrame: CGRect?
        var elements: [Element]
        /// Words on screen that aren't controls (static text): checks look for results here.
        var texts: [String] = []
        /// The dialog, sheet or alert in front, if any: {"title", "text"} (see dialogInfo).
        var dialog: [String: String]? = nil
    }

    static func snapshot(maxElements: Int, pid target: pid_t? = nil) -> Snapshot {
        guard let front = target.flatMap({ NSRunningApplication(processIdentifier: $0) }) ?? (target == nil ? Apps.userFront() : nil) else {
            return Snapshot(app: nil, window: nil, windowFrame: nil, elements: [])
        }
        let pid = front.processIdentifier
        // Tact's own windows are never read, so a plan can never click its own settings.
        if pid == getpid() || Apps.isClaude(front.bundleIdentifier) {
            return Snapshot(app: ["name": front.localizedName ?? "Tact", "bundle_id": front.bundleIdentifier ?? "", "pid": Int(pid), "own": true], window: nil, windowFrame: nil, elements: [])
        }
        // Private mode: an app the user didn't pick is not read at all.
        if !Privacy.allows(front.bundleIdentifier) {
            return Snapshot(app: ["name": "(private: not shared)", "bundle_id": "", "pid": 0, "private": true],
                            window: nil, windowFrame: nil, elements: [])
        }
        let app = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(app, messagingTimeout)
        // Chromium and Electron build their web tree only for assistive apps that ask.
        AXUIElementSetAttributeValue(app, "AXManualAccessibility" as CFString, kCFBooleanTrue)
        // Chrome itself rejects AXManualAccessibility (-25205, unsupported) and builds its web
        // tree only for AXEnhancedUserInterface, the VoiceOver flag. That flag can make window
        // animations stutter in some apps, so it is set for Chromium browsers only.
        if let b = front.bundleIdentifier, chromium.contains(b) {
            AXUIElementSetAttributeValue(app, "AXEnhancedUserInterface" as CFString, kCFBooleanTrue)
            lock.lock(); let fresh = enabled.insert(pid).inserted; lock.unlock()
            if fresh { usleep(1_200_000) }
        }

        let appInfo: [String: Any] = [
            "name": front.localizedName ?? "", "bundle_id": front.bundleIdentifier ?? "", "pid": Int(pid),
        ]
        var window: [String: Any]?
        var winFrame: CGRect?
        var found: [(Element, AXUIElement)] = []
        var texts: [String] = []
        var dialogEl: AXUIElement?
        // A pinned app that isn't in front may report no focused or main window: take its first one.
        var chosen = attr(app, "AXFocusedWindow").flatMap(asElement) ?? attr(app, "AXMainWindow").flatMap(asElement)
            ?? (target != nil ? pinnedWindow(app) : nil)
        // A pinned app may name a small floating panel as its focused window: work in its ordinary
        // window (the panel's controls are still listed, further down, as another window's).
        let ordinary: Set<String> = ["AXStandardWindow", "AXDialog"]
        if target != nil, let c = chosen, !ordinary.contains(attr(c, "AXSubrole").flatMap(asString) ?? ""),
           let std = pinnedWindow(app), ordinary.contains(attr(std, "AXSubrole").flatMap(asString) ?? "") { chosen = std }
        if let win = chosen {
            winFrame = frame(attr(win, "AXPosition"), attr(win, "AXSize"))
            let f = winFrame ?? .zero
            window = ["title": attr(win, "AXTitle").flatMap(asString) ?? "",
                      "frame": [f.origin.x, f.origin.y, f.width, f.height]]
            // The file or folder the window shows (Finder folders, documents): tells the model
            // where it is, which a title like "Archive" alone does not.
            if let doc = attr(win, "AXDocument").flatMap(asString), let u = URL(string: doc), u.isFileURL {
                window?["path"] = u.path
            }
            // A dialog in front, or a sheet over the window (Save, Replace, an alert): "modal" says
            // which, so a wait can tell a question that came up from a page that only changed.
            if ["AXDialog", "AXSystemDialog"].contains(attr(win, "AXSubrole").flatMap(asString) ?? "") { window?["modal"] = "dialog" }
            else if role(win) == "AXSheet" || children(win).contains(where: { role($0) == "AXSheet" }) { window?["modal"] = "sheet" }
            // The same, for what the dialog says: a sheet over the window first (its parent may call
            // itself a dialog too), else the window itself.
            let sub = attr(win, "AXSubrole").flatMap(asString) ?? ""
            if role(win) == "AXSheet" { dialogEl = win }
            else if let sheet = children(win).first(where: { role($0) == "AXSheet" }) { dialogEl = sheet }
            else if dialogSubroles.contains(sub) { dialogEl = win }
            walk(win, clip: winFrame, into: &found, texts: &texts)
        }
        // Menu bar, one level: lets the model use menus by name.
        if let bar = attr(app, "AXMenuBar").flatMap(asElement) {
            for item in children(bar) {
                if let vals = multi(item), let e = element(vals, clip: nil) { found.append((e, item)) }
                // An open menu (File, Window, ...): its items, so a plan can pick one and a
                // check like "Minimize" finds it.
                if (attr(item, "AXSelected") as? Bool) == true {
                    for mi in descendants(item, roles: ["AXMenuItem"], limit: 200) {
                        if let vals = multi(mi), let e = element(vals, clip: nil), !e.label.isEmpty { found.append((e, mi)) }
                    }
                }
            }
        }
        // A context menu or other menu open on its own (a child of the app, not of a window).
        for m in children(app) where role(m) == "AXMenu" {
            for mi in descendants(m, roles: ["AXMenuItem"], limit: 200) {
                if let vals = multi(mi), let e = element(vals, clip: nil), !e.label.isEmpty { found.append((e, mi)) }
            }
        }
        // Other windows of the app that hold focus-worthy UI (a dialog or panel opened beside
        // the main window): their controls too, clipped to their own frame.
        if let fw = target != nil ? chosen : attr(app, "AXFocusedWindow").flatMap(asElement) {
            for w in (attr(app, "AXWindows") as? [AXUIElement] ?? []) where !CFEqual(w, fw) {
                let sub = attr(w, "AXSubrole").flatMap(asString) ?? ""
                guard ["AXDialog", "AXSystemDialog", "AXFloatingWindow"].contains(sub) else { continue }
                if sub != "AXFloatingWindow", window != nil, window?["modal"] == nil { window?["modal"] = "dialog" }
                if sub != "AXFloatingWindow", dialogEl == nil { dialogEl = w }
                let wf = frame(attr(w, "AXPosition"), attr(w, "AXSize"))
                walk(w, clip: wf, into: &found, texts: &texts)
            }
        }
        // A dialog inside a web page (role="dialog" / "alertdialog"), found from the focused control
        // outwards; else a small window that holds nothing but words and buttons (an alert that names
        // itself an ordinary window).
        if dialogEl == nil { dialogEl = focusedDialog(app) }
        if dialogEl == nil, let win = chosen, looksLikeAlert(win) { dialogEl = win }
        let dialog = dialogEl.flatMap(dialogInfo)
        // Reading order: top to bottom in 8 pt bands, then left to right.
        found.sort { a, b in
            let (ay, by) = ((a.0.frame.minY / 8).rounded(.down), (b.0.frame.minY / 8).rounded(.down))
            return ay != by ? ay < by : a.0.frame.minX < b.0.frame.minX
        }
        if found.count > maxElements {
            let focused = found.firstIndex { $0.0.focused }
            var kept = Array(found.prefix(maxElements))
            if let f = focused, f >= maxElements { kept.append(found[f]) }
            found = kept
        }
        var elements: [Element] = []
        var newRefs: [AXUIElement] = []
        for (i, (e, r)) in found.enumerated() {
            var e = e
            e.id = "e\(i + 1)"
            // A pop-up menu's choices, so a plan can name the one it wants.
            if e.role == "PopUpButton" {
                let names = descendants(r, roles: ["AXMenuItem"], limit: 120).map(title).filter { !$0.isEmpty }
                if names.count >= 2 { e.options = Array(names.prefix(30)) } // Chrome lists only the current one while closed
            }
            elements.append(e)
            newRefs.append(r)
        }
        lock.lock(); refs = newRefs; lock.unlock()
        return Snapshot(app: appInfo, window: window, windowFrame: winFrame, elements: elements, texts: texts, dialog: dialog)
    }

    // MARK: dialogs

    /// Subroles that make a window (or a web page's group) a dialog. A sheet always is one.
    static let dialogSubroles: Set<String> = ["AXDialog", "AXSystemDialog", "AXApplicationDialog", "AXApplicationAlertDialog"]
    /// What a dialog holds besides its message (the files of a Save panel, what someone typed): not read.
    static let dialogContentRoles: Set<String> = ["AXTable", "AXOutline", "AXList", "AXBrowser", "AXTextArea", "AXTextField",
                                                  "AXSecureTextField", "AXComboBox", "AXSearchField", "AXMenu", "AXGrid"]
    static let dialogTextMax = 400

    /// What a dialog says: its title and its words (static text and headings only, never what is in a
    /// field, so nothing typed and no password is ever read), at most dialogTextMax characters. nil
    /// when it says nothing. Only called for an app that may be read (snapshot returns before that for
    /// Tact itself, private mode and the always-hidden apps). Idea from skyfall (MIT).
    static func dialogInfo(_ el: AXUIElement) -> [String: String]? {
        var words: [String] = []
        var queue = [el], head = 0
        while head < queue.count, head < 80 {
            let n = queue[head]; head += 1
            guard let v = multi(n) else { continue }
            let r = v[I.role].flatMap(asString) ?? ""
            if r == "AXStaticText" || r == "AXHeading",
               let s = [v[I.value], v[I.title], v[I.desc]].lazy.compactMap({ $0.flatMap(asString)?
                   .trimmingCharacters(in: .whitespacesAndNewlines) }).first(where: { !$0.isEmpty }), words.last != s {
                words.append(s.replacingOccurrences(of: "\n", with: " "))
            }
            if head == 1 || (!dialogContentRoles.contains(r) && r != "AXStaticText"),
               let kids = v[I.children] as? [AXUIElement] { queue.append(contentsOf: kids) }
        }
        var title = (attr(el, "AXTitle").flatMap(asString) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        if !title.isEmpty { words.removeAll { $0 == title } } // (a title bar can list it as words too)
        // An alert or sheet has no title of its own: its first line (the bold question) stands in. The
        // text keeps every line, so it reads whole on its own.
        if title.isEmpty, let first = words.first { title = first }
        let text = words.joined(separator: " ")
        guard !title.isEmpty || !text.isEmpty else { return nil }
        return ["title": clip80(title, 120), "text": clip80(text, dialogTextMax)]
    }

    /// A dialog that holds the keyboard focus: from the focused control up through its parents.
    private static func focusedDialog(_ app: AXUIElement) -> AXUIElement? {
        var next = attr(app, "AXFocusedUIElement").flatMap(asElement)
        for _ in 0..<30 {
            guard let el = next else { return nil }
            let r = role(el)
            if r == "AXSheet" { return el }
            if r == "AXGroup" || r == "AXWindow", dialogSubroles.contains(attr(el, "AXSubrole").flatMap(asString) ?? "") { return el }
            if r == "AXWindow" || r == "AXApplication" { return nil }
            next = attr(el, "AXParent").flatMap(asElement)
        }
        return nil
    }

    /// A small window holding only words, buttons, an icon and check boxes, with at least one line of
    /// words and one button besides the window's own: an alert, whatever subrole its app gave it.
    /// (Ordinary windows hold toolbars, scroll areas, groups or fields, so they never match.)
    static func looksLikeAlert(_ win: AXUIElement) -> Bool {
        guard let f = frame(attr(win, "AXPosition"), attr(win, "AXSize")), f.width <= 720, f.height <= 520 else { return false }
        let windowButtons: Set<String> = ["AXCloseButton", "AXMinimizeButton", "AXZoomButton", "AXFullScreenButton"]
        var words = false, buttons = false
        for k in children(win) {
            switch role(k) {
            case "AXStaticText": if !title(k).isEmpty { words = true }
            case "AXButton": if !windowButtons.contains(attr(k, "AXSubrole").flatMap(asString) ?? "") { buttons = true }
            case "AXImage", "AXCheckBox": break
            default: return false
            }
        }
        return words && buttons
    }

    /// Write text straight into a field. Throws (so the caller falls back to click and
    /// type) when AXValue is not settable, as in many web fields.
    static func setValue(_ id: String, _ value: String) throws {
        let el = try lookup(id)
        if isSecure(el) { throw HelperError(secureRefusal) }
        var settable: DarwinBoolean = false
        guard AXUIElementIsAttributeSettable(el, "AXValue" as CFString, &settable) == .success, settable.boolValue else {
            throw HelperError("AXValue is not settable on \(id)")
        }
        let err = AXUIElementSetAttributeValue(el, "AXValue" as CFString, value as CFString)
        guard err == .success else { throw HelperError("AXValue write failed on \(id) (\(err.rawValue))") }
    }

    /// AXPress: a click with no pointer move, works on partly covered elements.
    static func press(_ id: String) throws {
        let el = try lookup(id)
        guard pressWent(AXUIElementPerformAction(el, "AXPress" as CFString)) else {
            throw HelperError("AXPress failed on \(id)")
        }
    }

    /// Whether an AXPress went through. `.cannotComplete` counts: a button that opens a dialog or sheet
    /// (Save…, Delete…, Print…) often holds the answer until the app is free, so the press was delivered.
    /// Treating it as a failure made the caller fall back to a real click at the same spot, which landed
    /// in the dialog the first press had just opened: a second press nobody asked for.
    /// (Menus.press already did this; idea from skyfall (MIT).)
    static func pressWent(_ err: AXError) -> Bool { err == .success || err == .cannotComplete }

    // MARK: form filling (fill action)

    static func ref(_ id: String) throws -> AXUIElement { try lookup(id) }
    /// For an app that isn't in front and names no focused or main window: its first ordinary
    /// window (not a floating panel or a palette), else its first window of any kind.
    private static func pinnedWindow(_ app: AXUIElement) -> AXUIElement? {
        let all = attr(app, "AXWindows") as? [AXUIElement] ?? []
        func sub(_ w: AXUIElement) -> String { attr(w, "AXSubrole").flatMap(asString) ?? "" }
        return all.first { sub($0) == "AXStandardWindow" } ?? all.first { sub($0) == "AXDialog" } ?? all.first
    }
    static func role(_ el: AXUIElement) -> String { attr(el, "AXRole").flatMap(asString) ?? "" }
    /// A field Tact never types into. A password field: native ones have the role, web ones (an
    /// <input type=password>) the subrole. Or a text field whose label or placeholder reads like a
    /// password, PIN, card security code or one-time code (many web code boxes are plain text fields).
    static func isSecure(_ el: AXUIElement) -> Bool {
        let r = role(el), sub = attr(el, "AXSubrole").flatMap(asString) ?? ""
        if r == "AXSecureTextField" || sub == "AXSecureTextField" { return true }
        // Text entry only (a "Forgot password?" link or a "Search passwords" box is fine).
        guard ["AXTextField", "AXTextArea", "AXComboBox"].contains(r), sub != "AXSearchField" else { return false }
        let names = ["AXTitle", "AXDescription", "AXPlaceholderValue", "AXHelp"].compactMap { attr(el, $0).flatMap(asString) }
            + [linkedLabel(el)].compactMap { $0 }
        return names.contains(where: looksLikePassword)
    }

    /// Whole words only: "PIN" and "Passcode" count, "Pinned" and "Spinner" don't.
    static let passwordWords: Set<String> = [
        "password", "passwd", "passcode", "passphrase", "pin", "cvv", "cvv2", "cvc", "cvc2", "csc", "otp", "totp", "2fa",
        "passwort", "kennwort", "contrasena", "senha", "wachtwoord", "losenord", "adgangskode", "salasana",
    ]
    static let passwordPhrases: [[String]] = [
        ["one", "time", "code"], ["verification", "code"], ["security", "code"], ["authentication", "code"],
        ["auth", "code"], ["login", "code"], ["sign", "in", "code"], ["mot", "de", "passe"],
    ]
    /// Whether a field's label or placeholder reads like a password, passcode, PIN, card code or one-time code.
    static func looksLikePassword(_ label: String) -> Bool {
        let words = label.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: Locale(identifier: "en_US_POSIX"))
            .split(whereSeparator: { !$0.isLetter && !$0.isNumber }).map(String.init)
        if words.contains(where: passwordWords.contains) { return true }
        return passwordPhrases.contains { p in
            words.count >= p.count && (0...(words.count - p.count)).contains { Array(words[$0..<($0 + p.count)]) == p }
        }
    }

    /// Whether the field that has keyboard focus is one Tact never types into: in the app keys go to
    /// when one is pinned (out of sight), else in whichever app has focus. Also true while macOS
    /// Secure Input is on for the app the keys would go to: a sudo or ssh password prompt in Terminal,
    /// and some Electron and web password boxes, turn it on without showing a password field.
    static func focusedIsSecure(pid: pid_t? = nil) -> Bool {
        let front = NSWorkspace.shared.frontmostApplication?.processIdentifier
        if secureInputBlocks([pid, front].compactMap { $0 }) { return true }
        let root = pid.map { AXUIElementCreateApplication($0) } ?? AXUIElementCreateSystemWide()
        guard let v = attr(root, "AXFocusedUIElement"), let el = asElement(v) else { return false }
        return isSecure(el)
    }

    /// Secure Input is on and was turned on by one of these apps. macOS names the app that holds it
    /// (its responsible app: Terminal for a sudo prompt) in the session's kCGSSessionSecureInputPID, so
    /// a stray app holding it elsewhere doesn't block typing here. If it's on but no app is named, the
    /// answer is yes: better to ask the person to type than to type into a password prompt.
    static func secureInputBlocks(_ pids: [pid_t]) -> Bool {
        guard IsSecureEventInputEnabled() else { return false }
        guard let d = CGSessionCopyCurrentDictionary() as? [String: Any],
              let holder = (d["kCGSSessionSecureInputPID"] as? NSNumber)?.int32Value, holder > 0 else { return true }
        return pids.contains(holder)
    }
    static let secureRefusal = "that is a password field, and Tact never types passwords. Type it yourself, then tell me to go on"
    static func valueString(_ el: AXUIElement) -> String? {
        guard let v = attr(el, "AXValue") else { return nil }
        if let s = v as? String { return s }
        if let n = v as? NSNumber { return n.stringValue }
        return nil
    }
    static func title(_ el: AXUIElement) -> String {
        for k in ["AXTitle", "AXValue", "AXDescription"] {
            if let s = attr(el, k).flatMap(asString)?.trimmingCharacters(in: .whitespacesAndNewlines), !s.isEmpty { return s }
        }
        return ""
    }
    @discardableResult static func focus(_ el: AXUIElement) -> Bool {
        AXUIElementSetAttributeValue(el, "AXFocused" as CFString, kCFBooleanTrue) == .success
    }
    static func setValue(_ el: AXUIElement, _ value: String) -> Bool {
        if isSecure(el) { return false }
        var settable: DarwinBoolean = false
        guard AXUIElementIsAttributeSettable(el, "AXValue" as CFString, &settable) == .success, settable.boolValue else { return false }
        return AXUIElementSetAttributeValue(el, "AXValue" as CFString, value as CFString) == .success
    }
    static func press(_ el: AXUIElement) -> Bool {
        pressWent(AXUIElementPerformAction(el, "AXPress" as CFString))
    }
    /// Descendants with one of these roles, breadth first, at most `limit` nodes looked at.
    static func descendants(_ root: AXUIElement, roles: Set<String>, limit: Int = 400) -> [AXUIElement] {
        var out: [AXUIElement] = [], queue = [root], head = 0
        while head < queue.count, head < limit {
            let n = queue[head]; head += 1
            if head > 1, roles.contains(role(n)) { out.append(n) }
            queue.append(contentsOf: children(n))
        }
        return out
    }

    private static func lookup(_ id: String) throws -> AXUIElement {
        guard id.hasPrefix("e"), let n = Int(id.dropFirst()) else { throw HelperError("bad element id \(id)") }
        lock.lock(); defer { lock.unlock() }
        guard n >= 1, n <= refs.count else { throw HelperError("unknown element \(id)") }
        return refs[n - 1]
    }

    // MARK: walk

    private static func walk(_ root: AXUIElement, clip: CGRect?, into out: inout [(Element, AXUIElement)],
                             texts: inout [String]) {
        let t0 = Date()
        var queue: [(AXUIElement, Int)] = [(root, 0)]
        var head = 0
        while head < queue.count {
            let (node, depth) = queue[head]
            head += 1
            if head > maxNodes || Date().timeIntervalSince(t0) > timeBudget { break }
            guard let vals = multi(node) else { continue }
            let role = vals[I.role].flatMap(asString) ?? ""
            if var e = element(vals, clip: clip) {
                // A control with no name of its own (a web slider or checkbox): use the label linked
                // to it (<label for>, AXTitleUIElement), so "the volume slider" can be found by name.
                if e.label.isEmpty, ["Slider", "CheckBox", "RadioButton", "PopUpButton", "ComboBox", "TextField", "TextArea", "Incrementor", "Switch"].contains(e.role),
                   let n = linkedLabel(node) { e.label = clip80(n, 80) }
                out.append((e, node))
            }
            else if role == "AXStaticText", texts.count < 400,
                    let s = [vals[I.value], vals[I.title], vals[I.desc]].lazy.compactMap({ $0.flatMap(asString)?
                        .trimmingCharacters(in: .whitespacesAndNewlines) }).first(where: { !$0.isEmpty }),
                    s.count > 2 || Int(s) == nil, // bare numbers (calendar grids) would crowd out the rest
                    let f = frame(vals[I.pos], vals[I.size]), clip.map({ $0.contains(CGPoint(x: f.midX, y: f.midY)) }) ?? true {
                texts.append(clip80(s, 160))
            }
            if depth < maxDepth, !skipChildren.contains(role),
               let kids = vals[I.children] as? [AXUIElement] {
                for k in kids { queue.append((k, depth + 1)) }
            }
        }
    }

    static func linkedLabel(_ node: AXUIElement) -> String? {
        var ref: CFTypeRef?
        guard AXUIElementCopyAttributeValue(node, kAXTitleUIElementAttribute as CFString, &ref) == .success,
              let r = ref, CFGetTypeID(r) == AXUIElementGetTypeID() else { return nil }
        let label = r as! AXUIElement
        for attr in [kAXValueAttribute, kAXTitleAttribute, kAXDescriptionAttribute] {
            var v: CFTypeRef?
            if AXUIElementCopyAttributeValue(label, attr as CFString, &v) == .success,
               let s = (v as? String)?.trimmingCharacters(in: .whitespacesAndNewlines), !s.isEmpty { return s }
        }
        return nil
    }

    private static func element(_ v: [CFTypeRef?], clip: CGRect?) -> Element? {
        let role = v[I.role].flatMap(asString) ?? ""
        // Static text that describes itself (Calendar's event blocks: "Lunch. Starts on …") is
        // something to click on, not just words: list it as an element.
        let describedText = role == "AXStaticText" && (v[I.desc].flatMap(asString)?.count ?? 0) > 20
        guard actionable.contains(role) || describedText, let f = frame(v[I.pos], v[I.size]), f.width >= 2, f.height >= 2 else { return nil }
        // Scrolled-away elements cannot be clicked: keep only centres inside the window.
        if let c = clip, !c.contains(CGPoint(x: f.midX, y: f.midY)) { return nil }
        func text(_ i: Int) -> String? {
            guard let s = v[i].flatMap(asString)?.trimmingCharacters(in: .whitespacesAndNewlines), !s.isEmpty else { return nil }
            return s
        }
        let label = text(I.title) ?? text(I.desc) ?? text(I.placeholder) ?? ""
        // Rows and cells with no text of their own are containers (Finder lists, tables): their
        // named child is listed instead, and the empty ones would use up the element budget.
        if (role == "AXRow" || role == "AXCell"), label.isEmpty, text(I.value) == nil { return nil }
        let secure = role == "AXSecureTextField"
        return Element(
            id: "", role: String(role.dropFirst(2)), label: clip80(label, 80),
            value: secure ? nil : text(I.value).map { clip80($0, 120) }
                ?? ((role == "AXCheckBox" || role == "AXRadioButton") ? (v[I.value] as? NSNumber).map { $0.intValue == 1 ? "checked" : "unchecked" } : nil),
            frame: f,
            disabled: (v[I.enabled] as? Bool) == false,
            focused: (v[I.focused] as? Bool) == true,
            // Which rows of a list are selected: what Delete or Return would act on (a yes is tied to it).
            selected: v.count > I.selected && ["AXRow", "AXCell", "AXOutlineRow"].contains(role) && (v[I.selected] as? Bool) == true)
    }

    // MARK: CF helpers

    private static func multi(_ el: AXUIElement) -> [CFTypeRef?]? {
        var out: CFArray?
        guard AXUIElementCopyMultipleAttributeValues(el, attrs, AXCopyMultipleAttributeOptions(rawValue: 0), &out) == .success,
              let arr = out as? [CFTypeRef] else { return nil }
        // A missing attribute comes back as an AXValue holding an AXError.
        return arr.map { v in
            if CFGetTypeID(v) == AXValueGetTypeID(), AXValueGetType(v as! AXValue) == .axError { return nil }
            return v
        }
    }

    static func attr(_ el: AXUIElement, _ name: String) -> CFTypeRef? {
        var v: CFTypeRef?
        return AXUIElementCopyAttributeValue(el, name as CFString, &v) == .success ? v : nil
    }

    private static func children(_ el: AXUIElement) -> [AXUIElement] {
        attr(el, "AXChildren") as? [AXUIElement] ?? []
    }

    static func asElement(_ v: CFTypeRef) -> AXUIElement? {
        CFGetTypeID(v) == AXUIElementGetTypeID() ? (v as! AXUIElement) : nil
    }
    static func asString(_ v: CFTypeRef) -> String? { v as? String }

    static func frame(_ pos: CFTypeRef?, _ size: CFTypeRef?) -> CGRect? {
        guard let pos, let size, CFGetTypeID(pos) == AXValueGetTypeID(), CFGetTypeID(size) == AXValueGetTypeID() else { return nil }
        var p = CGPoint.zero, s = CGSize.zero
        guard AXValueGetValue(pos as! AXValue, .cgPoint, &p), AXValueGetValue(size as! AXValue, .cgSize, &s) else { return nil }
        return CGRect(origin: p, size: s)
    }

    private static func clip80(_ s: String, _ n: Int) -> String {
        let s = s.replacingOccurrences(of: "\n", with: " ")
        return s.count <= n ? s : String(s.prefix(n)) + "…"
    }
}
