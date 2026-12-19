// highlight: a native ring drawn around a target, over everything (full-screen apps and every
// display included), click-through, and never part of our own screen capture.
//
// One borderless transparent window per display, created at start (so ScreenCaptureKit lists
// the helper as an app and observe's filter can exclude it), shown on demand, faded out.

import AppKit

/// AppKit would pull a window back onto the main screen; ours must sit exactly on its display.
final class RingWindow: NSWindow {
    override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect { frameRect }
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
}

/// Draws everything on one display, animated by time: rings grow in (180 ms), hold and fade
/// out (last 300 ms); click ripples expand and fade (400 ms).
final class RingView: NSView {
    struct Ring { var rect: NSRect; var dot: Bool; var start: Date; var ms: Double }
    struct Ripple { var center: NSPoint; var start: Date }
    var ring: Ring?
    var ripples: [Ripple] = []
    var marks: [Mark] = []
    /// Where the pointer has just been while Tact moved it: a short comet tail (350 ms).
    var trail: [Ripple] = []
    var isIdle: Bool { ring == nil && ripples.isEmpty && marks.isEmpty && trail.isEmpty }
    override var isOpaque: Bool { false }

    /// Drops finished animations; returns whether anything is still showing.
    func prune(_ now: Date) -> Bool {
        if let r = ring, now.timeIntervalSince(r.start) * 1000 >= r.ms { ring = nil }
        ripples.removeAll { now.timeIntervalSince($0.start) >= 0.4 }
        trail.removeAll { now.timeIntervalSince($0.start) >= 0.35 }
        marks.removeAll { $0.ms > 0 && now.timeIntervalSince($0.start) * 1000 >= $0.ms }
        return !isIdle
    }

    override func draw(_ dirty: NSRect) {
        NSColor.clear.set()
        dirty.fill(using: .copy)
        let now = Date()
        if let r = ring {
            let t = now.timeIntervalSince(r.start) * 1000
            let appear = min(1, t / 180)
            let ease = 1 - pow(1 - appear, 3)
            let fade = min(1, max(0, (r.ms - t) / min(300, r.ms)))
            let grow = 10 * (1 - ease) // starts 10 pt larger, settles on the target
            let rect = r.rect.insetBy(dx: -grow, dy: -grow)
            let radius = r.dot ? min(rect.width, rect.height) / 2 : min(10, min(rect.width, rect.height) / 2)
            stroke(NSBezierPath(roundedRect: rect, xRadius: radius, yRadius: radius),
                   alpha: min(ease, fade), fill: r.dot)
        }
        drawMarks(now)
        for (i, d) in trail.enumerated() {
            let age = now.timeIntervalSince(d.start) / 0.35, a = max(0, 1 - age)
            let rad = 2 + 4 * a * Double(i + 1) / Double(max(1, trail.count))
            Highlight.color.withAlphaComponent(0.55 * a).setFill()
            NSBezierPath(ovalIn: NSRect(x: d.center.x - rad, y: d.center.y - rad, width: rad * 2, height: rad * 2)).fill()
        }
        for rp in ripples {
            let p = now.timeIntervalSince(rp.start) / 0.4
            let e = 1 - pow(1 - p, 2)
            let rad = 5 + 21 * e
            let path = NSBezierPath(ovalIn: NSRect(x: rp.center.x - rad, y: rp.center.y - rad, width: rad * 2, height: rad * 2))
            stroke(path, alpha: 1 - p, fill: p < 0.35)
        }
    }

    private func stroke(_ path: NSBezierPath, alpha: Double, fill: Bool) {
        guard alpha > 0.01 else { return }
        path.lineWidth = 3
        NSGraphicsContext.saveGraphicsState()
        let glow = NSShadow()
        glow.shadowColor = Highlight.color.withAlphaComponent(0.9 * alpha)
        glow.shadowBlurRadius = 8
        glow.shadowOffset = .zero
        glow.set()
        if fill { Highlight.color.withAlphaComponent(0.22 * alpha).setFill(); path.fill() }
        Highlight.color.withAlphaComponent(alpha).setStroke()
        path.stroke()
        NSGraphicsContext.restoreGraphicsState()
    }
}

enum Highlight {
    static let color = NSColor(srgbRed: 0xf2 / 255, green: 0xa3 / 255, blue: 0x3a / 255, alpha: 1)
    // Main thread only.
    private static var windows: [CGDirectDisplayID: NSWindow] = [:]

    /// Called once on the main thread at startup.
    static func setUp() {
        for screen in NSScreen.screens { _ = window(for: screen) }
        NotificationCenter.default.addObserver(forName: NSApplication.didChangeScreenParametersNotification,
                                               object: nil, queue: .main) { _ in
            for (_, w) in windows { w.orderOut(nil) }
            windows.removeAll()
            for screen in NSScreen.screens { _ = window(for: screen) }
        }
    }

    static func displayID(_ s: NSScreen) -> CGDirectDisplayID {
        (s.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value ?? CGMainDisplayID()
    }

    private static func window(for screen: NSScreen) -> NSWindow {
        let id = displayID(screen)
        if let w = windows[id] { w.setFrame(screen.frame, display: false); return w }
        let w = RingWindow(contentRect: screen.frame, styleMask: .borderless, backing: .buffered, defer: false)
        w.isOpaque = false
        w.backgroundColor = .clear
        w.hasShadow = false
        w.ignoresMouseEvents = true
        w.level = .statusBar
        w.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        // Keep it out of screenshots by other apps and screencapture (ANTDRIVE_HL_CAPTURABLE=1: tests).
        w.sharingType = ProcessInfo.processInfo.environment["ANTDRIVE_HL_CAPTURABLE"] == "1" ? .readOnly : .none
        w.isReleasedWhenClosed = false
        w.animationBehavior = .none
        w.contentView = RingView(frame: NSRect(origin: .zero, size: screen.frame.size))
        w.setFrame(screen.frame, display: false)
        windows[id] = w
        return w
    }

    static var clickEffects = true
    private static var timer: Timer?

    /// CG top-left global point -> (screen, point local to that screen's window).
    private static func locate(_ p: CGPoint, size: CGSize = .zero) -> (NSScreen, NSRect)? {
        let id = Screen.display(containing: CGRect(origin: p, size: size))
        guard let screen = NSScreen.screens.first(where: { displayID($0) == id }) ?? NSScreen.main else { return nil }
        // Flip against the primary screen (the one at 0,0), then make it window-local.
        let primaryH = NSScreen.screens.first?.frame.height ?? screen.frame.height
        let cocoa = NSRect(x: p.x, y: primaryH - p.y - size.height, width: size.width, height: size.height)
        return (screen, cocoa.offsetBy(dx: -screen.frame.minX, dy: -screen.frame.minY))
    }

    private static func present(_ screen: NSScreen, _ change: (RingView) -> Void) {
        let w = window(for: screen)
        guard let view = w.contentView as? RingView else { return }
        change(view)
        w.alphaValue = 1
        w.setFrame(screen.frame, display: false)
        if ProcessInfo.processInfo.environment["ANTDRIVE_DRAW_SNAPSHOT"] == nil { w.orderFrontRegardless() }
        view.needsDisplay = true
        startTimer()
    }

    /// ~60 fps while anything animates; hides idle windows and stops itself.
    private static func startTimer() {
        guard timer == nil else { return }
        let t = Timer(timeInterval: 1.0 / 60, repeats: true) { _ in
            let now = Date()
            var active = false
            for (_, w) in windows {
                guard let v = w.contentView as? RingView else { continue }
                if v.prune(now) { active = true; v.needsDisplay = true }
                else if w.isVisible { v.needsDisplay = true; w.orderOut(nil) }
            }
            if !active { timer?.invalidate(); timer = nil }
        }
        RunLoop.main.add(t, forMode: .common)
        timer = t
    }

    /// frame: global screen points, top-left origin (AX / CG). Non-blocking.
    static func show(_ frame: CGRect, ms: Int, style: String) {
        DispatchQueue.main.async {
            guard let (screen, local) = locate(frame.origin, size: frame.size) else { return }
            present(screen) { $0.ring = .init(rect: local.insetBy(dx: -4, dy: -4), dot: style == "dot", start: Date(), ms: Double(ms)) }
            if ProcessInfo.processInfo.environment["ANTDRIVE_HL_DEBUG"] == "1" {
                log("highlight display \(displayID(screen)) screen \(screen.frame) ring \(local)")
            }
        }
    }

    /// Teaching marks (Draw.swift). ms 0 keeps them until draw_clear or the next draw with clear.
    static func draw(_ items: [[String: Any]], ms: Int, clear: Bool) {
        DispatchQueue.main.async {
            if clear { removeMarks() }
            let now = Date()
            for it in items {
                guard let shape = Mark.Shape(rawValue: it["shape"] as? String ?? "") else { continue }
                var frame = CGRect.zero
                if let f = it["frame"] as? [NSNumber], f.count == 4 {
                    frame = CGRect(x: f[0].doubleValue, y: f[1].doubleValue, width: f[2].doubleValue, height: f[3].doubleValue)
                } else if let p = (it["at"] ?? it["to"]) as? [NSNumber], p.count == 2 {
                    frame = CGRect(x: p[0].doubleValue - 14, y: p[1].doubleValue - 14, width: 28, height: 28)
                } else { continue }
                guard let (screen, local) = locate(frame.origin, size: frame.size) else { continue }
                var from: NSPoint?
                if let f = it["from"] as? [NSNumber], f.count == 2, let (_, l) = locate(CGPoint(x: f[0].doubleValue, y: f[1].doubleValue)) {
                    from = l.origin
                }
                let mark = Mark(shape: shape, rect: local, from: from, text: it["text"] as? String,
                                step: (it["step"] as? NSNumber)?.intValue, start: now, ms: Double(ms))
                present(screen) { $0.marks.append(mark) }
            }
            // Tests: render the marks offscreen to a PNG instead of looking at the real screen.
            if let out = ProcessInfo.processInfo.environment["ANTDRIVE_DRAW_SNAPSHOT"] {
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) {
                    guard let v = windows.values.compactMap({ $0.contentView as? RingView }).first(where: { !$0.marks.isEmpty }),
                          let rep = v.bitmapImageRepForCachingDisplay(in: v.bounds) else { log("snapshot: no view with marks (\(windows.count) windows)"); return }
                    NSGraphicsContext.saveGraphicsState()
                    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
                    NSColor(white: 0.93, alpha: 1).setFill(); v.bounds.fill()
                    NSGraphicsContext.restoreGraphicsState()
                    v.cacheDisplay(in: v.bounds, to: rep)
                    do { try rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: out)); log("snapshot: \(out)") }
                    catch { log("snapshot: \(error)") }
                }
            }
        }
    }

    static func clearMarks() { DispatchQueue.main.async { removeMarks() } }

    /// Main thread only.
    private static func removeMarks() {
        for (_, w) in windows { (w.contentView as? RingView)?.marks.removeAll(); w.contentView?.needsDisplay = true }
        startTimer()
    }

    /// A dot of the pointer's comet tail while Tact glides it (setting click_effects; not with Reduce motion).
    static func trail(at p: CGPoint) {
        guard clickEffects, !DrawStyle.reduceMotion else { return }
        DispatchQueue.main.async {
            guard let (screen, local) = locate(p) else { return }
            present(screen) { v in v.trail.append(.init(center: local.origin, start: Date())); if v.trail.count > 40 { v.trail.removeFirst(v.trail.count - 40) } }
        }
    }

    /// A short ripple where the helper clicks (setting click_effects).
    static func ripple(at p: CGPoint) {
        guard clickEffects else { return }
        DispatchQueue.main.async {
            guard let (screen, local) = locate(p) else { return }
            present(screen) { $0.ripples.append(.init(center: local.origin, start: Date())) }
        }
    }
}
