//! WebDAV 配置三方合并与同步 v2 传输（规格见 `shared/sync/README.md`、`shared/sync/sync-v2.md`）。
//!
//! - `doc` / `merge`：与平台无关的文档模型和合并引擎，三端共用 `three-way-cases.json`；
//! - `view` / `fragment` / `apply`：桌面适配层，只处理 `portable` 段；
//! - `base` / `webdav` / `flow`：基线文件、带 ETag 的读写和同步流程；
//! - `v2_*`：同步 v2 的六段映射、文件集、manifest、缓存与增量传输，用例共用 `sync-v2-cases.json`；
//! - `music`：音乐收藏与音源的便携格式。

pub mod apply;
mod apply_plugins;
pub mod base;
pub mod doc;
pub mod flow;
pub mod fragment;
pub mod merge;
pub mod music;
mod v2_blob;
mod v2_cache;
mod v2_fileset;
mod v2_flow;
mod v2_json;
mod v2_manifest;
mod v2_paths;
mod v2_plan;
mod v2_segment;
pub mod view;
pub mod webdav;

#[cfg(test)]
mod desktop_tests;
#[cfg(test)]
mod export_tests;
#[cfg(test)]
mod flow_tests;
#[cfg(test)]
mod test_support;
#[cfg(test)]
mod v2_cases_tests;
#[cfg(test)]
mod v2_fake_dav;
#[cfg(test)]
mod v2_flow_conflict_tests;
#[cfg(test)]
mod v2_flow_tests;
#[cfg(test)]
mod v2_tests;
#[cfg(test)]
mod v2_transfer_tests;
