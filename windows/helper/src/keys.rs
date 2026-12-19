//! Key names, the same words the Mac helper takes ("cmd+shift+t", "Return", "pagedown"), and the
//! safety rules that go with them on Windows.
//!
//! The Tact page and its planner were written for the Mac. They say `cmd` where a PC says Ctrl, and
//! the page's "ask first" rules (send, delete, pay) look for Mac shortcuts such as cmd+enter. So:
//!   * `cmd`/`command`/`meta`/`super` mean Ctrl here (cmd+c copies, cmd+enter sends in most apps).
//!     The page saw "cmd+enter" and asked first, and Ctrl+Enter is what then happens.
//!   * A shortcut written with `ctrl` directly, that sends or deletes on Windows, is refused here:
//!     the page's rules don't know it, so it could slip past them. The planner is told to write it
//!     the Mac way, where the page catches it.
//!   * Shift+Delete deletes for good in File Explorer (no Recycle Bin): always refused.
//!   * `win` is the Windows key (Start menu, Win+R...). Only a few harmless uses are let through.

#[derive(Debug, Clone, Copy, PartialEq, Eq, Default)]
pub struct Mods { pub ctrl: bool, pub shift: bool, pub alt: bool, pub win: bool }

#[derive(Debug, Clone, PartialEq, Eq)]
pub struct Combo { pub mods: Mods, pub key: Option<String>, pub wrote_ctrl: bool }

/// Splits "cmd+shift+t" into modifiers and the key (lower-cased canonical name).
pub fn parse(text: &str) -> Result<Combo, String> {
    let mut mods = Mods::default();
    let mut key = None;
    let mut wrote_ctrl = false;
    let parts: Vec<&str> = text.split('+').map(str::trim).collect();
    // "cmd++" (plus key) comes out as ["cmd", "", ""].
    let mut parts: Vec<String> = parts.iter().filter(|p| !p.is_empty()).map(|p| p.to_lowercase()).collect();
    if text.ends_with("++") || text == "+" { parts.push("plus".into()); }
    for (i, p) in parts.iter().enumerate() {
        let last = i + 1 == parts.len();
        match p.as_str() {
            "cmd" | "command" | "meta" | "super" => mods.ctrl = true,
            "ctrl" | "control" => { mods.ctrl = true; wrote_ctrl = true; }
            "shift" => mods.shift = true,
            "alt" | "option" | "opt" => mods.alt = true,
            "win" | "windows" => mods.win = true,
            "fn" => {}
            k if last => key = Some(canonical(k).to_string()),
            k => return Err(format!("\"{k}\" isn't a modifier key")),
        }
    }
    Ok(Combo { mods, key, wrote_ctrl })
}

pub fn canonical(k: &str) -> &str {
    match k {
        "return" | "enter" | "kp_enter" => "return",
        "escape" | "esc" => "escape",
        "backspace" | "back_space" | "delete" => "backspace", // the Mac's Delete key is Backspace
        "forward_delete" | "forwarddelete" | "del" => "forward_delete",
        "page_up" | "pageup" | "prior" => "pageup",
        "page_down" | "pagedown" | "next" => "pagedown",
        "space" | "spacebar" => "space",
        "arrowup" | "up" => "up",
        "arrowdown" | "down" => "down",
        "arrowleft" | "left" => "left",
        "arrowright" | "right" => "right",
        other => other,
    }
}

/// Why a key may not be pressed on this PC, if it may not.
pub fn refuse(c: &Combo) -> Option<String> {
    let k = c.key.as_deref().unwrap_or("");
    let m = c.mods;
    // Permanent delete (skips the Recycle Bin) in File Explorer and others.
    if m.shift && !m.ctrl && !m.alt && k == "forward_delete" {
        return Some("shift+delete deletes for good on Windows; Tact never presses it. Use delete (to the Recycle Bin), which asks first".into());
    }
    if c.wrote_ctrl {
        // Sends or deletes in common Windows apps (Outlook ctrl+enter / alt+s, Teams/Slack ctrl+enter, Gmail ctrl+enter).
        let sendish = matches!(k, "return" | "backspace" | "forward_delete" | "d");
        if sendish {
            return Some(format!("on this PC write that shortcut with cmd (cmd+{k}), so Tact can ask first: it may send or delete"));
        }
    }
    if m.alt && !m.ctrl && k == "s" {
        return Some("alt+s sends in Outlook; Tact doesn't press it. Click Send instead (it asks first)".into());
    }
    if m.alt && k == "f4" {
        return Some("alt+f4 closes the app (and can shut the PC down from the desktop); say what to close instead".into());
    }
    if m.win {
        // Win+R (Run box), Win+X (power menu) and the like reach the whole system.
        let allowed = matches!(k, "d" | "e" | "up" | "down" | "left" | "right" | "tab" | "" | "s");
        if !allowed { return Some(format!("the Windows key with {k} isn't something Tact presses")); }
    }
    if m.ctrl && m.alt && k == "forward_delete" { return Some("ctrl+alt+delete can't be pressed by an app".into()); }
    None
}

#[cfg(test)]
mod tests {
    use super::*;
    #[test]
    fn cmd_is_ctrl() {
        let c = parse("cmd+shift+T").unwrap();
        assert!(c.mods.ctrl && c.mods.shift && !c.wrote_ctrl);
        assert_eq!(c.key.as_deref(), Some("t"));
        assert!(refuse(&c).is_none());
    }
    #[test]
    fn mac_send_shortcut_goes_through_page_gate() {
        // The page asked first for cmd+enter; here it is Ctrl+Enter and allowed.
        assert!(refuse(&parse("cmd+enter").unwrap()).is_none());
        // Written with ctrl, the page never saw a send shortcut: refused.
        assert!(refuse(&parse("ctrl+enter").unwrap()).is_some());
        assert!(refuse(&parse("ctrl+Return").unwrap()).is_some());
    }
    #[test]
    fn dangerous() {
        assert!(refuse(&parse("shift+del").unwrap()).is_some());
        assert!(refuse(&parse("shift+forward_delete").unwrap()).is_some());
        assert!(refuse(&parse("alt+s").unwrap()).is_some());
        assert!(refuse(&parse("alt+F4").unwrap()).is_some());
        assert!(refuse(&parse("win+r").unwrap()).is_some());
        assert!(refuse(&parse("win+x").unwrap()).is_some());
        assert!(refuse(&parse("win+d").unwrap()).is_none());
        assert!(refuse(&parse("cmd+c").unwrap()).is_none());
        assert!(refuse(&parse("Return").unwrap()).is_none());
        assert!(refuse(&parse("ctrl+c").unwrap()).is_none());
    }
    #[test]
    fn plus_and_bad() {
        assert_eq!(parse("cmd++").unwrap().key.as_deref(), Some("plus"));
        assert!(parse("foo+a").is_err());
        assert_eq!(parse("Delete").unwrap().key.as_deref(), Some("backspace"));
    }
}
