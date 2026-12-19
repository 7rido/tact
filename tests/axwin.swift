import ApplicationServices
let app = AXUIElementCreateApplication(pid_t(CommandLine.arguments[1])!)
for n in ["AXWindows","AXFocusedWindow","AXMainWindow","AXManualAccessibility","AXEnhancedUserInterface"] {
  var v: CFTypeRef?; let e = AXUIElementCopyAttributeValue(app, n as CFString, &v); print(n, e.rawValue, v.map{String(describing:$0).prefix(80)} ?? "nil") }
print("trusted", AXIsProcessTrusted())
