//! 本地段缓存：`<私有目录>/sync2/blobs/<sha256>`，保存未压缩段原始字节，不上传。

use super::v2_blob::{sha256_hex, MAX_SEGMENT_BYTES};
use std::collections::{BTreeMap, BTreeSet};
use std::path::{Path, PathBuf};

pub const CACHE_ROOT: &str = "sync2";
pub const BLOBS_DIR: &str = "blobs";
const TEMP_SUFFIX: &str = "tmp";

pub struct BlobCache {
    dir: PathBuf,
}

impl BlobCache {
    pub fn new(data_dir: &Path) -> Result<Self, String> {
        let dir = data_dir.join(CACHE_ROOT).join(BLOBS_DIR);
        std::fs::create_dir_all(&dir).map_err(|e| format!("创建同步缓存目录失败：{e}"))?;
        Ok(Self { dir })
    }

    pub fn has(&self, sha256: &str) -> bool {
        self.path(sha256).is_file()
    }

    /// 命中且长度、哈希都相符才返回内容；损坏的缓存按未命中处理并删除。
    pub fn load(&self, sha256: &str, bytes: u64) -> Option<Vec<u8>> {
        let raw = std::fs::read(self.path(sha256)).ok()?;
        let valid = raw.len() as u64 == bytes && raw.len() <= MAX_SEGMENT_BYTES && sha256_hex(&raw) == sha256;
        if valid {
            return Some(raw);
        }
        let _ = std::fs::remove_file(self.path(sha256));
        None
    }

    pub fn store(&self, sha256: &str, raw: &[u8]) -> Result<(), String> {
        let path = self.path(sha256);
        let temp = path.with_extension(TEMP_SUFFIX);
        std::fs::write(&temp, raw).map_err(|e| format!("写入同步缓存失败：{e}"))?;
        std::fs::rename(&temp, &path).map_err(|e| format!("保存同步缓存失败：{e}"))
    }

    /// 导出段后也写入缓存，供下一轮下载判断复用。
    pub fn store_all(&self, segments: &BTreeMap<String, Vec<u8>>) -> Result<(), String> {
        for raw in segments.values() {
            self.store(&sha256_hex(raw), raw)?;
        }
        Ok(())
    }

    /// 只保留 `keep` 里引用的段；其余连同写入中断留下的 `.tmp` 一并清理。
    pub fn prune(&self, keep: &BTreeSet<String>) -> Result<(), String> {
        let entries = std::fs::read_dir(&self.dir).map_err(|e| format!("读取同步缓存目录失败：{e}"))?;
        for entry in entries.flatten() {
            let name = entry.file_name().to_string_lossy().to_string();
            if keep.contains(&name) {
                continue;
            }
            let _ = std::fs::remove_file(entry.path());
        }
        Ok(())
    }

    fn path(&self, sha256: &str) -> PathBuf {
        self.dir.join(sha256)
    }
}
