use crate::crypto_host::{
    aes_crypt_aad, decode_bytes, encode_bytes, gunzip_bytes, hash_bytes, hmac_bytes, parse_m3u8, random_hex,
    rsa_encrypt, rsa_verify, unpack_packer,
};
use crate::html_host::HtmlSession;
use crate::models::{CookieShareRule, InstalledPlugin, PLUGIN_COMPAT_VERSION};
use crate::security::{substitute_secrets, DomainPolicy, DomainRule};
use parking_lot::Mutex;
use rquickjs::{Context, Function, Runtime};
use serde::{Deserialize, Serialize};
use serde_json::{json, Value};
use std::collections::{HashMap, HashSet};
use std::path::{Path, PathBuf};
use std::sync::Arc;
use url::Url;

#[derive(Debug, Clone, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct StoredCookie {
    pub name: String,
    pub value: String,
    pub domain: String,
    #[serde(default = "default_cookie_path")]
    pub path: String,
    #[serde(default)]
    pub secure: bool,
    #[serde(default)]
    pub expires_ms: Option<i64>,
}

fn default_cookie_path() -> String {
    "/".to_string()
}

fn is_valid_cookie_name(name: &str) -> bool {
    !name.is_empty()
        && name.len() <= 128
        && !name
            .chars()
            .any(|c| c == ';' || c == '=' || c == '\r' || c == '\n' || c.is_whitespace())
}

fn sanitize_cookie_map(raw: Option<&Value>, settings: &HashMap<String, String>) -> Vec<(String, String)> {
    let mut out = Vec::new();
    let Some(obj) = raw.and_then(|v| v.as_object()) else {
        return out;
    };
    let mut keys: Vec<&String> = obj.keys().collect();
    keys.sort();
    for k in keys {
        let name = k.trim();
        if !is_valid_cookie_name(name) {
            continue;
        }
        let v = &obj[k];
        let raw_val = match v {
            Value::String(s) => s.clone(),
            Value::Null => String::new(),
            other => other.to_string(),
        };
        let val = substitute_secrets(&raw_val, settings)
            .replace('\r', "")
            .replace('\n', "");
        if val.len() <= 4096 && !val.contains(';') {
            out.push((name.to_string(), val));
        }
    }
    out
}

pub fn load_plugin_cookies(dir: &Path) -> Vec<StoredCookie> {
    let p = dir.join("cookies.json");
    std::fs::read(&p)
        .ok()
        .and_then(|b| serde_json::from_slice::<Vec<StoredCookie>>(&b).ok())
        .unwrap_or_default()
}

pub fn save_plugin_cookies(dir: &Path, cookies: &[StoredCookie], persist_session: bool) {
    let now = chrono::Utc::now().timestamp_millis();
    let kept: Vec<&StoredCookie> = cookies
        .iter()
        .filter(|c| {
            if let Some(exp) = c.expires_ms {
                exp > now
            } else {
                persist_session
            }
        })
        .collect();
    if let Ok(bytes) = serde_json::to_vec_pretty(&kept) {
        let p = dir.join("cookies.json");
        let tmp = dir.join("cookies.json.tmp");
        if std::fs::write(&tmp, bytes).is_ok() {
            let _ = std::fs::rename(&tmp, &p);
        }
    }
}

pub fn clear_plugin_cookies(dir: &Path) {
    let _ = std::fs::remove_file(dir.join("cookies.json"));
}

/// Derives parent registrable domain (e.g. `y.qq.com` -> `.qq.com`) so imported login cookies
/// work seamlessly across sibling API subdomains (e.g. `u.y.qq.com`, `c.y.qq.com`).
fn parent_cookie_domain(host: &str) -> Option<String> {
    let h = host.trim().trim_start_matches('.').to_ascii_lowercase();
    let parts: Vec<&str> = h.split('.').filter(|p| !p.is_empty()).collect();
    if parts.len() < 3 {
        return None;
    }
    let last2 = format!("{}.{}", parts[parts.len() - 2], parts[parts.len() - 1]);
    let root = if matches!(
        last2.as_str(),
        "com.cn" | "net.cn" | "org.cn" | "co.kr" | "co.jp" | "co.uk"
    ) && parts.len() >= 4
    {
        format!("{}.{}", parts[parts.len() - 3], last2)
    } else {
        last2
    };
    Some(format!(".{}", root))
}

/// Imports cookies pasted by the user (either raw `Cookie:` header / `k=v; k2=v2` lines,
/// or a JSON array exported by browser Cookie-Editor/EditThisCookie) into this plugin's jar.
pub fn import_raw_cookies(
    dir: &Path,
    target_url: &str,
    raw: &str,
    extra_domains: &[String],
) -> Result<usize, String> {
    let trimmed = raw.trim();
    if trimmed.is_empty() {
        return Err("请粘贴有效的 Cookie 内容".into());
    }
    let default_host = Url::parse(target_url)
        .ok()
        .and_then(|u| u.host_str().map(|h| h.to_ascii_lowercase()))
        .or_else(|| {
            extra_domains
                .iter()
                .map(|d| d.trim_start_matches("*.").to_ascii_lowercase())
                .find(|d| !d.is_empty())
        })
        .ok_or_else(|| "无法确定目标域名".to_string())?;

    let now = chrono::Utc::now().timestamp_millis();
    let default_exp = now + 30 * 24 * 3600 * 1000;
    let mut jar = load_plugin_cookies(dir);
    let mut added = 0usize;

    fn upsert(jar: &mut Vec<StoredCookie>, added: &mut usize, c: StoredCookie) {
        jar.retain(|x| !(x.name == c.name && x.domain.eq_ignore_ascii_case(&c.domain) && x.path == c.path));
        jar.push(c);
        *added += 1;
    }

    // 1) Support JSON array export (Cookie-Editor / EditThisCookie)
    if trimmed.starts_with('[') {
        if let Ok(arr) = serde_json::from_str::<Vec<Value>>(trimmed) {
            for item in arr {
                let name = item.get("name").and_then(|v| v.as_str()).unwrap_or("").trim();
                let value = item.get("value").and_then(|v| v.as_str()).unwrap_or("").trim();
                if !is_valid_cookie_name(name) {
                    continue;
                }
                let dom = item
                    .get("domain")
                    .and_then(|v| v.as_str())
                    .map(|s| s.trim().to_ascii_lowercase())
                    .filter(|s| !s.is_empty())
                    .unwrap_or_else(|| default_host.clone());
                let path = item
                    .get("path")
                    .and_then(|v| v.as_str())
                    .filter(|s| !s.is_empty())
                    .unwrap_or("/")
                    .to_string();
                let secure = item.get("secure").and_then(|v| v.as_bool()).unwrap_or(false);
                let exp = item
                    .get("expirationDate")
                    .or_else(|| item.get("expires"))
                    .and_then(|v| v.as_f64())
                    .map(|sec| {
                        if sec > 1e12 {
                            sec as i64
                        } else {
                            (sec * 1000.0) as i64
                        }
                    })
                    .filter(|&ms| ms > now)
                    .or(Some(default_exp));
                upsert(
                    &mut jar,
                    &mut added,
                    StoredCookie {
                        name: name.to_string(),
                        value: value.to_string(),
                        domain: dom,
                        path,
                        secure,
                        expires_ms: exp,
                    },
                );
            }
            if added > 0 {
                save_plugin_cookies(dir, &jar, true);
                return Ok(added);
            }
        }
    }

    // 2) Raw Cookie header (`Cookie: a=1; b=2` or newline-separated `k=v`)
    let cleaned = trimmed
        .strip_prefix("Cookie:")
        .or_else(|| trimmed.strip_prefix("cookie:"))
        .unwrap_or(trimmed);
    let parent_dom = parent_cookie_domain(&default_host);
    for seg in cleaned.split(|c| c == ';' || c == '\n' || c == '\r') {
        let part = seg.trim();
        let Some((k, v)) = part.split_once('=') else {
            continue;
        };
        let name = k.trim();
        let val = v.trim();
        if !is_valid_cookie_name(name) || val.is_empty() {
            continue;
        }
        // Skip common Set-Cookie attribute tokens if user pasted a raw Set-Cookie line
        if matches!(
            name.to_ascii_lowercase().as_str(),
            "path" | "domain" | "expires" | "max-age" | "samesite" | "priority"
        ) {
            continue;
        }
        let target_dom = parent_dom.clone().unwrap_or_else(|| default_host.clone());
        upsert(
            &mut jar,
            &mut added,
            StoredCookie {
                name: name.to_string(),
                value: val.to_string(),
                domain: target_dom,
                path: "/".into(),
                secure: false,
                expires_ms: Some(default_exp),
            },
        );
    }

    if added == 0 {
        return Err("未能从粘贴内容中识别到有效的 key=value Cookie".into());
    }
    save_plugin_cookies(dir, &jar, true);
    Ok(added)
}

pub fn cookie_header_for_url(
    cookies: &[StoredCookie],
    url: &Url,
    share_rules: &[CookieShareRule],
) -> Option<String> {
    let host = url.host_str()?.to_ascii_lowercase();
    let path = if url.path().is_empty() { "/" } else { url.path() };
    let is_https = url.scheme().eq_ignore_ascii_case("https");
    let now = chrono::Utc::now().timestamp_millis();

    let mut pairs: Vec<(String, String)> = Vec::new();
    let mut seen: HashSet<String> = HashSet::new();

    for c in cookies {
        if let Some(exp) = c.expires_ms {
            if exp <= now {
                continue;
            }
        }
        if c.secure && !is_https {
            continue;
        }
        let d = c.domain.to_ascii_lowercase();
        let domain_ok = if let Some(stripped) = d.strip_prefix('.') {
            host == stripped || host.ends_with(&d)
        } else {
            host == d || host.ends_with(&format!(".{}", d))
        };
        let cpath = if c.path.is_empty() { "/" } else { c.path.as_str() };
        if domain_ok && path.starts_with(cpath) && seen.insert(c.name.clone()) {
            pairs.push((c.name.clone(), c.value.clone()));
        }
    }

    if is_https && !share_rules.is_empty() {
        for rule in share_rules {
            let target_ok = rule
                .to
                .iter()
                .filter_map(|t| DomainRule::parse(t))
                .any(|dr| dr.matches(&host));
            if !target_ok {
                continue;
            }
            let Some(from_rule) = DomainRule::parse(&rule.from) else {
                continue;
            };
            let from_host = rule.from.trim_start_matches("*.").to_ascii_lowercase();
            let allowed: HashSet<&str> = rule.names.iter().map(|s| s.as_str()).collect();
            for c in cookies {
                if let Some(exp) = c.expires_ms {
                    if exp <= now {
                        continue;
                    }
                }
                if !allowed.contains(c.name.as_str()) || seen.contains(&c.name) {
                    continue;
                }
                let raw_dom = c.domain.to_ascii_lowercase();
                let chost = raw_dom.trim_start_matches('.');
                let parent_match = raw_dom.starts_with('.')
                    && !chost.is_empty()
                    && (from_host == chost || from_host.ends_with(&format!(".{}", chost)));
                if from_rule.matches(chost) || parent_match {
                    seen.insert(c.name.clone());
                    pairs.push((c.name.clone(), c.value.clone()));
                }
            }
        }
    }

    if pairs.is_empty() {
        None
    } else {
        Some(
            pairs
                .into_iter()
                .map(|(k, v)| format!("{}={}", k, v))
                .collect::<Vec<_>>()
                .join("; "),
        )
    }
}

fn parse_and_store_set_cookies(
    jar: &mut Vec<StoredCookie>,
    headers: &reqwest::header::HeaderMap,
    url: &Url,
) -> bool {
    let default_domain = url.host_str().unwrap_or("").to_ascii_lowercase();
    if default_domain.is_empty() {
        return false;
    }
    let now = chrono::Utc::now().timestamp_millis();
    let mut changed = false;
    for hv in headers.get_all(reqwest::header::SET_COOKIE) {
        let Ok(raw) = hv.to_str() else { continue };
        let mut parts = raw.split(';');
        let Some(first) = parts.next() else { continue };
        let Some((name, value)) = first.split_once('=') else {
            continue;
        };
        let name = name.trim().to_string();
        let value = value.trim().to_string();
        if name.is_empty() {
            continue;
        }
        let mut domain = default_domain.clone();
        let mut path = "/".to_string();
        let mut secure = false;
        let mut expires_ms: Option<i64> = None;
        let mut expired = false;

        for attr in parts {
            let trimmed = attr.trim();
            if trimmed.eq_ignore_ascii_case("secure") {
                secure = true;
            } else if let Some((ak, av)) = trimmed.split_once('=') {
                let akl = ak.trim().to_ascii_lowercase();
                let avt = av.trim();
                match akl.as_str() {
                    "domain" => {
                        let d = avt.to_ascii_lowercase();
                        if !d.is_empty() {
                            domain = d;
                        }
                    }
                    "path" => {
                        if !avt.is_empty() {
                            path = avt.to_string();
                        }
                    }
                    "max-age" => {
                        if let Ok(sec) = avt.parse::<i64>() {
                            if sec <= 0 {
                                expired = true;
                            } else {
                                expires_ms = Some(now + sec * 1000);
                            }
                        }
                    }
                    "expires" => {
                        if expires_ms.is_none() {
                            let parsed_ms = chrono::DateTime::parse_from_rfc2822(avt)
                                .map(|dt| dt.timestamp_millis())
                                .ok()
                                .or_else(|| {
                                    chrono::NaiveDateTime::parse_from_str(avt, "%a, %d-%b-%Y %H:%M:%S GMT")
                                        .or_else(|_| {
                                            chrono::NaiveDateTime::parse_from_str(
                                                avt,
                                                "%a, %d %b %Y %H:%M:%S GMT",
                                            )
                                        })
                                        .ok()
                                        .map(|ndt| ndt.and_utc().timestamp_millis())
                                });
                            if let Some(ms) = parsed_ms {
                                if ms <= now {
                                    expired = true;
                                } else {
                                    expires_ms = Some(ms);
                                }
                            }
                        }
                    }
                    _ => {}
                }
            }
        }

        jar.retain(|c| !(c.name == name && c.domain.eq_ignore_ascii_case(&domain) && c.path == path));
        if !expired {
            jar.push(StoredCookie {
                name,
                value,
                domain,
                path,
                secure,
                expires_ms,
            });
            if jar.len() > 300 {
                let drain = jar.len() - 300;
                jar.drain(0..drain);
            }
        }
        changed = true;
    }
    changed
}

/// Exact idj1 trusted prelude matching STV/Plugins/PluginPrelude.swift.
const IDJ1_PRELUDE: &str = r#"
(function (h) {
  'use strict';
  const call = (n, a) => {
    const r = h(n, JSON.stringify(a === undefined ? null : a));
    if (r === undefined || r === null || r === '') return undefined;
    const parsed = JSON.parse(r);
    if (parsed && parsed.__idj_err) {
      const e = new Error(parsed.message || parsed.code || 'Host error');
      e.code = parsed.code || 'E_INTERNAL';
      throw e;
    }
    return parsed.__idj_val;
  };
  const deepFreeze = (o) => {
    for (const k of Object.getOwnPropertyNames(o)) {
      const v = o[k];
      if (v && typeof v === 'object' && !Object.isFrozen(v)) deepFreeze(v);
    }
    return Object.freeze(o);
  };
  const node = (id) => Object.freeze({
    text: () => call('html.text', { id }),
    html: () => call('html.html', { id }),
    outerHtml: () => call('html.outer', { id }),
    attr: (k) => call('html.attr', { id, k: String(k) }),
    select: (q) => call('html.select', { id, q: String(q) }).map(node),
    selectFirst: (q) => { const r = call('html.select', { id, q: String(q), first: true }); return r.length ? node(r[0]) : null; }
  });
  const opt = (o, extra) => Object.assign({}, o || {}, extra);
  const host = {
    version: call('host.version'),
    has: (cap) => call('host.has', { cap: String(cap) }),
    http: {
      request: async (o) => call('http.request', o || {}),
      get: async (url, o) => call('http.request', opt(o, { url: String(url) })),
      post: async (url, body, o) => call('http.request', opt(o, { url: String(url), method: 'POST', body: body })),
      allowed: (url) => call('http.allowed', { url: String(url) })
    },
    cookie: {
      get: (url, name) => call('cookie.get', { url: String(url), name: name == null ? '' : String(name) }),
      set: (url, name, value) => { call('cookie.set', { url: String(url), name: String(name), value: value == null ? '' : String(value) }); }
    },
    html: { parse: (text, baseUrl) => node(call('html.parse', { text: text == null ? '' : String(text), base: baseUrl ? String(baseUrl) : '' })) },
    url: {
      resolve: (base, rel) => call('url.resolve', { base: String(base), rel: String(rel) }),
      encodeForm: (obj) => Object.keys(obj || {}).map(k => encodeURIComponent(k) + '=' + encodeURIComponent(obj[k] == null ? '' : String(obj[k]))).join('&')
    },
    crypto: {
      md5: (s, o) => call('crypto.hash', opt(o, { alg: 'md5', data: String(s) })),
      sha1: (s, o) => call('crypto.hash', opt(o, { alg: 'sha1', data: String(s) })),
      sha256: (s, o) => call('crypto.hash', opt(o, { alg: 'sha256', data: String(s) })),
      sha512: (s, o) => call('crypto.hash', opt(o, { alg: 'sha512', data: String(s) })),
      hmac: (alg, key, data, o) => call('crypto.hmac', opt(o, { alg: String(alg), key: String(key), data: String(data) })),
      aes: (o) => call('crypto.aes', o || {}),
      rsa: (o) => call('crypto.rsa', o || {}),
      random: (n) => call('crypto.random', { n: n | 0 }),
      randomHex: (n) => call('crypto.random', { n: n | 0 })
    },
    codec: {
      base64Encode: (s, o) => call('codec.convert', opt(o, { data: String(s), from: (o && o.from) || 'utf8', to: 'base64' })),
      base64Decode: (s, o) => call('codec.convert', opt(o, { data: String(s), from: 'base64', to: (o && o.to) || 'utf8' })),
      hexEncode: (s, o) => call('codec.convert', opt(o, { data: String(s), from: (o && o.from) || 'utf8', to: 'hex' })),
      convert: (s, from, to) => call('codec.convert', { data: String(s), from: String(from), to: String(to) }),
      gunzip: (b64) => call('codec.gunzip', { data: String(b64) }),
      unpackPacker: (js) => call('codec.unpack', { js: String(js) })
    },
    m3u8: { parse: (text, baseUrl) => call('m3u8.parse', { text: String(text), base: baseUrl ? String(baseUrl) : '' }) },
    storage: {
      get: (k) => call('storage.get', { k: String(k) }),
      set: (k, v) => { call('storage.set', { k: String(k), v: v === undefined ? null : v }); },
      remove: (k) => { call('storage.remove', { k: String(k) }); }
    },
    settings: call('settings.all') || {},
    error: (code, message) => { const e = new Error(String(message == null ? code : message)); e.code = String(code); return e; },
    log: (...a) => { call('log', { m: a.map(x => typeof x === 'string' ? x : JSON.stringify(x)).join(' ') }); }
  };
  deepFreeze(host);
  Object.defineProperty(globalThis, 'host', { value: host, enumerable: false, writable: false, configurable: false });
  const con = Object.freeze({ log: host.log, info: host.log, warn: host.log, error: host.log });
  Object.defineProperty(globalThis, 'console', { value: con, enumerable: false, writable: false, configurable: false });
})(globalThis.__host);
delete globalThis.__host;
"#;

const DEFAULT_UA: &str = "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/18.5 Safari/605.1.15";

pub type LogSink = Arc<dyn Fn(&str, &str, &str) + Send + Sync>;

struct HostBridgeState {
    plugin: InstalledPlugin,
    storage_dir: PathBuf,
    storage_path: PathBuf,
    kv: HashMap<String, Value>,
    cookies: Vec<StoredCookie>,
    policy: DomainPolicy,
    html: HtmlSession,
    requests_count: usize,
    http_client: reqwest::Client,
    direct_client: reqwest::Client,
    rt_handle: tokio::runtime::Handle,
    log_sink: LogSink,
}

impl HostBridgeState {
    fn handle(&mut self, name: &str, args_json: &str) -> Result<Value, (String, String)> {
        let a: Value = serde_json::from_str(args_json).unwrap_or(json!({}));
        let s = |k: &str| -> String {
            match a.get(k) {
                Some(Value::String(v)) => v.clone(),
                Some(Value::Null) | None => String::new(),
                Some(other) => other.to_string(),
            }
        };
        match name {
            "host.version" => Ok(json!({ "app": PLUGIN_COMPAT_VERSION, "spec": "idj1" })),
            "host.has" => {
                let cap = s("cap");
                let supported = matches!(
                    cap.as_str(),
                    "http"
                        | "http.direct"
                        | "http.cookies"
                        | "cookie"
                        | "cookieShare"
                        | "html"
                        | "crypto.hash"
                        | "crypto.hmac"
                        | "crypto.aes"
                        | "crypto.rsa"
                        | "codec"
                        | "m3u8"
                        | "storage"
                        | "settings"
                        | "url"
                        | "image.stripes"
                        | "image.aes"
                );
                Ok(json!(supported))
            }
            "http.allowed" => Ok(json!(self.policy.allows_url(&s("url")))),
            "http.request" => self.http_request(&a),
            "cookie.get" => self.cookie_get(&a),
            "cookie.set" => {
                self.cookie_set(&a)?;
                Ok(Value::Null)
            }
            "html.parse" => Ok(json!(self.html.parse(&s("text")))),
            "html.select" => {
                let id = a.get("id").and_then(|v| v.as_i64()).unwrap_or(0);
                let first = a.get("first").and_then(|v| v.as_bool()).unwrap_or(false);
                self.html
                    .select(id, &s("q"), first)
                    .map(|ids| json!(ids))
                    .map_err(|e| ("E_PARSE".into(), e))
            }
            "html.text" => {
                let id = a.get("id").and_then(|v| v.as_i64()).unwrap_or(0);
                Ok(json!(self.html.text(id)))
            }
            "html.html" => {
                let id = a.get("id").and_then(|v| v.as_i64()).unwrap_or(0);
                Ok(json!(self.html.html(id, false)))
            }
            "html.outer" => {
                let id = a.get("id").and_then(|v| v.as_i64()).unwrap_or(0);
                Ok(json!(self.html.html(id, true)))
            }
            "html.attr" => {
                let id = a.get("id").and_then(|v| v.as_i64()).unwrap_or(0);
                Ok(json!(self.html.attr(id, &s("k"))))
            }
            "url.resolve" => {
                let resolved = Url::parse(&s("base"))
                    .ok()
                    .and_then(|b| b.join(&s("rel")).ok())
                    .map(|u| u.to_string())
                    .unwrap_or_else(|| s("rel"));
                Ok(json!(resolved))
            }
            "crypto.hash" => {
                let data = decode_bytes(&s("data"), a.get("in").and_then(|v| v.as_str()))
                    .map_err(|e| ("E_INTERNAL".into(), e))?;
                let hashed = hash_bytes(&s("alg"), &data).map_err(|e| ("E_INTERNAL".into(), e))?;
                let out = encode_bytes(&hashed, a.get("out").and_then(|v| v.as_str()))
                    .map_err(|e| ("E_INTERNAL".into(), e))?;
                Ok(json!(out))
            }
            "crypto.hmac" => {
                let key = decode_bytes(&s("key"), a.get("keyEncoding").and_then(|v| v.as_str()))
                    .map_err(|e| ("E_INTERNAL".into(), e))?;
                let data = decode_bytes(&s("data"), a.get("in").and_then(|v| v.as_str()))
                    .map_err(|e| ("E_INTERNAL".into(), e))?;
                let mac = hmac_bytes(&s("alg"), &key, &data).map_err(|e| ("E_INTERNAL".into(), e))?;
                let out = encode_bytes(&mac, a.get("out").and_then(|v| v.as_str()))
                    .map_err(|e| ("E_INTERNAL".into(), e))?;
                Ok(json!(out))
            }
            "crypto.aes" => {
                let enc = s("op") == "encrypt";
                let kenc = a.get("keyEncoding").and_then(|v| v.as_str());
                let key = decode_bytes(&s("key"), kenc).map_err(|e| ("E_INTERNAL".into(), e))?;
                let iv = match a.get("iv").and_then(|v| v.as_str()) {
                    Some(v) if !v.is_empty() => Some(
                        decode_bytes(v, a.get("ivEncoding").and_then(|x| x.as_str()).or(kenc))
                            .map_err(|e| ("E_INTERNAL".into(), e))?,
                    ),
                    _ => None,
                };
                let in_enc =
                    a.get("in")
                        .and_then(|v| v.as_str())
                        .unwrap_or(if enc { "utf8" } else { "base64" });
                let data = decode_bytes(&s("data"), Some(in_enc)).map_err(|e| ("E_INTERNAL".into(), e))?;
                let aad = match a.get("aad").and_then(|v| v.as_str()) {
                    Some(v) if !v.is_empty() => Some(
                        decode_bytes(v, a.get("aadEncoding").and_then(|x| x.as_str()).or(kenc))
                            .map_err(|e| ("E_INTERNAL".into(), e))?,
                    ),
                    _ => None,
                };
                let padding = a.get("padding").and_then(|v| v.as_str()).unwrap_or("pkcs7") != "none";
                let mode = a.get("mode").and_then(|v| v.as_str()).unwrap_or("cbc");
                let res = aes_crypt_aad(enc, mode, &key, iv.as_deref(), &data, padding, aad.as_deref())
                    .map_err(|e| ("E_INTERNAL".into(), e))?;
                let out_enc =
                    a.get("out")
                        .and_then(|v| v.as_str())
                        .unwrap_or(if enc { "base64" } else { "utf8" });
                let out = encode_bytes(&res, Some(out_enc)).map_err(|e| ("E_INTERNAL".into(), e))?;
                Ok(json!(out))
            }
            "crypto.rsa" => {
                let pem = s("publicKeyPem");
                let data = decode_bytes(&s("data"), a.get("in").and_then(|v| v.as_str()))
                    .map_err(|e| ("E_INTERNAL".into(), e))?;
                if s("op") == "verify" {
                    let sig = decode_bytes(&s("signature"), Some("base64"))
                        .map_err(|e| ("E_INTERNAL".into(), e))?;
                    let hash = a.get("hash").and_then(|v| v.as_str()).unwrap_or("sha256");
                    let ok = rsa_verify(&pem, &data, &sig, hash).map_err(|e| ("E_INTERNAL".into(), e))?;
                    Ok(json!(ok))
                } else {
                    let oaep = s("padding").eq_ignore_ascii_case("oaep");
                    let enc = rsa_encrypt(&pem, &data, oaep).map_err(|e| ("E_INTERNAL".into(), e))?;
                    let out = encode_bytes(&enc, a.get("out").and_then(|v| v.as_str()).or(Some("base64")))
                        .map_err(|e| ("E_INTERNAL".into(), e))?;
                    Ok(json!(out))
                }
            }
            "crypto.random" => {
                let n = a.get("n").and_then(|v| v.as_u64()).unwrap_or(16) as usize;
                Ok(json!(random_hex(n)))
            }
            "codec.convert" => {
                let data = decode_bytes(&s("data"), a.get("from").and_then(|v| v.as_str()))
                    .map_err(|e| ("E_INTERNAL".into(), e))?;
                let out = encode_bytes(&data, a.get("to").and_then(|v| v.as_str()))
                    .map_err(|e| ("E_INTERNAL".into(), e))?;
                Ok(json!(out))
            }
            "codec.gunzip" => {
                let data = decode_bytes(&s("data"), Some("base64")).map_err(|e| ("E_INTERNAL".into(), e))?;
                let dec = gunzip_bytes(&data).map_err(|e| ("E_INTERNAL".into(), e))?;
                Ok(json!(String::from_utf8_lossy(&dec).into_owned()))
            }
            "codec.unpack" => Ok(json!(unpack_packer(&s("js")))),
            "m3u8.parse" => Ok(parse_m3u8(&s("text"), &s("base"))),
            "storage.get" => {
                if !self.plugin.manifest.permissions.storage.unwrap_or(false) {
                    return Err((
                        "E_PERMISSION".into(),
                        "manifest 未声明 permissions.storage".into(),
                    ));
                }
                Ok(self.kv.get(&s("k")).cloned().unwrap_or(Value::Null))
            }
            "storage.set" | "storage.remove" => {
                if !self.plugin.manifest.permissions.storage.unwrap_or(false) {
                    return Err((
                        "E_PERMISSION".into(),
                        "manifest 未声明 permissions.storage".into(),
                    ));
                }
                let k = s("k");
                if name == "storage.remove" || a.get("v").map(|v| v.is_null()).unwrap_or(true) {
                    self.kv.remove(&k);
                } else if let Some(v) = a.get("v") {
                    self.kv.insert(k, v.clone());
                }
                let serialized = serde_json::to_vec(&self.kv).unwrap_or_default();
                if serialized.len() > 1_048_576 {
                    return Err(("E_STORAGE_FULL".into(), "插件存储超过 1MB 上限".into()));
                }
                let _ = std::fs::write(&self.storage_path, serialized);
                Ok(Value::Null)
            }
            "settings.all" => {
                let mut visible = serde_json::Map::new();
                if let Some(ref specs) = self.plugin.manifest.settings {
                    for st in specs {
                        if st.kind == "secret" {
                            visible.insert(st.key.clone(), json!(format!("@@secret:{}@@", st.key)));
                        } else {
                            let val = self
                                .plugin
                                .settings
                                .get(&st.key)
                                .cloned()
                                .or_else(|| st.default.clone())
                                .unwrap_or_default();
                            visible.insert(st.key.clone(), json!(val));
                        }
                    }
                }
                Ok(Value::Object(visible))
            }
            "log" => {
                let msg: String = s("m").chars().take(500).collect();
                (self.log_sink)(&self.plugin.id, "INFO", &msg);
                Ok(Value::Null)
            }
            other => Err(("E_UNSUPPORTED".into(), format!("未知宿主能力 {}", other))),
        }
    }

    fn cookie_get(&self, a: &Value) -> Result<Value, (String, String)> {
        if self.plugin.manifest.permissions.login != Some(true) {
            return Err((
                "E_PERMISSION".into(),
                "manifest 没有声明 permissions.login".into(),
            ));
        }
        let raw_url = a.get("url").and_then(|v| v.as_str()).unwrap_or("");
        let resolved_url = substitute_secrets(raw_url, &self.plugin.settings);
        let parsed = Url::parse(&resolved_url).map_err(|_| ("E_PERMISSION".into(), "地址无效".into()))?;
        if !self.policy.allows_url(parsed.as_str()) {
            return Err((
                "E_PERMISSION".into(),
                crate::security::format_unauth_domain_error(
                    &self.policy,
                    &self.plugin.id,
                    parsed.as_str(),
                    format!("域名未授权：{}", resolved_url),
                ),
            ));
        }
        let share_rules = self
            .plugin
            .manifest
            .permissions
            .cookie_share
            .as_deref()
            .unwrap_or(&[]);
        let name = a.get("name").and_then(|v| v.as_str()).unwrap_or("").trim();
        let header = cookie_header_for_url(&self.cookies, &parsed, share_rules).unwrap_or_default();
        let mut map = serde_json::Map::new();
        for piece in header.split(';') {
            if let Some((k, v)) = piece.trim().split_once('=') {
                let kk = k.trim();
                if !kk.is_empty() && !map.contains_key(kk) {
                    map.insert(kk.to_string(), json!(v.trim()));
                }
            }
        }
        if !name.is_empty() {
            Ok(map.get(name).cloned().unwrap_or(Value::Null))
        } else {
            Ok(Value::Object(map))
        }
    }

    fn cookie_set(&mut self, a: &Value) -> Result<(), (String, String)> {
        if self.plugin.manifest.permissions.login != Some(true) {
            return Err((
                "E_PERMISSION".into(),
                "manifest 没有声明 permissions.login".into(),
            ));
        }
        let raw_url = a.get("url").and_then(|v| v.as_str()).unwrap_or("");
        let resolved_url = substitute_secrets(raw_url, &self.plugin.settings);
        let parsed = Url::parse(&resolved_url).map_err(|_| ("E_PERMISSION".into(), "地址无效".into()))?;
        if !self.policy.allows_url(parsed.as_str()) {
            return Err((
                "E_PERMISSION".into(),
                crate::security::format_unauth_domain_error(
                    &self.policy,
                    &self.plugin.id,
                    parsed.as_str(),
                    format!("域名未授权：{}", resolved_url),
                ),
            ));
        }
        let host = parsed
            .host_str()
            .ok_or(("E_PERMISSION".into(), "地址无效".into()))?
            .to_ascii_lowercase();
        let name = a.get("name").and_then(|v| v.as_str()).unwrap_or("").trim();
        if !is_valid_cookie_name(name) {
            return Err(("E_PARSE".into(), "Cookie 名称不合法".into()));
        }
        let raw_val = match a.get("value") {
            Some(Value::String(s)) => s.clone(),
            Some(Value::Null) | None => String::new(),
            Some(other) => other.to_string(),
        };
        let val = substitute_secrets(&raw_val, &self.plugin.settings)
            .replace('\r', "")
            .replace('\n', "");
        if val.len() > 4096 || val.contains(';') {
            return Err(("E_PARSE".into(), "Cookie 值不合法".into()));
        }
        let expires_ms = chrono::Utc::now().timestamp_millis() + 30 * 24 * 3600 * 1000;
        self.cookies
            .retain(|c| !(c.name == name && c.domain.eq_ignore_ascii_case(&host) && c.path == "/"));
        self.cookies.push(StoredCookie {
            name: name.to_string(),
            value: val,
            domain: host,
            path: "/".to_string(),
            secure: parsed.scheme() == "https",
            expires_ms: Some(expires_ms),
        });
        save_plugin_cookies(&self.storage_dir, &self.cookies, true);
        Ok(())
    }

    fn http_request(&mut self, a: &Value) -> Result<Value, (String, String)> {
        self.requests_count += 1;
        if self.requests_count > 60 {
            return Err(("E_RATE_LIMIT".into(), "单次调用超过 60 次请求限制".into()));
        }
        let raw_url = a.get("url").and_then(|v| v.as_str()).unwrap_or("");
        let resolved_url = substitute_secrets(raw_url, &self.plugin.settings);
        if !self.policy.allows_url(&resolved_url) {
            (self.log_sink)(
                &self.plugin.id,
                "WARN",
                &format!("拦截越权请求: {}", resolved_url),
            );
            return Err((
                "E_PERMISSION".into(),
                crate::security::format_unauth_domain_error(
                    &self.policy,
                    &self.plugin.id,
                    &resolved_url,
                    format!("域名未在 permissions.http 中声明：{}", resolved_url),
                ),
            ));
        }
        let method_str = a
            .get("method")
            .and_then(|v| v.as_str())
            .unwrap_or("GET")
            .to_ascii_uppercase();
        let method = reqwest::Method::from_bytes(method_str.as_bytes()).unwrap_or(reqwest::Method::GET);
        let timeout_ms = a
            .get("timeout")
            .and_then(|v| v.as_u64())
            .unwrap_or(18_000)
            .clamp(1_000, 55_000);
        let follow = a.get("redirect").and_then(|v| v.as_str()).unwrap_or("follow") != "manual";
        let direct = a
            .get("direct")
            .and_then(|v| v.as_bool())
            .unwrap_or_else(|| self.plugin.manifest.permissions.prefers_direct());
        let extra_cookies = sanitize_cookie_map(a.get("cookies"), &self.plugin.settings);

        let mut req_headers: Vec<(String, String)> = Vec::new();
        let mut has_ua = false;
        let mut has_ct = false;
        if let Some(hdrs) = a.get("headers").and_then(|v| v.as_object()) {
            for (k, v) in hdrs {
                if k.eq_ignore_ascii_case("user-agent") {
                    has_ua = true;
                }
                if k.eq_ignore_ascii_case("content-type") {
                    has_ct = true;
                }
                let val_str = substitute_secrets(v.as_str().unwrap_or(&v.to_string()), &self.plugin.settings);
                req_headers.push((k.clone(), val_str));
            }
        }
        if !has_ua {
            req_headers.push(("User-Agent".to_string(), DEFAULT_UA.to_string()));
        }

        let body_bytes: Option<Vec<u8>> = if let Some(body) = a.get("body") {
            if body.is_null() {
                None
            } else {
                let btype = a
                    .get("bodyType")
                    .and_then(|v| v.as_str())
                    .unwrap_or(if body.is_string() { "text" } else { "json" });
                match btype {
                    "base64" => Some(
                        decode_bytes(body.as_str().unwrap_or(""), Some("base64"))
                            .map_err(|e| ("E_INTERNAL".into(), e))?,
                    ),
                    "form" => {
                        if !has_ct {
                            req_headers.push((
                                "Content-Type".to_string(),
                                "application/x-www-form-urlencoded".to_string(),
                            ));
                        }
                        if let Some(obj) = body.as_object() {
                            let mut ser = url::form_urlencoded::Serializer::new(String::new());
                            for (k, v) in obj {
                                let raw = v.as_str().map(|x| x.to_string()).unwrap_or_else(|| v.to_string());
                                ser.append_pair(k, &substitute_secrets(&raw, &self.plugin.settings));
                            }
                            Some(ser.finish().into_bytes())
                        } else {
                            Some(
                                substitute_secrets(body.as_str().unwrap_or(""), &self.plugin.settings)
                                    .into_bytes(),
                            )
                        }
                    }
                    "json" => {
                        if !has_ct {
                            req_headers.push(("Content-Type".to_string(), "application/json".to_string()));
                        }
                        Some(serde_json::to_vec(body).unwrap_or_default())
                    }
                    _ => Some(
                        substitute_secrets(body.as_str().unwrap_or(&body.to_string()), &self.plugin.settings)
                            .into_bytes(),
                    ),
                }
            }
        } else {
            None
        };

        let response_type = a
            .get("responseType")
            .and_then(|v| v.as_str())
            .unwrap_or("text")
            .to_string();
        let policy = self.policy.clone();
        let share_rules = self
            .plugin
            .manifest
            .permissions
            .cookie_share
            .clone()
            .unwrap_or_default();
        let persist_session = self.plugin.manifest.permissions.login.unwrap_or(false);
        let plugin_id = self.plugin.id.clone();
        let sink = self.log_sink.clone();
        let client = if direct {
            self.direct_client.clone()
        } else {
            self.http_client.clone()
        };
        let mut cookies_local = self.cookies.clone();
        let storage_dir = self.storage_dir.clone();

        let started = std::time::Instant::now();
        let (res, updated_cookies, cookies_dirty) = self.rt_handle.block_on(async move {
            let mut cur_url = match Url::parse(&resolved_url) {
                Ok(u) => u,
                Err(e) => {
                    return (
                        Err(("E_PERMISSION".to_string(), e.to_string())),
                        cookies_local,
                        false,
                    )
                }
            };
            let mut cur_method = method;
            let mut cur_body = body_bytes;
            let mut dirty = false;

            for hop in 0..=6 {
                if !policy.allows_url(cur_url.as_str()) {
                    return (
                        Err((
                            "E_PERMISSION".to_string(),
                            crate::security::format_unauth_domain_error(
                                &policy,
                                &plugin_id,
                                cur_url.as_str(),
                                format!("跳转目标不在域名白名单内：{}", cur_url),
                            ),
                        )),
                        cookies_local,
                        dirty,
                    );
                }
                let mut builder = client
                    .request(cur_method.clone(), cur_url.clone())
                    .timeout(std::time::Duration::from_millis(timeout_ms));

                let mut caller_cookie: Option<String> = None;
                for (k, v) in &req_headers {
                    if k.eq_ignore_ascii_case("cookie") {
                        caller_cookie = Some(v.clone());
                    } else {
                        builder = builder.header(k.as_str(), v.as_str());
                    }
                }
                let jar_cookie = cookie_header_for_url(&cookies_local, &cur_url, &share_rules);
                let mut combined_parts: Vec<String> = Vec::new();
                let mut seen_names: HashSet<String> = HashSet::new();
                if let Some(jc) = jar_cookie {
                    for piece in jc.split(';') {
                        let p = piece.trim();
                        if let Some((k, _)) = p.split_once('=') {
                            seen_names.insert(k.trim().to_string());
                        }
                        if !p.is_empty() {
                            combined_parts.push(p.to_string());
                        }
                    }
                }
                for (ek, ev) in &extra_cookies {
                    if !seen_names.contains(ek) {
                        seen_names.insert(ek.clone());
                        combined_parts.push(format!("{}={}", ek, ev));
                    }
                }
                if let Some(cc) = caller_cookie {
                    for piece in cc.split(';') {
                        let p = piece.trim();
                        if let Some((k, _)) = p.split_once('=') {
                            if !seen_names.contains(k.trim()) {
                                seen_names.insert(k.trim().to_string());
                                combined_parts.push(p.to_string());
                            }
                        }
                    }
                }
                if !combined_parts.is_empty() {
                    builder = builder.header("Cookie", combined_parts.join("; "));
                }
                if let Some(ref b) = cur_body {
                    builder = builder.body(b.clone());
                }

                let resp = match builder.send().await {
                    Ok(r) => r,
                    Err(e) => {
                        let pair = if e.is_timeout() {
                            ("E_TIMEOUT".to_string(), format!("请求超时：{}", e))
                        } else {
                            ("E_NETWORK".to_string(), format!("网络请求失败：{}", e))
                        };
                        return (Err(pair), cookies_local, dirty);
                    }
                };

                if parse_and_store_set_cookies(&mut cookies_local, resp.headers(), &cur_url) {
                    dirty = true;
                }

                let status = resp.status().as_u16();
                if follow && matches!(status, 301 | 302 | 303 | 307 | 308) && hop < 6 {
                    if let Some(loc) = resp
                        .headers()
                        .get(reqwest::header::LOCATION)
                        .and_then(|v| v.to_str().ok())
                    {
                        if let Ok(next_url) = cur_url.join(loc) {
                            if matches!(status, 301 | 302 | 303) {
                                cur_method = reqwest::Method::GET;
                                cur_body = None;
                            }
                            cur_url = next_url;
                            continue;
                        }
                    }
                }

                let final_url = resp.url().to_string();
                let mut resp_headers = serde_json::Map::new();
                for (k, v) in resp.headers() {
                    if let Ok(vs) = v.to_str() {
                        let kl = k.as_str().to_ascii_lowercase();
                        if kl == "set-cookie" {
                            if let Some(Value::String(prev)) = resp_headers.get(&kl) {
                                resp_headers.insert(kl, json!(format!("{}\n{}", prev, vs)));
                            } else {
                                resp_headers.insert(kl, json!(vs));
                            }
                        } else {
                            resp_headers.insert(kl, json!(vs));
                        }
                    }
                }
                let bytes = match resp.bytes().await {
                    Ok(b) => b,
                    Err(e) => {
                        return (
                            Err(("E_NETWORK".to_string(), e.to_string())),
                            cookies_local,
                            dirty,
                        )
                    }
                };
                (sink)(
                    &plugin_id,
                    "INFO",
                    &format!(
                        "{} {} -> {} ({}ms)",
                        method_str,
                        final_url.chars().take(72).collect::<String>(),
                        status,
                        started.elapsed().as_millis()
                    ),
                );
                let body_val = match response_type.as_str() {
                    "json" => serde_json::from_slice(&bytes).unwrap_or(Value::Null),
                    "base64" => json!(encode_bytes(&bytes, Some("base64")).unwrap_or_default()),
                    _ => json!(String::from_utf8_lossy(&bytes).into_owned()),
                };
                return (
                    Ok(json!({
                        "status": status,
                        "url": final_url,
                        "headers": resp_headers,
                        "body": body_val
                    })),
                    cookies_local,
                    dirty,
                );
            }
            (
                Err(("E_NETWORK".to_string(), "重定向次数过多".to_string())),
                cookies_local,
                dirty,
            )
        });
        if cookies_dirty {
            self.cookies = updated_cookies;
            save_plugin_cookies(&storage_dir, &self.cookies, persist_session);
        }
        res
    }
}

/// Converts `export default { ... }` single-file idj1 script into an evaluable expression returning the default object.
fn wrap_idj1_script(script: &str) -> String {
    let rewritten = script.replace("export default", "const __idj_export =");
    format!(
        "(function(){{\n'use strict';\n{}\nreturn typeof __idj_export !== 'undefined' ? __idj_export : (typeof module !== 'undefined' && module.exports ? module.exports : {{}});\n}})()",
        rewritten
    )
}

/// Executes a single idj1 plugin method (`home`, `category`, `search`, `detail`, `play`, `pages`, `danmaku`) inside an isolated QuickJS runtime on a dedicated blocking thread.
pub async fn invoke_idj1(
    plugin: InstalledPlugin,
    script: String,
    storage_dir: PathBuf,
    method: String,
    arg: Value,
    log_sink: LogSink,
) -> Result<Value, (String, String)> {
    let rt_handle = tokio::runtime::Handle::current();
    tokio::task::spawn_blocking(move || {
        let storage_path = storage_dir.join("storage.json");
        let kv: HashMap<String, Value> = std::fs::read(&storage_path)
            .ok()
            .and_then(|b| serde_json::from_slice(&b).ok())
            .unwrap_or_default();

        let cookies = load_plugin_cookies(&storage_dir);

        let mut all_domains = plugin.manifest.permissions.http.clone();
        all_domains.extend(plugin.extra_domains.clone());
        let policy = DomainPolicy::new(&all_domains);

        let http_client = crate::net_proxy::apply_proxy_policy(
            reqwest::Client::builder().redirect(reqwest::redirect::Policy::none()),
        )
        .build()
        .map_err(|e| ("E_INTERNAL".to_string(), e.to_string()))?;
        let direct_client = reqwest::Client::builder()
            .no_proxy()
            .redirect(reqwest::redirect::Policy::none())
            .build()
            .map_err(|e| ("E_INTERNAL".to_string(), e.to_string()))?;

        let bridge = Arc::new(Mutex::new(HostBridgeState {
            plugin: plugin.clone(),
            storage_dir,
            storage_path,
            kv,
            cookies,
            policy,
            html: HtmlSession::default(),
            requests_count: 0,
            http_client,
            direct_client,
            rt_handle,
            log_sink,
        }));

        let runtime = Runtime::new().map_err(|e| ("E_INTERNAL".into(), e.to_string()))?;
        runtime.set_memory_limit(64 * 1024 * 1024);
        runtime.set_max_stack_size(2 * 1024 * 1024);
        let ctx = Context::full(&runtime).map_err(|e| ("E_INTERNAL".into(), e.to_string()))?;

        ctx.with(|ctx| -> Result<(), (String, String)> {
            let bridge_clone = bridge.clone();
            let host_fn = Function::new(ctx.clone(), move |name: String, args_json: String| -> String {
                let res = bridge_clone.lock().handle(&name, &args_json);
                match res {
                    Ok(v) => json!({ "__idj_val": v }).to_string(),
                    Err((code, message)) => {
                        json!({ "__idj_err": true, "code": code, "message": message }).to_string()
                    }
                }
            })
            .map_err(|e| ("E_INTERNAL".to_string(), e.to_string()))?;

            ctx.globals()
                .set("__host", host_fn)
                .map_err(|e| ("E_INTERNAL".to_string(), e.to_string()))?;

            // Disable eval / Function constructor in idj1 sandbox
            let _: () = ctx
                .eval(IDJ1_PRELUDE)
                .map_err(|e| ("E_INTERNAL".to_string(), format!("Prelude 错误：{}", e)))?;

            let wrapped = wrap_idj1_script(&script);
            let module_val: rquickjs::Value = ctx
                .eval(wrapped.as_str())
                .map_err(|e| extract_js_error(&ctx, e))?;

            ctx.globals()
                .set("__idj_mod", module_val)
                .map_err(|e| ("E_INTERNAL".to_string(), e.to_string()))?;

            let arg_str = serde_json::to_string(&arg).unwrap_or_else(|_| "{}".into());
            let call_driver = format!(
                r#"
                globalThis.__idj_done = false;
                globalThis.__idj_out = null;
                globalThis.__idj_fail = null;
                (async function() {{
                  try {{
                    const mod = globalThis.__idj_mod;
                    if (typeof mod.init === 'function') {{ await mod.init({{}}); }}
                    const fn = mod[{method}];
                    if (typeof fn !== 'function') {{
                      throw host.error('E_UNSUPPORTED', '插件未实现 ' + {method});
                    }}
                    const res = await fn({arg});
                    globalThis.__idj_out = JSON.stringify(res === undefined ? null : res);
                  }} catch (e) {{
                    globalThis.__idj_fail = JSON.stringify({{
                      code: (e && e.code) ? String(e.code) : 'E_INTERNAL',
                      message: (e && e.message) ? String(e.message) : String(e)
                    }});
                  }} finally {{
                    globalThis.__idj_done = true;
                  }}
                }})();
                "#,
                method = serde_json::to_string(&method).unwrap(),
                arg = arg_str
            );

            let _: rquickjs::Value = ctx
                .eval(call_driver.as_str())
                .map_err(|e| extract_js_error(&ctx, e))?;
            Ok(())
        })?;

        // Drive QuickJS microtask/promise queue outside `ctx.with` to avoid RefCell re-borrow.
        while runtime.is_job_pending() {
            let _ = runtime.execute_pending_job();
        }

        ctx.with(|ctx| -> Result<Value, (String, String)> {
            let fail_val: rquickjs::Value = ctx
                .globals()
                .get("__idj_fail")
                .unwrap_or(rquickjs::Value::new_null(ctx.clone()));
            if let Some(fail_s) = fail_val.as_string().and_then(|s| s.to_string().ok()) {
                if let Ok(fj) = serde_json::from_str::<Value>(&fail_s) {
                    return Err((
                        fj.get("code")
                            .and_then(|v| v.as_str())
                            .unwrap_or("E_INTERNAL")
                            .to_string(),
                        fj.get("message")
                            .and_then(|v| v.as_str())
                            .unwrap_or("插件执行失败")
                            .to_string(),
                    ));
                }
            }

            let out_val: rquickjs::Value = ctx
                .globals()
                .get("__idj_out")
                .unwrap_or(rquickjs::Value::new_null(ctx.clone()));
            let out_s = out_val
                .as_string()
                .and_then(|s| s.to_string().ok())
                .unwrap_or_else(|| "null".to_string());
            serde_json::from_str(&out_s).map_err(|e| ("E_PARSE".to_string(), e.to_string()))
        })
    })
    .await
    .map_err(|e| ("E_INTERNAL".to_string(), format!("沙箱线程异常：{}", e)))?
}

fn extract_js_error<'js>(ctx: &rquickjs::Ctx<'js>, err: rquickjs::Error) -> (String, String) {
    let exc = ctx.catch();
    if let Some(obj) = exc.as_object() {
        let code: String = obj.get("code").unwrap_or_else(|_| "E_INTERNAL".to_string());
        let msg: String = obj.get("message").unwrap_or_else(|_| format!("{}", err));
        return (code, msg);
    }
    ("E_INTERNAL".to_string(), format!("{}", err))
}
