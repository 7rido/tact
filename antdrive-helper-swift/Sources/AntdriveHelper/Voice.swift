import AVFoundation
import Foundation

/// Spoken replies, in the helper so they start at once: `/usr/bin/say` took 0.8-1.4 s per reply
/// to start a process and load a voice; a synthesizer that stays loaded starts in ~0.1 s.
/// Barge-in: when the user starts talking (Speech.swift), speech stops at the end of the word.
final class Voice: NSObject, AVSpeechSynthesizerDelegate {
    static let shared = Voice()
    private let synth = AVSpeechSynthesizer()
    private let lock = NSLock()
    private var chosen: AVSpeechSynthesisVoice?
    private var chosenKey = ""
    private(set) var speaking = false

    override init() {
        super.init()
        synth.delegate = self
    }

    /// Installed voices for a language ("en"): best first (premium, enhanced, then the rest),
    /// novelty voices (Bells, Bubbles, ...) left out.
    static func voices(language: String = "en") -> [AVSpeechSynthesisVoice] {
        let novelty: Set<String> = ["Albert", "Bad News", "Bahh", "Bells", "Boing", "Bubbles", "Cellos",
            "Good News", "Jester", "Organ", "Superstar", "Trinoids", "Whisper", "Wobble", "Zarvox"]
        let region = Locale.current.region?.identifier ?? "US"
        return AVSpeechSynthesisVoice.speechVoices()
            .filter { $0.language.hasPrefix(language) && !novelty.contains($0.name) }
            .sorted { a, b in
                if a.quality.rawValue != b.quality.rawValue { return a.quality.rawValue > b.quality.rawValue }
                let ar = a.language.hasSuffix(region), br = b.language.hasSuffix(region)
                if ar != br { return ar }
                // Among the standard voices these sound the most natural.
                let rank = ["Samantha", "Daniel", "Karen", "Moira", "Tessa", "Rishi"]
                let ai = rank.firstIndex(of: a.name) ?? rank.count, bi = rank.firstIndex(of: b.name) ?? rank.count
                if ai != bi { return ai < bi }
                return a.name < b.name
            }
    }

    static func describe(_ v: AVSpeechSynthesisVoice) -> [String: Any] {
        let q: String
        switch v.quality {
        case .premium: q = "premium"
        case .enhanced: q = "enhanced"
        default: q = "standard"
        }
        return ["name": v.name, "id": v.identifier, "language": v.language, "quality": q]
    }

    /// The voice to use: `want` (a name or identifier) if installed, else the best installed one.
    private func voice(_ want: String?) -> AVSpeechSynthesisVoice? {
        let key = want ?? ""
        if let c = lock.withLock({ chosenKey == key ? chosen : nil }) { return c }
        var v: AVSpeechSynthesisVoice?
        if let w = want, !w.isEmpty {
            v = AVSpeechSynthesisVoice(identifier: w)
                ?? AVSpeechSynthesisVoice.speechVoices().first { $0.name.caseInsensitiveCompare(w) == .orderedSame }
        }
        let language = String((Locale.preferredLanguages.first ?? "en").prefix(2))
        v = v ?? Self.voices(language: language).first ?? Self.voices().first
        lock.withLock { chosen = v; chosenKey = key }
        return v
    }

    /// Speaks text, replacing anything still being spoken. rate: 0.5 is normal speed.
    func speak(_ text: String, voice want: String?, rate: Float?, volume: Float?) -> [String: Any] {
        let u = AVSpeechUtterance(string: String(text.prefix(500)))
        let v = voice(want)
        u.voice = v
        u.rate = min(max(rate ?? 0.53, AVSpeechUtteranceMinimumSpeechRate), AVSpeechUtteranceMaximumSpeechRate)
        u.volume = min(max(volume ?? 1, 0), 1)
        u.preUtteranceDelay = 0
        u.postUtteranceDelay = 0
        DispatchQueue.main.async {
            if self.synth.isSpeaking { self.synth.stopSpeaking(at: .immediate) }
            self.synth.speak(u)
        }
        return ["voice": v.map(Self.describe) ?? NSNull()]
    }

    /// Stops speaking. At a word boundary (barge-in) sounds less abrupt than a hard cut.
    @discardableResult
    func stop(atWord: Bool) -> Bool {
        let was = lock.withLock { speaking }
        DispatchQueue.main.async {
            if self.synth.isSpeaking { self.synth.stopSpeaking(at: atWord ? .word : .immediate) }
        }
        return was
    }

    /// Loads the voice before the first reply, so even that one starts at once.
    func warmUp(voice want: String?) {
        guard let v = voice(want) else { return }
        let u = AVSpeechUtterance(string: " ")
        u.voice = v
        u.volume = 0
        DispatchQueue.main.async { self.synth.speak(u) }
    }

    func speechSynthesizer(_ s: AVSpeechSynthesizer, didStart u: AVSpeechUtterance) {
        guard u.volume > 0 else { return }
        lock.withLock { speaking = true }
        Out.event("speak_start", [:])
    }

    func speechSynthesizer(_ s: AVSpeechSynthesizer, didFinish u: AVSpeechUtterance) {
        guard u.volume > 0 else { return }
        lock.withLock { speaking = false }
        Out.event("speak_done", ["finished": true])
    }

    func speechSynthesizer(_ s: AVSpeechSynthesizer, didCancel u: AVSpeechUtterance) {
        guard u.volume > 0 else { return }
        lock.withLock { speaking = false }
        Out.event("speak_done", ["finished": false])
    }
}
