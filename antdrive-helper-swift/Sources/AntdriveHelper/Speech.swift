// On-device voice input: microphone -> SpeechAnalyzer + SpeechTranscriber (macOS 26).
//
//   stt_start {locale?, continuous?, aec?} -> {listening, locale, aec}
//   stt_stop             -> {text}: the whole transcript, finalized (waits up to ~1.5 s)
//   stt_config {endpoint_ms} -> pause that ends a sentence (default 900; x1.7 after unfinished text)
//   stt_mute {on}        -> audio is dropped while on (fallback if echo cancellation is weak)
//   events: stt_state, stt_partial, stt_final, stt_level; in continuous mode also
//           stt_speech_start (barge-in, from the signal level) and stt_utterance (a finished sentence)
//   stt_state states: listening {aec, restarted?}, muted, idle, downloading, restarting {why},
//           no_input {why: "silent" (the Mac's own microphone gives only zeros: lid closed, turned off),
//           "no_audio" (opened again three times and still nothing) or "restart_failed"}.
//           A listening state after a restart carries `aec` again: it can change.
//
// The audio tap converts the microphone's format to the analyzer's best format and yields
// buffers into an AsyncStream; the analyzer consumes it, and a results task turns
// volatile/final results into events. Microphone permission is charged to "Antdrive Helper"
// thanks to the disclaimed re-exec (System.swift); the bundle has NSMicrophoneUsageDescription.
//
// The end of a sentence, sooner (idea from flashcua): SpeechAnalyzer keeps the newest words
// volatile until enough audio has come after them. Shortly before the page's pause runs out, the
// helper appends a stretch of digital silence to what the analyzer has been given (it is not
// played anywhere), which makes the analyzer settle those words straight away. The final text is
// then ready when the pause is over and the sentence goes at once; it used to wait for a finalize
// that only started then, and that finalize could drop words said right after it. The pause itself
// is still the page's (stt_config), and so is the longer wait after unfinished text. A sentence
// goes only once the final text reaches the audio position of the last voice, so a last word still
// inside the analyzer is not split off into a sentence of its own.
//
// The microphone (idea from flashcua): opening it has a deadline, since AVAudioEngine can hang
// on a broken sound device (with echo cancellation it opens the output too); a stuck open is
// tried once more without echo cancellation. When no audio at all arrives for 2 s it is opened
// again, as it is when the default microphone changes; a Mac's own microphone that gives only
// zeros is reported (stt_state no_input). It stays AVAudioEngine: Apple's echo cancellation
// (voice processing) lives on its input node, and without it Tact hears its own replies and
// can't be talked over; reading the device directly would lose that.

import AVFoundation
import CoreAudio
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

    /// The default input device (0 if none).
    static func defaultInput() -> AudioDeviceID {
        var where_ = AudioObjectPropertyAddress(mSelector: kAudioHardwarePropertyDefaultInputDevice,
                                                mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
        var device = AudioDeviceID(0)
        var size = UInt32(MemoryLayout<AudioDeviceID>.size)
        guard AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &where_, 0, nil, &size, &device) == noErr else { return 0 }
        return device
    }

    /// Is this the Mac's own microphone? A built-in microphone that delivers nothing but exact
    /// zeros is switched off (a closed lid does that); USB and Bluetooth ones can gate quiet rooms
    /// down to zeros on purpose, so for them it proves nothing.
    static func isMacsOwn(_ device: AudioDeviceID) -> Bool {
        guard device != 0 else { return false }
        var where_ = AudioObjectPropertyAddress(mSelector: kAudioDevicePropertyTransportType,
                                                mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
        var transport: UInt32 = 0
        var size = UInt32(MemoryLayout<UInt32>.size)
        guard AudioObjectGetPropertyData(device, &where_, 0, nil, &size, &transport) == noErr else { return false }
        return transport == kAudioDeviceTransportTypeBuiltIn
    }
}

struct SttError: Error, CustomStringConvertible {
    let code: String
    let description: String
}

/// The channel listened to, on an input with several (an audio interface with the microphone on its
/// second input, or a device whose first channel is silent): the loudest one, picked again every
/// second, changed only for one clearly louder for a whole second, so it does not flap between two
/// that are about as loud. A channel that is flat silent is left at once (within a tenth of a second)
/// for one that has sound, so the first words are not lost.
/// With echo cancellation (voice processing) on, channel 0 carries the cancelled signal: it is kept
/// whatever is louder, and left only after a whole second of flat silence on it (a short run of zeros
/// never hands Tact a channel that still has its own voice in it); back to it as soon as it has sound.
/// Idea from skyfall (MIT), which picks the loudest channel instead of letting a converter mix them.
struct ChannelPicker {
    private(set) var channel = 0
    static let slice = 0.1          // seconds per slice
    static let slices = 10          // slices per decision (1 s)
    static let silent: Float = 1e-5 // a level this low is a channel with nothing on it
    static let floor: Float = 0.002 // a channel quieter than this is never switched to for loudness
    static let louder: Float = 2.5  // how much louder another channel must be, over a whole second
    private var sums: [Float] = []       // this slice: sum of squares per channel
    private var frames = 0               // this slice: frames
    private var window: [[Float]] = []   // the last slices' mean squares per channel
    private var sinceDecision = 0

    /// Notes one buffer; returns a reason when the channel changed.
    mutating func note(_ buf: AVAudioPCMBuffer, aec: Bool) -> String? {
        let n = Int(buf.format.channelCount)
        guard n > 1, !buf.format.isInterleaved, let data = buf.floatChannelData, buf.frameLength > 0 else { return nil }
        if sums.count != n { sums = [Float](repeating: 0, count: n); frames = 0; window = []; channel = min(channel, n - 1) }
        let len = Int(buf.frameLength)
        for c in 0..<n {
            var s: Float = 0
            let p = data[c]
            for i in 0..<len { s += p[i] * p[i] }
            sums[c] += s
        }
        frames += len
        guard Double(frames) >= buf.format.sampleRate * Self.slice else { return nil }
        let slice = sums.map { $0 / Float(frames) }
        sums = [Float](repeating: 0, count: n); frames = 0
        window.append(slice); if window.count > Self.slices { window.removeFirst() }
        sinceDecision += 1
        let level = { (c: Int, over: [[Float]]) -> Float in sqrt(over.reduce(0) { $0 + $1[c] } / Float(max(1, over.count))) }
        let best = (0..<n).max { slice[$0] < slice[$1] } ?? 0
        // The channel in use is flat silent and another has sound: change now (without echo
        // cancellation; with it, only once channel 0 was flat silent for a whole second, below).
        if !aec, sqrt(slice[channel]) < Self.silent, best != channel, sqrt(slice[best]) >= Self.silent * 10 {
            let was = channel; channel = best; return "channel \(was) is silent, channel \(best) has sound"
        }
        guard sinceDecision >= Self.slices, window.count >= Self.slices else { return nil }
        sinceDecision = 0
        if aec {
            // Back to the echo-cancelled channel as soon as it carries sound again; away from it only
            // when it was flat silent for the whole second and another channel had sound.
            if channel != 0, level(0, window) >= Self.silent * 10 { let was = channel; channel = 0; return "back from \(was) to channel 0 (echo cancelled)" }
            let other = (1..<n).max { level($0, window) < level($1, window) } ?? 0
            if channel == 0, window.allSatisfy({ sqrt($0[0]) < Self.silent }), other != 0, level(other, window) >= Self.silent * 10 {
                channel = other; return "channel 0 (echo cancelled) was silent for a second, channel \(other) has sound"
            }
            return nil
        }
        let loudest = (0..<n).max { level($0, window) < level($1, window) } ?? channel
        let now = level(channel, window), top = level(loudest, window)
        if loudest != channel, top >= Self.floor, top > now * Self.louder {
            let was = channel; channel = loudest
            return String(format: "channel %d is louder (%.4f against %.4f on channel %d)", loudest, top, now, was)
        }
        return nil
    }
}

/// One opening of the audio: the microphone through AVAudioEngine, or (tests) a recording read
/// out in real time. Opening again makes a new one; buffers of an old one are ignored (`gen`).
@available(macOS 26, *)
private final class AudioIn {
    let gen: Int
    let format: AVAudioFormat     // what arrives
    let mono: AVAudioFormat       // one of its channels (picker.channel)
    let converter: AVAudioConverter
    var engine: AVAudioEngine?
    var aecOn = false
    var macsOwn = false
    var device = AudioDeviceID(0)  // the default input when it was opened
    /// Which channel of a several-channel input is listened to (only the audio thread uses it).
    var picker = ChannelPicker()
    private let lock = NSLock()
    private var shut = false
    var isShut: Bool { lock.withLock { shut } }

    init(gen: Int, format: AVAudioFormat, to target: AVAudioFormat) throws {
        guard format.sampleRate > 0, format.channelCount > 0 else {
            throw SttError(code: "speech_unavailable", description: "No usable microphone input")
        }
        // Voice processing and audio interfaces can expose several channels; the analyzer wants mono:
        // one channel, picked by ChannelPicker (channel 0 to begin with).
        let mono = format.channelCount > 1
            ? AVAudioFormat(commonFormat: format.commonFormat, sampleRate: format.sampleRate, channels: 1, interleaved: false) ?? format
            : format
        guard let converter = AVAudioConverter(from: mono, to: target) else {
            throw SttError(code: "speech_unavailable", description: "No usable microphone input")
        }
        self.gen = gen; self.format = format; self.mono = mono; self.converter = converter
    }

    /// Lets go of the microphone. Stopping an engine can block on a stuck device, so it happens on
    /// another thread; `wait` is how long the caller is willing to wait for it.
    func shutDown(wait: Double = 0) {
        let first = lock.withLock { () -> Bool in let was = shut; shut = true; return !was }
        guard first, let engine else { return }
        let done = DispatchSemaphore(value: 0)
        DispatchQueue.global(qos: .utility).async {
            engine.inputNode.removeTap(onBus: 0)
            engine.stop()
            done.signal()
        }
        if wait > 0 { _ = done.wait(timeout: .now() + wait) }
    }
}

/// What a thread that may outlive its deadline leaves behind (Listener.withDeadline).
private final class DeadlineSlot<T> { let lock = NSLock(); var result: Result<T, Error>?; var givenUp = false }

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
    // The early flush (see the top of the file). It goes `flushLeadMs` before the page's pause is
    // over (the recogniser needs about that long to answer it), and never before `flushMinMs` of
    // quiet, so the short dips inside a word or between words are left alone.
    static let flushSeconds = 1.0
    static let flushLeadMs = 400
    static let flushMinMs = 150
    static let reflushAfter = 0.25        // s: no final text yet this long after a flush: another one
    static let reachSlack = 0.15          // s: the final text may end this much before the last loud buffer
    static let reachGrace = 0.4           // s: after the pause, wait at most this much longer for the text to catch up
    // The microphone's health.
    static let openDeadline = 4.0         // s for AVAudioEngine to start
    static let noAudioSeconds = 2.0       // nothing at all from the microphone this long: open it again
    static let zerosSeconds = 2.0         // only exact zeros from the Mac's own microphone this long: it is off
    static let deviceSettle = 0.4         // s: a change of default microphone sends several notices

    // The flush is silence only, never a finalize: a finalize while the voice may go on drops the
    // words that follow ("send the draft to the team ... tomorrow morning" lost "tomorrow morning"
    // in tests/stt_probe.py, and so did the finalize at the pause that this replaces). `off` is the
    // old way (a finalize at the page's pause), kept for measuring (stt_config flush).
    enum Flush: String { case off, silence }

    /// Tests only (ANTDRIVE_TEST_AUDIO=1): a recording instead of the microphone, handed over in
    /// `chunkMs` pieces at the pace a microphone would deliver them, then `thenQuiet` s of zeros, then nothing at all if `thenStall`
    /// (a microphone that died) or zeros for good. `stuck` makes opening hang: "aec" only with echo
    /// cancellation, "always" every time. No microphone permission is asked and nothing is downloaded.
    struct TestAudio {
        var path: String?
        var chunkMs = 20
        var thenQuiet = 3.0
        var thenStall = false
        var stuck: String?
        static var allowed: Bool { ProcessInfo.processInfo.environment["ANTDRIVE_TEST_AUDIO"] == "1" }
        static func from(_ args: [String: Any]) -> TestAudio? {
            guard allowed, let a = args["test_audio"] as? [String: Any] else { return nil }
            var t = TestAudio()
            t.path = a["path"] as? String
            if let n = a["chunk_ms"] as? NSNumber { t.chunkMs = min(max(n.intValue, 5), 500) }
            if let n = a["then_quiet_s"] as? NSNumber { t.thenQuiet = max(0, n.doubleValue) }
            t.thenStall = (a["then_stall"] as? Bool) ?? false
            t.stuck = a["stuck"] as? String
            return t
        }
    }

    private let lock = NSLock()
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
    private var calibrateFrom = Date()
    private var threshold: Float = 0.02
    private var calibrated = false
    private var speaking = false
    private var lastVoice = Date.distantPast
    private var pendingUtterance = ""   // finalized text not yet sent as stt_utterance
    private var finalizeAsked = false
    private var endpointMs = Listener.defaultEndpointMs

    // Audio positions (seconds of audio given to the analyzer, the flushes' silence included).
    private var analyzerFormat: AVAudioFormat?
    private var fedSeconds = 0.0
    private var voiceEndsAt = 0.0       // where the last loud buffer ended
    private var flushedFor = 0.0        // the voiceEndsAt the last flush was for (none before any voice)
    private var finalReaches = 0.0      // where the final text so far ends
    private var rangesMissing = false   // results without audio times: the reach check is skipped
    private var answeredFor = 0.0       // the voiceEndsAt whose flush a final result came after
    private var lastFinalAt = Date.distantPast
    private var flush = Flush.silence
    private var flushesLeft = 0         // further flushes for this stretch of voice while its text is not final
    private var flushAfterSet: Int?     // stt_config flush_after_ms (measuring)
    private var flushAt = Date.distantPast

    // The audio source and its health.
    private var audio: AudioIn?
    private var audioGen = 0
    private var wantAEC = true
    private var testAudio: TestAudio?
    private var watchdog: DispatchSourceTimer?
    private var lastBufferAt = Date()
    private var signalSeen = false      // any sample other than zero since this opening
    private var zeroRun = 0.0
    private var silentSaid = false
    private var reopenTries = 0
    private var reopenNotBefore = Date.distantPast
    private var deviceWork: DispatchWorkItem?
    private var deviceReopenAt = Date.distantPast
    private var defaultInputBlock: AudioObjectPropertyListenerBlock?
    private var engineObserver: NSObjectProtocol?
    private let micQueue = DispatchQueue(label: "antdrive.stt.mic")

    /// stt_config: change endpointing while listening. `flush` and `flush_after_ms` exist to
    /// measure the early flush (tests/stt_probe.py); `simulate: "device_change"` too, with test audio.
    func configure(endpointMs ms: Int?, flush f: String? = nil, flushAfterMs: Int? = nil, simulate: String? = nil) -> [String: Any] {
        if simulate == "device_change", TestAudio.allowed { defaultInputChanged() }
        return lock.withLock {
            if let ms { endpointMs = min(max(ms, 300), 5000) }
            if let f, let v = Flush(rawValue: f) { flush = v }
            if let flushAfterMs { flushAfterSet = flushAfterMs > 0 ? min(flushAfterMs, 5000) : nil }
            return ["endpoint_ms": endpointMs, "flush": flush.rawValue, "flush_after_ms": flushAfter]
        }
    }

    /// ms of quiet before the flush (under `lock`).
    private var flushAfter: Int { flushAfterSet ?? max(Self.flushMinMs, endpointMs - Self.flushLeadMs) }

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

    func start(localeID: String?, continuous: Bool, aec: Bool, endpointMs: Int? = nil, vocabulary: [String] = [],
               testAudio: TestAudio? = nil) async throws -> [String: Any] {
        if listening { return ["listening": true] }
        if testAudio == nil {
            guard Mic.request() else {
                throw SttError(code: "mic_denied",
                               description: "Microphone access is off for Tact Helper (System Settings > Privacy & Security > Microphone)")
            }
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
        if testAudio != nil {
            // A test never downloads: the model has to be on this Mac already.
            guard await SpeechTranscriber.installedLocales.contains(where: { $0.identifier == locale.identifier }) else {
                throw SttError(code: "speech_unavailable", description: "No speech model installed for \(locale.identifier)")
            }
        } else if await AssetInventory.status(forModules: [transcriber]) != .installed,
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
        let gen = lock.withLock { () -> Int in
            finalText = ""; volatileText = ""; pendingUtterance = ""; finalizeAsked = false
            self.continuous = continuous; muted = false
            self.endpointMs = min(max(endpointMs ?? Self.defaultEndpointMs, 300), 5000)
            calibration = []; calibrated = false; threshold = 0.02; speaking = false; lastVoice = .distantPast
            calibrateFrom = Date()
            fedSeconds = 0; voiceEndsAt = 0; flushedFor = 0; flushesLeft = 0; answeredFor = 0; finalReaches = 0; rangesMissing = false
            analyzerFormat = format; input = cont; self.analyzer = analyzer
            wantAEC = aec; self.testAudio = testAudio
            lastBufferAt = Date(); signalSeen = false; zeroRun = 0; silentSaid = false
            reopenTries = 0; reopenNotBefore = .distantPast
            audioGen += 1
            return audioGen
        }

        let results = Task { [weak self] in
            do {
                for try await r in transcriber.results {
                    guard let self else { return }
                    var text = String(r.text.characters)
                    // A segment after a pause can start with stray ",... ": drop leading punctuation.
                    if r.isFinal { text = String(text.drop { ",.;:…".contains($0) || $0.isWhitespace }) }
                    let (whole, current, ms, reach, voice) = self.lock.withLock { () -> (String, String, Int, Double, Double) in
                        if r.isFinal {
                            self.finalText = Self.join(self.finalText, text); self.volatileText = ""
                            self.pendingUtterance = Self.join(self.pendingUtterance, text); self.finalizeAsked = false
                            let end = r.range.end
                            if end.isNumeric { self.finalReaches = max(self.finalReaches, end.seconds) } else { self.rangesMissing = true }
                            // A final after this voice's flush: the analyzer has heard the silence after the
                            // voice, so it has settled everything before it (its range can still end a little
                            // before the last loud buffer: a breath, a fading last word).
                            if self.flushedFor > 0, self.flushedFor == self.voiceEndsAt { self.answeredFor = self.flushedFor }
                            self.lastFinalAt = Date()
                        } else { self.volatileText = text }
                        return (self.transcript, Self.join(self.pendingUtterance, self.volatileText).trimmingCharacters(in: .whitespacesAndNewlines),
                                self.ms(), self.finalReaches, self.voiceEndsAt)
                    }
                    if r.isFinal {
                        // reach_ms / voice_ms: audio positions; after_flush_ms: how soon it came after a flush.
                        var d: [String: Any] = ["text": text, "ms": ms, "reach_ms": Int(reach * 1000), "voice_ms": Int(voice * 1000)]
                        let sinceFlush = Date().timeIntervalSince(self.lock.withLock { self.flushAt })
                        if sinceFlush < 5 { d["after_flush_ms"] = Int(sinceFlush * 1000) }
                        Out.event("stt_final", d)
                    }
                    // "text" is what is being said now: the words since the last sentence that was handed
                    // over as stt_utterance. It used to be everything since the microphone came on, so with
                    // the microphone left on the live line never got past the first request. "whole" still has it all.
                    if !current.isEmpty { Out.event("stt_partial", ["text": current, "whole": whole, "ms": ms]) }
                }
            } catch {
                log("speech results ended: \(error)")
            }
        }

        try await analyzer.start(inputSequence: stream)
        let opened: AudioIn
        do {
            opened = try await withCheckedThrowingContinuation { c in
                DispatchQueue.global(qos: .userInitiated).async {
                    c.resume(with: Result { try self.openAudio(gen: gen, aec: aec, target: format, test: testAudio) })
                }
            }
        } catch {
            lock.withLock { self.input = nil; self.analyzer = nil; self.testAudio = nil; audioGen += 1 }
            cont.finish()
            await analyzer.cancelAndFinishNow()
            results.cancel()
            throw error
        }

        // stt_stop came while the microphone was opening (it can take seconds now): it wins.
        let current = lock.withLock { () -> Bool in
            guard audioGen == gen else { return false }
            audio = opened; resultsTask = results
            startedAt = Date(); calibrateFrom = startedAt; lastBufferAt = startedAt; listening = true
            return true
        }
        guard current else {
            opened.shutDown()
            cont.finish()
            await analyzer.cancelAndFinishNow()
            results.cancel()
            return ["listening": false, "stopped": true]
        }
        watchDevices(opened)
        startWatchdog()
        if continuous { startEndpointTimer(analyzer) }
        Out.event("stt_state", ["state": "listening", "locale": locale.identifier, "aec": opened.aecOn, "continuous": continuous])
        return ["listening": true, "locale": locale.identifier, "aec": opened.aecOn, "continuous": continuous,
                "endpoint_ms": lock.withLock { self.endpointMs }]
    }

    func stop() async -> [String: Any] {
        let (audio, analyzer, input, results, timer, dog, wasListening) = lock.withLock {
            let taken = (self.audio, self.analyzer, self.input, self.resultsTask, self.timer, self.watchdog, listening)
            self.audio = nil; self.analyzer = nil; self.input = nil; self.resultsTask = nil; self.timer = nil; self.watchdog = nil
            listening = false; testAudio = nil; audioGen += 1
            deviceWork?.cancel(); deviceWork = nil
            return taken
        }
        guard wasListening else { return ["text": ""] }
        timer?.cancel()
        dog?.cancel()
        unwatchDevices()
        audio?.shutDown()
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

    // MARK: opening the audio

    /// Runs `work` on a thread of its own and waits for it `seconds` at most: nil when it took
    /// longer. Work that finishes after that is handed to `late` (to let go of a microphone nobody
    /// waits for any more).
    private static func withDeadline<T>(_ seconds: Double, _ work: @escaping () throws -> T, late: @escaping (T) -> Void) throws -> T? {
        let slot = DeadlineSlot<T>()
        let done = DispatchSemaphore(value: 0)
        Thread.detachNewThread {
            let r = Result { try work() }
            let orphan = slot.lock.withLock { () -> Bool in
                if slot.givenUp { return true }
                slot.result = r; return false
            }
            if orphan, case .success(let v) = r { late(v) }
            done.signal()
        }
        _ = done.wait(timeout: .now() + seconds)
        let r = slot.lock.withLock { () -> Result<T, Error>? in
            if slot.result == nil { slot.givenUp = true }
            return slot.result
        }
        return try r?.get()
    }

    /// Opens the microphone (or the test audio) within the deadline. Blocks: never on the main
    /// thread or the cooperative pool.
    private func openAudio(gen: Int, aec: Bool, target: AVAudioFormat, test: TestAudio?) throws -> AudioIn {
        let attempt = { [weak self] (withAEC: Bool) throws -> AudioIn? in
            guard let self else { return nil }
            return try Self.withDeadline(Self.openDeadline, {
                if let test { return try self.openTestAudio(gen: gen, test, aec: withAEC, target: target) }
                return try self.openMic(gen: gen, aec: withAEC, target: target)
            }, late: { $0.shutDown() })
        }
        if let a = try attempt(aec) { return a }
        // Most often voice processing waiting on a broken output device: once more without it.
        if aec, let a = try attempt(false) {
            log("microphone: the start with echo cancellation hung; listening without it")
            return a
        }
        throw SttError(code: "mic_timeout", description: "The microphone did not start within \(Int(Self.openDeadline)) s (a sound device may be stuck)")
    }

    private func openMic(gen: Int, aec: Bool, target: AVAudioFormat) throws -> AudioIn {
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
        let a = try AudioIn(gen: gen, format: node.outputFormat(forBus: 0), to: target)
        a.engine = engine; a.aecOn = aecOn; a.device = Mic.defaultInput(); a.macsOwn = Mic.isMacsOwn(a.device)
        node.installTap(onBus: 0, bufferSize: 1024, format: a.format) { [weak self] buf, _ in self?.ingest(buf, a) }
        engine.prepare()
        do { try engine.start() } catch {
            node.removeTap(onBus: 0)
            throw SttError(code: "speech_unavailable", description: "Microphone could not start: \(error)")
        }
        return a
    }

    private func openTestAudio(gen: Int, _ t: TestAudio, aec: Bool, target: AVAudioFormat) throws -> AudioIn {
        if t.stuck == "always" || (t.stuck == "aec" && aec) { Thread.sleep(forTimeInterval: Self.openDeadline + 1) }
        let file = try t.path.map { try AVAudioFile(forReading: URL(fileURLWithPath: $0)) }
        let format = file?.processingFormat ?? AVAudioFormat(standardFormatWithSampleRate: 16000, channels: 1)!
        let a = try AudioIn(gen: gen, format: format, to: target)
        a.aecOn = aec; a.macsOwn = true
        let frames = AVAudioFrameCount(max(1, format.sampleRate * Double(t.chunkMs) / 1000))
        Thread.detachNewThread { [weak self] in
            let t0 = Date()
            var played = 0.0, quiet = 0.0
            var fileLeft = file != nil
            while !a.isShut {
                guard let buf = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: frames) else { return }
                if fileLeft, let file {
                    if (try? file.read(into: buf, frameCount: frames)) == nil || buf.frameLength == 0 { fileLeft = false }
                }
                if !fileLeft {
                    if t.thenStall && quiet >= t.thenQuiet { return }   // the microphone died
                    Self.zero(buf, frames)
                    quiet += Double(frames) / format.sampleRate
                }
                played += Double(buf.frameLength) / format.sampleRate
                let due = t0.addingTimeInterval(played).timeIntervalSinceNow
                if due > 0 { Thread.sleep(forTimeInterval: due) }
                guard let self else { return }
                self.ingest(buf, a)
            }
        }
        return a
    }

    private static func zero(_ buf: AVAudioPCMBuffer, _ frames: AVAudioFrameCount) {
        buf.frameLength = frames
        for b in UnsafeMutableAudioBufferListPointer(buf.mutableAudioBufferList) {
            if let p = b.mData { memset(p, 0, Int(b.mDataByteSize)) }
        }
    }

    // MARK: the microphone's health

    private func startWatchdog() {
        let t = DispatchSource.makeTimerSource(queue: micQueue)
        t.schedule(deadline: .now() + 0.25, repeating: 0.25)
        t.setEventHandler { [weak self] in
            guard let self else { return }
            let now = Date()
            let stalled = self.lock.withLock {
                self.listening && now.timeIntervalSince(self.lastBufferAt) >= Self.noAudioSeconds && now >= self.reopenNotBefore
            }
            if stalled { self.reopen(why: "no_audio") }
        }
        t.resume()
        lock.withLock { watchdog = t }
    }

    /// Opens the audio again and keeps the transcript: nothing came from the microphone for a while,
    /// or the default microphone changed. On micQueue.
    private func reopen(why: String) {
        let taken = lock.withLock { () -> (AudioIn?, Int, Bool, AVAudioFormat?, TestAudio?)? in
            guard listening else { return nil }
            audioGen += 1
            let old = audio; audio = nil
            // A test's "device" comes back as plain quiet, not the file again.
            if testAudio != nil { testAudio = TestAudio(path: nil, chunkMs: testAudio!.chunkMs, thenQuiet: 0, thenStall: false, stuck: nil) }
            // Another device has another noise floor.
            calibration = []; calibrated = false; calibrateFrom = Date(); speaking = false
            signalSeen = false; zeroRun = 0; lastBufferAt = Date()
            return (old, audioGen, wantAEC, analyzerFormat, testAudio)
        }
        guard let (old, gen, aec, target, test) = taken, let target else { return }
        Out.event("stt_state", ["state": "restarting", "why": why])
        unwatchDevices()
        old?.shutDown(wait: 1)
        do {
            let a = try openAudio(gen: gen, aec: aec, target: target, test: test)
            // Each try in a row waits longer for the next (2, 4, 8, 15 s): a Mac whose microphone opens
            // but never sends anything is not opened again every 2 s. Sound arriving resets it (ingest).
            let tries = lock.withLock { () -> Int? in
                guard listening, audioGen == gen else { return nil }
                audio = a; lastBufferAt = Date()
                reopenTries += 1; reopenNotBefore = Date().addingTimeInterval(min(15, 2 * pow(2, Double(reopenTries - 1))))
                return reopenTries
            }
            guard let tries else { a.shutDown(); return }
            watchDevices(a)
            log("microphone opened again (\(why))")
            Out.event("stt_state", ["state": "listening", "aec": a.aecOn, "restarted": why, "continuous": lock.withLock { continuous }])
            if why == "no_audio", tries >= 3 { Out.event("stt_state", ["state": "no_input", "why": "no_audio"]) }
        } catch {
            let wait = lock.withLock { () -> Double in
                reopenTries += 1
                let w = min(15, 2 * pow(2, Double(reopenTries - 1)))
                reopenNotBefore = Date().addingTimeInterval(w); lastBufferAt = Date()
                return w
            }
            log("microphone could not be opened again (\(why)): \(error); next try in \(Int(wait)) s")
            Out.event("stt_state", ["state": "no_input", "why": "restart_failed", "message": "\(error)"])
        }
    }

    /// Follows the default microphone: CoreAudio says when it changes, and the engine says when
    /// its configuration did (it stops then).
    private func watchDevices(_ a: AudioIn) {
        guard let engine = a.engine else { return }   // test audio has no device
        var where_ = AudioObjectPropertyAddress(mSelector: kAudioHardwarePropertyDefaultInputDevice,
                                                mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
        let block: AudioObjectPropertyListenerBlock = { [weak self] _, _ in self?.defaultInputChanged() }
        let added = AudioObjectAddPropertyListenerBlock(AudioObjectID(kAudioObjectSystemObject), &where_, micQueue, block) == noErr
        let observer = NotificationCenter.default.addObserver(forName: .AVAudioEngineConfigurationChange, object: engine, queue: nil) {
            [weak self] _ in self?.defaultInputChanged()
        }
        lock.withLock { if added { defaultInputBlock = block }; engineObserver = observer }
    }

    private func unwatchDevices() {
        let (block, observer) = lock.withLock { () -> (AudioObjectPropertyListenerBlock?, NSObjectProtocol?) in
            defer { defaultInputBlock = nil; engineObserver = nil }
            return (defaultInputBlock, engineObserver)
        }
        if let block {
            var where_ = AudioObjectPropertyAddress(mSelector: kAudioHardwarePropertyDefaultInputDevice,
                                                    mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
            AudioObjectRemovePropertyListenerBlock(AudioObjectID(kAudioObjectSystemObject), &where_, micQueue, block)
        }
        if let observer { NotificationCenter.default.removeObserver(observer) }
    }

    private func defaultInputChanged() {
        let work = DispatchWorkItem { [weak self] in
            guard let self else { return }
            // Only for a microphone other than the one open, or an engine that stopped: an engine just
            // opened can report its own configuration settling. (Test audio has no device: always.)
            if let a = self.lock.withLock({ self.audio }), let engine = a.engine,
               engine.isRunning, Mic.defaultInput() == a.device { return }
            // At most one reopen for a device change every 3 s (a Bluetooth headset switching
            // profiles can send a burst of changes): a later one waits for its turn.
            let early = self.lock.withLock { self.deviceReopenAt.addingTimeInterval(3).timeIntervalSinceNow }
            if early > 0 { self.micQueue.asyncAfter(deadline: .now() + early) { [weak self] in self?.defaultInputChanged() }; return }
            self.lock.withLock { self.deviceReopenAt = Date() }
            self.reopen(why: "device_changed")
        }
        let go = lock.withLock { () -> Bool in
            guard listening else { return false }
            deviceWork?.cancel(); deviceWork = work
            return true
        }
        if go { micQueue.asyncAfter(deadline: .now() + Self.deviceSettle, execute: work) }
    }

    // MARK: levels and endpointing

    /// Every buffer of audio, from the microphone's tap or the test player.
    private func ingest(_ buf: AVAudioPCMBuffer, _ a: AudioIn) {
        let now = Date()
        if let why = a.picker.note(buf, aec: a.aecOn) { log("microphone: listening to channel \(a.picker.channel) of \(a.format.channelCount): \(why)") }
        let channel = a.picker.channel
        let rms = Self.rms(buf, channel: channel)
        var state: [String: Any]?
        let use = lock.withLock { () -> Bool in
            // (An open given up on that still finished has the same gen until it is let go: not it.)
            guard a.gen == audioGen, audio == nil || audio === a else { return false }
            lastBufferAt = now   // (before the mute check: muted is not dead)
            if reopenTries > 0 { reopenTries = 0; reopenNotBefore = .distantPast }
            if !signalSeen {
                if rms > 0 {
                    signalSeen = true
                    if silentSaid { silentSaid = false; state = ["state": "listening", "aec": a.aecOn] }
                } else {
                    zeroRun += Double(buf.frameLength) / a.format.sampleRate
                    if a.macsOwn, zeroRun >= Self.zerosSeconds, !silentSaid { silentSaid = true; state = ["state": "no_input", "why": "silent"] }
                }
            }
            return !muted
        }
        if let state {
            log(state["why"] != nil ? "microphone: only zeros (switched off or lid closed?)" : "microphone: sound again")
            Out.event("stt_state", state)
        }
        guard use else { return }
        levelEvent(rms)
        let src = a.format.channelCount > 1 ? Self.oneChannel(buf, channel, a.mono) : buf
        guard let src, let target = lock.withLock({ analyzerFormat }) else { return }
        let cap = AVAudioFrameCount(Double(src.frameLength) * target.sampleRate / a.format.sampleRate) + 16
        guard let out = AVAudioPCMBuffer(pcmFormat: target, frameCapacity: cap) else { return }
        var fed = false
        var err: NSError?
        a.converter.convert(to: out, error: &err) { _, status in
            if fed { status.pointee = .noDataNow; return nil }
            fed = true
            status.pointee = .haveData
            return src
        }
        if err == nil, out.frameLength > 0 { give(out) }
        track(rms, now)
        flushIfDue(now)
    }

    /// Into the analyzer, counting where the audio is; returns the audio position after it.
    @discardableResult
    private func give(_ buf: AVAudioPCMBuffer) -> Double {
        let (cont, at) = lock.withLock { () -> (AsyncStream<AnalyzerInput>.Continuation?, Double) in
            guard let input, let f = analyzerFormat else { return (nil, fedSeconds) }
            fedSeconds += Double(buf.frameLength) / f.sampleRate
            return (input, fedSeconds)
        }
        cont?.yield(AnalyzerInput(buffer: buf))
        return at
    }

    /// After a moment of quiet: a second of silence for the recogniser, once for each stretch of
    /// voice, and up to twice more, `reflushAfter` apart, while its text is still not final (a
    /// second of silence is sometimes not enough). Runs in the audio's own order, after a buffer.
    private func flushIfDue(_ now: Date) {
        let (go, format) = lock.withLock { () -> (Bool, AVAudioFormat?) in
            guard continuous, calibrated, !muted, flush == .silence, voiceEndsAt > 0 else { return (false, nil) }
            let quietMs = now.timeIntervalSince(lastVoice) * 1000
            if voiceEndsAt > flushedFor, quietMs >= Double(flushAfter) {
                flushedFor = voiceEndsAt; flushAt = now; flushesLeft = 2
                return (true, analyzerFormat)
            }
            if flushesLeft > 0, !volatileText.isEmpty, now.timeIntervalSince(flushAt) >= Self.reflushAfter {
                flushesLeft -= 1; flushAt = now
                return (true, analyzerFormat)
            }
            return (false, nil)
        }
        guard go, let format else { return }
        let frames = AVAudioFrameCount(format.sampleRate * Self.flushSeconds)
        guard let quiet = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: frames) else { return }
        Self.zero(quiet, frames)
        give(quiet)
    }

    private static func rms(_ buf: AVAudioPCMBuffer, channel: Int = 0) -> Float {
        let c = channel < Int(buf.format.channelCount) && !buf.format.isInterleaved ? channel : 0
        guard let ch = buf.floatChannelData?[c], buf.frameLength > 0 else { return 0 }
        var sum: Float = 0
        for i in 0..<Int(buf.frameLength) { sum += ch[i] * ch[i] }
        return sqrt(sum / Float(buf.frameLength))
    }

    private static func oneChannel(_ buf: AVAudioPCMBuffer, _ channel: Int, _ mono: AVAudioFormat) -> AVAudioPCMBuffer? {
        let c = channel < Int(buf.format.channelCount) && !buf.format.isInterleaved ? channel : 0
        guard let src = buf.floatChannelData?[c], let out = AVAudioPCMBuffer(pcmFormat: mono, frameCapacity: buf.frameLength),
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
    private func track(_ rms: Float, _ now: Date) {
        var fire = false
        lock.withLock {
            guard continuous else { return }
            if !calibrated {
                calibration.append(rms)
                if now.timeIntervalSince(calibrateFrom) >= Self.calibrationSeconds, !calibration.isEmpty {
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
                voiceEndsAt = fedSeconds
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

    /// Every 25 ms: once the quiet fits the text and the final text has caught up with the voice,
    /// emit the sentence. (If the text is still not final long after the pause, ask the analyzer for it.)
    private func startEndpointTimer(_ analyzer: SpeechAnalyzer) {
        let t = DispatchSource.makeTimerSource(queue: DispatchQueue(label: "antdrive.stt.endpoint"))
        t.schedule(deadline: .now() + 0.025, repeating: 0.025)
        t.setEventHandler { [weak self] in
            guard let self else { return }
            let now = Date()
            var askFinalize = false
            var utterance: String?
            self.lock.withLock {
                guard self.calibrated, !self.muted, !self.speaking else { return }
                let quietFor = now.timeIntervalSince(self.lastVoice)
                // The old way (flush off): a finalize at the page's pause. With the flush, a finalize can
                // drop words said right after it, so only where it is needed and as late as possible:
                // unfinished text the analyzer holds back however much silence follows ("... from the"),
                // just before its 1.7x wait is over; anything else only if still not final 1.5 s later.
                let base = Double(self.endpointMs) / 1000
                let heldWait = Self.wait(after: Self.join(self.pendingUtterance, self.volatileText), base: self.endpointMs)
                let finalizeAt = self.flush == .off ? base : (heldWait > base ? heldWait - 0.15 : base + 1.5)
                if quietFor >= finalizeAt, !self.volatileText.isEmpty, !self.finalizeAsked {
                    self.finalizeAsked = true; askFinalize = true
                }
                let pending = self.pendingUtterance.trimmingCharacters(in: .whitespacesAndNewlines)
                guard self.volatileText.isEmpty, !pending.isEmpty else { return }
                let need = Self.wait(after: pending, base: self.endpointMs)
                let caughtUp = self.rangesMissing || self.finalReaches + Self.reachSlack >= self.voiceEndsAt
                    || (self.answeredFor == self.voiceEndsAt && now.timeIntervalSince(self.lastFinalAt) >= 0.06)
                if quietFor >= need, caughtUp || quietFor >= need + Self.reachGrace {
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
