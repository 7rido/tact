// The person's own pointer while Tact has it (LiquidCursor.swift): hidden while Tact listens to a command
// or acts, so that Tact's cursor is the only one on screen, then shown again where the person had it.
//
// An app that isn't in front can't hide the pointer with CGDisplayHideCursor alone. The window server
// lets it if its connection has the "SetsCursorInBackground" property (an unofficial call that window
// tools use). It is looked up at run time: if it is missing, the pointer is simply never hidden.
//
// Hide and show are balanced. Only one hide is ever outstanding, and every way out shows it again: a
// task that ends, a stop, the person's own mouse, the helper quitting, and atexit. The window server
// also forgets a hide when the process that made it dies. The person can always take the mouse back:
// a real move of a few points, a click or a scroll shows it at once (TakeoverGuard). Keys never hide it.
//
// For tests, ANTDRIVE_POINTER_DRYRUN=1 counts without hiding, moving or showing anything, and
// ANTDRIVE_POINTER_LOG=<file> notes each hide, show and move in that file.

import AppKit

enum RealPointer {
    private typealias DefaultConnection = @convention(c) () -> Int32
    private typealias SetProperty = @convention(c) (Int32, Int32, CFString, CFTypeRef) -> Int32
    private static let rtld = UnsafeMutableRawPointer(bitPattern: -2)
    private static let connection: DefaultConnection? = {
        _ = dlopen("/System/Library/PrivateFrameworks/SkyLight.framework/SkyLight", RTLD_LAZY)
        return (dlsym(rtld, "_CGSDefaultConnection") ?? dlsym(rtld, "CGSMainConnectionID")).map { unsafeBitCast($0, to: DefaultConnection.self) }
    }()
    private static let setProperty: SetProperty? = (dlsym(rtld, "CGSSetConnectionProperty") ?? dlsym(rtld, "SLSSetConnectionProperty"))
        .map { unsafeBitCast($0, to: SetProperty.self) }
    static let dry = ProcessInfo.processInfo.environment["ANTDRIVE_POINTER_DRYRUN"] == "1"
    private static let logPath = ProcessInfo.processInfo.environment["ANTDRIVE_POINTER_LOG"]
    /// Hiding works on this Mac (a missing call only means "don't hide").
    static var canHide: Bool { dry || (connection != nil && setProperty != nil) }

    private static let lock = NSLock()
    private static var _hidden = false, background = false
    private static var _hides = 0, _shows = 0
    static var hidden: Bool { lock.withLock { _hidden } }
    static var counts: (hides: Int, shows: Int) { lock.withLock { (_hides, _shows) } }

    private static func note(_ what: String) {
        guard let logPath, let h = FileHandle(forWritingAtPath: logPath) ?? {
            FileManager.default.createFile(atPath: logPath, contents: nil); return FileHandle(forWritingAtPath: logPath) }() else { return }
        h.seekToEndOfFile(); h.write((what + "\n").data(using: .utf8)!); try? h.close()
    }

    /// Hides the pointer (once). False if it can't be, or already is.
    @discardableResult static func hide() -> Bool {
        lock.withLock {
            guard !_hidden, canHide else { return false }
            if !dry {
                if !background, let c = connection?(), let set = setProperty {
                    _ = set(c, c, "SetsCursorInBackground" as CFString, kCFBooleanTrue)
                    background = true
                }
                CGDisplayHideCursor(CGMainDisplayID())
            }
            _hidden = true; _hides += 1
            note("hide")
            startWatchdog()
            return true
        }
    }
    /// Shows it again (only if this hid it). Safe from any thread, and to call twice.
    static func show() {
        lock.withLock {
            guard _hidden else { return }
            if !dry { CGDisplayShowCursor(CGMainDisplayID()) }
            _hidden = false; _shows += 1
            note("show")
        }
    }
    // A watchdog: if the helper's main thread stops answering while the pointer is hidden (a hang),
    // nothing else would show it again, so a background timer does. The main thread beats every 0.25 s;
    // after 2 s without a beat the pointer is shown. Started on the first hide, and cheap while shown.
    private static var beat = Date(), watching = false
    private static let watchQueue = DispatchQueue(label: "pointer-watchdog", qos: .userInteractive)
    private static var watchTimer: DispatchSourceTimer?
    static let hangAfter: TimeInterval = 2
    private static func startWatchdog() { // (called with lock held)
        beat = Date()
        guard !watching else { return }
        watching = true
        DispatchQueue.main.async {
            Timer.scheduledTimer(withTimeInterval: 0.25, repeats: true) { _ in lock.withLock { beat = Date() } }
        }
        let t = DispatchSource.makeTimerSource(queue: watchQueue)
        t.schedule(deadline: .now() + 0.5, repeating: 0.5)
        t.setEventHandler {
            let stale = lock.withLock { _hidden && Date().timeIntervalSince(beat) > hangAfter }
            if stale { note("watchdog"); show() }
        }
        t.resume(); watchTimer = t
    }

    /// Moves it, as Tact moves it (a tagged event, so the takeover guard doesn't take it for the person).
    static func move(to p: CGPoint) {
        note("move \(Int(p.x)),\(Int(p.y))")
        if !dry, let ev = try? Hands.mouse(.mouseMoved, p, .left) { Hands.post(ev) }
    }

    // The person's own mouse (TakeoverGuard, any thread): a move adding up to a few points within 0.3 s,
    // a click or a scroll shows the pointer at once, wherever the hardware puts it.
    private static var moved: CGFloat = 0, last: (p: CGPoint, t: Date)?
    static func person(_ type: CGEventType, at p: CGPoint) {
        guard hidden else { last = nil; moved = 0; return }
        if type == .mouseMoved {
            let now = Date()
            if let l = last, now.timeIntervalSince(l.t) < 0.3 { moved += hypot(p.x - l.p.x, p.y - l.p.y) } else { moved = 0 }
            last = (p, now)
            if moved < 3 { return }
        }
        last = nil; moved = 0
        show()
        LiquidCursor.personTookPointer()
    }
}
