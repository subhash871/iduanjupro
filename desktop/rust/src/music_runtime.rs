use crate::crypto_host::{aes_crypt, decode_bytes, encode_bytes, gunzip_bytes, hash_bytes, hmac_bytes};
use crate::models::{LyricsResult, MusicPluginConfig, MusicResolveResult, MusicTrack, NasMusicConfig};
use crate::security::is_blocked_private_host;
use regex::Regex;
use rquickjs::{Context, Function, Runtime};
use serde_json::{json, Value};
use std::collections::HashMap;
use url::Url;

/// Parses MusicFree JS or `plugins.json` subscription, or LX Music custom JS header metadata.
pub fn parse_lx_header(script: &str, fallback_name: &str) -> (String, String, String, String) {
    let extract = |tag: &str| -> String {
        let pat = format!(r"(?i)@{}\s+([^\r\n\*]+)", tag);
        Regex::new(&pat)
            .ok()
            .and_then(|re| re.captures(script))
            .and_then(|c| c.get(1))
            .map(|m| m.as_str().trim().to_string())
            .unwrap_or_default()
    };
    let name = extract("name");
    (
        if name.is_empty() {
            fallback_name.to_string()
        } else {
            name
        },
        extract("version"),
        extract("author"),
        extract("description"),
    )
}

/// Evaluates a MusicFree CommonJS plugin in QuickJS with axios/crypto-js/cheerio-lite shims.
pub async fn invoke_musicfree(
    plugin: MusicPluginConfig,
    action: String,
    args: Value,
) -> Result<Value, String> {
    let rt_handle = tokio::runtime::Handle::current();
    tokio::task::spawn_blocking(move || {
        let client = crate::net_proxy::apply_proxy_policy(
            reqwest::Client::builder().timeout(std::time::Duration::from_secs(18)),
        )
        .build()
        .map_err(|e| e.to_string())?;

        let runtime = Runtime::new().map_err(|e| e.to_string())?;
        runtime.set_memory_limit(48 * 1024 * 1024);
        let ctx = Context::full(&runtime).map_err(|e| e.to_string())?;

        ctx.with(|ctx| -> Result<(), String> {
            let client_c = client.clone();
            let rt_c = rt_handle.clone();
            let http_fn = Function::new(ctx.clone(), move |req_json: String| -> String {
                let req_v: Value = serde_json::from_str(&req_json).unwrap_or(json!({}));
                let url = req_v.get("url").and_then(|v| v.as_str()).unwrap_or("").to_string();
                let Ok(parsed) = Url::parse(&url) else {
                    return json!({ "error": "invalid url" }).to_string();
                };
                if is_blocked_private_host(parsed.host_str().unwrap_or("")) {
                    return json!({ "error": "blocked private host" }).to_string();
                }
                let method = req_v
                    .get("method")
                    .and_then(|v| v.as_str())
                    .unwrap_or("GET")
                    .to_ascii_uppercase();
                let m = reqwest::Method::from_bytes(method.as_bytes()).unwrap_or(reqwest::Method::GET);
                let mut b = client_c.request(m, parsed);
                if let Some(hdrs) = req_v.get("headers").and_then(|v| v.as_object()) {
                    for (k, v) in hdrs {
                        b = b.header(k.as_str(), v.as_str().unwrap_or(&v.to_string()));
                    }
                }
                if let Some(params) = req_v.get("params").and_then(|v| v.as_object()) {
                    let pairs: Vec<(String, String)> = params
                        .iter()
                        .map(|(k, v)| (k.clone(), v.as_str().map(|s| s.to_string()).unwrap_or_else(|| v.to_string())))
                        .collect();
                    b = b.query(&pairs);
                }
                if let Some(data) = req_v.get("data") {
                    if data.is_string() {
                        b = b.body(data.as_str().unwrap_or("").to_string());
                    } else if !data.is_null() {
                        b = b.json(data);
                    }
                }
                rt_c.block_on(async move {
                    match b.send().await {
                        Ok(resp) => {
                            let status = resp.status().as_u16();
                            let mut headers = serde_json::Map::new();
                            for (k, v) in resp.headers() {
                                if let Ok(s) = v.to_str() {
                                    headers.insert(k.as_str().to_ascii_lowercase(), json!(s));
                                }
                            }
                            let bytes = resp.bytes().await.unwrap_or_default();
                            let text = String::from_utf8_lossy(&bytes).into_owned();
                            let data_val: Value = serde_json::from_str(&text).unwrap_or(json!(text));
                            json!({ "status": status, "headers": headers, "data": data_val }).to_string()
                        }
                        Err(e) => json!({ "error": e.to_string() }).to_string(),
                    }
                })
            })
            .map_err(|e| e.to_string())?;

            let crypto_fn = Function::new(ctx.clone(), move |op: String, payload: String| -> String {
                let v: Value = serde_json::from_str(&payload).unwrap_or(json!({}));
                let s = |k: &str| v.get(k).and_then(|x| x.as_str()).unwrap_or("");
                let res = match op.as_str() {
                    "md5" | "sha1" | "sha256" => hash_bytes(&op, s("data").as_bytes())
                        .and_then(|b| encode_bytes(&b, Some("hex"))),
                    "hmac" => hmac_bytes(s("alg"), s("key").as_bytes(), s("data").as_bytes())
                        .and_then(|b| encode_bytes(&b, Some("hex"))),
                    "aes" => {
                        let key = decode_bytes(s("key"), Some(s("keyEnc"))).unwrap_or_default();
                        let iv = if s("iv").is_empty() { None } else { decode_bytes(s("iv"), Some(s("ivEnc"))).ok() };
                        let data = decode_bytes(s("data"), Some(s("inEnc"))).unwrap_or_default();
                        aes_crypt(s("dir") == "enc", s("mode"), &key, iv.as_deref(), &data, true)
                            .and_then(|b| encode_bytes(&b, Some(s("outEnc"))))
                    }
                    "gunzip" => decode_bytes(s("data"), Some("base64"))
                        .and_then(|b| gunzip_bytes(&b))
                        .map(|b| String::from_utf8_lossy(&b).into_owned()),
                    _ => Err("unsupported".into()),
                };
                match res {
                    Ok(out) => json!({ "ok": true, "val": out }).to_string(),
                    Err(e) => json!({ "ok": false, "err": e }).to_string(),
                }
            })
            .map_err(|e| e.to_string())?;

            ctx.globals().set("__mf_http", http_fn).map_err(|e| e.to_string())?;
            ctx.globals().set("__mf_crypto", crypto_fn).map_err(|e| e.to_string())?;

            let shim = r#"
                const __axios = async function(cfg) {
                  const res = JSON.parse(__mf_http(JSON.stringify(cfg || {})));
                  if (res.error) throw new Error(res.error);
                  return res;
                };
                __axios.get = (url, cfg) => __axios(Object.assign({}, cfg || {}, { url, method: 'GET' }));
                __axios.post = (url, data, cfg) => __axios(Object.assign({}, cfg || {}, { url, data, method: 'POST' }));
                __axios.default = __axios;
                const __cryptoJs = {
                  MD5: (s) => ({ toString: () => JSON.parse(__mf_crypto('md5', JSON.stringify({ data: String(s) }))).val || '' }),
                  SHA1: (s) => ({ toString: () => JSON.parse(__mf_crypto('sha1', JSON.stringify({ data: String(s) }))).val || '' }),
                  SHA256: (s) => ({ toString: () => JSON.parse(__mf_crypto('sha256', JSON.stringify({ data: String(s) }))).val || '' }),
                  enc: { Utf8: { parse: (s) => String(s) }, Base64: { stringify: (s) => String(s) }, Hex: { stringify: (s) => String(s) } }
                };
                const module = { exports: {} };
                const exports = module.exports;
                function require(name) {
                  if (name === 'axios') return __axios;
                  if (name === 'crypto-js') return __cryptoJs;
                  if (name === 'he') return { decode: (s) => String(s || '') };
                  if (name === 'dayjs') return () => ({ format: () => '' });
                  return {};
                }
            "#;

            let full = format!(
                "{}\n{}\n;globalThis.__mf_mod = module.exports;",
                shim, plugin.script
            );
            let _: rquickjs::Value = ctx.eval(full.as_str()).map_err(|e| format!("MusicFree 加载失败：{}", e))?;

            let driver = format!(
                r#"
                globalThis.__mf_out = null;
                globalThis.__mf_err = null;
                (async function() {{
                  try {{
                    const m = globalThis.__mf_mod || {{}};
                    const a = {args};
                    let r = null;
                    if ({act} === 'inspect') {{
                      r = {{
                        platform: m.platform || m.name || '',
                        version: m.version || '1.0.0',
                        author: m.author || '',
                        capabilities: [
                          typeof m.search === 'function' ? 'search' : null,
                          typeof m.getMediaSource === 'function' ? 'mediaSource' : null,
                          typeof m.getLyric === 'function' ? 'lyric' : null,
                          typeof m.getTopLists === 'function' ? 'topLists' : null,
                          typeof m.getRecommendSheetTags === 'function' ? 'recommendSheets' : null,
                        ].filter(Boolean)
                      }};
                    }} else if ({act} === 'search' && typeof m.search === 'function') {{
                      r = await m.search(a.query || '', a.page || 1, a.type || 'music');
                    }} else if ({act} === 'mediaSource' && typeof m.getMediaSource === 'function') {{
                      r = await m.getMediaSource(a.track || {{}}, a.quality || 'high');
                    }} else if ({act} === 'lyric' && typeof m.getLyric === 'function') {{
                      r = await m.getLyric(a.track || {{}});
                    }} else if ({act} === 'topLists' && typeof m.getTopLists === 'function') {{
                      r = await m.getTopLists();
                    }} else {{
                      throw new Error('插件不支持操作: ' + {act});
                    }}
                    globalThis.__mf_out = JSON.stringify(r === undefined ? null : r);
                  }} catch (e) {{
                    globalThis.__mf_err = String(e && e.message ? e.message : e);
                  }}
                }})();
                "#,
                act = serde_json::to_string(&action).unwrap(),
                args = serde_json::to_string(&args).unwrap()
            );
            let _: rquickjs::Value = ctx.eval(driver.as_str()).map_err(|e| e.to_string())?;
            Ok(())
        })?;

        while runtime.is_job_pending() {
            let _ = runtime.execute_pending_job();
        }

        ctx.with(|ctx| -> Result<Value, String> {
            let err_val: rquickjs::Value = ctx
                .globals()
                .get("__mf_err")
                .unwrap_or(rquickjs::Value::new_null(ctx.clone()));
            if let Some(es) = err_val.as_string().and_then(|s| s.to_string().ok()) {
                return Err(es);
            }
            let out_val: rquickjs::Value = ctx
                .globals()
                .get("__mf_out")
                .unwrap_or(rquickjs::Value::new_null(ctx.clone()));
            let os = out_val
                .as_string()
                .and_then(|s| s.to_string().ok())
                .unwrap_or_else(|| "null".to_string());
            serde_json::from_str(&os).map_err(|e| e.to_string())
        })
    })
    .await
    .map_err(|e| e.to_string())?
}

/// Fetches synced karaoke/LRC lyrics from free public LRCLIB as serverless fallback.
pub async fn fetch_lrclib_lyrics(title: &str, artist: &str) -> Result<LyricsResult, String> {
    let client = crate::net_proxy::apply_proxy_policy(
        reqwest::Client::builder()
            .timeout(std::time::Duration::from_secs(10))
            .user_agent("iDuanJu-Desktop/1.0.0"),
    )
    .build()
    .map_err(|e| e.to_string())?;
    let resp = client
        .get("https://lrclib.net/api/search")
        .query(&[("track_name", title), ("artist_name", artist)])
        .send()
        .await
        .map_err(|e| e.to_string())?;
    let list: Vec<Value> = resp.json().await.unwrap_or_default();
    if let Some(first) = list.first() {
        let synced = first
            .get("syncedLyrics")
            .and_then(|v| v.as_str())
            .or_else(|| first.get("plainLyrics").and_then(|v| v.as_str()))
            .unwrap_or("")
            .to_string();
        if !synced.is_empty() {
            return Ok(LyricsResult {
                lrc: synced,
                trans: None,
                roma: None,
                source: "LRCLIB".to_string(),
            });
        }
    }
    Err("未找到匹配歌词".to_string())
}

/// Direct personal NAS connectors (1:1 parity with iOS `MusicProviders.swift`):
/// supports Navidrome (OpenSubsonic), Emby, Jellyfin, and 飞牛音乐 (fnOS).
pub async fn nas_fetch_tracks(
    cfg: &NasMusicConfig,
    query: Option<&str>,
    plugin_id: &str,
) -> Result<Vec<MusicTrack>, String> {
    match cfg.kind.to_ascii_lowercase().as_str() {
        "emby" => emby_fetch_tracks(cfg, query, plugin_id, false).await,
        "jellyfin" => emby_fetch_tracks(cfg, query, plugin_id, true).await,
        "fnos" => fnos_fetch_tracks(cfg, query, plugin_id).await,
        _ => navidrome_fetch_tracks(cfg, query, plugin_id).await,
    }
}

pub async fn nas_resolve_stream(cfg: &NasMusicConfig, track_id: &str) -> Result<MusicResolveResult, String> {
    match cfg.kind.to_ascii_lowercase().as_str() {
        "emby" => emby_resolve_stream(cfg, track_id, false).await,
        "jellyfin" => emby_resolve_stream(cfg, track_id, true).await,
        "fnos" => fnos_resolve_stream(cfg, track_id).await,
        _ => navidrome_stream_url(cfg, track_id),
    }
}

fn nas_url_encode(s: &str) -> String {
    url::form_urlencoded::byte_serialize(s.as_bytes()).collect()
}

fn nas_http_client() -> Result<reqwest::Client, String> {
    crate::net_proxy::apply_proxy_policy(
        reqwest::Client::builder().timeout(std::time::Duration::from_secs(16)),
    )
    .build()
    .map_err(|e| e.to_string())
}

/// Navidrome / OpenSubsonic: supports keyword search AND full-library fetch (with `getRandomSongs` fallback).
async fn navidrome_fetch_tracks(
    cfg: &NasMusicConfig,
    query: Option<&str>,
    plugin_id: &str,
) -> Result<Vec<MusicTrack>, String> {
    let base = cfg.server_url.trim().trim_end_matches('/');
    if base.is_empty() || cfg.username.trim().is_empty() {
        return Err("请填写完整的 Navidrome 服务器地址与用户名".into());
    }
    let salt = crate::crypto_host::random_hex(6);
    let token = encode_bytes(
        &hash_bytes("md5", format!("{}{}", cfg.password, salt).as_bytes())?,
        Some("hex"),
    )?;
    let client = nas_http_client()?;

    let parse_songs = |songs: &[Value]| -> Vec<MusicTrack> {
        let mut out = Vec::new();
        for s in songs {
            let id = s.get("id").and_then(|v| v.as_str()).unwrap_or("").to_string();
            if id.is_empty() {
                continue;
            }
            let cover_id = s.get("coverArt").and_then(|v| v.as_str()).unwrap_or(&id);
            let cover = format!(
                "{}/rest/getCoverArt.view?u={}&t={}&s={}&v=1.16.1&c=iDuanJuPC&id={}&size=500",
                base,
                nas_url_encode(&cfg.username),
                token,
                salt,
                nas_url_encode(cover_id)
            );
            let suffix = s
                .get("suffix")
                .and_then(|v| v.as_str())
                .unwrap_or("FLAC")
                .to_ascii_uppercase();
            let br = s.get("bitRate").and_then(|v| v.as_i64()).unwrap_or(0);
            let quality_label = if br > 0 {
                format!("{} {}k", suffix, br)
            } else {
                format!("{} 无损", suffix)
            };
            out.push(MusicTrack {
                id: id.clone(),
                plugin_id: plugin_id.to_string(),
                platform: "Navidrome".to_string(),
                title: s.get("title").and_then(|v| v.as_str()).unwrap_or("").to_string(),
                artist: s
                    .get("artist")
                    .and_then(|v| v.as_str())
                    .unwrap_or("未知歌手")
                    .to_string(),
                album: s.get("album").and_then(|v| v.as_str()).unwrap_or("").to_string(),
                cover,
                duration_ms: s.get("duration").and_then(|v| v.as_i64()).unwrap_or(0) * 1000,
                quality_label,
                entitlement: "full".to_string(),
                raw: Some(s.clone()),
                ..Default::default()
            });
        }
        out
    };

    let q_str = query.unwrap_or("").trim();
    let song_count = if q_str.is_empty() { "200" } else { "50" };
    let resp: Value = client
        .get(format!("{}/rest/search3.view", base))
        .query(&[
            ("u", cfg.username.as_str()),
            ("t", token.as_str()),
            ("s", salt.as_str()),
            ("v", "1.16.1"),
            ("c", "iDuanJuPC"),
            ("f", "json"),
            ("query", q_str),
            ("songCount", song_count),
            ("albumCount", "0"),
            ("artistCount", "0"),
        ])
        .send()
        .await
        .map_err(|e| format!("连接 Navidrome 失败：{}", e))?
        .json()
        .await
        .map_err(|e| format!("解析 Navidrome 响应失败：{}", e))?;

    if resp.pointer("/subsonic-response/status").and_then(|v| v.as_str()) == Some("failed") {
        let msg = resp
            .pointer("/subsonic-response/error/message")
            .and_then(|v| v.as_str())
            .unwrap_or("账号或密码错误");
        return Err(format!("Navidrome 认证失败：{}", msg));
    }

    let songs = resp
        .pointer("/subsonic-response/searchResult3/song")
        .and_then(|v| v.as_array())
        .cloned()
        .unwrap_or_default();
    let tracks = parse_songs(&songs);
    if !tracks.is_empty() || !q_str.is_empty() {
        return Ok(tracks);
    }

    // Fallback for servers that reject empty search3 query
    let fb: Value = client
        .get(format!("{}/rest/getRandomSongs.view", base))
        .query(&[
            ("u", cfg.username.as_str()),
            ("t", token.as_str()),
            ("s", salt.as_str()),
            ("v", "1.16.1"),
            ("c", "iDuanJuPC"),
            ("f", "json"),
            ("size", "200"),
        ])
        .send()
        .await
        .map_err(|e| e.to_string())?
        .json()
        .await
        .map_err(|e| e.to_string())?;
    let fb_songs = fb
        .pointer("/subsonic-response/randomSongs/song")
        .and_then(|v| v.as_array())
        .cloned()
        .unwrap_or_default();
    Ok(parse_songs(&fb_songs))
}

pub fn navidrome_stream_url(cfg: &NasMusicConfig, track_id: &str) -> Result<MusicResolveResult, String> {
    let salt = crate::crypto_host::random_hex(6);
    let token = encode_bytes(
        &hash_bytes("md5", format!("{}{}", cfg.password, salt).as_bytes())?,
        Some("hex"),
    )?;
    let base = cfg.server_url.trim().trim_end_matches('/');
    let url = format!(
        "{}/rest/stream.view?u={}&t={}&s={}&v=1.16.1&c=iDuanJuPC&id={}&format=raw",
        base,
        nas_url_encode(&cfg.username),
        token,
        salt,
        nas_url_encode(track_id)
    );
    Ok(MusicResolveResult {
        url,
        proxied_url: None,
        headers: HashMap::new(),
        quality: "Navidrome 无损".to_string(),
        entitlement: "full".to_string(),
        actual_source: "Navidrome NAS".to_string(),
        cover: None,
        album: None,
    })
}

async fn emby_authenticate(
    client: &reqwest::Client,
    base: &str,
    cfg: &NasMusicConfig,
    is_jellyfin: bool,
) -> Result<(String, String), String> {
    if !cfg.username.trim().is_empty() {
        let auth_hdr = if is_jellyfin {
            "MediaBrowser Client=\"iDuanJu\", Device=\"Desktop\", DeviceId=\"idj-desktop\", Version=\"1.0.4\""
        } else {
            "Emby Client=\"iDuanJu\", Device=\"Desktop\", DeviceId=\"idj-desktop\", Version=\"1.0.4\""
        };
        let resp = client
            .post(format!("{}/Users/AuthenticateByName", base))
            .header("X-Emby-Authorization", auth_hdr)
            .json(&json!({
                "Username": cfg.username.trim(),
                "Pw": cfg.password
            }))
            .send()
            .await
            .map_err(|e| {
                format!(
                    "连接 {} 失败：{}",
                    if is_jellyfin { "Jellyfin" } else { "Emby" },
                    e
                )
            })?;
        if resp.status().is_success() {
            let root: Value = resp.json().await.map_err(|e| e.to_string())?;
            if let Some(tok) = root
                .get("AccessToken")
                .and_then(|v| v.as_str())
                .filter(|s| !s.is_empty())
            {
                let uid = root
                    .pointer("/User/Id")
                    .and_then(|v| v.as_str())
                    .unwrap_or("")
                    .to_string();
                return Ok((tok.to_string(), uid));
            }
        } else {
            return Err(format!(
                "{} 登录失败 (HTTP {})，请核对用户名密码或留空用户名改填 API Key",
                if is_jellyfin { "Jellyfin" } else { "Emby" },
                resp.status().as_u16()
            ));
        }
    }
    let raw_key = cfg.password.trim();
    if raw_key.is_empty() {
        return Err("请填写密码或 API Key".into());
    }
    Ok((raw_key.to_string(), String::new()))
}

async fn emby_fetch_tracks(
    cfg: &NasMusicConfig,
    query: Option<&str>,
    plugin_id: &str,
    is_jellyfin: bool,
) -> Result<Vec<MusicTrack>, String> {
    let base = cfg.server_url.trim().trim_end_matches('/');
    if base.is_empty() {
        return Err("请填写服务器地址".into());
    }
    let client = nas_http_client()?;
    let (token, uid) = emby_authenticate(&client, base, cfg, is_jellyfin).await?;
    let label = if is_jellyfin { "Jellyfin" } else { "Emby" };
    let path_prefix = if uid.is_empty() {
        format!("{}/Items", base)
    } else {
        format!("{}/Users/{}/Items", base, uid)
    };
    let enc_tok = nas_url_encode(&token);
    let q_str = query.unwrap_or("").trim();
    let endpoint = if !q_str.is_empty() {
        format!(
            "{}?IncludeItemTypes=Audio&Recursive=true&Limit=50&Fields=MediaSources&SearchTerm={}&api_key={}",
            path_prefix,
            nas_url_encode(q_str),
            enc_tok
        )
    } else {
        format!(
            "{}?IncludeItemTypes=Audio&Recursive=true&SortBy=Album,ParentIndexNumber,IndexNumber,SortName&SortOrder=Ascending&StartIndex=0&Limit=250&Fields=MediaSources&api_key={}",
            path_prefix, enc_tok
        )
    };
    let resp = client
        .get(&endpoint)
        .header("X-Emby-Token", &token)
        .send()
        .await
        .map_err(|e| format!("拉取 {} 曲库失败：{}", label, e))?;
    if !resp.status().is_success() {
        return Err(format!("{} 返回 HTTP {}", label, resp.status().as_u16()));
    }
    let root: Value = resp.json().await.map_err(|e| e.to_string())?;
    let items = root
        .get("Items")
        .and_then(|v| v.as_array())
        .cloned()
        .unwrap_or_default();
    let mut hdrs = HashMap::new();
    hdrs.insert("X-Emby-Token".to_string(), token.clone());
    let mut out = Vec::new();
    for it in items {
        let id = it.get("Id").and_then(|v| v.as_str()).unwrap_or("").to_string();
        let title = it.get("Name").and_then(|v| v.as_str()).unwrap_or("").to_string();
        if id.is_empty() || title.is_empty() {
            continue;
        }
        let artists_arr: Vec<&str> = it
            .get("Artists")
            .and_then(|v| v.as_array())
            .map(|a| {
                a.iter()
                    .filter_map(|x| x.as_str())
                    .filter(|s| !s.is_empty())
                    .collect()
            })
            .unwrap_or_default();
        let album_artist = it
            .get("AlbumArtist")
            .and_then(|v| v.as_str())
            .unwrap_or("")
            .trim();
        let artist = if !artists_arr.is_empty() {
            artists_arr.join(" / ")
        } else if !album_artist.is_empty() {
            album_artist.to_string()
        } else {
            "未知歌手".to_string()
        };
        let album = it.get("Album").and_then(|v| v.as_str()).unwrap_or("").to_string();
        let ticks = it.get("RunTimeTicks").and_then(|v| v.as_i64()).unwrap_or(0);
        let duration_ms = ticks / 10_000;
        let mut q_label = format!("{} 原流", label);
        if let Some(first_ms) = it.pointer("/MediaSources/0") {
            let container = first_ms
                .get("Container")
                .and_then(|v| v.as_str())
                .unwrap_or("")
                .to_ascii_uppercase();
            let br = first_ms.get("Bitrate").and_then(|v| v.as_i64()).unwrap_or(0) / 1000;
            if !container.is_empty() && br > 0 {
                q_label = format!("{} {}k", container, br);
            } else if !container.is_empty() {
                q_label = format!("{} 原流", container);
            }
        }
        let cover = format!(
            "{}/Items/{}/Images/Primary?maxWidth=500&api_key={}",
            base,
            nas_url_encode(&id),
            enc_tok
        );
        let stream_url = format!(
            "{}/Audio/{}/stream?static=true&api_key={}",
            base,
            nas_url_encode(&id),
            enc_tok
        );
        out.push(MusicTrack {
            id,
            plugin_id: plugin_id.to_string(),
            platform: label.to_string(),
            title,
            artist,
            album,
            cover,
            duration_ms,
            quality_label: q_label,
            entitlement: "full".to_string(),
            stream_url: Some(stream_url),
            stream_headers: hdrs.clone(),
            raw: Some(it),
            ..Default::default()
        });
    }
    Ok(out)
}

async fn emby_resolve_stream(
    cfg: &NasMusicConfig,
    track_id: &str,
    is_jellyfin: bool,
) -> Result<MusicResolveResult, String> {
    let base = cfg.server_url.trim().trim_end_matches('/');
    let client = nas_http_client()?;
    let (token, _) = emby_authenticate(&client, base, cfg, is_jellyfin).await?;
    let label = if is_jellyfin { "Jellyfin" } else { "Emby" };
    let url = format!(
        "{}/Audio/{}/stream?static=true&api_key={}",
        base,
        nas_url_encode(track_id),
        nas_url_encode(&token)
    );
    let mut headers = HashMap::new();
    headers.insert("X-Emby-Token".to_string(), token);
    Ok(MusicResolveResult {
        url,
        proxied_url: None,
        headers,
        quality: format!("{} 原流", label),
        entitlement: "full".to_string(),
        actual_source: format!("{} NAS", label),
        cover: None,
        album: None,
    })
}

async fn fnos_login(client: &reqwest::Client, base: &str, cfg: &NasMusicConfig) -> Result<String, String> {
    if cfg.username.trim().is_empty() {
        return Err("请填写飞牛音乐账号".into());
    }
    let pw_hash = encode_bytes(&hash_bytes("sha256", cfg.password.as_bytes())?, Some("hex"))?;
    let resp = client
        .post(format!("{}/music/api/v1/user/password-login", base))
        .header("X-Music-API", "v1")
        .json(&json!({
            "username": cfg.username.trim(),
            "password": pw_hash,
            "deviceId": "iduanju0000000000000000000000001"
        }))
        .send()
        .await
        .map_err(|e| format!("连接飞牛音乐失败：{}", e))?;
    if !resp.status().is_success() {
        return Err(format!("飞牛音乐登录返回 HTTP {}", resp.status().as_u16()));
    }
    let root: Value = resp.json().await.map_err(|e| e.to_string())?;
    root.pointer("/data/userToken")
        .and_then(|v| v.as_str())
        .filter(|s| !s.is_empty())
        .map(|s| s.to_string())
        .ok_or_else(|| {
            let msg = root
                .get("message")
                .or_else(|| root.get("msg"))
                .and_then(|v| v.as_str())
                .unwrap_or("用户名或密码错误");
            format!("飞牛音乐登录失败：{}", msg)
        })
}

async fn fnos_fetch_tracks(
    cfg: &NasMusicConfig,
    query: Option<&str>,
    plugin_id: &str,
) -> Result<Vec<MusicTrack>, String> {
    let base = cfg.server_url.trim().trim_end_matches('/');
    if base.is_empty() {
        return Err("请填写飞牛音乐服务器地址".into());
    }
    let client = nas_http_client()?;
    let token = fnos_login(&client, base, cfg).await?;
    let cookie_val = format!("music-token={}", token);
    let q_str = query.unwrap_or("").trim();
    let endpoint = if !q_str.is_empty() {
        format!(
            "{}/music/api/v1/search/track?q={}&page=1&pageSize=50",
            base,
            nas_url_encode(q_str)
        )
    } else {
        format!("{}/music/api/v1/track/list?page=1&pageSize=200", base)
    };
    let resp = client
        .get(&endpoint)
        .header("Cookie", &cookie_val)
        .header("X-Music-API", "v1")
        .send()
        .await
        .map_err(|e| format!("拉取飞牛音乐曲库失败：{}", e))?;
    if !resp.status().is_success() {
        return Err(format!("飞牛音乐返回 HTTP {}", resp.status().as_u16()));
    }
    let root: Value = resp.json().await.map_err(|e| e.to_string())?;
    let list = root
        .pointer("/data/list")
        .or_else(|| root.pointer("/data/tracks"))
        .and_then(|v| v.as_array())
        .cloned()
        .unwrap_or_default();

    let mut hdrs = HashMap::new();
    hdrs.insert("Cookie".to_string(), cookie_val);
    hdrs.insert("X-Music-API".to_string(), "v1".to_string());

    let mut out = Vec::new();
    for it in list {
        let guid = it.get("guid").and_then(|v| v.as_str()).unwrap_or("").to_string();
        let title = it.get("title").and_then(|v| v.as_str()).unwrap_or("").to_string();
        if guid.is_empty() || title.is_empty() {
            continue;
        }
        let artist = it
            .get("artists")
            .and_then(|v| v.as_array())
            .map(|a| {
                a.iter()
                    .filter_map(|x| x.get("name").and_then(|n| n.as_str()))
                    .collect::<Vec<_>>()
                    .join(" / ")
            })
            .filter(|s| !s.is_empty())
            .or_else(|| it.get("artist").and_then(|v| v.as_str()).map(|s| s.to_string()))
            .unwrap_or_else(|| "未知歌手".to_string());
        let album = it
            .get("albumTitle")
            .or_else(|| it.get("album"))
            .and_then(|v| v.as_str())
            .unwrap_or("")
            .to_string();
        let dur_ms = it.get("duration").and_then(|v| v.as_i64()).unwrap_or(0) * 1000;
        let cover_id = it.get("coverId").and_then(|v| v.as_str()).unwrap_or("");
        let cover = if cover_id.is_empty() {
            String::new()
        } else {
            format!(
                "{}/music/api/v1/static/cover?coverId={}&size=500",
                base,
                nas_url_encode(cover_id)
            )
        };
        let stream_url = format!(
            "{}/music/api/v1/track/stream?guid={}",
            base,
            nas_url_encode(&guid)
        );
        out.push(MusicTrack {
            id: guid,
            plugin_id: plugin_id.to_string(),
            platform: "飞牛音乐".to_string(),
            title,
            artist,
            album,
            cover,
            duration_ms: dur_ms,
            quality_label: "飞牛无损".to_string(),
            entitlement: "full".to_string(),
            stream_url: Some(stream_url),
            stream_headers: hdrs.clone(),
            raw: Some(it),
            ..Default::default()
        });
    }
    Ok(out)
}

async fn fnos_resolve_stream(cfg: &NasMusicConfig, track_id: &str) -> Result<MusicResolveResult, String> {
    let base = cfg.server_url.trim().trim_end_matches('/');
    let client = nas_http_client()?;
    let token = fnos_login(&client, base, cfg).await?;
    let url = format!(
        "{}/music/api/v1/track/stream?guid={}",
        base,
        nas_url_encode(track_id)
    );
    let mut headers = HashMap::new();
    headers.insert("Cookie".to_string(), format!("music-token={}", token));
    headers.insert("X-Music-API".to_string(), "v1".to_string());
    Ok(MusicResolveResult {
        url,
        proxied_url: None,
        headers,
        quality: "飞牛无损".to_string(),
        entitlement: "full".to_string(),
        actual_source: "飞牛音乐 fnOS".to_string(),
        cover: None,
        album: None,
    })
}

/// Evaluates an LX Music (`globalThis.lx`) custom JS audio source script for a given track (`kw`/`kg`/`tx`/`wy`/`mg`).
pub async fn invoke_lx_source(
    script: String,
    source: String,
    song_info: Value,
    quality: String,
) -> Result<String, String> {
    let rt_handle = tokio::runtime::Handle::current();
    tokio::task::spawn_blocking(move || {
        let client = crate::net_proxy::apply_proxy_policy(
            reqwest::Client::builder().timeout(std::time::Duration::from_secs(15)),
        )
        .build()
        .map_err(|e| e.to_string())?;
        let runtime = Runtime::new().map_err(|e| e.to_string())?;
        runtime.set_memory_limit(48 * 1024 * 1024);
        let ctx = Context::full(&runtime).map_err(|e| e.to_string())?;

        ctx.with(|ctx| -> Result<(), String> {
            let client_c = client.clone();
            let rt_c = rt_handle.clone();
            let req_fn = Function::new(ctx.clone(), move |url: String, opts_json: String| -> String {
                let opts: Value = serde_json::from_str(&opts_json).unwrap_or(json!({}));
                let Ok(parsed) = Url::parse(&url) else {
                    return json!({ "error": "invalid url" }).to_string();
                };
                if is_blocked_private_host(parsed.host_str().unwrap_or("")) {
                    return json!({ "error": "blocked private host" }).to_string();
                }
                let method = opts
                    .get("method")
                    .and_then(|v| v.as_str())
                    .unwrap_or("GET")
                    .to_ascii_uppercase();
                let m = reqwest::Method::from_bytes(method.as_bytes()).unwrap_or(reqwest::Method::GET);
                let mut b = client_c.request(m, parsed);
                if let Some(hdrs) = opts.get("headers").and_then(|v| v.as_object()) {
                    for (k, v) in hdrs {
                        b = b.header(k.as_str(), v.as_str().unwrap_or(&v.to_string()));
                    }
                }
                if let Some(body) = opts.get("body") {
                    if let Some(s) = body.as_str() {
                        b = b.body(s.to_string());
                    } else if !body.is_null() {
                        b = b.json(body);
                    }
                }
                rt_c.block_on(async move {
                    match b.send().await {
                        Ok(resp) => {
                            let status = resp.status().as_u16();
                            let bytes = resp.bytes().await.unwrap_or_default();
                            let text = String::from_utf8_lossy(&bytes).into_owned();
                            let body_v: Value = serde_json::from_str(&text).unwrap_or(json!(text));
                            json!({ "statusCode": status, "body": body_v, "raw": text }).to_string()
                        }
                        Err(e) => json!({ "error": e.to_string() }).to_string(),
                    }
                })
            })
            .map_err(|e| e.to_string())?;

            ctx.globals().set("__lx_req", req_fn).map_err(|e| e.to_string())?;
            let shim = r#"
                const __handlers = {};
                globalThis.lx = {
                  EVENT_NAMES: { request: 'request', inited: 'inited', updateAlert: 'updateAlert' },
                  on(ev, fn) { __handlers[ev] = fn; },
                  send() {},
                  request(url, opts, cb) {
                    const res = JSON.parse(__lx_req(String(url), JSON.stringify(opts || {})));
                    if (res.error) cb(new Error(res.error), null, null);
                    else cb(null, { statusCode: res.statusCode, body: res.body }, res.body);
                  },
                  utils: {
                    buffer: {
                      from: (s) => ({ toString: () => String(s || '') })
                    }
                  },
                  currentScriptInfo: { name: 'LX', description: '', version: '1.0.0', author: '' }
                };
                globalThis.__lx_handlers = __handlers;
            "#;
            let full = format!("{}\n{}", shim, script);
            let _: rquickjs::Value = ctx.eval(full.as_str()).map_err(|e| e.to_string())?;
            let driver = format!(
                r#"
                globalThis.__lx_url = null;
                globalThis.__lx_err = null;
                (async function() {{
                  try {{
                    const fn = globalThis.__lx_handlers['request'];
                    if (typeof fn !== 'function') throw new Error('LX 脚本未注册 request 处理器');
                    const r = await fn({{
                      source: {src},
                      action: 'musicUrl',
                      info: {{ type: {q}, musicInfo: {info} }}
                    }});
                    globalThis.__lx_url = typeof r === 'string' ? r : (r && r.url ? String(r.url) : '');
                  }} catch (e) {{
                    globalThis.__lx_err = String(e && e.message ? e.message : e);
                  }}
                }})();
                "#,
                src = serde_json::to_string(&source).unwrap(),
                q = serde_json::to_string(&quality).unwrap(),
                info = serde_json::to_string(&song_info).unwrap()
            );
            let _: rquickjs::Value = ctx.eval(driver.as_str()).map_err(|e| e.to_string())?;
            Ok(())
        })?;

        while runtime.is_job_pending() {
            let _ = runtime.execute_pending_job();
        }

        ctx.with(|ctx| -> Result<String, String> {
            let err_val: rquickjs::Value = ctx
                .globals()
                .get("__lx_err")
                .unwrap_or(rquickjs::Value::new_null(ctx.clone()));
            if let Some(es) = err_val.as_string().and_then(|s| s.to_string().ok()) {
                return Err(es);
            }
            let url_val: rquickjs::Value = ctx
                .globals()
                .get("__lx_url")
                .unwrap_or(rquickjs::Value::new_null(ctx.clone()));
            let u = url_val
                .as_string()
                .and_then(|s| s.to_string().ok())
                .unwrap_or_default();
            if u.starts_with("http://") || u.starts_with("https://") {
                Ok(u)
            } else {
                Err("LX 未返回有效链接".to_string())
            }
        })
    })
    .await
    .map_err(|e| e.to_string())?
}
