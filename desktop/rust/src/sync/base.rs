//! 本机基线 `sync-base.json`：与 `state.json` 同目录，不上传。
//!
//! 文件不存在、版本或 `target` 不一致、读取失败，都视为没有基线。

use super::doc::SyncDoc;
use crate::models::WebDavConfig;
use serde::{Deserialize, Serialize};
use std::path::{Path, PathBuf};

pub const BASE_FILE_NAME: &str = "sync-base.json";
const BASE_VERSION: u32 = 1;
const SYNC_FORMAT_V2: u32 = 2;

#[derive(Debug, Serialize, Deserialize)]
struct BaseFile {
    version: u32,
    target: String,
    #[serde(default)]
    sync_format: u32,
    #[serde(flatten)]
    doc: SyncDoc,
}

/// 服务器地址 + 远程目录 + 账号，不含密码。
pub fn sync_target(cfg: &WebDavConfig) -> String {
    format!(
        "{}|{}|{}",
        cfg.url.trim().trim_end_matches('/'),
        cfg.remote_path.trim().trim_matches('/'),
        cfg.username.trim()
    )
}

pub fn base_path(data_dir: &Path) -> PathBuf {
    data_dir.join(BASE_FILE_NAME)
}

/// 读取哈希化基线；`target` 不一致时返回 `None`。
pub fn load_base(data_dir: &Path, target: &str) -> Option<SyncDoc> {
    load_base_for_mode(data_dir, target, false)
}

/// 按同步代数读取基线：`require_v2` 为真时忽略旧版 v1 客户端写入的基线。
pub fn load_base_for_mode(data_dir: &Path, target: &str, require_v2: bool) -> Option<SyncDoc> {
    let bytes = std::fs::read(base_path(data_dir)).ok()?;
    let file: BaseFile = serde_json::from_slice(&bytes).ok()?;
    if file.version != BASE_VERSION || file.target != target {
        return None;
    }
    if require_v2 && file.sync_format < SYNC_FORMAT_V2 {
        return None;
    }
    Some(file.doc)
}

/// 原子写入哈希化基线。
pub fn save_base(data_dir: &Path, target: &str, doc: &SyncDoc) -> Result<(), String> {
    let file = BaseFile {
        version: BASE_VERSION,
        target: target.to_string(),
        sync_format: SYNC_FORMAT_V2,
        doc: doc.clone(),
    };
    let bytes = serde_json::to_vec(&file).map_err(|e| format!("序列化同步基线失败：{}", e))?;
    let path = base_path(data_dir);
    let tmp = path.with_extension("json.tmp");
    std::fs::write(&tmp, bytes).map_err(|e| format!("写入同步基线失败：{}", e))?;
    std::fs::rename(&tmp, &path).map_err(|e| format!("保存同步基线失败：{}", e))
}

/// 清除 WebDAV 配置时删除基线。
pub fn delete_base(data_dir: &Path) -> Result<(), String> {
    let path = base_path(data_dir);
    if !path.exists() {
        return Ok(());
    }
    std::fs::remove_file(&path).map_err(|e| format!("删除同步基线失败：{}", e))
}
