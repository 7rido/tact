import ApplicationServices
let pid = pid_t(CommandLine.arguments[1])!
let want = CommandLine.arguments.count > 2 ? CommandLine.arguments[2] : "AXTextField"
func attr(_ e: AXUIElement, _ a: String) -> AnyObject? { var v: AnyObject?; AXUIElementCopyAttributeValue(e, a as CFString, &v); return v }
func walk(_ e: AXUIElement, _ d: Int) {
    if d > 40 { return }
    let role = attr(e, "AXRole") as? String ?? ""
    if role == want || want == "*" {
        var p = CGPoint.zero, s = CGSize.zero
        if let pv = attr(e, "AXPosition") { AXValueGetValue(pv as! AXValue, .cgPoint, &p) }
        if let sv = attr(e, "AXSize") { AXValueGetValue(sv as! AXValue, .cgSize, &s) }
        let t = (attr(e, "AXTitle") as? String ?? "") + "|" + (attr(e, "AXDescription") as? String ?? "") + "|" + String(describing: attr(e, "AXValue") ?? "" as AnyObject).prefix(60) + "|" + (attr(e, "AXPlaceholderValue") as? String ?? "")
        print(role, Int(p.x), Int(p.y), Int(s.width), Int(s.height), t)
    }
    for c in (attr(e, "AXChildren") as? [AXUIElement] ?? []) { walk(c, d + 1) }
}
let app = AXUIElementCreateApplication(pid)
walk(app, 0)
// Some launches leave AXWindows empty although the main window exists: walk it directly.
if ((attr(app, "AXWindows") as? [AXUIElement]) ?? []).isEmpty {
    if let w = attr(app, "AXMainWindow") { walk(w as! AXUIElement, 1) }
    else if let w = attr(app, "AXFocusedWindow") { walk(w as! AXUIElement, 1) }
}
