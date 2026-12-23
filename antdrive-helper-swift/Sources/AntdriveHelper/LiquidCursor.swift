// Tact's own cursor, which buds out of the floating button (the owner's idea, built fresh).
//
// When a task starts, a drop of the button's glass stretches out of it and pinches off: two shapes
// joined by a neck that thins and snaps, then a small wobble. The drop, a piece of the button with a
// little orb inside, is Tact's cursor. It glides to each target on a slight arc (fast in, slow out,
// 180-350 ms by distance), squashes where the real click happens, and waits near the last spot while
// the next step is planned. When the task ends, is stopped or fails, it flies back and merges into the
// button (the goo in reverse), or fades if the button is hidden or on another display. With Reduce
// Motion: a plain fade and slide, with no goo, wobble or squash.
//
// It never holds a step up:
//   * The page names the next steps' targets as their plan lines arrive (pill {cursor: [[x, y], ...]},
//     top-left points; present while the cursor should be out). So the cursor heads for a step's target
//     while the step before it settles and is checked. The ring before a step (highlight) has the last word.
//   * The real click never waits for the drawing. If it comes first, the cursor snaps the rest of the way
//     (50 ms) and squashes there. (Measured with the live probe: see tests/liquidcursor.py.)
//   * When the real pointer glides (the user doesn't keep theirs), the cursor rides it: it is retimed to
//     arrive no later than the pointer. When the user keeps theirs, this cursor is the one that shows,
//     instead of Highlight's ghost arrow.
//
// Drawn with Core Animation on the Highlight overlay of the display it is on, in a layer-backed subview
// (the overlay's own drawing isn't redone). The path is rebuilt on a display link only while something
// moves; while it waits, nothing runs in this process (the orb's pulse is the render server's).

import AppKit
import QuartzCore

/// Tact's cursor on one display's overlay window: frosted glass (the blur of what is behind it, masked
/// to the cursor's shape) under the layers drawn on top, and the action animations beside it.
final class CursorView: NSView {
    let frost = NSVisualEffectView()   // the blur behind the glass, cut to the cursor's outline
    let ink = NSView()                 // above the blur: everything else
    let shape = CALayer()              // the cursor's own layers (they fade with it)
    let body = CAShapeLayer()          // the glass's tint, and while budding or merging the neck to the button
    let rim = CAShapeLayer()           // a light edge, so it shows on dark and light screens alike
    let rimMask = CAShapeLayer()       // keeps the edge off the button's own glass while they are joined
    let glow = CALayer()               // the orb's glow around the core (pulses while it waits)
    let core = CAGradientLayer()       // a small orb inside the drop, in the button's orb colours
    let spec = CAGradientLayer()       // the specular highlight, sliding round the edge as it moves
    let specMask = CAShapeLayer()
    let scan = CAGradientLayer()       // a sweep of light while Tact looks at the screen or waits
    let scanMask = CAShapeLayer()
    let trail = CAShapeLayer()         // glass beads behind it while it drags
    let surface = CAShapeLayer()       // the button's surface rippling where the drop left or came back
    let surfaceEdge = CAShapeLayer()   // (its light edge: the wave only, not the button's own edge)
    let fx = CALayer()                 // the action animations (CursorFX), which outlive the cursor
    var active = false
    var fxUntil: CFTimeInterval = 0
    /// The overlay window stays up while the cursor is out or an action animation plays.
    var keepsWindow: Bool { active || CACurrentMediaTime() < fxUntil }

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        autoresizingMask = [.width, .height]
        layer?.masksToBounds = false
        frost.material = .hudWindow; frost.blendingMode = .behindWindow; frost.state = .active
        frost.appearance = NSAppearance(named: .darkAqua)
        frost.alphaValue = 0
        frost.maskImage = NSImage(size: NSSize(width: 1, height: 1)) // (cut to the outline each frame: never a box)
        addSubview(frost)
        ink.frame = bounds; ink.autoresizingMask = [.width, .height]; ink.wantsLayer = true
        addSubview(ink)
        body.fillRule = .evenOdd
        body.fillColor = NSColor(white: 0.1, alpha: 0.55).cgColor
        body.shadowColor = NSColor.black.cgColor; body.shadowOpacity = 0.3; body.shadowRadius = 3
        body.shadowOffset = CGSize(width: 0, height: -1.5)
        rim.fillColor = nil; rim.lineJoin = .round
        rimMask.fillRule = .evenOdd
        core.type = .radial
        core.startPoint = CGPoint(x: 0.38, y: 0.68); core.endPoint = CGPoint(x: 1.05, y: -0.05)
        core.masksToBounds = true
        glow.shadowOpacity = 0.9; glow.shadowRadius = 4; glow.shadowOffset = .zero
        glow.addSublayer(core)
        spec.colors = [NSColor(white: 1, alpha: 0).cgColor, NSColor(white: 1, alpha: 0.95).cgColor, NSColor(white: 1, alpha: 0).cgColor]
        spec.locations = [0.36, 0.5, 0.64]
        specMask.fillColor = nil; specMask.strokeColor = NSColor.white.cgColor; specMask.lineWidth = 1.8; specMask.lineJoin = .round
        spec.mask = specMask
        scan.colors = [NSColor(white: 1, alpha: 0).cgColor, NSColor(white: 1, alpha: 0.5).cgColor, NSColor(white: 1, alpha: 0).cgColor]
        scan.locations = [-0.4, -0.2, 0]
        scan.startPoint = CGPoint(x: 0, y: 1); scan.endPoint = CGPoint(x: 1, y: 0)
        scanMask.fillRule = .evenOdd
        scan.mask = scanMask
        trail.fillColor = CursorFX.orange.withAlphaComponent(0.6).cgColor
        trail.strokeColor = NSColor(white: 1, alpha: 0.5).cgColor; trail.lineWidth = 0.6
        surface.fillColor = NSColor(white: 0.1, alpha: 0.5).cgColor
        surface.strokeColor = nil
        surfaceEdge.fillColor = nil; surfaceEdge.strokeColor = NSColor(white: 1, alpha: 0.65).cgColor; surfaceEdge.lineWidth = 1.2; surfaceEdge.lineCap = .round
        surface.addSublayer(surfaceEdge)
        for l in [trail, body, glow, rim, spec, scan] as [CALayer] { shape.addSublayer(l) }
        for l in [shape, surface, fx] { ink.layer?.addSublayer(l) }
        shape.opacity = 0
    }
    required init?(coder: NSCoder) { nil }
    override var isFlipped: Bool { false }
    override func hitTest(_ p: NSPoint) -> NSView? { nil }
}

private final class CursorTicker: NSObject {
    @objc func fire(_ link: CADisplayLink) { LiquidCursor.fire(link) }
}

enum LiquidCursor {
    // MARK: entry points (any thread)

    /// The page wants the cursor out (its last pill message had `cursor`). Read by Highlight on any thread.
    private static let lock = NSLock()
    private static var _wanted = false
    static var wanted: Bool { lock.withLock { _wanted } }

    /// pill {state, cursor?, visible?}: `cursor` present (a list, maybe empty) keeps it out and names the
    /// targets to come; a message with a state and no `cursor`, or {visible: false}, sends it home. Other
    /// pill messages (a size, a place, an effect) say nothing about the task and are ignored.
    static func pill(_ a: [String: Any]) {
        if let f = a["fx"] as? String { DispatchQueue.main.async { effect(f) } } // done: a check melts in; fail: a shake
        let list = a["cursor"] as? [Any]
        guard list != nil || a["state"] != nil || (a["visible"] as? Bool) == false else { return }
        let on = list != nil && (a["visible"] as? Bool) != false
        let pts = (list ?? []).compactMap { v -> CGPoint? in
            guard let p = v as? [NSNumber], p.count == 2 else { return nil }
            let x = p[0].doubleValue, y = p[1].doubleValue
            return x.isFinite && y.isFinite ? CGPoint(x: x, y: y) : nil
        }.prefix(4)
        let was = lock.withLock { let w = _wanted; _wanted = on; return w }
        let ptr = (a["pointer"] as? String) == "bubble" && (a["visible"] as? Bool) != false
        DispatchQueue.main.async {
            if on || was { lastWanted = CACurrentMediaTime() }
            on ? setAims(pts.map(cocoa)) : goHome()
            pointerRequest(ptr)
        }
    }

    // MARK: the person's own pointer (RealPointer.swift), main thread

    /// pill {pointer: "bubble"}: while Tact hears a command or acts, the person's pointer is in the
    /// button. It turns into Tact's cursor (the drop glides from where it was into the button), and the
    /// real one is hidden. When Tact is done it comes back out of the button, gliding to where the person
    /// had it, and shows there: never on the last thing Tact clicked. Their own mouse brings it back at
    /// once. Never while the button is hidden, in private mode, or when the person keeps their pointer.
    private static var ptrIn = false, ptrAsked = false, ptrLatch = false, revealing = false
    private static var ptrHome: NSPoint?
    private static var revealWork: DispatchWorkItem?
    private static func pointerRequest(_ asked: Bool) {
        let want = asked && Pill.shared.budSource() != nil && !Privacy.isOn && !Hands.keepPointer && RealPointer.canHide
        if want && !ptrAsked { ptrLatch = false } // (a new command: the person's last takeover is over)
        ptrAsked = want
        if want && !ptrLatch {
            revealWork?.cancel(); revealWork = nil
            if revealing { revealing = false; goHome() }
            if !ptrIn { takePointer() }
        } else if !want && ptrIn && revealWork == nil && !revealing {
            scheduleReveal(after: 0.8)
        }
    }
    private static func takePointer() {
        let p = NSEvent.mouseLocation
        guard RealPointer.hide() else { return }
        ptrIn = true; ptrHome = p
        if phase == .gone && !calm {
            // It turns into Tact's cursor where it is, and flows into the button.
            tip = p; lastTip = p; morph = (1, 1, CACurrentMediaTime(), 0); phase = .out; fade = nil; opacity = 1
            goHome()
        } else if phase != .out { parkPointer() }
    }
    /// The hidden pointer waits in the button (not on the last thing clicked).
    private static func parkPointer() {
        guard ptrIn, !state.actRunning, let src = Pill.shared.budSource() else { return }
        RealPointer.move(to: CGPoint(x: topLeft(src.centre)[0], y: topLeft(src.centre)[1]))
    }
    private static func scheduleReveal(after s: Double) {
        let w = DispatchWorkItem { revealWork = nil; reveal() }
        revealWork = w
        DispatchQueue.main.asyncAfter(deadline: .now() + s, execute: w)
    }
    /// Idle again: out of the button and back to where the person had it, then shown there.
    private static func reveal() {
        guard ptrIn, !ptrAsked else { return }
        if phase != .gone && !revealing { scheduleReveal(after: 0.25); return } // (once it is back in the button)
        let home = ptrHome ?? NSEvent.mouseLocation
        guard !calm, Pill.shared.budSource() != nil else { finishReveal(at: home); return }
        revealing = true
        aims = [home]; startBud()
        // Whatever happens to the glide, the pointer is shown within 2 s.
        DispatchQueue.main.asyncAfter(deadline: .now() + 2) { if revealing { finishReveal(at: home) } }
    }
    private static func finishReveal(at p: NSPoint) {
        revealing = false
        if ptrIn {
            RealPointer.move(to: CGPoint(x: topLeft(p)[0], y: topLeft(p)[1]))
            RealPointer.show()
        }
        ptrIn = false; ptrHome = nil; aims = []
        if phase != .gone { glide = nil; phase = .fading; startFade(to: 0, dur: 0.12); wake() }
    }
    /// The person moved, clicked or scrolled: the pointer is theirs again, where the hardware has it.
    static func personTookPointer() {
        DispatchQueue.main.async {
            revealWork?.cancel(); revealWork = nil
            if revealing { revealing = false; if phase != .gone { phase = .fading; startFade(to: 0, dur: 0.12); wake() } }
            ptrIn = false; ptrHome = nil; ptrLatch = true
        }
    }
    /// The ring before a step (Highlight.show): where this step points, for sure. While the cursor is out
    /// no ring is drawn (the cursor arriving and its action's animation show the spot): true then, and the
    /// ring's words ("Clicking Save") show as a small caption beside the cursor, with no box.
    static func ring(_ frame: CGRect, label: String?, ms: Int) -> Bool {
        guard wanted else { return false }
        DispatchQueue.main.async {
            let p = cocoa(CGPoint(x: frame.midX, y: frame.midY))
            aimNow(p)
            if let label, let h = fxHost(NSPoint(x: p.x + 20, y: p.y - 30)) { CursorFX.caption(in: h.layer, label, at: h.local, ms: Double(ms)) }
        }
        return true
    }
    /// A click while the user keeps their pointer (Highlight.pointer): true when this cursor shows it.
    static func pointer(at p: CGPoint) -> Bool {
        guard wanted else { return false }
        DispatchQueue.main.async { clicked(cocoa(p)) }
        return true
    }
    /// The real pointer on its way, as Tact glides it (Highlight.trail).
    static func ride(_ p: CGPoint) {
        guard wanted else { return }
        DispatchQueue.main.async { riding(cocoa(p)) }
    }
    /// The real click, now (Highlight.ripple): true when this cursor shows it (its own glass ripple).
    static func click(at p: CGPoint) -> Bool {
        guard wanted else { return false }
        DispatchQueue.main.async { clicked(cocoa(p)) }
        return true
    }

    /// An action is about to start (main.swift's act, before the batch runs): its animation plays beside
    /// it. Only what is cheap to know is worked out here, so the action isn't held up.
    static func willAct(_ actions: [[String: Any]], _ st: HelperState) {
        guard wanted, let a = actions.first, let name = a["action"] as? String else { return }
        let at = Hands.hasTarget(a) ? (try? Hands.resolve(a, st)) : nil
        var from: CGPoint?
        if name == "left_click_drag" {
            from = Stroke.screenPoint(a["start_point"]) ?? (try? Hands.resolve(["coordinate": a["start_coordinate"] as Any, "element": a["start_element"] as Any], st))
        }
        let keys = name == "key" || name == "hold_key" ? a["text"] as? String : nil
        let dir = a["scroll_direction"] as? String
        let ms = (a["duration_ms"] as? NSNumber)?.doubleValue ?? 450
        let app = name == "open_app" ? a["name"] as? String : nil
        DispatchQueue.main.async { startAction(name, at: at.map(cocoa), from: from.map(cocoa), keys: keys, dir: dir, ms: ms, app: app) }
    }
    /// The action is over (its batch answered).
    static func didAct() { DispatchQueue.main.async { endAction() } }
    /// Tact looked at the screen (observe): a sweep of light across the cursor.
    static func looked() {
        guard wanted else { return }
        DispatchQueue.main.async { if phase == .out, let v = view, waitShimmer == false { CursorFX.shimmer(v.scan, repeats: 1) } }
    }
    /// For tests and the probe (settings {cursor_fx}): an action's animation without the action, or an
    /// effect ("done", "fail", "look").
    static func demo(_ a: [String: Any]) {
        if let f = a["fx"] as? String {
            if f == "look" { looked() } else { DispatchQueue.main.async { effect(f) } }
            return
        }
        guard wanted, let name = a["action"] as? String else { return }
        let pt = { (k: String) in Stroke.screenPoint(a[k]).map(cocoa) }
        let at = pt("point"), ms = (a["ms"] as? NSNumber)?.doubleValue ?? 600
        DispatchQueue.main.async {
            if let at, !["left_click_drag", "scroll"].contains(name) { aimNow(at) }
            startAction(name, at: at, from: pt("from"), keys: a["text"] as? String, dir: a["scroll_direction"] as? String,
                        ms: (a["duration_ms"] as? NSNumber)?.doubleValue ?? 450, app: a["name"] as? String)
            if name.hasSuffix("click"), let at { DispatchQueue.main.asyncAfter(deadline: .now() + 0.32) { clicked(at) } }
            DispatchQueue.main.asyncAfter(deadline: .now() + ms / 1000) { endAction() }
        }
    }

    // MARK: state (main thread)

    private enum Phase: String { case gone, budding, out, merging, fading }
    private struct Glide { var from: NSPoint; var ctrl: NSPoint; var to: NSPoint; var t0: CFTimeInterval; var dur: Double }
    /// Budding (src -> park) or merging (park = where it set off -> src).
    private struct Bud { var src: NSPoint; var radius: CGFloat; var park: NSPoint; var t0: CFTimeInterval; var dur: Double; var snapped = false }
    private static var phase = Phase.gone
    private static var tip = NSPoint.zero            // where it points, Cocoa global
    private static var glide: Glide?
    private static var bud: Bud?
    private static var aims: [NSPoint] = []          // the page's targets to come
    private static var consumed: NSPoint?            // the spot just clicked (the page's list still starts there)
    private static var target: NSPoint?              // where it is going or waits
    private static var ringAim: NSPoint?             // this step's ring: it wins over the page's guess
    private static var retimedFor: NSPoint?          // the real glide it was last retimed to
    private static var holdUntil: CFTimeInterval = 0 // a click shows before it moves on
    private static var arrivedAt: CFTimeInterval = 0
    private static var morph = (from: 1.0, to: 1.0, t0: 0.0, dur: 0.0) // 0: a round drop, 1: a pointer (a spring)
    private static var snapAt: CFTimeInterval?                   // when the neck snapped (the drop settles after)
    private static var surf: (t0: CFTimeInterval, angle: CGFloat, amp: CGFloat)? // the button's surface ripple
    private static var shakeAt: CFTimeInterval?, homeHold: CFTimeInterval = 0
    private static var lastWanted: CFTimeInterval = -100
    private static var pendingClick: (rings: Int, tint: NSColor, t: CFTimeInterval)?
    private static var typingLayer: CALayer?
    private static var waitShimmer = false
    private static var trailPts: [(p: NSPoint, t: CFTimeInterval)] = [], trailUntil: CFTimeInterval = 0
    private static var specAngle: CGFloat = 2.3
    private static var lastFrostT: CFTimeInterval = 0
    private static var frostLevel: CGFloat = 0, frostBox = CGRect.zero, frostTip = CGPoint.zero
    private static var squashAt: CFTimeInterval?
    private static var wobbleAt: CFTimeInterval?
    private static var fade: (from: Float, to: Float, t0: CFTimeInterval, dur: Double)?
    private static var opacity: Float = 0
    private static var vel = CGVector.zero, lastTip = NSPoint.zero, lastT: CFTimeInterval = 0
    private static var lastClick: (at: NSPoint, t: CFTimeInterval)?
    private static var colors: [CGColor] = [NSColor(srgbRed: 0xf6 / 255, green: 0xa8 / 255, blue: 0x40 / 255, alpha: 1).cgColor,
                                            NSColor(srgbRed: 0xd8 / 255, green: 0x61 / 255, blue: 0x2e / 255, alpha: 1).cgColor]
    private static var view: CursorView?
    private static var hostFrame = NSRect.zero
    private static var link: CADisplayLink?
    private static let ticker = CursorTicker()
    private static var lastFire: CFTimeInterval = 0
    private static var pulsing = false
    // For tests and the probe: frame timing, glide and click timing, the way home.
    private static var intervals: [Double] = [], work: [Double] = []
    private static var lastGlideMs = 0.0, glides = 0
    private static var clicks = 0, late = 0, lateMs = 0.0, earlyMs = 0.0
    private static var lastReturn = ""

    private static var calm: Bool { DrawStyle.reduceMotion }
    /// How long the neck stretches before it snaps, and how long it takes to be drawn back in (seconds).
    private static let budStretch = 0.42, budFly = 0.2, mergeJoin = 0.34
    /// A damped spring's way from 0 to 1 after t seconds (overshooting a little when zeta < 1).
    static func spring(_ t: Double, zeta: Double, omega: Double) -> Double {
        guard t > 0 else { return 0 }
        if zeta >= 1 { return 1 - (1 + omega * t) * exp(-omega * t) }
        let wd = omega * sqrt(1 - zeta * zeta)
        return 1 - exp(-zeta * omega * t) * (cos(wd * t) + zeta * omega / wd * sin(wd * t))
    }
    private static func unit(_ from: NSPoint, _ to: NSPoint) -> CGVector {
        let dx = to.x - from.x, dy = to.y - from.y, n = hypot(dx, dy)
        return n < 1 ? CGVector(dx: -0.7, dy: 0.7) : CGVector(dx: dx / n, dy: dy / n)
    }
    private static var baseR: CGFloat { 6.5 * min(max(Pill.scale, 1), 1.6) }
    /// The body sits below and right of the tip, like an arrow's.
    private static let bodyDir = { let x = 0.42, y = -0.91, n = hypot(x, y); return CGVector(dx: x / n, dy: y / n) }()

    private static func cocoa(_ p: CGPoint) -> NSPoint {
        NSPoint(x: p.x, y: (NSScreen.screens.first?.frame.height ?? 0) - p.y)
    }
    private static func topLeft(_ p: NSPoint) -> [Double] {
        [Double(p.x), Double((NSScreen.screens.first?.frame.height ?? 0) - p.y)]
    }
    private static func dist(_ a: NSPoint, _ b: NSPoint) -> CGFloat { hypot(a.x - b.x, a.y - b.y) }
    private static func lerp(_ a: NSPoint, _ b: NSPoint, _ t: CGFloat) -> NSPoint { NSPoint(x: a.x + (b.x - a.x) * t, y: a.y + (b.y - a.y) * t) }
    private static func screen(of p: NSPoint) -> NSScreen? {
        NSScreen.screens.first { $0.frame.contains(p) } ?? NSScreen.screens.min { dist(p, NSPoint(x: $0.frame.midX, y: $0.frame.midY)) < dist(p, NSPoint(x: $1.frame.midX, y: $1.frame.midY)) }
    }

    // MARK: what happens (main thread)

    private static func setAims(_ pts: [NSPoint]) {
        // The page dropped the step at the head of its list: that step is over, ring and click alike.
        if let h = aims.first, pts.first.map({ dist(h, $0) > 1 }) ?? true { ringAim = nil; consumed = nil }
        aims = pts
        if let src = Pill.shared.budSource() { colors = src.colors.count == 2 ? src.colors : colors }
        switch phase {
        case .gone: startBud()
        case .fading, .merging: comeBack()
        case .budding: break // it goes on once it has pinched off
        case .out: retarget()
        }
    }

    private static func aimNow(_ p: NSPoint) {
        consumed = nil; ringAim = p
        if phase == .gone { aims = [p]; startBud(); return }
        if phase == .fading || phase == .merging { comeBack() }
        if phase == .budding { if bud?.snapped == true { finishBud() } else { aims = [p] + aims.filter { dist($0, p) > 4 }; return } }
        glideTo(p)
    }

    private static func startBud() {
        let now = CACurrentMediaTime()
        consumed = nil; glide = nil; retimedFor = nil; ringAim = nil
        let src = Pill.shared.budSource()
        if let src { colors = src.colors.count == 2 ? src.colors : colors }
        guard let src, !calm else {
            // No button to come out of (or Reduce Motion): it fades in beside the button, or near the pointer.
            tip = src.map { park(from: $0.centre, radius: $0.radius) } ?? NSPoint(x: NSEvent.mouseLocation.x + 26, y: NSEvent.mouseLocation.y - 26)
            phase = .out; morph = (1, 1, now, 0); bud = nil
            startFade(to: 1, dur: 0.18)
            retarget(); wake(); return
        }
        tip = src.centre
        morph = (0, 0, now, 0)
        phase = .budding
        // (The button may still be growing into its working shape: start once it is there.)
        bud = Bud(src: src.centre, radius: src.radius, park: park(from: src.centre, radius: src.radius), t0: now + min(src.settle, 0.25), dur: budStretch + 0.24)
        fade = nil; opacity = 1; snapAt = nil
        wake()
    }

    /// Where it waits beside the button: out from the orb's end of the glass, toward the first target or
    /// the middle of the screen.
    private static func park(from c: NSPoint, radius: CGFloat) -> NSPoint {
        let toward = aims.first ?? screen(of: c).map { NSPoint(x: $0.visibleFrame.midX, y: $0.visibleFrame.midY) } ?? c
        var d = CGVector(dx: toward.x - c.x, dy: toward.y - c.y)
        let n = hypot(d.dx, d.dy)
        d = n < 1 ? CGVector(dx: -0.7, dy: 0.7) : CGVector(dx: d.dx / n, dy: d.dy / n)
        let away = radius + 1.5 * baseR + neck(radius) + 12
        return NSPoint(x: c.x + d.dx * away, y: c.y + d.dy * away)
    }
    /// How far the drop pulls the neck before it snaps: a long, elastic one.
    private static func neck(_ radius: CGFloat) -> CGFloat { 2.6 * baseR + 0.5 * radius }

    private static func finishBud() {
        guard phase == .budding else { return }
        let now = CACurrentMediaTime()
        if bud?.snapped != true { wobbleAt = now; snapAt = now; morph = (morphValue(now), 1, now, 0.3) }
        bud = nil; phase = .out
        retarget()
    }

    /// A new task while it was on its way home: it turns round.
    private static func comeBack() {
        let now = CACurrentMediaTime()
        bud = nil; glide = nil; retimedFor = nil
        phase = .out
        morph = (morphValue(now), 1, now, 0.25)
        if opacity < 1 { startFade(to: 1, dur: 0.15) } else { fade = nil }
        retarget(); wake()
    }

    private static func goHome() {
        guard phase != .gone, !revealing else { return }
        let now = CACurrentMediaTime()
        if now < homeHold { // (a shake shows first)
            DispatchQueue.main.asyncAfter(deadline: .now() + (homeHold - now)) { if !wanted { goHome() } }
            return
        }
        aims = []; consumed = nil; glide = nil; retimedFor = nil; target = nil; squashAt = nil; ringAim = nil
        let src = Pill.shared.budSource()
        if let src, !calm, phase != .fading, screen(of: src.centre) == screen(of: tip) {
            let d = Double(dist(tip, src.centre))
            phase = .merging
            bud = Bud(src: src.centre, radius: src.radius, park: tip, t0: now, dur: min(0.38, max(0.22, 0.2 + d * 0.00015)))
            morph = (morphValue(now), 0, now, 0.22)
            lastReturn = "merged"
        } else {
            phase = .fading; bud = nil
            startFade(to: 0, dur: 0.2)
            lastReturn = "faded"
        }
        wake()
    }

    private static func startFade(to: Float, dur: Double) {
        fade = (opacity, to, CACurrentMediaTime(), dur)
    }

    /// On to the next target the page named, unless a click is still showing.
    private static func retarget() {
        guard phase == .out else { return }
        let now = CACurrentMediaTime()
        if now < holdUntil {
            DispatchQueue.main.asyncAfter(deadline: .now() + (holdUntil - now) + 0.005) { retarget() }
            return
        }
        if let r = ringAim { glideTo(r); return }
        var list = aims
        if let c = consumed, let f = list.first, dist(f, c) < 24 { list.removeFirst() }
        guard let next = list.first else { return }
        glideTo(next)
    }

    private static func glideTo(_ p: NSPoint) {
        target = p
        if let g = glide, dist(g.to, p) < 1 { return }
        let d = dist(tip, p)
        guard d >= 1 else { glide = nil; return }
        let now = CACurrentMediaTime()
        let dur = calm ? min(0.25, 0.15 + Double(d) * 0.0001) : min(0.35, max(0.18, 0.18 + 0.17 * Double(d) / 1200))
        glide = Glide(from: tip, ctrl: arc(tip, p, calm ? 0 : 0.12), to: p, t0: now, dur: dur)
        retimedFor = nil
        lastGlideMs = dur * 1000; glides += 1
        wake()
    }

    /// The control point of a slight arc that bows upward.
    private static func arc(_ a: NSPoint, _ b: NSPoint, _ bow: CGFloat) -> NSPoint {
        let m = lerp(a, b, 0.5), d = dist(a, b)
        guard d > 1, bow > 0 else { return m }
        var px = -(b.y - a.y) / d, py = (b.x - a.x) / d
        if py < 0 { px = -px; py = -py }
        let k = min(60, d * bow)
        return NSPoint(x: m.x + px * k, y: m.y + py * k)
    }

    /// The real pointer is gliding (the user doesn't keep theirs): arrive no later than it does.
    private static func riding(_ q: NSPoint) {
        if phase == .budding { finishBud() }
        guard phase == .out else { return }
        let now = CACurrentMediaTime()
        guard let tgt = glide?.to ?? target else {
            if dist(q, tip) > 2 { glide = Glide(from: tip, ctrl: tip, to: q, t0: now, dur: 0.04); wake() }
            return
        }
        if let r = retimedFor, dist(r, tgt) < 1 { return }
        retimedFor = tgt
        // About what is left of the real glide (Hands.glide: speed ms per 1000 pt, at most maxGlideMs).
        let realLeft = min(Double(dist(q, tgt)) / 1000 * Double(Hands.batchSpeed), Hands.maxGlideMs) / 1000
        let left = glide.map { $0.t0 + $0.dur - now } ?? (dist(tip, tgt) > 1 ? .infinity : 0)
        if left > realLeft + 0.004 {
            glide = Glide(from: tip, ctrl: arc(tip, tgt, calm ? 0 : 0.05), to: tgt, t0: now, dur: max(0.016, realLeft))
            wake()
        }
    }

    /// The real click happens now: snap the rest of the way if not there yet, squash, then move on.
    private static func clicked(_ p: NSPoint) {
        let now = CACurrentMediaTime()
        if let l = lastClick, now - l.t < 0.25, dist(l.at, p) < 3 { return } // (keep-pointer clicks report twice)
        lastClick = (p, now)
        if phase == .gone || phase == .fading || phase == .merging { return }
        if phase == .budding { finishBud() }
        clicks += 1
        if glide == nil, dist(tip, p) < 2 { earlyMs += (now - arrivedAt) * 1000 }
        else {
            late += 1
            if let g = glide, dist(g.to, p) < 2 { lateMs += max(0, g.t0 + g.dur - now) * 1000 } else { lateMs += 50 }
        }
        var snap = 0.0
        if dist(tip, p) > 1.5 {
            if calm { tip = p; glide = nil } else { snap = 0.05; glide = Glide(from: tip, ctrl: lerp(tip, p, 0.5), to: p, t0: now, dur: snap) }
        }
        target = p; consumed = p; retimedFor = p; ringAim = nil
        squashAt = calm ? nil : now + snap
        // The click's own ripple: one ring, two for a double click, three for a triple; blue for a right click.
        let kind = pendingClick.flatMap { now - $0.t < 3 ? $0 : nil }
        pendingClick = nil
        if let h = fxHost(p) {
            for i in 0..<(kind?.rings ?? 1) {
                CursorFX.ring(in: h.layer, at: h.local, tint: kind?.tint ?? CursorFX.orange, delay: snap + Double(i) * 0.12, radius: 20 + CGFloat(i) * 6)
            }
        }
        holdUntil = now + snap + 0.16
        retarget()
        wake()
    }

    // MARK: frames (main thread)

    private static func wake() {
        if link == nil || view == nil { host() }
        if let l = link, l.isPaused { l.isPaused = false; lastFire = 0 }
        stopPulse()
    }

    /// The overlay of the display it is on.
    private static func host() {
        guard let s = screen(of: tip), let v = Highlight.cursorView(on: s) else { return }
        if v !== view {
            view?.active = false; view?.shape.opacity = 0; view?.frost.alphaValue = 0
            link?.invalidate(); link = nil
            view = v
            let l = v.displayLink(target: ticker, selector: #selector(CursorTicker.fire(_:)))
            l.preferredFrameRateRange = CAFrameRateRange(minimum: 48, maximum: 90, preferred: 60) // (about 60 fps, on any display: half the work on a 120 Hz one)
            l.add(to: .main, forMode: .common)
            link = l; lastFire = 0
        }
        v.active = true
        hostFrame = s.frame
    }

    static func fire(_ l: CADisplayLink) {
        let t0 = CACurrentMediaTime()
        if lastFire > 0 {
            intervals.append((l.timestamp - lastFire) * 1000)
            if intervals.count > 4000 { intervals.removeFirst(intervals.count - 4000) }
        }
        lastFire = l.timestamp
        let busy = tick(t0)
        work.append((CACurrentMediaTime() - t0) * 1000)
        if work.count > 4000 { work.removeFirst(work.count - 4000) }
        if !busy { l.isPaused = true; lastFire = 0; lastFrostT = 0; if phase == .out { startPulse() } }
    }

    private static func morphValue(_ now: CFTimeInterval) -> Double {
        guard morph.dur > 0 else { return morph.to }
        let t = now - morph.t0
        if t >= morph.dur * 1.6 { return morph.to }
        // A spring: into a pointer with a little overshoot (it firms up), back into a drop without one.
        let zeta = morph.to > morph.from ? 0.55 : 1.0
        return morph.from + (morph.to - morph.from) * spring(t, zeta: zeta, omega: 6 / (zeta * morph.dur))
    }

    /// One frame. Returns whether anything is still moving.
    private static func tick(_ now: CFTimeInterval) -> Bool {
        var busy = false
        var dropScale: CGFloat = 1
        var join: (c: NSPoint, r: CGFloat)? // the button's end, while the drop may still be joined to it
        let swell: CGFloat = 1.5            // how much bigger the drop is than the cursor while it pulls away
        switch phase {
        case .gone:
            if view?.window?.isVisible != true { host() }
            return drawSurface(now)
        case .budding:
            guard var b = bud else { phase = .out; break }
            if let s = Pill.shared.budSource() { b.src = s.centre; b.radius = s.radius }
            // A piece of the glass swells out of the button's edge and pulls away on a long, viscous neck
            // (a critically damped spring: quick, then slower as the neck thins), until surface tension
            // gives; then it springs to where it waits, overshooting a little, and firms into the pointer.
            let t = max(0, now - b.t0), out = unit(b.src, b.park), snapD = b.radius + baseR * swell + neck(b.radius)
            let d0 = max(0, b.radius - baseR)
            let snapPoint = NSPoint(x: b.src.x + out.dx * (snapD + 1), y: b.src.y + out.dy * (snapD + 1))
            if t < budStretch {
                let w = 4.2 / budStretch, u = CGFloat(spring(t, zeta: 1, omega: w) / spring(budStretch, zeta: 1, omega: w))
                let d = d0 + (snapD + 1 - d0) * u
                tip = NSPoint(x: b.src.x + out.dx * d, y: b.src.y + out.dy * d)
                dropScale = 0.6 + (swell - 0.6) * u
            } else {
                let f = t - budStretch
                tip = lerp(snapPoint, b.park, CGFloat(spring(f, zeta: 0.55, omega: 5.2 / (0.55 * budFly))))
                dropScale = 1 + (swell - 1) * CGFloat(1 - spring(f, zeta: 0.45, omega: 30)) // it shrinks into the cursor, wobbling
            }
            if !b.snapped, dist(b.src, tip) > b.radius + baseR * dropScale + neck(b.radius) {
                b.snapped = true; wobbleAt = now; snapAt = now; morph = (0, 1, now, 0.3)
                surf = (now, atan2(out.dy, out.dx), 4.5) // the button's surface springs back and ripples
            }
            bud = b
            if !b.snapped { join = (b.src, b.radius) }
            busy = true
            if t >= b.dur { finishBud() } else if b.snapped && !aims.isEmpty && t > budStretch + 0.08 { finishBud() } // off to work
        case .merging:
            guard var b = bud else { phase = .gone; break }
            if let s = Pill.shared.budSource() { b.src = s.centre; b.radius = s.radius }
            bud = b
            // The bud in reverse: a spring flight to just beyond the glass, where it softens into a drop, a
            // neck reaches out and thickens, and it is drawn in; the surface ripples where it went in.
            let t = max(0, now - b.t0), back = unit(b.src, b.park), snapD = b.radius + baseR * swell + neck(b.radius)
            let reach = NSPoint(x: b.src.x + back.dx * snapD * 0.92, y: b.src.y + back.dy * snapD * 0.92)
            let fly = dist(b.park, b.src) > snapD ? b.dur : 0
            if t < fly {
                tip = lerp(b.park, reach, CGFloat(spring(t, zeta: 0.85, omega: 6 / (0.85 * fly))))
                dropScale = 1 + (swell - 1) * CGFloat(min(1, t / fly)) * 0.6
            } else {
                let start = fly > 0 ? reach : b.park, d1 = dist(start, b.src)
                let w = 4.2 / mergeJoin, u = CGFloat(spring(t - fly, zeta: 1, omega: w) / spring(mergeJoin, zeta: 1, omega: w))
                let d = d1 * (1 - min(1, u))
                tip = NSPoint(x: b.src.x + back.dx * d, y: b.src.y + back.dy * d)
                dropScale = (1 + (swell - 1) * 0.6) * (1 - 0.5 * min(1, u))
            }
            join = (b.src, b.radius)
            busy = true
            if t >= fly + mergeJoin {
                phase = .gone; bud = nil; opacity = 0
                parkPointer() // (the hidden pointer waits in the button too)
                surf = (now, atan2(back.dy, back.dx), -3.5) // drawn in: a dent that springs back
            }
        case .out, .fading:
            if let g = glide {
                let p = min(1, max(0, (now - g.t0) / g.dur))
                // A spring along a slight arc: fast in, slow out, a tiny overshoot as it settles.
                let e = calm ? CGFloat(p * p * (3 - 2 * p)) : CGFloat(spring(now - g.t0, zeta: 0.82, omega: 6.2 / (0.82 * g.dur)))
                let u = 1 - e
                tip = NSPoint(x: u * u * g.from.x + 2 * u * e * g.ctrl.x + e * e * g.to.x, y: u * u * g.from.y + 2 * u * e * g.ctrl.y + e * e * g.to.y)
                busy = true
                if p >= 1 {
                    tip = g.to; glide = nil; arrivedAt = now
                    if revealing, let h = aims.first, dist(tip, h) < 2 { finishReveal(at: h) }
                }
            }
        }
        if let f = fade {
            let p = Float(min(1, max(0, (now - f.t0) / f.dur)))
            opacity = f.from + (f.to - f.from) * p
            busy = true
            if p >= 1 { fade = nil; if f.to == 0 { phase = .gone } }
        }
        if phase == .gone {
            view?.shape.opacity = 0; view?.frost.alphaValue = 0; view?.active = false; opacity = 0
            return drawSurface(now) || busy
        }
        // Velocity: for the squash and stretch along the way, and the highlight sliding round the edge.
        let dt = lastT > 0 ? now - lastT : 0
        if dt > 0 && dt < 0.1 {
            let v = CGVector(dx: (tip.x - lastTip.x) / dt, dy: (tip.y - lastTip.y) / dt)
            vel = CGVector(dx: vel.dx * 0.45 + v.dx * 0.55, dy: vel.dy * 0.45 + v.dy * 0.55)
            specAngle += min(0.4, dist(tip, lastTip) * 0.03)
        } else { vel = .zero }
        lastTip = tip; lastT = now
        if !busy { lastT = 0; vel = .zero }
        if now < trailUntil {
            trailPts.append((tip, now)); busy = true
        }
        trailPts.removeAll { now - $0.t > 0.35 }
        if !trailPts.isEmpty { busy = true }

        // The shape.
        if view?.window?.isVisible != true || !(hostFrame.contains(tip) || screen(of: tip)?.frame == hostFrame) { host() }
        guard let v = view else { return busy }
        let k = CGFloat(morphValue(now))
        if morph.dur > 0 && now < morph.t0 + morph.dur * 1.6 { busy = true }
        var r = baseR * dropScale, len = r * 2.1 * k
        if let w0 = wobbleAt, !calm {
            let t = now - w0
            if t < 0.7 { let w = CGFloat(0.16 * exp(-t * 7) * sin(t * 28)); r *= 1 + w; len *= 1 - 1.4 * w; busy = true } else { wobbleAt = nil }
        }
        if let s0 = squashAt, !calm {
            let t = now - s0
            if t < 0 { busy = true }
            else if t < 0.34 { let s = CGFloat(1 - 0.26 * exp(-t * 13) * cos(t * 24)); len *= s; r *= 1 + (1 - s) * 0.5; busy = true } // pressed in
            else { squashAt = nil }
        }
        let o = hostFrame.origin
        var T = CGPoint(x: tip.x - o.x, y: tip.y - o.y)
        var tint: NSColor? = nil
        if let s0 = shakeAt { // failed or stopped: a short shake, a red edge
            let t = now - s0
            if t < 0.42 { if !calm { T.x += CGFloat(6 * exp(-t * 8) * sin(t * 58)) }; tint = NSColor(srgbRed: 1, green: 0.45, blue: 0.4, alpha: 1); busy = true } else { shakeAt = nil }
        }
        var lag = calm ? CGVector.zero : CGVector(dx: -vel.dx * 0.008, dy: -vel.dy * 0.008)
        let ln = hypot(lag.dx, lag.dy), cap = 0.9 * r
        if ln > cap { lag = CGVector(dx: lag.dx / ln * cap, dy: lag.dy / ln * cap) }
        let C = CGPoint(x: T.x + bodyDir.dx * len + lag.dx * k, y: T.y + bodyDir.dy * len + lag.dy * k)
        // Squash and stretch: longer along the way it goes, thinner across (up to 11%), area kept.
        let speed = hypot(vel.dx, vel.dy)
        var stretch = CGAffineTransform.identity
        if !calm, speed > 30 {
            let e = min(0.11, speed * 0.00006), a = atan2(vel.dy, vel.dx)
            stretch = CGAffineTransform(translationX: C.x, y: C.y).rotated(by: a).scaledBy(x: 1 + e, y: 1 / (1 + e)).rotated(by: -a).translatedBy(x: -C.x, y: -C.y)
        }

        let fill = CGMutablePath(), edge: CGPath
        var hole: CGPath?
        var coreShown = true
        func drop() -> CGPath { CursorShape.teardrop(tip: T, centre: C, r: r).copy(using: &stretch) ?? CursorShape.teardrop(tip: T, centre: C, r: r) }
        if let j = join {
            let jc = CGPoint(x: j.c.x - o.x, y: j.c.y - o.y)
            let capPath = CGPath(ellipseIn: CGRect(x: jc.x - j.r, y: jc.y - j.r, width: 2 * j.r, height: 2 * j.r), transform: nil)
            if let goo = CursorShape.metaball(jc, j.r, C, r, neck: neck(j.r)) {
                fill.addPath(goo); fill.addPath(capPath); edge = goo; hole = capPath
            } else if hypot(C.x - jc.x, C.y - jc.y) <= j.r - r * 0.3 {
                edge = CGMutablePath(); coreShown = false // still inside the button
            } else {
                let d = drop(); fill.addPath(d); edge = d
            }
        } else {
            let d = drop(); fill.addPath(d); edge = d
        }
        let box = edge.isEmpty ? CGRect(x: T.x, y: T.y, width: 1, height: 1) : edge.boundingBoxOfPath.insetBy(dx: -3, dy: -3).integral
        var shift = CGAffineTransform(translationX: -box.minX, y: -box.minY)
        let local = fill.copy(using: &shift), localEdge = edge.copy(using: &shift)
        CATransaction.begin(); CATransaction.setDisableActions(true)
        v.body.path = fill
        // (A shadow path has no holes: while joined, only the drop casts one, never the button's end.)
        v.body.shadowPath = join == nil ? edge : CGPath(ellipseIn: CGRect(x: C.x - r, y: C.y - r, width: 2 * r, height: 2 * r), transform: nil)
        v.rim.path = edge
        v.rim.lineWidth = DrawStyle.highContrast ? 2 : 1.3
        v.rim.strokeColor = (tint ?? NSColor(white: 1, alpha: DrawStyle.highContrast ? 1 : 0.72)).cgColor
        if let hole {
            let m = CGMutablePath(); m.addRect(v.bounds); m.addPath(hole)
            v.rimMask.path = m; v.rimMask.frame = v.bounds
            if v.rim.mask == nil { v.rim.mask = v.rimMask }
        } else if v.rim.mask != nil { v.rim.mask = nil }
        // The frost: the blur behind, cut to the outline (a small view, moved with it).
        // The frost (the blur behind, cut to the outline) is the window server's, but cutting it costs a
        // mask each time the shape changes: so it shows while the cursor is still (most of the time it is
        // seen), and gives way to a denser tint while it moves.
        let still = speed < 5 && join == nil && squashAt == nil && wobbleAt == nil && shakeAt == nil && glide == nil
        let fdt = lastFrostT > 0 ? min(0.05, now - lastFrostT) : 0.016
        lastFrostT = now
        let level = frostLevel + (still ? 1 : -1) * CGFloat(fdt / 0.15)
        frostLevel = min(1, max(0, level))
        if frostLevel > 0 && frostLevel < 1 { busy = true }
        if frostLevel > 0, let local, frostBox != box || frostTip != T {
            frostBox = box; frostTip = T
            v.frost.frame = box
            v.frost.maskImage = NSImage(size: box.size, flipped: false) { _ in
                guard let c = NSGraphicsContext.current?.cgContext else { return false }
                c.addPath(local); c.setFillColor(NSColor.black.cgColor); c.fillPath(using: .evenOdd)
                return true
            }
        }
        v.frost.alphaValue = CGFloat(opacity) * frostLevel
        v.body.fillColor = NSColor(white: 0.1, alpha: 0.86 - 0.3 * frostLevel).cgColor
        // The highlight: a band of light that slides round the edge as it travels.
        v.spec.frame = box; v.specMask.frame = CGRect(origin: .zero, size: box.size); v.specMask.path = localEdge
        let ca = cos(specAngle), sa = sin(specAngle)
        v.spec.startPoint = CGPoint(x: 0.5 - 0.5 * ca, y: 0.5 - 0.5 * sa); v.spec.endPoint = CGPoint(x: 0.5 + 0.5 * ca, y: 0.5 + 0.5 * sa)
        v.scan.frame = box; v.scanMask.frame = CGRect(origin: .zero, size: box.size); v.scanMask.path = local
        let rc = r * 0.52
        v.glow.isHidden = !coreShown
        v.glow.frame = CGRect(x: C.x - rc, y: C.y - rc, width: 2 * rc, height: 2 * rc)
        v.glow.shadowPath = CGPath(ellipseIn: v.glow.bounds, transform: nil)
        v.glow.shadowColor = colors.first
        v.core.frame = v.glow.bounds; v.core.cornerRadius = rc
        v.core.colors = colors
        // Beads behind it while it drags, shrinking as they age.
        let beads = CGMutablePath()
        for q in trailPts {
            let a = CGFloat(1 - (now - q.t) / 0.35), rr = 1 + 3 * a
            beads.addEllipse(in: CGRect(x: q.p.x - o.x - rr, y: q.p.y - o.y - rr, width: 2 * rr, height: 2 * rr))
        }
        v.trail.path = beads
        v.shape.opacity = opacity
        CATransaction.commit()
        return drawSurface(now) || busy
    }

    /// The button's surface where the drop left or came back: a bulge (or a dent) that springs back and
    /// ripples away along the edge. Returns whether it is still moving.
    private static func drawSurface(_ now: CFTimeInterval) -> Bool {
        guard let v = view else { return false }
        guard let sf = surf, !calm, let src = Pill.shared.budSource(), screen(of: src.centre)?.frame == hostFrame else {
            if v.surface.path != nil { CATransaction.begin(); CATransaction.setDisableActions(true); v.surface.path = nil; v.surfaceEdge.path = nil; CATransaction.commit() }
            surf = nil
            return false
        }
        let t = now - sf.t0
        guard t < 0.7 else { surf = nil; return drawSurface(now) }
        let o = hostFrame.origin, c = CGPoint(x: src.centre.x - o.x, y: src.centre.y - o.y), R = src.radius
        let amp = sf.amp * CGFloat(exp(-t * 7) * cos(t * 32))
        let path = CGMutablePath(), span: CGFloat = 1.5, n = 28
        for i in 0...n { // out along the bulge
            let a = sf.angle - span + 2 * span * CGFloat(i) / CGFloat(n), da = a - sf.angle
            // (the wave travels outward along the edge as it settles)
            let w = exp(-pow(da / (0.45 + CGFloat(t) * 1.2), 2)) * cos(da * 5 * CGFloat(t))
            let rr = R + amp * w
            let q = CGPoint(x: c.x + rr * cos(a), y: c.y + rr * sin(a))
            if i == 0 { path.move(to: q) } else { path.addLine(to: q) }
        }
        let wave = path.copy() ?? path
        path.addArc(center: c, radius: R, startAngle: sf.angle + span, endAngle: sf.angle - span, clockwise: true) // back along the edge
        path.closeSubpath()
        CATransaction.begin(); CATransaction.setDisableActions(true)
        v.surface.path = path
        v.surfaceEdge.path = wave
        v.surface.opacity = Float(min(1, 1.6 * exp(-t * 3)))
        CATransaction.commit()
        return true
    }

    // MARK: action animations (main thread)

    /// The overlay layer for the action animations on the display of p, and p in it.
    private static func fxHost(_ p: NSPoint) -> (layer: CALayer, local: CGPoint)? {
        guard let s = screen(of: p), let v = Highlight.cursorView(on: s) else { return nil }
        v.fxUntil = max(v.fxUntil, CACurrentMediaTime() + 2)
        return (v.fx, CGPoint(x: p.x - s.frame.minX, y: p.y - s.frame.minY))
    }

    private static func startAction(_ name: String, at: NSPoint?, from: NSPoint?, keys: String?, dir: String?, ms: Double, app: String?) {
        guard phase != .gone else { return }
        let now = CACurrentMediaTime()
        switch name {
        case "left_click", "middle_click": pendingClick = (1, CursorFX.orange, now)
        case "double_click": pendingClick = (2, CursorFX.orange, now)
        case "triple_click": pendingClick = (3, CursorFX.orange, now)
        case "right_click": pendingClick = (1, CursorFX.blue, now)
        case "type", "fill", "set_value":
            endAction()
            let spot = at ?? tip
            if let h = fxHost(NSPoint(x: spot.x + 16, y: spot.y - 6)) { typingLayer = CursorFX.typing(in: h.layer, at: h.local) }
        case "key", "hold_key":
            let caps = CursorFX.caps(for: keys ?? "")
            let above = Pill.shared.budSource().map { NSPoint(x: $0.centre.x, y: $0.centre.y + $0.radius + 12) } ?? NSPoint(x: tip.x + 10, y: tip.y + 18)
            if let h = fxHost(above) { CursorFX.keycaps(in: h.layer, caps, above: h.local) }
        case "scroll":
            if let h = fxHost(at ?? tip) { CursorFX.chevrons(in: h.layer, at: h.local, direction: dir ?? "down") }
        case "left_click_drag":
            guard let from, let to = at, !calm else { break }
            target = to; ringAim = nil
            glide = Glide(from: tip, ctrl: lerp(tip, from, 0.5), to: from, t0: now, dur: 0.08)
            trailUntil = now + 0.08 + ms / 1000
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.08) {
                guard phase == .out else { return }
                glide = Glide(from: tip, ctrl: arc(tip, to, 0.05), to: to, t0: CACurrentMediaTime(), dur: max(0.15, ms / 1000)); wake()
            }
            wake()
        case "open_app", "open_url":
            guard let src = Pill.shared.budSource() else { break }
            let c = src.centre, rise = src.radius + 30
            DispatchQueue.global(qos: .userInitiated).async {
                var url: URL?
                if name == "open_app", let n = app { url = Apps.resolve(n)?.url }
                else if let web = URL(string: "https://example.com") { url = NSWorkspace.shared.urlForApplication(toOpen: web) }
                guard let path = url?.path else { return }
                let img = NSWorkspace.shared.icon(forFile: path)
                DispatchQueue.main.async {
                    var rect = CGRect(x: 0, y: 0, width: 64, height: 64)
                    guard let cg = img.cgImage(forProposedRect: &rect, context: nil, hints: nil), let h = fxHost(c) else { return }
                    CursorFX.icon(in: h.layer, cg, from: h.local, rise: rise)
                }
            }
        case "wait":
            if phase == .out, let v = view { waitShimmer = true; CursorFX.shimmer(v.scan, repeats: .infinity) }
        default: break
        }
    }

    private static func endAction() {
        if let l = typingLayer { CursorFX.endTyping(l); typingLayer = nil }
        if waitShimmer { waitShimmer = false; view?.scan.removeAnimation(forKey: "sweep") }
    }

    /// pill {fx}: "done" (a check pops up above the button and melts into it), "fail" (the cursor shakes,
    /// its edge red for a moment, before it goes home). Only while the cursor is, or just was, out.
    private static func effect(_ fx: String) {
        let now = CACurrentMediaTime()
        guard wanted || now - lastWanted < 4 else { return }
        switch fx {
        case "done":
            guard let src = Pill.shared.budSource(), let h = fxHost(src.centre) else { return }
            CursorFX.check(in: h.layer, above: CGPoint(x: h.local.x, y: h.local.y + src.radius + 22), into: h.local)
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.9) { surf = (CACurrentMediaTime(), .pi / 2, -3); wake() }
        case "fail":
            guard phase == .out || phase == .budding else { return }
            shakeAt = now; homeHold = now + 0.42; wake()
        default: break
        }
    }

    /// While it waits: the orb inside glows a little brighter and back (run by the render server).
    private static func startPulse() {
        guard !pulsing, !calm, let v = view else { return }
        pulsing = true
        let a = CABasicAnimation(keyPath: "shadowRadius")
        a.fromValue = 3; a.toValue = 7; a.duration = 0.8; a.autoreverses = true; a.repeatCount = .infinity
        a.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
        v.glow.add(a, forKey: "pulse")
    }
    private static func stopPulse() {
        guard pulsing else { return }
        pulsing = false
        view?.glow.removeAnimation(forKey: "pulse")
    }

    // MARK: for tests (settings {cursor: true}, {cursor_snapshot: path})

    static func status(reset: Bool = false) -> [String: Any] {
        var out: [String: Any] = [:]
        let read = {
            let sorted = intervals.sorted()
            let avg = intervals.isEmpty ? 0 : intervals.reduce(0, +) / Double(intervals.count)
            var ru = rusage(); getrusage(RUSAGE_SELF, &ru)
            let cpu = Double(ru.ru_utime.tv_sec + ru.ru_stime.tv_sec) * 1000 + Double(ru.ru_utime.tv_usec + ru.ru_stime.tv_usec) / 1000
            let src = Pill.shared.budSource()
            out = ["phase": phase.rawValue, "wanted": wanted, "tip": topLeft(tip), "target": target.map(topLeft) as Any? ?? NSNull(),
                   "aims": aims.map(topLeft), "opacity": Double(opacity), "returned": lastReturn,
                   "home": src.map { topLeft($0.centre) } as Any? ?? NSNull(), "home_radius": src.map { Double($0.radius) } as Any? ?? NSNull(),
                   "glide_ms": lastGlideMs, "glides": glides, "reduce_motion": calm, "running": link.map { !$0.isPaused } ?? false,
                   "frames": ["n": intervals.count, "avg_ms": avg, "max_ms": sorted.last ?? 0,
                              "p95_ms": sorted.isEmpty ? 0 : sorted[min(sorted.count - 1, Int(Double(sorted.count) * 0.95))],
                              "work_avg_ms": work.isEmpty ? 0 : work.reduce(0, +) / Double(work.count), "work_max_ms": work.max() ?? 0],
                   "clicks": ["n": clicks, "late": late, "late_ms": late > 0 ? lateMs / Double(late) : 0,
                              "early_ms": clicks - late > 0 ? earlyMs / Double(clicks - late) : 0],
                   "cpu_ms": cpu,
                   "pointer": ["hidden": RealPointer.hidden, "hides": RealPointer.counts.hides, "shows": RealPointer.counts.shows,
                               "in": ptrIn, "asked": ptrAsked, "person": ptrLatch, "revealing": revealing, "can_hide": RealPointer.canHide,
                               "home": ptrHome.map(topLeft) as Any? ?? NSNull()]]
            if reset { intervals = []; work = []; clicks = 0; late = 0; lateMs = 0; earlyMs = 0; glides = 0 }
        }
        if Thread.isMainThread { read() } else { DispatchQueue.main.sync(execute: read) }
        return out
    }

    /// The cursor's layers as drawn now, on a grey backdrop, as a PNG (2x): to look at its shape in tests.
    static func snapshot(to path: String, around: CGPoint? = nil) -> Bool {
        var ok = false
        let draw = {
            guard let v = view, let layer = v.layer else { return }
            let o = hostFrame.origin, mid = around.map(cocoa) ?? bud.map { lerp($0.src, tip, min(1, 40 / max(1, dist($0.src, tip)))) } ?? tip
            let box = CGRect(x: mid.x - o.x - 70, y: mid.y - o.y - 70, width: 140, height: 140)
            let scale: CGFloat = 2
            guard let ctx = CGContext(data: nil, width: Int(box.width * scale), height: Int(box.height * scale), bitsPerComponent: 8, bytesPerRow: 0,
                                      space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return }
            ctx.setFillColor(NSColor(white: 0.82, alpha: 1).cgColor); ctx.fill(CGRect(x: 0, y: 0, width: box.width * scale, height: box.height * scale))
            ctx.scaleBy(x: scale, y: scale); ctx.translateBy(x: -box.minX, y: -box.minY)
            if let b = bud { // the button's round end, drawn as dark glass (the real one is another window)
                ctx.setFillColor(NSColor(white: 0.16, alpha: 1).cgColor)
                ctx.fillEllipse(in: CGRect(x: b.src.x - o.x - b.radius, y: b.src.y - o.y - b.radius, width: 2 * b.radius, height: 2 * b.radius))
            }
            // The frost is the window server's (not in this picture): a frosted grey stands in for it.
            if let p = v.body.path { ctx.addPath(p); ctx.setFillColor(NSColor(white: 0.55, alpha: 0.85).cgColor); ctx.fillPath(using: .evenOdd) }
            _ = layer
            // (as shown now, mid-animation: the presentation layers)
            if let l = v.ink.layer { (l.presentation() ?? l).render(in: ctx) }
            guard let img = ctx.makeImage() else { return }
            let rep = NSBitmapImageRep(cgImage: img)
            ok = (try? rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: path))) != nil
        }
        if Thread.isMainThread { draw() } else { DispatchQueue.main.sync(execute: draw) }
        return ok
    }
}

/// The cursor's outlines, in one view's coordinates (y up).
enum CursorShape {
    /// A drop whose point is the tip: tangents from the tip to a circle round the body's centre.
    static func teardrop(tip t: CGPoint, centre c: CGPoint, r: CGFloat) -> CGPath {
        let p = CGMutablePath()
        let dx = t.x - c.x, dy = t.y - c.y, d = hypot(dx, dy)
        if d <= r + 0.5 { p.addEllipse(in: CGRect(x: c.x - r, y: c.y - r, width: 2 * r, height: 2 * r)); return p }
        let th = atan2(dy, dx), a = acos(r / d)
        p.move(to: t)
        p.addLine(to: CGPoint(x: c.x + r * cos(th + a), y: c.y + r * sin(th + a)))
        p.addArc(center: c, radius: r, startAngle: th + a, endAngle: th - a + 2 * .pi, clockwise: false)
        p.closeSubpath()
        return p
    }

    /// Two circles joined by a neck (a metaball), as one outline; nil once they have come apart (or while
    /// the small one is wholly inside the big one). The neck is wide while they touch and thins to nothing
    /// as they part, `neck` points apart.
    static func metaball(_ c1: CGPoint, _ r1: CGFloat, _ c2: CGPoint, _ r2: CGFloat, neck: CGFloat) -> CGPath? {
        let d = hypot(c2.x - c1.x, c2.y - c1.y)
        let maxD = r1 + r2 + neck
        guard d > abs(r1 - r2) + 0.5, d < maxD else { return nil }
        func clamp(_ x: CGFloat) -> CGFloat { min(1, max(-1, x)) }
        let v: CGFloat = d <= r1 + r2 ? 0.5 : 0.5 * pow(max(0, min(1, (maxD - d) / neck)), 0.3) // (viscous: it stays thick, then thins fast)
        var u1: CGFloat = 0, u2: CGFloat = 0
        if d < r1 + r2 {
            u1 = acos(clamp((r1 * r1 + d * d - r2 * r2) / (2 * r1 * d)))
            u2 = acos(clamp((r2 * r2 + d * d - r1 * r1) / (2 * r2 * d)))
        }
        let base = atan2(c2.y - c1.y, c2.x - c1.x)
        let spread = acos(clamp((r1 - r2) / d))
        let a1 = base + u1 + (spread - u1) * v, a2 = base - u1 - (spread - u1) * v
        let a3 = base + .pi - u2 - (.pi - u2 - spread) * v, a4 = base - .pi + u2 + (.pi - u2 - spread) * v
        func at(_ c: CGPoint, _ r: CGFloat, _ a: CGFloat) -> CGPoint { CGPoint(x: c.x + r * cos(a), y: c.y + r * sin(a)) }
        let p1 = at(c1, r1, a1), p2 = at(c1, r1, a2), p3 = at(c2, r2, a3), p4 = at(c2, r2, a4)
        let total = r1 + r2
        let d2 = min(v * 2.4, hypot(p3.x - p1.x, p3.y - p1.y) / total) * min(1, d * 2 / total)
        let h1 = at(p1, r1 * d2, a1 - .pi / 2), h2 = at(p2, r1 * d2, a2 + .pi / 2)
        let h3 = at(p3, r2 * d2, a3 + .pi / 2), h4 = at(p4, r2 * d2, a4 - .pi / 2)
        let p = CGMutablePath()
        p.move(to: p1)
        p.addCurve(to: p3, control1: h1, control2: h3)
        p.addArc(center: c2, radius: r2, startAngle: a3, endAngle: a4, clockwise: true)   // round the drop's far side
        p.addCurve(to: p2, control1: h4, control2: h2)
        p.addArc(center: c1, radius: r1, startAngle: a2, endAngle: a1 - 2 * .pi, clockwise: true) // round the button's far side
        p.closeSubpath()
        return p
    }
}
