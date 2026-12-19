//! Live screen stream: change detection, "the screen settled", the filmstrip and region signatures
//! (the Mac helper's Capture.swift, same numbers). The frames come from win/stream.rs (a capture
//! loop); everything here is plain so it is tested on any machine.
//!
//!   * a 40 x 25 tile signature per frame tells what changed and where (a tile counts when its grey
//!     level moves by more than 10)
//!   * tiles that change in most frames (a playing video) stop counting, unless a quarter of the
//!     screen changes at once; 1-2 tiles (a caret, a ticking clock) never count as movement
//!   * "screen_changed" fires when the screen starts changing, "screen_settled" once it has been
//!     still for 150 ms (with the region that moved, in picture pixels); act waits for the same signal
//!   * with live view on, a small copy of a frame is kept every 0.18 s while anything changes (30 kept)
//!   * region_sig: 12 x 12 grey means of a screen area from the newest frame

use std::sync::{Condvar, Mutex};
use std::time::{Duration, Instant};

pub const COLS: usize = 40;
pub const ROWS: usize = 25;
pub const SETTLE: Duration = Duration::from_millis(150);
pub const FILM_SIDE: u32 = 640;
const FILM_KEEP: usize = 30;

/// A frame: BGRA pixels, top row first; pixel (x, y) is screen point origin + (x, y) * to_screen.
#[derive(Clone)]
pub struct Frame { pub px: Vec<u8>, pub w: u32, pub h: u32, pub origin: (f64, f64), pub to_screen: f64 }

pub struct FilmFrame { pub at: Instant, pub frame: Frame }

#[derive(Default)]
struct Inner {
    running: bool, emit: bool, film_on: bool, max_side: u32,
    latest: Option<Frame>, seq: u64, signature: Vec<u8>,
    changed_tiles: Vec<bool>, since_settle: Vec<bool>, busy: Vec<u8>, busy_frames: u32,
    last_change: Option<Instant>, in_change: bool, film: Vec<FilmFrame>, last_film: Option<Instant>,
}

pub struct Live { inner: Mutex<Inner>, moved: Condvar, grab_ms: std::sync::atomic::AtomicU64 }

/// What a new frame means for the page.
#[derive(Debug, PartialEq)]
pub enum Note { Changed { tiles: usize }, Settled { region: Option<[f64; 4]> } }

/// Mean grey (r + 2g + b) / 4 of each tile, from a sparse sample.
pub fn signature(f: &Frame) -> Vec<u8> {
    let (w, h) = (f.w as usize, f.h as usize);
    let mut out = vec![0u8; COLS * ROWS];
    if w == 0 || h == 0 { return out; }
    for ty in 0..ROWS { for tx in 0..COLS {
        let (x0, x1) = (tx * w / COLS, ((tx + 1) * w / COLS).max(tx * w / COLS + 1).min(w));
        let (y0, y1) = (ty * h / ROWS, ((ty + 1) * h / ROWS).max(ty * h / ROWS + 1).min(h));
        let (sx, sy) = (((x1 - x0) / 4).max(1), ((y1 - y0) / 4).max(1));
        let (mut sum, mut n) = (0u32, 0u32);
        let mut y = y0;
        while y < y1 { let mut x = x0; while x < x1 {
            let i = (y * w + x) * 4;
            if let Some(p) = f.px.get(i..i + 3) { sum += (p[2] as u32 + 2 * p[1] as u32 + p[0] as u32) / 4; n += 1; }
            x += sx; } y += sy; }
        out[ty * COLS + tx] = if n > 0 { (sum / n) as u8 } else { 0 };
    } }
    out
}

/// A smaller copy (nearest pixel), longest side at most `side`.
pub fn shrink(f: &Frame, side: u32) -> Frame {
    let longest = f.w.max(f.h).max(1);
    if longest <= side { return f.clone(); }
    let k = side as f64 / longest as f64;
    let (w, h) = (((f.w as f64 * k).round() as u32).max(1), ((f.h as f64 * k).round() as u32).max(1));
    let mut px = vec![0u8; (w * h * 4) as usize];
    for y in 0..h { for x in 0..w {
        let (sx, sy) = (((x as f64 / k) as u32).min(f.w - 1), ((y as f64 / k) as u32).min(f.h - 1));
        let s = ((sy * f.w + sx) * 4) as usize;
        px[((y * w + x) * 4) as usize..][..4].copy_from_slice(&f.px[s..s + 4]);
    } }
    Frame { px, w, h, origin: f.origin, to_screen: f.to_screen * f.w as f64 / w as f64 }
}

impl Live {
    pub const fn new() -> Live { Live { inner: Mutex::new(Inner { running: false, emit: false, film_on: false, max_side: 1280, latest: None, seq: 0, signature: Vec::new(),
        changed_tiles: Vec::new(), since_settle: Vec::new(), busy: Vec::new(), busy_frames: 0, last_change: None, in_change: false, film: Vec::new(), last_film: None }), moved: Condvar::new(), grab_ms: std::sync::atomic::AtomicU64::new(0) } }
    fn g(&self) -> std::sync::MutexGuard<'_, Inner> { self.inner.lock().unwrap_or_else(|e| e.into_inner()) }

    /// watch {on, max_side, film}: returns whether a capture loop should be started now.
    pub fn watch(&self, on: bool, max_side: Option<u32>, film: Option<bool>) -> bool {
        let mut g = self.g();
        if let Some(m) = max_side { g.max_side = m.clamp(200, 4000); }
        if let Some(f) = film { g.film_on = f; if !f { g.film.clear(); } }
        g.emit = on;
        let start = on && !g.running;
        if start { g.running = true; }
        start
    }
    /// Forget every frame kept so far (private mode changed: no picture from before may come back).
    pub fn forget(&self) { let mut g = self.g(); g.latest = None; g.film.clear(); g.last_film = None; }
    pub fn stop(&self) { let mut g = self.g(); g.running = false; g.emit = false; g.latest = None; g.film.clear(); }
    pub fn running(&self) -> bool { self.g().running }
    pub fn max_side(&self) -> u32 { self.g().max_side }
    pub fn film_on(&self) -> bool { self.g().film_on }
    pub fn seq(&self) -> u64 { self.g().seq }
    /// How long the last screen picture took (the first-PC check shows it).
    pub fn set_grab_ms(&self, ms: u64) { self.grab_ms.store(ms, std::sync::atomic::Ordering::Relaxed); }
    pub fn grab_ms(&self) -> u64 { self.grab_ms.load(std::sync::atomic::Ordering::Relaxed) }

    /// A new frame from the capture loop. Returns screen_changed when the screen starts moving.
    pub fn push(&self, f: Frame, now: Instant) -> Option<Note> {
        let sig = signature(&f);
        let mut g = self.g();
        let n = sig.len();
        if g.busy.len() != n { g.busy = vec![0; n]; g.changed_tiles = vec![false; n]; g.since_settle = vec![false; n]; }
        let mut changed: Vec<usize> = if g.signature.len() == n {
            (0..n).filter(|&i| (sig[i] as i32 - g.signature[i] as i32).abs() > 10).collect()
        } else { (0..n).collect() };
        g.signature = sig;
        g.seq += 1;
        g.busy_frames += 1;
        if g.busy_frames >= 20 { g.busy_frames = 0; for b in g.busy.iter_mut() { *b /= 2; } }
        for &i in &changed { g.busy[i] = (g.busy[i] + 1).min(40); }
        let any = !changed.is_empty();
        if changed.len() <= n / 4 { changed.retain(|&i| g.busy[i] < 12); }
        let moving = changed.len() >= 3;
        let fire = moving && !g.in_change;
        for &i in &changed { g.changed_tiles[i] = true; }
        if moving { for &i in &changed { g.since_settle[i] = true; } g.last_change = Some(now); g.in_change = true; }
        let keep_film = g.film_on && any && g.last_film.is_none_or(|t| now.duration_since(t) >= Duration::from_millis(180));
        if keep_film {
            g.last_film = Some(now);
            let small = shrink(&f, FILM_SIDE);
            g.film.push(FilmFrame { at: now, frame: small });
            let extra = g.film.len().saturating_sub(FILM_KEEP);
            g.film.drain(..extra);
        }
        g.latest = Some(f);
        let emit = g.emit;
        drop(g);
        self.moved.notify_all();
        (fire && emit).then_some(Note::Changed { tiles: changed.len() })
    }

    /// Called every 50 ms: screen_settled once it has been still for 150 ms.
    pub fn tick(&self, now: Instant) -> Option<Note> {
        let mut g = self.g();
        if !(g.in_change && g.last_change.is_some_and(|t| now.duration_since(t) >= SETTLE)) { return None; }
        g.in_change = false;
        let tiles = std::mem::replace(&mut g.since_settle, vec![false; COLS * ROWS]);
        let region = g.latest.as_ref().and_then(|f| region(&tiles, f.w, f.h));
        let emit = g.emit;
        drop(g);
        self.moved.notify_all();
        emit.then_some(Note::Settled { region })
    }

    /// Blocks until the screen has been still for 150 ms or the time is up (act's settle). Returns
    /// the milliseconds waited. Without a stream: None (the caller waits a fixed time).
    ///
    /// Unlike the Mac's stream (a frame arrives the moment something changes), this one takes a
    /// picture every ~100 ms, so "still" is judged only once two newer frames have come in: the second
    /// was taken wholly after the input, so a change it caused is seen.
    pub fn wait_settled(&self, timeout: Duration, abort: &dyn Fn() -> bool) -> Option<u64> {
        let t0 = Instant::now();
        let mut g = self.g();
        if !g.running { return None; }
        let seq0 = g.seq;
        while t0.elapsed() < timeout && !abort() {
            // No frame at all for 400 ms (a locked screen, a failing capture): the caller's fixed pause.
            if g.seq == seq0 && t0.elapsed() >= Duration::from_millis(400) { return None; }
            let fresh = g.seq >= seq0 + 2;
            if fresh && g.last_change.is_none_or(|t| t.elapsed() >= SETTLE) { break; }
            g = self.moved.wait_timeout(g, Duration::from_millis(15)).map(|r| r.0).unwrap_or_else(|e| e.into_inner().0);
        }
        Some(t0.elapsed().as_millis() as u64)
    }

    /// The box of the tiles changed since the last call, in screen pixels [x0, y0, x1, y1] (the
    /// caller turns it into its own picture's pixels: the stream's size can differ from the look's).
    pub fn take_changed_region(&self) -> Option<[f64; 4]> {
        let mut g = self.g();
        let tiles = std::mem::replace(&mut g.changed_tiles, vec![false; COLS * ROWS]);
        let f = g.latest.as_ref()?;
        let r = region(&tiles, f.w, f.h)?;
        let k = f.to_screen;
        Some([f.origin.0 + r[0] * k, f.origin.1 + r[1] * k, f.origin.0 + r[2] * k, f.origin.1 + r[3] * k])
    }

    /// Up to `n` earlier moments from the last `within`, oldest first, spread over that time; the
    /// newest 120 ms are left out (the look itself shows "now").
    pub fn film(&self, n: usize, within: Duration, now: Instant) -> Vec<(u64, Frame)> {
        let g = self.g();
        let c: Vec<&FilmFrame> = g.film.iter().filter(|f| { let a = now.duration_since(f.at); a >= Duration::from_millis(120) && a <= within }).collect();
        if n == 0 || c.is_empty() { return vec![]; }
        let pick: Vec<&FilmFrame> = if c.len() <= n { c } else { (0..n).map(|i| c[i * (c.len() - 1) / (n - 1).max(1)]).collect() };
        pick.into_iter().map(|f| (now.duration_since(f.at).as_millis() as u64, f.frame.clone())).collect()
    }

    /// 12 x 12 grey means of a screen area (screen pixels) from the newest frame.
    pub fn region_sig(&self, r: [f64; 4]) -> Option<Vec<i64>> {
        let g = self.g();
        let f = g.latest.as_ref()?;
        let k = f.to_screen;
        let x0 = ((r[0] - f.origin.0) / k).floor() as i64; let y0 = ((r[1] - f.origin.1) / k).floor() as i64;
        let x1 = ((r[0] + r[2] - f.origin.0) / k).ceil() as i64; let y1 = ((r[1] + r[3] - f.origin.1) / k).ceil() as i64;
        let (cx0, cy0, cx1, cy1) = (x0.max(0), y0.max(0), x1.min(f.w as i64), y1.min(f.h as i64));
        if cx1 - cx0 < 2 || cy1 - cy0 < 2 { return None; }
        let n = 12i64;
        let mut out = vec![0i64; (n * n) as usize];
        for gy in 0..n { for gx in 0..n {
            let (ax, bx) = (cx0 + (cx1 - cx0) * gx / n, cx0 + (cx1 - cx0) * (gx + 1) / n);
            let (ay, by) = (cy0 + (cy1 - cy0) * gy / n, cy0 + (cy1 - cy0) * (gy + 1) / n);
            let (mut sum, mut cnt) = (0i64, 0i64);
            let mut yy = ay;
            while yy < by.max(ay + 1) { let mut xx = ax; while xx < bx.max(ax + 1) {
                let i = ((yy * f.w as i64 + xx) * 4) as usize;
                if let Some(p) = f.px.get(i..i + 3) { sum += (p[2] as i64 + 2 * p[1] as i64 + p[0] as i64) / 4; cnt += 1; }
                xx += ((bx - ax) / 4).max(1); } yy += ((by - ay) / 4).max(1); }
            out[(gy * n + gx) as usize] = if cnt > 0 { sum / cnt } else { 0 };
        } }
        Some(out)
    }
}

fn region(tiles: &[bool], w: u32, h: u32) -> Option<[f64; 4]> {
    let on: Vec<usize> = tiles.iter().enumerate().filter(|(_, &t)| t).map(|(i, _)| i).collect();
    if on.is_empty() || w == 0 { return None; }
    let (tw, th) = (w as f64 / COLS as f64, h as f64 / ROWS as f64);
    let xs = on.iter().map(|i| i % COLS); let ys = on.iter().map(|i| i / COLS);
    let (x0, x1) = (xs.clone().min()?, xs.max()?); let (y0, y1) = (ys.clone().min()?, ys.max()?);
    Some([(x0 as f64 * tw).round(), (y0 as f64 * th).round(), ((x1 + 1) as f64 * tw).round(), ((y1 + 1) as f64 * th).round()])
}

#[cfg(test)]
mod tests {
    use super::*;
    fn frame(w: u32, h: u32, paint: &dyn Fn(u32, u32) -> u8) -> Frame {
        let mut px = vec![0u8; (w * h * 4) as usize];
        for y in 0..h { for x in 0..w { let v = paint(x, y); px[((y * w + x) * 4) as usize..][..4].copy_from_slice(&[v, v, v, 255]); } }
        Frame { px, w, h, origin: (0.0, 0.0), to_screen: 1.0 }
    }

    #[test]
    fn changes_settles_and_regions() {
        let l = Live::new();
        assert!(l.watch(true, Some(400), Some(true)), "first watch starts the loop");
        assert!(!l.watch(true, None, None), "already running");
        let t = Instant::now();
        let blank = frame(400, 250, &|_, _| 20);
        assert_eq!(l.push(blank.clone(), t), Some(Note::Changed { tiles: 1000 }), "the first frame is all new");
        assert!(l.tick(t + Duration::from_millis(100)).is_none(), "not still long enough");
        assert!(matches!(l.tick(t + Duration::from_millis(160)), Some(Note::Settled { .. })));
        let _ = l.take_changed_region();
        // a 2-tile change (a caret) is not movement
        let caret = frame(400, 250, &|x, y| if x < 20 && y < 10 { 200 } else { 20 });
        assert_eq!(l.push(caret, t + Duration::from_millis(300)), None);
        // a window opening in the middle is
        let win = frame(400, 250, &|x, y| if (100..300).contains(&x) && (50..150).contains(&y) { 230 } else if x < 20 && y < 10 { 200 } else { 20 });
        assert_eq!(l.push(win, t + Duration::from_millis(400)), Some(Note::Changed { tiles: 200 }), "20 x 10 tiles of 10 px");
        match l.tick(t + Duration::from_millis(600)) { Some(Note::Settled { region }) => assert_eq!(region, Some([100.0, 50.0, 300.0, 150.0])), x => panic!("{x:?}") }
        assert!(l.region_sig([100.0, 50.0, 200.0, 100.0]).unwrap().iter().all(|&v| v == 230));
        assert!(l.region_sig([0.0, 0.0, 1.0, 1.0]).is_none(), "too small");
    }

    #[test]
    fn a_playing_video_stops_counting() {
        let l = Live::new();
        l.watch(true, None, None);
        let t = Instant::now();
        let mut fired = 0;
        for i in 0..40u32 {
            // a "video" in one corner (8 tiles) flickering every frame
            let f = frame(400, 250, &|x, y| if x < 40 && y < 40 { if i % 2 == 0 { 200 } else { 30 } } else { 20 });
            if l.push(f, t + Duration::from_millis(i as u64 * 100)).is_some() { fired += 1; }
            l.tick(t + Duration::from_millis(i as u64 * 100 + 60));
        }
        assert!(fired <= 3, "the video kept counting as change: {fired}");
    }

    #[test]
    fn act_waits_for_a_late_change() {
        // A quiet screen; 80 ms after the "click" a window opens. The wait must last until that has
        // settled, not stop because the last change was long ago.
        let l = std::sync::Arc::new(Live::new());
        l.watch(true, None, None);
        let quiet = frame(400, 250, &|_, _| 20);
        l.push(quiet.clone(), Instant::now() - Duration::from_secs(2));
        l.tick(Instant::now());
        let l2 = l.clone();
        let feeder = std::thread::spawn(move || {
            let t = Instant::now();
            for i in 0..12u64 {
                std::thread::sleep(Duration::from_millis(100).saturating_sub(t.elapsed().saturating_sub(Duration::from_millis(i * 100))));
                let open = t.elapsed() >= Duration::from_millis(80);
                let f = frame(400, 250, &|x, y| if open && (100..300).contains(&x) && (50..150).contains(&y) { 230 } else { 20 });
                l2.push(f, Instant::now());
                l2.tick(Instant::now());
            }
        });
        let t0 = Instant::now();
        let waited = l.wait_settled(Duration::from_millis(1500), &|| false).unwrap();
        feeder.join().unwrap();
        assert!(waited >= 250, "returned before the change settled: {waited} ms ({:?})", t0.elapsed());
        assert!(waited < 1500, "never settled: {waited} ms");
    }

    #[test]
    fn no_frames_means_a_fixed_pause() {
        let l = Live::new();
        l.watch(true, None, None);
        let t = Instant::now();
        assert_eq!(l.wait_settled(Duration::from_millis(1500), &|| false), None);
        assert!(t.elapsed() < Duration::from_millis(700), "{:?}", t.elapsed());
    }

    #[test]
    fn filmstrip() {
        let l = Live::new();
        l.watch(true, None, Some(true));
        let t = Instant::now();
        for i in 0..20u64 { l.push(frame(1280, 800, &|x, _| ((x as u64 + i * 7) % 255) as u8), t + Duration::from_millis(i * 200)); }
        let now = t + Duration::from_millis(19 * 200);
        let f = l.film(3, Duration::from_millis(3000), now);
        assert_eq!(f.len(), 3);
        assert!(f[0].0 > f[2].0 && f[2].0 >= 120 && f[0].0 <= 3000, "oldest first, none newer than 120 ms: {:?}", f.iter().map(|x| x.0).collect::<Vec<_>>());
        assert_eq!((f[0].1.w, f[0].1.h), (640, 400));
        l.forget();
        assert!(l.film(3, Duration::from_millis(3000), now).is_empty() && l.region_sig([0.0, 0.0, 100.0, 100.0]).is_none(), "forgotten");
        l.push(frame(1280, 800, &|_, _| 1), now);
        l.watch(true, None, Some(false));
        assert!(l.film(3, Duration::from_millis(3000), now + Duration::from_millis(500)).is_empty(), "off clears it");
    }
}
