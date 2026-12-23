// Antdrive Test Target: a small window to aim tests at, so tests never touch a real app.
//
//   AntdriveTestTarget <log.jsonl> [page.html] [--front | --top] [--all-spaces] [--dialog]
//
// It holds a button, a text field, a canvas with a draggable box (right-click opens a menu) and,
// when a page is given, that page in a web view. With --dialog, an "Open dialog" button below the canvas
// asks a made-up question in an alert run modally (its press answers only once the alert is closed). Everything that happens to it is appended to the
// log as JSON lines, with whether the app was active and where the real pointer was at that moment.
// By default the window opens BEHIND other windows and the app never activates itself.

import AppKit
import WebKit

let args = CommandLine.arguments
let logPath = args.count > 1 ? args[1] : NSTemporaryDirectory() + "antdrive-testtarget.jsonl"
let pagePath = args.dropFirst(2).first { !$0.hasPrefix("--") }
let front = args.contains("--front")
FileManager.default.createFile(atPath: logPath, contents: nil)
let logHandle = FileHandle(forWritingAtPath: logPath)!

func note(_ ev: String, _ extra: [String: Any] = [:]) {
    var d: [String: Any] = ["t": Int(Date().timeIntervalSince1970 * 1000), "ev": ev,
                            "active": NSApp.isActive, "key": NSApp.keyWindow != nil,
                            "pointer": [Int(NSEvent.mouseLocation.x), Int(NSEvent.mouseLocation.y)]]
    for (k, v) in extra { d[k] = v }
    if let data = try? JSONSerialization.data(withJSONObject: d) {
        logHandle.seekToEndOfFile(); logHandle.write(data); logHandle.write("\n".data(using: .utf8)!)
    }
}

final class Canvas: NSView {
    var box = NSRect(x: 30, y: 30, width: 60, height: 60)
    let target = NSRect(x: 300, y: 30, width: 90, height: 90)
    var dragging = false, grab = NSPoint.zero
    var strokes: [[NSPoint]] = []
    override var isFlipped: Bool { true }
    override var acceptsFirstResponder: Bool { true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func draw(_ dirtyRect: NSRect) {
        NSColor.white.setFill(); bounds.fill()
        NSColor.systemGreen.withAlphaComponent(0.35).setFill(); target.fill()
        NSColor.systemBlue.setFill(); box.fill()
        NSColor.black.setStroke()
        for s in strokes where s.count > 1 {
            let p = NSBezierPath(); p.move(to: s[0]); s.dropFirst().forEach { p.line(to: $0) }; p.lineWidth = 2; p.stroke()
        }
        let onTarget = target.contains(NSPoint(x: box.midX, y: box.midY))
        ("Box on target: " + (onTarget ? "yes" : "no") as NSString).draw(at: NSPoint(x: 8, y: bounds.height - 22),
            withAttributes: [.font: NSFont.systemFont(ofSize: 13), .foregroundColor: NSColor.black])
    }
    override func mouseDown(with e: NSEvent) {
        let p = convert(e.locationInWindow, from: nil)
        dragging = box.contains(p); grab = NSPoint(x: p.x - box.minX, y: p.y - box.minY)
        if !dragging { strokes.append([p]) }
        note("canvas_down", ["x": Int(p.x), "y": Int(p.y), "on_box": dragging, "clicks": e.clickCount])
    }
    override func mouseDragged(with e: NSEvent) {
        let p = convert(e.locationInWindow, from: nil)
        if dragging { box.origin = NSPoint(x: p.x - grab.x, y: p.y - grab.y) } else { strokes[strokes.count - 1].append(p) }
        needsDisplay = true
    }
    override func mouseUp(with e: NSEvent) {
        let p = convert(e.locationInWindow, from: nil)
        let onTarget = target.contains(NSPoint(x: box.midX, y: box.midY))
        note("canvas_up", ["x": Int(p.x), "y": Int(p.y), "box": [Int(box.minX), Int(box.minY)], "box_on_target": onTarget,
                           "strokes": strokes.count, "last_stroke_points": strokes.last?.count ?? 0])
        dragging = false; needsDisplay = true
        window?.title = "Antdrive Test Target · box on target: \(onTarget ? "yes" : "no") · strokes: \(strokes.count)"
    }
    override func rightMouseDown(with e: NSEvent) {
        let p = convert(e.locationInWindow, from: nil)
        note("canvas_right_down", ["x": Int(p.x), "y": Int(p.y)])
        super.rightMouseDown(with: e) // opens `menu`
    }
}

/// A small window that logs anything dropped on it. With --dropwin it opens under the real pointer
/// for a few seconds, to find out where a system drag started out of sight ends up.
final class DropView: NSView {
    override init(frame: NSRect) {
        super.init(frame: frame)
        registerForDraggedTypes([.string, .URL, .fileURL, .html, .tiff, .png])
    }
    required init?(coder: NSCoder) { fatalError() }
    override func draw(_ dirtyRect: NSRect) {
        NSColor.systemYellow.withAlphaComponent(0.85).setFill(); bounds.fill()
        ("Antdrive test:\ndrop catcher" as NSString).draw(at: NSPoint(x: 10, y: bounds.midY - 16), withAttributes: [.font: NSFont.systemFont(ofSize: 13), .foregroundColor: NSColor.black])
    }
    override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation { note("drop_entered", ["types": sender.draggingPasteboard.types?.map(\.rawValue).prefix(4).map { $0 } ?? []]); return .copy }
    override func draggingExited(_ sender: NSDraggingInfo?) { note("drop_exited") }
    override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
        note("drop_performed", ["text": sender.draggingPasteboard.string(forType: .string) ?? ""]); return true
    }
}

final class Delegate: NSObject, NSApplicationDelegate, WKNavigationDelegate, NSTextFieldDelegate, WKScriptMessageHandler {
    var window: NSWindow!
    var presses = 0
    var dialogs = 0
    var askButton: NSButton?
    let status = NSTextField(labelWithString: "Presses: 0")
    let field = NSTextField(string: "")
    var web: WKWebView?
    var dropWindow: NSWindow?

    func applicationDidFinishLaunching(_ n: Notification) {
        let hasPage = pagePath != nil
        let dialog = args.contains("--dialog")
        let size = NSSize(width: hasPage ? 1180 : 460, height: (hasPage ? 600 : 420) + (dialog ? 44 : 0))
        let rect = NSRect(origin: NSPoint(x: 120, y: 160), size: size)
        if args.contains("--all-spaces") {
            // A panel that never makes its app active: a test clicking it leaves the person's focus alone.
            let panel = NSPanel(contentRect: rect, styleMask: [.titled, .closable, .nonactivatingPanel], backing: .buffered, defer: false)
            panel.hidesOnDeactivate = false; panel.becomesKeyOnlyIfNeeded = false
            window = panel
        } else {
            window = NSWindow(contentRect: rect, styleMask: [.titled, .closable, .miniaturizable], backing: .buffered, defer: false)
        }
        window.title = "Antdrive Test Target"
        window.isReleasedWhenClosed = false
        // --all-spaces: on whichever Space is showing, a full-screen app's included (otherwise a window
        // opened while the person works in a full-screen app sits on another Space, out of reach).
        // Another app's full-screen Space only takes floating windows of an app with no Dock icon, so it
        // floats (and is seen), the app runs as an accessory, and the window is a panel that never takes
        // focus from the app in front.
        if args.contains("--all-spaces") { window.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]; window.level = .floating }
        let root = window.contentView!

        let button = NSButton(title: "Press me", target: self, action: #selector(pressed))
        button.frame = NSRect(x: 16, y: size.height - 44, width: 110, height: 30)
        button.setAccessibilityLabel("Press me")
        status.frame = NSRect(x: 140, y: size.height - 40, width: 140, height: 20)
        field.frame = NSRect(x: 290, y: size.height - 42, width: 150, height: 24)
        field.placeholderString = "Type here"
        field.setAccessibilityLabel("Test field")
        field.delegate = self
        let canvas = Canvas(frame: NSRect(x: 16, y: size.height - 60 - 344, width: 428, height: 344))
        canvas.setAccessibilityLabel("Test canvas")
        let menu = NSMenu()
        let item = NSMenuItem(title: "Mark this spot", action: #selector(marked), keyEquivalent: "")
        item.target = self
        menu.addItem(item)
        menu.addItem(NSMenuItem(title: "Do nothing", action: nil, keyEquivalent: ""))
        canvas.menu = menu
        for v in [button, status, field, canvas] as [NSView] { root.addSubview(v) }
        if dialog {
            let ask = NSButton(title: "Open dialog", target: self, action: #selector(askDialog))
            ask.frame = NSRect(x: 16, y: 10, width: 130, height: 30)
            ask.setAccessibilityLabel("Open dialog")
            root.addSubview(ask)
            askButton = ask
        }

        if let pagePath {
            let cfg = WKWebViewConfiguration()
            cfg.userContentController.add(self, name: "log")
            // Reports the page's title and visible text whenever they change.
            let js = """
            (function(){ let last=''; function tick(){ const s=document.title+' | '+document.body.innerText.replace(/\\s+/g,' ').slice(0,400);
              if(s!==last){ last=s; window.webkit.messageHandlers.log.postMessage(s);} }
              setInterval(tick,150); tick();
              const rect=(id)=>{const e=document.getElementById(id); if(!e) return null; const r=e.getBoundingClientRect(); return [r.left,r.top,r.width,r.height];};
              const rs={}; for (const id of ['box','target','card','bin','s','c','canvas']) { const r=rect(id); if(r) rs[id]=r; }
              window.webkit.messageHandlers.log.postMessage('RECTS '+JSON.stringify(rs));
              for (const t of ['mousedown','mouseup','click','contextmenu','dragstart','dragend','drop','pointerdown','pointerup','pointercancel','keydown','wheel'])
                document.addEventListener(t,(e)=>window.webkit.messageHandlers.log.postMessage('EVENT '+t+' '+(e.clientX??'')+','+(e.clientY??'')+' '+(e.key??'')),true);
              let moves=0; document.addEventListener('pointermove',()=>{moves++;},true);
              setInterval(()=>{ if(moves){ window.webkit.messageHandlers.log.postMessage('EVENT pointermove x'+moves); moves=0; } },300);
            })();
            """
            cfg.userContentController.addUserScript(WKUserScript(source: js, injectionTime: .atDocumentEnd, forMainFrameOnly: true))
            let w = WKWebView(frame: NSRect(x: 460, y: 16, width: 704, height: size.height - 32), configuration: cfg)
            let url = URL(fileURLWithPath: pagePath)
            w.loadFileURL(url, allowingReadAccessTo: url.deletingLastPathComponent())
            root.addSubview(w); web = w
        }
        if args.contains("--top") { window.orderFrontRegardless() } // on top, but never active: nothing loses focus
        else if front { window.makeKeyAndOrderFront(nil); NSApp.activate(ignoringOtherApps: true) } else {
            // Shown without activating the app, then sent behind every other window.
            window.orderFrontRegardless()
            window.order(.below, relativeTo: 0)
        }
        note("ready", ["pid": Int(getpid()), "window": window.windowNumber, "page": pagePath ?? "",
                       "canvas_origin": origin(of: canvas), "button_origin": origin(of: button)])
        for name in [NSApplication.didBecomeActiveNotification, NSApplication.didResignActiveNotification] {
            NotificationCenter.default.addObserver(forName: name, object: nil, queue: .main) { n in
                note(n.name == NSApplication.didBecomeActiveNotification ? "app_active" : "app_inactive")
            }
        }
        if args.contains("--dropwin") {
            let m = NSEvent.mouseLocation
            let w = NSPanel(contentRect: NSRect(x: m.x - 90, y: m.y - 90, width: 180, height: 180), styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
            w.level = .floating; w.isReleasedWhenClosed = false; w.hidesOnDeactivate = false
            w.contentView = DropView(frame: NSRect(x: 0, y: 0, width: 180, height: 180))
            w.orderFrontRegardless()
            dropWindow = w
            note("dropwin", ["at": [Int(m.x), Int(m.y)]])
            DispatchQueue.main.asyncAfter(deadline: .now() + 9) { [weak self] in self?.dropWindow?.close(); self?.dropWindow = nil; note("dropwin_closed") }
        }
        // Every pointer and key event that reaches the app, wherever it lands.
        // (Key ups and modifier presses too, so a test can see the order a shortcut's keys came in.)
        NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .leftMouseUp, .rightMouseDown, .keyDown, .keyUp, .flagsChanged, .scrollWheel]) { e in
            var d: [String: Any] = ["type": Int(e.type.rawValue), "win": e.windowNumber]
            if e.type == .flagsChanged { d["code"] = Int(e.keyCode); d["mods"] = Int(e.modifierFlags.rawValue & 0xffff0000) }
            else if e.type != .keyDown && e.type != .keyUp { d["at"] = [Int(e.locationInWindow.x), Int(e.locationInWindow.y)] }
            else { d["chars"] = e.charactersIgnoringModifiers ?? ""; d["code"] = Int(e.keyCode); d["mods"] = Int(e.modifierFlags.rawValue & 0xffff0000) }
            note("raw", d)
            return e
        }
        NotificationCenter.default.addObserver(forName: NSWindow.didBecomeKeyNotification, object: window, queue: .main) { _ in note("window_key") }
    }
    /// Top-left corner of a view in global screen points (origin at the top-left of the main display).
    func origin(of v: NSView) -> [Int] {
        let r = window.convertToScreen(v.convert(v.bounds, to: nil))
        let h = NSScreen.screens.first?.frame.height ?? 0
        return [Int(r.minX), Int(h - r.maxY)]
    }
    @objc func askDialog() {
        dialogs += 1
        note("dialog_opened", ["count": dialogs, "ask_origin": askButton.map { origin(of: $0) } ?? []])
        let a = NSAlert()
        a.messageText = "Keep the example draft?"
        a.informativeText = "The example draft has changes that are not saved yet."
        a.addButton(withTitle: "Keep")
        a.addButton(withTitle: "Cancel")
        let r = a.runModal()
        note("dialog_closed", ["answer": r == .alertFirstButtonReturn ? "Keep" : "Cancel"])
    }
    @objc func pressed() {
        presses += 1; status.stringValue = "Presses: \(presses)"
        note("button", ["presses": presses])
    }
    @objc func marked() { note("menu_marked"); status.stringValue = "Marked" }
    func controlTextDidChange(_ obj: Notification) { note("field", ["value": field.stringValue]) }
    func userContentController(_ c: WKUserContentController, didReceive m: WKScriptMessage) {
        let s = String(describing: m.body)
        if s.hasPrefix("EVENT ") { note("web_event", ["what": String(s.dropFirst(6))]) }
        else if s.hasPrefix("RECTS "), let d = String(s.dropFirst(6)).data(using: .utf8),
                let r = try? JSONSerialization.jsonObject(with: d) { note("web_rects", ["rects": r, "web_origin": origin(of: web!)]) }
        else { note("web", ["text": s]) }
    }
    // (AppKit doesn't count a panel as a window: with --all-spaces it would quit as soon as it looked.)
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { !args.contains("--all-spaces") }
}

let app = NSApplication.shared
// A minimal menu bar, so the usual shortcuts (cmd+a, cmd+c, cmd+v) work in the text field.
let mainMenu = NSMenu()
let editItem = NSMenuItem(); let editMenu = NSMenu(title: "Edit")
editMenu.addItem(withTitle: "Select All", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
editMenu.addItem(withTitle: "Copy", action: #selector(NSText.copy(_:)), keyEquivalent: "c")
editMenu.addItem(withTitle: "Paste", action: #selector(NSText.paste(_:)), keyEquivalent: "v")
editItem.submenu = editMenu
mainMenu.addItem(NSMenuItem()); mainMenu.addItem(editItem)
app.mainMenu = mainMenu
let delegate = Delegate()
app.delegate = delegate
app.setActivationPolicy(args.contains("--all-spaces") ? .accessory : .regular)
app.run()
