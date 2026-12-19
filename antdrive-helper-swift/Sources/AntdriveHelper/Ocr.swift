// Reading the screen as text, on this Mac (Apple's Vision text recognition).
//
// Canvas apps, games and unlabeled buttons have no accessibility text, so until now Claude had to
// read a screenshot to find anything in them. Here the helper reads the words straight from the
// window's pixels and lists each line with its position ("seen": s1, s2, ...). The planner can
// click them by id and checks can match them, with no picture sent to Claude. Nothing leaves the
// Mac for this step.

import CoreGraphics
import Foundation
import Vision

enum Ocr {
    struct Line { let text: String; let box: CGRect /* 0...1, origin top-left */; let confidence: Float }

    /// Lines of text in `img`, top to bottom. `fast` trades small-text accuracy for speed.
    static func read(_ img: CGImage, fast: Bool = false, max: Int = 140) -> [Line] {
        let req = VNRecognizeTextRequest()
        req.recognitionLevel = fast ? .fast : .accurate
        req.usesLanguageCorrection = false // labels and numbers, not prose: correction only gets in the way
        req.minimumTextHeight = 0.008
        let handler = VNImageRequestHandler(cgImage: img, options: [:])
        do { try handler.perform([req]) } catch { log("ocr failed: \(error)"); return [] }
        var out: [Line] = []
        for o in req.results ?? [] {
            guard let c = o.topCandidates(1).first, c.confidence >= 0.3 else { continue }
            let t = c.string.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !t.isEmpty else { continue }
            let b = o.boundingBox // origin bottom-left
            out.append(Line(text: t, box: CGRect(x: b.minX, y: 1 - b.maxY, width: b.width, height: b.height), confidence: c.confidence))
        }
        out.sort { a, b in
            let (ay, by) = ((a.box.minY * 60).rounded(.down), (b.box.minY * 60).rounded(.down))
            return ay != by ? ay < by : a.box.minX < b.box.minX
        }
        return Array(out.prefix(max))
    }
}
