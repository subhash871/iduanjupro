//! 插件条目写回：安装 / 更新 / 卸载，以及 Cookie 并集合并（Cookie 不参与三方比较）。

use super::doc::Fields;
use super::fragment::{shareable_settings, STORAGE_FILE};
use super::view::{items_at, PLUGIN_BUNDLES};
use crate::library::LibraryStore;
use crate::models::{InstalledPlugin, PluginArchive};
use crate::plugin_runtime::{load_plugin_cookies, save_plugin_cookies, StoredCookie};
use crate::security::{is_safe_plugin_component, is_safe_plugin_entry};
use serde_json::Value;
use std::collections::HashMap;
use std::path::Path;

const MS_PER_SECOND: f64 = 1000.0;
const DEFAULT_COOKIE_PATH: &str = "/";

/// 卸载插件，与 `plugin.remove` 一致。
pub fn remove_plugin(store: &mut LibraryStore, id: &str) {
    store.state.plugins.retain(|p| p.id != id);
    store.state.account_profiles.remove(id);
    store.state.novel_shelf.retain(|r| r.plugin_id != id);
    store.remove_plugin_dir(id);
}

fn string_map(value: Option<&Value>) -> HashMap<String, String> {
    let Some(obj) = value.and_then(Value::as_object) else {
        return HashMap::new();
    };
    obj.iter()
        .filter_map(|(k, v)| Some((k.clone(), v.as_str()?.to_string())))
        .collect()
}

fn string_vec(value: Option<&Value>) -> Vec<String> {
    let items = value
        .and_then(Value::as_array)
        .map(Vec::as_slice)
        .unwrap_or_default();
    items
        .iter()
        .filter_map(Value::as_str)
        .map(str::to_string)
        .collect()
}

/// `storageJson` 变化时写入，缺失时删除文件。
fn sync_storage(dir: &Path, next: Option<&Value>, current: Option<&Value>) -> Result<(), String> {
    if next == current {
        return Ok(());
    }
    let path = dir.join(STORAGE_FILE);
    match next.and_then(Value::as_str).filter(|s| !s.is_empty()) {
        Some(text) => std::fs::write(&path, text).map_err(|e| format!("写入插件存储失败：{}", e)),
        None if path.exists() => std::fs::remove_file(&path).map_err(|e| format!("删除插件存储失败：{}", e)),
        None => Ok(()),
    }
}

/// 写回一个插件条目；脚本没变时不重写插件文件。返回是否写回成功。
pub fn upsert_plugin(store: &mut LibraryStore, id: &str, fields: &Fields, current: Option<&Fields>) -> bool {
    let Some(text) = fields.get("bundleText").and_then(Value::as_str) else {
        return false;
    };
    let Ok(archive) = serde_json::from_str::<PluginArchive>(text) else {
        return false;
    };
    if archive.manifest.id != id
        || !is_safe_plugin_component(id)
        || !is_safe_plugin_entry(&archive.manifest.entry)
        || !archive.files.contains_key(&archive.manifest.entry)
    {
        return false;
    }
    let bundle_changed = current.and_then(|c| c.get("bundleText")) != fields.get("bundleText");
    if bundle_changed && store.write_plugin_files(id, text, &archive.files).is_err() {
        return false;
    }
    let dir = store.plugin_dir(id);
    if sync_storage(
        &dir,
        fields.get("storageJson"),
        current.and_then(|c| c.get("storageJson")),
    )
    .is_err()
    {
        return false;
    }
    let incoming = IncomingPlugin {
        enabled: fields.get("enabled").and_then(Value::as_bool).unwrap_or(true),
        origin: fields.get("origin").and_then(Value::as_str).map(str::to_string),
        settings: string_map(fields.get("settings")),
        extra_domains: string_vec(fields.get("extraDomains")),
    };
    match store.state.plugins.iter_mut().find(|p| p.id == id) {
        Some(existing) => incoming.update(existing, archive, bundle_changed),
        None => store.state.plugins.push(incoming.install(id, archive)),
    }
    true
}

struct IncomingPlugin {
    enabled: bool,
    origin: Option<String>,
    settings: HashMap<String, String>,
    extra_domains: Vec<String>,
}

impl IncomingPlugin {
    /// 赋值语义；secret 设置不出本机，保留本机原值。
    fn update(self, existing: &mut InstalledPlugin, archive: PluginArchive, bundle_changed: bool) {
        let shared = shareable_settings(existing);
        existing.settings.retain(|k, _| !shared.contains_key(k));
        existing.settings.extend(self.settings);
        existing.manifest = archive.manifest;
        existing.enabled = self.enabled;
        existing.origin_url = self.origin;
        existing.extra_domains = self.extra_domains;
        if bundle_changed {
            existing.cached_categories.clear();
        }
    }

    fn install(self, id: &str, archive: PluginArchive) -> InstalledPlugin {
        InstalledPlugin {
            id: id.to_string(),
            manifest: archive.manifest,
            enabled: self.enabled,
            origin_url: self.origin,
            settings: self.settings,
            extra_domains: self.extra_domains,
            cached_categories: Vec::new(),
            installed_at_ms: chrono::Utc::now().timestamp_millis(),
            last_latency_ms: None,
            last_error: None,
        }
    }
}

/// 兼容 `expiresMs`（毫秒）与 Apple `expiresEpoch`（秒）。
fn parse_cookie(ck: &Value) -> Option<StoredCookie> {
    let text = |k: &str| ck.get(k).and_then(Value::as_str).map(str::to_string);
    let name = text("name").filter(|s| !s.is_empty())?;
    let domain = text("domain").filter(|s| !s.is_empty())?;
    let expires_ms = ck.get("expiresMs").and_then(Value::as_i64).or_else(|| {
        let sec = ck.get("expiresEpoch").and_then(Value::as_f64)?;
        Some((sec * MS_PER_SECOND) as i64)
    });
    Some(StoredCookie {
        name,
        value: text("value").unwrap_or_default(),
        domain,
        path: text("path").unwrap_or_else(|| DEFAULT_COOKIE_PATH.to_string()),
        secure: ck.get("secure").and_then(Value::as_bool).unwrap_or(false),
        expires_ms,
    })
}

/// 云端插件条目里的 Cookie 并入本机已安装插件，同名同域同路径以云端为准。
pub fn merge_remote_cookies(store: &LibraryStore, portable: &Value) {
    let Some(items) = items_at(portable, &PLUGIN_BUNDLES) else {
        return;
    };
    for item in items {
        let id = item.get("id").and_then(Value::as_str).unwrap_or_default();
        let Some(list) = item.get("cookies").and_then(Value::as_array) else {
            continue;
        };
        if !store.state.plugins.iter().any(|p| p.id == id) {
            continue;
        }
        let dir = store.plugin_dir(id);
        let mut cookies = load_plugin_cookies(&dir);
        for incoming in list.iter().filter_map(parse_cookie) {
            cookies.retain(|c| {
                !(c.name == incoming.name && c.domain == incoming.domain && c.path == incoming.path)
            });
            cookies.push(incoming);
        }
        save_plugin_cookies(&dir, &cookies, true);
    }
}
