// The short animations Tact's cursor and button play for each kind of action (LiquidCursor.swift):
// glass ripples for clicks (two for a double click, three for a triple, a blue one for a right click),
// keycaps for shortcuts, the app's icon popping out of the button, chevrons for scrolling, ticks beside
// the cursor while typing, a check that melts into the button when a task is done, and a sweep of light
// while Tact looks at the screen or waits.
//
// Each is made of Core Animation layers with animations the render server runs (no frames drawn in this
// process). They play beside the action and never hold it up. With Reduce Motion they only fade.
// Nothing typed is ever shown: typing shows ticks, and a key on its own that types a character (no
// command key) is shown as a plain key, without its letter.

import AppKit
import QuartzCore

enum CursorFX {
    static let orange = NSColor(srgbRed: 0xf2 / 255, green: 0xa3 / 255, blue: 0x3a / 255, alpha: 1)
    static let blue = NSColor(srgbRed: 0x7a / 255, green: 0xa7 / 255, blue: 0xff / 255, alpha: 1)
    private static var calm: Bool { DrawStyle.reduceMotion }

    /// Removes a layer once its animations are over.
    private static func drop(_ l: CALayer, after s: Double) {
        DispatchQueue.main.asyncAfter(deadline: .now() + s) { l.removeFromSuperlayer() }
    }
    private static func fade(_ from: Float, _ to: Float, _ dur: Double, begin: Double = 0) -> CABasicAnimation {
        let a = CABasicAnimation(keyPath: "opacity")
        a.fromValue = from; a.toValue = to; a.duration = dur
        a.beginTime = CACurrentMediaTime() + begin; a.fillMode = .both; a.isRemovedOnCompletion = false
        return a
    }
    private static func pop(_ from: CGFloat, begin: Double = 0) -> CAAnimation {
        let s = CASpringAnimation(keyPath: "transform.scale")
        s.fromValue = from; s.toValue = 1; s.damping = 11; s.stiffness = 260; s.mass = 1; s.initialVelocity = 6
        s.duration = s.settlingDuration; s.beginTime = CACurrentMediaTime() + begin; s.fillMode = .backwards
        return s
    }

    /// A glass ripple where a click lands: a light ring with a faint fill that spreads and fades.
    static func ring(in host: CALayer, at p: CGPoint, tint: NSColor, delay: Double, radius: CGFloat) {
        let l = CAShapeLayer()
        l.path = CGPath(ellipseIn: CGRect(x: -radius, y: -radius, width: 2 * radius, height: 2 * radius), transform: nil)
        l.position = p
        l.fillColor = tint.withAlphaComponent(0.13).cgColor
        l.strokeColor = NSColor(white: 1, alpha: 0.85).cgColor
        l.lineWidth = 1.6
        l.shadowColor = tint.cgColor; l.shadowOpacity = 0.9; l.shadowRadius = 3; l.shadowOffset = .zero
        l.opacity = 0
        host.addSublayer(l)
        let dur = 0.46
        if !calm {
            let g = CABasicAnimation(keyPath: "transform.scale")
            g.fromValue = 0.2; g.toValue = 1; g.duration = dur; g.timingFunction = CAMediaTimingFunction(controlPoints: 0.2, 0.8, 0.3, 1)
            g.beginTime = CACurrentMediaTime() + delay; g.fillMode = .both; g.isRemovedOnCompletion = false
            l.add(g, forKey: "grow")
        }
        let f = CAKeyframeAnimation(keyPath: "opacity")
        f.values = [0, 0.95, 0]; f.keyTimes = [0, 0.15, 1]; f.duration = dur
        f.beginTime = CACurrentMediaTime() + delay; f.fillMode = .both; f.isRemovedOnCompletion = false
        l.add(f, forKey: "fade")
        drop(l, after: delay + dur + 0.05)
    }

    /// What a shortcut's keys look like on keycaps ("cmd+shift+t" -> ⌘ ⇧ T). A key that would type a
    /// character on its own (no command, control or option key) shows as a plain key: no letter.
    static func caps(for keys: String) -> [String] {
        let parts = keys.lowercased().split(separator: "+").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        let mods: [String: String] = ["cmd": "⌘", "command": "⌘", "super": "⌘", "shift": "⇧", "alt": "⌥", "option": "⌥", "opt": "⌥", "ctrl": "⌃", "control": "⌃", "fn": "fn"]
        let named: [String: String] = ["return": "↩", "enter": "↩", "tab": "⇥", "escape": "esc", "esc": "esc", "delete": "⌫", "backspace": "⌫",
                                       "forwarddelete": "⌦", "space": "space", "up": "↑", "down": "↓", "left": "←", "right": "→",
                                       "page_up": "⇞", "pageup": "⇞", "page_down": "⇟", "pagedown": "⇟", "home": "↖", "end": "↘"]
        var out: [String] = [], strong = false
        for p in parts {
            if let m = mods[p] { out.append(m); if m != "⇧" { strong = true } }
            else if let n = named[p] { out.append(n) }
            else if p.count > 1, p.hasPrefix("f"), Int(p.dropFirst()) != nil { out.append(p.uppercased()) }
            else { out.append(strong ? p.uppercased() : "key") } // (a character without a shortcut: not shown)
        }
        return out.isEmpty ? ["key"] : out
    }

    /// Glass keycaps for a shortcut, popping up above the button and fading.
    static func keycaps(in host: CALayer, _ caps: [String], above p: CGPoint) {
        let box = CALayer()
        let font = NSFont.systemFont(ofSize: 13, weight: .semibold)
        var x: CGFloat = 0
        for c in caps {
            let w = max(26, ceil((c as NSString).size(withAttributes: [.font: font]).width) + 14)
            let cap = CALayer()
            cap.frame = CGRect(x: x, y: 0, width: w, height: 26)
            cap.backgroundColor = NSColor(white: 0.1, alpha: 0.82).cgColor
            cap.borderColor = NSColor(white: 1, alpha: 0.4).cgColor; cap.borderWidth = 0.8; cap.cornerRadius = 6
            cap.shadowColor = orange.cgColor; cap.shadowOpacity = 0.55; cap.shadowRadius = 3; cap.shadowOffset = .zero
            let t = CATextLayer()
            t.string = c; t.font = font; t.fontSize = 13; t.alignmentMode = .center
            t.foregroundColor = NSColor.white.cgColor; t.contentsScale = 2
            t.frame = CGRect(x: 0, y: 4, width: w, height: 18)
            cap.addSublayer(t)
            box.addSublayer(cap)
            x += w + 5
        }
        let w = x - 5
        box.bounds = CGRect(x: 0, y: 0, width: w, height: 26)
        box.position = CGPoint(x: p.x, y: p.y + 13)
        host.addSublayer(box)
        if !calm {
            for (i, cap) in (box.sublayers ?? []).enumerated() { cap.add(pop(0.3, begin: Double(i) * 0.05), forKey: "pop") }
            let up = CABasicAnimation(keyPath: "position.y")
            up.fromValue = box.position.y; up.toValue = box.position.y + 8; up.duration = 0.3
            up.beginTime = CACurrentMediaTime() + 0.95; up.fillMode = .forwards; up.isRemovedOnCompletion = false
            box.add(up, forKey: "up")
        }
        box.add(fade(0, 1, 0.12), forKey: "in")
        box.opacity = 0
        box.add(fade(1, 0, 0.3, begin: 0.95), forKey: "out")
        drop(box, after: 1.35)
    }

    /// An app's icon pops out of the button (opening or switching to it) and fades.
    static func icon(in host: CALayer, _ img: CGImage, from p: CGPoint, rise: CGFloat) {
        let l = CALayer()
        l.contents = img; l.contentsGravity = .resizeAspect
        l.bounds = CGRect(x: 0, y: 0, width: 32, height: 32)
        let to = CGPoint(x: p.x, y: p.y + rise)
        l.position = to
        l.shadowColor = NSColor.black.cgColor; l.shadowOpacity = 0.35; l.shadowRadius = 4; l.shadowOffset = CGSize(width: 0, height: -2)
        host.addSublayer(l)
        if !calm {
            let m = CASpringAnimation(keyPath: "position")
            m.fromValue = NSValue(point: p); m.toValue = NSValue(point: to); m.damping = 10; m.stiffness = 220; m.initialVelocity = 4
            m.duration = m.settlingDuration
            l.add(m, forKey: "rise")
            l.add(pop(0.15), forKey: "pop")
        }
        l.opacity = 0
        l.add(fade(0, 1, 0.12), forKey: "in")
        l.add(fade(1, 0, 0.3, begin: 1.1), forKey: "out")
        drop(l, after: 1.45)
    }

    /// Chevrons in the direction of a scroll, flowing that way twice.
    static func chevrons(in host: CALayer, at p: CGPoint, direction: String) {
        let a: CGFloat = switch direction { case "up": .pi / 2; case "left": .pi; case "right": 0; default: -.pi / 2 }
        let ux = cos(a), uy = sin(a)
        for i in 0..<3 {
            let l = CAShapeLayer()
            let c = CGMutablePath()
            // A chevron pointing along +x, then turned to the direction.
            c.move(to: CGPoint(x: -4, y: 6)); c.addLine(to: CGPoint(x: 3, y: 0)); c.addLine(to: CGPoint(x: -4, y: -6))
            l.path = c
            l.setAffineTransform(CGAffineTransform(rotationAngle: a))
            l.fillColor = nil; l.strokeColor = NSColor.white.cgColor; l.lineWidth = 2.4; l.lineCap = .round; l.lineJoin = .round
            l.shadowColor = orange.cgColor; l.shadowOpacity = 1; l.shadowRadius = 2.5; l.shadowOffset = .zero
            let base = CGPoint(x: p.x + ux * (22 + CGFloat(i) * 9), y: p.y + uy * (22 + CGFloat(i) * 9))
            l.position = base
            l.opacity = 0
            host.addSublayer(l)
            let f = CAKeyframeAnimation(keyPath: "opacity")
            f.values = [0, 1, 0]; f.keyTimes = [0, 0.3, 1]; f.duration = 0.42; f.repeatCount = 2
            f.beginTime = CACurrentMediaTime() + Double(i) * 0.07; f.fillMode = .both; f.isRemovedOnCompletion = false
            l.add(f, forKey: "fade")
            if !calm {
                let m = CABasicAnimation(keyPath: "position")
                m.fromValue = NSValue(point: base); m.toValue = NSValue(point: CGPoint(x: base.x + ux * 10, y: base.y + uy * 10))
                m.duration = 0.42; m.repeatCount = 2; m.beginTime = f.beginTime; m.fillMode = .both; m.isRemovedOnCompletion = false
                m.timingFunction = CAMediaTimingFunction(name: .easeOut)
                l.add(m, forKey: "flow")
            }
            drop(l, after: 1.1)
        }
    }

    /// Beside the cursor while it types: a caret that blinks and three ticks, one after another, like
    /// keys going down. Never the letters. Returns the layer, to be faded when the typing is over.
    static func typing(in host: CALayer, at p: CGPoint) -> CALayer {
        let box = CALayer()
        box.position = p
        let caret = CALayer()
        caret.frame = CGRect(x: 0, y: -8, width: 2, height: 16); caret.backgroundColor = orange.cgColor; caret.cornerRadius = 1
        caret.shadowColor = orange.cgColor; caret.shadowOpacity = 1; caret.shadowRadius = 2.5; caret.shadowOffset = .zero
        box.addSublayer(caret)
        let blink = CAKeyframeAnimation(keyPath: "opacity")
        blink.values = [1, 1, 0.15, 0.15, 1]; blink.keyTimes = [0, 0.45, 0.5, 0.95, 1]; blink.duration = 0.9; blink.repeatCount = .infinity
        caret.add(blink, forKey: "blink")
        for i in 0..<3 {
            let t = CALayer()
            t.frame = CGRect(x: 7 + CGFloat(i) * 7, y: -4, width: 4.5, height: 8)
            t.backgroundColor = NSColor(white: 1, alpha: 0.95).cgColor; t.cornerRadius = 1.5
            t.borderColor = NSColor(white: 0, alpha: 0.35).cgColor; t.borderWidth = 0.5
            box.addSublayer(t)
            let k = CAKeyframeAnimation(keyPath: calm ? "opacity" : "transform.scale.y")
            k.values = calm ? [0.4, 1, 0.4] : [1, 0.45, 1]; k.keyTimes = [0, 0.3, 1]
            k.duration = 0.36; k.repeatCount = .infinity; k.beginTime = CACurrentMediaTime() + Double(i) * 0.12
            t.add(k, forKey: "tick")
        }
        host.addSublayer(box)
        box.add(fade(0, 1, 0.12), forKey: "in")
        return box
    }
    static func endTyping(_ l: CALayer) {
        l.opacity = 0
        l.add(fade(1, 0, 0.2), forKey: "out")
        drop(l, after: 0.25)
    }

    /// A check that pops up above the button, then melts down into it.
    static func check(in host: CALayer, above p: CGPoint, into c: CGPoint) {
        let l = CAShapeLayer()
        let path = CGMutablePath()
        path.move(to: CGPoint(x: -8, y: 0)); path.addLine(to: CGPoint(x: -2.5, y: -6)); path.addLine(to: CGPoint(x: 9, y: 7))
        l.path = path
        l.fillColor = nil; l.strokeColor = NSColor.white.cgColor; l.lineWidth = 3.2; l.lineCap = .round; l.lineJoin = .round
        l.shadowColor = NSColor(srgbRed: 0x7c / 255, green: 0xf0 / 255, blue: 0xa4 / 255, alpha: 1).cgColor
        l.shadowOpacity = 1; l.shadowRadius = 4; l.shadowOffset = .zero
        l.position = p
        host.addSublayer(l)
        l.opacity = 0
        l.add(fade(0, 1, 0.12), forKey: "in")
        if calm {
            l.add(fade(1, 0, 0.3, begin: 0.7), forKey: "out")
        } else {
            l.add(pop(0.3), forKey: "pop")
            let draw = CABasicAnimation(keyPath: "strokeEnd"); draw.fromValue = 0; draw.toValue = 1; draw.duration = 0.22
            l.add(draw, forKey: "draw")
            // The melt: it sinks into the button, spreading flat as it goes.
            let sink = CABasicAnimation(keyPath: "position"); sink.toValue = NSValue(point: c)
            let flat = CABasicAnimation(keyPath: "transform"); flat.toValue = NSValue(caTransform3D: CATransform3DMakeScale(1.5, 0.2, 1))
            let out = CABasicAnimation(keyPath: "opacity"); out.toValue = 0
            let g = CAAnimationGroup(); g.animations = [sink, flat, out]; g.duration = 0.34
            g.timingFunction = CAMediaTimingFunction(controlPoints: 0.55, 0, 0.75, 0.4)
            g.beginTime = CACurrentMediaTime() + 0.6; g.fillMode = .forwards; g.isRemovedOnCompletion = false
            l.add(g, forKey: "melt")
        }
        drop(l, after: 1.05)
    }

    /// The ring's words ("Clicking Save") beside the cursor: white text with a soft dark shadow, no box.
    static func caption(in host: CALayer, _ text: String, at p: CGPoint, ms: Double) {
        let font = NSFont.systemFont(ofSize: max(12, min(DrawStyle.textSize - 2, 22)), weight: .semibold)
        let w = ceil((text as NSString).size(withAttributes: [.font: font]).width) + 4
        let t = CATextLayer()
        t.string = text; t.font = font; t.fontSize = font.pointSize; t.foregroundColor = NSColor.white.cgColor
        t.contentsScale = 2; t.alignmentMode = .left
        t.bounds = CGRect(x: 0, y: 0, width: w, height: font.pointSize * 1.35)
        t.anchorPoint = CGPoint(x: 0, y: 0.5); t.position = p
        t.shadowColor = NSColor.black.cgColor; t.shadowOpacity = 0.9; t.shadowRadius = 3; t.shadowOffset = CGSize(width: 0, height: -1)
        host.addSublayer(t)
        let life = max(0.6, ms / 1000)
        t.opacity = 0
        t.add(fade(0, 1, 0.15), forKey: "in")
        t.add(fade(1, 0, 0.3, begin: life - 0.3), forKey: "out")
        drop(t, after: life + 0.05)
    }

    /// A sweep of light across the cursor (Tact looks at the screen, or waits): `repeats` times.
    static func shimmer(_ l: CAGradientLayer, repeats: Float) {
        l.removeAnimation(forKey: "sweep")
        let a = CABasicAnimation(keyPath: "locations")
        a.fromValue = [-0.4, -0.2, 0]; a.toValue = [1, 1.2, 1.4]
        a.duration = 0.55; a.repeatCount = repeats
        a.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
        l.add(a, forKey: "sweep")
    }
}
