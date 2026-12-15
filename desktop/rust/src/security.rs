use crate::models::{PluginIntegrity, PluginManifest, PLUGIN_COMPAT_VERSION};
use base64::{engine::general_purpose::STANDARD as B64, Engine as _};
use sha2::{Digest, Sha256};
use std::collections::HashMap;
use std::net::{IpAddr, ToSocketAddrs};
use url::Url;

#[derive(Debug, Clone)]
pub struct DomainRule {
    pub wildcard: bool,
    pub suffix: String,
}

impl DomainRule {
    pub fn parse(raw: &str) -> Option<Self> {
        let s = raw.trim().to_ascii_lowercase();
        if s.is_empty() || s == "*" || s.contains(':') || s.contains('/') {
            return None;
        }
        let (wildcard, host) = if let Some(rest) = s.strip_prefix("*.") {
            (true, rest)
        } else {
            (false, s.as_str())
        };
        if host.is_empty()
            || !host.contains('.')
            || host.starts_with('.')
            || host.ends_with('.')
            || host.contains('*')
            || host.parse::<IpAddr>().is_ok()
        {
            return None;
        }
        if !host
            .bytes()
            .all(|b| b.is_ascii_lowercase() || b.is_ascii_digit() || b == b'-' || b == b'.')
        {
            return None;
        }
        Some(Self {
            wildcard,
            suffix: host.to_string(),
        })
    }

    pub fn matches(&self, host: &str) -> bool {
        let h = host.trim().to_ascii_lowercase();
        if h == self.suffix {
            return true;
        }
        self.wildcard && h.ends_with(&format!(".{}", self.suffix))
    }

    pub fn text(&self) -> String {
        if self.wildcard {
            format!("*.{}", self.suffix)
        } else {
            self.suffix.clone()
        }
    }

    pub fn suggested_wildcard(raw_host: &str) -> Option<String> {
        const MULTI_TENANT: &[&str] = &[
            "github.io",
            "githubusercontent.com",
            "pages.dev",
            "workers.dev",
            "vercel.app",
            "netlify.app",
            "fly.dev",
            "onrender.com",
            "web.app",
            "firebaseapp.com",
            "jsdelivr.net",
            "cloudfront.net",
            "azurewebsites.net",
            "herokuapp.com",
        ];
        const TWO_PART_TLDS: &[&str] = &[
            "com.cn", "net.cn", "org.cn", "gov.cn", "edu.cn", "co.jp", "ne.jp", "or.jp", "co.kr", "or.kr",
            "co.uk", "org.uk", "com.hk", "com.tw", "org.tw", "idv.tw", "com.au", "net.au", "com.sg",
            "com.my",
        ];
        let exact = Self::parse(raw_host).filter(|r| !r.wildcard)?;
        let parts: Vec<&str> = exact.suffix.split('.').collect();
        if parts.len() < 2 {
            return None;
        }
        let last2 = format!("{}.{}", parts[parts.len() - 2], parts[parts.len() - 1]);
        let root = if MULTI_TENANT.contains(&last2.as_str()) {
            if parts.len() < 4 {
                return None;
            }
            format!("{}.{}", parts[parts.len() - 3], last2)
        } else if TWO_PART_TLDS.contains(&last2.as_str()) {
            if parts.len() < 3 {
                return None;
            }
            format!("{}.{}", parts[parts.len() - 3], last2)
        } else {
            last2
        };
        Self::parse(&format!("*.{}", root)).map(|r| r.text())
    }
}

#[derive(Debug, Clone, Default)]
pub struct DomainPolicy {
    rules: Vec<DomainRule>,
}

impl DomainPolicy {
    pub fn new(domains: &[String]) -> Self {
        let rules = domains.iter().filter_map(|d| DomainRule::parse(d)).collect();
        Self { rules }
    }

    pub fn allows_host(&self, host: &str) -> bool {
        if is_blocked_private_host(host) {
            return false;
        }
        self.rules.iter().any(|r| r.matches(host))
    }

    pub fn allows_url(&self, raw: &str) -> bool {
        let Ok(u) = Url::parse(raw) else {
            return false;
        };
        if u.scheme() != "https" && u.scheme() != "http" {
            return false;
        }
        let Some(host) = u.host_str() else {
            return false;
        };
        self.allows_host(host)
    }
}

pub fn is_blocked_ip(ip: IpAddr) -> bool {
    match ip {
        IpAddr::V4(v4) => {
            v4.is_loopback()
                || v4.is_private()
                || v4.is_link_local()
                || v4.is_unspecified()
                || v4.is_broadcast()
                || v4.is_multicast()
                || (v4.octets()[0] == 100 && (v4.octets()[1] & 0xC0) == 64) // CGNAT 100.64.0.0/10
        }
        IpAddr::V6(v6) => {
            v6.is_loopback()
                || v6.is_unspecified()
                || v6.is_multicast()
                || (v6.segments()[0] & 0xfe00) == 0xfc00 // ULA fc00::/7
                || (v6.segments()[0] & 0xffc0) == 0xfe80 // link-local fe80::/10
        }
    }
}

/// Blocks localhost, loopback, link-local, RFC1918 private LAN IPs, and .local hosts from plugin SSRF.
pub fn is_blocked_private_host(host: &str) -> bool {
    let h = host
        .trim()
        .trim_matches(|c| c == '[' || c == ']')
        .to_ascii_lowercase();
    if h.is_empty()
        || h == "localhost"
        || h.ends_with(".localhost")
        || h.ends_with(".local")
        || h.ends_with(".internal")
    {
        return true;
    }
    if let Ok(ip) = h.parse::<IpAddr>() {
        return is_blocked_ip(ip);
    }
    false
}

/// Strict SSRF guard for plugin playback stream URLs & HLS segment targets (matches Apple STV policy):
/// allows dynamic public CDN hosts while rejecting credentials, private/loopback hosts, raw IP literals
/// (when `block_ip_literal` is true), and DNS records resolving to private/loopback/CGNAT/ULA ranges.
pub fn is_safe_playback_url(raw: &str, block_ip_literal: bool) -> bool {
    let Ok(u) = Url::parse(raw.trim()) else {
        return false;
    };
    if u.scheme() != "https" && u.scheme() != "http" {
        return false;
    }
    if !u.username().is_empty() || u.password().is_some() {
        return false;
    }
    let Some(host) = u.host_str() else {
        return false;
    };
    let clean = host.trim_matches(|c| c == '[' || c == ']');
    if is_blocked_private_host(clean) {
        return false;
    }
    if block_ip_literal && clean.parse::<IpAddr>().is_ok() {
        return false;
    }
    let port = u.port_or_known_default().unwrap_or(443);
    if let Ok(addrs) = (clean, port).to_socket_addrs() {
        for sa in addrs {
            if is_blocked_ip(sa.ip()) {
                return false;
            }
        }
    }
    true
}

/// Returns `Some(normalized_host)` if `raw` is a valid public HTTP/HTTPS domain URL (standard port 80/443,
/// no credentials, non-IP, non-private-LAN) that is currently rejected solely because `policy` does not list it.
pub fn unauthorized_public_host(policy: &DomainPolicy, raw: &str) -> Option<String> {
    let u = Url::parse(raw.trim()).ok()?;
    if u.scheme() != "https" && u.scheme() != "http" {
        return None;
    }
    if !u.username().is_empty() || u.password().is_some() {
        return None;
    }
    let port = u.port_or_known_default().unwrap_or(443);
    if port != 80 && port != 443 {
        return None;
    }
    let host = u
        .host_str()?
        .trim_matches(|c| c == '[' || c == ']')
        .to_ascii_lowercase();
    if is_blocked_private_host(&host) || host.parse::<IpAddr>().is_ok() {
        return None;
    }
    let exact = DomainRule::parse(&host).filter(|r| !r.wildcard)?;
    if policy.allows_host(&exact.suffix) {
        return None;
    }
    if let Ok(addrs) = (exact.suffix.as_str(), port).to_socket_addrs() {
        for sa in addrs {
            if is_blocked_ip(sa.ip()) {
                return None;
            }
        }
    }
    Some(exact.suffix)
}

pub fn format_unauth_domain_error(
    policy: &DomainPolicy,
    plugin_id: &str,
    raw_url: &str,
    fallback_msg: String,
) -> String {
    if let Some(host) = unauthorized_public_host(policy, raw_url) {
        format!("[UNAUTH_DOMAIN:{}:{}] {}", plugin_id, host, fallback_msg)
    } else {
        fallback_msg
    }
}

/// One portable directory/file component, including Windows device-name restrictions.
pub(crate) fn is_safe_plugin_component(name: &str) -> bool {
    if name.is_empty()
        || name.ends_with('.')
        || name.contains("..")
        || !name
            .bytes()
            .all(|b| b.is_ascii_alphanumeric() || matches!(b, b'.' | b'-' | b'_'))
    {
        return false;
    }
    let stem = name.split('.').next().unwrap_or("").to_ascii_uppercase();
    !matches!(stem.as_str(), "CON" | "PRN" | "AUX" | "NUL")
        && !(stem.len() == 4
            && (stem.starts_with("COM") || stem.starts_with("LPT"))
            && matches!(stem.as_bytes()[3], b'1'..=b'9'))
}

pub(crate) fn is_safe_plugin_entry(entry: &str) -> bool {
    entry.strip_suffix(".js").is_some_and(|stem| {
        !stem.is_empty()
            && stem
                .bytes()
                .all(|b| b.is_ascii_alphanumeric() || matches!(b, b'-' | b'_'))
    }) && is_safe_plugin_component(entry)
}

/// Invalid legacy state must never turn a plugin directory into its parent.
pub(crate) fn plugin_directory_name(plugin_id: &str) -> String {
    if is_safe_plugin_component(plugin_id) {
        plugin_id.to_string()
    } else {
        format!("_invalid-{}", hex::encode(Sha256::digest(plugin_id.as_bytes())))
    }
}

pub fn validate_manifest(m: &PluginManifest, files: &HashMap<String, String>) -> Vec<String> {
    let mut errs = Vec::new();
    if m.schema != 1 {
        errs.push("schema 必须为 1".to_string());
    }
    let id_ok = is_safe_plugin_component(&m.id)
        && m.id.len() <= 100
        && m.id.split('.').count() >= 3
        && m.id.split('.').enumerate().all(|(i, part)| {
            !part.is_empty()
                && part
                    .bytes()
                    .all(|b| b.is_ascii_lowercase() || b.is_ascii_digit() || (i > 0 && b == b'-'))
        });
    if !id_ok {
        errs.push("id 必须是反向域名格式（小写），如 com.yourname.site".to_string());
    }
    if m.name.trim().is_empty() || m.name.chars().count() > 40 {
        errs.push("name 不能为空且不超过 40 字".to_string());
    }
    if m.author.name.trim().is_empty() {
        errs.push("author.name 不能为空".to_string());
    }
    if !is_safe_plugin_entry(&m.entry) {
        errs.push("entry 必须是同目录下的 .js 文件名".to_string());
    }
    if !files.contains_key(&m.entry) {
        errs.push(format!("缺少入口脚本 {}", m.entry));
    }
    if m.permissions.http.is_empty() {
        errs.push("permissions.http 至少声明一个允许域名".to_string());
    }
    for d in m
        .permissions
        .http
        .iter()
        .chain(m.permissions.media.iter().flatten())
    {
        if DomainRule::parse(d).is_none() {
            errs.push(format!("域名白名单格式无效：{}", d));
        }
    }
    if let Some(ref pxy) = m.permissions.proxy {
        let trimmed = pxy.trim();
        if !trimmed.is_empty()
            && !trimmed.eq_ignore_ascii_case("system")
            && !trimmed.eq_ignore_ascii_case("direct")
        {
            errs.push(format!("permissions.proxy 只能是 system 或 direct：{}", trimmed));
        }
    }
    if compare_semver(&m.min_app_version, PLUGIN_COMPAT_VERSION) > 0 {
        errs.push(format!(
            "需要应用兼容版本 {} 或更高（当前 {}）",
            m.min_app_version, PLUGIN_COMPAT_VERSION
        ));
    }
    // Every type must declare the exports its UI entry point needs (SPEC_ZH §3 / §6.6).
    for cap in m.kind.required_capabilities() {
        if !m.capabilities.iter().any(|c| c == cap) {
            errs.push(format!("type={} 必须实现 {}", m.kind.label(), cap));
        }
    }
    errs
}

#[cfg(test)]
mod path_tests {
    use super::*;
    use crate::models::PluginArchive;
    use serde_json::json;

    #[test]
    fn manifest_rejects_traversal_ids_and_nonportable_entries() {
        let mut archive: PluginArchive = serde_json::from_value(json!({
            "manifest": {
                "schema": 1, "id": "com.example.plugin", "name": "Test",
                "version": "1.0.0", "author": { "name": "QA" }, "type": "video",
                "entry": "main.js", "permissions": { "http": ["example.com"] },
                "capabilities": ["detail", "play"]
            },
            "files": { "main.js": "export default {};" }
        }))
        .unwrap();
        assert!(validate_manifest(&archive.manifest, &archive.files).is_empty());
        assert!(!archive.manifest.permissions.prefers_direct());

        archive.manifest.permissions.proxy = Some("direct".to_string());
        assert!(archive.manifest.permissions.prefers_direct());
        assert!(validate_manifest(&archive.manifest, &archive.files).is_empty());

        archive.manifest.permissions.proxy = Some("system".to_string());
        assert!(!archive.manifest.permissions.prefers_direct());
        assert!(validate_manifest(&archive.manifest, &archive.files).is_empty());

        archive.manifest.permissions.proxy = Some("socks5".to_string());
        assert!(validate_manifest(&archive.manifest, &archive.files)
            .iter()
            .any(|e| e.contains("permissions.proxy")));
        archive.manifest.permissions.proxy = None;
        for id in [
            "..",
            ".com.example",
            "com..example",
            "com.example.",
            "con.example.plugin",
        ] {
            archive.manifest.id = id.to_string();
            assert!(
                validate_manifest(&archive.manifest, &archive.files)
                    .iter()
                    .any(|e| e.starts_with("id ")),
                "{id}"
            );
        }
        for entry in [
            "../outside.js",
            "..\\outside.js",
            "C:outside.js",
            "main.js:stream",
            "CON.js",
            ".js",
        ] {
            assert!(!is_safe_plugin_entry(entry), "{entry}");
        }
        assert!(is_safe_plugin_entry("main_v2-1.js"));
    }
}

pub fn compare_semver(a: &str, b: &str) -> i32 {
    let parse = |s: &str| -> [u32; 3] {
        let mut out = [0u32; 3];
        for (i, part) in s.split('.').take(3).enumerate() {
            let digits: String = part.chars().take_while(|c| c.is_ascii_digit()).collect();
            out[i] = digits.parse().unwrap_or(0);
        }
        out
    };
    let pa = parse(a);
    let pb = parse(b);
    for i in 0..3 {
        if pa[i] != pb[i] {
            return if pa[i] > pb[i] { 1 } else { -1 };
        }
    }
    0
}

pub fn substitute_secrets(input: &str, secrets: &HashMap<String, String>) -> String {
    if !input.contains("@@secret:") {
        return input.to_string();
    }
    let mut out = input.to_string();
    for (k, v) in secrets {
        let token = format!("@@secret:{}@@", k);
        if out.contains(&token) {
            out = out.replace(&token, v);
        }
    }
    out
}
