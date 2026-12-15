//! v2 manifest：六段描述符，是唯一提交点（规格 `shared/sync/sync-v2.md`）。

use serde::{Deserialize, Serialize};
use std::collections::BTreeMap;

pub const VERSION: u32 = 2;
pub const SEGMENT_PREFS: &str = "prefs";
pub const SEGMENT_PORTABLE: &str = "portable";
pub const SEGMENT_PLUGINS: &str = "plugins";
pub const SEGMENT_TVBOX: &str = "tvbox";
pub const SEGMENT_NOVELS: &str = "novels";
pub const SEGMENT_LEGADO: &str = "legado";
/// 六段必须全部出现，禁止额外段名。
pub const SEGMENTS: [&str; 6] = [
    SEGMENT_PREFS,
    SEGMENT_PORTABLE,
    SEGMENT_PLUGINS,
    SEGMENT_TVBOX,
    SEGMENT_NOVELS,
    SEGMENT_LEGADO,
];

const SHA256_HEX_LEN: usize = 64;

#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
#[serde(deny_unknown_fields)]
pub struct SegmentRef {
    pub sha256: String,
    pub bytes: u64,
}

#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
#[serde(deny_unknown_fields)]
pub struct Manifest {
    pub version: u32,
    pub segments: BTreeMap<String, SegmentRef>,
}

impl Manifest {
    /// 由本地导出的六段原始字节生成描述符。
    pub fn from_segments(segments: &BTreeMap<String, Vec<u8>>) -> Result<Self, String> {
        let mut refs = BTreeMap::new();
        for name in SEGMENTS {
            let Some(raw) = segments.get(name) else {
                return Err(format!("缺少同步段：{name}"));
            };
            refs.insert(
                name.to_string(),
                SegmentRef {
                    sha256: super::v2_blob::sha256_hex(raw),
                    bytes: raw.len() as u64,
                },
            );
        }
        if segments.len() != SEGMENTS.len() {
            return Err("同步段数量不符".to_string());
        }
        Ok(Self {
            version: VERSION,
            segments: refs,
        })
    }

    pub fn decode(bytes: &[u8]) -> Result<Self, String> {
        let manifest: Self =
            serde_json::from_slice(bytes).map_err(|e| format!("同步 manifest 解析失败：{e}"))?;
        manifest.validate()?;
        Ok(manifest)
    }

    pub fn encode(&self) -> Result<Vec<u8>, String> {
        self.validate()?;
        serde_json::to_vec(self).map_err(|e| format!("同步 manifest 序列化失败：{e}"))
    }

    pub fn validate(&self) -> Result<(), String> {
        if self.version != VERSION {
            return Err(format!("同步 manifest 版本不受支持：{}", self.version));
        }
        if self.segments.len() != SEGMENTS.len() {
            return Err("同步 manifest 段数量不符".to_string());
        }
        for (name, segment) in &self.segments {
            if !SEGMENTS.contains(&name.as_str()) {
                return Err(format!("同步 manifest 出现未知段：{name}"));
            }
            if !is_sha256_hex(&segment.sha256) {
                return Err(format!("同步段 {name} 的 sha256 非法"));
            }
        }
        Ok(())
    }

    pub fn sha_of(&self, name: &str) -> Option<&str> {
        self.segments.get(name).map(|segment| segment.sha256.as_str())
    }

    pub fn shas(&self) -> Vec<String> {
        self.segments
            .values()
            .map(|segment| segment.sha256.clone())
            .collect()
    }
}

fn is_sha256_hex(text: &str) -> bool {
    text.len() == SHA256_HEX_LEN
        && text
            .bytes()
            .all(|b| b.is_ascii_digit() || (b'a'..=b'f').contains(&b))
}
