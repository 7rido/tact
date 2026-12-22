// Tact.app: Tact as an app of its own. It shows the same page the Claude desktop app shows (bundled
// in Resources), and supplies what that app supplied: a window, files, starting programs (the helper
// among them), menus, the menu bar item, global shortcuts and notifications. The model is reached
// through the helper with the person's own key, so nothing here talks to a model.
//
//   Tact.app/Contents/MacOS/tact                         this program
//   Tact.app/Contents/Resources/index.html               the page (app/index.html, unchanged)
//   Tact.app/Contents/Helpers/Tact Helper.app            the helper, with its own identity for macOS permissions
//
// For tests: TACT_HOME (a stand-in home folder for the page's files), TACT_PAGE (another page file),
// TACT_TASK (a task to run at start), TACT_HIDDEN=1 (don't show the window).

import AppKit
import Carbon.HIToolbox
import UserNotifications
import WebKit

let env = ProcessInfo.processInfo.environment
let homeDir: String = (env["TACT_HOME"] ?? NSHomeDirectory()).replacingOccurrences(of: "/+$", with: "", options: .regularExpression)

// A second install (build-app.sh with TACT_PROFILE, e.g. "Tact Claude") keeps its own things: the page
// still says ~/.antdrive and ~/Library/Logs/Antdrive, and those paths are moved here to the folders named
// in Info.plist, so the page stays the same file everywhere. The helper is told the same (TACT_DATA_DIR),
// and keeps its keys under its own Keychain service. A plain Tact.app has none of these keys.
let info = Bundle.main.infoDictionary ?? [:]
func folderName(_ key: String) -> String? {
    guard let v = info[key] as? String, !v.isEmpty, !v.contains("/"), v != ".", v != ".." else { return nil }
    return v
}
let dataFolder = folderName("TactDataFolder"), logsFolder = folderName("TactLogsFolder")
let keysService = (info["TactKeysService"] as? String).flatMap { $0.hasPrefix("dev.antdrive.keys.") ? $0 : nil }
func movedPath(_ p: String) -> String {
    func move(_ from: String, _ to: String?) -> String? {
        guard let to else { return nil }
        let a = homeDir + "/" + from, b = homeDir + "/" + to
        return p == a ? b : p.hasPrefix(a + "/") ? b + p.dropFirst(a.count) : nil
    }
    return move(".antdrive", dataFolder) ?? move("Library/Logs/Antdrive", logsFolder.map { "Library/Logs/" + $0 }) ?? p
}

struct ShellError: Error { let message: String; init(_ m: String) { message = m } }

final class Shell: NSObject, NSApplicationDelegate, NSWindowDelegate, WKScriptMessageHandlerWithReply, WKNavigationDelegate, WKUIDelegate {
    var window: NSWindow!
    var web: WKWebView!
    var pageURL: URL!
    var processes: [String: Process] = [:]
    var inputs: [String: FileHandle] = [:]
    var hotKeys: [String: (ref: EventHotKeyRef, id: UInt32)] = [:]
    var hotKeyCallbacks: [UInt32: Int] = [:]
    var nextHotKey: UInt32 = 1
    var statusItem: NSStatusItem?
    var statusClick: Int?
    var options: [String: Any] = [:]
    var activity: NSObjectProtocol?
    var quitting = false

    // MARK: start

    func applicationDidFinishLaunching(_ note: Notification) {
        // The page's timers must keep their pace while the window is hidden or covered: the agent's
        // loop lives in them. (Measured: a hidden web view otherwise ticks once a second.)
        activity = ProcessInfo.processInfo.beginActivity(options: [.userInitiatedAllowingIdleSystemSleep], reason: "Tact works while its window is hidden")
        let cfg = WKWebViewConfiguration()
        cfg.preferences.inactiveSchedulingPolicy = .none
        cfg.preferences.setValue(false, forKey: "hiddenPageDOMTimerThrottlingEnabled")
        cfg.preferences.setValue(false, forKey: "pageVisibilityBasedProcessSuppressionEnabled")
        cfg.userContentController.addScriptMessageHandler(self, contentWorld: .page, name: "tact")
        cfg.userContentController.addUserScript(WKUserScript(source: shimSource, injectionTime: .atDocumentStart, forMainFrameOnly: true))

        window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 460, height: 560), styleMask: [.titled, .closable, .miniaturizable, .resizable], backing: .buffered, defer: false)
        window.title = "Tact"
        window.isReleasedWhenClosed = false
        window.delegate = self
        window.minSize = NSSize(width: 360, height: 300)
        if !window.setFrameUsingName("TactPanel") { place(anchor: "bottom_right", margin: 16, width: 460, height: 560) }
        window.setFrameAutosaveName("TactPanel")
        web = WKWebView(frame: window.contentView!.bounds, configuration: cfg)
        web.autoresizingMask = [.width, .height]
        web.navigationDelegate = self
        web.uiDelegate = self
        if #available(macOS 13.3, *) { web.isInspectable = env["TACT_INSPECT"] == "1" }
        window.contentView!.addSubview(web)
        buildMenu()

        if let p = env["TACT_PAGE"] { pageURL = URL(fileURLWithPath: p) }
        else { pageURL = Bundle.main.url(forResource: "index", withExtension: "html") }
        guard let pageURL, FileManager.default.fileExists(atPath: pageURL.path) else {
            let a = NSAlert(); a.messageText = "Tact is incomplete"; a.informativeText = "Its page is missing from the app. Get a fresh copy of Tact."; a.runModal()
            NSApp.terminate(nil); return
        }
        web.loadFileURL(pageURL, allowingReadAccessTo: pageURL.deletingLastPathComponent())
        if env["TACT_HIDDEN"] != "1" { window.makeKeyAndOrderFront(nil); NSApp.activate(ignoringOtherApps: true) }
        installHotKeyHandler()
        // For a test: a picture of this window's own page, taken by the web view itself (no screen capture).
        if let shot = env["TACT_SNAPSHOT"] {
            DispatchQueue.main.asyncAfter(deadline: .now() + (Double(env["TACT_SNAPSHOT_AFTER"] ?? "") ?? 6)) { [self] in
                // (tests and pictures for the setup page: a script to stage the page first, from the environment only)
                if let js = env["TACT_SNAPSHOT_SCRIPT"] { web.evaluateJavaScript(js, completionHandler: nil) }
                usleep(300_000)
                web.takeSnapshot(with: nil) { image, _ in
                    if let tiff = image?.tiffRepresentation, let rep = NSBitmapImageRep(data: tiff), let png = rep.representation(using: .png, properties: [:]) { try? png.write(to: URL(fileURLWithPath: shot)) }
                }
            }
        }
    }

    func buildMenu() {
        let main = NSMenu()
        let appItem = NSMenuItem(); main.addItem(appItem)
        let appMenu = NSMenu()
        appMenu.addItem(withTitle: "About Tact", action: #selector(NSApplication.orderFrontStandardAboutPanel(_:)), keyEquivalent: "")
        appMenu.addItem(.separator())
        appMenu.addItem(withTitle: "Hide Tact", action: #selector(NSApplication.hide(_:)), keyEquivalent: "h")
        appMenu.addItem(withTitle: "Quit Tact", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        appItem.submenu = appMenu
        // Edit, so that copy, paste and select-all work in the page's fields.
        let editItem = NSMenuItem(); main.addItem(editItem)
        let edit = NSMenu(title: "Edit")
        edit.addItem(withTitle: "Undo", action: Selector(("undo:")), keyEquivalent: "z")
        edit.addItem(withTitle: "Redo", action: Selector(("redo:")), keyEquivalent: "Z")
        edit.addItem(.separator())
        edit.addItem(withTitle: "Cut", action: #selector(NSText.cut(_:)), keyEquivalent: "x")
        edit.addItem(withTitle: "Copy", action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        edit.addItem(withTitle: "Paste", action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        edit.addItem(withTitle: "Select All", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
        editItem.submenu = edit
        let winItem = NSMenuItem(); main.addItem(winItem)
        let win = NSMenu(title: "Window")
        win.addItem(withTitle: "Show Tact", action: #selector(showWindow), keyEquivalent: "0")
        win.addItem(withTitle: "Close", action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w")
        winItem.submenu = win
        NSApp.mainMenu = main
    }
    @objc func showWindow() { window.makeKeyAndOrderFront(nil); NSApp.activate(ignoringOtherApps: true) }

    // Closing the window hides it: Tact keeps working from its floating button and the menu bar.
    func windowShouldClose(_ sender: NSWindow) -> Bool { window.orderOut(nil); return false }
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool { showWindow(); return true }
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }
    func applicationWillTerminate(_ note: Notification) { quitting = true; endProcesses() }
    // The page closes its window to quit (its Quit menu item does this after telling the helper).
    func webViewDidClose(_ webView: WKWebView) { NSApp.terminate(nil) }

    // MARK: the page stays the page

    func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction, decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
        guard let url = action.request.url else { decisionHandler(.cancel); return }
        if url.isFileURL, url.path == pageURL.path { decisionHandler(.allow); return }
        if url.scheme == "about" { decisionHandler(.allow); return }
        // A link to the web goes to the person's browser; nothing else is ever loaded in this window.
        if ["http", "https"].contains(url.scheme?.lowercased() ?? ""), action.navigationType == .linkActivated { NSWorkspace.shared.open(url) }
        decisionHandler(.cancel)
    }
    func webView(_ webView: WKWebView, createWebViewWith configuration: WKWebViewConfiguration, for action: WKNavigationAction, windowFeatures: WKWindowFeatures) -> WKWebView? {
        if let url = action.request.url, ["http", "https"].contains(url.scheme?.lowercased() ?? "") { NSWorkspace.shared.open(url) }
        return nil
    }
    // A reload (or a crash of the page's process) must not leave old helpers running.
    func webView(_ webView: WKWebView, didCommit navigation: WKNavigation!) { endProcesses(); unregisterHotKeys(nil) }
    func webViewWebContentProcessDidTerminate(_ webView: WKWebView) { endProcesses(); webView.reload() }

    // MARK: calls from the page

    func userContentController(_ c: WKUserContentController, didReceive message: WKScriptMessage, replyHandler: @escaping (Any?, String?) -> Void) {
        guard message.frameInfo.isMainFrame, let body = message.body as? [String: Any], let op = body["op"] as? String else { replyHandler(nil, "EINVAL: bad call"); return }
        let a = body["a"] as? [String: Any] ?? [:]
        do { replyHandler(try handle(op, a) ?? NSNull(), nil) }
        catch let e as ShellError { replyHandler(nil, e.message) }
        catch { replyHandler(nil, Self.code(for: error) + ": " + error.localizedDescription) }
    }
    static func code(for error: Error) -> String {
        let e = error as NSError
        if e.domain == NSCocoaErrorDomain { switch e.code { case 4, 260: return "ENOENT"; case 257, 513: return "EACCES"; case 516: return "EEXIST"; default: break } }
        if e.domain == NSPOSIXErrorDomain, let c = POSIXErrorCode(rawValue: Int32(e.code)) { return c == .ENOENT ? "ENOENT" : c == .EACCES ? "EACCES" : "EIO" }
        return "EIO"
    }
    /// Paths may start with ~/ ; a relative path starts at the home folder (as in the Claude app).
    func path(_ any: Any?) throws -> String {
        guard var p = any as? String, !p.isEmpty else { throw ShellError("EINVAL: a path is needed") }
        if p == "~" { p = homeDir } else if p.hasPrefix("~/") { p = homeDir + p.dropFirst(1) } else if !p.hasPrefix("/") { p = homeDir + "/" + p }
        return movedPath(p)
    }

    func handle(_ op: String, _ a: [String: Any]) throws -> Any? {
        let fm = FileManager.default
        switch op {
        case "os.homedir": return homeDir
        case "test.task": return env["TACT_TASK"] ?? NSNull()
        case "fs.readFile":
            let p = try path(a["path"])
            guard let d = fm.contents(atPath: p) else { throw ShellError("ENOENT: no such file, \(p)") }
            if (a["enc"] as? String) == "utf8" { return String(decoding: d, as: UTF8.self) }
            return d.base64EncodedString()
        case "fs.writeFile":
            let p = try path(a["path"])
            guard let s = a["data"] as? String else { throw ShellError("EINVAL: data is needed") }
            guard let d = (a["enc"] as? String) == "base64" ? Data(base64Encoded: s) : s.data(using: .utf8) else { throw ShellError("EINVAL: bad data") }
            if (a["append"] as? Bool) == true, fm.fileExists(atPath: p) {
                let h = try FileHandle(forWritingTo: URL(fileURLWithPath: p)); defer { try? h.close() }
                try h.seekToEnd(); try h.write(contentsOf: d)
            } else {
                guard fm.fileExists(atPath: (p as NSString).deletingLastPathComponent) else { throw ShellError("ENOENT: no such folder for \(p)") }
                try d.write(to: URL(fileURLWithPath: p), options: .atomic)
            }
            return nil
        case "fs.mkdir":
            try fm.createDirectory(atPath: try path(a["path"]), withIntermediateDirectories: (a["recursive"] as? Bool) == true)
            return nil
        case "fs.readdir":
            let p = try path(a["path"])
            return try fm.contentsOfDirectory(atPath: p).sorted().map { name -> [String: Any] in
                let attrs = try? fm.attributesOfItem(atPath: p + "/" + name), t = attrs?[.type] as? FileAttributeType
                return ["name": name, "isFile": t == .typeRegular, "isDirectory": t == .typeDirectory, "isSymbolicLink": t == .typeSymbolicLink]
            }
        case "fs.exists": return fm.fileExists(atPath: try path(a["path"]))
        case "proc.spawn": return try spawn(a)
        case "proc.write":
            guard let id = a["id"] as? String, let h = inputs[id] else { throw ShellError("ESRCH: that program has ended") }
            try h.write(contentsOf: Data((a["data"] as? String ?? "").utf8)); return nil
        case "proc.end":
            if let id = a["id"] as? String { try? inputs.removeValue(forKey: id)?.close() }; return nil
        case "proc.kill":
            guard let id = a["id"] as? String, let p = processes[id] else { throw ShellError("ESRCH: that program has ended") }
            if (a["signal"] as? String) == "SIGKILL" { kill(p.processIdentifier, SIGKILL) } else { p.terminate() }; return nil
        case "window.show": showWindow(); return nil
        case "window.hide": window.orderOut(nil); return nil
        case "window.getBounds": return bounds()
        case "window.setBounds":
            var b = bounds()
            for k in ["x", "y", "width", "height"] { if let v = (a[k] as? NSNumber)?.doubleValue { b[k] = v } }
            setBounds(b); return nil
        case "window.place":
            let w = (a["width"] as? NSNumber)?.doubleValue ?? Double(window.frame.width), h = (a["height"] as? NSNumber)?.doubleValue ?? Double(window.frame.height)
            if let anchor = a["anchor"] as? String { place(anchor: anchor, margin: (a["margin"] as? NSNumber)?.doubleValue ?? 0, width: w, height: h) }
            else { var b = bounds(); b["width"] = w; b["height"] = h; setBounds(b) }
            return ["width": Double(window.frame.width), "height": Double(window.frame.height)]
        case "window.setOptions": options = a; return nil
        case "window.getOptions": return options
        case "window.setIgnoreMouseEvents": window.ignoresMouseEvents = (a["ignore"] as? Bool) == true; return nil
        case "window.setVisibleOnAllWorkspaces":
            if (a["visible"] as? Bool) == true { window.collectionBehavior.insert(.canJoinAllSpaces) } else { window.collectionBehavior.remove(.canJoinAllSpaces) }
            return nil
        case "menu.popup":
            let menu = buildMenu(from: a["items"] as? [[String: Any]] ?? [])
            menu.popUp(positioning: nil, at: NSEvent.mouseLocation, in: nil); return nil
        case "dock.setIcon":
            guard let s = a["png"] as? String, let comma = s.firstIndex(of: ","), let d = Data(base64Encoded: String(s[s.index(after: comma)...])), let img = NSImage(data: d) else { throw ShellError("EINVAL: a PNG data URL is needed") }
            if Bundle.main.url(forResource: "AppIcon", withExtension: "icns") == nil { NSApp.applicationIconImage = img }
            return ["written": true]
        case "shortcut.register":
            guard let acc = a["accelerator"] as? String, let cb = (a["cb"] as? NSNumber)?.intValue else { throw ShellError("EINVAL: an accelerator is needed") }
            return try registerHotKey(acc, callback: cb)
        case "shortcut.unregister": unregisterHotKeys(a["accelerator"] as? String); return nil
        case "notification.show": notify(a["body"] as? String ?? ""); return nil
        case "tray.set": setStatusItem(a); return true
        case "tray.remove": if let s = statusItem { NSStatusBar.system.removeStatusItem(s) }; statusItem = nil; return nil
        default: throw ShellError("ENOSYS: \(op) isn't part of this app")
        }
    }

    // MARK: window

    /// Bounds as the page knows them: top-left origin, points, on the main screen.
    func bounds() -> [String: Any] {
        let f = window.frame, top = NSScreen.screens.first?.frame.maxY ?? f.maxY
        return ["x": Double(f.minX), "y": Double(top - f.maxY), "width": Double(f.width), "height": Double(f.height)]
    }
    func setBounds(_ b: [String: Any]) {
        let top = NSScreen.screens.first?.frame.maxY ?? 0
        let w = (b["width"] as? NSNumber)?.doubleValue ?? 460, h = (b["height"] as? NSNumber)?.doubleValue ?? 560
        let x = (b["x"] as? NSNumber)?.doubleValue ?? 0, y = (b["y"] as? NSNumber)?.doubleValue ?? 0
        window.setFrame(NSRect(x: x, y: Double(top) - y - h, width: w, height: h), display: true)
    }
    func place(anchor: String, margin: Double, width: Double, height: Double) {
        let s = (window.screen ?? NSScreen.main ?? NSScreen.screens[0]).visibleFrame
        let w = min(CGFloat(width), s.width), h = min(CGFloat(height), s.height), m = CGFloat(margin)
        let x: CGFloat = anchor.hasSuffix("left") ? s.minX + m : anchor == "center" ? s.midX - w / 2 : s.maxX - w - m
        let y: CGFloat = anchor.hasPrefix("top") ? s.maxY - h - m : anchor == "center" ? s.midY - h / 2 : s.minY + m
        window.setFrame(NSRect(x: x, y: y, width: w, height: h), display: true)
    }

    // MARK: programs

    /// The page starts the helper through ~/.antdrive/bin/antdrive-helper (a link when Tact runs in the
    /// Claude app). Here the helper rides inside this app, so that path means the bundled one.
    func resolveCommand(_ command: String) -> String {
        if command.hasSuffix("/.antdrive/bin/antdrive-helper") {
            if let p = env["TACT_HELPER"] { return p }
            let bundled = Bundle.main.bundlePath + "/Contents/Helpers/Tact Helper.app/Contents/MacOS/antdrive-helper"
            if FileManager.default.isExecutableFile(atPath: bundled) { return bundled }
        }
        return command
    }
    func spawn(_ a: [String: Any]) throws -> Any {
        guard let id = a["id"] as? String, let command = a["command"] as? String else { throw ShellError("EINVAL: a command is needed") }
        guard processes.count < 32 else { throw ShellError("EAGAIN: too many programs are running") }
        let exe = resolveCommand(command)
        guard FileManager.default.isExecutableFile(atPath: exe) else {
            // What a shell would report: the page reads exit code 127 as "the helper is missing".
            DispatchQueue.main.async { [self] in emit(id, "exit", 127, NSNull()) }
            return ["pid": NSNull()]
        }
        let p = Process()
        p.executableURL = URL(fileURLWithPath: exe)
        p.arguments = a["args"] as? [String] ?? []
        var e = env
        for k in ["TACT_HOME", "TACT_PAGE", "TACT_TASK", "TACT_HIDDEN", "TACT_HELPER", "TACT_INSPECT"] { e.removeValue(forKey: k) }
        // A test copy keeps its own things: the helper's root folder follows the stand-in home.
        if env["TACT_HOME"] != nil { e["ANTDRIVE_ROOT"] = movedPath(homeDir + "/.antdrive") }
        else if let d = dataFolder { e["TACT_DATA_DIR"] = homeDir + "/" + d }
        if let k = keysService { e["TACT_KEYS_SERVICE"] = k }
        for (k, v) in a["env"] as? [String: String] ?? [:] { e[k] = v }
        p.environment = e
        if let cwd = a["cwd"] as? String { p.currentDirectoryURL = URL(fileURLWithPath: (try? path(cwd)) ?? homeDir) }
        let stdin = Pipe(), stdout = Pipe(), stderr = Pipe()
        p.standardInput = stdin; p.standardOutput = stdout; p.standardError = stderr
        // Output goes to the page in whole lines where it has lines (the helper speaks JSON lines), as
        // arguments of a call and never as script text: it carries what is on screen and in files.
        func pump(_ pipe: Pipe, _ kind: String) {
            var pending = Data()
            pipe.fileHandleForReading.readabilityHandler = { [weak self] h in
                let d = h.availableData
                if d.isEmpty {
                    h.readabilityHandler = nil
                    if !pending.isEmpty { let rest = String(decoding: pending, as: UTF8.self); pending = Data(); DispatchQueue.main.async { self?.emit(id, kind, rest, NSNull()) } }
                    return
                }
                pending.append(d)
                guard let nl = pending.lastIndex(of: 0x0A) else { if pending.count > 1 << 20 { let s = String(decoding: pending, as: UTF8.self); pending = Data(); DispatchQueue.main.async { self?.emit(id, kind, s, NSNull()) } }; return }
                let whole = String(decoding: pending[pending.startIndex...nl], as: UTF8.self)
                pending = Data(pending[pending.index(after: nl)...])
                DispatchQueue.main.async { self?.emit(id, kind, whole, NSNull()) }
            }
        }
        pump(stdout, "stdout"); pump(stderr, "stderr")
        p.terminationHandler = { [weak self] proc in
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) {
                guard let self else { return }
                self.processes.removeValue(forKey: id); try? self.inputs.removeValue(forKey: id)?.close()
                if !self.quitting { self.emit(id, "exit", proc.terminationReason == .exit ? Int(proc.terminationStatus) as Any : NSNull(), proc.terminationReason == .exit ? NSNull() : "SIGTERM" as Any) }
            }
        }
        do { try p.run() } catch { throw ShellError("ENOENT: couldn't start \(exe): \(error.localizedDescription)") }
        processes[id] = p; inputs[id] = stdin.fileHandleForWriting
        return ["pid": Int(p.processIdentifier)]
    }
    func endProcesses() {
        for (_, h) in inputs { try? h.close() }   // the helper leaves when its input closes
        inputs.removeAll()
        let old = processes; processes.removeAll()
        for (_, p) in old where p.isRunning { p.terminate() }
    }
    func emit(_ id: String, _ kind: String, _ a: Any, _ b: Any) {
        web.callAsyncJavaScript("window.__tact.emit(id, kind, a, b)", arguments: ["id": id, "kind": kind, "a": a, "b": b], in: nil, in: .page, completionHandler: nil)
    }
    func fire(_ callback: Int, item: [String: Any] = [:]) {
        web.callAsyncJavaScript("window.__tact.fire(n, item)", arguments: ["n": callback, "item": item], in: nil, in: .page, completionHandler: nil)
    }

    // MARK: menus and the menu bar item

    func buildMenu(from items: [[String: Any]]) -> NSMenu {
        let menu = NSMenu(); menu.autoenablesItems = false
        for it in items {
            if (it["type"] as? String) == "separator" { menu.addItem(.separator()); continue }
            let item = NSMenuItem(title: it["label"] as? String ?? "", action: #selector(menuPicked(_:)), keyEquivalent: "")
            item.target = self
            item.isEnabled = (it["enabled"] as? Bool) != false
            item.state = (it["checked"] as? Bool) == true ? .on : .off
            item.representedObject = it
            if let sub = it["submenu"] as? [[String: Any]] { item.submenu = buildMenu(from: sub); item.action = nil }
            menu.addItem(item)
        }
        return menu
    }
    @objc func menuPicked(_ sender: NSMenuItem) {
        guard let it = sender.representedObject as? [String: Any] else { return }
        var opened = false
        if let href = it["href"] as? String, let u = URL(string: href), ["http", "https"].contains(u.scheme?.lowercased() ?? "") { opened = NSWorkspace.shared.open(u) }
        if let cb = (it["cb"] as? NSNumber)?.intValue { fire(cb, item: ["label": it["label"] as? String ?? "", "checked": (it["checked"] as? Bool) == true, "opened": opened]) }
    }
    func setStatusItem(_ a: [String: Any]) {
        if env["TACT_HIDDEN"] == "1" { return }   // a test copy shows nothing in the menu bar
        let item = statusItem ?? NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        statusItem = item
        item.button?.title = a["title"] as? String ?? "Tact"
        item.button?.toolTip = a["toolTip"] as? String
        statusClick = (a["cb"] as? NSNumber)?.intValue
        if let m = a["menu"] as? [[String: Any]] {
            let menu = buildMenu(from: m)
            menu.addItem(.separator())
            let quit = NSMenuItem(title: "Quit Tact", action: #selector(NSApplication.terminate(_:)), keyEquivalent: ""); quit.target = NSApp
            menu.addItem(quit)
            item.menu = menu
        } else { item.menu = nil; item.button?.target = self; item.button?.action = #selector(statusPressed) }
    }
    @objc func statusPressed() { if let cb = statusClick { fire(cb) } else { showWindow() } }

    // MARK: global shortcuts (Carbon hot keys: they need no permission)

    static let keyCodes: [String: Int] = ["SPACE": kVK_Space, "RETURN": kVK_Return, "ENTER": kVK_Return, "TAB": kVK_Tab, "ESCAPE": kVK_Escape, "ESC": kVK_Escape,
        "A": kVK_ANSI_A, "B": kVK_ANSI_B, "C": kVK_ANSI_C, "D": kVK_ANSI_D, "E": kVK_ANSI_E, "F": kVK_ANSI_F, "G": kVK_ANSI_G, "H": kVK_ANSI_H, "I": kVK_ANSI_I, "J": kVK_ANSI_J,
        "K": kVK_ANSI_K, "L": kVK_ANSI_L, "M": kVK_ANSI_M, "N": kVK_ANSI_N, "O": kVK_ANSI_O, "P": kVK_ANSI_P, "Q": kVK_ANSI_Q, "R": kVK_ANSI_R, "S": kVK_ANSI_S, "T": kVK_ANSI_T,
        "U": kVK_ANSI_U, "V": kVK_ANSI_V, "W": kVK_ANSI_W, "X": kVK_ANSI_X, "Y": kVK_ANSI_Y, "Z": kVK_ANSI_Z,
        "0": kVK_ANSI_0, "1": kVK_ANSI_1, "2": kVK_ANSI_2, "3": kVK_ANSI_3, "4": kVK_ANSI_4, "5": kVK_ANSI_5, "6": kVK_ANSI_6, "7": kVK_ANSI_7, "8": kVK_ANSI_8, "9": kVK_ANSI_9]
    func installHotKeyHandler() {
        var spec = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        InstallEventHandler(GetApplicationEventTarget(), { _, event, user in
            var hk = EventHotKeyID()
            GetEventParameter(event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID), nil, MemoryLayout<EventHotKeyID>.size, nil, &hk)
            let shell = Unmanaged<Shell>.fromOpaque(user!).takeUnretainedValue()
            if let cb = shell.hotKeyCallbacks[hk.id] { shell.fire(cb) }
            return noErr
        }, 1, &spec, Unmanaged.passUnretained(self).toOpaque(), nil)
    }
    func registerHotKey(_ accelerator: String, callback: Int) throws -> Bool {
        var mods: UInt32 = 0, key: Int?
        for part in accelerator.split(separator: "+").map({ $0.trimmingCharacters(in: .whitespaces).uppercased() }) {
            switch part {
            case "ALT", "OPTION": mods |= UInt32(optionKey)
            case "SHIFT": mods |= UInt32(shiftKey)
            case "CMD", "COMMAND", "CMDORCTRL", "COMMANDORCONTROL": mods |= UInt32(cmdKey)
            case "CTRL", "CONTROL": mods |= UInt32(controlKey)
            default: key = Self.keyCodes[part]
            }
        }
        guard let key, mods != 0 else { throw ShellError("EINVAL: \(accelerator) isn't a shortcut this app can register") }
        if env["TACT_HIDDEN"] == "1" { return false }   // a test copy takes no shortcuts away from the real one
        unregisterHotKeys(accelerator)
        var ref: EventHotKeyRef?
        let id = nextHotKey; nextHotKey += 1
        let status = RegisterEventHotKey(UInt32(key), mods, EventHotKeyID(signature: OSType(0x54414354), id: id), GetApplicationEventTarget(), 0, &ref)   // 'TACT'
        guard status == noErr, let ref else { return false }   // taken by another app
        hotKeys[accelerator] = (ref, id); hotKeyCallbacks[id] = callback
        return true
    }
    func unregisterHotKeys(_ accelerator: String?) {
        for (k, v) in hotKeys where accelerator == nil || k == accelerator { UnregisterEventHotKey(v.ref); hotKeyCallbacks.removeValue(forKey: v.id); hotKeys.removeValue(forKey: k) }
    }

    // MARK: notifications

    func notify(_ body: String) {
        guard Bundle.main.bundleIdentifier != nil, !body.isEmpty else { return }   // needs a real app bundle
        let center = UNUserNotificationCenter.current()
        center.requestAuthorization(options: [.alert]) { ok, _ in
            guard ok else { return }
            let c = UNMutableNotificationContent(); c.title = "Tact"; c.body = body
            center.add(UNNotificationRequest(identifier: UUID().uuidString, content: c, trigger: nil))
        }
    }
}

// Opened from the disk image or from Downloads, macOS runs a temporary copy that can't keep its
// permissions. Say so and stop, like the helper does.
func refuseIfNotInstalled() {
    let b = Bundle.main.bundlePath
    guard b.hasSuffix(".app"), b.contains("/AppTranslocation/") || b.hasPrefix("/Volumes/") || b.contains("/Downloads/") else { return }
    NSApplication.shared.setActivationPolicy(.regular); NSApp.activate(ignoringOtherApps: true)
    let a = NSAlert(); a.messageText = "Move Tact to Applications first"
    a.informativeText = "Drag Tact into your Applications folder, then open it from there. Opened from the disk image or from Downloads, macOS can't remember what you allow it."
    a.runModal(); exit(1)
}

let app = NSApplication.shared
refuseIfNotInstalled()
let shell = Shell()
app.delegate = shell
app.setActivationPolicy(env["TACT_HIDDEN"] == "1" ? .accessory : .regular)
app.run()
