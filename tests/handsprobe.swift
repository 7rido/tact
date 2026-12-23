// Small tools for tests/probe_hands.py. Nothing here types or clicks.
//   handsprobe tap <pid> <seconds>   key, modifier and mouse-button events going to that one process
//                                    (a tap on that process only, never the whole session), one JSON line each
//   handsprobe where                 the real pointer, global points (top-left origin)
//   handsprobe topmost <x> <y> <pid> [skip pid...]  "yes" when the frontmost window under that point belongs
//                                    to <pid> (windows of the skipped pids, the pointer itself and
//                                    other click-through system layers aside), else what is there
//   handsprobe nudge                 a scroll of zero lines, not marked as Tact's: what the takeover guard
//                                    must notice as the user (it scrolls nothing)
//   handsprobe warp <x> <y>          puts the pointer at a spot without an event (to undo a test's move)
import AppKit
import CoreGraphics

let a = CommandLine.arguments
func out(_ d: [String: Any]) {
    if let j = try? JSONSerialization.data(withJSONObject: d), let s = String(data: j, encoding: .utf8) { print(s); fflush(stdout) }
}
switch a.count > 1 ? a[1] : "" {
case "tap":
    guard a.count > 3, let pid = pid_t(a[2]), let secs = Double(a[3]) else { exit(2) }
    let types: [CGEventType] = [.keyDown, .keyUp, .flagsChanged, .leftMouseDown, .leftMouseUp, .rightMouseDown, .rightMouseUp]
    let mask = types.reduce(CGEventMask(0)) { $0 | (CGEventMask(1) << $1.rawValue) }
    let cb: CGEventTapCallBack = { _, type, ev, _ in
        out(["type": Int(type.rawValue), "code": Int(ev.getIntegerValueField(.keyboardEventKeycode)), "x": Int(ev.location.x), "y": Int(ev.location.y),
             "flags": Int(ev.flags.rawValue & 0x00FF_0000), "tact": ev.getIntegerValueField(.eventSourceUserData) == 0x414E_5444_5249_5645])
        return Unmanaged.passUnretained(ev)
    }
    guard let tap = CGEvent.tapCreateForPid(pid: pid, place: .headInsertEventTap, options: .listenOnly,
                                            eventsOfInterest: mask, callback: cb, userInfo: nil) else { out(["error": "tap"]); exit(1) }
    CFRunLoopAddSource(CFRunLoopGetCurrent(), CFMachPortCreateRunLoopSource(nil, tap, 0), .commonModes)
    CGEvent.tapEnable(tap: tap, enable: true)
    out(["ready": true])
    CFRunLoopRunInMode(.defaultMode, secs, false)
case "where":
    let p = CGEvent(source: nil)?.location ?? .zero
    out(["x": p.x, "y": p.y])
case "topmost":
    guard a.count > 4, let x = Double(a[2]), let y = Double(a[3]), let pid = Int(a[4]) else { exit(2) }
    let skip = Set(a.dropFirst(5).compactMap { Int($0) })
    let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly], kCGNullWindowID) as? [[String: Any]] ?? []
    for w in list {
        let owner = w[kCGWindowOwnerPID as String] as? Int ?? 0, layer = w[kCGWindowLayer as String] as? Int ?? 0
        guard let b = w[kCGWindowBounds as String] as? [String: Double],
              CGRect(x: b["X"] ?? 0, y: b["Y"] ?? 0, width: b["Width"] ?? 0, height: b["Height"] ?? 0).contains(CGPoint(x: x, y: y)) else { continue }
        if skip.contains(owner) || (w[kCGWindowOwnerName as String] as? String) == "Window Server" || layer > 1000 || layer < 0 { continue }
        if (w[kCGWindowAlpha as String] as? Double ?? 1) < 0.05 { continue }
        // The Dock keeps a click-through window over the whole display; what a click there hits is
        // asked of accessibility below.
        var ids = [CGDirectDisplayID](repeating: 0, count: 16), count: UInt32 = 0
        CGGetActiveDisplayList(16, &ids, &count)
        let whole = ids.prefix(Int(count)).contains { let r = CGDisplayBounds($0); return r.width == b["Width"] && r.height == b["Height"] }
        if (w[kCGWindowOwnerName as String] as? String) == "Dock", whole { continue }
        guard owner == pid else { print("no: \(w[kCGWindowOwnerName as String] as? String ?? "?") (layer \(layer))"); exit(0) }
        // And what a click would hit there, by accessibility's own hit test: the test window too.
        var el: AXUIElement?, hit: pid_t = 0
        if AXUIElementCopyElementAtPosition(AXUIElementCreateSystemWide(), Float(x), Float(y), &el) == .success, let el { AXUIElementGetPid(el, &hit) }
        print(hit == pid_t(pid) ? "yes" : "no: accessibility finds pid \(hit) there"); exit(0)
    }
    print("no: nothing there")
case "nudge":
    guard let e = CGEvent(scrollWheelEvent2Source: nil, units: .line, wheelCount: 1, wheel1: 0, wheel2: 0, wheel3: 0) else { exit(1) }
    e.post(tap: .cghidEventTap)
    out(["nudged": true])
case "warp":
    guard a.count > 3, let x = Double(a[2]), let y = Double(a[3]) else { exit(2) }
    CGWarpMouseCursorPosition(CGPoint(x: x, y: y)); CGAssociateMouseAndMouseCursorPosition(1)
    out(["warped": true])
default:
    print("usage: handsprobe tap|where|topmost|nudge|warp"); exit(2)
}
