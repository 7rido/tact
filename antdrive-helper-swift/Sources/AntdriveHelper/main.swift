// antdrive-helper (Swift): the "eyes and hands" process for Antdrive.
//
// The Antdrive app (an installed Claude artifact) starts this binary with
// desktop.childProcess.spawn() and talks to it in JSON lines (see Protocol.swift).
//
// Threads and queues:
//   main         RunLoop (keeps AppKit/ScreenCaptureKit happy)
//   stdin        reads lines, hands them to the command queue
//   cmd queue    serial: hello, observe, guard, abort...
//   act queue    one action batch at a time; checks the abort flag between steps
//   capture      ScreenCaptureKit delivers frames on its own queue (Capture.swift)
//   guard        CFRunLoop with a listen-only CGEventTap (Guard.swift)

import AppKit
import Foundation
import Speech
import Carbon.HIToolbox

Setup.runIfOpenedByHand() // a double-click in Finder: set this Mac up, say so, quit (Setup.swift)
Disclaim.reexecIfNeeded()
Instance.claim() // one Tact at a time (Setup.swift)

let state = HelperState()
atexit { RealPointer.show() } // (the person's pointer is never left hidden)
let cmdQueue = DispatchQueue(label: "antdrive.cmd")
let actQueue = DispatchQueue(label: "antdrive.act")
let chromeQueue = DispatchQueue(label: "antdrive.chrome")

TakeoverGuard.start(state)
Hands.watchRealActivation()
Capture.watchHiddenApps(on: cmdQueue) // password managers never reach the live stream (Privacy.alwaysHidden)
Out.event("ready", ["protocol": protocolVersion, "pid": Int(getpid())])

Thread.detachNewThread {
    while let line = readLine(strippingNewline: true) {
        if line.trimmingCharacters(in: .whitespaces).isEmpty { continue }
        cmdQueue.sync { handle(line) }
        if state.shuttingDown { break }
    }
    // stdin closed: the app went away.
    RealPointer.show()
    state.abort = true
    releaseHeldBeforeExit()
    Hands.releaseBelief()
    exit(0)
}
// AppKit for the highlight windows; accessory = no Dock icon, never steals focus.
let app = NSApplication.shared
app.setActivationPolicy(.accessory)
Highlight.setUp()
KeyLayout.start() // the user's keyboard layout, for shortcuts (main thread)
// A display added, removed or resized (the lid closed, a monitor unplugged): the page is told, so a step aimed
// at a spot on the old layout isn't done (idea from flashcua, written anew).
NotificationCenter.default.addObserver(forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main) { _ in
    Out.event("display_changed", ["displays": NSScreen.screens.count,
                                  "frames": NSScreen.screens.map { [$0.frame.minX, $0.frame.minY, $0.frame.width, $0.frame.height] }])
}
app.run()

func handle(_ line: String) {
    guard let data = line.data(using: .utf8),
          let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
        Out.error(id: 0, code: "bad_request", message: "not a JSON object")
        return
    }
    let id = (obj["id"] as? NSNumber)?.intValue ?? 0
    guard let cmd = obj["cmd"] as? String else {
        Out.error(id: id, code: "bad_request", message: "missing cmd")
        return
    }
    let args = obj["args"] as? [String: Any] ?? [:]
    switch cmd {
    case "hello":
        if Instance.alreadyRunning { Out.error(id: id, code: "already_running", message: "Tact is already open on this Mac"); return }
        Out.ok(id: id, [
            "protocol": protocolVersion,
            "version": helperVersion,
            "impl": "swift",
            "permissions": Permissions.status(),
            "screen": Screen.main(),
            "on_device_model": OnDeviceModel.available, // (macOS 26's on-device model: only reported for now)
        ])
    case "request_permission":
        let name = args["name"] as? String ?? ""
        Out.ok(id: id, ["granted": Permissions.request(name)])
    case "observe":
        LiquidCursor.looked() // (Tact's cursor: a sweep of light while it looks)
        do { Out.ok(id: id, try Observer.observe(ObserveArgs(args), state: state)) }
        catch { Out.error(id: id, code: "observe_failed", message: "\(error)") }
    case "act":
        guard let raw = args["actions"] as? [[String: Any]] else {
            Out.error(id: id, code: "bad_request", message: "act needs actions[]")
            return
        }
        if !state.tryStartAct() {
            Out.error(id: id, code: "busy", message: "an action batch is already running")
            return
        }
        state.abort = false
        let settle = (args["settle_ms"] as? NSNumber)?.intValue ?? 120
        let target = (args["target_pid"] as? NSNumber).map { pid_t($0.intValue) }.flatMap { $0 > 0 ? $0 : nil }
        if target == nil { LiquidCursor.willAct(raw, state) } // its animation plays beside it, never before it
        actQueue.async {
            // Out of sight (target_pid): input goes to that app only; it replaces background mode.
            Hands.targetPid = target
            Hands.targetWindow = target.map { t in
                if let w = state.targetWindow, w.pid == t { return w.id }
                return WindowShot.windowID(pid: t, frame: nil) ?? 0
            } ?? 0
            Hands.background = target == nil && (args["background"] as? Bool ?? false)
            Hands.fast = args["fast"] as? Bool ?? false
            if let t = target, Hands.targetWindow != 0, Sky.canStamp {
                // The covered app is told it is active (it is not brought forward): shortcuts and web
                // content only answer an app that believes so. Undone by release_target when the task ends.
                Hands.beliefFailed = false
                if NSWorkspace.shared.frontmostApplication?.processIdentifier == t {
                    Hands.believing = nil // really in front: nothing to pretend
                } else if Hands.believing?.pid != t || Hands.believing?.window != Hands.targetWindow {
                    Hands.releaseBelief()
                    if Sky.believeActive(true, pid: t, window: Hands.targetWindow) {
                        Hands.believing = (t, Hands.targetWindow); usleep(40_000)
                        Hands.prime()
                    } else { Hands.beliefFailed = true }
                }
            }
            let result = Hands.runBatch(raw, settleMs: settle,
                                        cursorSpeed: Hands.background || Hands.fast || target != nil ? 0 : (args["cursor_speed"] as? NSNumber)?.intValue, state: state)
            Hands.fast = false
            Hands.targetPid = nil
            state.finishAct()
            Out.ok(id: id, result)
            LiquidCursor.didAct()
        }
    case "pill":
        // The native floating button (Pill.swift).
        Pill.shared.update(args)
        LiquidCursor.pill(args) // (after the button's own update: the cursor buds from where it now goes)
        Out.ok(id: id, ["state": args["state"] as? String ?? NSNull()])
    case "pill_avoid":
        // {frames?: [[x, y, w, h] | [x, y], ...]} top-left global points: what Tact is about to click,
        // type into or point at. If the button or its bubble covers one, it stands aside, and the reply
        // comes once it has. No frames: back to where the user put it (the task ended).
        let rects: [CGRect] = (args["frames"] as? [[NSNumber]] ?? []).compactMap { f in
            let v = f.map { CGFloat($0.doubleValue) }
            return v.count == 4 ? CGRect(x: v[0], y: v[1], width: v[2], height: v[3]) : v.count == 2 ? CGRect(x: v[0] - 14, y: v[1] - 14, width: 28, height: 28) : nil
        }
        Out.ok(id: id, Pill.shared.avoid(rects))
    case "pill_level":
        Pill.shared.setLevel((args["level"] as? NSNumber)?.doubleValue ?? 0)
        Out.ok(id: id, [:])
    case "highlight":
        // {frame:[x,y,w,h] global points (top-left origin), ms?, style?: "ring"|"dot", label?} -> ok at once.
        // label: a few words on what is being done there ("Clicking Save"), shown beside the ring.
        guard let f = args["frame"] as? [NSNumber], f.count == 4 else {
            Out.error(id: id, code: "bad_request", message: "highlight needs frame [x,y,w,h]")
            return
        }
        let rect = CGRect(x: f[0].doubleValue, y: f[1].doubleValue, width: f[2].doubleValue, height: f[3].doubleValue)
        let ms = min(max((args["ms"] as? NSNumber)?.intValue ?? 700, 100), 10_000)
        let label = (args["label"] as? String).map { String($0.prefix(48)) }.flatMap { $0.isEmpty ? nil : $0 }
        Highlight.show(rect, ms: ms, style: args["style"] as? String ?? "ring", label: label)
        Out.ok(id: id, ["shown": true, "ms": ms, "label": label as Any? ?? NSNull()])
    case "draw":
        // Guide mode's marks: {items:[{shape, frame|at|to, from?, text?, step?}], ms? (0 = until cleared), clear?}.
        let items = args["items"] as? [[String: Any]] ?? []
        let ms = min(max((args["ms"] as? NSNumber)?.intValue ?? 6000, 0), 120_000)
        Highlight.draw(items, ms: ms, clear: (args["clear"] as? Bool) ?? true)
        Out.ok(id: id, ["drawn": items.count, "ms": ms])
    case "draw_clear":
        Highlight.clearMarks()
        Out.ok(id: id, [:])
    case "zoom":
        // {rect: [x, y, w, h] global points} or {region: [x, y, w, h] image pixels of the last look}
        var r: CGRect?
        if let v = args["rect"] as? [NSNumber], v.count == 4 { r = CGRect(x: v[0].doubleValue, y: v[1].doubleValue, width: v[2].doubleValue, height: v[3].doubleValue) }
        else if let v = args["region"] as? [NSNumber], v.count == 4 {
            let k = state.toScreen, o = state.origin
            r = CGRect(x: o.x + v[0].doubleValue * k, y: o.y + v[1].doubleValue * k, width: v[2].doubleValue * k, height: v[3].doubleValue * k)
        }
        guard let r else { Out.error(id: id, code: "bad_request", message: "zoom needs rect or region"); return }
        let side = (args["max_side"] as? NSNumber)?.intValue ?? 1200
        do {
            if let t = (args["target_pid"] as? NSNumber)?.int32Value, t > 0 {
                // Out of sight: the close-up comes from the app's own window (it may be covered).
                guard let w = state.targetWindow, w.pid == t else { throw HelperError("no window for that app yet; observe it first") }
                Out.ok(id: id, try WindowShot.zoom(window: w.id, rect: r, maxSide: side))
            } else { Out.ok(id: id, try Capture.shared.zoom(rect: r, maxSide: side)) }
        } catch { Out.error(id: id, code: "zoom_failed", message: "\(error)") }
    case "region_sig":
        // {rect: [x, y, w, h] global points} -> {sig: [144 grey levels]} from the newest frame.
        guard let v = args["rect"] as? [NSNumber], v.count == 4 else { Out.error(id: id, code: "bad_request", message: "region_sig needs rect"); return }
        let rect = CGRect(x: v[0].doubleValue, y: v[1].doubleValue, width: v[2].doubleValue, height: v[3].doubleValue)
        if let t = (args["target_pid"] as? NSNumber)?.int32Value, t > 0 {
            // Out of sight: what changed is judged on the app's own window, not on what covers it.
            let sig = state.targetWindow.flatMap { $0.pid == t ? (try? WindowShot.window($0.id, maxSide: 1000)) : nil }.flatMap { WindowShot.signature($0, rect: rect) }
            Out.ok(id: id, ["sig": sig ?? NSNull(), "seq": 0])
            return
        }
        let sig = Capture.shared.regionSignature(rect)
        Out.ok(id: id, ["sig": sig ?? NSNull(), "seq": Capture.shared.frameSeq])
    case "mcp_server":
        // Local MCP server for other agents (Mcp.swift): {on}.
        if (args["on"] as? Bool) == true {
            do { Out.ok(id: id, try McpServer.shared.start()) } catch { Out.error(id: id, code: "mcp_failed", message: "\(error)") }
        } else { McpServer.shared.stop(); Out.ok(id: id, ["on": false]) }
    case "chrome":
        // The Chrome connection (Chrome.swift). Its ops can wait on Chrome (its Allow question), so they
        // run off the command queue; switching off and disconnecting take effect at once.
        let op = args["op"] as? String ?? ""
        if op == "disconnect" || (op == "switch" && args["on"] as? Bool != true) || op == "status" {
            do { Out.ok(id: id, try ChromeLink.shared.handle(args)) } catch { Out.error(id: id, code: "chrome", message: "\(error)") }
        } else {
            chromeQueue.async {
                do { Out.ok(id: id, try ChromeLink.shared.handle(args)) } catch { Out.error(id: id, code: "chrome", message: "\(error)") }
            }
        }
    case "mcp_result":
        McpServer.shared.resolve(args["rid"] as? String ?? "", args)
        Out.ok(id: id, [:])
    case "privacy":
        // Private mode (Privacy.swift): {apps: [bundle id]}; [] turns it off.
        Privacy.set(args["apps"] as? [String] ?? [])
        do { try Capture.shared.restart() } catch { log("privacy: capture restart failed: \(error)") }
        Out.ok(id: id, ["apps": Array(Privacy.apps).sorted(), "on": Privacy.isOn])
    case "announce":
        // {text, priority?: "high"|"medium"|"low"} -> {voiceover}: VoiceOver (and other screen readers)
        // speak it. Posted on the main thread from the helper's app object.
        let text = args["text"] as? String ?? ""
        let prio: NSAccessibilityPriorityLevel = (args["priority"] as? String) == "low" ? .low
            : (args["priority"] as? String) == "medium" ? .medium : .high
        let vo = NSWorkspace.shared.isVoiceOverEnabled
        if !text.isEmpty {
            DispatchQueue.main.async {
                NSAccessibility.post(element: NSApp as Any, notification: .announcementRequested,
                                     userInfo: [.announcement: text, .priority: prio.rawValue])
            }
        }
        Out.ok(id: id, ["voiceover": vo])
    case "key_prompt", "key_status", "key_delete", "key_selftest":
        // Your own API keys (Llm.swift). No command ever returns a key.
        func hostOf(_ a: [String: Any]) -> String? { (a["base_url"] as? String).flatMap { try? Llm.endpoint($0).1 } }
        switch cmd {
        case "key_status":
            var out: [String: Any] = [:]
            for it in args["items"] as? [[String: Any]] ?? [] {
                guard let p = it["provider"] as? String, let h = hostOf(it) else { continue }
                out[p] = Keys.has(p, h)
            }
            Out.ok(id: id, ["has": out, "store": Keys.standIn ? "memory" : "keychain"])
        case "key_selftest":
            // Can this helper write to and read from the Keychain? A throwaway entry, never a real key.
            // {mode: "write"} leaves it there and {mode: "read"} reads it back without letting macOS
            // ask anything, to find out whether a later build of the helper can still read it.
            let mode = args["mode"] as? String ?? "all"
            if mode == "write" { Out.ok(id: id, ["write": Keys.set("selftest", "antdrive.invalid", "selftest-value")]); return }
            if mode == "read" {
                let r = Keys.read("selftest", "antdrive.invalid", quiet: true)
                Out.ok(id: id, ["read": r.key == "selftest-value", "status": Int(r.status)]); return
            }
            if mode == "delete" { Out.ok(id: id, ["delete": Keys.delete("selftest", "antdrive.invalid")]); return }
            let v = "selftest-\(Int(Date().timeIntervalSince1970))"
            let wrote = Keys.set("selftest", "antdrive.invalid", v)
            let read = Keys.get("selftest", "antdrive.invalid") == v
            Out.ok(id: id, ["write": wrote, "read": read, "delete": Keys.delete("selftest", "antdrive.invalid"), "gone": !Keys.has("selftest", "antdrive.invalid")])
        default:
            guard let p = args["provider"] as? String, !p.isEmpty, p.count <= 40, let h = hostOf(args) else {
                Out.error(id: id, code: "bad_request", message: "\(cmd) needs provider and a valid base_url"); return
            }
            if cmd == "key_delete" { Out.ok(id: id, ["deleted": Keys.delete(p, h)]); return }
            // The box is modal on the main thread; this command queue waits for it.
            let r = Keys.prompt(provider: p, name: args["name"] as? String ?? p, host: h)
            Out.ok(id: id, ["result": r, "saved": r == "saved", "host": h])
        }
    case "safety_selftest":
        // The input-safety rules on their own, for tests: nothing is typed, opened or looked at.
        //   {labels: [..]} -> password_like: [Bool]  (a field label Tact won't type into)
        //   {bundle_ids: [..]} -> hidden: [Bool]     (Privacy.alwaysHidden)
        //   {text, bundle_id?} -> plan: [{text} | {key}]  (how typing splits at line breaks)
        //   {secure_input_pids: [pid]} -> secure_input: {on, blocks}  (would Secure Input stop typing to these?)
        var out: [String: Any] = [:]
        if let ps = args["secure_input_pids"] as? [NSNumber] {
            out["secure_input"] = ["on": IsSecureEventInputEnabled(), "blocks": AX.secureInputBlocks(ps.map { $0.int32Value })]
        }
        //   {prompt_windows: [[bundle_id, owner_name, width, height, alpha]]} -> system_prompt: [Bool]
        //     (would a window like this count as a macOS password or permission prompt?)
        //   {system_prompt_now: true} -> system_prompt_now: Bool  (is one on screen now?)
        //   {pill_events: [[user_data, source_pid]]} -> tact_event: [Bool]  (source_pid -1 = this helper)
        if let w = args["prompt_windows"] as? [[Any]] {
            out["system_prompt"] = w.map { r -> Bool in
                SystemPrompts.isPrompt(bundleID: r.first as? String, name: r.count > 1 ? r[1] as? String : nil,
                                       width: r.count > 2 ? (r[2] as? NSNumber)?.doubleValue ?? 0 : 0,
                                       height: r.count > 3 ? (r[3] as? NSNumber)?.doubleValue ?? 0 : 0,
                                       alpha: r.count > 4 ? (r[4] as? NSNumber)?.doubleValue ?? 1 : 1)
            }
        }
        if args["system_prompt_now"] as? Bool == true { out["system_prompt_now"] = SystemPrompts.isShowing() }
        if let ev = args["pill_events"] as? [[NSNumber]] {
            out["tact_event"] = ev.map { e -> Bool in
                let pid = e.count > 1 ? e[1].int64Value : 0
                return Pill.isTactEvent(userData: e.first?.int64Value ?? 0, sourcePid: pid == -1 ? Int64(getpid()) : pid)
            }
            // And through a real NSEvent made from a CGEvent, as the button receives it.
            func nsClick(tagged: Bool) -> Bool {
                let src = CGEventSource(stateID: .hidSystemState)
                guard let cg = CGEvent(mouseEventSource: src, mouseType: .leftMouseDown, mouseCursorPosition: .zero, mouseButton: .left) else { return false }
                if tagged { cg.setIntegerValueField(.eventSourceUserData, value: adMagic) }
                return Pill.isTactEvent(NSEvent(cgEvent: cg))
            }
            out["tact_nsevent"] = ["tagged": nsClick(tagged: true), "untagged_here": nsClick(tagged: false)]
        }
        if let l = args["labels"] as? [String] { out["password_like"] = l.map(AX.looksLikePassword) }
        if let b = args["bundle_ids"] as? [String] { out["hidden"] = b.map { Privacy.isAlwaysHidden($0) } }
        // {app_names: [..]} -> hidden_names: [Bool]  (would open_app refuse this name? nothing is opened)
        if let n = args["app_names"] as? [String] { out["hidden_names"] = n.map { Privacy.hiddenApp(named: $0) } }
        if let t = args["text"] as? String {
            out["plan"] = Hands.typePlan(t, newline: Hands.newlineKey(args["bundle_id"] as? String)).map { step -> [String: String] in
                switch step { case .text(let s): ["text": s]; case .key(let k): ["key": k] }
            }
        }
        Out.ok(id: id, out)
    case "keys_selftest":
        // Shortcuts and typing on their own, for tests: nothing is pressed or typed.
        //   {keys: [..], layout?: "com.apple.keylayout.French"} -> codes: [Int | null], flags, order
        //     (the key each shortcut presses on that installed layout, never selected; default: the user's)
        //   {text, units?} -> chunks: [String]  (how typing splits into key events)
        //   {} -> holding: {buttons, keys}  (what Tact holds down right now), layout: the user's layout id
        var out: [String: Any] = ["holding": Hands.holding, "layout": KeyLayout.layoutID]
        if let keys = args["keys"] as? [String] {
            var tables: KeyLayout.Tables?
            if let lid = args["layout"] as? String {
                let read = { tables = KeyLayout.tables(forID: lid) }
                if Thread.isMainThread { read() } else { DispatchQueue.main.sync(execute: read) }
                if tables == nil { Out.error(id: id, code: "no_layout", message: "no installed layout \(lid)"); return }
            }
            out["codes"] = keys.map { k -> Any in
                guard let c = try? Hands.parseCombo(k, layout: tables) else { return NSNull() }
                return ["code": Int(c.code), "flags": Int(c.flags.rawValue), "order": c.order.map { Int($0.rawValue) }]
            }
        }
        if let t = args["text"] as? String { out["chunks"] = Hands.chunks(t, units: (args["units"] as? NSNumber)?.intValue ?? Hands.chunkUnits) }
        Out.ok(id: id, out)
    case "key_check":
        // {provider, base_url} -> {ok, why?, models?}: asks the provider whether it takes the saved key.
        let p = args["provider"] as? String ?? "", b = args["base_url"] as? String ?? ""
        Task { Out.ok(id: id, await Llm.check(provider: p, base: b, kind: args["kind"] as? String ?? "")) }
    case "llm":
        Llm.start(id: id, args)
    case "llm_cancel":
        Llm.cancel(args["rid"] as? String ?? "")
        Out.ok(id: id, [:])
    case "session_state":
        // Is anybody able to see and use this Mac right now? Scheduled tasks don't start otherwise.
        let d = CGSessionCopyCurrentDictionary() as? [String: Any]
        Out.ok(id: id, ["locked": (d?["CGSSessionScreenIsLocked"] as? Bool) ?? false,
                        "on_console": (d?[kCGSessionOnConsoleKey as String] as? Bool) ?? true,
                        "display_asleep": CGDisplayIsAsleep(CGMainDisplayID()) != 0])
    case "a11y_state":
        // What the Mac's own accessibility settings say, so the app can follow them.
        let ws = NSWorkspace.shared
        Out.ok(id: id, ["voiceover": ws.isVoiceOverEnabled, "reduce_motion": ws.accessibilityDisplayShouldReduceMotion,
                        "increase_contrast": ws.accessibilityDisplayShouldIncreaseContrast,
                        "reduce_transparency": ws.accessibilityDisplayShouldReduceTransparency,
                        "switch_control": ws.isSwitchControlEnabled])
    case "stt_locales":
        // Languages on-device voice input can use (SpeechTranscriber), BCP-47 ids.
        guard #available(macOS 26, *) else { Out.ok(id: id, ["locales": []]); return }
        Task {
            let all = await SpeechTranscriber.supportedLocales.map { $0.identifier(.bcp47) }.sorted()
            let installed = await SpeechTranscriber.installedLocales.map { $0.identifier(.bcp47) }
            Out.ok(id: id, ["locales": all, "installed": installed])
        }
    case "settings":
        if let v = args["overlay_color"] as? String, let c = DrawStyle.parse(hex: v) { DrawStyle.color = c }
        if let v = (args["overlay_text_size"] as? NSNumber)?.doubleValue { DrawStyle.textSize = CGFloat(min(max(v, 11), 40)) }
        if let v = args["high_contrast"] as? Bool { DrawStyle.highContrast = v }
        if let v = args["reduce_motion"] as? Bool { DrawStyle.overrideReduceMotion = v }
        var pillChanged = false
        // Sizes: factors of the normal size (1 = normal). "pill_large" is the older on/off form.
        let factor = { (k: String, r: ClosedRange<CGFloat>) -> CGFloat? in (args[k] as? NSNumber).map { min(max(CGFloat($0.doubleValue), r.lowerBound), r.upperBound) } }
        if let v = args["pill_large"] as? Bool, args["pill_scale"] == nil, args["text_scale"] == nil { Pill.scale = v ? 1.35 : 1; Pill.textScale = v ? 1.25 : 1; pillChanged = true }
        if let v = factor("pill_scale", Pill.scaleRange) { Pill.scale = v; pillChanged = true }
        if let v = factor("text_scale", Pill.scaleRange) { Pill.textScale = v; pillChanged = true }
        if let v = factor("orb_scale", Pill.orbRange) { Pill.orbScale = v; pillChanged = true }
        if let v = args["high_contrast"] as? Bool { Pill.highContrast = v; pillChanged = true }
        if let v = (args["pill_dwell_ms"] as? NSNumber)?.intValue { Pill.dwellMs = v <= 0 ? 0 : min(max(v, 500), 5000) }
        // pill_snap: a dragged button always goes to the nearer side of the screen (off: it stays where it is let go).
        if let v = args["pill_snap"] as? Bool { Pill.snapEdges = v }
        if pillChanged { Pill.shared.refresh() }
        // cursor_speed: ms per 1000 pt the cursor takes to glide to a target (0 = jump).
        if let v = (args["cursor_speed"] as? NSNumber)?.intValue { Hands.cursorSpeed = v }
        // click_effects: a short orange ripple wherever the helper clicks.
        if let v = args["click_effects"] as? Bool { Highlight.clickEffects = v }
        // keep_pointer: a click at a spot puts the user's pointer back and shows Tact's own (Hands.keepPointer).
        if let v = args["keep_pointer"] as? Bool { Hands.keepPointer = v }
        // type_chunks: typing sends up to 20 characters per key event (false: one at a time, as before).
        if let v = args["type_chunks"] as? Bool { Hands.typeChunks = v }
        var out: [String: Any] = ["cursor_speed": Hands.cursorSpeed, "click_effects": Highlight.clickEffects,
                                  "keep_pointer": Hands.keepPointer, "type_chunks": Hands.typeChunks,
                                  "reduce_motion": DrawStyle.reduceMotion, "high_contrast": DrawStyle.highContrast, "pill": Pill.metrics, "pill_snap": Pill.snapEdges]
        if (args["frames"] as? Bool) == true { out["frames"] = Pill.shared.frames() }
        if let p = args["pill_snapshot"] as? String, p.hasPrefix("/"), p.hasSuffix(".png") { out["pill_snapshot"] = Pill.shared.snapshot(to: p) }
        if (args["pill_motion"] as? Bool) == true { out["pill_motion"] = Pill.shared.motion() }
        // Tact's own cursor, for tests: {cursor: true | "reset"} where it is and how its frames went; a PNG of it.
        if let c = args["cursor"], (c as? Bool) == true || (c as? String) == "reset" { out["cursor"] = LiquidCursor.status(reset: (c as? String) == "reset") }
        if let fx = args["cursor_fx"] as? [String: Any] { LiquidCursor.demo(fx) }
        // (tests: the person's own mouse, as the takeover guard sees it, without touching the mouse)
        if (args["pointer_person"] as? Bool) == true { RealPointer.person(.leftMouseDown, at: .zero) }
        // (tests, pointer dry run only: the main thread stops answering for a while, as in a hang)
        if RealPointer.dry, let ms = (args["pointer_hang_ms"] as? NSNumber)?.doubleValue, ms > 0, ms <= 10_000 {
            DispatchQueue.main.async { Thread.sleep(forTimeInterval: ms / 1000) }
        } // (an action's animation alone, for tests)
        if let p = args["cursor_snapshot"] as? String, p.hasPrefix("/"), p.hasSuffix(".png") { out["cursor_snapshot"] = LiquidCursor.snapshot(to: p, around: Stroke.screenPoint(args["cursor_snapshot_at"])) }
        Out.ok(id: id, out)
    case "record":
        // Show me once (Recorder.swift): {on}. Steps arrive as "demo_step" events.
        guard CGPreflightListenEventAccess() else {
            Out.error(id: id, code: "no_input_monitoring", message: "watching what you do needs Input Monitoring for Tact Helper"); return
        }
        if (args["on"] as? Bool) == true { Recorder.start() } else { Recorder.stop() }
        Out.ok(id: id, ["recording": Recorder.on])
    case "menus":
        // The app's menu bar as paths (Menus.swift), for the planner; never opens a menu.
        // Off the command loop: a big menu bar takes up to a second, and observe must not wait for it.
        let pid = (args["target_pid"] as? NSNumber).map { pid_t($0.int32Value) }, known = args["known_version"] as? String
        DispatchQueue.global(qos: .utility).async {
            do { Out.ok(id: id, try Menus.read(pid: pid, knownVersion: known)) }
            catch { Out.error(id: id, code: "menus_failed", message: "\(error)") }
        }
    case "apps_index":
        // Installed apps from their Info.plists (AppIndex.swift); never launches one. Off the command loop.
        let force = args["force"] as? Bool ?? false
        DispatchQueue.global(qos: .utility).async { Out.ok(id: id, AppIndex.list(force: force)) }
    case "apps_running":
        // Regular apps running now (not Tact, Claude, always-hidden or private-mode apps), for learning menus while idle.
        Out.ok(id: id, AppIndex.running())
    case "release_target":
        // Out-of-sight work is over: the covered app is told it is inactive again (which it always was).
        actQueue.async { Hands.releaseBelief(); Out.ok(id: id, [:]) }
    case "guard":
        state.guardArmed = (args["armed"] as? Bool) ?? false
        // Disarmed: the task is over or waits for the user (an ask). Nothing of Tact's stays held
        // while their hands are on the Mac.
        if !state.guardArmed { actQueue.async { Hands.releaseHeld("guard off") } }
        Out.ok(id: id, ["armed": state.guardArmed])
    case "abort":
        state.abort = true
        actQueue.async { Hands.releaseHeld("stopped") } // after the running batch, if any, has stopped
        Out.ok(id: id, [:])
    case "watch":
        // Live change detection (Capture.swift): emits screen_changed / screen_settled.
        let on = (args["on"] as? Bool) ?? true
        do {
            if on { try Capture.shared.start(maxSide: (args["max_side"] as? NSNumber)?.intValue ?? 1280) }
            Capture.shared.emitEvents = on
            if let f = args["film"] as? Bool { Capture.shared.filmOn = f && on } // live view's filmstrip
            else if !on { Capture.shared.filmOn = false }
            Out.ok(id: id, ["watching": on])
        } catch { Out.error(id: id, code: "capture_failed", message: "\(error)") }
    case "stt_start":
        guard #available(macOS 26, *) else {
            Out.error(id: id, code: "speech_unavailable", message: "voice input needs macOS 26 (SpeechAnalyzer)")
            return
        }
        let locale = args["locale"] as? String
        let continuous = (args["continuous"] as? Bool) ?? false
        let aec = (args["aec"] as? Bool) ?? true
        let endpointMs = (args["endpoint_ms"] as? NSNumber)?.intValue
        Task {
            do { Out.ok(id: id, try await Listener.shared.start(localeID: locale, continuous: continuous, aec: aec, endpointMs: endpointMs, vocabulary: Array((args["vocabulary"] as? [String] ?? []).prefix(40)),
                                                                testAudio: Listener.TestAudio.from(args))) }
            catch let e as SttError { Out.error(id: id, code: e.code, message: e.description) }
            catch { Out.error(id: id, code: "speech_unavailable", message: "\(error)") }
        }
    case "stt_config":
        guard #available(macOS 26, *) else { Out.ok(id: id, [:]); return }
        Out.ok(id: id, Listener.shared.configure(endpointMs: (args["endpoint_ms"] as? NSNumber)?.intValue, flush: args["flush"] as? String,
                                                 flushAfterMs: (args["flush_after_ms"] as? NSNumber)?.intValue, simulate: args["simulate"] as? String))
    case "stt_mute":
        guard #available(macOS 26, *) else { Out.ok(id: id, ["muted": false]); return }
        let on = (args["on"] as? Bool) ?? true
        Listener.shared.setMuted(on)
        Out.ok(id: id, ["muted": on])
    case "stt_stop":
        guard #available(macOS 26, *) else { Out.ok(id: id, ["text": ""]); return }
        Task { Out.ok(id: id, await Listener.shared.stop()) }
    case "speak":
        // {text, voice?: name or id, rate?: 0.5 normal, volume?} -> ok at once; speak_start / speak_done follow.
        guard let text = args["text"] as? String, !text.isEmpty else {
            Out.error(id: id, code: "bad_request", message: "speak needs text")
            return
        }
        Out.ok(id: id, Voice.shared.speak(text, voice: args["voice"] as? String,
                                          rate: (args["rate"] as? NSNumber)?.floatValue,
                                          volume: (args["volume"] as? NSNumber)?.floatValue))
    case "speak_stop":
        Out.ok(id: id, ["was_speaking": Voice.shared.stop(atWord: (args["at"] as? String) == "word")])
    case "voices":
        // Installed voices for a language, best first; {warm: name} also preloads that voice.
        let list = Voice.voices(language: args["language"] as? String ?? "en").map(Voice.describe)
        if let w = args["warm"] as? String { Voice.shared.warmUp(voice: w.isEmpty ? nil : w) }
        Out.ok(id: id, ["voices": list])
    case "shutdown":
        RealPointer.show()
        state.abort = true
        for _ in 0..<50 where state.actRunning { usleep(10_000) }
        releaseHeldBeforeExit()
        Hands.releaseBelief()
        Capture.shared.stop()
        ChromeLink.shared.disconnect()
        Out.ok(id: id, [:])
        state.shuttingDown = true
        exit(0)
    default:
        Out.error(id: id, code: "bad_request", message: "unknown cmd \(cmd)")
    }
}

/// Before the helper goes away: let go of any button or key Tact still holds, on the action queue
/// once the batch there has stopped, or straight away if it doesn't within 1.5 s.
func releaseHeldBeforeExit() {
    let done = DispatchSemaphore(value: 0)
    actQueue.async { Hands.releaseHeld("helper exit"); done.signal() }
    if done.wait(timeout: .now() + 1.5) == .timedOut { Hands.releaseHeld("helper exit") }
}
