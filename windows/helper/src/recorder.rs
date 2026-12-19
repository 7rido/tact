//! "Show me once": turning what the person does into steps Tact can repeat (the Mac helper's
//! Recorder.swift, same rules and the same "demo_step" events). This part is plain logic so it is
//! tested anywhere; win/record.rs feeds it from the low-level hooks and describes what was clicked.
//!
//!   record {on: true}  start watching        record {on: false}  stop
//!   -> events "demo_step":
//!        {kind: "click", button, count, role, label, app, bundle_id, window, rel: [fx, fy]}
//!        {kind: "type", text}            a run of typed text
//!        {kind: "key", text: "ctrl+s"}   a shortcut or a named key (Return, Tab, arrows ...)
//!        {kind: "scroll", direction, amount}
//!        {kind: "hidden", why}           something happened that is deliberately not recorded
//!      "demo_timeout" {after_s} when ten minutes pass
//!
//! Never recorded: typing into a password field, clicks and typing in Tact's own windows, anything in
//! an app private mode hides, and Tact's own input (it carries a mark the hooks skip).

use serde_json::{json, Map, Value};
use std::time::{Duration, Instant};

pub const MAX: Duration = Duration::from_secs(600);
const TYPE_PAUSE: Duration = Duration::from_millis(1200);
const SCROLL_PAUSE: Duration = Duration::from_millis(600);
/// Stands for "a password run is going on": nothing typed is kept.
const SECRET: &str = "\u{0}";

/// What a click landed on, as win/record.rs found it.
pub enum Hit {
    /// Not recorded: "own" (Tact itself, silently) or a reason told to the page.
    Skip(String),
    /// The step's fields (role, label, app, bundle_id, window, rel) and whether it is a password field.
    On { step: Map<String, Value>, secure: bool },
}

/// A key press, as the hooks saw it.
pub struct Key<'a> {
    /// Return, Tab, Escape, BackSpace, Delete, Home, End, Page_Up, Page_Down, arrows, F1-F12, space.
    pub named: Option<&'a str>,
    /// The key's own character for a shortcut ("s" in ctrl+s), lower case.
    pub base: Option<String>,
    pub ctrl: bool, pub alt: bool, pub shift: bool, pub win: bool,
    /// What the key types (empty for a dead key or a control key).
    pub chars: String,
}

/// The answer to "is the focused field a password field?" when the lookup may fail: not knowing
/// counts as yes (Windows has no system-wide "secure input" to fall back on, as the Mac does).
pub fn secure_or_unknown(looked_up: Option<bool>) -> bool { looked_up.unwrap_or(true) }

/// Where a key press goes.
pub enum Target { Own, Hidden, Shared }

#[derive(Default)]
pub struct Recorder {
    on: bool,
    started: Option<Instant>,
    text: String,
    secure: bool,
    scroll: Option<(String, u32)>,
    hidden_noted: bool,
    flush_at: Option<Instant>,
}

impl Recorder {
    pub fn on(&self) -> bool { self.on }
    pub fn start(&mut self, now: Instant) { *self = Recorder { on: true, started: Some(now), ..Default::default() }; }
    pub fn stop(&mut self, emit: &mut dyn FnMut(&str, Value)) { if self.on { self.flush(emit); } self.on = false; self.started = None; }

    /// Every ~50 ms: pending runs go out after their pause; ten minutes end the watching.
    pub fn tick(&mut self, now: Instant, emit: &mut dyn FnMut(&str, Value)) {
        if !self.on { return; }
        if self.flush_at.is_some_and(|t| now >= t) { self.flush(emit); }
        if self.started.is_some_and(|t| now.duration_since(t) >= MAX) {
            self.stop(emit);
            emit("demo_timeout", json!({ "after_s": MAX.as_secs() }));
        }
    }

    pub fn click(&mut self, button: &str, count: u32, hit: Hit, emit: &mut dyn FnMut(&str, Value)) {
        if !self.on { return; }
        self.flush(emit);
        match hit {
            Hit::Skip(why) => { if why != "own" { emit("demo_step", json!({ "kind": "hidden", "why": why })); } }
            Hit::On { mut step, secure } => {
                self.secure = secure;
                step.insert("kind".into(), json!("click"));
                step.insert("button".into(), json!(button));
                step.insert("count".into(), json!(count.clamp(1, 3)));
                emit("demo_step", Value::Object(step));
            }
        }
    }

    pub fn scroll(&mut self, dir: &str, shared: bool, now: Instant, emit: &mut dyn FnMut(&str, Value)) {
        if !self.on || !shared { return; }
        if !self.text.is_empty() { self.flush_text(emit); }
        match &mut self.scroll {
            Some((d, n)) if d == dir => *n = (*n + 1).min(50),
            _ => { self.flush_scroll(emit); self.scroll = Some((dir.to_string(), 1)); }
        }
        self.flush_at = Some(now + SCROLL_PAUSE);
    }

    /// `focused_secure` is asked only at the first letter of a run (it reads the focused field).
    pub fn key(&mut self, k: Key, to: Target, focused_secure: &dyn Fn() -> bool, now: Instant, emit: &mut dyn FnMut(&str, Value)) {
        if !self.on { return; }
        match to {
            Target::Own => return, // words typed to Tact itself ("done") are not part of the lesson
            Target::Hidden => {
                if !self.hidden_noted { self.hidden_noted = true; emit("demo_step", json!({ "kind": "hidden", "why": "typing in an app that private mode hides" })); }
                return;
            }
            Target::Shared => {}
        }
        self.hidden_noted = false;
        if self.scroll.is_some() { self.flush_scroll(emit); }
        if self.secure {
            if self.text.is_empty() { self.text = SECRET.into(); emit("demo_step", json!({ "kind": "hidden", "why": "typing in a password field" })); }
            return;
        }
        if self.text == SECRET { self.text.clear(); }
        let combo = k.ctrl || k.alt || k.win;
        if combo || (k.named.is_some() && k.named != Some("space")) {
            // Backspace inside a run of typing just takes the last letter back.
            if !combo && k.named == Some("BackSpace") && !self.text.is_empty() { self.text.pop(); self.flush_at = Some(now + TYPE_PAUSE); return; }
            self.flush_text(emit);
            let Some(name) = k.named.map(String::from).or(k.base) else { return };
            // Ctrl is written as the Mac's cmd (the helper presses cmd as Ctrl): the page's ask-first
            // rules know shortcuts in that form, so a recorded cmd+Return is asked about on replay.
            let mut parts = vec![];
            if k.ctrl { parts.push("cmd"); }
            if k.win { parts.push("win"); }
            if k.alt { parts.push("alt"); }
            if k.shift { parts.push("shift"); }
            parts.push(&name);
            emit("demo_step", json!({ "kind": "key", "text": parts.join("+") }));
            return;
        }
        if k.chars.is_empty() || k.chars.chars().any(|c| (c as u32) < 32 || c as u32 == 127) { return; }
        // The first letter of a run: make sure it isn't going into a password field reached by Tab.
        if self.text.is_empty() && focused_secure() {
            self.secure = true; self.text = SECRET.into();
            emit("demo_step", json!({ "kind": "hidden", "why": "typing in a password field" }));
            return;
        }
        self.text.push_str(&k.chars);
        self.flush_at = Some(now + TYPE_PAUSE);
    }

    fn flush(&mut self, emit: &mut dyn FnMut(&str, Value)) { self.flush_text(emit); self.flush_scroll(emit); }
    fn flush_text(&mut self, emit: &mut dyn FnMut(&str, Value)) {
        self.flush_at = None;
        if self.text == SECRET { self.text.clear(); return; }
        if self.text.is_empty() { return; }
        emit("demo_step", json!({ "kind": "type", "text": std::mem::take(&mut self.text) }));
    }
    fn flush_scroll(&mut self, emit: &mut dyn FnMut(&str, Value)) {
        if let Some((dir, n)) = self.scroll.take() { emit("demo_step", json!({ "kind": "scroll", "direction": dir, "amount": (n / 3).max(1) })); }
    }
}

/// Click count from the time and place of presses (Windows' hooks don't count clicks): within the
/// double-click time and box of the last press of the same button, it is the next click.
#[derive(Default)]
pub struct Clicks { last: Option<(u32, Instant, (i32, i32), u32)> }
impl Clicks {
    pub fn press(&mut self, button: u32, at: (i32, i32), now: Instant, dbl: Duration, bx: (i32, i32)) -> u32 {
        let n = match self.last {
            Some((b, t, p, n)) if b == button && now.duration_since(t) <= dbl && (at.0 - p.0).abs() <= bx.0 / 2 && (at.1 - p.1).abs() <= bx.1 / 2 => (n + 1).min(3),
            _ => 1,
        };
        self.last = Some((button, now, at, n));
        n
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    fn key(c: &str) -> Key<'static> { Key { named: None, base: Some(c.to_lowercase()), ctrl: false, alt: false, shift: false, win: false, chars: c.into() } }
    fn named(n: &'static str) -> Key<'static> { Key { named: Some(n), base: None, ctrl: false, alt: false, shift: false, win: false, chars: String::new() } }
    fn steps(r: &mut Recorder, f: impl FnOnce(&mut Recorder, &mut dyn FnMut(&str, Value))) -> Vec<Value> {
        let mut out = vec![];
        f(r, &mut |n: &str, v: Value| out.push(json!({ "ev": n, "d": v })));
        out
    }
    fn on(button: &str) -> Hit { let mut m = Map::new(); m.insert("role".into(), json!("Button")); m.insert("label".into(), json!(button)); Hit::On { step: m, secure: false } }

    #[test]
    fn a_lesson() {
        let mut r = Recorder::default();
        let t = Instant::now();
        r.start(t);
        let no = || false;
        let s = steps(&mut r, |r, e| {
            r.click("left", 1, on("New"), e);
            for c in ["h", "i", "x"] { r.key(key(c), Target::Shared, &no, t, e); }
            r.key(named("BackSpace"), Target::Shared, &no, t, e);          // takes the x back
            r.key(Key { ctrl: true, ..key("s") }, Target::Shared, &no, t, e); // flushes "hi", then ctrl+s
            r.key(named("Return"), Target::Shared, &no, t, e);
            for _ in 0..7 { r.scroll("down", true, t, e); }
            r.tick(t + Duration::from_millis(700), e);
            r.click("left", 1, Hit::Skip("own".into()), e);                 // Tact's own window: nothing
            r.click("right", 2, Hit::Skip("a click in an app that private mode hides".into()), e);
        });
        let d: Vec<String> = s.iter().map(|v| v["d"].to_string()).collect();
        assert_eq!(d, [
            r#"{"button":"left","count":1,"kind":"click","label":"New","role":"Button"}"#,
            r#"{"kind":"type","text":"hi"}"#,
            r#"{"kind":"key","text":"cmd+s"}"#,
            r#"{"kind":"key","text":"Return"}"#,
            r#"{"amount":2,"direction":"down","kind":"scroll"}"#,
            r#"{"kind":"hidden","why":"a click in an app that private mode hides"}"#,
        ]);
    }

    #[test]
    fn passwords_and_hidden_apps_are_never_kept() {
        let mut r = Recorder::default();
        let t = Instant::now();
        r.start(t);
        let yes = || true; let no = || false;
        let s = steps(&mut r, |r, e| {
            for c in ["p", "w"] { r.key(key(c), Target::Shared, &yes, t, e); }   // a password field reached by Tab
            r.key(named("Tab"), Target::Shared, &no, t, e);
            r.click("left", 1, Hit::On { step: Map::new(), secure: true }, e);  // clicked into a password field
            r.key(key("z"), Target::Shared, &no, t, e);
            r.click("left", 1, on("Next"), e);
            r.key(key("a"), Target::Hidden, &no, t, e);
            r.key(key("b"), Target::Hidden, &no, t, e);
            r.key(key("c"), Target::Own, &no, t, e);
            r.key(key("d"), Target::Shared, &no, t, e);
            r.stop(e);
        });
        let text = serde_json::to_string(&s).unwrap();
        assert!(!text.contains("\"p") && !text.contains("pw") && !text.contains("\"z\"") && !text.contains("\"c\""), "{text}");
        let kinds: Vec<String> = s.iter().map(|v| format!("{}:{}", v["d"]["kind"].as_str().unwrap(), v["d"]["why"].as_str().or(v["d"]["text"].as_str()).unwrap_or(""))).collect();
        // (as on the Mac, once in a password field nothing is kept until the next click, Tab included)
        assert_eq!(kinds, ["hidden:typing in a password field", "click:", "hidden:typing in a password field", "click:",
            "hidden:typing in an app that private mode hides", "type:d"]);
    }

    #[test]
    fn a_failed_lookup_counts_as_a_password_field() {
        assert!(secure_or_unknown(None) && secure_or_unknown(Some(true)) && !secure_or_unknown(Some(false)));
    }

    #[test]
    fn recorded_shortcuts_replay() {
        // Every shortcut the recorder writes must pass the helper's key gate (keys.rs), or a lesson would
        // stop where the Mac asks and goes on. Sending and deleting ones are written so the page asks.
        let mut r = Recorder::default();
        let t = Instant::now();
        r.start(t);
        let s = steps(&mut r, |r, e| {
            for (named, base, ctrl, shift) in [(Some("Return"), None, true, false), (None, Some("s"), true, false), (None, Some("z"), true, true),
                                               (Some("BackSpace"), None, true, false), (Some("Delete"), None, false, false), (Some("Tab"), None, false, false),
                                               (Some("F5"), None, false, false), (None, Some("d"), true, false), (Some("Escape"), None, false, false)] {
                r.key(Key { named, base: base.map(String::from), ctrl, alt: false, shift, win: false, chars: String::new() }, Target::Shared, &|| false, t, e);
            }
        });
        for v in &s {
            let text = v["d"]["text"].as_str().unwrap();
            let c = crate::keys::parse(text).unwrap_or_else(|e| panic!("{text}: {e}"));
            assert!(crate::keys::refuse(&c).is_none(), "{text} would be refused on replay");
        }
        assert_eq!(s.len(), 9);
    }

    #[test]
    fn ten_minutes_at_most_and_double_clicks() {
        let mut r = Recorder::default();
        let t = Instant::now();
        r.start(t);
        let s = steps(&mut r, |r, e| { r.key(key("a"), Target::Shared, &|| false, t, e); r.tick(t + MAX, e); });
        assert_eq!(s.iter().map(|v| v["ev"].as_str().unwrap()).collect::<Vec<_>>(), ["demo_step", "demo_timeout"]);
        assert!(!r.on());
        let mut c = Clicks::default();
        let (d, b) = (Duration::from_millis(500), (4, 4));
        assert_eq!((c.press(1, (10, 10), t, d, b), c.press(1, (11, 10), t + Duration::from_millis(200), d, b),
                    c.press(1, (11, 10), t + Duration::from_millis(400), d, b), c.press(1, (40, 10), t + Duration::from_millis(500), d, b),
                    c.press(2, (40, 10), t + Duration::from_millis(550), d, b)), (1, 2, 3, 1, 1));
    }
}

/// The one recorder of this helper, with its pause and ten-minute timer running on a small thread.
static GLOBAL: std::sync::Mutex<Option<Recorder>> = std::sync::Mutex::new(None);
static TICKER: std::sync::Once = std::sync::Once::new();
/// A copy of "watching?" the input hooks can read without waiting on the lock (a hook must not block).
static ON: std::sync::atomic::AtomicBool = std::sync::atomic::AtomicBool::new(false);

/// Runs `f` on the recorder and sends what it produced (after letting go of the lock).
pub fn with(f: impl FnOnce(&mut Recorder, &mut dyn FnMut(&str, Value))) {
    let mut out: Vec<(String, Value)> = vec![];
    {
        let mut g = GLOBAL.lock().unwrap_or_else(|e| e.into_inner());
        let r = g.get_or_insert_with(Recorder::default);
        f(r, &mut |n: &str, v: Value| out.push((n.to_string(), v)));
        ON.store(r.on(), std::sync::atomic::Ordering::SeqCst);
    }
    for (n, v) in out { crate::out::event(&n, v); }
}
pub fn is_on() -> bool { ON.load(std::sync::atomic::Ordering::SeqCst) }

/// record {on}: returns whether it is now watching.
pub fn set(on: bool) -> bool {
    with(|r, e| if on { r.start(Instant::now()) } else { r.stop(e) });
    TICKER.call_once(|| { std::thread::spawn(|| loop {
        std::thread::sleep(Duration::from_millis(50));
        if is_on() { with(|r, e| r.tick(Instant::now(), e)); }
    }); });
    is_on()
}
