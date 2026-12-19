//! Real mouse and keyboard input with SendInput. Every event carries MAGIC in dwExtraInfo, so the
//! takeover guard (guard.rs) can tell Tact's own input from the person's.

use crate::keys::{Combo, Mods};
use crate::State;
use std::sync::atomic::Ordering;
use std::time::Duration;
use windows::Win32::Foundation::POINT;
use windows::Win32::UI::Input::KeyboardAndMouse::*;
use windows::Win32::UI::WindowsAndMessaging::*;

pub const MAGIC: usize = 0x7AC7_0001;

#[derive(Clone, Copy)]
pub enum Button { Left, Right, Middle }

fn send(inputs: &[INPUT]) -> Result<(), String> {
    let n = unsafe { SendInput(inputs, std::mem::size_of::<INPUT>() as i32) };
    if n as usize == inputs.len() { Ok(()) } else {
        Err("Windows blocked the input (a window running as administrator, or a security prompt, may be in front)".into())
    }
}

fn mouse(flags: MOUSE_EVENT_FLAGS, dx: i32, dy: i32, data: i32) -> INPUT {
    INPUT { r#type: INPUT_MOUSE, Anonymous: INPUT_0 { mi: MOUSEINPUT { dx, dy, mouseData: data as u32, dwFlags: flags, time: 0, dwExtraInfo: MAGIC } } }
}

fn key(vk: VIRTUAL_KEY, scan: u16, flags: KEYBD_EVENT_FLAGS) -> INPUT {
    INPUT { r#type: INPUT_KEYBOARD, Anonymous: INPUT_0 { ki: KEYBDINPUT { wVk: vk, wScan: scan, dwFlags: flags, time: 0, dwExtraInfo: MAGIC } } }
}

/// Absolute coordinates are 0..65535 across the whole virtual desktop (all monitors).
fn absolute(p: (f64, f64)) -> (i32, i32) {
    unsafe {
        let vx = GetSystemMetrics(SM_XVIRTUALSCREEN) as f64;
        let vy = GetSystemMetrics(SM_YVIRTUALSCREEN) as f64;
        let vw = (GetSystemMetrics(SM_CXVIRTUALSCREEN) as f64 - 1.0).max(1.0);
        let vh = (GetSystemMetrics(SM_CYVIRTUALSCREEN) as f64 - 1.0).max(1.0);
        (((p.0 - vx) * 65535.0 / vw).round() as i32, ((p.1 - vy) * 65535.0 / vh).round() as i32)
    }
}

pub fn cursor() -> (f64, f64) {
    let mut p = POINT::default();
    unsafe { let _ = GetCursorPos(&mut p); }
    (p.x as f64, p.y as f64)
}

fn jump(p: (f64, f64)) -> Result<(), String> {
    let (x, y) = absolute(p);
    send(&[mouse(MOUSEEVENTF_MOVE | MOUSEEVENTF_ABSOLUTE | MOUSEEVENTF_VIRTUALDESK, x, y, 0)])
}

/// Where Tact clicks (a ripple) and glides (the pointer's tail), for Tact.exe to draw, as the Mac
/// helper's Highlight.ripple / Highlight.trail. Only when Tact.exe draws (TACT_DRAWS_PILL=1); it drops
/// these from what the page sees, and draws them only with click effects on.
fn fx(kind: &str, p: (f64, f64)) {
    static ON: std::sync::OnceLock<bool> = std::sync::OnceLock::new();
    if *ON.get_or_init(|| std::env::var("TACT_DRAWS_PILL").as_deref() == Ok("1")) {
        crate::out::event("fx", serde_json::json!({ kind: [p.0.round(), p.1.round()] }));
    }
}

/// Moves the pointer, gliding when a cursor speed is set (ms per 1000 px), so the person can follow it.
pub fn move_to(p: (f64, f64), state: &State) -> Result<(), String> {
    let speed = state.cursor_speed.load(Ordering::SeqCst) as f64;
    if speed > 0.0 {
        let from = cursor();
        let dist = ((p.0 - from.0).powi(2) + (p.1 - from.1).powi(2)).sqrt();
        let ms = (dist / 1000.0 * speed).clamp(0.0, 600.0);
        let steps = (ms / 12.0).ceil() as i32;
        for i in 1..steps {
            if state.abort.load(Ordering::SeqCst) { return Err("stopped".into()); }
            let t = i as f64 / steps as f64;
            let e = if t < 0.5 { 4.0 * t * t * t } else { 1.0 - (-2.0 * t + 2.0).powi(3) / 2.0 }; // ease-in-out cubic, as the Mac's glide
            let q = (from.0 + (p.0 - from.0) * e, from.1 + (p.1 - from.1) * e);
            jump(q)?;
            if i % 2 == 0 { fx("trail", q); }
            std::thread::sleep(Duration::from_millis(12));
        }
    }
    jump(p)
}

fn flags(b: Button, down: bool) -> MOUSE_EVENT_FLAGS {
    match (b, down) {
        (Button::Left, true) => MOUSEEVENTF_LEFTDOWN, (Button::Left, false) => MOUSEEVENTF_LEFTUP,
        (Button::Right, true) => MOUSEEVENTF_RIGHTDOWN, (Button::Right, false) => MOUSEEVENTF_RIGHTUP,
        (Button::Middle, true) => MOUSEEVENTF_MIDDLEDOWN, (Button::Middle, false) => MOUSEEVENTF_MIDDLEUP,
    }
}

pub fn button(b: Button, down: bool) -> Result<(), String> { send(&[mouse(flags(b, down), 0, 0, 0)]) }

pub fn click(p: (f64, f64), b: Button, count: u32, mods: Mods, state: &State) -> Result<(), String> {
    move_to(p, state)?;
    fx("ripple", p);
    std::thread::sleep(Duration::from_millis(25));
    mods_set(mods, true)?;
    let r = (|| {
        for i in 0..count {
            if state.abort.load(Ordering::SeqCst) { return Err("stopped".to_string()); }
            send(&[mouse(flags(b, true), 0, 0, 0), mouse(flags(b, false), 0, 0, 0)])?;
            if i + 1 < count { std::thread::sleep(Duration::from_millis(60)); }
        }
        Ok(())
    })();
    mods_set(mods, false)?;
    r
}

pub fn drag(from: (f64, f64), to: (f64, f64), state: &State) -> Result<(), String> {
    jump(from)?;
    std::thread::sleep(Duration::from_millis(40));
    button(Button::Left, true)?;
    let steps = 20;
    let r = (|| {
        for i in 1..=steps {
            if state.abort.load(Ordering::SeqCst) { return Err("stopped".to_string()); }
            let t = i as f64 / steps as f64;
            jump((from.0 + (to.0 - from.0) * t, from.1 + (to.1 - from.1) * t))?;
            std::thread::sleep(Duration::from_millis(15));
        }
        Ok(())
    })();
    button(Button::Left, false)?; // always let go, even when stopped
    r
}

/// Positive = up (or right when horizontal). One notch = 120.
pub fn wheel(notches: i32, horizontal: bool) -> Result<(), String> {
    let f = if horizontal { MOUSEEVENTF_HWHEEL } else { MOUSEEVENTF_WHEEL };
    send(&[mouse(f, 0, 0, notches * WHEEL_DELTA as i32)])
}

/// Text as Unicode characters, not key codes: the keyboard layout doesn't matter.
pub fn type_text(text: &str, state: &State) -> Result<(), String> {
    for chunk in text.split_inclusive('\n') {
        for ch in chunk.chars() {
            if state.abort.load(Ordering::SeqCst) { return Err("stopped".into()); }
            if ch == '\n' {
                send(&[key(VK_RETURN, 0, KEYBD_EVENT_FLAGS(0)), key(VK_RETURN, 0, KEYEVENTF_KEYUP)])?;
                continue;
            }
            let mut buf = [0u16; 2];
            let mut ins = vec![];
            for u in ch.encode_utf16(&mut buf).iter() {
                ins.push(key(VIRTUAL_KEY(0), *u, KEYEVENTF_UNICODE));
                ins.push(key(VIRTUAL_KEY(0), *u, KEYEVENTF_UNICODE | KEYEVENTF_KEYUP));
            }
            send(&ins)?;
            std::thread::sleep(Duration::from_millis(4));
        }
    }
    Ok(())
}

fn mods_set(m: Mods, down: bool) -> Result<(), String> {
    let f = if down { KEYBD_EVENT_FLAGS(0) } else { KEYEVENTF_KEYUP };
    let mut v = vec![];
    if m.ctrl { v.push(key(VK_CONTROL, 0, f)); }
    if m.shift { v.push(key(VK_SHIFT, 0, f)); }
    if m.alt { v.push(key(VK_MENU, 0, f)); }
    if m.win { v.push(key(VK_LWIN, 0, f)); }
    if !down { v.reverse(); }
    if v.is_empty() { Ok(()) } else { send(&v) }
}

/// A named key to a virtual-key code, and whether it is an "extended" key (arrows, Insert/Delete...).
fn vk(name: &str) -> Result<(VIRTUAL_KEY, bool), String> {
    let n = name.to_lowercase();
    let k = match n.as_str() {
        "return" => (VK_RETURN, false), "tab" => (VK_TAB, false), "escape" => (VK_ESCAPE, false), "space" => (VK_SPACE, false),
        "backspace" => (VK_BACK, false), "forward_delete" => (VK_DELETE, true), "insert" => (VK_INSERT, true),
        "home" => (VK_HOME, true), "end" => (VK_END, true), "pageup" => (VK_PRIOR, true), "pagedown" => (VK_NEXT, true),
        "up" => (VK_UP, true), "down" => (VK_DOWN, true), "left" => (VK_LEFT, true), "right" => (VK_RIGHT, true),
        "plus" | "=" => (VK_OEM_PLUS, false), "minus" | "-" => (VK_OEM_MINUS, false), "comma" | "," => (VK_OEM_COMMA, false),
        "period" | "." => (VK_OEM_PERIOD, false), "slash" | "/" => (VK_OEM_2, false), "grave" | "`" => (VK_OEM_3, false),
        "bracketleft" | "[" => (VK_OEM_4, false), "backslash" | "\\" => (VK_OEM_5, false), "bracketright" | "]" => (VK_OEM_6, false),
        "semicolon" | ";" => (VK_OEM_1, false), "apostrophe" | "'" => (VK_OEM_7, false),
        "capslock" | "caps_lock" => (VK_CAPITAL, false), "menu" => (VK_APPS, true),
        "volumeup" => (VK_VOLUME_UP, true), "volumedown" => (VK_VOLUME_DOWN, true), "mute" => (VK_VOLUME_MUTE, true),
        "playpause" | "play" => (VK_MEDIA_PLAY_PAUSE, true),
        s if s.len() >= 2 && s.starts_with('f') && s[1..].parse::<u16>().is_ok_and(|n| (1..=24).contains(&n)) =>
            (VIRTUAL_KEY(VK_F1.0 + s[1..].parse::<u16>().unwrap() - 1), false),
        s if s.chars().count() == 1 => {
            let c = s.chars().next().unwrap();
            if c.is_ascii_alphanumeric() { (VIRTUAL_KEY(c.to_ascii_uppercase() as u16), false) } else {
                // Anything else: ask the keyboard layout which key makes that character.
                let r = unsafe { VkKeyScanW(c as u16) };
                if r == -1 { return Err(format!("no key makes \"{c}\" on this keyboard")); }
                (VIRTUAL_KEY((r & 0xff) as u16), false)
            }
        }
        _ => return Err(format!("unknown key \"{name}\"")),
    };
    Ok(k)
}

fn key_event(name: &str, down: bool) -> Result<INPUT, String> {
    let (v, ext) = vk(name)?;
    let mut f = if down { KEYBD_EVENT_FLAGS(0) } else { KEYEVENTF_KEYUP };
    if ext { f |= KEYEVENTF_EXTENDEDKEY; }
    let scan = unsafe { MapVirtualKeyW(v.0 as u32, MAPVK_VK_TO_VSC) } as u16;
    Ok(key(v, scan, f))
}

/// An Alt press and release, tagged as ours: lets this process bring a window forward.
pub fn alt_tap() -> Result<(), String> { send(&[key(VK_MENU, 0, KEYBD_EVENT_FLAGS(0)), key(VK_MENU, 0, KEYEVENTF_KEYUP)]) }

pub fn combo(c: &Combo) -> Result<(), String> {
    mods_set(c.mods, true)?;
    let r = match &c.key {
        Some(k) => key_event(k, true).and_then(|d| key_event(k, false).and_then(|u| send(&[d, u]))),
        None => Ok(()),
    };
    mods_set(c.mods, false)?;
    r
}

pub fn hold(c: &Combo, d: Duration, state: &State) -> Result<(), String> {
    mods_set(c.mods, true)?;
    let r = (|| {
        if let Some(k) = &c.key { send(&[key_event(k, true)?])?; }
        crate::batch::sleep_unless_aborted(d.as_millis() as u64, state);
        if let Some(k) = &c.key { send(&[key_event(k, false)?])?; }
        Ok(())
    })();
    mods_set(c.mods, false)?;
    r
}
