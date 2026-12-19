//! The notification-area icon: Tact.app's menu-bar item (setStatusItem, buildMenu(from:)) on Windows.
//! The page sets it with tray.set {title, toolTip, menu, cb}; its menu gets "Quit Tact" at the end,
//! as on the Mac. Picks come back as UserEvent::Menu("tray:<n>"), n being the entry's place in the
//! page's menu read in order (main.rs flat_items), or "tray-quit".

use serde_json::Value;

#[cfg(windows)]
pub type Tray = tray_icon::TrayIcon;
#[cfg(not(windows))]
pub type Tray = ();

/// The orange orb of the floating button, 32 px: the icon's picture.
#[cfg(windows)]
fn orb() -> tray_icon::Icon {
    let n = 32u32;
    let mut px = Vec::with_capacity((n * n * 4) as usize);
    let (inner, outer) = ([0xf6, 0xa8, 0x40], [0xd8, 0x61, 0x2e]);
    for y in 0..n {
        for x in 0..n {
            let (fx, fy) = (x as f64 + 0.5, y as f64 + 0.5);
            let d = ((fx - 16.0).powi(2) + (fy - 16.0).powi(2)).sqrt();
            let a = (15.0 - d + 0.5).clamp(0.0, 1.0); // smooth edge
            // the gradient's centre is up and to the left (38%, 32%), as the button's
            let t = (((fx - 12.2).powi(2) + (fy - 10.2).powi(2)).sqrt() / 24.0).clamp(0.0, 1.0);
            for c in 0..3 { px.push((inner[c] as f64 + (outer[c] as f64 - inner[c] as f64) * t).round() as u8); }
            px.push((a * 255.0).round() as u8);
        }
    }
    tray_icon::Icon::from_rgba(px, n, n).expect("icon")
}

#[cfg(windows)]
fn build(items: &[Value], next: &mut usize) -> Vec<Box<dyn muda::IsMenuItem>> { build_as(items, next, "tray") }

#[cfg(windows)]
fn build_as(items: &[Value], next: &mut usize, prefix: &str) -> Vec<Box<dyn muda::IsMenuItem>> {
    use muda::{CheckMenuItem, MenuItem, PredefinedMenuItem, Submenu};
    let mut out: Vec<Box<dyn muda::IsMenuItem>> = vec![];
    for it in items {
        let id = format!("{prefix}:{next}");
        *next += 1;
        let label = it["label"].as_str().unwrap_or("");
        let enabled = it["enabled"].as_bool() != Some(false);
        if it["type"].as_str() == Some("separator") { out.push(Box::new(PredefinedMenuItem::separator())); continue; }
        if let Some(sub) = it["submenu"].as_array() {
            let kids = build_as(sub, next, prefix);
            let m = Submenu::with_id(id, label, enabled);
            for k in &kids { let _ = m.append(k.as_ref()); }
            out.push(Box::new(m));
        } else if it["type"].as_str() == Some("checkbox") || it["checked"].as_bool() == Some(true) {
            out.push(Box::new(CheckMenuItem::with_id(id, label, enabled, it["checked"].as_bool() == Some(true), None)));
        } else {
            out.push(Box::new(MenuItem::with_id(id, label, enabled, None)));
        }
    }
    out
}

/// Makes, changes or (a null) removes the icon. A hidden test copy shows nothing, as Tact.app's.
#[cfg(windows)]
pub fn set(tray: &mut Option<Tray>, a: &Value, items: &[Value]) {
    use muda::{Menu, MenuItem, PredefinedMenuItem};
    use tray_icon::TrayIconBuilder;
    if a.is_null() || std::env::var("TACT_HIDDEN").is_ok() { *tray = None; return; }
    let _ = items; // the same order as build() numbers them
    let tip = a["toolTip"].as_str().or(a["title"].as_str()).unwrap_or("Tact").to_string();
    let menu = a["menu"].as_array().map(|list| {
        let m = Menu::new();
        let mut next = 0;
        for it in build(list, &mut next) { let _ = m.append(it.as_ref()); }
        let _ = m.append(&PredefinedMenuItem::separator());
        let _ = m.append(&MenuItem::with_id("tray-quit", "Quit Tact", true, None));
        m
    });
    match tray {
        Some(t) => {
            let _ = t.set_tooltip(Some(tip));
            t.set_menu(menu.map(|m| Box::new(m) as Box<dyn tray_icon::menu::ContextMenu>));
        }
        None => {
            let mut b = TrayIconBuilder::new().with_icon(orb()).with_tooltip(tip).with_menu_on_left_click(true);
            if let Some(m) = menu { b = b.with_menu(Box::new(m)); }
            *tray = b.build().ok();
        }
    }
}
/// The page's own right-click menu (desktop.Menu.popup), at the pointer over Tact's window. Picks
/// come back as UserEvent::Menu("popup:<n>"), numbered like main.rs flat_items.
#[cfg(windows)]
pub fn popup(items: &[Value], hwnd: isize) {
    use muda::{ContextMenu, Menu};
    let m = Menu::new();
    let mut next = 0;
    for it in build_as(items, &mut next, "popup") { let _ = m.append(it.as_ref()); }
    unsafe { m.show_context_menu_for_hwnd(hwnd, None); }
}
#[cfg(not(windows))]
pub fn popup(items: &[Value], _hwnd: isize) { eprintln!("[tact] page menu with {} entries", items.len()); }

/// A notification (desktop.notification.show: "Tact is waiting for your OK: ..."), shown by Windows
/// from the notification-area icon (a balloon, which Windows 10 and 11 show as a notification).
/// Returns false without an icon.
#[cfg(windows)]
pub fn notify(tray: &Option<Tray>, body: &str) -> bool {
    use windows::Win32::Foundation::HWND;
    use windows::Win32::UI::Shell::{Shell_NotifyIconW, NIF_INFO, NIIF_INFO, NIM_MODIFY, NOTIFYICONDATAW};
    let Some(t) = tray else { return false };
    let hwnd = HWND(t.window_handle() as _);
    let put = |dst: &mut [u16], s: &str| { let w: Vec<u16> = s.encode_utf16().take(dst.len() - 1).collect(); dst[..w.len()].copy_from_slice(&w); };
    // The icon's own number isn't given out by tray-icon: it is the one that NIM_MODIFY accepts.
    for id in 0..64u32 {
        let mut d = NOTIFYICONDATAW { cbSize: std::mem::size_of::<NOTIFYICONDATAW>() as u32, hWnd: hwnd, uID: id, uFlags: NIF_INFO, dwInfoFlags: NIIF_INFO, ..Default::default() };
        put(&mut d.szInfoTitle, "Tact");
        put(&mut d.szInfo, body);
        if unsafe { Shell_NotifyIconW(NIM_MODIFY, &d) }.as_bool() { return true; }
    }
    false
}
#[cfg(not(windows))]
pub fn notify(_tray: &Option<Tray>, _body: &str) -> bool { false }

#[cfg(not(windows))]
pub fn set(tray: &mut Option<Tray>, a: &Value, items: &[Value]) {
    if a.is_null() { *tray = None; return; }
    eprintln!("[tact] notification-area icon with {} menu entries", items.len());
}
