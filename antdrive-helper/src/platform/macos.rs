//! macOS implementation.
//!
//! Status (milestone 1 skeleton):
//!   permissions ............ real (AX / screen capture / listen-event preflight)
//!   click/type/key/scroll .. real (CGEvent, tagged with AD_MAGIC)
//!   guard (takeover) ....... real (listen-only CGEventTap on its own CFRunLoop)
//!   observe: screenshot .... interim: /usr/sbin/screencapture + sips (~250-500 ms).
//!                            M2 replaces it with SCScreenshotManager (~30-60 ms).
//!   observe: AX elements ... real (ax.rs): focused app + window walk, menu bar, budgets.
//!   set_value .............. real: AXValue write, falls back to click + type.
//!   open_app ............... `open -a`.

use std::ffi::c_void;
use std::process::Command as Proc;
use std::ptr::NonNull;
use std::sync::atomic::{AtomicU64, Ordering};
use std::sync::Arc;
use std::time::{Duration, Instant};

use anyhow::{anyhow, bail, Context, Result};
use objc2_application_services::AXIsProcessTrusted;
use objc2_core_foundation::{kCFRunLoopCommonModes, CFMachPort, CFRetained, CFRunLoop, CGPoint};
use objc2_core_graphics::*;
use serde_json::{json, Value};

use super::FrameCache;
use crate::protocol::*;
use crate::Shared;

/// Written into kCGEventSourceUserData on every event we post ("ANTDRIVE" as ASCII).
const AD_MAGIC: i64 = 0x414E_5444_5249_5645;
static FRAME: AtomicU64 = AtomicU64::new(0);

// ---------------------------------------------------------------- permissions

pub fn permissions() -> Value {
    json!({
        // Needed to post CGEvents and to read the AX tree.
        "accessibility": unsafe { AXIsProcessTrusted() },
        // Needed for any screenshot (ScreenCaptureKit or screencapture).
        "screen_recording": CGPreflightScreenCaptureAccess(),
        // Needed for the listen-only event tap that detects takeover.
        "input_monitoring": CGPreflightListenEventAccess(),
    })
}

pub fn request_permission(p: Permission) -> bool {
    match p {
        Permission::ScreenRecording => CGRequestScreenCaptureAccess(),
        Permission::InputMonitoring => CGRequestListenEventAccess(),
        Permission::Accessibility => {
            // AXIsProcessTrustedWithOptions(kAXTrustedCheckOptionPrompt) also works;
            // opening the pane is simpler and lets the user see which process to tick.
            let _ = Proc::new("open")
                .arg("x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility")
                .status();
            unsafe { AXIsProcessTrusted() }
        }
    }
}

pub fn main_screen() -> Value {
    let id = CGMainDisplayID();
    let b = CGDisplayBounds(id);
    let px = CGDisplayPixelsWide(id) as f64;
    json!({ "width": b.size.width, "height": b.size.height, "scale": px / b.size.width })
}

// ---------------------------------------------------------------- observe

pub fn observe(shared: &Shared, args: &ObserveArgs) -> Result<Observation> {
    let t0 = Instant::now();
    let id = CGMainDisplayID();
    let b = CGDisplayBounds(id);
    let scale = CGDisplayPixelsWide(id) as f64 / b.size.width;
    let frame_id = FRAME.fetch_add(1, Ordering::SeqCst) + 1;

    let t_ax = Instant::now();
    let snap = if args.include_elements {
        super::ax::snapshot(frame_id, args.max_elements)?
    } else {
        super::ax::Snapshot { app: None, window: None, elements: vec![] }
    };
    let super::ax::Snapshot { app, window, elements } = snap;
    let ax_ms = t_ax.elapsed().as_millis() as u64;
    let elements_hash = hash_elements(&elements);

    // Skip the image when the caller already has a frame and the AX tree is unchanged.
    // (Cheap change detection; M4 adds a pixel diff on a 64x40 thumbnail as well.)
    let prev_hash = shared.last_obs.lock().unwrap().as_ref().map(|c| hash_elements(&c.elements));
    let changed = !(args.since_frame.is_some() && prev_hash.as_deref() == Some(&elements_hash));

    let t_cap = Instant::now();
    let image = if args.max_side > 0 && changed {
        Some(capture_jpeg(frame_id, args.max_side, b.size.width, b.size.height, args.image_out)?)
    } else {
        None
    };
    let cap_ms = t_cap.elapsed().as_millis() as u64;

    let to_screen = image.as_ref().map(|i| i.to_screen).unwrap_or(1.0);
    *shared.last_obs.lock().unwrap() =
        Some(FrameCache { frame_id, elements: elements.clone(), to_screen });

    Ok(Observation {
        frame_id,
        changed,
        screen: Screen { width: b.size.width, height: b.size.height, scale },
        app,
        window,
        image,
        focused_element: elements.iter().find(|e| e.focused).map(|e| e.id.clone()),
        elements,
        elements_hash,
        timings_ms: Timings { capture: cap_ms, ax: ax_ms, total: t0.elapsed().as_millis() as u64 },
    })
}

/// Interim capture path. Replace with ScreenCaptureKit in milestone 2:
///   SCShareableContent.current -> SCContentFilter(display, excludingApplications: [Claude])
///   SCStreamConfiguration { width, height (already downscaled), showsCursor: true }
///   SCScreenshotManager.captureImage(contentFilter:configuration:) -> CGImage -> JPEG via ImageIO.
/// Excluding the Claude app keeps the Antdrive overlay out of the model's view.
fn capture_jpeg(frame: u64, max_side: u32, w_pt: f64, h_pt: f64, out: ImageOut) -> Result<ImageInfo> {
    let dir = std::env::temp_dir().join("antdrive-frames");
    std::fs::create_dir_all(&dir)?;
    let path = dir.join(format!("frame-{frame}.jpg"));
    // Keep only the last few frames on disk.
    let _ = std::fs::remove_file(dir.join(format!("frame-{}.jpg", frame.saturating_sub(5))));
    let p = path.to_string_lossy().to_string();

    let ok = Proc::new("/usr/sbin/screencapture").args(["-x", "-C", "-t", "jpg", "-m", &p]).status()?;
    if !ok.success() {
        bail!("screencapture failed (Screen Recording permission?)");
    }
    let _ = Proc::new("/usr/bin/sips")
        .args(["-Z", &max_side.to_string(), "-s", "formatOptions", "70", &p])
        .output()?;

    // Image size after resize, from the aspect ratio of the display.
    let (iw, ih) = if w_pt >= h_pt {
        (max_side, (max_side as f64 * h_pt / w_pt).round() as u32)
    } else {
        ((max_side as f64 * w_pt / h_pt).round() as u32, max_side)
    };
    let b64 = match out {
        ImageOut::File => None,
        ImageOut::Inline => Some(base64(&std::fs::read(&path)?)),
    };
    Ok(ImageInfo {
        path: (out == ImageOut::File).then_some(p),
        b64,
        width: iw,
        height: ih,
        to_screen: w_pt / iw as f64,
    })
}

fn hash_elements(els: &[Element]) -> String {
    // FNV-1a over role|label|frame; good enough for "did the UI change".
    let mut h: u64 = 0xcbf29ce484222325;
    for e in els {
        for b in format!("{}|{}|{:?}|{:?};", e.role, e.label, e.value, e.frame).bytes() {
            h ^= b as u64;
            h = h.wrapping_mul(0x100000001b3);
        }
    }
    format!("{h:016x}")
}

// ---------------------------------------------------------------- actions

#[derive(Clone, Copy)]
enum Button { Left, Right, Middle }

pub fn perform(shared: &Shared, action: &Action) -> Result<Option<Value>> {
    match action {
        Action::Screenshot => {} // handled by the batch runner
        Action::Zoom { region } => return zoom(shared, *region).map(Some),
        Action::LeftClick(c) => click_with(shared, c, Button::Left, 1)?,
        Action::RightClick(c) => click_with(shared, c, Button::Right, 1)?,
        Action::MiddleClick(c) => click_with(shared, c, Button::Middle, 1)?,
        Action::DoubleClick(c) => click_with(shared, c, Button::Left, 2)?,
        Action::TripleClick(c) => click_with(shared, c, Button::Left, 3)?,
        Action::LeftClickDrag { start_coordinate, start_element, to } => {
            let from = At { coordinate: *start_coordinate, element: start_element.clone() };
            drag(resolve(shared, &from)?, resolve(shared, to)?)?
        }
        Action::MouseMove(at) => move_to(resolve(shared, at)?)?,
        Action::LeftMouseDown | Action::LeftMouseUp => {
            let src = source()?;
            let p = cursor()?;
            let ty = if matches!(action, Action::LeftMouseDown) {
                CGEventType::LeftMouseDown
            } else {
                CGEventType::LeftMouseUp
            };
            post(&*mouse(&src, ty, p, CGMouseButton::Left)?);
        }
        Action::CursorPosition => {
            // Report in image pixels, like the toolset.
            let p = cursor()?;
            let k = to_screen(shared);
            return Ok(Some(json!({ "x": (p.x / k).round(), "y": (p.y / k).round() })));
        }
        Action::Scroll { scroll_direction, scroll_amount, at, text } => {
            if at.coordinate.is_some() || at.element.is_some() {
                move_to(resolve(shared, at)?)?;
            }
            let n = (*scroll_amount).min(50) as i32;
            let (dx, dy) = match scroll_direction {
                ScrollDirection::Up => (0, n),
                ScrollDirection::Down => (0, -n),
                ScrollDirection::Left => (n, 0),
                ScrollDirection::Right => (-n, 0),
            };
            scroll(dx, dy, parse_modifiers(text.as_deref())?)?
        }
        Action::Type { text, at } => {
            if at.coordinate.is_some() || at.element.is_some() {
                click(resolve(shared, at)?, Button::Left, 1, CGEventFlags::empty())?;
                std::thread::sleep(Duration::from_millis(80));
            }
            type_text(shared, text)?
        }
        Action::Key { text, repeat } => {
            for _ in 0..repeat.unwrap_or(1).clamp(1, 100) {
                if shared.abort.load(Ordering::SeqCst) {
                    bail!("aborted");
                }
                key_combo(text)?;
            }
        }
        Action::HoldKey { text, duration } => {
            let (code, flags) = parse_combo(text)?;
            key_event(code, flags, true)?;
            sleep_abortable(shared, (duration.clamp(0.0, 300.0) * 1000.0) as u64);
            key_event(code, flags, false)?;
        }
        Action::Wait { duration } => sleep_abortable(shared, (duration.clamp(0.0, 300.0) * 1000.0) as u64),
        Action::SetValue { element, value } => {
            if super::ax::set_value(element, value).is_ok() {
                return Ok(None);
            }
            let at = At { coordinate: None, element: Some(element.clone()) };
            click(resolve(shared, &at)?, Button::Left, 1, CGEventFlags::empty())?;
            std::thread::sleep(Duration::from_millis(80));
            key_combo("cmd+a")?;
            type_text(shared, value)?
        }
        Action::OpenApp { name } => {
            if !Proc::new("open").args(["-a", name]).status()?.success() {
                bail!("could not open app {name:?}");
            }
        }
        Action::OpenUrl { url } => {
            if !(url.starts_with("https://") || url.starts_with("http://")) {
                bail!("only http(s) URLs can be opened");
            }
            if !Proc::new("open").arg(url).status()?.success() {
                bail!("could not open {url}");
            }
        }
    }
    Ok(None)
}

fn to_screen(shared: &Shared) -> f64 {
    shared.last_obs.lock().unwrap().as_ref().map(|c| c.to_screen).unwrap_or(1.0)
}

fn resolve(shared: &Shared, at: &At) -> Result<CGPoint> {
    let cache = shared.last_obs.lock().unwrap();
    let cache = cache.as_ref().ok_or_else(|| anyhow!("no observation yet; call observe first"))?;
    if let Some(element) = &at.element {
        let e = cache
            .elements
            .iter()
            .find(|e| &e.id == element)
            .ok_or_else(|| anyhow!("unknown element {element} in frame {}", cache.frame_id))?;
        let [x, y, w, h] = e.frame;
        return Ok(CGPoint { x: x + w / 2.0, y: y + h / 2.0 });
    }
    if let Some([x, y]) = at.coordinate {
        return Ok(CGPoint { x: x * cache.to_screen, y: y * cache.to_screen });
    }
    bail!("this action needs a coordinate or an element")
}

/// Full-resolution crop of an image-pixel region, so small text stays legible.
fn zoom(shared: &Shared, [x0, y0, x1, y1]: [f64; 4]) -> Result<Value> {
    let k = to_screen(shared);
    let (x, y, w, h) = (x0 * k, y0 * k, (x1 - x0).abs() * k, (y1 - y0).abs() * k);
    let dir = std::env::temp_dir().join("antdrive-frames");
    std::fs::create_dir_all(&dir)?;
    let path = dir.join(format!("zoom-{}.png", FRAME.load(Ordering::SeqCst)));
    let p = path.to_string_lossy().to_string();
    let rect = format!("{},{},{},{}", x.round(), y.round(), w.round(), h.round());
    // M2: SCScreenshotManager with sourceRect, at the display's native scale.
    if !Proc::new("/usr/sbin/screencapture").args(["-x", "-R", &rect, &p]).status()?.success() {
        bail!("zoom capture failed");
    }
    Ok(json!({ "image_path": p }))
}

fn cursor() -> Result<CGPoint> {
    let ev = CGEvent::new(None).context("CGEventCreate")?;
    Ok(CGEvent::location(Some(&ev)))
}

fn source() -> Result<CFRetained<CGEventSource>> {
    CGEventSource::new(CGEventSourceStateID::HIDSystemState).context("CGEventSource")
}

fn post(ev: &CGEvent) {
    CGEvent::set_integer_value_field(Some(ev), CGEventField::EventSourceUserData, AD_MAGIC);
    CGEvent::post(CGEventTapLocation::HIDEventTap, Some(ev));
}

fn mouse(src: &CGEventSource, ty: CGEventType, p: CGPoint, b: CGMouseButton) -> Result<CFRetained<CGEvent>> {
    CGEvent::new_mouse_event(Some(src), ty, p, b).context("CGEventCreateMouseEvent")
}

fn move_to(p: CGPoint) -> Result<()> {
    let src = source()?;
    post(&*mouse(&src, CGEventType::MouseMoved, p, CGMouseButton::Left)?);
    Ok(())
}

fn click_with(shared: &Shared, c: &ClickArgs, b: Button, count: u8) -> Result<()> {
    // Plain single left click on an element: AXPress first. It needs no pointer move,
    // works on partly covered elements and is a single IPC call. Cells, rows and some
    // custom controls do not support it, so fall back to a real click.
    if let (Some(el), Button::Left, 1, None) = (&c.at.element, b, count, &c.text) {
        if super::ax::press(el).is_ok() {
            return Ok(());
        }
    }
    let p = resolve(shared, &c.at)?;
    click(p, b, count, parse_modifiers(c.text.as_deref())?)
}

fn click(p: CGPoint, button: Button, count: u8, flags: CGEventFlags) -> Result<()> {
    let src = source()?;
    let (down, up, b) = match button {
        Button::Left => (CGEventType::LeftMouseDown, CGEventType::LeftMouseUp, CGMouseButton::Left),
        Button::Right => (CGEventType::RightMouseDown, CGEventType::RightMouseUp, CGMouseButton::Right),
        Button::Middle => (CGEventType::OtherMouseDown, CGEventType::OtherMouseUp, CGMouseButton::Center),
    };
    post(&*mouse(&src, CGEventType::MouseMoved, p, b)?);
    std::thread::sleep(Duration::from_millis(15));
    for n in 1..=count.max(1) as i64 {
        let d = mouse(&src, down, p, b)?;
        let u = mouse(&src, up, p, b)?;
        // Click state makes the 2nd/3rd click a double/triple click.
        for ev in [&d, &u] {
            CGEvent::set_integer_value_field(Some(ev), CGEventField::MouseEventClickState, n);
            if !flags.is_empty() {
                CGEvent::set_flags(Some(ev), flags);
            }
        }
        post(&d);
        std::thread::sleep(Duration::from_millis(12));
        post(&u);
        std::thread::sleep(Duration::from_millis(30));
    }
    Ok(())
}

fn drag(a: CGPoint, b: CGPoint) -> Result<()> {
    let src = source()?;
    post(&*mouse(&src, CGEventType::LeftMouseDown, a, CGMouseButton::Left)?);
    for i in 1..=12 {
        let t = i as f64 / 12.0;
        let p = CGPoint { x: a.x + (b.x - a.x) * t, y: a.y + (b.y - a.y) * t };
        post(&*mouse(&src, CGEventType::LeftMouseDragged, p, CGMouseButton::Left)?);
        std::thread::sleep(Duration::from_millis(16));
    }
    post(&*mouse(&src, CGEventType::LeftMouseUp, b, CGMouseButton::Left)?);
    Ok(())
}

fn scroll(dx: i32, dy: i32, flags: CGEventFlags) -> Result<()> {
    let src = source()?;
    // Line units; positive dy scrolls content up (wheel away from user), like macOS.
    let ev = CGEvent::new_scroll_wheel_event2(Some(&src), CGScrollEventUnit::Line, 2, dy, dx, 0)
        .context("CGEventCreateScrollWheelEvent2")?;
    if !flags.is_empty() {
        CGEvent::set_flags(Some(&ev), flags);
    }
    post(&ev);
    Ok(())
}

/// Types arbitrary Unicode without depending on the keyboard layout:
/// one key event pair per chunk, carrying the text in CGEventKeyboardSetUnicodeString.
fn type_text(shared: &Shared, text: &str) -> Result<()> {
    let src = source()?;
    let units: Vec<u16> = text.encode_utf16().collect();
    // Apps reliably accept ~20 UTF-16 units per event.
    for chunk in units.chunks(20) {
        if shared.abort.load(Ordering::SeqCst) {
            bail!("aborted while typing");
        }
        for down in [true, false] {
            let ev = CGEvent::new_keyboard_event(Some(&src), 0, down).context("keyboard event")?;
            unsafe { CGEvent::keyboard_set_unicode_string(Some(&ev), chunk.len() as _, chunk.as_ptr()) };
            post(&ev);
        }
        std::thread::sleep(Duration::from_millis(8));
    }
    Ok(())
}

fn modifier(part: &str) -> Option<CGEventFlags> {
    Some(match part {
        // The toolset says "super" for the platform key; on macOS that is Command.
        "cmd" | "command" | "meta" | "super" | "win" => CGEventFlags::MaskCommand,
        "shift" => CGEventFlags::MaskShift,
        "alt" | "option" | "opt" => CGEventFlags::MaskAlternate,
        "ctrl" | "control" => CGEventFlags::MaskControl,
        "fn" => CGEventFlags::MaskSecondaryFn,
        _ => return None,
    })
}

fn parse_modifiers(text: Option<&str>) -> Result<CGEventFlags> {
    let mut flags = CGEventFlags::empty();
    for part in text.unwrap_or("").to_lowercase().split('+').map(str::trim).filter(|p| !p.is_empty()) {
        flags |= modifier(part).ok_or_else(|| anyhow!("unknown modifier {part:?}"))?;
    }
    Ok(flags)
}

/// "Return", "cmd+shift+t", "ctrl+Page_Down". US ANSI virtual key codes.
fn parse_combo(keys: &str) -> Result<(u16, CGEventFlags)> {
    let mut flags = CGEventFlags::empty();
    let mut code: Option<u16> = None;
    for part in keys.split('+').map(str::trim) {
        let lower = part.to_lowercase();
        if let Some(m) = modifier(&lower) {
            flags |= m;
        } else {
            // Toolset key names are xdotool-style (Page_Down, KP_Enter): normalize.
            let k = if lower.len() > 1 { lower.replace('_', "").replace("kp", "") } else { lower };
            code = Some(keycode(&k).ok_or_else(|| anyhow!("unknown key {part:?}"))?);
        }
    }
    Ok((code.ok_or_else(|| anyhow!("no key in {keys:?}"))?, flags))
}

fn key_event(code: u16, flags: CGEventFlags, down: bool) -> Result<()> {
    let src = source()?;
    let ev = CGEvent::new_keyboard_event(Some(&src), code, down).context("keyboard event")?;
    CGEvent::set_flags(Some(&ev), flags);
    post(&ev);
    Ok(())
}

fn key_combo(keys: &str) -> Result<()> {
    let (code, flags) = parse_combo(keys)?;
    key_event(code, flags, true)?;
    std::thread::sleep(Duration::from_millis(10));
    key_event(code, flags, false)?;
    std::thread::sleep(Duration::from_millis(10));
    Ok(())
}

fn keycode(k: &str) -> Option<u16> {
    const LETTERS: [(char, u16); 26] = [
        ('a', 0), ('s', 1), ('d', 2), ('f', 3), ('h', 4), ('g', 5), ('z', 6), ('x', 7), ('c', 8),
        ('v', 9), ('b', 11), ('q', 12), ('w', 13), ('e', 14), ('r', 15), ('y', 16), ('t', 17),
        ('o', 31), ('u', 32), ('i', 34), ('p', 35), ('l', 37), ('j', 38), ('k', 40), ('n', 45),
        ('m', 46),
    ];
    const DIGITS: [u16; 10] = [29, 18, 19, 20, 21, 23, 22, 26, 28, 25];
    let mut chars = k.chars();
    if let (Some(c), None) = (chars.next(), chars.next()) {
        if let Some(&(_, code)) = LETTERS.iter().find(|(l, _)| *l == c) {
            return Some(code);
        }
        if let Some(d) = c.to_digit(10) {
            return Some(DIGITS[d as usize]);
        }
        return match c {
            ',' => Some(43), '.' => Some(47), '/' => Some(44), ';' => Some(41), '\'' => Some(39),
            '[' => Some(33), ']' => Some(30), '-' => Some(27), '=' => Some(24), '`' => Some(50),
            '\\' => Some(42),
            _ => None,
        };
    }
    Some(match k {
        "enter" | "return" => 36, "tab" => 48, "space" => 49, "backspace" | "delete" => 51,
        "esc" | "escape" => 53, "forwarddelete" => 117, "home" => 115, "end" => 119,
        "pageup" => 116, "pagedown" => 121, "left" => 123, "right" => 124, "down" => 125,
        "up" => 126, "f1" => 122, "f2" => 120, "f3" => 99, "f4" => 118, "f5" => 96,
        _ => return None,
    })
}

fn sleep_abortable(shared: &Shared, ms: u64) {
    let end = Instant::now() + Duration::from_millis(ms);
    while Instant::now() < end && !shared.abort.load(Ordering::SeqCst) {
        std::thread::sleep(Duration::from_millis(20));
    }
}

// ---------------------------------------------------------------- takeover guard

/// Listen-only tap: it can never block or delay the user's input. (An active
/// `.defaultTap` can freeze all input if Accessibility is revoked while it runs:
/// Apple Developer Forums thread 844416.)
pub fn start_guard(shared: Arc<Shared>) {
    std::thread::Builder::new()
        .name("guard".into())
        .spawn(move || {
            if !CGPreflightListenEventAccess() {
                shared.event("guard_unavailable", json!({ "reason": "input_monitoring_not_granted" }));
                return;
            }
            let mask: u64 = [
                CGEventType::MouseMoved, CGEventType::LeftMouseDown, CGEventType::RightMouseDown,
                CGEventType::LeftMouseDragged, CGEventType::ScrollWheel, CGEventType::KeyDown,
                CGEventType::OtherMouseDown,
            ]
            .iter()
            .fold(0, |m, t| m | (1u64 << t.0));
            // Leak one Arc into the tap's user_info; the tap lives as long as the process.
            let info = Arc::into_raw(shared.clone()) as *mut c_void;
            let tap = unsafe {
                CGEvent::tap_create(
                    CGEventTapLocation::HIDEventTap,
                    CGEventTapPlacement::HeadInsertEventTap,
                    CGEventTapOptions::ListenOnly,
                    mask,
                    Some(on_event),
                    info,
                )
            };
            let Some(tap) = tap else {
                shared.event("guard_unavailable", json!({ "reason": "tap_create_failed" }));
                return;
            };
            run_tap(&tap);
        })
        .expect("spawn guard thread");
}

fn run_tap(tap: &CFMachPort) {
    let src = CFMachPort::new_run_loop_source(None, Some(tap), 0).expect("run loop source");
    let rl = CFRunLoop::current().expect("current run loop");
    rl.add_source(Some(&src), unsafe { kCFRunLoopCommonModes });
    CGEvent::tap_enable(tap, true);
    CFRunLoop::run();
}

unsafe extern "C-unwind" fn on_event(
    _proxy: CGEventTapProxy,
    ty: CGEventType,
    event: NonNull<CGEvent>,
    info: *mut c_void,
) -> *mut CGEvent {
    let shared = unsafe { &*(info as *const Shared) };
    let ev = unsafe { event.as_ref() };
    if ty == CGEventType::TapDisabledByTimeout || ty == CGEventType::TapDisabledByUserInput {
        // macOS disables slow taps; a listen-only tap is never slow, but re-enable anyway.
        shared.event("guard_reenabled", json!({}));
        return event.as_ptr();
    }
    let ours = CGEvent::integer_value_field(Some(ev), CGEventField::EventSourceUserData) == AD_MAGIC;
    if !ours
        && shared.guard_armed.load(Ordering::SeqCst)
        && shared.act_running.load(Ordering::SeqCst)
        && !shared.abort.swap(true, Ordering::SeqCst)
    {
        let p = CGEvent::location(Some(ev));
        shared.event("user_takeover", json!({ "event_type": ty.0, "x": p.x, "y": p.y }));
    }
    event.as_ptr()
}

// ---------------------------------------------------------------- utils

fn base64(bytes: &[u8]) -> String {
    const T: &[u8; 64] = b"ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/";
    let mut s = String::with_capacity(bytes.len().div_ceil(3) * 4);
    for c in bytes.chunks(3) {
        let n = (c[0] as u32) << 16 | (*c.get(1).unwrap_or(&0) as u32) << 8 | *c.get(2).unwrap_or(&0) as u32;
        for i in 0..4 {
            if i <= c.len() {
                s.push(T[(n >> (18 - 6 * i) & 63) as usize] as char);
            } else {
                s.push('=');
            }
        }
    }
    s
}
