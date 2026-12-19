//! Tact.exe: the Windows counterpart of Tact.app (antdrive-helper-swift/Sources/TactApp).
//!
//! A window with WebView2 showing the same Tact page (app/index.html, copied next to the exe as
//! page/). The page finds `window.claude.use("desktop")` served by this program (shim.js) instead
//! of by the Claude app. Models are reached with the person's own key through the helper.
//!
//! The page was written for the Mac. What it starts by Mac path is mapped here, and nothing else
//! may be started:
//!   ~/.antdrive/bin/antdrive-helper   -> helper\antdrive-helper.exe next to Tact.exe
//!   /usr/bin/open [-a App] [path]     -> the matching Windows app / the page or folder (Tact's own only)
//!   /usr/bin/afplay                   -> nothing (exit 0)
//!   /usr/bin/say                      -> Windows' own voice (SAPI)
//! File access from the page stays inside the home folder.
//!
//! The floating button is drawn here, not by the helper (pill.rs, pill.html): the page's button
//! commands to the helper are answered here, and the button's events join the helper's output.

#![cfg_attr(windows, windows_subsystem = "windows")]

use base64::Engine;
use global_hotkey::{hotkey::HotKey, GlobalHotKeyEvent, GlobalHotKeyManager};
use serde_json::{json, Value};
use std::collections::HashMap;
use std::io::{Read, Write};
use std::path::{Path, PathBuf};
use std::process::{Child, ChildStdin, Command, Stdio};
use std::sync::{Arc, Mutex};
use tao::dpi::{LogicalPosition, LogicalSize, PhysicalPosition};
use tao::event::{Event, WindowEvent};
use tao::event_loop::{ControlFlow, EventLoopBuilder, EventLoopProxy};
use tao::window::WindowBuilder;
use wry::http::{header::CONTENT_TYPE, Response};
use wry::WebViewBuilder;

const SHIM: &str = include_str!("shim.js");
mod overlay;
mod pill;
mod tray;
use pill::{Act, Pill};

#[cfg_attr(not(windows), allow(dead_code))] // TrayClick comes from the Windows notification area only
enum UserEvent { Notify(String), Popup(Value), Eval(String), Hotkey(u32), PillJs(String), PillIpc(String), PillTick, PillSettle(u64), Menu(String), Tray(Value), TrayClick, Quit, Overlay(String, Value), OverlayIpc((i32, i32, u32, u32), String) }

struct Proc { child: Child, stdin: Option<ChildStdin> }

fn home() -> String {
    std::env::var("TACT_HOME").ok().or_else(|| std::env::var("USERPROFILE").ok()).unwrap_or_else(|| ".".into()).replace('\\', "/").trim_end_matches('/').to_string()
}
fn exe_dir() -> PathBuf { std::env::current_exe().ok().and_then(|p| p.parent().map(Path::to_path_buf)).unwrap_or_else(|| ".".into()) }

/// A page path to a real one, inside the home folder only ("~", "~/x" and relative paths are the home's).
fn checked_path(p: &str) -> Result<PathBuf, String> {
    let h = home();
    let p = p.replace('\\', "/");
    let full = if p == "~" { h.clone() } else if let Some(r) = p.strip_prefix("~/") { format!("{h}/{r}") }
               else if p.starts_with('/') || p.get(1..2) == Some(":") { p.clone() } else { format!("{h}/{p}") };
    let mut out = PathBuf::new();
    for c in Path::new(&full).components() {
        match c { std::path::Component::ParentDir => { out.pop(); } std::path::Component::CurDir => {} c => out.push(c) }
    }
    let lower = |x: &Path| x.to_string_lossy().replace('\\', "/").to_lowercase();
    if !lower(&out).starts_with(&(h.to_lowercase() + "/")) && lower(&out) != h.to_lowercase() {
        return Err(format!("EACCES: Tact's window only reads and writes inside {h}"));
    }
    Ok(out)
}

/// The helper's own pictures of the screen (helper/src/win/capture.rs: <temp>\antdrive-frames), which
/// the page reads to send a look to the model. They are outside the home folder when the temp folder is
/// (a TACT_HOME, a moved TEMP, or a short 8.3 name like C:\Users\RUNNER~1 on GitHub's runner): read-only.
fn frame_file(p: &str) -> Option<PathBuf> {
    let dir = std::fs::canonicalize(std::env::temp_dir().join("antdrive-frames")).ok()?;
    let f = std::fs::canonicalize(p).ok()?;
    (f.starts_with(&dir) && f.is_file()).then_some(f)
}

fn js_reply(r: u64, ok: bool, v: &Value) -> String { format!("window.__tact&&window.__tact.reply({r},{ok},{v})") }
fn js_emit(id: &str, kind: &str, a: &Value) -> String { format!("window.__tact&&window.__tact.emit({},{},{a})", json!(id), json!(kind)) }

#[cfg(windows)]
fn shell_open(file: &str, params: Option<&str>) -> bool {
    use windows::core::HSTRING;
    use windows::Win32::UI::Shell::ShellExecuteW;
    use windows::Win32::UI::WindowsAndMessaging::SW_SHOWNORMAL;
    let f = HSTRING::from(file);
    let p = params.map(HSTRING::from);
    let r = unsafe { ShellExecuteW(None, &HSTRING::from("open"), &f, p.as_ref().unwrap_or(&HSTRING::new()), &HSTRING::new(), SW_SHOWNORMAL) };
    r.0 as isize > 32
}
#[cfg(not(windows))]
fn shell_open(file: &str, params: Option<&str>) -> bool { eprintln!("[tact] would open {file} {params:?}"); true }

/// Speaks with the default Windows voice (SAPI) until done or told to stop. True when it finished.
#[cfg(windows)]
fn say(text: &str, stop: &std::sync::atomic::AtomicBool) -> bool {
    use windows::core::{HSTRING, PCWSTR};
    use windows::Win32::Media::Speech::*;
    use windows::Win32::System::Com::*;
    unsafe {
        let _ = CoInitializeEx(None, COINIT_MULTITHREADED);
        let Ok(v) = CoCreateInstance::<_, ISpVoice>(&SpVoice, None, CLSCTX_ALL) else { return true };
        let h = HSTRING::from(text);
        if v.Speak(PCWSTR(h.as_ptr()), (SPF_ASYNC.0 | SPF_IS_NOT_XML.0) as u32, None).is_err() { return true; }
        loop {
            if stop.load(std::sync::atomic::Ordering::SeqCst) { let _ = v.Speak(PCWSTR::null(), SPF_PURGEBEFORESPEAK.0 as u32, None); return false; }
            let _ = v.WaitUntilDone(100);
            let mut st = SPVOICESTATUS::default();
            if v.GetStatus(&mut st, std::ptr::null_mut()).is_err() || st.dwRunningState == SPRS_DONE.0 as u32 { return true; }
        }
    }
}
#[cfg(not(windows))]
fn say(text: &str, _stop: &std::sync::atomic::AtomicBool) -> bool { eprintln!("[tact] say {text}"); true }

/// The page's Mac apps, as on the helper side (helper/src/win_rules.rs).
fn app_for(name: &str) -> Option<&'static str> {
    Some(match name.trim_end_matches(".app").to_lowercase().as_str() {
        "safari" | "google chrome" | "chrome" | "microsoft edge" => "msedge",
        "finder" => "explorer",
        "textedit" => "notepad",
        _ => return None,
    })
}

struct Shell {
    procs: Mutex<HashMap<String, Arc<Mutex<Proc>>>>,
    proxy: EventLoopProxy<UserEvent>,
    hotkeys: Mutex<Option<GlobalHotKeyManager>>,
    hotkey_cbs: Mutex<HashMap<u32, (String, u64)>>,
    options: Mutex<Value>,
    sayers: Mutex<HashMap<String, Arc<std::sync::atomic::AtomicBool>>>,
    pill: Arc<Pill>,
    /// The helper the page talks to, and what it wrote to it that isn't a whole line yet.
    helper_id: Mutex<Option<String>>,
    wbuf: Mutex<String>,
}

impl Shell {
    fn eval(&self, s: String) { let _ = self.proxy.send_event(UserEvent::Eval(s)); }
    /// A line for the page as if the helper had written it (the button's answers and events).
    fn to_page(&self, v: &Value) {
        plog("event", v);
        if let Some(id) = self.helper_id.lock().unwrap().clone() { self.eval(js_emit(&id, "stdout", &json!(format!("{v}\n")))); }
    }
    fn pill_js(&self, s: String) { if let Some(s) = self.pill.script(s) { let _ = self.proxy.send_event(UserEvent::PillJs(s)); } }

    /// The page's lines to the helper: the button's commands are answered here, the rest go on.
    fn write_helper(&self, data: &str) -> String {
        let mut buf = self.wbuf.lock().unwrap();
        buf.push_str(data);
        let Some(end) = buf.rfind('\n') else { return String::new() };
        let whole: String = buf.drain(..=end).collect();
        let mut on = String::new();
        for line in whole.split_inclusive('\n') {
            let m: Value = serde_json::from_str(line.trim()).unwrap_or(Value::Null);
            let (id, cmd, args) = (m["id"].clone(), m["cmd"].as_str().unwrap_or(""), &m["args"]);
            match cmd {
                "pill" => {
                    plog("pill", args);
                    self.pill_js(format!("P.update({})", if args.is_object() { args.clone() } else { json!({}) }));
                    self.to_page(&json!({ "id": id, "ok": true, "result": { "state": args["state"].clone() } }));
                }
                // Marks on the screen (overlay.rs), answered as the Mac helper answers them.
                "highlight" | "draw" | "draw_clear" => {
                    let ms = |d: f64, lo: f64, hi: f64| args["ms"].as_f64().unwrap_or(d).clamp(lo, hi);
                    let result = match cmd {
                        "highlight" if args["frame"].as_array().map(Vec::len) != Some(4) => None,
                        "highlight" => Some(json!({ "shown": true, "ms": ms(700.0, 100.0, 10_000.0) })),
                        "draw" => Some(json!({ "drawn": args["items"].as_array().map(Vec::len).unwrap_or(0), "ms": ms(6000.0, 0.0, 120_000.0) })),
                        _ => Some(json!({})),
                    };
                    match result {
                        Some(r) => { plog("mark", &json!({ "cmd": cmd, "args": args })); let _ = self.proxy.send_event(UserEvent::Overlay(cmd.to_string(), args.clone())); self.to_page(&json!({ "id": id, "ok": true, "result": r })); }
                        None => self.to_page(&json!({ "id": id, "ok": false, "error": { "code": "bad_request", "message": "highlight needs frame [x,y,w,h]" } })),
                    }
                }
                "pill_level" => {
                    self.pill_js(format!("P.level({})", args["level"].as_f64().unwrap_or(0.0).clamp(0.0, 1.0)));
                    self.to_page(&json!({ "id": id, "ok": true, "result": {} }));
                }
                _ => {
                    if cmd == "settings" {
                        if let Some(js) = self.pill.settings(args, id.as_u64()) { self.pill_js(js); }
                        let _ = self.proxy.send_event(UserEvent::Overlay("settings".into(), args.clone()));
                    }
                    on.push_str(line);
                }
            }
        }
        on
    }

    /// Starts a process the page asked for, after mapping it (see the top of this file).
    fn spawn(&self, a: &Value) -> Result<Value, String> {
        let id = a["id"].as_str().ok_or("EINVAL: id")?.to_string();
        let cmd = a["command"].as_str().unwrap_or("").replace('\\', "/");
        let args: Vec<String> = a["args"].as_array().map(|v| v.iter().filter_map(|x| x.as_str().map(String::from)).collect()).unwrap_or_default();
        let finished = |code: i32| { self.eval(js_emit(&id, "exit", &json!(code))); Ok(json!({ "pid": null })) };
        if cmd.ends_with("/.antdrive/bin/antdrive-helper") || cmd.ends_with("/antdrive-helper") || cmd.ends_with("/antdrive-helper.exe") {
            let helper = exe_dir().join("helper").join(if cfg!(windows) { "antdrive-helper.exe" } else { "antdrive-helper" });
            let mut c = Command::new(&helper);
            c.stdin(Stdio::piped()).stdout(Stdio::piped()).stderr(Stdio::piped());
            if let Some(env) = a["env"].as_object() { for (k, v) in env { if let Some(v) = v.as_str() { c.env(k, v); } } }
            c.env("TACT_DRAWS_PILL", "1"); // this shell draws the floating button (pill.rs): the helper says 1.7
            #[cfg(windows)] { use std::os::windows::process::CommandExt; c.creation_flags(0x0800_0000); } // CREATE_NO_WINDOW
            let mut child = c.spawn().map_err(|e| format!("ENOENT: the helper didn't start ({}): {e}", helper.display()))?;
            // Let the helper bring the person's window forward before it types (Windows only lets
            // the app in front hand that over).
            #[cfg(windows)] unsafe { let _ = windows::Win32::UI::WindowsAndMessaging::AllowSetForegroundWindow(child.id()); }
            let pid = child.id();
            let (out, err) = (child.stdout.take(), child.stderr.take());
            let stdin = child.stdin.take();
            let proc = Arc::new(Mutex::new(Proc { child, stdin }));
            self.procs.lock().unwrap().insert(id.clone(), proc.clone());
            *self.helper_id.lock().unwrap() = Some(id.clone());
            self.wbuf.lock().unwrap().clear();
            for (stream, kind) in [(out.map(|s| Box::new(s) as Box<dyn Read + Send>), "stdout"), (err.map(|s| Box::new(s) as Box<dyn Read + Send>), "stderr")] {
                let Some(mut s) = stream else { continue };
                let (proxy, id) = (self.proxy.clone(), id.clone());
                let proc = proc.clone();
                let pill = (kind == "stdout").then(|| self.pill.clone());
                std::thread::spawn(move || {
                    // Whole lines only: a read can end in the middle of a character (a "…" or an accented
                    // label), and a broken character would break that JSON line for good.
                    let mut buf = vec![0u8; 64 * 1024];
                    let mut pending: Vec<u8> = Vec::new();
                    loop {
                        match s.read(&mut buf) {
                            Ok(0) | Err(_) => break,
                            Ok(n) => {
                                pending.extend_from_slice(&buf[..n]);
                                if let Some(end) = pending.iter().rposition(|&b| b == b'\n') {
                                    let rest = pending.split_off(end + 1);
                                    let mut text = String::from_utf8_lossy(&pending).to_string();
                                    pending = rest;
                                    // The microphone level also drives the button's voice ring, and a
                                    // settings answer gets the button's sizes (as the Mac helper's does).
                                    if let Some(pill) = &pill {
                                        if text.contains("\"stt_level\"") || text.contains("\"id\"") || text.contains("\"fx\"") {
                                            let mut out = String::with_capacity(text.len());
                                            for line in text.split_inclusive('\n') {
                                                let r = pill.helper_line(line);
                                                out.push_str(r.replace.as_deref().unwrap_or(line));
                                                if let Some(js) = r.pill_js.and_then(|j| pill.script(j)) { let _ = proxy.send_event(UserEvent::PillJs(js)); }
                                                if let Some(fx) = r.fx { plog("fx", &fx); let _ = proxy.send_event(UserEvent::Overlay("fx".into(), fx)); }
                                            }
                                            if out.is_empty() { continue; }
                                            text = out;
                                        }
                                    }
                                    let _ = proxy.send_event(UserEvent::Eval(js_emit(&id, kind, &json!(text))));
                                }
                            }
                        }
                    }
                    if !pending.is_empty() { let _ = proxy.send_event(UserEvent::Eval(js_emit(&id, kind, &json!(String::from_utf8_lossy(&pending))))); }
                    if kind == "stdout" {
                        let code = proc.lock().unwrap().child.wait().ok().and_then(|s| s.code()).unwrap_or(1);
                        let _ = proxy.send_event(UserEvent::Eval(js_emit(&id, "exit", &json!(code))));
                    }
                });
            }
            return Ok(json!({ "pid": pid }));
        }
        match cmd.as_str() {
            "/usr/bin/open" => {
                let (app, rest): (Option<&str>, Vec<&String>) = if args.first().map(String::as_str) == Some("-a") {
                    (args.get(1).and_then(|n| app_for(n)), args.iter().skip(2).collect())
                } else { (None, args.iter().collect()) };
                // Only Tact's own pages and folders (its self-test), never anything else.
                let target = match rest.first() {
                    Some(p) => { let p = checked_path(p)?; if !p.to_string_lossy().replace('\\', "/").contains("/.antdrive/") && !p.to_string_lossy().contains("Tact Self-Test") { return Err("EACCES: Tact only opens its own pages and folders".into()); } Some(p.to_string_lossy().to_string()) }
                    None => None,
                };
                let ok = match (app, target) {
                    (Some(a), Some(t)) => shell_open(a, Some(&format!("\"{t}\""))),
                    (Some(a), None) => shell_open(a, None),
                    (None, Some(t)) => shell_open(&t, None),
                    (None, None) => false,
                };
                finished(if ok { 0 } else { 1 })
            }
            "/usr/bin/afplay" => finished(0),
            // The page's own voice when the helper doesn't speak for it: Windows' voice, here.
            "/usr/bin/say" => {
                let stop = Arc::new(std::sync::atomic::AtomicBool::new(false));
                self.sayers.lock().unwrap().insert(id.clone(), stop.clone());
                let (proxy, id2) = (self.proxy.clone(), id.clone());
                let text = args.join(" ");
                std::thread::spawn(move || {
                    let done = say(&text, &stop);
                    let _ = proxy.send_event(UserEvent::Eval(js_emit(&id2, "exit", &json!(if done { 0 } else { 143 }))));
                });
                Ok(json!({ "pid": null }))
            }
            _ => Err(format!("EACCES: Tact for Windows doesn't start {cmd}")),
        }
    }

    fn handle(&self, op: &str, a: &Value, win: &tao::window::Window) -> Result<Value, String> {
        let b64 = base64::engine::general_purpose::STANDARD;
        Ok(match op {
            "os.homedir" => json!(home()),
            "test.task" => std::env::var("TACT_TASK").map(|t| json!(t)).unwrap_or(Value::Null),
            "fs.readFile" => {
                let raw = a["path"].as_str().unwrap_or("");
                let p = checked_path(raw).or_else(|e| frame_file(raw).ok_or(e))?;
                let d = std::fs::read(&p).map_err(|e| format!("ENOENT: {}: {e}", p.display()))?;
                if a["enc"].as_str() == Some("base64") { json!(b64.encode(d)) } else { json!(String::from_utf8_lossy(&d)) }
            }
            "fs.writeFile" => {
                let p = checked_path(a["path"].as_str().unwrap_or(""))?;
                let data = a["data"].as_str().unwrap_or("");
                let bytes = if a["enc"].as_str() == Some("base64") { b64.decode(data).map_err(|_| "EINVAL: bad base64")? } else { data.as_bytes().to_vec() };
                let mut f = std::fs::OpenOptions::new().create(true).write(true).append(a["append"].as_bool() == Some(true))
                    .truncate(a["append"].as_bool() != Some(true)).open(&p).map_err(|e| format!("EIO: {}: {e}", p.display()))?;
                f.write_all(&bytes).map_err(|e| format!("EIO: {e}"))?;
                Value::Null
            }
            "fs.mkdir" => { let p = checked_path(a["path"].as_str().unwrap_or(""))?; if a["recursive"].as_bool() == Some(true) { std::fs::create_dir_all(&p) } else { std::fs::create_dir(&p) }.or_else(|e| if e.kind() == std::io::ErrorKind::AlreadyExists && a["recursive"].as_bool() == Some(true) { Ok(()) } else { Err(e) }).map_err(|e| format!("EIO: {e}"))?; Value::Null }
            "fs.readdir" => {
                let p = checked_path(a["path"].as_str().unwrap_or(""))?;
                let mut names: Vec<String> = std::fs::read_dir(&p).map_err(|e| format!("ENOENT: {e}"))?.filter_map(|e| e.ok().map(|e| e.file_name().to_string_lossy().to_string())).collect();
                names.sort(); json!(names)
            }
            "fs.exists" => json!(checked_path(a["path"].as_str().unwrap_or("")).map(|p| p.exists()).unwrap_or(false)),
            "proc.spawn" => self.spawn(a)?,
            "proc.write" => {
                let pid = a["id"].as_str().unwrap_or("");
                let p = self.procs.lock().unwrap().get(pid).cloned().ok_or("ESRCH: no such process")?;
                let data = a["data"].as_str().unwrap_or("");
                let data = if self.helper_id.lock().unwrap().as_deref() == Some(pid) { self.write_helper(data) } else { data.to_string() };
                let mut g = p.lock().unwrap();
                if !data.is_empty() { g.stdin.as_mut().ok_or("EPIPE")?.write_all(data.as_bytes()).map_err(|e| format!("EPIPE: {e}"))?; }
                Value::Null
            }
            "proc.end" => { if let Some(p) = self.procs.lock().unwrap().get(a["id"].as_str().unwrap_or("")) { p.lock().unwrap().stdin = None; } Value::Null }
            "proc.kill" => {
                if let Some(f) = self.sayers.lock().unwrap().remove(a["id"].as_str().unwrap_or("")) { f.store(true, std::sync::atomic::Ordering::SeqCst); }
                if let Some(p) = self.procs.lock().unwrap().remove(a["id"].as_str().unwrap_or("")) { let _ = p.lock().unwrap().child.kill(); } Value::Null
            }
            "window.show" => { win.set_visible(true); win.set_focus(); Value::Null }
            "window.hide" => { win.set_visible(false); Value::Null }
            "window.getBounds" => bounds(win),
            "window.setBounds" | "window.place" => {
                let k = win.scale_factor();
                let cur = bounds(win);
                let w = a["width"].as_f64().unwrap_or(cur["width"].as_f64().unwrap_or(420.0));
                let h = a["height"].as_f64().unwrap_or(cur["height"].as_f64().unwrap_or(640.0));
                win.set_inner_size(LogicalSize::new(w, h));
                if let Some(anchor) = a["anchor"].as_str() {
                    if let Some(m) = win.current_monitor() {
                        let (mp, ms) = (m.position().to_logical::<f64>(k), m.size().to_logical::<f64>(k));
                        let margin = a["margin"].as_f64().unwrap_or(16.0);
                        let x = if anchor.contains("left") { mp.x + margin } else if anchor.contains("right") { mp.x + ms.width - w - margin } else { mp.x + (ms.width - w) / 2.0 };
                        let y = if anchor.contains("top") { mp.y + margin } else if anchor.contains("bottom") { mp.y + ms.height - h - margin - 48.0 } else { mp.y + (ms.height - h) / 2.0 };
                        win.set_outer_position(LogicalPosition::new(x, y));
                    }
                } else if let (Some(x), Some(y)) = (a["x"].as_f64(), a["y"].as_f64()) {
                    win.set_outer_position(LogicalPosition::new(x, y));
                }
                json!({ "width": w, "height": h })
            }
            "window.setOptions" => { if let Some(t) = a["alwaysOnTop"].as_bool() { win.set_always_on_top(t); } *self.options.lock().unwrap() = a.clone(); Value::Null }
            "window.getOptions" => self.options.lock().unwrap().clone(),
            "window.setIgnoreMouseEvents" => { let _ = win.set_ignore_cursor_events(a["ignore"].as_bool() == Some(true)); Value::Null }
            "window.setVisibleOnAllWorkspaces" => Value::Null,
            "dock.setIcon" => json!({ "written": false }),
            "notification.show" => { let _ = self.proxy.send_event(UserEvent::Notify(a["body"].as_str().unwrap_or("").chars().take(300).collect())); Value::Null }
            "menu.popup" => { let _ = self.proxy.send_event(UserEvent::Popup(a["items"].clone())); Value::Null }
            // The Mac's menu-bar item is an icon in the notification area here (made in the event loop).
            "tray.set" => { let _ = self.proxy.send_event(UserEvent::Tray(a.clone())); json!(cfg!(windows) && std::env::var("TACT_HIDDEN").is_err()) }
            "tray.remove" => { let _ = self.proxy.send_event(UserEvent::Tray(Value::Null)); Value::Null }
            "shortcut.register" => {
                let acc = a["accelerator"].as_str().ok_or("EINVAL: an accelerator is needed")?;
                let cb = a["cb"].as_u64().ok_or("EINVAL")?;
                // Electron-style names: CommandOrControl -> Ctrl on Windows.
                let norm = acc.replace("CommandOrControl", "Control").replace("CmdOrCtrl", "Control").replace("Command", "Control").replace("Cmd", "Control").replace("Option", "Alt");
                let hk: HotKey = norm.parse().map_err(|e| format!("EINVAL: {acc}: {e}"))?;
                let g = self.hotkeys.lock().unwrap();
                let m = g.as_ref().ok_or("EUNAVAILABLE: shortcuts")?;
                m.register(hk).map_err(|e| format!("EBUSY: {acc}: {e}"))?;
                self.hotkey_cbs.lock().unwrap().insert(hk.id(), (acc.to_string(), cb));
                json!(true)
            }
            "shortcut.unregister" => {
                let want = a["accelerator"].as_str();
                let mut cbs = self.hotkey_cbs.lock().unwrap();
                let ids: Vec<u32> = cbs.iter().filter(|(_, (acc, _))| want.is_none_or(|w| w == acc)).map(|(id, _)| *id).collect();
                for id in ids { cbs.remove(&id); }
                Value::Null
            }
            _ => return Err(format!("ENOTSUP: {op}")),
        })
    }
}

/// The page's menu template, flattened in order: each entry's place is its id ("tray:<n>").
fn flat_items(items: &[Value]) -> Vec<Value> {
    let mut out = vec![];
    for it in items { out.push(it.clone()); if let Some(sub) = it["submenu"].as_array() { out.extend(flat_items(sub)); } }
    out
}

/// Tests: TACT_PILL_LOG names a file that gets each button command and button event, one JSON line each.
fn plog(kind: &str, v: &Value) {
    if let Ok(p) = std::env::var("TACT_PILL_LOG") {
        if let Ok(mut f) = std::fs::OpenOptions::new().create(true).append(true).open(p) { let _ = writeln!(f, "{}", json!({ "kind": kind, "v": v })); }
    }
}

/// What the button asked for: lines to the page, scripts for the button, its menu, a later shrink.
fn run_acts(shell: &Arc<Shell>, win: &tao::window::Window, view: &wry::WebView, acts: Vec<Act>) {
    for a in acts {
        match a {
            Act::Page(v) => shell.to_page(&v),
            Act::Js(s) => { let _ = view.evaluate_script(&s); }
            Act::Settle(g) => {
                let proxy = shell.proxy.clone();
                std::thread::spawn(move || { std::thread::sleep(std::time::Duration::from_millis(240)); let _ = proxy.send_event(UserEvent::PillSettle(g)); });
            }
            Act::Menu(m) => show_menu(win, &m, &shell.proxy),
        }
    }
}

/// The right-click menu (Pill.swift's), a native one. Picks come back as UserEvent::Menu.
#[cfg(windows)]
fn show_menu(win: &tao::window::Window, m: &Value, _proxy: &EventLoopProxy<UserEvent>) {
    use muda::{CheckMenuItem, ContextMenu, Menu, MenuItem, PredefinedMenuItem, Submenu};
    use tao::platform::windows::WindowExtWindows;
    let menu = Menu::new();
    let mut models: Option<Submenu> = None;
    for (title, item, checked) in pill::menu_items(m) {
        if item.is_empty() { let _ = menu.append(&PredefinedMenuItem::separator()); continue; }
        if item == "model" { models = Some(Submenu::new("Model", true)); continue; }
        if let Some(id) = item.strip_prefix("model:") {
            if let Some(sub) = &models { let _ = sub.append(&CheckMenuItem::with_id(format!("model:{id}"), title.trim(), true, checked == Some(true), None)); }
            continue;
        }
        if let Some(sub) = models.take() { let _ = menu.append(&sub); }
        let _ = match checked {
            Some(c) => menu.append(&CheckMenuItem::with_id(item.as_str(), &title, true, c, None)),
            None => menu.append(&MenuItem::with_id(item.as_str(), &title, true, None)),
        };
    }
    unsafe { menu.show_context_menu_for_hwnd(win.hwnd(), None); }
}
/// Elsewhere (the Mac test build) the menu is only logged; TACT_TEST_MENU_PICK picks an item, so a
/// test can follow a pick through to the page.
#[cfg(not(windows))]
fn show_menu(_win: &tao::window::Window, m: &Value, proxy: &EventLoopProxy<UserEvent>) {
    eprintln!("[tact] button menu {:?}", pill::menu_items(m).iter().map(|x| x.1.clone()).collect::<Vec<_>>());
    if let Ok(item) = std::env::var("TACT_TEST_MENU_PICK") { let _ = proxy.send_event(UserEvent::Menu(item)); }
}

fn bounds(win: &tao::window::Window) -> Value {
    let k = win.scale_factor();
    let p = win.outer_position().unwrap_or(PhysicalPosition::new(0, 0)).to_logical::<f64>(k);
    let s = win.inner_size().to_logical::<f64>(k);
    json!({ "x": p.x, "y": p.y, "width": s.width, "height": s.height })
}

fn mime(path: &str) -> &'static str {
    match path.rsplit('.').next().unwrap_or("") {
        "html" => "text/html", "js" => "text/javascript", "css" => "text/css", "png" => "image/png", "gif" => "image/gif",
        "jpg" | "jpeg" => "image/jpeg", "svg" => "image/svg+xml", "json" => "application/json", "webp" => "image/webp", _ => "application/octet-stream",
    }
}

fn main() {
    let event_loop = EventLoopBuilder::<UserEvent>::with_user_event().build();
    let window = WindowBuilder::new().with_title("Tact").with_visible(std::env::var("TACT_HIDDEN").is_err()).with_inner_size(LogicalSize::new(420.0, 640.0)).build(&event_loop).expect("window");
    let shell = Arc::new(Shell {
        procs: Mutex::new(HashMap::new()), proxy: event_loop.create_proxy(), hotkeys: Mutex::new(GlobalHotKeyManager::new().ok()),
        hotkey_cbs: Mutex::new(HashMap::new()), options: Mutex::new(json!({})), sayers: Mutex::new(HashMap::new()),
        pill: Arc::new(Pill::new(pill::system_reduce_motion())), helper_id: Mutex::new(None), wbuf: Mutex::new(String::new()),
    });
    let page_dir = exe_dir().join("page");
    let window = Arc::new(window);

    let (sh, win) = (shell.clone(), window.clone());
    let webview = WebViewBuilder::new()
        .with_initialization_script(SHIM)
        // The page and its pictures, from next to the exe. Nothing outside that folder is served.
        .with_custom_protocol("tact".into(), move |_id, req| {
            let path = req.uri().path().trim_start_matches('/');
            let path = if path.is_empty() { "index.html" } else { path };
            let ok = !path.split('/').any(|s| s == ".." || s.contains('\\') || s.contains(':'));
            match std::fs::read(page_dir.join(path)).ok().filter(|_| ok) {
                Some(d) => Response::builder().header(CONTENT_TYPE, mime(path)).body(d.into()).unwrap(),
                None => Response::builder().status(404).body(Vec::new().into()).unwrap(),
            }
        })
        .with_ipc_handler({
            let (sh, win) = (sh.clone(), win.clone());
            move |req| {
                let Ok(m) = serde_json::from_str::<Value>(req.body()) else { return };
                let r = m["r"].as_u64().unwrap_or(0);
                let (ok, v) = match sh.handle(m["op"].as_str().unwrap_or(""), &m["a"], &win) { Ok(v) => (true, v), Err(e) => (false, json!(e)) };
                sh.eval(js_reply(r, ok, &v));
            }
        })
        .with_url(if cfg!(windows) { "http://tact.localhost/index.html" } else { "tact://localhost/index.html" })
        .build(&*window)
        .expect("WebView2 is needed: it comes with Windows 11, and with Edge on Windows 10");

    // The floating button: its own frameless, transparent, always-on-top window, shown at the
    // page's first button command. Clicks pass through everywhere but its glass (see Pill::tick).
    #[allow(unused_mut)]
    let mut pb = WindowBuilder::new().with_title("Tact button").with_decorations(false).with_transparent(true).with_always_on_top(true)
        .with_resizable(false).with_visible(false).with_focused(false).with_focusable(false).with_inner_size(LogicalSize::new(64.0, 64.0));
    #[cfg(windows)] { use tao::platform::windows::WindowBuilderExtWindows; pb = pb.with_skip_taskbar(true).with_undecorated_shadow(false); }
    let pill_win = Arc::new(pb.build(&event_loop).expect("button window"));
    pill::style_window(&pill_win);
    let first = shell.pill.init(&pill_win);
    shell.pill_js(first);
    let pill_view = WebViewBuilder::new()
        .with_transparent(true)
        .with_html(pill::HTML)
        .with_ipc_handler({
            let proxy = event_loop.create_proxy();
            move |req| { let _ = proxy.send_event(UserEvent::PillIpc(req.body().clone())); }
        })
        .build(&*pill_win)
        .expect("button view");
    {
        // About 30 times a second while the button shows: hover, click-through, the snap glide.
        let (proxy, pill) = (event_loop.create_proxy(), shell.pill.clone());
        std::thread::spawn(move || loop {
            std::thread::sleep(std::time::Duration::from_millis(33));
            if pill.visible.load(std::sync::atomic::Ordering::Relaxed) && proxy.send_event(UserEvent::PillTick).is_err() { break; }
        });
    }
    // Tests: TACT_TEST_PILL_EVENTS is [[ms, message from the button], ...], sent as if the button had
    // sent them (a click, a right-click menu), so a hidden run can follow them to the page.
    if let Ok(list) = std::env::var("TACT_TEST_PILL_EVENTS") {
        let proxy = event_loop.create_proxy();
        let list: Vec<(u64, Value)> = serde_json::from_str(&list).unwrap_or_default();
        std::thread::spawn(move || { for (ms, m) in list { std::thread::sleep(std::time::Duration::from_millis(ms)); let _ = proxy.send_event(UserEvent::PillIpc(m.to_string())); } });
    }
    // Tests (the Mac build only): TACT_TEST_EVAL is [[ms, script], ...] run in the page, for desktop
    // calls a normal run makes only in moments a test can't bring about (a notification while waiting).
    #[cfg(not(windows))]
    if let Ok(list) = std::env::var("TACT_TEST_EVAL") {
        let proxy = event_loop.create_proxy();
        let list: Vec<(u64, String)> = serde_json::from_str(&list).unwrap_or_default();
        std::thread::spawn(move || { for (ms, js) in list { std::thread::sleep(std::time::Duration::from_millis(ms)); let _ = proxy.send_event(UserEvent::Eval(js)); } });
    }
    #[cfg(windows)]
    {
        let proxy = Mutex::new(event_loop.create_proxy());
        muda::MenuEvent::set_event_handler(Some(move |e: muda::MenuEvent| { let _ = proxy.lock().unwrap().send_event(UserEvent::Menu(e.id.0.clone())); }));
    }

    // Global shortcuts wake the event loop through the proxy.
    let hk_proxy = Mutex::new(event_loop.create_proxy());
    GlobalHotKeyEvent::set_event_handler(Some(move |e: GlobalHotKeyEvent| {
        if e.state == global_hotkey::HotKeyState::Pressed { let _ = hk_proxy.lock().unwrap().send_event(UserEvent::Hotkey(e.id)); }
    }));
    #[allow(unused_mut)]
    let (mut tray, mut tray_items, mut tray_click): (Option<tray::Tray>, Vec<Value>, Option<u64>) = (None, vec![], None);
    let mut popup_items: Vec<Value> = vec![]; // the page's own right-click menu, numbered as flat_items
    #[cfg(windows)]
    {
        let p = Mutex::new(event_loop.create_proxy());
        tray_icon::TrayIconEvent::set_event_handler(Some(move |e: tray_icon::TrayIconEvent| {
            if let tray_icon::TrayIconEvent::Click { button: tray_icon::MouseButton::Left, button_state: tray_icon::MouseButtonState::Up, .. } = e { let _ = p.lock().unwrap().send_event(UserEvent::TrayClick); }
        }));
    }
    let mut marks = overlay::Overlay::default();
    marks.settings(&json!({ "reduce_motion": shell.pill.reduce_motion() }));
    let overlay_proxy = event_loop.create_proxy();
    event_loop.run(move |event, target, flow| {
        if let Event::NewEvents(tao::event::StartCause::Init) = event { marks.prepare(target, &overlay_proxy, UserEvent::OverlayIpc); }
        *flow = ControlFlow::Wait;
        match event {
            Event::UserEvent(UserEvent::Eval(s)) => { let _ = webview.evaluate_script(&s); }
            Event::UserEvent(UserEvent::PillJs(s)) => { let _ = pill_view.evaluate_script(&s); }
            Event::UserEvent(UserEvent::Overlay(cmd, a)) => {
                if cmd == "settings" { marks.settings(&a); } else { marks.command(target, &overlay_proxy, UserEvent::OverlayIpc, &cmd, &a); }
            }
            Event::UserEvent(UserEvent::OverlayIpc(k, body)) => { plog("overlay", &serde_json::from_str::<Value>(&body).unwrap_or(Value::Null)); marks.from_screen(k, &body) }
            Event::UserEvent(UserEvent::PillIpc(body)) => {
                let Ok(m) = serde_json::from_str::<Value>(&body) else { return };
                let acts = shell.pill.from_button(&pill_win, &m);
                run_acts(&shell, &pill_win, &pill_view, acts);
            }
            Event::UserEvent(UserEvent::PillTick) => { let acts = shell.pill.tick(&pill_win); run_acts(&shell, &pill_win, &pill_view, acts); }
            Event::UserEvent(UserEvent::PillSettle(g)) => shell.pill.settle(&pill_win, g),
            Event::UserEvent(UserEvent::Menu(item)) => {
                let picked = if let Some(n) = item.strip_prefix("tray:") { Some((n, &tray_items)) } else { item.strip_prefix("popup:").map(|n| (n, &popup_items)) };
                if let Some((n, items)) = picked {
                    // A pick in the notification-area menu or the page's own menu: the page's callback, as Tact.app's menuPicked.
                    if let Some(it) = n.parse::<usize>().ok().and_then(|i| items.get(i)) {
                        let mut opened = false;
                        if let Some(h) = it["href"].as_str().filter(|h| h.starts_with("https://") || h.starts_with("http://")) { opened = shell_open(h, None); }
                        if let Some(cb) = it["cb"].as_u64() {
                            let item = json!({ "label": it["label"], "checked": it["checked"], "opened": opened });
                            let _ = webview.evaluate_script(&format!("window.__tact&&window.__tact.fire({cb},{item})"));
                        }
                    }
                } else if item == "tray-quit" {
                    let _ = shell.proxy.send_event(UserEvent::Quit);
                } else {
                    shell.to_page(&json!({ "event": "pill_menu", "data": { "item": item } }));
                    // "Quit Tact" on the button: the page stops its helper first, then Tact.exe ends
                    // (on the Mac the page's window.close() ends Tact.app; WebView2 can't close its window).
                    if item == "quit" {
                        let p = shell.proxy.clone();
                        std::thread::spawn(move || { std::thread::sleep(std::time::Duration::from_millis(900)); let _ = p.send_event(UserEvent::Quit); });
                    }
                }
            }
            Event::UserEvent(UserEvent::Notify(body)) => {
                // Shown by Windows from the notification-area icon; without one, the taskbar button flashes.
                let shown = tray::notify(&tray, &body);
                plog("notify", &json!({ "body": body, "shown": shown }));
                if !shown { window.request_user_attention(Some(tao::window::UserAttentionType::Informational)); }
            }
            Event::UserEvent(UserEvent::Popup(items)) => {
                popup_items = flat_items(items.as_array().map(Vec::as_slice).unwrap_or(&[]));
                plog("popup", &json!({ "items": popup_items.len() }));
                #[cfg(windows)]
                { use tao::platform::windows::WindowExtWindows; tray::popup(items.as_array().map(Vec::as_slice).unwrap_or(&[]), window.hwnd()); }
                #[cfg(not(windows))]
                {
                    tray::popup(items.as_array().map(Vec::as_slice).unwrap_or(&[]), 0);
                    if let Ok(n) = std::env::var("TACT_TEST_POPUP_PICK") { let _ = shell.proxy.send_event(UserEvent::Menu(format!("popup:{n}"))); }
                }
            }
            Event::UserEvent(UserEvent::Tray(a)) => {
                tray_items = flat_items(a["menu"].as_array().map(Vec::as_slice).unwrap_or(&[]));
                tray_click = a["cb"].as_u64();
                tray::set(&mut tray, &a, &tray_items);
            }
            Event::UserEvent(UserEvent::TrayClick) => {
                // An icon without a menu: its click (Tact.app's statusPressed), or show the window.
                match tray_click { Some(cb) => { let _ = webview.evaluate_script(&format!("window.__tact&&window.__tact.fire({cb})")); } None => { window.set_visible(true); window.set_focus(); } }
            }
            Event::UserEvent(UserEvent::Quit) => {
                // Quitting Tact stops its helper (closing its stdin tells it to go).
                for (_, p) in shell.procs.lock().unwrap().drain() { let mut g = p.lock().unwrap(); g.stdin = None; let _ = g.child.kill(); }
                tray = None;
                *flow = ControlFlow::Exit;
            }
            Event::WindowEvent { window_id, event: WindowEvent::ScaleFactorChanged { .. }, .. } if window_id == pill_win.id() => {
                let _ = pill_view.evaluate_script("P.settings({})"); // lays out again at the new screen's scale
            }
            Event::UserEvent(UserEvent::Hotkey(id)) => {
                if let Some((_, cb)) = shell.hotkey_cbs.lock().unwrap().get(&id) { let _ = webview.evaluate_script(&format!("window.__tact&&window.__tact.fire({cb})")); }
            }
            Event::WindowEvent { window_id, event: WindowEvent::CloseRequested, .. } if window_id == window.id() => {
                // Closing the window hides it: Tact keeps working from its floating button and the
                // notification-area icon, as Tact.app does. Quit is in both of their menus. Without
                // either (a hidden test run, or no icon), closing quits.
                if tray.is_some() { window.set_visible(false); } else { let _ = shell.proxy.send_event(UserEvent::Quit); }
            }
            _ => {}
        }
    });
}
