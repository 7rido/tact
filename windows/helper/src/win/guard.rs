//! Takeover guard and the Esc-twice stop, with low-level mouse and keyboard hooks.
//!
//! The hook callbacks only look at the event and set flags; they never write output or block
//! (Windows drops a slow low-level hook). A small thread turns the flags into events.
//! Tact's own input carries MAGIC in dwExtraInfo and is ignored.

use super::input::MAGIC;
use crate::out::event;
use crate::State;
use serde_json::json;
use std::sync::atomic::{AtomicBool, AtomicI64, AtomicU64, Ordering};
use std::sync::{Arc, OnceLock};
use windows::Win32::Foundation::*;
use windows::Win32::System::LibraryLoader::GetModuleHandleW;
use windows::Win32::UI::Input::KeyboardAndMouse::{GetAsyncKeyState, GetKeyState, VIRTUAL_KEY, VK_CAPITAL, VK_CONTROL, VK_ESCAPE, VK_LWIN, VK_MENU, VK_RWIN, VK_SHIFT};
use windows::Win32::UI::WindowsAndMessaging::*;

static STATE: OnceLock<Arc<State>> = OnceLock::new();
/// Whether the low-level hooks went in (show me once needs them).
pub static HOOKS_OK: AtomicBool = AtomicBool::new(false);
static LAST_ESC: AtomicU64 = AtomicU64::new(0);
static STOP_PENDING: AtomicBool = AtomicBool::new(false);
static TAKEOVER_PENDING: AtomicBool = AtomicBool::new(false);
static TAKE_X: AtomicI64 = AtomicI64::new(0);
static TAKE_Y: AtomicI64 = AtomicI64::new(0);
static TAKE_KIND: AtomicU64 = AtomicU64::new(0);
// Mouse moves only count once they add up to a real move (a resting hand sends tiny ones).
static LAST_MOVE: AtomicI64 = AtomicI64::new(i64::MIN);
static MOVE_T: AtomicU64 = AtomicU64::new(0);
static MOVED: AtomicU64 = AtomicU64::new(0);
const MOVE_THRESHOLD: u64 = 24;

fn now_ms() -> u64 { unsafe { windows::Win32::System::SystemInformation::GetTickCount64() } }

fn takeover(kind: u64, x: i32, y: i32) {
    let Some(s) = STATE.get() else { return };
    if s.guard_armed.load(Ordering::Relaxed) && s.acting.load(Ordering::Relaxed) && !s.swap_abort() {
        TAKE_X.store(x as i64, Ordering::Relaxed);
        TAKE_Y.store(y as i64, Ordering::Relaxed);
        TAKE_KIND.store(kind, Ordering::Relaxed);
        TAKEOVER_PENDING.store(true, Ordering::Release);
    }
}

unsafe extern "system" fn kb_proc(code: i32, w: WPARAM, l: LPARAM) -> LRESULT {
    if code == HC_ACTION as i32 {
        let k = &*(l.0 as *const KBDLLHOOKSTRUCT);
        let down = w.0 as u32 == WM_KEYDOWN || w.0 as u32 == WM_SYSKEYDOWN;
        if k.dwExtraInfo != MAGIC && down && super::record::watching() {
            let held = |v: VIRTUAL_KEY| (GetAsyncKeyState(v.0 as i32) as u16 & 0x8000) != 0;
            super::record::feed(super::record::Raw::Key { vk: k.vkCode, scan: k.scanCode, ctrl: held(VK_CONTROL), alt: held(VK_MENU) || w.0 as u32 == WM_SYSKEYDOWN && (k.flags.0 & LLKHF_ALTDOWN.0) != 0,
                shift: held(VK_SHIFT), win: held(VK_LWIN) || held(VK_RWIN), caps: (GetKeyState(VK_CAPITAL.0 as i32) & 1) != 0, front: GetForegroundWindow() });
        }
        if k.dwExtraInfo != MAGIC && down {
            if k.vkCode == VK_ESCAPE.0 as u32 {
                let t = now_ms();
                let last = LAST_ESC.swap(t, Ordering::Relaxed);
                if t.saturating_sub(last) < 500 {
                    if let Some(s) = STATE.get() { s.abort.store(true, Ordering::SeqCst); }
                    LAST_ESC.store(0, Ordering::Relaxed);
                    STOP_PENDING.store(true, Ordering::Release);
                }
            }
            let mut p = POINT::default();
            let _ = GetCursorPos(&mut p);
            takeover(WM_KEYDOWN as u64, p.x, p.y);
        }
    }
    CallNextHookEx(None, code, w, l)
}

unsafe extern "system" fn mouse_proc(code: i32, w: WPARAM, l: LPARAM) -> LRESULT {
    if code == HC_ACTION as i32 {
        let m = &*(l.0 as *const MSLLHOOKSTRUCT);
        if m.dwExtraInfo != MAGIC {
            let msg = w.0 as u32;
            if super::record::watching() {
                let at = (m.pt.x, m.pt.y);
                let delta = ((m.mouseData >> 16) as u16) as i16 as i32;
                match msg {
                    WM_LBUTTONDOWN => super::record::feed(super::record::Raw::Press { button: 1, at }),
                    WM_RBUTTONDOWN => super::record::feed(super::record::Raw::Press { button: 2, at }),
                    WM_MOUSEWHEEL => super::record::feed(super::record::Raw::Wheel { dy: delta, dx: 0, at }),
                    WM_MOUSEHWHEEL => super::record::feed(super::record::Raw::Wheel { dy: 0, dx: delta, at }),
                    _ => {}
                }
            }
            if msg == WM_MOUSEMOVE {
                let t = now_ms();
                let packed = ((m.pt.x as i64) << 32) | (m.pt.y as u32 as i64);
                let prev = LAST_MOVE.swap(packed, Ordering::Relaxed);
                let prev_t = MOVE_T.swap(t, Ordering::Relaxed);
                if prev != i64::MIN && t.saturating_sub(prev_t) < 600 {
                    let (px, py) = ((prev >> 32) as i32, prev as i32);
                    let d = (((m.pt.x - px) as f64).powi(2) + ((m.pt.y - py) as f64).powi(2)).sqrt() as u64;
                    let total = MOVED.fetch_add(d, Ordering::Relaxed) + d;
                    if total >= MOVE_THRESHOLD { MOVED.store(0, Ordering::Relaxed); takeover(msg as u64, m.pt.x, m.pt.y); }
                } else { MOVED.store(0, Ordering::Relaxed); }
            } else if matches!(msg, WM_LBUTTONDOWN | WM_RBUTTONDOWN | WM_MBUTTONDOWN | WM_MOUSEWHEEL | WM_MOUSEHWHEEL | WM_XBUTTONDOWN) {
                takeover(msg as u64, m.pt.x, m.pt.y);
            }
        }
    }
    CallNextHookEx(None, code, w, l)
}

pub fn start_guard(s: Arc<State>) {
    super::record::start(s.clone());
    let _ = STATE.set(s);
    std::thread::Builder::new().name("guard".into()).spawn(|| unsafe {
        let module = GetModuleHandleW(None).ok().map(|h| HINSTANCE(h.0));
        let kb = SetWindowsHookExW(WH_KEYBOARD_LL, Some(kb_proc), module, 0);
        let ms = SetWindowsHookExW(WH_MOUSE_LL, Some(mouse_proc), module, 0);
        HOOKS_OK.store(kb.is_ok() && ms.is_ok(), Ordering::SeqCst);
        if kb.is_err() || ms.is_err() {
            // Without the hooks, nothing notices the person taking over or pressing Esc twice. The page is told.
            event("guard_unavailable", json!({ "reason": "hook_failed" }));
            return;
        }
        // Low-level hooks are called through this thread's message loop.
        let mut msg = MSG::default();
        while GetMessageW(&mut msg, None, 0, 0).as_bool() {
            let _ = TranslateMessage(&msg);
            DispatchMessageW(&msg);
        }
    }).ok();
    // Turns the hooks' flags into events, off the hook thread.
    std::thread::spawn(|| loop {
        std::thread::sleep(std::time::Duration::from_millis(15));
        if STOP_PENDING.swap(false, Ordering::Acquire) { event("stop_requested", json!({ "by": "escape_twice" })); }
        if TAKEOVER_PENDING.swap(false, Ordering::Acquire) {
            event("user_takeover", json!({ "event_type": TAKE_KIND.load(Ordering::Relaxed),
                "x": TAKE_X.load(Ordering::Relaxed), "y": TAKE_Y.load(Ordering::Relaxed) }));
        }
    });
}
