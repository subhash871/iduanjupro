use serde::{Deserialize, Serialize};
use url::Url;

fn default_true() -> bool {
    true
}

fn default_now_ms() -> i64 {
    chrono::Utc::now().timestamp_millis()
}

/// Reserved top-level `t.me/<segment>` paths that are NOT public channel usernames.
pub const RESERVED_TME_PATHS: &[&str] = &[
    "s",
    "iv",
    "share",
    "addstickers",
    "addemoji",
    "addtheme",
    "setlanguage",
    "proxy",
    "socks",
    "bg",
    "login",
    "contact",
    "nft",
    "giftcode",
    "boost",
    "addlist",
    "c",
    "joinchat",
    "confirmphone",
    "invoice",
];

pub fn is_reserved_tme_path(seg: &str) -> bool {
    let lower = seg.trim().to_ascii_lowercase();
    RESERVED_TME_PATHS.contains(&lower.as_str())
}

pub fn is_valid_tg_username(s: &str) -> bool {
    let len = s.len();
    (4..=64).contains(&len)
        && s.bytes().all(|b| b.is_ascii_alphanumeric() || b == b'_')
        && !s.bytes().all(|b| b.is_ascii_digit())
        && !is_reserved_tme_path(s)
}

#[derive(Debug, Clone, Serialize, Deserialize, PartialEq, Eq)]
#[serde(rename_all = "camelCase")]
pub struct TgChannel {
    pub username: String,
    #[serde(default)]
    pub title: String,
    #[serde(default)]
    pub avatar: String,
    #[serde(default)]
    pub subscribers: String,
    #[serde(default)]
    pub about: String,
    #[serde(default)]
    pub is_adult: bool,
    #[serde(default = "default_now_ms")]
    pub added_at: i64,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub preview_unavailable: Option<String>,
    #[serde(default = "default_true")]
    pub ad_block: bool,
}

impl TgChannel {
    pub fn new(username: impl Into<String>) -> Self {
        Self {
            username: username.into(),
            title: String::new(),
            avatar: String::new(),
            subscribers: String::new(),
            about: String::new(),
            is_adult: false,
            added_at: default_now_ms(),
            preview_unavailable: None,
            ad_block: true,
        }
    }

    pub fn id(&self) -> String {
        self.username.to_ascii_lowercase()
    }

    pub fn display_name(&self) -> String {
        if self.title.trim().is_empty() {
            format!("@{}", self.username)
        } else {
            self.title.clone()
        }
    }

    /// Accepts `name`, `@name`, `t.me/name`, `https://t.me/s/name`, `https://t.me/name/123`.
    pub fn normalize(raw: &str) -> Option<String> {
        let mut s = raw.trim();
        if s.is_empty() {
            return None;
        }
        for prefix in ["https://", "http://"] {
            if s.len() >= prefix.len() && s[..prefix.len()].eq_ignore_ascii_case(prefix) {
                s = &s[prefix.len()..];
                break;
            }
        }
        for prefix in [
            "www.t.me/s/",
            "www.t.me/",
            "t.me/s/",
            "t.me/",
            "www.telegram.me/s/",
            "www.telegram.me/",
            "telegram.me/s/",
            "telegram.me/",
            "telegram.dog/s/",
            "telegram.dog/",
            "@",
        ] {
            if s.len() >= prefix.len() && s[..prefix.len()].eq_ignore_ascii_case(prefix) {
                s = &s[prefix.len()..];
                break;
            }
        }
        if s.len() >= 2 && s[..2].eq_ignore_ascii_case("s/") {
            s = &s[2..];
        }
        if s.starts_with('+') {
            return None;
        }
        // Reject bot links carrying `?start=` or `?startapp=` when normalizing a channel input
        if let Some(q_idx) = s.find('?') {
            let query = s[q_idx + 1..].to_ascii_lowercase();
            if query
                .split('&')
                .any(|kv| kv.starts_with("start=") || kv.starts_with("startapp="))
            {
                return None;
            }
        }
        let seg = s.split(['/', '?', '#']).next().unwrap_or("").trim();
        if is_valid_tg_username(seg) {
            Some(seg.to_string())
        } else {
            None
        }
    }
}

/// Rich-text hyperlink span in UTF-16 code units (matching Telegram `MessageEntity` & Dart `String`).
#[derive(Debug, Clone, Serialize, Deserialize, PartialEq, Eq)]
#[serde(rename_all = "camelCase")]
pub struct TgTextLink {
    pub offset: usize,
    pub length: usize,
    pub url: String,
}

#[derive(Debug, Clone, Copy, Serialize, Deserialize, PartialEq, Eq)]
#[serde(rename_all = "lowercase")]
pub enum TgMediaKind {
    Photo,
    Video,
    Gif,
}

#[derive(Debug, Clone, Serialize, Deserialize, PartialEq, Eq)]
#[serde(rename_all = "camelCase")]
pub struct TgMedia {
    pub kind: TgMediaKind,
    #[serde(default)]
    pub thumb: String,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub video: Option<String>,
    #[serde(default)]
    pub duration: i32,
    #[serde(default)]
    pub link: String,
    #[serde(default)]
    pub spoiler: bool,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub size: Option<u64>,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub file_name: Option<String>,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub mime: Option<String>,
}

#[derive(Debug, Clone, Serialize, Deserialize, PartialEq, Eq)]
#[serde(rename_all = "camelCase")]
pub struct TgButton {
    pub text: String,
    pub url: String,
}

#[derive(Debug, Clone, Serialize, Deserialize, PartialEq, Eq)]
#[serde(rename_all = "camelCase")]
pub struct TgLinkPreview {
    #[serde(default)]
    pub site: String,
    #[serde(default)]
    pub title: String,
    #[serde(default)]
    pub desc: String,
    #[serde(default)]
    pub image: String,
    pub url: String,
}

#[derive(Debug, Clone, Serialize, Deserialize, PartialEq, Eq)]
#[serde(rename_all = "camelCase")]
pub struct TgPost {
    pub channel: String,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub chat_id: Option<i64>,
    pub msg_id: i32,
    #[serde(default)]
    pub date: i64,
    #[serde(default)]
    pub author: String,
    #[serde(default)]
    pub text: String,
    #[serde(default)]
    pub text_links: Vec<TgTextLink>,
    #[serde(default)]
    pub media: Vec<TgMedia>,
    #[serde(default)]
    pub links: Vec<String>,
    #[serde(default)]
    pub buttons: Vec<TgButton>,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub preview: Option<TgLinkPreview>,
    #[serde(default)]
    pub views: String,
    #[serde(default)]
    pub forwarded_from: String,
    #[serde(default)]
    pub is_service: bool,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub blocked_reason: Option<String>,
}

impl TgPost {
    pub fn empty(channel: impl Into<String>, msg_id: i32) -> Self {
        Self {
            channel: channel.into(),
            chat_id: None,
            msg_id,
            date: 0,
            author: String::new(),
            text: String::new(),
            text_links: Vec::new(),
            media: Vec::new(),
            links: Vec::new(),
            buttons: Vec::new(),
            preview: None,
            views: String::new(),
            forwarded_from: String::new(),
            is_service: false,
            blocked_reason: None,
        }
    }
}

#[derive(Debug, Clone, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct TgChannelPage {
    pub info: Option<TgChannel>,
    pub posts: Vec<TgPost>,
    pub before: Option<i32>,
    pub source: String,
}

#[derive(Debug, Clone, Copy, Serialize, Deserialize, PartialEq, Eq)]
#[serde(rename_all = "lowercase")]
pub enum TgRuleKind {
    Keyword,
    Regex,
    Domain,
}

impl TgRuleKind {
    pub fn label(self) -> &'static str {
        match self {
            TgRuleKind::Keyword => "关键词",
            TgRuleKind::Regex => "正则",
            TgRuleKind::Domain => "链接域名",
        }
    }
}

fn new_rule_id() -> String {
    uuid::Uuid::new_v4().to_string()
}

#[derive(Debug, Clone, Serialize, Deserialize, PartialEq, Eq)]
#[serde(rename_all = "camelCase")]
pub struct TgRule {
    #[serde(default = "new_rule_id")]
    pub id: String,
    pub kind: TgRuleKind,
    pub pattern: String,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub channel: Option<String>,
    #[serde(default = "default_true")]
    pub enabled: bool,
}

#[derive(Debug, Clone, Serialize, Deserialize, PartialEq, Eq)]
#[serde(rename_all = "camelCase")]
pub struct TgVerdict {
    pub blocked: bool,
    pub reason: String,
}

impl TgVerdict {
    pub fn pass() -> Self {
        Self {
            blocked: false,
            reason: String::new(),
        }
    }

    pub fn block(reason: impl Into<String>) -> Self {
        Self {
            blocked: true,
            reason: reason.into(),
        }
    }
}

#[derive(Debug, Clone, Serialize, Deserialize, PartialEq, Eq)]
#[serde(rename_all = "camelCase")]
pub struct TdAuthStatus {
    /// `"needsCredentials"` | `"idle"` | `"starting"` | `"waitPhone"` | `"waitCode"` | `"waitPassword"` | `"ready"` | `"failed"`
    pub state: String,
    pub label: String,
    #[serde(default)]
    pub hint: String,
    #[serde(default)]
    pub user: String,
    #[serde(default)]
    pub error: String,
    pub has_credentials: bool,
    #[serde(default)]
    pub api_id: String,
    #[serde(default)]
    pub socks_proxy: String,
    #[serde(default)]
    pub sensitive_enabled: bool,
    #[serde(default)]
    pub sensitive_can_change: bool,
}

impl Default for TdAuthStatus {
    fn default() -> Self {
        Self {
            state: "needsCredentials".to_string(),
            label: "未填写 api_id / api_hash".to_string(),
            hint: String::new(),
            user: String::new(),
            error: String::new(),
            has_credentials: false,
            api_id: String::new(),
            socks_proxy: String::new(),
            sensitive_enabled: false,
            sensitive_can_change: false,
        }
    }
}

#[derive(Debug, Clone, Serialize, Deserialize, PartialEq, Eq)]
#[serde(rename_all = "camelCase")]
pub struct TdChat {
    pub id: i64,
    pub title: String,
    #[serde(default)]
    pub username: String,
    pub is_channel: bool,
    #[serde(default)]
    pub unread: i32,
}

#[derive(Debug, Clone, Serialize, Deserialize, PartialEq, Eq)]
#[serde(rename_all = "camelCase")]
pub struct TdInviteInfo {
    pub hash: String,
    pub title: String,
    #[serde(default)]
    pub about: String,
    #[serde(default)]
    pub participants_count: i32,
    pub is_channel: bool,
    pub already_joined: bool,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub chat_id: Option<i64>,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub username: Option<String>,
}

/// Unified In-App Telegram Deep Link classification (`TGDeepLink` across iOS / Android / Desktop).
#[derive(Debug, Clone, Serialize, Deserialize, PartialEq, Eq)]
#[serde(tag = "kind", rename_all = "camelCase")]
pub enum TgDeepLink {
    #[serde(rename_all = "camelCase")]
    Bot {
        bot: String,
        payload: String,
        mode: String,
    },
    #[serde(rename_all = "camelCase")]
    Channel {
        username: String,
        #[serde(skip_serializing_if = "Option::is_none")]
        msg_id: Option<i32>,
    },
    #[serde(rename_all = "camelCase")]
    PrivateChat {
        raw_chat_id: i64,
        chat_id: i64,
        #[serde(skip_serializing_if = "Option::is_none")]
        msg_id: Option<i32>,
    },
    #[serde(rename_all = "camelCase")]
    Invite { hash: String, url: String },
}

fn is_telegram_web_host(host: &str) -> bool {
    matches!(
        host.to_ascii_lowercase().as_str(),
        "t.me" | "www.t.me" | "telegram.me" | "www.telegram.me" | "telegram.dog" | "www.telegram.dog"
    )
}

fn is_valid_invite_hash(h: &str) -> bool {
    let t = h.trim();
    !t.is_empty()
        && t.len() <= 128
        && t.bytes()
            .all(|b| b.is_ascii_alphanumeric() || b == b'_' || b == b'-')
}

impl TgDeepLink {
    pub fn parse(raw: &str) -> Option<Self> {
        let trimmed = raw
            .trim()
            .trim_end_matches([')', ']', '>', '，', '。', ',', ';', '！', '？']);
        if trimmed.is_empty() {
            return None;
        }

        // 1) `@username` mention (or `@username/123`)
        if let Some(rest) = trimmed.strip_prefix('@') {
            let mut parts = rest.split(['/', '?', '#']);
            let user = parts.next().unwrap_or("").trim();
            if is_valid_tg_username(user) {
                let msg_id = parts
                    .next()
                    .and_then(|p| p.parse::<i32>().ok())
                    .filter(|&id| id > 0);
                return Some(TgDeepLink::Channel {
                    username: user.to_string(),
                    msg_id,
                });
            }
            return None;
        }

        // Allow bare `t.me/...` or `telegram.me/...` without scheme
        let normalized_url = if trimmed.starts_with("tg://")
            || trimmed.starts_with("TG://")
            || trimmed.starts_with("http://")
            || trimmed.starts_with("https://")
            || trimmed.starts_with("HTTP://")
            || trimmed.starts_with("HTTPS://")
        {
            trimmed.to_string()
        } else if trimmed.to_ascii_lowercase().starts_with("t.me/")
            || trimmed.to_ascii_lowercase().starts_with("www.t.me/")
            || trimmed.to_ascii_lowercase().starts_with("telegram.me/")
            || trimmed.to_ascii_lowercase().starts_with("telegram.dog/")
        {
            format!("https://{}", trimmed)
        } else {
            return None;
        };

        let parsed = Url::parse(&normalized_url).ok()?;
        let scheme = parsed.scheme().to_ascii_lowercase();

        // 2) `tg://` custom scheme links
        if scheme == "tg" {
            let action = parsed.host_str().unwrap_or("").to_ascii_lowercase();
            let mut qmap = std::collections::HashMap::new();
            for (k, v) in parsed.query_pairs() {
                qmap.insert(k.to_ascii_lowercase(), v.into_owned());
            }
            match action.as_str() {
                "join" => {
                    let hash = qmap.get("invite")?.trim();
                    if is_valid_invite_hash(hash) {
                        return Some(TgDeepLink::Invite {
                            hash: hash.to_string(),
                            url: format!("https://t.me/+{}", hash),
                        });
                    }
                    return None;
                }
                "privatepost" => {
                    let raw_chat_id = qmap.get("channel")?.trim().parse::<i64>().ok()?;
                    if raw_chat_id <= 0 {
                        return None;
                    }
                    let msg_id = qmap
                        .get("post")
                        .or_else(|| qmap.get("msgid"))
                        .and_then(|s| s.trim().parse::<i32>().ok())
                        .filter(|&id| id > 0);
                    return Some(TgDeepLink::PrivateChat {
                        raw_chat_id,
                        chat_id: -1_000_000_000_000 - raw_chat_id,
                        msg_id,
                    });
                }
                "resolve" => {
                    let domain = qmap.get("domain")?.trim();
                    if let Some(payload) = qmap.get("start").filter(|v| !v.is_empty()).cloned() {
                        if is_valid_bot_or_user(domain) {
                            return Some(TgDeepLink::Bot {
                                bot: domain.to_string(),
                                payload,
                                mode: "start".to_string(),
                            });
                        }
                        return None;
                    }
                    if let Some(payload) = qmap.get("startapp").filter(|v| !v.is_empty()).cloned() {
                        if is_valid_bot_or_user(domain) {
                            return Some(TgDeepLink::Bot {
                                bot: domain.to_string(),
                                payload,
                                mode: "startapp".to_string(),
                            });
                        }
                        return None;
                    }
                    if is_valid_tg_username(domain) {
                        let msg_id = qmap
                            .get("post")
                            .and_then(|s| s.trim().parse::<i32>().ok())
                            .filter(|&id| id > 0);
                        return Some(TgDeepLink::Channel {
                            username: domain.to_string(),
                            msg_id,
                        });
                    }
                    return None;
                }
                _ => return None,
            }
        }

        // 3) `http://` or `https://` on `t.me` / `telegram.me` / `telegram.dog`
        if scheme != "http" && scheme != "https" {
            return None;
        }
        let host = parsed.host_str()?;
        if !is_telegram_web_host(host) {
            return None;
        }

        let mut qmap = std::collections::HashMap::new();
        for (k, v) in parsed.query_pairs() {
            qmap.insert(k.to_ascii_lowercase(), v.into_owned());
        }

        let segs: Vec<&str> = parsed.path().split('/').filter(|s| !s.is_empty()).collect();
        if segs.is_empty() {
            return None;
        }

        // Invite links: `https://t.me/+<hash>` or `https://t.me/joinchat/<hash>`
        if let Some(hash) = segs[0].strip_prefix('+') {
            if is_valid_invite_hash(hash) {
                return Some(TgDeepLink::Invite {
                    hash: hash.to_string(),
                    url: format!("https://t.me/+{}", hash),
                });
            }
            return None;
        }
        if segs[0].eq_ignore_ascii_case("joinchat") {
            let hash = segs.get(1).copied().unwrap_or("");
            if is_valid_invite_hash(hash) {
                return Some(TgDeepLink::Invite {
                    hash: hash.to_string(),
                    url: format!("https://t.me/+{}", hash),
                });
            }
            return None;
        }

        // Private/supergroup post links: `https://t.me/c/<rawChatId>/<msgId>` (or `/c/<rawChatId>/<topicId>/<msgId>`)
        if segs[0].eq_ignore_ascii_case("c") {
            let raw_chat_id = segs.get(1)?.parse::<i64>().ok()?;
            if raw_chat_id <= 0 {
                return None;
            }
            let msg_id = segs
                .last()
                .filter(|_| segs.len() >= 3)
                .and_then(|s| s.parse::<i32>().ok())
                .filter(|&id| id > 0);
            return Some(TgDeepLink::PrivateChat {
                raw_chat_id,
                chat_id: -1_000_000_000_000 - raw_chat_id,
                msg_id,
            });
        }

        // `https://t.me/s/<username>[/<msgId>]`
        if segs[0].eq_ignore_ascii_case("s") {
            let username = segs.get(1).copied().unwrap_or("");
            if !is_valid_tg_username(username) {
                return None;
            }
            let msg_id = segs
                .get(2)
                .and_then(|s| s.parse::<i32>().ok())
                .filter(|&id| id > 0);
            return Some(TgDeepLink::Channel {
                username: username.to_string(),
                msg_id,
            });
        }

        // Reject all other reserved `t.me` paths (`iv`, `share`, `addstickers`, `proxy`, `socks`, `addlist`, etc.)
        if is_reserved_tme_path(segs[0]) {
            return None;
        }

        // Bot deep link: `https://t.me/<bot>?start=<payload>` or `https://t.me/<bot>?startapp=<payload>`
        // (including `https://t.me/<bot>/<appname>?startapp=<payload>`)
        if let Some(payload) = qmap.get("start").filter(|v| !v.is_empty()) {
            if is_valid_bot_or_user(segs[0]) {
                return Some(TgDeepLink::Bot {
                    bot: segs[0].to_string(),
                    payload: payload.clone(),
                    mode: "start".to_string(),
                });
            }
            return None;
        }
        if let Some(payload) = qmap.get("startapp").filter(|v| !v.is_empty()) {
            if is_valid_bot_or_user(segs[0]) {
                return Some(TgDeepLink::Bot {
                    bot: segs[0].to_string(),
                    payload: payload.clone(),
                    mode: "startapp".to_string(),
                });
            }
            return None;
        }
        // If `start` or `startapp` query param exists even with empty payload for a `*bot` username
        if (qmap.contains_key("start") || qmap.contains_key("startapp"))
            && segs[0].to_ascii_lowercase().ends_with("bot")
            && is_valid_bot_or_user(segs[0])
        {
            let mode = if qmap.contains_key("startapp") {
                "startapp"
            } else {
                "start"
            };
            return Some(TgDeepLink::Bot {
                bot: segs[0].to_string(),
                payload: String::new(),
                mode: mode.to_string(),
            });
        }

        // Public channel or post link: `https://t.me/<username>` or `https://t.me/<username>/<msgId>`
        // (also supports forum topic post `https://t.me/<username>/<topicId>/<msgId>`)
        if is_valid_tg_username(segs[0]) {
            let msg_id = if segs.len() >= 2 {
                let last = segs[segs.len() - 1];
                match last.parse::<i32>() {
                    Ok(id) if id > 0 => Some(id),
                    _ => return None,
                }
            } else {
                None
            };
            return Some(TgDeepLink::Channel {
                username: segs[0].to_string(),
                msg_id,
            });
        }

        None
    }
}

fn is_valid_bot_or_user(s: &str) -> bool {
    (3..=64).contains(&s.len())
        && s.bytes().all(|b| b.is_ascii_alphanumeric() || b == b'_')
        && !is_reserved_tme_path(s)
}
