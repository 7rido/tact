// Live screen stream (ScreenCaptureKit) with change detection.
//
// The stream runs at up to 10 fps at the size the model needs (longest side max_side),
// and ScreenCaptureKit only delivers a frame when something on screen changed. So:
//   * observe reads the newest frame from memory: no capture wait at all
//   * a 40 x 25 tile signature per frame tells what changed and where
//   * "screen_changed" fires when the screen starts changing, "screen_settled" once it
//     has been still for 150 ms; act uses the same signal instead of fixed waits
// The Claude app's own windows are excluded, so the Antdrive overlay never reaches the model, and so
// are password managers and sign-in prompts (Privacy.alwaysHidden).

import AVFoundation
import CoreImage
import CoreMedia
import Foundation
import ImageIO
import AppKit
import ScreenCaptureKit
import UniformTypeIdentifiers

final class Capture: NSObject, SCStreamOutput, SCStreamDelegate {
    static let shared = Capture()
    static let excludedBundles: Set<String> = ["com.anthropic.claudefordesktop", "com.anthropic.claude"]
    static let cols = 40, rows = 25
    static let settleAfter: TimeInterval = 0.15

    private let lock = NSLock()
    private let queue = DispatchQueue(label: "antdrive.capture")
    private var stream: SCStream?
    private var latest: CVPixelBuffer?
    private var seq: UInt64 = 0
    private var signature: [UInt8] = []
    private var changedTiles: Set<Int> = []
    // Tiles that moved since the last screen_settled (the settled event's changed_region).
    private var sinceSettle: Set<Int> = []
    // How often each tile changed lately; tiles that change in most frames (a playing video)
    // stop counting as change, unless a quarter of the screen changes at once.
    private var busy = [UInt8](repeating: 0, count: Capture.cols * Capture.rows)
    private var busyFrames = 0
    private var lastChange = Date.distantPast
    private var inChange = false
    private var settleTimer: DispatchSourceTimer?
    private let ci = CIContext(options: [.useSoftwareRenderer: false])
    var emitEvents = false { didSet { touch() } }
    // The stream ends by itself after this long with no use while nobody is watching (no
    // "watch on"): left running it kept macOS's "Stop Screen Recording" button up all day
    // (19 Dec). The next look starts it again (~0.2 s).
    static let idleStop: TimeInterval = 15
    private var lastUse = Date()
    private var idleTimer: DispatchSourceTimer?
    func touch() { lock.lock(); lastUse = Date(); lock.unlock() }
    // Live view: a short ring of small recent frames (the "filmstrip"), kept only while filmOn.
    var filmOn = false
    private var film: [(t: Date, img: CGImage)] = []
    private var lastFilmAt = Date.distantPast
    static let filmSide = 640, filmKeep = 30 // about 6 s of movement at the 0.18 s spacing below
    private(set) var imageSize = CGSize.zero

    // The display being streamed. Image pixel (x, y) = global point origin + (x, y) * toScreen.
    private(set) var displayID: CGDirectDisplayID = CGMainDisplayID()
    private var maxSide = 1280
    var origin: CGPoint { CGDisplayBounds(displayID).origin }

    var isRunning: Bool { lock.lock(); defer { lock.unlock() }; return stream != nil }
    var frameSeq: UInt64 { lock.lock(); defer { lock.unlock() }; return seq }

    /// Streams `display` (default: the one already streamed, else the main display). Switching
    /// displays restarts the stream (~0.2-0.5 s), so it happens only when the front window moves.
    func start(maxSide: Int, display wanted: CGDirectDisplayID? = nil) throws {
        touch()
        let target = wanted ?? (isRunning ? displayID : CGMainDisplayID())
        if isRunning {
            // A password manager or sign-in prompt that opened after the stream started isn't in its
            // filter yet (a filter lists the apps running when it was made): start again so it is.
            let hiddenAppeared = hiddenAppsChanged()
            if target == displayID && !hiddenAppeared { return }
            stop()
            if hiddenAppeared { lock.lock(); film = []; latest = nil; lock.unlock() }
        }
        self.maxSide = maxSide
        guard CGPreflightScreenCaptureAccess() else {
            throw HelperError("Screen Recording is not granted to Tact Helper")
        }
        var content: SCShareableContent?
        var failure: Error?
        let sem = DispatchSemaphore(value: 0)
        SCShareableContent.getExcludingDesktopWindows(false, onScreenWindowsOnly: false) { c, e in
            content = c; failure = e; sem.signal()
        }
        _ = sem.wait(timeout: .now() + 3)
        guard let content else { throw HelperError("no shareable content: \(failure.map { "\($0)" } ?? "timeout")") }
        guard let display = content.displays.first(where: { $0.displayID == target })
                ?? content.displays.first(where: { $0.displayID == CGMainDisplayID() }) ?? content.displays.first else {
            throw HelperError("no display")
        }
        displayID = display.displayID
        let filter = Self.filter(display, content)
        let hiddenNow = Set(content.applications.filter { Privacy.isAlwaysHidden($0.bundleIdentifier) }.map(\.processID))
        lock.lock(); hiddenInFilter = hiddenNow; inclusiveFilter = Privacy.isOn; lock.unlock()

        let w = Double(display.width), h = Double(display.height) // points
        let k = min(1.0, Double(maxSide) / max(w, h))
        let cfg = SCStreamConfiguration()
        cfg.width = Int((w * k).rounded())
        cfg.height = Int((h * k).rounded())
        cfg.pixelFormat = kCVPixelFormatType_32BGRA
        cfg.minimumFrameInterval = CMTime(value: 1, timescale: 10)
        cfg.queueDepth = 4
        cfg.showsCursor = true
        imageSize = CGSize(width: cfg.width, height: cfg.height)

        let s = SCStream(filter: filter, configuration: cfg, delegate: self)
        try s.addStreamOutput(self, type: .screen, sampleHandlerQueue: queue)
        var startError: Error?
        s.startCapture { e in startError = e; sem.signal() }
        _ = sem.wait(timeout: .now() + 3)
        if let startError { throw HelperError("stream start failed: \(startError)") }
        lock.lock(); stream = s; latest = nil; signature = []; let seq0 = seq; lock.unlock()
        if settleTimer == nil { startSettleTimer() }
        if idleTimer == nil {
            let t = DispatchSource.makeTimerSource(queue: DispatchQueue.global(qos: .utility))
            t.schedule(deadline: .now() + 2, repeating: 2)
            t.setEventHandler { [weak self] in
                guard let self else { return }
                self.lock.lock(); let idle = Date().timeIntervalSince(self.lastUse); self.lock.unlock()
                if !self.emitEvents && !self.filmOn && idle > Self.idleStop && self.isRunning {
                    self.stop(); Out.event("capture_idle", ["after_s": Int(idle)])
                }
            }
            idleTimer = t; t.resume()
        }
        // Wait briefly for the first frame so the first observe has an image.
        for _ in 0..<40 where frameSeq == seq0 { usleep(25_000) }
    }

    /// What every capture shows: never the Claude app, our own highlight rings, or an always-hidden
    /// app (password managers, sign-in prompts); in private mode only the picked apps, the rest black.
    static func filter(_ display: SCDisplay, _ content: SCShareableContent) -> SCContentFilter {
        let me = getpid(), allowed = Privacy.apps
        if allowed.isEmpty {
            return SCContentFilter(display: display, excludingApplications: content.applications.filter {
                excludedBundles.contains($0.bundleIdentifier) || Apps.isClaude($0.bundleIdentifier) || $0.processID == me
                    || Privacy.isAlwaysHidden($0.bundleIdentifier) }, exceptingWindows: [])
        }
        return SCContentFilter(display: display, including: content.applications.filter {
            allowed.contains($0.bundleIdentifier) && $0.processID != me && !Privacy.isAlwaysHidden($0.bundleIdentifier) }, exceptingWindows: [])
    }

    /// Always-hidden apps the stream's filter leaves out (a filter can only name apps that were
    /// running when it was made), and whether it is a private-mode filter (then nothing unpicked shows).
    private var hiddenInFilter: Set<pid_t> = []
    private var inclusiveFilter = false
    /// Whether an always-hidden app now has a window on screen that the stream's filter doesn't leave
    /// out (it started, or first showed a window, after the stream did). Cheap when none is running.
    func hiddenAppsChanged() -> Bool {
        lock.lock(); let seen = hiddenInFilter, inclusive = inclusiveFilter; lock.unlock()
        if inclusive { return false }
        let fresh = Set(NSWorkspace.shared.runningApplications.filter { Privacy.isAlwaysHidden($0.bundleIdentifier) }
            .map(\.processIdentifier)).subtracting(seen)
        if fresh.isEmpty { return false }
        let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] ?? []
        return list.contains { ($0[kCGWindowOwnerPID as String] as? pid_t).map(fresh.contains) ?? false }
    }
    /// Twice a second while the stream runs: a password manager or sign-in prompt that just appeared
    /// gets the stream started again without it, and the frames kept for the live view are dropped,
    /// so not even the filmstrip shows it. (observe checks too, in start().) Called once at start-up.
    static func watchHiddenApps(on queue: DispatchQueue) {
        let t = DispatchSource.makeTimerSource(queue: queue)
        t.schedule(deadline: .now() + 1, repeating: 0.5)
        var last = Date.distantPast
        t.setEventHandler {
            // At most once in 2 s from here, should a window ever stay unlisted by ScreenCaptureKit.
            guard shared.isRunning, Date().timeIntervalSince(last) > 2, shared.hiddenAppsChanged() else { return }
            last = Date()
            do { try shared.restart() } catch { log("capture restart for a hidden app failed: \(error)") }
        }
        t.resume()
        hiddenWatch = t
    }
    private static var hiddenWatch: DispatchSourceTimer?

    /// Starts again with the current filter (private mode changed).
    func restart() throws {
        guard isRunning else { return }
        let d = displayID
        stop()
        // Frames kept from before may show what the new filter hides (a password manager that just opened).
        lock.lock(); film = []; latest = nil; lock.unlock()
        try start(maxSide: maxSide, display: d)
    }

    func stop() {
        lock.lock(); let s = stream; stream = nil; lock.unlock()
        settleTimer?.cancel(); settleTimer = nil
        idleTimer?.cancel(); idleTimer = nil
        s?.stopCapture { _ in }
    }

    /// Image pixels -> screen points.
    var toScreen: Double {
        let b = CGDisplayBounds(displayID)
        return imageSize.width > 0 ? Double(b.width) / Double(imageSize.width) : 1
    }

    // MARK: frames

    func stream(_ stream: SCStream, didOutputSampleBuffer sb: CMSampleBuffer, of type: SCStreamOutputType) {
        guard type == .screen, sb.isValid,
              let infos = CMSampleBufferGetSampleAttachmentsArray(sb, createIfNecessary: false) as? [[SCStreamFrameInfo: Any]],
              let raw = infos.first?[.status] as? Int, SCFrameStatus(rawValue: raw) == .complete,
              let px = sb.imageBuffer else { return }
        let sig = Self.signature(px)
        lock.lock()
        var changed: Set<Int> = []
        if signature.count == sig.count {
            for i in 0..<sig.count where abs(Int(sig[i]) - Int(signature[i])) > 10 { changed.insert(i) }
        } else {
            changed = Set(0..<sig.count)
        }
        signature = sig
        latest = px
        seq += 1
        busyFrames += 1
        if busyFrames >= 20 { busyFrames = 0; for i in busy.indices { busy[i] /= 2 } }
        for i in changed { busy[i] = min(busy[i] &+ 1, 40) }
        // (kept for the filmstrip and clips: steady motion, which the "is the screen changing" logic
        // below deliberately stops counting, is exactly what those are for)
        let anyChange = !changed.isEmpty
        changed = changed.count > sig.count / 4 ? changed : changed.filter { busy[$0] < 12 }
        let moving = changed.count >= 3   // 1-2 tiles (caret, live ticks) never count as movement
        let fire = moving && !inChange
        if !changed.isEmpty { changedTiles.formUnion(changed) }
        if moving { sinceSettle.formUnion(changed); lastChange = Date(); inChange = true }
        let tiles = changed.count
        // The filmstrip keeps small changes too (a counter ticking, one button lighting up), not only
        // the larger movement that counts for "the screen is changing".
        let keepFilm = filmOn && anyChange && Date().timeIntervalSince(lastFilmAt) >= 0.18
        if keepFilm { lastFilmAt = Date() }
        lock.unlock()
        if keepFilm {
            // Small copy made here (the stream's own buffers must go back to its pool).
            let ci0 = CIImage(cvPixelBuffer: px)
            let k = min(1.0, Double(Self.filmSide) / Double(max(ci0.extent.width, ci0.extent.height)))
            let small = ci0.transformed(by: CGAffineTransform(scaleX: k, y: k))
            if let cg = ci.createCGImage(small, from: small.extent) {
                lock.lock()
                film.append((Date(), cg))
                if film.count > Self.filmKeep { film.removeFirst(film.count - Self.filmKeep) }
                lock.unlock()
            }
        }
        if fire && emitEvents { Out.event("screen_changed", ["tiles": tiles]) }
    }

    func stream(_ stream: SCStream, didStopWithError error: Error) {
        log("capture stopped: \(error)")
        lock.lock(); self.stream = nil; lock.unlock()
        Out.event("capture_stopped", ["reason": "\(error)"])
    }

    private func startSettleTimer() {
        let t = DispatchSource.makeTimerSource(queue: queue)
        t.schedule(deadline: .now() + 0.05, repeating: 0.05)
        t.setEventHandler { [weak self] in
            guard let self else { return }
            self.lock.lock()
            let settled = self.inChange && Date().timeIntervalSince(self.lastChange) >= Self.settleAfter
            if settled { self.inChange = false }
            let region = settled ? self.region(of: self.sinceSettle) : nil
            if settled { self.sinceSettle.removeAll() }
            self.lock.unlock()
            if settled, self.emitEvents { Out.event("screen_settled", ["changed_region": nz(region)]) }
        }
        t.resume()
        settleTimer = t
    }

    /// Blocks until the screen has been still for 150 ms, or the timeout passes.
    /// Returns the elapsed milliseconds.
    func waitSettled(timeoutMs: Int, stillFor: TimeInterval = Capture.settleAfter, abort: () -> Bool) -> Int {
        let t0 = Date()
        usleep(Hands.fast ? 15_000 : 30_000) // let the app react to the input first
        while Date().timeIntervalSince(t0) * 1000 < Double(timeoutMs) && !abort() {
            lock.lock()
            let still = Date().timeIntervalSince(lastChange) >= stillFor
            lock.unlock()
            if still { break }
            usleep(15_000)
        }
        return Int(Date().timeIntervalSince(t0) * 1000)
    }

    /// Bounding box of tiles changed since the last call, in image pixels.
    func takeChangedRegion() -> [Double]? {
        lock.lock(); defer { lock.unlock() }
        return regionLocked(clear: true)
    }

    private func regionLocked(clear: Bool) -> [Double]? {
        let r = region(of: changedTiles)
        if clear { changedTiles.removeAll() }
        return r
    }

    /// Bounding box of tiles, in image pixels [x0, y0, x1, y1].
    private func region(of tiles: Set<Int>) -> [Double]? {
        guard !tiles.isEmpty, imageSize.width > 0 else { return nil }
        let tw = Double(imageSize.width) / Double(Self.cols), th = Double(imageSize.height) / Double(Self.rows)
        let xs = tiles.map { $0 % Self.cols }, ys = tiles.map { $0 / Self.cols }
        return [Double(xs.min()!) * tw, Double(ys.min()!) * th,
                Double(xs.max()! + 1) * tw, Double(ys.max()! + 1) * th].map { $0.rounded() }
    }

    // MARK: encoding

    /// Writes the newest frame as JPEG. Returns (path or base64, seq) or nil without a frame.
    func writeLatest(to path: String?, quality: Double = 0.7) throws -> (path: String?, b64: String?, seq: UInt64)? {
        lock.lock(); let px = latest; let s = seq; lock.unlock()
        guard let px else { return nil }
        let img = CIImage(cvPixelBuffer: px)
        guard let cg = ci.createCGImage(img, from: img.extent) else { throw HelperError("frame conversion failed") }
        let data = NSMutableData()
        guard let dest = CGImageDestinationCreateWithData(data, UTType.jpeg.identifier as CFString, 1, nil) else {
            throw HelperError("jpeg encoder unavailable")
        }
        CGImageDestinationAddImage(dest, cg, [kCGImageDestinationLossyCompressionQuality: quality] as CFDictionary)
        guard CGImageDestinationFinalize(dest) else { throw HelperError("jpeg encode failed") }
        if let path {
            try (data as Data).write(to: URL(fileURLWithPath: path))
            return (path, nil, s)
        }
        return (nil, (data as Data).base64EncodedString(), s)
    }

    /// Up to `n` earlier moments from the last `withinMs`, oldest first, spread over that time. The
    /// newest 120 ms are left out: the look itself shows "now".
    func filmFrames(_ n: Int, withinMs: Int) -> [(agoMs: Int, img: CGImage)] {
        lock.lock(); let all = film; lock.unlock()
        let now = Date()
        let c = all.filter { let a = now.timeIntervalSince($0.t) * 1000; return a >= 120 && a <= Double(withinMs) }
        guard n > 0, !c.isEmpty else { return [] }
        if c.count <= n { return c.map { (Int(now.timeIntervalSince($0.t) * 1000), $0.img) } }
        return (0..<n).map { i in let e = c[i * (c.count - 1) / max(n - 1, 1)]; return (Int(now.timeIntervalSince(e.t) * 1000), e.img) }
    }

    /// The last `seconds` of the screen as a short H.264 clip (the filmstrip's frames with their real
    /// timing, ending on the screen as it is now), for a model that takes video. Returns nil when
    /// nothing moved in that time (one frame is not a video).
    func writeClip(seconds: Double, to path: String) throws -> (frames: Int, seconds: Double, width: Int, height: Int)? {
        lock.lock(); let all = film; let px = latest; lock.unlock()
        let now = Date()
        var frames = all.filter { now.timeIntervalSince($0.t) <= seconds }.map { (t: $0.t, img: $0.img) }
        if let px {
            let ci0 = CIImage(cvPixelBuffer: px)
            let k = min(1.0, Double(Self.filmSide) / Double(max(ci0.extent.width, ci0.extent.height)))
            let small = ci0.transformed(by: CGAffineTransform(scaleX: k, y: k))
            if let cg = ci.createCGImage(small, from: small.extent) { frames.append((now, cg)) }
        }
        guard frames.count >= 2, let first = frames.first else { return nil }
        let w = first.img.width & ~1, h = first.img.height & ~1
        let url = URL(fileURLWithPath: path)
        try? FileManager.default.removeItem(at: url)
        let writer = try AVAssetWriter(outputURL: url, fileType: .mp4)
        let input = AVAssetWriterInput(mediaType: .video, outputSettings: [
            AVVideoCodecKey: AVVideoCodecType.h264, AVVideoWidthKey: w, AVVideoHeightKey: h,
            AVVideoCompressionPropertiesKey: [AVVideoAverageBitRateKey: 900_000, AVVideoMaxKeyFrameIntervalKey: 30]])
        input.expectsMediaDataInRealTime = false
        let adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: input, sourcePixelBufferAttributes: [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA, kCVPixelBufferWidthKey as String: w, kCVPixelBufferHeightKey as String: h])
        guard writer.canAdd(input) else { throw HelperError("video encoder unavailable") }
        writer.add(input)
        guard writer.startWriting() else { throw HelperError("video encoder didn't start: \(writer.error.map { "\($0)" } ?? "?")") }
        writer.startSession(atSourceTime: .zero)
        func append(_ img: CGImage, at s: Double) -> Bool {
            for _ in 0..<200 where !input.isReadyForMoreMediaData { usleep(2_000) }
            var pb: CVPixelBuffer?
            guard let pool = adaptor.pixelBufferPool, CVPixelBufferPoolCreatePixelBuffer(nil, pool, &pb) == kCVReturnSuccess, let pb else { return false }
            CVPixelBufferLockBaseAddress(pb, [])
            defer { CVPixelBufferUnlockBaseAddress(pb, []) }
            guard let ctx = CGContext(data: CVPixelBufferGetBaseAddress(pb), width: w, height: h, bitsPerComponent: 8, bytesPerRow: CVPixelBufferGetBytesPerRow(pb),
                                      space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue) else { return false }
            ctx.draw(img, in: CGRect(x: 0, y: 0, width: w, height: h))
            return adaptor.append(pb, withPresentationTime: CMTime(seconds: s, preferredTimescale: 600))
        }
        var written = 0, last = 0.0
        for f in frames {
            let s = max(f.t.timeIntervalSince(first.t), written == 0 ? 0 : last + 0.04)
            if append(f.img, at: s) { written += 1; last = s }
        }
        // The last frame is held for a moment, so the clip visibly ends on "now".
        if let end = frames.last, append(end.img, at: last + 0.4) { last += 0.4 }
        input.markAsFinished()
        let sem = DispatchSemaphore(value: 0)
        writer.finishWriting { sem.signal() }
        _ = sem.wait(timeout: .now() + 5)
        guard writer.status == .completed, written >= 2 else { throw HelperError("video encoding failed: \(writer.error.map { "\($0)" } ?? "status \(writer.status.rawValue)")") }
        return (written, last, w, h)
    }

    /// The newest streamed frame as an image (whole display, stream size).
    func latestImage() -> CGImage? {
        lock.lock(); let px = latest; lock.unlock()
        guard let px else { return nil }
        let img = CIImage(cvPixelBuffer: px)
        return ci.createCGImage(img, from: img.extent)
    }

    /// One rectangle of the display (global points) as it looks now, at up to `maxSide` pixels on its
    /// longer side and never above the display's own sharpness. Same filter as the stream.
    func grab(rect: CGRect, maxSide: Int) throws -> Shot {
        guard CGPreflightScreenCaptureAccess() else { throw HelperError("Screen Recording is not granted to Tact Helper") }
        var content: SCShareableContent?
        let sem = DispatchSemaphore(value: 0)
        SCShareableContent.getExcludingDesktopWindows(false, onScreenWindowsOnly: true) { c, _ in content = c; sem.signal() }
        _ = sem.wait(timeout: .now() + 3)
        guard let content else { throw HelperError("no shareable content") }
        let mid = CGPoint(x: rect.midX, y: rect.midY)
        guard let display = content.displays.first(where: { CGDisplayBounds($0.displayID).contains(mid) }) ?? content.displays.first else {
            throw HelperError("no display")
        }
        let db = CGDisplayBounds(display.displayID)
        let r = rect.intersection(db).integral
        guard r.width >= 4, r.height >= 4 else { throw HelperError("region is off screen") }
        let filter = Self.filter(display, content)
        let cfg = SCStreamConfiguration()
        cfg.sourceRect = CGRect(x: r.minX - db.minX, y: r.minY - db.minY, width: r.width, height: r.height)
        let backing = Double(NSScreenScale.of(display.displayID))
        let k = min(backing, Double(maxSide) / max(r.width, r.height))
        cfg.width = Int((r.width * k).rounded()); cfg.height = Int((r.height * k).rounded())
        cfg.showsCursor = false
        var img: CGImage?; var err: Error?
        SCScreenshotManager.captureImage(contentFilter: filter, configuration: cfg) { i, e in img = i; err = e; sem.signal() }
        _ = sem.wait(timeout: .now() + 4)
        guard let img else { throw HelperError("capture failed: \(err.map { "\($0)" } ?? "timeout")") }
        return Shot(image: img, origin: r.origin, toScreen: Double(r.width) / Double(img.width))
    }

    /// A full-resolution look at a part of the screen (global points), for small targets. Uses
    /// the same filter as the stream: the Claude app is left out, and in private mode only the
    /// shared apps show. Returns a JPEG and how its pixels map back to screen points.
    func zoom(rect: CGRect, maxSide: Int = 1200) throws -> [String: Any] {
        guard CGPreflightScreenCaptureAccess() else { throw HelperError("Screen Recording is not granted to Tact Helper") }
        var content: SCShareableContent?
        let sem = DispatchSemaphore(value: 0)
        SCShareableContent.getExcludingDesktopWindows(false, onScreenWindowsOnly: true) { c, _ in content = c; sem.signal() }
        _ = sem.wait(timeout: .now() + 3)
        guard let content else { throw HelperError("no shareable content") }
        let mid = CGPoint(x: rect.midX, y: rect.midY)
        guard let display = content.displays.first(where: { CGDisplayBounds($0.displayID).contains(mid) }) ?? content.displays.first else {
            throw HelperError("no display")
        }
        let db = CGDisplayBounds(display.displayID)
        let r = rect.intersection(db)
        guard r.width >= 4, r.height >= 4 else { throw HelperError("zoom region is off screen") }
        let filter = Self.filter(display, content)
        let cfg = SCStreamConfiguration()
        cfg.sourceRect = CGRect(x: r.minX - db.minX, y: r.minY - db.minY, width: r.width, height: r.height)
        let backing = Double(NSScreenScale.of(display.displayID))
        let k = min(backing, Double(maxSide) / max(r.width, r.height))
        cfg.width = Int((r.width * k).rounded()); cfg.height = Int((r.height * k).rounded())
        cfg.showsCursor = false
        var img: CGImage?; var err: Error?
        SCScreenshotManager.captureImage(contentFilter: filter, configuration: cfg) { i, e in img = i; err = e; sem.signal() }
        _ = sem.wait(timeout: .now() + 4)
        guard let img else { throw HelperError("zoom capture failed: \(err.map { "\($0)" } ?? "timeout")") }
        let path = FileManager.default.temporaryDirectory.appendingPathComponent("antdrive-zoom-\(Int(Date().timeIntervalSince1970 * 1000) % 100000).jpg").path
        let data = NSMutableData()
        guard let dest = CGImageDestinationCreateWithData(data, UTType.jpeg.identifier as CFString, 1, nil) else { throw HelperError("jpeg") }
        CGImageDestinationAddImage(dest, img, [kCGImageDestinationLossyCompressionQuality: 0.8] as CFDictionary)
        guard CGImageDestinationFinalize(dest) else { throw HelperError("jpeg encode failed") }
        try (data as Data).write(to: URL(fileURLWithPath: path))
        // Zoom pixel (x, y) -> screen point (origin.x + x * to_screen, origin.y + y * to_screen).
        return ["path": path, "width": img.width, "height": img.height, "origin": [r.minX, r.minY], "to_screen": 1 / k]
    }

    /// A small grey-level signature of a screen region (global points) from the newest frame:
    /// 12 x 12 cell means. Two signatures that differ tell "something changed there" without a model.
    func regionSignature(_ rect: CGRect) -> [Int]? {
        lock.lock(); let px = latest; lock.unlock()
        guard let px else { return nil }
        CVPixelBufferLockBaseAddress(px, .readOnly)
        defer { CVPixelBufferUnlockBaseAddress(px, .readOnly) }
        guard let base = CVPixelBufferGetBaseAddress(px) else { return nil }
        let w = CVPixelBufferGetWidth(px), h = CVPixelBufferGetHeight(px), bpr = CVPixelBufferGetBytesPerRow(px)
        let p = base.assumingMemoryBound(to: UInt8.self)
        let k = toScreen, o = origin
        let x0 = Int(((rect.minX - o.x) / k).rounded(.down)), y0 = Int(((rect.minY - o.y) / k).rounded(.down))
        let x1 = Int(((rect.maxX - o.x) / k).rounded(.up)), y1 = Int(((rect.maxY - o.y) / k).rounded(.up))
        let cx0 = max(0, x0), cy0 = max(0, y0), cx1 = min(w, x1), cy1 = min(h, y1)
        guard cx1 - cx0 >= 2, cy1 - cy0 >= 2 else { return nil }
        let n = 12
        var out = [Int](repeating: 0, count: n * n)
        for gy in 0..<n {
            for gx in 0..<n {
                var sum = 0, cnt = 0
                let ax = cx0 + (cx1 - cx0) * gx / n, bx = cx0 + (cx1 - cx0) * (gx + 1) / n
                let ay = cy0 + (cy1 - cy0) * gy / n, by = cy0 + (cy1 - cy0) * (gy + 1) / n
                var yy = ay
                while yy < max(by, ay + 1) {
                    var xx = ax
                    while xx < max(bx, ax + 1) {
                        let i = yy * bpr + xx * 4
                        sum += (Int(p[i]) + 2 * Int(p[i + 1]) + Int(p[i + 2])) / 4; cnt += 1
                        xx += max(1, (bx - ax) / 4)
                    }
                    yy += max(1, (by - ay) / 4)
                }
                out[gy * n + gx] = cnt > 0 ? sum / cnt : 0
            }
        }
        return out
    }

    /// Mean luma of a 5-sample cross per tile: cheap (1,000 tiles x 5 reads) and stable.
    private static func signature(_ px: CVPixelBuffer) -> [UInt8] {
        CVPixelBufferLockBaseAddress(px, .readOnly)
        defer { CVPixelBufferUnlockBaseAddress(px, .readOnly) }
        guard let base = CVPixelBufferGetBaseAddress(px) else { return [] }
        let w = CVPixelBufferGetWidth(px), h = CVPixelBufferGetHeight(px), bpr = CVPixelBufferGetBytesPerRow(px)
        let p = base.assumingMemoryBound(to: UInt8.self)
        var sig = [UInt8](repeating: 0, count: cols * rows)
        let tw = w / cols, th = h / rows
        guard tw > 2, th > 2 else { return sig }
        for r in 0..<rows {
            for c in 0..<cols {
                let cx = c * tw + tw / 2, cy = r * th + th / 2
                var sum = 0
                for (dx, dy) in [(0, 0), (-tw / 3, 0), (tw / 3, 0), (0, -th / 3), (0, th / 3)] {
                    let o = (cy + dy) * bpr + (cx + dx) * 4 // BGRA
                    sum += (Int(p[o]) * 29 + Int(p[o + 1]) * 150 + Int(p[o + 2]) * 77) >> 8
                }
                sig[r * cols + c] = UInt8(sum / 5)
            }
        }
        return sig
    }
}

enum NSScreenScale {
    static func of(_ id: CGDirectDisplayID) -> CGFloat {
        NSScreen.screens.first { ($0.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value == id }?.backingScaleFactor ?? 2
    }
}
