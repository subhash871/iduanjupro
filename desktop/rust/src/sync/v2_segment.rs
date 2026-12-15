//! 归档与六个同步段之间的映射（规格 `shared/sync/sync-v2.md` 的「段映射」）。
//!
//! `prefs` 承载根对象里除另外五段以外的字段，`portable` / `plugins` / `tvbox` / `novels` /
//! `legado` 各自承载一个归档字段；还原时在内存里把文件内容重新编码成 base64，
//! 且 `pluginFiles` 保持嵌套、`tvboxFiles` / `novelFiles` 保持扁平。

use super::v2_fileset::{self, FileSet};
use super::v2_json::canonical_bytes;
use super::v2_manifest::{
    SEGMENT_LEGADO, SEGMENT_NOVELS, SEGMENT_PLUGINS, SEGMENT_PORTABLE, SEGMENT_PREFS, SEGMENT_TVBOX,
};
use base64::{engine::general_purpose::STANDARD as B64, Engine as _};
use serde_json::{Map, Value};
use std::collections::BTreeMap;

/// 由其余五段承载、不再进 `prefs` 的归档字段。
pub const DEDICATED_KEYS: [&str; 5] = [
    "portable",
    "pluginFiles",
    "tvboxFiles",
    "novelFiles",
    "legadoSourcesBase64",
];

/// 文件集段在归档里的键形状。
#[derive(Clone, Copy)]
enum Shape {
    /// `<插件目录>/<文件名>` 两层嵌套，如 `pluginFiles`。
    Nested,
    /// 键就是完整相对路径，如 `tvboxFiles` / `novelFiles`。
    Flat,
}

const FILESET_SEGMENTS: [(&str, &str, Shape); 3] = [
    (SEGMENT_PLUGINS, "pluginFiles", Shape::Nested),
    (SEGMENT_TVBOX, "tvboxFiles", Shape::Flat),
    (SEGMENT_NOVELS, "novelFiles", Shape::Flat),
];

/// 段名 → 未压缩原始字节，六段齐全。
pub type Segments = BTreeMap<String, Vec<u8>>;

pub fn split(archive: &Value) -> Result<Segments, String> {
    let root = archive
        .as_object()
        .ok_or_else(|| "归档不是对象，无法拆分同步段".to_string())?;
    let mut out = Segments::new();
    out.insert(
        SEGMENT_PREFS.to_string(),
        canonical_bytes(&Value::Object(prefs_of(root))),
    );
    let portable = root.get("portable").cloned().unwrap_or(Value::Null);
    out.insert(SEGMENT_PORTABLE.to_string(), canonical_bytes(&portable));
    for (segment, key, _) in FILESET_SEGMENTS {
        out.insert(segment.to_string(), fileset_bytes(segment, root.get(key))?);
    }
    out.insert(
        SEGMENT_LEGADO.to_string(),
        legado_bytes(root.get("legadoSourcesBase64"))?,
    );
    Ok(out)
}

pub fn join(segments: &Segments) -> Result<Value, String> {
    let mut root = Map::new();
    let prefs = parse_segment(raw(segments, SEGMENT_PREFS)?, SEGMENT_PREFS)?;
    let prefs = prefs
        .as_object()
        .ok_or_else(|| "prefs 段不是 JSON 对象".to_string())?;
    for (key, value) in prefs {
        if !DEDICATED_KEYS.contains(&key.as_str()) {
            root.insert(key.clone(), value.clone());
        }
    }
    let portable = parse_segment(raw(segments, SEGMENT_PORTABLE)?, SEGMENT_PORTABLE)?;
    if !portable.is_null() {
        root.insert("portable".to_string(), portable);
    }
    for (segment, key, shape) in FILESET_SEGMENTS {
        root.insert(
            key.to_string(),
            fileset_value(raw(segments, segment)?, segment, shape)?,
        );
    }
    let legado = raw(segments, SEGMENT_LEGADO)?;
    if !legado.is_empty() {
        root.insert(
            "legadoSourcesBase64".to_string(),
            Value::String(B64.encode(legado)),
        );
    }
    Ok(Value::Object(root))
}

fn prefs_of(root: &Map<String, Value>) -> Map<String, Value> {
    root.iter()
        .filter(|(key, _)| !DEDICATED_KEYS.contains(&key.as_str()))
        .map(|(key, value)| (key.clone(), value.clone()))
        .collect()
}

fn raw<'a>(segments: &'a Segments, name: &str) -> Result<&'a [u8], String> {
    segments
        .get(name)
        .map(Vec::as_slice)
        .ok_or_else(|| format!("缺少同步段：{name}"))
}

fn parse_segment(bytes: &[u8], name: &str) -> Result<Value, String> {
    serde_json::from_slice(bytes).map_err(|e| format!("同步段 {name} 不是有效 JSON：{e}"))
}

fn fileset_bytes(segment: &str, value: Option<&Value>) -> Result<Vec<u8>, String> {
    let mut files = v2_fileset::flatten(value)?;
    validate_paths(segment, &files)?;
    files.retain(|path, _| v2_fileset::keep_for_export(segment, path));
    v2_fileset::encode(&files)
}

fn fileset_value(bytes: &[u8], segment: &str, shape: Shape) -> Result<Value, String> {
    let files: FileSet =
        v2_fileset::decode(bytes).map_err(|e| format!("同步段 {segment} 文件集损坏：{e}"))?;
    validate_paths(segment, &files)?;
    match shape {
        Shape::Nested => v2_fileset::nest(&files),
        Shape::Flat => Ok(v2_fileset::flat(&files)),
    }
}

/// `plugins` 只允许两层路径：缺少或多余的 `/` 都必须失败。
fn validate_paths(segment: &str, files: &FileSet) -> Result<(), String> {
    if segment != SEGMENT_PLUGINS {
        return Ok(());
    }
    files
        .keys()
        .try_for_each(|path| v2_fileset::validate_plugin_path(path))
}

fn legado_bytes(value: Option<&Value>) -> Result<Vec<u8>, String> {
    match value {
        None | Some(Value::Null) => Ok(Vec::new()),
        Some(Value::String(text)) if text.is_empty() => Ok(Vec::new()),
        Some(Value::String(text)) => B64
            .decode(text)
            .map_err(|e| format!("legadoSourcesBase64 不是有效的 base64：{e}")),
        Some(_) => Err("legadoSourcesBase64 不是字符串".to_string()),
    }
}
