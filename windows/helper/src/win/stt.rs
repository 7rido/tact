//! Voice input with Windows' own speech recognition (Windows.Media.SpeechRecognition).
//!
//! Its free-form dictation needs "Online speech recognition" switched on in Settings > Privacy &
//! security > Speech (Windows then sends the audio to Microsoft, unlike the Mac's on-device
//! recogniser). When it's off, stt_start fails with a message that says exactly that.
//!
//! Events, as the Mac helper sends them: stt_state, stt_partial {text, whole}, stt_utterance {text}, stt_level {rms}.

use crate::out::event;
use serde_json::{json, Value};
use std::sync::Mutex;
use std::time::Instant;
use windows::core::HSTRING;
use windows::Foundation::TypedEventHandler;
use windows::Globalization::Language;
use windows::Media::SpeechRecognition::*;

struct Session { rec: SpeechRecognizer, whole: String, muted: bool, started: Instant, gen: u64 }
static GEN: std::sync::atomic::AtomicU64 = std::sync::atomic::AtomicU64::new(0);
// The recogniser is an agile WinRT object; it is only touched under this lock.
unsafe impl Send for Session {}
static CURRENT: Mutex<Option<Session>> = Mutex::new(None);

fn cur() -> std::sync::MutexGuard<'static, Option<Session>> { CURRENT.lock().unwrap_or_else(|e| e.into_inner()) }

pub fn stt_locales() -> Value {
    let list: Vec<String> = SpeechRecognizer::SupportedTopicLanguages().ok()
        .map(|v| v.into_iter().filter_map(|l| l.LanguageTag().ok().map(|t| t.to_string())).collect()).unwrap_or_default();
    json!({ "locales": list, "installed": list })
}

const PRIVACY: u32 = 0x80045509; // "the speech privacy policy was not accepted"

pub fn stt_start(args: &Value) -> Result<Value, (String, String)> {
    stop_inner();
    let fail = |e: windows::core::Error| -> (String, String) {
        if e.code().0 as u32 == PRIVACY {
            ("speech_unavailable".into(), "voice input on Windows needs \"Online speech recognition\" turned on: Settings > Privacy & security > Speech".into())
        } else if e.code().0 as u32 == 0x80070005 {
            ("speech_unavailable".into(), "Windows won't let Tact use the microphone: Settings > Privacy & security > Microphone, allow desktop apps".into())
        } else { ("speech_unavailable".into(), format!("Windows speech recognition didn't start: {e}")) }
    };
    let rec = match args["locale"].as_str() {
        Some(l) => SpeechRecognizer::Create(&Language::CreateLanguage(&HSTRING::from(l)).map_err(fail)?).map_err(fail)?,
        None => SpeechRecognizer::new().map_err(fail)?,
    };
    // Free-form dictation (the default constraint when none is added).
    let compiled = rec.CompileConstraintsAsync().map_err(fail)?.get().map_err(fail)?;
    if compiled.Status().map_err(fail)? != SpeechRecognitionResultStatus::Success {
        return Err(("speech_unavailable".into(), format!("Windows couldn't set up dictation ({:?})", compiled.Status().ok())));
    }
    rec.HypothesisGenerated(&TypedEventHandler::new(|_, a: windows::core::Ref<SpeechRecognitionHypothesisGeneratedEventArgs>| {
        if let Some(a) = a.as_ref() {
            let text = a.Hypothesis()?.Text()?.to_string();
            let g = cur();
            if let Some(s) = g.as_ref().filter(|s| !s.muted) {
                let whole = format!("{} {}", s.whole, text).trim().to_string();
                event("stt_partial", json!({ "text": text, "whole": whole, "ms": s.started.elapsed().as_millis() as u64 }));
            }
        }
        Ok(())
    })).map_err(fail)?;
    let session = rec.ContinuousRecognitionSession().map_err(fail)?;
    session.ResultGenerated(&TypedEventHandler::new(|_, a: windows::core::Ref<SpeechContinuousRecognitionResultGeneratedEventArgs>| {
        if let Some(a) = a.as_ref() {
            let r = a.Result()?;
            if r.Status()? == SpeechRecognitionResultStatus::Success {
                let text = r.Text()?.to_string();
                let mut g = cur();
                if let Some(s) = g.as_mut().filter(|s| !s.muted && !text.is_empty()) {
                    s.whole = format!("{} {}", s.whole, text).trim().to_string();
                    let ms = s.started.elapsed().as_millis() as u64;
                    drop(g);
                    event("stt_utterance", json!({ "text": text, "ms": ms }));
                }
            }
        }
        Ok(())
    })).map_err(fail)?;
    session.Completed(&TypedEventHandler::new(|_, _a: windows::core::Ref<SpeechContinuousRecognitionCompletedEventArgs>| {
        event("stt_state", json!({ "state": "idle" }));
        Ok(())
    })).map_err(fail)?;
    session.StartAsync().map_err(fail)?.get().map_err(fail)?;
    let locale = rec.CurrentLanguage().and_then(|l| l.LanguageTag()).map(|t| t.to_string()).unwrap_or_default();
    let gen = GEN.fetch_add(1, std::sync::atomic::Ordering::SeqCst) + 1;
    *cur() = Some(Session { rec, whole: String::new(), muted: false, started: Instant::now(), gen });
    std::thread::spawn(move || meter(gen));
    let continuous = args["continuous"].as_bool().unwrap_or(false);
    event("stt_state", json!({ "state": "listening", "locale": locale, "aec": false, "continuous": continuous }));
    // aec false: Windows' recogniser doesn't cancel Tact's own voice, so the page pauses listening while it speaks.
    Ok(json!({ "listening": true, "locale": locale, "aec": false, "on_device": false }))
}

/// stt_level {rms}, about 10 a second while listening, as the Mac helper sends it (its RMS x 4,
/// at most 1): it drives the floating button's voice ring and waveform, and the panel's meter.
/// Windows' own meter on the default microphone gives the peak, about 3x the RMS of speech.
fn meter(gen: u64) {
    use windows::Win32::Media::Audio::{eCapture, eCommunications, IMMDeviceEnumerator, MMDeviceEnumerator};
    use windows::Win32::Media::Audio::Endpoints::IAudioMeterInformation;
    use windows::Win32::System::Com::{CoCreateInstance, CoInitializeEx, CLSCTX_ALL, COINIT_MULTITHREADED};
    unsafe {
        let _ = CoInitializeEx(None, COINIT_MULTITHREADED);
        let Ok(en) = CoCreateInstance::<_, IMMDeviceEnumerator>(&MMDeviceEnumerator, None, CLSCTX_ALL) else { return };
        // The recogniser listens on the communications microphone (the default one when none is set).
        let Ok(dev) = en.GetDefaultAudioEndpoint(eCapture, eCommunications) else { return };
        let Ok(m) = dev.Activate::<IAudioMeterInformation>(CLSCTX_ALL, None) else { return };
        loop {
            std::thread::sleep(std::time::Duration::from_millis(100));
            let muted = match cur().as_ref() { Some(s) if s.gen == gen => s.muted, _ => return };
            let peak = if muted { 0.0 } else { m.GetPeakValue().unwrap_or(0.0) as f64 };
            event("stt_level", json!({ "rms": ((peak * 1.33).min(1.0) * 1000.0).round() / 1000.0 }));
        }
    }
}

pub fn stt_mute(on: bool) {
    if let Some(s) = cur().as_mut() { s.muted = on; }
    event("stt_state", json!({ "state": if on { "muted" } else { "listening" } }));
}

fn stop_inner() -> String {
    let s = cur().take();
    match s {
        Some(s) => {
            if let Ok(sess) = s.rec.ContinuousRecognitionSession() { let _ = sess.StopAsync().and_then(|op| op.get()); }
            let _ = s.rec.Close();
            s.whole
        }
        None => String::new(),
    }
}

pub fn stt_stop() -> Value {
    let text = stop_inner();
    event("stt_state", json!({ "state": "idle" }));
    json!({ "text": text })
}
