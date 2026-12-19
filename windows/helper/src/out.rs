//! One JSON object per line on stdout, written whole under a lock (several threads answer).

use serde_json::{json, Value};
use std::io::Write;
use std::sync::Mutex;

static LOCK: Mutex<()> = Mutex::new(());

pub fn write(v: &Value) {
    let mut line = v.to_string();
    line.push('\n');
    let _g = LOCK.lock().unwrap_or_else(|e| e.into_inner());
    let mut out = std::io::stdout().lock();
    if out.write_all(line.as_bytes()).and_then(|_| out.flush()).is_err() {
        std::process::exit(0); // the app went away: nobody to tell
    }
}

pub fn ok(id: u64, result: Value) { write(&json!({ "id": id, "ok": true, "result": result })); }
pub fn err(id: u64, code: &str, message: impl Into<String>) {
    write(&json!({ "id": id, "ok": false, "error": { "code": code, "message": message.into() } }));
}
pub fn event(name: &str, data: Value) { write(&json!({ "event": name, "data": data })); }

pub fn now_ms() -> u128 {
    std::time::SystemTime::now().duration_since(std::time::UNIX_EPOCH).map(|d| d.as_millis()).unwrap_or(0)
}
