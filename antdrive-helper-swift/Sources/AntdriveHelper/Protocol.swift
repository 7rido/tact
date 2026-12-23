// Wire format between the Antdrive app (JS) and this helper. Identical to the Rust starter.
//
// One JSON object per line in each direction.
//   app -> helper (stdin):  {"id": 7, "cmd": "observe", "args": {...}}
//   helper -> app (stdout): {"id": 7, "ok": true, "result": {...}}
//                           {"id": 7, "ok": false, "error": {"code": "...", "message": "..."}}
//                           {"event": "user_takeover", "data": {...}}   (no id)
// Logs go to stderr only, so stdout stays machine-readable.
//
// Commands: hello, request_permission{name}, observe{...}, act{actions, settle_ms},
// guard{armed}, abort, watch{on, max_side}, stt_start, stt_stop, shutdown.
//
// Actions use Claude's computer-use toolset vocabulary (computer_toolset_20260801), plus
// an `element` target ("e12") wherever `coordinate` is accepted, and the extensions
// set_value, open_app, open_url. Coordinates are image pixels of the latest observation.
// A left_click on an element may carry "prefer_click": true (a real click, no AXPress first); its
// result then says "via": "ax" or "click", which way it went (the page learns per app which works).

import CoreGraphics
import Foundation

let protocolVersion = 1
let helperVersion = "0.17.10-swift"
let notExecuted = "Not executed: an earlier computer action in this turn failed."

final class HelperState {
    private let lock = NSLock()
    private var _abort = false, _armed = false, _acting = false
    var shuttingDown = false

    var abort: Bool {
        get { lock.lock(); defer { lock.unlock() }; return _abort }
        set { lock.lock(); _abort = newValue; lock.unlock() }
    }
    var guardArmed: Bool {
        get { lock.lock(); defer { lock.unlock() }; return _armed }
        set { lock.lock(); _armed = newValue; lock.unlock() }
    }
    var actRunning: Bool { lock.lock(); defer { lock.unlock() }; return _acting }
    func tryStartAct() -> Bool {
        lock.lock(); defer { lock.unlock() }
        if _acting { return false }
        _acting = true
        return true
    }
    func finishAct() { lock.lock(); _acting = false; lock.unlock() }
    /// Sets abort and returns its previous value, atomically.
    func swapAbort() -> Bool {
        lock.lock(); defer { lock.unlock() }
        let was = _abort
        _abort = true
        return was
    }

    // Last observation, so element ids and image coordinates can be resolved.
    var frameId: UInt64 = 0
    var elements: [Element] = []
    var toScreen: Double = 1.0
    var origin = CGPoint.zero // global point of image pixel (0, 0)
    var hasObservation = false
    /// True once an observe returned a picture: its mapping (origin, toScreen) then stays in force
    /// until the next picture, so text-only looks in between don't change what "coordinate" means.
    var mapFromImage = false
    /// Out-of-sight work: the window of the app last observed by pid (events are stamped with it).
    var targetWindow: (pid: pid_t, id: CGWindowID)?
}

struct ObserveArgs {
    var maxSide = 1280
    var inline = false
    var includeElements = true
    var maxElements = 150
    var sinceFrame: UInt64? = nil
    /// "window": the picture is the app's window (plus open menus), not the whole display.
    var crop: String? = nil
    /// Also read the words in the window from its pixels (Ocr.swift) -> "seen".
    var ocr = false
    /// The quicker, rougher reading (large labels on canvases and games read fine with it).
    var ocrFast = false
    /// Look at this app instead of the one in front (out-of-sight work).
    var targetPid: pid_t? = nil
    /// Live view: up to this many earlier frames from the last filmMs (Capture.filmOn must be set).
    var film = 0
    var filmMs = 3000
    /// Live view for a model that takes video: the last `clip` seconds as a short clip (0 = none).
    var clip = 0.0

    init(_ a: [String: Any]) {
        if let v = a["max_side"] as? NSNumber { maxSide = v.intValue }
        if let v = a["image_out"] as? String { inline = v == "inline" }
        if let v = a["include_elements"] as? Bool { includeElements = v }
        if let v = a["max_elements"] as? NSNumber { maxElements = v.intValue }
        if let v = a["since_frame"] as? NSNumber { sinceFrame = v.uint64Value }
        if let v = a["crop"] as? String { crop = v }
        if let v = a["ocr"] as? Bool { ocr = v }
        if let v = a["ocr_level"] as? String { ocrFast = v == "fast" }
        if let v = a["film"] as? NSNumber { film = v.intValue }
        if let v = a["film_ms"] as? NSNumber { filmMs = min(max(v.intValue, 300), 15000) }
        if let v = a["clip"] as? NSNumber { clip = min(max(v.doubleValue, 0), 6) }
        if let v = a["target_pid"] as? NSNumber, v.intValue > 0 { targetPid = pid_t(v.intValue) }
    }
}

struct Element {
    var id: String
    var role: String
    var label: String
    var value: String?
    var frame: CGRect
    var disabled: Bool
    var focused: Bool
    var selected: Bool = false
    var options: [String]? = nil

    var json: [String: Any] {
        var d: [String: Any] = [
            "id": id, "role": role, "label": label,
            "frame": [frame.origin.x, frame.origin.y, frame.width, frame.height].map { ($0 * 10).rounded() / 10 },
        ]
        if let value { d["value"] = value }
        if disabled { d["disabled"] = true }
        if focused { d["focused"] = true }
        if selected { d["selected"] = true }
        if let options, !options.isEmpty { d["options"] = options }
        return d
    }
}

enum Out {
    private static let lock = NSLock()

    static func write(_ obj: [String: Any]) {
        guard var data = try? JSONSerialization.data(withJSONObject: obj, options: [.withoutEscapingSlashes]) else {
            log("unserializable output dropped")
            return
        }
        data.append(0x0A)
        lock.lock(); defer { lock.unlock() }
        do { try FileHandle.standardOutput.write(contentsOf: data) } catch { exit(0) }
    }
    static func ok(id: Int, _ result: [String: Any]) { write(["id": id, "ok": true, "result": result]) }
    static func error(id: Int, code: String, message: String) {
        write(["id": id, "ok": false, "error": ["code": code, "message": message]])
    }
    static func event(_ name: String, _ data: [String: Any]) { write(["event": name, "data": data]) }
}

func log(_ s: String) { FileHandle.standardError.write(("[helper] " + s + "\n").data(using: .utf8)!) }

struct HelperError: Error, CustomStringConvertible {
    let description: String
    init(_ s: String) { description = s }
}

/// JSON null for a missing value (JSONSerialization cannot write Optional.none).
func nz(_ v: Any?) -> Any { v ?? NSNull() }
