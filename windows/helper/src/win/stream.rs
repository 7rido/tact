//! The live screen stream on Windows: a capture loop feeding live.rs (the Mac's Capture.swift logic).
//! About 10 frames a second of the screen holding the window in front, scaled straight to the size
//! the model sees (StretchBlt), with Tact's own windows left out (they are excluded from capture) and,
//! in private mode, every unpicked app's windows black. Events go out as on the Mac: screen_changed,
//! screen_settled.

use crate::live::{Frame, Note};
use crate::State;
use serde_json::json;
use std::sync::Arc;
use std::time::{Duration, Instant};

pub fn start(state: Arc<State>) {
    std::thread::spawn(move || {
        let mut next_frame = Instant::now();
        while state.live.running() {
            let now = Instant::now();
            if now >= next_frame {
                next_frame = now + Duration::from_millis(100);
                let t = Instant::now();
                let got = grab(&state);
                state.live.set_grab_ms(t.elapsed().as_millis() as u64);
                if let Some(f) = got {
                    if let Some(Note::Changed { tiles }) = state.live.push(f, Instant::now()) { crate::out::event("screen_changed", json!({ "tiles": tiles })); }
                }
            }
            if let Some(Note::Settled { region }) = state.live.tick(Instant::now()) {
                crate::out::event("screen_settled", json!({ "changed_region": region }));
            }
            std::thread::sleep(Duration::from_millis(25));
        }
    });
}

fn grab(state: &State) -> Option<Frame> {
    let mon = super::capture::monitor_for(super::front().map(|f| f.hwnd));
    let r = mon.rect;
    let side = state.live.max_side() as f64;
    let k = (side / r[2].max(r[3]).max(1.0)).min(1.0);
    let (w, h) = (((r[2] * k).round() as u32).max(1), ((r[3] * k).round() as u32).max(1));
    // Private mode: windows listed before and after the picture (both black out), and a frame taken
    // while the picked apps changed is dropped.
    let picked = state.private.apps();
    let before = state.private.is_on().then(|| super::stacked_windows(&state.private));
    let mut px = super::capture::pixels_scaled(r, w, h).ok()?;
    if state.private.apps() != picked { return None; }
    if let Some(before) = before {
        let after = super::stacked_windows(&state.private);
        for list in [before, after] {
            // the windows' rectangles in this small picture's pixels
            let wins: Vec<([f64; 4], bool)> = list.into_iter().map(|(b, ok)| {
                let s = [(b[0] - r[0]) * k, (b[1] - r[1]) * k, b[2] * k, b[3] * k];
                // scaling blends neighbouring pixels: a shared window loses a pixel all round
                if ok { ([s[0] + 1.0, s[1] + 1.0, (s[2] - 2.0).max(0.0), (s[3] - 2.0).max(0.0)], ok) } else { (s, ok) }
            }).collect();
            crate::privacy::black_out(&mut px, [0.0, 0.0, w as f64, h as f64], &wins);
        }
    } else if state.private.is_on() { return None; }
    Some(Frame { px, w, h, origin: (r[0], r[1]), to_screen: 1.0 / k })
}
