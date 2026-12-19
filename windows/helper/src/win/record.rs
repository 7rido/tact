//! "Show me once" on Windows: the guard's low-level hooks (guard.rs) hand each of the person's own
//! presses here (never Tact's: those carry MAGIC). The hooks only copy the event into a channel;
//! this thread looks up what was clicked (UI Automation), what a key types (the keyboard layout of
//! the app in front) and feeds recorder.rs, which writes the steps.
//!
//! Limits, as Windows sets them: a program running as administrator doesn't pass its input to the
//! hooks of a normal one, so nothing done in such a window is seen; keys typed through a dead key
//! (´ then e) come out as the plain letter.

use crate::recorder::{self, Clicks, Hit, Key, Target};
use crate::State;
use serde_json::{json, Map};
use std::sync::mpsc::{channel, Sender};
use std::sync::{Arc, Mutex, OnceLock};
use std::time::{Duration, Instant};
use windows::Win32::Foundation::*;
use windows::Win32::System::Com::{CoCreateInstance, CoInitializeEx, CLSCTX_INPROC_SERVER, COINIT_MULTITHREADED};
use windows::Win32::UI::Accessibility::*;
use windows::Win32::UI::Input::KeyboardAndMouse::*;
use windows::Win32::UI::WindowsAndMessaging::*;

pub enum Raw {
    Press { button: u32, at: (i32, i32) },
    Wheel { dy: i32, dx: i32, at: (i32, i32) },
    Key { vk: u32, scan: u32, ctrl: bool, alt: bool, shift: bool, win: bool, caps: bool, front: HWND },
}
unsafe impl Send for Raw {}

static TX: OnceLock<Mutex<Sender<Raw>>> = OnceLock::new();

/// From the hooks: cheap, never blocks.
pub fn feed(r: Raw) {
    if let Some(tx) = TX.get() { if let Ok(tx) = tx.try_lock() { let _ = tx.send(r); } }
}
pub fn watching() -> bool { recorder::is_on() }

pub fn start(state: Arc<State>) {
    let (tx, rx) = channel::<Raw>();
    let _ = TX.set(Mutex::new(tx));
    std::thread::Builder::new().name("record".into()).spawn(move || unsafe {
        let _ = CoInitializeEx(None, COINIT_MULTITHREADED);
        let uia: Option<IUIAutomation> = CoCreateInstance(&CUIAutomation8, None, CLSCTX_INPROC_SERVER)
            .or_else(|_| CoCreateInstance(&CUIAutomation, None, CLSCTX_INPROC_SERVER)).ok();
        // Short limits (the Mac's 0.2 s): a hung app must not hold up every key behind it.
        if let Some(u2) = uia.as_ref().and_then(|u| windows::core::Interface::cast::<IUIAutomation2>(u).ok()) {
            let _ = u2.SetConnectionTimeout(200);
            let _ = u2.SetTransactionTimeout(200);
        }
        let mut clicks = Clicks::default();
        while let Ok(raw) = rx.recv() {
            if !recorder::is_on() { continue; }
            match raw {
                Raw::Press { button, at } => {
                    let dbl = Duration::from_millis(GetDoubleClickTime() as u64);
                    let bx = (GetSystemMetrics(SM_CXDOUBLECLK), GetSystemMetrics(SM_CYDOUBLECLK));
                    let count = clicks.press(button, at, Instant::now(), dbl, bx);
                    let hit = describe(uia.as_ref(), at, &state);
                    let b = if button == 2 { "right" } else { "left" };
                    recorder::with(|r, e| r.click(b, count, hit, e));
                }
                Raw::Wheel { dy, dx, at } => {
                    let dir = if dy.abs() >= dx.abs() { if dy > 0 { "up" } else { "down" } } else if dx > 0 { "right" } else { "left" };
                    let shared = shared_at(at, &state);
                    recorder::with(|r, e| r.scroll(dir, shared, Instant::now(), e));
                }
                Raw::Key { vk, scan, ctrl, alt, shift, win, caps, front } => {
                    if is_modifier(vk) { continue; }
                    let to = target(front, &state);
                    // AltGr (ctrl+alt) typing a character is typing, not a shortcut.
                    let chars = typed(vk, scan, shift, caps, ctrl && alt, front);
                    let altgr = ctrl && alt && !chars.is_empty() && !win;
                    let mut k = Key { named: named(vk), base: base(vk), ctrl: ctrl && !altgr, alt: alt && !altgr, shift, win, chars };
                    if k.named == Some("Delete") && !k.ctrl && !k.alt && !k.shift && !k.win && exe_of(front).0 == "explorer.exe" {
                        k.named = Some("BackSpace"); k.ctrl = true; // the helper presses it as Delete there, after the page asks
                    }
                    let focused = || focused_secure(uia.as_ref());
                    recorder::with(|r, e| r.key(k, to, &focused, Instant::now(), e));
                }
            }
        }
    }).ok();
}

fn is_modifier(vk: u32) -> bool {
    [VK_SHIFT, VK_LSHIFT, VK_RSHIFT, VK_CONTROL, VK_LCONTROL, VK_RCONTROL, VK_MENU, VK_LMENU, VK_RMENU, VK_LWIN, VK_RWIN, VK_CAPITAL, VK_NUMLOCK, VK_SCROLL]
        .iter().any(|k| k.0 as u32 == vk)
}

fn named(vk: u32) -> Option<&'static str> {
    let v = VIRTUAL_KEY(vk as u16);
    Some(match v {
        VK_RETURN => "Return", VK_TAB => "Tab", VK_ESCAPE => "Escape", VK_BACK => "BackSpace", VK_DELETE => "Delete",
        VK_HOME => "Home", VK_END => "End", VK_PRIOR => "Page_Up", VK_NEXT => "Page_Down",
        VK_LEFT => "Left", VK_RIGHT => "Right", VK_UP => "Up", VK_DOWN => "Down", VK_SPACE => "space",
        VK_F1 => "F1", VK_F2 => "F2", VK_F3 => "F3", VK_F4 => "F4", VK_F5 => "F5", VK_F6 => "F6",
        VK_F7 => "F7", VK_F8 => "F8", VK_F9 => "F9", VK_F10 => "F10", VK_F11 => "F11", VK_F12 => "F12",
        _ => return None,
    })
}

/// The key's own character, for a shortcut's name (ctrl+s, ctrl+/).
fn base(vk: u32) -> Option<String> {
    let c = unsafe { MapVirtualKeyW(vk, MAPVK_VK_TO_CHAR) } & 0x7FFF;
    char::from_u32(c).filter(|c| !c.is_control() && *c != ' ').map(|c| c.to_lowercase().to_string())
}

/// What the key types in the app in front's keyboard layout, without disturbing its dead-key state.
fn typed(vk: u32, scan: u32, shift: bool, caps: bool, altgr: bool, front: HWND) -> String {
    unsafe {
        let mut st = [0u8; 256];
        if shift { st[VK_SHIFT.0 as usize] = 0x80; }
        if caps { st[VK_CAPITAL.0 as usize] = 0x01; }
        if altgr { st[VK_CONTROL.0 as usize] = 0x80; st[VK_MENU.0 as usize] = 0x80; }
        let layout = GetKeyboardLayout(GetWindowThreadProcessId(front, None));
        let mut buf = [0u16; 8];
        let n = ToUnicodeEx(vk, scan, &st, &mut buf, 0x4, Some(layout));
        if n <= 0 { return String::new(); }
        String::from_utf16_lossy(&buf[..n as usize])
    }
}

fn exe_of(w: HWND) -> (String, u32) {
    let root = unsafe { GetAncestor(w, GA_ROOT) };
    match super::describe(root) { Some(d) => (d.exe, d.pid), None => (String::new(), 0) }
}
fn own(exe: &str, pid: u32) -> bool { pid == std::process::id() || exe == "tact.exe" }

fn target(front: HWND, state: &State) -> Target {
    let (exe, pid) = exe_of(front);
    if own(&exe, pid) { Target::Own } else if !state.private.allows(Some(&exe)) { Target::Hidden } else { Target::Shared }
}
fn shared_at(p: (i32, i32), state: &State) -> bool {
    let w = unsafe { WindowFromPoint(POINT { x: p.0, y: p.1 }) };
    let (exe, pid) = exe_of(w);
    !own(&exe, pid) && state.private.allows(Some(&exe))
}

fn focused_secure(uia: Option<&IUIAutomation>) -> bool {
    // Asked twice before "not known" (which counts as a password field): a browser's first answer
    // can be slow, and a needless stop in the lesson is worse than one more try.
    let ask = || uia.and_then(|u| unsafe { u.GetFocusedElement().ok().and_then(|e| e.CurrentIsPassword().ok()) }).map(|b| b.as_bool());
    recorder::secure_or_unknown(ask().or_else(ask))
}

/// What a click at `p` landed on, by name: the nearest control around it that has one.
fn describe(uia: Option<&IUIAutomation>, p: (i32, i32), state: &State) -> Hit {
    let w = unsafe { WindowFromPoint(POINT { x: p.0, y: p.1 }) };
    if w.is_invalid() { return Hit::Skip("nothing there".into()); }
    let root = unsafe { GetAncestor(w, GA_ROOT) };
    let Some(app) = super::describe(root) else { return Hit::Skip("nothing there".into()) };
    if own(&app.exe, app.pid) { return Hit::Skip("own".into()); }
    if !state.private.allows(Some(&app.exe)) { return Hit::Skip("a click in an app that private mode hides".into()); }
    let mut step = Map::new();
    step.insert("app".into(), json!(app.name));
    step.insert("bundle_id".into(), json!(app.exe));
    step.insert("window".into(), json!(app.title));
    let f = super::window_frame(root);
    if f[2] > 1.0 && f[3] > 1.0 {
        let r = |v: f64| (v * 10000.0).round() / 10000.0;
        step.insert("rel".into(), json!([r((p.0 as f64 - f[0]) / f[2]), r((p.1 as f64 - f[1]) / f[3])]));
    }
    let mut secure = false;
    let (mut role, mut label) = (String::new(), String::new());
    if let Some(u) = uia {
        unsafe {
            if let (Ok(hit), Ok(walker)) = (u.ElementFromPoint(POINT { x: p.0, y: p.1 }), u.ControlViewWalker()) {
                secure = hit.CurrentIsPassword().is_ok_and(|b| b.as_bool());
                let mut el = Some(hit);
                let mut first: Option<(String, String)> = None;
                for _ in 0..7 {
                    let Some(e) = el.take() else { break };
                    let ct = e.CurrentControlType().unwrap_or_default();
                    if ct == UIA_WindowControlTypeId { break; }
                    let pw = e.CurrentIsPassword().is_ok_and(|b| b.as_bool());
                    // The label as observe gives it (name, else help text, the same shortening): a lesson
                    // finds the control again by this label.
                    let mut name = e.CurrentName().map(|b| b.to_string()).unwrap_or_default();
                    if name.trim().is_empty() { name = e.CurrentHelpText().map(|b| b.to_string()).unwrap_or_default(); }
                    let name = super::uia::clip_label(&name);
                    let r = super::uia::role_name(ct, pw);
                    if !name.is_empty() {
                        if first.is_none() { first = Some((r.unwrap_or("Group").to_string(), name.clone())); }
                        if let Some(r) = r { role = r.into(); label = name; secure |= pw; break; }
                    }
                    el = walker.GetParentElement(&e).ok();
                }
                if label.is_empty() { if let Some((r, l)) = first { role = r; label = l; } }
            }
        }
    }
    step.insert("role".into(), json!(role));
    step.insert("label".into(), json!(label));
    Hit::On { step, secure }
}
