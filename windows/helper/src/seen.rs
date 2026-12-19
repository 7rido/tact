//! Words read off the screen ("seen": s1, s2, ...), put in the Mac helper's order (Ocr.swift): rows
//! top to bottom (a row is 1/60 of the picture's height), left to right in a row, at most 140 lines.
//! The reading itself is Windows' own (win/ocr.rs); this part is plain so it is tested everywhere.

use serde_json::{json, Value};

/// A line: its text and its box in picture pixels [x, y, w, h].
pub struct Line { pub text: String, pub bbox: [f64; 4] }

/// The box around several boxes (Windows gives a line's words, each with its own box).
pub fn union(boxes: &[[f64; 4]]) -> Option<[f64; 4]> {
    let mut it = boxes.iter();
    let f = it.next()?;
    let (mut x0, mut y0, mut x1, mut y1) = (f[0], f[1], f[0] + f[2], f[1] + f[3]);
    for b in it { x0 = x0.min(b[0]); y0 = y0.min(b[1]); x1 = x1.max(b[0] + b[2]); y1 = y1.max(b[1] + b[3]); }
    Some([x0, y0, x1 - x0, y1 - y0])
}

/// `lines` in a picture `h` pixels high whose pixel (0,0) is at screen `origin` and whose pixels are
/// `to_screen` screen pixels each -> the observation's "seen" list.
pub fn list(mut lines: Vec<Line>, h: f64, origin: (f64, f64), to_screen: f64) -> Vec<Value> {
    lines.retain(|l| !l.text.trim().is_empty());
    let row = |l: &Line| (l.bbox[1] / h.max(1.0) * 60.0).floor() as i64;
    lines.sort_by(|a, b| row(a).cmp(&row(b)).then(a.bbox[0].total_cmp(&b.bbox[0])));
    let r = |v: f64| (v * 10.0).round() / 10.0;
    lines.into_iter().take(140).enumerate().map(|(i, l)| json!({
        "id": format!("s{}", i + 1), "text": l.text.trim(),
        "frame": [r(origin.0 + l.bbox[0] * to_screen), r(origin.1 + l.bbox[1] * to_screen), r(l.bbox[2] * to_screen), r(l.bbox[3] * to_screen)],
    })).collect()
}

#[cfg(test)]
mod tests {
    use super::*;
    #[test]
    fn order_ids_and_frames() {
        let l = |t: &str, b: [f64; 4]| Line { text: t.into(), bbox: b };
        // "Save" sits a little lower than "File" but in the same 1/60 row: left to right wins.
        let s = list(vec![l("Save", [300.0, 12.0, 40.0, 14.0]), l("  ", [0.0, 0.0, 1.0, 1.0]), l("Total 42", [10.0, 400.0, 80.0, 14.0]), l("File", [10.0, 10.0, 30.0, 14.0])],
            600.0, (100.0, 50.0), 1.0);
        let texts: Vec<&str> = s.iter().map(|v| v["text"].as_str().unwrap()).collect();
        assert_eq!(texts, ["File", "Save", "Total 42"]);
        assert_eq!(s[0]["id"], json!("s1"));
        assert_eq!(s[1]["frame"], json!([400.0, 62.0, 40.0, 14.0]));
        assert_eq!(union(&[[10.0, 10.0, 20.0, 10.0], [40.0, 8.0, 10.0, 14.0]]), Some([10.0, 8.0, 40.0, 14.0]));
        let many: Vec<Line> = (0..200).map(|i| l("w", [0.0, i as f64, 5.0, 5.0])).collect();
        assert_eq!(list(many, 600.0, (0.0, 0.0), 1.0).len(), 140);
    }
}
