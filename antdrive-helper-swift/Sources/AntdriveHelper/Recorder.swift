// "Show me once": watching what the user does, so Antdrive can repeat it.
//
//   record {on: true}   start watching        record {on: false}   stop
//   -> events "demo_step":
//        {kind: "click", button: "left"|"right", count: 1|2, role, label, value?, app, bundle_id, window,
//         rel: [fx, fy]}                 what was clicked, by name; rel = where in its window (0...1)
//        {kind: "type", text}            a run of typed text
//        {kind: "key", text: "cmd+s"}    a shortcut or a named key (Return, Tab, arrows ...)
//        {kind: "scroll", direction, amount}
//        {kind: "hidden", why}           something happened that is deliberately not recorded
//
// It rides on the takeover guard's listen-only event tap (Guard.swift), so it can never block or
// delay the user's own input. What it never records:
//   * anything typed while a password field has focus, or while macOS secure input is on
//   * clicks in Antdrive's own windows, and anything in an app hidden by private mode
//   * Antdrive's own actions (they carry adMagic and never reach this code)
// The app stores the steps on this Mac (~/.antdrive/macros.json) and writes them to its local action
// log. They reach Claude only when a later request resembles the lesson and the app hands the steps
// to the planner as a route to follow; an exact repeat by name involves no model at all.

import AppKit
import ApplicationServices
import Carbon.HIToolbox
import Foundation

enum Recorder {
    private static let lock = NSLock()
    private static var _on = false
    static var on: Bool { lock.lock(); defer { lock.unlock() }; return _on }
    private static let queue = DispatchQueue(label: "antdrive.recorder")
    private static var text = ""
    private static var flushTimer: DispatchWorkItem?
    private static var secure = false          // a password field has focus: typing is not recorded
    private static var scroll: (dir: String, amount: Int)?
    private static var hiddenNoted = false
    private static var autoStop: DispatchWorkItem?
    /// Watching never runs on by itself: it ends after this long even if nobody says "done".
    static let maxSeconds = 600.0

    static func start() {
        queue.sync {
            text = ""; scroll = nil; secure = false; hiddenNoted = false
            autoStop?.cancel()
            let w = DispatchWorkItem { if on { stopNow(); Out.event("demo_timeout", ["after_s": maxSeconds]) } }
            autoStop = w
            queue.asyncAfter(deadline: .now() + maxSeconds, execute: w)
        }
        lock.lock(); _on = true; lock.unlock()
    }
    static func stop() { queue.sync { stopNow() } }
    private static func stopNow() { lock.lock(); _on = false; lock.unlock(); autoStop?.cancel(); autoStop = nil; flush() }

    /// Called from the guard's tap for every real (untagged) event while recording.
    static func handle(_ type: CGEventType, _ event: CGEvent) {
        switch type {
        case .leftMouseDown, .rightMouseDown:
            let p = event.location
            let count = Int(event.getIntegerValueField(.mouseEventClickState))
            // Looked up right here, before the click changes what is under the pointer.
            let hit = describe(at: p)
            queue.async {
                flush()
                guard let hit else { return }
                if let why = hit["skip"] as? String { if why != "own" { Out.event("demo_step", ["kind": "hidden", "why": why]) }; return }
                secure = (hit["secure"] as? Bool) == true
                var step = hit; step.removeValue(forKey: "secure")
                step["kind"] = "click"; step["button"] = type == .rightMouseDown ? "right" : "left"; step["count"] = max(1, min(count, 3))
                Out.event("demo_step", step)
            }
        case .keyDown:
            let code = CGKeyCode(event.getIntegerValueField(.keyboardEventKeycode))
            let flags = event.flags
            var len = 0
            var buf = [UniChar](repeating: 0, count: 8)
            event.keyboardGetUnicodeString(maxStringLength: 8, actualStringLength: &len, unicodeString: &buf)
            let chars = String(utf16CodeUnits: buf, count: len)
            let secureInput = IsSecureEventInputEnabled()
            queue.async { key(code, flags, chars, secureInput: secureInput) }
        case .scrollWheel:
            let dy = event.getIntegerValueField(.scrollWheelEventDeltaAxis1), dx = event.getIntegerValueField(.scrollWheelEventDeltaAxis2)
            guard dy != 0 || dx != 0 else { return }
            let dir = abs(dy) >= abs(dx) ? (dy > 0 ? "up" : "down") : (dx > 0 ? "left" : "right")
            let frontOK = Privacy.allows(NSWorkspace.shared.frontmostApplication?.bundleIdentifier)
            queue.async {
                guard frontOK else { return }
                if !text.isEmpty { flushText() }
                if let s = scroll, s.dir == dir { scroll = (dir, min(s.amount + 1, 50)) } else { flushScroll(); scroll = (dir, 1) }
                scheduleFlush(0.6)
            }
        default: break
        }
    }

    // MARK: keys

    private static let named: [CGKeyCode: String] = [
        36: "Return", 76: "Return", 48: "Tab", 53: "Escape", 51: "BackSpace", 117: "Delete", 115: "Home", 119: "End",
        116: "Page_Up", 121: "Page_Down", 123: "Left", 124: "Right", 125: "Down", 126: "Up", 49: "space",
        122: "F1", 120: "F2", 99: "F3", 118: "F4", 96: "F5", 97: "F6", 98: "F7", 100: "F8", 101: "F9", 109: "F10", 103: "F11", 111: "F12",
    ]
    private static let letters: [CGKeyCode: String] = [
        0: "a", 1: "s", 2: "d", 3: "f", 4: "h", 5: "g", 6: "z", 7: "x", 8: "c", 9: "v", 11: "b", 12: "q", 13: "w", 14: "e", 15: "r",
        16: "y", 17: "t", 31: "o", 32: "u", 34: "i", 35: "p", 37: "l", 38: "j", 40: "k", 45: "n", 46: "m", 18: "1", 19: "2", 20: "3",
        21: "4", 23: "5", 22: "6", 26: "7", 28: "8", 25: "9", 29: "0", 43: ",", 47: ".", 44: "/", 41: ";", 39: "'", 33: "[", 30: "]",
        27: "-", 24: "=", 50: "`", 42: "\\",
    ]

    private static func key(_ code: CGKeyCode, _ flags: CGEventFlags, _ chars: String, secureInput: Bool) {
        // Words typed to Antdrive itself ("done" in its panel) are not part of what is being shown,
        // and nothing typed in an app that private mode hides is written down.
        let front = NSWorkspace.shared.frontmostApplication?.bundleIdentifier
        if Apps.isClaude(front) { return }
        if !Privacy.allows(front) {
            if !hiddenNoted { hiddenNoted = true; Out.event("demo_step", ["kind": "hidden", "why": "typing in an app that private mode hides"]) }
            return
        }
        hiddenNoted = false
        if scroll != nil { flushScroll() }
        if secureInput || secure {
            if text.isEmpty { text = "\u{0}" ; Out.event("demo_step", ["kind": "hidden", "why": "typing in a password field"]) }
            return
        }
        if text == "\u{0}" { text = "" }
        let combo = flags.contains(.maskCommand) || flags.contains(.maskControl)
        if combo || (named[code] != nil && code != 49) {
            // Backspace inside a run of typing just takes the last letter back.
            if !combo, code == 51, !text.isEmpty { text.removeLast(); scheduleFlush(1.2); return }
            flushText()
            var parts: [String] = []
            // cmd first, the order the app's "ask first" rules are written in (cmd+alt+BackSpace).
            if flags.contains(.maskCommand) { parts.append("cmd") }
            if flags.contains(.maskControl) { parts.append("ctrl") }
            if flags.contains(.maskAlternate) { parts.append("alt") }
            if flags.contains(.maskShift) { parts.append("shift") }
            guard let name = named[code] ?? letters[code] else { return }
            parts.append(name)
            Out.event("demo_step", ["kind": "key", "text": parts.joined(separator: "+")])
            return
        }
        guard !chars.isEmpty, chars.unicodeScalars.allSatisfy({ $0.value >= 32 && $0.value != 127 }) else { return }
        // The first letter of a run: make sure it isn't going into a password field reached by Tab.
        if text.isEmpty, focusedIsSecure() { secure = true; text = "\u{0}"; Out.event("demo_step", ["kind": "hidden", "why": "typing in a password field"]); return }
        text += chars
        scheduleFlush(1.2)
    }

    private static func scheduleFlush(_ s: Double) {
        flushTimer?.cancel()
        let w = DispatchWorkItem { flush() }
        flushTimer = w
        queue.asyncAfter(deadline: .now() + s, execute: w)
    }
    private static func flush() { flushText(); flushScroll() }
    private static func flushText() {
        flushTimer?.cancel()
        if text == "\u{0}" { text = ""; return }
        guard !text.isEmpty else { return }
        Out.event("demo_step", ["kind": "type", "text": text]); text = ""
    }
    private static func flushScroll() {
        guard let s = scroll else { return }
        Out.event("demo_step", ["kind": "scroll", "direction": s.dir, "amount": max(1, s.amount / 3)]); scroll = nil
    }

    // MARK: what is under a click

    private static func str(_ el: AXUIElement, _ name: String) -> String? {
        guard let v = AX.attr(el, name) as? String else { return nil }
        let t = v.trimmingCharacters(in: .whitespacesAndNewlines).replacingOccurrences(of: "\n", with: " ")
        return t.isEmpty ? nil : String(t.prefix(80))
    }
    private static func focusedIsSecure() -> Bool {
        let sys = AXUIElementCreateSystemWide()
        AXUIElementSetMessagingTimeout(sys, 0.15)
        guard let f = AX.attr(sys, "AXFocusedUIElement").flatMap(AX.asElement) else { return false }
        return str(f, "AXRole") == "AXSecureTextField" || str(f, "AXSubrole") == "AXSecureTextField"
    }

    /// The thing a click at `p` lands on, by name: the nearest control around it that has one.
    private static func describe(at p: CGPoint) -> [String: Any]? {
        let sys = AXUIElementCreateSystemWide()
        AXUIElementSetMessagingTimeout(sys, 0.2)
        var ref: AXUIElement?
        guard AXUIElementCopyElementAtPosition(sys, Float(p.x), Float(p.y), &ref) == .success, let hit = ref else { return ["skip": "nothing there"] }
        var pid: pid_t = 0
        AXUIElementGetPid(hit, &pid)
        let app = NSRunningApplication(processIdentifier: pid)
        if pid == getpid() || Apps.isClaude(app?.bundleIdentifier) { return ["skip": "own"] }
        if !Privacy.allows(app?.bundleIdentifier) { return ["skip": "a click in an app that private mode hides"] }
        func label(_ e: AXUIElement, role: String) -> String? {
            str(e, "AXTitle") ?? str(e, "AXDescription") ?? (role == "AXSecureTextField" ? nil : (role == "AXStaticText" || role == "AXTextField" || role == "AXCell" || role == "AXRow" ? str(e, "AXValue") : nil))
                ?? str(e, "AXPlaceholderValue")
        }
        // Climb from what was hit to the nearest named control (the text inside a button is not the button).
        var el = hit, chosen: (AXUIElement, String, String)?, firstNamed: (AXUIElement, String, String)?
        for _ in 0..<7 {
            let role = str(el, "AXRole") ?? ""
            if role == "AXWindow" || role == "AXApplication" { break }
            if let l = label(el, role: role) {
                if firstNamed == nil { firstNamed = (el, role, l) }
                if AX.actionable.contains(role) { chosen = (el, role, l); break }
            }
            guard let parent = AX.attr(el, "AXParent").flatMap(AX.asElement) else { break }
            el = parent
        }
        let hitRole = str(hit, "AXRole") ?? ""
        var out: [String: Any] = ["app": app?.localizedName ?? "", "bundle_id": app?.bundleIdentifier ?? ""]
        if let c = chosen ?? firstNamed {
            out["role"] = String(c.1.dropFirst(2)); out["label"] = c.2
        } else { out["role"] = String(hitRole.dropFirst(2)); out["label"] = "" }
        out["secure"] = hitRole == "AXSecureTextField" || (chosen?.1 == "AXSecureTextField")
        if let win = AX.attr(hit, "AXWindow").flatMap(AX.asElement) {
            out["window"] = str(win, "AXTitle") ?? ""
            if let f = AX.frame(AX.attr(win, "AXPosition"), AX.attr(win, "AXSize")), f.width > 1, f.height > 1 {
                out["rel"] = [((p.x - f.minX) / f.width * 10000).rounded() / 10000, ((p.y - f.minY) / f.height * 10000).rounded() / 10000]
            }
        }
        return out
    }
}
