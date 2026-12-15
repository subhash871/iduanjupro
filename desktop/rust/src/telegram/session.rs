use grammers_session::types::{ChannelState, DcOption, PeerId, PeerInfo, UpdateState, UpdatesState};
use grammers_session::{BoxFuture, Session, SessionData};
use parking_lot::Mutex;
use serde::{Deserialize, Serialize};
use std::fmt;
use std::path::{Path, PathBuf};

pub const SESSION_FILE_NAME: &str = "tg_mtproto_session.json";
pub const CREDS_FILE_NAME: &str = "tg_mtproto_creds.json";

/// User's own Telegram API credentials (`my.telegram.org` -> API development tools).
/// Stored strictly in `<data_dir>/tg_mtproto_creds.json` — NEVER inside `LibraryState`,
/// `.idjbackup`, or WebDAV sync!
#[derive(Debug, Clone, Serialize, Deserialize, PartialEq, Eq)]
#[serde(rename_all = "camelCase")]
pub struct MtprotoCredentials {
    pub api_id: i32,
    pub api_hash: String,
    #[serde(default)]
    pub socks_proxy: String,
}

impl MtprotoCredentials {
    pub fn validate_and_new(raw_id: &str, raw_hash: &str, raw_socks: &str) -> Result<Self, String> {
        let api_id = raw_id
            .trim()
            .parse::<i32>()
            .ok()
            .filter(|&id| id > 0)
            .ok_or_else(|| "api_id 必须是大于 0 的整数（来自 my.telegram.org）".to_string())?;
        let api_hash = raw_hash.trim().to_ascii_lowercase();
        if api_hash.len() != 32 || !api_hash.bytes().all(|b| b.is_ascii_hexdigit()) {
            return Err("api_hash 必须是 32 位十六进制字符串（来自 my.telegram.org）".to_string());
        }
        let socks_proxy = normalize_socks5_override(raw_socks)?;
        Ok(Self {
            api_id,
            api_hash,
            socks_proxy,
        })
    }

    pub fn load(data_dir: &Path) -> Option<Self> {
        let path = data_dir.join(CREDS_FILE_NAME);
        let bytes = std::fs::read(path).ok()?;
        let creds: Self = serde_json::from_slice(&bytes).ok()?;
        if creds.api_id > 0
            && creds.api_hash.trim().len() == 32
            && creds.api_hash.trim().bytes().all(|b| b.is_ascii_hexdigit())
        {
            Some(creds)
        } else {
            None
        }
    }

    pub fn save(&self, data_dir: &Path) -> Result<(), String> {
        let path = data_dir.join(CREDS_FILE_NAME);
        let bytes = serde_json::to_vec_pretty(self).map_err(|e| e.to_string())?;
        write_private_atomic(&path, &bytes)
    }

    pub fn delete(data_dir: &Path) {
        let _ = std::fs::remove_file(data_dir.join(CREDS_FILE_NAME));
    }
}

pub fn normalize_socks5_override(raw: &str) -> Result<String, String> {
    let trimmed = raw.trim();
    if trimmed.is_empty() {
        return Ok(String::new());
    }
    let with_scheme = if trimmed.contains("://") {
        trimmed.to_string()
    } else {
        format!("socks5://{}", trimmed)
    };
    let mut parsed = url::Url::parse(&with_scheme)
        .map_err(|e| format!("SOCKS5 代理格式无效（示例 socks5://127.0.0.1:7890）：{}", e))?;
    let scheme = parsed.scheme().to_ascii_lowercase();
    if scheme != "socks5" && scheme != "socks5h" {
        return Err(format!(
            "Telegram MTProto 直线连接仅支持 socks5:// 代理（当前为 {}://）",
            scheme
        ));
    }
    if parsed.host_str().unwrap_or("").is_empty() || parsed.port().is_none() {
        return Err("SOCKS5 代理需包含主机与端口（如 socks5://127.0.0.1:7890）".to_string());
    }
    let _ = parsed.set_scheme("socks5");
    parsed.set_path("");
    Ok(parsed.to_string().trim_end_matches('/').to_string())
}

#[derive(Serialize, Deserialize)]
struct PersistedSessionJson {
    version: u32,
    home_dc: i32,
    dc_options: Vec<DcOption>,
    #[serde(default)]
    peer_infos: Vec<PeerInfo>,
    #[serde(default)]
    updates_state: UpdatesState,
}

#[derive(Debug)]
pub struct JsonSessionError(pub String);

impl fmt::Display for JsonSessionError {
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        f.write_str(&self.0)
    }
}

impl std::error::Error for JsonSessionError {}

/// Pure-Rust JSON file `grammers_session::Session` implementation.
/// Uses `parking_lot::Mutex<SessionData>` + atomic rename writes to `<data_dir>/tg_mtproto_session.json`
/// with zero SQLite / C build dependencies across macOS, Windows, and Linux.
pub struct JsonFileSession {
    data: Mutex<SessionData>,
    path: PathBuf,
}

impl JsonFileSession {
    pub fn open_or_create(path: PathBuf) -> Self {
        let mut data = SessionData::default();
        if let Ok(bytes) = std::fs::read(&path) {
            if let Ok(saved) = serde_json::from_slice::<PersistedSessionJson>(&bytes) {
                data.home_dc = saved.home_dc;
                for dc in saved.dc_options {
                    data.dc_options.insert(dc.id, dc);
                }
                for peer in saved.peer_infos {
                    data.peer_infos.insert(peer.id(), peer);
                }
                data.updates_state = saved.updates_state;
            }
        }
        Self {
            data: Mutex::new(data),
            path,
        }
    }

    pub fn has_auth_key(&self) -> bool {
        let guard = self.data.lock();
        guard
            .dc_options
            .get(&guard.home_dc)
            .and_then(|dc| dc.auth_key.as_ref())
            .is_some()
            || guard.dc_options.values().any(|dc| dc.auth_key.is_some())
    }

    pub fn flush(&self) -> Result<(), String> {
        let payload = {
            let guard = self.data.lock();
            let mut dc_options: Vec<DcOption> = guard.dc_options.values().cloned().collect();
            dc_options.sort_by_key(|d| d.id);
            let peer_infos: Vec<PeerInfo> = guard.peer_infos.values().cloned().collect();
            PersistedSessionJson {
                version: 1,
                home_dc: guard.home_dc,
                dc_options,
                peer_infos,
                updates_state: guard.updates_state.clone(),
            }
        };
        let bytes = serde_json::to_vec(&payload).map_err(|e| e.to_string())?;
        write_private_atomic(&self.path, &bytes)
    }

    pub fn delete_file(data_dir: &Path) {
        let _ = std::fs::remove_file(data_dir.join(SESSION_FILE_NAME));
    }
}

impl Session for JsonFileSession {
    type Error = JsonSessionError;

    fn home_dc_id(&self) -> Result<i32, Self::Error> {
        Ok(self.data.lock().home_dc)
    }

    fn set_home_dc_id(&self, dc_id: i32) -> BoxFuture<'_, Result<(), Self::Error>> {
        Box::pin(async move {
            {
                self.data.lock().home_dc = dc_id;
            }
            let _ = self.flush();
            Ok(())
        })
    }

    fn dc_option(&self, dc_id: i32) -> Result<Option<DcOption>, Self::Error> {
        Ok(self.data.lock().dc_options.get(&dc_id).cloned())
    }

    fn set_dc_option(&self, dc_option: &DcOption) -> BoxFuture<'_, Result<(), Self::Error>> {
        let dc_option = dc_option.clone();
        Box::pin(async move {
            {
                self.data.lock().dc_options.insert(dc_option.id, dc_option);
            }
            let _ = self.flush();
            Ok(())
        })
    }

    fn peer(&self, peer: PeerId) -> BoxFuture<'_, Result<Option<PeerInfo>, Self::Error>> {
        Box::pin(async move {
            let guard = self.data.lock();
            if peer == PeerId::self_user() {
                let found = guard.peer_infos.values().find(|p| {
                    matches!(
                        p,
                        PeerInfo::User {
                            is_self: Some(true),
                            ..
                        }
                    )
                });
                return Ok(found.cloned());
            }
            Ok(guard.peer_infos.get(&peer).cloned())
        })
    }

    fn cache_peer(&self, peer: PeerInfo) -> BoxFuture<'_, Result<(), Self::Error>> {
        Box::pin(async move {
            let is_self = matches!(
                peer,
                PeerInfo::User {
                    is_self: Some(true),
                    ..
                }
            );
            {
                let mut guard = self.data.lock();
                guard
                    .peer_infos
                    .entry(peer.id())
                    .and_modify(|existing| {
                        existing.extend_info(&peer);
                    })
                    .or_insert(peer);
            }
            if is_self {
                let _ = self.flush();
            }
            Ok(())
        })
    }

    fn cache_peers(&self, peers: Vec<PeerInfo>) -> BoxFuture<'_, Result<(), Self::Error>> {
        Box::pin(async move {
            if peers.is_empty() {
                return Ok(());
            }
            {
                let mut guard = self.data.lock();
                for peer in peers {
                    guard
                        .peer_infos
                        .entry(peer.id())
                        .and_modify(|existing| {
                            existing.extend_info(&peer);
                        })
                        .or_insert(peer);
                }
            }
            let _ = self.flush();
            Ok(())
        })
    }

    fn updates_state(&self) -> BoxFuture<'_, Result<UpdatesState, Self::Error>> {
        Box::pin(async move { Ok(self.data.lock().updates_state.clone()) })
    }

    fn set_update_state(&self, update: UpdateState) -> BoxFuture<'_, Result<(), Self::Error>> {
        Box::pin(async move {
            let should_flush = matches!(update, UpdateState::All(_));
            {
                let mut guard = self.data.lock();
                match update {
                    UpdateState::All(all) => guard.updates_state = all,
                    UpdateState::Primary { pts, date, seq } => {
                        guard.updates_state.pts = pts;
                        guard.updates_state.date = date;
                        guard.updates_state.seq = seq;
                    }
                    UpdateState::Secondary { qts } => {
                        guard.updates_state.qts = qts;
                    }
                    UpdateState::Channel { id, pts } => {
                        guard.updates_state.channels.retain(|c| c.id != id);
                        guard.updates_state.channels.push(ChannelState { id, pts });
                    }
                }
            }
            if should_flush {
                let _ = self.flush();
            }
            Ok(())
        })
    }
}

fn write_private_atomic(path: &Path, bytes: &[u8]) -> Result<(), String> {
    if let Some(parent) = path.parent() {
        std::fs::create_dir_all(parent).map_err(|e| e.to_string())?;
    }
    let tmp = path.with_extension("json.tmp");
    std::fs::write(&tmp, bytes).map_err(|e| format!("写入会话文件失败：{}", e))?;
    #[cfg(unix)]
    {
        use std::os::unix::fs::PermissionsExt;
        let _ = std::fs::set_permissions(&tmp, std::fs::Permissions::from_mode(0o600));
    }
    std::fs::rename(&tmp, path).map_err(|e| format!("原子替换会话文件失败：{}", e))
}
