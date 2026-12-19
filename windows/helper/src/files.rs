//! Working on files directly (the "files" action), so the model doesn't have to click through File
//! Explorer. The Windows port of the Mac helper's Files.swift, with the same ops, answers and limits:
//!
//!   {"action":"files","op":"list","path":"~/Documents"}
//!   {"action":"files","op":"find","name":"invoice","in":"~/Documents"}     by name; "text":"..." also inside files
//!   {"action":"files","op":"read","path":"~/notes/todo.txt"}                text, PDF, Word (.docx), RTF, OpenDocument
//!   {"action":"files","op":"info","path":...}
//!   {"action":"files","op":"write","path":...,"text":...}                   new file; "overwrite": true replaces one
//!   {"action":"files","op":"mkdir","path":...}
//!   {"action":"files","op":"move"|"copy","from":<path or list>,"to":<path> | "to_dir":<folder>}
//!   {"action":"files","op":"trash","path":<path or list>}
//!   {"action":"files","op":"open"|"reveal","path":...}
//! "dry": true on write, mkdir, move, copy or trash runs every check, reports what would happen and
//! changes nothing (the page words its question to the user from it).
//!
//! The limits, whatever the model or the page asks for:
//!   * only inside the user's folder (C:\Users\<name>); links and junctions are followed first, so one
//!     can't lead outside
//!   * never in AppData (Windows' Library), in a dot folder of the home folder or on a dot file; hidden
//!     and system items aren't listed or found
//!   * files whose name says they hold a secret (keys, passwords, wallets) are not read, written, copied or moved
//!   * nothing is ever deleted: "trash" moves to the Recycle Bin (and if Windows can't recycle an item,
//!     Windows asks the user, rather than deleting it), and replacing a file sends the old one there
//!     first; move and copy never overwrite
//!   * no program is run, and nothing that could run one is made or opened: "open" takes documents,
//!     pictures, sound, video and folders only, and no file is written or renamed to a name Windows
//!     (or macOS) would launch (.exe, .bat, .lnk, .url ...); names Windows treats specially (CON, NUL,
//!     a trailing dot, a ":" stream) are refused
//!   * not in private mode (batch.rs refuses every action while it is asked for)
//! Paths in answers are written "~/Documents/x.txt" (forward slashes), as the Mac's are.
//!
//! Off Windows (the stand-in helper used by tests on the Mac) the home folder is TACT_TEST_HOME and
//! the Recycle Bin is TACT_TEST_TRASH; without them, file access refuses everything.

use serde_json::{json, Map, Value};
use std::fs;
use std::io::Read;
use std::path::{Component, Path, PathBuf};
use std::time::{Duration, Instant};

pub const READ_LIMIT: usize = 24_000; // characters of a file handed to the model

const OPENABLE: &[&str] = &["txt", "text", "md", "markdown", "rtf", "pdf", "doc", "docx", "odt", "xls", "xlsx", "ods", "csv", "tsv",
    "ppt", "pptx", "odp", "json", "xml", "yaml", "yml", "log", "png", "jpg", "jpeg", "gif", "heic", "heif", "webp", "tiff", "tif", "bmp",
    "mp3", "m4a", "wav", "aiff", "flac", "wma", "mp4", "mov", "m4v", "wmv", "avi", "mkv", "epub", "ics", "vcf",
    // Mac formats someone may have on a PC too
    "pages", "numbers", "key"];
/// Names Windows (or macOS) would run, follow or mount when opened: never a name a file is written,
/// moved or copied to (unless it already had it).
const LAUNCHABLE: &[&str] = &["exe", "com", "bat", "cmd", "msi", "msp", "mst", "ps1", "psm1", "psd1", "ps1xml", "vbs", "vbe", "js", "jse", "wsf", "wsh",
    "wsc", "scr", "pif", "lnk", "url", "website", "hta", "cpl", "msc", "reg", "inf", "scf", "chm", "hlp", "jar", "appref-ms", "application",
    "settingcontent-ms", "library-ms", "searchconnector-ms", "search-ms", "gadget", "xbap", "appx", "appxbundle", "msix", "msixbundle",
    "diagcab", "iso", "img", "vhd", "vhdx", "rdp", "sct", "iqy", "slk", "msh", "msh1", "mshxml", "dll", "sys", "drv", "ocx", "lib", "py", "pyw", "pl", "rb", "sh", "bash", "zsh",
    // the Mac helper's list
    "command", "app", "workflow", "action", "terminal", "tool", "pkg", "mpkg", "dmg", "webloc", "inetloc", "fileloc", "scpt", "scptd",
    "applescript", "shortcut", "plist", "mobileconfig", "prefpane", "service", "osax", "csh", "fish", "desktop"];
/// The home folder's own folders: never moved or sent to the Recycle Bin.
const OWN_FOLDERS: &[&str] = &["Desktop", "Documents", "Downloads", "Pictures", "Music", "Videos", "Favorites", "Contacts", "Links",
    "Saved Games", "Searches", "3D Objects", "OneDrive", "OneDrive/Desktop", "OneDrive/Documents", "OneDrive/Pictures"];
const RESERVED: &[&str] = &["con", "prn", "aux", "nul", "com1", "com2", "com3", "com4", "com5", "com6", "com7", "com8", "com9",
    "lpt1", "lpt2", "lpt3", "lpt4", "lpt5", "lpt6", "lpt7", "lpt8", "lpt9", "conin$", "conout$"];

fn err<T>(s: impl Into<String>) -> Result<T, String> { Err(format!("files: {}", s.into())) }

/// The Mac's secret-name rule (Files.swift secretName), case-insensitive.
fn secret_name(n: &str) -> bool {
    let n = n.to_lowercase();
    let has = |s: &str| n.contains(s);
    let between = |a: &str, b: &str| n.match_indices(a).any(|(i, _)| {
        let rest = n[i + a.len()..].trim_start_matches(['-', '_', ' ']);
        rest.starts_with(b) && rest.len() < n.len() - i - a.len() + 2 // at most one separator
    });
    n.starts_with('.') || has("id_rsa") || has("id_dsa") || has("id_ed25519") || n.ends_with(".pem") || n.ends_with(".p12") || n.ends_with(".pfx")
        || has(".keychain") || n.ends_with(".kdbx") || has("wallet") || has("passw") || has("secret") || has("credential")
        || has("privatekey") || between("private", "key") || has("recoverycode") || has("recoverykey") || has("recoveryphrase")
        || between("recovery", "code") || between("recovery", "key") || between("recovery", "phrase")
        || has("seedphrase") || between("seed", "phrase") || has("2fa") || has(".env") || n.ends_with(".ppk")
}

pub struct Files {
    home: PathBuf,
    #[allow(dead_code)] bin: Option<PathBuf>,
    /// Where the user's own folders really are: ("Documents", C:\Users\x\OneDrive\Documents) when
    /// OneDrive backs them up. "~/Documents/..." means the real one; "Movies" is Videos (a Mac name the
    /// model may use). They and OneDrive's own folder are never moved or sent to the Recycle Bin.
    known: Vec<(String, PathBuf)>,
}

const KNOWN_NAMES: &[&str] = &["Desktop", "Documents", "Downloads", "Pictures", "Music", "Videos"];

fn ext_of(p: &Path) -> String { p.extension().map(|e| e.to_string_lossy().to_lowercase()).unwrap_or_default() }
fn name_of(p: &Path) -> String { p.file_name().map(|n| n.to_string_lossy().into_owned()).unwrap_or_default() }
fn is_dir(p: &Path) -> bool { fs::metadata(p).map(|m| m.is_dir()).unwrap_or(false) }
fn exists(p: &Path) -> bool { fs::symlink_metadata(p).is_ok() }

/// `\\?\C:\x` -> `C:\x` (what canonicalize gives on Windows, which other calls don't all take).
fn plain_path(p: PathBuf) -> PathBuf {
    let s = p.to_string_lossy();
    if let Some(rest) = s.strip_prefix(r"\\?\UNC\") { return PathBuf::from(format!(r"\\{rest}")); }
    if let Some(rest) = s.strip_prefix(r"\\?\") { return PathBuf::from(rest); }
    p
}
fn key(p: &Path) -> String { // for comparing paths: Windows' are case-insensitive
    let s = p.to_string_lossy().replace('\\', "/");
    if cfg!(windows) { s.to_lowercase() } else { s }
}

/// Hidden or system on Windows; a dot name anywhere.
fn hidden(p: &Path) -> bool {
    if name_of(p).starts_with('.') { return true; }
    #[cfg(windows)]
    {
        use std::os::windows::fs::MetadataExt;
        if let Ok(m) = fs::symlink_metadata(p) { return m.file_attributes() & 0x6 != 0; } // FILE_ATTRIBUTE_HIDDEN | SYSTEM
    }
    false
}

impl Files {
    pub fn new() -> Result<Files, String> {
        #[cfg(windows)]
        let raw = std::env::var_os("USERPROFILE").map(PathBuf::from);
        #[cfg(not(windows))]
        let raw = std::env::var_os("TACT_TEST_HOME").map(PathBuf::from);
        let Some(raw) = raw else { return err("there is no home folder to work in") };
        Files::build(&raw, std::env::var_os("TACT_TEST_TRASH").map(PathBuf::from), true)
    }
    /// A home folder of the tests' own: its Documents, Videos and so on are its own sub-folders,
    /// not the Windows user's (which live outside it, and would read as "outside the home folder").
    #[cfg(test)]
    pub fn at(raw: &Path, bin: Option<PathBuf>) -> Result<Files, String> { Files::build(raw, bin, false) }
    /// `system`: the user's own folders where Windows says they are (moved, or backed up to OneDrive).
    fn build(raw: &Path, bin: Option<PathBuf>, system: bool) -> Result<Files, String> {
        let home = fs::canonicalize(raw).map(plain_path).map_err(|e| format!("files: the home folder isn't there ({e})"))?;
        let mut known: Vec<(String, PathBuf)> = KNOWN_NAMES.iter()
            .map(|n| (n.to_string(), if system { known_folder(n) } else { None }.unwrap_or_else(|| home.join(n)))).collect();
        #[cfg(windows)]
        for v in ["OneDrive", "OneDriveConsumer", "OneDriveCommercial"] {
            if !system { break; }
            if let Some(p) = std::env::var_os(v).map(PathBuf::from) { if let Ok(p) = fs::canonicalize(p) { known.push(("OneDrive".into(), plain_path(p))); } }
        }
        known.retain(|(_, p)| !p.as_os_str().is_empty());
        Ok(Files { home, bin, known })
    }

    /// "Documents/x" -> the real Documents folder when it isn't home\Documents (OneDrive backup);
    /// "Movies" -> Videos.
    fn alias(&self, rel_first: &str) -> Option<PathBuf> {
        let want = if rel_first.eq_ignore_ascii_case("Movies") { "Videos" } else { rel_first };
        let real = self.known.iter().find(|(n, _)| n.eq_ignore_ascii_case(want) && n != "OneDrive")?.1.clone();
        if key(&real) == key(&self.home.join(rel_first)) { None } else { Some(real) }
    }

    pub fn tilde(&self, p: &Path) -> String {
        match self.rel(p) {
            Some(r) if r.is_empty() => "~".into(),
            Some(r) => format!("~/{}", r.join("/")),
            None => p.to_string_lossy().into_owned(),
        }
    }
    /// The parts of a path below the home folder, or None outside it.
    fn rel(&self, p: &Path) -> Option<Vec<String>> {
        let (h, s) = (key(&self.home), key(p));
        if s == h { return Some(vec![]); }
        let rest = s.strip_prefix(&format!("{}/", h.trim_end_matches('/')))?;
        // the real names (not lowercased), by counting components
        let n = rest.split('/').filter(|x| !x.is_empty()).count();
        let comps: Vec<String> = p.components().map(|c| c.as_os_str().to_string_lossy().into_owned()).collect();
        Some(comps[comps.len().saturating_sub(n)..].to_vec())
    }

    /// A path the model named -> a real location inside the home folder, or an error saying why not.
    pub fn resolve(&self, raw: &Value, must_exist: bool) -> Result<PathBuf, String> {
        let Some(p) = raw.as_str().map(str::trim).filter(|s| !s.is_empty()) else { return err("a path is missing") };
        let h = self.home.to_string_lossy().into_owned();
        let mut p = p.replace("${HOME}", &h).replace("$HOME", &h).replace("%USERPROFILE%", &h).replace("%userprofile%", &h);
        if p == "~" { p = h.clone(); } else if let Some(r) = p.strip_prefix("~/").or_else(|| p.strip_prefix("~\\")) { p = format!("{h}/{r}"); }
        let path = PathBuf::from(&p);
        let path = if path.is_absolute() || p.starts_with('/') || p.starts_with('\\') { path } else { self.home.join(path) };
        // Lexically first (.. and .), as the Mac's standardizedFileURL.
        let mut norm = PathBuf::new();
        for c in path.components() {
            match c {
                Component::ParentDir => { norm.pop(); }
                Component::CurDir => {}
                other => {
                    let s = other.as_os_str().to_string_lossy();
                    if let Component::Normal(_) = other {
                        if s.contains(':') { return err(format!("\"{s}\": names with a colon aren't allowed (Windows would make a hidden stream)")); }
                        if s.ends_with('.') || s.ends_with(' ') { return err(format!("\"{s}\": a name can't end in a dot or a space on Windows")); }
                        let stem = s.split('.').next().unwrap_or("").trim().to_lowercase();
                        if RESERVED.contains(&stem.as_str()) { return err(format!("\"{s}\" is a name Windows keeps for devices")); }
                    }
                    norm.push(other.as_os_str());
                }
            }
        }
        // The user's own folders where they really are (OneDrive backup), by their usual names.
        let home_parts = self.home.components().count();
        if key(&norm).starts_with(&format!("{}/", key(&self.home).trim_end_matches('/'))) {
            let parts: Vec<std::ffi::OsString> = norm.components().skip(home_parts).map(|c| c.as_os_str().to_os_string()).collect();
            if let Some(real) = parts.first().and_then(|f| self.alias(&f.to_string_lossy())) {
                norm = real; for c in &parts[1..] { norm.push(c); }
            }
        }
        // Follow links (and short names) on the part that exists, so the check is on where it really is.
        let mut probe = norm.clone();
        let mut tail: Vec<std::ffi::OsString> = vec![];
        while !exists(&probe) {
            let Some(n) = probe.file_name().map(|n| n.to_os_string()) else { break };
            tail.insert(0, n);
            if !probe.pop() { break; }
        }
        // If Windows can't say where an existing part really leads, it isn't used (a link not followed could lead out).
        let mut real = match fs::canonicalize(&probe) {
            Ok(r) => plain_path(r),
            Err(e) => return err(format!("couldn't tell where {p} really is ({e}), so I leave it alone")),
        };
        for t in tail { real.push(t); }
        let Some(rel) = self.rel(&real) else { return err(format!("only the home folder is open to me, and {p} is outside it")) };
        if let Some(first) = rel.first() {
            if first.eq_ignore_ascii_case("AppData") || first == "Library" || first.starts_with('.') { return err(format!("{first} in the home folder is off limits")); }
        }
        if rel.iter().any(|c| c.starts_with('.')) { return err("hidden files and folders (names starting with a dot) are off limits"); }
        // Windows hides by a mark rather than a dot (desktop.ini, NTUSER.DAT ...): those are off limits too.
        let mut walk = self.home.clone();
        for c in &rel {
            walk.push(c);
            if !exists(&walk) { break; }
            if hidden(&walk) { return err(format!("{c} is a hidden or system item, which is off limits")); }
        }
        if must_exist && !exists(&real) { return err(format!("there is nothing at {}", self.tilde(&real))); }
        Ok(real)
    }

    fn is_own_folder(&self, p: &Path) -> bool {
        if self.known.iter().any(|(_, k)| key(k) == key(p)) { return true; }
        match self.rel(p) {
            Some(r) if r.is_empty() => true,
            Some(r) => {
                let j = r.join("/");
                OWN_FOLDERS.iter().any(|f| f.eq_ignore_ascii_case(&j))
                    || (r.len() == 1 && r[0].starts_with("OneDrive")) // "OneDrive - Company"
                    || (r.len() == 2 && r[0].starts_with("OneDrive") && KNOWN_NAMES.iter().any(|k| k.eq_ignore_ascii_case(&r[1])))
            }
            None => false,
        }
    }
    /// A secret-looking name on the item or on any folder above it inside the home folder.
    pub fn looks_secret(&self, p: &Path) -> bool {
        let parts = self.rel(p).unwrap_or_else(|| vec![name_of(p)]);
        if parts.iter().any(|n| secret_name(n)) { return true; }
        // ".key": a small plain file is a private key, a big one a Keynote presentation.
        if ext_of(p) == "key" && exists(p) && !is_dir(p) { return fs::metadata(p).map(|m| m.len() < 20_000).unwrap_or(true); }
        false
    }
    fn check_new_name(dst: &Path, src: Option<&Path>) -> Result<(), String> {
        let e = ext_of(dst);
        if LAUNCHABLE.contains(&e.as_str()) && src.map(ext_of) != Some(e.clone()) {
            return err(format!("I don't make files named .{e}: Windows would run or follow one when it is opened"));
        }
        Ok(())
    }
    fn describe(&self, p: &Path) -> Map<String, Value> {
        let mut d = Map::new();
        d.insert("name".into(), json!(name_of(p)));
        d.insert("kind".into(), json!(if is_dir(p) { "folder" } else { "file" }));
        if let Ok(m) = fs::metadata(p) {
            if !m.is_dir() { d.insert("size".into(), json!(m.len())); }
            if let Ok(t) = m.modified() { d.insert("modified".into(), json!(local_time(t))); }
        }
        d
    }
    fn list(&self, any: &Value) -> Result<Vec<PathBuf>, String> {
        if any.is_string() { return Ok(vec![self.resolve(any, true)?]); }
        match any.as_array() {
            Some(a) if !a.is_empty() && a.len() <= 200 => a.iter().map(|v| self.resolve(v, true)).collect(),
            _ => err("give one path or a list of up to 200"),
        }
    }
    fn children(&self, dir: &Path) -> Result<Vec<PathBuf>, String> {
        let mut all: Vec<PathBuf> = fs::read_dir(dir).map_err(plain)?.filter_map(|e| e.ok().map(|e| e.path()))
            .filter(|p| !hidden(p))
            .filter(|p| !(key(dir) == key(&self.home) && (name_of(p).eq_ignore_ascii_case("AppData") || name_of(p) == "Library")))
            .collect();
        all.sort_by_key(|p| natural_key(&name_of(p)));
        Ok(all)
    }

    pub fn run(&self, a: &Value) -> Result<Value, String> {
        let op = a["op"].as_str().unwrap_or("").to_lowercase();
        let dry = a["dry"].as_bool() == Some(true);
        let or = |x: &Value, y: &Value| if x.is_null() { y.clone() } else { x.clone() };
        match op.as_str() {
            "list" => {
                let dir = self.resolve(&or(&a["path"], &json!("~")), true)?;
                if !is_dir(&dir) { return err(format!("{} is a file, not a folder", self.tilde(&dir))); }
                let all = self.children(&dir)?;
                Ok(json!({ "path": self.tilde(&dir), "count": all.len(), "items": all.iter().take(300).map(|p| Value::Object(self.describe(p))).collect::<Vec<_>>(), "more": all.len().saturating_sub(300) }))
            }
            "info" => {
                let u = self.resolve(&a["path"], true)?;
                let mut d = self.describe(&u);
                d.insert("path".into(), json!(self.tilde(&u)));
                if is_dir(&u) { d.insert("items".into(), json!(self.children(&u).map(|c| c.len()).unwrap_or(0))); }
                Ok(Value::Object(d))
            }
            "find" => {
                let dir = self.resolve(&or(&or(&a["in"], &a["path"]), &json!("~")), true)?;
                let name = a["name"].as_str().unwrap_or("").trim().to_string();
                let text = a["text"].as_str().unwrap_or("").trim().to_string();
                if name.is_empty() && text.is_empty() { return err("find needs a name or some text to look for"); }
                let hits = self.walk(&dir, &name, &text);
                let ok: Vec<PathBuf> = hits.into_iter().filter(|p| self.resolve(&json!(p.to_string_lossy()), true).is_ok() && !self.looks_secret(p)).collect();
                let items: Vec<Value> = ok.iter().take(60).map(|p| { let mut d = self.describe(p); d.insert("path".into(), json!(self.tilde(p))); Value::Object(d) }).collect();
                Ok(json!({ "in": self.tilde(&dir), "count": ok.len(), "items": items, "more": ok.len().saturating_sub(60) }))
            }
            "read" => {
                let u = self.resolve(&a["path"], true)?;
                if is_dir(&u) { return err(format!("{} is a folder; list it instead", self.tilde(&u))); }
                if self.looks_secret(&u) { return err(format!("{} looks like it holds a key or a password, so I don't read it", name_of(&u))); }
                let size = fs::metadata(&u).map(|m| m.len()).unwrap_or(0);
                if size > 30_000_000 { return err(format!("{} is too large to read ({} MB)", name_of(&u), size / 1_000_000)); }
                let text = read_text(&u)?;
                let chars = text.chars().count();
                Ok(json!({ "path": self.tilde(&u), "chars": chars, "text": text.chars().take(READ_LIMIT).collect::<String>(), "cut": chars > READ_LIMIT }))
            }
            "write" => {
                let u = self.resolve(&a["path"], false)?;
                let Some(text) = a["text"].as_str() else { return err("write needs text") };
                if text.len() > 400_000 { return err("that is too much text for one file"); }
                if self.looks_secret(&u) { return err("I don't write files named like keys or passwords"); }
                Self::check_new_name(&u, None)?;
                let there = exists(&u);
                if there {
                    if a["overwrite"].as_bool() != Some(true) { return err(format!("{} already exists. Pick another name, or use \"overwrite\": true (the user is asked first)", self.tilde(&u))); }
                    if is_dir(&u) { return err(format!("{} is a folder", self.tilde(&u))); }
                }
                let chars = text.chars().count();
                if dry { return Ok(json!({ "dry": true, "would": if there { "replace" } else { "write" }, "path": self.tilde(&u), "chars": chars })); }
                if let Some(parent) = u.parent() { fs::create_dir_all(parent).map_err(plain)?; }
                // Written beside it first, so a failure never leaves half a file; the old version goes to the Recycle Bin.
                let tmp = u.with_file_name(format!("~{}.tact-new", name_of(&u)));
                fs::write(&tmp, text).map_err(plain)?;
                if there { if let Err(e) = self.trash(&[u.clone()]) { let _ = fs::remove_file(&tmp); return Err(e); } }
                if let Err(e) = fs::rename(&tmp, &u) { let _ = fs::remove_file(&tmp); return Err(plain(e)); }
                Ok(json!({ "written": self.tilde(&u), "chars": chars }))
            }
            "mkdir" => {
                let u = self.resolve(&a["path"], false)?;
                if exists(&u) {
                    if !is_dir(&u) { return err(format!("a file is already at {}", self.tilde(&u))); }
                    return Ok(json!({ "folder": self.tilde(&u), "existed": true }));
                }
                if dry { return Ok(json!({ "dry": true, "would": "mkdir", "path": self.tilde(&u) })); }
                fs::create_dir_all(&u).map_err(plain)?;
                Ok(json!({ "folder": self.tilde(&u) }))
            }
            "move" | "copy" => {
                let from = self.list(&or(&a["from"], &a["path"]))?;
                let to_dir = match a["to_dir"].as_str() { Some(s) => Some(self.resolve(&json!(s), false)?), None => None };
                if let Some(d) = &to_dir { if exists(d) && !is_dir(d) { return err(format!("{} is a file, not a folder", self.tilde(d))); } }
                if to_dir.is_none() && from.len() != 1 { return err("several items need \"to_dir\", the folder to put them in"); }
                // Every item is checked before the first one moves, so a refusal never leaves the job half done.
                let mut pairs: Vec<(PathBuf, PathBuf)> = vec![];
                for src in &from {
                    let mut dst = match &to_dir { Some(d) => d.join(src.file_name().unwrap_or_default()), None => self.resolve(&a["to"], false)? };
                    if to_dir.is_none() && is_dir(&dst) && (!is_dir(src) || name_of(&dst) != name_of(src)) { dst = dst.join(src.file_name().unwrap_or_default()); }
                    let dst = self.resolve(&json!(dst.to_string_lossy()), false)?;
                    Self::check_new_name(&dst, Some(src))?;
                    if self.looks_secret(src) || self.looks_secret(&dst) { return err(format!("{} looks like it holds keys or passwords (by its name or its folder's), so I don't {op} it", name_of(src))); }
                    if op == "move" && self.is_own_folder(src) { return err(format!("{} is one of the home folder's own folders; I don't move those", self.tilde(src))); }
                    if exists(&dst) || pairs.iter().any(|(_, d)| key(d) == key(&dst)) { return err(format!("{} already exists; nothing is ever overwritten by a {op}", self.tilde(&dst))); }
                    if key(&dst).starts_with(&format!("{}/", key(src))) { return err("a folder can't go inside itself"); }
                    pairs.push((src.clone(), dst));
                }
                if dry {
                    return Ok(json!({ "dry": true, "would": op, "folders": pairs.iter().filter(|(s, _)| is_dir(s)).count(),
                        "items": pairs.iter().map(|(s, d)| json!({ "from": self.tilde(s), "to": self.tilde(d), "kind": if is_dir(s) { "folder" } else { "file" } })).collect::<Vec<_>>() }));
                }
                let mut done = vec![];
                for (src, dst) in &pairs {
                    if let Some(parent) = dst.parent() { fs::create_dir_all(parent).map_err(plain)?; }
                    if op == "move" { fs::rename(src, dst).map_err(plain)?; } else { copy_all(src, dst)?; }
                    done.push(json!({ "from": self.tilde(src), "to": self.tilde(dst) }));
                }
                Ok(json!({ (if op == "move" { "moved" } else { "copied" }): done }))
            }
            "trash" => {
                let items = self.list(&or(&a["path"], &a["from"]))?;
                if let Some(u) = items.iter().find(|u| self.is_own_folder(u)) { return err(format!("{} is one of the home folder's own folders; I don't trash those", self.tilde(u))); }
                if dry {
                    return Ok(json!({ "dry": true, "would": "trash", "folders": items.iter().filter(|u| is_dir(u)).count(),
                        "items": items.iter().map(|u| json!({ "path": self.tilde(u), "kind": if is_dir(u) { "folder" } else { "file" } })).collect::<Vec<_>>() }));
                }
                self.trash(&items)?;
                Ok(json!({ "trashed": items.iter().map(|u| self.tilde(u)).collect::<Vec<_>>() }))
            }
            "open" | "reveal" => {
                let u = self.resolve(&a["path"], true)?;
                if op == "open" {
                    let e = ext_of(&u);
                    if !is_dir(&u) && !OPENABLE.contains(&e.as_str()) {
                        let what = if e.is_empty() { "this kind of file".to_string() } else { format!(".{e} files") };
                        return err(format!("I only open documents, pictures, sound, video and folders, not {what} (they can run things). Use \"reveal\" to show it in File Explorer for the user to open"));
                    }
                    open(&u)?;
                    Ok(json!({ "opened": self.tilde(&u) }))
                } else {
                    reveal(&u)?;
                    Ok(json!({ "revealed": self.tilde(&u) }))
                }
            }
            _ => err(format!("unknown op \"{op}\". Use list, find, read, info, write, mkdir, move, copy, trash, open or reveal")),
        }
    }

    /// Looking through a folder ourselves, by name and/or by words inside: a few levels deep, a few
    /// thousand entries, a few seconds (the Mac asks Spotlight first; Windows Search isn't used yet).
    fn walk(&self, dir: &Path, name: &str, text: &str) -> Vec<PathBuf> {
        let (needle, words) = (name.to_lowercase(), text.to_lowercase());
        let t0 = Instant::now();
        let budget = Duration::from_secs(if words.is_empty() { 3 } else { 6 });
        let mut out = vec![];
        let mut seen = 0;
        let mut stack = vec![(dir.to_path_buf(), 0usize)];
        while let Some((d, level)) = stack.pop() {
            let Ok(rd) = fs::read_dir(&d) else { continue };
            let mut entries: Vec<PathBuf> = rd.filter_map(|e| e.ok().map(|e| e.path())).collect();
            entries.sort_by_key(|p| std::cmp::Reverse(natural_key(&name_of(p))));
            for p in entries {
                seen += 1;
                if seen > 30_000 || t0.elapsed() > budget || out.len() >= 120 { return out; }
                if hidden(&p) { continue; }
                let n = name_of(&p);
                if key(&d) == key(&self.home) && (n.eq_ignore_ascii_case("AppData") || n == "Library") { continue; }
                let link = fs::symlink_metadata(&p).map(|m| m.file_type().is_symlink()).unwrap_or(true);
                if is_dir(&p) {
                    if !link && level < 6 { stack.push((p.clone(), level + 1)); }
                    if words.is_empty() && n.to_lowercase().contains(&needle) { out.push(p); }
                    continue;
                }
                if !needle.is_empty() && !n.to_lowercase().contains(&needle) { continue; }
                if !words.is_empty() {
                    if secret_name(&n) || cloud_only(&p) || fs::metadata(&p).map(|m| m.len() > 5_000_000).unwrap_or(true) { continue; }
                    match read_text(&p) { Ok(t) if t.to_lowercase().contains(&words) => {} _ => continue }
                }
                out.push(p);
            }
        }
        out
    }
}

/// A OneDrive file that isn't on this PC: reading it would download it.
fn cloud_only(_p: &Path) -> bool {
    #[cfg(windows)]
    {
        use std::os::windows::fs::MetadataExt;
        if let Ok(m) = fs::symlink_metadata(_p) { return m.file_attributes() & (0x1000 | 0x40000 | 0x400000) != 0; } // OFFLINE, RECALL_ON_OPEN, RECALL_ON_DATA_ACCESS
    }
    false
}

/// Where Windows keeps one of the user's folders (it may be inside OneDrive).
#[cfg(windows)]
fn known_folder(name: &str) -> Option<PathBuf> {
    use windows::Win32::UI::Shell::*;
    let id = match name { "Desktop" => FOLDERID_Desktop, "Documents" => FOLDERID_Documents, "Downloads" => FOLDERID_Downloads,
        "Pictures" => FOLDERID_Pictures, "Music" => FOLDERID_Music, "Videos" => FOLDERID_Videos, _ => return None };
    unsafe {
        let p = SHGetKnownFolderPath(&id, KF_FLAG_DEFAULT, None).ok()?;
        let s = p.to_string().ok();
        windows::Win32::System::Com::CoTaskMemFree(Some(p.0 as *const _));
        fs::canonicalize(s?).ok().map(plain_path)
    }
}
#[cfg(not(windows))]
fn known_folder(_name: &str) -> Option<PathBuf> { None }

/// "file10" after "file9", case ignored (as Finder's localizedStandardCompare).
fn natural_key(s: &str) -> Vec<(u8, u64, String)> {
    let mut out = vec![];
    let mut num = String::new();
    let mut txt = String::new();
    for c in s.to_lowercase().chars() {
        if c.is_ascii_digit() {
            if !txt.is_empty() { out.push((1, 0, std::mem::take(&mut txt))); }
            num.push(c);
        } else {
            if !num.is_empty() { out.push((0, num.parse().unwrap_or(u64::MAX), String::new())); num.clear(); }
            txt.push(c);
        }
    }
    if !txt.is_empty() { out.push((1, 0, txt)); }
    if !num.is_empty() { out.push((0, num.parse().unwrap_or(u64::MAX), String::new())); }
    out
}

/// Files and folders inside, not following links (a link is left out: on Windows a copy of one can
/// need rights Tact doesn't have, and it could point anywhere).
fn copy_all(src: &Path, dst: &Path) -> Result<(), String> {
    let m = fs::symlink_metadata(src).map_err(plain)?;
    if m.file_type().is_symlink() { return Ok(()); }
    if m.is_dir() {
        fs::create_dir(dst).map_err(plain)?;
        for e in fs::read_dir(src).map_err(plain)? { let e = e.map_err(plain)?; copy_all(&e.path(), &dst.join(e.file_name()))?; }
        Ok(())
    } else {
        fs::copy(src, dst).map(|_| ()).map_err(plain)
    }
}

/// Windows' "access denied" said plainly: usually Controlled folder access (ransomware protection).
fn plain(e: std::io::Error) -> String {
    if e.kind() == std::io::ErrorKind::PermissionDenied {
        return "files: Windows didn't let Tact change that. If Windows Security says \"Unauthorized changes blocked\", the user can allow Tact in Windows Security, Virus & threat protection, Ransomware protection, Controlled folder access; a file that is open in another program can't be changed either. Tell the user this, and stop.".into();
    }
    format!("files: {e}")
}

fn local_time(t: std::time::SystemTime) -> String {
    let secs = t.duration_since(std::time::UNIX_EPOCH).map(|d| d.as_secs() as i64).unwrap_or(0) + utc_offset_secs();
    let (days, rem) = (secs.div_euclid(86_400), secs.rem_euclid(86_400));
    // days since 1970-01-01 -> civil date (Howard Hinnant's algorithm)
    let z = days + 719_468;
    let era = z.div_euclid(146_097);
    let doe = z - era * 146_097;
    let yoe = (doe - doe / 1460 + doe / 36_524 - doe / 146_096) / 365;
    let doy = doe - (365 * yoe + yoe / 4 - yoe / 100);
    let mp = (5 * doy + 2) / 153;
    let d = doy - (153 * mp + 2) / 5 + 1;
    let m = if mp < 10 { mp + 3 } else { mp - 9 };
    let y = yoe + era * 400 + if m <= 2 { 1 } else { 0 };
    format!("{y:04}-{m:02}-{d:02} {:02}:{:02}:{:02}", rem / 3600, rem % 3600 / 60, rem % 60)
}
#[cfg(windows)]
fn utc_offset_secs() -> i64 {
    use windows::Win32::System::Time::{GetDynamicTimeZoneInformation, DYNAMIC_TIME_ZONE_INFORMATION};
    let mut z = DYNAMIC_TIME_ZONE_INFORMATION::default();
    let r = unsafe { GetDynamicTimeZoneInformation(&mut z) };
    let bias = z.Bias + if r == 2 { z.DaylightBias } else if r == 1 { z.StandardBias } else { 0 }; // TIME_ZONE_ID_DAYLIGHT = 2
    -(bias as i64) * 60
}
#[cfg(not(windows))]
fn utc_offset_secs() -> i64 { std::env::var("TACT_TEST_UTC_OFFSET").ok().and_then(|s| s.parse().ok()).unwrap_or(0) }

// ---- reading documents

pub fn read_text(u: &Path) -> Result<String, String> {
    let e = ext_of(u);
    let n = name_of(u);
    match e.as_str() {
        "pdf" => {
            let text = pdf_text(u)?;
            if text.trim().is_empty() { return err("that PDF has no text in it (it may be scanned pictures)"); }
            Ok(text)
        }
        "docx" | "docm" | "dotx" => zipped_xml(u, "word/document.xml", &["w:p", "w:br", "w:tab"]),
        "odt" | "ods" | "odp" => zipped_xml(u, "content.xml", &["text:p", "text:h", "text:line-break", "text:tab"]),
        "rtf" => Ok(rtf_text(&fs::read(u).map_err(plain)?)),
        "doc" => err(format!("{n} is an old Word file (.doc), which I can't read yet; it can be opened and saved as .docx")),
        _ => {
            let mut f = fs::File::open(u).map_err(plain)?;
            let mut head = vec![];
            f.by_ref().take((READ_LIMIT * 4) as u64).read_to_end(&mut head).map_err(plain)?;
            // UTF-16 (Notepad's "Unicode")
            if head.len() >= 2 && (head[..2] == [0xFF, 0xFE] || head[..2] == [0xFE, 0xFF]) {
                let le = head[0] == 0xFF;
                let w: Vec<u16> = head[2..].chunks_exact(2).map(|c| if le { u16::from_le_bytes([c[0], c[1]]) } else { u16::from_be_bytes([c[0], c[1]]) }).collect();
                return Ok(String::from_utf16_lossy(&w));
            }
            if head.iter().take(4000).any(|&b| b == 0) { return err(format!("{n} isn't a text file I can read ({})", if e.is_empty() { "no extension".into() } else { e })); }
            let head = head.strip_prefix(&[0xEF, 0xBB, 0xBF]).unwrap_or(&head).to_vec();
            // a cut in the middle of a character at the end: drop up to three bytes
            for drop in 0..=3 { if head.len() >= drop { if let Ok(s) = std::str::from_utf8(&head[..head.len() - drop]) { return Ok(s.to_string()); } } }
            Ok(head.iter().map(|&b| cp1252(b)).collect()) // Windows' own 8-bit text
        }
    }
}

// PDFs are read by a second run of this program (`antdrive-helper --pdf-text <file>`): the PDF
// library prints notes on its standard output, which here is the line to the page, and a damaged
// PDF can take long or crash it. The second run's output is thrown away but for one marked line;
// it is stopped after 8 seconds. (Nothing else is ever run.)
pub const PDF_FLAG: &str = "--pdf-text";
const PDF_MARK: &str = "\u{1e}TACT-PDF ";

/// The second run: the text of at most 40 pages, as one marked JSON line, then exit.
pub fn pdf_child(path: &str) -> ! {
    let r = std::panic::catch_unwind(|| pdf_extract::extract_text_by_pages(path));
    let out = match r {
        Ok(Ok(pages)) => json!({ "text": pages.into_iter().take(40).collect::<Vec<_>>().join("\n").chars().take(READ_LIMIT * 2).collect::<String>() }),
        Ok(Err(e)) => json!({ "error": e.to_string() }),
        Err(_) => json!({ "error": "crashed" }),
    };
    println!("\n{PDF_MARK}{out}");
    std::process::exit(0)
}

#[cfg(test)]
fn pdf_text(u: &Path) -> Result<String, String> { // the test program isn't the helper: in this process
    match std::panic::catch_unwind(|| pdf_extract::extract_text(u)) { Ok(Ok(t)) => Ok(t), _ => err("couldn't open that PDF") }
}
#[cfg(not(test))]
fn pdf_text(u: &Path) -> Result<String, String> {
    use std::process::{Command, Stdio};
    let exe = std::env::current_exe().map_err(|e| format!("files: {e}"))?;
    let mut cmd = Command::new(exe);
    cmd.arg(PDF_FLAG).arg(u).stdin(Stdio::null()).stdout(Stdio::piped()).stderr(Stdio::null());
    #[cfg(windows)] { use std::os::windows::process::CommandExt; cmd.creation_flags(0x0800_0000); } // CREATE_NO_WINDOW
    let mut child = cmd.spawn().map_err(|e| format!("files: couldn't read that PDF ({e})"))?;
    let mut so = child.stdout.take().unwrap();
    let reader = std::thread::spawn(move || { let mut v = vec![]; let _ = so.by_ref().take(8_000_000).read_to_end(&mut v); v });
    let t0 = Instant::now();
    loop {
        match child.try_wait() {
            Ok(Some(_)) => break,
            Ok(None) if t0.elapsed() < Duration::from_secs(8) => std::thread::sleep(Duration::from_millis(20)),
            _ => { let _ = child.kill(); let _ = child.wait(); return err(format!("{} took too long to read", name_of(u))); }
        }
    }
    let out = String::from_utf8_lossy(&reader.join().unwrap_or_default()).into_owned();
    let line = out.lines().rev().find_map(|l| l.strip_prefix(PDF_MARK)).ok_or_else(|| "files: couldn't open that PDF".to_string())?;
    let v: Value = serde_json::from_str(line).map_err(|_| "files: couldn't open that PDF".to_string())?;
    match v["text"].as_str() { Some(t) => Ok(t.to_string()), None => err("couldn't open that PDF") }
}

fn cp1252(b: u8) -> char {
    const HI: [u16; 32] = [0x20AC, 0x81, 0x201A, 0x0192, 0x201E, 0x2026, 0x2020, 0x2021, 0x02C6, 0x2030, 0x0160, 0x2039, 0x0152, 0x8D, 0x017D, 0x8F,
        0x90, 0x2018, 0x2019, 0x201C, 0x201D, 0x2022, 0x2013, 0x2014, 0x02DC, 0x2122, 0x0161, 0x203A, 0x0153, 0x9D, 0x017E, 0x0178];
    if (0x80..0xA0).contains(&b) { char::from_u32(HI[(b - 0x80) as usize] as u32).unwrap_or('?') } else { b as char }
}

/// The text of a zipped XML document (Word, OpenDocument): paragraph ends become new lines.
fn zipped_xml(u: &Path, inner: &str, breaks: &[&str]) -> Result<String, String> {
    let f = fs::File::open(u).map_err(plain)?;
    let mut z = zip::ZipArchive::new(f).map_err(|_| format!("files: couldn't open {} (not a document I know)", name_of(u)))?;
    let mut xml = String::new();
    z.by_name(inner).map_err(|_| format!("files: couldn't read {}", name_of(u)))?
        .take(40_000_000).read_to_string(&mut xml).map_err(|_| format!("files: couldn't read {}", name_of(u)))?;
    let mut out = String::new();
    let mut i = 0;
    let b = xml.as_bytes();
    while i < b.len() {
        if b[i] == b'<' {
            let end = xml[i..].find('>').map(|j| i + j).unwrap_or(b.len() - 1);
            let tag = &xml[i + 1..end];
            let name = tag.trim_start_matches('/').split([' ', '/']).next().unwrap_or("");
            if breaks.contains(&name) {
                let closing = tag.starts_with('/');
                let self_closing = tag.ends_with('/');
                if name.ends_with(":tab") { if !closing { out.push('\t'); } }
                else if name.ends_with("br") || name.ends_with("line-break") { if !closing { out.push('\n'); } }
                else if closing || self_closing { out.push('\n'); }
            }
            i = end + 1;
        } else {
            let end = xml[i..].find('<').map(|j| i + j).unwrap_or(b.len());
            out.push_str(&unescape(&xml[i..end]));
            i = end;
        }
        if out.len() > READ_LIMIT * 8 { break; }
    }
    Ok(out)
}
fn unescape(s: &str) -> String {
    if !s.contains('&') { return s.to_string(); }
    let mut out = String::new();
    let mut rest = s;
    while let Some(i) = rest.find('&') {
        out.push_str(&rest[..i]);
        let after = &rest[i..];
        let Some(j) = after.find(';').filter(|&j| j < 10) else { out.push('&'); rest = &after[1..]; continue };
        let ent = &after[1..j];
        let c = match ent { "amp" => Some('&'), "lt" => Some('<'), "gt" => Some('>'), "quot" => Some('"'), "apos" => Some('\''),
            _ if ent.starts_with("#x") => u32::from_str_radix(&ent[2..], 16).ok().and_then(char::from_u32),
            _ if ent.starts_with('#') => ent[1..].parse().ok().and_then(char::from_u32), _ => None };
        match c { Some(c) => out.push(c), None => out.push_str(&after[..=j]) }
        rest = &after[j + 1..];
    }
    out.push_str(rest);
    out
}

/// The words of an RTF file (what WordPad saves): control words dropped, \par a new line, \'hh and
/// \uN as characters, the font/color/style tables and {\* ...} groups skipped.
fn rtf_text(b: &[u8]) -> String {
    let mut out = String::new();
    let mut i = 0;
    let mut depth = 0i32;
    let mut skip_at: Option<i32> = None; // skipping everything inside the group at this depth
    let mut uc_skip = 0usize;            // characters to drop after \uN (its fallback)
    while i < b.len() && out.len() < READ_LIMIT * 8 {
        let c = b[i];
        match c {
            b'{' => { depth += 1; i += 1; }
            b'}' => { if skip_at == Some(depth) { skip_at = None; } depth -= 1; i += 1; }
            b'\\' => {
                i += 1;
                if i >= b.len() { break; }
                let d = b[i];
                if d == b'\'' && i + 2 < b.len() + 0 && i + 2 <= b.len() - 1 {
                    let hex = std::str::from_utf8(&b[i + 1..i + 3]).ok().and_then(|h| u8::from_str_radix(h, 16).ok());
                    i += 3;
                    if skip_at.is_none() { if uc_skip > 0 { uc_skip -= 1; } else if let Some(h) = hex { out.push(cp1252(h)); } }
                    continue;
                }
                if d == b'*' { if skip_at.is_none() { skip_at = Some(depth); } i += 1; continue; }
                if !d.is_ascii_alphabetic() { // \\ \{ \} \~ and others
                    if skip_at.is_none() { match d { b'\\' | b'{' | b'}' => out.push(d as char), b'~' => out.push(' '), _ => {} } }
                    i += 1; continue;
                }
                let start = i;
                while i < b.len() && b[i].is_ascii_alphabetic() { i += 1; }
                let word = std::str::from_utf8(&b[start..i]).unwrap_or("");
                let nstart = i;
                if i < b.len() && (b[i] == b'-' || b[i].is_ascii_digit()) { i += 1; while i < b.len() && b[i].is_ascii_digit() { i += 1; } }
                let num: Option<i64> = std::str::from_utf8(&b[nstart..i]).ok().and_then(|s| s.parse().ok());
                if i < b.len() && b[i] == b' ' { i += 1; }
                if matches!(word, "fonttbl" | "colortbl" | "stylesheet" | "info" | "pict" | "header" | "footer" | "listtable" | "listoverridetable" | "themedata" | "datastore" | "latentstyles")
                    && skip_at.is_none() { skip_at = Some(depth); }
                if skip_at.is_some() { continue; }
                match word {
                    "par" | "line" | "row" | "sect" | "page" => out.push('\n'),
                    "tab" | "cell" => out.push('\t'),
                    "u" => { if let Some(n) = num { let n = if n < 0 { n + 65_536 } else { n }; if let Some(ch) = char::from_u32(n as u32) { out.push(ch); } uc_skip = 1; } }
                    "emdash" => out.push('—'), "endash" => out.push('–'), "bullet" => out.push('•'),
                    "lquote" => out.push('‘'), "rquote" => out.push('’'), "ldblquote" => out.push('“'), "rdblquote" => out.push('”'),
                    _ => {}
                }
            }
            b'\r' | b'\n' => { i += 1; }
            _ => {
                if skip_at.is_none() { if uc_skip > 0 { uc_skip -= 1; } else { out.push(cp1252(c)); } }
                i += 1;
            }
        }
    }
    out
}

// ---- the Recycle Bin, opening and showing

impl Files {
#[cfg(windows)]
fn trash(&self, items: &[PathBuf]) -> Result<(), String> {
    use windows::core::PCWSTR;
    use windows::Win32::Storage::FileSystem::GetDriveTypeW;
    use windows::Win32::UI::Shell::{SHFileOperationW, FOF_ALLOWUNDO, FOF_SILENT, FOF_WANTNUKEWARNING, FO_DELETE, SHFILEOPSTRUCTW};
    if items.is_empty() { return Ok(()); }
    // Only drives with a Recycle Bin (a network or removable drive has none: an item there would be gone).
    for u in items {
        let root: Vec<u16> = format!("{}\\", u.components().next().map(|c| c.as_os_str().to_string_lossy().into_owned()).unwrap_or_default()).encode_utf16().chain([0]).collect();
        if unsafe { GetDriveTypeW(PCWSTR(root.as_ptr())) } != 3 { // DRIVE_FIXED
            return err(format!("{} is on a drive without a Recycle Bin, so I don't send it anywhere; the user can delete it themselves", u.display()));
        }
    }
    let mut from: Vec<u16> = vec![];
    for u in items { from.extend(u.as_os_str().to_string_lossy().encode_utf16()); from.push(0); }
    from.push(0);
    // No FOF_NOCONFIRMATION: that answers "yes" to every question Windows asks, including "this is too
    // big for the Recycle Bin, delete it for good?". Without it Windows asks the user (FOF_WANTNUKEWARNING
    // as well); its usual "move to the Recycle Bin?" only shows if the user switched it on.
    let mut op = SHFILEOPSTRUCTW { wFunc: FO_DELETE, pFrom: PCWSTR(from.as_ptr()),
        fFlags: (FOF_ALLOWUNDO | FOF_WANTNUKEWARNING | FOF_SILENT).0 as u16, ..Default::default() };
    let r = unsafe { SHFileOperationW(&mut op) };
    if r != 0 { return err(format!("Windows couldn't move that to the Recycle Bin (code {r:#x})")); }
    if op.fAnyOperationsAborted.as_bool() { return err("the move to the Recycle Bin was stopped (the user said no, or Windows couldn't recycle it)"); }
    if let Some(u) = items.iter().find(|u| exists(u)) { return err(format!("{} is still there; Windows didn't recycle it", u.display())); }
    Ok(())
}
#[cfg(not(windows))]
fn trash(&self, items: &[PathBuf]) -> Result<(), String> {
    let Some(bin) = self.bin.clone() else { return err("no Recycle Bin in the stand-in (TACT_TEST_TRASH)") };
    fs::create_dir_all(&bin).map_err(plain)?;
    for (i, u) in items.iter().enumerate() {
        let stamp = std::time::SystemTime::now().duration_since(std::time::UNIX_EPOCH).map(|d| d.as_nanos()).unwrap_or(0);
        fs::rename(u, bin.join(format!("{stamp}-{i}-{}", name_of(u)))).map_err(plain)?;
    }
    Ok(())
}
}

#[cfg(windows)]
fn open(u: &Path) -> Result<(), String> {
    use windows::core::{w, PCWSTR};
    use windows::Win32::UI::Shell::ShellExecuteW;
    use windows::Win32::UI::WindowsAndMessaging::SW_SHOWNORMAL;
    let p: Vec<u16> = u.as_os_str().to_string_lossy().encode_utf16().chain([0]).collect();
    let r = unsafe { ShellExecuteW(None, w!("open"), PCWSTR(p.as_ptr()), None, None, SW_SHOWNORMAL) };
    if r.0 as isize <= 32 { return err(format!("couldn't open {} (nothing on this PC opens it?)", name_of(u))); }
    Ok(())
}
#[cfg(not(windows))]
fn open(u: &Path) -> Result<(), String> { eprintln!("[stub] would open {}", u.display()); Ok(()) }

/// File Explorer, with the item selected (no program is started by Tact: the shell shows it).
#[cfg(windows)]
fn reveal(u: &Path) -> Result<(), String> {
    use windows::core::PCWSTR;
    use windows::Win32::System::Com::{CoInitializeEx, COINIT_APARTMENTTHREADED};
    use windows::Win32::UI::Shell::{ILCreateFromPathW, ILFree, SHOpenFolderAndSelectItems};
    let p: Vec<u16> = u.as_os_str().to_string_lossy().encode_utf16().chain([0]).collect();
    unsafe {
        let _ = CoInitializeEx(None, COINIT_APARTMENTTHREADED);
        let pidl = ILCreateFromPathW(PCWSTR(p.as_ptr()));
        if pidl.is_null() { return err(format!("couldn't find {} to show it", name_of(u))); }
        let r = SHOpenFolderAndSelectItems(pidl, None, 0);
        ILFree(Some(pidl));
        r.map_err(|e| format!("files: couldn't show it in File Explorer ({e})"))
    }
}
#[cfg(not(windows))]
fn reveal(u: &Path) -> Result<(), String> { eprintln!("[stub] would show {}", u.display()); Ok(()) }

pub fn perform(a: &Value, private: bool) -> Result<Value, String> {
    if private { return err("file access is off in private mode"); }
    Files::new()?.run(a)
}

#[cfg(test)]
mod tests {
    use super::*;

    fn sandbox(tag: &str) -> (PathBuf, Files) {
        let root = std::env::temp_dir().join(format!("tact-files-{tag}-{}", std::process::id()));
        let _ = fs::remove_dir_all(&root);
        let home = root.join("home");
        fs::create_dir_all(home.join("Documents")).unwrap();
        fs::create_dir_all(home.join("AppData/Roaming")).unwrap();
        fs::create_dir_all(home.join(".ssh")).unwrap();
        let f = Files::at(&home, Some(root.join("bin"))).unwrap();
        (root, f)
    }
    fn run(f: &Files, v: Value) -> Result<Value, String> { f.run(&v) }

    #[test]
    fn limits() {
        let (root, f) = sandbox("limits");
        fs::write(root.join("outside.txt"), "x").unwrap();
        for (what, v) in [
            ("outside", json!({ "op": "read", "path": root.join("outside.txt").to_string_lossy() })),
            ("up and out", json!({ "op": "read", "path": "~/Documents/../../outside.txt" })),
            ("AppData", json!({ "op": "list", "path": "~/AppData/Roaming" })),
            ("dot folder", json!({ "op": "list", "path": "~/.ssh" })),
            ("hidden inside", json!({ "op": "read", "path": "~/Documents/.secret/x.txt" })),
            ("own folder trash", json!({ "op": "trash", "path": "~/Documents", "dry": true })),
            ("home trash", json!({ "op": "trash", "path": "~", "dry": true })),
            (".bat", json!({ "op": "write", "path": "~/Documents/x.bat", "text": "x", "dry": true })),
            (".lnk", json!({ "op": "write", "path": "~/Documents/x.LNK", "text": "x", "dry": true })),
            ("trailing dot", json!({ "op": "write", "path": "~/Documents/x.exe.", "text": "x", "dry": true })),
            ("stream", json!({ "op": "write", "path": "~/Documents/x.txt:hidden", "text": "x", "dry": true })),
            ("device", json!({ "op": "write", "path": "~/Documents/con.txt", "text": "x", "dry": true })),
            ("secret write", json!({ "op": "write", "path": "~/Documents/passwords.txt", "text": "x", "dry": true })),
            ("unknown op", json!({ "op": "delete", "path": "~/Documents" })),
        ] {
            assert!(run(&f, v).is_err(), "{what} was not refused");
        }
        #[cfg(unix)]
        {
            std::os::unix::fs::symlink(&root, f.home.join("Documents/way-out")).unwrap();
            assert!(run(&f, json!({ "op": "read", "path": "~/Documents/way-out/outside.txt" })).is_err(), "a link led outside");
        }
        let _ = fs::remove_dir_all(&root);
    }

    #[test]
    fn a_whole_job() {
        let (root, f) = sandbox("job");
        let w = run(&f, json!({ "op": "write", "path": "~/Documents/Notes/hello.txt", "text": "blue heron" })).unwrap();
        assert_eq!(w["written"], json!("~/Documents/Notes/hello.txt"));
        assert!(run(&f, json!({ "op": "write", "path": "~/Documents/Notes/hello.txt", "text": "x" })).is_err(), "overwrite without asking");
        let d = run(&f, json!({ "op": "write", "path": "~/Documents/Notes/hello.txt", "text": "grey heron", "overwrite": true, "dry": true })).unwrap();
        assert_eq!(d["would"], json!("replace"));
        run(&f, json!({ "op": "write", "path": "~/Documents/Notes/hello.txt", "text": "grey heron", "overwrite": true })).unwrap();
        // (on Windows the old version goes to the real Recycle Bin, which the test can't count)
        if cfg!(not(windows)) { assert_eq!(fs::read_dir(root.join("bin")).unwrap().count(), 1, "the old version went to the bin"); }
        let r = run(&f, json!({ "op": "read", "path": "~/Documents/Notes/hello.txt" })).unwrap();
        assert_eq!(r["text"], json!("grey heron"));
        run(&f, json!({ "op": "mkdir", "path": "~/Documents/Sorted" })).unwrap();
        let m = run(&f, json!({ "op": "move", "from": "~/Documents/Notes/hello.txt", "to": "~/Documents/Sorted" })).unwrap();
        assert_eq!(m["moved"][0]["to"], json!("~/Documents/Sorted/hello.txt"));
        run(&f, json!({ "op": "copy", "from": "~/Documents/Sorted", "to": "~/Documents/Copy" })).unwrap();
        // "to" an existing folder puts it inside (as on the Mac); the same again would overwrite: refused
        let c = run(&f, json!({ "op": "copy", "from": "~/Documents/Sorted", "to": "~/Documents/Copy" })).unwrap();
        assert_eq!(c["copied"][0]["to"], json!("~/Documents/Copy/Sorted"));
        assert!(run(&f, json!({ "op": "copy", "from": "~/Documents/Sorted", "to": "~/Documents/Copy" })).is_err(), "copy over");
        let l = run(&f, json!({ "op": "list", "path": "~" })).unwrap();
        let names: Vec<&str> = l["items"].as_array().unwrap().iter().map(|i| i["name"].as_str().unwrap()).collect();
        assert_eq!(names, ["Documents"], "AppData and dot folders aren't listed");
        let found = run(&f, json!({ "op": "find", "text": "GREY", "in": "~/Documents" })).unwrap();
        assert_eq!(found["count"], json!(3), "{found}");
        let t = run(&f, json!({ "op": "trash", "path": ["~/Documents/Copy", "~/Documents/Sorted/hello.txt"], "dry": true })).unwrap();
        assert_eq!((t["would"].clone(), t["folders"].clone()), (json!("trash"), json!(1)));
        run(&f, json!({ "op": "trash", "path": ["~/Documents/Copy", "~/Documents/Sorted/hello.txt"] })).unwrap();
        assert!(!f.home.join("Documents/Copy").exists());
        assert!(run(&f, json!({ "op": "open", "path": "~/Documents/Sorted" })).is_ok());
        fs::write(f.home.join("Documents/run.ps1"), "x").unwrap();
        assert!(run(&f, json!({ "op": "open", "path": "~/Documents/run.ps1" })).is_err(), "a script was opened");
        let _ = fs::remove_dir_all(&root);
    }

    #[test]
    fn folders_backed_up_to_onedrive() {
        let (root, mut f) = sandbox("onedrive");
        let od = f.home.join("OneDrive - Contoso");
        fs::create_dir_all(od.join("Documents")).unwrap();
        f.known.retain(|(n, _)| n != "Documents");
        f.known.push(("Documents".into(), od.join("Documents")));
        f.known.push(("OneDrive".into(), od.clone()));
        let w = run(&f, json!({ "op": "write", "path": "~/Documents/a.txt", "text": "x" })).unwrap();
        assert_eq!(w["written"], json!("~/OneDrive - Contoso/Documents/a.txt"), "~/Documents means the real Documents");
        assert!(od.join("Documents/a.txt").exists());
        for p in ["~/Documents", "~/OneDrive - Contoso", "~/OneDrive - Contoso/Documents"] {
            assert!(run(&f, json!({ "op": "trash", "path": p, "dry": true })).is_err(), "{p} could be binned");
            assert!(run(&f, json!({ "op": "move", "from": p, "to": "~/Elsewhere" })).is_err(), "{p} could be moved");
        }
        fs::create_dir_all(f.home.join("Videos")).unwrap();
        assert_eq!(run(&f, json!({ "op": "list", "path": "~/Movies" })).unwrap()["path"], json!("~/Videos"));
        let _ = fs::remove_dir_all(&root);
    }

    #[test]
    fn secrets_and_documents() {
        assert!(secret_name("id_rsa") && secret_name("My Passwords.xlsx") && secret_name("private key.txt") && secret_name("recovery-codes.txt") && secret_name(".env"));
        assert!(!secret_name("holiday.jpg") && !secret_name("private notes.txt"));
        assert_eq!(rtf_text(br"{\rtf1\ansi{\fonttbl{\f0 Calibri;}}\f0 Hello\par W\'f6rld \u8364?5}"), "Hello\nWörld €5");
        assert_eq!(unescape("a &amp; b &#233; &#x20AC;"), "a & b é €");
        assert_eq!(local_time(std::time::UNIX_EPOCH + Duration::from_secs(1_797_640_508)), "2026-12-19 00:35:08");
        // A Word file (zipped XML, as Word saves it) and a PDF
        let dir = std::env::temp_dir().join(format!("tact-docs-{}", std::process::id()));
        fs::create_dir_all(&dir).unwrap();
        let docx = dir.join("note.docx");
        let mut z = zip::ZipWriter::new(fs::File::create(&docx).unwrap());
        z.start_file("word/document.xml", zip::write::SimpleFileOptions::default().compression_method(zip::CompressionMethod::Deflated)).unwrap();
        std::io::Write::write_all(&mut z, br#"<w:document><w:body><w:p><w:r><w:t>Blue heron</w:t></w:r><w:r><w:tab/><w:t>&amp; egret</w:t></w:r></w:p><w:p><w:r><w:t>Second line</w:t></w:r></w:p></w:body></w:document>"#).unwrap();
        z.finish().unwrap();
        assert_eq!(read_text(&docx).unwrap(), "Blue heron\t& egret\nSecond line\n");
        let pdf = read_text(&PathBuf::from(env!("CARGO_MANIFEST_DIR")).join("../tests/fixtures/hello.pdf")).unwrap();
        assert!(pdf.contains("Blue heron at the pond"), "{pdf:?}");
        fs::write(dir.join("bad.pdf"), "not a pdf").unwrap();
        assert!(read_text(&dir.join("bad.pdf")).is_err());
        fs::write(dir.join("u16.txt"), [0xFF, 0xFE, b'h', 0, 0xE9, 0]).unwrap();
        assert_eq!(read_text(&dir.join("u16.txt")).unwrap(), "hé");
        let _ = fs::remove_dir_all(&dir);
        let mut v = vec!["file10", "File9", "a"]; v.sort_by_key(|s| natural_key(s)); assert_eq!(v, ["a", "File9", "file10"]);
    }
}
