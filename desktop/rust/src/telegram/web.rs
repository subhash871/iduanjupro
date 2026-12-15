use super::models::{
    TgButton, TgChannel, TgChannelPage, TgLinkPreview, TgMedia, TgMediaKind, TgPost, TgTextLink,
};
use crate::proxy::ProxyServer;
use regex::Regex;
use scraper::{ElementRef, Html, Node, Selector};
use std::sync::LazyLock;
use std::time::Duration;
use url::Url;

pub const DEFAULT_TG_BASE: &str = "https://t.me";
pub const TG_WEB_UA: &str = "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/17.5 Safari/605.1.15";

static BG_URL_RE: LazyLock<Regex> =
    LazyLock::new(|| Regex::new(r#"background-image:\s*url\(['"]?([^'")]+)['"]?\)"#).unwrap());
static DATA_BEFORE_RE: LazyLock<Regex> = LazyLock::new(|| Regex::new(r#"data-before="(\d+)""#).unwrap());
static LINK_BEFORE_RE: LazyLock<Regex> =
    LazyLock::new(|| Regex::new(r#"<link[^>]+rel="prev"[^>]+before=(\d+)"#).unwrap());

static SEL_MSG_WRAP: LazyLock<Selector> =
    LazyLock::new(|| Selector::parse("div.tgme_widget_message_wrap").unwrap());
static SEL_DATA_POST: LazyLock<Selector> = LazyLock::new(|| Selector::parse("[data-post]").unwrap());
static SEL_AUTHOR: LazyLock<Selector> =
    LazyLock::new(|| Selector::parse(".tgme_widget_message_from_author").unwrap());
static SEL_FWD: LazyLock<Selector> =
    LazyLock::new(|| Selector::parse(".tgme_widget_message_forwarded_from_name").unwrap());
static SEL_TIME: LazyLock<Selector> = LazyLock::new(|| Selector::parse("time[datetime]").unwrap());
static SEL_VIEWS: LazyLock<Selector> =
    LazyLock::new(|| Selector::parse(".tgme_widget_message_views").unwrap());
static SEL_MSG_TEXT: LazyLock<Selector> = LazyLock::new(|| Selector::parse("div.js-message_text").unwrap());
static SEL_MEDIA_A: LazyLock<Selector> = LazyLock::new(|| {
    Selector::parse("a.tgme_widget_message_photo_wrap, a.tgme_widget_message_video_player").unwrap()
});
static SEL_VIDEO_SRC: LazyLock<Selector> = LazyLock::new(|| Selector::parse("video[src]").unwrap());
static SEL_VIDEO_LOOP: LazyLock<Selector> = LazyLock::new(|| Selector::parse("video[loop]").unwrap());
static SEL_VIDEO_DUR: LazyLock<Selector> =
    LazyLock::new(|| Selector::parse(".message_video_duration").unwrap());
static SEL_VIDEO_GIF: LazyLock<Selector> =
    LazyLock::new(|| Selector::parse(".tgme_widget_message_gif").unwrap());
static SEL_VIDEO_THUMB: LazyLock<Selector> =
    LazyLock::new(|| Selector::parse("i.tgme_widget_message_video_thumb").unwrap());
static SEL_INLINE_BTN: LazyLock<Selector> =
    LazyLock::new(|| Selector::parse("a.tgme_widget_message_inline_button[href]").unwrap());
static SEL_LINK_PREVIEW: LazyLock<Selector> =
    LazyLock::new(|| Selector::parse("a.tgme_widget_message_link_preview[href]").unwrap());
static SEL_LP_SITE: LazyLock<Selector> =
    LazyLock::new(|| Selector::parse(".link_preview_site_name").unwrap());
static SEL_LP_TITLE: LazyLock<Selector> = LazyLock::new(|| Selector::parse(".link_preview_title").unwrap());
static SEL_LP_DESC: LazyLock<Selector> =
    LazyLock::new(|| Selector::parse(".link_preview_description").unwrap());
static SEL_LP_IMG: LazyLock<Selector> = LazyLock::new(|| Selector::parse("i[style]").unwrap());
static SEL_NOT_SUPPORTED: LazyLock<Selector> =
    LazyLock::new(|| Selector::parse(".message_media_not_supported_label").unwrap());

static SEL_CH_TITLE: LazyLock<Selector> =
    LazyLock::new(|| Selector::parse(".tgme_channel_info_header_title").unwrap());
static SEL_CH_USER: LazyLock<Selector> =
    LazyLock::new(|| Selector::parse(".tgme_channel_info_header_username a").unwrap());
static SEL_CH_COUNTER: LazyLock<Selector> =
    LazyLock::new(|| Selector::parse(".tgme_channel_info_counter").unwrap());
static SEL_COUNTER_TYPE: LazyLock<Selector> = LazyLock::new(|| Selector::parse(".counter_type").unwrap());
static SEL_COUNTER_VAL: LazyLock<Selector> = LazyLock::new(|| Selector::parse(".counter_value").unwrap());
static SEL_CH_PHOTO: LazyLock<Selector> =
    LazyLock::new(|| Selector::parse("i.tgme_page_photo_image img").unwrap());
static SEL_CH_DESC: LazyLock<Selector> =
    LazyLock::new(|| Selector::parse(".tgme_channel_info_description").unwrap());

static SEL_LANDING_TITLE: LazyLock<Selector> = LazyLock::new(|| Selector::parse(".tgme_page_title").unwrap());
static SEL_LANDING_EXTRA: LazyLock<Selector> = LazyLock::new(|| Selector::parse(".tgme_page_extra").unwrap());
static SEL_LANDING_DESC: LazyLock<Selector> =
    LazyLock::new(|| Selector::parse(".tgme_page_description").unwrap());
static SEL_LANDING_PHOTO: LazyLock<Selector> =
    LazyLock::new(|| Selector::parse("img.tgme_page_photo_image").unwrap());
static SEL_EMBED_ERR: LazyLock<Selector> =
    LazyLock::new(|| Selector::parse(".tgme_widget_message_error").unwrap());

#[derive(Debug)]
pub enum TgWebError {
    PreviewDisabled {
        channel: String,
        reason: String,
        landing: Option<Box<TgChannel>>,
    },
    Http(String),
}

impl TgWebError {
    pub fn message(&self) -> String {
        match self {
            TgWebError::PreviewDisabled { channel, reason, .. } => format!(
                "@{} 的网页预览不可用（{}）。可登录 TG API 后直接浏览。",
                channel, reason
            ),
            TgWebError::Http(msg) => msg.clone(),
        }
    }
}

pub fn normalize_tg_base_url(raw: &str) -> Result<String, String> {
    let trimmed = raw.trim().trim_end_matches('/');
    if trimmed.is_empty() {
        return Ok(DEFAULT_TG_BASE.to_string());
    }
    let parsed = Url::parse(trimmed).map_err(|e| format!("Telegram 网页镜像地址无效：{}", e))?;
    if !matches!(parsed.scheme(), "http" | "https") {
        return Err("Telegram 网页镜像仅支持 http/https 地址".to_string());
    }
    Ok(trimmed.to_string())
}

fn extract_bg_url(el: Option<ElementRef<'_>>) -> String {
    el.and_then(|e| e.value().attr("style"))
        .and_then(|st| BG_URL_RE.captures(st))
        .and_then(|c| c.get(1))
        .map(|m| m.as_str().trim().to_string())
        .unwrap_or_default()
}

fn parse_clock_seconds(raw: &str) -> i32 {
    raw.trim().split(':').fold(0i32, |acc, part| {
        acc * 60 + part.trim().parse::<i32>().unwrap_or(0)
    })
}

fn resolve_href(raw_href: &str, base: &str) -> String {
    let h = raw_href.trim();
    if h.is_empty() {
        return String::new();
    }
    if h.starts_with("http://") || h.starts_with("https://") || h.starts_with("tg://") {
        return h.to_string();
    }
    if h.starts_with("//") {
        return format!("https:{}", h);
    }
    if let Ok(b) = Url::parse(base) {
        if let Ok(joined) = b.join(h) {
            return joined.to_string();
        }
    }
    h.to_string()
}

struct RichTextAccum {
    buf: String,
    utf16_len: usize,
    text_links: Vec<TgTextLink>,
    links: Vec<String>,
    base_url: String,
}

impl RichTextAccum {
    fn new(base_url: &str) -> Self {
        Self {
            buf: String::new(),
            utf16_len: 0,
            text_links: Vec::new(),
            links: Vec::new(),
            base_url: base_url.to_string(),
        }
    }

    fn push_str(&mut self, s: &str) {
        self.utf16_len += s.encode_utf16().count();
        self.buf.push_str(s);
    }

    fn walk_element(&mut self, parent: ElementRef<'_>) {
        for child in parent.children() {
            match child.value() {
                Node::Text(t) => {
                    self.push_str(&t.text);
                }
                Node::Element(el) => {
                    let tag = el.name();
                    if tag.eq_ignore_ascii_case("br") {
                        self.push_str("\n");
                        continue;
                    }
                    if tag.eq_ignore_ascii_case("a") {
                        let href = el
                            .attr("href")
                            .map(|h| resolve_href(h, &self.base_url))
                            .unwrap_or_default();
                        let start = self.utf16_len;
                        if let Some(child_el) = ElementRef::wrap(child) {
                            self.walk_element(child_el);
                        }
                        let len = self.utf16_len.saturating_sub(start);
                        if !href.is_empty() {
                            if (href.starts_with("http://")
                                || href.starts_with("https://")
                                || href.starts_with("tg://"))
                                && !self.links.contains(&href)
                            {
                                self.links.push(href.clone());
                            }
                            if len > 0 {
                                self.text_links.push(TgTextLink {
                                    offset: start,
                                    length: len,
                                    url: href,
                                });
                            }
                        }
                        continue;
                    }
                    if let Some(child_el) = ElementRef::wrap(child) {
                        self.walk_element(child_el);
                    }
                }
                _ => {}
            }
        }
    }

    fn finish(self) -> (String, Vec<TgTextLink>, Vec<String>) {
        let trimmed_start = self.buf.trim_start();
        let lead_bytes = self.buf.len() - trimmed_start.len();
        let lead_utf16 = self.buf[..lead_bytes].encode_utf16().count();
        let clean = trimmed_start.trim_end().to_string();
        let clean_utf16 = clean.encode_utf16().count();

        let mut adjusted = Vec::with_capacity(self.text_links.len());
        for tl in self.text_links {
            let end = tl.offset + tl.length;
            if end <= lead_utf16 {
                continue;
            }
            let new_start = tl.offset.saturating_sub(lead_utf16);
            if new_start >= clean_utf16 {
                continue;
            }
            let new_end = (end - lead_utf16).min(clean_utf16);
            if new_end > new_start {
                adjusted.push(TgTextLink {
                    offset: new_start,
                    length: new_end - new_start,
                    url: tl.url,
                });
            }
        }
        (clean, adjusted, self.links)
    }
}

pub fn extract_element_plain_text(el: Option<ElementRef<'_>>) -> String {
    let Some(e) = el else {
        return String::new();
    };
    let mut acc = RichTextAccum::new(DEFAULT_TG_BASE);
    acc.walk_element(e);
    acc.finish().0
}

pub fn parse_channel_info(doc: &Html, fallback_channel: &str) -> Option<TgChannel> {
    let title = doc
        .select(&SEL_CH_TITLE)
        .next()
        .map(|e| e.text().collect::<String>().trim().to_string())
        .unwrap_or_default();
    if title.is_empty() {
        return None;
    }
    let username = doc
        .select(&SEL_CH_USER)
        .next()
        .map(|e| {
            e.text()
                .collect::<String>()
                .trim()
                .trim_start_matches('@')
                .to_string()
        })
        .filter(|u| !u.is_empty())
        .unwrap_or_else(|| fallback_channel.to_string());
    let subscribers = doc
        .select(&SEL_CH_COUNTER)
        .find(|c| {
            c.select(&SEL_COUNTER_TYPE)
                .next()
                .map(|t| {
                    let s = t.text().collect::<String>().to_ascii_lowercase();
                    s.contains("subscriber") || s.contains("member")
                })
                .unwrap_or(false)
        })
        .and_then(|c| c.select(&SEL_COUNTER_VAL).next())
        .map(|v| v.text().collect::<String>().trim().to_string())
        .unwrap_or_default();
    let avatar = doc
        .select(&SEL_CH_PHOTO)
        .next()
        .and_then(|img| img.value().attr("src"))
        .unwrap_or("")
        .trim()
        .to_string();
    let about = extract_element_plain_text(doc.select(&SEL_CH_DESC).next());

    let mut ch = TgChannel::new(username);
    ch.title = title;
    ch.avatar = avatar;
    ch.subscribers = subscribers;
    ch.about = about;
    Some(ch)
}

pub fn parse_landing_page(html: &str, fallback_channel: &str) -> Option<TgChannel> {
    let doc = Html::parse_document(html);
    let title = doc
        .select(&SEL_LANDING_TITLE)
        .next()
        .map(|e| e.text().collect::<String>().trim().to_string())
        .unwrap_or_default();
    if title.is_empty() {
        return None;
    }
    let subscribers = doc
        .select(&SEL_LANDING_EXTRA)
        .next()
        .map(|e| e.text().collect::<String>().trim().to_string())
        .unwrap_or_default();
    let about = extract_element_plain_text(doc.select(&SEL_LANDING_DESC).next());
    let avatar = doc
        .select(&SEL_LANDING_PHOTO)
        .next()
        .and_then(|e| e.value().attr("src"))
        .unwrap_or("")
        .trim()
        .to_string();
    let mut ch = TgChannel::new(fallback_channel);
    ch.title = title;
    ch.subscribers = subscribers;
    ch.about = about;
    ch.avatar = avatar;
    Some(ch)
}

pub fn parse_embed_error(html: &str) -> Option<String> {
    let doc = Html::parse_document(html);
    let err = doc
        .select(&SEL_EMBED_ERR)
        .next()
        .map(|e| e.text().collect::<String>().trim().to_string())?;
    if err.is_empty() {
        return None;
    }
    let low = err.to_ascii_lowercase();
    if low.contains("pornographic") {
        return Some("Telegram 因敏感/成人内容限制了该频道的网页显示".to_string());
    }
    if low.contains("not found") || low.contains("isn't accessible") || low.contains("isn’t accessible") {
        return None;
    }
    Some(err)
}

fn parse_single_post(wrap: ElementRef<'_>, base_url: &str) -> Option<TgPost> {
    let msg_el = wrap.select(&SEL_DATA_POST).next()?;
    let data_post = msg_el.value().attr("data-post")?;
    let (ch_raw, id_raw) = data_post.split_once('/')?;
    let msg_id = id_raw.trim().parse::<i32>().ok()?;
    let mut post = TgPost::empty(ch_raw.trim(), msg_id);

    let msg_class = msg_el.value().attr("class").unwrap_or("");
    post.is_service =
        msg_class.contains("service_message") || wrap.html().contains("tgme_widget_message_service");

    post.author = wrap
        .select(&SEL_AUTHOR)
        .next()
        .map(|e| e.text().collect::<String>().trim().to_string())
        .unwrap_or_default();
    post.forwarded_from = wrap
        .select(&SEL_FWD)
        .next()
        .map(|e| e.text().collect::<String>().trim().to_string())
        .unwrap_or_default();
    if let Some(dt_str) = wrap
        .select(&SEL_TIME)
        .next()
        .and_then(|t| t.value().attr("datetime"))
    {
        if let Ok(dt) = chrono::DateTime::parse_from_rfc3339(dt_str) {
            post.date = dt.timestamp();
        }
    }
    post.views = wrap
        .select(&SEL_VIEWS)
        .next()
        .map(|e| e.text().collect::<String>().trim().to_string())
        .unwrap_or_default();

    // The post's own body is the LAST `div.js-message_text` (a reply quote appears earlier)
    if let Some(body) = wrap.select(&SEL_MSG_TEXT).last() {
        let mut acc = RichTextAccum::new(base_url);
        acc.walk_element(body);
        let (txt, tlinks, links) = acc.finish();
        post.text = txt;
        post.text_links = tlinks;
        post.links = links;
    }

    for a in wrap.select(&SEL_MEDIA_A) {
        let classes = a.value().attr("class").unwrap_or("");
        let link = a
            .value()
            .attr("href")
            .map(|h| resolve_href(&h.replace("?single", ""), base_url))
            .unwrap_or_default();
        let spoiler = classes.contains("blured");
        if classes.contains("tgme_widget_message_photo_wrap") {
            let thumb = extract_bg_url(Some(a));
            if !thumb.is_empty() {
                post.media.push(TgMedia {
                    kind: TgMediaKind::Photo,
                    thumb,
                    video: None,
                    duration: 0,
                    link,
                    spoiler,
                    size: None,
                    file_name: None,
                    mime: Some("image/jpeg".to_string()),
                });
            }
        } else {
            let src = a
                .select(&SEL_VIDEO_SRC)
                .next()
                .and_then(|v| v.value().attr("src"))
                .map(str::trim)
                .filter(|s| !s.is_empty())
                .map(str::to_string);
            let dur = a
                .select(&SEL_VIDEO_DUR)
                .next()
                .map(|d| parse_clock_seconds(&d.text().collect::<String>()))
                .unwrap_or(0);
            let is_gif = a.select(&SEL_VIDEO_GIF).next().is_some()
                || (src.is_some() && dur == 0 && a.select(&SEL_VIDEO_LOOP).next().is_some());
            let thumb = extract_bg_url(a.select(&SEL_VIDEO_THUMB).next());
            post.media.push(TgMedia {
                kind: if is_gif {
                    TgMediaKind::Gif
                } else {
                    TgMediaKind::Video
                },
                thumb,
                video: src,
                duration: dur,
                link,
                spoiler,
                size: None,
                file_name: None,
                mime: Some("video/mp4".to_string()),
            });
        }
    }

    for btn in wrap.select(&SEL_INLINE_BTN) {
        let text = btn.text().collect::<String>().trim().to_string();
        let url = btn
            .value()
            .attr("href")
            .map(|h| resolve_href(h, base_url))
            .unwrap_or_default();
        if !text.is_empty() && !url.is_empty() {
            post.buttons.push(TgButton { text, url });
        }
    }

    if let Some(lp) = wrap.select(&SEL_LINK_PREVIEW).next() {
        let url = lp
            .value()
            .attr("href")
            .map(|h| resolve_href(h, base_url))
            .unwrap_or_default();
        if !url.is_empty() {
            let site = lp
                .select(&SEL_LP_SITE)
                .next()
                .map(|e| e.text().collect::<String>().trim().to_string())
                .unwrap_or_default();
            let title = lp
                .select(&SEL_LP_TITLE)
                .next()
                .map(|e| e.text().collect::<String>().trim().to_string())
                .unwrap_or_default();
            let desc = lp
                .select(&SEL_LP_DESC)
                .next()
                .map(|e| e.text().collect::<String>().trim().to_string())
                .unwrap_or_default();
            let image = extract_bg_url(lp.select(&SEL_LP_IMG).next());
            post.preview = Some(TgLinkPreview {
                site,
                title,
                desc,
                image,
                url,
            });
        }
    }

    if post.text.is_empty() && post.media.is_empty() && post.preview.is_none() && !post.is_service {
        post.text = wrap
            .select(&SEL_NOT_SUPPORTED)
            .next()
            .map(|e| e.text().collect::<String>().trim().to_string())
            .unwrap_or_default();
    }

    Some(post)
}

pub fn parse_channel_page(html: &str, channel: &str) -> TgChannelPage {
    parse_channel_page_with_base(html, channel, DEFAULT_TG_BASE)
}

pub fn parse_channel_page_with_base(html: &str, channel: &str, base_url: &str) -> TgChannelPage {
    let doc = Html::parse_document(html);
    let mut posts: Vec<TgPost> = doc
        .select(&SEL_MSG_WRAP)
        .filter_map(|w| parse_single_post(w, base_url))
        .collect();
    posts.sort_by_key(|p| std::cmp::Reverse(p.msg_id));

    let before = DATA_BEFORE_RE
        .captures(html)
        .and_then(|c| c.get(1))
        .and_then(|m| m.as_str().parse::<i32>().ok())
        .or_else(|| {
            LINK_BEFORE_RE
                .captures(html)
                .and_then(|c| c.get(1))
                .and_then(|m| m.as_str().parse::<i32>().ok())
        });

    TgChannelPage {
        info: parse_channel_info(&doc, channel),
        posts,
        before,
        source: "web".to_string(),
    }
}

fn build_tg_web_client() -> Result<reqwest::Client, String> {
    crate::net_proxy::apply_proxy_policy(
        reqwest::Client::builder()
            .timeout(Duration::from_secs(16))
            .connect_timeout(Duration::from_secs(10))
            .redirect(reqwest::redirect::Policy::limited(6))
            .user_agent(TG_WEB_UA),
    )
    .build()
    .map_err(|e| format!("构造 Telegram Web 客户端失败：{}", e))
}

async fn web_get(client: &reqwest::Client, url: &str) -> Result<(String, Url), String> {
    let resp = client
        .get(url)
        .header("Accept-Language", "zh-CN,zh;q=0.9,en;q=0.8")
        .send()
        .await
        .map_err(|e| format!("连接 Telegram 网页预览失败：{}", e))?;
    let status = resp.status();
    if !status.is_success() {
        return Err(format!("Telegram 网页预览 HTTP {}", status.as_u16()));
    }
    let final_url = resp.url().clone();
    let html = resp
        .text()
        .await
        .map_err(|e| format!("读取 Telegram 网页响应失败：{}", e))?;
    Ok((html, final_url))
}

pub fn wrap_page_media_with_proxy(page: &mut TgChannelPage, proxy: &ProxyServer) {
    if let Some(info) = &mut page.info {
        if !info.avatar.is_empty() {
            info.avatar = proxy.wrap_tg_web_image(&info.avatar);
        }
    }
    for post in &mut page.posts {
        for m in &mut post.media {
            if !m.thumb.is_empty() {
                m.thumb = proxy.wrap_tg_web_image(&m.thumb);
            }
            if let Some(v) = &m.video {
                if !v.is_empty() {
                    m.video = Some(proxy.wrap_tg_web_video(v));
                }
            }
        }
        if let Some(lp) = &mut post.preview {
            if !lp.image.is_empty() {
                lp.image = proxy.wrap_tg_web_image(&lp.image);
            }
        }
    }
}

pub async fn fetch_web_channel_page(
    base_url: &str,
    channel: &str,
    before: Option<i32>,
    query: Option<&str>,
    proxy: Option<&ProxyServer>,
) -> Result<TgChannelPage, TgWebError> {
    let base = normalize_tg_base_url(base_url).unwrap_or_else(|_| DEFAULT_TG_BASE.to_string());
    let client = build_tg_web_client().map_err(TgWebError::Http)?;

    let mut target = Url::parse(&format!("{}/s/{}", base, channel))
        .map_err(|e| TgWebError::Http(format!("无效频道链接：{}", e)))?;
    {
        let mut qp = target.query_pairs_mut();
        if let Some(q) = query.map(str::trim).filter(|s| !s.is_empty()) {
            qp.append_pair("q", q);
        }
        if let Some(b) = before.filter(|&b| b > 0) {
            qp.append_pair("before", &b.to_string());
        }
    }
    if target.query() == Some("") {
        target.set_query(None);
    }

    let (html, final_url) = web_get(&client, target.as_str())
        .await
        .map_err(TgWebError::Http)?;

    if !final_url.path().starts_with("/s/") {
        let mut landing = parse_landing_page(&html, channel).map(Box::new);
        if let (Some(p), Some(ch)) = (proxy, &mut landing) {
            if !ch.avatar.is_empty() {
                ch.avatar = p.wrap_tg_web_image(&ch.avatar);
            }
        }
        let embed_url = format!("{}/{}/1?embed=1&mode=tme", base, channel);
        let reason = match web_get(&client, &embed_url).await {
            Ok((embed_html, _)) => parse_embed_error(&embed_html)
                .unwrap_or_else(|| "频道关闭了网页预览或不是公开频道".to_string()),
            Err(_) => "频道关闭了网页预览或不是公开频道".to_string(),
        };
        return Err(TgWebError::PreviewDisabled {
            channel: channel.to_string(),
            reason,
            landing,
        });
    }

    let mut page = parse_channel_page_with_base(&html, channel, &base);
    if let Some(p) = proxy {
        wrap_page_media_with_proxy(&mut page, p);
    }
    Ok(page)
}

pub async fn fetch_web_single_post(
    base_url: &str,
    channel: &str,
    msg_id: i32,
    proxy: Option<&ProxyServer>,
) -> Result<Option<TgPost>, TgWebError> {
    let page = fetch_web_channel_page(base_url, channel, Some(msg_id + 1), None, proxy).await?;
    Ok(page.posts.into_iter().find(|p| p.msg_id == msg_id))
}
