//! Accessibility tree (milestone 3): the "text first" half of observe.
//!
//! One walk of the frontmost window, about 20 to 150 ms in native apps:
//!   * system-wide element -> AXFocusedApplication -> AXFocusedWindow
//!   * AXUIElementCopyMultipleAttributeValues per node (one IPC instead of ~9)
//!   * 0.25 s messaging timeout, so a hung app cannot hang the helper
//!   * node and time budgets, so a huge web page cannot either
//!   * AXManualAccessibility on Chromium/Electron apps, or their web content has no tree
//!
//! The element refs of the last walk are kept so `set_value` and `press` can act on
//! the element itself (no mouse, no keystrokes) while the ids are still valid.

use std::collections::VecDeque;
use std::ffi::c_void;
use std::ptr::NonNull;
use std::sync::Mutex;
use std::time::{Duration, Instant};

use anyhow::{anyhow, bail, Result};
use objc2_application_services::{AXCopyMultipleAttributeOptions, AXError, AXUIElement, AXValue, AXValueType};
use objc2_core_foundation::{CFArray, CFBoolean, CFRetained, CFString, CFType, CGPoint, CGSize};

use crate::protocol::{AppInfo, Element, WindowInfo};

const MAX_DEPTH: usize = 30;
const MAX_NODES: usize = 4000;
const TIME_BUDGET: Duration = Duration::from_millis(300);
const MESSAGING_TIMEOUT_S: f32 = 0.25;

/// Roles a user can act on. Everything else is walked through but not listed.
const ACTIONABLE: &[&str] = &[
    "AXButton", "AXLink", "AXTextField", "AXTextArea", "AXSearchField", "AXSecureTextField",
    "AXCheckBox", "AXRadioButton", "AXPopUpButton", "AXComboBox", "AXMenuItem", "AXMenuButton",
    "AXMenuBarItem", "AXTab", "AXSlider", "AXIncrementor", "AXDisclosureTriangle", "AXCell",
    "AXRow", "AXSwitch", "AXSegmentedControl", "AXColorWell", "AXDateField", "AXToggle",
];
/// Containers whose children are never useful and can be huge.
const SKIP_CHILDREN: &[&str] = &["AXStaticText", "AXImage", "AXValueIndicator", "AXScrollBar"];

// Attribute order for copy_multiple_attribute_values.
const ATTRS: &[&str] = &[
    "AXRole", "AXSubrole", "AXTitle", "AXDescription", "AXValue", "AXPlaceholderValue",
    "AXPosition", "AXSize", "AXEnabled", "AXFocused", "AXChildren",
];
const A_ROLE: usize = 0;
const A_TITLE: usize = 2;
const A_DESC: usize = 3;
const A_VALUE: usize = 4;
const A_PLACEHOLDER: usize = 5;
const A_POS: usize = 6;
const A_SIZE: usize = 7;
const A_ENABLED: usize = 8;
const A_FOCUSED: usize = 9;
const A_CHILDREN: usize = 10;

/// AXUIElement is a CFType: safe to use from any thread.
struct Refs(Vec<CFRetained<AXUIElement>>);
unsafe impl Send for Refs {}
static LAST_REFS: Mutex<Option<(u64, Refs)>> = Mutex::new(None);

pub struct Snapshot {
    pub app: Option<AppInfo>,
    pub window: Option<WindowInfo>,
    pub elements: Vec<Element>,
}

pub fn snapshot(frame_id: u64, max_elements: usize) -> Result<Snapshot> {
    let sys = unsafe { AXUIElement::new_system_wide() };
    unsafe { sys.set_messaging_timeout(MESSAGING_TIMEOUT_S) };
    // The system-wide AXFocusedApplication query can fail with kAXErrorCannotComplete
    // (-25204) while per-app queries still work, so fall back to the owner of the
    // frontmost on-screen window.
    let focused = attr(&sys, "AXFocusedApplication").and_then(|v| v.downcast::<AXUIElement>().ok());
    let Some(app) = focused.or_else(|| frontmost_pid().map(|p| unsafe { AXUIElement::new_application(p) })) else {
        return Ok(Snapshot { app: None, window: None, elements: vec![] });
    };
    unsafe { app.set_messaging_timeout(MESSAGING_TIMEOUT_S) };
    let mut pid: Pid = 0;
    unsafe { app.pid(NonNull::from(&mut pid)) };
    let name = attr(&app, "AXTitle").and_then(|v| string(&v)).unwrap_or_default();
    // Chromium and Electron build their web tree only for assistive apps that ask.
    let _ = set_bool(&app, "AXManualAccessibility", true);

    let win = attr(&app, "AXFocusedWindow").and_then(|v| v.downcast::<AXUIElement>().ok());
    let window = win.as_ref().map(|w| WindowInfo {
        title: attr(w, "AXTitle").and_then(|v| string(&v)).unwrap_or_default(),
        frame: frame_of(attr(w, "AXPosition"), attr(w, "AXSize")).unwrap_or([0.0; 4]),
    });
    let app_info = Some(AppInfo { name, bundle_id: String::new(), pid });

    let mut found: Vec<(Element, CFRetained<AXUIElement>)> = Vec::new();
    if let Some(root) = win.clone() {
        walk(root, window.as_ref().map(|w| w.frame), &mut found);
    }
    // Menu bar of the frontmost app, shallow: lets the model use menus by name.
    if let Some(bar) = attr(&app, "AXMenuBar").and_then(|v| v.downcast::<AXUIElement>().ok()) {
        for item in children(&bar) {
            if let Some((e, r)) = element_of(&item, None) {
                found.push((e, r));
            }
        }
    }

    // Reading order: top to bottom in 8 pt bands, then left to right.
    found.sort_by(|(a, _), (b, _)| {
        let (ay, by) = ((a.frame[1] / 8.0).floor(), (b.frame[1] / 8.0).floor());
        ay.partial_cmp(&by).unwrap().then(a.frame[0].partial_cmp(&b.frame[0]).unwrap())
    });
    // Keep the focused element even past the cut.
    if found.len() > max_elements {
        let focused = found.iter().position(|(e, _)| e.focused);
        let mut kept: Vec<_> = found.drain(..max_elements).collect();
        if let Some(i) = focused.filter(|&i| i >= max_elements) {
            kept.push(found.swap_remove(i - max_elements));
        }
        found = kept;
    }
    let mut refs = Vec::with_capacity(found.len());
    let mut elements = Vec::with_capacity(found.len());
    for (i, (mut e, r)) in found.into_iter().enumerate() {
        e.id = format!("e{}", i + 1);
        elements.push(e);
        refs.push(r);
    }
    *LAST_REFS.lock().unwrap() = Some((frame_id, Refs(refs)));
    Ok(Snapshot { app: app_info, window, elements })
}

/// Write a text value straight into a field. Fails (so the caller can fall back to
/// click-and-type) when the attribute is not settable, as in many web fields.
pub fn set_value(element_id: &str, value: &str) -> Result<()> {
    let el = lookup(element_id)?;
    let name = CFString::from_str("AXValue");
    let mut settable: u8 = 0;
    let err = unsafe { el.is_attribute_settable(&name, NonNull::from(&mut settable).cast()) };
    if err != AXError::Success || settable == 0 {
        bail!("AXValue is not settable on {element_id}");
    }
    let v = CFString::from_str(value);
    let err = unsafe { el.set_attribute_value(&name, &v) };
    if err != AXError::Success {
        bail!("AXValue write failed on {element_id} ({})", err.0);
    }
    Ok(())
}

/// AXPress: a click that needs no pointer and works on background windows.
pub fn press(element_id: &str) -> Result<()> {
    let el = lookup(element_id)?;
    let err = unsafe { el.perform_action(&CFString::from_str("AXPress")) };
    if err != AXError::Success {
        bail!("AXPress failed on {element_id} ({})", err.0);
    }
    Ok(())
}

fn lookup(element_id: &str) -> Result<CFRetained<AXUIElement>> {
    let idx: usize = element_id
        .strip_prefix('e')
        .and_then(|n| n.parse().ok())
        .ok_or_else(|| anyhow!("bad element id {element_id}"))?;
    let guard = LAST_REFS.lock().unwrap();
    let (_, refs) = guard.as_ref().ok_or_else(|| anyhow!("no accessibility snapshot yet"))?;
    refs.0.get(idx.wrapping_sub(1)).cloned().ok_or_else(|| anyhow!("unknown element {element_id}"))
}

// ---------------------------------------------------------------- walk

type Pid = i32;

fn walk(root: CFRetained<AXUIElement>, clip: Option<[f64; 4]>, out: &mut Vec<(Element, CFRetained<AXUIElement>)>) {
    let t0 = Instant::now();
    let names: Vec<CFRetained<CFString>> = ATTRS.iter().map(|a| CFString::from_str(a)).collect();
    let names = CFArray::from_retained_objects(&names);
    let mut queue = VecDeque::from([(root, 0usize)]);
    let mut visited = 0;
    while let Some((node, depth)) = queue.pop_front() {
        visited += 1;
        if visited > MAX_NODES || t0.elapsed() > TIME_BUDGET {
            break;
        }
        let Some(vals) = multi(&node, (*names).as_ref()) else { continue };
        let role = vals[A_ROLE].as_ref().and_then(string).unwrap_or_default();
        if let Some(e) = element_from(&role, &vals, clip) {
            out.push((e, node.clone()));
        }
        if depth < MAX_DEPTH && !SKIP_CHILDREN.contains(&role.as_str()) {
            if let Some(kids) = vals[A_CHILDREN].as_ref().and_then(|v| v.downcast_ref::<CFArray>()) {
                for i in 0..kids.len() {
                    let ptr = unsafe { kids.value_at_index(i as isize) } as *mut AXUIElement;
                    if let Some(p) = NonNull::new(ptr) {
                        queue.push_back((unsafe { CFRetained::retain(p) }, depth + 1));
                    }
                }
            }
        }
    }
}

fn element_of(node: &CFRetained<AXUIElement>, clip: Option<[f64; 4]>) -> Option<(Element, CFRetained<AXUIElement>)> {
    let names: Vec<CFRetained<CFString>> = ATTRS.iter().map(|a| CFString::from_str(a)).collect();
    let arr = CFArray::from_retained_objects(&names);
    let vals = multi(node, (*arr).as_ref())?;
    let role = vals[A_ROLE].as_ref().and_then(string).unwrap_or_default();
    element_from(&role, &vals, clip).map(|e| (e, node.clone()))
}

fn element_from(role: &str, vals: &[Option<CFRetained<CFType>>], clip: Option<[f64; 4]>) -> Option<Element> {
    if !ACTIONABLE.contains(&role) {
        return None;
    }
    let frame = frame_of(vals[A_POS].clone(), vals[A_SIZE].clone())?;
    if frame[2] < 2.0 || frame[3] < 2.0 {
        return None;
    }
    if let Some([cx, cy, cw, ch]) = clip {
        // Off-window (scrolled away) elements cannot be clicked; drop them.
        let (mx, my) = (frame[0] + frame[2] / 2.0, frame[1] + frame[3] / 2.0);
        if mx < cx || my < cy || mx > cx + cw || my > cy + ch {
            return None;
        }
    }
    let text = |i: usize| vals[i].as_ref().and_then(string).filter(|s| !s.trim().is_empty());
    let label = text(A_TITLE).or_else(|| text(A_DESC)).or_else(|| text(A_PLACEHOLDER)).unwrap_or_default();
    let secure = role == "AXSecureTextField";
    let value = if secure { None } else { text(A_VALUE).map(|v| truncate(&v, 120)) };
    let flag = |i: usize| vals[i].as_ref().and_then(|v| v.downcast_ref::<CFBoolean>().map(|b| b.value()));
    Some(Element {
        id: String::new(),
        role: role.trim_start_matches("AX").to_string(),
        label: truncate(&label, 80),
        value,
        frame,
        disabled: flag(A_ENABLED) == Some(false),
        focused: flag(A_FOCUSED) == Some(true),
    })
}

// ---------------------------------------------------------------- CF helpers

fn multi(node: &AXUIElement, names: &CFArray) -> Option<Vec<Option<CFRetained<CFType>>>> {
    let mut out: *const CFArray = std::ptr::null();
    let err = unsafe {
        node.copy_multiple_attribute_values(names, AXCopyMultipleAttributeOptions::empty(), NonNull::from(&mut out))
    };
    if err != AXError::Success {
        return None;
    }
    let arr = unsafe { CFRetained::from_raw(NonNull::new(out as *mut CFArray)?) };
    let mut vals = Vec::with_capacity(ATTRS.len());
    for i in 0..ATTRS.len() {
        let p = unsafe { arr.value_at_index(i as isize) } as *mut CFType;
        // A missing attribute comes back as an AXValue holding an AXError: treat as None.
        let v = NonNull::new(p).map(|p| unsafe { CFRetained::retain(p) }).filter(|v| {
            v.downcast_ref::<AXValue>().map_or(true, |ax| unsafe { ax.r#type() } != AXValueType::AXError)
        });
        vals.push(v);
    }
    Some(vals)
}

fn attr(el: &AXUIElement, name: &str) -> Option<CFRetained<CFType>> {
    let mut out: *const CFType = std::ptr::null();
    let err = unsafe { el.copy_attribute_value(&CFString::from_str(name), NonNull::from(&mut out)) };
    if err != AXError::Success {
        return None;
    }
    NonNull::new(out as *mut CFType).map(|p| unsafe { CFRetained::from_raw(p) })
}

fn set_bool(el: &AXUIElement, name: &str, v: bool) -> Result<()> {
    let b = if v { unsafe { objc2_core_foundation::kCFBooleanTrue } } else { unsafe { objc2_core_foundation::kCFBooleanFalse } };
    let b = b.ok_or_else(|| anyhow!("no CFBoolean"))?;
    let err = unsafe { el.set_attribute_value(&CFString::from_str(name), b) };
    if err != AXError::Success {
        bail!("set {name} failed ({})", err.0);
    }
    Ok(())
}

fn children(el: &AXUIElement) -> Vec<CFRetained<AXUIElement>> {
    let Some(v) = attr(el, "AXChildren") else { return vec![] };
    let Some(arr) = v.downcast_ref::<CFArray>() else { return vec![] };
    (0..arr.len())
        .filter_map(|i| NonNull::new(unsafe { arr.value_at_index(i as isize) } as *mut AXUIElement))
        .map(|p| unsafe { CFRetained::retain(p) })
        .collect()
}

fn string(v: &CFRetained<CFType>) -> Option<String> {
    v.downcast_ref::<CFString>().map(|s| s.to_string())
}

fn frame_of(pos: Option<CFRetained<CFType>>, size: Option<CFRetained<CFType>>) -> Option<[f64; 4]> {
    let mut p = CGPoint { x: 0.0, y: 0.0 };
    let mut s = CGSize { width: 0.0, height: 0.0 };
    let pv = pos?.downcast::<AXValue>().ok()?;
    let sv = size?.downcast::<AXValue>().ok()?;
    let ok = unsafe {
        pv.value(AXValueType::CGPoint, NonNull::from(&mut p).cast::<c_void>())
            && sv.value(AXValueType::CGSize, NonNull::from(&mut s).cast::<c_void>())
    };
    ok.then_some([p.x, p.y, s.width, s.height])
}

fn truncate(s: &str, n: usize) -> String {
    let s = s.replace('\n', " ");
    if s.chars().count() <= n { s } else { s.chars().take(n).collect::<String>() + "…" }
}

/// Pid of the app that owns the frontmost normal (layer 0) on-screen window.
/// CGWindowList is ordered front to back and needs no run loop, unlike
/// NSWorkspace.frontmostApplication, which goes stale in a CLI process.
/// Owner pid and layer are readable without Screen Recording permission.
fn frontmost_pid() -> Option<Pid> {
    use objc2_core_foundation::{CFDictionary, CFNumber, CFNumberType};
    use objc2_core_graphics::{kCGWindowLayer, kCGWindowOwnerPID, CGWindowListCopyWindowInfo, CGWindowListOption};
    let list = CGWindowListCopyWindowInfo(
        CGWindowListOption::OptionOnScreenOnly | CGWindowListOption::ExcludeDesktopElements,
        0,
    )?;
    let me = std::process::id() as Pid;
    let num = |d: &CFDictionary, k: &CFString| -> Option<i32> {
        let p = unsafe { d.value((k as *const CFString).cast()) } as *const CFNumber;
        let n = unsafe { p.as_ref() }?;
        let mut out: i32 = 0;
        unsafe { n.value(CFNumberType::SInt32Type, (&mut out as *mut i32).cast()) }.then_some(out)
    };
    let mut pids: Vec<Pid> = Vec::new();
    for i in 0..list.count() {
        let p = unsafe { list.value_at_index(i) } as *const CFDictionary;
        let Some(d) = (unsafe { p.as_ref() }) else { continue };
        if num(d, unsafe { kCGWindowLayer }) != Some(0) {
            continue;
        }
        match num(d, unsafe { kCGWindowOwnerPID }) {
            Some(pid) if pid != me && !pids.contains(&pid) => pids.push(pid),
            _ => {}
        }
    }
    // With several displays a full-screen window elsewhere can sit on top of the
    // window order, so ask each owner whether it is the frontmost app.
    let is_front = |pid: Pid| {
        let app = unsafe { AXUIElement::new_application(pid) };
        unsafe { app.set_messaging_timeout(MESSAGING_TIMEOUT_S) };
        attr(&app, "AXFrontmost").and_then(|v| v.downcast_ref::<CFBoolean>().map(|b| b.value())) == Some(true)
    };
    pids.iter().copied().find(|&p| is_front(p)).or(pids.first().copied())
}
