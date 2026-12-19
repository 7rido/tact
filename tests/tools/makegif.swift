// makegif <out.gif> <bg r,g,b> <frame.png:ms> ...: frames of different sizes on one canvas, bottom-right aligned.
import AppKit
import ImageIO
import UniformTypeIdentifiers
let args = CommandLine.arguments
let out = URL(fileURLWithPath: args[1])
let bg = args[2].split(separator: ",").map { CGFloat(Double($0)!) / 255 }
let items: [(CGImage, Double)] = args.dropFirst(3).map { a in
    let parts = a.split(separator: ":"); let img = NSImage(contentsOfFile: String(parts[0]))!
    return (img.cgImage(forProposedRect: nil, context: nil, hints: nil)!, Double(parts[1])! / 1000)
}
let W = items.map { $0.0.width }.max()!, Hh = items.map { $0.0.height }.max()!
// a GIF at full 2x size is large: draw at 1x
let scale = 1.0, w = Int(Double(W) * scale), h = Int(Double(Hh) * scale)
let dest = CGImageDestinationCreateWithURL(out as CFURL, UTType.gif.identifier as CFString, items.count, nil)!
CGImageDestinationSetProperties(dest, [kCGImagePropertyGIFDictionary: [kCGImagePropertyGIFLoopCount: 0]] as CFDictionary)
for (img, delay) in items {
    let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    ctx.setFillColor(red: bg[0], green: bg[1], blue: bg[2], alpha: 1); ctx.fill(CGRect(x: 0, y: 0, width: w, height: h))
    ctx.interpolationQuality = .high
    let iw = Double(img.width) * scale, ih = Double(img.height) * scale
    ctx.draw(img, in: CGRect(x: Double(w) - iw, y: 0, width: iw, height: ih))
    CGImageDestinationAddImage(dest, ctx.makeImage()!, [kCGImagePropertyGIFDictionary: [kCGImagePropertyGIFDelayTime: delay]] as CFDictionary)
}
print(CGImageDestinationFinalize(dest) ? "ok \(w)x\(h) \(items.count) frames" : "failed")
