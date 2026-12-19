//! The Windows backend. Written on a Mac and cross-compiled: every call in here is untested until it
//! runs on a real PC (see PLAN.md, "What has and hasn't run").
//!
//! Coordinates: the process is Per-Monitor-V2 DPI aware, so window rects, UI Automation rects,
//! captured pixels and SendInput all speak physical screen pixels. Those pixels are what the
//! protocol calls "points" here (screen.scale is 1).

mod capture;
mod cred;
mod guard;
mod input;
mod ocr;
mod speech;
mod stream;
pub mod record;
pub use stream::start as start_stream;
mod stt;
mod uia;

pub use cred::{cred_delete, cred_get, cred_set, key_prompt};
pub use guard::start_guard;
pub use speech::{speak, speak_stop, voices};
pub use stt::{stt_locales, stt_mute, stt_start, stt_stop};

use crate::{batch, keys, win_rules, State};
use serde_json::{json, Value};
use std::sync::atomic::Ordering;
use std::time::{Duration, Instant};
use windows::core::{w, BOOL, PCWSTR, PWSTR};
use windows::Win32::UI::Accessibility::{HCF_HIGHCONTRASTON, HIGHCONTRASTW};
use windows::Win32::Foundation::*;
use windows::Win32::Graphics::Dwm::{DwmGetWindowAttribute, DWMWA_EXTENDED_FRAME_BOUNDS};
use windows::Win32::Security::{GetTokenInformation, TokenElevation, TOKEN_ELEVATION, TOKEN_QUERY};
use windows::Win32::System::Com::{CoInitializeEx, COINIT_MULTITHREADED};
use windows::Win32::System::StationsAndDesktops::{CloseDesktop, OpenInputDesktop, SwitchDesktop, DESKTOP_CONTROL_FLAGS, DESKTOP_SWITCHDESKTOP};
use windows::Win32::System::Threading::*;
use windows::Win32::UI::HiDpi::{SetProcessDpiAwarenessContext, DPI_AWARENESS_CONTEXT_PER_MONITOR_AWARE_V2};
use windows::Win32::UI::Shell::ShellExecuteW;
use windows::Win32::UI::WindowsAndMessaging::*;

pub fn init_process() {
    unsafe { let _ = SetProcessDpiAwarenessContext(DPI_AWARENESS_CONTEXT_PER_MONITOR_AWARE_V2); }
    thread_init();
}

/// COM on this thread (UI Automation, speech). Multithreaded apartment: no message pump needed.
pub fn thread_init() {
    unsafe { let _ = CoInitializeEx(None, COINIT_MULTITHREADED); }
}

/// One Tact at a time per signed-in person.
pub fn claim_instance() -> bool {
    if std::env::var("ANTDRIVE_NO_REFOCUS").is_ok() { return true; } // a test helper beside the real one
    unsafe {
        match CreateMutexW(None, true, w!("Local\\TactHelperOneAtATime")) {
            Ok(h) => { let first = GetLastError() != ERROR_ALREADY_EXISTS; let _ = h; first } // kept open (never closed) for as long as this helper runs
            Err(_) => true,
        }
    }
}

pub fn permissions() -> Value {
    // Windows asks for none of these per app. Microphone access is a privacy switch; null = unknown.
    json!({ "accessibility": true, "screen_recording": true, "input_monitoring": true, "microphone": null,
            "disclaimed": true, "elevated": is_elevated(None) })
}

pub fn screen_main() -> Value {
    unsafe {
        json!({ "width": GetSystemMetrics(SM_CXSCREEN) as f64, "height": GetSystemMetrics(SM_CYSCREEN) as f64, "scale": 1.0 })
    }
}

pub fn screen_reader_on() -> bool {
    let mut on = BOOL(0);
    unsafe { let _ = SystemParametersInfoW(SPI_GETSCREENREADER, 0, Some(&mut on as *mut _ as *mut _), SYSTEM_PARAMETERS_INFO_UPDATE_FLAGS(0)); }
    on.as_bool()
}

pub fn a11y_state() -> Value {
    let mut anim = BOOL(1);
    let mut hc = HIGHCONTRASTW { cbSize: std::mem::size_of::<HIGHCONTRASTW>() as u32, ..Default::default() };
    unsafe {
        let _ = SystemParametersInfoW(SPI_GETCLIENTAREAANIMATION, 0, Some(&mut anim as *mut _ as *mut _), SYSTEM_PARAMETERS_INFO_UPDATE_FLAGS(0));
        let _ = SystemParametersInfoW(SPI_GETHIGHCONTRAST, hc.cbSize, Some(&mut hc as *mut _ as *mut _), SYSTEM_PARAMETERS_INFO_UPDATE_FLAGS(0));
    }
    json!({ "voiceover": screen_reader_on(), "reduce_motion": !anim.as_bool(),
            "increase_contrast": (hc.dwFlags & HCF_HIGHCONTRASTON).0 != 0, "reduce_transparency": false, "switch_control": false })
}

/// Locked: the input desktop isn't ours (the lock screen or a UAC prompt is up).
pub fn session_state() -> Value {
    let locked = unsafe {
        match OpenInputDesktop(DESKTOP_CONTROL_FLAGS(0), false, DESKTOP_SWITCHDESKTOP) {
            Ok(d) => { let can = SwitchDesktop(d).is_ok(); let _ = CloseDesktop(d); !can }
            Err(_) => true,
        }
    };
    json!({ "locked": locked, "on_console": true, "display_asleep": false })
}

// ------------------------------------------------------------------ the window in front

pub struct Front { pub hwnd: HWND, pub pid: u32, pub exe: String, pub name: String, pub title: String, pub frame: [f64; 4] }

/// The window the person is working in: the one in front, unless that is Tact's own window (the
/// person just typed a task there). Then the next real window below it, top to bottom.
pub fn front() -> Option<Front> {
    let f = describe(unsafe { GetForegroundWindow() })?;
    if !is_own(&f) { return Some(f); }
    user_window().and_then(describe)
}

/// A Store app's window belongs to ApplicationFrameHost.exe; the app itself (CalculatorApp.exe…)
/// owns the CoreWindow inside it. Without this every Store app would count as the same app.
fn store_app_exe(frame: HWND) -> Option<String> {
    unsafe {
        let mut fpid = 0u32;
        GetWindowThreadProcessId(frame, Some(&mut fpid));
        let mut child: Option<HWND> = None;
        for _ in 0..50 {
            let Ok(c) = FindWindowExW(Some(frame), child, PCWSTR::null(), PCWSTR::null()) else { break };
            if c.is_invalid() { break; }
            child = Some(c);
            let mut pid = 0u32;
            GetWindowThreadProcessId(c, Some(&mut pid));
            if pid != 0 && pid != fpid {
                let e = exe_path(pid)?;
                return Some(e.rsplit(['\\', '/']).next().unwrap_or("").to_lowercase());
            }
        }
        None
    }
}

/// Where the pointer is now (private mode: an action without a point acts there).
pub fn cursor_point() -> (f64, f64) { input::cursor() }

/// For the first-PC check: every window private mode walks, top first, with its program and kind.
/// record {on}: show me once (recorder.rs, fed by the guard's hooks through record.rs).
pub fn record(on: bool) -> Result<bool, String> {
    if on && !guard::HOOKS_OK.load(std::sync::atomic::Ordering::SeqCst) {
        return Err("watching what you do needs Windows' input hooks, and they couldn't be set up".into());
    }
    Ok(crate::recorder::set(on))
}

pub fn window_list() -> Value {
    let p = crate::privacy::Private::new();
    p.set(&["(none)".into()]);
    json!(stacked(&p).into_iter().take(60).map(|w| json!({ "exe": w.exe, "class": w.class, "rect": w.rect, "exstyle": format!("{:#x}", w.exstyle) })).collect::<Vec<_>>())
}

/// The program in front (private mode's check).
pub fn front_exe() -> Option<String> { front().map(|f| f.exe) }

/// The program whose window is at this screen point (private mode: clicks must land in a picked app).
pub fn exe_at(p: (f64, f64)) -> Option<String> {
    unsafe {
        let w = WindowFromPoint(POINT { x: p.0.round() as i32, y: p.1.round() as i32 });
        if w.is_invalid() { return None; }
        describe(GetAncestor(w, GA_ROOT)).map(|d| d.exe)
    }
}

/// The program an app name starts ("notepad" -> notepad.exe), for private mode's check on open_app.
pub fn app_exe(name: &str) -> Option<String> {
    let run = win_rules::app_alias(name).1;
    let base = run.rsplit(['\\', '/']).next().unwrap_or("").trim().to_lowercase();
    if base.is_empty() || base.contains(':') { return None; } // ms-settings: and the like: not an app the user can pick
    let exe = if base.ends_with(".exe") { base } else { format!("{base}.exe") };
    // Programs that only start a Store app: the app is what private mode sees.
    Some(if exe == "calc.exe" { "calculatorapp.exe".into() } else { exe })
}

/// Every visible top-level window, top to bottom, and whether its app is picked (Tact's own never):
/// what private mode paints black.
pub(crate) fn stacked_windows(p: &crate::privacy::Private) -> Vec<([f64; 4], bool)> {
    stacked(p).into_iter().map(|w| (w.rect, w.shared)).collect()
}

pub(crate) struct Stacked { pub rect: [f64; 4], pub shared: bool, pub exe: String, pub class: String, pub exstyle: u32 }

/// The walk itself (FindWindowExW from the top: unlike EnumWindows it also passes the shell's own
/// bands, such as notifications and Start, which then count as not shared). A shared window counts
/// by its visible frame (no invisible resize border), a hidden one by its whole rectangle.
pub(crate) fn stacked(p: &crate::privacy::Private) -> Vec<Stacked> {
    let mut out = vec![];
    let mut seen: std::collections::HashMap<u32, String> = std::collections::HashMap::new();
    unsafe {
        let mut prev: Option<HWND> = None;
        for _ in 0..4000 {
            let Ok(w) = FindWindowExW(None, prev, PCWSTR::null(), PCWSTR::null()) else { break };
            if w.is_invalid() { break; }
            prev = Some(w);
            let mut cloaked = 0u32;
            let _ = windows::Win32::Graphics::Dwm::DwmGetWindowAttribute(w, windows::Win32::Graphics::Dwm::DWMWA_CLOAKED, &mut cloaked as *mut _ as *mut _, 4);
            if IsWindowVisible(w).as_bool() && !IsIconic(w).as_bool() && cloaked == 0 {
                let mut pid = 0u32;
                GetWindowThreadProcessId(w, Some(&mut pid));
                let mut exe = seen.entry(pid).or_insert_with(|| exe_path(pid).unwrap_or_default().rsplit(['\\', '/']).next().unwrap_or("").to_lowercase()).clone();
                if exe == "applicationframehost.exe" { if let Some(real) = store_app_exe(w) { exe = real; } }
                // Tact's own windows are left out of every capture (excluded by Windows): not painted at all.
                let own = pid == std::process::id() || exe == "tact.exe";
                if !own {
                    let shared = p.allows(Some(&exe));
                    let rect = if shared { window_frame(w) } else {
                        let mut r = RECT::default();
                        let _ = GetWindowRect(w, &mut r);
                        [r.left as f64, r.top as f64, (r.right - r.left) as f64, (r.bottom - r.top) as f64]
                    };
                    let mut cb = [0u16; 128];
                    let n = GetClassNameW(w, &mut cb);
                    out.push(Stacked { rect, shared, exe, class: String::from_utf16_lossy(&cb[..n.max(0) as usize]), exstyle: GetWindowLongW(w, GWL_EXSTYLE) as u32 });
                }
            }
        }
    }
    out
}

fn is_own(f: &Front) -> bool { f.exe == "tact.exe" || f.pid == std::process::id() }

/// True when Tact's own window is in front and no other window is open at all.
pub fn only_tact() -> Option<Front> {
    let f = describe(unsafe { GetForegroundWindow() })?;
    (is_own(&f) && user_window().is_none()).then_some(f)
}

/// Top-level windows in Z-order, skipping hidden, minimised, cloaked (other desktops, suspended
/// store apps), tool windows, tiny ones, the taskbar and desktop, and Tact's own.
fn user_window() -> Option<HWND> {
    unsafe {
        let mut w = GetTopWindow(None).ok()?;
        for _ in 0..500 {
            if usable(w) { return Some(w); }
            w = match GetWindow(w, GW_HWNDNEXT) { Ok(n) if !n.is_invalid() => n, _ => return None };
        }
        None
    }
}

unsafe fn usable(w: HWND) -> bool {
    if !IsWindowVisible(w).as_bool() || IsIconic(w).as_bool() { return false; }
    let ex = GetWindowLongW(w, GWL_EXSTYLE) as u32;
    if ex & WS_EX_TOOLWINDOW.0 != 0 { return false; }
    let mut cloaked = 0u32;
    let _ = windows::Win32::Graphics::Dwm::DwmGetWindowAttribute(w, windows::Win32::Graphics::Dwm::DWMWA_CLOAKED, &mut cloaked as *mut _ as *mut _, 4);
    if cloaked != 0 { return false; }
    let mut cls = [0u16; 64];
    let n = GetClassNameW(w, &mut cls);
    let class = String::from_utf16_lossy(&cls[..n.max(0) as usize]);
    if ["Shell_TrayWnd", "Shell_SecondaryTrayWnd", "Progman", "WorkerW"].contains(&class.as_str()) { return false; }
    let f = window_frame(w);
    if f[2] < 50.0 || f[3] < 50.0 { return false; }
    describe(w).is_some_and(|d| !is_own(&d))
}

/// Keys and typing go to the focused window: when that is Tact's own, give focus back to the
/// person's window first, so the words don't land in Tact's text box.
pub fn refocus_user_window() -> Result<(), String> {
    if std::env::var("ANTDRIVE_NO_REFOCUS").is_ok() { return Ok(()); }
    let Some(fg) = describe(unsafe { GetForegroundWindow() }) else { return Ok(()) };
    if !is_own(&fg) { return Ok(()); }
    let Some(target) = user_window() else { return Err("no window to work in: only Tact's own window is open".into()) };
    unsafe {
        if !SetForegroundWindow(target).as_bool() {
            // Windows only lets the app in front hand focus over; a tagged Alt tap counts as input from us.
            input::alt_tap()?;
            let _ = SetForegroundWindow(target);
        }
        for _ in 0..20 {
            if GetForegroundWindow() == target { return Ok(()); }
            std::thread::sleep(Duration::from_millis(20));
        }
    }
    Err("couldn't bring your window forward; click it once, then ask again".into())
}

fn describe(hwnd: HWND) -> Option<Front> {
    unsafe {
        if hwnd.is_invalid() { return None; }
        let mut pid = 0u32;
        GetWindowThreadProcessId(hwnd, Some(&mut pid));
        let exe = exe_path(pid).unwrap_or_default();
        let mut file = exe.rsplit(['\\', '/']).next().unwrap_or("").to_string();
        if file.eq_ignore_ascii_case("applicationframehost.exe") { if let Some(real) = store_app_exe(hwnd) { file = real; } }
        let mut buf = [0u16; 512];
        let n = GetWindowTextW(hwnd, &mut buf);
        let title = String::from_utf16_lossy(&buf[..n.max(0) as usize]);
        Some(Front { hwnd, pid, name: friendly(&file), exe: file.to_lowercase(), title, frame: window_frame(hwnd) })
    }
}

/// The visible frame (without the invisible resize borders Windows 10/11 add around windows).
pub fn window_frame(hwnd: HWND) -> [f64; 4] {
    let mut r = RECT::default();
    unsafe {
        if DwmGetWindowAttribute(hwnd, DWMWA_EXTENDED_FRAME_BOUNDS, &mut r as *mut _ as *mut _, std::mem::size_of::<RECT>() as u32).is_err() {
            let _ = GetWindowRect(hwnd, &mut r);
        }
    }
    [r.left as f64, r.top as f64, (r.right - r.left) as f64, (r.bottom - r.top) as f64]
}

fn exe_path(pid: u32) -> Option<String> {
    unsafe {
        let h = OpenProcess(PROCESS_QUERY_LIMITED_INFORMATION, false, pid).ok()?;
        let mut buf = [0u16; 1024];
        let mut len = buf.len() as u32;
        let r = QueryFullProcessImageNameW(h, PROCESS_NAME_WIN32, PWSTR(buf.as_mut_ptr()), &mut len);
        let _ = CloseHandle(h);
        r.ok()?;
        Some(String::from_utf16_lossy(&buf[..len as usize]))
    }
}

fn friendly(file: &str) -> String { win_rules::friendly(file) }

/// Is that process (or this one, with None) running as administrator?
pub fn is_elevated(pid: Option<u32>) -> bool {
    unsafe {
        let proc = match pid { Some(p) => match OpenProcess(PROCESS_QUERY_LIMITED_INFORMATION, false, p) { Ok(h) => h, Err(_) => return true }, None => GetCurrentProcess() };
        let mut tok = HANDLE::default();
        // For another process, anything that can't be read counts as "administrator": refusing is safer than input that vanishes.
        let mut out = pid.is_some();
        if OpenProcessToken(proc, TOKEN_QUERY, &mut tok).is_ok() {
            let mut e = TOKEN_ELEVATION::default();
            let mut len = 0u32;
            out = if GetTokenInformation(tok, TokenElevation, Some(&mut e as *mut _ as *mut _), std::mem::size_of::<TOKEN_ELEVATION>() as u32, &mut len).is_ok() {
                e.TokenIsElevated != 0
            } else { pid.is_some() };
            let _ = CloseHandle(tok);
        }
        if pid.is_some() { let _ = CloseHandle(proc); }
        out
    }
}

// ------------------------------------------------------------------ observe

pub fn observe(args: &Value, state: &State) -> Result<Value, String> {
    let t0 = Instant::now();
    let max_side = args["max_side"].as_u64().unwrap_or(1280) as u32;
    let inline = args["image_out"].as_str() == Some("inline");
    let include = args["include_elements"].as_bool().unwrap_or(true);
    let max_el = args["max_elements"].as_u64().unwrap_or(150) as usize;
    let crop_window = args["crop"].as_str() == Some("window");

    let own_only = only_tact();
    let fr = if own_only.is_some() { None } else { front() };
    // Private mode: an app the user didn't pick is nothing but a name-less placeholder, and every
    // picture shows only the picked apps' windows (privacy.rs).
    let private = state.private.is_on();
    let hidden_app = private && fr.as_ref().is_some_and(|f| !state.private.allows(Some(&f.exe)));
    let fr = if hidden_app { None } else { fr };
    let hide = if private { Some(&state.private) } else { None };
    let mut elements = vec![];
    let mut texts = vec![];
    if include {
        if let Some(f) = &fr { (elements, texts) = uia::snapshot(f.hwnd, max_el); }
    }
    let ax_ms = t0.elapsed().as_millis() as u64;
    let hash = batch::elements_hash(&elements);

    let t1 = Instant::now();
    let mut image = Value::Null;
    let mut display = Value::Null;
    let mut look = state.look.lock().unwrap_or_else(|e| e.into_inner());
    let frame_id = look.frame_id + 1;
    if max_side > 0 {
        let mon = capture::monitor_for(fr.as_ref().map(|f| f.hwnd));
        display = json!({ "id": mon.id, "x": mon.rect[0], "y": mon.rect[1], "width": mon.rect[2], "height": mon.rect[3], "scale": 1.0, "main": mon.primary });
        let rect = match (&fr, crop_window) { (Some(f), true) => f.frame, _ => mon.rect };
        let shot = capture::grab(rect, max_side, frame_id, inline, hide)?;
        image = json!({ "path": shot.path, "b64": shot.b64, "width": shot.width, "height": shot.height,
                        "to_screen": shot.to_screen, "origin": [rect[0], rect[1]] });
        if crop_window { image["crop"] = json!("window"); }
        look.origin = (rect[0], rect[1]);
        look.to_screen = shot.to_screen;
        look.map_from_image = true;
    } else if !look.map_from_image {
        look.origin = (0.0, 0.0);
        look.to_screen = 1.0;
    }
    let capture_ms = t1.elapsed().as_millis() as u64;
    // Words read from the window's pixels, as things to click and to check against (Ocr.swift).
    let t2 = Instant::now();
    let mut seen = vec![];
    if args["ocr"].as_bool() == Some(true) && own_only.is_none() {
        if let Some(f) = &fr {
            if let Ok((px, w, h)) = capture::pixels(f.frame, hide) {
                seen = crate::seen::list(ocr::read(px, w, h), h as f64, (f.frame[0], f.frame[1]), 1.0);
            }
        }
    }
    let ocr_ms = t2.elapsed().as_millis() as u64;
    // Live view: what moved since the last look (stream picture pixels), and a few earlier moments.
    let changed_region = if state.live.running() && !hidden_app {
        // screen pixels -> this look's picture pixels, cut to the picture
        state.live.take_changed_region().and_then(|r| {
            let (o, k) = (look.origin, look.to_screen.max(1e-6));
            let (iw, ih) = (image["width"].as_f64().unwrap_or(0.0), image["height"].as_f64().unwrap_or(0.0));
            let c = [((r[0] - o.0) / k).max(0.0), ((r[1] - o.1) / k).max(0.0), ((r[2] - o.0) / k).min(iw), ((r[3] - o.1) / k).min(ih)];
            (c[2] > c[0] && c[3] > c[1]).then(|| json!(c.map(f64::round)))
        })
    } else { None };
    let mut film = vec![];
    let n = args["film"].as_u64().unwrap_or(0) as usize;
    if n > 0 && !hidden_app {
        let within = Duration::from_millis(args["film_ms"].as_u64().unwrap_or(3000).clamp(300, 15_000));
        for (i, (ago, f)) in state.live.film(n.min(4), within, Instant::now()).into_iter().enumerate() {
            if let Ok(p) = capture::save_jpeg(&f.px, f.w, f.h, &format!("film-{frame_id}-{i}.jpg")) {
                film.push(json!({ "path": p, "ago_ms": ago, "width": f.w, "height": f.h }));
            }
        }
    }
    let changed = !(args["since_frame"].as_u64() == Some(look.frame_id) && hash == look.last_hash && image.is_null());
    look.frame_id = frame_id;
    look.elements = elements.clone();
    look.has_observation = true;
    look.last_hash = hash.clone();

    let app = if hidden_app { Some(json!({ "name": "(private: not shared)", "bundle_id": "", "pid": 0, "private": true })) } else if let Some(o) = &own_only { Some(json!({ "name": "Tact", "bundle_id": o.exe, "pid": o.pid, "own": true })) } else { fr.as_ref().map(|f| json!({ "name": f.name, "bundle_id": f.exe, "pid": f.pid,
        "own": f.exe == "tact.exe", "elevated": f.pid != 0 && is_elevated(Some(f.pid)) && !is_elevated(None) })) };
    let window = fr.as_ref().map(|f| json!({ "title": f.title, "frame": f.frame }));
    Ok(json!({
        "frame_id": frame_id, "changed": changed, "screen": screen_main(), "display": display,
        "app": app, "window": window, "image": image, "changed_region": changed_region,
        "elements": elements.iter().map(crate::Element::json).collect::<Vec<_>>(),
        "focused_element": elements.iter().find(|e| e.focused).map(|e| e.id.clone()),
        "elements_hash": hash, "texts": texts, "seen": seen, "film": film, "clip": null,
        "map": { "origin": [look.origin.0, look.origin.1], "to_screen": look.to_screen },
        "timings_ms": { "capture": capture_ms, "ax": ax_ms, "shot": 0, "ocr": ocr_ms, "total": t0.elapsed().as_millis() as u64 },
    }))
}

pub fn zoom(args: &Value, state: &State) -> Result<Value, String> {
    if args["target_pid"].as_i64().unwrap_or(0) > 0 { return Err("working out of sight isn't available on Windows yet".into()); }
    let side = args["max_side"].as_u64().unwrap_or(1200) as u32;
    let num = |v: &Value| -> Option<[f64; 4]> { let a = v.as_array()?; Some([a.first()?.as_f64()?, a.get(1)?.as_f64()?, a.get(2)?.as_f64()?, a.get(3)?.as_f64()?]) };
    let r = if let Some(r) = num(&args["rect"]) { r } else if let Some(g) = num(&args["region"]) {
        let l = state.look.lock().unwrap_or_else(|e| e.into_inner());
        [l.origin.0 + g[0] * l.to_screen, l.origin.1 + g[1] * l.to_screen, g[2] * l.to_screen, g[3] * l.to_screen]
    } else { return Err("zoom needs rect or region".into()) };
    let shot = capture::grab(r, side, 0, false, state.private.is_on().then_some(&state.private))?;
    Ok(json!({ "path": shot.path, "width": shot.width, "height": shot.height, "to_screen": shot.to_screen, "origin": [r[0], r[1]] }))
}

// ------------------------------------------------------------------ act

const POINTER: &[&str] = &["left_click", "right_click", "middle_click", "double_click", "triple_click", "left_click_drag", "mouse_move", "scroll", "left_mouse_down", "left_mouse_up"];

pub fn perform(name: &str, a: &Value, state: &State) -> Result<Option<Value>, String> {
    // Windows won't let an ordinary app send input to a window running as administrator (UIPI):
    // the input would vanish. Say so instead of reporting a click that never happened.
    if POINTER.contains(&name) || ["type", "key", "hold_key", "set_value"].contains(&name) {
        if session_state()["locked"] == json!(true) { return Err("the PC is locked or a Windows security prompt is up; Tact can't act there".into()); }
        if let Some(f) = front() {
            if !is_elevated(None) && is_elevated(Some(f.pid)) {
                return Err(format!("{} runs as administrator, and Windows doesn't let Tact control it", f.name));
            }
        }
    }
    let mods = if POINTER.contains(&name) { a["text"].as_str().map(|t| keys::parse(t).map(|c| c.mods)).transpose()?.unwrap_or_default() } else { Default::default() };
    match name {
        "left_click" | "right_click" | "middle_click" | "double_click" | "triple_click" => {
            let p = batch::resolve(a, state)?;
            let (button, n) = match name { "right_click" => (input::Button::Right, 1), "middle_click" => (input::Button::Middle, 1),
                "double_click" => (input::Button::Left, 2), "triple_click" => (input::Button::Left, 3), _ => (input::Button::Left, 1) };
            input::click(p, button, n, mods, state)?;
        }
        "mouse_move" => { let p = batch::resolve(a, state)?; input::move_to(p, state)?; }
        "left_mouse_down" => input::button(input::Button::Left, true)?,
        "left_mouse_up" => input::button(input::Button::Left, false)?,
        "left_click_drag" => {
            let from = match a.get("start_coordinate") { Some(c) if !c.is_null() => batch::to_screen(c, state).ok_or("bad start_coordinate")?, _ => input::cursor() };
            let to = batch::resolve(a, state)?;
            input::drag(from, to, state)?;
        }
        "cursor_position" => {
            let (x, y) = input::cursor();
            let l = state.look.lock().unwrap_or_else(|e| e.into_inner());
            return Ok(Some(json!({ "x": ((x - l.origin.0) / l.to_screen).round(), "y": ((y - l.origin.1) / l.to_screen).round() })));
        }
        "scroll" => {
            if a.get("coordinate").is_some_and(|c| !c.is_null()) || a.get("element").is_some_and(|c| !c.is_null()) {
                let p = batch::resolve(a, state)?; input::move_to(p, state)?;
            }
            let n = a["scroll_amount"].as_i64().unwrap_or(3).clamp(1, 30) as i32;
            match a["scroll_direction"].as_str().unwrap_or("down") {
                "up" => input::wheel(n, false), "down" => input::wheel(-n, false),
                "left" => input::wheel(-n, true), "right" => input::wheel(n, true),
                d => return Err(format!("unknown scroll_direction {d}")),
            }?;
        }
        "type" => { refocus_user_window()?; input::type_text(a["text"].as_str().ok_or("type needs text")?, state)? }
        "key" => {
            // One key or shortcut per step, as on the Mac (the page judges the whole string; "cmd+a cmd+c" is refused).
            let text = a["text"].as_str().ok_or("key needs text")?;
            let mut c = keys::parse(text)?;
            if let Some(why) = keys::refuse(&c) { return Err(why); }
            refocus_user_window()?;
            let explorer = front().is_some_and(|f| f.exe == "explorer.exe");
            if explorer {
                if c.key.as_deref() == Some("forward_delete") && !c.mods.ctrl {
                    return Err("in File Explorer, Delete moves files to the Recycle Bin without Tact asking; use cmd+backspace (Move to Trash), which asks first".into());
                }
                // The Mac's "Move to Trash" (cmd+backspace), already asked about by the page: Delete here.
                if c.mods.ctrl && !c.mods.shift && !c.mods.alt && c.key.as_deref() == Some("backspace") {
                    c = keys::Combo { mods: Default::default(), key: Some("forward_delete".into()), wrote_ctrl: false };
                }
            }
            let n = a["repeat"].as_u64().unwrap_or(1).clamp(1, 100);
            for _ in 0..n {
                if state.abort.load(Ordering::SeqCst) { return Err("stopped".into()); }
                input::combo(&c)?;
            }
        }
        "hold_key" => {
            let c = keys::parse(a["text"].as_str().ok_or("hold_key needs text")?)?;
            if let Some(why) = keys::refuse(&c) { return Err(why); }
            let secs = a["duration"].as_f64().unwrap_or(0.5).clamp(0.0, 10.0);
            refocus_user_window()?;
            input::hold(&c, Duration::from_secs_f64(secs), state)?;
        }
        "wait" => batch::sleep_unless_aborted((a["duration"].as_f64().unwrap_or(1.0).clamp(0.0, 30.0) * 1000.0) as u64, state),
        "set_value" => {
            // Click into the field, select all, type: the same as a person would (no UIA ValuePattern
            // yet, which would skip the field's own checks).
            let value = a["value"].as_str().or(a["text"].as_str()).ok_or("set_value needs value")?;
            let p = batch::resolve(a, state)?;
            if let Some(id) = a["element"].as_str() {
                let l = state.look.lock().unwrap_or_else(|e| e.into_inner());
                if l.elements.iter().any(|e| e.id == id && e.role == "SecureTextField") {
                    return Err("that's a password field; Tact doesn't type passwords".into());
                }
            }
            input::click(p, input::Button::Left, 1, Default::default(), state)?;
            std::thread::sleep(Duration::from_millis(80));
            input::combo(&keys::parse("ctrl+a").map_err(|e| e.to_string())?)?;
            input::type_text(value, state)?;
        }
        "open_app" => return open_app(a["name"].as_str().ok_or("open_app needs name")?, state).map(Some),
        "open_url" => {
            let u = a["url"].as_str().ok_or("open_url needs url")?;
            win_rules::check_url(u)?;
            shell_open(u)?;
            return Ok(Some(wait_front(None, "browser", state)));
        }
        "zoom" => return zoom(a, state).map(Some),
        "files" => return crate::files::perform(a, state.private.is_on()).map(Some),
        "fill" | "select" | "stroke" => return Err(format!("{name} isn't available in Tact for Windows yet")),
        _ => return Err(format!("unknown action {name}")),
    }
    Ok(None)
}

fn wide(s: &str) -> Vec<u16> { s.encode_utf16().chain(std::iter::once(0)).collect() }

fn shell_open(target: &str) -> Result<(), String> {
    let t = wide(target);
    let r = unsafe { ShellExecuteW(None, w!("open"), PCWSTR(t.as_ptr()), PCWSTR::null(), PCWSTR::null(), SW_SHOWNORMAL) };
    if r.0 as isize > 32 { Ok(()) } else { Err(format!("Windows couldn't open {target} ({})", r.0 as isize)) }
}

fn open_app(name: &str, state: &State) -> Result<Value, String> {
    let (display, run) = win_rules::app_alias(name);
    if !win_rules::startable(&run) {
        return Err(format!("\"{name}\" isn't something Tact starts. For a website use open_url with its address; for an app use its name"));
    }
    // Only apps from the table above, or apps installed for the person: a Start menu shortcut, or a
    // registered App Path. Never a bare command found on PATH (System32 has logoff, shutdown...).
    let target = if win_rules::is_known_alias(&run) { run.clone() }
        else if let Some(lnk) = start_menu_shortcut(&run) { lnk }
        else if app_path_registered(&run) { run.clone() }
        else { return Err(format!("no app called \"{name}\" is in the Start menu. For a website use open_url with its address")) };
    shell_open(&target).map_err(|_| format!("Windows couldn't start \"{name}\""))?;
    let mut out = wait_front(Some(&run), &display, state);
    out["resolved"] = json!(display);
    Ok(out)
}

/// "<name>.lnk" in the Start menu (the person's and everyone's), case-insensitive, a few levels deep.
fn start_menu_shortcut(name: &str) -> Option<String> {
    let want = format!("{}.lnk", name.to_lowercase());
    let roots = [std::env::var("APPDATA").ok().map(|a| format!("{a}\\Microsoft\\Windows\\Start Menu\\Programs")),
                 std::env::var("ProgramData").ok().map(|a| format!("{a}\\Microsoft\\Windows\\Start Menu\\Programs"))];
    let mut stack: Vec<(std::path::PathBuf, u32)> = roots.into_iter().flatten().map(|r| (r.into(), 0)).collect();
    while let Some((dir, depth)) = stack.pop() {
        for e in std::fs::read_dir(&dir).ok()?.flatten() {
            let p = e.path();
            if p.is_dir() && depth < 3 { stack.push((p, depth + 1)); }
            else if e.file_name().to_string_lossy().to_lowercase() == want { return Some(p.to_string_lossy().to_string()); }
        }
    }
    None
}

/// HKLM/HKCU ...\App Paths\<name>.exe: how installers register apps that can be started by name.
fn app_path_registered(name: &str) -> bool {
    use windows::Win32::System::Registry::*;
    let key = wide(&format!("Software\\Microsoft\\Windows\\CurrentVersion\\App Paths\\{}.exe", name.trim_end_matches(".exe")));
    [HKEY_CURRENT_USER, HKEY_LOCAL_MACHINE].iter().any(|root| unsafe {
        let mut h = HKEY::default();
        let ok = RegOpenKeyExW(*root, PCWSTR(key.as_ptr()), Some(0), KEY_READ, &mut h).is_ok();
        if ok { let _ = RegCloseKey(h); }
        ok
    })
}

/// Waits (up to 4 s) for a new window in front; reports what is in front then.
fn wait_front(exe: Option<&str>, name: &str, state: &State) -> Value {
    let t = Instant::now();
    let before = front().map(|f| f.hwnd.0 as isize);
    let want = exe.map(|e| format!("{}.exe", e.trim_end_matches(".exe").to_lowercase()));
    while t.elapsed() < Duration::from_secs(4) && !state.abort.load(Ordering::SeqCst) {
        if let Some(f) = front() {
            let hit = match &want { Some(w) => &f.exe == w, None => Some(f.hwnd.0 as isize) != before };
            if hit { return json!({ "front": f.name, "front_ok": true, "front_ms": t.elapsed().as_millis() as u64 }); }
        }
        std::thread::sleep(Duration::from_millis(60));
    }
    json!({ "front": front().map(|f| f.name).unwrap_or_default(), "front_ok": false, "front_ms": t.elapsed().as_millis() as u64, "wanted": name })
}
