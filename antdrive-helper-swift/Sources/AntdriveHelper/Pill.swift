// The floating Antdrive button, drawn natively: a small glass pill above every app and Space.
//
//   pill {visible?, state, text?, bubble?, bubble_ms?, level?} -> ok
//   pill_level {level}                                         -> ok (cheap, ~10/s)
//   events: pill_click {button}, pill_menu {item}, pill_moved {right, bottom}
//
// States: idle (a 36 pt glowing orb), listening (green orb + waveform), heard, planning (a light
// amber orb, its shimmer turning slowly: "Planning…"), working (shimmering orb + what it is doing,
// "Clicking Save"; the words fade from one step to the next), confirm (orange hairline that breathes
// while it waits for you), done (green, then back to idle after 2 s), error,
// paused (blue: waiting for the user, e.g. Guide mode's "your turn"), guide (violet), countdown.
// The pill is one non-activating panel, the reply bubble another, both click-through outside their
// shapes. Our own screen capture excludes the helper's windows, so the model never sees them.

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
    override func mouseEntered(with e: NSEvent) { Out.event("pill_hover", ["on": true]) }
    override func mouseExited(with e: NSEvent) { Out.event("pill_hover", ["on": false]) }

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
    }

    // Clicks only count on the glass; the transparent margin passes them through.
    override func hitTest(_ p: NSPoint) -> NSView? {
        let local = convert(p, from: superview)
        let rr = glassRect.height / 2
        guard NSBezierPath(roundedRect: glassRect, xRadius: rr, yRadius: rr).contains(local) else { return nil }
        for b in buttons where !b.isHidden {
            if b.frame.contains(effect.convert(local, from: self)) { return b }
        }
        return self
    }

    // A press held for half a second is "long" (talk); two clicks are "double" (repeat the last task);
    // one click waits that long to be sure it isn't the first of two.
    override func mouseDown(with e: NSEvent) {
        downAt = NSEvent.mouseLocation; dragged = false; longFired = false
        longTimer?.cancel()
        let w = DispatchWorkItem { [weak self] in
            guard let self, self.downAt != nil, !self.dragged else { return }
            self.longFired = true; self.singleClick?.cancel()
            Out.event("pill_click", ["button": "long"])
        }
        longTimer = w
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5, execute: w)
    }
    override func mouseDragged(with e: NSEvent) {
        guard let start = downAt, let w = window else { return }
        let now = NSEvent.mouseLocation
        if !dragged && hypot(now.x - start.x, now.y - start.y) < 3 { return }
        dragged = true; longTimer?.cancel()
        w.setFrameOrigin(NSPoint(x: w.frame.origin.x + now.x - start.x, y: w.frame.origin.y + now.y - start.y))
        downAt = now
        Pill.shared.followBubble()
    }
    override func mouseUp(with e: NSEvent) {
        longTimer?.cancel()
        defer { downAt = nil }
        if dragged { Pill.shared.snapToEdge(); return }
        if longFired { return }
        if e.clickCount >= 2 { singleClick?.cancel(); Out.event("pill_click", ["button": "double"]); return }
        let w = DispatchWorkItem { Out.event("pill_click", ["button": "left"]) }
        singleClick = w
        DispatchQueue.main.asyncAfter(deadline: .now() + min(0.35, NSEvent.doubleClickInterval), execute: w)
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
                   "origin": [Double(panel.frame.minX), Double(panel.frame.minY)]]
        }
        return out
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
    func refresh() {
        DispatchQueue.main.async { [self] in
            guard built else { return }
            view.setActions(view.buttons.map { ["id": $0.actionID, "title": $0.title] })
            apply(animated: true)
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
    /// Snapped to the left edge: the glass grows to the right from its left end.
    private var alignLeft = false
    /// Fastest speed is on in the app: the menu shows a check mark and the text a ⚡ sign.
    var fastMode = false
    private var rawText = ""
    private var doneTimer: DispatchWorkItem?
    private var bubbleTimer: DispatchWorkItem?
    private var built = false
    private var listening = false
    private static let posFile = Root.dir.appendingPathComponent("pill.json")

    /// Bottom-right corner of the glass, in Cocoa global coordinates.
    private var anchor = NSPoint.zero

    private func build() {
        guard !built else { return }
        built = true
        panel.contentView = view
        bubblePanel.contentView = bubble
        bubblePanel.ignoresMouseEvents = false
        anchor = loadPosition() ?? defaultAnchor()
        // Tests put their own button somewhere else, so it never sits on top of the user's.
        if let at = ProcessInfo.processInfo.environment["ANTDRIVE_PILL_AT"]?.split(separator: ",").compactMap({ Double($0) }), at.count == 2 { anchor = NSPoint(x: at[0], y: at[1]) }
        apply(animated: false)
        // A display was unplugged or turned off: bring the pill back onto a screen that exists.
        NotificationCenter.default.addObserver(forName: NSApplication.didChangeScreenParametersNotification,
                                               object: nil, queue: .main) { [weak self] _ in
            guard let self else { return }
            if !self.onScreen(self.anchor) { self.anchor = self.defaultAnchor(); self.apply(animated: false) }
        }
    }

    private func onScreen(_ p: NSPoint) -> Bool {
        NSScreen.screens.contains { $0.frame.insetBy(dx: -1, dy: -1).contains(NSPoint(x: p.x - 10, y: p.y + 10)) }
    }

    private func defaultAnchor() -> NSPoint {
        let s = NSScreen.screens.first?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1440, height: 900)
        return NSPoint(x: s.maxX - Self.margin, y: s.minY + Self.margin)
    }

    private func loadPosition() -> NSPoint? {
        guard let d = try? Data(contentsOf: Self.posFile),
              let o = try? JSONSerialization.jsonObject(with: d) as? [String: Double],
              let r = o["right"] ?? o["left"], let b = o["bottom"] else { return nil }
        alignLeft = o["left"] != nil
        let p = NSPoint(x: r, y: b)
        return onScreen(p) ? p : nil // only if that spot is still on a screen (displays come and go)
    }

    func savePosition() {
        let pad = GlassView.pad
        anchor = NSPoint(x: alignLeft ? panel.frame.minX + pad : panel.frame.maxX - pad, y: panel.frame.minY + pad)
        try? FileManager.default.createDirectory(at: Self.posFile.deletingLastPathComponent(), withIntermediateDirectories: true)
        if let d = try? JSONSerialization.data(withJSONObject: [alignLeft ? "left" : "right": anchor.x, "bottom": anchor.y]) { try? d.write(to: Self.posFile) }
        Out.event("pill_moved", [alignLeft ? "left" : "right": anchor.x, "bottom": anchor.y])
    }
    /// After a drag: to the nearer side of the screen it was dropped on, kept inside it top to bottom.
    func snapToEdge() {
        let pad = GlassView.pad
        let glass = panel.frame.insetBy(dx: pad, dy: pad)
        let screen = NSScreen.screens.first { $0.frame.contains(NSPoint(x: glass.midX, y: glass.midY)) } ?? NSScreen.main ?? NSScreen.screens[0]
        let v = screen.visibleFrame
        alignLeft = glass.midX < v.midX
        let y = min(max(glass.minY, v.minY + Self.margin), v.maxY - Self.margin - Self.height)
        anchor = NSPoint(x: alignLeft ? v.minX + Self.margin : v.maxX - Self.margin, y: y)
        apply(animated: !DrawStyle.reduceMotion)
        savePosition()
    }

    // MARK: commands (any thread)

    func update(_ a: [String: Any]) {
        DispatchQueue.main.async { [self] in
            build()
            if let v = a["visible"] as? Bool, !v { panel.orderOut(nil); bubblePanel.orderOut(nil); return }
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
        let pad = GlassView.pad
        let gw = view.glassWidth(collapsed: collapsed)
        let frame = NSRect(x: alignLeft ? anchor.x - pad : anchor.x - gw - pad, y: anchor.y - pad, width: gw + 2 * pad, height: Self.height + 2 * pad)
        if !panel.isVisible { panel.setFrame(frame, display: true); panel.orderFrontRegardless() }
        if animated {
            NSAnimationContext.runAnimationGroup { ctx in
                ctx.duration = 0.22
                ctx.timingFunction = CAMediaTimingFunction(controlPoints: 0.2, 0.9, 0.25, 1.08) // slight overshoot
                ctx.allowsImplicitAnimation = true
                panel.animator().setFrame(frame, display: true)
                view.layoutSubtreeIfNeeded()
            }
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
        followBubble()
        bubble.needsLayout = true
        if !bubblePanel.isVisible { bubblePanel.alphaValue = 0; bubblePanel.orderFrontRegardless() }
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

    /// Keeps the bubble right-aligned just above the pill.
    func followBubble(target: NSRect? = nil) {
        let f = target ?? panel.frame
        let b = bubblePanel.frame
        bubblePanel.setFrameOrigin(NSPoint(x: alignLeft ? f.minX : f.maxX - b.width, y: f.maxY - 2 * GlassView.pad + 6))
    }
}
