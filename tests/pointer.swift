// Prints where the real pointer is (global points).
import CoreGraphics
let p = CGEvent(source: nil)?.location ?? .zero
print(Int(p.x), Int(p.y))
