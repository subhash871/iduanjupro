use super::helpers::str_field;
use super::CoreEngine;
use crate::models::{FavoriteMedia, PluginAccountProfile, WatchProgress};
use crate::plugin_runtime::{clear_plugin_cookies, import_raw_cookies, invoke_idj1, load_plugin_cookies};
use serde_json::{json, Value};

impl CoreEngine {
    // ==================== Generic Plugin Accounts & QR Auth ====================

    pub(super) async fn run_auth_qr_start(&self, pid: &str) -> Result<Value, (String, String)> {
        let (plugin, script, dir) = self.load_plugin_bundle(pid)?;
        let raw = invoke_idj1(
            plugin,
            script,
            dir,
            "authQrStart".into(),
            json!({}),
            self.log_sink(),
        )
        .await?;
        let token = str_field(raw.get("token"));
        let mut qr_img = str_field(raw.get("qrImage"));
        if let Some(idx) = qr_img.find("base64,") {
            qr_img = qr_img[idx + 7..].trim().to_string();
        }
        let qr_url = str_field(raw.get("qrUrl"));
        let expires_in = raw
            .get("expiresIn")
            .and_then(|v| v.as_i64())
            .unwrap_or(180)
            .max(30);
        let extra = raw.get("extra").cloned().unwrap_or(json!({}));
        Ok(json!({
            "pluginId": pid,
            "token": token,
            "qrImageBase64": if qr_img.is_empty() { Value::Null } else { json!(qr_img) },
            "qrUrl": if qr_url.is_empty() { Value::Null } else { json!(qr_url) },
            "expiresIn": expires_in,
            "extra": extra
        }))
    }

    pub(super) async fn run_auth_qr_poll(
        &self,
        pid: &str,
        token: &str,
        extra: Value,
    ) -> Result<Value, (String, String)> {
        let (plugin, script, dir) = self.load_plugin_bundle(pid)?;
        let raw = invoke_idj1(
            plugin,
            script,
            dir,
            "authQrPoll".into(),
            json!({ "token": token, "extra": extra }),
            self.log_sink(),
        )
        .await?;
        let status = str_field(raw.get("status")).to_ascii_lowercase();
        let message = str_field(raw.get("message"));
        let mut profile: Value = Value::Null;
        if status == "confirmed" {
            if let Ok(p) = self.run_account_profile(pid).await {
                profile = p;
            }
        }
        Ok(json!({
            "status": if status.is_empty() { "failed" } else { status.as_str() },
            "message": message,
            "profile": profile
        }))
    }

    pub(super) async fn run_account_profile(&self, pid: &str) -> Result<Value, (String, String)> {
        let (plugin, script, dir) = self.load_plugin_bundle(pid)?;
        let cookie_count = load_plugin_cookies(&dir).len();
        let existing = self.store.read().state.account_profiles.get(pid).cloned();
        let raw = invoke_idj1(
            plugin.clone(),
            script,
            dir,
            "accountProfile".into(),
            json!({}),
            self.log_sink(),
        )
        .await?;
        let logged_in = raw.get("loggedIn").and_then(|v| v.as_bool()).unwrap_or(false);
        let nick_raw = str_field(raw.get("nickname").or_else(|| raw.get("name")));
        let nick = if nick_raw.is_empty() && logged_in {
            format!("{} 用户", plugin.manifest.name)
        } else {
            nick_raw
        };
        if logged_in && !nick.is_empty() {
            let av_raw = str_field(
                raw.get("avatar")
                    .or_else(|| raw.get("avatarUrl"))
                    .or_else(|| raw.get("avatarURL"))
                    .or_else(|| raw.get("pic")),
            );
            let avatar_url = self.proxy_image_if_needed(&plugin, &av_raw, None, None);
            let subtitle = str_field(
                raw.get("subtitle")
                    .or_else(|| raw.get("signature"))
                    .or_else(|| raw.get("bio"))
                    .or_else(|| raw.get("desc")),
            );
            let vip_label = str_field(
                raw.get("vipLabel")
                    .or_else(|| raw.get("badge"))
                    .or_else(|| raw.get("vip")),
            );
            let level = raw.get("level").and_then(|v| v.as_i64()).map(|n| n as i32);
            let playlist_count = raw
                .get("playlistCount")
                .and_then(|v| v.as_u64())
                .map(|n| n as usize)
                .or_else(|| existing.as_ref().and_then(|e| e.playlist_count));
            let prof = PluginAccountProfile {
                id: str_field(
                    raw.get("id")
                        .or_else(|| raw.get("uid"))
                        .or_else(|| raw.get("userId")),
                ),
                nickname: nick,
                avatar_url,
                subtitle,
                vip_label,
                level,
                playlist_count,
                cookie_count,
                last_synced_at_ms: existing.as_ref().and_then(|e| e.last_synced_at_ms),
                last_sync_note: existing
                    .as_ref()
                    .map(|e| e.last_sync_note.clone())
                    .unwrap_or_default(),
            };
            {
                let mut s = self.store.write();
                s.state.account_profiles.insert(pid.to_string(), prof.clone());
                let _ = s.save();
            }
            return Ok(json!({ "loggedIn": true, "profile": prof }));
        }
        {
            let mut s = self.store.write();
            s.state.account_profiles.remove(pid);
            let _ = s.save();
        }
        Ok(json!({ "loggedIn": false, "profile": Value::Null }))
    }

    pub(super) async fn run_import_cookies(
        &self,
        pid: &str,
        url: &str,
        cookies: &str,
    ) -> Result<Value, (String, String)> {
        let (plugin, _script, dir) = self.load_plugin_bundle(pid)?;
        let target_url = if !url.trim().is_empty() {
            url.trim().to_string()
        } else if let Some(ref lu) = plugin.manifest.login_url {
            lu.clone()
        } else if let Some(dom) = plugin.manifest.permissions.http.first() {
            format!("https://{}/", dom.trim_start_matches("*."))
        } else {
            String::new()
        };
        let imported = import_raw_cookies(&dir, &target_url, cookies, &plugin.manifest.permissions.http)
            .map_err(|e| ("E_PARSE".into(), e))?;
        self.push_log(pid, "OK", &format!("已手动导入 {} 条登录 Cookie", imported));

        // Verify login status via plugin's `accountProfile` if supported
        if plugin.manifest.capabilities.iter().any(|c| c == "accountProfile") {
            let prof_res = self.run_account_profile(pid).await?;
            if prof_res.get("loggedIn").and_then(|v| v.as_bool()) == Some(true) {
                return Ok(json!({
                    "ok": true,
                    "imported": imported,
                    "loggedIn": true,
                    "profile": prof_res.get("profile").cloned().unwrap_or(Value::Null)
                }));
            }
            return Ok(json!({
                "ok": true,
                "imported": imported,
                "loggedIn": false,
                "message": "Cookie 已写入，但插件未检测到登录态；请确认复制了完整登录后的 Cookie（含核心会话字段）"
            }));
        }

        // Plugin declares permissions.login without accountProfile: create cookie-session profile
        let prof = PluginAccountProfile {
            id: String::new(),
            nickname: format!("{}（已导入会话）", plugin.manifest.name),
            avatar_url: String::new(),
            subtitle: format!("已导入 {} 条 Cookie", imported),
            cookie_count: imported,
            last_synced_at_ms: Some(chrono::Utc::now().timestamp_millis()),
            last_sync_note: format!("已导入 {} 条 Cookie", imported),
            ..Default::default()
        };
        {
            let mut s = self.store.write();
            s.state.account_profiles.insert(pid.to_string(), prof.clone());
            let _ = s.save();
        }
        Ok(json!({
            "ok": true,
            "imported": imported,
            "loggedIn": true,
            "profile": prof
        }))
    }

    pub(super) async fn run_account_sync(&self, pid: &str) -> Result<Value, (String, String)> {
        fn parse_usize_field(v: Option<&Value>) -> Option<usize> {
            match v? {
                Value::Number(n) => n
                    .as_u64()
                    .or_else(|| n.as_i64().filter(|&x| x >= 0).map(|x| x as u64))
                    .or_else(|| {
                        n.as_f64()
                            .filter(|x| x.is_finite() && *x >= 0.0)
                            .map(|x| x as u64)
                    })
                    .map(|x| x as usize),
                Value::String(s) => s.trim().parse::<usize>().ok(),
                _ => None,
            }
        }
        fn parse_f64_field(v: Option<&Value>) -> Option<f64> {
            match v? {
                Value::Number(n) => n.as_f64().filter(|x| x.is_finite()),
                Value::String(s) => s.trim().parse::<f64>().ok().filter(|x| x.is_finite()),
                _ => None,
            }
        }
        fn parse_i64_field(v: Option<&Value>) -> Option<i64> {
            match v? {
                Value::Number(n) => n
                    .as_i64()
                    .or_else(|| n.as_u64().map(|x| x as i64))
                    .or_else(|| n.as_f64().filter(|x| x.is_finite()).map(|x| x as i64)),
                Value::String(s) => s.trim().parse::<i64>().ok(),
                _ => None,
            }
        }
        let (plugin, script, dir) = self.load_plugin_bundle(pid)?;
        let mut synced_hist = 0usize;
        let mut synced_fav = 0usize;

        if plugin.manifest.capabilities.iter().any(|c| c == "accountHistory") {
            if let Ok(raw) = invoke_idj1(
                plugin.clone(),
                script.clone(),
                dir.clone(),
                "accountHistory".into(),
                json!({ "page": 1 }),
                self.log_sink(),
            )
            .await
            {
                if let Some(arr) = raw.get("items").and_then(|v| v.as_array()) {
                    // Build entries and proxy image URLs BEFORE acquiring `self.store.write()`
                    // to avoid lock contention or re-entrant lock ordering hazards.
                    let total = arr.len().min(200);
                    let mut incoming_entries: Vec<(String, WatchProgress)> = Vec::new();
                    for (idx, it) in arr.iter().take(200).enumerate() {
                        let sid_raw = str_field(it.get("seriesId").or_else(|| it.get("id")));
                        let title = str_field(it.get("title"));
                        if sid_raw.is_empty() {
                            continue;
                        }
                        let full_sid = format!("{}:{}", pid, sid_raw);
                        let cover =
                            self.proxy_image_if_needed(&plugin, &str_field(it.get("cover")), None, None);
                        let ep = parse_usize_field(
                            it.get("episodeNumber")
                                .or_else(|| it.get("episode"))
                                .or_else(|| it.get("ep")),
                        )
                        .unwrap_or(1)
                        .max(1);
                        let sec = (parse_f64_field(it.get("positionMs")).unwrap_or(0.0) / 1000.0).max(0.0);
                        let dur = (parse_f64_field(it.get("durationMs")).unwrap_or(0.0) / 1000.0).max(0.0);
                        let raw_upd = parse_i64_field(it.get("updatedAtMs")).unwrap_or(0);
                        let upd = if raw_upd > 1_000_000_000_000 {
                            raw_upd
                        } else if raw_upd > 1_000_000_000 {
                            raw_upd * 1000
                        } else if raw_upd > 0 {
                            raw_upd
                        } else {
                            (total.min(999).saturating_sub(idx)).max(1) as i64
                        };
                        let entry = WatchProgress {
                            sid: full_sid,
                            plugin_id: pid.to_string(),
                            title: if title.is_empty() { sid_raw.clone() } else { title },
                            cover,
                            ep_index: ep.saturating_sub(1),
                            ep,
                            sec,
                            dur,
                            updated_at_ms: upd,
                            ep_title: Some(format!("第{}集", ep)),
                            ep_group: None,
                        };
                        incoming_entries.push((sid_raw, entry));
                    }
                    let mut s = self.store.write();
                    for (sid_raw, mut entry) in incoming_entries {
                        if let Some(ex) = s.state.history.iter_mut().find(|h| h.sid == entry.sid) {
                            let incoming_title_placeholder =
                                entry.title.trim().is_empty() || entry.title.trim() == sid_raw;
                            let existing_title_placeholder =
                                ex.title.trim().is_empty() || ex.title.trim() == sid_raw;
                            let incoming_wins = if (1..=999).contains(&ex.updated_at_ms)
                                && (1..=999).contains(&entry.updated_at_ms)
                            {
                                true
                            } else {
                                entry.updated_at_ms >= ex.updated_at_ms
                            };
                            if incoming_wins {
                                if incoming_title_placeholder && !existing_title_placeholder {
                                    entry.title = ex.title.clone();
                                }
                                if entry.cover.trim().is_empty() && !ex.cover.trim().is_empty() {
                                    entry.cover = ex.cover.clone();
                                }
                                *ex = entry;
                            } else {
                                if existing_title_placeholder && !incoming_title_placeholder {
                                    ex.title = entry.title;
                                }
                                if ex.cover.trim().is_empty() && !entry.cover.trim().is_empty() {
                                    ex.cover = entry.cover;
                                }
                            }
                        } else {
                            s.state.history.push(entry);
                        }
                        synced_hist += 1;
                    }
                    s.state
                        .history
                        .sort_by(|a, b| b.updated_at_ms.cmp(&a.updated_at_ms));
                    s.state.history.truncate(200);
                    let _ = s.save();
                }
            }
        }

        if plugin
            .manifest
            .capabilities
            .iter()
            .any(|c| c == "accountFavorites")
        {
            if let Ok(raw) = invoke_idj1(
                plugin.clone(),
                script,
                dir,
                "accountFavorites".into(),
                json!({ "page": 1 }),
                self.log_sink(),
            )
            .await
            {
                if let Some(arr) = raw.get("items").and_then(|v| v.as_array()) {
                    let fav_total = arr.len().min(200);
                    let mut incoming_favs: Vec<FavoriteMedia> = Vec::new();
                    for (idx, it) in arr.iter().take(200).enumerate() {
                        let sid_raw = str_field(it.get("id").or_else(|| it.get("seriesId")));
                        let title = str_field(it.get("title"));
                        if sid_raw.is_empty() || title.is_empty() {
                            continue;
                        }
                        let full_sid = format!("{}:{}", pid, sid_raw);
                        let cover =
                            self.proxy_image_if_needed(&plugin, &str_field(it.get("cover")), None, None);
                        let raw_upd = it.get("updatedAtMs").and_then(|v| v.as_i64()).unwrap_or(0);
                        let upd = if raw_upd > 1_000_000_000_000 {
                            raw_upd
                        } else if raw_upd > 1_000_000_000 {
                            raw_upd * 1000
                        } else if raw_upd > 0 {
                            raw_upd
                        } else {
                            (fav_total.min(999).saturating_sub(idx)).max(1) as i64
                        };
                        incoming_favs.push(FavoriteMedia {
                            sid: full_sid,
                            plugin_id: pid.to_string(),
                            title,
                            cover,
                            updated_at_ms: upd,
                        });
                    }
                    let mut s = self.store.write();
                    for fav in incoming_favs.into_iter().rev() {
                        if let Some(ex) = s.state.favorites.iter_mut().find(|f| f.sid == fav.sid) {
                            if ex.cover.trim().is_empty() && !fav.cover.trim().is_empty() {
                                ex.cover = fav.cover;
                            }
                        } else {
                            s.state.favorites.insert(0, fav);
                        }
                        synced_fav += 1;
                    }
                    let _ = s.save();
                }
            }
        }
        let mut synced_playlists = 0usize;
        if plugin
            .manifest
            .capabilities
            .iter()
            .any(|c| c == "accountPlaylists")
        {
            if let Ok((_, script_p, dir_p)) = self.load_plugin_bundle(pid) {
                if let Ok(raw) = invoke_idj1(
                    plugin.clone(),
                    script_p,
                    dir_p,
                    "accountPlaylists".into(),
                    json!({}),
                    self.log_sink(),
                )
                .await
                {
                    let arr = raw
                        .get("items")
                        .and_then(|v| v.as_array())
                        .or_else(|| raw.as_array());
                    if let Some(list) = arr {
                        synced_playlists = list.len();
                    }
                }
            }
        }
        let now_ms = chrono::Utc::now().timestamp_millis();
        let mut note_parts: Vec<String> = Vec::new();
        if synced_hist > 0 {
            note_parts.push(format!("历史 {} 条", synced_hist));
        }
        if synced_fav > 0 {
            note_parts.push(format!("收藏 {} 条", synced_fav));
        }
        if synced_playlists > 0 {
            note_parts.push(format!("云歌单 {} 个", synced_playlists));
        }
        let note = if note_parts.is_empty() {
            "云端数据已是最新".to_string()
        } else {
            format!("已同步 {}", note_parts.join(" · "))
        };
        {
            let mut s = self.store.write();
            if let Some(prof) = s.state.account_profiles.get_mut(pid) {
                prof.last_synced_at_ms = Some(now_ms);
                prof.last_sync_note = note.clone();
                if synced_playlists > 0 {
                    prof.playlist_count = Some(synced_playlists);
                }
            }
            let _ = s.save();
        }
        Ok(json!({
            "historySynced": synced_hist,
            "favoritesSynced": synced_fav,
            "playlistsSynced": synced_playlists,
            "note": note
        }))
    }

    pub(super) async fn run_account_report_progress(
        &self,
        pid: &str,
        arg: Value,
    ) -> Result<Value, (String, String)> {
        if !self.store.read().state.account_profiles.contains_key(pid) {
            return Ok(json!({ "skipped": true }));
        }
        let (plugin, script, dir) = self.load_plugin_bundle(pid)?;
        if !plugin
            .manifest
            .capabilities
            .iter()
            .any(|c| c == "accountReportProgress")
        {
            return Ok(json!({ "skipped": true }));
        }
        let ep_num = arg
            .get("episodeNumber")
            .and_then(|v| v.as_u64().or_else(|| v.as_str().and_then(|s| s.parse().ok())))
            .unwrap_or(0);
        let sink = self.log_sink();
        match invoke_idj1(
            plugin,
            script,
            dir,
            "accountReportProgress".into(),
            arg,
            sink.clone(),
        )
        .await
        {
            Ok(val) => {
                let ok = val.get("ok").and_then(|v| v.as_bool()).unwrap_or(false);
                let msg = str_field(val.get("message"));
                let note = if ok {
                    if msg.is_empty() && ep_num > 0 {
                        format!("已同步第 {} 集", ep_num)
                    } else {
                        msg.clone()
                    }
                } else if !msg.is_empty() {
                    format!("同步未生效（{}）", msg)
                } else {
                    String::new()
                };
                if !ok {
                    (sink)(
                        pid,
                        "WARN",
                        &format!(
                            "上报播放进度未生效：{}",
                            if msg.is_empty() { "ok=false" } else { msg.as_str() }
                        ),
                    );
                }
                if !note.is_empty() {
                    let now_ms = chrono::Utc::now().timestamp_millis();
                    let mut s = self.store.write();
                    if let Some(prof) = s.state.account_profiles.get_mut(pid) {
                        prof.last_sync_note = note.clone();
                        if ok {
                            prof.last_synced_at_ms = Some(now_ms);
                        }
                    }
                    let _ = s.save();
                }
                Ok(json!({ "ok": ok, "message": msg, "note": note }))
            }
            Err((code, err)) => {
                (sink)(pid, "WARN", &format!("上报播放进度失败：{} {}", code, err));
                Ok(json!({ "ok": false, "code": code, "message": err }))
            }
        }
    }

    pub(super) async fn run_account_set_favorite(
        &self,
        pid: &str,
        arg: Value,
    ) -> Result<Value, (String, String)> {
        if !self.store.read().state.account_profiles.contains_key(pid) {
            return Ok(json!({ "skipped": true }));
        }
        let (plugin, script, dir) = self.load_plugin_bundle(pid)?;
        if !plugin
            .manifest
            .capabilities
            .iter()
            .any(|c| c == "accountSetFavorite")
        {
            return Ok(json!({ "skipped": true }));
        }
        let _ = invoke_idj1(
            plugin,
            script,
            dir,
            "accountSetFavorite".into(),
            arg,
            self.log_sink(),
        )
        .await;
        Ok(json!({ "ok": true }))
    }

    pub(super) async fn run_account_logout(&self, pid: &str) -> Result<Value, (String, String)> {
        if let Ok((plugin, script, dir)) = self.load_plugin_bundle(pid) {
            if plugin.manifest.capabilities.iter().any(|c| c == "accountLogout") {
                let _ = invoke_idj1(
                    plugin,
                    script,
                    dir.clone(),
                    "accountLogout".into(),
                    json!({}),
                    self.log_sink(),
                )
                .await;
            }
            clear_plugin_cookies(&dir);
        }
        let mut s = self.store.write();
        s.state.account_profiles.remove(pid);
        s.save().map_err(|e| ("E_INTERNAL".into(), e))?;
        Ok(json!(true))
    }
}
