// draw: teaching marks on the overlay (Guide mode). Same click-through, capture-excluded windows
// as the highlight ring (Highlight.swift), so the model never sees its own drawings.
//
//   draw {items:[{shape, frame?:[x,y,w,h], from?:[x,y], to?:[x,y], text?, step?}], ms?, clear?} -> ok
//   draw_clear {} -> ok
//   settings {overlay_color:"#rrggbb", overlay_text_size:pt, high_contrast:bool, reduce_motion:bool}
//
// shape: circle (an ellipse around frame), box, underline, arrow (from -> to, or pointing at the
// frame from its upper left), text (a label bubble at frame or near it), number (a numbered dot).
// Every item may carry text: a bubble placed beside its target. Points are global screen points,
// top-left origin.

import AppKit

struct Mark {
    enum Shape: String { case circle, box, underline, arrow, text, number }
    var shape: Shape
    var rect: NSRect          // window-local, Cocoa (bottom-left) coordinates
    var from: NSPoint?
    var text: String?
    var step: Int?
    var start: Date
    var ms: Double
}

enum DrawStyle {
    static var color = NSColor(srgbRed: 0xf2 / 255, green: 0xa3 / 255, blue: 0x3a / 255, alpha: 1)
    static var textSize: CGFloat = 15
    static var highContrast = false
    static var reduceMotion: Bool {
        overrideReduceMotion ?? NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
    }
    static var overrideReduceMotion: Bool?
    static var lineWidth: CGFloat { highContrast ? 5 : 3.5 }

    static func parse(hex: String) -> NSColor? {
        var s = hex.trimmingCharacters(in: .whitespaces)
        if s.hasPrefix("#") { s.removeFirst() }
        guard s.count == 6, let v = UInt32(s, radix: 16) else { return nil }
        return NSColor(srgbRed: CGFloat((v >> 16) & 0xff) / 255, green: CGFloat((v >> 8) & 0xff) / 255,
                       blue: CGFloat(v & 0xff) / 255, alpha: 1)
    }
}

extension RingView {
    /// Draws the teaching marks; called from RingView.draw.
    func drawMarks(_ now: Date) {
        for m in marks {
            let t = now.timeIntervalSince(m.start) * 1000
            let appear = DrawStyle.reduceMotion ? 1 : min(1, t / 260)
            let fade = m.ms <= 0 ? 1 : min(1, max(0, (m.ms - t) / min(400, m.ms)))
            let alpha = min(appear, fade)
            guard alpha > 0.01 else { continue }
            let c = DrawStyle.color
            let r = m.rect
            NSGraphicsContext.saveGraphicsState()
            if DrawStyle.highContrast {
                // A dark outline under every stroke keeps it visible on any background.
                let under = NSShadow(); under.shadowColor = NSColor.black.withAlphaComponent(alpha)
                under.shadowBlurRadius = 3; under.shadowOffset = .zero; under.set()
            } else {
                let glow = NSShadow(); glow.shadowColor = c.withAlphaComponent(0.8 * alpha)
                glow.shadowBlurRadius = 8; glow.shadowOffset = .zero; glow.set()
            }
            c.withAlphaComponent(alpha).setStroke()
            switch m.shape {
            case .circle:
                let grow = 14 * (1 - appear)
                let p = NSBezierPath(ovalIn: r.insetBy(dx: -12 - grow, dy: -10 - grow))
                p.lineWidth = DrawStyle.lineWidth; p.stroke()
            case .box:
                let p = NSBezierPath(roundedRect: r.insetBy(dx: -6, dy: -6), xRadius: 8, yRadius: 8)
                p.lineWidth = DrawStyle.lineWidth; p.stroke()
            case .underline:
                let p = NSBezierPath()
                p.move(to: NSPoint(x: r.minX, y: r.minY - 4))
                p.line(to: NSPoint(x: r.minX + r.width * appear, y: r.minY - 4))
                p.lineWidth = DrawStyle.lineWidth; p.lineCapStyle = .round; p.stroke()
            case .arrow:
                // Points at the target's nearest edge from `from` (default: 90 pt up and left).
                let tip0 = NSPoint(x: r.midX, y: r.midY)
                let from = m.from ?? NSPoint(x: r.minX - 90, y: r.maxY + 70)
                let dx = tip0.x - from.x, dy = tip0.y - from.y
                let len = max(1, hypot(dx, dy))
                let ux = dx / len, uy = dy / len
                // Stop short of the target's center: at its edge plus a small gap.
                let edge = min(abs(r.width / 2 / max(abs(ux), 0.001)), abs(r.height / 2 / max(abs(uy), 0.001))) + 6
                let tip = NSPoint(x: tip0.x - ux * edge, y: tip0.y - uy * edge)
                let end = NSPoint(x: from.x + (tip.x - from.x) * appear, y: from.y + (tip.y - from.y) * appear)
                let p = NSBezierPath()
                p.move(to: from); p.line(to: end)
                p.lineWidth = DrawStyle.lineWidth + 0.5; p.lineCapStyle = .round; p.stroke()
                if appear >= 1 {
                    let h = NSBezierPath()
                    let a: CGFloat = 0.5, hl: CGFloat = 16
                    let ang = atan2(uy, ux)
                    h.move(to: NSPoint(x: tip.x - hl * cos(ang - a), y: tip.y - hl * sin(ang - a)))
                    h.line(to: tip)
                    h.line(to: NSPoint(x: tip.x - hl * cos(ang + a), y: tip.y - hl * sin(ang + a)))
                    h.lineWidth = DrawStyle.lineWidth + 0.5; h.lineCapStyle = .round; h.lineJoinStyle = .round; h.stroke()
                }
            case .number:
                let d: CGFloat = DrawStyle.textSize * 1.9
                let dot = NSRect(x: r.minX - d * 0.6, y: r.maxY - d * 0.4, width: d, height: d)
                c.withAlphaComponent(alpha).setFill()
                NSBezierPath(ovalIn: dot).fill()
                drawLabel("\(m.step ?? 1)", center: NSPoint(x: dot.midX, y: dot.midY), alpha: alpha, plain: true)
            case .text:
                break
            }
            NSGraphicsContext.restoreGraphicsState()
            if let text = m.text, !text.isEmpty {
                let label = m.step != nil && m.shape != .number ? "\(m.step!). \(text)" : text
                drawBubble(label, near: m.shape == .text ? nil : r, at: m.shape == .text ? NSPoint(x: r.midX, y: r.midY) : nil,
                           from: m.shape == .arrow ? (m.from ?? NSPoint(x: r.minX - 90, y: r.maxY + 70)) : nil, alpha: alpha)
            }
        }
    }

    private func textAttrs(_ alpha: CGFloat) -> [NSAttributedString.Key: Any] {
        [.font: NSFont.systemFont(ofSize: DrawStyle.textSize, weight: .semibold),
         .foregroundColor: NSColor.white.withAlphaComponent(alpha)]
    }

    private func drawLabel(_ s: String, center: NSPoint, alpha: CGFloat, plain: Bool) {
        let str = NSAttributedString(string: s, attributes: textAttrs(alpha))
        let sz = str.size()
        str.draw(at: NSPoint(x: center.x - sz.width / 2, y: center.y - sz.height / 2))
    }

    /// A dark rounded bubble with white text: beside the target (below it, or above when there's
    /// no room), at an arrow's tail, or centered on a point.
    private func drawBubble(_ s: String, near r: NSRect?, at point: NSPoint?, from: NSPoint?, alpha: CGFloat) {
        let maxW: CGFloat = 340
        let str = NSAttributedString(string: s, attributes: textAttrs(alpha))
        var box = str.boundingRect(with: NSSize(width: maxW, height: 400), options: [.usesLineFragmentOrigin, .usesFontLeading])
        box.size.width = ceil(box.width) + 24; box.size.height = ceil(box.height) + 16
        var o: NSPoint
        if let from { o = NSPoint(x: from.x - box.width / 2, y: from.y + 6) }
        else if let point { o = NSPoint(x: point.x - box.width / 2, y: point.y - box.height / 2) }
        else if let r {
            o = NSPoint(x: r.midX - box.width / 2, y: r.minY - 18 - box.height)
            if o.y < 8 { o.y = r.maxY + 18 }
        } else { return }
        o.x = min(max(8, o.x), bounds.width - box.width - 8)
        o.y = min(max(8, o.y), bounds.height - box.height - 8)
        let rect = NSRect(origin: o, size: box.size)
        let bg = NSBezierPath(roundedRect: rect, xRadius: 10, yRadius: 10)
        NSColor(white: 0.08, alpha: (DrawStyle.highContrast ? 0.97 : 0.88) * alpha).setFill()
        bg.fill()
        DrawStyle.color.withAlphaComponent(alpha).setStroke()
        bg.lineWidth = DrawStyle.highContrast ? 2.5 : 1.5
        bg.stroke()
        str.draw(with: rect.insetBy(dx: 12, dy: 8), options: [.usesLineFragmentOrigin, .usesFontLeading])
    }
}
