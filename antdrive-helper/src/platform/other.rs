use std::sync::Arc;

use anyhow::{bail, Result};
use serde_json::{json, Value};

use crate::protocol::*;
use crate::Shared;

pub fn start_guard(_shared: Arc<Shared>) {}
pub fn permissions() -> Value {
    json!({ "accessibility": false, "screen_recording": false, "input_monitoring": false })
}
pub fn request_permission(_p: Permission) -> bool { false }
pub fn main_screen() -> Value { json!({ "width": 1512, "height": 982, "scale": 2.0 }) }
pub fn observe(_s: &Shared, _a: &ObserveArgs) -> Result<Observation> { bail!("macOS only") }
pub fn perform(_s: &Shared, a: &Action) -> Result<Option<Value>> {
    if let Action::Wait { duration } = a {
        std::thread::sleep(std::time::Duration::from_secs_f64(duration.clamp(0.0, 300.0)));
        return Ok(None);
    }
    bail!("macOS only")
}
