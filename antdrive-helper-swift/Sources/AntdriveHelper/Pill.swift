// The floating Antdrive button, drawn natively: a small glass pill above every app and Space.
//
//   pill {visible?, state, text?, bubble?, bubble_ms?, level?} -> ok
//   pill_level {level}                                         -> ok (cheap, ~10/s)
//   pill_avoid {frames?}                                       -> ok once it stands aside (or back home)
//   events: pill_click {button}, pill_menu {item}, pill_moved {right|left, bottom, display}, pill_resized {scale}
//
// States: idle (a 36 pt glowing orb), listening (green orb + waveform), heard, planning (a light
// amber orb, its shimmer turning slowly: "Planning…"), working (shimmering orb + what it is doing,
// "Clicking Save"; the words fade from one step to the next), confirm (orange hairline that breathes
// while it waits for you), done (green, then back to idle after 2 s), error,
// paused (blue: waiting for the user, e.g. Guide mode's "your turn"), guide (violet), countdown.
// The pill is one non-activating panel, the reply bubble another, both click-through outside their
// shapes. Our own screen capture excludes the helper's windows, so the model never sees them.
//
// Where it sits is the user's: drag it anywhere, on any display, and it stays there (it goes to the
// side of the screen only when let go within 24 pt of it, or always with settings {pill_snap: true}).
// The spot is kept per display in pill.json. Its size: drag the knob at its lower corner, Option-drag
// it, or pinch on a trackpad; the page hears pill_resized and keeps its slider in step. While Tact
// clicks, types into or points at something the button or its bubble covers, the button stands
// aside (pill_avoid), and goes back when the task ends.

import AppKit
import QuartzCore

// MARK: - colors

private extension NSColor {
    convenience init(hex: UInt32, alpha: CGFloat = 1) {
        self.init(srgbRed: CGFloat((hex >> 16) & 0xff) / 255, green: CGFloat((hex >> 8) & 0xff) / 255,
                  blue: CGFloat(hex & 0xff) / 255, alpha: alpha)
    }
}

// MARK: - panel

final class PillPanel: NSPanel {
    init() {
        super.init(contentRect: NSRect(x: 0, y: 0, width: 36, height: 36),
                   styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        isOpaque = false
        backgroundColor = .clear
        hasShadow = false // the glass draws its own soft shadow; no window-shadow outlines
        level = .statusBar
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        isFloatingPanel = true
        hidesOnDeactivate = false
        becomesKeyOnlyIfNeeded = true
        isReleasedWhenClosed = false
        animationBehavior = .none
        appearance = NSAppearance(named: .darkAqua)
    }
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
    override func constrainFrameRect(_ r: NSRect, to s: NSScreen?) -> NSRect { r }
}

/// Glass capsule (or rounded rect) with a soft drawn shadow. `pad` around it holds the shadow.
class GlassView: NSView {
    static let pad: CGFloat = 14
    let effect = NSVisualEffectView()
    var radius: CGFloat = 999 { didSet { layout() } } // capped at half the height: a capsule
    var border: NSColor? { didSet { effect.layer?.borderColor = border?.cgColor; effect.layer?.borderWidth = border == nil ? 0.5 : 1.2 } }

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        layer?.shadowColor = NSColor.black.cgColor
        layer?.shadowOpacity = 0.45
        layer?.shadowRadius = 9
        layer?.shadowOffset = CGSize(width: 0, height: -3)
        effect.material = .hudWindow
        effect.blendingMode = .behindWindow
        effect.state = .active
        effect.wantsLayer = true
        effect.layer?.masksToBounds = true
        effect.layer?.borderWidth = 0.5
        effect.layer?.borderColor = NSColor(white: 1, alpha: 0.14).cgColor
        addSubview(effect)
    }
    required init?(coder: NSCoder) { nil }
    override var isFlipped: Bool { false }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    var glassRect: NSRect { bounds.insetBy(dx: Self.pad, dy: Self.pad) }

    override func layout() {
        super.layout()
        let r = glassRect
        effect.frame = r
        effect.layer?.cornerRadius = min(radius, r.height / 2)
        layer?.shadowPath = CGPath(roundedRect: r, cornerWidth: min(radius, r.height / 2),
                                   cornerHeight: min(radius, r.height / 2), transform: nil)
    }
}

/// The glowing orb: radial gradient, soft glow, gentle breathing; optional rotating shimmer.
final class OrbView: NSView {
    private let glow = CALayer()
    private let ball = CAGradientLayer()
    private let shimmer = CAGradientLayer()
    private let shimmerMask = CAShapeLayer()
    /// A ring around the dot that swells with your voice while listening.
    private let voiceRing = CAShapeLayer()
    /// A thin arc around the dot that fills as a plan's steps run.
    private let arc = CAShapeLayer()
    /// A check mark drawn over the dot for a moment when a task is done.
    private let check = CAShapeLayer()

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        layer?.masksToBounds = false
        glow.masksToBounds = false
        ball.type = .radial
        ball.startPoint = CGPoint(x: 0.38, y: 0.68)
        ball.endPoint = CGPoint(x: 1.05, y: -0.05)
        shimmer.type = .conic
        shimmer.startPoint = CGPoint(x: 0.5, y: 0.5)
        shimmer.endPoint = CGPoint(x: 0.5, y: 0)
        shimmer.colors = [NSColor(white: 1, alpha: 0).cgColor, NSColor(white: 1, alpha: 0.75).cgColor,
                          NSColor(white: 1, alpha: 0).cgColor, NSColor(white: 1, alpha: 0).cgColor]
        shimmer.locations = [0, 0.18, 0.4, 1]
        shimmer.mask = shimmerMask
        shimmer.isHidden = true
        layer?.addSublayer(glow)
        glow.addSublayer(ball)
        glow.addSublayer(shimmer)
        for l in [voiceRing, arc] {
            l.fillColor = nil; l.lineCap = .round; l.opacity = 0
            layer?.addSublayer(l)
        }
        voiceRing.strokeColor = NSColor(white: 1, alpha: 0.85).cgColor
        arc.strokeColor = NSColor(white: 1, alpha: 0.95).cgColor
        arc.strokeEnd = 0
        check.fillColor = nil; check.strokeColor = NSColor.white.cgColor; check.lineCap = .round; check.lineJoin = .round; check.opacity = 0
        layer?.addSublayer(check)
        setColors(0xf6a840, 0xd8612e)
        breathe(true)
    }

    /// Motion the person asked macOS to reduce is not made (Accessibility > Display > Reduce motion).
    private var calm: Bool { DrawStyle.reduceMotion }

    func voice(_ level: Double) {
        CATransaction.begin(); CATransaction.setDisableActions(true)
        let v = CGFloat(max(0, min(1, level)))
        voiceRing.opacity = Float(0.15 + 0.7 * v)
        if !calm { voiceRing.transform = CATransform3DMakeScale(1 + 0.55 * v, 1 + 0.55 * v, 1) }
        CATransaction.commit()
    }
    func voiceOff() { voiceRing.opacity = 0; voiceRing.transform = CATransform3DIdentity }

    /// nil hides the arc; 0...1 is how much of the current plan's steps have run.
    func progress(_ p: Double?) {
        CATransaction.begin(); CATransaction.setAnimationDuration(calm ? 0 : 0.25)
        if let p { arc.opacity = 1; arc.strokeEnd = CGFloat(max(0.04, min(1, p))) } else { arc.opacity = 0; arc.strokeEnd = 0 }
        CATransaction.commit()
    }

    /// One-shot effects: "done" (a check mark and a small bounce), "wake" (blooms open), "fail" (the
    /// pill shakes: PillView.shake). Without motion only the check mark shows.
    func effect(_ fx: String) {
        switch fx {
        case "done":
            check.removeAllAnimations()
            CATransaction.begin(); CATransaction.setDisableActions(true); check.opacity = 1; CATransaction.commit()
            let fade = CABasicAnimation(keyPath: "opacity")
            fade.fromValue = 1; fade.toValue = 0; fade.beginTime = CACurrentMediaTime() + 0.9; fade.duration = 0.35; fade.fillMode = .forwards; fade.isRemovedOnCompletion = false
            check.add(fade, forKey: "fade")
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.3) { [weak self] in self?.check.removeAllAnimations(); self?.check.opacity = 0 }
            if !calm { pop([1, 1.3, 0.92, 1.05, 1], 0.45) }
        case "wake":
            if !calm { pop([0.55, 1.35, 0.95, 1], 0.5) }
        default: break
        }
    }
    private func pop(_ values: [CGFloat], _ duration: Double) {
        let a = CAKeyframeAnimation(keyPath: "transform.scale")
        a.values = values; a.duration = duration
        a.timingFunctions = Array(repeating: CAMediaTimingFunction(name: .easeOut), count: values.count - 1)
        glow.add(a, forKey: "pop") // (sublayers scale about their centre; the view's own layer would scale from its corner)
    }
    required init?(coder: NSCoder) { nil }

    override func layout() {
        super.layout()
        CATransaction.begin(); CATransaction.setDisableActions(true)
        glow.frame = bounds
        ball.frame = bounds
        ball.cornerRadius = bounds.width / 2
        shimmer.frame = bounds
        shimmerMask.path = CGPath(ellipseIn: bounds, transform: nil)
        glow.shadowPath = CGPath(ellipseIn: bounds, transform: nil)
        let w = max(1.5, bounds.width / 9)
        let ringRect = bounds.insetBy(dx: -w * 1.6, dy: -w * 1.6)
        for l in [voiceRing, arc] { l.frame = bounds; l.lineWidth = w }
        voiceRing.path = CGPath(ellipseIn: ringRect, transform: nil)
        // The arc starts at the top and runs clockwise.
        let arcPath = CGMutablePath()
        arcPath.addArc(center: CGPoint(x: bounds.midX, y: bounds.midY), radius: ringRect.width / 2, startAngle: .pi / 2, endAngle: .pi / 2 - 2 * .pi, clockwise: true)
        arc.path = arcPath
        check.frame = bounds; check.lineWidth = max(1.5, bounds.width / 7)
        let c = CGMutablePath(), s = bounds.width
        c.move(to: CGPoint(x: s * 0.24, y: s * 0.52)); c.addLine(to: CGPoint(x: s * 0.43, y: s * 0.32)); c.addLine(to: CGPoint(x: s * 0.78, y: s * 0.70))
        check.path = c
        CATransaction.commit()
    }

    func setColors(_ inner: UInt32, _ outer: UInt32) {
        ball.colors = [NSColor(hex: inner).cgColor, NSColor(hex: outer).cgColor]
        glow.shadowColor = NSColor(hex: inner).cgColor
        glow.shadowOpacity = 0.85
        glow.shadowRadius = 6
        glow.shadowOffset = .zero
    }

    /// The orb's two colours now (Tact's cursor carries them: LiquidCursor.swift).
    var colors: [CGColor] { (ball.colors as? [CGColor]) ?? [] }

    /// What is moving now (settings {pill_motion: true}, for tests).
    var motion: [String: Any] {
        ["breathe": glow.animation(forKey: "breathe") != nil, "shimmer": !shimmer.isHidden,
         "spin_s": (shimmer.animation(forKey: "spin") as? CABasicAnimation)?.duration ?? 0]
    }

    func breathe(_ on: Bool, fast: Bool = false) {
        glow.removeAnimation(forKey: "breathe")
        guard on, !calm else { return }
        let a = CABasicAnimation(keyPath: "transform.scale")
        a.fromValue = 0.9; a.toValue = 1.07
        a.duration = fast ? 0.55 : 1.6
        a.autoreverses = true; a.repeatCount = .infinity
        a.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
        glow.add(a, forKey: "breathe")
    }

    /// The shimmer: turning fast while working, slowly while planning; held still with Reduce Motion.
    func spin(_ on: Bool, slow: Bool = false) {
        shimmer.isHidden = !on
        shimmer.removeAnimation(forKey: "spin")
        guard on, !calm else { return }
        let a = CABasicAnimation(keyPath: "transform.rotation.z")
        a.fromValue = 0; a.toValue = -2 * Double.pi
        a.duration = slow ? 2.4 : 1.1; a.repeatCount = .infinity
        shimmer.add(a, forKey: "spin")
    }
}

/// Five white bars driven by the microphone level.
final class WaveView: NSView {
    private var bars: [CALayer] = []
    private var level: Double = 0, shown: Double = 0
    private var timer: Timer?
    private let mult: [Double] = [0.55, 0.85, 1.0, 0.8, 0.5]
    private let speed: [Double] = [7.1, 9.3, 6.2, 8.4, 10.6]

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        for _ in 0..<5 {
            let b = CALayer()
            b.backgroundColor = NSColor(white: 1, alpha: 0.92).cgColor
            b.cornerRadius = 1.5
            layer?.addSublayer(b)
            bars.append(b)
        }
    }
    required init?(coder: NSCoder) { nil }

    func setLevel(_ l: Double) { level = max(0, min(1, l)) }

    func run(_ on: Bool) {
        timer?.invalidate(); timer = nil
        guard on else { return }
        let t = Timer(timeInterval: 1.0 / 30, repeats: true) { [weak self] _ in self?.tick() }
        RunLoop.main.add(t, forMode: .common)
        timer = t
    }

    private func tick() {
        shown += (level - shown) * (level > shown ? 0.6 : 0.18) // fast attack, slow release
        let now = Date().timeIntervalSinceReferenceDate
        let h = bounds.height, minH: CGFloat = 3
        CATransaction.begin(); CATransaction.setDisableActions(true)
        for (i, b) in bars.enumerated() {
            let wobble = 0.65 + 0.35 * sin(now * speed[i] + Double(i))
            let v = min(1, max(0.06, shown * 1.6 * mult[i] * wobble))
            let bh = minH + (h - minH) * CGFloat(v)
            let u = max(1, bounds.width / 25) // the bars grow with the pill
            b.frame = CGRect(x: CGFloat(i) * 5.5 * u, y: (h - bh) / 2, width: 3 * u, height: bh)
        }
        CATransaction.commit()
    }
}

/// The pill's content: orb, optional waveform, one-line label. Handles drag, click, right-click.
/// A small capsule button inside the pill ("Do it", "Cancel", "Undo"). Takes the first click:
/// the pill's panel never becomes key, so a plain NSButton would swallow it.
final class PillButton: NSButton {
    var actionID = ""
    var primary = false { didSet { needsDisplay = true } }
    /// Buttons that only stop, cancel or take back: any press counts. Every other one ("Do it", "Now",
    /// and any added later) says yes to something, so Tact's own clicks never press it (Pill.isTactEvent).
    static let safeIDs: Set<String> = ["no", "cancel", "stop", "undo"]
    var saysYes: Bool { !Self.safeIDs.contains(actionID) }
    override func mouseDown(with e: NSEvent) {
        if saysYes, Pill.isTactEvent(e) {
            log("pill: Tact's own click on \"\(title)\" ignored (only the person's own click says yes)")
            Out.event("pill_click_refused", ["button": actionID, "why": "tact_event"])
            return
        }
        super.mouseDown(with: e)
    }
    static var fontSize: CGFloat { (12 * Pill.textScale).rounded() }
    static var height: CGFloat { max((24 * Pill.scale).rounded(), ceil(fontSize * 1.9)) }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override var intrinsicContentSize: NSSize {
        let s = (title as NSString).size(withAttributes: [.font: NSFont.systemFont(ofSize: Self.fontSize, weight: .semibold)])
        return NSSize(width: ceil(s.width) + (20 * max(Pill.scale, Pill.textScale)).rounded(), height: Self.height)
    }

    // Dwell (setting pill_dwell_ms, for head and eye pointers): resting the pointer on a button
    // fills it from the left, and it clicks when full. Moving off cancels.
    private var dwellStart: Date?
    private var dwellTimer: Timer?
    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        trackingAreas.forEach(removeTrackingArea)
        addTrackingArea(NSTrackingArea(rect: bounds, options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect], owner: self))
    }
    override func mouseEntered(with e: NSEvent) {
        guard Pill.dwellMs > 0 else { return }
        dwellStart = Date()
        dwellTimer?.invalidate()
        let t = Timer(timeInterval: 1.0 / 30, repeats: true) { [weak self] _ in
            guard let self, let st = self.dwellStart else { return }
            self.needsDisplay = true
            // Tact's own pointer moved here (or moved at all while it rested): not the person's dwell,
            // so a button that says yes is not pressed.
            if self.saysYes, Hands.lastPointerPostAt > st.addingTimeInterval(-1) { self.cancelDwell(); return }
            if Date().timeIntervalSince(st) * 1000 >= Double(Pill.dwellMs) {
                self.cancelDwell()
                if let a = self.action { NSApp.sendAction(a, to: self.target, from: self) }
            }
        }
        RunLoop.main.add(t, forMode: .common)
        dwellTimer = t
    }
    override func mouseExited(with e: NSEvent) { cancelDwell() }
    func cancelDwell() { dwellTimer?.invalidate(); dwellTimer = nil; dwellStart = nil; needsDisplay = true }
    override func removeFromSuperview() { cancelDwell(); super.removeFromSuperview() }

    override func draw(_ r: NSRect) {
        let rad = bounds.height / 2
        let path = NSBezierPath(roundedRect: bounds.insetBy(dx: 0.5, dy: 0.5), xRadius: rad, yRadius: rad)
        let down = isHighlighted
        (primary ? NSColor(srgbRed: 0.96, green: 0.62, blue: 0.22, alpha: down ? 0.75 : 1)
                 : NSColor(white: 1, alpha: down ? 0.28 : (Pill.highContrast ? 0.3 : 0.16))).setFill()
        path.fill()
        if Pill.highContrast { NSColor.white.setStroke(); path.lineWidth = 1.5; path.stroke() }
        if let st = dwellStart, Pill.dwellMs > 0 {
            let f = min(1, Date().timeIntervalSince(st) * 1000 / Double(Pill.dwellMs))
            NSGraphicsContext.saveGraphicsState()
            path.addClip()
            NSColor(white: primary ? 0 : 1, alpha: 0.3).setFill()
            NSRect(x: 0, y: 0, width: bounds.width * f, height: bounds.height).fill()
            NSGraphicsContext.restoreGraphicsState()
        }
        let attrs: [NSAttributedString.Key: Any] = [.font: NSFont.systemFont(ofSize: Self.fontSize, weight: .semibold),
                                                    .foregroundColor: primary ? NSColor(white: 0.08, alpha: 1) : NSColor(white: 1, alpha: 0.95)]
        let s = (title as NSString).size(withAttributes: attrs)
        (title as NSString).draw(at: NSPoint(x: (bounds.width - s.width) / 2, y: (bounds.height - s.height) / 2), withAttributes: attrs)
    }
}

/// The resize knob at the pill's lower corner, away from where the pill is pinned (shown on hover).
final class GripView: NSView {
    /// The way that makes the pill bigger (a unit vector, from the glass's middle to the knob).
    var dir = CGVector(dx: -0.7, dy: -0.7) { didSet { needsDisplay = true } }
    override func draw(_ r: NSRect) {
        let b = bounds.insetBy(dx: 1, dy: 1)
        NSColor(white: 1, alpha: 0.92).setFill()
        let c = NSBezierPath(ovalIn: b); c.fill()
        NSColor(white: 0, alpha: 0.35).setStroke(); c.lineWidth = 0.75; c.stroke()
        // Two short strokes across the way it pulls, like a window's grip.
        NSColor(white: 0.12, alpha: 0.85).setStroke()
        let n = CGVector(dx: -dir.dy, dy: dir.dx), mid = NSPoint(x: b.midX, y: b.midY), half = b.width * 0.26
        for off in [-0.16, 0.16] {
            let o = NSPoint(x: mid.x + dir.dx * b.width * off, y: mid.y + dir.dy * b.width * off)
            let l = NSBezierPath(); l.lineWidth = 1.3; l.lineCapStyle = .round
            l.move(to: NSPoint(x: o.x - n.dx * half, y: o.y - n.dy * half)); l.line(to: NSPoint(x: o.x + n.dx * half, y: o.y + n.dy * half)); l.stroke()
        }
    }
}

final class PillView: GlassView {
    let orb = OrbView(frame: NSRect(x: 0, y: 0, width: 14, height: 14))
    let wave = WaveView(frame: NSRect(x: 0, y: 0, width: 25, height: 16))
    /// Sizes that follow the pill's scale (Pill.scale): the orb, the waveform and the gaps.
    private var k: CGFloat { Pill.scale }
    private var orbSide: CGFloat { Pill.orbSide }
    private var waveSize: NSSize { NSSize(width: (25 * k).rounded(), height: (16 * k).rounded()) }
    let label = NSTextField(labelWithString: "")
    var showWave = false
    private(set) var buttons: [PillButton] = []
    private var downAt: NSPoint?
    private var dragged = false
    private var longTimer: DispatchWorkItem?
    private var longFired = false
    private var singleClick: DispatchWorkItem?
    /// The press now going on is one of Tact's own (Pill.isTactEvent): its release is ignored too.
    private var tactPress = false
    /// Resizing by hand: the knob, Option-drag, or a pinch. Starting size, where the drag began, the
    /// way that grows it, and how many points of drag double it (about the glass's diagonal, so the
    /// knob stays under the pointer).
    let grip = GripView(frame: NSRect(x: 0, y: 0, width: 14, height: 14))
    private var resize: (scale: CGFloat, from: NSPoint, dir: CGVector, per: CGFloat)?
    private var pinch: CGFloat?
    private var hovering = false
    private func showGrip(_ on: Bool) {
        let a: CGFloat = on ? 1 : 0
        guard grip.alphaValue != a else { return }
        if DrawStyle.reduceMotion { grip.alphaValue = a } else { NSAnimationContext.runAnimationGroup { $0.duration = 0.15; grip.animator().alphaValue = a } }
    }
    /// On the knob: the knob itself, or just around it outside the glass (a press on the glass stays a click).
    private func onGrip(_ local: NSPoint) -> Bool {
        guard grip.alphaValue > 0.01 else { return false }
        if grip.frame.contains(local) { return true }
        let rr = glassRect.height / 2
        return grip.frame.insetBy(dx: -4, dy: -4).contains(local) && !NSBezierPath(roundedRect: glassRect, xRadius: rr, yRadius: rr).contains(local)
    }
    /// The pill shakes (a task failed or was cancelled); without motion it doesn't.
    func shake() {
        guard !DrawStyle.reduceMotion else { return }
        let a = CAKeyframeAnimation(keyPath: "transform.translation.x")
        a.values = [0, -7, 7, -5, 5, -2, 0]; a.duration = 0.4
        effect.layer?.add(a, forKey: "shake")
    }
    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        trackingAreas.forEach(removeTrackingArea)
        addTrackingArea(NSTrackingArea(rect: bounds, options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect], owner: self))
    }
    override func mouseEntered(with e: NSEvent) { hovering = true; showGrip(true); Out.event("pill_hover", ["on": true]) }
    override func mouseExited(with e: NSEvent) { hovering = false; if resize == nil { showGrip(false) }; Out.event("pill_hover", ["on": false]) }

    override init(frame: NSRect) {
        super.init(frame: frame)
        label.font = .systemFont(ofSize: 13, weight: .medium)
        label.textColor = NSColor(white: 1, alpha: 0.95)
        label.lineBreakMode = .byTruncatingTail
        label.maximumNumberOfLines = 1
        label.cell?.truncatesLastVisibleLine = true
        effect.addSubview(orb)
        effect.addSubview(wave)
        effect.addSubview(label)
        grip.alphaValue = 0
        addSubview(grip)
    }
    required init?(coder: NSCoder) { nil }

    /// Buttons at the right end of the pill: [{id, title}], the last one is the primary.
    func setActions(_ list: [[String: Any]]) {
        buttons.forEach { $0.removeFromSuperview() }
        buttons = list.enumerated().compactMap { i, a in
            guard let id = a["id"] as? String, let title = a["title"] as? String else { return nil }
            let b = PillButton(title: title, target: self, action: #selector(buttonPicked(_:)))
            b.actionID = id
            b.isBordered = false
            b.primary = i == list.count - 1
            effect.addSubview(b)
            return b
        }
        needsLayout = true
    }
    @objc private func buttonPicked(_ b: PillButton) { Out.event("pill_click", ["button": b.actionID]) }
    private var buttonsWidth: CGFloat { buttons.reduce(0) { $0 + $1.intrinsicContentSize.width + 6 } }

    /// Width of the glass for this content (36 when collapsed).
    func glassWidth(collapsed: Bool) -> CGFloat {
        if collapsed { return Pill.height }
        let text = label.stringValue.isEmpty ? 0 : ceil(label.intrinsicContentSize.width) + 2
        let w = 13 * k + orbSide + 9 * k + (showWave ? waveSize.width + 9 * k : 0) + text + 15 * k + (buttons.isEmpty ? 0 : buttonsWidth + 6)
        return min(buttons.isEmpty ? Pill.maxWidth : Pill.maxWidth + (120 * max(Pill.scale, Pill.textScale)).rounded(), max(Pill.height, ceil(w)))
    }

    override func layout() {
        super.layout()
        let g = effect.bounds
        let collapsed = g.width <= Pill.height + 4
        label.font = .systemFont(ofSize: Pill.labelFont, weight: .medium)
        let o = orbSide, ws = waveSize
        orb.frame = NSRect(x: collapsed ? (g.width - o) / 2 : 13 * k, y: (g.height - o) / 2, width: o, height: o)
        var x = orb.frame.maxX + 9 * k
        wave.isHidden = collapsed || !showWave
        if showWave && !collapsed { wave.frame = NSRect(x: x, y: (g.height - ws.height) / 2, width: ws.width, height: ws.height); x += ws.width + 9 * k }
        label.isHidden = collapsed
        let lh = ceil(label.intrinsicContentSize.height)
        var right = g.width - 6
        for b in buttons.reversed() {
            let w = b.intrinsicContentSize.width
            b.isHidden = collapsed
            let bh = PillButton.height
            b.frame = NSRect(x: right - w, y: (g.height - bh) / 2, width: w, height: bh)
            right -= w + 6
        }
        let labelEnd = buttons.isEmpty ? g.width - 13 * k : right - 4
        label.frame = NSRect(x: x, y: (g.height - lh) / 2, width: max(0, labelEnd - x), height: lh)
        // The knob sits on the lower corner away from where the pill is pinned: it grows that way.
        let gr = glassRect, s = grip.frame.width, toRight = Pill.shared.growsRight
        let c = NSPoint(x: toRight ? gr.maxX - 3 : gr.minX + 3, y: gr.minY + 3)
        grip.frame = NSRect(x: c.x - s / 2, y: c.y - s / 2, width: s, height: s)
        let d = CGVector(dx: c.x - gr.midX, dy: c.y - gr.midY), n = max(1, hypot(d.dx, d.dy))
        grip.dir = CGVector(dx: d.dx / n, dy: d.dy / n)
    }

    // Clicks only count on the glass; the transparent margin passes them through.
    override func hitTest(_ p: NSPoint) -> NSView? {
        let local = convert(p, from: superview)
        let rr = glassRect.height / 2
        let inGlass = NSBezierPath(roundedRect: glassRect, xRadius: rr, yRadius: rr).contains(local)
        // Buttons first: the knob never takes a press meant for "Do it" or "Cancel".
        if inGlass { for b in buttons where !b.isHidden { if b.frame.contains(effect.convert(local, from: self)) { return b } } }
        if onGrip(local) { return self }
        return inGlass ? self : nil
    }

    // A press held for half a second is "long" (talk); two clicks are "double" (repeat the last task);
    // one click waits that long to be sure it isn't the first of two.
    override func mouseDown(with e: NSEvent) {
        // Tact's own click on the pill: ignored, press and release. A plain click means "Do it" while
        // Tact asks, a double click repeats the last task: only the person's own click does either.
        tactPress = Pill.isTactEvent(e)
        if tactPress {
            log("pill: Tact's own click on the button ignored")
            Out.event("pill_click_refused", ["button": "pill", "why": "tact_event"])
            return
        }
        downAt = NSEvent.mouseLocation; dragged = false; longFired = false
        longTimer?.cancel()
        // The knob, or Option held: this press resizes (never a click, a long press or a move).
        if onGrip(convert(e.locationInWindow, from: nil)) || e.modifierFlags.contains(.option) {
            let g = glassRect
            resize = (Pill.scale, NSEvent.mouseLocation, grip.dir, max(40, hypot(g.width, g.height)))
            showGrip(true)
            return
        }
        let w = DispatchWorkItem { [weak self] in
            guard let self, self.downAt != nil, !self.dragged else { return }
            self.longFired = true; self.singleClick?.cancel()
            Out.event("pill_click", ["button": "long"])
        }
        longTimer = w
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5, execute: w)
    }
    override func mouseDragged(with e: NSEvent) {
        if tactPress { return }
        if let r = resize {
            let now = NSEvent.mouseLocation
            let along = (now.x - r.from.x) * r.dir.dx + (now.y - r.from.y) * r.dir.dy
            Pill.shared.userScale(r.scale * (1 + along / r.per), final: false)
            return
        }
        guard let start = downAt, let w = window else { return }
        let now = NSEvent.mouseLocation
        if !dragged && hypot(now.x - start.x, now.y - start.y) < 3 { return }
        if !dragged { showGrip(false) }
        dragged = true; longTimer?.cancel()
        w.setFrameOrigin(NSPoint(x: w.frame.origin.x + now.x - start.x, y: w.frame.origin.y + now.y - start.y))
        downAt = now
        Pill.shared.followBubble()
    }
    override func mouseUp(with e: NSEvent) {
        if tactPress || Pill.isTactEvent(e) { tactPress = false; return }
        longTimer?.cancel()
        defer { downAt = nil }
        if resize != nil {
            resize = nil
            Pill.shared.userScale(Pill.scale, final: true)
            if !hovering { showGrip(false) }
            return
        }
        if dragged { Pill.shared.dropped(); if hovering { showGrip(true) }; return }
        if longFired { return }
        if e.clickCount >= 2 { singleClick?.cancel(); Out.event("pill_click", ["button": "double"]); return }
        let w = DispatchWorkItem { Out.event("pill_click", ["button": "left"]) }
        singleClick = w
        DispatchQueue.main.asyncAfter(deadline: .now() + min(0.35, NSEvent.doubleClickInterval), execute: w)
    }
    // A pinch on a trackpad over the pill.
    override func magnify(with e: NSEvent) {
        if e.phase == .began || pinch == nil { pinch = Pill.scale }
        pinch = (pinch ?? Pill.scale) * (1 + e.magnification)
        let end = e.phase == .ended || e.phase == .cancelled
        Pill.shared.userScale(pinch ?? Pill.scale, final: end)
        if end { pinch = nil }
    }
    override func rightMouseDown(with e: NSEvent) {
        Out.event("pill_click", ["button": "right"])
        let menu = NSMenu()
        let p = Pill.shared
        for (title, item) in [("Talk", "talk"), ("Stop", "stop"), (p.muted ? "Listen again (Hey Tact)" : "Mute", p.muted ? "listen" : "mute"), ("Undo last task", "undo"),
                              ("Guide mode (show me, don't click)", "guide"), ("Fastest speed", "fastest"), ("Remembered tasks…", "memory"),
                              ("Show Tact panel", "panel"), ("Hide to the menu bar", "hide"), ("Quit Tact", "quit")] {
            if item == "guide" || item == "panel" || item == "quit" { menu.addItem(.separator()) }
            if item == "memory", !p.models.isEmpty {
                // The model that plans, picked here as in the panel's menu.
                let sub = NSMenu()
                for m in p.models {
                    let mi = NSMenuItem(title: m.label, action: #selector(menuPicked(_:)), keyEquivalent: "")
                    mi.representedObject = "model:" + m.id; mi.target = self; mi.state = m.id == p.model ? .on : .off
                    sub.addItem(mi)
                }
                let top = NSMenuItem(title: "Model", action: nil, keyEquivalent: ""); top.submenu = sub
                menu.addItem(top)
            }
            let mi = NSMenuItem(title: title, action: #selector(menuPicked(_:)), keyEquivalent: "")
            mi.representedObject = item
            mi.target = self
            if item == "guide" { mi.state = Pill.shared.guideMode ? .on : .off }
            if item == "fastest" { mi.state = Pill.shared.fastMode ? .on : .off }
            menu.addItem(mi)
        }
        menu.popUp(positioning: nil, at: convert(e.locationInWindow, from: nil), in: self)
    }
    @objc private func menuPicked(_ sender: NSMenuItem) {
        Out.event("pill_menu", ["item": sender.representedObject as? String ?? ""])
    }
}

/// The reply / live transcript bubble above the pill.
final class BubbleView: GlassView {
    let text = NSTextField(wrappingLabelWithString: "")
    override init(frame: NSRect) {
        super.init(frame: frame)
        radius = 12
        text.font = .systemFont(ofSize: Pill.bubbleFont)
        text.textColor = NSColor(white: 1, alpha: 0.94)
        text.maximumNumberOfLines = 6
        text.lineBreakMode = .byWordWrapping
        effect.addSubview(text)
    }
    required init?(coder: NSCoder) { nil }

    /// Glass size for this text, at most Pill.maxWidth wide.
    func glassSize(for s: String) -> NSSize {
        text.font = .systemFont(ofSize: Pill.bubbleFont)
        text.stringValue = s
        text.preferredMaxLayoutWidth = Pill.maxWidth - 24
        let fit = text.cell?.cellSize(forBounds: NSRect(x: 0, y: 0, width: Pill.maxWidth - 24, height: 400)) ?? .zero
        return NSSize(width: min(Pill.maxWidth, ceil(fit.width) + 24), height: ceil(fit.height) + 16)
    }
    override func layout() {
        super.layout()
        text.frame = effect.bounds.insetBy(dx: 12, dy: 8)
    }
    override func hitTest(_ p: NSPoint) -> NSView? {
        glassRect.contains(convert(p, from: superview)) ? self : nil
    }
    override func mouseUp(with e: NSEvent) { Out.event("pill_click", ["button": "bubble"]) }
}

// MARK: - controller

final class Pill {
    static let shared = Pill()
    /// Whether a mouse event on the button came from Tact itself: Hands tags every event it posts with
    /// adMagic, and an event posted by this process is Tact's even without the tag. The person's own
    /// clicks (and other assistive input, such as a switch or a head pointer) are neither, so they
    /// still work. Idea from skyfall (MIT): its confirm strip takes only an untagged click.
    static func isTactEvent(_ e: NSEvent?) -> Bool {
        guard let cg = e?.cgEvent else { return false }
        return isTactEvent(userData: cg.getIntegerValueField(.eventSourceUserData),
                           sourcePid: cg.getIntegerValueField(.eventSourceUnixProcessID))
    }
    static func isTactEvent(userData: Int64, sourcePid: Int64) -> Bool {
        userData == adMagic || sourcePid == Int64(getpid())
    }
    /// How big Antdrive draws itself (settings command; the user can just ask: "make your text bigger").
    ///   scale      the floating button itself: its height, the orb, the waveform, the buttons
    ///   textScale  the words: the step text in the button, the reply bubble, the button titles
    ///   orbScale   the glowing dot alone, inside the button
    /// The button grows as far as its words need, so bigger text never gets clipped.
    static var scale: CGFloat = 1
    static var textScale: CGFloat = 1
    static var orbScale: CGFloat = 1
    static let scaleRange: ClosedRange<CGFloat> = 0.75...2.5
    static let orbRange: ClosedRange<CGFloat> = 0.6...2.2
    static var labelFont: CGFloat { (13 * textScale * 2).rounded() / 2 }
    static var bubbleFont: CGFloat { (12.5 * textScale * 2).rounded() / 2 }
    static var height: CGFloat { max((36 * scale).rounded(), ceil(labelFont * 2.3)) }
    static var orbSide: CGFloat { min((14 * scale * orbScale).rounded(), height - 8) }
    static var maxWidth: CGFloat {
        let screen = NSScreen.screens.first?.visibleFrame.width ?? 1440
        return min((260 * max(scale, textScale)).rounded(), screen - 2 * margin - 2 * GlassView.pad, 900)
    }
    /// What the sizes come to, in points (returned by `settings`, so a check needs no screenshot).
    static var metrics: [String: Any] {
        ["scale": Double(scale), "text_scale": Double(textScale), "orb_scale": Double(orbScale), "height": Double(height), "orb": Double(orbSide),
         "label_font": Double(labelFont), "bubble_font": Double(bubbleFont), "button_font": Double(PillButton.fontSize), "max_width": Double(maxWidth)]
    }
    /// The sizes on screen right now, in points (settings {frames: true}; for tests).
    func frames() -> [String: Any] {
        var out: [String: Any] = ["built": false]
        DispatchQueue.main.sync { [self] in
            guard built else { return }
            view.layoutSubtreeIfNeeded(); bubble.layoutSubtreeIfNeeded()
            out = ["built": true, "visible": panel.isVisible, "panel": [Double(panel.frame.width), Double(panel.frame.height)],
                   "orb": [Double(view.orb.frame.width), Double(view.orb.frame.height)], "label": [Double(view.label.frame.width), Double(view.label.frame.height)],
                   "wave": [Double(view.wave.frame.width), Double(view.wave.frame.height)], "buttons": view.buttons.map { [Double($0.frame.width), Double($0.frame.height)] },
                   "bubble_visible": bubblePanel.isVisible, "bubble": [Double(bubblePanel.frame.width), Double(bubblePanel.frame.height)],
                   "origin": [Double(panel.frame.minX), Double(panel.frame.minY)],
                   // Where it is going (not where an animation has got to), in top-left global points as the page uses.
                   "glass": Self.topLeft(shownFrame.insetBy(dx: GlassView.pad, dy: GlassView.pad)),
                   "bubble_glass": bubblePanel.isVisible ? Self.topLeft(bubbleFrame(for: shownFrame).insetBy(dx: GlassView.pad, dy: GlassView.pad)) as Any : NSNull(),
                   "align": growsRight ? "left" : "right", "dodging": dodge != nil, "avoid": avoid.map { Self.topLeft($0) },
                   "display": Self.key(screen(at: NSPoint(x: shownFrame.midX, y: shownFrame.midY))), "home_display": homeDisplay as Any? ?? NSNull(),
                   "main_display": NSScreen.screens.first.map(Self.key) ?? "", "snap": Self.snapEdges,
                   "visible_frame": Self.topLeft(screen(at: NSPoint(x: shownFrame.midX, y: shownFrame.midY)).visibleFrame)]
        }
        return out
    }
    /// Where Tact's cursor buds from and merges back into (LiquidCursor.swift): the round end of the glass
    /// around the orb, where the button is going (Cocoa global), the orb's colours, and how long its own
    /// move or growth still takes. nil while it is hidden. Main thread only.
    func budSource() -> (centre: NSPoint, radius: CGFloat, colors: [CGColor], settle: Double)? {
        guard built, panel.isVisible, panel.alphaValue > 0.05 else { return nil }
        let g = shownFrame.insetBy(dx: GlassView.pad, dy: GlassView.pad), r = g.height / 2
        return (NSPoint(x: g.minX + r, y: g.midY), r, view.orb.colors, max(0, settledAt.timeIntervalSinceNow))
    }
    /// A picture of the button (and its bubble, if one shows) as drawn now, on a dark backdrop, saved as
    /// PNG at 2x: for Tact's own setup page. Drawn from the views themselves, so nothing else on the
    /// screen can be in it and no screen recording is involved. settings {pill_snapshot: path}.
    func snapshot(to path: String) -> Bool {
        var ok = false
        DispatchQueue.main.sync { [self] in
            guard built else { return }
            view.layoutSubtreeIfNeeded(); bubble.layoutSubtreeIfNeeded()
            let pf = panel.frame, bf = bubblePanel.isVisible ? bubblePanel.frame : .zero
            let all = bf == .zero ? pf : pf.union(bf)
            let scale: CGFloat = 2
            guard let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(all.width * scale), pixelsHigh: Int(all.height * scale), bitsPerSample: 8,
                                             samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0) else { return }
            rep.size = all.size
            NSGraphicsContext.saveGraphicsState()
            let ctx = NSGraphicsContext(bitmapImageRep: rep)!
            NSGraphicsContext.current = ctx
            NSColor(srgbRed: 0.17, green: 0.19, blue: 0.24, alpha: 1).setFill(); NSRect(origin: .zero, size: all.size).fill()
            func put(_ v: GlassView, _ f: NSRect) {
                // The frosted glass can't be drawn off screen: a dark glass stands in for it.
                let origin = NSPoint(x: f.minX - all.minX, y: f.minY - all.minY)
                let g = v.glassRect.offsetBy(dx: origin.x, dy: origin.y), r = min(v.radius, g.height / 2)
                NSColor(white: 0.1, alpha: 0.92).setFill(); NSBezierPath(roundedRect: g, xRadius: r, yRadius: r).fill()
                NSColor(white: 1, alpha: 0.14).setStroke(); let b = NSBezierPath(roundedRect: g.insetBy(dx: 0.25, dy: 0.25), xRadius: r, yRadius: r); b.lineWidth = 0.5; b.stroke()
                if let img = v.bitmapImageRepForCachingDisplay(in: v.bounds) {
                    v.cacheDisplay(in: v.bounds, to: img)
                    img.draw(in: NSRect(origin: origin, size: v.bounds.size), from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true, hints: nil)
                }
                // Layers (the orb's gradient, rings and check) aren't in the cached image: render the orb's layer tree.
                if let pv = v as? PillView, let layer = pv.orb.layer {
                    let o = pv.orb.convert(pv.orb.bounds, to: v)
                    ctx.cgContext.saveGState()
                    ctx.cgContext.translateBy(x: origin.x + o.minX, y: origin.y + o.minY)
                    layer.render(in: ctx.cgContext)
                    ctx.cgContext.restoreGState()
                }
            }
            put(view, pf)
            if bf != .zero { put(bubble, bf) }
            NSGraphicsContext.restoreGraphicsState()
            ok = (try? rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: path))) != nil
        }
        return ok
    }
    /// Accessibility settings (settings command): dwell-to-click, high contrast.
    static var dwellMs = 0
    static var highContrast = false
    /// Re-lays the pill out after a size change.
    func refresh(animated: Bool = true) {
        DispatchQueue.main.async { [self] in
            guard built else { return }
            view.setActions(view.buttons.map { ["id": $0.actionID, "title": $0.title] })
            apply(animated: animated)
            // A bubble on screen is drawn again at the new text size.
            if bubblePanel.isVisible, !bubble.text.stringValue.isEmpty {
                let size = bubble.glassSize(for: bubble.text.stringValue), pad = GlassView.pad
                bubblePanel.setContentSize(NSSize(width: size.width + 2 * pad, height: size.height + 2 * pad))
                bubble.needsLayout = true
                followBubble()
            }
        }
    }
    static let margin: CGFloat = 16
    /// Let go within this far of a screen's side (or top or bottom) and the button goes to it.
    static let snapDistance: CGFloat = 24
    /// settings {pill_snap: true}: every drop goes to the nearer side of the screen (as before 0.17).
    static var snapEdges = false
    /// How far the button keeps from what Tact is about to act on.
    static let avoidGap: CGFloat = 10

    // AppKit objects are created on the main thread, on first use (build()).
    private lazy var panel = PillPanel()
    private lazy var bubblePanel = PillPanel()
    private lazy var view = PillView(frame: .zero)
    private lazy var bubble = BubbleView(frame: .zero)
    private var state = "idle"
    /// Guide mode is on in the app: the menu shows a check mark.
    var guideMode = false
    /// The right-click menu's model list and whether Tact is muted (sent by the app).
    var models: [(id: String, label: String)] = []
    var model = ""
    var muted = false
    /// Pinned at its left end (it sits in the left half of its screen): the glass grows to the right.
    private var alignLeft = false
    /// Fastest speed is on in the app: the menu shows a check mark and the text a ⚡ sign.
    var fastMode = false
    private var rawText = ""
    private var doneTimer: DispatchWorkItem?
    private var bubbleTimer: DispatchWorkItem?
    private var built = false
    private var listening = false
    private static let posFile = Root.dir.appendingPathComponent("pill.json")

    /// Where the user put it: the pinned bottom corner of the glass (bottom-right, or bottom-left when
    /// alignLeft), in Cocoa global coordinates.
    private var anchor = NSPoint.zero
    /// The spot the user chose on each display (by display UUID), relative to that display: {edge, x, y}.
    private var spots: [String: [String: Any]] = [:]
    /// The display it was last put on. While that display is gone it waits on the main display.
    private var homeDisplay: String?
    /// What Tact is about to act on (pill_avoid), Cocoa global; while set, the button keeps off it.
    private var avoid: [NSRect] = []
    /// Where it stands aside meanwhile (nil: at home).
    private var dodge: (anchor: NSPoint, left: Bool)?
    /// The frame it was last given (an animation may still be on its way there).
    private var shownFrame = NSRect.zero
    private var shownAnchor = NSPoint.zero
    /// When the last move's animation ends.
    private var settledAt = Date.distantPast
    /// The glass grows to the right (pinned at its left end), wherever it stands now.
    var growsRight: Bool { dodge?.left ?? alignLeft }

    private func build() {
        guard !built else { return }
        built = true
        panel.contentView = view
        bubblePanel.contentView = bubble
        bubblePanel.ignoresMouseEvents = false
        restore()
        apply(animated: false)
        // A display was plugged in, unplugged or rearranged: back to the spot kept for the display it
        // was put on if that display is here, else onto the main display, always on a screen.
        NotificationCenter.default.addObserver(forName: NSApplication.didChangeScreenParametersNotification,
                                               object: nil, queue: .main) { [weak self] _ in
            guard let self else { return }
            self.restore(); self.dodge = nil; self.apply(animated: false)
        }
    }

    // MARK: places (main thread)

    /// Top-left global points (the page's, AX's) <-> Cocoa global (bottom-left of the main display).
    private static var mainHeight: CGFloat { NSScreen.screens.first?.frame.height ?? 0 }
    static func cocoa(_ r: CGRect) -> NSRect { NSRect(x: r.minX, y: mainHeight - r.minY - r.height, width: r.width, height: r.height) }
    static func topLeft(_ r: NSRect) -> [Double] { [Double(r.minX), Double(mainHeight - r.maxY), Double(r.width), Double(r.height)] }
    /// A display's lasting name (it survives reboots and replugging).
    static func key(_ s: NSScreen) -> String {
        guard let n = s.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber,
              let u = CGDisplayCreateUUIDFromDisplayID(n.uint32Value)?.takeRetainedValue(),
              let str = CFUUIDCreateString(nil, u) else { return "main" }
        return str as String
    }
    private func screen(at p: NSPoint) -> NSScreen {
        NSScreen.screens.first { $0.frame.contains(p) } ?? NSScreen.screens.first ?? NSScreen.main ?? NSScreen()
    }
    /// A point just inside the glass at this anchor, to tell which display it is on.
    private func inside(_ a: NSPoint, left: Bool) -> NSPoint { NSPoint(x: left ? a.x + 1 : a.x - 1, y: a.y + 1) }

    private func defaultAnchor() -> NSPoint {
        let s = NSScreen.screens.first?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1440, height: 900)
        return NSPoint(x: s.maxX - Self.margin, y: s.minY + Self.margin)
    }

    /// An anchor moved so the idle button lies wholly on the display it is on (the main one if none).
    private func onScreen(_ a: NSPoint, left: Bool) -> NSPoint {
        let v = screen(at: inside(a, left: left)).visibleFrame, h = Self.height
        let x = left ? min(max(a.x, v.minX), v.maxX - h) : min(max(a.x, v.minX + h), v.maxX)
        return NSPoint(x: x, y: min(max(a.y, v.minY), v.maxY - h))
    }

    /// Reads pill.json: {display, displays: {uuid: {edge, x, y}}}; the older {right|left, bottom} too.
    private func restore() {
        if let at = ProcessInfo.processInfo.environment["ANTDRIVE_PILL_AT"]?.split(separator: ",").compactMap({ Double($0) }), at.count == 2 {
            // Tests put their own button somewhere else, so it never sits on top of the user's.
            anchor = NSPoint(x: at[0], y: at[1]); alignLeft = false; return
        }
        let st = (try? Data(contentsOf: Self.posFile)).flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] } ?? [:]
        spots = st["displays"] as? [String: [String: Any]] ?? [:]
        homeDisplay = st["display"] as? String
        func put(_ s: NSScreen, _ e: [String: Any]?) -> Bool {
            guard let e, let x = (e["x"] as? NSNumber)?.doubleValue, let y = (e["y"] as? NSNumber)?.doubleValue else { return false }
            let f = s.frame, left = (e["edge"] as? String) == "left"
            alignLeft = left; anchor = onScreen(NSPoint(x: left ? f.minX + x : f.maxX - x, y: f.minY + y), left: left)
            return true
        }
        if let h = homeDisplay, let s = NSScreen.screens.first(where: { Self.key($0) == h }), put(s, spots[h]) { return }
        if let m = NSScreen.screens.first, put(m, spots[Self.key(m)]) { return }
        if let r = ((st["right"] ?? st["left"]) as? NSNumber)?.doubleValue, let b = (st["bottom"] as? NSNumber)?.doubleValue {
            let p = NSPoint(x: r, y: b), left = st["left"] != nil
            if NSScreen.screens.contains(where: { $0.frame.contains(inside(p, left: left)) }) { alignLeft = left; anchor = onScreen(p, left: left); return }
        }
        alignLeft = false; anchor = defaultAnchor()
    }

    func savePosition() {
        let s = screen(at: inside(anchor, left: alignLeft)), f = s.frame, k = Self.key(s)
        spots[k] = ["edge": alignLeft ? "left" : "right", "x": Double(alignLeft ? anchor.x - f.minX : f.maxX - anchor.x), "y": Double(anchor.y - f.minY)]
        homeDisplay = k
        try? FileManager.default.createDirectory(at: Self.posFile.deletingLastPathComponent(), withIntermediateDirectories: true)
        if let d = try? JSONSerialization.data(withJSONObject: ["display": k, "displays": spots], options: [.sortedKeys]) { try? d.write(to: Self.posFile) }
        Out.event("pill_moved", [alignLeft ? "left" : "right": anchor.x, "bottom": anchor.y, "display": k])
    }

    /// The user let go of it after a drag (or pill {drop_at}): it stays where it was let go, on that
    /// display, unless it was let go within snapDistance of a side (or snapping is on).
    func dropped() { settle(glass: panel.frame.insetBy(dx: GlassView.pad, dy: GlassView.pad)) }
    private func settle(glass g: NSRect) {
        let v = screen(at: NSPoint(x: g.midX, y: g.midY)).visibleFrame
        alignLeft = g.midX < v.midX // pinned at the nearer side, so it grows toward the middle
        var x = alignLeft ? g.minX : g.maxX, y = g.minY
        let side = alignLeft ? g.minX - v.minX : v.maxX - g.maxX
        if Self.snapEdges || side < Self.snapDistance { x = alignLeft ? v.minX + Self.margin : v.maxX - Self.margin }
        if g.minY - v.minY < Self.snapDistance { y = v.minY + Self.margin }
        else if v.maxY - g.maxY < Self.snapDistance { y = v.maxY - Self.margin - Self.height }
        anchor = onScreen(NSPoint(x: x, y: y), left: alignLeft)
        avoid = []; dodge = nil // where the user puts it is where it goes
        apply(animated: true)
        savePosition()
    }

    /// pill {place, display}: a spot in words (top, bottom, left, right, middle, and their corners; "away": the
    /// corner farthest from the pointer; "": where it is now) on this display, the next one or the main one.
    func place(_ spot: String, display: String?) {
        if !panel.isVisible { apply(animated: false) }
        let screens = NSScreen.screens
        guard !screens.isEmpty else { return }
        let g = shownFrame.insetBy(dx: GlassView.pad, dy: GlassView.pad)
        let here = screen(at: NSPoint(x: g.midX, y: g.midY))
        var s = here
        if display == "next", let i = screens.firstIndex(of: here) { s = screens[(i + 1) % screens.count] }
        else if display == "main" { s = screens[0] }
        let v = s.visibleFrame, h0 = here.visibleFrame, m = Self.margin, w = g.width, h = g.height
        let words = spot.lowercased()
        // By default the same place relative to the display (moving to another one keeps the spot).
        var cx = v.minX + (g.midX - h0.minX) / max(h0.width, 1) * v.width
        var cy = v.minY + (g.midY - h0.minY) / max(h0.height, 1) * v.height
        let left = v.minX + m + w / 2, right = v.maxX - m - w / 2, top = v.maxY - m - h / 2, bottom = v.minY + m + h / 2
        if words == "away" {
            let p = NSEvent.mouseLocation
            let corners = [NSPoint(x: left, y: top), NSPoint(x: right, y: top), NSPoint(x: left, y: bottom), NSPoint(x: right, y: bottom)]
            let far = corners.max { hypot($0.x - p.x, $0.y - p.y) < hypot($1.x - p.x, $1.y - p.y) }!
            cx = far.x; cy = far.y
        } else if !words.isEmpty {
            let named = words.contains("left") || words.contains("right") || words.contains("top") || words.contains("bottom")
            cx = words.contains("left") ? left : words.contains("right") ? right : (named ? cx : v.midX)
            cy = words.contains("top") ? top : words.contains("bottom") ? bottom : (named ? cy : v.midY)
            if words.contains("middle") || words.contains("center") || words.contains("centre") {
                if !(words.contains("left") || words.contains("right")) { cx = v.midX }
                if !(words.contains("top") || words.contains("bottom")) { cy = v.midY }
            }
        }
        cx = min(max(cx, left), right); cy = min(max(cy, bottom), top)
        settle(glass: NSRect(x: cx - w / 2, y: cy - h / 2, width: w, height: h))
    }

    /// pill {reset}: where and how big it first was (the main display's bottom right, normal size).
    func resetPlace() {
        alignLeft = false; anchor = defaultAnchor(); avoid = []; dodge = nil
        userScale(1, final: true)
        apply(animated: true)
        savePosition()
    }

    /// A size set by hand (the knob, Option-drag, a pinch, or pill {user_scale}): in 5% steps, within
    /// Pill.scaleRange. `final`: the gesture ended; the page is told, so its slider follows.
    func userScale(_ s: CGFloat, final: Bool) {
        let q = (min(max(s, Self.scaleRange.lowerBound), Self.scaleRange.upperBound) * 20).rounded() / 20
        if q != Self.scale { Self.scale = q; refresh(animated: false) }
        if final { Out.event("pill_resized", ["scale": Double(Self.scale)]) }
    }

    /// The panel's frame for the glass pinned at `a`, moved onto its display if the words make it run off.
    private func frameFor(_ a: NSPoint, left: Bool, collapsed: Bool) -> NSRect {
        let pad = GlassView.pad, gw = view.glassWidth(collapsed: collapsed)
        var f = NSRect(x: left ? a.x - pad : a.x - gw - pad, y: a.y - pad, width: gw + 2 * pad, height: Self.height + 2 * pad)
        let v = screen(at: inside(a, left: left)).visibleFrame, g = f.insetBy(dx: pad, dy: pad)
        if g.maxX > v.maxX { f.origin.x -= g.maxX - v.maxX }
        if g.minX < v.minX { f.origin.x += v.minX - g.minX }
        if g.maxY > v.maxY { f.origin.y -= g.maxY - v.maxY }
        if g.minY < v.minY { f.origin.y += v.minY - g.minY }
        return f
    }

    /// Where the bubble goes for a pill at `f`: just above it on the side it is pinned to, or just
    /// below when there is no room above; kept on the display.
    private func bubbleFrame(for f: NSRect, left: Bool? = nil) -> NSRect {
        let b = bubblePanel.frame.size, pad = GlassView.pad
        let v = screen(at: NSPoint(x: f.midX, y: f.midY)).visibleFrame
        var x = (left ?? growsRight) ? f.minX : f.maxX - b.width, y = f.maxY - 2 * pad + 6
        if y + b.height - pad > v.maxY { y = f.minY + 2 * pad - 6 - b.height }
        x = min(max(x, v.minX - pad), v.maxX - b.width + pad)
        return NSRect(origin: NSPoint(x: x, y: y), size: b)
    }

    /// Whether the button at `f` (and its bubble, if one shows) would cover what Tact acts on.
    private func covers(_ f: NSRect, left: Bool) -> Bool {
        guard !avoid.isEmpty else { return false }
        let pad = GlassView.pad
        var mine = f.insetBy(dx: pad, dy: pad)
        if bubblePanel.isVisible { mine = mine.union(bubbleFrame(for: f, left: left).insetBy(dx: pad, dy: pad)) }
        return avoid.contains { $0.insetBy(dx: -Self.avoidGap, dy: -Self.avoidGap).intersects(mine) }
    }

    /// The nearest place that covers none of it: just below, above, left or right of it, else the
    /// other side of the display or one of its corners. nil if nowhere on the display is clear.
    private func findDodge(collapsed: Bool) -> (anchor: NSPoint, left: Bool)? {
        let home = frameFor(anchor, left: alignLeft, collapsed: collapsed)
        let v = screen(at: inside(anchor, left: alignLeft)).visibleFrame
        let t = avoid.reduce(NSRect.null) { $0.union($1) }.insetBy(dx: -Self.avoidGap - 2, dy: -Self.avoidGap - 2)
        var mine = home.insetBy(dx: GlassView.pad, dy: GlassView.pad)
        if bubblePanel.isVisible { mine = mine.union(bubbleFrame(for: home, left: alignLeft).insetBy(dx: GlassView.pad, dy: GlassView.pad)) }
        var best: (anchor: NSPoint, left: Bool, d: CGFloat)?
        func consider(_ a: NSPoint, _ left: Bool) {
            guard v.contains(inside(a, left: left)) else { return }
            let f = frameFor(a, left: left, collapsed: collapsed)
            guard !covers(f, left: left) else { return }
            let d = hypot(f.midX - home.midX, f.midY - home.midY)
            if best == nil || d < best!.d { best = (a, left, d) }
        }
        let l = alignLeft
        consider(NSPoint(x: anchor.x, y: anchor.y + t.minY - mine.maxY), l)  // below it
        consider(NSPoint(x: anchor.x, y: anchor.y + t.maxY - mine.minY), l)  // above it
        consider(NSPoint(x: anchor.x + t.minX - mine.maxX, y: anchor.y), l)  // to its left
        consider(NSPoint(x: anchor.x + t.maxX - mine.minX, y: anchor.y), l)  // to its right
        let m = Self.margin
        for (x, left) in [(v.maxX - m, false), (v.minX + m, true)] {
            for y in [anchor.y, v.minY + m, v.maxY - m - Self.height] { consider(NSPoint(x: x, y: y), left) }
        }
        return best.map { ($0.anchor, $0.left) }
    }

    /// pill_avoid: keep off these (top-left global points); none: back home. Replies once it is there.
    func avoid(_ frames: [CGRect]) -> [String: Any] {
        var out: [String: Any] = [:], moved = false
        DispatchQueue.main.sync { [self] in
            build()
            let before = dodge?.anchor ?? anchor
            avoid = frames.filter { $0.width > 0 && $0.height > 0 }.map(Self.cocoa)
            if avoid.isEmpty { dodge = nil }
            // A hidden button ("Hide to the menu bar") stays hidden; it is placed when it shows.
            if panel.isVisible { apply(animated: true) }
            moved = !avoid.isEmpty && (dodge?.anchor ?? anchor) != before
            out = ["dodging": dodge != nil, "moved": moved, "glass": Self.topLeft(shownFrame.insetBy(dx: GlassView.pad, dy: GlassView.pad))]
        }
        // The click must not land on the button on its way: when it stood aside, answer once it has
        // got there. (Not moved, or going home: at once.)
        let wait = settledAt.timeIntervalSinceNow
        if moved, wait > 0 { Thread.sleep(forTimeInterval: min(wait + 0.02, 0.5)) }
        return out
    }

    // MARK: commands (any thread)

    func update(_ a: [String: Any]) {
        DispatchQueue.main.async { [self] in
            build()
            if let v = a["visible"] as? Bool, !v { panel.orderOut(nil); bubblePanel.orderOut(nil); return }
            // What a drag and a resize by hand do, for tests and for asking ("move your button to the top left"):
            // drop_at [x, y] (top-left global points of the glass's middle), user_scale.
            if let p = a["drop_at"] as? [NSNumber], p.count == 2 {
                if !panel.isVisible { apply(animated: false) }
                let g = shownFrame.insetBy(dx: GlassView.pad, dy: GlassView.pad), c = Self.cocoa(CGRect(x: p[0].doubleValue, y: p[1].doubleValue, width: 0, height: 0)).origin
                settle(glass: NSRect(x: c.x - g.width / 2, y: c.y - g.height / 2, width: g.width, height: g.height))
            }
            if let u = (a["user_scale"] as? NSNumber)?.doubleValue { userScale(CGFloat(u), final: true) }
            // Asked in plain words ("move your button to the top right", "… to the other screen", "get out of
            // the way", "reset your button"): place {spot, display}, reset.
            if (a["reset"] as? Bool) == true { resetPlace() }
            if a["place"] != nil || a["display"] != nil { place(a["place"] as? String ?? "", display: a["display"] as? String) }
            if let g = a["guide"] as? Bool { guideMode = g }
            if let s = a["state"] as? String { setState(s) }
            if let f = a["fast"] as? Bool { fastMode = f }
            if let t = a["text"] as? String { rawText = t }
            if a["text"] != nil || a["fast"] != nil {
                let words = fastMode && !rawText.isEmpty && !rawText.hasPrefix("⚡") ? "⚡ " + rawText : rawText
                // From one step to the next ("Planning…", "Clicking Save", "Typing in Search") the words cross-fade.
                if words != view.label.stringValue, !view.label.stringValue.isEmpty, !words.isEmpty, ["planning", "working", "guide"].contains(state), !DrawStyle.reduceMotion {
                    view.label.wantsLayer = true
                    let fade = CATransition(); fade.type = .fade; fade.duration = 0.2
                    view.label.layer?.add(fade, forKey: "words")
                }
                view.label.stringValue = words
            }
            if let l = (a["level"] as? NSNumber)?.doubleValue { view.wave.setLevel(l) }
            if let m = a["menu"] as? [String: Any] {
                models = (m["models"] as? [[String: Any]] ?? []).compactMap { x in (x["id"] as? String).map { ($0, x["label"] as? String ?? $0) } }
                model = m["model"] as? String ?? ""; muted = m["muted"] as? Bool ?? false
            }
            if a.keys.contains("progress") { view.orb.progress((a["progress"] as? NSNumber)?.doubleValue) }
            if let fx = a["fx"] as? String { if fx == "fail" { view.shake() } else { view.orb.effect(fx) } }
            // Buttons ("Do it" / "Cancel", "Undo"): pill_click {button: id}. Cleared by any update
            // that sets a state without them.
            if let acts = a["actions"] as? [[String: Any]] { view.setActions(acts) }
            else if a["state"] != nil { view.setActions([]) }
            apply(animated: true)
            if a.keys.contains("bubble") {
                if let b = a["bubble"] as? String, !b.isEmpty {
                    showBubble(b, ms: (a["bubble_ms"] as? NSNumber)?.intValue)
                } else { hideBubble() }
            }
        }
    }

    func setLevel(_ l: Double) {
        DispatchQueue.main.async { [self] in if built { view.wave.setLevel(l); if listening { view.orb.voice(l) } } }
    }

    /// The state and what moves on the button now (settings {pill_motion: true}; for tests).
    func motion() -> [String: Any] {
        var out: [String: Any] = [:]
        DispatchQueue.main.sync { [self] in
            guard built else { return }
            out = view.orb.motion
            out["state"] = state; out["text"] = view.label.stringValue
            out["ask_pulse"] = view.effect.layer?.animation(forKey: "ask") != nil
        }
        return out
    }

    /// Microphone level from the helper's own listener (drives the waveform while listening).
    func micLevel(_ l: Double) { DispatchQueue.main.async { [self] in if built && listening { view.wave.setLevel(l); view.orb.voice(l) } } }

    // MARK: drawing (main thread)

    private func setState(_ s: String) {
        state = s
        doneTimer?.cancel(); doneTimer = nil
        listening = s == "listening"
        if !listening { view.orb.voiceOff() }
        if s != "working" && s != "planning" { view.orb.progress(nil) } // (planning the next steps keeps the arc)
        // Live speech keeps its latest words in view (the start is cut when it runs long); everything else keeps its start.
        view.label.lineBreakMode = (s == "listening" || s == "heard") ? .byTruncatingHead : .byTruncatingTail
        view.showWave = listening
        view.wave.run(listening)
        view.orb.spin(s == "working" || s == "planning", slow: s == "planning")
        view.border = (s == "confirm" || s == "sending" || s == "countdown") ? NSColor(hex: 0xf2a33a) : nil
        // Asking (or about to do something you can still stop): the orange hairline breathes, so a
        // question waiting for you catches the eye. Still with Reduce Motion.
        view.effect.layer?.removeAnimation(forKey: "ask")
        if view.border != nil, !DrawStyle.reduceMotion {
            let a = CABasicAnimation(keyPath: "borderWidth")
            a.fromValue = 1.2; a.toValue = 2.6; a.duration = 0.9; a.autoreverses = true; a.repeatCount = .infinity
            a.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
            view.effect.layer?.add(a, forKey: "ask")
        }
        switch s {
        case "listening": view.orb.setColors(0x7cf0a4, 0x1f9d55); view.orb.breathe(true, fast: true)
        case "done": view.orb.setColors(0x7cf0a4, 0x1f9d55); view.orb.breathe(false)
        case "error": view.orb.setColors(0xff8a7a, 0xc8372d); view.orb.breathe(false)
        case "paused": view.orb.setColors(0x9db4ff, 0x4a63c8); view.orb.breathe(true)
        case "guide": view.orb.setColors(0xc9a2ff, 0x7b4fd6); view.orb.breathe(true, fast: true)
        case "working": view.orb.setColors(0xf6a840, 0xd8612e); view.orb.breathe(true, fast: true)
        case "planning": view.orb.setColors(0xffd68a, 0xe58e3c); view.orb.breathe(true)
        default: view.orb.setColors(0xf6a840, 0xd8612e); view.orb.breathe(true)
        }
        if s == "idle" { view.label.stringValue = "" }
        if s == "done" {
            let w = DispatchWorkItem { [weak self] in
                guard let self else { return }
                self.setState("idle"); self.apply(animated: true)
            }
            doneTimer = w
            DispatchQueue.main.asyncAfter(deadline: .now() + 2, execute: w)
        }
    }

    private func apply(animated: Bool) {
        let collapsed = state == "idle" || (view.label.stringValue.isEmpty && !listening)
        // Moves and growth are motion: none when the person asked macOS to reduce it.
        let animated = animated && !DrawStyle.reduceMotion
        // At home, unless that covers what Tact is about to act on; a place aside, once found, is kept
        // while it stays clear (no hopping about from step to step).
        var frame = frameFor(anchor, left: alignLeft, collapsed: collapsed)
        if avoid.isEmpty { dodge = nil }
        else {
            if let d = dodge {
                let f = frameFor(d.anchor, left: d.left, collapsed: collapsed)
                if covers(f, left: d.left) { dodge = nil } else { frame = f }
            }
            if dodge == nil, covers(frame, left: alignLeft), let d = findDodge(collapsed: collapsed) {
                dodge = d; frame = frameFor(d.anchor, left: d.left, collapsed: collapsed)
            }
        }
        // Moved (aside, back home, or put somewhere new), as against only growing or shrinking in place.
        let pinned = dodge?.anchor ?? anchor, moved = pinned != shownAnchor
        shownFrame = frame; shownAnchor = pinned
        view.needsLayout = true // (the knob changes corners with the side it is pinned to)
        if !panel.isVisible { panel.setFrame(frame, display: true); panel.orderFrontRegardless() }
        if animated && panel.frame != frame {
            NSAnimationContext.runAnimationGroup { ctx in
                ctx.duration = moved ? 0.18 : 0.22
                ctx.timingFunction = moved ? CAMediaTimingFunction(name: .easeInEaseOut)
                    : CAMediaTimingFunction(controlPoints: 0.2, 0.9, 0.25, 1.08) // slight overshoot
                ctx.allowsImplicitAnimation = true
                panel.animator().setFrame(frame, display: true)
                view.layoutSubtreeIfNeeded()
            }
            settledAt = Date().addingTimeInterval(moved ? 0.18 : 0.22)
        } else {
            panel.setFrame(frame, display: true)
        }
        view.needsLayout = true
        followBubble(target: frame)
    }

    private func showBubble(_ s: String, ms: Int?) {
        bubbleTimer?.cancel(); bubbleTimer = nil
        let size = bubble.glassSize(for: s)
        let pad = GlassView.pad
        bubblePanel.setContentSize(NSSize(width: size.width + 2 * pad, height: size.height + 2 * pad))
        bubble.needsLayout = true
        if !bubblePanel.isVisible { bubblePanel.alphaValue = 0; bubblePanel.orderFrontRegardless() }
        // A bubble can cover what Tact is about to act on: the two stand aside together.
        if !avoid.isEmpty { apply(animated: true) } else { followBubble() }
        NSAnimationContext.runAnimationGroup { $0.duration = 0.18; bubblePanel.animator().alphaValue = 1 }
        if let ms, ms > 0 {
            let w = DispatchWorkItem { [weak self] in self?.hideBubble() }
            bubbleTimer = w
            DispatchQueue.main.asyncAfter(deadline: .now() + .milliseconds(ms), execute: w)
        }
    }

    private func hideBubble() {
        bubbleTimer?.cancel(); bubbleTimer = nil
        guard bubblePanel.isVisible else { return }
        NSAnimationContext.runAnimationGroup({ $0.duration = 0.25; bubblePanel.animator().alphaValue = 0 },
                                             completionHandler: { [weak self] in
            guard let self, self.bubblePanel.alphaValue < 0.05 else { return }
            self.bubblePanel.orderOut(nil)
        })
    }

    /// Keeps the bubble just above the pill (below it at a display's top), on the side it is pinned to.
    func followBubble(target: NSRect? = nil) {
        bubblePanel.setFrameOrigin(bubbleFrame(for: target ?? panel.frame).origin)
    }
}
