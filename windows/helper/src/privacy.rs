//! Private mode (the Mac helper's Privacy.swift): only the apps the user picked are seen.
//!
//!   privacy {apps: [app id]} -> {apps, on}      (empty list = off; on Windows an app id is its program
//!                                                file, "notepad.exe", as observe reports it)
//!
//! While it's on: pictures show only those apps' windows (everything else is black, painted in
//! stacking order so a picked window covered by another app is black where it's covered); observe
//! gives no elements, text or words for any other app in front; actions are refused unless the app
//! in front is picked (opening a picked app still works), and on Windows also unless the window under
//! a click, drag or scroll point is a picked app's; file access is off.

use std::sync::Mutex;

pub struct Private { apps: Mutex<Vec<String>> }

impl Private {
    pub const fn new() -> Private { Private { apps: Mutex::new(Vec::new()) } }
    pub fn set(&self, ids: &[String]) {
        *self.apps.lock().unwrap_or_else(|e| e.into_inner()) = ids.iter().map(|s| s.trim().to_lowercase()).filter(|s| !s.is_empty()).collect();
    }
    pub fn apps(&self) -> Vec<String> { let mut v = self.apps.lock().unwrap_or_else(|e| e.into_inner()).clone(); v.sort(); v.dedup(); v }
    pub fn is_on(&self) -> bool { !self.apps.lock().unwrap_or_else(|e| e.into_inner()).is_empty() }
    /// Whether this app may be seen and acted on now (an unknown app never, while it's on).
    pub fn allows(&self, exe: Option<&str>) -> bool {
        let a = self.apps.lock().unwrap_or_else(|e| e.into_inner());
        a.is_empty() || exe.is_some_and(|e| !e.is_empty() && a.iter().any(|x| x.eq_ignore_ascii_case(e)))
    }
}

/// Blacks out what isn't shared in a BGRA picture of the screen rectangle `rect` (screen pixels, the
/// picture at full size). `wins` are the visible top-level windows, top to bottom, each with whether
/// its app is shared. The desktop and anything not covered by a shared window ends up black.
pub fn black_out(px: &mut [u8], rect: [f64; 4], wins: &[([f64; 4], bool)]) {
    let (w, h) = (rect[2].max(1.0) as usize, rect[3].max(1.0) as usize);
    let mut show = vec![false; w * h];
    for (r, ok) in wins.iter().rev() { // bottom first: the top window wins where they overlap
        // A shared window is rounded inward and a hidden one outward, so a part pixel is always black.
        let (lo, hi): (fn(f64) -> f64, fn(f64) -> f64) = if *ok { (f64::ceil, f64::floor) } else { (f64::floor, f64::ceil) };
        let x0 = (lo(r[0] - rect[0]).max(0.0) as usize).min(w);
        let y0 = (lo(r[1] - rect[1]).max(0.0) as usize).min(h);
        let x1 = (hi(r[0] + r[2] - rect[0]).max(0.0) as usize).min(w);
        let y1 = (hi(r[1] + r[3] - rect[1]).max(0.0) as usize).min(h);
        if x1 <= x0 || y1 <= y0 { continue; }
        for y in y0..y1 { show[y * w + x0..y * w + x1].fill(*ok); }
    }
    for (i, s) in show.iter().enumerate() { if !s { if let Some(p) = px.get_mut(i * 4..i * 4 + 4) { p.copy_from_slice(&[0, 0, 0, 255]); } } }
}

#[cfg(test)]
mod tests {
    use super::*;
    #[test]
    fn who_is_shared() {
        let p = Private::new();
        assert!(p.allows(Some("anything.exe")) && p.allows(None), "off: everything");
        p.set(&["Notepad.exe".into(), " ".into()]);
        assert!(p.is_on() && p.allows(Some("notepad.exe")) && !p.allows(Some("msedge.exe")) && !p.allows(None) && !p.allows(Some("")));
        assert_eq!(p.apps(), ["notepad.exe"]);
        p.set(&[]);
        assert!(!p.is_on());
    }
    #[test]
    fn covered_parts_are_black() {
        // a 4x2 screen: a shared window on the left 3 columns, an unshared one over column 2, desktop at column 3
        let mut px = vec![9u8; 4 * 2 * 4];
        black_out(&mut px, [10.0, 10.0, 4.0, 2.0], &[([12.0, 10.0, 1.0, 2.0], false), ([10.0, 10.0, 3.0, 2.0], true)]);
        let col = |x: usize| px[x * 4];
        assert_eq!((col(0), col(1), col(2), col(3)), (9, 9, 0, 0), "shared, shared, covered by an unshared window, desktop");
        // part pixels: a shared window from x 0.5 to 2.5 shows only pixel 1; one hidden over 2.2-2.4 still blacks pixel 2
        let mut px = vec![9u8; 4 * 4];
        black_out(&mut px, [0.0, 0.0, 4.0, 1.0], &[([0.5, 0.0, 2.0, 1.0], true)]);
        assert_eq!((px[0], px[4], px[8], px[12]), (0, 9, 0, 0));
    }
}
