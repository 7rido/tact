// Drawing and dragging by sight.
//
//   {"action":"stroke","shape":"line|polyline|freehand|rect|ellipse|circle|arrow", ...}
//     line / arrow:     from, to                         ([x, y] image pixels, like "coordinate")
//     polyline/freehand: points [[x, y], ...]            (freehand is smoothed)
//     rect / ellipse:   from, to (opposite corners)  or  center + size [w, h]
//     circle:           center + radius
//     duration_ms (per stroke, default from its length), "text": held modifiers ("shift", "alt"),
//     "dry": true returns the path without moving anything.
//   {"action":"left_click_drag", start_coordinate|start_element, coordinate|element, duration_ms?, via?}
//
// Strokes are sent as many small leftMouseDragged steps at ~120 per second with a short hold
// after the press and before the release, which canvas apps and HTML drag-and-drop need to
// register a real stroke (a 12-step jump drew nothing in some apps and dropped nothing in Finder).
// Any point may also be given as "point": [x, y] in screen points (from a zoomed look).

import AppKit
import CoreGraphics
import Foundation

enum Stroke {
    /// One stroke = one press-drag-release.
    typealias Path = [CGPoint]

    static func point(_ v: Any?, _ state: HelperState) throws -> CGPoint? {
        guard let c = v as? [NSNumber], c.count == 2 else { return nil }
        return CGPoint(x: state.origin.x + c[0].doubleValue * state.toScreen, y: state.origin.y + c[1].doubleValue * state.toScreen)
    }
    static func screenPoint(_ v: Any?) -> CGPoint? {
        guard let c = v as? [NSNumber], c.count == 2 else { return nil }
        return CGPoint(x: c[0].doubleValue, y: c[1].doubleValue)
    }
    private static func need(_ p: CGPoint?, _ what: String) throws -> CGPoint {
        guard let p else { throw HelperError("stroke needs \(what)") }
        return p
    }
    private static func scale(_ v: Any?, _ state: HelperState) -> Double? {
        (v as? NSNumber).map { $0.doubleValue * state.toScreen }
    }

    /// The strokes for a shape, in global screen points.
    static func paths(_ a: [String: Any], _ state: HelperState) throws -> [Path] {
        let shape = (a["shape"] as? String ?? "line").lowercased()
        let pt: (String) throws -> CGPoint? = { k in try point(a[k], state) ?? screenPoint(a["\(k)_point"]) }
        func list() throws -> [CGPoint] {
            let raw = a["points"] as? [Any] ?? []
            let ps = try raw.compactMap { try point($0, state) }
            guard ps.count >= 2 else { throw HelperError("stroke \(shape) needs points: [[x, y], ...] (2 or more)") }
            return ps
        }
        func box() throws -> CGRect {
            if let f = try pt("from"), let t = try pt("to") {
                return CGRect(x: min(f.x, t.x), y: min(f.y, t.y), width: abs(t.x - f.x), height: abs(t.y - f.y))
            }
            let c = try need(try pt("center"), "from + to, or center + size")
            if let s = a["size"] as? [NSNumber], s.count == 2 {
                let w = s[0].doubleValue * state.toScreen, h = s[1].doubleValue * state.toScreen
                return CGRect(x: c.x - w / 2, y: c.y - h / 2, width: w, height: h)
            }
            let r = try need(scale(a["radius"], state).map { CGPoint(x: $0, y: $0) }, "size or radius")
            return CGRect(x: c.x - r.x, y: c.y - r.y, width: 2 * r.x, height: 2 * r.y)
        }
        switch shape {
        case "line":
            return [[try need(try pt("from"), "from"), try need(try pt("to"), "to")]]
        case "polyline":
            return [try list()]
        case "freehand":
            return [smooth(try list())]
        case "rect", "rectangle", "box", "square":
            let r = try box()
            return [[CGPoint(x: r.minX, y: r.minY), CGPoint(x: r.maxX, y: r.minY), CGPoint(x: r.maxX, y: r.maxY),
                     CGPoint(x: r.minX, y: r.maxY), CGPoint(x: r.minX, y: r.minY)]]
        case "ellipse", "oval", "circle":
            let r = try box()
            let n = max(24, Int((r.width + r.height) / 6))
            return [(0...n).map { i in
                let t = Double(i) / Double(n) * 2 * .pi - .pi / 2
                return CGPoint(x: r.midX + r.width / 2 * cos(t), y: r.midY + r.height / 2 * sin(t))
            }]
        case "arrow":
            let f = try need(try pt("from"), "from"), t = try need(try pt("to"), "to")
            let ang = atan2(t.y - f.y, t.x - f.x), len = min(28, hypot(t.x - f.x, t.y - f.y) * 0.25)
            let h1 = CGPoint(x: t.x - len * cos(ang - .pi / 7), y: t.y - len * sin(ang - .pi / 7))
            let h2 = CGPoint(x: t.x - len * cos(ang + .pi / 7), y: t.y - len * sin(ang + .pi / 7))
            return [[f, t], [h1, t, h2]]
        default:
            throw HelperError("unknown shape \(shape): line, polyline, freehand, rect, ellipse, circle or arrow")
        }
    }

    /// Catmull-Rom through the points, 6 sub-steps per segment.
    static func smooth(_ p: [CGPoint]) -> [CGPoint] {
        guard p.count > 2 else { return p }
        var out: [CGPoint] = []
        for i in 0..<(p.count - 1) {
            let p0 = p[max(i - 1, 0)], p1 = p[i], p2 = p[i + 1], p3 = p[min(i + 2, p.count - 1)]
            for s in 0..<6 {
                let t = Double(s) / 6, t2 = t * t, t3 = t2 * t
                func f(_ a: Double, _ b: Double, _ c: Double, _ d: Double) -> Double {
                    0.5 * ((2 * b) + (-a + c) * t + (2 * a - 5 * b + 4 * c - d) * t2 + (-a + 3 * b - 3 * c + d) * t3)
                }
                out.append(CGPoint(x: f(p0.x, p1.x, p2.x, p3.x), y: f(p0.y, p1.y, p2.y, p3.y)))
            }
        }
        out.append(p[p.count - 1])
        return out
    }

    /// Every ~3 pt along the path.
    static func densify(_ p: [CGPoint], step: Double = 3) -> [CGPoint] {
        guard var last = p.first else { return [] }
        var out = [last]
        for q in p.dropFirst() {
            let d = hypot(q.x - last.x, q.y - last.y)
            let n = max(1, Int(d / step))
            for i in 1...n { let t = Double(i) / Double(n); out.append(CGPoint(x: last.x + (q.x - last.x) * t, y: last.y + (q.y - last.y) * t)) }
            last = q
        }
        return out
    }

    static func length(_ p: [CGPoint]) -> Double {
        zip(p, p.dropFirst()).reduce(0) { $0 + hypot($1.1.x - $1.0.x, $1.1.y - $1.0.y) }
    }

    /// Press, move along the path over `ms`, release. Holds `flags` (shift, option) throughout.
    static func run(_ path: [CGPoint], ms: Int?, flags: CGEventFlags, state: HelperState, drag: Bool = false) throws {
        let pts = densify(path)
        guard let first = pts.first, let lastP = pts.last else { return }
        try Hands.requireAim()
        if drag { try Hands.refuseSystemDrag() }
        // A drag that turns into the system's drag and drop (a link, a picture, a "draggable" card)
        // is carried by the real pointer, not by these events. Out of sight that is noticed here
        // (the drag pasteboard changes) and reported, never passed off as done.
        let dragBoard = Hands.targetPid != nil ? NSPasteboard(name: .drag).changeCount : 0
        // When Antdrive's own panel has focus (the task was just typed there), the first press
        // would only bring the target window forward and draw nothing (seen in Safari).
        Apps.refocusUserApp()
        let total = ms.map { min(max($0, 80), 8000) }
            ?? (Hands.fast && !drag ? Int(min(1500, max(100, length(pts) / 1.6))) // Fastest strokes: ~1600 pt/s
                                    : Int(min(3000, max(180, length(pts) / 0.7)))) // ~700 pt/s
        try Hands.glide(to: first, state)
        func ev(_ t: CGEventType, _ p: CGPoint) throws {
            let e = try Hands.mouse(t, p, .left); e.flags = flags // [] unless asked for: a held key must not leak in
            // Sent straight to an app, an event has to say itself that it belongs to one press.
            if Hands.targetPid != nil, t != .mouseMoved { e.setIntegerValueField(.mouseEventClickState, value: 1) }
            Hands.post(e)
        }
        try ev(.mouseMoved, first); usleep(drag || !Hands.fast ? 30_000 : 12_000)
        try ev(.leftMouseDown, first); usleep(drag ? 180_000 : Hands.fast ? 35_000 : 70_000)
        // A drag (not a stroke) starts with a few tiny moves: web pages start HTML drag-and-drop
        // only after the pointer leaves a small dead zone while held (WebKit ~3-4 px).
        if drag, pts.count > 2 {
            let d = CGPoint(x: pts[1].x - first.x, y: pts[1].y - first.y), n = max(hypot(d.x, d.y), 0.001)
            for i in 1...6 { try ev(.leftMouseDragged, CGPoint(x: first.x + d.x / n * Double(i), y: first.y + d.y / n * Double(i))); usleep(16_000) }
        }
        let per = useconds_t(max(4_000, total * 1000 / max(pts.count, 1)))
        for p in pts.dropFirst() {
            if state.abort { try ev(.leftMouseUp, p); throw HelperError("aborted while drawing") }
            try ev(.leftMouseDragged, p)
            usleep(per)
        }
        try ev(.leftMouseDragged, lastP); usleep(drag ? 250_000 : Hands.fast ? 35_000 : 70_000) // let the drop target notice the hover
        if drag { try ev(.leftMouseDragged, CGPoint(x: lastP.x + 1, y: lastP.y)); usleep(60_000); try ev(.leftMouseDragged, lastP); usleep(60_000) }
        try ev(.leftMouseUp, lastP)
        Hands.moveMs += Double(total)
        if Hands.targetPid != nil, NSPasteboard(name: .drag).changeCount != dragBoard {
            throw HelperError("out of sight: this turned into a system drag and drop, which follows the real pointer, so it was not done here. Do this step with out of sight off")
        }
    }

    static func perform(_ a: [String: Any], flags: CGEventFlags, state: HelperState) throws -> [String: Any]? {
        let ps = try paths(a, state)
        if (a["dry"] as? Bool) == true {
            return ["strokes": ps.map { densify($0).map { [($0.x * 10).rounded() / 10, ($0.y * 10).rounded() / 10] } },
                    "length": ps.map { (length($0) * 10).rounded() / 10 }]
        }
        let ms = (a["duration_ms"] as? NSNumber)?.intValue
        for (i, p) in ps.enumerated() {
            try run(p, ms: ms, flags: flags, state: state)
            if i < ps.count - 1 { usleep(60_000) }
        }
        return nil
    }
}
