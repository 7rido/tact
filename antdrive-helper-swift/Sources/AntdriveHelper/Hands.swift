// act: runs a batch of actions with the computer-use toolset's semantics.
//   * stop at the first failure; every later action reports notExecuted
//   * a "screenshot" action ends the batch (stopped = "screenshot")
//   * between actions, wait until the screen settles (live stream) instead of a fixed sleep
// Every event posted is tagged with adMagic, so the takeover guard can tell ours apart.

import AppKit
import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

let adMagic: Int64 = 0x414E_5444_5249_5645 // "ANTDRIVE"

enum Hands {
    // Visible cursor: pointer actions glide the real cursor to their target first, so a person can follow.
    // cursorSpeed = ms per 1000 pt of travel (0 = jump, as before); one glide never exceeds maxGlideMs.
    static let defaultCursorSpeed = 120
    static let maxGlideMs = 400.0
    static let glideStepMs = 8.0
    private static let speedLock = NSLock()
    private static var _cursorSpeed = defaultCursorSpeed
    static var cursorSpeed: Int {
        get { speedLock.withLock { _cursorSpeed } }
        set { speedLock.withLock { _cursorSpeed = min(max(newValue, 0), 5000) } }
    }
    /// The user keeps their pointer (setting keep_pointer, off by default): a click at a spot jumps the
    /// real pointer there, clicks, and puts it back where the user had it about 60 ms later, instead of
    /// gliding it over. Tact's own pointer is drawn on the overlay, so the click can still be followed.
    /// Off by default: menus that open on hover (many web sites) close as soon as the pointer leaves,
    /// and the next look would no longer show what the pointer is over. Idea from flashcua.
    private static var _keepPointer = false
    static var keepPointer: Bool {
        get { speedLock.withLock { _keepPointer } }
        set { speedLock.withLock { _keepPointer = newValue } }
    }
    /// Typing in chunks (setting type_chunks, on by default): up to chunkUnits characters per key event
    /// instead of one. Measured on macOS 26.6: 500 characters land exactly, in about a tenth of the time,
    /// in a native field (tests/probe_hands.py, out of sight), and with the window in front in a native
    /// field, a rich text view and a web text area (a one-off check). Not measured in Chromium or
    /// Electron apps: the setting, or a step's one_by_one, goes back to one at a time.
    private static var _typeChunks = true
    static var typeChunks: Bool {
        get { speedLock.withLock { _typeChunks } }
        set { speedLock.withLock { _typeChunks = newValue } }
    }
    static let chunkUnits = 20
    /// Apps that dropped key events carrying several characters (TextEdit typed nothing at all, measured
    /// on an early macOS 26): one character at a time there.
    static let dropsChunks: Set<String> = ["com.apple.textedit"]
    /// Where Tact's last kept-pointer click was: the real pointer went back to the user, but a
    /// left_mouse_down or left_mouse_up that follows means this spot, as it did when the pointer stayed.
    static var tactPointer: CGPoint?
    // Per batch (runBatch runs on one serial queue): speed in use and time spent gliding by the current action.
    static var batchSpeed = defaultCursorSpeed
    /// Background mode (act {background: true}): the user's pointer is never moved or clicked.
    /// Clicks go through accessibility (AXPress, focus, select), scrolling through Page keys,
    /// keys and typing to the app in front as usual. Anything that needs the pointer is refused.
    static var background = false
    /// How the last left_click on an element went: "ax" (AXPress did it) or "click" (a real click). Reported
    /// as the result's "via", so the page learns per app and role which one works (empty: not reported).
    static var lastVia = ""
    static var moveMs = 0.0
    /// Fastest speed (act {fast: true}): no cursor glide, shorter pauses between input events and a
    /// short settle window. Drags keep their human-like timing (web drag-and-drop needs it).
    static var fast = false
    /// Out-of-sight work (act {target_pid}): every event goes to this app only, stamped with its
    /// window, so the user's pointer, keyboard and front app stay theirs. No pointer moves are sent
    /// (a posted move would drag the real pointer along).
    static var targetPid: pid_t? = nil
    static var targetWindow: CGWindowID = 0
    private static var mouseNumber: Int64 = 4000
    /// The covered app currently told "you are active" (see Sky.believeActive), to be told otherwise later.
    static var believing: (pid: pid_t, window: CGWindowID)?
    /// Set when the "you are active" notice could not be sent: clicks at a spot and shortcuts would
    /// then go unanswered in web content while looking fine, so they are refused.
    static var beliefFailed = false
    /// The user really brought the pinned app forward, or really left it: what it believes about
    /// being active is its own again, so the notice (and the spent first click) must be redone.
    static func watchRealActivation() {
        let nc = NSWorkspace.shared.notificationCenter
        for name in [NSWorkspace.didActivateApplicationNotification, NSWorkspace.didDeactivateApplicationNotification] {
            nc.addObserver(forName: name, object: nil, queue: nil) { n in
                guard let app = n.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication else { return }
                actQueue.async { if believing?.pid == app.processIdentifier { believing = nil } }
            }
        }
    }
    static func releaseBelief() {
        guard let b = believing else { return }
        believing = nil
        // Unless the user has really brought that app forward meanwhile: then it IS active.
        if NSWorkspace.shared.frontmostApplication?.processIdentifier != b.pid { Sky.believeActive(false, pid: b.pid, window: b.window) }
    }
    /// Out of sight, a click at a spot can only be aimed with the window stamps; without them it
    /// would land nowhere and still look fine, so it is refused instead.
    static func requireAim() throws {
        guard targetPid != nil else { return }
        guard targetWindow != 0, targetBounds() != nil else { throw HelperError("out of sight: this app has no window to aim at. Use an element, a key or a shortcut") }
        guard Sky.canStamp else { throw HelperError("out of sight: this macOS can't aim clicks at a covered window. Use an element or a key, or turn out of sight off") }
        guard !beliefFailed else { throw HelperError("out of sight: this app can't be told it is active on this macOS, so clicks at a spot may go unanswered. Use an element, or turn out of sight off") }
    }
    /// Dragging files (Finder, the Desktop) starts the system's own drag and drop, which follows the
    /// real pointer: the file would be dropped wherever the user's pointer happens to be.
    static func refuseSystemDrag() throws {
        guard let app = targetApp() else { return }
        if app.bundleIdentifier == "com.apple.finder" {
            throw HelperError("out of sight: dragging files needs the real pointer. Use cmd+c then alt+cmd+v to move a file, or turn out of sight off")
        }
    }
    /// A covered window swallows the first click it gets (it only makes the window "key" for its
    /// app). So that first click is spent here, on the window's top-left corner, where nothing is.
    static func prime() {
        guard let b = targetBounds(), let d = try? mouse(.leftMouseDown, CGPoint(x: b.minX + 3, y: b.minY + 3), .left),
              let u = try? mouse(.leftMouseUp, CGPoint(x: b.minX + 3, y: b.minY + 3), .left) else { return }
        for e in [d, u] { e.setIntegerValueField(.mouseEventClickState, value: 1) }
        post(d); usleep(20_000); post(u); usleep(60_000)
    }
    static func targetApp() -> NSRunningApplication? { targetPid.flatMap { NSRunningApplication(processIdentifier: $0) } }
    static func hasTarget(_ a: [String: Any]) -> Bool { a["coordinate"] != nil || a["element"] != nil || a["point"] != nil }
    /// A pause that Fastest shortens (to `fastUs`).
    static func pause(_ us: useconds_t, fastUs: useconds_t) { usleep(fast ? fastUs : us) }

    static func runBatch(_ actions: [[String: Any]], settleMs: Int, cursorSpeed speed: Int? = nil,
                         state: HelperState) -> [String: Any] {
        batchSpeed = speed.map { min(max($0, 0), 5000) } ?? cursorSpeed
        batchStarted()
        var results: [[String: Any]] = []
        var stopped: String?
        for (index, a) in actions.enumerated() {
            if stopped == nil && state.abort { stopped = state.guardArmed ? "user_takeover" : "aborted" }
            if stopped != nil {
                results.append(["index": index, "ok": false, "error": notExecuted, "ms": 0])
                continue
            }
            let name = a["action"] as? String ?? ""
            if name == "screenshot" {
                results.append(["index": index, "ok": true, "ms": 0])
                stopped = "screenshot"
                continue
            }
            let t = Date()
            moveMs = 0
            do {
                // A password or permission prompt of macOS on screen: no input at all until the person
                // has answered it (SystemPrompts.swift).
                if !SystemPrompts.allowedSteps.contains(name), SystemPrompts.isShowing() {
                    throw HelperError(SystemPrompts.refusal)
                }
                // Password managers and sign-in prompts: never any input, private mode or not, and never opened.
                if !["open_app", "open_url", "wait", "files"].contains(name),
                   Privacy.isAlwaysHidden((targetApp() ?? Apps.userFront())?.bundleIdentifier) {
                    throw HelperError(Privacy.hiddenRefusal)
                }
                if name == "open_app", let n = a["name"] as? String, Privacy.hiddenApp(named: n) {
                    throw HelperError(Privacy.hiddenRefusal)
                }
                // Private mode: no input into an app the user didn't pick (opening an allowed app is fine).
                if Privacy.isOn, !["open_app", "wait", "files"].contains(name), !Privacy.allows((targetApp() ?? Apps.userFront())?.bundleIdentifier) {
                    throw HelperError("private mode: this app isn't shared with Tact")
                }
                if Privacy.isOn, name == "open_app", let n = a["name"] as? String, !Privacy.allows(Apps.resolve(n)?.bundleID) {
                    throw HelperError("private mode: \(n) isn't shared with Tact")
                }
                lastVia = ""
                let output = try perform(name, a, state: state)
                var r: [String: Any] = ["index": index, "ok": true, "ms": Observer.ms(since: t),
                                        "move_ms": Int(moveMs.rounded())]
                if !lastVia.isEmpty { r["via"] = lastVia }
                if name == "open_app" || name == "open_url", let output {
                    r.merge(output) { _, new in new } // front, front_ok, front_ms, resolved
                } else if let output { r["output"] = output }
                // Settle: as soon as the screen is still (or settle_ms passes without a stream).
                if name == "files", (a["op"] as? String) != "open", (a["op"] as? String) != "reveal" {
                    r["settle_ms"] = 0
                } else if targetPid != nil {
                    // The display stream shows what the user is doing, not the covered app: a short fixed pause.
                    let ms = min(max(settleMs, 120), 400)
                    usleep(useconds_t(ms * 1000)); r["settle_ms"] = ms
                } else if Capture.shared.isRunning {
                    r["settle_ms"] = Capture.shared.waitSettled(timeoutMs: fast ? min(max(settleMs, 250), 600) : max(settleMs, 1500),
                                                                stillFor: fast ? 0.06 : Capture.settleAfter) { state.abort }
                } else {
                    usleep(useconds_t(settleMs * 1000))
                }
                results.append(r)
            } catch {
                results.append(["index": index, "ok": false, "error": "\(error)", "ms": Observer.ms(since: t),
                                "move_ms": Int(moveMs.rounded())])
                stopped = "error"
            }
            log("act #\(index) \(name) -> \(results.last?["ok"] ?? false) (\(Observer.ms(since: t)) ms)")
        }
        // Nothing stays held once a batch fails or is stopped: a button left down would turn the user's
        // next move into a drag, a key left down would add itself to what they type. Keys never outlive
        // a batch at all. A button pressed on purpose (left_mouse_down, then left_mouse_up in a later
        // step) may stay down between steps, but not for long (releaseHeldLater).
        // (Not at the end of every batch: the page sends one step per batch, so a press and its release
        // are two batches.)
        if stopped != nil && stopped != "screenshot" { releaseHeld("batch \(stopped!)") } else { releaseHeld("batch end", keysOnly: true); releaseHeldLater() }
        return ["executed": results.filter { $0["ok"] as? Bool == true }.count, "results": results, "stopped": nz(stopped)]
    }

    // MARK: held input

    /// What Tact holds down right now, noted by post() as events go out: mouse buttons and keys, with
    /// the app they went to (out of sight) so the release goes there too.
    private struct Held { var pid: pid_t?; var window: CGWindowID; var at: CGPoint }
    private static let heldLock = NSLock()
    private static var heldButtons: [CGMouseButton: Held] = [:]
    private static var heldKeys: [(code: CGKeyCode, held: Held)] = []
    static let modifierCodes: [CGKeyCode: CGEventFlags] = [55: .maskCommand, 54: .maskCommand, 56: .maskShift, 60: .maskShift,
                                                          58: .maskAlternate, 61: .maskAlternate, 59: .maskControl, 62: .maskControl]
    static var holding: [String: Any] {
        heldLock.withLock { ["buttons": heldButtons.keys.map { Int($0.rawValue) }.sorted(), "keys": heldKeys.map { Int($0.code) }] }
    }

    private static func noteHeld(_ ev: CGEvent) {
        let h = Held(pid: targetPid, window: targetWindow, at: ev.location)
        heldLock.withLock {
            switch ev.type {
            case .leftMouseDown: heldButtons[.left] = h
            case .rightMouseDown: heldButtons[.right] = h
            case .otherMouseDown: heldButtons[.center] = h
            case .leftMouseUp: heldButtons[.left] = nil
            case .rightMouseUp: heldButtons[.right] = nil
            case .otherMouseUp: heldButtons[.center] = nil
            case .keyDown, .keyUp, .flagsChanged:
                let code = CGKeyCode(ev.getIntegerValueField(.keyboardEventKeycode))
                let down = ev.type == .keyDown || (ev.type == .flagsChanged && modifierCodes[code].map { ev.flags.contains($0) } == true)
                heldKeys.removeAll { $0.code == code }
                if down { heldKeys.append((code, h)) }
            default: break
            }
        }
    }

    /// Lets go of every button and key Tact holds (keysOnly: the keys alone), each sent where it was
    /// pressed. Runs on the action queue, or anywhere once that queue is stuck (helper exit).
    static func releaseHeld(_ why: String, keysOnly: Bool = false) {
        let (keys, buttons): ([(code: CGKeyCode, held: Held)], [CGMouseButton: Held]) = heldLock.withLock {
            let k = heldKeys, b = keysOnly ? [:] : heldButtons
            heldKeys = []; if !keysOnly { heldButtons = [:] }
            return (k, b)
        }
        guard !keys.isEmpty || !buttons.isEmpty else { return }
        let saved = (targetPid, targetWindow)
        defer { targetPid = saved.0; targetWindow = saved.1 }
        // Ordinary keys first, then the modifiers, last pressed first.
        let ordered = keys.filter { modifierCodes[$0.code] == nil } + keys.filter { modifierCodes[$0.code] != nil }.reversed()
        var still: CGEventFlags = ordered.reduce([]) { f, k in modifierCodes[k.code].map { f.union($0) } ?? f }
        for k in ordered {
            targetPid = k.held.pid; targetWindow = k.held.window
            if let m = modifierCodes[k.code] { still.remove(m) }
            if let ev = CGEvent(keyboardEventSource: source(), virtualKey: k.code, keyDown: false) { ev.flags = still; post(ev) }
        }
        for (b, h) in buttons {
            targetPid = h.pid; targetWindow = h.window
            let up: CGEventType = b == .left ? .leftMouseUp : b == .right ? .rightMouseUp : .otherMouseUp
            // On screen the button comes up where the pointer is now (an up elsewhere would move it).
            if let ev = try? mouse(up, h.pid == nil ? cursor() : h.at, b) { post(ev) }
        }
        log("let go of \(keys.count) key(s) and \(buttons.count) button(s): \(why)")
        Out.event("input_released", ["why": why, "keys": keys.map { Int($0.code) }, "buttons": buttons.keys.map { Int($0.rawValue) }])
    }

    /// A button still held 20 s after a batch, with no batch running since: let go of it.
    private static var releaseGeneration = 0
    static func releaseHeldLater(after seconds: Double = 20) {
        guard heldLock.withLock({ !heldButtons.isEmpty }) else { return }
        releaseGeneration += 1
        let g = releaseGeneration
        actQueue.asyncAfter(deadline: .now() + seconds) {
            if g == releaseGeneration, !state.actRunning { releaseHeld("held \(Int(seconds)) s after its step") }
        }
    }
    /// A new batch starts: a pending releaseHeldLater is for an older one.
    static func batchStarted() { releaseGeneration += 1 }

    static let pointerActions: Set<String> = [
        "left_click", "right_click", "middle_click", "double_click", "triple_click",
        "left_click_drag", "mouse_move", "scroll", "stroke",
    ]

    static var lastKeyAt = Date.distantPast
    static let pressable: Set<String> = ["Button", "Link", "CheckBox", "RadioButton", "PopUpButton", "MenuItem",
                                         "MenuButton", "MenuBarItem", "Tab", "DisclosureTriangle", "Switch", "Toggle",
                                         "SegmentedControl", "ColorWell", "Incrementor"]

    static func perform(_ name: String, _ a: [String: Any], state: HelperState) throws -> [String: Any]? {
        // "text" holds held-down modifiers only for pointer actions; for key / type / hold_key it is
        // the keys or the words themselves, so parsing it as modifiers there would always fail.
        let mods = pointerActions.contains(name) ? try modifiers(a["text"] as? String) : []
        if background, let out = try performInBackground(name, a, mods, state) { return out.isEmpty ? nil : out }
        switch name {
        case "left_click":
            // Plain single click on an element: AXPress first (no pointer move, one IPC).
            // Only for controls whose press is their click. A file name in a Finder list (a text
            // field) ignores AXPress: it was neither selected nor brought forward, so the next key
            // (cmd+backspace) acted on something else. Those get a real click. So does a control where the
            // page learned that AXPress does nothing ("prefer_click": true).
            if a["element"] != nil { lastVia = "click" }
            if (a["prefer_click"] as? Bool) != true, let el = a["element"] as? String, a["text"] == nil,
               let role = state.elements.first(where: { $0.id == el })?.role, Self.pressable.contains(role) {
                // Visible cursor: glide to the element first, then press it through accessibility.
                // Keeping the user's pointer: it isn't moved at all; Tact's own pointer shows the press.
                let keep = keepsPointer
                if batchSpeed > 0, !keep, let p = try? resolve(a, state) {
                    try glide(to: p, state)
                    post(try mouse(.mouseMoved, p, .left))
                }
                if (try? AX.press(el)) != nil {
                    lastVia = "ax"
                    if targetPid == nil, let p = try? resolve(a, state) {
                        if keep { Highlight.pointer(at: p) }
                        Highlight.ripple(at: p)
                    }
                    return nil
                }
            }
            try click(resolve(a, state), .left, 1, mods)
        case "right_click": try click(resolve(a, state), .right, 1, mods)
        case "middle_click": try click(resolve(a, state), .center, 1, mods)
        case "double_click": try click(resolve(a, state), .left, 2, mods)
        case "triple_click": try click(resolve(a, state), .left, 3, mods)
        case "left_click_drag":
            let from = try Stroke.screenPoint(a["start_point"]) ?? resolve(["coordinate": a["start_coordinate"] as Any, "element": a["start_element"] as Any], state)
            let to = try resolve(a, state)
            // Optional waypoints ("via": [[x, y], ...]) for drags that must go around something.
            let via = try (a["via"] as? [Any] ?? []).compactMap { try Stroke.point($0, state) }
            if targetPid == nil { tactPointer = nil } // the drag takes the real pointer along
            try Stroke.run([from] + via + [to], ms: (a["duration_ms"] as? NSNumber)?.intValue ?? 450, flags: mods, state: state, drag: true)
        case "stroke":
            if targetPid == nil { tactPointer = nil }
            return try Stroke.perform(a, flags: mods, state: state)
        case "mouse_move":
            // Hovering needs the real pointer there, setting or not: it stays where it is moved.
            let p = try resolve(a, state)
            try glide(to: p, state)
            post(try mouse(.mouseMoved, p, .left))
            tactPointer = nil
        case "left_mouse_down", "left_mouse_up":
            // After a kept-pointer click the press means where Tact clicked, as when the pointer stayed
            // there; a press and release by hand need the real pointer, so it goes there and stays.
            if let p = tactPointer, targetPid == nil {
                post(try mouse(.mouseMoved, p, .left)); usleep(15_000)
                tactPointer = nil
            }
            try post(mouse(name == "left_mouse_down" ? .leftMouseDown : .leftMouseUp, cursor(), .left))
        case "cursor_position":
            let p = cursor(), k = state.toScreen, o = state.origin
            return ["x": ((p.x - o.x) / k).rounded(), "y": ((p.y - o.y) / k).rounded()]
        case "scroll":
            var at: CGPoint?
            if hasTarget(a) {
                let p = try resolve(a, state)
                try glide(to: p, state)
                post(try mouse(.mouseMoved, p, .left))
                usleep(15_000) // let the window under the pointer become the scroll target
                at = p
                if targetPid == nil { tactPointer = nil }
            }
            let n = Int32(min((a["scroll_amount"] as? NSNumber)?.intValue ?? 3, 50))
            let (dx, dy): (Int32, Int32) = switch a["scroll_direction"] as? String {
                case "up": (0, n)
                case "down": (0, -n)
                case "left": (n, 0)
                case "right": (-n, 0)
                default: throw HelperError("scroll_direction must be up, down, left or right")
            }
            if at != nil { try requireAim() }
            guard let ev = CGEvent(scrollWheelEvent2Source: source(), units: .line, wheelCount: 2,
                                   wheel1: dy, wheel2: dx, wheel3: 0) else { throw HelperError("scroll event") }
            ev.flags = mods // [] unless modifiers were asked for: a held key must not leak in
            // Out of sight the pointer isn't there: say where the scroll happens.
            if targetPid != nil { ev.location = at ?? targetCentre() ?? ev.location }
            post(ev)
        case "type":
            guard let text = a["text"] as? String else { throw HelperError("type needs text") }
            // The planned field itself, checked before the click: a window that isn't in front (out of
            // sight) may not report its focused web field, which the check in typeText relies on.
            if let id = a["element"] as? String, let r = try? AX.ref(id), AX.isSecure(r) { throw HelperError(AX.secureRefusal) }
            if hasTarget(a) {
                // Out of sight: focus the field through accessibility when it can be, else a posted click.
                if targetPid != nil, let id = a["element"] as? String, let r = try? AX.ref(id), AX.focus(r) {} else {
                    try click(resolve(a, state), .left, 1, [])
                }
                pause(80_000, fastUs: 35_000)
            }
            if !hasTarget(a) {
                Apps.refocusUserApp()
                // Right after a shortcut that opens a field (Finder's cmd+shift+n, cmd+l, cmd+f),
                // the field may not take keys yet: the first letter was lost ("rchive").
                let since = Date().timeIntervalSince(lastKeyAt)
                let gap = fast ? 0.12 : 0.25
                if since < gap { usleep(useconds_t((gap - since) * 1_000_000)) }
            }
            try typeText(text, state, oneByOne: a["one_by_one"] as? Bool ?? false)
        case "key":
            guard let text = a["text"] as? String else { throw HelperError("key needs text") }
            if targetPid != nil, beliefFailed, text.contains("+") {
                throw HelperError("out of sight: shortcuts need the app to believe it is active, which this macOS didn't allow. Use an element or a menu item, or turn out of sight off")
            }
            Apps.refocusUserApp()
            // Letters one key at a time, or a paste, are typing too: not into a password field.
            // (Tab, Return, arrows and other shortcuts still work there.)
            let parts = text.lowercased().split(separator: "+").map { $0.trimmingCharacters(in: .whitespaces) }
            let shortcut = parts.dropLast().contains { ["cmd", "command", "ctrl", "control", "super", "meta"].contains($0) }
            let last = parts.last ?? ""
            if (shortcut ? last == "v" : (last.count == 1 || last == "space")), AX.focusedIsSecure(pid: targetPid) {
                throw HelperError(AX.secureRefusal)
            }
            defer { lastKeyAt = Date() }
            let n = min(max((a["repeat"] as? NSNumber)?.intValue ?? 1, 1), 100)
            for _ in 0..<n {
                if state.abort { throw HelperError("aborted") }
                try keyCombo(text)
            }
        case "hold_key":
            guard let text = a["text"] as? String else { throw HelperError("hold_key needs text") }
            try pressCombo(parseCombo(text)) { sleepAbortable(seconds(a), state) }
        case "wait":
            sleepAbortable(seconds(a), state)
        case "zoom":
            return try zoom(a, state)
        case "fill", "select":
            return try fill(a, state: state)
        case "menu":
            // A menu item by its path (Menus.swift): ["File", "Export as PDF…"] or "File > Export as PDF…".
            let path = (a["path"] as? [String]) ?? ((a["path"] as? String) ?? "").components(separatedBy: " > ")
            return try Menus.press(path.map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }, pid: targetPid)
        case "files":
            return try Files.perform(a) // Files.swift: the home folder only, nothing deleted, no commands
        case "set_value":
            guard let el = a["element"] as? String, let value = a["value"] as? String else {
                throw HelperError("set_value needs element and value")
            }
            // A password field is refused before anything is done to it (the fallback below
            // would select and replace what the user typed there).
            if let r = try? AX.ref(el), AX.isSecure(r) { throw HelperError(AX.secureRefusal) }
            // Focus first: keys typed next must land in this field, not where focus was before
            // (a date typed after set_value went into Chrome's address bar).
            if let r = try? AX.ref(el) { AX.focus(r) }
            if (try? AX.setValue(el, value)) != nil { return nil }
            try click(resolve(["element": el], state), .left, 1, [])
            usleep(80_000)
            try keyCombo("cmd+a")
            try typeText(value, state)
        case "open_app":
            guard let n = a["name"] as? String else { throw HelperError("open_app needs name") }
            let app = Apps.resolve(n)
            if let app { try run("/usr/bin/open", ["-a", app.url.path]) } else {
                do { try run("/usr/bin/open", ["-a", n]) } catch {
                    // Planners sometimes name a website or a whole phrase as an app.
                    throw HelperError("no app called \"\(n)\" is installed. For a website use open_url with its address; for an app use its exact name")
                }
            }
            var out = Apps.waitFront(bundleID: app?.bundleID, name: app?.name ?? n, state: state)
            out["resolved"] = app?.name ?? n
            return out
        case "open_url":
            guard var u = a["url"] as? String else { throw HelperError("open_url needs url") }
            if u.hasPrefix("file://") {
                // Planners don't know the home folder and write "~", "$HOME" or ".." paths:
                // resolve them to a real, standard path, and refuse a page that isn't there.
                let home = FileManager.default.homeDirectoryForCurrentUser.path
                var p = String(u.dropFirst("file://".count)).removingPercentEncoding ?? ""
                p = p.replacingOccurrences(of: "$HOME", with: home).replacingOccurrences(of: "${HOME}", with: home)
                if let r = p.range(of: "~/") { p = home + "/" + p[r.upperBound...] }
                p = (p as NSString).standardizingPath
                guard FileManager.default.fileExists(atPath: p) else { throw HelperError("no local page at \(p)") }
                u = URL(fileURLWithPath: p).absoluteString
            }
            guard let url = URL(string: u), u.hasPrefix("https://") || u.hasPrefix("http://")
                    // Local web pages too, but never other files (a file URL can run a script).
                    || (u.hasPrefix("file://") && ["html", "htm"].contains(URL(string: u)?.pathExtension.lowercased() ?? "")) else {
                throw HelperError("only http(s) URLs and local .html pages can be opened")
            }
            let browser = NSWorkspace.shared.urlForApplication(toOpen: url).flatMap { Bundle(url: $0) }
            try run("/usr/bin/open", [u])
            return Apps.waitFront(bundleID: browser?.bundleIdentifier,
                                  name: Apps.displayName(browser) ?? "browser", state: state)
        default:
            throw HelperError("unknown action \(name)")
        }
        return nil
    }

    // MARK: targets

    static func resolve(_ a: [String: Any], _ state: HelperState) throws -> CGPoint {
        guard state.hasObservation else { throw HelperError("no observation yet; call observe first") }
        if let id = a["element"] as? String {
            guard let e = state.elements.first(where: { $0.id == id }) else {
                throw HelperError("unknown element \(id) in frame \(state.frameId)")
            }
            return CGPoint(x: e.frame.midX, y: e.frame.midY)
        }
        if let c = a["coordinate"] as? [NSNumber], c.count == 2 {
            return CGPoint(x: state.origin.x + c[0].doubleValue * state.toScreen,
                           y: state.origin.y + c[1].doubleValue * state.toScreen)
        }
        if let p = Stroke.screenPoint(a["point"]) { return p } // global screen points (a zoomed look)
        throw HelperError("this action needs a coordinate or an element")
    }

    // MARK: events

    /// Out of sight, a private source: keys the user is holding right now (shift, cmd) must not
    /// leak into the events sent to the other app.
    static func source() -> CGEventSource? { CGEventSource(stateID: targetPid != nil ? .privateState : .hidSystemState) }

    /// The target app's window on screen (global points), and its middle (where a scroll with no target goes).
    static func targetBounds() -> CGRect? {
        guard targetWindow != 0,
              let list = CGWindowListCopyWindowInfo([.optionIncludingWindow], targetWindow) as? [[String: Any]],
              let b = list.first?[kCGWindowBounds as String] as? [String: Double] else { return nil }
        return CGRect(x: b["X"] ?? 0, y: b["Y"] ?? 0, width: b["Width"] ?? 0, height: b["Height"] ?? 0)
    }
    static func targetCentre() -> CGPoint? { targetBounds().map { CGPoint(x: $0.midX, y: $0.midY) } }

    /// Background mode. Returns nil to let the normal path run (actions that never touch the
    /// pointer), [:] when it handled the action.
    private static func performInBackground(_ name: String, _ a: [String: Any], _ mods: CGEventFlags,
                                            _ state: HelperState) throws -> [String: Any]? {
        let needsPointer = "background mode: this needs the mouse pointer. Use an element, a key or a shortcut instead, or turn background mode off."
        switch name {
        case "left_click":
            guard let id = a["element"] as? String, mods.isEmpty else { throw HelperError(needsPointer) }
            let el = try AX.ref(id)
            if AX.press(el) || AX.focus(el)
                || AXUIElementSetAttributeValue(el, "AXSelected" as CFString, kCFBooleanTrue) == .success {
                return [:]
            }
            throw HelperError("background mode: \(id) can't be pressed, focused or selected without the pointer")
        case "type":
            guard a["coordinate"] == nil else { throw HelperError(needsPointer) }
            if let id = a["element"] as? String {
                guard AX.focus(try AX.ref(id)) else { throw HelperError("background mode: can't focus \(id) to type into it") }
                usleep(80_000)
                var b = a; b.removeValue(forKey: "element")
                return try perform("type", b, state: state) ?? [:]
            }
            return nil
        case "scroll":
            // Page keys scroll the focused view without touching the pointer (5 lines ~ a page).
            let n = max(1, ((a["scroll_amount"] as? NSNumber)?.intValue ?? 3) / 5 + 1)
            let key: String = switch a["scroll_direction"] as? String {
                case "up": "pageup"
                case "down": "pagedown"
                default: throw HelperError("background mode: only up and down scrolling work without the pointer")
            }
            if let id = a["element"] as? String { _ = AX.focus(try AX.ref(id)) }
            for _ in 0..<min(n, 10) { try keyCombo(key); usleep(40_000) }
            return [:]
        case "right_click", "middle_click", "double_click", "triple_click", "left_click_drag",
             "mouse_move", "left_mouse_down", "left_mouse_up", "stroke":
            throw HelperError(needsPointer)
        default:
            return nil
        }
    }

    /// When Tact last posted a pointer event on screen (not out of sight): the pill's dwell press
    /// tells Tact's own pointer resting on a button from the person's.
    private static let postLock = NSLock()
    private static var _lastPointerPostAt = Date.distantPast
    static var lastPointerPostAt: Date { postLock.withLock { _lastPointerPostAt } }
    static let pointerEventTypes: Set<CGEventType> = [.mouseMoved, .leftMouseDown, .leftMouseUp, .leftMouseDragged, .rightMouseDown,
                                                      .rightMouseUp, .rightMouseDragged, .otherMouseDown, .otherMouseUp, .otherMouseDragged]

    static func post(_ ev: CGEvent) {
        ev.setIntegerValueField(.eventSourceUserData, value: adMagic)
        noteHeld(ev)
        if targetPid == nil, pointerEventTypes.contains(ev.type) { postLock.withLock { _lastPointerPostAt = Date() } }
        guard let pid = targetPid else { ev.post(tap: .cghidEventTap); return }
        let mouseTypes: Set<CGEventType> = [.leftMouseDown, .leftMouseUp, .leftMouseDragged, .rightMouseDown, .rightMouseUp,
                                            .rightMouseDragged, .otherMouseDown, .otherMouseUp, .otherMouseDragged, .scrollWheel]
        if ev.type == .mouseMoved { return } // would move the real pointer
        // Where in the window (from its top-left corner): AppKit reads the click's place from this.
        if mouseTypes.contains(ev.type), targetWindow != 0, let b = targetBounds() {
            let p = ev.location
            Sky.stamp(ev, windowPoint: CGPoint(x: p.x - b.minX, y: p.y - b.minY))
        }
        // The window the event is for. Events that come through the window server carry it; one
        // handed straight to an app must too, or AppKit reads the click as "no window" and drops it.
        // (Field 51 holds the event's window number; it has no public name. Measured on macOS 26.6
        // with a covered AppKit window: with it, clicks, right-clicks and drags register while the
        // app stays inactive; without it, none do.)
        if mouseTypes.contains(ev.type), targetWindow != 0, let f = CGEventField(rawValue: 51) {
            ev.setIntegerValueField(f, value: Int64(targetWindow))
        }
        if mouseTypes.contains(ev.type), targetWindow != 0 {
            ev.setIntegerValueField(.mouseEventWindowUnderMousePointer, value: Int64(targetWindow))
            ev.setIntegerValueField(.mouseEventWindowUnderMousePointerThatCanHandleThisEvent, value: Int64(targetWindow))
        }
        ev.postToPid(pid)
    }

    static func mouse(_ type: CGEventType, _ p: CGPoint, _ b: CGMouseButton) throws -> CGEvent {
        guard let ev = CGEvent(mouseEventSource: source(), mouseType: type, mouseCursorPosition: p, mouseButton: b) else {
            throw HelperError("mouse event")
        }
        if targetPid != nil {
            // What a real mouse would report: apps sent events directly look for these.
            let pressed = [.leftMouseDown, .rightMouseDown, .otherMouseDown, .leftMouseDragged, .rightMouseDragged].contains(type)
            ev.setDoubleValueField(.mouseEventPressure, value: pressed ? 1 : 0)
            if [.leftMouseDown, .rightMouseDown, .otherMouseDown].contains(type) { mouseNumber += 1 }
            ev.setIntegerValueField(.mouseEventNumber, value: mouseNumber)
        }
        // No modifiers unless asked for: the source is the HID system state, so a cmd or shift the
        // person happens to hold would otherwise turn a click into a cmd-click (callers set their own).
        ev.flags = []
        return ev
    }

    static func cursor() -> CGPoint { CGEvent(source: nil)?.location ?? .zero }

    /// Glides the cursor from where it is to `p` along an ease-in-out curve (~8 ms per step, at least
    /// 3 steps, at most maxGlideMs). Tagged events, so the takeover guard ignores them; stops on abort.
    static func glide(to p: CGPoint, _ st: HelperState? = nil) throws {
        let speed = Double(batchSpeed)
        let from = cursor()
        let dist = hypot(p.x - from.x, p.y - from.y)
        guard speed > 0, dist >= 2 else { return }
        let t0 = Date()
        defer { moveMs += Date().timeIntervalSince(t0) * 1000 }
        let total = min(dist / 1000 * speed, maxGlideMs)
        let steps = max(3, Int((total / glideStepMs).rounded()))
        // Sleep to each step's deadline (not a fixed pause), so posting overhead doesn't stretch the glide.
        func waitUntil(_ ms: Double) {
            let left = ms - Date().timeIntervalSince(t0) * 1000
            if left > 0 { usleep(useconds_t(left * 1000)) }
        }
        for i in 1..<steps { // the caller posts the final position
            if (st ?? state).abort { throw HelperError("aborted while moving the cursor") }
            let t = Double(i) / Double(steps)
            let e = t < 0.5 ? 4 * t * t * t : 1 - pow(-2 * t + 2, 3) / 2 // ease-in-out cubic
            let q = CGPoint(x: from.x + (p.x - from.x) * e, y: from.y + (p.y - from.y) * e)
            post(try mouse(.mouseMoved, q, .left))
            if i % 2 == 0 { Highlight.trail(at: q) }
            waitUntil(total * t)
        }
        waitUntil(total)
    }

    static func click(_ p: CGPoint, _ b: CGMouseButton, _ count: Int, _ flags: CGEventFlags) throws {
        try requireAim()
        // When Antdrive's own panel has focus (the task was just typed there), the first click in
        // another app's window is spent bringing that window forward and never reaches the page
        // (seen 18 Dec: a "Reset" drawn on a canvas in Safari was not pressed). Give focus back first.
        Apps.refocusUserApp()
        let (down, up): (CGEventType, CGEventType) = switch b {
            case .left: (.leftMouseDown, .leftMouseUp)
            case .right: (.rightMouseDown, .rightMouseUp)
            default: (.otherMouseDown, .otherMouseUp)
        }
        // Keeping the user's pointer: no glide. It jumps to the spot, clicks, and goes back (below);
        // Tact's own pointer travels there on the overlay instead.
        let keep = keepsPointer
        let home = cursor()
        if keep { Highlight.pointer(at: p) } else { try glide(to: p); if targetPid == nil { tactPointer = nil } }
        post(try mouse(.mouseMoved, p, b))
        if targetPid == nil { Highlight.ripple(at: p) }
        // Put back once, after the last click, also when a click fails half way.
        defer { if keep { putBack(home, from: p) } }
        pause(15_000, fastUs: 4_000)
        for n in 1...max(count, 1) {
            let d = try mouse(down, p, b), u = try mouse(up, p, b)
            for ev in [d, u] {
                ev.setIntegerValueField(.mouseEventClickState, value: Int64(n))
                ev.flags = flags // [] unless modifiers were asked for
            }
            post(d); pause(12_000, fastUs: 6_000)
            post(u); pause(30_000, fastUs: count > 1 ? 20_000 : 8_000)
        }
    }

    /// The setting applies: on screen only (out of sight and background mode never move the pointer).
    static var keepsPointer: Bool { keepPointer && targetPid == nil && !background }

    /// After a kept-pointer click: the real pointer goes back where the user had it, ~60 ms after the
    /// click (time for the app to take it). The move is posted like every event of Tact's, so it carries
    /// adMagic: the takeover guard counts the user's own movement from where the pointer lands
    /// (Guard.swift), not from the spot Tact clicked. If the pointer is no longer at the spot, the user
    /// moved it meanwhile: it stays where they put it.
    static func putBack(_ home: CGPoint, from spot: CGPoint) {
        tactPointer = spot
        usleep(60_000)
        let now = cursor()
        guard hypot(now.x - spot.x, now.y - spot.y) < 3, hypot(home.x - spot.x, home.y - spot.y) >= 1,
              let ev = try? mouse(.mouseMoved, home, .left) else { return }
        post(ev)
    }

    static func drag(_ a: CGPoint, _ b: CGPoint) throws {
        post(try mouse(.leftMouseDown, a, .left))
        for i in 1...12 {
            let t = Double(i) / 12
            post(try mouse(.leftMouseDragged, CGPoint(x: a.x + (b.x - a.x) * t, y: a.y + (b.y - a.y) * t), .left))
            usleep(16_000)
        }
        post(try mouse(.leftMouseUp, b, .left))
    }

    /// Typing: unicode key events, one per character. Line breaks are made "\n" first ("\r\n" is one
    /// Character that macOS 26 drops). In chat apps a line break inside the text is the app's new-line
    /// key (shift+Return), so a message of several lines isn't sent line by line. Typing never presses
    /// a real Return: that could send a message or submit a form, which the page asks about before a
    /// `key Return`, not before typed text.
    static func typeText(_ text: String, _ state: HelperState, oneByOne: Bool = false) throws {
        // Checked here, where every typed text passes (type, fill, set_value's fallback): a click
        // can land focus in a password field that wasn't the one planned.
        if AX.focusedIsSecure(pid: targetPid) { throw HelperError(AX.secureRefusal) }
        let app = (targetApp() ?? NSWorkspace.shared.frontmostApplication)?.bundleIdentifier
        let plan = typePlan(text, newline: newlineKey(app))
        // In chunks unless the page or the step asks for one at a time, the setting is off, or the app
        // is known to drop chunks.
        let chunk = oneByOne || !typeChunks || dropsChunks.contains(app?.lowercased() ?? "") ? 1 : chunkUnits
        for (i, step) in plan.enumerated() {
            switch step {
            case .text(let s): try typeChars(s, state, chunk: chunk)
            case .key(let k):
                if state.abort { throw HelperError("aborted while typing") }
                try keyCombo(k)
                // A key can move focus on: look again before typing on.
                if i < plan.count - 1 {
                    pause(40_000, fastUs: 15_000)
                    if AX.focusedIsSecure(pid: targetPid) { throw HelperError(AX.secureRefusal) }
                }
            }
        }
    }

    enum TypeStep: Equatable { case text(String), key(String) }
    /// Chat apps where Return sends: the key that starts a new line in the message instead.
    /// (Messages documents Option-Return; the others take Shift-Return.)
    static let chatNewline: [String: String] = [
        "com.apple.mobilesms": "alt+Return",                // Messages
        "com.tinyspeck.slackmacgap": "shift+Return",        // Slack
        "com.hnc.discord": "shift+Return",                  // Discord
        "net.whatsapp.whatsapp": "shift+Return",            // WhatsApp
        "ru.keepcoder.telegram": "shift+Return",            // Telegram
        "com.tdesktop.telegram": "shift+Return",            // Telegram Desktop
        "com.microsoft.teams2": "shift+Return",             // Microsoft Teams
        "org.whispersystems.signal-desktop": "shift+Return", // Signal
    ]
    static func newlineKey(_ bundleID: String?) -> String? { bundleID.flatMap { chatNewline[$0.lowercased()] } }

    /// What to type: "\r\n" and "\r" become "\n". Outside chat apps (newline nil) that is all: the text,
    /// line breaks included, is typed as characters, as before. In a chat app each line break inside the
    /// text becomes the app's new-line key; one at the very end stays a typed "\n" character, as before
    /// (never a Return key press).
    static func typePlan(_ text: String, newline: String?) -> [TypeStep] {
        let t = text.replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\r", with: "\n")
        guard let newline else { return t.isEmpty ? [] : [.text(t)] }
        let trailing = t.hasSuffix("\n")
        let body = trailing ? String(t.dropLast()) : t
        var out: [TypeStep] = []
        let parts = body.split(separator: "\n", omittingEmptySubsequences: false)
        for (i, p) in parts.enumerated() {
            if !p.isEmpty { out.append(.text(String(p))) }
            if i < parts.count - 1 { out.append(.key(newline)) }
        }
        if trailing {
            if case .text(let last)? = out.last { out[out.count - 1] = .text(last + "\n") } else { out.append(.text("\n")) }
        }
        return out
    }

    /// Unicode typing independent of the keyboard layout, `chunk` UTF-16 units per key event at most
    /// (1: one character per event, as before). A chunk ends on a whole character (an emoji or an accented
    /// letter is never split), and control characters (a line break, a tab) are always typed alone, by the
    /// same one-character event as before: they act on the field (a line break can submit, a tab moves
    /// on), so they behave exactly as they did. Nothing here ever presses Return. Idea from flashcua.
    static func typeChars(_ text: String, _ state: HelperState, chunk: Int = 1) throws {
        for piece in chunks(text, units: chunk) {
            if state.abort { throw HelperError("aborted while typing") }
            let units = Array(piece.utf16)
            for down in [true, false] {
                guard let ev = CGEvent(keyboardEventSource: source(), virtualKey: 0, keyDown: down) else {
                    throw HelperError("keyboard event")
                }
                ev.flags = []
                ev.keyboardSetUnicodeString(stringLength: units.count, unicodeString: units)
                post(ev)
            }
            usleep(piece.count == 1 ? 3_000 : fast ? 2_000 : 4_000)
        }
    }

    /// The pieces typeChars sends: whole characters, at most `units` UTF-16 units each (a character
    /// longer than that alone), control characters alone.
    static func chunks(_ text: String, units: Int) -> [String] {
        var out: [String] = [], cur = "", n = 0
        for ch in text {
            let u = ch.utf16.count
            let control = ch.unicodeScalars.contains { $0.properties.generalCategory == .control || $0.value == 0x2028 || $0.value == 0x2029 }
            if units <= 1 || control {
                if !cur.isEmpty { out.append(cur); cur = ""; n = 0 }
                out.append(String(ch)); continue
            }
            if n + u > units, !cur.isEmpty { out.append(cur); cur = ""; n = 0 }
            cur.append(ch); n += u
        }
        if !cur.isEmpty { out.append(cur) }
        return out
    }

    static func keyEvent(_ code: CGKeyCode, _ flags: CGEventFlags, down: Bool) throws {
        guard let ev = CGEvent(keyboardEventSource: source(), virtualKey: code, keyDown: down) else {
            throw HelperError("keyboard event")
        }
        ev.flags = flags
        post(ev)
    }

    static func keyCombo(_ keys: String) throws {
        try pressCombo(parseCombo(keys)) { pause(10_000, fastUs: 5_000) }
        pause(10_000, fastUs: 6_000) // before the next key (a repeated Tab, arrow or Backspace)
    }

    /// The modifier keys pressed as keys of their own: cmd+shift+z is cmd down, shift down, z down,
    /// z up, shift up, cmd up, each a separate event carrying the modifiers held at that moment. With
    /// the modifiers only written on the z events, some apps ignored the shortcut, and the system could
    /// go on believing a modifier was held. fn stays a flag only: pressed as a key, the Globe key opens
    /// the emoji picker, starts dictation or switches the input source. The modifiers always come up
    /// again, also when the key fails; releaseHeld catches anything left. Idea from flashcua.
    static let modifierKey: [(flag: CGEventFlags, code: CGKeyCode)] = [
        (.maskCommand, 55), (.maskShift, 56), (.maskAlternate, 58), (.maskControl, 59)]
    static func pressCombo(_ c: Combo, whileDown: () -> Void) throws {
        var held: CGEventFlags = c.flags.intersection(.maskSecondaryFn)
        var pressed: [(flag: CGEventFlags, code: CGKeyCode)] = []
        defer {
            for m in pressed.reversed() {
                held.remove(m.flag)
                if let ev = CGEvent(keyboardEventSource: source(), virtualKey: m.code, keyDown: false) { ev.flags = held; post(ev) }
                if m.flag != pressed.first?.flag { pause(3_000, fastUs: 1_500) }
            }
        }
        for f in c.order {
            guard let m = modifierKey.first(where: { $0.flag == f }) else { continue }
            held.insert(f)
            guard let ev = CGEvent(keyboardEventSource: source(), virtualKey: m.code, keyDown: true) else { throw HelperError("keyboard event") }
            ev.flags = held
            post(ev); pressed.append(m)
            pause(4_000, fastUs: 2_000)
        }
        try keyEvent(c.code, held, down: true)
        whileDown()
        try keyEvent(c.code, held, down: false)
    }

    static func modifier(_ s: String) -> CGEventFlags? {
        switch s {
        case "cmd", "command", "meta", "super", "win": .maskCommand
        case "shift": .maskShift
        case "alt", "option", "opt": .maskAlternate
        case "ctrl", "control": .maskControl
        case "fn": .maskSecondaryFn
        default: nil
        }
    }

    static func modifiers(_ text: String?) throws -> CGEventFlags {
        var f: CGEventFlags = []
        for part in (text ?? "").lowercased().split(separator: "+").map({ $0.trimmingCharacters(in: .whitespaces) }) where !part.isEmpty {
            guard let m = modifier(part) else { throw HelperError("unknown modifier \(part)") }
            f.insert(m)
        }
        return f
    }

    /// A shortcut: its key, its modifiers, and the order they were written in (pressed in that order).
    struct Combo { var code: CGKeyCode; var flags: CGEventFlags; var order: [CGEventFlags] }

    /// "Return", "cmd+shift+t", "ctrl+Page_Down" (xdotool names). A single character is the key that
    /// types it on the user's keyboard layout (KeyLayout), else its US ANSI position; named keys are the
    /// same on every layout.
    static func parseCombo(_ keys: String, layout: KeyLayout.Tables? = nil) throws -> Combo {
        var flags: CGEventFlags = []
        var order: [CGEventFlags] = []
        var key: String?, raw0 = ""
        for raw in keys.split(separator: "+").map({ $0.trimmingCharacters(in: .whitespaces) }) {
            let lower = raw.lowercased()
            if let m = modifier(lower) { if !flags.contains(m) { order.append(m) }; flags.insert(m); continue }
            key = lower.count > 1 ? lower.replacingOccurrences(of: "_", with: "").replacingOccurrences(of: "kp", with: "") : lower
            raw0 = raw
        }
        guard let key else { throw HelperError("no key in \(keys)") }
        var code: CGKeyCode?
        if key.count == 1, let ch = key.first {
            let command = flags.contains(.maskCommand)
            code = layout.map { KeyLayout.lookup(ch, in: $0, command: command) } ?? KeyLayout.code(for: ch, command: command)
        }
        guard let c = code ?? keycode(key) else { throw HelperError("unknown key \(raw0)") }
        return Combo(code: c, flags: flags, order: order)
    }

    /// US ANSI key codes (the fallback for characters the user's layout lacks) and the named keys.
    static func keycode(_ k: String) -> CGKeyCode? {
        let letters: [Character: CGKeyCode] = [
            "a": 0, "s": 1, "d": 2, "f": 3, "h": 4, "g": 5, "z": 6, "x": 7, "c": 8, "v": 9, "b": 11, "q": 12,
            "w": 13, "e": 14, "r": 15, "y": 16, "t": 17, "o": 31, "u": 32, "i": 34, "p": 35, "l": 37, "j": 38,
            "k": 40, "n": 45, "m": 46, "1": 18, "2": 19, "3": 20, "4": 21, "5": 23, "6": 22, "7": 26, "8": 28,
            "9": 25, "0": 29, ",": 43, ".": 47, "/": 44, ";": 41, "'": 39, "[": 33, "]": 30, "-": 27, "=": 24,
            "`": 50, "\\": 42,
        ]
        if k.count == 1, let c = letters[k.first!] { return c }
        let named: [String: CGKeyCode] = [
            "enter": 36, "return": 36, "tab": 48, "space": 49, "backspace": 51, "delete": 51, "esc": 53,
            "escape": 53, "forwarddelete": 117, "home": 115, "end": 119, "pageup": 116, "pagedown": 121,
            "left": 123, "right": 124, "down": 125, "up": 126, "f1": 122, "f2": 120, "f3": 99, "f4": 118,
            "f5": 96, "f6": 97, "f7": 98, "f8": 100, "f9": 101, "f10": 109, "f11": 103, "f12": 111,
        ]
        return named[k]
    }

    // MARK: misc

    static func seconds(_ a: [String: Any]) -> Double { min(max((a["duration"] as? NSNumber)?.doubleValue ?? 0, 0), 300) }

    static func sleepAbortable(_ s: Double, _ state: HelperState) {
        let end = Date().addingTimeInterval(s)
        while Date() < end && !state.abort { usleep(20_000) }
    }

    /// Full-resolution crop of an image-pixel region, so small text stays legible.
    static func zoom(_ a: [String: Any], _ state: HelperState) throws -> [String: Any] {
        guard let r = a["region"] as? [NSNumber], r.count == 4 else { throw HelperError("zoom needs region [x0,y0,x1,y1]") }
        let k = state.toScreen
        let x = state.origin.x + r[0].doubleValue * k, y = state.origin.y + r[1].doubleValue * k
        let w = abs(r[2].doubleValue - r[0].doubleValue) * k, h = abs(r[3].doubleValue - r[1].doubleValue) * k
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("antdrive-frames/zoom-\(state.frameId).png")
        // The same filter as every other capture (not screencapture, which shows everything): no Claude
        // app, no password manager, and in private mode only the shared apps.
        let shot = try Capture.shared.grab(rect: CGRect(x: x, y: y, width: w, height: h), maxSide: 8192)
        try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        let data = NSMutableData()
        guard let dest = CGImageDestinationCreateWithData(data, UTType.png.identifier as CFString, 1, nil) else { throw HelperError("png encoder unavailable") }
        CGImageDestinationAddImage(dest, shot.image, nil)
        guard CGImageDestinationFinalize(dest) else { throw HelperError("png encode failed") }
        try (data as Data).write(to: url)
        return ["image_path": url.path]
    }

    static func run(_ exe: String, _ args: [String]) throws {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: exe)
        p.arguments = args
        try p.run()
        p.waitUntilExit()
        guard p.terminationStatus == 0 else { throw HelperError("\(exe) \(args.joined(separator: " ")) failed") }
    }
}
