//! antdrive-helper for Windows: Tact's "eyes and hands" on a PC.
//!
//! The same wire format as the Mac helper (antdrive-helper-swift/Sources/AntdriveHelper/Protocol.swift),
//! so the one Tact page drives either:
//!   app -> helper (stdin):  {"id": 7, "cmd": "observe", "args": {...}}
//!   helper -> app (stdout): {"id": 7, "ok": true, "result": {...}}
//!                           {"id": 7, "ok": false, "error": {"code": "...", "message": "..."}}
//!                           {"event": "user_takeover", "data": {...}}   (no id)
//! Logs go to stderr only.
//!
//! What is platform-neutral lives here (dispatch, batch rules, key names and their safety rules,
//! the model calls). Everything that touches Windows is in `win/`. On other systems a stand-in
//! backend (`stub.rs`) lets the neutral parts be run and tested on the Mac this was written on.
//!
//! Anything that keeps the person safe and isn't built yet answers an error, never a quiet "ok":
//! private mode, out-of-sight work, file access, show-me-once recording.

#![cfg_attr(windows, windows_subsystem = "windows")] // no console window flashing up when Tact starts it

mod batch;
mod files;
mod keys;
mod llm;
mod live;
mod out;
mod privacy;
mod recorder;
mod seen;
mod win_rules;

#[cfg(windows)]
mod win;
#[cfg(windows)]
use win as backend;
#[cfg(not(windows))]
mod stub;
#[cfg(not(windows))]
use stub as backend;

use out::{err, ok};
use serde_json::{json, Value};
use std::io::BufRead;
use std::sync::atomic::{AtomicBool, AtomicU64, Ordering};
use std::sync::{Arc, Mutex};

pub const PROTOCOL_VERSION: u32 = 1;
/// The page decides what a helper can do from its version number (see app/index.html, HELPER_10,
/// NATIVE_PILL, HELPER_SPEAKS...). Major 1 reads as: has the model calls, keys, sizes, talks in
/// conversations (x.4+), and doesn't speak for the page (x.8+; Tact.exe speaks the page's "say").
/// The floating button (x.7+) only exists when Tact.exe draws it: it starts the helper with
/// TACT_DRAWS_PILL=1 and answers the page's "pill" commands itself, so they never get here. Started
/// any other way (the Claude app, install-helper.ps1) the helper says 1.6, and the page keeps its
/// questions in its own window instead of on a button nobody draws.
/// When the page learns hello.os / hello.missing, this can be the plain version.
pub fn helper_version() -> &'static str {
    if std::env::var("TACT_DRAWS_PILL").as_deref() == Ok("1") { "1.7.0-windows" } else { "1.6.0-windows" }
}
pub const NOT_EXECUTED: &str = "Not executed: an earlier computer action in this turn failed.";

/// One element of the last look: what "e12" means in the next action.
#[derive(Clone, Debug)]
pub struct Element {
    pub id: String,
    pub role: String,
    pub label: String,
    pub value: Option<String>,
    pub frame: [f64; 4],
    pub disabled: bool,
    pub focused: bool,
}

impl Element {
    pub fn json(&self) -> Value {
        let r = |v: f64| (v * 10.0).round() / 10.0;
        let mut d = json!({ "id": self.id, "role": self.role, "label": self.label,
            "frame": [r(self.frame[0]), r(self.frame[1]), r(self.frame[2]), r(self.frame[3])] });
        if let Some(v) = &self.value { d["value"] = json!(v); }
        if self.disabled { d["disabled"] = json!(true); }
        if self.focused { d["focused"] = json!(true); }
        d
    }
}

/// What the last observation established: element ids, and how image pixels map to the screen.
#[derive(Default)]
pub struct Look {
    pub frame_id: u64,
    pub elements: Vec<Element>,
    /// Screen point of image pixel (0, 0), and screen pixels per image pixel.
    pub origin: (f64, f64),
    pub to_screen: f64,
    pub has_observation: bool,
    pub map_from_image: bool,
    pub last_hash: String,
}

pub struct State {
    pub abort: AtomicBool,
    pub guard_armed: AtomicBool,
    pub acting: AtomicBool,
    pub look: Mutex<Look>,
    /// Private mode was asked for. It isn't built on Windows yet, so while it is set nothing is
    /// looked at or touched (fail closed) instead of quietly ignoring the person's choice.
    pub private: privacy::Private,
    pub live: live::Live,
    pub cursor_speed: AtomicU64,
}

impl State {
    /// Sets abort and returns what it was, in one step.
    pub fn swap_abort(&self) -> bool { self.abort.swap(true, Ordering::SeqCst) }
}

pub fn log(s: &str) { eprintln!("[helper] {s}"); }

fn main() {
    // A second run that only reads one PDF (files.rs): nothing else of the helper starts.
    let argv: Vec<String> = std::env::args().collect();
    if argv.len() == 3 && argv[1] == files::PDF_FLAG { files::pdf_child(&argv[2]); }
    backend::init_process(); // DPI awareness first: every coordinate below depends on it
    let state = Arc::new(State {
        abort: AtomicBool::new(false),
        guard_armed: AtomicBool::new(false),
        acting: AtomicBool::new(false),
        look: Mutex::new(Look { to_screen: 1.0, ..Default::default() }),
        private: privacy::Private::new(),
        live: live::Live::new(),
        cursor_speed: AtomicU64::new(0),
    });
    let already_running = !backend::claim_instance();
    backend::start_guard(state.clone());
    out::event("ready", json!({ "protocol": PROTOCOL_VERSION, "pid": std::process::id() }));

    let stdin = std::io::stdin();
    for line in stdin.lock().lines() {
        let Ok(line) = line else { break };
        if line.trim().is_empty() { continue; }
        if handle(&line, &state, already_running) { break; }
    }
    // stdin closed: the app went away.
    std::process::exit(0);
}

/// Returns true when the helper should stop.
fn handle(line: &str, state: &Arc<State>, already_running: bool) -> bool {
    // Windows PowerShell writes a byte order mark before the first line it sends (seen on a real PC
    // runner): without this, the first request failed and every answer after it was one behind.
    let line = line.trim_start_matches('\u{feff}');
    let Ok(obj) = serde_json::from_str::<Value>(line) else {
        err(0, "bad_request", "not a JSON object");
        return false;
    };
    let id = obj["id"].as_u64().unwrap_or(0);
    let Some(cmd) = obj["cmd"].as_str() else {
        err(id, "bad_request", "missing cmd");
        return false;
    };
    let args = if obj["args"].is_object() { obj["args"].clone() } else { json!({}) };
    let not_supported = |what: &str| err(id, "not_supported", format!("{what} isn't available in Tact for Windows yet"));

    match cmd {
        "hello" => {
            if already_running { err(id, "already_running", "Tact is already open on this PC"); return false; }
            ok(id, json!({
                "protocol": PROTOCOL_VERSION, "version": helper_version(), "impl": "windows", "os": "windows",
                "permissions": backend::permissions(), "screen": backend::screen_main(),
                // What this first Windows build can and can't do, so the page (and a person reading the log) can tell.
                // (the button and the marks are Tact.exe's when it started this helper)
                "missing": if std::env::var("TACT_DRAWS_PILL").as_deref() == Ok("1") { json!(["out_of_sight", "mcp_server", "clip"]) }
                           else { json!(["pill", "draw", "out_of_sight", "mcp_server", "clip"]) },
            }));
        }
        "request_permission" => ok(id, json!({ "granted": true })), // Windows has no per-app grants for these
        "observe" => {
            if args["target_pid"].as_i64().unwrap_or(0) > 0 {
                err(id, "observe_failed", "working out of sight isn't available on Windows yet");
                return false;
            }
            match backend::observe(&args, state) {
                Ok(v) => ok(id, v),
                Err(e) => err(id, "observe_failed", e),
            }
        }
        "act" => {
            let Some(actions) = args["actions"].as_array().cloned() else {
                err(id, "bad_request", "act needs actions[]");
                return false;
            };
            if args["target_pid"].as_i64().unwrap_or(0) > 0 {
                err(id, "not_supported", "working out of sight isn't available on Windows yet; nothing was done");
                return false;
            }
            if state.acting.swap(true, Ordering::SeqCst) {
                err(id, "busy", "an action batch is already running");
                return false;
            }
            state.abort.store(false, Ordering::SeqCst);
            let settle = args["settle_ms"].as_u64().unwrap_or(120);
            let st = state.clone();
            std::thread::spawn(move || {
                backend::thread_init();
                let result = batch::run(&actions, settle, &st);
                st.acting.store(false, Ordering::SeqCst);
                ok(id, result);
            });
        }
        "guard" => {
            let armed = args["armed"].as_bool().unwrap_or(false);
            state.guard_armed.store(armed, Ordering::SeqCst);
            ok(id, json!({ "armed": armed }));
        }
        "abort" => { state.abort.store(true, Ordering::SeqCst); ok(id, json!({})); }
        "zoom" => match backend::zoom(&args, state) { Ok(v) => ok(id, v), Err(e) => err(id, "zoom_failed", e) },
        "region_sig" => {
            // {rect: [x, y, w, h] screen pixels} -> {sig: [144 grey levels]} from the newest stream frame.
            let r: Vec<f64> = args["rect"].as_array().map(|a| a.iter().filter_map(Value::as_f64).collect()).unwrap_or_default();
            if r.len() != 4 { err(id, "bad_request", "region_sig needs rect"); return false; }
            let sig = state.live.region_sig([r[0], r[1], r[2], r[3]]);
            ok(id, json!({ "sig": sig, "seq": state.live.seq(), "grab_ms": state.live.grab_ms() }));
        }
        "watch" => {
            // Live change detection (live.rs, win/stream.rs): emits screen_changed / screen_settled.
            let on = args["on"].as_bool().unwrap_or(true);
            if state.live.watch(on, args["max_side"].as_u64().map(|v| v as u32), args["film"].as_bool()) { backend::start_stream(state.clone()); }
            ok(id, json!({ "watching": on && state.live.running() }));
        }
        "privacy" => {
            // Private mode (privacy.rs): {apps: [app id]}; [] turns it off.
            let ids: Vec<String> = args["apps"].as_array().map(|a| a.iter().filter_map(|v| v.as_str().map(String::from)).collect()).unwrap_or_default();
            let before = state.private.apps();
            state.private.set(&ids);
            if state.private.apps() != before { state.live.forget(); }
            ok(id, json!({ "apps": state.private.apps(), "on": state.private.is_on() }));
        }
        "release_target" => ok(id, json!({})),
        "debug_windows" => {
            // The first-PC check's list. Not in private mode: it names every app's program.
            if state.private.is_on() { err(id, "private", "not while private mode is on"); return false; }
            ok(id, json!({ "windows": backend::window_list() }));
        }
        "record" => {
            // Show me once (recorder.rs): {on}. Steps arrive as "demo_step" events.
            match backend::record(args["on"].as_bool() == Some(true)) {
                Ok(on) => ok(id, json!({ "recording": on })),
                Err(e) => err(id, "record_failed", e),
            }
        }
        #[cfg(not(windows))]
        "debug_demo_input" => {
            // The stand-in's test feed: {steps: [{click: label} | {key: "a", ctrl} | {named: "Return"} | {scroll: "down"}]}.
            use crate::recorder::{Hit, Key, Target};
            for s in args["steps"].as_array().cloned().unwrap_or_default() {
                let now = std::time::Instant::now();
                if let Some(l) = s["click"].as_str() {
                    let mut m = serde_json::Map::new();
                    m.insert("role".into(), json!("Button")); m.insert("label".into(), json!(l)); m.insert("app".into(), json!("Stand-in")); m.insert("bundle_id".into(), json!("standin.exe"));
                    let hit = if state.private.allows(Some("standin.exe")) { Hit::On { step: m, secure: s["secure"].as_bool() == Some(true) } } else { Hit::Skip("a click in an app that private mode hides".into()) };
                    recorder::with(|r, e| r.click("left", 1, hit, e));
                } else if let Some(d) = s["scroll"].as_str() {
                    recorder::with(|r, e| r.scroll(d, true, now, e));
                } else {
                    let named = s["named"].as_str().map(|n| &*Box::leak(n.to_string().into_boxed_str()));
                    let ch = s["key"].as_str().unwrap_or("").to_string();
                    let k = Key { named, base: Some(ch.to_lowercase()).filter(|c| !c.is_empty()), ctrl: s["ctrl"].as_bool() == Some(true), alt: false, shift: false, win: false, chars: ch };
                    let to = if state.private.allows(Some("standin.exe")) { Target::Shared } else { Target::Hidden };
                    let pw = s["password_field"].as_bool() == Some(true);
                    recorder::with(|r, e| r.key(k, to, &|| pw, now, e));
                }
            }
            ok(id, json!({}));
        }
        "mcp_server" => {
            if args["on"].as_bool() == Some(true) { not_supported("The local server for other agents"); }
            else { ok(id, json!({ "on": false })); }
        }
        "mcp_result" => ok(id, json!({})),
        // Only reached when Tact.exe doesn't draw the button (helper says 1.6, so the page doesn't use it).
        "pill" => ok(id, json!({ "state": args["state"].clone() })),
        "pill_level" => ok(id, json!({})),
        "highlight" => ok(id, json!({ "shown": false, "ms": 0 })),
        "draw" => ok(id, json!({ "drawn": 0, "ms": 0 })),
        "draw_clear" => ok(id, json!({})),
        "announce" => ok(id, json!({ "voiceover": backend::screen_reader_on() })),
        "settings" => {
            if let Some(v) = args["cursor_speed"].as_u64() { state.cursor_speed.store(v, Ordering::SeqCst); }
            let a11y = backend::a11y_state();
            ok(id, json!({
                "cursor_speed": state.cursor_speed.load(Ordering::SeqCst), "click_effects": false,
                "reduce_motion": a11y["reduce_motion"], "high_contrast": a11y["increase_contrast"], "pill": {},
            }));
        }
        "session_state" => ok(id, backend::session_state()),
        "a11y_state" => ok(id, backend::a11y_state()),
        "key_status" => {
            let mut out = serde_json::Map::new();
            for it in args["items"].as_array().cloned().unwrap_or_default() {
                let (Some(p), Some(b)) = (it["provider"].as_str(), it["base_url"].as_str()) else { continue };
                let Ok((_, host)) = llm::endpoint(b, "/x") else { continue };
                out.insert(p.to_string(), json!(llm::has_key(p, &host)));
            }
            ok(id, json!({ "has": out }));
        }
        "key_prompt" | "key_delete" => {
            let p = args["provider"].as_str().unwrap_or("");
            let host = args["base_url"].as_str().and_then(|b| llm::endpoint(b, "/x").ok()).map(|x| x.1);
            let (false, Some(host)) = (p.is_empty() || p.len() > 40, host) else {
                err(id, "bad_request", format!("{cmd} needs provider and a valid base_url"));
                return false;
            };
            if cmd == "key_delete" { ok(id, json!({ "deleted": backend::cred_delete(&llm::account(p, &host)) })); return false; }
            let name = args["name"].as_str().unwrap_or(p).to_string();
            let p = p.to_string();
            // The box waits for the person: off the command thread, so Esc-to-stop and the rest keep working.
            std::thread::spawn(move || {
                backend::thread_init();
                let r = backend::key_prompt(&p, &name, &host);
                ok(id, json!({ "result": r, "saved": r == "saved", "host": host }));
            });
        }
        "key_selftest" => {
            let acct = "selftest@antdrive.invalid";
            let v = format!("selftest-{}", out::now_ms());
            let wrote = backend::cred_set(acct, &v, "Tact self-test (safe to delete)");
            let read = backend::cred_get(acct).as_deref() == Some(v.as_str());
            let deleted = backend::cred_delete(acct);
            ok(id, json!({ "write": wrote, "read": read, "delete": deleted, "gone": backend::cred_get(acct).is_none() }));
        }
        "key_check" => {
            let a = args.clone();
            std::thread::spawn(move || ok(id, llm::check(&a)));
        }
        "llm" => llm::start(id, args),
        "llm_cancel" => { llm::cancel(args["rid"].as_str().unwrap_or("")); ok(id, json!({})); }
        "stt_locales" => ok(id, backend::stt_locales()),
        "stt_start" => match backend::stt_start(&args) { Ok(v) => ok(id, v), Err((code, m)) => err(id, &code, m) },
        "stt_config" => ok(id, json!({})),
        "stt_mute" => { let on = args["on"].as_bool().unwrap_or(true); backend::stt_mute(on); ok(id, json!({ "muted": on })); }
        "stt_stop" => ok(id, backend::stt_stop()),
        "speak" => {
            let Some(text) = args["text"].as_str().filter(|t| !t.is_empty()) else {
                err(id, "bad_request", "speak needs text");
                return false;
            };
            ok(id, backend::speak(text, args["voice"].as_str(), args["rate"].as_f64(), args["volume"].as_f64()));
        }
        "speak_stop" => ok(id, json!({ "was_speaking": backend::speak_stop() })),
        "voices" => ok(id, json!({ "voices": backend::voices() })),
        "shutdown" => {
            state.abort.store(true, Ordering::SeqCst);
            for _ in 0..50 {
                if !state.acting.load(Ordering::SeqCst) { break; }
                std::thread::sleep(std::time::Duration::from_millis(10));
            }
            ok(id, json!({}));
            return true;
        }
        _ => err(id, "bad_request", format!("unknown cmd {cmd}")),
    }
    false
}
