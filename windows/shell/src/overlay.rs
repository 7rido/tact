//! Tact's marks on the screen, on Windows: the windows half of the Mac helper's Highlight.swift.
//!
//! One transparent window per screen (made the first time something is drawn there), always
//! click-through, never focused, not in Alt+Tab, and left out of screen captures, so the model
//! never sees its own drawings (ANTDRIVE_HL_CAPTURABLE=1 lets tests capture them, as on the Mac).
//! It shows while something is drawn and hides when overlay.html says it's idle.
//!
//! Commands come from the page through Tact.exe (main.rs answers them, as the Mac helper does):
//!   highlight {frame:[x,y,w,h], ms?, style?:"ring"|"dot"} -> {shown:true, ms}
//!   draw {items:[{shape, frame|at|to, from?, text?, step?}], ms?, clear?} -> {drawn, ms}
//!   draw_clear {} -> {}
//! and from the helper's output: fx {ripple:[x,y]} where it clicks, fx {trail:[x,y]} while it glides.
//! Positions are the helper's: physical screen pixels, top-left origin.

use serde_json::{json, Value};
use std::collections::HashMap;
use tao::event_loop::{EventLoopProxy, EventLoopWindowTarget};
use tao::monitor::MonitorHandle;
use tao::window::{Window, WindowBuilder};
use wry::{WebView, WebViewBuilder};

pub const HTML: &str = include_str!("overlay.html");

type Key = (i32, i32, u32, u32);

struct Screen { win: Window, view: WebView, ready: bool, queue: Vec<String>, vis: Vis }

/// When a screen's window may hide. The page says `idle` some time after it last drew; by then a new
/// mark may be on its way, so `idle` carries the number of the last script the page ran, and only
/// an `idle` that has seen every script sent hides the window.
#[derive(Default)]
struct Vis { sent: u64, shown: bool }
impl Vis {
    fn next(&mut self) -> u64 { self.sent += 1; self.sent }
    fn idle(&mut self, seen: u64) -> bool { let hide = self.shown && seen == self.sent; if hide { self.shown = false; } hide }
}

#[derive(Default)]
pub struct Overlay { screens: HashMap<Key, Screen>, looks: serde_json::Map<String, Value> }

fn key(m: &MonitorHandle) -> Key { let (p, s) = (m.position(), m.size()); (p.x, p.y, s.width, s.height) }

/// The screen holding the middle of a rect (else the nearest one, else the main one).
fn screen_for<T>(target: &EventLoopWindowTarget<T>, r: [f64; 4]) -> Option<MonitorHandle> {
    let (cx, cy) = (r[0] + r[2] / 2.0, r[1] + r[3] / 2.0);
    let all: Vec<MonitorHandle> = target.available_monitors().collect();
    let dist = |m: &MonitorHandle| {
        let (p, s) = (m.position(), m.size());
        let dx = (p.x as f64 - cx).max(0.0).max(cx - (p.x as f64 + s.width as f64));
        let dy = (p.y as f64 - cy).max(0.0).max(cy - (p.y as f64 + s.height as f64));
        dx * dx + dy * dy
    };
    all.iter().min_by(|a, b| dist(a).total_cmp(&dist(b))).cloned().or_else(|| target.primary_monitor())
}

/// A global physical point to this screen's CSS px.
fn local(m: &MonitorHandle, x: f64, y: f64) -> (f64, f64) {
    let (p, k) = (m.position(), m.scale_factor());
    ((x - p.x as f64) / k, (y - p.y as f64) / k)
}

/// A mark's target in global physical px: a frame, or a point (`at`/`to`) as a zero-size rect.
fn rect_of(it: &Value) -> Option<[f64; 4]> {
    if let Some(f) = it["frame"].as_array().filter(|f| f.len() == 4) {
        let v: Vec<f64> = f.iter().filter_map(Value::as_f64).collect();
        return (v.len() == 4).then(|| [v[0], v[1], v[2], v[3]]);
    }
    let p = it["at"].as_array().or(it["to"].as_array()).filter(|p| p.len() == 2)?;
    Some([p[0].as_f64()?, p[1].as_f64()?, 0.0, 0.0])
}

/// That target in this screen's CSS px; a point becomes a 28 px box around it (Highlight.draw's 28 pt).
fn local_rect(m: &MonitorHandle, r: [f64; 4], point: bool) -> [f64; 4] {
    let k = m.scale_factor();
    let (x, y) = local(m, r[0], r[1]);
    if point { [x - 14.0, y - 14.0, 28.0, 28.0] } else { [x, y, r[2] / k, r[3] / k] }
}

impl Overlay {
    /// Settings for the marks (overlay_color, overlay_text_size, high_contrast, reduce_motion).
    pub fn settings(&mut self, a: &Value) {
        if let Some(c) = a["overlay_color"].as_str() {
            let c = c.trim().trim_start_matches('#');
            if c.len() == 6 && u32::from_str_radix(c, 16).is_ok() { self.looks.insert("color".into(), json!(format!("#{c}"))); }
        }
        if let Some(v) = a["overlay_text_size"].as_f64() { self.looks.insert("textSize".into(), json!(v.clamp(11.0, 40.0))); }
        if let Some(v) = a["high_contrast"].as_bool() { self.looks.insert("highContrast".into(), json!(v)); }
        if let Some(v) = a["reduce_motion"].as_bool() { self.looks.insert("reduceMotion".into(), json!(v)); }
        let js = format!("O.settings({})", Value::Object(self.looks.clone()));
        for s in self.screens.values_mut() { Self::run(s, js.clone()); }
    }

    fn run(s: &mut Screen, js: String) {
        let js = format!("O.seen={};{js}", s.vis.next());
        if s.ready { let _ = s.view.evaluate_script(&js); } else { s.queue.push(js); }
    }

    /// The window for this screen, shown (made the first time).
    fn screen<T: 'static>(&mut self, target: &EventLoopWindowTarget<T>, m: &MonitorHandle, proxy: &EventLoopProxy<T>, ipc: fn(Key, String) -> T, visible: bool) -> Option<&mut Screen> {
        let k = key(m);
        if !self.screens.contains_key(&k) {
            #[allow(unused_mut)]
            let mut b = WindowBuilder::new().with_title("Tact marks").with_decorations(false).with_transparent(true).with_always_on_top(true)
                .with_resizable(false).with_visible(false).with_focused(false).with_focusable(false)
                .with_position(m.position()).with_inner_size(m.size());
            #[cfg(windows)] { use tao::platform::windows::WindowBuilderExtWindows; b = b.with_skip_taskbar(true).with_undecorated_shadow(false); }
            let win = b.build(target).ok()?;
            style(&win);
            let p = proxy.clone();
            let view = WebViewBuilder::new().with_transparent(true).with_html(HTML)
                .with_ipc_handler(move |req| { let _ = p.send_event(ipc(k, req.body().clone())); })
                .build(&win).ok()?;
            let mut s = Screen { win, view, ready: false, queue: vec![], vis: Vis::default() };
            if !self.looks.is_empty() { Self::run(&mut s, format!("O.settings({})", Value::Object(self.looks.clone()))); }
            self.screens.insert(k, s);
        }
        let s = self.screens.get_mut(&k)?;
        if visible && !s.vis.shown && std::env::var("TACT_HIDDEN").is_err() { show(&s.win); s.vis.shown = true; }
        Some(s)
    }

    /// Makes the main screen's window ahead of time, hidden, so the first ring isn't late (the Mac
    /// helper sets its windows up at start too).
    pub fn prepare<T: 'static>(&mut self, target: &EventLoopWindowTarget<T>, proxy: &EventLoopProxy<T>, ipc: fn(Key, String) -> T) {
        if let Some(m) = target.primary_monitor() { let _ = self.screen(target, &m, proxy, ipc, false); }
    }

    /// highlight / draw / draw_clear / fx, already answered to the page.
    pub fn command<T: 'static>(&mut self, target: &EventLoopWindowTarget<T>, proxy: &EventLoopProxy<T>, ipc: fn(Key, String) -> T, cmd: &str, a: &Value) {
        match cmd {
            "highlight" => {
                let Some(r) = rect_of(&json!({ "frame": a["frame"] })) else { return };
                let Some(m) = screen_for(target, r) else { return };
                let ms = a["ms"].as_f64().unwrap_or(700.0).clamp(100.0, 10_000.0);
                let js = format!("O.ring({},{},{})", json!(local_rect(&m, r, false)), ms, a["style"].as_str() == Some("dot"));
                if let Some(s) = self.screen(target, &m, proxy, ipc, true) { Self::run(s, js); }
            }
            "draw" => {
                let ms = a["ms"].as_f64().unwrap_or(6000.0).clamp(0.0, 120_000.0);
                // clear goes to every screen; the items to the screen each one is on
                let clear = a["clear"].as_bool() != Some(false);
                let mut per: HashMap<Key, (MonitorHandle, Vec<Value>)> = HashMap::new();
                for it in a["items"].as_array().cloned().unwrap_or_default() {
                    if !["circle", "box", "underline", "arrow", "text", "number"].contains(&it["shape"].as_str().unwrap_or("")) { continue; }
                    let Some(r) = rect_of(&it) else { continue };
                    let Some(m) = screen_for(target, r) else { continue };
                    let point = !it["frame"].is_array();
                    let mut item = json!({ "shape": it["shape"], "rect": local_rect(&m, r, point) });
                    if let Some(f) = it["from"].as_array().filter(|f| f.len() == 2) {
                        if let (Some(fx), Some(fy)) = (f[0].as_f64(), f[1].as_f64()) { let (lx, ly) = local(&m, fx, fy); item["from"] = json!([lx, ly]); }
                    }
                    if let Some(t) = it["text"].as_str() { item["text"] = json!(t); }
                    if let Some(n) = it["step"].as_i64() { item["step"] = json!(n); }
                    per.entry(key(&m)).or_insert_with(|| (m.clone(), vec![])).1.push(item);
                }
                if clear { for (k, s) in self.screens.iter_mut() { if !per.contains_key(k) { Self::run(s, "O.clear()".into()); } } }
                for (_, (m, items)) in per {
                    let js = format!("O.draw({},{},{})", Value::Array(items), ms, clear);
                    if let Some(s) = self.screen(target, &m, proxy, ipc, true) { Self::run(s, js); }
                }
            }
            "draw_clear" => { for s in self.screens.values_mut() { Self::run(s, "O.clear()".into()); } }
            "fx" => {
                let (kind, p) = if a["ripple"].is_array() { ("ripple", &a["ripple"]) } else { ("trail", &a["trail"]) };
                let (Some(x), Some(y)) = (p[0].as_f64(), p[1].as_f64()) else { return };
                let Some(m) = screen_for(target, [x, y, 0.0, 0.0]) else { return };
                let (lx, ly) = local(&m, x, y);
                if let Some(s) = self.screen(target, &m, proxy, ipc, true) { Self::run(s, format!("O.{kind}({lx},{ly})")); }
            }
            _ => {}
        }
    }

    /// A message from one screen's page: ready (run what waited), idle (hide until needed).
    pub fn from_screen(&mut self, k: Key, body: &str) {
        let Some(s) = self.screens.get_mut(&k) else { return };
        let m: Value = serde_json::from_str(body).unwrap_or(Value::Null);
        match m["ev"].as_str() {
            Some("ready") => { s.ready = true; for js in std::mem::take(&mut s.queue) { let _ = s.view.evaluate_script(&js); } }
            Some("idle") => { if s.vis.idle(m["seen"].as_u64().unwrap_or(0)) { hide(&s.win); } }
            _ => {}
        }
    }
}

// ---- the window's flags, set directly (tao would rewrite them all on any change of its own)

#[cfg(windows)]
fn style(win: &Window) {
    use tao::platform::windows::WindowExtWindows;
    use windows::Win32::Foundation::HWND;
    use windows::Win32::UI::WindowsAndMessaging::*;
    let h = HWND(win.hwnd() as _);
    unsafe {
        let ex = GetWindowLongPtrW(h, GWL_EXSTYLE);
        let add = WS_EX_TRANSPARENT.0 | WS_EX_LAYERED.0 | WS_EX_NOACTIVATE.0 | WS_EX_TOOLWINDOW.0 | WS_EX_TOPMOST.0;
        SetWindowLongPtrW(h, GWL_EXSTYLE, ex | add as isize);
        if std::env::var("ANTDRIVE_HL_CAPTURABLE").as_deref() != Ok("1") { let _ = SetWindowDisplayAffinity(h, WDA_EXCLUDEFROMCAPTURE); }
    }
}
#[cfg(not(windows))]
fn style(win: &Window) { let _ = win.set_ignore_cursor_events(true); }

#[cfg(windows)]
fn show(win: &Window) {
    use tao::platform::windows::WindowExtWindows;
    use windows::Win32::Foundation::HWND;
    use windows::Win32::UI::WindowsAndMessaging::{SetWindowPos, ShowWindow, HWND_TOPMOST, SWP_NOACTIVATE, SWP_NOMOVE, SWP_NOSIZE, SW_SHOWNOACTIVATE};
    let h = HWND(win.hwnd() as _);
    unsafe { let _ = ShowWindow(h, SW_SHOWNOACTIVATE); let _ = SetWindowPos(h, Some(HWND_TOPMOST), 0, 0, 0, 0, SWP_NOACTIVATE | SWP_NOMOVE | SWP_NOSIZE); }
}
#[cfg(not(windows))]
fn show(win: &Window) { win.set_visible(true); }

#[cfg(windows)]
fn hide(win: &Window) {
    use tao::platform::windows::WindowExtWindows;
    use windows::Win32::Foundation::HWND;
    use windows::Win32::UI::WindowsAndMessaging::{ShowWindow, SW_HIDE};
    unsafe { let _ = ShowWindow(HWND(win.hwnd() as _), SW_HIDE); }
}
#[cfg(not(windows))]
fn hide(win: &Window) { win.set_visible(false); }

#[cfg(test)]
mod tests {
    use super::*;
    #[test]
    fn rects_from_frames_and_points() {
        assert_eq!(rect_of(&json!({ "frame": [1, 2, 3, 4] })), Some([1.0, 2.0, 3.0, 4.0]));
        assert_eq!(rect_of(&json!({ "at": [100, 50] })), Some([100.0, 50.0, 0.0, 0.0]));
        assert_eq!(rect_of(&json!({ "to": [10, 10] })), Some([10.0, 10.0, 0.0, 0.0]));
        assert_eq!(rect_of(&json!({ "frame": [1, 2] })), None);
    }

    #[test]
    fn an_old_idle_never_hides_new_marks() {
        let mut v = Vis { sent: 0, shown: true };
        let first = v.next();          // draw_clear
        let _second = v.next();        // draw, sent before the page's idle for the clear arrived
        assert!(!v.idle(first), "the idle from before the draw must not hide it");
        assert!(v.shown);
        assert!(v.idle(2), "idle after everything sent hides");
        assert!(!v.idle(2), "already hidden");
    }
}
