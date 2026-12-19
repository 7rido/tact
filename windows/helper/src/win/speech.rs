//! Tact's spoken replies with Windows' own voices (SAPI 5). A speech thread owns the voice; speak
//! returns at once and speak_start / speak_done events follow, as on the Mac.

use crate::out::event;
use serde_json::{json, Value};
use std::sync::atomic::{AtomicBool, Ordering};
use std::sync::mpsc::{channel, Sender};
use std::sync::{Mutex, OnceLock};
use windows::core::{HSTRING, PCWSTR};
use windows::Win32::Media::Speech::*;
use windows::Win32::System::Com::{CoCreateInstance, CLSCTX_ALL};

enum Msg { Say { text: String, rate: Option<f64>, volume: Option<f64> } }

static TX: OnceLock<Mutex<Sender<Msg>>> = OnceLock::new();
static SPEAKING: AtomicBool = AtomicBool::new(false);
static STOP: AtomicBool = AtomicBool::new(false);

fn sender() -> &'static Mutex<Sender<Msg>> {
    TX.get_or_init(|| {
        let (tx, rx) = channel::<Msg>();
        std::thread::spawn(move || unsafe {
            super::thread_init();
            let voice: ISpVoice = match CoCreateInstance(&SpVoice, None, CLSCTX_ALL) {
                Ok(v) => v,
                Err(e) => { crate::log(&format!("speech: no voice ({e})")); return; }
            };
            for m in rx {
                let Msg::Say { text, rate, volume } = m;
                STOP.store(false, Ordering::SeqCst);
                // The page's rate is 0.5 for normal (the Mac's scale); SAPI's is -10..10 with 0 normal.
                if let Some(r) = rate { let _ = voice.SetRate(((r - 0.5) * 20.0).round().clamp(-10.0, 10.0) as i32); }
                if let Some(v) = volume { let _ = voice.SetVolume((v * 100.0).round().clamp(0.0, 100.0) as u16); }
                let h = HSTRING::from(text.as_str());
                SPEAKING.store(true, Ordering::SeqCst);
                event("speak_start", json!({}));
                let started = voice.Speak(PCWSTR(h.as_ptr()), (SPF_ASYNC.0 | SPF_IS_NOT_XML.0) as u32, None).is_ok();
                let mut finished = started;
                if started {
                    loop {
                        if STOP.load(Ordering::SeqCst) {
                            let _ = voice.Speak(PCWSTR::null(), SPF_PURGEBEFORESPEAK.0 as u32, None);
                            finished = false;
                            break;
                        }
                        let _ = voice.WaitUntilDone(100);
                        let mut st = SPVOICESTATUS::default();
                        if voice.GetStatus(&mut st, std::ptr::null_mut()).is_err() || st.dwRunningState == SPRS_DONE.0 as u32 { break; }
                    }
                }
                SPEAKING.store(false, Ordering::SeqCst);
                event("speak_done", json!({ "finished": finished }));
            }
        });
        Mutex::new(tx)
    })
}

pub fn speak(text: &str, _voice: Option<&str>, rate: Option<f64>, volume: Option<f64>) -> Value {
    if SPEAKING.load(Ordering::SeqCst) { STOP.store(true, Ordering::SeqCst); }
    let _ = sender().lock().unwrap_or_else(|e| e.into_inner()).send(Msg::Say { text: text.chars().take(2000).collect(), rate, volume });
    json!({ "voice": { "name": "Windows default voice", "id": "default", "quality": "default", "language": "" } })
}

pub fn speak_stop() -> bool {
    let was = SPEAKING.load(Ordering::SeqCst);
    STOP.store(true, Ordering::SeqCst);
    was
}

/// Picking a voice isn't built yet: the person's default Windows voice is used (Settings > Time & language > Speech).
pub fn voices() -> Vec<Value> {
    vec![json!({ "name": "Windows default voice", "id": "default", "quality": "default", "language": "" })]
}
