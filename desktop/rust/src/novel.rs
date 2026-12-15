//! idj1 `type: "novel"` plugin runtime (SPEC_ZH §6.6).
//!
//! Every function here is a thin, sanitising translation of the plugin's standard JSON payload into the
//! models the Flutter desktop UI renders. Plugin authors only ever see the idj1 contract; the site
//! protocol lives inside the `.idjplugin` and upgrades without an app release.

use crate::models::*;
use crate::plugin_runtime::{invoke_idj1, load_plugin_cookies};
use crate::security::DomainPolicy;
use crate::state::CoreEngine;
use base64::{engine::general_purpose::URL_SAFE_NO_PAD as B64_URL, Engine as _};
use serde_json::{json, Value};
use std::collections::{HashMap, HashSet};

/// Headers a plugin may attach to covers / chapter images / audio streams (mirrors PluginOut.allowedHeaders).
const ALLOWED_MEDIA_HEADERS: [&str; 5] = ["referer", "user-agent", "origin", "accept", "accept-language"];

fn s(v: Option<&Value>) -> String {
    match v {
        Some(Value::String(x)) => x.trim().to_string(),
        Some(Value::Number(n)) => n.to_string(),
        _ => String::new(),
    }
}

fn s_max(v: Option<&Value>, max: usize) -> String {
    s(v).chars().take(max).collect()
}

fn opt_s(v: Option<&Value>) -> Option<String> {
    let t = s(v);
    if t.is_empty() {
        None
    } else {
        Some(t)
    }
}

fn url_of(v: Option<&Value>) -> String {
    let u = s_max(v, 2000);
    if u.starts_with("https://") || u.starts_with("http://") {
        u
    } else {
        String::new()
    }
}

fn i64_of(v: Option<&Value>) -> i64 {
    match v {
        Some(Value::Number(n)) => n.as_i64().unwrap_or(0),
        Some(Value::String(x)) => x.trim().parse::<i64>().unwrap_or(0),
        _ => 0,
    }
}

fn opt_f64(v: Option<&Value>) -> Option<f64> {
    match v {
        Some(Value::Number(n)) => n.as_f64(),
        Some(Value::String(x)) => x.trim().parse::<f64>().ok(),
        _ => None,
    }
}

fn transform_of(v: Option<&Value>) -> Option<Value> {
    let o = v.and_then(|x| x.as_object())?;
    let kind = o.get("type").and_then(|x| x.as_str()).unwrap_or("");
    if matches!(kind, "stripes" | "aes" | "xor") {
        Some(Value::Object(o.clone()))
    } else {
        None
    }
}

fn allowed_media_policy(plugin: &InstalledPlugin) -> DomainPolicy {
    let mut domains = plugin.manifest.permissions.http.clone();
    if let Some(m) = &plugin.manifest.permissions.media {
        domains.extend(m.iter().cloned());
    }
    domains.extend(plugin.extra_domains.iter().cloned());
    DomainPolicy::new(&domains)
}

fn strings(v: Option<&Value>, max: usize) -> Vec<String> {
    let mut out = Vec::new();
    if let Some(arr) = v.and_then(|x| x.as_array()) {
        for item in arr.iter().take(max) {
            let t = s_max(Some(item), 60);
            if !t.is_empty() && !out.contains(&t) {
                out.push(t);
            }
        }
    }
    out
}

fn media_headers(v: Option<&Value>) -> HashMap<String, String> {
    let mut out = HashMap::new();
    if let Some(obj) = v.and_then(|x| x.as_object()) {
        for (k, val) in obj {
            let key = k.to_ascii_lowercase();
            if !ALLOWED_MEDIA_HEADERS.contains(&key.as_str()) {
                continue;
            }
            let text = s_max(Some(val), 500);
            if text.is_empty() || text.chars().any(|c| (c as u32) < 32 || c as u32 == 127) {
                continue;
            }
            out.insert(k.clone(), text);
        }
    }
    out
}

/// Normalises a `chapters` array: drops empty ids, de-duplicates, keeps the plugin's old → new order.
/// A row without `index` is numbered from the previous row (SPEC_ZH §6.6: "index 缺省时宿主按返回顺序编号").
fn novel_chapter_rows(v: Option<&Value>) -> Vec<NovelChapterItem> {
    let mut out: Vec<NovelChapterItem> = Vec::new();
    let mut seen = HashSet::new();
    if let Some(arr) = v.and_then(|x| x.as_array()) {
        for raw in arr.iter().take(5000) {
            let id = s(raw.get("id"));
            if id.is_empty() || !seen.insert(id.clone()) {
                continue;
            }
            let title = s_max(raw.get("title"), 160);
            let fallback = out.last().map(|c| c.index + 1).unwrap_or(0);
            let index = raw
                .get("index")
                .and_then(|x| x.as_i64())
                .map(|n| n as i32)
                .unwrap_or(fallback);
            out.push(NovelChapterItem {
                id,
                title: if title.is_empty() {
                    format!("第{}章", index + 1)
                } else {
                    title
                },
                index,
                volume: opt_s(raw.get("volume")),
                is_vip: raw.get("isVip").and_then(|x| x.as_bool()).unwrap_or(false),
                word_count: raw.get("wordCount").and_then(|x| x.as_i64()),
                updated_at_ms: raw.get("updatedAtMs").and_then(|x| x.as_i64()),
            });
        }
    }
    out
}

/// Normalises `paragraphs` (objects or bare strings); empty rows are dropped while preserving explicit indices.
fn novel_paragraph_rows(v: Option<&Value>) -> Vec<NovelParagraph> {
    let mut out = Vec::new();
    let mut next_idx: i32 = 0;
    if let Some(arr) = v.and_then(|x| x.as_array()) {
        for raw in arr.iter().take(5000) {
            let text = match raw {
                Value::String(t) => t.trim().to_string(),
                _ => s_max(raw.get("text"), 20_000),
            };
            if text.is_empty() {
                continue;
            }
            let index = raw
                .get("index")
                .and_then(|x| x.as_i64())
                .map(|n| n as i32)
                .unwrap_or(next_idx);
            next_idx = next_idx.max(index.saturating_add(1));
            out.push(NovelParagraph {
                index,
                text,
                comment_count: raw.get("commentCount").and_then(|x| x.as_i64()).unwrap_or(0) as i32,
            });
        }
    }
    out
}

fn status_label(raw: &str) -> String {
    match raw {
        "completed" => "已完结".to_string(),
        "ongoing" => "连载中".to_string(),
        _ => String::new(),
    }
}

impl CoreEngine {
    /// Runs one idj1 export through the sandbox. Dispatch already runs inside the engine runtime, so this
    /// must await instead of nesting a second `block_on` (which would panic on a runtime worker thread).
    async fn novel_call(&self, pid: &str, method: &str, arg: Value) -> Result<Value, (String, String)> {
        let (plugin, script, dir) = self.load_plugin_bundle(pid)?;
        invoke_idj1(plugin, script, dir, method.to_string(), arg, self.log_sink()).await
    }

    fn novel_item(&self, pid: &str, plugin: &InstalledPlugin, v: &Value) -> Option<NovelItem> {
        let id = s(v.get("id"));
        let title = s_max(v.get("title"), 200);
        if id.is_empty() || title.is_empty() {
            return None;
        }
        let raw_cover = url_of(v.get("cover"));
        let cover = if !raw_cover.is_empty()
            && allowed_media_policy(plugin).allows_url(&raw_cover)
            && crate::security::is_safe_playback_url(&raw_cover, true)
        {
            self.proxy_image_if_needed(
                plugin,
                &raw_cover,
                v.get("coverHeaders"),
                transform_of(v.get("coverTransform")).as_ref(),
            )
        } else {
            String::new()
        };
        Some(NovelItem {
            id,
            plugin_id: pid.to_string(),
            title,
            author: s_max(v.get("author"), 80),
            cover,
            desc: s_max(v.get("desc").or_else(|| v.get("intro")), 4000),
            remarks: s_max(v.get("remarks"), 40),
            tags: strings(v.get("tags"), 20),
            status: status_label(&s(v.get("status"))),
            chapter_count: v.get("chapterCount").and_then(|x| x.as_i64()).map(|n| n as i32),
            score: {
                let sc = s_max(v.get("score"), 16);
                if sc.is_empty() {
                    None
                } else {
                    Some(sc)
                }
            },
            latest_chapter: opt_s(v.get("latestChapter")),
        })
    }

    fn novel_items(&self, pid: &str, plugin: &InstalledPlugin, v: Option<&Value>) -> Vec<NovelItem> {
        let mut out = Vec::new();
        let mut seen = HashSet::new();
        if let Some(arr) = v.and_then(|x| x.as_array()) {
            for raw in arr.iter().take(500) {
                if let Some(item) = self.novel_item(pid, plugin, raw) {
                    if seen.insert(item.id.clone()) {
                        out.push(item);
                    }
                }
            }
        }
        out
    }

    /// Sanitises chapter images against the plugin's media allowlist + SSRF policy.
    /// Returns durable, cookie-free rows safe for disk caching (proxied URLs & cookies are hydrated per session).
    fn novel_images(
        &self,
        plugin: &InstalledPlugin,
        common: &HashMap<String, String>,
        v: Option<&Value>,
    ) -> Vec<ComicImageItem> {
        let mut out = Vec::new();
        let policy = allowed_media_policy(plugin);
        if let Some(arr) = v.and_then(|x| x.as_array()) {
            for raw in arr.iter().take(200) {
                let (url, item_headers, transform) = match raw {
                    Value::String(_) => (url_of(Some(raw)), HashMap::new(), None),
                    _ => (
                        url_of(raw.get("url")),
                        media_headers(raw.get("headers")),
                        transform_of(raw.get("transform")),
                    ),
                };
                if url.is_empty()
                    || !policy.allows_url(&url)
                    || !crate::security::is_safe_playback_url(&url, true)
                {
                    continue;
                }
                let mut headers = common.clone();
                for (k, val) in item_headers {
                    headers.insert(k, val);
                }
                // Never persist session Cookie headers to disk cache.
                headers.retain(|k, _| !k.eq_ignore_ascii_case("cookie"));
                out.push(ComicImageItem {
                    url,
                    proxied_url: None,
                    headers,
                    transform,
                });
            }
        }
        out
    }

    /// Re-attaches live session cookies and fresh local proxy tickets to cached/fresh chapter images in memory.
    fn hydrate_novel_images(
        &self,
        plugin: &InstalledPlugin,
        dir: &std::path::Path,
        images: &mut Vec<ComicImageItem>,
    ) {
        let policy = allowed_media_policy(plugin);
        let cookies = load_plugin_cookies(dir);
        let share = plugin.manifest.permissions.cookie_share.as_deref().unwrap_or(&[]);
        images.retain_mut(|img| {
            if img.url.is_empty()
                || !policy.allows_url(&img.url)
                || !crate::security::is_safe_playback_url(&img.url, true)
            {
                return false;
            }
            let mut req_headers = img.headers.clone();
            req_headers.retain(|k, _| !k.eq_ignore_ascii_case("cookie"));
            if let Some(ck) = img
                .url
                .parse::<url::Url>()
                .ok()
                .and_then(|parsed| crate::plugin_runtime::cookie_header_for_url(&cookies, &parsed, share))
            {
                req_headers.entry("Cookie".to_string()).or_insert(ck);
            }
            img.proxied_url = Some(self.proxy.register_image(crate::proxy::ProxyTicket {
                url: img.url.clone(),
                headers: req_headers,
                format: "image".into(),
                image_transform: img.transform.clone(),
                ..Default::default()
            }));
            true
        });
    }

    // ==================== discovery / search / detail ====================

    pub(crate) async fn run_novel_home(&self, pid: &str) -> Result<Value, (String, String)> {
        let plugin = {
            let s = self.store.read();
            s.state
                .plugins
                .iter()
                .find(|x| x.id == pid)
                .cloned()
                .ok_or(("E_NOT_FOUND".into(), format!("插件 {} 不存在", pid)))?
        };
        let raw = self.novel_call(pid, "home", json!({})).await?;
        let mut categories: Vec<CategoryDef> = Vec::new();
        if let Some(arr) = raw.get("categories").and_then(|v| v.as_array()) {
            for c in arr.iter().take(60) {
                let id = s(c.get("id"));
                let name = s_max(c.get("name"), 40);
                if id.is_empty() || name.is_empty() {
                    continue;
                }
                if categories.iter().any(|x| x.id == id) {
                    continue;
                }
                categories.push(CategoryDef {
                    id,
                    name,
                    is_rank: c.get("isRank").and_then(|v| v.as_bool()).unwrap_or(false),
                    group: opt_s(c.get("group")).map(|g| g.chars().take(30).collect()),
                    is_home: c.get("isHome").and_then(|v| v.as_bool()).unwrap_or(false),
                });
            }
        }
        if !categories.is_empty() {
            let mut s = self.store.write();
            if let Some(pl) = s.state.plugins.iter_mut().find(|x| x.id == pid) {
                pl.cached_categories = categories.clone();
                let _ = s.save();
            }
        }
        let items = self.novel_items(pid, &plugin, raw.get("items"));
        Ok(json!({ "categories": categories, "items": items }))
    }

    pub(crate) async fn run_novel_category(
        &self,
        pid: &str,
        category_id: &str,
        page: i32,
        offset: Option<Value>,
        session_id: Option<String>,
    ) -> Result<Value, (String, String)> {
        let plugin = {
            let s = self.store.read();
            s.state
                .plugins
                .iter()
                .find(|x| x.id == pid)
                .cloned()
                .ok_or(("E_NOT_FOUND".into(), format!("插件 {} 不存在", pid)))?
        };
        let mut arg = json!({ "id": category_id, "page": page.max(1) });
        if let Some(o) = offset {
            match o {
                Value::String(ref st) if !st.trim().is_empty() => {
                    arg["offset"] = json!(st.trim());
                }
                Value::Number(n) => {
                    arg["offset"] = Value::Number(n);
                }
                _ => {}
            }
        }
        if let Some(sid) = session_id.filter(|x| !x.is_empty()) {
            arg["sessionId"] = json!(sid);
        }
        let raw = self.novel_call(pid, "category", arg).await?;
        let items = self.novel_items(pid, &plugin, raw.get("items"));
        let has_more = raw.get("hasMore").and_then(|v| v.as_bool()).unwrap_or(false) && !items.is_empty();
        let next_offset = match raw.get("nextOffset") {
            Some(Value::Number(n)) => Value::Number(n.clone()),
            Some(Value::String(st)) if !st.trim().is_empty() => Value::String(st.trim().to_string()),
            _ => Value::Null,
        };
        Ok(json!({
            "items": items,
            "page": raw.get("page").and_then(|v| v.as_i64()).unwrap_or(page as i64),
            "hasMore": has_more,
            "nextOffset": next_offset,
            "sessionId": raw.get("sessionId").cloned(),
        }))
    }

    pub(crate) async fn run_novel_search(
        &self,
        pid: &str,
        keyword: &str,
        page: i32,
    ) -> Result<Value, (String, String)> {
        if keyword.trim().is_empty() {
            return Err(("E_PARSE".into(), "搜索词为空".into()));
        }
        let plugin = {
            let s = self.store.read();
            s.state
                .plugins
                .iter()
                .find(|x| x.id == pid)
                .cloned()
                .ok_or(("E_NOT_FOUND".into(), format!("插件 {} 不存在", pid)))?
        };
        let raw = self
            .novel_call(
                pid,
                "search",
                json!({ "keyword": keyword.trim(), "page": page.max(1) }),
            )
            .await?;
        let items = self.novel_items(pid, &plugin, raw.get("items"));
        let has_more = raw.get("hasMore").and_then(|v| v.as_bool()).unwrap_or(false) && !items.is_empty();
        Ok(json!({ "items": items, "page": page.max(1), "hasMore": has_more }))
    }

    pub(crate) async fn run_novel_detail(&self, pid: &str, id: &str) -> Result<Value, (String, String)> {
        let plugin = self.load_plugin_bundle(pid)?.0;
        let raw = self.novel_call(pid, "detail", json!({ "id": id })).await?;
        let mut detail = NovelDetail {
            id: if s(raw.get("id")).is_empty() {
                id.to_string()
            } else {
                s(raw.get("id"))
            },
            plugin_id: pid.to_string(),
            title: s_max(raw.get("title"), 200),
            author: s_max(raw.get("author"), 80),
            cover: {
                let raw_cover = url_of(raw.get("cover"));
                if !raw_cover.is_empty()
                    && allowed_media_policy(&plugin).allows_url(&raw_cover)
                    && crate::security::is_safe_playback_url(&raw_cover, true)
                {
                    self.proxy_image_if_needed(
                        &plugin,
                        &raw_cover,
                        raw.get("coverHeaders"),
                        transform_of(raw.get("coverTransform")).as_ref(),
                    )
                } else {
                    String::new()
                }
            },
            desc: s_max(raw.get("desc").or_else(|| raw.get("intro")), 8000),
            status: status_label(&s(raw.get("status"))),
            word_count: s_max(raw.get("wordCount"), 40),
            score: {
                let sc = s_max(raw.get("score"), 16);
                if sc.is_empty() {
                    None
                } else {
                    Some(sc)
                }
            },
            tags: strings(raw.get("tags"), 20),
            chapter_count: raw.get("chapterCount").and_then(|v| v.as_i64()).map(|n| n as i32),
            latest_chapter: opt_s(raw.get("latestChapter")),
            supports_audio: raw
                .get("supportsAudio")
                .and_then(|v| v.as_bool())
                .unwrap_or(false),
            chapters: novel_chapter_rows(raw.get("chapters")),
        };
        if detail.title.is_empty() {
            return Err(("E_PARSE".into(), "插件没有返回书名".into()));
        }
        if detail.chapter_count.is_none() && !detail.chapters.is_empty() {
            detail.chapter_count = Some(detail.chapters.len() as i32);
        }
        Ok(json!(detail))
    }

    pub(crate) async fn run_novel_chapters(
        &self,
        pid: &str,
        id: &str,
        page: Option<i32>,
        cursor: Option<String>,
    ) -> Result<Value, (String, String)> {
        let mut arg = json!({ "id": id });
        if let Some(p) = page {
            arg["page"] = json!(p.max(1));
        }
        if let Some(c) = cursor.filter(|x| !x.is_empty()) {
            arg["cursor"] = json!(c);
        }
        let raw = self.novel_call(pid, "chapters", arg).await?;
        let chapters = novel_chapter_rows(raw.get("chapters"));
        let has_more = raw.get("hasMore").and_then(|v| v.as_bool()).unwrap_or(false) && !chapters.is_empty();
        Ok(json!(NovelChapterPage {
            chapters,
            has_more,
            next_cursor: opt_s(raw.get("nextCursor")),
        }))
    }

    /// Chapter bodies are cached per `plugin|book|chapter` so re-opening a chapter costs no network.
    /// Only successful plugin payloads are cached; a cache miss simply refetches.
    fn novel_cache_dir(&self) -> std::path::PathBuf {
        let root = self.store.read().data_dir.join("novels");
        let _ = std::fs::create_dir_all(&root);
        root
    }

    fn novel_cache_file(&self, pid: &str, book_id: &str, chapter_id: &str) -> std::path::PathBuf {
        use sha2::{Digest, Sha256};
        let mut h = Sha256::new();
        h.update(pid.as_bytes());
        h.update(b"\n");
        h.update(book_id.as_bytes());
        h.update(b"\n");
        h.update(chapter_id.as_bytes());
        let digest = B64_URL.encode(h.finalize());
        self.novel_cache_dir().join(format!("{}.json", digest))
    }

    fn novel_cache_read(&self, key: &std::path::Path) -> Option<NovelContent> {
        let data = std::fs::read(key).ok()?;
        if data.is_empty() {
            return None;
        }
        serde_json::from_slice::<NovelContent>(&data)
            .ok()
            .filter(|c| !c.paragraphs.is_empty() || !c.text.is_empty() || !c.images.is_empty())
    }

    pub(crate) async fn run_novel_content(
        &self,
        pid: &str,
        book_id: &str,
        chapter_id: &str,
    ) -> Result<Value, (String, String)> {
        let (plugin, _script, dir) = self.load_plugin_bundle(pid)?;
        let cache_file = self.novel_cache_file(pid, book_id, chapter_id);
        if let Some(mut cached) = self.novel_cache_read(&cache_file) {
            self.hydrate_novel_images(&plugin, &dir, &mut cached.images);
            return Ok(json!(cached));
        }
        let raw = self
            .novel_call(
                pid,
                "content",
                json!({ "bookId": book_id, "chapterId": chapter_id }),
            )
            .await?;
        let common = media_headers(raw.get("headers"));
        let paragraphs = novel_paragraph_rows(raw.get("paragraphs"));
        let text = match raw.get("text") {
            Some(Value::String(t)) => t.trim().to_string(),
            _ => String::new(),
        };
        let images = self.novel_images(&plugin, &common, raw.get("images"));
        if paragraphs.is_empty() && text.is_empty() && images.is_empty() {
            return Err((
                "E_PARSE".into(),
                "插件没有返回正文（paragraphs/text/images 都为空）".into(),
            ));
        }
        let mut content = NovelContent {
            title: s_max(raw.get("title"), 200),
            paragraphs,
            text,
            images,
            author_note: s_max(raw.get("authorNote"), 2000),
        };
        if let Ok(bytes) = serde_json::to_vec(&content) {
            let _ = std::fs::write(&cache_file, bytes);
            // Owner marker keeps per-plugin cache cleanup possible despite hashed file names.
            let _ = std::fs::write(cache_file.with_extension("plugin"), pid.as_bytes());
        }
        self.hydrate_novel_images(&plugin, &dir, &mut content.images);
        Ok(json!(content))
    }

    pub(crate) async fn run_novel_reviews(
        &self,
        pid: &str,
        book_id: &str,
        page: i32,
        cursor: Option<String>,
    ) -> Result<Value, (String, String)> {
        let plugin = self.load_plugin_bundle(pid)?.0;
        let mut arg = json!({ "bookId": book_id, "page": page.max(1) });
        if let Some(c) = cursor.clone().filter(|x| !x.is_empty()) {
            arg["cursor"] = json!(c);
        }
        let raw = self.novel_call(pid, "reviews", arg).await?;
        Ok(json!(self.novel_review_page(pid, &plugin, &raw)))
    }

    pub(crate) async fn run_novel_paragraph_comments(
        &self,
        pid: &str,
        book_id: &str,
        chapter_id: &str,
        para_index: i32,
        cursor: Option<String>,
    ) -> Result<Value, (String, String)> {
        let plugin = self.load_plugin_bundle(pid)?.0;
        let mut arg = json!({
            "bookId": book_id,
            "chapterId": chapter_id,
            "paraIndex": para_index,
        });
        if let Some(c) = cursor.clone().filter(|x| !x.is_empty()) {
            arg["cursor"] = json!(c);
        }
        let raw = self.novel_call(pid, "paragraphComments", arg).await?;
        Ok(json!(self.novel_review_page(pid, &plugin, &raw)))
    }

    fn novel_review_page(&self, pid: &str, plugin: &InstalledPlugin, raw: &Value) -> NovelReviewPage {
        let mut items = Vec::new();
        if let Some(arr) = raw.get("items").and_then(|v| v.as_array()) {
            for r in arr.iter().take(200) {
                let content = s_max(r.get("content"), 4000);
                if content.is_empty() {
                    continue;
                }
                let avatar = {
                    let a = url_of(r.get("avatar"));
                    if a.is_empty() {
                        String::new()
                    } else {
                        self.proxy_image_if_needed(plugin, &a, r.get("avatarHeaders"), None)
                    }
                };
                items.push(NovelReview {
                    id: {
                        let id = s(r.get("id"));
                        if id.is_empty() {
                            format!("{}:{}", pid, items.len())
                        } else {
                            id
                        }
                    },
                    author: s_max(r.get("author"), 80),
                    avatar,
                    rating: opt_f64(r.get("rating")),
                    content,
                    likes: i64_of(r.get("likes")),
                    created_at_ms: i64_of(r.get("createdAtMs")),
                });
            }
        }
        let has_more = raw.get("hasMore").and_then(|v| v.as_bool()).unwrap_or(false) && !items.is_empty();
        NovelReviewPage {
            items,
            has_more,
            next_cursor: opt_s(raw.get("nextCursor")),
        }
    }

    pub(crate) async fn run_novel_audio(
        &self,
        pid: &str,
        book_id: &str,
        chapter_id: &str,
        tone_id: Option<String>,
    ) -> Result<Value, (String, String)> {
        let plugin = self.load_plugin_bundle(pid)?.0;
        let mut arg = json!({ "bookId": book_id, "chapterId": chapter_id });
        if let Some(t) = tone_id.filter(|x| !x.is_empty()) {
            arg["toneId"] = json!(t);
        }
        let raw = self.novel_call(pid, "audioPlay", arg).await?;
        let url = url_of(raw.get("url"));
        if url.is_empty() {
            return Err(("E_PARSE".into(), "插件没有返回音频地址".into()));
        }
        let media_policy = allowed_media_policy(&plugin);
        if !crate::security::is_safe_playback_url(&url, true) || !media_policy.allows_url(&url) {
            return Err((
                "E_PERMISSION".into(),
                if crate::security::is_safe_playback_url(&url, true) {
                    crate::security::format_unauth_domain_error(
                        &media_policy,
                        pid,
                        &url,
                        "音频地址不在插件白名单或不是安全的公网地址".into(),
                    )
                } else {
                    "音频地址不在插件白名单或不是安全的公网地址".into()
                },
            ));
        }
        let headers = media_headers(raw.get("headers"));
        let mut tones = Vec::new();
        if let Some(arr) = raw.get("tones").and_then(|v| v.as_array()) {
            for t in arr.iter().take(50) {
                let id = s(t.get("id"));
                let name = s_max(t.get("name"), 40);
                if !id.is_empty() && !name.is_empty() {
                    tones.push(NovelAudioTone { id, name });
                }
            }
        }
        let format_str = s_max(raw.get("format"), 20);
        let proxied_url = if !headers.is_empty() || crate::net_proxy::should_proxy_external_streams() {
            Some(self.proxy.register_stream(crate::proxy::ProxyTicket {
                url: url.clone(),
                headers: headers.clone(),
                format: if format_str.is_empty() {
                    "audio".into()
                } else {
                    format_str.clone()
                },
                ..Default::default()
            }))
        } else {
            None
        };
        Ok(json!(NovelAudio {
            url,
            proxied_url,
            headers,
            format: format_str,
            duration_ms: i64_of(raw.get("durationMs")),
            tones,
        }))
    }

    // ==================== account: cloud shelf + progress (login plugins only) ====================

    pub(crate) async fn run_novel_bookshelf(
        &self,
        pid: &str,
        page: i32,
        group: Option<String>,
    ) -> Result<Value, (String, String)> {
        let plugin = self.load_plugin_bundle(pid)?.0;
        let mut arg = json!({ "page": page.max(1) });
        if let Some(g) = group.clone().filter(|x| !x.is_empty()) {
            arg["group"] = json!(g);
        }
        let raw = self.novel_call(pid, "accountBookshelf", arg).await?;
        let mut groups = Vec::new();
        if let Some(arr) = raw.get("groups").and_then(|v| v.as_array()) {
            for g in arr.iter().take(50) {
                let id = s(g.get("id"));
                let name = s_max(g.get("name"), 40);
                if !id.is_empty() && !name.is_empty() {
                    groups.push(NovelBookshelfGroup {
                        id,
                        name,
                        count: g.get("count").and_then(|v| v.as_i64()).map(|n| n as i32),
                    });
                }
            }
        }
        let mut items = Vec::new();
        if let Some(arr) = raw.get("items").and_then(|v| v.as_array()) {
            for it in arr.iter().take(500) {
                let id = s(it.get("id"));
                let title = s_max(it.get("title"), 200);
                if id.is_empty() || title.is_empty() {
                    continue;
                }
                items.push(NovelBookshelfItem {
                    id,
                    title,
                    author: s_max(it.get("author"), 80),
                    cover: {
                        let raw_cover = url_of(it.get("cover"));
                        if !raw_cover.is_empty()
                            && allowed_media_policy(&plugin).allows_url(&raw_cover)
                            && crate::security::is_safe_playback_url(&raw_cover, true)
                        {
                            self.proxy_image_if_needed(
                                &plugin,
                                &raw_cover,
                                it.get("coverHeaders"),
                                transform_of(it.get("coverTransform")).as_ref(),
                            )
                        } else {
                            String::new()
                        }
                    },
                    group_id: opt_s(it.get("groupId")),
                    group_name: opt_s(it.get("groupName")),
                    pinned: it.get("pinned").and_then(|v| v.as_bool()).unwrap_or(false),
                    sort_order: it.get("sortOrder").and_then(|v| v.as_i64()).map(|n| n as i32),
                    latest_chapter: opt_s(it.get("latestChapter")),
                    chapter_id: opt_s(it.get("chapterId")),
                    chapter_index: it.get("chapterIndex").and_then(|v| v.as_i64()).map(|n| n as i32),
                    progress_ratio: opt_f64(it.get("progressRatio")),
                    added_at_ms: i64_of(it.get("addedAtMs")),
                    updated_at_ms: i64_of(it.get("updatedAtMs")),
                    read_at_ms: i64_of(it.get("readAtMs")),
                });
            }
        }
        let has_more = raw.get("hasMore").and_then(|v| v.as_bool()).unwrap_or(false) && !items.is_empty();
        Ok(json!(NovelBookshelf {
            groups,
            items,
            has_more
        }))
    }

    pub(crate) async fn run_novel_set_bookshelf(
        &self,
        pid: &str,
        book_id: &str,
        in_shelf: bool,
        group_id: Option<String>,
    ) -> Result<Value, (String, String)> {
        let mut arg = json!({ "bookId": book_id, "inShelf": in_shelf });
        if let Some(g) = group_id.filter(|x| !x.is_empty()) {
            arg["groupId"] = json!(g);
        }
        let raw = self.novel_call(pid, "accountSetBookshelf", arg).await?;
        let ok = raw.get("ok").and_then(|v| v.as_bool()).unwrap_or(false);
        if !ok {
            let msg = s_max(raw.get("message"), 200);
            return Err((
                "E_UNSUPPORTED".into(),
                if msg.is_empty() {
                    "云端书架未生效".to_string()
                } else {
                    msg
                },
            ));
        }
        Ok(json!({ "ok": true, "message": s_max(raw.get("message"), 200) }))
    }

    pub(crate) async fn run_novel_report_progress(
        &self,
        pid: &str,
        book_id: &str,
        chapter_id: &str,
        chapter_index: i32,
        progress_ratio: f64,
        read_at_ms: i64,
    ) -> Result<Value, (String, String)> {
        let raw = self
            .novel_call(
                pid,
                "accountReportNovelProgress",
                json!({
                    "bookId": book_id,
                    "chapterId": chapter_id,
                    "chapterIndex": chapter_index,
                    "progressRatio": progress_ratio.clamp(0.0, 1.0),
                    "readAtMs": read_at_ms,
                }),
            )
            .await?;
        let ok = raw.get("ok").and_then(|v| v.as_bool()).unwrap_or(false);
        let message = s_max(raw.get("message"), 200);
        if !ok {
            return Err((
                "E_UNSUPPORTED".into(),
                if message.is_empty() {
                    "阅读进度未同步".to_string()
                } else {
                    message
                },
            ));
        }
        Ok(json!({ "ok": true, "message": message }))
    }
}

// ==================== PC-local shelf (device state, not the site's bookshelf) ====================

impl CoreEngine {
    /// Shelf rows, most recently read first (re-hydrating durable cover URLs through the live image proxy).
    pub(crate) fn novel_shelf_list(&self) -> Value {
        let (mut rows, plugins) = {
            let s = self.store.read();
            (s.state.novel_shelf.clone(), s.state.plugins.clone())
        };
        rows.sort_by_key(|r| std::cmp::Reverse(r.updated_at_ms));
        for row in &mut rows {
            if row.cover.starts_with("http://127.0.0.1:") {
                row.cover.clear();
                continue;
            }
            if !row.cover.is_empty() {
                if let Some(plugin) = plugins.iter().find(|p| p.id == row.plugin_id) {
                    if allowed_media_policy(plugin).allows_url(&row.cover)
                        && crate::security::is_safe_playback_url(&row.cover, true)
                    {
                        row.cover = self.proxy_image_if_needed(plugin, &row.cover, None, None);
                    }
                }
            }
        }
        json!(rows)
    }

    /// Upserts one row (identity = pluginId + bookId) and persists the state file.
    pub(crate) fn novel_shelf_upsert(&self, mut row: NovelShelfEntry) -> Result<Value, (String, String)> {
        if row.plugin_id.trim().is_empty() || row.book_id.trim().is_empty() || row.title.trim().is_empty() {
            return Err(("E_PARSE".into(), "书架条目缺少插件、书籍 id 或书名".into()));
        }
        if row.cover.starts_with("http://127.0.0.1:") {
            row.cover = self
                .proxy
                .original_url_for_proxied(&row.cover)
                .unwrap_or_default();
        }
        if row.updated_at_ms <= 0 {
            row.updated_at_ms = chrono::Utc::now().timestamp_millis();
        }
        row.progress_ratio = row.progress_ratio.clamp(0.0, 1.0);
        let mut s = self.store.write();
        match s
            .state
            .novel_shelf
            .iter_mut()
            .find(|x| x.plugin_id == row.plugin_id && x.book_id == row.book_id)
        {
            Some(existing) => {
                if row.chapter_count <= 0 {
                    row.chapter_count = existing.chapter_count;
                }
                if row.cover.is_empty() {
                    row.cover = existing.cover.clone();
                }
                *existing = row.clone();
            }
            None => s.state.novel_shelf.push(row.clone()),
        }
        // Keep the on-disk shelf bounded; the site bookshelf stays the source of truth for older rows.
        if s.state.novel_shelf.len() > 500 {
            s.state
                .novel_shelf
                .sort_by_key(|r| std::cmp::Reverse(r.updated_at_ms));
            s.state.novel_shelf.truncate(500);
        }
        s.save().map_err(|e| ("E_INTERNAL".into(), e))?;
        Ok(json!(row))
    }

    /// Drops cached chapter bodies (`pluginId` optional = every novel plugin).
    pub(crate) fn novel_clear_cache(&self, pid: Option<&str>) -> Result<Value, (String, String)> {
        let dir = self.novel_cache_dir();
        let mut removed = 0usize;
        if let Some(files) = std::fs::read_dir(&dir).ok() {
            for entry in files.flatten() {
                let path = entry.path();
                let ext = path.extension().and_then(|e| e.to_str());
                if ext == Some("plugin") {
                    if pid.is_none() {
                        let _ = std::fs::remove_file(&path);
                    }
                    continue;
                }
                if ext != Some("json") {
                    continue;
                }
                let marker = path.with_extension("plugin");
                if let Some(pid) = pid {
                    // Cache keys hash plugin+book+chapter, so per-plugin removal needs a marker file.
                    let owner = std::fs::read_to_string(&marker).unwrap_or_default();
                    if owner.trim() != pid {
                        continue;
                    }
                }
                let _ = std::fs::remove_file(&marker);
                if std::fs::remove_file(&path).is_ok() {
                    removed += 1;
                }
            }
        }
        Ok(json!({ "removed": removed }))
    }

    pub(crate) fn novel_shelf_remove(
        &self,
        plugin_id: &str,
        book_id: &str,
    ) -> Result<Value, (String, String)> {
        let mut s = self.store.write();
        let before = s.state.novel_shelf.len();
        s.state
            .novel_shelf
            .retain(|x| !(x.plugin_id == plugin_id && x.book_id == book_id));
        let removed = before != s.state.novel_shelf.len();
        if removed {
            s.save().map_err(|e| ("E_INTERNAL".into(), e))?;
        }
        Ok(json!({ "removed": removed }))
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn novel_item_sanitises_and_drops_bad_rows() {
        let rows = json!([
            { "id": "b1", "title": "红楼梦", "author": "曹雪芹", "tags": ["古典", "古典", ""], "status": "completed", "score": 9.6 },
            { "id": "", "title": "无 id" },
            { "title": "无 id 2" },
            { "id": "b2" }
        ]);
        // novel_items needs a CoreEngine for cover proxying; verify the pure helpers here.
        assert_eq!(strings(rows[0].get("tags"), 20), vec!["古典".to_string()]);
        assert_eq!(status_label("completed"), "已完结");
        assert_eq!(status_label("ongoing"), "连载中");
        assert_eq!(status_label(""), "");
        assert_eq!(url_of(Some(&json!("javascript:alert(1)"))), "");
        assert_eq!(
            url_of(Some(&json!("https://a.example/b.jpg"))),
            "https://a.example/b.jpg"
        );
        let headers = media_headers(Some(&json!({
            "Referer": "https://a.example/", "Authorization": "x", "User-Agent": "u\r\nX: y"
        })));
        assert_eq!(
            headers.get("Referer").map(|s| s.as_str()),
            Some("https://a.example/")
        );
        assert!(!headers.contains_key("Authorization"));
        assert!(!headers.contains_key("User-Agent"));
        assert_eq!(opt_f64(Some(&Value::Null)), None);
        assert_eq!(opt_f64(Some(&json!(9.2))), Some(9.2));
        // URL-safe base64 digest never contains path separators.
        let sample = B64_URL.encode([0xffu8; 32]);
        assert!(!sample.contains('/'));
        assert!(!sample.contains('+'));
    }

    #[test]
    fn chapter_rows_are_ordered_and_deduped() {
        let rows = json!([
            { "id": "c1", "title": "第一回", "index": 0 },
            { "id": "c2" },
            { "id": "c1", "title": "第一回重复", "index": 0 },
            { "id": "c3", "title": "第三回", "index": 2 }
        ]);
        let out = novel_chapter_rows(Some(&rows));
        let ids: Vec<&str> = out.iter().map(|c| c.id.as_str()).collect();
        assert_eq!(ids, vec!["c1", "c2", "c3"]);
        let indices: Vec<i32> = out.iter().map(|c| c.index).collect();
        assert_eq!(indices, vec![0, 1, 2]);
        assert_eq!(out[1].title, "第2章");
    }

    #[test]
    fn paragraph_rows_drop_blanks_and_keep_indices() {
        let rows = json!([
            { "index": 0, "text": "第一段", "commentCount": 3 },
            "第二段",
            { "index": 3, "text": "   " },
            { "text": "第四段" }
        ]);
        let out = novel_paragraph_rows(Some(&rows));
        assert_eq!(out.len(), 3);
        let indices: Vec<i32> = out.iter().map(|p| p.index).collect();
        assert_eq!(indices, vec![0, 1, 2]);
        assert_eq!(out[0].comment_count, 3);
        assert_eq!(out[1].text, "第二段");
    }
}
