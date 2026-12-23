// Takeover guard: real user input during an action batch aborts it.
//
// A listen-only CGEventTap can never block or delay the user's input. (An active
// default tap can freeze all input if Accessibility is revoked while it runs.)
// Our own events carry adMagic in eventSourceUserData and are ignored.
// It also watches for Escape pressed twice within 0.5 s: the global stop gesture,
// since the artifact itself may not register Escape as a shortcut.

import CoreGraphics
import Foundation

enum TakeoverGuard {
    private static var state: HelperState!
    private static var lastEscape = Date.distantPast
    static var tap: CFMachPort?
    // Mouse movement only counts once it adds up to a real move: a resting hand, a jittery mouse
    // or a cursor parked on a screen edge (Universal Control) sends stray tiny moves that stopped
    // tasks for no reason. Clicks, keys and scrolls count at once.
    private static var lastMove: (p: CGPoint, t: Date)?
    private static var moved: CGFloat = 0
    static let moveThreshold: CGFloat = 24

    static func start(_ s: HelperState) {
        state = s
        let t = Thread {
            guard CGPreflightListenEventAccess() else {
                Out.event("guard_unavailable", ["reason": "input_monitoring_not_granted"])
                return
            }
            let types: [CGEventType] = [.mouseMoved, .leftMouseDown, .rightMouseDown, .leftMouseDragged,
                                        .scrollWheel, .keyDown, .otherMouseDown]
            let mask = types.reduce(CGEventMask(0)) { $0 | (CGEventMask(1) << $1.rawValue) }
            guard let tap = CGEvent.tapCreate(tap: .cghidEventTap, place: .headInsertEventTap, options: .listenOnly,
                                              eventsOfInterest: mask, callback: callback, userInfo: nil) else {
                Out.event("guard_unavailable", ["reason": "tap_create_failed"])
                return
            }
            TakeoverGuard.tap = tap
            let src = CFMachPortCreateRunLoopSource(nil, tap, 0)
            CFRunLoopAddSource(CFRunLoopGetCurrent(), src, .commonModes)
            CGEvent.tapEnable(tap: tap, enable: true)
            CFRunLoopRun()
        }
        t.name = "guard"
        t.start()
    }

    private static let callback: CGEventTapCallBack = { _, type, event, _ in
        if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
            // macOS switches a tap off when its callback was slow once (looking up what a click
            // landed on can be): switch it straight back on.
            if let t = TakeoverGuard.tap { CGEvent.tapEnable(tap: t, enable: true) }
            Out.event("guard_reenabled", [:])
            return Unmanaged.passUnretained(event)
        }
        if event.getIntegerValueField(.eventSourceUserData) == adMagic {
            // Tact moved the pointer itself (a glide, or putting it back after a kept-pointer click):
            // the user's own movement is measured from where it now is, so a resting hand that nudges
            // the mouse right after Tact jumped it isn't taken for a big move. Only the place moves on:
            // what the user's hand has added up so far, and when, stays (a hand grabbing the mouse in
            // the middle of a glide still adds up to a takeover).
            if type == .mouseMoved { lastMove = (event.location, lastMove?.t ?? .distantPast) }
            return Unmanaged.passUnretained(event)
        }
        // The person's own mouse while Tact holds their pointer in its button: shown at once (RealPointer).
        // (In the pointer dry run nothing is really hidden, so the person's real mouse is left out of it
        // and the run is the same whether or not someone uses the Mac; it simulates the takeover instead.)
        if type != .keyDown, !RealPointer.dry { RealPointer.person(type, at: event.location) }

        if type == .keyDown && event.getIntegerValueField(.keyboardEventKeycode) == 53 { // Escape
            let now = Date()
            if now.timeIntervalSince(TakeoverGuard.lastEscape) < 0.5 {
                TakeoverGuard.state.abort = true
                Out.event("stop_requested", ["by": "escape_twice"])
                TakeoverGuard.lastEscape = .distantPast
            } else {
                TakeoverGuard.lastEscape = now
            }
        }
        // "Show me once": the user's own clicks and keys are written down while they demonstrate.
        if Recorder.on { Recorder.handle(type, event) }
        let s = TakeoverGuard.state!
        // Out-of-sight work goes to another app: the user's own typing and pointing take nothing over.
        if Hands.targetPid != nil { return Unmanaged.passUnretained(event) }
        // Background mode never uses the pointer, so the user moving it takes nothing over.
        if type == .mouseMoved && Hands.background { return Unmanaged.passUnretained(event) }
        if type == .mouseMoved {
            let p = event.location, now = Date()
            if let l = lastMove, now.timeIntervalSince(l.t) < 0.6 { moved += hypot(p.x - l.p.x, p.y - l.p.y) } else { moved = 0 }
            lastMove = (p, now)
            if moved < moveThreshold { return Unmanaged.passUnretained(event) }
        }
        if s.guardArmed && s.actRunning && !s.swapAbort() {
            let p = event.location
            Out.event("user_takeover", ["event_type": Int(type.rawValue), "x": p.x, "y": p.y])
        }
        return Unmanaged.passUnretained(event)
    }
}
