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
/// out (last 300 ms), with a soft fill and, when given, a label chip saying what is done there;
/// click ripples expand and fade (400 ms). With Reduce Motion rings appear in place (no growing in).
final class RingView: NSView {
    struct Ring { var rect: NSRect; var dot: Bool; var start: Date; var ms: Double; var label: String? = nil }
    struct Ripple { var center: NSPoint; var start: Date }
    var ring: Ring?
    var ripples: [Ripple] = []
    var marks: [Mark] = []
    /// Where the pointer has just been while Tact moved it: a short comet tail (350 ms).
    var trail: [Ripple] = []
    /// Tact's own pointer, when the user keeps theirs (Hands.keepPointer): it slides from where Tact
    /// last pointed to the spot it clicks (160 ms), stays a moment and fades (gone after 1.6 s).
    struct Ghost { var from: NSPoint?; var to: NSPoint; var start: Date }
    var ghost: Ghost?
    static let ghostSlide = 0.16, ghostLife = 1.6
    var isIdle: Bool { ring == nil && ripples.isEmpty && marks.isEmpty && trail.isEmpty && ghost == nil }
    /// Tact's own cursor is on this display (LiquidCursor.swift): the window stays up, without redrawing.
    var hostsCursor: Bool { subviews.contains { ($0 as? CursorView)?.keepsWindow == true } }
    override var isOpaque: Bool { false }

    /// Drops finished animations; returns whether anything is still showing.
    func prune(_ now: Date) -> Bool {
        if let r = ring, now.timeIntervalSince(r.start) * 1000 >= r.ms { ring = nil }
        ripples.removeAll { now.timeIntervalSince($0.start) >= 0.4 }
        trail.removeAll { now.timeIntervalSince($0.start) >= 0.35 }
        if let g = ghost, now.timeIntervalSince(g.start) >= Self.ghostLife { ghost = nil }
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
            let calm = DrawStyle.reduceMotion
            let grow = calm ? 0 : 10 * (1 - ease) // starts 10 pt larger, settles on the target
            let rect = r.rect.insetBy(dx: -grow, dy: -grow)
            let radius = r.dot ? min(rect.width, rect.height) / 2 : min(10, min(rect.width, rect.height) / 2)
            let a = calm ? min(1, t / 120) * fade : min(ease, fade)
            let path = NSBezierPath(roundedRect: rect, xRadius: radius, yRadius: radius)
            if !r.dot { Highlight.color.withAlphaComponent(0.10 * a).setFill(); path.fill() } // a soft wash over the target
            stroke(path, alpha: a, fill: r.dot)
            if let label = r.label { chip(label, near: r.rect, alpha: a) }
        }
        drawMarks(now)
        for (i, d) in trail.enumerated() {
            let age = now.timeIntervalSince(d.start) / 0.35, a = max(0, 1 - age)
            let rad = 2 + 4 * a * Double(i + 1) / Double(max(1, trail.count))
            Highlight.color.withAlphaComponent(0.55 * a).setFill()
            NSBezierPath(ovalIn: NSRect(x: d.center.x - rad, y: d.center.y - rad, width: rad * 2, height: rad * 2)).fill()
        }
        if let g = ghost { drawGhost(g, now) }
        for rp in ripples {
            let p = now.timeIntervalSince(rp.start) / 0.4
            let e = 1 - pow(1 - p, 2)
            let rad = 5 + 21 * e
            let path = NSBezierPath(ovalIn: NSRect(x: rp.center.x - rad, y: rp.center.y - rad, width: rad * 2, height: rad * 2))
            stroke(path, alpha: 1 - p, fill: p < 0.35)
        }
    }

    /// An arrow pointer in Tact's colour with a white edge, so it can't be taken for the user's own.
    private func drawGhost(_ g: Ghost, _ now: Date) {
        let t = now.timeIntervalSince(g.start)
        let slide = DrawStyle.reduceMotion || g.from == nil ? 1 : min(1, t / Self.ghostSlide)
        let e = 1 - pow(1 - slide, 3)
        let from = g.from ?? g.to
        let tip = NSPoint(x: from.x + (g.to.x - from.x) * e, y: from.y + (g.to.y - from.y) * e)
        let alpha = min(1, max(0, (Self.ghostLife - t) / 0.4))
        guard alpha > 0.01 else { return }
        // The classic arrow, tip at the spot (view coordinates grow upwards, so the body hangs below).
        let k = 1.15
        let pts: [(Double, Double)] = [(0, 0), (0, -17), (4, -13), (7, -20), (10, -19), (7, -12), (12, -12)]
        let path = NSBezierPath()
        for (i, q) in pts.enumerated() {
            let v = NSPoint(x: tip.x + q.0 * k, y: tip.y + q.1 * k)
            if i == 0 { path.move(to: v) } else { path.line(to: v) }
        }
        path.close()
        path.lineJoinStyle = .round
        NSGraphicsContext.saveGraphicsState()
        let sh = NSShadow(); sh.shadowColor = NSColor(white: 0, alpha: 0.45 * alpha); sh.shadowBlurRadius = 3; sh.shadowOffset = NSSize(width: 0, height: -1); sh.set()
        Highlight.color.withAlphaComponent(alpha).setFill(); path.fill()
        NSGraphicsContext.restoreGraphicsState()
        path.lineWidth = 1.5
        NSColor.white.withAlphaComponent(alpha).setStroke(); path.stroke()
    }

    /// The words for a ring, in a small capsule just below it (above it near a display's bottom),
    /// kept on the display.
    private func chip(_ text: String, near r: NSRect, alpha: Double) {
        guard alpha > 0.01 else { return }
        let size = max(12, min(DrawStyle.textSize - 2, 24))
        let attrs: [NSAttributedString.Key: Any] = [.font: NSFont.systemFont(ofSize: size, weight: .semibold),
                                                    .foregroundColor: NSColor(white: 0.08, alpha: alpha)]
        let s = (text as NSString).size(withAttributes: attrs)
        let w = ceil(s.width) + 20, h = ceil(s.height) + 8
        var x = r.midX - w / 2, y = r.minY - 10 - h
        if y < bounds.minY + 4 { y = r.maxY + 10 }
        x = min(max(x, bounds.minX + 6), bounds.maxX - w - 6)
        let box = NSRect(x: x, y: y, width: w, height: h)
        NSGraphicsContext.saveGraphicsState()
        let sh = NSShadow(); sh.shadowColor = NSColor(white: 0, alpha: 0.35 * alpha); sh.shadowBlurRadius = 6; sh.shadowOffset = NSSize(width: 0, height: -1); sh.set()
        (DrawStyle.highContrast ? NSColor.white : Highlight.color).withAlphaComponent(0.96 * alpha).setFill()
        NSBezierPath(roundedRect: box, xRadius: h / 2, yRadius: h / 2).fill()
        NSGraphicsContext.restoreGraphicsState()
        (text as NSString).draw(at: NSPoint(x: box.minX + 10, y: box.minY + (h - s.height) / 2), withAttributes: attrs)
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
                else if w.isVisible && !v.hostsCursor { v.needsDisplay = true; w.orderOut(nil) }
            }
            if !active { timer?.invalidate(); timer = nil }
        }
        RunLoop.main.add(t, forMode: .common)
        timer = t
    }

    /// The layer Tact's own cursor is drawn in on this display (LiquidCursor.swift), with its window up.
    /// Main thread only.
    static func cursorView(on screen: NSScreen) -> CursorView? {
        let w = window(for: screen)
        guard let v = w.contentView as? RingView else { return nil }
        let cv = v.subviews.lazy.compactMap { $0 as? CursorView }.first ?? {
            let c = CursorView(frame: v.bounds); v.addSubview(c); return c
        }()
        cv.frame = v.bounds
        w.alphaValue = 1
        if !w.isVisible, ProcessInfo.processInfo.environment["ANTDRIVE_DRAW_SNAPSHOT"] == nil { w.orderFrontRegardless() }
        return cv
    }

    /// frame: global screen points, top-left origin (AX / CG). Non-blocking.
    static func show(_ frame: CGRect, ms: Int, style: String, label: String? = nil) {
        // A step's target: Tact's own cursor heads there, and while it is out, no box is drawn.
        if LiquidCursor.ring(frame, label: label, ms: ms) { return }
        DispatchQueue.main.async {
            guard let (screen, local) = locate(frame.origin, size: frame.size) else { return }
            present(screen) { $0.ring = .init(rect: local.insetBy(dx: -4, dy: -4), dot: style == "dot", start: Date(), ms: Double(ms), label: label) }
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
        LiquidCursor.ride(p)
        guard clickEffects, !DrawStyle.reduceMotion else { return }
        DispatchQueue.main.async {
            guard let (screen, local) = locate(p) else { return }
            present(screen) { v in v.trail.append(.init(center: local.origin, start: Date())); if v.trail.count > 40 { v.trail.removeFirst(v.trail.count - 40) } }
        }
    }

    /// Tact's own pointer at a spot it clicks while the user keeps theirs (Hands.keepPointer). Shown
    /// whatever click_effects says: it is how the user follows the clicks. It slides from the last spot
    /// Tact pointed at when that was on the same display and the pointer is still showing there.
    private static var lastGhost: (point: CGPoint, at: Date)? // main thread
    static func pointer(at p: CGPoint) {
        if LiquidCursor.pointer(at: p) { return } // Tact's own cursor is out: it shows the click
        DispatchQueue.main.async {
            guard let (screen, local) = locate(p) else { return }
            var from: NSPoint?
            if let l = lastGhost, Date().timeIntervalSince(l.at) < RingView.ghostLife,
               let (s0, l0) = locate(l.point), displayID(s0) == displayID(screen) { from = l0.origin }
            lastGhost = (p, Date())
            present(screen) { $0.ghost = .init(from: from, to: local.origin, start: Date()) }
        }
    }

    /// A short ripple where the helper clicks (setting click_effects).
    static func ripple(at p: CGPoint) {
        if LiquidCursor.click(at: p) { return } // Tact's own cursor shows it, with its own glass ripple (whatever click_effects says)
        guard clickEffects else { return }
        DispatchQueue.main.async {
            guard let (screen, local) = locate(p) else { return }
            present(screen) { $0.ripples.append(.init(center: local.origin, start: Date())) }
        }
    }
}
