//! Wire format between the Antdrive app (JS) and this helper.
//!
//! One JSON object per line in each direction.
//!   app -> helper (stdin):  Request  {"id": 7, "cmd": "observe", "args": {...}}
//!   helper -> app (stdout): Response {"id": 7, "ok": true, "result": {...}}
//!                           Response {"id": 7, "ok": false, "error": {"code": "...", "message": "..."}}
//!                           Event    {"event": "user_takeover", "data": {...}}   (no id)
//! Logs go to stderr only, so stdout stays machine-readable.

use serde::{Deserialize, Serialize};
use serde_json::Value;

pub const PROTOCOL_VERSION: u32 = 1;

#[derive(Debug, Deserialize)]
pub struct Request {
    pub id: u64,
    #[serde(flatten)]
    pub cmd: Command,
}

#[derive(Debug, Deserialize)]
#[serde(tag = "cmd", content = "args", rename_all = "snake_case")]
pub enum Command {
    /// Handshake: versions, permissions, displays.
    Hello,
    /// Ask macOS for a missing permission (shows the system prompt once).
    RequestPermission { name: Permission },
    /// Screenshot + accessibility elements of the frontmost window.
    Observe(#[serde(default)] ObserveArgs),
    /// Run a batch of actions in order. Stops at the first failure or on user takeover.
    Act(ActArgs),
    /// Arm or disarm takeover detection (real mouse/keyboard input -> abort + event).
    Guard { armed: bool },
    /// Abort the running `act` batch.
    Abort,
    /// Voice input (milestone 5): record the mic and transcribe on device.
    /// Events: {"event":"ptt","data":{"state":"down"|"up"}} when the hold-to-talk key
    /// changes, {"event":"transcript","data":{"text":"...","final":true}} when done.
    SttStart,
    SttStop,
    /// Stop the helper cleanly.
    Shutdown,
}

#[derive(Debug, Deserialize, Serialize, Clone, Copy, PartialEq, Eq)]
#[serde(rename_all = "snake_case")]
pub enum Permission {
    Accessibility,
    ScreenRecording,
    InputMonitoring,
}

#[derive(Debug, Deserialize)]
#[cfg_attr(not(target_os = "macos"), allow(dead_code))]
pub struct ObserveArgs {
    /// Longest side of the returned image, in pixels. 0 = no image (elements only).
    #[serde(default = "default_max_side")]
    pub max_side: u32,
    /// "file" writes a JPEG to the cache dir and returns its path (fast, default);
    /// "inline" returns base64 in the JSON line.
    #[serde(default)]
    pub image_out: ImageOut,
    #[serde(default = "default_true")]
    pub include_elements: bool,
    #[serde(default = "default_max_elements")]
    pub max_elements: usize,
    /// Frame id the caller already has. If nothing changed since, `changed` is false and
    /// the image is skipped.
    pub since_frame: Option<u64>,
}
impl Default for ObserveArgs {
    fn default() -> Self {
        Self {
            max_side: default_max_side(),
            image_out: ImageOut::File,
            include_elements: true,
            max_elements: default_max_elements(),
            since_frame: None,
        }
    }
}
fn default_max_side() -> u32 { 1280 }
fn default_max_elements() -> usize { 150 }
fn default_true() -> bool { true }

#[derive(Debug, Deserialize, Default, Clone, Copy, PartialEq, Eq)]
#[serde(rename_all = "snake_case")]
pub enum ImageOut { #[default] File, Inline }

#[derive(Debug, Serialize, Default)]
pub struct Observation {
    pub frame_id: u64,
    pub changed: bool,
    pub screen: Screen,
    pub app: Option<AppInfo>,
    pub window: Option<WindowInfo>,
    pub image: Option<ImageInfo>,
    pub elements: Vec<Element>,
    pub focused_element: Option<String>,
    /// Hash of the element list; equal hashes mean the UI did not change.
    pub elements_hash: String,
    pub timings_ms: Timings,
}

#[derive(Debug, Serialize, Default)]
pub struct Screen { pub width: f64, pub height: f64, pub scale: f64 }

#[derive(Debug, Serialize)]
pub struct AppInfo { pub name: String, pub bundle_id: String, pub pid: i32 }

#[derive(Debug, Serialize)]
pub struct WindowInfo { pub title: String, pub frame: [f64; 4] }

#[derive(Debug, Serialize)]
pub struct ImageInfo {
    /// Absolute path when image_out = file.
    pub path: Option<String>,
    /// Base64 JPEG when image_out = inline.
    pub b64: Option<String>,
    pub width: u32,
    pub height: u32,
    /// Multiply image pixel coordinates by this to get screen points.
    pub to_screen: f64,
}

#[derive(Debug, Serialize, Clone)]
pub struct Element {
    /// Short, stable-within-a-frame id: "e1", "e2", ...
    pub id: String,
    /// AX role without the "AX" prefix: Button, TextField, Link, MenuItem, CheckBox...
    pub role: String,
    /// Best human label: AXTitle, then AXDescription, then AXLabel/placeholder.
    pub label: String,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub value: Option<String>,
    /// Screen points: [x, y, w, h].
    pub frame: [f64; 4],
    #[serde(skip_serializing_if = "std::ops::Not::not")]
    pub disabled: bool,
    #[serde(skip_serializing_if = "std::ops::Not::not")]
    pub focused: bool,
}

#[derive(Debug, Serialize, Default)]
pub struct Timings { pub capture: u64, pub ax: u64, pub total: u64 }

#[derive(Debug, Deserialize)]
pub struct ActArgs {
    pub actions: Vec<Action>,
    /// Milliseconds to wait after each action so the UI can settle.
    #[serde(default = "default_settle")]
    pub settle_ms: u64,
}
fn default_settle() -> u64 { 120 }

/// The shared action schema. It uses the member names and fields of Claude's computer
/// use toolset (`computer_toolset_20260801`), because Claude models are trained on that
/// vocabulary, plus Antdrive extensions: an `element` target ("e12") wherever a
/// `coordinate` is accepted, and `set_value`, `open_app`, `open_url`.
/// Coordinates are image pixels of the latest observation's screenshot.
#[derive(Debug, Deserialize, Serialize, Clone)]
#[serde(tag = "action", rename_all = "snake_case")]
pub enum Action {
    /// Ends the batch; the app observes and sends the new screenshot.
    Screenshot,
    /// Full-resolution crop of [x0, y0, x1, y1]; returned as an image path.
    Zoom { region: [f64; 4] },
    LeftClick(ClickArgs),
    RightClick(ClickArgs),
    MiddleClick(ClickArgs),
    DoubleClick(ClickArgs),
    TripleClick(ClickArgs),
    LeftClickDrag {
        #[serde(default)]
        start_coordinate: Option<[f64; 2]>,
        #[serde(default)]
        start_element: Option<String>,
        #[serde(flatten)]
        to: At,
    },
    MouseMove(At),
    LeftMouseDown,
    LeftMouseUp,
    CursorPosition,
    Scroll {
        scroll_direction: ScrollDirection,
        #[serde(default = "three")]
        scroll_amount: u32,
        #[serde(flatten)]
        at: At,
        /// Modifier keys held while scrolling.
        #[serde(default)]
        text: Option<String>,
    },
    /// Types into the focused field, or clicks `element`/`coordinate` first.
    Type {
        text: String,
        #[serde(flatten)]
        at: At,
    },
    /// "Return", "cmd+s", "super+shift+t" (super = Command on macOS).
    Key {
        text: String,
        #[serde(default)]
        repeat: Option<u32>,
    },
    HoldKey { text: String, duration: f64 },
    /// Seconds, like the toolset.
    Wait { duration: f64 },
    // ---- Antdrive extensions ----
    /// Write AXValue directly (fast, no keystrokes); falls back to click + select-all + type.
    SetValue { element: String, value: String },
    OpenApp { name: String },
    /// Opens in the default browser. The app shows the full URL and asks first.
    OpenUrl { url: String },
}
fn three() -> u32 { 3 }

#[derive(Debug, Deserialize, Serialize, Clone, Default)]
pub struct At {
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub coordinate: Option<[f64; 2]>,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub element: Option<String>,
}

#[derive(Debug, Deserialize, Serialize, Clone, Default)]
pub struct ClickArgs {
    #[serde(flatten)]
    pub at: At,
    /// Modifiers held during the click: "shift", "ctrl", "alt", "super", "cmd+shift".
    #[serde(default)]
    pub text: Option<String>,
}

#[derive(Debug, Deserialize, Serialize, Clone, Copy)]
#[serde(rename_all = "snake_case")]
pub enum ScrollDirection { Up, Down, Left, Right }

/// Text the toolset requires for actions after a failed one in the same batch.
pub const NOT_EXECUTED: &str = "Not executed: an earlier computer action in this turn failed.";

#[derive(Debug, Serialize)]
pub struct ActResult {
    pub executed: usize,
    pub results: Vec<StepResult>,
    /// Set when the batch stopped early: "user_takeover", "aborted", "error",
    /// or "screenshot" (the model asked to look; the app should observe next).
    pub stopped: Option<String>,
}

#[derive(Debug, Serialize)]
pub struct StepResult {
    pub index: usize,
    pub ok: bool,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub error: Option<String>,
    /// Extra output: zoom image path, cursor position.
    #[serde(skip_serializing_if = "Option::is_none")]
    pub output: Option<serde_json::Value>,
    pub ms: u64,
}

#[derive(Debug, Serialize)]
pub struct Response<'a> {
    pub id: u64,
    pub ok: bool,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub result: Option<Value>,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub error: Option<ErrorBody<'a>>,
}

#[derive(Debug, Serialize)]
pub struct ErrorBody<'a> { pub code: &'a str, pub message: String }

#[derive(Debug, Serialize)]
pub struct Event<'a> { pub event: &'a str, pub data: Value }
