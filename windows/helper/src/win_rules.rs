//! Platform-neutral rules for the Windows helper, kept apart so they run in tests on any system.

/// open_url takes web addresses only. On Windows, ShellExecute runs whatever it is given (a .exe,
/// a .bat, a "ms-settings:" link), so anything else is refused here.
pub fn check_url(u: &str) -> Result<(), String> {
    let lower = u.trim().to_lowercase();
    let ok = (lower.starts_with("https://") || lower.starts_with("http://"))
        && !u.chars().any(|c| c.is_control() || c == '"' || c == ' ');
    if ok { Ok(()) } else { Err("only http(s) web addresses can be opened on Windows (local pages aren't yet)".into()) }
}

/// The page's planner was written for the Mac and names Mac apps. Each maps to what a PC has.
/// Returns (display name, what to start).
pub fn app_alias(name: &str) -> (String, String) {
    let n = name.trim().trim_end_matches(".app");
    let pick = |d: &str, run: &str| (d.to_string(), run.to_string());
    match n.to_lowercase().as_str() {
        "safari" | "browser" | "web browser" | "microsoft edge" | "edge" => pick("Microsoft Edge", "msedge"),
        "google chrome" | "chrome" => pick("Google Chrome", "chrome"),
        "firefox" | "mozilla firefox" => pick("Firefox", "firefox"),
        "finder" | "file explorer" | "explorer" | "files" => pick("File Explorer", "explorer"),
        "textedit" | "notepad" | "text editor" => pick("Notepad", "notepad"),
        "calculator" => pick("Calculator", "calc"),
        "mail" | "outlook" | "microsoft outlook" => pick("Outlook", "outlook"),
        "system settings" | "system preferences" | "settings" => pick("Settings", "ms-settings:"),
        "preview" | "photos" => pick("Photos", "ms-photos:"),
        "word" | "microsoft word" | "pages" => pick("Word", "winword"),
        "excel" | "microsoft excel" | "numbers" => pick("Excel", "excel"),
        "powerpoint" | "microsoft powerpoint" | "keynote" => pick("PowerPoint", "powerpnt"),
        "paint" => pick("Paint", "mspaint"),
        _ => (n.to_string(), n.to_string()),
    }
}

/// The name an app is reported by (observe's app, a show-me-once click's app), from its program
/// file. A name here must lead back to the same app through open_app (app_alias above): a lesson
/// replays its clicks after opening the app by this name.
pub fn friendly(file: &str) -> String {
    let base = file.trim_end_matches(".exe").trim_end_matches(".EXE");
    match base.to_lowercase().as_str() {
        "msedge" => "Microsoft Edge".into(), "chrome" => "Google Chrome".into(), "firefox" => "Firefox".into(),
        "explorer" => "File Explorer".into(), "notepad" => "Notepad".into(), "olk" | "outlook" => "Outlook".into(),
        "winword" => "Word".into(), "excel" => "Excel".into(), "powerpnt" => "PowerPoint".into(),
        // Store apps report their own programs (CalculatorApp.exe...): their Start menu names
        "calculatorapp" | "calc" => "Calculator".into(), "systemsettings" => "Settings".into(), "mspaint" => "Paint".into(),
        "photos" | "microsoft.photos" => "Photos".into(),
        "applicationframehost" => "App".into(), "tact" => "Tact".into(),
        _ => base.to_string(),
    }
}

/// Targets of the table above: started as they are (Windows' own apps and links).
pub fn is_known_alias(run: &str) -> bool {
    ["msedge", "chrome", "firefox", "explorer", "notepad", "calc", "outlook", "ms-settings:", "ms-photos:", "winword", "excel", "powerpnt", "mspaint"].contains(&run)
}

/// What may be started by name: letters, digits, spaces, dots, dashes, and the few "x:" links above.
/// Never a path, never arguments, never a script.
pub fn startable(run: &str) -> bool {
    if ["ms-settings:", "ms-photos:"].contains(&run) { return true; }
    let lower = run.to_lowercase();
    !run.is_empty() && run.len() <= 60
        && run.chars().all(|c| c.is_alphanumeric() || " .-_".contains(c))
        && ![".bat", ".cmd", ".ps1", ".vbs", ".js", ".msi", ".scr", ".com", ".lnk"].iter().any(|x| lower.ends_with(x))
        && !["cmd", "powershell", "pwsh", "wscript", "cscript", "mshta", "regedit", "rundll32", "reg", "msiexec", "wt", "bash", "wsl", "logoff", "shutdown", "tsdiscon", "format", "diskpart", "bcdedit", "taskkill", "del", "rd", "erase", "cipher", "sdelete", "vssadmin", "wmic", "schtasks", "net", "netsh", "sc", "takeown", "icacls"]
            .contains(&lower.trim_end_matches(".exe"))
}

#[cfg(test)]
mod tests {
    use super::*;
    #[test]
    fn reported_names_open_the_same_app() {
        // (program in front, what open_app then starts)
        for (exe, run) in [("msedge.exe", "msedge"), ("chrome.exe", "chrome"), ("firefox.exe", "firefox"), ("explorer.exe", "explorer"),
                           ("notepad.exe", "notepad"), ("olk.exe", "outlook"), ("OUTLOOK.EXE", "outlook"), ("WINWORD.EXE", "winword"),
                           ("EXCEL.EXE", "excel"), ("POWERPNT.EXE", "powerpnt"), ("CalculatorApp.exe", "calc"), ("SystemSettings.exe", "ms-settings:"),
                           ("mspaint.exe", "mspaint"), ("Photos.exe", "ms-photos:")] {
            let name = friendly(exe);
            assert_eq!(app_alias(&name).1, run, "{exe} is reported as {name:?}");
            assert!(is_known_alias(run) && startable(run), "{run}");
        }
        // anything else is reported by its program's name, which open_app looks for in the Start menu
        assert_eq!(friendly("Spotify.exe"), "Spotify");
        assert_eq!(app_alias("Spotify").1, "Spotify");
    }
    #[test]
    fn urls() {
        assert!(check_url("https://example.com/a?b=c").is_ok());
        assert!(check_url("file:///C:/x.html").is_err());
        assert!(check_url("C:\\Windows\\System32\\calc.exe").is_err());
        assert!(check_url("ms-settings:privacy").is_err());
        assert!(check_url("https://x.com\" & calc").is_err());
    }
    #[test]
    fn apps() {
        assert_eq!(app_alias("Safari").1, "msedge");
        assert_eq!(app_alias("Finder.app").1, "explorer");
        assert!(startable("msedge") && startable("ms-settings:") && startable("spotify"));
        assert!(!startable("logoff") && !startable("shutdown") && !startable("cmd") && !startable("powershell.exe") && !startable("C:\\x.exe") && !startable("evil.bat") && !startable("a & b"));
    }
}
