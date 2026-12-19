// On-device voice input: microphone -> SpeechAnalyzer + SpeechTranscriber (macOS 26).
//
//   stt_start {locale?, continuous?, aec?} -> {listening, locale, aec}
//   stt_stop             -> {text}: the whole transcript, finalized (waits up to ~1.5 s)
//   stt_config {endpoint_ms} -> pause that ends a sentence (default 900; x1.7 after unfinished text)
//   stt_mute {on}        -> audio is dropped while on (fallback if echo cancellation is weak)
//   events: stt_state, stt_partial, stt_final, stt_level; in continuous mode also
//           stt_speech_start (barge-in, from the signal level) and stt_utterance (a finished sentence)
//
// The audio tap converts the microphone's format to the analyzer's best format and yields
// buffers into an AsyncStream; the analyzer consumes it, and a results task turns
// volatile/final results into events. Microphone permission is charged to "Antdrive Helper"
// thanks to the disclaimed re-exec (System.swift); the bundle has NSMicrophoneUsageDescription.

import AVFoundation
import Foundation
import Speech

enum Mic {
    /// true / false, or nil while macOS has not asked yet.
    static func status() -> Bool? {
        switch AVCaptureDevice.authorizationStatus(for: .audio) {
        case .authorized: return true
        case .denied, .restricted: return false
        default: return nil
        }
    }

    /// Shows the macOS prompt the first time; blocks until the user answers.
    static func request() -> Bool {
        if status() == true { return true }
        let sem = DispatchSemaphore(value: 0)
        var granted = false
        AVCaptureDevice.requestAccess(for: .audio) { ok in granted = ok; sem.signal() }
        sem.wait()
        return granted
    }
}

struct SttError: Error, CustomStringConvertible {
    let code: String
    let description: String
}

@available(macOS 26, *)
final class Listener {
    static let shared = Listener()

    // Endpointing (continuous mode).
    static let calibrationSeconds = 0.3   // noise floor from the first 300 ms
    // A finished sentence: final text + this much quiet. People pause mid-sentence ("open the apps ...
    // folder"), so 600 ms split real speech; when the text does not end a sentence (no . ? !) or ends
    // in a filler word, wait `openFactor` times longer.
    static let defaultEndpointMs = 900
    static let openFactor = 1.7
    static let fillers: Set<String> = ["um", "uh", "er", "erm", "hmm", "like", "and", "or", "but", "so", "the", "a", "to", "of"]
    static let silenceBeforeSpeech = 0.3  // stt_speech_start needs this much quiet first

    private let lock = NSLock()
    private var engine: AVAudioEngine?
    private var analyzer: SpeechAnalyzer?
    private var input: AsyncStream<AnalyzerInput>.Continuation?
    private var resultsTask: Task<Void, Never>?
    private var timer: DispatchSourceTimer?
    private var finalText = ""
    private var volatileText = ""
    private var lastLevel = Date.distantPast
    private var startedAt = Date()
    private(set) var listening = false

    // Level tracking, written from the audio thread under `lock`.
    private var continuous = false
    private var muted = false
    private var calibration: [Float] = []
    private var threshold: Float = 0.02
    private var calibrated = false
    private var speaking = false
    private var lastVoice = Date.distantPast
    private var pendingUtterance = ""   // finalized text not yet sent as stt_utterance
    private var finalizeAsked = false
    private var endpointMs = Listener.defaultEndpointMs

    /// stt_config: change endpointing while listening.
    func configure(endpointMs ms: Int?) -> [String: Any] {
        lock.withLock {
            if let ms { endpointMs = min(max(ms, 300), 5000) }
            return ["endpoint_ms": endpointMs]
        }
    }

    /// How long to wait after `text` before calling it a finished sentence.
    private static func wait(after text: String, base: Int) -> Double {
        let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
        let last = t.split(whereSeparator: { $0.isWhitespace || $0.isPunctuation }).last.map { $0.lowercased() } ?? ""
        let closed = t.last.map { ".?!".contains($0) } ?? false
        let open = !closed || fillers.contains(last) || t.hasSuffix("...") || t.hasSuffix("…")
        return Double(base) / 1000 * (open ? openFactor : 1)
    }

    private var transcript: String {
        Self.join(finalText, volatileText).trimmingCharacters(in: .whitespacesAndNewlines)
    }
    /// Final segments come without a separating space ("apple.com.Then"): add one.
    private static func join(_ a: String, _ b: String) -> String {
        guard let l = a.last, let f = b.first, !l.isWhitespace, !f.isWhitespace else { return a + b }
        return a + " " + b
    }
    private func ms(_ d: Date = Date()) -> Int { Int(d.timeIntervalSince(startedAt) * 1000) }

    func setMuted(_ on: Bool) {
        lock.withLock { muted = on; if on { speaking = false } }
        Out.event("stt_state", ["state": on ? "muted" : (listening ? "listening" : "idle")])
    }

    func start(localeID: String?, continuous: Bool, aec: Bool, endpointMs: Int? = nil, vocabulary: [String] = []) async throws -> [String: Any] {
        if listening { return ["listening": true] }
        guard Mic.request() else {
            throw SttError(code: "mic_denied",
                           description: "Microphone access is off for Tact Helper (System Settings > Privacy & Security > Microphone)")
        }
        guard SpeechTranscriber.isAvailable else {
            throw SttError(code: "speech_unavailable", description: "On-device speech transcription is not available on this Mac")
        }
        let wanted = localeID.map(Locale.init(identifier:)) ?? Locale.current
        var locale = await SpeechTranscriber.supportedLocale(equivalentTo: wanted)
        if locale == nil { locale = await SpeechTranscriber.supportedLocale(equivalentTo: Locale(identifier: "en-US")) }
        guard let locale else {
            throw SttError(code: "speech_unavailable", description: "No speech model supports \(wanted.identifier)")
        }

        // volatileResults: live partials; fastResults: lower latency.
        let transcriber = SpeechTranscriber(locale: locale, transcriptionOptions: [],
                                            reportingOptions: [.volatileResults, .fastResults], attributeOptions: [])
        if await AssetInventory.status(forModules: [transcriber]) != .installed,
           let install = try await AssetInventory.assetInstallationRequest(supporting: [transcriber]) {
            Out.event("stt_state", ["state": "downloading", "locale": locale.identifier])
            let t0 = Date()
            do { try await install.downloadAndInstall() } catch {
                throw SttError(code: "speech_unavailable", description: "Speech model download failed: \(error)")
            }
            log("speech model for \(locale.identifier) installed in \(Int(Date().timeIntervalSince(t0) * 1000)) ms")
        }
        guard let format = await SpeechAnalyzer.bestAvailableAudioFormat(compatibleWith: [transcriber]) else {
            throw SttError(code: "speech_unavailable", description: "No audio format for the speech model")
        }
        let analyzer = SpeechAnalyzer(modules: [transcriber])
        // Words the recogniser should expect: the app's name above all, which it otherwise hears as
        // "duck", "that" or "tack". (stt_start {vocabulary: [...]} adds more.)
        let context = AnalysisContext()
        context.contextualStrings[.general] = ["Tact", "Hey Tact", "OK Tact", "mute"] + vocabulary
        try? await analyzer.setContext(context)
        try await analyzer.prepareToAnalyze(in: format)

        let (stream, cont) = AsyncStream<AnalyzerInput>.makeStream()
        lock.withLock {
            finalText = ""; volatileText = ""; pendingUtterance = ""; finalizeAsked = false
            self.continuous = continuous; muted = false
            self.endpointMs = min(max(endpointMs ?? Self.defaultEndpointMs, 300), 5000)
            calibration = []; calibrated = false; threshold = 0.02; speaking = false; lastVoice = .distantPast
        }

        let results = Task { [weak self] in
            do {
                for try await r in transcriber.results {
                    guard let self else { return }
                    var text = String(r.text.characters)
                    // A segment after a pause can start with stray ",... ": drop leading punctuation.
                    if r.isFinal { text = String(text.drop { ",.;:…".contains($0) || $0.isWhitespace }) }
                    let (whole, current, ms) = self.lock.withLock { () -> (String, String, Int) in
                        if r.isFinal {
                            self.finalText = Self.join(self.finalText, text); self.volatileText = ""
                            self.pendingUtterance = Self.join(self.pendingUtterance, text); self.finalizeAsked = false
                        } else { self.volatileText = text }
                        return (self.transcript, Self.join(self.pendingUtterance, self.volatileText).trimmingCharacters(in: .whitespacesAndNewlines), self.ms())
                    }
                    if r.isFinal { Out.event("stt_final", ["text": text, "ms": ms]) }
                    // "text" is what is being said now: the words since the last sentence that was handed
                    // over as stt_utterance. It used to be everything since the microphone came on, so with
                    // the microphone left on the live line never got past the first request. "whole" still has it all.
                    if !current.isEmpty { Out.event("stt_partial", ["text": current, "whole": whole, "ms": ms]) }
                }
            } catch {
                log("speech results ended: \(error)")
            }
        }

        // Microphone, optionally with Apple's voice processing (echo cancellation), -> analyzer.
        let engine = AVAudioEngine()
        let node = engine.inputNode
        var aecOn = false
        if aec {
            do {
                try node.setVoiceProcessingEnabled(true)
                // Do not turn the user's music down while we listen.
                node.voiceProcessingOtherAudioDuckingConfiguration =
                    AVAudioVoiceProcessingOtherAudioDuckingConfiguration(enableAdvancedDucking: false, duckingLevel: .min)
                aecOn = true
            } catch {
                log("voice processing unavailable, listening without echo cancellation: \(error)")
            }
        }
        let micFormat = node.outputFormat(forBus: 0)
        // Voice processing can expose several channels; the analyzer wants mono: take channel 0.
        let monoMic = micFormat.channelCount > 1
            ? AVAudioFormat(commonFormat: micFormat.commonFormat, sampleRate: micFormat.sampleRate,
                            channels: 1, interleaved: false) ?? micFormat
            : micFormat
        guard micFormat.sampleRate > 0, let converter = AVAudioConverter(from: monoMic, to: format) else {
            results.cancel()
            throw SttError(code: "speech_unavailable", description: "No usable microphone input")
        }
        node.installTap(onBus: 0, bufferSize: 1024, format: micFormat) { [weak self] buf, _ in
            guard let self else { return }
            if self.lock.withLock({ self.muted }) { return }
            let rms = Self.rms(buf)
            self.levelEvent(rms)
            self.track(rms)
            let src = micFormat.channelCount > 1 ? Self.firstChannel(buf, monoMic) : buf
            guard let src else { return }
            let ratio = format.sampleRate / micFormat.sampleRate
            let cap = AVAudioFrameCount(Double(src.frameLength) * ratio) + 16
            guard let out = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: cap) else { return }
            var fed = false
            var err: NSError?
            converter.convert(to: out, error: &err) { _, status in
                if fed { status.pointee = .noDataNow; return nil }
                fed = true
                status.pointee = .haveData
                return src
            }
            if err == nil, out.frameLength > 0 { cont.yield(AnalyzerInput(buffer: out)) }
        }

        try await analyzer.start(inputSequence: stream)
        engine.prepare()
        do { try engine.start() } catch {
            node.removeTap(onBus: 0)
            cont.finish()
            await analyzer.cancelAndFinishNow()
            results.cancel()
            throw SttError(code: "speech_unavailable", description: "Microphone could not start: \(error)")
        }

        lock.withLock {
            self.engine = engine; self.analyzer = analyzer; self.input = cont; self.resultsTask = results
            startedAt = Date(); listening = true
        }
        if continuous { startEndpointTimer(analyzer) }
        Out.event("stt_state", ["state": "listening", "locale": locale.identifier, "aec": aecOn, "continuous": continuous])
        return ["listening": true, "locale": locale.identifier, "aec": aecOn, "continuous": continuous,
                "endpoint_ms": lock.withLock { self.endpointMs }]
    }

    func stop() async -> [String: Any] {
        let (engine, analyzer, input, results, timer, wasListening) = lock.withLock {
            let taken = (self.engine, self.analyzer, self.input, self.resultsTask, self.timer, listening)
            self.engine = nil; self.analyzer = nil; self.input = nil; self.resultsTask = nil; self.timer = nil
            listening = false
            return taken
        }
        guard wasListening else { return ["text": ""] }
        timer?.cancel()
        engine?.inputNode.removeTap(onBus: 0)
        engine?.stop()
        input?.finish()
        // Finalize what is left, but never hang the helper: 1.5 s at most.
        let t0 = Date()
        await withTaskGroup(of: Void.self) { group in
            group.addTask { try? await analyzer?.finalizeAndFinishThroughEndOfInput(); await results?.value }
            group.addTask { try? await Task.sleep(nanoseconds: 1_500_000_000) }
            await group.next()
            group.cancelAll()
        }
        if Date().timeIntervalSince(t0) >= 1.45 { await analyzer?.cancelAndFinishNow(); results?.cancel() }
        let text = lock.withLock { transcript }
        Out.event("stt_state", ["state": "idle"])
        return ["text": text, "finalize_ms": Int(Date().timeIntervalSince(t0) * 1000)]
    }

    // MARK: levels and endpointing

    private static func rms(_ buf: AVAudioPCMBuffer) -> Float {
        guard let ch = buf.floatChannelData?[0], buf.frameLength > 0 else { return 0 }
        var sum: Float = 0
        for i in 0..<Int(buf.frameLength) { sum += ch[i] * ch[i] }
        return sqrt(sum / Float(buf.frameLength))
    }

    private static func firstChannel(_ buf: AVAudioPCMBuffer, _ mono: AVAudioFormat) -> AVAudioPCMBuffer? {
        guard let src = buf.floatChannelData?[0], let out = AVAudioPCMBuffer(pcmFormat: mono, frameCapacity: buf.frameLength),
              let dst = out.floatChannelData?[0] else { return nil }
        out.frameLength = buf.frameLength
        dst.update(from: src, count: Int(buf.frameLength))
        return out
    }

    /// stt_level: RMS of the microphone signal, 0..1, at most 10 per second.
    private func levelEvent(_ rms: Float) {
        let now = Date()
        let due = lock.withLock { () -> Bool in
            guard now.timeIntervalSince(lastLevel) >= 0.1 else { return false }
            lastLevel = now; return true
        }
        if due {
            Out.event("stt_level", ["rms": NSDecimalNumber(string: String(format: "%.3f", min(1, rms * 4)))])
            Pill.shared.micLevel(Double(min(1, rms * 4)))
        }
    }

    /// Calibrates a noise floor, then fires stt_speech_start the moment the level rises after quiet.
    private func track(_ rms: Float) {
        let now = Date()
        var fire = false
        lock.withLock {
            guard continuous else { return }
            if !calibrated {
                calibration.append(rms)
                if now.timeIntervalSince(startedAt) >= Self.calibrationSeconds, !calibration.isEmpty {
                    let floor = calibration.sorted()[calibration.count / 2]
                    threshold = max(floor * 4, 0.01)
                    calibrated = true
                    log("speech threshold \(threshold) (noise floor \(floor))")
                }
                return
            }
            if rms >= threshold {
                if !speaking && now.timeIntervalSince(lastVoice) >= Self.silenceBeforeSpeech { fire = true }
                speaking = true
                lastVoice = now
            } else if speaking && now.timeIntervalSince(lastVoice) >= 0.15 {
                speaking = false
            }
        }
        if fire {
            // Barge-in: stop the spoken reply here, without a round trip through the app.
            if Voice.shared.speaking { Voice.shared.stop(atWord: true) }
            Out.event("stt_speech_start", ["ms": ms(now)])
        }
    }

    /// Every 50 ms: after 600 ms of quiet, ask the analyzer to finalize, then emit the sentence.
    private func startEndpointTimer(_ analyzer: SpeechAnalyzer) {
        let t = DispatchSource.makeTimerSource(queue: DispatchQueue(label: "antdrive.stt.endpoint"))
        t.schedule(deadline: .now() + 0.05, repeating: 0.05)
        t.setEventHandler { [weak self] in
            guard let self else { return }
            let now = Date()
            var askFinalize = false
            var utterance: String?
            self.lock.withLock {
                guard self.calibrated, !self.muted, !self.speaking else { return }
                let quietFor = now.timeIntervalSince(self.lastVoice)
                // Finalize early (at the base pause) so the text is ready; send it once the pause fits the text.
                if quietFor >= Double(self.endpointMs) / 1000, !self.volatileText.isEmpty, !self.finalizeAsked {
                    self.finalizeAsked = true; askFinalize = true
                }
                let pending = self.pendingUtterance.trimmingCharacters(in: .whitespacesAndNewlines)
                if self.volatileText.isEmpty, !pending.isEmpty,
                   quietFor >= Self.wait(after: pending, base: self.endpointMs) {
                    utterance = pending; self.pendingUtterance = ""
                }
            }
            if askFinalize { Task { try? await analyzer.finalize(through: nil) } }
            if let utterance {
                Out.event("stt_utterance", ["text": utterance, "ms": self.ms(now),
                                            "silence_ms": Int(now.timeIntervalSince(self.lock.withLock { self.lastVoice }) * 1000)])
            }
        }
        t.resume()
        lock.withLock { timer = t }
    }
}
