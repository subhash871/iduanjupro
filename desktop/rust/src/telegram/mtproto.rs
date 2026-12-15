use super::models::{TdAuthStatus, TdChat, TdInviteInfo, TgChannel, TgChannelPage, TgDeepLink, TgPost};
use super::mtproto_media::{
    download_image_bytes, map_messages_to_posts, open_mtproto_video_stream, MtprotoImageTicket,
    MtprotoMediaRegistry,
};
use super::session::{JsonFileSession, MtprotoCredentials, SESSION_FILE_NAME};
use crate::plugin_runtime::LogSink;
use crate::proxy::{TgMediaHandler, TgVideoStreamMeta};
use axum::http::StatusCode;
use bytes::Bytes;
use grammers_client::client::{LoginToken, PasswordToken};
use grammers_client::peer::{Peer, User};
use grammers_client::{tl, Client, InvocationError, SignInError};
use grammers_mtsender::{ConnectionParams, SenderPool};
use grammers_session::types::{PeerId, PeerInfo, PeerRef};
use grammers_session::Session;
use parking_lot::{Mutex, RwLock};
use std::collections::HashMap;
use std::future::Future;
use std::path::{Path, PathBuf};
use std::pin::Pin;
use std::sync::Arc;
use std::time::{Duration, Instant};
use tokio::sync::Notify;
use tokio::task::AbortHandle;

struct RuntimeHandles {
    client: Client,
    session: Arc<JsonFileSession>,
    runner_abort: AbortHandle,
    updates_abort: AbortHandle,
}

impl RuntimeHandles {
    fn abort(&self) {
        self.client.disconnect();
        self.runner_abort.abort();
        self.updates_abort.abort();
    }
}

pub struct TgMtprotoManager {
    data_dir: PathBuf,
    status: RwLock<TdAuthStatus>,
    runtime: RwLock<Option<RuntimeHandles>>,
    login_token: Mutex<Option<LoginToken>>,
    password_token: Mutex<Option<PasswordToken>>,
    username_cache: RwLock<HashMap<String, PeerRef>>,
    settled_notify: Notify,
    pub registry: Arc<MtprotoMediaRegistry>,
    log_sink: Option<LogSink>,
}

impl TgMtprotoManager {
    pub fn new(data_dir: PathBuf, proxy_port: u16, log_sink: Option<LogSink>) -> Arc<Self> {
        let initial_status = match MtprotoCredentials::load(&data_dir) {
            Some(creds) => TdAuthStatus {
                state: "idle".to_string(),
                label: "凭证已就绪，点击启动或自动恢复登录".to_string(),
                has_credentials: true,
                api_id: creds.api_id.to_string(),
                socks_proxy: creds.socks_proxy,
                ..Default::default()
            },
            None => TdAuthStatus::default(),
        };
        Arc::new(Self {
            data_dir,
            status: RwLock::new(initial_status),
            runtime: RwLock::new(None),
            login_token: Mutex::new(None),
            password_token: Mutex::new(None),
            username_cache: RwLock::new(HashMap::new()),
            settled_notify: Notify::new(),
            registry: Arc::new(MtprotoMediaRegistry::new(proxy_port)),
            log_sink,
        })
    }

    fn log(&self, level: &str, msg: &str) {
        if let Some(sink) = &self.log_sink {
            sink("telegram", level, msg);
        }
    }

    /// Spawns non-blocking session restoration on `CoreEngine::init` if both
    /// `tg_mtproto_creds.json` and `tg_mtproto_session.json` (with an auth key) exist.
    pub fn maybe_auto_restore(self: &Arc<Self>, rt: &tokio::runtime::Runtime) {
        let Some(creds) = MtprotoCredentials::load(&self.data_dir) else {
            return;
        };
        let session_path = self.data_dir.join(SESSION_FILE_NAME);
        if !session_path.exists() {
            return;
        }
        let probe = JsonFileSession::open_or_create(session_path);
        if !probe.has_auth_key() {
            return;
        }
        {
            let mut st = self.status.write();
            st.state = "starting".to_string();
            st.label = "正在恢复 Telegram 登录…".to_string();
            st.has_credentials = true;
            st.api_id = creds.api_id.to_string();
            st.socks_proxy = creds.socks_proxy;
        }
        let mgr = Arc::clone(self);
        rt.spawn(async move {
            match mgr.start().await {
                Ok(st) if st.state == "ready" => {
                    mgr.log("OK", &format!("已自动恢复 Telegram MTProto 会话：{}", st.user));
                }
                Ok(st) => {
                    mgr.log("INFO", &format!("Telegram MTProto 会话状态：{}", st.label));
                }
                Err(e) => {
                    mgr.log("WARN", &format!("自动恢复 Telegram 会话失败：{}", e));
                }
            }
        });
    }

    pub fn status(&self) -> TdAuthStatus {
        self.status.read().clone()
    }

    pub fn is_ready(&self) -> bool {
        self.status.read().state == "ready"
    }

    /// Waits up to `max_wait` if MTProto is currently in `"starting"` state (matching mobile `waitUntilSettled()`).
    pub async fn wait_until_settled(&self, max_wait: Duration) -> bool {
        let deadline = Instant::now() + max_wait;
        loop {
            let st = self.status.read().state.clone();
            if st != "starting" {
                return st == "ready";
            }
            let now = Instant::now();
            if now >= deadline {
                return false;
            }
            let remain = deadline - now;
            let _ = tokio::time::timeout(remain, self.settled_notify.notified()).await;
        }
    }

    fn effective_socks5_proxy(creds: &MtprotoCredentials) -> Option<String> {
        if !creds.socks_proxy.trim().is_empty() {
            return Some(creds.socks_proxy.trim().to_string());
        }
        let global = crate::net_proxy::get_global_proxy();
        let candidate = match global.mode.as_str() {
            "direct" => None,
            "manual" if !global.url.is_empty() => Some(global.url),
            "system" => crate::net_proxy::detect_system_proxy_cached(),
            _ => None,
        }?;
        let low = candidate.trim().to_ascii_lowercase();
        if low.starts_with("socks5://") {
            Some(candidate.trim().to_string())
        } else {
            candidate
                .trim()
                .strip_prefix("socks5h://")
                .map(|rest| format!("socks5://{}", rest))
        }
    }

    fn disconnect_inner(&self) {
        if let Some(prev) = self.runtime.write().take() {
            prev.abort();
        }
        *self.login_token.lock() = None;
        *self.password_token.lock() = None;
        self.username_cache.write().clear();
    }

    pub fn save_credentials(
        &self,
        raw_api_id: &str,
        raw_api_hash: &str,
        raw_socks: &str,
    ) -> Result<TdAuthStatus, String> {
        let creds = MtprotoCredentials::validate_and_new(raw_api_id, raw_api_hash, raw_socks)?;
        creds.save(&self.data_dir)?;
        let mut st = self.status.write();
        st.has_credentials = true;
        st.api_id = creds.api_id.to_string();
        st.socks_proxy = creds.socks_proxy;
        st.error.clear();
        if st.state == "needsCredentials" || st.state == "failed" {
            st.state = "idle".to_string();
            st.label = "凭证已保存，点击「连接并登录」继续".to_string();
        }
        Ok(st.clone())
    }

    pub async fn clear_credentials(&self) -> Result<TdAuthStatus, String> {
        if let Some(client) = self.active_client() {
            let _ = tokio::time::timeout(Duration::from_secs(4), client.sign_out()).await;
        }
        self.disconnect_inner();
        self.registry.clear();
        JsonFileSession::delete_file(&self.data_dir);
        MtprotoCredentials::delete(&self.data_dir);
        let fresh = TdAuthStatus::default();
        *self.status.write() = fresh.clone();
        self.settled_notify.notify_waiters();
        Ok(fresh)
    }

    fn active_client(&self) -> Option<Client> {
        self.runtime.read().as_ref().map(|r| r.client.clone())
    }

    fn active_session(&self) -> Option<Arc<JsonFileSession>> {
        self.runtime.read().as_ref().map(|r| Arc::clone(&r.session))
    }

    pub async fn start(&self) -> Result<TdAuthStatus, String> {
        let Some(creds) = MtprotoCredentials::load(&self.data_dir) else {
            let mut st = self.status.write();
            *st = TdAuthStatus::default();
            self.settled_notify.notify_waiters();
            return Err("请先填写并保存 Telegram api_id 与 api_hash".to_string());
        };

        self.disconnect_inner();
        {
            let mut st = self.status.write();
            st.state = "starting".to_string();
            st.label = "正在连接 Telegram MTProto 服务器…".to_string();
            st.error.clear();
            st.has_credentials = true;
            st.api_id = creds.api_id.to_string();
            st.socks_proxy = creds.socks_proxy.clone();
        }

        let session_path = self.data_dir.join(SESSION_FILE_NAME);
        let session = Arc::new(JsonFileSession::open_or_create(session_path));

        let mut params = ConnectionParams {
            device_model: format!("iDuanJu Desktop ({})", std::env::consts::OS),
            system_version: std::env::consts::ARCH.to_string(),
            app_version: crate::models::APP_VERSION.to_string(),
            system_lang_code: "zh".to_string(),
            lang_code: "zh".to_string(),
            proxy_url: Self::effective_socks5_proxy(&creds),
            ..Default::default()
        };
        if let Some(px) = &params.proxy_url {
            self.log("INFO", &format!("Telegram MTProto 使用 SOCKS5 代理：{}", px));
        } else {
            params.proxy_url = None;
        }

        let pool = SenderPool::with_configuration(Arc::clone(&session), creds.api_id, params);
        let client = Client::new(pool.handle);
        let runner = pool.runner;
        let mut updates_rx = pool.updates;

        let runner_task = tokio::spawn(async move {
            runner.run().await;
        });
        let updates_task = tokio::spawn(async move { while updates_rx.recv().await.is_some() {} });

        *self.runtime.write() = Some(RuntimeHandles {
            client: client.clone(),
            session: Arc::clone(&session),
            runner_abort: runner_task.abort_handle(),
            updates_abort: updates_task.abort_handle(),
        });

        let auth_check = tokio::time::timeout(Duration::from_secs(18), client.is_authorized()).await;
        match auth_check {
            Ok(Ok(true)) => {
                let user_label = match tokio::time::timeout(Duration::from_secs(10), client.get_me()).await {
                    Ok(Ok(u)) => format_user_display(&u),
                    _ => "已授权账号".to_string(),
                };
                let _ = session.flush();
                let (sens_on, sens_can) = self.fetch_sensitive_flags(&client).await;
                let mut st = self.status.write();
                st.state = "ready".to_string();
                st.user = user_label.clone();
                st.label = format!("已登录 {}", user_label);
                st.hint.clear();
                st.error.clear();
                st.sensitive_enabled = sens_on;
                st.sensitive_can_change = sens_can;
                let snap = st.clone();
                drop(st);
                self.settled_notify.notify_waiters();
                Ok(snap)
            }
            Ok(Ok(false)) => {
                let _ = session.flush();
                let mut st = self.status.write();
                st.state = "waitPhone".to_string();
                st.label = "请输入手机号（含国际区号，如 +86138...）".to_string();
                st.user.clear();
                st.error.clear();
                let snap = st.clone();
                drop(st);
                self.settled_notify.notify_waiters();
                Ok(snap)
            }
            Ok(Err(e)) => {
                let msg = format_invocation_err(&e);
                self.fail_state(&msg)
            }
            Err(_) => self.fail_state(
                "连接 Telegram 服务器超时（若所在网络无法直连 Telegram，请在设置或上方填写 socks5://127.0.0.1:7890 代理）",
            ),
        }
    }

    fn fail_state(&self, msg: &str) -> Result<TdAuthStatus, String> {
        let mut st = self.status.write();
        st.state = "failed".to_string();
        st.error = msg.to_string();
        st.label = format!("连接失败：{}", msg);
        drop(st);
        self.settled_notify.notify_waiters();
        Err(msg.to_string())
    }

    pub async fn send_phone(&self, raw_phone: &str) -> Result<TdAuthStatus, String> {
        let phone: String = raw_phone
            .trim()
            .chars()
            .filter(|c| !c.is_whitespace() && *c != '-')
            .collect();
        if phone.len() < 5 {
            return Err("请输入带国际区号的完整手机号（例如 +8613800138000）".to_string());
        }
        let creds = MtprotoCredentials::load(&self.data_dir)
            .ok_or_else(|| "请先保存 api_id 与 api_hash".to_string())?;
        if self.active_client().is_none() {
            self.start().await?;
        }
        let client = self
            .active_client()
            .ok_or_else(|| "MTProto 客户端未启动".to_string())?;

        let token = tokio::time::timeout(
            Duration::from_secs(20),
            client.request_login_code(&phone, &creds.api_hash),
        )
        .await
        .map_err(|_| "发送验证码超时，请检查网络或 SOCKS5 代理".to_string())?
        .map_err(|e| format!("发送验证码失败：{}", format_invocation_err(&e)))?;

        if let Some(sess) = self.active_session() {
            let _ = sess.flush();
        }
        *self.login_token.lock() = Some(token);
        let mut st = self.status.write();
        st.state = "waitCode".to_string();
        st.hint = format!("验证码已发送至 {}", phone);
        st.label = format!("请输入 Telegram 客户端或短信收到的验证码（{}）", phone);
        st.error.clear();
        Ok(st.clone())
    }

    pub async fn send_code(&self, raw_code: &str) -> Result<TdAuthStatus, String> {
        let code: String = raw_code
            .trim()
            .chars()
            .filter(|c| c.is_ascii_alphanumeric())
            .collect();
        if code.is_empty() {
            return Err("请输入收到的登录验证码".to_string());
        }
        let client = self
            .active_client()
            .ok_or_else(|| "登录会话已断开，请重新发送手机号".to_string())?;
        let token_present = self.login_token.lock().is_some();
        if !token_present {
            return Err("登录令牌已失效，请重新发送验证码".to_string());
        }

        // Borrow token only to extract fields? `Client::sign_in` takes `&LoginToken`, so move it out temporarily
        let login_tok = self
            .login_token
            .lock()
            .take()
            .ok_or_else(|| "登录令牌已失效，请重新发送验证码".to_string())?;

        let res = tokio::time::timeout(Duration::from_secs(20), client.sign_in(&login_tok, &code))
            .await
            .map_err(|_| {
                *self.login_token.lock() = Some(login_tok);
                "验证登录码超时，请重试".to_string()
            });

        // Note: if timeout didn't happen, `login_tok` is still available in outer scope only if we don't move it into closure!
        // Let's handle timeout cleanly without closure move.
        let sign_res = res?;
        match sign_res {
            Ok(user) => self.finish_authorized_login(&client, &user).await,
            Err(SignInError::PasswordRequired(pw_tok)) => {
                let hint = pw_tok.hint().unwrap_or("").trim().to_string();
                *self.password_token.lock() = Some(pw_tok);
                let mut st = self.status.write();
                st.state = "waitPassword".to_string();
                st.hint = hint.clone();
                st.label = if hint.is_empty() {
                    "请输入两步验证（2FA）密码".to_string()
                } else {
                    format!("请输入两步验证密码（提示：{}）", hint)
                };
                st.error.clear();
                Ok(st.clone())
            }
            Err(SignInError::InvalidCode) => {
                // Keep state at waitCode; user can re-request code if expired
                Err("验证码不正确或已过期，请检查后重试（或返回重新发送验证码）".to_string())
            }
            Err(SignInError::SignUpRequired) => {
                Err("该手机号尚未注册 Telegram，请先在 Telegram 官方客户端完成注册".to_string())
            }
            Err(SignInError::InvalidPassword(_)) => Err("需要两步验证密码".to_string()),
            Err(SignInError::Other(e)) => Err(format!("验证码登录失败：{}", format_invocation_err(&e))),
        }
    }

    pub async fn send_password(&self, password: &str) -> Result<TdAuthStatus, String> {
        if password.is_empty() {
            return Err("请输入两步验证密码".to_string());
        }
        let client = self
            .active_client()
            .ok_or_else(|| "登录会话已断开，请重新连接".to_string())?;
        let pw_tok = self
            .password_token
            .lock()
            .take()
            .ok_or_else(|| "两步验证令牌不存在，请重新获取验证码".to_string())?;

        let check = tokio::time::timeout(
            Duration::from_secs(20),
            client.check_password(pw_tok, password.as_bytes()),
        )
        .await
        .map_err(|_| "校验两步验证密码超时，请重新连接再试".to_string())?;

        match check {
            Ok(user) => self.finish_authorized_login(&client, &user).await,
            Err(SignInError::InvalidPassword(retry_tok)) => {
                *self.password_token.lock() = Some(retry_tok);
                Err("两步验证密码错误，请重新输入".to_string())
            }
            Err(e) => Err(format!("两步验证失败：{}", e)),
        }
    }

    async fn finish_authorized_login(&self, client: &Client, user: &User) -> Result<TdAuthStatus, String> {
        if let Some(sess) = self.active_session() {
            let _ = sess.flush();
        }
        let user_label = format_user_display(user);
        let (sens_on, sens_can) = self.fetch_sensitive_flags(client).await;
        let mut st = self.status.write();
        st.state = "ready".to_string();
        st.user = user_label.clone();
        st.label = format!("已登录 {}", user_label);
        st.hint.clear();
        st.error.clear();
        st.sensitive_enabled = sens_on;
        st.sensitive_can_change = sens_can;
        let snap = st.clone();
        drop(st);
        self.settled_notify.notify_waiters();
        self.log("OK", &format!("Telegram MTProto 登录成功：{}", user_label));
        Ok(snap)
    }

    async fn fetch_sensitive_flags(&self, client: &Client) -> (bool, bool) {
        match tokio::time::timeout(
            Duration::from_secs(8),
            client.invoke(&tl::functions::account::GetContentSettings {}),
        )
        .await
        {
            Ok(Ok(tl::enums::account::ContentSettings::Settings(s))) => {
                (s.sensitive_enabled, s.sensitive_can_change)
            }
            _ => (false, false),
        }
    }

    pub async fn set_sensitive_content(&self, enabled: bool) -> Result<TdAuthStatus, String> {
        let client = self.require_ready_client()?;
        client
            .invoke(&tl::functions::account::SetContentSettings {
                sensitive_enabled: enabled,
            })
            .await
            .map_err(|e| format!("修改敏感内容开关失败：{}", format_invocation_err(&e)))?;
        let (sens_on, sens_can) = self.fetch_sensitive_flags(&client).await;
        let mut st = self.status.write();
        st.sensitive_enabled = sens_on;
        st.sensitive_can_change = sens_can;
        Ok(st.clone())
    }

    pub async fn log_out(&self) -> Result<TdAuthStatus, String> {
        if let Some(client) = self.active_client() {
            let _ = tokio::time::timeout(Duration::from_secs(6), client.sign_out()).await;
        }
        self.disconnect_inner();
        self.registry.clear();
        JsonFileSession::delete_file(&self.data_dir);
        let creds = MtprotoCredentials::load(&self.data_dir);
        let next = match creds {
            Some(c) => TdAuthStatus {
                state: "idle".to_string(),
                label: "已退出登录（本地凭证已保留）".to_string(),
                has_credentials: true,
                api_id: c.api_id.to_string(),
                socks_proxy: c.socks_proxy,
                ..Default::default()
            },
            None => TdAuthStatus::default(),
        };
        *self.status.write() = next.clone();
        self.settled_notify.notify_waiters();
        Ok(next)
    }

    pub fn reset_session(&self) -> Result<TdAuthStatus, String> {
        self.disconnect_inner();
        self.registry.clear();
        JsonFileSession::delete_file(&self.data_dir);
        let creds = MtprotoCredentials::load(&self.data_dir);
        let next = match creds {
            Some(c) => TdAuthStatus {
                state: "idle".to_string(),
                label: "会话缓存已重置，点击「连接并登录」重新授权".to_string(),
                has_credentials: true,
                api_id: c.api_id.to_string(),
                socks_proxy: c.socks_proxy,
                ..Default::default()
            },
            None => TdAuthStatus::default(),
        };
        *self.status.write() = next.clone();
        self.settled_notify.notify_waiters();
        Ok(next)
    }

    fn require_ready_client(&self) -> Result<Client, String> {
        if !self.is_ready() {
            return Err("尚未登录 Telegram API（MTProto）".to_string());
        }
        self.active_client()
            .ok_or_else(|| "Telegram MTProto 连接未就绪".to_string())
    }

    pub async fn list_dialogs(&self, limit: usize) -> Result<Vec<TdChat>, String> {
        let client = self.require_ready_client()?;
        let cap = limit.clamp(1, 300);
        let mut iter = client.iter_dialogs();
        let mut out = Vec::new();
        while let Some(dialog) = iter
            .next()
            .await
            .map_err(|e| format!("读取已加入频道/群组失败：{}", format_invocation_err(&e)))?
        {
            let peer = dialog.peer();
            let is_channel = match peer {
                Peer::Channel(_) => true,
                Peer::Group(_) | Peer::Community(_) => false,
                Peer::User(_) => continue,
            };
            let Some(id) = peer.id().bot_api_dialog_id() else {
                continue;
            };
            let unread = match &dialog.raw {
                tl::enums::Dialog::Dialog(d) => d.unread_count,
                _ => 0,
            };
            let username = peer.username().unwrap_or("").to_string();
            if !username.is_empty() {
                self.username_cache
                    .write()
                    .insert(username.to_ascii_lowercase(), dialog.peer_ref());
            }
            out.push(TdChat {
                id,
                title: peer.name().unwrap_or("未命名会话").to_string(),
                username,
                is_channel,
                unread,
            });
            if out.len() >= cap {
                break;
            }
        }
        if let Some(sess) = self.active_session() {
            let _ = sess.flush();
        }
        Ok(out)
    }

    async fn resolve_public_peer(&self, username: &str) -> Result<(PeerRef, Option<Peer>), String> {
        let client = self.require_ready_client()?;
        let clean = username.trim().trim_start_matches('@');
        if clean.is_empty() {
            return Err("频道用户名不能为空".to_string());
        }
        let key = clean.to_ascii_lowercase();
        let peer = client
            .resolve_username(clean)
            .await
            .map_err(|e| format!("解析 @{} 失败：{}", clean, format_invocation_err(&e)))?
            .ok_or_else(|| format!("找不到 @{}（用户名不存在或已变更）", clean))?;

        let peer_ref = peer
            .to_ref()
            .await
            .ok()
            .flatten()
            .ok_or_else(|| format!("无法获取 @{} 的访问凭证", clean))?;
        self.username_cache.write().insert(key, peer_ref);
        if let Some(sess) = self.active_session() {
            let _ = sess.flush();
        }
        Ok((peer_ref, Some(peer)))
    }

    async fn build_channel_info_from_peer(&self, peer: &Peer, fallback_username: &str) -> TgChannel {
        let mut ch = TgChannel::new(peer.username().unwrap_or(fallback_username));
        ch.title = peer.name().unwrap_or(fallback_username).to_string();
        if let Ok(Some(chat_photo)) = peer.photo(false).await {
            ch.avatar = self.registry.register_image(
                &format!("avatar:{}", peer.id().bot_api_dialog_id().unwrap_or(0)),
                MtprotoImageTicket::RawLocation {
                    location: chat_photo.raw,
                    dc_id: None,
                },
            );
        }
        ch
    }

    pub async fn channel_page(
        &self,
        username: &str,
        before: Option<i32>,
        query: Option<&str>,
        limit: usize,
    ) -> Result<TgChannelPage, String> {
        let client = self.require_ready_client()?;
        let clean = username.trim().trim_start_matches('@');
        let (peer_ref, peer_opt) = self.resolve_public_peer(clean).await?;

        let info = match &peer_opt {
            Some(p) => Some(self.build_channel_info_from_peer(p, clean).await),
            None => None,
        };
        let canonical_user = info
            .as_ref()
            .map(|c| c.username.clone())
            .unwrap_or_else(|| clean.to_string());
        let chat_id = peer_ref.id.bot_api_dialog_id();

        let fetch_limit = limit.clamp(15, 60);
        let msgs = self
            .fetch_peer_messages(&client, peer_ref, before, query, fetch_limit)
            .await
            .map_err(|e| format!("读取 @{} 消息失败：{}", clean, format_invocation_err(&e)))?;

        let next_before = msgs
            .iter()
            .map(|m| m.id())
            .filter(|&id| id > 1)
            .min()
            .filter(|_| msgs.len() >= fetch_limit / 2);
        let posts = map_messages_to_posts(&msgs, &canonical_user, chat_id, &self.registry);

        Ok(TgChannelPage {
            info,
            posts,
            before: next_before,
            source: "mtproto".to_string(),
        })
    }

    pub async fn chat_history(
        &self,
        chat_id: i64,
        before: Option<i32>,
        query: Option<&str>,
        limit: usize,
    ) -> Result<TgChannelPage, String> {
        let client = self.require_ready_client()?;
        let session = self
            .active_session()
            .ok_or_else(|| "MTProto 会话未就绪".to_string())?;
        let peer_id = PeerId::from_bot_api_dialog_id(chat_id)
            .or_else(|| (chat_id > 0).then(|| PeerId::channel(chat_id)).flatten())
            .ok_or_else(|| format!("无效的 Telegram 会话 ID：{}", chat_id))?;

        let mut peer_ref = session.peer_ref(peer_id).await.ok().flatten();
        if peer_ref.is_none() {
            // Warm session peer cache from dialog list once
            let _ = self.list_dialogs(200).await;
            peer_ref = session.peer_ref(peer_id).await.ok().flatten();
        }
        let peer_ref = peer_ref.ok_or_else(|| {
            "当前账号尚未加入该私有频道/群组，或会话未缓存（请先通过邀请链接加入）".to_string()
        })?;

        let resolved_peer = client.resolve_peer(peer_ref).await.ok();
        let (channel_label, info) = match &resolved_peer {
            Some(p) => {
                let uname = p
                    .username()
                    .filter(|u| !u.is_empty())
                    .map(str::to_string)
                    .unwrap_or_else(|| chat_id.to_string());
                let ch = self.build_channel_info_from_peer(p, &uname).await;
                (uname, Some(ch))
            }
            None => (chat_id.to_string(), None),
        };

        let fetch_limit = limit.clamp(15, 60);
        let msgs = self
            .fetch_peer_messages(&client, peer_ref, before, query, fetch_limit)
            .await
            .map_err(|e| format!("读取会话消息失败：{}", format_invocation_err(&e)))?;

        let next_before = msgs
            .iter()
            .map(|m| m.id())
            .filter(|&id| id > 1)
            .min()
            .filter(|_| msgs.len() >= fetch_limit / 2);
        let dialog_id = peer_ref.id.bot_api_dialog_id().or(Some(chat_id));
        let posts = map_messages_to_posts(&msgs, &channel_label, dialog_id, &self.registry);

        Ok(TgChannelPage {
            info,
            posts,
            before: next_before,
            source: "mtproto".to_string(),
        })
    }

    async fn fetch_peer_messages(
        &self,
        client: &Client,
        peer_ref: PeerRef,
        before: Option<i32>,
        query: Option<&str>,
        limit: usize,
    ) -> Result<Vec<grammers_client::message::Message>, InvocationError> {
        let mut msgs = Vec::with_capacity(limit);
        if let Some(q) = query.map(str::trim).filter(|s| !s.is_empty()) {
            let mut iter = client.search_messages(peer_ref).query(q).limit(limit);
            if let Some(b) = before.filter(|&b| b > 0) {
                iter = iter.offset_id(b);
            }
            while let Some(m) = iter.next().await? {
                msgs.push(m);
            }
        } else {
            let mut iter = client.iter_messages(peer_ref).limit(limit);
            if let Some(b) = before.filter(|&b| b > 0) {
                iter = iter.offset_id(b);
            }
            while let Some(m) = iter.next().await? {
                msgs.push(m);
            }
        }
        Ok(msgs)
    }

    /// Upgrades a single post (including >20MB videos or multi-item albums) via MTProto on demand.
    pub async fn resolve_post(&self, channel: &str, msg_id: i32) -> Result<TgPost, String> {
        if msg_id <= 0 {
            return Err("无效的帖子 ID".to_string());
        }
        let client = self.require_ready_client()?;
        let clean = channel.trim().trim_start_matches('@');
        let (peer_ref, _) = if let Ok(cid) = clean.parse::<i64>() {
            let session = self
                .active_session()
                .ok_or_else(|| "MTProto 会话未就绪".to_string())?;
            let pid = PeerId::from_bot_api_dialog_id(cid)
                .or_else(|| (cid > 0).then(|| PeerId::channel(cid)).flatten())
                .ok_or_else(|| "无效频道 ID".to_string())?;
            let pref = session
                .peer_ref(pid)
                .await
                .ok()
                .flatten()
                .ok_or_else(|| "未找到该私有频道会话缓存".to_string())?;
            (pref, None)
        } else {
            self.resolve_public_peer(clean).await?
        };

        // Fetch window around `msg_id` so multi-media `grouped_id` albums resolve completely
        let start_id = (msg_id - 4).max(1);
        let end_id = msg_id + 9;
        let ids: Vec<i32> = (start_id..=end_id).collect();
        let raw_msgs = client
            .get_messages_by_id(peer_ref, &ids)
            .await
            .map_err(|e| format!("MTProto 解析帖子失败：{}", format_invocation_err(&e)))?;
        let present: Vec<_> = raw_msgs.into_iter().flatten().collect();
        if present.is_empty() {
            return Err(format!("帖子 #{msg_id} 不存在或已被删除"));
        }

        // Determine target `grouped_id` if `msg_id` belongs to an album
        let target_gid = present
            .iter()
            .find(|m| m.id() == msg_id)
            .and_then(|m| m.grouped_id());
        let relevant: Vec<_> = present
            .into_iter()
            .filter(|m| m.id() == msg_id || (target_gid.is_some() && m.grouped_id() == target_gid))
            .collect();
        let posts = map_messages_to_posts(&relevant, clean, peer_ref.id.bot_api_dialog_id(), &self.registry);
        posts
            .into_iter()
            .next()
            .ok_or_else(|| format!("帖子 #{msg_id} 无可解析媒体"))
    }

    pub async fn start_bot(&self, bot_username: &str, payload: &str) -> Result<Vec<TgPost>, String> {
        let client = self.require_ready_client()?;
        let clean = bot_username.trim().trim_start_matches('@');
        let (bot_ref, _) = self.resolve_public_peer(clean).await?;

        let prev_max_id = {
            let mut it = client.iter_messages(bot_ref).limit(1);
            it.next().await.ok().flatten().map(|m| m.id()).unwrap_or(0)
        };

        let random_id: i64 = rand::random();
        let trimmed_payload = payload.trim();
        let start_res = if !trimmed_payload.is_empty() {
            client
                .invoke(&tl::functions::messages::StartBot {
                    bot: bot_ref.into(),
                    peer: bot_ref.into(),
                    random_id,
                    start_param: trimmed_payload.to_string(),
                })
                .await
                .map(drop)
        } else {
            client.send_message(bot_ref, "/start").await.map(drop)
        };
        if let Err(e) = start_res {
            // Fallback to `/start <payload>` plain message
            let cmd = if trimmed_payload.is_empty() {
                "/start".to_string()
            } else {
                format!("/start {}", trimmed_payload)
            };
            client.send_message(bot_ref, cmd.as_str()).await.map_err(|err| {
                format!(
                    "向机器人 @{} 发送指令失败：{} ({})",
                    clean,
                    format_invocation_err(&err),
                    format_invocation_err(&e)
                )
            })?;
        }

        // Poll incoming replies for ~3.5s (stopping early once replies stabilize after >= 1.4s)
        let mut last_count = 0usize;
        let mut collected = Vec::new();
        for step in 0..5 {
            tokio::time::sleep(Duration::from_millis(700)).await;
            let mut it = client.iter_messages(bot_ref).limit(15);
            let mut cur = Vec::new();
            while let Ok(Some(m)) = it.next().await {
                if m.id() <= prev_max_id {
                    break;
                }
                if !m.outgoing() {
                    cur.push(m);
                }
            }
            if !cur.is_empty() && step >= 2 && cur.len() == last_count {
                collected = cur;
                break;
            }
            last_count = cur.len();
            collected = cur;
        }

        let mut posts =
            map_messages_to_posts(&collected, clean, bot_ref.id.bot_api_dialog_id(), &self.registry);
        posts.sort_by_key(|p| p.msg_id);
        Ok(posts)
    }

    fn extract_invite_hash(raw: &str) -> Result<String, String> {
        if let Some(TgDeepLink::Invite { hash, .. }) = TgDeepLink::parse(raw) {
            return Ok(hash);
        }
        let trimmed = raw.trim().trim_start_matches('+');
        if !trimmed.is_empty()
            && trimmed.len() <= 128
            && trimmed
                .bytes()
                .all(|b| b.is_ascii_alphanumeric() || b == b'_' || b == b'-')
        {
            return Ok(trimmed.to_string());
        }
        Err("无效的 Telegram 邀请链接".to_string())
    }

    async fn cache_raw_chat(&self, client: &Client, raw_chat: tl::enums::Chat) -> Peer {
        let peer = Peer::from_raw(client, raw_chat);
        if let Some(sess) = self.active_session() {
            let info = PeerInfo::from(&peer);
            let _ = grammers_session::Session::cache_peer(sess.as_ref(), info).await;
            let _ = sess.flush();
        }
        peer
    }

    pub async fn check_invite(&self, raw_invite: &str) -> Result<TdInviteInfo, String> {
        let client = self.require_ready_client()?;
        let hash = Self::extract_invite_hash(raw_invite)?;
        let res = client
            .invoke(&tl::functions::messages::CheckChatInvite { hash: hash.clone() })
            .await
            .map_err(|e| format!("检查邀请链接失败：{}", format_invocation_err(&e)))?;

        match res {
            tl::enums::ChatInvite::Already(already) => {
                let peer = self.cache_raw_chat(&client, already.chat).await;
                Ok(TdInviteInfo {
                    hash,
                    title: peer.name().unwrap_or("已加入的频道/群组").to_string(),
                    about: String::new(),
                    participants_count: 0,
                    is_channel: matches!(peer, Peer::Channel(_)),
                    already_joined: true,
                    chat_id: peer.id().bot_api_dialog_id(),
                    username: peer.username().map(str::to_string),
                })
            }
            tl::enums::ChatInvite::Peek(peek) => {
                let peer = self.cache_raw_chat(&client, peek.chat).await;
                Ok(TdInviteInfo {
                    hash,
                    title: peer.name().unwrap_or("预览频道").to_string(),
                    about: String::new(),
                    participants_count: 0,
                    is_channel: matches!(peer, Peer::Channel(_)),
                    already_joined: false,
                    chat_id: peer.id().bot_api_dialog_id(),
                    username: peer.username().map(str::to_string),
                })
            }
            tl::enums::ChatInvite::Invite(inv) => Ok(TdInviteInfo {
                hash,
                title: inv.title,
                about: inv.about.unwrap_or_default(),
                participants_count: inv.participants_count,
                is_channel: inv.channel || inv.broadcast,
                already_joined: false,
                chat_id: None,
                username: None,
            }),
        }
    }

    pub async fn join_invite(&self, raw_invite: &str) -> Result<TdChat, String> {
        let client = self.require_ready_client()?;
        let hash = Self::extract_invite_hash(raw_invite)?;

        // Check first in case already joined
        if let Ok(info) = self.check_invite(&hash).await {
            if info.already_joined {
                if let Some(cid) = info.chat_id {
                    return Ok(TdChat {
                        id: cid,
                        title: info.title,
                        username: info.username.unwrap_or_default(),
                        is_channel: info.is_channel,
                        unread: 0,
                    });
                }
            }
        }

        let res = client
            .invoke(&tl::functions::messages::ImportChatInvite { hash: hash.clone() })
            .await;

        match res {
            Ok(tl::enums::messages::ChatInviteJoinResult::Ok(ok)) => {
                let raw_chat = match ok.updates {
                    tl::enums::Updates::Updates(u) => u.chats.into_iter().next(),
                    tl::enums::Updates::Combined(u) => u.chats.into_iter().next(),
                    _ => None,
                }
                .ok_or_else(|| "加入成功，但响应未返回会话详情，请在已加入列表中打开".to_string())?;
                let peer = self.cache_raw_chat(&client, raw_chat).await;
                Ok(TdChat {
                    id: peer.id().bot_api_dialog_id().unwrap_or(0),
                    title: peer.name().unwrap_or("新加入会话").to_string(),
                    username: peer.username().unwrap_or("").to_string(),
                    is_channel: matches!(peer, Peer::Channel(_)),
                    unread: 0,
                })
            }
            Ok(tl::enums::messages::ChatInviteJoinResult::WebView(_)) => {
                Err("该频道/群组需要付费订阅或管理员审批后方可加入".to_string())
            }
            Err(e) if e.is("USER_ALREADY_PARTICIPANT") => {
                let info = self.check_invite(&hash).await?;
                Ok(TdChat {
                    id: info.chat_id.unwrap_or(0),
                    title: info.title,
                    username: info.username.unwrap_or_default(),
                    is_channel: info.is_channel,
                    unread: 0,
                })
            }
            Err(e) if e.is("INVITE_REQUEST_SENT") => {
                Err("已发送加入申请，请等待频道/群组管理员通过".to_string())
            }
            Err(e) => Err(format!("加入邀请链接失败：{}", format_invocation_err(&e))),
        }
    }

    pub async fn download_media_to_path(&self, url: &str, dest_path: &Path) -> Result<String, String> {
        if let Some(parent) = dest_path.parent() {
            std::fs::create_dir_all(parent).map_err(|e| format!("创建目录失败：{}", e))?;
        }
        if let Some(idx) = url.find("/tg/video/") {
            let raw_ticket = &url[idx + "/tg/video/".len()..];
            let ticket = raw_ticket.split(['.', '?']).next().unwrap_or(raw_ticket);
            let entry = self
                .registry
                .get_video(ticket)
                .ok_or_else(|| "MTProto 视频下载令牌已过期，请刷新帖子后重试".to_string())?;
            let client = self.require_ready_client()?;
            client
                .download_media(&entry.doc, dest_path)
                .await
                .map_err(|e| format!("下载 Telegram 视频失败：{}", format_invocation_err(&e)))?;
            return Ok(dest_path.to_string_lossy().into_owned());
        }
        if let Some(idx) = url.find("/tg/image/") {
            let raw_ticket = &url[idx + "/tg/image/".len()..];
            let ticket = raw_ticket.split(['.', '?']).next().unwrap_or(raw_ticket);
            let entry = self
                .registry
                .get_image(ticket)
                .ok_or_else(|| "MTProto 图片下载令牌已过期，请刷新帖子后重试".to_string())?;
            let client = self.require_ready_client()?;
            let (_, bytes) = download_image_bytes(&client, entry).await?;
            tokio::fs::write(dest_path, &bytes)
                .await
                .map_err(|e| format!("保存图片失败：{}", e))?;
            return Ok(dest_path.to_string_lossy().into_owned());
        }

        // Standard HTTP / local proxy download
        let http = crate::net_proxy::apply_proxy_policy(
            reqwest::Client::builder().connect_timeout(Duration::from_secs(12)),
        )
        .build()
        .map_err(|e| e.to_string())?;
        let resp = http
            .get(url)
            .header("Referer", "https://t.me/")
            .send()
            .await
            .map_err(|e| format!("下载连接失败：{}", e))?;
        if !resp.status().is_success() {
            return Err(format!("下载返回 HTTP {}", resp.status().as_u16()));
        }
        use futures_util::StreamExt;
        use tokio::io::AsyncWriteExt;
        let mut file = tokio::fs::File::create(dest_path)
            .await
            .map_err(|e| format!("创建目标文件失败：{}", e))?;
        let mut stream = resp.bytes_stream();
        while let Some(chunk) = stream.next().await {
            let data = chunk.map_err(|e| format!("读取下载流失败：{}", e))?;
            file.write_all(&data)
                .await
                .map_err(|e| format!("写入文件失败：{}", e))?;
        }
        file.flush().await.map_err(|e| e.to_string())?;
        Ok(dest_path.to_string_lossy().into_owned())
    }
}

impl TgMediaHandler for TgMtprotoManager {
    fn fetch_image(
        &self,
        ticket: String,
    ) -> Pin<Box<dyn Future<Output = Result<(String, Bytes), String>> + Send>> {
        let client_opt = self.active_client();
        let entry_opt = self.registry.get_image(&ticket);
        Box::pin(async move {
            let client = client_opt.ok_or_else(|| "Telegram MTProto 未连接".to_string())?;
            let entry = entry_opt.ok_or_else(|| "MTProto 图片令牌已过期".to_string())?;
            download_image_bytes(&client, entry).await
        })
    }

    fn open_video(
        &self,
        ticket: String,
        range_header: Option<String>,
        is_head: bool,
    ) -> Pin<Box<dyn Future<Output = Result<TgVideoStreamMeta, (StatusCode, String)>> + Send>> {
        let client_opt = self.active_client();
        let entry_opt = self.registry.get_video(&ticket);
        Box::pin(async move {
            let client = client_opt.ok_or_else(|| {
                (
                    StatusCode::SERVICE_UNAVAILABLE,
                    "Telegram MTProto 未登录".to_string(),
                )
            })?;
            let entry = entry_opt.ok_or_else(|| {
                (
                    StatusCode::NOT_FOUND,
                    "Telegram 视频令牌已过期，请刷新频道".to_string(),
                )
            })?;
            open_mtproto_video_stream(client, entry, range_header, is_head).await
        })
    }
}

fn format_user_display(u: &User) -> String {
    let first = u.first_name().unwrap_or("").trim();
    let last = u.last_name().unwrap_or("").trim();
    let full = format!("{} {}", first, last).trim().to_string();
    match (full.is_empty(), u.username()) {
        (false, Some(uname)) if !uname.is_empty() => format!("{} (@{})", full, uname),
        (false, _) => full,
        (true, Some(uname)) if !uname.is_empty() => format!("@{}", uname),
        _ => format!("UID {}", u.id().bare_id().unwrap_or(0)),
    }
}

fn format_invocation_err(err: &InvocationError) -> String {
    match err {
        InvocationError::Rpc(rpc) => match rpc.name.as_str() {
            "CHANNEL_PRIVATE" => "私有频道或无访问权限（需先加入该频道）".to_string(),
            "INVITE_HASH_EXPIRED" => "邀请链接已过期或失效".to_string(),
            "INVITE_HASH_INVALID" => "邀请链接格式无效".to_string(),
            "PHONE_NUMBER_INVALID" => "手机号格式无效（请带上国际区号，如 +86）".to_string(),
            "PHONE_NUMBER_BANNED" => "该手机号已被 Telegram 封禁".to_string(),
            "API_ID_INVALID" => "api_id 或 api_hash 无效，请核对 my.telegram.org 凭证".to_string(),
            "FLOOD_WAIT" => format!("请求过于频繁，请等待 {} 秒后再试", rpc.value.unwrap_or(30)),
            _ => {
                if let Some(v) = rpc.value {
                    format!("{}_{} (code {})", rpc.name, v, rpc.code)
                } else {
                    format!("{} (code {})", rpc.name, rpc.code)
                }
            }
        },
        InvocationError::Io(io) => format!("网络 I/O 错误：{}", io),
        other => other.to_string(),
    }
}
