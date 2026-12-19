#![allow(non_upper_case_globals)]
//! The buttons, fields and links of the window in front, read with UI Automation (the Windows
//! counterpart of the Mac's accessibility tree). Role names follow the Mac helper's ("Button",
//! "TextField", "Link"...) so the page and its planner read them the same way.

use crate::Element;
use std::time::{Duration, Instant};
use windows::Win32::System::Variant::{VARIANT, VT_BOOL, VT_BSTR, VT_I4};
use windows::Win32::Foundation::HWND;
use windows::Win32::System::Com::{CoCreateInstance, CLSCTX_INPROC_SERVER};
use windows::Win32::UI::Accessibility::*;

fn role(ct: UIA_CONTROLTYPE_ID, password: bool) -> Option<&'static str> {
    Some(match ct {
        UIA_ButtonControlTypeId => "Button",
        UIA_EditControlTypeId => if password { "SecureTextField" } else { "TextField" },
        UIA_HyperlinkControlTypeId => "Link",
        UIA_CheckBoxControlTypeId => "CheckBox",
        UIA_RadioButtonControlTypeId => "RadioButton",
        UIA_ComboBoxControlTypeId => "PopUpButton",
        UIA_MenuItemControlTypeId => "MenuItem",
        UIA_TabItemControlTypeId => "Tab",
        UIA_ListItemControlTypeId => "Row",
        UIA_TreeItemControlTypeId => "Row",
        UIA_DataItemControlTypeId => "Cell",
        UIA_SliderControlTypeId => "Slider",
        UIA_SplitButtonControlTypeId => "MenuButton",
        UIA_SpinnerControlTypeId => "Incrementor",
        UIA_DocumentControlTypeId => "TextArea",
        _ => return None,
    })
}

/// The Mac-style role of a control type (show-me-once's click steps).
pub fn role_name(ct: UIA_CONTROLTYPE_ID, password: bool) -> Option<&'static str> { role(ct, password) }

/// A control's label, shortened as observe shortens it.
pub fn clip_label(s: &str) -> String { clip(s, 80) }

fn clip(s: &str, n: usize) -> String {
    let s = s.split_whitespace().collect::<Vec<_>>().join(" ");
    if s.chars().count() <= n { s } else { s.chars().take(n - 1).collect::<String>() + "…" }
}

// The raw VARIANT union, read by its type tag.
fn v_str(v: &VARIANT) -> Option<String> {
    unsafe { (v.Anonymous.Anonymous.vt == VT_BSTR).then(|| (*v.Anonymous.Anonymous.Anonymous.bstrVal).to_string()) }
}
fn v_bool(v: &VARIANT) -> Option<bool> {
    unsafe { (v.Anonymous.Anonymous.vt == VT_BOOL).then(|| v.Anonymous.Anonymous.Anonymous.boolVal.0 != 0) }
}
fn v_i32(v: &VARIANT) -> Option<i32> {
    unsafe { (v.Anonymous.Anonymous.vt == VT_I4).then(|| v.Anonymous.Anonymous.Anonymous.lVal) }
}
fn prop_str(e: &IUIAutomationElement, id: UIA_PROPERTY_ID) -> String {
    unsafe { e.GetCachedPropertyValue(id).ok().and_then(|v| v_str(&v)).unwrap_or_default() }
}
fn prop_bool(e: &IUIAutomationElement, id: UIA_PROPERTY_ID) -> bool {
    unsafe { e.GetCachedPropertyValue(id).ok().and_then(|v| v_bool(&v)).unwrap_or(false) }
}

/// Elements (at most `max`) and loose texts of the window. Stops after a time budget: a busy
/// browser page can have thousands of nodes.
pub fn snapshot(hwnd: HWND, max: usize) -> (Vec<Element>, Vec<String>) {
    let mut els = vec![];
    let mut texts = vec![];
    let r: windows::core::Result<()> = (|| unsafe {
        let uia: IUIAutomation = CoCreateInstance(&CUIAutomation8, None, CLSCTX_INPROC_SERVER)
            .or_else(|_| CoCreateInstance(&CUIAutomation, None, CLSCTX_INPROC_SERVER))?;
        let root = uia.ElementFromHandle(hwnd)?;
        let cache = uia.CreateCacheRequest()?;
        for p in [UIA_ControlTypePropertyId, UIA_NamePropertyId, UIA_BoundingRectanglePropertyId, UIA_IsEnabledPropertyId,
                  UIA_HasKeyboardFocusPropertyId, UIA_IsPasswordPropertyId, UIA_ValueValuePropertyId, UIA_IsOffscreenPropertyId,
                  UIA_ToggleToggleStatePropertyId, UIA_HelpTextPropertyId] {
            cache.AddProperty(p)?;
        }
        let walker = uia.ControlViewWalker()?;
        let started = Instant::now();
        let budget = Duration::from_millis(600);
        let mut stack = vec![(root, 0usize)];
        let mut seen = 0usize;
        while let Some((node, depth)) = stack.pop() {
            if els.len() >= max || seen > 4000 || started.elapsed() > budget { break; }
            seen += 1;
            let Ok(e) = node.BuildUpdatedCache(&cache) else { continue };
            let offscreen = prop_bool(&e, UIA_IsOffscreenPropertyId);
            let ct = e.GetCachedPropertyValue(UIA_ControlTypePropertyId).ok().and_then(|v| v_i32(&v)).unwrap_or(0);
            let ct = UIA_CONTROLTYPE_ID(ct);
            if !offscreen {
                let rect = e.CachedBoundingRectangle().unwrap_or_default();
                let frame = [rect.left as f64, rect.top as f64, (rect.right - rect.left) as f64, (rect.bottom - rect.top) as f64];
                let name = prop_str(&e, UIA_NamePropertyId);
                let password = prop_bool(&e, UIA_IsPasswordPropertyId);
                if let Some(r) = role(ct, password) {
                    if frame[2] >= 2.0 && frame[3] >= 2.0 {
                        let label = if name.is_empty() { prop_str(&e, UIA_HelpTextPropertyId) } else { name.clone() };
                        // Never the contents of a password field.
                        let value = if password { None } else if matches!(r, "CheckBox" | "RadioButton") {
                            e.GetCachedPropertyValue(UIA_ToggleToggleStatePropertyId).ok().and_then(|v| v_i32(&v))
                                .map(|s| if s == 1 { "checked".to_string() } else { "unchecked".to_string() })
                        } else { Some(prop_str(&e, UIA_ValueValuePropertyId)).filter(|v| !v.is_empty()).map(|v| clip(&v, 200)) };
                        if !(matches!(r, "Row" | "Cell") && label.is_empty() && value.is_none()) {
                            els.push(Element { id: format!("e{}", els.len() + 1), role: r.into(), label: clip(&label, 80), value,
                                frame, disabled: !prop_bool(&e, UIA_IsEnabledPropertyId), focused: prop_bool(&e, UIA_HasKeyboardFocusPropertyId) });
                        }
                    }
                } else if ct == UIA_TextControlTypeId && !name.is_empty() && texts.len() < 400 {
                    texts.push(clip(&name, 160));
                }
            }
            // Children, first child on top of the stack so the walk reads top to bottom.
            if depth < 40 && (!offscreen || ct == UIA_PaneControlTypeId || ct == UIA_GroupControlTypeId || ct == UIA_DocumentControlTypeId) {
                let mut kids = vec![];
                let mut c = walker.GetFirstChildElement(&node).ok();
                while let Some(k) = c {
                    if kids.len() > 300 { break; }
                    c = walker.GetNextSiblingElement(&k).ok();
                    kids.push(k);
                }
                for k in kids.into_iter().rev() { stack.push((k, depth + 1)); }
            }
        }
        Ok(())
    })();
    if let Err(e) = r { crate::log(&format!("uia: {e}")); }
    (els, texts)
}
