//! One batch of actions, with the same rules as the Mac helper (Hands.runBatch):
//! stop at the first failure (later steps answer NOT_EXECUTED), a `screenshot` step ends the batch,
//! and the abort flag (Esc twice, the person taking over, or `abort`) is checked before every step.

use crate::{backend, State, NOT_EXECUTED};
use serde_json::{json, Value};
use std::sync::atomic::Ordering;
use std::time::{Duration, Instant};

pub fn run(actions: &[Value], settle_ms: u64, state: &State) -> Value {
    let mut results = Vec::new();
    let mut stopped: Value = Value::Null;
    for (index, a) in actions.iter().enumerate() {
        if !stopped.is_null() {
            results.push(json!({ "index": index, "ok": false, "error": NOT_EXECUTED, "ms": 0 }));
            continue;
        }
        if state.abort.load(Ordering::SeqCst) {
            results.push(json!({ "index": index, "ok": false, "error": "stopped", "ms": 0 }));
            stopped = json!("aborted");
            continue;
        }
        let name = a["action"].as_str().unwrap_or("");
        if name == "screenshot" {
            results.push(json!({ "index": index, "ok": true, "ms": 0 }));
            stopped = json!("screenshot");
            continue;
        }
        let t = Instant::now();
        let outcome = match private_check(name, a, state) { Err(e) => Err(e), Ok(()) => backend::perform(name, a, state) };
        match outcome {
            Ok(output) => {
                let mut r = json!({ "index": index, "ok": true, "ms": t.elapsed().as_millis() as u64, "move_ms": 0 });
                if let Some(Value::Object(o)) = output {
                    if name == "open_app" || name == "open_url" { for (k, v) in o { r[k] = v; } } else { r["output"] = Value::Object(o); }
                } else if let Some(v) = output { r["output"] = v; }
                // Settle: as soon as the screen is still (live stream), else a fixed pause.
                if name != "wait" && name != "cursor_position" {
                    let abort = || state.abort.load(Ordering::SeqCst);
                    let waited = if state.live.running() { state.live.wait_settled(Duration::from_millis(settle_ms.max(1500).min(5000)), &abort) } else { None };
                    let ms = waited.unwrap_or_else(|| { let ms = settle_ms.clamp(60, 1500); sleep_unless_aborted(ms, state); ms });
                    r["settle_ms"] = json!(ms);
                }
                results.push(r);
            }
            Err(e) => {
                results.push(json!({ "index": index, "ok": false, "error": e, "ms": t.elapsed().as_millis() as u64 }));
                stopped = json!("error");
            }
        }
        crate::log(&format!("act #{index} {name} -> {}", results.last().map(|r| r["ok"].clone()).unwrap_or_default()));
    }
    let executed = results.iter().filter(|r| r["ok"] == json!(true)).count();
    json!({ "executed": executed, "results": results, "stopped": stopped })
}

pub fn sleep_unless_aborted(ms: u64, state: &State) {
    let end = Instant::now() + std::time::Duration::from_millis(ms);
    while Instant::now() < end {
        if state.abort.load(Ordering::SeqCst) { return; }
        std::thread::sleep(std::time::Duration::from_millis(15));
    }
}

/// An action's target as a screen point: `element` ("e12") from the last look, or `coordinate`
/// in pixels of the last picture.
pub fn resolve(a: &Value, state: &State) -> Result<(f64, f64), String> {
    let look = state.look.lock().unwrap_or_else(|e| e.into_inner());
    if !look.has_observation { return Err("no observation yet; call observe first".into()); }
    if let Some(id) = a["element"].as_str() {
        let e = look.elements.iter().find(|e| e.id == id)
            .ok_or_else(|| format!("unknown element {id} in frame {}", look.frame_id))?;
        if e.disabled { return Err(format!("{} \"{}\" is disabled", e.role, e.label)); }
        return Ok((e.frame[0] + e.frame[2] / 2.0, e.frame[1] + e.frame[3] / 2.0));
    }
    let c = a["coordinate"].as_array().ok_or("needs coordinate [x, y] or element")?;
    let (Some(x), Some(y)) = (c.first().and_then(Value::as_f64), c.get(1).and_then(Value::as_f64)) else {
        return Err("coordinate must be [x, y]".into());
    };
    Ok((look.origin.0 + x * look.to_screen, look.origin.1 + y * look.to_screen))
}

/// Private mode: no input into an app the user didn't pick (privacy.rs). The app in front must be
/// picked (opening a picked app is fine; files are off in files.rs), and so must the window under a
/// click, drag or scroll point.
fn private_check(name: &str, a: &Value, state: &State) -> Result<(), String> {
    if !state.private.is_on() || name == "wait" || name == "files" || name == "cursor_position" { return Ok(()); }
    if name == "open_app" {
        let n = a["name"].as_str().unwrap_or("");
        return if state.private.allows(backend::app_exe(n).as_deref()) { Ok(()) } else { Err(format!("private mode: {n} isn't shared with Tact")) };
    }
    if !state.private.allows(backend::front_exe().as_deref()) { return Err("private mode: this app isn't shared with Tact".into()); }
    let pointed = matches!(name, "left_click" | "right_click" | "double_click" | "triple_click" | "middle_click" | "mouse_move" | "scroll" | "left_click_drag" | "drag" | "left_mouse_down" | "left_mouse_up");
    if pointed {
        let mut points = vec![];
        if a["element"].is_string() || a["coordinate"].is_array() { if let Ok(p) = resolve(a, state) { points.push(p); } }
        if let Some(p) = to_screen(&a["start_coordinate"], state) { points.push(p); }
        if points.is_empty() { points.push(backend::cursor_point()); } // no point given: it acts where the pointer is
        if points.iter().any(|&p| !state.private.allows(backend::exe_at(p).as_deref())) { return Err("private mode: that spot is in an app that isn't shared with Tact".into()); }
    }
    Ok(())
}

/// A point in image pixels (start_coordinate etc.) to the screen.
pub fn to_screen(c: &Value, state: &State) -> Option<(f64, f64)> {
    let look = state.look.lock().unwrap_or_else(|e| e.into_inner());
    let c = c.as_array()?;
    Some((look.origin.0 + c.first()?.as_f64()? * look.to_screen, look.origin.1 + c.get(1)?.as_f64()? * look.to_screen))
}

/// FNV-1a over role|label|value|frame: "did the UI change".
pub fn elements_hash(els: &[crate::Element]) -> String {
    let mut h: u64 = 0xcbf29ce484222325;
    for e in els {
        for b in format!("{}|{}|{}|{:?};", e.role, e.label, e.value.as_deref().unwrap_or(""), e.frame).bytes() {
            h ^= b as u64;
            h = h.wrapping_mul(0x100000001b3);
        }
    }
    format!("{h:016x}")
}
