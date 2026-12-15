use super::CoreEngine;
use crate::telegram::filter::{evaluate_post, suggest_rules};
use crate::telegram::models::{TgChannel, TgChannelPage, TgDeepLink, TgPost, TgRule, TgRuleKind};
use crate::telegram::web::{
    fetch_web_channel_page, fetch_web_single_post, normalize_tg_base_url, TgWebError,
};
use futures_util::stream::{self, StreamExt};
use serde_json::{json, Value};
use std::collections::HashMap;
use std::path::PathBuf;
use std::time::Duration;

struct ChannelLoadFailure {
    message: String,
    preview_reason: Option<String>,
    landing: Option<Box<TgChannel>>,
}

impl CoreEngine {
    pub(crate) async fn dispatch_telegram(&self, method: &str, p: Value) -> Result<Value, (String, String)> {
        let str_p = |k: &str| -> String { p.get(k).and_then(Value::as_str).unwrap_or("").trim().to_string() };

        match method {
            "tg.state" => {
                let s = self.store.read();
                Ok(json!({
                    "channels": s.state.tg_channels,
                    "rules": s.state.tg_rules,
                    "filterMode": s.state.tg_filter_mode,
                    "heuristics": s.state.tg_heuristics,
                    "baseUrl": s.state.tg_base_url,
                    "auth": self.tg.status(),
                }))
            }

            "tg.link.parse" => {
                let raw = {
                    let u = str_p("url");
                    if u.is_empty() {
                        str_p("raw")
                    } else {
                        u
                    }
                };
                Ok(json!(TgDeepLink::parse(&raw)))
            }

            "tg.channel.add" => {
                let raw = {
                    let r = str_p("raw");
                    if r.is_empty() {
                        str_p("username")
                    } else {
                        r
                    }
                };
                if let Some(deep) = TgDeepLink::parse(&raw) {
                    match deep {
                        TgDeepLink::Invite { .. } => {
                            return Err((
                                "E_PARSE".into(),
                                "这是私有邀请链接（t.me/+...），请先登录 TG API 后点击邀请链接直接加入"
                                    .into(),
                            ));
                        }
                        TgDeepLink::Bot { .. } => {
                            return Err(("E_PARSE".into(), "这是机器人链接（?start=），并非公开频道".into()));
                        }
                        TgDeepLink::PrivateChat { .. } => {
                            return Err((
                                "E_PARSE".into(),
                                "这是私有频道帖子链接（t.me/c/...），请登录 TG API 后在「已加入会话」中浏览"
                                    .into(),
                            ));
                        }
                        TgDeepLink::Channel { .. } => {}
                    }
                }
                let username = TgChannel::normalize(&raw).ok_or_else(|| {
                    (
                        "E_PARSE".to_string(),
                        "无效的 Telegram 频道名称或链接（示例：@durov 或 https://t.me/AV16899）".to_string(),
                    )
                })?;
                let is_adult = p.get("isAdult").and_then(Value::as_bool).unwrap_or(false);
                let ad_block = p.get("adBlock").and_then(Value::as_bool).unwrap_or(true);

                {
                    let s = self.store.read();
                    if let Some(existing) = s
                        .state
                        .tg_channels
                        .iter()
                        .find(|c| c.username.eq_ignore_ascii_case(&username))
                    {
                        return Ok(json!({
                            "channel": existing,
                            "channels": s.state.tg_channels,
                            "alreadyExists": true,
                        }));
                    }
                }

                let base_url = self.store.read().state.tg_base_url.clone();
                let mut ch = TgChannel::new(&username);
                ch.is_adult = is_adult;
                ch.ad_block = ad_block;

                // Enrich channel metadata (MTProto-first when logged in, web fallback when logged out)
                let mtproto_ready = self.tg.wait_until_settled(Duration::from_millis(2500)).await;
                let mut fetched_via_mtproto = false;
                if mtproto_ready {
                    if let Ok(page) = self.tg.channel_page(&username, None, None, 15).await {
                        if let Some(info) = page.info {
                            ch.username = info.username;
                            ch.title = info.title;
                            ch.avatar = info.avatar;
                            ch.subscribers = info.subscribers;
                            ch.about = info.about;
                        }
                        fetched_via_mtproto = true;
                    }
                }
                if !fetched_via_mtproto {
                    match fetch_web_channel_page(&base_url, &username, None, None, Some(&self.proxy)).await {
                        Ok(page) => {
                            if let Some(info) = page.info {
                                ch.username = info.username;
                                ch.title = info.title;
                                ch.avatar = info.avatar;
                                ch.subscribers = info.subscribers;
                                ch.about = info.about;
                            }
                        }
                        Err(TgWebError::PreviewDisabled { reason, landing, .. }) => {
                            ch.preview_unavailable = Some(reason);
                            if let Some(info) = landing {
                                if !info.title.is_empty() {
                                    ch.title = info.title;
                                }
                                if !info.avatar.is_empty() {
                                    ch.avatar = info.avatar;
                                }
                                if !info.subscribers.is_empty() {
                                    ch.subscribers = info.subscribers;
                                }
                                if !info.about.is_empty() {
                                    ch.about = info.about;
                                }
                            }
                        }
                        Err(_) => {
                            // Still allow adding the channel offline / before logging in to MTProto
                        }
                    }
                }

                let mut s = self.store.write();
                if !s
                    .state
                    .tg_channels
                    .iter()
                    .any(|c| c.username.eq_ignore_ascii_case(&ch.username))
                {
                    s.state.tg_channels.insert(0, ch.clone());
                    s.save().map_err(|e| ("E_INTERNAL".into(), e))?;
                }
                Ok(json!({
                    "channel": ch,
                    "channels": s.state.tg_channels,
                    "alreadyExists": false,
                }))
            }

            "tg.channel.remove" => {
                let username = str_p("username");
                let clean = username.trim_start_matches('@');
                let mut s = self.store.write();
                s.state
                    .tg_channels
                    .retain(|c| !c.username.eq_ignore_ascii_case(clean));
                s.save().map_err(|e| ("E_INTERNAL".into(), e))?;
                Ok(json!({ "channels": s.state.tg_channels }))
            }

            "tg.channel.update" => {
                let username = str_p("username");
                let clean = username.trim_start_matches('@');
                let mut s = self.store.write();
                let ch = s
                    .state
                    .tg_channels
                    .iter_mut()
                    .find(|c| c.username.eq_ignore_ascii_case(clean))
                    .ok_or_else(|| ("E_NOT_FOUND".to_string(), format!("未找到频道 @{}", clean)))?;
                if let Some(title) = p.get("title").and_then(Value::as_str) {
                    ch.title = title.trim().to_string();
                }
                if let Some(adult) = p.get("isAdult").and_then(Value::as_bool) {
                    ch.is_adult = adult;
                }
                if let Some(ab) = p.get("adBlock").and_then(Value::as_bool) {
                    ch.ad_block = ab;
                }
                let updated = ch.clone();
                s.save().map_err(|e| ("E_INTERNAL".into(), e))?;
                Ok(json!({
                    "channel": updated,
                    "channels": s.state.tg_channels,
                }))
            }

            "tg.feed.load" => self.handle_tg_feed_load(&p).await,
            "tg.search" => self.handle_tg_search(&p).await,

            "tg.post.resolve" => {
                let channel = str_p("channel");
                let msg_id = p.get("msgId").and_then(Value::as_i64).unwrap_or(0) as i32;
                if channel.is_empty() || msg_id <= 0 {
                    return Err(("E_PARSE".into(), "缺少有效的 channel 或 msgId".into()));
                }
                let mtproto_ready = self.tg.wait_until_settled(Duration::from_millis(3500)).await;
                if mtproto_ready {
                    let post = self
                        .tg
                        .resolve_post(&channel, msg_id)
                        .await
                        .map_err(|e| ("E_TG_MTPROTO".to_string(), e))?;
                    return Ok(json!({ "post": post, "source": "mtproto" }));
                }
                let base_url = self.store.read().state.tg_base_url.clone();
                let post = fetch_web_single_post(&base_url, &channel, msg_id, Some(&self.proxy))
                    .await
                    .map_err(|e| ("E_TG_WEB".to_string(), e.message()))?
                    .ok_or_else(|| ("E_NOT_FOUND".to_string(), "未找到该帖子或已被删除".to_string()))?;
                let has_playable = post.media.iter().any(|m| m.video.is_some());
                if !has_playable {
                    return Err((
                        "E_TG_LARGE_VIDEO".into(),
                        "该视频超过 20MB，网页预览不提供直链。请点击顶部「TG API 登录」登录账号后，即可在应用内直接原画播放！"
                            .into(),
                    ));
                }
                Ok(json!({ "post": post, "source": "web" }))
            }

            "tg.rule.add" => {
                let pattern = str_p("pattern");
                if pattern.is_empty() {
                    return Err(("E_PARSE".into(), "屏蔽规则内容不能为空".into()));
                }
                let kind = match str_p("kind").to_ascii_lowercase().as_str() {
                    "regex" => TgRuleKind::Regex,
                    "domain" => TgRuleKind::Domain,
                    _ => TgRuleKind::Keyword,
                };
                if kind == TgRuleKind::Regex {
                    regex::RegexBuilder::new(&pattern)
                        .case_insensitive(true)
                        .size_limit(256 * 1024)
                        .build()
                        .map_err(|e| ("E_PARSE".to_string(), format!("正则表达式语法错误：{}", e)))?;
                }
                let channel = {
                    let c = str_p("channel");
                    let clean = c.trim_start_matches('@').trim();
                    if clean.is_empty() {
                        None
                    } else {
                        Some(clean.to_ascii_lowercase())
                    }
                };
                let rule = TgRule {
                    id: uuid::Uuid::new_v4().to_string(),
                    kind,
                    pattern,
                    channel,
                    enabled: true,
                };
                let mut s = self.store.write();
                if !s.state.tg_rules.iter().any(|r| {
                    r.kind == rule.kind
                        && r.pattern.eq_ignore_ascii_case(&rule.pattern)
                        && r.channel == rule.channel
                }) {
                    s.state.tg_rules.insert(0, rule.clone());
                    s.save().map_err(|e| ("E_INTERNAL".into(), e))?;
                }
                Ok(json!({ "rule": rule, "rules": s.state.tg_rules }))
            }

            "tg.rule.remove" => {
                let id = str_p("id");
                let mut s = self.store.write();
                s.state.tg_rules.retain(|r| r.id != id);
                s.save().map_err(|e| ("E_INTERNAL".into(), e))?;
                Ok(json!({ "rules": s.state.tg_rules }))
            }

            "tg.rule.toggle" => {
                let id = str_p("id");
                let enabled_opt = p.get("enabled").and_then(Value::as_bool);
                let mut s = self.store.write();
                if let Some(r) = s.state.tg_rules.iter_mut().find(|r| r.id == id) {
                    r.enabled = enabled_opt.unwrap_or(!r.enabled);
                    s.save().map_err(|e| ("E_INTERNAL".into(), e))?;
                }
                Ok(json!({ "rules": s.state.tg_rules }))
            }

            "tg.rule.suggest" => {
                let post: TgPost = serde_json::from_value(p.get("post").cloned().unwrap_or(Value::Null))
                    .map_err(|e| ("E_PARSE".to_string(), format!("无效的帖子对象：{}", e)))?;
                Ok(json!({ "suggestions": suggest_rules(&post) }))
            }

            "tg.filter.config" => {
                let mut next_base: Option<String> = None;
                if let Some(b) = p.get("baseUrl").and_then(Value::as_str) {
                    next_base = Some(normalize_tg_base_url(b).map_err(|e| ("E_PARSE".to_string(), e))?);
                }
                let mut s = self.store.write();
                if let Some(mode) = p.get("filterMode").and_then(Value::as_str) {
                    let m = mode.trim().to_ascii_lowercase();
                    if m == "hide" || m == "fold" {
                        s.state.tg_filter_mode = m;
                    }
                }
                if let Some(h) = p.get("heuristics").and_then(Value::as_bool) {
                    s.state.tg_heuristics = h;
                }
                if let Some(b) = next_base {
                    s.state.tg_base_url = b;
                }
                s.save().map_err(|e| ("E_INTERNAL".into(), e))?;
                Ok(json!({
                    "filterMode": s.state.tg_filter_mode,
                    "heuristics": s.state.tg_heuristics,
                    "baseUrl": s.state.tg_base_url,
                }))
            }

            // -------- MTProto Auth & Private Chats / Bots / Invites --------
            "tg.auth.status" => Ok(json!(self.tg.status())),
            "tg.auth.save_creds" => {
                let api_id = str_p("apiId");
                let api_hash = str_p("apiHash");
                let socks = str_p("socksProxy");
                let st = self
                    .tg
                    .save_credentials(&api_id, &api_hash, &socks)
                    .map_err(|e| ("E_PARSE".to_string(), e))?;
                Ok(json!(st))
            }
            "tg.auth.clear_creds" => {
                let st = self
                    .tg
                    .clear_credentials()
                    .await
                    .map_err(|e| ("E_TG_AUTH".to_string(), e))?;
                Ok(json!(st))
            }
            "tg.auth.start" => {
                let st = self.tg.start().await.map_err(|e| ("E_TG_AUTH".to_string(), e))?;
                Ok(json!(st))
            }
            "tg.auth.phone" => {
                let phone = str_p("phone");
                let st = self
                    .tg
                    .send_phone(&phone)
                    .await
                    .map_err(|e| ("E_TG_AUTH".to_string(), e))?;
                Ok(json!(st))
            }
            "tg.auth.code" => {
                let code = str_p("code");
                let st = self
                    .tg
                    .send_code(&code)
                    .await
                    .map_err(|e| ("E_TG_AUTH".to_string(), e))?;
                Ok(json!(st))
            }
            "tg.auth.password" => {
                let pw = p.get("password").and_then(Value::as_str).unwrap_or("");
                let st = self
                    .tg
                    .send_password(pw)
                    .await
                    .map_err(|e| ("E_TG_AUTH".to_string(), e))?;
                Ok(json!(st))
            }
            "tg.auth.logout" => {
                let st = self
                    .tg
                    .log_out()
                    .await
                    .map_err(|e| ("E_TG_AUTH".to_string(), e))?;
                Ok(json!(st))
            }
            "tg.auth.reset" => {
                let st = self
                    .tg
                    .reset_session()
                    .map_err(|e| ("E_TG_AUTH".to_string(), e))?;
                Ok(json!(st))
            }
            "tg.auth.sensitive" => {
                let enabled = p.get("enabled").and_then(Value::as_bool).unwrap_or(true);
                let st = self
                    .tg
                    .set_sensitive_content(enabled)
                    .await
                    .map_err(|e| ("E_TG_AUTH".to_string(), e))?;
                Ok(json!(st))
            }
            "tg.chats.list" => {
                let limit = p.get("limit").and_then(Value::as_u64).unwrap_or(150) as usize;
                let chats = self
                    .tg
                    .list_dialogs(limit)
                    .await
                    .map_err(|e| ("E_TG_MTPROTO".to_string(), e))?;
                Ok(json!({ "chats": chats }))
            }
            "tg.chat.history" => {
                let chat_id = p
                    .get("chatId")
                    .and_then(Value::as_i64)
                    .ok_or_else(|| ("E_PARSE".to_string(), "缺少 chatId".to_string()))?;
                let before = p
                    .get("before")
                    .and_then(Value::as_i64)
                    .map(|v| v as i32)
                    .filter(|&v| v > 0);
                let query = str_p("query");
                let page = self
                    .tg
                    .chat_history(
                        chat_id,
                        before,
                        if query.is_empty() { None } else { Some(&query) },
                        30,
                    )
                    .await
                    .map_err(|e| ("E_TG_MTPROTO".to_string(), e))?;
                let (posts, blocked_count) = self.apply_tg_post_filters(page.posts, true);
                Ok(json!({
                    "info": page.info,
                    "posts": posts,
                    "before": page.before,
                    "blockedCount": blocked_count,
                    "source": page.source,
                }))
            }
            "tg.bot.start" => {
                let bot = str_p("bot");
                let payload = str_p("payload");
                if bot.is_empty() {
                    return Err(("E_PARSE".into(), "缺少机器人用户名".into()));
                }
                let posts = self
                    .tg
                    .start_bot(&bot, &payload)
                    .await
                    .map_err(|e| ("E_TG_MTPROTO".to_string(), e))?;
                Ok(json!({ "posts": posts }))
            }
            "tg.invite.check" => {
                let url = str_p("url");
                let info = self
                    .tg
                    .check_invite(&url)
                    .await
                    .map_err(|e| ("E_TG_MTPROTO".to_string(), e))?;
                Ok(json!(info))
            }
            "tg.invite.join" => {
                let url = str_p("url");
                let chat = self
                    .tg
                    .join_invite(&url)
                    .await
                    .map_err(|e| ("E_TG_MTPROTO".to_string(), e))?;
                Ok(json!(chat))
            }
            "tg.media.download" => {
                let url = str_p("url");
                if url.is_empty() {
                    return Err(("E_PARSE".into(), "下载链接不能为空".into()));
                }
                let dest_raw = str_p("destPath");
                let file_name = {
                    let raw_fn = str_p("fileName");
                    sanitize_download_filename(&raw_fn, &url)
                };
                let dest_path = if !dest_raw.is_empty() {
                    PathBuf::from(dest_raw)
                } else {
                    default_downloads_path(&file_name)
                };
                let saved = self
                    .tg
                    .download_media_to_path(&url, &dest_path)
                    .await
                    .map_err(|e| ("E_DOWNLOAD".to_string(), e))?;
                self.push_log("telegram", "OK", &format!("已下载 Telegram 媒体至 {}", saved));
                Ok(json!({ "path": saved }))
            }

            _ => Err(("E_UNSUPPORTED".into(), format!("未知 Telegram 接口：{}", method))),
        }
    }

    fn apply_tg_post_filters(&self, posts: Vec<TgPost>, default_ad_block: bool) -> (Vec<TgPost>, usize) {
        let (rules, heuristics, mode, ch_map) = {
            let s = self.store.read();
            let map: HashMap<String, bool> = s
                .state
                .tg_channels
                .iter()
                .map(|c| (c.username.to_ascii_lowercase(), c.ad_block))
                .collect();
            (
                s.state.tg_rules.clone(),
                s.state.tg_heuristics,
                s.state.tg_filter_mode.clone(),
                map,
            )
        };
        let hide_mode = mode == "hide";
        let mut blocked_count = 0usize;
        let mut out = Vec::with_capacity(posts.len());
        for mut post in posts {
            let ad_block = ch_map
                .get(&post.channel.to_ascii_lowercase())
                .copied()
                .unwrap_or(default_ad_block);
            let verdict = evaluate_post(&post, &rules, heuristics, ad_block);
            if verdict.blocked {
                blocked_count += 1;
                if hide_mode {
                    continue;
                }
                post.blocked_reason = Some(verdict.reason);
            } else {
                post.blocked_reason = None;
            }
            out.push(post);
        }
        (out, blocked_count)
    }

    /// Loads one channel (MTProto-first when logged in, falling back to `t.me/s/` web preview when logged out
    /// or on non-restriction transient errors when `preview_unavailable.is_none()`).
    async fn load_single_channel_page(
        &self,
        username: &str,
        before: Option<i32>,
        query: Option<&str>,
        mtproto_ready: bool,
        base_url: &str,
        prev_unavailable: Option<&str>,
    ) -> Result<TgChannelPage, Box<ChannelLoadFailure>> {
        if mtproto_ready {
            match self.tg.channel_page(username, before, query, 28).await {
                Ok(page) => return Ok(page),
                Err(mt_err) => {
                    // Only attempt web fallback if channel isn't already known to have web preview disabled
                    if prev_unavailable.is_none() {
                        if let Ok(web_page) =
                            fetch_web_channel_page(base_url, username, before, query, Some(&self.proxy)).await
                        {
                            return Ok(web_page);
                        }
                    }
                    return Err(Box::new(ChannelLoadFailure {
                        message: mt_err,
                        preview_reason: None,
                        landing: None,
                    }));
                }
            }
        }

        match fetch_web_channel_page(base_url, username, before, query, Some(&self.proxy)).await {
            Ok(page) => Ok(page),
            Err(TgWebError::PreviewDisabled { reason, landing, .. }) => {
                let msg = format!(
                    "@{} 网页预览受限（{}），请点击右上角「TG API 登录」后直接浏览",
                    username, reason
                );
                Err(Box::new(ChannelLoadFailure {
                    message: msg,
                    preview_reason: Some(reason),
                    landing,
                }))
            }
            Err(e) => Err(Box::new(ChannelLoadFailure {
                message: e.message(),
                preview_reason: None,
                landing: None,
            })),
        }
    }

    async fn handle_tg_feed_load(&self, p: &Value) -> Result<Value, (String, String)> {
        let single_channel = p
            .get("channel")
            .and_then(Value::as_str)
            .unwrap_or("")
            .trim()
            .trim_start_matches('@')
            .to_string();
        let single_before = p
            .get("before")
            .and_then(Value::as_i64)
            .map(|v| v as i32)
            .filter(|&v| v > 0);
        let cursors_in: HashMap<String, i32> = p
            .get("cursors")
            .and_then(Value::as_object)
            .map(|obj| {
                obj.iter()
                    .filter_map(|(k, v)| {
                        let b = v.as_i64()? as i32;
                        (b > 0).then(|| (k.to_ascii_lowercase(), b))
                    })
                    .collect()
            })
            .unwrap_or_default();

        let mtproto_ready = self.tg.wait_until_settled(Duration::from_millis(3500)).await;

        let (targets, base_url): (Vec<(String, Option<String>)>, String) = {
            let s = self.store.read();
            let show_adult = s.state.settings.show_adult;
            if !single_channel.is_empty() {
                let prev = s
                    .state
                    .tg_channels
                    .iter()
                    .find(|c| c.username.eq_ignore_ascii_case(&single_channel))
                    .and_then(|c| c.preview_unavailable.clone());
                (vec![(single_channel.clone(), prev)], s.state.tg_base_url.clone())
            } else {
                let list = s
                    .state
                    .tg_channels
                    .iter()
                    .filter(|c| show_adult || !c.is_adult)
                    .map(|c| (c.username.clone(), c.preview_unavailable.clone()))
                    .collect();
                (list, s.state.tg_base_url.clone())
            }
        };

        if targets.is_empty() {
            return Ok(json!({
                "posts": [],
                "cursors": {},
                "channels": self.store.read().state.tg_channels,
                "blockedCount": 0,
                "errors": {},
                "source": if mtproto_ready { "mtproto" } else { "web" },
            }));
        }

        let results: Vec<(String, Result<TgChannelPage, Box<ChannelLoadFailure>>)> =
            stream::iter(targets.into_iter().map(|(uname, prev_unavail)| {
                let before_for_ch = if !single_channel.is_empty() {
                    single_before
                } else {
                    cursors_in.get(&uname.to_ascii_lowercase()).copied()
                };
                let base = base_url.clone();
                async move {
                    let res = self
                        .load_single_channel_page(
                            &uname,
                            before_for_ch,
                            None,
                            mtproto_ready,
                            &base,
                            prev_unavail.as_deref(),
                        )
                        .await;
                    (uname, res)
                }
            }))
            .buffer_unordered(5)
            .collect()
            .await;

        let mut all_posts: Vec<TgPost> = Vec::new();
        let mut next_cursors: HashMap<String, i32> = HashMap::new();
        let mut errors: HashMap<String, String> = HashMap::new();
        let mut preview_info: Option<TgChannel> = None;
        let mut used_source = if mtproto_ready { "mtproto" } else { "web" }.to_string();

        {
            let mut s = self.store.write();
            let mut store_dirty = false;
            for (uname, res) in results {
                match res {
                    Ok(page) => {
                        used_source = page.source.clone();
                        if let Some(b) = page.before {
                            next_cursors.insert(uname.to_ascii_lowercase(), b);
                        }
                        if let Some(info) = page.info {
                            if !single_channel.is_empty() {
                                preview_info = Some(info.clone());
                            }
                            if let Some(sub) = s
                                .state
                                .tg_channels
                                .iter_mut()
                                .find(|c| c.username.eq_ignore_ascii_case(&uname))
                            {
                                if !info.title.is_empty() && sub.title != info.title {
                                    sub.title = info.title;
                                    store_dirty = true;
                                }
                                if !info.avatar.is_empty() && sub.avatar != info.avatar {
                                    sub.avatar = info.avatar;
                                    store_dirty = true;
                                }
                                if !info.subscribers.is_empty() && sub.subscribers != info.subscribers {
                                    sub.subscribers = info.subscribers;
                                    store_dirty = true;
                                }
                                if !info.about.is_empty() && sub.about != info.about {
                                    sub.about = info.about;
                                    store_dirty = true;
                                }
                                if sub.preview_unavailable.is_some() {
                                    sub.preview_unavailable = None;
                                    store_dirty = true;
                                }
                            }
                        }
                        all_posts.extend(page.posts);
                    }
                    Err(fail) => {
                        errors.insert(uname.to_ascii_lowercase(), fail.message);
                        if !single_channel.is_empty() && preview_info.is_none() {
                            preview_info = fail.landing.as_deref().cloned();
                        }
                        if let Some(sub) = s
                            .state
                            .tg_channels
                            .iter_mut()
                            .find(|c| c.username.eq_ignore_ascii_case(&uname))
                        {
                            if let Some(reason) = fail.preview_reason {
                                if sub.preview_unavailable.as_deref() != Some(reason.as_str()) {
                                    sub.preview_unavailable = Some(reason);
                                    store_dirty = true;
                                }
                            }
                            if let Some(info) = fail.landing {
                                if sub.title.is_empty() && !info.title.is_empty() {
                                    sub.title = info.title;
                                    store_dirty = true;
                                }
                                if sub.subscribers.is_empty() && !info.subscribers.is_empty() {
                                    sub.subscribers = info.subscribers;
                                    store_dirty = true;
                                }
                            }
                        }
                    }
                }
            }
            if store_dirty {
                let _ = s.save();
            }
        }

        // If single-channel load failed completely with 0 posts, surface error directly for preview clarity
        if !single_channel.is_empty() && all_posts.is_empty() {
            if let Some(err_msg) = errors.get(&single_channel.to_ascii_lowercase()) {
                return Err(("E_TG_LOAD".to_string(), err_msg.clone()));
            }
        }

        all_posts.sort_by(|a, b| b.date.cmp(&a.date).then_with(|| b.msg_id.cmp(&a.msg_id)));
        let (filtered_posts, blocked_count) = self.apply_tg_post_filters(all_posts, true);

        Ok(json!({
            "info": preview_info,
            "posts": filtered_posts,
            "cursors": next_cursors,
            "before": if !single_channel.is_empty() {
                next_cursors.get(&single_channel.to_ascii_lowercase()).copied()
            } else {
                None
            },
            "channels": self.store.read().state.tg_channels,
            "blockedCount": blocked_count,
            "errors": errors,
            "source": used_source,
        }))
    }

    async fn handle_tg_search(&self, p: &Value) -> Result<Value, (String, String)> {
        let query = p
            .get("query")
            .and_then(Value::as_str)
            .unwrap_or("")
            .trim()
            .to_string();
        if query.is_empty() {
            return Err(("E_PARSE".into(), "搜索关键词不能为空".into()));
        }
        let before = p
            .get("before")
            .and_then(Value::as_i64)
            .map(|v| v as i32)
            .filter(|&v| v > 0);
        if let Some(chat_id) = p.get("chatId").and_then(Value::as_i64) {
            let page = self
                .tg
                .chat_history(chat_id, before, Some(&query), 30)
                .await
                .map_err(|e| ("E_TG_MTPROTO".to_string(), e))?;
            let (posts, blocked_count) = self.apply_tg_post_filters(page.posts, true);
            return Ok(json!({
                "posts": posts,
                "before": page.before,
                "blockedCount": blocked_count,
                "source": page.source,
            }));
        }

        let single_channel = p
            .get("channel")
            .and_then(Value::as_str)
            .unwrap_or("")
            .trim()
            .trim_start_matches('@')
            .to_string();
        let mtproto_ready = self.tg.wait_until_settled(Duration::from_millis(3500)).await;

        let (targets, base_url): (Vec<(String, Option<String>)>, String) = {
            let s = self.store.read();
            let show_adult = s.state.settings.show_adult;
            if !single_channel.is_empty() {
                (vec![(single_channel.clone(), None)], s.state.tg_base_url.clone())
            } else {
                let list = s
                    .state
                    .tg_channels
                    .iter()
                    .filter(|c| show_adult || !c.is_adult)
                    .map(|c| (c.username.clone(), c.preview_unavailable.clone()))
                    .collect();
                (list, s.state.tg_base_url.clone())
            }
        };

        let results: Vec<(String, Result<TgChannelPage, Box<ChannelLoadFailure>>)> =
            stream::iter(targets.into_iter().map(|(uname, prev_unavail)| {
                let q = query.clone();
                let base = base_url.clone();
                let b = if !single_channel.is_empty() { before } else { None };
                async move {
                    let res = self
                        .load_single_channel_page(
                            &uname,
                            b,
                            Some(&q),
                            mtproto_ready,
                            &base,
                            prev_unavail.as_deref(),
                        )
                        .await;
                    (uname, res)
                }
            }))
            .buffer_unordered(4)
            .collect()
            .await;

        let mut all_posts = Vec::new();
        let mut next_before = None;
        let mut used_source = if mtproto_ready { "mtproto" } else { "web" }.to_string();
        for (uname, res) in results {
            if let Ok(page) = res {
                used_source = page.source;
                if !single_channel.is_empty() && uname.eq_ignore_ascii_case(&single_channel) {
                    next_before = page.before;
                }
                all_posts.extend(page.posts);
            }
        }
        all_posts.sort_by(|a, b| b.date.cmp(&a.date).then_with(|| b.msg_id.cmp(&a.msg_id)));
        let (posts, blocked_count) = self.apply_tg_post_filters(all_posts, true);
        Ok(json!({
            "posts": posts,
            "before": next_before,
            "blockedCount": blocked_count,
            "source": used_source,
        }))
    }
}

fn sanitize_download_filename(raw: &str, url: &str) -> String {
    let cleaned: String = raw
        .trim()
        .chars()
        .map(|c| {
            if matches!(c, '/' | '\\' | ':' | '*' | '?' | '"' | '<' | '>' | '|') || c.is_control() {
                '_'
            } else {
                c
            }
        })
        .collect();
    if !cleaned.is_empty() && cleaned != "." && cleaned != ".." {
        return cleaned;
    }
    let ext = if url.contains("/tg/image/") || url.ends_with(".jpg") || url.ends_with(".jpeg") {
        "jpg"
    } else if url.ends_with(".png") {
        "png"
    } else if url.ends_with(".mkv") {
        "mkv"
    } else if url.ends_with(".webm") {
        "webm"
    } else {
        "mp4"
    };
    format!("telegram_{}.{}", chrono::Utc::now().timestamp_millis(), ext)
}

fn default_downloads_path(file_name: &str) -> PathBuf {
    let home = std::env::var_os("HOME")
        .or_else(|| std::env::var_os("USERPROFILE"))
        .map(PathBuf::from)
        .unwrap_or_else(std::env::temp_dir);
    let downloads = home.join("Downloads");
    let candidate = downloads.join(file_name);
    if !candidate.exists() {
        return candidate;
    }
    let (stem, ext) = match file_name.rsplit_once('.') {
        Some((s, e)) => (s, format!(".{}", e)),
        None => (file_name, String::new()),
    };
    for i in 1..1000 {
        let alt = downloads.join(format!("{} ({}){}", stem, i, ext));
        if !alt.exists() {
            return alt;
        }
    }
    downloads.join(format!(
        "{}_{}{}",
        stem,
        chrono::Utc::now().timestamp_millis(),
        ext
    ))
}
