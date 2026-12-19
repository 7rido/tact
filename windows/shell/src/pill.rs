//! Tact's floating button on Windows: the controller half of the Mac helper's Pill.swift.
//!
//! The Mac helper draws the button itself. Here Tact.exe draws it (pill.html, in a transparent,
//! always-on-top window of its own) and answers the page's button commands before they would reach
//! the helper:
//!   pill {state, text, actions, bubble, progress, fx, menu, ...} -> P.update, reply {state}
//!   pill_level {level}                                         -> P.level, reply {}
//!   settings {pill_scale, text_scale, orb_scale, ...}           -> P.settings, then on to the helper,
//!                                                                  whose answer gets "pill": metrics
//! and the helper's stt_level events also drive the voice ring, as Pill.micLevel does on the Mac.
//! Its events go to the page in the helper's own output, as the Mac helper sends them:
//! pill_click {button}, pill_menu {item}, pill_hover {on}, pill_moved {right|left, bottom}.
//!
//! Positions are in physical pixels, y down. The anchor is the glass's bottom corner on the side
//! it is snapped to (right, or left), as in Pill.swift; the window grows away from it.

use serde_json::{json, Value};
use std::collections::HashSet;
use std::sync::atomic::{AtomicBool, Ordering};
use std::sync::Mutex;
use std::time::Instant;
use tao::dpi::PhysicalSize;
use tao::window::Window;

pub const HTML: &str = include_str!("pill.html");
const MARGIN: f64 = 16.0;
const GLIDE_S: f64 = 0.22;

#[derive(Clone, Copy, Debug, Default, PartialEq)]
pub struct Rect { pub l: f64, pub t: f64, pub r: f64, pub b: f64 }
impl Rect {
    fn contains(&self, x: f64, y: f64) -> bool { x >= self.l && x < self.r && y >= self.t && y < self.b }
    fn mid(&self) -> (f64, f64) { ((self.l + self.r) / 2.0, (self.t + self.b) / 2.0) }
}

/// A helper line after Pill::helper_line: changed (empty: dropped), a script for the button, a mark.
#[derive(Default)]
pub struct LineOut { pub replace: Option<String>, pub pill_js: Option<String>, pub fx: Option<Value> }

/// What the page or the button asked for that the event loop has to carry out.
pub enum Act { Page(Value), Js(String), Menu(Value), Settle(u64) }

#[derive(Default)]
pub struct St {
    anchor: Option<(f64, f64)>,
    align_left: bool,
    // The button's last layout, in CSS px: window, glass, bubble (0 when none), gaps.
    w: f64, h: f64, gw: f64, gh: f64, bw: f64, bh: f64, gap: f64, pad: f64,
    hidden: bool,
    shown: bool,
    ready: bool,
    queue: Vec<String>,
    hit: bool,
    hover: bool,
    dragging: bool,
    glide: Option<((f64, f64), (f64, f64), Instant)>,
    gen: u64,
    ticks: u64,
    // Sizes and looks (Pill.scale, textScale, orbScale...), for the settings answer.
    scale: f64, text_scale: f64, orb_scale: f64, high_contrast: bool, dwell_ms: i64, reduce_motion: bool, screen_w: f64,
    /// Ripples where the helper clicks and the pointer's tail (setting click_effects; on by default, as on the Mac).
    click_effects: bool,
    pending_settings: HashSet<u64>,
}

pub struct Pill { st: Mutex<St>, pub visible: AtomicBool }

fn root() -> std::path::PathBuf {
    std::env::var("ANTDRIVE_ROOT").map(Into::into).unwrap_or_else(|_| std::path::PathBuf::from(crate::home()).join(".antdrive"))
}

impl Pill {
    pub fn new(reduce_motion: bool) -> Self {
        Pill {
            st: Mutex::new(St { scale: 1.0, text_scale: 1.0, orb_scale: 1.0, reduce_motion, screen_w: 1440.0, hidden: true, click_effects: true, ..Default::default() }),
            visible: AtomicBool::new(false),
        }
    }
    fn st(&self) -> std::sync::MutexGuard<'_, St> { self.st.lock().unwrap_or_else(|e| e.into_inner()) }

    /// A script for the button's page: now if it has loaded, else when it says it's ready.
    pub fn script(&self, s: String) -> Option<String> {
        let mut st = self.st();
        if st.ready { Some(s) } else { st.queue.push(s); None }
    }

    /// The page's `settings` args, Pill.swift's way: the parts that are the button's, for P.settings.
    pub fn settings(&self, a: &Value, id: Option<u64>) -> Option<String> {
        let mut st = self.st();
        if let Some(id) = id { st.pending_settings.insert(id); }
        let clamp = |k: &str, lo: f64, hi: f64| a[k].as_f64().map(|v| v.clamp(lo, hi));
        let mut changed = false;
        if let Some(v) = a["pill_large"].as_bool() {
            if a["pill_scale"].is_null() && a["text_scale"].is_null() { st.scale = if v { 1.35 } else { 1.0 }; st.text_scale = if v { 1.25 } else { 1.0 }; changed = true; }
        }
        if let Some(v) = clamp("pill_scale", 0.75, 2.5) { st.scale = v; changed = true; }
        if let Some(v) = clamp("text_scale", 0.75, 2.5) { st.text_scale = v; changed = true; }
        if let Some(v) = clamp("orb_scale", 0.6, 2.2) { st.orb_scale = v; changed = true; }
        if let Some(v) = a["high_contrast"].as_bool() { st.high_contrast = v; changed = true; }
        if let Some(v) = a["pill_dwell_ms"].as_i64() { st.dwell_ms = if v <= 0 { 0 } else { v.clamp(500, 5000) }; changed = true; }
        if let Some(v) = a["reduce_motion"].as_bool() { st.reduce_motion = v; changed = true; }
        if let Some(v) = a["click_effects"].as_bool() { st.click_effects = v; }
        changed.then(|| format!("P.settings({})", Self::looks(&st)))
    }
    fn looks(st: &St) -> Value {
        json!({ "scale": st.scale, "textScale": st.text_scale, "orbScale": st.orb_scale, "highContrast": st.high_contrast,
                "dwellMs": st.dwell_ms, "reduceMotion": st.reduce_motion, "screenW": st.screen_w, "alignLeft": st.align_left, "dblMs": double_click_ms() })
    }

    /// Pill.metrics: what the sizes come to, in points (CSS px here).
    fn metrics(st: &St) -> Value {
        let label = (13.0 * st.text_scale * 2.0).round() / 2.0;
        let height = (36.0 * st.scale).round().max((label * 2.3).ceil());
        json!({ "scale": st.scale, "text_scale": st.text_scale, "orb_scale": st.orb_scale, "height": height,
                "orb": (14.0 * st.scale * st.orb_scale).round().min(height - 8.0), "label_font": label,
                "bubble_font": (12.5 * st.text_scale * 2.0).round() / 2.0, "button_font": (12.0 * st.text_scale).round(),
                "max_width": (260.0 * st.scale.max(st.text_scale)).round().min(st.screen_w - 2.0 * MARGIN - 28.0).min(900.0) })
    }

    pub fn reduce_motion(&self) -> bool { self.st().reduce_motion }

    /// One whole line of the helper's output, on its way to the page: the answer to a `settings`
    /// gets the button's sizes and the click effects (as the Mac helper's does); stt_level also
    /// drives the voice ring; fx (where the helper clicks and glides) goes to the marks instead.
    pub fn helper_line(&self, line: &str) -> LineOut {
        let mut out = LineOut::default();
        if line.contains("\"stt_level\"") {
            if let Ok(v) = serde_json::from_str::<Value>(line) {
                if let Some(r) = v["data"]["rms"].as_f64() { out.pill_js = Some(format!("P.level({})", r.clamp(0.0, 1.0))); }
            }
            return out;
        }
        if line.contains("\"event\":\"fx\"") {
            out.replace = Some(String::new()); // the page has no use for it
            if let Ok(v) = serde_json::from_str::<Value>(line) {
                let st = self.st();
                if st.click_effects && !(v["data"]["trail"].is_array() && st.reduce_motion) { out.fx = Some(v["data"].clone()); }
            }
            return out;
        }
        let mut st = self.st();
        if st.pending_settings.is_empty() || line.len() > 16 * 1024 || !line.starts_with('{') { return out; }
        let Ok(mut v) = serde_json::from_str::<Value>(line) else { return out };
        let Some(id) = v["id"].as_u64() else { return out };
        if !st.pending_settings.remove(&id) { return out }
        if v["result"].is_object() {
            v["result"]["pill"] = Self::metrics(&st);
            v["result"]["click_effects"] = json!(st.click_effects);
            v["result"]["reduce_motion"] = json!(st.reduce_motion);
            v["result"]["high_contrast"] = json!(st.high_contrast);
        }
        out.replace = Some(format!("{v}\n"));
        out
    }

    // ---- the window (event loop thread)

    /// The screens: (whole, work area) each, physical px. The work area leaves out the taskbar.
    fn screens(win: &Window) -> Vec<(Rect, Rect)> {
        win.available_monitors().map(|m| {
            let (p, s) = (m.position(), m.size());
            let full = Rect { l: p.x as f64, t: p.y as f64, r: p.x as f64 + s.width as f64, b: p.y as f64 + s.height as f64 };
            (full, work_area(&m).unwrap_or(full))
        }).collect()
    }
    fn primary(win: &Window) -> (Rect, Rect, f64) {
        let m = win.primary_monitor().or_else(|| win.available_monitors().next());
        match m {
            Some(m) => {
                let (p, s) = (m.position(), m.size());
                let full = Rect { l: p.x as f64, t: p.y as f64, r: p.x as f64 + s.width as f64, b: p.y as f64 + s.height as f64 };
                (full, work_area(&m).unwrap_or(full), m.scale_factor())
            }
            None => { let r = Rect { l: 0.0, t: 0.0, r: 1440.0, b: 900.0 }; (r, r, 1.0) }
        }
    }
    fn default_anchor(win: &Window) -> (f64, f64) {
        let (_, v, k) = Self::primary(win);
        (v.r - MARGIN * k, v.b - MARGIN * k)
    }
    fn on_screen(win: &Window, p: (f64, f64)) -> bool {
        Self::screens(win).iter().any(|(f, _)| f.contains(p.0 - 10.0, p.1 - 10.0) || f.contains(p.0 + 10.0, p.1 - 10.0))
    }

    /// The width a bubble may take uses the main screen's width (Pill.maxWidth).
    pub fn init(&self, win: &Window) -> String {
        let (_, v, k) = Self::primary(win);
        let mut st = self.st();
        st.screen_w = (v.r - v.l) / k;
        // Where it was left (only if that spot is still on a screen), or the bottom-right corner.
        // Tests put their own button somewhere else, so it never sits on top of the person's.
        let saved = std::fs::read(root().join("pill.json")).ok().and_then(|d| serde_json::from_slice::<Value>(&d).ok());
        let at = std::env::var("ANTDRIVE_PILL_AT").ok().and_then(|s| { let v: Vec<f64> = s.split(',').filter_map(|x| x.trim().parse().ok()).collect(); (v.len() == 2).then(|| (v[0], v[1])) });
        let from_file = saved.as_ref().and_then(|o| {
            let x = o["right"].as_f64().or(o["left"].as_f64())?;
            Some(((x, o["bottom"].as_f64()?), o["left"].is_number()))
        });
        st.anchor = Some(match (at, from_file) {
            (Some(p), _) => p,
            (None, Some((p, left))) if Self::on_screen(win, p) => { st.align_left = left; p }
            _ => Self::default_anchor(win),
        });
        click_through(win, true);
        format!("P.settings({})", Self::looks(&st))
    }

    /// Glass and bubble on screen, physical px.
    fn rects(st: &St, k: f64) -> (Rect, Option<Rect>) {
        let (ax, ay) = st.anchor.unwrap_or((0.0, 0.0));
        let span = |w: f64| if st.align_left { (ax, ax + w * k) } else { (ax - w * k, ax) };
        let (l, r) = span(st.gw);
        let glass = Rect { l, t: ay - st.gh * k, r, b: ay };
        let bubble = (st.bw > 0.0).then(|| { let (l, r) = span(st.bw); let b = ay - (st.gh + st.gap) * k; Rect { l, t: b - st.bh * k, r, b } });
        (glass, bubble)
    }

    /// Puts the window where the anchor wants it, at the given size (physical px).
    fn place(st: &St, win: &Window, w: f64, h: f64) {
        let k = win.scale_factor();
        let (ax, ay) = st.anchor.unwrap_or((0.0, 0.0));
        let x = if st.align_left { ax - st.pad * k } else { ax + st.pad * k - w };
        let y = ay + st.pad * k - h;
        place_window(win, x.round() as i32, y.round() as i32, w.round() as u32, h.round() as u32);
    }

    fn apply(&self, st: &mut St, win: &Window, animated: bool) -> Option<Act> {
        if st.hidden || st.anchor.is_none() { return None; }
        let k = win.scale_factor();
        let (w, h) = ((st.w * k).ceil(), (st.h * k).ceil());
        let cur: PhysicalSize<u32> = win.inner_size();
        let (cw, ch) = (cur.width as f64, cur.height as f64);
        st.gen += 1;
        // Growing happens at once (the glass animates inside); shrinking waits for the animation,
        // or the glass would be cut off while it narrows.
        let settle = animated && st.shown && (w < cw || h < ch);
        let (pw, ph) = if settle { (w.max(cw), h.max(ch)) } else { (w, h) };
        Self::place(st, win, pw, ph);
        if !st.shown {
            // A hidden test run (TACT_HIDDEN) never puts its button on the screen.
            if std::env::var("TACT_HIDDEN").is_err() { show_window(win); }
            st.shown = true; self.visible.store(true, Ordering::SeqCst);
        }
        settle.then_some(Act::Settle(st.gen))
    }

    /// The shrink a moment after a smaller layout (if nothing newer came in between).
    pub fn settle(&self, win: &Window, gen: u64) {
        let mut st = self.st();
        if st.gen == gen { let _ = self.apply(&mut st, win, false); }
    }

    /// A message from the button's page.
    pub fn from_button(&self, win: &Window, m: &Value) -> Vec<Act> {
        let mut st = self.st();
        let k = win.scale_factor();
        match m["ev"].as_str().unwrap_or("") {
            "ready" => { st.ready = true; std::mem::take(&mut st.queue).into_iter().map(Act::Js).collect() }
            "layout" => {
                if m["hidden"].as_bool() == Some(true) {
                    st.hidden = true;
                    if st.shown { hide_window(win); st.shown = false; st.hit = false; click_through(win, true); self.visible.store(false, Ordering::SeqCst); }
                    if st.hover { st.hover = false; return vec![Act::Page(json!({ "event": "pill_hover", "data": { "on": false } }))]; }
                    return vec![];
                }
                st.hidden = false;
                let f = |key: &str| m[key].as_f64().unwrap_or(0.0);
                (st.w, st.h, st.gw, st.gh, st.bw, st.bh, st.gap, st.pad) = (f("w"), f("h"), f("gw"), f("gh"), f("bw"), f("bh"), f("gap"), f("pad"));
                let animated = !st.reduce_motion;
                self.apply(&mut st, win, animated).into_iter().collect()
            }
            "pill_click" => vec![Act::Page(json!({ "event": "pill_click", "data": m["data"] }))],
            "menu" => vec![Act::Menu(m.clone())],
            "move" => {
                st.dragging = true; st.glide = None;
                if let Some((x, y)) = st.anchor { st.anchor = Some((x + m["dx"].as_f64().unwrap_or(0.0) * k, y + m["dy"].as_f64().unwrap_or(0.0) * k)); }
                let s = win.inner_size();
                Self::place(&st, win, s.width as f64, s.height as f64);
                vec![]
            }
            "dragend" => { st.dragging = false; self.snap(&mut st, win) }
            _ => vec![],
        }
    }

    /// After a drag: to the nearer side of the screen it was dropped on, kept inside it top to
    /// bottom (Pill.snapToEdge). The side decides which corner the anchor is.
    fn snap(&self, st: &mut St, win: &Window) -> Vec<Act> {
        let k = win.scale_factor();
        let (glass, _) = Self::rects(st, k);
        let (cx, cy) = glass.mid();
        let scr = Self::screens(win);
        let v = scr.iter().find(|(f, _)| f.contains(cx, cy)).or(scr.first()).map(|x| x.1).unwrap_or(Self::primary(win).1);
        let left = cx < (v.l + v.r) / 2.0;
        let from = (if left { glass.l } else { glass.r }, glass.b);
        let flipped = left != st.align_left;
        st.align_left = left;
        st.anchor = Some(from);
        let y = glass.b.max(v.t + (MARGIN + st.gh) * k).min(v.b - MARGIN * k);
        let to = (if left { v.l + MARGIN * k } else { v.r - MARGIN * k }, y);
        let mut acts = vec![];
        if flipped { acts.push(Act::Js(format!("P.settings({})", Self::looks(st)))); }
        if st.reduce_motion { st.anchor = Some(to); let s = win.inner_size(); Self::place(st, win, s.width as f64, s.height as f64); }
        else { st.glide = Some((from, to, Instant::now())); }
        // Saved where it will end up, and told to the page.
        let key = if left { "left" } else { "right" };
        let pos = json!({ key: to.0, "bottom": to.1 });
        let _ = std::fs::create_dir_all(root());
        let _ = std::fs::write(root().join("pill.json"), pos.to_string());
        acts.push(Act::Page(json!({ "event": "pill_moved", "data": pos })));
        acts
    }

    /// About 30 times a second while the button shows: the snap glide, which parts take the
    /// pointer (the glass and the bubble; the margin around them lets clicks through, as the Mac
    /// panel's hitTest does), hover, and a button left on a screen that went away.
    pub fn tick(&self, win: &Window) -> Vec<Act> {
        let mut st = self.st();
        if !st.shown { return vec![]; }
        let k = win.scale_factor();
        st.ticks += 1;
        if let Some((from, to, t0)) = st.glide {
            let t = (t0.elapsed().as_secs_f64() / GLIDE_S).min(1.0);
            let e = 1.0 - (1.0 - t).powi(3);
            st.anchor = Some((from.0 + (to.0 - from.0) * e, from.1 + (to.1 - from.1) * e));
            if t >= 1.0 { st.glide = None; }
            let s = win.inner_size();
            Self::place(&st, win, s.width as f64, s.height as f64);
        }
        if st.ticks % 30 == 0 && !st.dragging && st.glide.is_none() {
            if let Some(a) = st.anchor { if !Self::on_screen(win, a) { st.anchor = Some(Self::default_anchor(win)); let _ = self.apply(&mut st, win, false); } }
        }
        let Ok(p) = win.cursor_position() else { return vec![] };
        let (glass, bubble) = Self::rects(&st, k);
        // The glass is a capsule: its round ends don't take the pointer outside the curve.
        let rr = (glass.b - glass.t) / 2.0;
        let in_glass = glass.contains(p.x, p.y) && {
            let cx = p.x.clamp(glass.l + rr, glass.r - rr);
            (p.x - cx).powi(2) + (p.y - (glass.t + rr)).powi(2) <= rr * rr
        };
        let in_bubble = bubble.is_some_and(|b| b.contains(p.x, p.y));
        let hit = in_glass || in_bubble || st.dragging;
        if hit != st.hit { st.hit = hit; click_through(win, !hit); }
        if in_glass != st.hover && !st.dragging {
            st.hover = in_glass;
            return vec![Act::Page(json!({ "event": "pill_hover", "data": { "on": in_glass } }))];
        }
        vec![]
    }

    #[cfg(test)]
    pub fn test_state(&self, f: impl FnOnce(&mut St)) { f(&mut self.st()) }
}

#[cfg(test)]
impl St {
    pub fn set_layout(&mut self, anchor: (f64, f64), left: bool, gw: f64, gh: f64, bw: f64, bh: f64) {
        self.anchor = Some(anchor); self.align_left = left; self.gw = gw; self.gh = gh; self.bw = bw; self.bh = bh; self.gap = 6.0; self.pad = 14.0;
    }
}

/// The right-click menu's entries, in Pill.swift's order: (title, item, checked). "" is a line.
pub fn menu_items(m: &Value) -> Vec<(String, String, Option<bool>)> {
    let muted = m["muted"].as_bool() == Some(true);
    let mut out: Vec<(String, String, Option<bool>)> = vec![];
    for (title, item) in [("Talk", "talk"), ("Stop", "stop"), (if muted { "Listen again (Hey Tact)" } else { "Mute" }, if muted { "listen" } else { "mute" }),
                          ("Undo last task", "undo"), ("Guide mode (show me, don't click)", "guide"), ("Fastest speed", "fastest"),
                          ("Remembered tasks…", "memory"), ("Show Tact panel", "panel"), ("Hide to the notification area", "hide"), ("Quit Tact", "quit")] {
        if ["guide", "panel", "quit"].contains(&item) { out.push((String::new(), String::new(), None)); }
        if item == "memory" {
            if let Some(models) = m["models"].as_array().filter(|a| !a.is_empty()) {
                // The model that plans, as a submenu: "model:<id>" entries after a "Model" header.
                out.push(("Model".into(), "model".into(), None));
                for x in models {
                    let Some(id) = x["id"].as_str() else { continue };
                    out.push((format!("  {}", x["label"].as_str().unwrap_or(id)), format!("model:{id}"), Some(m["model"].as_str() == Some(id))));
                }
            }
        }
        let checked = match item { "guide" => Some(m["guide"].as_bool() == Some(true)), "fastest" => Some(m["fast"].as_bool() == Some(true)), _ => None };
        out.push((title.into(), item.into(), checked));
    }
    out
}

// ---- platform parts

#[cfg(windows)]
fn work_area(m: &tao::monitor::MonitorHandle) -> Option<Rect> {
    use tao::platform::windows::MonitorHandleExtWindows;
    use windows::Win32::Graphics::Gdi::{GetMonitorInfoW, HMONITOR, MONITORINFO};
    let mut mi = MONITORINFO { cbSize: std::mem::size_of::<MONITORINFO>() as u32, ..Default::default() };
    unsafe { GetMonitorInfoW(HMONITOR(m.hmonitor() as _), &mut mi).as_bool() }
        .then(|| Rect { l: mi.rcWork.left as f64, t: mi.rcWork.top as f64, r: mi.rcWork.right as f64, b: mi.rcWork.bottom as f64 })
}
#[cfg(not(windows))]
fn work_area(_m: &tao::monitor::MonitorHandle) -> Option<Rect> { None }

/// Size and place in one move, staying on top and never taking focus from the person's window.
#[cfg(windows)]
fn place_window(win: &Window, x: i32, y: i32, w: u32, h: u32) {
    use tao::platform::windows::WindowExtWindows;
    use windows::Win32::Foundation::HWND;
    use windows::Win32::UI::WindowsAndMessaging::{SetWindowPos, HWND_TOPMOST, SWP_NOACTIVATE};
    unsafe { let _ = SetWindowPos(HWND(win.hwnd() as _), Some(HWND_TOPMOST), x, y, w as i32, h as i32, SWP_NOACTIVATE); }
}
#[cfg(not(windows))]
fn place_window(win: &Window, x: i32, y: i32, w: u32, h: u32) {
    win.set_inner_size(PhysicalSize::new(w, h));
    win.set_outer_position(tao::dpi::PhysicalPosition::new(x, y));
}

#[cfg(windows)]
fn show_window(win: &Window) {
    use tao::platform::windows::WindowExtWindows;
    use windows::Win32::Foundation::HWND;
    use windows::Win32::UI::WindowsAndMessaging::{ShowWindow, SW_SHOWNOACTIVATE};
    unsafe { let _ = ShowWindow(HWND(win.hwnd() as _), SW_SHOWNOACTIVATE); }
}
#[cfg(not(windows))]
fn show_window(win: &Window) { win.set_visible(true); }

#[cfg(windows)]
fn hide_window(win: &Window) {
    use tao::platform::windows::WindowExtWindows;
    use windows::Win32::Foundation::HWND;
    use windows::Win32::UI::WindowsAndMessaging::{ShowWindow, SW_HIDE};
    unsafe { let _ = ShowWindow(HWND(win.hwnd() as _), SW_HIDE); }
}
#[cfg(not(windows))]
fn hide_window(win: &Window) { win.set_visible(false); }

/// Lets the pointer through the whole window, or not. The same two flags tao's
/// set_ignore_cursor_events uses, flipped here because tao rewrites the window's whole extended
/// style when it changes them, and that would drop "never take focus" and "not in Alt+Tab".
/// For the same reason nothing here changes the button window through tao's own flags.
#[cfg(windows)]
fn click_through(win: &Window, on: bool) {
    use tao::platform::windows::WindowExtWindows;
    use windows::Win32::Foundation::HWND;
    use windows::Win32::UI::WindowsAndMessaging::*;
    let h = HWND(win.hwnd() as _);
    let bits = (WS_EX_TRANSPARENT.0 | WS_EX_LAYERED.0) as isize;
    unsafe {
        let ex = GetWindowLongPtrW(h, GWL_EXSTYLE);
        let new = if on { ex | bits } else { ex & !bits };
        if new != ex { SetWindowLongPtrW(h, GWL_EXSTYLE, new); }
    }
}
#[cfg(not(windows))]
fn click_through(win: &Window, on: bool) { let _ = win.set_ignore_cursor_events(on); }

/// The button's window: no frame, no taskbar entry, not in Alt+Tab, never activated by a click,
/// and left out of screen captures (Tact's own screenshots included, as on the Mac).
#[cfg(windows)]
pub fn style_window(win: &Window) {
    use tao::platform::windows::WindowExtWindows;
    use windows::Win32::Foundation::HWND;
    use windows::Win32::UI::WindowsAndMessaging::*;
    let h = HWND(win.hwnd() as _);
    unsafe {
        let ex = GetWindowLongPtrW(h, GWL_EXSTYLE);
        SetWindowLongPtrW(h, GWL_EXSTYLE, ex | (WS_EX_NOACTIVATE.0 | WS_EX_TOOLWINDOW.0 | WS_EX_TOPMOST.0) as isize);
        // (ANTDRIVE_HL_CAPTURABLE=1, as for the marks window: a test's own screen pictures may show it)
        if std::env::var("ANTDRIVE_HL_CAPTURABLE").as_deref() != Ok("1") { let _ = SetWindowDisplayAffinity(h, WDA_EXCLUDEFROMCAPTURE); }
    }
}
#[cfg(not(windows))]
pub fn style_window(_win: &Window) {}

/// The person's double-click speed (Settings > Bluetooth & devices > Mouse), 500 ms by default.
#[cfg(windows)]
fn double_click_ms() -> u32 { unsafe { windows::Win32::UI::Input::KeyboardAndMouse::GetDoubleClickTime() }.clamp(200, 900) }
#[cfg(not(windows))]
fn double_click_ms() -> u32 { 500 }

/// Windows' "Animation effects" switch (Settings > Accessibility > Visual effects): off means
/// reduced motion, as the Mac's Reduce Motion.
#[cfg(windows)]
pub fn system_reduce_motion() -> bool {
    use windows::Win32::UI::WindowsAndMessaging::{SystemParametersInfoW, SPI_GETCLIENTAREAANIMATION, SYSTEM_PARAMETERS_INFO_UPDATE_FLAGS};
    let mut on = windows::core::BOOL(1);
    unsafe { let _ = SystemParametersInfoW(SPI_GETCLIENTAREAANIMATION, 0, Some(&mut on as *mut _ as *mut _), SYSTEM_PARAMETERS_INFO_UPDATE_FLAGS(0)); }
    !on.as_bool()
}
#[cfg(not(windows))]
pub fn system_reduce_motion() -> bool { false }

#[cfg(test)]
mod tests {
    use super::*;
    #[test]
    fn settings_follow_pill_swift() {
        let p = Pill::new(false);
        assert!(p.settings(&json!({ "cursor_speed": 300 }), None).is_none());
        let js = p.settings(&json!({ "pill_scale": 9, "text_scale": 1.25, "orb_scale": 0.1, "pill_dwell_ms": 100 }), Some(7)).unwrap();
        assert!(js.contains("\"scale\":2.5") && js.contains("\"orbScale\":0.6") && js.contains("\"dwellMs\":500"), "{js}");
        // pill_large alone is the older on/off form
        p.settings(&json!({ "pill_large": true }), None);
        let line = r#"{"id":7,"ok":true,"result":{"cursor_speed":300}}"#;
        let out = p.helper_line(line);
        let v: Value = serde_json::from_str(out.replace.unwrap().trim()).unwrap();
        assert_eq!(v["result"]["pill"]["scale"], json!(1.35));
        assert_eq!(v["result"]["pill"]["height"], json!(49.0)); // max(round(36*1.35)=49, ceil(16*2.3)=37)
        assert_eq!(v["result"]["click_effects"], json!(true));
        assert!(p.helper_line(line).replace.is_none(), "answered once only");
        assert_eq!(p.helper_line(r#"{"data":{"rms":0.42},"event":"stt_level"}"#).pill_js.as_deref(), Some("P.level(0.42)"));
        let fx = p.helper_line(r#"{"data":{"ripple":[10,20]},"event":"fx"}"#);
        assert_eq!((fx.replace.as_deref(), fx.fx), (Some(""), Some(json!({ "ripple": [10, 20] }))));
        p.settings(&json!({ "click_effects": false }), None);
        assert!(p.helper_line(r#"{"data":{"ripple":[10,20]},"event":"fx"}"#).fx.is_none(), "no ripples when click effects are off");
    }
    #[test]
    fn rects_follow_the_anchor_side() {
        let p = Pill::new(false);
        p.test_state(|st| st.set_layout((1000.0, 800.0), false, 200.0, 36.0, 300.0, 50.0));
        let st = p.st();
        let (g, b) = Pill::rects(&st, 2.0);
        assert_eq!(g, Rect { l: 600.0, t: 728.0, r: 1000.0, b: 800.0 });
        assert_eq!(b.unwrap(), Rect { l: 400.0, t: 616.0, r: 1000.0, b: 716.0 });
        drop(st);
        p.test_state(|st| st.align_left = true);
        let (g, _) = Pill::rects(&p.st(), 1.0);
        assert_eq!((g.l, g.r), (1000.0, 1200.0));
    }
    #[test]
    fn menu_matches_the_mac() {
        let items = menu_items(&json!({ "guide": true, "fast": false, "muted": true, "models": [{ "id": "m1", "label": "Fable" }], "model": "m1" }));
        let names: Vec<&str> = items.iter().map(|x| x.1.as_str()).collect();
        assert_eq!(names, ["talk", "stop", "listen", "undo", "", "guide", "fastest", "model", "model:m1", "memory", "", "panel", "hide", "", "quit"]);
        assert_eq!(items[5].2, Some(true));
        assert_eq!(items[8].2, Some(true));
    }
}
