//! Reading the words in a window from its pixels with Windows' own text recognition
//! (Windows.Media.Ocr, part of Windows 10 and 11, on this PC: nothing leaves it). The Mac helper uses
//! Apple's Vision for the same thing (Ocr.swift). Windows uses the languages the user has set up; with
//! none it can read, the list is empty, as when the Mac's reading fails.

use crate::seen::{union, Line};
use windows::Graphics::Imaging::{BitmapPixelFormat, SoftwareBitmap};
use windows::Media::Ocr::OcrEngine;
use windows::Security::Cryptography::CryptographicBuffer;

/// Lines in a BGRA picture `w`×`h`, boxes in its pixels. Runs on a thread of its own (with its own
/// COM setup) so waiting for Windows never blocks the helper's other work.
pub fn read(bgra: Vec<u8>, w: u32, h: u32) -> Vec<Line> {
    std::thread::spawn(move || {
        unsafe { let _ = windows::Win32::System::Com::CoInitializeEx(None, windows::Win32::System::Com::COINIT_MULTITHREADED); }
        match read_here(&bgra, w, h) { Ok(l) => l, Err(e) => { eprintln!("[ocr] {e}"); vec![] } }
    }).join().unwrap_or_default()
}

fn read_here(bgra: &[u8], w: u32, h: u32) -> windows::core::Result<Vec<Line>> {
    let engine = OcrEngine::TryCreateFromUserProfileLanguages()?;
    // Windows reads pictures up to MaxImageDimension a side: a bigger one is halved until it fits.
    let max = OcrEngine::MaxImageDimension().unwrap_or(10_000);
    let (mut px, mut w, mut h, mut k) = (bgra.to_vec(), w, h, 1.0f64);
    while w > max || h > max {
        let (nw, nh) = (w / 2, h / 2);
        let mut out = vec![0u8; (nw * nh * 4) as usize];
        for y in 0..nh { for x in 0..nw {
            let s = ((y * 2 * w + x * 2) * 4) as usize;
            out[((y * nw + x) * 4) as usize..][..4].copy_from_slice(&px[s..s + 4]);
        } }
        (px, w, h, k) = (out, nw, nh, k * 2.0);
    }
    // The screen's pixels come with an unused fourth byte: make it opaque.
    for p in px.chunks_exact_mut(4) { p[3] = 255; }
    let buf = CryptographicBuffer::CreateFromByteArray(&px)?;
    let bmp = SoftwareBitmap::CreateCopyFromBuffer(&buf, BitmapPixelFormat::Bgra8, w as i32, h as i32)?;
    let result = engine.RecognizeAsync(&bmp)?.get()?;
    let mut out = vec![];
    for line in result.Lines()? {
        let text = line.Text()?.to_string();
        let mut boxes = vec![];
        for word in line.Words()? {
            let r = word.BoundingRect()?;
            boxes.push([r.X as f64 * k, r.Y as f64 * k, r.Width as f64 * k, r.Height as f64 * k]);
        }
        if let Some(b) = union(&boxes) { out.push(Line { text, bbox: b }); }
    }
    Ok(out)
}
