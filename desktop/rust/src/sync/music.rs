//! 音乐收藏与音源的便携格式。
//!
//! 收藏导出成 iOS `MusicTrackItem` / Android `toPortableTrackJson` 的字段集；
//! 导入兼容便携格式和旧版桌面直接序列化的 `MusicTrack`。

use crate::models::MusicTrack;
use serde_json::{json, Map, Value};
use std::collections::HashSet;

const MS_PER_SECOND: f64 = 1000.0;
/// iOS `MusicSourceKind` 的取值；其他平台名一律归为 `plugin`。
const PORTABLE_SOURCE_KINDS: [&str; 9] = [
    "netease",
    "qq",
    "kugou",
    "qishui",
    "navidrome",
    "emby",
    "fnos",
    "plugin",
    "itunes",
];
const BUILTIN_SOURCE_KINDS: [&str; 8] = [
    "netease",
    "qq",
    "kugou",
    "qishui",
    "navidrome",
    "emby",
    "fnos",
    "itunes",
];
const FALLBACK_SOURCE: &str = "plugin";
const DEFAULT_ENTITLEMENT: &str = "full";
const DEFAULT_PLATFORM: &str = "music";
const ID_SEPARATOR: char = ':';
/// iOS `MusicTrackItem` 必填的字符串字段（另有数值字段 `durationSec`）。
pub const PORTABLE_REQUIRED_TEXT: [&str; 7] = [
    "id",
    "source",
    "sourceTrackId",
    "title",
    "artist",
    "album",
    "coverURL",
];

/// 跨端统一的曲目 id：内置/NAS 曲目统一使用 `<source>:<rawId>`，手机端自带前缀保留，桌面原生插件曲目补上插件 id。
pub fn portable_track_id(t: &MusicTrack) -> String {
    let src = portable_source(&t.platform);
    if BUILTIN_SOURCE_KINDS.contains(&src.as_str()) {
        let sid = strip_builtin_prefix(&t.id, &src, &t.plugin_id);
        return format!("{src}{ID_SEPARATOR}{sid}");
    }
    if t.id.contains(ID_SEPARATOR) {
        t.id.clone()
    } else {
        format!("{}{}{}", t.plugin_id, ID_SEPARATOR, t.id)
    }
}

fn strip_builtin_prefix<'a>(id: &'a str, src: &str, plugin_id: &str) -> &'a str {
    let trimmed = id.trim();
    if let Some(rest) = trimmed.strip_prefix(&format!("{src}{ID_SEPARATOR}")) {
        return rest;
    }
    if !plugin_id.is_empty() {
        if let Some(rest) = trimmed.strip_prefix(&format!("{plugin_id}{ID_SEPARATOR}")) {
            return rest;
        }
    }
    trimmed
}

/// 跨端去重键：消除 PC 与手机端在 NAS（`nas_<uuid>:` vs `navidrome:`）、MusicFree（`<id>:` vs `mf:<id>:`）
/// 与 idj1 音乐插件（`<pid>:` vs `plugin:<pid>:`）上的前缀差异。
pub fn canonical_track_key(t: &MusicTrack) -> String {
    let src = portable_source(&t.platform);
    let raw_pid = t.plugin_id.trim();
    let raw_id = t.id.trim();
    if BUILTIN_SOURCE_KINDS.contains(&src.as_str()) {
        let sid = strip_builtin_prefix(raw_id, &src, raw_pid);
        return format!("{src}{ID_SEPARATOR}{sid}");
    }
    let full = portable_track_id(t);
    let bare_full = strip_plugin_markers(&full);
    let bare_pid = strip_plugin_markers(raw_pid);
    if !bare_pid.is_empty() && bare_full.starts_with(&format!("{bare_pid}{ID_SEPARATOR}")) {
        bare_full.to_string()
    } else if !bare_pid.is_empty() && !raw_id.contains(ID_SEPARATOR) {
        format!("{bare_pid}{ID_SEPARATOR}{raw_id}")
    } else {
        bare_full.to_string()
    }
}

fn strip_plugin_markers(s: &str) -> &str {
    s.strip_prefix("plugin:")
        .or_else(|| s.strip_prefix("mf:"))
        .unwrap_or(s)
}

fn portable_source(platform: &str) -> String {
    let lower = platform.trim().to_ascii_lowercase();
    if PORTABLE_SOURCE_KINDS.contains(&lower.as_str()) {
        lower
    } else if lower == "jellyfin" {
        "emby".to_string()
    } else if lower.contains("飞牛") {
        "fnos".to_string()
    } else {
        FALLBACK_SOURCE.to_string()
    }
}

/// 桌面曲目 → 便携格式，包含 iOS 必填的 `id`、`source`、`sourceTrackId`、`title`、`artist`、`album`、`coverURL`、`durationSec`。
pub fn track_to_portable(t: &MusicTrack) -> Value {
    let src = portable_source(&t.platform);
    let pid = portable_track_id(t);
    let source_track_id = if BUILTIN_SOURCE_KINDS.contains(&src.as_str()) {
        strip_builtin_prefix(&t.id, &src, &t.plugin_id).to_string()
    } else if !t.plugin_id.is_empty() {
        pid.strip_prefix(&format!("plugin:{}{ID_SEPARATOR}", t.plugin_id))
            .or_else(|| pid.strip_prefix(&format!("{}{ID_SEPARATOR}", t.plugin_id)))
            .unwrap_or_else(|| t.id.rsplit(ID_SEPARATOR).next().unwrap_or(&t.id))
            .to_string()
    } else {
        t.id.rsplit(ID_SEPARATOR).next().unwrap_or(&t.id).to_string()
    };
    let mut item = json!({
        "id": pid,
        "source": src,
        "sourceTrackId": source_track_id,
        "title": t.title,
        "artist": t.artist,
        "album": t.album,
        "coverURL": t.cover,
        "durationSec": t.duration_ms as f64 / MS_PER_SECOND,
        "qualityLabel": t.quality_label,
        "entitlement": t.entitlement
    });
    if let Some(obj) = item.as_object_mut() {
        let is_builtin = BUILTIN_SOURCE_KINDS.contains(&src.as_str());
        let optional = [
            ("artistId", t.artist_id.as_deref()),
            ("albumId", t.album_id.as_deref()),
            ("extraHash", t.extra_hash.as_deref()),
            (
                "pluginId",
                Some(t.plugin_id.as_str()).filter(|p| !is_builtin && !p.is_empty() && *p != t.platform),
            ),
        ];
        for (key, value) in optional {
            if let Some(v) = value {
                obj.insert(key.into(), json!(v));
            }
        }
    }
    item
}

fn text(item: &Value, keys: &[&str]) -> Option<String> {
    keys.iter()
        .find_map(|k| item.get(*k).and_then(Value::as_str))
        .map(str::to_string)
}

/// 桌面原生曲目导出时 id 是 `pluginId:sourceTrackId`，导入时还原成原始 id；
/// 若 `sourceTrackId` 本身含 `:` 或手机端带有 `plugin:` 前缀，保留完整便携 id 避免往返丢前缀。
fn local_track_id(item: &Value, plugin_id: &str) -> Option<String> {
    let portable_id = text(item, &["id"]).filter(|s| !s.is_empty());
    let source_track_id = text(item, &["sourceTrackId", "sourceId"]).filter(|s| !s.is_empty());
    match (portable_id, source_track_id) {
        (Some(pid), Some(sid))
            if !sid.contains(ID_SEPARATOR) && pid == format!("{plugin_id}{ID_SEPARATOR}{sid}") =>
        {
            Some(sid)
        }
        (Some(pid), _) => Some(pid),
        (None, sid) => sid,
    }
}

/// 便携格式 → 桌面曲目。
fn track_from_portable_item(item: &Value) -> Option<MusicTrack> {
    let title = text(item, &["title"]).filter(|s| !s.is_empty())?;
    let platform = text(item, &["source", "platform"]).unwrap_or_else(|| DEFAULT_PLATFORM.into());
    let plugin_id = text(item, &["pluginId"]).unwrap_or_else(|| platform.clone());
    let id = local_track_id(item, &plugin_id)?;
    let duration_ms = item.get("durationMs").and_then(Value::as_i64).or_else(|| {
        let sec = item.get("durationSec").and_then(Value::as_f64)?;
        Some((sec * MS_PER_SECOND) as i64)
    });
    Some(MusicTrack {
        id,
        plugin_id,
        platform,
        title,
        artist: text(item, &["artist"]).unwrap_or_default(),
        album: text(item, &["album"]).unwrap_or_default(),
        cover: text(item, &["coverURL", "cover"]).unwrap_or_default(),
        duration_ms: duration_ms.unwrap_or(0),
        quality_label: text(item, &["qualityLabel"]).unwrap_or_default(),
        entitlement: text(item, &["entitlement"]).unwrap_or_else(|| DEFAULT_ENTITLEMENT.into()),
        extra_hash: text(item, &["extraHash"]),
        artist_id: text(item, &["artistId"]),
        album_id: text(item, &["albumId"]),
        ..Default::default()
    })
}

/// 解析一条云端收藏：先按旧版桌面格式，再按便携格式。
pub fn track_from_portable(item: &Value) -> Option<MusicTrack> {
    serde_json::from_value::<MusicTrack>(item.clone())
        .ok()
        .or_else(|| track_from_portable_item(item))
}

/// iOS `MusicTrackItem` 的必填字段是否齐全；缺一个整份归档都解不开。
fn is_portable_track(item: &Value) -> bool {
    let has_text = |k: &str| item.get(k).is_some_and(Value::is_string);
    PORTABLE_REQUIRED_TEXT.iter().all(|k| has_text(k))
        && item.get("durationSec").is_some_and(Value::is_number)
}

fn portable_item_rank(item: &Value) -> u8 {
    let id = item.get("id").and_then(Value::as_str).unwrap_or("");
    let src = item.get("source").and_then(Value::as_str).unwrap_or("");
    let mobile_prefixed = id.starts_with("plugin:")
        || id.starts_with("mf:")
        || (BUILTIN_SOURCE_KINDS.contains(&src) && id.starts_with(&format!("{src}{ID_SEPARATOR}")));
    let mut rank = 0u8;
    if is_portable_track(item) {
        rank += 2;
    }
    if mobile_prefixed {
        rank += 4;
    }
    if item
        .get("streamURL")
        .and_then(Value::as_str)
        .is_some_and(|s| !s.is_empty())
    {
        rank += 1;
    }
    rank
}

/// 便携格式的云端条目原样保留（不丢手机端字段），旧版桌面格式转成便携格式，按跨端规范键去重，再追加桌面独有的曲目。
/// 返回 `(去重后的收藏列表, 从云端清理掉的重复旧条目 id 列表)`。
pub fn export_favorites_with_cleanup(
    remote: Option<&Vec<Value>>,
    local: &[MusicTrack],
) -> (Vec<Value>, Vec<String>) {
    let remote = remote.map(Vec::as_slice).unwrap_or_default();
    let mut out: Vec<Value> = Vec::new();
    let mut key_to_idx: std::collections::HashMap<String, usize> = std::collections::HashMap::new();
    let mut dropped_remote_ids: Vec<String> = Vec::new();

    for raw in remote {
        let converted = if is_portable_track(raw) {
            raw.clone()
        } else if let Some(t) = track_from_portable(raw) {
            track_to_portable(&t)
        } else {
            continue;
        };
        let raw_id = converted
            .get("id")
            .and_then(Value::as_str)
            .unwrap_or("")
            .to_string();
        let ckey = track_from_portable(&converted)
            .map(|t| canonical_track_key(&t))
            .unwrap_or_else(|| raw_id.clone());
        if let Some(&idx) = key_to_idx.get(&ckey) {
            let cur_id = out[idx]
                .get("id")
                .and_then(Value::as_str)
                .unwrap_or("")
                .to_string();
            if portable_item_rank(&converted) > portable_item_rank(&out[idx]) {
                if !cur_id.is_empty() && cur_id != raw_id {
                    dropped_remote_ids.push(cur_id);
                }
                out[idx] = converted;
            } else if !raw_id.is_empty() && raw_id != cur_id {
                dropped_remote_ids.push(raw_id);
            }
        } else {
            key_to_idx.insert(ckey, out.len());
            out.push(converted);
        }
    }

    let mut seen_ids: HashSet<String> = out
        .iter()
        .filter_map(|v| v.get("id").and_then(Value::as_str).map(str::to_string))
        .collect();
    let mut seen_keys: HashSet<String> = key_to_idx.into_keys().collect();

    for t in local {
        let pid = portable_track_id(t);
        let ckey = canonical_track_key(t);
        if seen_ids.contains(&pid) || seen_keys.contains(&ckey) {
            continue;
        }
        seen_ids.insert(pid);
        seen_keys.insert(ckey);
        out.push(track_to_portable(t));
    }
    (out, dropped_remote_ids)
}

/// 便携格式的云端条目原样保留（不丢手机端字段），旧版桌面格式转成便携格式，再追加桌面独有的曲目。
pub fn export_favorites(remote: Option<&Vec<Value>>, local: &[MusicTrack]) -> Vec<Value> {
    export_favorites_with_cleanup(remote, local).0
}

/// 清理桌面本机音乐收藏中的跨端重复条目（保留优先级更高的条目）。
pub fn dedup_local_music_favorites(list: &mut Vec<MusicTrack>) -> bool {
    let mut out: Vec<MusicTrack> = Vec::with_capacity(list.len());
    let mut key_to_idx: std::collections::HashMap<String, usize> = std::collections::HashMap::new();
    let mut changed = false;

    let rank = |t: &MusicTrack| -> u8 {
        let mut r = 0u8;
        if t.id.starts_with("plugin:") || t.id.starts_with("mf:") || t.plugin_id.starts_with("mf:") {
            r += 2;
        }
        if !t.cover.trim().is_empty() {
            r += 1;
        }
        r
    };

    for tr in list.drain(..) {
        if tr.id.trim().is_empty() {
            changed = true;
            continue;
        }
        let ckey = canonical_track_key(&tr);
        if let Some(&idx) = key_to_idx.get(&ckey) {
            changed = true;
            if rank(&tr) > rank(&out[idx]) {
                out[idx] = tr;
            }
        } else {
            key_to_idx.insert(ckey, out.len());
            out.push(tr);
        }
    }
    *list = out;
    changed
}

/// 按 id 把桌面条目覆盖到云端同 id 条目上，保留桌面不认识的字段（如 LX 的 `sources`、`homepage`）；
/// 云端独有的条目原样保留。
pub fn overlay_by_id(remote: Option<&Vec<Value>>, local: Vec<Value>, id_key: &str) -> Vec<Value> {
    let remote = remote.map(Vec::as_slice).unwrap_or_default();
    let id_of = |v: &Value| v.get(id_key).and_then(Value::as_str).map(str::to_string);
    let local_ids: HashSet<String> = local.iter().filter_map(id_of).collect();
    let mut out: Vec<Value> = local
        .into_iter()
        .map(|item| {
            let id = id_of(&item);
            let found = remote.iter().find(|r| id.is_some() && id_of(r) == id);
            let mut merged: Map<String, Value> =
                found.and_then(Value::as_object).cloned().unwrap_or_default();
            merged.extend(item.as_object().cloned().unwrap_or_default());
            Value::Object(merged)
        })
        .collect();
    out.extend(
        remote
            .iter()
            .filter(|r| id_of(r).is_none_or(|id| !local_ids.contains(&id)))
            .cloned(),
    );
    out
}
