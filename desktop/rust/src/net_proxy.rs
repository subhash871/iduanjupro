//! Desktop network proxy policy: system proxy auto-detection (Windows Registry / macOS SCDynamicStore / env)
//! plus manual HTTP / HTTPS / SOCKS5 proxy override with remote-DNS (`socks5h`) and LAN/loopback bypass.

use once_cell::sync::Lazy;
use parking_lot::RwLock;
use serde::{Deserialize, Serialize};
use serde_json::{json, Value};
use std::time::{Duration, Instant};
use url::Url;

/// Always bypass loopback and private LAN subnets so local `127.0.0.1` media proxy and home NAS
/// servers (Navidrome / Emby / Jellyfin / 飞牛 fnOS / LAN WebDAV) never get routed through an upstream proxy.
pub const NO_PROXY_BYPASS: &str =
    "localhost,127.0.0.1,::1,10.0.0.0/8,172.16.0.0/12,192.168.0.0/16,169.254.0.0/16,.local,.lan";

#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct NetProxyConfig {
    /// `"system"` (default) | `"manual"` | `"direct"`
    pub mode: String,
    /// Normalized proxy URL when `mode == "manual"`, e.g. `http://127.0.0.1:7890` or `socks5://127.0.0.1:10808`.
    pub url: String,
}

impl Default for NetProxyConfig {
    fn default() -> Self {
        Self {
            mode: "system".to_string(),
            url: String::new(),
        }
    }
}

static GLOBAL_PROXY: Lazy<RwLock<NetProxyConfig>> = Lazy::new(|| RwLock::new(NetProxyConfig::default()));

#[derive(Debug, Clone, Default)]
struct SystemProxySnapshot {
    http: Option<String>,
    https: Option<String>,
}

static SYSTEM_PROXY_CACHE: Lazy<RwLock<Option<(Instant, SystemProxySnapshot)>>> =
    Lazy::new(|| RwLock::new(None));

pub fn normalize_proxy_mode(raw: &str) -> Result<String, String> {
    match raw.trim().to_ascii_lowercase().as_str() {
        "" | "system" | "auto" => Ok("system".to_string()),
        "manual" | "custom" => Ok("manual".to_string()),
        "direct" | "none" | "off" => Ok("direct".to_string()),
        other => Err(format!(
            "不支持的代理模式「{}」（仅支持 system / manual / direct）",
            other
        )),
    }
}

/// Validates and normalizes a user-supplied proxy address.
/// Bare `host:port` (such as `127.0.0.1:7890` or `[::1]:7890`) defaults to `http://host:port`.
pub fn normalize_proxy_url(raw: &str) -> Result<String, String> {
    let trimmed = raw.trim();
    if trimmed.is_empty() {
        return Ok(String::new());
    }
    if trimmed.chars().any(|c| c.is_whitespace() || c.is_control()) {
        return Err("代理地址不能包含空格或控制字符".to_string());
    }

    let with_scheme = if trimmed.contains("://") {
        trimmed.to_string()
    } else {
        format!("http://{}", trimmed)
    };

    let parsed = Url::parse(&with_scheme).map_err(|e| {
        format!(
            "代理地址格式无效（示例 http://127.0.0.1:7890 或 socks5://127.0.0.1:10808）：{}",
            e
        )
    })?;

    let scheme = parsed.scheme().to_ascii_lowercase();
    if !matches!(
        scheme.as_str(),
        "http" | "https" | "socks5" | "socks5h" | "socks4" | "socks4a"
    ) {
        return Err(format!(
            "不支持的代理协议「{}://」（仅支持 http / https / socks5）",
            scheme
        ));
    }

    let host = parsed
        .host_str()
        .filter(|h| !h.trim().is_empty())
        .ok_or_else(|| "代理地址缺少主机名或 IP（如 127.0.0.1:7890）".to_string())?;

    let port = parsed
        .port()
        .ok_or_else(|| format!("代理地址缺少端口号（如 {}:7890 或 {}:10808）", host, host))?;
    if port == 0 {
        return Err("代理端口号无效".to_string());
    }

    if !parsed.path().is_empty() && parsed.path() != "/" {
        return Err("代理地址不应包含路径，请只保留协议、主机和端口（如 http://127.0.0.1:7890）".to_string());
    }
    if parsed.query().is_some() || parsed.fragment().is_some() {
        return Err("代理地址不应包含查询参数".to_string());
    }

    // Canonicalize trailing slash away so UI & presets compare cleanly (`http://127.0.0.1:7890`).
    let mut clean = parsed;
    clean.set_path("");
    Ok(clean.to_string().trim_end_matches('/').to_string())
}

/// Converts a normalized proxy URL into the internal URL passed to `reqwest::Proxy::all`.
/// Upgrades `socks5://` -> `socks5h://` (and `socks4://` -> `socks4a://`) so domain names are resolved
/// remotely through the SOCKS proxy instead of leaking to polluted local DNS when TUN mode is off.
pub fn reqwest_proxy_url(normalized: &str) -> String {
    if let Some(rest) = normalized.strip_prefix("socks5://") {
        format!("socks5h://{}", rest)
    } else if let Some(rest) = normalized.strip_prefix("socks4://") {
        format!("socks4a://{}", rest)
    } else {
        normalized.to_string()
    }
}

/// Queries the OS system proxy (env vars + Windows Registry `Internet Settings` + macOS `SCDynamicStore`).
fn detect_system_proxy_for(probe: &str) -> Option<String> {
    let matcher = hyper_util::client::proxy::matcher::Matcher::from_system();
    let probe: axum::http::Uri = probe.parse().ok()?;
    let intercept = matcher.intercept(&probe)?;
    let s = intercept.uri().to_string().trim_end_matches('/').to_string();
    if s.is_empty() {
        None
    } else {
        Some(s)
    }
}

pub fn detect_system_proxy_uncached() -> Option<String> {
    detect_system_proxy_for("https://www.example.com/")
}

fn detect_system_proxy_snapshot_cached() -> SystemProxySnapshot {
    const TTL: Duration = Duration::from_secs(4);
    if let Some((ts, ref cached)) = *SYSTEM_PROXY_CACHE.read() {
        if ts.elapsed() < TTL {
            return cached.clone();
        }
    }
    let snapshot = SystemProxySnapshot {
        http: detect_system_proxy_for("http://www.example.com/"),
        https: detect_system_proxy_for("https://www.example.com/"),
    };
    *SYSTEM_PROXY_CACHE.write() = Some((Instant::now(), snapshot.clone()));
    snapshot
}

pub fn detect_system_proxy_cached() -> Option<String> {
    detect_system_proxy_snapshot_cached().https
}

pub fn invalidate_system_proxy_cache() {
    *SYSTEM_PROXY_CACHE.write() = None;
}

/// Validates and updates the process-wide proxy policy.
/// In `"manual"` mode, `raw_url` must be non-empty unless `allow_empty_manual` is true (e.g. loading saved state).
pub fn set_global_proxy(
    raw_mode: &str,
    raw_url: &str,
    allow_empty_manual: bool,
) -> Result<NetProxyConfig, String> {
    let mode = normalize_proxy_mode(raw_mode)?;
    let url = normalize_proxy_url(raw_url)?;
    if mode == "manual" && url.is_empty() && !allow_empty_manual {
        return Err(
            "手动代理模式下请填写代理地址（例如 http://127.0.0.1:7890 或 socks5://127.0.0.1:10808）"
                .to_string(),
        );
    }
    let next = NetProxyConfig { mode, url };
    *GLOBAL_PROXY.write() = next.clone();
    invalidate_system_proxy_cache();
    Ok(next)
}

pub fn get_global_proxy() -> NetProxyConfig {
    GLOBAL_PROXY.read().clone()
}

pub fn is_manual_proxy_active() -> bool {
    let cfg = GLOBAL_PROXY.read();
    cfg.mode == "manual" && !cfg.url.is_empty()
}

fn proxy_requires_rust_media_tunnel(proxy_url: &str) -> bool {
    let lower = proxy_url.trim().to_ascii_lowercase();
    // `dart:io` `findProxy` only speaks plain HTTP CONNECT, so SOCKS, TLS-to-proxy (`https://`)
    // and credentialed proxies must be tunneled through the Rust proxy instead.
    lower.starts_with("socks") || lower.starts_with("https://") || lower.contains('@')
}

/// Whether external cover images handed to Flutter `Image.network` MUST be tunneled through our local
/// `127.0.0.1` Rust `ProxyServer` (true for SOCKS4/5, `https://` and credentialed proxies that `dart:io`
/// `HttpClient` cannot speak directly; plain `http://host:port` proxies are handled natively by
/// `IdjDesktopHttpOverrides`).
pub fn should_proxy_external_media() -> bool {
    let cfg = GLOBAL_PROXY.read().clone();
    match cfg.mode.as_str() {
        "manual" => !cfg.url.is_empty() && proxy_requires_rust_media_tunnel(&cfg.url),
        "direct" => false,
        _ => detect_system_proxy_cached().is_some_and(|u| proxy_requires_rust_media_tunnel(&u)),
    }
}

/// Whether external audio/live streams handed to `libmpv` (`media_kit`) should be routed through our
/// local `127.0.0.1` Rust `ProxyServer` so `libmpv` honors manual & OS system proxies without setting
/// global `http-proxy` (which would otherwise hijack `127.0.0.1` loopback streams).
pub fn should_proxy_external_streams() -> bool {
    let cfg = GLOBAL_PROXY.read().clone();
    match cfg.mode.as_str() {
        "manual" => !cfg.url.is_empty(),
        "direct" => false,
        _ => detect_system_proxy_cached().is_some(),
    }
}

/// Applies an explicit `(mode, normalized_url)` proxy policy onto a `reqwest::ClientBuilder`.
pub fn apply_explicit_proxy_policy(
    builder: reqwest::ClientBuilder,
    mode: &str,
    normalized_url: &str,
) -> Result<reqwest::ClientBuilder, String> {
    match mode {
        "direct" => Ok(builder.no_proxy()),
        "manual" if !normalized_url.is_empty() => {
            let internal_url = reqwest_proxy_url(normalized_url);
            let mut proxy = reqwest::Proxy::all(&internal_url)
                .map_err(|e| format!("构造代理客户端失败（{}）：{}", normalized_url, e))?;
            proxy = proxy.no_proxy(reqwest::NoProxy::from_string(NO_PROXY_BYPASS));
            // Clear ambient system/env proxies first, then install our explicit manual proxy + LAN bypass.
            Ok(builder.no_proxy().proxy(proxy))
        }
        _ => Ok(builder),
    }
}

/// Installs detected OS/env proxies explicitly (instead of relying on reqwest's built-in system
/// matcher) so the loopback/LAN bypass list also applies in `"system"` mode.
fn apply_system_proxy_urls(
    builder: reqwest::ClientBuilder,
    http_url: Option<&str>,
    https_url: Option<&str>,
) -> reqwest::ClientBuilder {
    let mut builder = builder.no_proxy();
    for (is_http, raw) in [(true, http_url), (false, https_url)] {
        let Some(raw) = raw.filter(|u| !u.trim().is_empty()) else {
            continue;
        };
        let internal = reqwest_proxy_url(raw);
        let built = if is_http {
            reqwest::Proxy::http(&internal)
        } else {
            reqwest::Proxy::https(&internal)
        };
        if let Ok(proxy) = built {
            builder = builder.proxy(proxy.no_proxy(reqwest::NoProxy::from_string(NO_PROXY_BYPASS)));
        }
    }
    builder
}

/// Applies the active global proxy policy onto a `reqwest::ClientBuilder`.
pub fn apply_proxy_policy(builder: reqwest::ClientBuilder) -> reqwest::ClientBuilder {
    let cfg = GLOBAL_PROXY.read().clone();
    match cfg.mode.as_str() {
        "direct" => builder.no_proxy(),
        "manual" if !cfg.url.is_empty() => {
            let internal_url = reqwest_proxy_url(&cfg.url);
            match reqwest::Proxy::all(&internal_url) {
                Ok(proxy) => {
                    let proxy = proxy.no_proxy(reqwest::NoProxy::from_string(NO_PROXY_BYPASS));
                    builder.no_proxy().proxy(proxy)
                }
                Err(_) => builder,
            }
        }
        "system" => {
            let snapshot = detect_system_proxy_snapshot_cached();
            apply_system_proxy_urls(builder, snapshot.http.as_deref(), snapshot.https.as_deref())
        }
        _ => builder,
    }
}

/// Human-readable status snapshot for Settings UI & diagnostics.
pub fn proxy_status_json() -> Value {
    let cfg = get_global_proxy();
    let detected = detect_system_proxy_uncached();
    let effective = match cfg.mode.as_str() {
        "direct" => "direct".to_string(),
        "manual" if !cfg.url.is_empty() => cfg.url.clone(),
        _ => detected.clone().unwrap_or_else(|| "direct".to_string()),
    };
    json!({
        "mode": cfg.mode,
        "url": cfg.url,
        "systemProxy": detected,
        "effective": effective,
    })
}

/// Probes network connectivity through a given `(raw_mode, raw_url)` configuration without mutating saved settings.
pub async fn test_proxy_connectivity(
    raw_mode: &str,
    raw_url: &str,
    custom_target: Option<&str>,
) -> Result<Value, String> {
    let mode = normalize_proxy_mode(raw_mode)?;
    let url = normalize_proxy_url(raw_url)?;
    if mode == "manual" && url.is_empty() {
        return Err("请先填写代理地址（如 http://127.0.0.1:7890 或 socks5://127.0.0.1:10808）".to_string());
    }

    let builder = reqwest::Client::builder()
        .connect_timeout(Duration::from_secs(6))
        .timeout(Duration::from_secs(10))
        .redirect(reqwest::redirect::Policy::limited(4))
        .user_agent("Mozilla/5.0 (Windows NT 10.0; Win64; x64) iDuanJu-ProxyProbe/1.0");
    let client = apply_explicit_proxy_policy(builder, &mode, &url)?
        .build()
        .map_err(|e| format!("创建测试客户端失败：{}", e))?;

    let targets: Vec<String> = if let Some(t) = custom_target.map(str::trim).filter(|s| !s.is_empty()) {
        let parsed = Url::parse(t).map_err(|e| format!("测试目标链接无效：{}", e))?;
        if !matches!(parsed.scheme(), "http" | "https") {
            return Err("测试目标仅支持 http/https 链接".to_string());
        }
        vec![parsed.to_string()]
    } else {
        vec![
            "https://www.google.com/generate_204".to_string(),
            "https://api.github.com/zen".to_string(),
            "https://cp.cloudflare.com/generate_204".to_string(),
        ]
    };

    let detected_sys = if mode == "system" {
        detect_system_proxy_uncached()
    } else {
        None
    };

    let mut last_err = String::new();
    for target in &targets {
        let started = Instant::now();
        match client.get(target).send().await {
            Ok(resp) => {
                let elapsed_ms = started.elapsed().as_millis() as u64;
                let status = resp.status().as_u16();
                if status < 500 {
                    return Ok(json!({
                        "ok": true,
                        "status": status,
                        "elapsedMs": elapsed_ms,
                        "target": target,
                        "mode": mode,
                        "proxyUrl": url,
                        "systemProxy": detected_sys,
                    }));
                }
                last_err = format!("目标返回 HTTP {}（{}）", status, target);
            }
            Err(e) => {
                if mode == "manual" && e.is_connect() {
                    return Err(format!(
                        "无法连接代理服务器 {}，请确认代理软件（Clash / v2rayN 等）已启动且端口/协议填写正确（{}）",
                        url, e
                    ));
                }
                last_err = format!("{} 请求失败：{}", target, e);
            }
        }
    }

    if mode == "system" && detected_sys.is_none() {
        Err(format!(
            "连接海外测试节点失败（当前未检测到系统代理，若代理软件未开 TUN/全局模式，请开启「系统代理」或切换为「手动代理」）：{}",
            last_err
        ))
    } else {
        Err(format!("代理连通性测试失败：{}", last_err))
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn normalizes_proxy_urls_and_upgrades_socks5_to_remote_dns() {
        assert_eq!(normalize_proxy_url("").unwrap(), "");
        assert_eq!(
            normalize_proxy_url("127.0.0.1:7890").unwrap(),
            "http://127.0.0.1:7890"
        );
        assert_eq!(
            normalize_proxy_url("  http://127.0.0.1:7890/  ").unwrap(),
            "http://127.0.0.1:7890"
        );
        assert_eq!(
            normalize_proxy_url("socks5://127.0.0.1:10808").unwrap(),
            "socks5://127.0.0.1:10808"
        );
        assert_eq!(
            normalize_proxy_url("socks5://user:pass@127.0.0.1:10808").unwrap(),
            "socks5://user:pass@127.0.0.1:10808"
        );
        assert_eq!(
            reqwest_proxy_url("socks5://127.0.0.1:10808"),
            "socks5h://127.0.0.1:10808"
        );
        assert_eq!(
            reqwest_proxy_url("http://127.0.0.1:7890"),
            "http://127.0.0.1:7890"
        );
    }

    #[test]
    fn rejects_invalid_proxy_urls() {
        assert!(normalize_proxy_url("ftp://127.0.0.1:21").is_err());
        assert!(
            normalize_proxy_url("http://127.0.0.1").is_err(),
            "missing port must fail"
        );
        assert!(
            normalize_proxy_url("http://127.0.0.1:7890/pac").is_err(),
            "path must fail"
        );
        assert!(normalize_proxy_mode("pac").is_err());
    }

    #[test]
    fn builds_reqwest_clients_for_http_and_socks5_policies() {
        let b1 = apply_explicit_proxy_policy(reqwest::Client::builder(), "manual", "http://127.0.0.1:7890")
            .expect("http proxy policy");
        assert!(b1.build().is_ok());

        let b2 =
            apply_explicit_proxy_policy(reqwest::Client::builder(), "manual", "socks5://127.0.0.1:10808")
                .expect("socks5 proxy policy");
        assert!(b2.build().is_ok());

        let b3 =
            apply_explicit_proxy_policy(reqwest::Client::builder(), "direct", "").expect("direct policy");
        assert!(b3.build().is_ok());
    }

    #[tokio::test]
    async fn probe_routes_through_local_http_proxy() {
        use axum::{extract::Request, routing::any, Router};
        use std::sync::{
            atomic::{AtomicUsize, Ordering},
            Arc,
        };
        use tokio::net::TcpListener;

        let proxy_hits = Arc::new(AtomicUsize::new(0));
        let hits_c = proxy_hits.clone();
        let mock_proxy = Router::new().fallback(any(move |_req: Request| {
            let hits = hits_c.clone();
            async move {
                hits.fetch_add(1, Ordering::SeqCst);
                (axum::http::StatusCode::NO_CONTENT, "")
            }
        }));
        let listener = TcpListener::bind("127.0.0.1:0").await.unwrap();
        let proxy_port = listener.local_addr().unwrap().port();
        tokio::spawn(async move {
            let _ = axum::serve(listener, mock_proxy).await;
        });

        let res = test_proxy_connectivity(
            "manual",
            &format!("127.0.0.1:{}", proxy_port),
            Some("http://example.com/probe"),
        )
        .await
        .expect("probe through mock HTTP proxy should succeed");
        assert_eq!(res["ok"], json!(true));
        assert_eq!(res["status"], json!(204));
        assert_eq!(res["proxyUrl"], json!(format!("http://127.0.0.1:{}", proxy_port)));
        assert!(
            proxy_hits.load(Ordering::SeqCst) >= 1,
            "request to example.com must hit the configured manual HTTP proxy"
        );
    }

    #[test]
    fn engine_set_proxy_rpc_persists_and_normalizes() {
        let dir = std::env::temp_dir().join(format!("idj_proxy_rpc_test_{}", uuid::Uuid::new_v4().simple()));
        let eng = crate::state::CoreEngine::init(dir.clone()).expect("init core");
        let bad = eng.invoke("app.set_proxy", json!({ "mode": "manual", "url": "" }));
        assert!(!bad.ok, "manual mode with empty url must fail validation");

        let ok_set = eng.invoke(
            "app.set_proxy",
            json!({ "mode": "manual", "url": "127.0.0.1:7890" }),
        );
        assert!(ok_set.ok, "set_proxy failed: {:?}", ok_set.error);
        let data = ok_set.data.unwrap();
        assert_eq!(data["mode"], "manual");
        assert_eq!(data["url"], "http://127.0.0.1:7890");
        assert_eq!(data["settings"]["proxyMode"], "manual");
        assert_eq!(data["settings"]["proxyUrl"], "http://127.0.0.1:7890");

        let reset = eng.invoke("app.set_proxy", json!({ "mode": "system", "url": "" }));
        assert!(reset.ok);
        let _ = std::fs::remove_dir_all(dir);
    }

    /// In `system` mode the detected OS/env proxy is installed explicitly so the loopback/LAN
    /// bypass list still applies; without it reqwest's built-in matcher would proxy NAS/WebDAV/local
    /// media traffic through the upstream proxy when a system proxy is enabled.
    #[tokio::test]
    async fn system_policy_bypasses_loopback_and_lan_hosts() {
        use axum::{routing::any, routing::get, Router};
        use std::sync::{
            atomic::{AtomicUsize, Ordering},
            Arc,
        };
        use tokio::net::TcpListener;

        let proxy_hits = Arc::new(AtomicUsize::new(0));
        let hits_c = proxy_hits.clone();
        let mock_proxy = Router::new().fallback(any(move |_req: axum::extract::Request| {
            let hits = hits_c.clone();
            async move {
                hits.fetch_add(1, Ordering::SeqCst);
                (axum::http::StatusCode::NO_CONTENT, "")
            }
        }));
        let proxy_listener = TcpListener::bind("127.0.0.1:0").await.unwrap();
        let proxy_port = proxy_listener.local_addr().unwrap().port();
        tokio::spawn(async move {
            let _ = axum::serve(proxy_listener, mock_proxy).await;
        });

        let origin = Router::new().route("/health", get(|| async { "ok" }));
        let origin_listener = TcpListener::bind("127.0.0.1:0").await.unwrap();
        let origin_port = origin_listener.local_addr().unwrap().port();
        tokio::spawn(async move {
            let _ = axum::serve(origin_listener, origin).await;
        });

        let client = apply_system_proxy_urls(
            reqwest::Client::builder(),
            Some(&format!("http://127.0.0.1:{}", proxy_port)),
            Some(&format!("http://127.0.0.1:{}", proxy_port)),
        )
        .build()
        .expect("system policy client");

        let resp = client
            .get(format!("http://127.0.0.1:{}/health", origin_port))
            .send()
            .await
            .expect("direct request to local origin must succeed");
        assert_eq!(resp.status(), 200);
        assert_eq!(
            proxy_hits.load(Ordering::SeqCst),
            0,
            "loopback traffic must bypass the detected system proxy"
        );
    }
}
