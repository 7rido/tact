//! Planning with the person's own API key (Claude's Messages API, or OpenAI-style chat completions
//! for DeepSeek and others). A port of Llm.swift: same commands, same rules.
//!   * The key lives in Windows Credential Manager under "dev.antdrive.keys/<provider>@<host>", is
//!     typed into a native box by the person, and no command ever returns it.
//!   * A key is only ever sent to the host it was saved for.
//!   * https only (plain http only to this PC, for a local model); redirects are not followed.
//!   * Pictures: only files this helper wrote itself.

use crate::backend;
use crate::out::{err, event, ok};
use base64::Engine;
use serde_json::{json, Value};
use std::collections::HashSet;
use std::io::{BufRead, BufReader};
use std::sync::{Mutex, OnceLock};
use std::time::{Duration, Instant};

static CANCELLED: Mutex<Option<HashSet<String>>> = Mutex::new(None);

pub fn is_local(host: &str) -> bool { matches!(host.to_lowercase().as_str(), "127.0.0.1" | "localhost" | "::1" | "[::1]") }
pub fn account(provider: &str, host: &str) -> String { format!("{provider}@{}", host.to_lowercase()) }

/// https anywhere; http only to this PC. Returns the full URL and the host.
pub fn endpoint(base: &str, path: &str) -> Result<(String, String), String> {
    let t = base.trim().trim_end_matches('/');
    let (scheme, rest) = t.split_once("://").ok_or("that provider address isn't a web address")?;
    let host_port = rest.split('/').next().unwrap_or("");
    if host_port.is_empty() || host_port.contains('@') { return Err("that provider address isn't a web address".into()); }
    let host = if host_port.starts_with('[') { host_port.split(']').next().unwrap_or("").to_string() + "]" }
               else { host_port.split(':').next().unwrap_or("").to_string() };
    let scheme = scheme.to_lowercase();
    if !(scheme == "https" || (scheme == "http" && is_local(&host))) {
        return Err("only https provider addresses are called (http only for a model on this PC)".into());
    }
    Ok((format!("{t}{path}"), host))
}

fn test_key(host: &str) -> Option<String> {
    if is_local(host) { std::env::var("ANTDRIVE_TEST_KEY").ok() } else { None }
}
pub fn has_key(provider: &str, host: &str) -> bool {
    test_key(host).is_some() || backend::cred_get(&account(provider, host)).is_some()
}
fn key_for(provider: &str, host: &str) -> Option<String> {
    test_key(host).or_else(|| backend::cred_get(&account(provider, host)))
}

pub fn cancel(rid: &str) {
    CANCELLED.lock().unwrap_or_else(|e| e.into_inner()).get_or_insert_with(HashSet::new).insert(rid.to_string());
}
fn is_cancelled(rid: &str) -> bool {
    CANCELLED.lock().unwrap_or_else(|e| e.into_inner()).as_ref().is_some_and(|s| s.contains(rid))
}

pub fn start(id: u64, args: Value) {
    let rid = args["rid"].as_str().map(str::to_string).unwrap_or_else(|| id.to_string());
    std::thread::spawn(move || {
        match run(&rid, &args) {
            Ok(v) => ok(id, v),
            Err(e) if e == "cancelled" => err(id, "cancelled", "cancelled"),
            Err(e) => err(id, "llm_failed", e),
        }
        if let Some(s) = CANCELLED.lock().unwrap_or_else(|e| e.into_inner()).as_mut() { s.remove(&rid); }
    });
}

/// One agent for every call: ureq keeps finished connections in its pool, so later plans reuse the
/// connection to the provider instead of a new DNS, TCP and TLS setup each time. Redirects are never
/// followed. A clone shares the same pool. (ureq only pools a connection whose answer was read to
/// its end: Claude's stream is; a chat-completions stream left at "[DONE]" closes as before.)
fn agent() -> ureq::Agent {
    static AGENT: OnceLock<ureq::Agent> = OnceLock::new();
    AGENT.get_or_init(|| {
        ureq::AgentBuilder::new().redirects(0).timeout_connect(Duration::from_secs(15)).timeout_read(Duration::from_secs(180)).build()
    }).clone()
}

fn own_file(p: &str) -> Result<Vec<u8>, String> {
    let tmp = std::env::temp_dir();
    let path = std::path::Path::new(p);
    let canon = path.canonicalize().map_err(|_| "that picture or clip isn't one of Tact's own")?;
    let tmp = tmp.canonicalize().unwrap_or(tmp);
    if !canon.starts_with(&tmp) || !canon.to_string_lossy().contains("antdrive-") {
        return Err("that picture or clip isn't one of Tact's own".into());
    }
    std::fs::read(&canon).map_err(|_| "that picture couldn't be read".into())
}

fn run(rid: &str, args: &Value) -> Result<Value, String> {
    let (Some(provider), Some(base), Some(model), Some(prompt)) =
        (args["provider"].as_str(), args["base_url"].as_str(), args["model"].as_str(), args["prompt"].as_str()) else {
        return Err("llm needs provider, base_url, model and prompt".into());
    };
    let claude = args["kind"].as_str() == Some("anthropic");
    let (url, host) = endpoint(base, if claude { "/messages" } else { "/chat/completions" })?;
    let key = key_for(provider, &host).ok_or_else(|| format!("no key is saved for {provider} ({host}). Say \"add {provider} key\""))?;
    let b64 = base64::engine::general_purpose::STANDARD;

    let images: Vec<&str> = args["images"].as_array().map(|a| a.iter().filter_map(Value::as_str).take(6).collect()).unwrap_or_default();
    let content = if images.is_empty() { json!(prompt) } else {
        let mut parts = Vec::new();
        for p in images {
            let d = b64.encode(own_file(p)?);
            parts.push(if claude { json!({ "type": "image", "source": { "type": "base64", "media_type": "image/jpeg", "data": d } }) }
                       else { json!({ "type": "image_url", "image_url": { "url": format!("data:image/jpeg;base64,{d}") } }) });
        }
        parts.push(json!({ "type": "text", "text": prompt }));
        Value::Array(parts)
    };
    let max_tokens = args["max_tokens"].as_u64().unwrap_or(2000).clamp(16, 8000);
    let mut body = json!({ "model": model, "messages": [{ "role": "user", "content": content }], "stream": true, "max_tokens": max_tokens });
    let mut req = agent().post(&url).set("Content-Type", "application/json");
    if claude {
        body["max_tokens"] = json!(16000);
        if let Some(e) = args["effort"].as_str().filter(|e| ["low", "medium", "high", "xhigh", "max"].contains(e)) {
            body["output_config"] = json!({ "effort": e });
        }
        req = req.set("x-api-key", &key).set("anthropic-version", "2026-10-21");
        if model == "claude-opus-5-5" || model == "claude-sonnet-5-5" || model.starts_with("claude-fable-5") {
            body["fallbacks"] = json!("default");
            req = req.set("anthropic-beta", "server-side-fallback-2026-07-01");
        }
    } else {
        if let Some(extra) = args["extra"].as_object() {
            for (k, v) in extra { if !["model", "messages", "stream"].contains(&k.as_str()) { body[k] = v.clone(); } }
        }
        req = req.set("Authorization", &format!("Bearer {key}"));
    }
    let t0 = Instant::now();
    let resp = match req.send_string(&body.to_string()) {
        Ok(r) => r,
        Err(ureq::Error::Status(status, r)) => {
            let raw = r.into_string().unwrap_or_default();
            let said = if status == 401 || status == 403 { String::new() } else {
                serde_json::from_str::<Value>(&raw).ok().and_then(|v| v["error"]["message"].as_str().map(|s| s.chars().take(160).collect())).unwrap_or_default()
            };
            let why = match status {
                401 | 403 => format!("the key was refused. Say \"change {provider} key\" to enter it again"),
                402 => "the account has no balance left".into(),
                404 => format!("the address or the model name wasn't found ({model})"),
                429 => "too many requests just now; try again in a moment".into(),
                500..=599 => format!("the provider had a problem ({status}); try again in a moment"),
                300..=399 => "the provider's address redirects elsewhere, which Tact doesn't follow".into(),
                _ => format!("the provider answered {status}"),
            };
            return Err(if said.is_empty() { why } else { format!("{why}: {said}") });
        }
        Err(e) => return Err(format!("couldn't reach the provider: {e}")),
    };
    if (300..400).contains(&resp.status()) { return Err("the provider's address redirects elsewhere, which Tact doesn't follow".into()); }
    let mut text = String::new();
    let mut first: Option<u128> = None;
    let mut usage = Value::Null;
    for line in BufReader::new(resp.into_reader()).lines() {
        if is_cancelled(rid) { return Err("cancelled".into()); }
        let line = line.map_err(|e| format!("the answer broke off: {e}"))?;
        let Some(payload) = line.strip_prefix("data:").map(str::trim) else { continue };
        if payload == "[DONE]" { break; }
        let Ok(obj) = serde_json::from_str::<Value>(payload) else { continue };
        if obj["usage"].is_object() { usage = obj["usage"].clone(); }
        let delta = if claude {
            match obj["type"].as_str() {
                Some("content_block_delta") if obj["delta"]["type"] == "text_delta" => obj["delta"]["text"].as_str().map(str::to_string),
                Some("message_delta") => {
                    if obj["delta"]["stop_reason"] == "refusal" { return Err("the model declined this request".into()); }
                    if obj["usage"].is_object() { usage = obj["usage"].clone(); }
                    None
                }
                Some("error") => return Err(obj["error"]["message"].as_str().unwrap_or("the provider reported an error").chars().take(200).collect()),
                _ => None,
            }
        } else {
            obj["choices"][0]["delta"]["content"].as_str().map(str::to_string)
        };
        if let Some(d) = delta.filter(|d| !d.is_empty()) {
            first.get_or_insert(t0.elapsed().as_millis());
            text.push_str(&d);
            event("llm_delta", json!({ "rid": rid, "text": d }));
        }
    }
    Ok(json!({ "text": text, "ms_first": first, "ms_total": t0.elapsed().as_millis() as u64, "usage": usage, "model": model }))
}

/// Does the provider take the saved key, and which models does it list? (GET <base>/models)
pub fn check(args: &Value) -> Value {
    let p = args["provider"].as_str().unwrap_or("");
    let Ok((url, host)) = endpoint(args["base_url"].as_str().unwrap_or(""), "/models") else {
        return json!({ "ok": false, "why": "that provider address isn't usable" });
    };
    let Some(key) = key_for(p, &host) else { return json!({ "ok": false, "why": "no key is saved" }) };
    let mut req = agent().get(&url);
    req = if args["kind"].as_str() == Some("anthropic") { req.set("x-api-key", &key).set("anthropic-version", "2026-10-21") }
          else { req.set("Authorization", &format!("Bearer {key}")) };
    match req.call() {
        Ok(r) => {
            let v: Value = r.into_string().ok().and_then(|s| serde_json::from_str(&s).ok()).unwrap_or_default();
            let ids: Vec<Value> = v["data"].as_array().map(|a| a.iter().filter_map(|m| m["id"].as_str().map(|s| json!(s))).take(200).collect()).unwrap_or_default();
            json!({ "ok": true, "status": 200, "models": ids })
        }
        Err(ureq::Error::Status(s, _)) if s == 401 || s == 403 => json!({ "ok": false, "status": s, "why": format!("{host} refused the key") }),
        Err(ureq::Error::Status(s, _)) => json!({ "ok": false, "status": s, "why": format!("{host} answered {s}, so the key couldn't be checked") }),
        Err(_) => json!({ "ok": false, "why": format!("couldn't reach {host}") }),
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    #[test]
    fn endpoints() {
        assert_eq!(endpoint("https://api.deepseek.com/", "/chat/completions").unwrap(), ("https://api.deepseek.com/chat/completions".into(), "api.deepseek.com".into()));
        assert!(endpoint("http://api.deepseek.com", "/x").is_err());
        assert!(endpoint("http://127.0.0.1:8080/v1", "/x").is_ok());
        assert!(endpoint("https://user@evil.com", "/x").is_err());
        assert!(endpoint("ftp://x", "/x").is_err());
    }
}
