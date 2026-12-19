//! API keys in Windows Credential Manager (the Keychain's counterpart). Generic credentials named
//! "dev.antdrive.keys/<provider>@<host>", for this signed-in person only. The key is typed into
//! Windows' own credentials box; no command ever returns it.

use windows::core::{BOOL, HSTRING, PCWSTR, PWSTR};
const CREDUI_MAX_PASSWORD_LENGTH: u32 = 256;
use windows::Win32::Foundation::*;
use windows::Win32::Security::Credentials::*;

fn target(acct: &str) -> HSTRING { HSTRING::from(format!("dev.antdrive.keys/{acct}")) }

pub fn cred_get(acct: &str) -> Option<String> {
    let t = target(acct);
    unsafe {
        let mut p: *mut CREDENTIALW = std::ptr::null_mut();
        CredReadW(PCWSTR(t.as_ptr()), CRED_TYPE_GENERIC, None, &mut p).ok()?;
        let c = &*p;
        let bytes = std::slice::from_raw_parts(c.CredentialBlob, c.CredentialBlobSize as usize).to_vec();
        CredFree(p as *const _);
        String::from_utf8(bytes).ok()
    }
}

pub fn cred_set(acct: &str, value: &str, label: &str) -> bool {
    let t = target(acct);
    let comment = HSTRING::from(label);
    let user = HSTRING::from("Tact");
    let mut blob = value.as_bytes().to_vec();
    let c = CREDENTIALW {
        Type: CRED_TYPE_GENERIC,
        TargetName: PWSTR(t.as_ptr() as *mut _),
        Comment: PWSTR(comment.as_ptr() as *mut _),
        CredentialBlobSize: blob.len() as u32,
        CredentialBlob: blob.as_mut_ptr(),
        Persist: CRED_PERSIST_LOCAL_MACHINE,
        UserName: PWSTR(user.as_ptr() as *mut _),
        ..Default::default()
    };
    let ok = unsafe { CredWriteW(&c, 0).is_ok() };
    blob.fill(0);
    ok
}

pub fn cred_delete(acct: &str) -> bool {
    let t = target(acct);
    unsafe { CredDeleteW(PCWSTR(t.as_ptr()), CRED_TYPE_GENERIC, None).is_ok() || GetLastError() == ERROR_NOT_FOUND }
}

/// Windows' own credentials box: the person pastes the key as the "password".
/// Returns "saved", "cancelled" or why not; never the key.
pub fn key_prompt(provider: &str, name: &str, host: &str) -> String {
    let caption = HSTRING::from(format!("{name} API key"));
    let message = HSTRING::from(format!("Paste your key for {name} as the password. It is saved in Windows Credential Manager and is only ever sent to {host}. Tact's window and its logs never see it."));
    let info = CREDUI_INFOW {
        cbSize: std::mem::size_of::<CREDUI_INFOW>() as u32,
        pszMessageText: PCWSTR(message.as_ptr()),
        pszCaptionText: PCWSTR(caption.as_ptr()),
        ..Default::default()
    };
    let t = HSTRING::from(format!("Tact {name}"));
    let mut user = [0u16; 64];
    for (i, u) in provider.encode_utf16().take(63).enumerate() { user[i] = u; }
    let mut pass = vec![0u16; (CREDUI_MAX_PASSWORD_LENGTH + 1) as usize];
    let mut save = BOOL(0);
    let r = unsafe {
        CredUIPromptForCredentialsW(Some(&info), PCWSTR(t.as_ptr()), None, 0, &mut user, &mut pass, Some(&mut save),
            CREDUI_FLAGS_GENERIC_CREDENTIALS | CREDUI_FLAGS_DO_NOT_PERSIST | CREDUI_FLAGS_KEEP_USERNAME | CREDUI_FLAGS_ALWAYS_SHOW_UI)
    };
    let n = pass.iter().position(|&c| c == 0).unwrap_or(pass.len());
    let key = String::from_utf16_lossy(&pass[..n]).trim().to_string();
    pass.fill(0);
    if r == ERROR_CANCELLED { return "cancelled".into(); }
    if r != NO_ERROR { return format!("the Windows box failed ({}); nothing was saved", r.0); }
    if key.len() < 8 { return "that doesn't look like a key (too short); nothing was saved".into(); }
    if cred_set(&crate::llm::account(provider, host), &key, &format!("Tact: {provider} API key ({host})")) { "saved".into() } else { "Windows Credential Manager refused to save it".into() }
}
