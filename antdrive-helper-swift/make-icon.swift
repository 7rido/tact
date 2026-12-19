// Draws Tact's icon (the same drawing as the page's drawIcon) into an .iconset folder.
import AppKit
let out = CommandLine.arguments[1]
try? FileManager.default.createDirectory(atPath: out, withIntermediateDirectories: true)
func png(_ px: Int) -> Data {
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: px, pixelsHigh: px, bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
    let k = CGFloat(px) / 256
    let t = NSAffineTransform(); t.translateX(by: 0, yBy: CGFloat(px)); t.scaleX(by: k, yBy: -k); t.concat()   // the page draws with y down
    NSColor(srgbRed: 0x1d / 255, green: 0x24 / 255, blue: 0x33 / 255, alpha: 1).setFill()
    NSBezierPath(roundedRect: NSRect(x: 16, y: 16, width: 224, height: 224), xRadius: 52, yRadius: 52).fill()
    NSColor(srgbRed: 0xf2 / 255, green: 0xa3 / 255, blue: 0x3a / 255, alpha: 1).setFill()
    let p = NSBezierPath()
    p.move(to: NSPoint(x: 84, y: 60))
    for (x, y) in [(84, 196), (120, 160), (146, 214), (170, 202), (144, 150), (194, 150)] { p.line(to: NSPoint(x: x, y: y)) }
    p.close(); p.fill()
    NSGraphicsContext.restoreGraphicsState()
    return rep.representation(using: .png, properties: [:])!
}
for (name, px) in [("icon_16x16", 16), ("icon_16x16@2x", 32), ("icon_32x32", 32), ("icon_32x32@2x", 64), ("icon_128x128", 128), ("icon_128x128@2x", 256), ("icon_256x256", 256), ("icon_256x256@2x", 512), ("icon_512x512", 512), ("icon_512x512@2x", 1024)] {
    try! png(px).write(to: URL(fileURLWithPath: "\(out)/\(name).png"))
}
