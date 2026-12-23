// observe: accessibility elements first, then the newest frame from the live stream.

import Foundation

enum Observer {
    private static var lastHash = ""
    private static var lastSeq: UInt64 = 0
    private static let framesDir: URL = {
        let d = FileManager.default.temporaryDirectory.appendingPathComponent("antdrive-frames")
        try? FileManager.default.createDirectory(at: d, withIntermediateDirectories: true)
        return d
    }()

    static func observe(_ args: ObserveArgs, state: HelperState) throws -> [String: Any] {
        let t0 = Date()
        let snap = args.includeElements ? AX.snapshot(maxElements: args.maxElements, pid: args.targetPid)
                                        : AX.Snapshot(app: nil, window: nil, windowFrame: nil, elements: [])
        let axMs = ms(since: t0)
        let hash = elementsHash(snap.elements)
        let isPrivate = (snap.app?["private"] as? Bool) == true

        var image: [String: Any]?
        var captureMs = 0, shotMs = 0, ocrMs = 0
        var changedRegion: [Double]?
        var seen: [[String: Any]] = []
        var film: [[String: Any]] = []
        var clip: [String: Any]?
        let prevId = state.frameId
        let frameId = prevId + 1
        let old = frameId > 5 ? frameId - 5 : 0
        try? FileManager.default.removeItem(at: framesDir.appendingPathComponent("frame-\(old).jpg"))
        for i in 0..<4 { try? FileManager.default.removeItem(at: framesDir.appendingPathComponent("film-\(old)-\(i).jpg")) }
        try? FileManager.default.removeItem(at: framesDir.appendingPathComponent("clip-\(old).mp4"))

        // A picture of the window by itself: for out-of-sight work (the app may be covered), for
        // looks cropped to the app, and for reading its words from the pixels.
        var shot: Shot?
        let wantWindowImage = args.maxSide > 0 && (args.crop == "window" || args.targetPid != nil)
        if let pid = args.targetPid, let wf = snap.windowFrame, let wid = WindowShot.windowID(pid: pid, frame: wf) {
            state.targetWindow = (pid, wid)
        }
        if wantWindowImage || args.ocr, !isPrivate, let wf = snap.windowFrame {
            let t = Date()
            let side = max(args.maxSide, args.ocr ? 2000 : 0)
            if let pid = args.targetPid {
                if let w = state.targetWindow, w.pid == pid { shot = try? WindowShot.window(w.id, maxSide: side) }
            } else {
                // The window plus what sticks out of it (an open menu).
                var r = wf
                for e in snap.elements where e.role == "MenuItem" { r = r.union(e.frame) }
                shot = try? Capture.shared.grab(rect: r.insetBy(dx: -4, dy: -4), maxSide: side)
            }
            shotMs = ms(since: t)
        }
        if args.maxSide > 0 {
            let t1 = Date()
            if wantWindowImage, let shot {
                let img = WindowShot.scaled(shot.image, maxSide: args.maxSide)
                let data = try WindowShot.jpeg(img)
                var path: String?
                if !args.inline {
                    path = framesDir.appendingPathComponent("frame-\(frameId).jpg").path
                    try data.write(to: URL(fileURLWithPath: path!))
                }
                image = ["path": nz(path), "b64": args.inline ? data.base64EncodedString() : NSNull(),
                         "width": img.width, "height": img.height,
                         "to_screen": shot.toScreen * Double(shot.image.width) / Double(img.width),
                         "origin": [Double(shot.origin.x), Double(shot.origin.y)], "crop": "window"]
            } else if args.targetPid == nil {
                // Capture the display that holds the front window (multi-display).
                try Capture.shared.start(maxSide: args.maxSide, display: Screen.display(containing: snap.windowFrame))
                let seqNow = Capture.shared.frameSeq
                let unchanged = args.sinceFrame == prevId && seqNow == lastSeq && hash == lastHash
                let size = Capture.shared.imageSize
                if !unchanged, args.maxSide < Int(max(size.width, size.height)), let full = Capture.shared.latestImage() {
                    // A smaller picture than the stream's: scaled down here (the stream keeps its size).
                    let img = WindowShot.scaled(full, maxSide: args.maxSide)
                    let data = try WindowShot.jpeg(img, quality: 0.7)
                    var path: String?
                    if !args.inline {
                        path = framesDir.appendingPathComponent("frame-\(frameId).jpg").path
                        try data.write(to: URL(fileURLWithPath: path!))
                    }
                    image = ["path": nz(path), "b64": args.inline ? data.base64EncodedString() : NSNull(),
                             "width": img.width, "height": img.height,
                             "to_screen": Capture.shared.toScreen * Double(size.width) / Double(img.width),
                             "origin": [Double(Capture.shared.origin.x), Double(Capture.shared.origin.y)]]
                    lastSeq = seqNow
                    changedRegion = Capture.shared.takeChangedRegion()
                } else if !unchanged {
                    let path = args.inline ? nil : framesDir.appendingPathComponent("frame-\(frameId).jpg").path
                    guard let out = try Capture.shared.writeLatest(to: path) else { throw HelperError("no frame yet") }
                    image = ["path": nz(out.path), "b64": nz(out.b64),
                             "width": Int(size.width), "height": Int(size.height),
                             "to_screen": Capture.shared.toScreen,
                             "origin": [Double(Capture.shared.origin.x), Double(Capture.shared.origin.y)]]
                    lastSeq = out.seq
                    changedRegion = Capture.shared.takeChangedRegion()
                }
            }
            captureMs = ms(since: t1)
        }
        // Words read from the pixels, as things to click and to check against.
        if args.ocr, !isPrivate {
            let t = Date()
            var src: Shot? = shot
            if src == nil, args.targetPid == nil, Capture.shared.isRunning, let img = Capture.shared.latestImage() {
                src = Shot(image: img, origin: Capture.shared.origin, toScreen: Capture.shared.toScreen)
            }
            if let src {
                let w = Double(src.image.width) * src.toScreen, h = Double(src.image.height) * src.toScreen
                for (i, l) in Ocr.read(src.image, fast: args.ocrFast).enumerated() {
                    let f = [src.origin.x + l.box.minX * w, src.origin.y + l.box.minY * h, l.box.width * w, l.box.height * h]
                    seen.append(["id": "s\(i + 1)", "text": l.text, "frame": f.map { ($0 * 10).rounded() / 10 }])
                }
            }
            ocrMs = ms(since: t)
        }
        // Live view: a few earlier moments, oldest first.
        if args.film > 0, args.targetPid == nil, !isPrivate {
            for (i, f) in Capture.shared.filmFrames(min(args.film, 4), withinMs: args.filmMs).enumerated() {
                let path = framesDir.appendingPathComponent("film-\(frameId)-\(i).jpg").path
                if let d = try? WindowShot.jpeg(f.img, quality: 0.6), (try? d.write(to: URL(fileURLWithPath: path))) != nil {
                    film.append(["path": path, "ago_ms": f.agoMs, "width": f.img.width, "height": f.img.height])
                }
            }
        }
        // ... or, for a model that takes video, the same moments as one short clip.
        if args.clip > 0, args.targetPid == nil, !isPrivate, Capture.shared.isRunning {
            let path = framesDir.appendingPathComponent("clip-\(frameId).mp4").path
            let t = Date()
            if let c = try? Capture.shared.writeClip(seconds: args.clip, to: path) {
                clip = ["path": path, "frames": c.frames, "seconds": (c.seconds * 10).rounded() / 10, "width": c.width, "height": c.height,
                        "bytes": ((try? FileManager.default.attributesOfItem(atPath: path))?[.size] as? NSNumber)?.intValue ?? 0, "ms": ms(since: t)]
            }
        }
        let changed = !(args.sinceFrame == prevId && hash == lastHash && (args.maxSide == 0 || image == nil))
        lastHash = hash

        state.frameId = frameId
        state.elements = snap.elements
        // What "coordinate" means: the newest picture's pixels. Text-only looks leave it alone.
        if let image, let o = image["origin"] as? [Double], let k = (image["to_screen"] as? NSNumber)?.doubleValue {
            state.toScreen = k; state.origin = CGPoint(x: o[0], y: o[1]); state.mapFromImage = true
        } else if !state.mapFromImage {
            state.toScreen = Capture.shared.isRunning ? Capture.shared.toScreen : 1.0
            state.origin = Capture.shared.isRunning ? Capture.shared.origin : .zero
        }
        state.hasObservation = true

        return [
            "frame_id": frameId,
            "changed": changed,
            "screen": Screen.main(),
            // The display in the image. Image pixel (x, y) -> global point (display.x + x * to_screen,
            // display.y + y * to_screen). Element frames are global points.
            "display": Capture.shared.isRunning ? Screen.info(Capture.shared.displayID) : NSNull(),
            "app": nz(snap.app),
            "window": nz(snap.window),
            "image": nz(image),
            "changed_region": nz(changedRegion),
            "elements": snap.elements.map(\.json),
            "focused_element": nz(snap.elements.first(where: \.focused)?.id),
            "elements_hash": hash,
            "texts": snap.texts,
            // The dialog, sheet or alert in front: {"title": "...", "text": "..."}, else null. Its words
            // are as on screen (at most 400 characters, never from a field): mask them like other texts.
            "dialog": nz(snap.dialog),
            // A password or permission prompt of macOS is on screen: act refuses input until it is answered.
            "system_prompt": SystemPrompts.isShowing(),
            "seen": seen,
            "film": film,
            "clip": nz(clip),
            "map": ["origin": [Double(state.origin.x), Double(state.origin.y)], "to_screen": state.toScreen],
            "timings_ms": ["capture": captureMs, "ax": axMs, "shot": shotMs, "ocr": ocrMs, "total": ms(since: t0)],
        ]
    }

    static func ms(since t: Date) -> Int { Int(Date().timeIntervalSince(t) * 1000) }

    /// FNV-1a over role|label|value|frame: "did the UI change".
    private static func elementsHash(_ els: [Element]) -> String {
        var h: UInt64 = 0xcbf29ce484222325
        for e in els {
            for b in "\(e.role)|\(e.label)|\(e.value ?? "")|\(e.frame);".utf8 {
                h ^= UInt64(b)
                h = h &* 0x100000001b3
            }
        }
        return String(format: "%016llx", h)
    }
}
