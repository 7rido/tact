// Pictures of one window, or of one part of the display.
//
//   * window(...)  one app window by itself, even when other windows cover it or it sits on another
//                  desktop (ScreenCaptureKit, desktop-independent). Used for out-of-sight work.
//   * Capture.grab one rectangle of the display as it looks now (menus and pop-ups included). Used
//                  for looks cropped to the app in front.
// Both return the picture and how its pixels map back to global screen points:
//   point = origin + pixel * toScreen.

import AppKit
import CoreGraphics
import Foundation
import ImageIO
import ScreenCaptureKit
import UniformTypeIdentifiers

struct Shot {
    let image: CGImage
    let origin: CGPoint
    let toScreen: Double
    var rect: CGRect { CGRect(x: origin.x, y: origin.y, width: Double(image.width) * toScreen, height: Double(image.height) * toScreen) }
}

enum WindowShot {
    private static let lock = NSLock()
    private static var cache: [CGWindowID: SCWindow] = [:]
    private static var cachedAt = Date.distantPast

    /// The normal window of `pid` whose bounds are closest to `frame` (its front one without a frame).
    static func windowID(pid: pid_t, frame: CGRect?) -> CGWindowID? {
        let list = CGWindowListCopyWindowInfo([.optionAll, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] ?? []
        var best: (id: CGWindowID, d: Double)?
        for w in list where (w[kCGWindowOwnerPID as String] as? pid_t) == pid && (w[kCGWindowLayer as String] as? Int) == 0 {
            guard let b = w[kCGWindowBounds as String] as? [String: Double], let id = w[kCGWindowNumber as String] as? CGWindowID,
                  (b["Width"] ?? 0) >= 50, (b["Height"] ?? 0) >= 50 else { continue }
            guard let f = frame else { return id } // the list is front to back
            let d = abs((b["X"] ?? 0) - f.minX) + abs((b["Y"] ?? 0) - f.minY) + abs((b["Width"] ?? 0) - f.width) + abs((b["Height"] ?? 0) - f.height)
            if best == nil || d < best!.d { best = (id, d) }
        }
        // Only a window that really is the one asked for (a few points of slack for shadows and rounding).
        return best.flatMap { $0.d <= 40 ? $0.id : nil }
    }

    private static func scWindow(_ id: CGWindowID) -> SCWindow? {
        lock.lock()
        if let w = cache[id], Date().timeIntervalSince(cachedAt) < 3 { lock.unlock(); return w }
        lock.unlock()
        var content: SCShareableContent?
        let sem = DispatchSemaphore(value: 0)
        SCShareableContent.getExcludingDesktopWindows(false, onScreenWindowsOnly: false) { c, _ in content = c; sem.signal() }
        _ = sem.wait(timeout: .now() + 3)
        guard let content else { return nil }
        lock.lock(); defer { lock.unlock() }
        cache = Dictionary(content.windows.map { ($0.windowID, $0) }, uniquingKeysWith: { a, _ in a })
        cachedAt = Date()
        return cache[id]
    }

    /// One window by itself, at up to `maxSide` pixels on its longer side (never above the display's own sharpness).
    static func window(_ id: CGWindowID, maxSide: Int) throws -> Shot {
        guard CGPreflightScreenCaptureAccess() else { throw HelperError("Screen Recording is not granted to Tact Helper") }
        guard let w = scWindow(id) else { throw HelperError("window \(id) not found") }
        // A password manager or sign-in prompt is never pictured (Privacy.alwaysHidden).
        guard !Privacy.isAlwaysHidden(w.owningApplication?.bundleIdentifier) else { throw HelperError("that window is private") }
        let f = w.frame
        guard f.width >= 4, f.height >= 4 else { throw HelperError("window \(id) has no size") }
        let backing = Double(NSScreenScale.of(Screen.display(containing: f)))
        let k = min(backing, Double(maxSide) / Double(max(f.width, f.height)))
        let cfg = SCStreamConfiguration()
        cfg.width = Int((f.width * k).rounded()); cfg.height = Int((f.height * k).rounded())
        cfg.showsCursor = false
        if #available(macOS 14.0, *) { cfg.ignoreShadowsSingleWindow = true }
        var img: CGImage?; var err: Error?
        let sem = DispatchSemaphore(value: 0)
        SCScreenshotManager.captureImage(contentFilter: SCContentFilter(desktopIndependentWindow: w), configuration: cfg) { i, e in img = i; err = e; sem.signal() }
        _ = sem.wait(timeout: .now() + 4)
        guard let img else { throw HelperError("window capture failed: \(err.map { "\($0)" } ?? "timeout")") }
        return Shot(image: img, origin: f.origin, toScreen: Double(f.width) / Double(img.width))
    }

    /// A sharp close-up of part of one window (global points), like Capture.zoom but from the window itself.
    static func zoom(window id: CGWindowID, rect: CGRect, maxSide: Int) throws -> [String: Any] {
        let shot = try window(id, maxSide: 6000) // the display's own sharpness
        let r = rect.intersection(shot.rect)
        guard r.width >= 4, r.height >= 4 else { throw HelperError("zoom region is outside the window") }
        let px = CGRect(x: (r.minX - shot.origin.x) / shot.toScreen, y: (r.minY - shot.origin.y) / shot.toScreen,
                        width: r.width / shot.toScreen, height: r.height / shot.toScreen).integral
        guard let crop = shot.image.cropping(to: px) else { throw HelperError("zoom crop failed") }
        let img = scaled(crop, maxSide: maxSide)
        let path = FileManager.default.temporaryDirectory.appendingPathComponent("antdrive-zoom-\(Int(Date().timeIntervalSince1970 * 1000) % 100000).jpg").path
        try jpeg(img, quality: 0.8).write(to: URL(fileURLWithPath: path))
        return ["path": path, "width": img.width, "height": img.height, "origin": [r.minX, r.minY], "to_screen": r.width / Double(img.width)]
    }

    /// 12 x 12 grey levels of a part of a shot (global points): two that differ say "something changed there".
    static func signature(_ shot: Shot, rect: CGRect) -> [Int]? {
        let r = rect.intersection(shot.rect)
        guard r.width >= 2, r.height >= 2 else { return nil }
        let px = CGRect(x: (r.minX - shot.origin.x) / shot.toScreen, y: (r.minY - shot.origin.y) / shot.toScreen,
                        width: r.width / shot.toScreen, height: r.height / shot.toScreen).integral
        guard let crop = shot.image.cropping(to: px) else { return nil }
        let n = 12
        var buf = [UInt8](repeating: 0, count: n * n)
        let ok: Bool = buf.withUnsafeMutableBytes { p in
            guard let ctx = CGContext(data: p.baseAddress, width: n, height: n, bitsPerComponent: 8, bytesPerRow: n,
                                      space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue) else { return false }
            ctx.interpolationQuality = .medium
            ctx.draw(crop, in: CGRect(x: 0, y: 0, width: n, height: n))
            return true
        }
        return ok ? buf.map(Int.init) : nil
    }

    static func jpeg(_ img: CGImage, quality: Double = 0.75) throws -> Data {
        let data = NSMutableData()
        guard let dest = CGImageDestinationCreateWithData(data, UTType.jpeg.identifier as CFString, 1, nil) else { throw HelperError("jpeg encoder unavailable") }
        CGImageDestinationAddImage(dest, img, [kCGImageDestinationLossyCompressionQuality: quality] as CFDictionary)
        guard CGImageDestinationFinalize(dest) else { throw HelperError("jpeg encode failed") }
        return data as Data
    }

    /// `img` no larger than `maxSide` on its longer side.
    static func scaled(_ img: CGImage, maxSide: Int) -> CGImage {
        let m = max(img.width, img.height)
        guard maxSide > 0, m > maxSide else { return img }
        let k = Double(maxSide) / Double(m)
        let w = Int((Double(img.width) * k).rounded()), h = Int((Double(img.height) * k).rounded())
        guard let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(),
                                  bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return img }
        ctx.interpolationQuality = .high
        ctx.draw(img, in: CGRect(x: 0, y: 0, width: w, height: h))
        return ctx.makeImage() ?? img
    }
}
