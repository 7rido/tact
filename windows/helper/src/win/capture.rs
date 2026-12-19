//! Screen pictures with GDI (BitBlt from the screen). Simple and available on every Windows 10/11.
//! Later: Windows.Graphics.Capture for a live stream (change detection, live view) and for windows
//! that GDI draws black (some video and games).

use base64::Engine;
use image::codecs::jpeg::JpegEncoder;
use image::{imageops::FilterType, RgbImage};
use windows::Win32::Foundation::*;
use windows::Win32::Graphics::Gdi::*;

pub struct Monitor { pub id: isize, pub rect: [f64; 4], pub primary: bool }

/// The monitor holding most of that window (else the main one).
pub fn monitor_for(hwnd: Option<HWND>) -> Monitor {
    unsafe {
        let h = match hwnd { Some(w) => MonitorFromWindow(w, MONITOR_DEFAULTTOPRIMARY), None => MonitorFromPoint(POINT::default(), MONITOR_DEFAULTTOPRIMARY) };
        let mut mi = MONITORINFO { cbSize: std::mem::size_of::<MONITORINFO>() as u32, ..Default::default() };
        let _ = GetMonitorInfoW(h, &mut mi);
        let r = mi.rcMonitor;
        Monitor { id: h.0 as isize, rect: [r.left as f64, r.top as f64, (r.right - r.left) as f64, (r.bottom - r.top) as f64], primary: mi.dwFlags & 1 == 1 }
    }
}

pub struct Shot { pub path: Option<String>, pub b64: Option<String>, pub width: u32, pub height: u32, pub to_screen: f64 }

fn frames_dir() -> std::path::PathBuf {
    let d = std::env::temp_dir().join("antdrive-frames");
    let _ = std::fs::create_dir_all(&d);
    d
}

/// The pixels of `rect` (screen pixels) at full size, top row first, 4 bytes each (blue, green, red, -).
/// With `hide` (private mode on), what isn't shared comes out black: the windows are listed right
/// before and right after the picture and both lists black out, so a window that appeared or moved
/// meanwhile is covered too.
pub fn pixels(rect: [f64; 4], hide: Option<&crate::privacy::Private>) -> Result<(Vec<u8>, u32, u32), String> {
    let (x, y, w, h) = (rect[0] as i32, rect[1] as i32, rect[2].max(1.0) as i32, rect[3].max(1.0) as i32);
    let before = hide.map(super::stacked_windows);
    unsafe {
        let screen = GetDC(None);
        if screen.is_invalid() { return Err("couldn't reach the screen".into()); }
        let mem = CreateCompatibleDC(Some(screen));
        let bmp = CreateCompatibleBitmap(screen, w, h);
        let old = SelectObject(mem, bmp.into());
        let ok = BitBlt(mem, 0, 0, w, h, Some(screen), x, y, SRCCOPY | CAPTUREBLT).is_ok();
        let mut bi = BITMAPINFO { bmiHeader: BITMAPINFOHEADER {
            biSize: std::mem::size_of::<BITMAPINFOHEADER>() as u32, biWidth: w, biHeight: -h, biPlanes: 1, biBitCount: 32,
            biCompression: BI_RGB.0, ..Default::default() }, ..Default::default() };
        let mut buf = vec![0u8; (w * h * 4) as usize];
        let lines = GetDIBits(mem, bmp, 0, h as u32, Some(buf.as_mut_ptr() as *mut _), &mut bi, DIB_RGB_COLORS);
        SelectObject(mem, old);
        let _ = DeleteObject(bmp.into());
        let _ = DeleteDC(mem);
        ReleaseDC(None, screen);
        if !ok || lines == 0 { return Err("the screen picture failed (is the PC locked?)".into()); }
        if let (Some(p), Some(b)) = (hide, before) {
            let area = [x as f64, y as f64, w as f64, h as f64];
            crate::privacy::black_out(&mut buf, area, &b);
            crate::privacy::black_out(&mut buf, area, &super::stacked_windows(p));
        }
        Ok((buf, w as u32, h as u32))
    }
}

/// The pixels of `rect` scaled straight to `w`×`h` (live stream frames: cheaper than full size).
pub fn pixels_scaled(rect: [f64; 4], w: u32, h: u32) -> Result<Vec<u8>, String> {
    let (x, y, sw, sh) = (rect[0] as i32, rect[1] as i32, rect[2].max(1.0) as i32, rect[3].max(1.0) as i32);
    let (w, h) = (w.max(1) as i32, h.max(1) as i32);
    unsafe {
        let screen = GetDC(None);
        if screen.is_invalid() { return Err("couldn't reach the screen".into()); }
        let mem = CreateCompatibleDC(Some(screen));
        let bmp = CreateCompatibleBitmap(screen, w, h);
        let old = SelectObject(mem, bmp.into());
        SetStretchBltMode(mem, HALFTONE);
        let ok = StretchBlt(mem, 0, 0, w, h, Some(screen), x, y, sw, sh, SRCCOPY | CAPTUREBLT).as_bool();
        let mut bi = BITMAPINFO { bmiHeader: BITMAPINFOHEADER {
            biSize: std::mem::size_of::<BITMAPINFOHEADER>() as u32, biWidth: w, biHeight: -h, biPlanes: 1, biBitCount: 32,
            biCompression: BI_RGB.0, ..Default::default() }, ..Default::default() };
        let mut buf = vec![0u8; (w * h * 4) as usize];
        let lines = GetDIBits(mem, bmp, 0, h as u32, Some(buf.as_mut_ptr() as *mut _), &mut bi, DIB_RGB_COLORS);
        SelectObject(mem, old);
        let _ = DeleteObject(bmp.into());
        let _ = DeleteDC(mem);
        ReleaseDC(None, screen);
        if !ok || lines == 0 { return Err("the screen picture failed".into()); }
        Ok(buf)
    }
}

/// Small BGRA frames (the filmstrip) as JPEG files.
pub fn save_jpeg(px: &[u8], w: u32, h: u32, name: &str) -> Result<String, String> {
    let mut rgb = Vec::with_capacity((w * h * 3) as usize);
    for p in px.chunks_exact(4) { rgb.extend_from_slice(&[p[2], p[1], p[0]]); }
    let img = RgbImage::from_raw(w, h, rgb).ok_or("bad picture size")?;
    let mut jpeg = vec![];
    JpegEncoder::new_with_quality(&mut jpeg, 60).encode_image(&img).map_err(|e| format!("jpeg: {e}"))?;
    let p = frames_dir().join(name);
    std::fs::write(&p, &jpeg).map_err(|e| format!("couldn't save the picture: {e}"))?;
    Ok(p.to_string_lossy().replace('\\', "/"))
}

/// A picture of `rect` (screen pixels), scaled so its longest side is at most `max_side`, as JPEG.
pub fn grab(rect: [f64; 4], max_side: u32, frame_id: u64, inline: bool, hide: Option<&crate::privacy::Private>) -> Result<Shot, String> {
    let (w, h) = (rect[2].max(1.0) as i32, rect[3].max(1.0) as i32);
    let rgb = {
        let (buf, _, _) = pixels(rect, hide)?;
        // BGRA -> RGB
        let mut rgb = Vec::with_capacity((w * h * 3) as usize);
        for px in buf.chunks_exact(4) { rgb.extend_from_slice(&[px[2], px[1], px[0]]); }
        RgbImage::from_raw(w as u32, h as u32, rgb).ok_or("bad picture size")?
    };
    let longest = w.max(h) as u32;
    let img = if max_side > 0 && longest > max_side {
        let k = max_side as f64 / longest as f64;
        image::imageops::resize(&rgb, ((w as f64 * k).round() as u32).max(1), ((h as f64 * k).round() as u32).max(1), FilterType::Triangle)
    } else { rgb };
    let mut jpeg = vec![];
    JpegEncoder::new_with_quality(&mut jpeg, 70).encode_image(&img).map_err(|e| format!("jpeg: {e}"))?;
    let to_screen = w as f64 / img.width() as f64;
    let (path, b64) = if inline { (None, Some(base64::engine::general_purpose::STANDARD.encode(&jpeg))) } else {
        let dir = frames_dir();
        if frame_id > 5 { let _ = std::fs::remove_file(dir.join(format!("frame-{}.jpg", frame_id - 5))); }
        let name = if frame_id == 0 { format!("zoom-{}.jpg", crate::out::now_ms()) } else { format!("frame-{frame_id}.jpg") };
        let p = dir.join(name);
        std::fs::write(&p, &jpeg).map_err(|e| format!("couldn't save the picture: {e}"))?;
        (Some(p.to_string_lossy().replace('\\', "/")), None)
    };
    Ok(Shot { path, b64, width: img.width(), height: img.height(), to_screen })
}
