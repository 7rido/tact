//! antdrive-helper: the "eyes and hands" process for Antdrive.
//!
//! The Antdrive app (an installed Claude artifact) starts this binary with
//! `desktop.childProcess.spawn()` and talks to it in JSON lines (see protocol.rs).
//!
//! Threads:
//!   main      reads stdin, dispatches commands (observe is synchronous)
//!   act       runs one action batch at a time; checks the abort flag between steps
//!   guard     CFRunLoop with a listen-only CGEventTap; real user input -> abort + event
//!
//! Every event this helper posts is tagged (kCGEventSourceUserData = AD_MAGIC) so the
//! guard can tell our synthetic input from the user's.

mod platform;
mod protocol;

use std::io::{self, BufRead, Write};
use std::sync::atomic::{AtomicBool, Ordering};
use std::sync::{Arc, Mutex};
use std::time::Instant;

use anyhow::Result;
use protocol::*;
use serde_json::{json, Value};

/// Shared state between the dispatcher, the act thread and the guard thread.
pub struct Shared {
    out: Mutex<io::Stdout>,
    /// Set by `abort` or by the guard; checked between (and inside long) actions.
    pub abort: AtomicBool,
    /// When true, real user input aborts the batch and emits `user_takeover`.
    pub guard_armed: AtomicBool,
    pub act_running: AtomicBool,
    /// Last observation, so element ids ("e12") and image coordinates can be resolved.
    pub last_obs: Mutex<Option<platform::FrameCache>>,
}

impl Shared {
    fn write_line(&self, v: &impl serde::Serialize) {
        let mut line = serde_json::to_string(v).expect("serializable");
        line.push('\n');
        let mut out = self.out.lock().unwrap();
        // If the app went away, there is nobody to tell: exit.
        if out.write_all(line.as_bytes()).and_then(|_| out.flush()).is_err() {
            std::process::exit(0);
        }
    }
    pub fn ok(&self, id: u64, result: Value) {
        self.write_line(&Response { id, ok: true, result: Some(result), error: None });
    }
    pub fn err(&self, id: u64, code: &str, message: impl Into<String>) {
        let error = Some(ErrorBody { code, message: message.into() });
        self.write_line(&Response { id, ok: false, result: None, error });
    }
    pub fn event(&self, event: &str, data: Value) {
        self.write_line(&Event { event, data });
    }
}

fn main() -> Result<()> {
    let shared = Arc::new(Shared {
        out: Mutex::new(io::stdout()),
        abort: AtomicBool::new(false),
        guard_armed: AtomicBool::new(false),
        act_running: AtomicBool::new(false),
        last_obs: Mutex::new(None),
    });

    platform::start_guard(shared.clone());
    shared.event("ready", json!({ "protocol": PROTOCOL_VERSION, "pid": std::process::id() }));

    let stdin = io::stdin();
    for line in stdin.lock().lines() {
        let line = line?;
        if line.trim().is_empty() {
            continue;
        }
        let req: Request = match serde_json::from_str(&line) {
            Ok(r) => r,
            Err(e) => {
                // Try to recover the id so the caller's promise still settles.
                let id = serde_json::from_str::<Value>(&line)
                    .ok()
                    .and_then(|v| v.get("id").and_then(Value::as_u64))
                    .unwrap_or(0);
                shared.err(id, "bad_request", e.to_string());
                continue;
            }
        };
        if !dispatch(&shared, req) {
            break;
        }
    }
    Ok(())
}

/// Returns false when the helper should exit.
fn dispatch(shared: &Arc<Shared>, req: Request) -> bool {
    let id = req.id;
    match req.cmd {
        Command::Hello => shared.ok(
            id,
            json!({
                "protocol": PROTOCOL_VERSION,
                "version": env!("CARGO_PKG_VERSION"),
                "permissions": platform::permissions(),
                "screen": platform::main_screen(),
            }),
        ),
        Command::RequestPermission { name } => {
            shared.ok(id, json!({ "granted": platform::request_permission(name) }))
        }
        Command::Observe(args) => match platform::observe(shared, &args) {
            Ok(obs) => shared.ok(id, serde_json::to_value(obs).unwrap()),
            Err(e) => shared.err(id, "observe_failed", format!("{e:#}")),
        },
        Command::Act(args) => {
            if shared.act_running.swap(true, Ordering::SeqCst) {
                shared.err(id, "busy", "an action batch is already running");
                return true;
            }
            shared.abort.store(false, Ordering::SeqCst);
            let sh = shared.clone();
            std::thread::spawn(move || {
                let result = run_batch(&sh, &args);
                sh.act_running.store(false, Ordering::SeqCst);
                sh.ok(id, serde_json::to_value(result).unwrap());
            });
        }
        Command::Guard { armed } => {
            shared.guard_armed.store(armed, Ordering::SeqCst);
            shared.ok(id, json!({ "armed": armed }));
        }
        Command::Abort => {
            shared.abort.store(true, Ordering::SeqCst);
            shared.ok(id, json!({}));
        }
        Command::SttStart | Command::SttStop => {
            shared.err(id, "not_implemented", "on-device speech-to-text arrives in milestone 5");
        }
        Command::Shutdown => {
            // Stop any running batch and give it a moment to report.
            shared.abort.store(true, Ordering::SeqCst);
            for _ in 0..50 {
                if !shared.act_running.load(Ordering::SeqCst) {
                    break;
                }
                std::thread::sleep(std::time::Duration::from_millis(10));
            }
            shared.ok(id, json!({}));
            return false;
        }
    }
    true
}

fn run_batch(shared: &Shared, args: &ActArgs) -> ActResult {
    let mut results = Vec::new();
    let mut stopped: Option<String> = None;
    for (index, action) in args.actions.iter().enumerate() {
        // Toolset semantics: after a failure or a stop, every later action is
        // reported as not executed, so each one still gets a result.
        if stopped.is_none() && shared.abort.load(Ordering::SeqCst) {
            stopped = Some(if shared.guard_armed.load(Ordering::SeqCst) {
                "user_takeover".to_string()
            } else {
                "aborted".to_string()
            });
        }
        if stopped.is_some() {
            results.push(StepResult { index, ok: false, error: Some(NOT_EXECUTED.into()), output: None, ms: 0 });
            continue;
        }
        if matches!(action, Action::Screenshot) {
            // The model wants to look: end the batch here, the app observes next.
            results.push(StepResult { index, ok: true, error: None, output: None, ms: 0 });
            stopped = Some("screenshot".into());
            continue;
        }
        let t = Instant::now();
        let r = platform::perform(shared, action);
        let ms = t.elapsed().as_millis() as u64;
        eprintln!("[act] #{index} {action:?} -> {r:?} ({ms} ms)");
        match r {
            Ok(output) => results.push(StepResult { index, ok: true, error: None, output, ms }),
            Err(e) => {
                results.push(StepResult { index, ok: false, error: Some(format!("{e:#}")), output: None, ms });
                stopped = Some("error".into());
                continue;
            }
        }
        std::thread::sleep(std::time::Duration::from_millis(args.settle_ms));
    }
    ActResult { executed: results.iter().filter(|r| r.ok).count(), results, stopped }
}
