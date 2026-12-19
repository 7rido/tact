//! A stand-in for the Windows backend, so the shared parts (dispatch, batch rules, key safety,
//! model calls) can be built and run on a Mac. It pretends there is one 1920x1080 screen with a
//! window holding two buttons, and records the input it would have sent (TACT_STUB_LOG).

use crate::{batch, keys, Element, State};
use serde_json::{json, Value};
use std::collections::HashMap;
use std::sync::Mutex;

static CREDS: Mutex<Option<HashMap<String, String>>> = Mutex::new(None);

pub fn init_process() {}
pub fn thread_init() {}
pub fn claim_instance() -> bool { true }
pub fn start_guard(_s: std::sync::Arc<State>) {}
/// No screen in the stand-in: the live stream is never started (watch answers "not watching").
pub fn start_stream(s: std::sync::Arc<State>) { s.live.stop(); }
pub fn permissions() -> Value { json!({ "accessibility": true, "screen_recording": true, "input_monitoring": true, "microphone": null }) }
pub fn screen_main() -> Value { json!({ "width": 1920.0, "height": 1080.0, "scale": 1.0 }) }
pub fn screen_reader_on() -> bool { false }
pub fn a11y_state() -> Value { json!({ "voiceover": false, "reduce_motion": false, "increase_contrast": false, "reduce_transparency": false, "switch_control": false }) }
pub fn session_state() -> Value { json!({ "locked": false, "on_console": true, "display_asleep": false }) }

fn note(s: String) { crate::log(&format!("stub: {s}")); }

pub fn observe(args: &Value, state: &State) -> Result<Value, String> {
    if !state.private.allows(Some("standin.exe")) {
        let mut look = state.look.lock().unwrap();
        look.frame_id += 1; look.elements = vec![]; look.has_observation = true;
        return Ok(json!({ "frame_id": look.frame_id, "changed": true, "screen": screen_main(), "display": null,
            "app": { "name": "(private: not shared)", "bundle_id": "", "pid": 0, "private": true }, "window": null, "image": null,
            "changed_region": null, "elements": [], "focused_element": null, "elements_hash": "", "texts": [], "seen": [], "film": [], "clip": null,
            "map": { "origin": [0.0, 0.0], "to_screen": 1.0 }, "timings_ms": { "capture": 0, "ax": 0, "shot": 0, "ocr": 0, "total": 0 } }));
    }
    let els = vec![
        Element { id: "e1".into(), role: "Button".into(), label: "Café … press me".into(), value: None, frame: [100.0, 100.0, 80.0, 30.0], disabled: false, focused: false },
        Element { id: "e3".into(), role: "Button".into(), label: "Send".into(), value: None, frame: [300.0, 100.0, 60.0, 30.0], disabled: false, focused: false },
        Element { id: "e2".into(), role: "TextField".into(), label: "Name".into(), value: Some(String::new()), frame: [100.0, 150.0, 200.0, 24.0], disabled: false, focused: true },
    ];
    let max_side = args["max_side"].as_f64().unwrap_or(1280.0);
    let k = if max_side > 0.0 { 1920.0 / max_side.min(1920.0) } else { 1.0 };
    let mut look = state.look.lock().unwrap();
    look.frame_id += 1;
    look.elements = els.clone();
    look.has_observation = true;
    if max_side > 0.0 { look.origin = (0.0, 0.0); look.to_screen = k; look.map_from_image = true; }
    let hash = batch::elements_hash(&els);
    look.last_hash = hash.clone();
    Ok(json!({
        "frame_id": look.frame_id, "changed": true, "screen": screen_main(),
        "display": { "id": 1, "x": 0, "y": 0, "width": 1920, "height": 1080, "scale": 1.0, "main": true },
        "app": { "name": "Stand-in", "bundle_id": "standin.exe", "pid": 1 },
        "window": { "title": "Stand-in window", "frame": [0, 0, 800, 600] },
        "image": if max_side > 0.0 { json!({ "path": null, "b64": null, "width": (1920.0 / k) as u32, "height": (1080.0 / k) as u32, "to_screen": k, "origin": [0.0, 0.0] }) } else { Value::Null },
        "changed_region": null, "elements": els.iter().map(Element::json).collect::<Vec<_>>(), "focused_element": "e2",
        "elements_hash": hash, "texts": ["Hello"], "seen": [], "film": [], "clip": null,
        "map": { "origin": [0.0, 0.0], "to_screen": look.to_screen }, "timings_ms": { "capture": 0, "ax": 0, "shot": 0, "ocr": 0, "total": 0 },
    }))
}

/// The stand-in's one app (private mode tests).
pub fn front_exe() -> Option<String> { Some("standin.exe".into()) }
pub fn exe_at(_p: (f64, f64)) -> Option<String> { Some("standin.exe".into()) }
pub fn cursor_point() -> (f64, f64) { (0.0, 0.0) }
pub fn window_list() -> Value { json!([]) }
/// The stand-in has no hooks; tests feed it with debug_demo_input (see main.rs).
pub fn record(on: bool) -> Result<bool, String> { Ok(crate::recorder::set(on)) }
pub fn app_exe(name: &str) -> Option<String> { let n = name.trim().to_lowercase(); (!n.is_empty()).then(|| if n.contains('.') { n } else { format!("{n}.exe") }) }

pub fn zoom(_args: &Value, _s: &State) -> Result<Value, String> { Err("no screen in the stand-in".into()) }

pub fn perform(name: &str, a: &Value, state: &State) -> Result<Option<Value>, String> {
    match name {
        "left_click" | "right_click" | "double_click" | "triple_click" | "middle_click" | "mouse_move" => {
            let p = batch::resolve(a, state)?; note(format!("{name} at {p:?}"));
            // As the Windows helper reports a click for Tact.exe to draw its ripple (win/input.rs fx).
            if name != "mouse_move" && std::env::var("TACT_DRAWS_PILL").as_deref() == Ok("1") { crate::out::event("fx", serde_json::json!({ "ripple": [p.0.round(), p.1.round()] })); }
            Ok(None)
        }
        "key" | "hold_key" => {
            let c = keys::parse(a["text"].as_str().ok_or("key needs text")?)?;
            if let Some(why) = keys::refuse(&c) { return Err(why); }
            note(format!("key {c:?}")); Ok(None)
        }
        "type" => { note(format!("type {:?}", a["text"])); Ok(None) }
        "wait" => { batch::sleep_unless_aborted((a["duration"].as_f64().unwrap_or(1.0) * 1000.0) as u64, state); Ok(None) }
        "open_url" => { crate::win_rules::check_url(a["url"].as_str().unwrap_or(""))?; Ok(Some(json!({ "front": "Browser", "front_ok": true }))) }
        "open_app" => { let n = a["name"].as_str().ok_or("open_app needs name")?; if !crate::win_rules::startable(&crate::win_rules::app_alias(n).1) { return Err(format!("\"{n}\" isn't something Tact starts")); } Ok(Some(json!({ "front": crate::win_rules::app_alias(n).0, "front_ok": true, "resolved": n }))) }
        "files" => crate::files::perform(a, state.private.is_on()).map(Some),
        _ => Err(format!("unknown action {name}")),
    }
}

pub fn cred_get(acct: &str) -> Option<String> { CREDS.lock().unwrap().as_ref()?.get(acct).cloned() }
pub fn cred_set(acct: &str, v: &str, _label: &str) -> bool { CREDS.lock().unwrap().get_or_insert_with(HashMap::new).insert(acct.into(), v.into()); true }
pub fn cred_delete(acct: &str) -> bool { if let Some(m) = CREDS.lock().unwrap().as_mut() { m.remove(acct); } true }
pub fn key_prompt(_p: &str, _n: &str, _h: &str) -> String { "cancelled".into() }

pub fn stt_locales() -> Value { json!({ "locales": [], "installed": [] }) }
pub fn stt_start(_a: &Value) -> Result<Value, (String, String)> { Err(("speech_unavailable".into(), "no microphone in the stand-in".into())) }
pub fn stt_mute(_on: bool) {}
pub fn stt_stop() -> Value { json!({ "text": "" }) }
pub fn speak(_t: &str, _v: Option<&str>, _r: Option<f64>, _vol: Option<f64>) -> Value {
    crate::out::event("speak_start", json!({}));
    crate::out::event("speak_done", json!({ "finished": true }));
    json!({ "voice": null })
}
pub fn speak_stop() -> bool { false }
pub fn voices() -> Vec<Value> { vec![] }
