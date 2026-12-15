use super::models::{TgPost, TgRule, TgRuleKind, TgVerdict};
use regex::{Regex, RegexBuilder};
use std::collections::HashSet;
use std::sync::LazyLock;
use url::Url;

pub const AD_TAGS: &[&str] = &[
    "#广告",
    "#推广",
    "#赞助",
    "#ad",
    "#ads",
    "#promo",
    "#sponsored",
    "【广告】",
    "[广告]",
    "（广告）",
    "(广告)",
    "广告合作",
    "商务合作",
    "投放广告",
    "广告投放",
    "sponsored",
    "advertisement",
];

pub const SPAM_WORDS: &[&str] = &[
    "博彩",
    "娱乐城",
    "百家乐",
    "真人荷官",
    "体育投注",
    "首充",
    "彩金",
    "返水",
    "棋牌",
    "赌场",
    "老虎机",
    "电子游艺",
    "usdt",
    "担保交易",
    "日赚",
    "躺赚",
    "跑分",
    "代收代付",
    "网赚",
    "引流",
    "接单",
    "实体店招商",
    "开户",
    "存款",
    "提款秒到",
    "注册送",
    "注册即送",
    "充值",
    "返利",
    "佣金",
];

pub const CALL_TO_ACTION: &[&str] = &[
    "点击",
    "立即",
    "下载",
    "注册",
    "入口",
    "官网",
    "进群",
    "加群",
    "联系",
    "咨询",
    "福利",
    "优惠",
    "领取",
    "免费领",
    "扫码",
    "join",
    "click",
    "download",
    "register",
    "sign up",
    "bonus",
];

static URL_STRIP_RE: LazyLock<Regex> =
    LazyLock::new(|| Regex::new(r"https?://\S+|t\.me/\S+|@[A-Za-z0-9_]{4,}").unwrap());
static HASHTAG_RE: LazyLock<Regex> = LazyLock::new(|| Regex::new(r"#([\p{L}\p{N}_]{2,20})").unwrap());

/// Case- and fullwidth-ASCII-insensitive normalization matching mobile `TGFilter.fold`.
pub fn fold_text(s: &str) -> String {
    let mut out = String::with_capacity(s.len());
    for ch in s.chars() {
        let mapped = match ch {
            '\u{3000}' => ' ',
            '\u{FF01}'..='\u{FF5E}' => char::from_u32(ch as u32 - 0xFEE0).unwrap_or(ch),
            _ => ch,
        };
        for low in mapped.to_lowercase() {
            out.push(low);
        }
    }
    out
}

fn host_of(raw_url: &str) -> Option<String> {
    let trimmed = raw_url.trim();
    if trimmed.is_empty() {
        return None;
    }
    Url::parse(trimmed)
        .ok()
        .and_then(|u| u.host_str().map(|h| h.to_ascii_lowercase()))
}

pub fn link_domains(post: &TgPost) -> Vec<String> {
    let mut out = Vec::new();
    for u in &post.links {
        if let Some(h) = host_of(u) {
            out.push(h);
        }
    }
    for tl in &post.text_links {
        if let Some(h) = host_of(&tl.url) {
            out.push(h);
        }
    }
    for b in &post.buttons {
        if let Some(h) = host_of(&b.url) {
            out.push(h);
        }
    }
    if let Some(lp) = &post.preview {
        if let Some(h) = host_of(&lp.url) {
            out.push(h);
        }
    }
    out
}

pub fn is_bot_start_link(raw_url: &str) -> bool {
    let Ok(u) = Url::parse(raw_url.trim()) else {
        return false;
    };
    let Some(host) = u.host_str().map(|h| h.to_ascii_lowercase()) else {
        return false;
    };
    if host != "t.me" && host != "telegram.me" {
        return false;
    }
    let has_start = u
        .query_pairs()
        .any(|(k, v)| (k == "start" || k == "startapp") && !v.is_empty());
    let first = u.path().trim_matches('/').split('/').next().unwrap_or("");
    has_start && first.to_ascii_lowercase().ends_with("bot")
}

pub fn is_own_channel_link(raw_url: &str, channel_lower: &str) -> bool {
    let Ok(u) = Url::parse(raw_url.trim()) else {
        return true;
    };
    let Some(host) = u.host_str().map(|h| h.to_ascii_lowercase()) else {
        return true;
    };
    if host == "t.me" || host == "telegram.me" {
        let mut segs = u.path().split('/').filter(|s| !s.is_empty());
        let first = segs.next().unwrap_or("").to_ascii_lowercase();
        if first == "s" {
            let second = segs.next().unwrap_or("").to_ascii_lowercase();
            return second.is_empty() || second == channel_lower;
        }
        return first.is_empty() || first == channel_lower;
    }
    false
}

impl TgRule {
    pub fn matches(&self, post: &TgPost) -> bool {
        let pat = self.pattern.trim();
        if !self.enabled || pat.is_empty() {
            return false;
        }
        if let Some(scope) = &self.channel {
            let sc = scope.trim().trim_start_matches('@');
            if !sc.is_empty() && !sc.eq_ignore_ascii_case(&post.channel) {
                return false;
            }
        }

        let mut hay = post.text.clone();
        for b in &post.buttons {
            hay.push('\n');
            hay.push_str(&b.text);
        }
        if let Some(lp) = &post.preview {
            hay.push('\n');
            hay.push_str(&lp.title);
            hay.push('\n');
            hay.push_str(&lp.desc);
        }

        match self.kind {
            TgRuleKind::Keyword => fold_text(&hay).contains(&fold_text(pat)),
            TgRuleKind::Regex => {
                let mut full = hay;
                for l in &post.links {
                    full.push('\n');
                    full.push_str(l);
                }
                for b in &post.buttons {
                    full.push('\n');
                    full.push_str(&b.url);
                }
                RegexBuilder::new(pat)
                    .case_insensitive(true)
                    .size_limit(256 * 1024)
                    .build()
                    .map(|re| re.is_match(&full))
                    .unwrap_or(false)
            }
            TgRuleKind::Domain => {
                let d = pat.to_ascii_lowercase().trim_start_matches("*.").to_string();
                if d.is_empty() {
                    return false;
                }
                let dot_d = format!(".{}", d);
                link_domains(post)
                    .into_iter()
                    .any(|host| host == d || host.ends_with(&dot_d))
            }
        }
    }
}

/// Score-based ad heuristic matching mobile `TGFilter.heuristic` (>= 3 points = ad).
pub fn heuristic(post: &TgPost) -> TgVerdict {
    if post.is_service {
        return TgVerdict::pass();
    }
    let lower = fold_text(&post.text);
    let mut score = 0i32;
    let mut why: Vec<String> = Vec::new();

    if let Some(tag) = AD_TAGS.iter().find(|t| lower.contains(&fold_text(t))) {
        score += 3;
        why.push(format!("广告标记 {}", tag));
    }

    let spam_hits: Vec<&str> = SPAM_WORDS
        .iter()
        .copied()
        .filter(|w| lower.contains(*w))
        .collect();
    if spam_hits.len() >= 2 {
        score += 3;
        let preview = spam_hits.iter().take(3).copied().collect::<Vec<_>>().join("/");
        why.push(format!("推广词 {}", preview));
    } else if spam_hits.len() == 1 {
        score += 1;
    }

    let cta = CALL_TO_ACTION.iter().any(|w| lower.contains(*w));
    let own = post.channel.to_ascii_lowercase();
    let external_btns = post
        .buttons
        .iter()
        .filter(|b| !is_own_channel_link(&b.url, &own) && !is_bot_start_link(&b.url))
        .count();
    if external_btns > 0 {
        score += if cta || !spam_hits.is_empty() { 3 } else { 1 };
        why.push(format!("外链按钮 {} 个", external_btns));
    }

    let all_urls: Vec<&str> = post
        .links
        .iter()
        .map(String::as_str)
        .chain(post.buttons.iter().map(|b| b.url.as_str()))
        .collect();
    let has_invites = all_urls
        .iter()
        .any(|u| u.contains("t.me/+") || u.contains("joinchat") || u.contains("t.me/addlist"));
    let has_foreign = post.links.iter().any(|u| !is_own_channel_link(u, &own));
    let stripped = URL_STRIP_RE.replace_all(&post.text, "");
    if post.media.is_empty() && (has_foreign || has_invites) && stripped.trim().chars().count() < 60 {
        score += if cta || has_invites { 3 } else { 2 };
        why.push("纯推广链接".to_string());
    }
    if has_invites && cta {
        score += 1;
    }
    if (lower.contains("置顶") || lower.contains("pinned")) && (has_foreign || external_btns > 0) {
        score += 2;
        why.push("置顶推广".to_string());
    }

    if score >= 3 {
        TgVerdict::block(why.join(" · "))
    } else {
        TgVerdict::pass()
    }
}

pub fn evaluate_post(post: &TgPost, rules: &[TgRule], heuristics: bool, channel_ad_block: bool) -> TgVerdict {
    if let Some(rule) = rules.iter().find(|r| r.matches(post)) {
        return TgVerdict::block(format!("规则 {}：{}", rule.kind.label(), rule.pattern));
    }
    if heuristics && channel_ad_block {
        heuristic(post)
    } else {
        TgVerdict::pass()
    }
}

/// Suggests blocklist rules from a specific post (domains, inline button texts, hashtags, first line).
pub fn suggest_rules(post: &TgPost) -> Vec<TgRule> {
    let mut raw: Vec<TgRule> = Vec::new();
    for dom in link_domains(post) {
        if dom != "t.me" && dom != "telegram.me" && dom != "telegram.dog" {
            raw.push(TgRule {
                id: uuid::Uuid::new_v4().to_string(),
                kind: TgRuleKind::Domain,
                pattern: dom,
                channel: None,
                enabled: true,
            });
        }
    }
    for btn in &post.buttons {
        let t = btn.text.trim();
        if !t.is_empty() {
            raw.push(TgRule {
                id: uuid::Uuid::new_v4().to_string(),
                kind: TgRuleKind::Keyword,
                pattern: t.to_string(),
                channel: None,
                enabled: true,
            });
        }
    }
    for cap in HASHTAG_RE.captures_iter(&post.text).take(4) {
        if let Some(m) = cap.get(1) {
            raw.push(TgRule {
                id: uuid::Uuid::new_v4().to_string(),
                kind: TgRuleKind::Keyword,
                pattern: format!("#{}", m.as_str()),
                channel: None,
                enabled: true,
            });
        }
    }
    if let Some(first_line) = post.text.lines().map(str::trim).find(|l| l.chars().count() >= 4) {
        let snippet: String = first_line.chars().take(16).collect();
        raw.push(TgRule {
            id: uuid::Uuid::new_v4().to_string(),
            kind: TgRuleKind::Keyword,
            pattern: snippet,
            channel: None,
            enabled: true,
        });
    }

    let mut seen = HashSet::new();
    raw.into_iter()
        .filter(|r| seen.insert(format!("{:?}:{}", r.kind, r.pattern.to_ascii_lowercase())))
        .collect()
}
