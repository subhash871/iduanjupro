//! 同步 v2 的 WebDAV 编排：manifest + 内容寻址 blob 的增量读写（规格 `shared/sync/sync-v2.md`）。
//!
//! 读取先取 `sync2/manifest.json`，404 才回退 v1；写入只上传哈希变化的段，六段相同时一个 PUT 都不发，
//! 也不推进代际；只有新 manifest 提交成功后才清理 previous 独占的 blob。

use super::base::{delete_base, load_base_for_mode, save_base, sync_target};
use super::doc::SyncDoc;
use super::flow::{merge_round, MergedRound, SyncError, MAX_SYNC_ATTEMPTS};
use super::fragment::local_view;
use super::v2_blob::{deflate_raw, inflate_verified, sha256_hex};
use super::v2_cache::BlobCache;
use super::v2_manifest::{Manifest, SegmentRef};
use super::v2_paths::V2Paths;
use super::v2_plan::{self, TransferPlan};
use super::v2_segment::{self, Segments};
use super::webdav::{precondition_for, PutOutcome, RemoteFile, WebDavRemote, WritePrecondition};
use crate::library::{decode_idjbackup, LibraryStore};
use crate::models::WebDavConfig;
use parking_lot::RwLock;
use serde_json::Value;
use std::path::Path;

/// 以远端归档为底稿时必须保留的易变元数据，其余字段由本机导出决定。
const PRESERVED_METADATA: [&str; 2] = ["createdAt", "appVersion"];

/// 一轮同步的结果。
pub struct V2Outcome {
    pub pulled: Value,
    pub base: SyncDoc,
}

/// 读取到的远端状态。
struct RemoteState {
    archive: Option<Value>,
    manifest: Option<Manifest>,
    manifest_file: Option<RemoteFile>,
    previous: Option<Manifest>,
}

/// 待提交的一轮上传。
struct Upload<'a> {
    segments: &'a Segments,
    next: &'a Manifest,
    state: &'a RemoteState,
    plan: &'a TransferPlan,
}

pub async fn run(
    store: &RwLock<LibraryStore>,
    cfg: &WebDavConfig,
    data_dir: &Path,
    base: Option<&SyncDoc>,
) -> Result<V2Outcome, SyncError> {
    let remote = WebDavRemote::new(cfg).map_err(SyncError::Network)?;
    let paths = V2Paths::new(cfg);
    let cache = BlobCache::new(data_dir).map_err(SyncError::Internal)?;
    let target = sync_target(cfg);
    let round = Round {
        remote: &remote,
        paths: &paths,
        cache: &cache,
        data_dir,
        target: &target,
    };
    let mut snapshot: Option<SyncDoc> = None;
    let v2_base = load_base_for_mode(data_dir, &target, true);
    for _ in 0..MAX_SYNC_ATTEMPTS {
        if let Some(outcome) = round
            .attempt(store, base, v2_base.as_ref(), &mut snapshot)
            .await?
        {
            return Ok(outcome);
        }
    }
    Err(SyncError::Conflict(MAX_SYNC_ATTEMPTS))
}

struct Round<'a> {
    remote: &'a WebDavRemote,
    paths: &'a V2Paths,
    cache: &'a BlobCache,
    data_dir: &'a Path,
    target: &'a str,
}

impl Round<'_> {
    /// `None` 表示 412，整轮重来。
    async fn attempt(
        &self,
        store: &RwLock<LibraryStore>,
        any_base: Option<&SyncDoc>,
        v2_base: Option<&SyncDoc>,
        snapshot: &mut Option<SyncDoc>,
    ) -> Result<Option<V2Outcome>, SyncError> {
        let state = self.read_remote().await?;
        // 云端已是 v2 时，不能把旧端在 v1 分叉期间写下的基线当成 v2 的共同祖先，否则会静默回滚旧端改动。
        let effective_base = if state.manifest.is_some() {
            v2_base
        } else {
            v2_base.or(any_base)
        };
        let merged = self.merge(store, &state, effective_base, snapshot)?;
        // 本机已经写回，即使上传失败，也要避免下次把拉取的值误判为本机改动。
        if let Some(interim) = &merged.interim_base {
            if save_base(self.data_dir, self.target, interim).is_err() {
                let _ = delete_base(self.data_dir);
            }
        }
        let (segments, next, plan) = self.plan_upload(&state, &merged)?;
        if plan.manifest_put {
            let job = Upload {
                segments: &segments,
                next: &next,
                state: &state,
                plan: &plan,
            };
            if !self.commit(&job).await? {
                return Ok(None);
            }
            self.cleanup_generations(&state, &next).await;
        } else {
            self.prune_cache(&state, &next);
        }
        Ok(Some(V2Outcome {
            pulled: merged.pulled,
            base: merged.base,
        }))
    }

    fn plan_upload(
        &self,
        state: &RemoteState,
        merged: &MergedRound,
    ) -> Result<(Segments, Manifest, TransferPlan), SyncError> {
        let segments = v2_segment::split(&merged.upload).map_err(SyncError::Internal)?;
        let next = Manifest::from_segments(&segments).map_err(SyncError::Internal)?;
        let plan = v2_plan::plan(state.manifest.as_ref(), Some(&next), &|seg| {
            self.cache.has(&seg.sha256)
        });
        self.cache.store_all(&segments).map_err(SyncError::Internal)?;
        Ok((segments, next, plan))
    }

    async fn read_remote(&self) -> Result<RemoteState, SyncError> {
        let Some(file) = self
            .remote
            .fetch_at(&self.paths.manifest)
            .await
            .map_err(SyncError::Network)?
        else {
            return self.read_v1().await;
        };
        let manifest = Manifest::decode(&file.bytes).map_err(SyncError::Parse)?;
        let previous = match self
            .remote
            .fetch_at(&self.paths.previous)
            .await
            .map_err(SyncError::Network)?
        {
            Some(previous) => Some(Manifest::decode(&previous.bytes).map_err(SyncError::Parse)?),
            None => None,
        };
        let segments = self.load_segments(&manifest).await?;
        let archive = v2_segment::join(&segments).map_err(SyncError::Parse)?;
        Ok(RemoteState {
            archive: Some(archive),
            manifest: Some(manifest),
            manifest_file: Some(file),
            previous,
        })
    }

    /// manifest 不存在时回退 v1：只读，绝不修改 v1 文件。
    async fn read_v1(&self) -> Result<RemoteState, SyncError> {
        let archive = match self
            .remote
            .fetch_at(&self.paths.v1)
            .await
            .map_err(SyncError::Network)?
        {
            Some(file) => Some(decode_idjbackup(&file.bytes).map_err(SyncError::Parse)?),
            None => None,
        };
        Ok(RemoteState {
            archive,
            manifest: None,
            manifest_file: None,
            previous: None,
        })
    }

    async fn load_segments(&self, manifest: &Manifest) -> Result<Segments, SyncError> {
        let mut segments = Segments::new();
        for (name, segment) in &manifest.segments {
            let raw = match self.cache.load(&segment.sha256, segment.bytes) {
                Some(raw) => raw,
                None => self.download_segment(name, segment).await?,
            };
            segments.insert(name.clone(), raw);
        }
        Ok(segments)
    }

    async fn download_segment(&self, name: &str, segment: &SegmentRef) -> Result<Vec<u8>, SyncError> {
        let path = self.paths.blob(&segment.sha256);
        let Some(file) = self.remote.fetch_at(&path).await.map_err(SyncError::Network)? else {
            return Err(SyncError::Parse(format!("云端缺少同步段 {name} 的 blob")));
        };
        let raw = inflate_verified(&file.bytes, &segment.sha256, segment.bytes).map_err(SyncError::Parse)?;
        self.cache
            .store(&segment.sha256, &raw)
            .map_err(SyncError::Internal)?;
        Ok(raw)
    }

    fn merge(
        &self,
        store: &RwLock<LibraryStore>,
        state: &RemoteState,
        base: Option<&SyncDoc>,
        snapshot: &mut Option<SyncDoc>,
    ) -> Result<MergedRound, SyncError> {
        let mut merged = {
            // 首轮快照与恢复在同一写锁内完成，412 重试仍沿用首轮快照。
            let mut guard = store.write();
            let local = snapshot.get_or_insert_with(|| local_view(&guard));
            merge_round(&mut guard, state.archive.as_ref(), base, local).map_err(SyncError::Internal)?
        };
        preserve_metadata(&mut merged.upload, state.archive.as_ref());
        Ok(merged)
    }

    async fn commit(&self, job: &Upload<'_>) -> Result<bool, SyncError> {
        self.ensure_dirs().await?;
        self.put_blobs(job).await?;
        if let Some(current) = job.state.manifest.as_ref() {
            self.put_previous(current).await?;
        }
        self.put_manifest(job).await
    }

    async fn ensure_dirs(&self) -> Result<(), SyncError> {
        for dir in self.paths.collection_dirs() {
            self.remote.mkcol(&dir).await.map_err(SyncError::Network)?;
        }
        Ok(())
    }

    async fn put_blobs(&self, job: &Upload<'_>) -> Result<(), SyncError> {
        for name in &job.plan.uploads {
            let Some(raw) = job.segments.get(name) else {
                continue;
            };
            let sha = sha256_hex(raw);
            let blob = deflate_raw(raw).map_err(SyncError::Internal)?;
            let path = self.paths.blob(&sha);
            match self
                .remote
                .store_at(&path, blob, &WritePrecondition::IfAbsent)
                .await
                .map_err(SyncError::Network)?
            {
                PutOutcome::Stored | PutOutcome::Conflict => {}
            }
        }
        Ok(())
    }

    async fn put_previous(&self, current: &Manifest) -> Result<(), SyncError> {
        let bytes = current.encode().map_err(SyncError::Internal)?;
        let path = self.paths.previous.clone();
        self.remote
            .store_at(&path, bytes, &WritePrecondition::Unconditional)
            .await
            .map_err(SyncError::Network)
            .map(|_| ())
    }

    async fn put_manifest(&self, job: &Upload<'_>) -> Result<bool, SyncError> {
        let bytes = job.next.encode().map_err(SyncError::Internal)?;
        let condition = precondition_for(job.state.manifest_file.as_ref());
        let path = self.paths.manifest.clone();
        match self
            .remote
            .store_at(&path, bytes, &condition)
            .await
            .map_err(SyncError::Network)?
        {
            PutOutcome::Stored => Ok(true),
            PutOutcome::Conflict => Ok(false),
        }
    }

    /// 新 manifest 提交成功后才回收 previous 独占的 blob；失败留待后续同步。
    async fn cleanup_generations(&self, state: &RemoteState, next: &Manifest) {
        let orphans = v2_plan::orphan_blobs(state.previous.as_ref(), state.manifest.as_ref(), next);
        for sha in orphans {
            if let Err(e) = self.remote.delete_at(&self.paths.blob(&sha)).await {
                eprintln!("清理同步 blob {sha} 失败，留待后续同步：{e}");
            }
        }
        self.prune_cache(state, next);
    }

    /// 缓存只保留当前本地导出、当前远端与前一代引用的段。
    fn prune_cache(&self, state: &RemoteState, next: &Manifest) {
        let keep = v2_plan::retained_blobs(state.previous.as_ref(), state.manifest.as_ref(), next);
        if let Err(e) = self.cache.prune(&keep) {
            eprintln!("清理同步缓存失败：{e}");
        }
    }
}

/// 双向同步以远端归档为写回底稿时保留它的 `createdAt` 与 `appVersion`，
/// 避免时间戳或平台版本字符串制造伪变化。
fn preserve_metadata(upload: &mut Value, remote: Option<&Value>) {
    let Some(remote) = remote.and_then(Value::as_object) else {
        return;
    };
    let Some(root) = upload.as_object_mut() else {
        return;
    };
    for key in PRESERVED_METADATA {
        if let Some(value) = remote.get(key) {
            root.insert(key.to_string(), value.clone());
        }
    }
}
