//! 增量传输规划：只传变化段、只下缓存缺失段、六段相同则零 PUT（规格「读取与增量下载」「写入与增量上传」）。

use super::v2_manifest::{Manifest, SegmentRef};
use std::collections::BTreeSet;

#[derive(Debug, Default, PartialEq, Eq)]
pub struct TransferPlan {
    /// 哈希与远端不同的段名，需要 PUT blob。
    pub uploads: Vec<String>,
    /// 缓存未命中的段名，需要 GET blob。
    pub downloads: Vec<String>,
    /// 是否需要写 manifest（六段全部相同则一次 PUT 都没有）。
    pub manifest_put: bool,
}

/// `local` 为 `None` 表示本轮不导出（仅拉取）；`cached` 判断某段是否已在本地缓存。
pub fn plan(
    remote: Option<&Manifest>,
    local: Option<&Manifest>,
    cached: &dyn Fn(&SegmentRef) -> bool,
) -> TransferPlan {
    let uploads = match local {
        Some(local) => local
            .segments
            .iter()
            .filter(|(name, segment)| remote.and_then(|r| r.sha_of(name)) != Some(segment.sha256.as_str()))
            .map(|(name, _)| name.clone())
            .collect(),
        None => Vec::new(),
    };
    let downloads = remote.map(|remote| downloads(remote, cached)).unwrap_or_default();
    TransferPlan {
        manifest_put: remote.is_none() || !uploads.is_empty(),
        uploads,
        downloads,
    }
}

pub fn downloads(remote: &Manifest, cached: &dyn Fn(&SegmentRef) -> bool) -> Vec<String> {
    remote
        .segments
        .iter()
        .filter(|(_, segment)| !cached(segment))
        .map(|(name, _)| name.clone())
        .collect()
}

/// 提交后的两代仍引用、必须留在云端的 blob：新当前与旧当前。
pub fn kept_blobs(current: Option<&Manifest>, next: &Manifest) -> BTreeSet<String> {
    let mut keep: BTreeSet<String> = next.shas().into_iter().collect();
    if let Some(current) = current {
        keep.extend(current.shas());
    }
    keep
}

/// 提交 `next` 后只剩 `previous` 引用的 blob，需要回收。
pub fn orphan_blobs(previous: Option<&Manifest>, current: Option<&Manifest>, next: &Manifest) -> Vec<String> {
    let keep = kept_blobs(current, next);
    let mut orphans: Vec<String> = previous
        .into_iter()
        .flat_map(Manifest::shas)
        .filter(|sha| !keep.contains(sha))
        .collect();
    orphans.sort();
    orphans.dedup();
    orphans
}

/// 本地缓存要保留的全部 blob：当前本地导出、当前远端、前一代 manifest 引用。
pub fn retained_blobs(
    previous: Option<&Manifest>,
    current: Option<&Manifest>,
    next: &Manifest,
) -> BTreeSet<String> {
    let mut keep = kept_blobs(current, next);
    if let Some(previous) = previous {
        keep.extend(previous.shas());
    }
    keep
}
