//! 「立即双向同步」流程（规格见 `shared/sync/README.md` 与 `shared/sync/sync-v2.md`）。
//!
//! 传输层由 `v2_flow` 负责：读取 manifest（404 回退 v1）→ 三方合并 → 写回本机 → 只上传变化的段
//! → 412 整轮重来 → 成功后写基线。合并语义与 v1 完全一致。

use super::base::{load_base, save_base, sync_target};
use super::doc::{hash_doc, SyncDoc};
use super::fragment::desktop_fragment;
use super::merge::merge;
use super::v2_flow;
use super::view::project_portable;
use crate::library::LibraryStore;
use crate::models::WebDavConfig;
use once_cell::sync::Lazy;
use parking_lot::RwLock;
use serde_json::Value;

/// 遇到 412 时最多整轮尝试的次数。
pub const MAX_SYNC_ATTEMPTS: usize = 3;

/// 同一时间只允许一轮同步。
static SYNC_GUARD: Lazy<tokio::sync::Mutex<()>> = Lazy::new(|| tokio::sync::Mutex::new(()));

#[derive(Debug, thiserror::Error)]
pub enum SyncError {
    #[error("已有一次 WebDAV 同步正在进行，请稍后再试")]
    Busy,
    #[error("{0}")]
    Network(String),
    #[error("{0}")]
    Parse(String),
    #[error("{0}")]
    Internal(String),
    #[error("云端文件在同步期间被其他设备修改，已重试 {0} 次仍冲突，请稍后再试")]
    Conflict(usize),
}

impl SyncError {
    pub fn code(&self) -> &'static str {
        match self {
            SyncError::Busy => "E_BUSY",
            SyncError::Network(_) => "E_NETWORK",
            SyncError::Parse(_) => "E_PARSE",
            SyncError::Internal(_) => "E_INTERNAL",
            SyncError::Conflict(_) => "E_CONFLICT",
        }
    }
}

/// 执行一次双向同步，返回从云端合并进来的条目统计。
pub async fn run_webdav_sync(store: &RwLock<LibraryStore>, cfg: &WebDavConfig) -> Result<Value, SyncError> {
    let _guard = SYNC_GUARD.try_lock().map_err(|_| SyncError::Busy)?;
    let target = sync_target(cfg);
    let data_dir = store.read().data_dir.clone();
    let base = load_base(&data_dir, &target);
    let outcome = v2_flow::run(store, cfg, &data_dir, base.as_ref()).await?;
    save_base(&data_dir, &target, &outcome.base).map_err(SyncError::Internal)?;
    Ok(outcome.pulled)
}

/// 一轮合并的产物。
pub(crate) struct MergedRound {
    /// 待上传的归档。
    pub upload: Value,
    /// 恢复完成、上传之前的过渡基线（云端 R + 合并后的删除记录）。
    pub interim_base: Option<SyncDoc>,
    /// 上传成功后写入的哈希化基线：上传内容的桌面视图 + 删除记录。
    pub base: SyncDoc,
    pub pulled: Value,
}

/// 三方合并并写回本机，再以云端归档为底导出。云端没有文件时按「仅上传」处理，只生成本机删除对应的删除记录。
pub(crate) fn merge_round(
    store: &mut LibraryStore,
    remote: Option<&Value>,
    base: Option<&SyncDoc>,
    local: &SyncDoc,
) -> Result<MergedRound, String> {
    let (merged, pulled, interim_base) = match remote {
        Some(archive) => {
            let mut interim = archive.get("portable").map(project_portable).unwrap_or_default();
            let (pulled, merged) = store.restore_archive(archive, local, base)?;
            interim.tombstones = merged.tombstones.clone();
            (merged, pulled, Some(hash_doc(&interim)))
        }
        None => (
            merge(local, base, local, chrono::Utc::now().timestamp_millis()),
            Value::Null,
            None,
        ),
    };
    let fragment = desktop_fragment(store);
    let upload = store.build_archive(remote, &fragment, &merged.tombstones);
    let mut uploaded_view = project_portable(&fragment);
    uploaded_view.tombstones = merged.tombstones;
    Ok(MergedRound {
        upload,
        interim_base,
        base: hash_doc(&uploaded_view),
        pulled,
    })
}
