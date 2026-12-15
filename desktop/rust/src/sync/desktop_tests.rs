//! 桌面适配层：首页设置、开关、删除记录、插件按字段合并。

use super::test_support::{bundle_text, cms, edit_portable, phone_archive, sync_round, temp_store};
use serde_json::json;

#[test]
fn plugin_paths_stay_in_plugin_directory_for_install_restore_and_remove() {
    let mut t = temp_store("plugin_paths");
    let sentinel = t.store.data_dir.join("outside.js");
    std::fs::write(&sentinel, "keep").unwrap();
    for id in ["", ".", "..", "../other", "com.example.", "CON"] {
        assert_eq!(
            t.store.plugin_dir(id).parent(),
            Some(t.store.plugins_dir.as_path())
        );
        assert!(t.store.write_plugin_files(id, "{}", &Default::default()).is_err());
        t.store.remove_plugin_dir(id);
        assert_eq!(std::fs::read_to_string(&sentinel).unwrap(), "keep");
    }

    let mut escaped: serde_json::Value = serde_json::from_str(&bundle_text("p1", "1.0.0")).unwrap();
    escaped["manifest"]["entry"] = json!("../../outside.js");
    escaped["files"]["../../outside.js"] = json!("export default {};");
    let remote = phone_archive(json!({ "pluginBundles": [
        { "id": "..", "bundleText": bundle_text("..", "1.0.0") },
        { "id": "p1", "bundleText": escaped.to_string() },
        { "id": "p2", "bundleText": bundle_text("other", "1.0.0") }
    ]}));
    sync_round(&mut t.store, Some(&remote), None);
    assert!(t.store.state.plugins.is_empty());
    assert_eq!(std::fs::read_to_string(&sentinel).unwrap(), "keep");

    let remote = phone_archive(json!({ "pluginBundles": [
        { "id": "p1", "bundleText": bundle_text("p1", "1.0.0") }
    ]}));
    sync_round(&mut t.store, Some(&remote), None);
    let mut legacy = t.store.state.plugins[0].clone();
    legacy.manifest.entry = "../../outside.js".into();
    assert!(t.store.read_plugin_entry(&legacy).is_err());
}

#[test]
fn desktop_home_prefs_survive_stale_remote() {
    let mut t = temp_store("home");
    let s = &mut t.store.state.settings;
    s.enable_tvbox = true;
    s.home_source_order = vec!["a".into(), "b".into()];
    s.hidden_home_sources = vec!["x".into()];
    let remote = phone_archive(json!({
        "homePrefs": { "showTVBoxTab": true, "homeOrder": ["a", "b"], "homeHidden": ["x"], "showMusicTab": false }
    }));
    let first = sync_round(&mut t.store, Some(&remote), None);

    // 本机改动：关掉 TVBox、调换排序、取消全部隐藏
    let s = &mut t.store.state.settings;
    s.enable_tvbox = false;
    s.home_source_order = vec!["b".into(), "a".into()];
    s.hidden_home_sources.clear();
    let second = sync_round(&mut t.store, Some(&first.upload), Some(&first.base));

    let s = &t.store.state.settings;
    assert!(!s.enable_tvbox, "本机关掉的开关不能被云端旧值打开");
    assert_eq!(s.home_source_order, vec!["b", "a"]);
    assert!(s.hidden_home_sources.is_empty(), "取消全部隐藏要保留");
    let hp = &second.upload["portable"]["homePrefs"];
    assert_eq!(hp["showTVBoxTab"], json!(false));
    assert_eq!(hp["homeOrder"], json!(["b", "a"]));
    assert_eq!(
        hp["homeHidden"],
        json!([]),
        "空数组也要导出，手机端才能收到「取消全部隐藏」"
    );
    assert_eq!(hp["showMusicTab"], json!(false), "桌面不认识的键原样保留");
}

#[test]
fn remote_switch_off_reaches_desktop() {
    let mut t = temp_store("switch");
    let s = &mut t.store.state.settings;
    s.show_adult = true;
    s.enable_maccms = true;
    s.hidden_home_sources = vec!["x".into()];
    s.home_aliases.insert("p1".into(), "别名".into());
    let remote = phone_archive(json!({ "adultUnlocked": true, "homePrefs": { "enableCMS": true } }));
    let first = sync_round(&mut t.store, Some(&remote), None);

    // 手机端：关掉开关、清空隐藏和别名（按约定导出空值）
    let phone = edit_portable(&first.upload, |p| {
        p.insert("adultUnlocked".into(), json!(false));
        p["homePrefs"]["enableCMS"] = json!(false);
        p["homePrefs"]["homeHidden"] = json!([]);
        p["homePrefs"]["homeAliases"] = json!({});
    });
    let second = sync_round(&mut t.store, Some(&phone), Some(&first.base));

    let s = &t.store.state.settings;
    assert!(!s.show_adult, "手机关掉的成人开关要传到桌面");
    assert!(!s.enable_maccms, "手机关掉的采集站开关要传到桌面");
    assert!(s.hidden_home_sources.is_empty(), "云端空数组按赋值处理");
    assert!(s.home_aliases.is_empty(), "云端空对象按赋值处理");
    assert_eq!(second.upload["portable"]["adultUnlocked"], json!(false));
    assert_eq!(second.upload["portable"]["homePrefs"]["homeAliases"], json!({}));
}

#[test]
fn first_sync_without_base_takes_remote_switch_off() {
    let mut t = temp_store("nobase");
    t.store.state.settings.enable_maccms = true;
    let remote = phone_archive(json!({ "homePrefs": { "enableCMS": false } }));
    sync_round(&mut t.store, Some(&remote), None);
    assert!(
        !t.store.state.settings.enable_maccms,
        "没有基线时云端有值就取云端"
    );
}

#[test]
fn remote_tombstone_removes_unchanged_desktop_item() {
    let mut t = temp_store("tomb");
    t.store.state.maccms_sites = vec![cms("a", "A"), cms("b", "B")];
    let first = sync_round(&mut t.store, Some(&phone_archive(json!({}))), None);

    let phone = edit_portable(&first.upload, |p| {
        p["cmsSites"].as_array_mut().unwrap().retain(|s| s["key"] != "b");
        p.insert(
            "configTombstones".into(),
            json!({ "cmsSites": { "b": 1_799_000_000_000_i64 } }),
        );
    });
    let second = sync_round(&mut t.store, Some(&phone), Some(&first.base));

    let keys: Vec<&str> = t
        .store
        .state
        .maccms_sites
        .iter()
        .map(|s| s.key.as_str())
        .collect();
    assert_eq!(keys, vec!["a"]);
    assert_eq!(
        second.upload["portable"]["configTombstones"]["cmsSites"]["b"],
        json!(1_799_000_000_000_i64)
    );
}

#[test]
fn desktop_delete_writes_tombstone_and_is_not_restored() {
    let mut t = temp_store("localdel");
    t.store.state.maccms_sites = vec![cms("a", "A"), cms("b", "B")];
    t.store.state.subscriptions.clear();
    let first = sync_round(&mut t.store, Some(&phone_archive(json!({}))), None);

    t.store.state.maccms_sites.retain(|s| s.key != "a");
    let second = sync_round(&mut t.store, Some(&first.upload), Some(&first.base));

    assert!(
        t.store.state.maccms_sites.iter().all(|s| s.key != "a"),
        "云端旧条目不能把本机删除的站点带回来"
    );
    let sites = second.upload["portable"]["cmsSites"].as_array().unwrap();
    assert!(sites.iter().all(|s| s["key"] != "a"));
    assert!(second.upload["portable"]["configTombstones"]["cmsSites"]["a"].is_i64());
    assert!(second.base.tombstones["cmsSites"].contains_key("a"));
}

#[test]
fn remote_cms_update_applies_to_existing_site() {
    let mut t = temp_store("cmsupd");
    t.store.state.maccms_sites = vec![cms("a", "A")];
    let first = sync_round(&mut t.store, Some(&phone_archive(json!({}))), None);
    let phone = edit_portable(&first.upload, |p| {
        p["cmsSites"][0]["name"] = json!("A2");
        p["cmsSites"][0]["enabled"] = json!(false);
    });
    sync_round(&mut t.store, Some(&phone), Some(&first.base));
    let site = &t.store.state.maccms_sites[0];
    assert_eq!(
        (site.name.as_str(), site.enabled),
        ("A2", false),
        "云端改过的已有站点要更新"
    );
}

#[test]
fn plugin_fields_merge_and_remote_delete_uninstalls() {
    let mut t = temp_store("plugin");
    let remote = phone_archive(json!({ "pluginBundles": [
        { "id": "p1", "enabled": true, "bundleText": bundle_text("p1", "1.0.0"), "settings": { "q": "720" } },
        { "id": "p2", "enabled": true, "bundleText": bundle_text("p2", "1.0.0") }
    ]}));
    let first = sync_round(&mut t.store, Some(&remote), None);
    assert_eq!(t.store.state.plugins.len(), 2);

    t.store
        .state
        .plugins
        .iter_mut()
        .find(|p| p.id == "p1")
        .unwrap()
        .enabled = false;
    let phone = edit_portable(&first.upload, |p| {
        let bundles = p["pluginBundles"].as_array_mut().unwrap();
        bundles.retain(|b| b["id"] != "p2");
        bundles[0]["bundleText"] = json!(bundle_text("p1", "2.0.0"));
        bundles[0]["settings"] = json!({ "q": "1080" });
        p.insert(
            "configTombstones".into(),
            json!({ "pluginBundles": { "p2": 1_799_000_000_000_i64 } }),
        );
    });
    sync_round(&mut t.store, Some(&phone), Some(&first.base));

    let p1 = t.store.state.plugins.iter().find(|p| p.id == "p1").unwrap();
    assert!(!p1.enabled, "本机关掉插件要保留");
    assert_eq!(p1.manifest.version, "2.0.0", "云端升级的脚本要拉下来");
    assert_eq!(
        p1.settings.get("q").map(String::as_str),
        Some("1080"),
        "插件设置不再本机优先"
    );
    let bundle = std::fs::read_to_string(t.store.plugin_dir("p1").join("bundle.idjplugin")).unwrap();
    assert!(bundle.contains("2.0.0"));
    assert!(
        t.store.state.plugins.iter().all(|p| p.id != "p2"),
        "云端删除记录要卸载插件"
    );
    assert!(!t.store.plugin_dir("p2").exists());
}

#[test]
fn manual_import_replaces_folders_and_aliases() {
    let mut t = temp_store("import");
    t.store
        .state
        .settings
        .home_aliases
        .insert("old".into(), "旧名".into());
    let archive = phone_archive(json!({ "homePrefs": {
        "homeAliases": { "plugin:p1": "新名" },
        "homeFolders": [{ "id": "f1", "name": "合集", "sourceKeys": ["plugin:p1", "cms:c1"] }]
    }}));
    let raw = crate::library::encode_idjbackup(&archive).unwrap();
    t.store.import_idjbackup(&raw).unwrap();
    let s = &t.store.state.settings;
    assert_eq!(s.home_aliases.get("p1").map(String::as_str), Some("新名"));
    assert!(
        !s.home_aliases.contains_key("old"),
        "别名表整体是一个值，没有基线时取云端"
    );
    assert_eq!(s.home_folders[0].source_keys, vec!["p1", "c1"]);
}

#[test]
fn desktop_preserves_mobile_home_prefixes_on_round_trip() {
    let mut t = temp_store("prefix");
    let remote = phone_archive(json!({
        "cmsSites": [{ "key": "ffzy", "name": "非凡", "api": "https://ffzy.example/api", "enabled": true }],
        "homePrefs": {
            "homeAliases": { "site:cms:ffzy": "非凡资源", "site:plugin:p1": "红果" },
            "pinnedSearchSources": ["cms:ffzy", "plugin:p1"],
            "homeFolders": [{
                "id": "f1",
                "name": "短剧",
                "sourceKeys": ["site:cms:ffzy", "site:plugin:p1"],
                "lastActiveKey": "site:cms:ffzy"
            }]
        }
    }));
    let first = sync_round(&mut t.store, Some(&remote), None);
    let hp = &first.upload["portable"]["homePrefs"];
    assert_eq!(hp["homeAliases"]["site:cms:ffzy"], json!("非凡资源"));
    assert_eq!(hp["homeAliases"]["site:plugin:p1"], json!("红果"));
    assert_eq!(hp["pinnedSearchSources"], json!(["cms:ffzy", "plugin:p1"]));
    assert_eq!(
        hp["homeFolders"][0]["sourceKeys"],
        json!(["site:cms:ffzy", "site:plugin:p1"])
    );
    assert_eq!(hp["homeFolders"][0]["lastActiveKey"], json!("site:cms:ffzy"));

    // 桌面修改该采集站别名后再次同步，仍保留 site:cms:ffzy 前缀，不破坏移动端分类
    t.store
        .state
        .settings
        .home_aliases
        .insert("ffzy".into(), "非凡新名".into());
    let second = sync_round(&mut t.store, Some(&first.upload), Some(&first.base));
    let hp2 = &second.upload["portable"]["homePrefs"];
    assert_eq!(hp2["homeAliases"]["site:cms:ffzy"], json!("非凡新名"));
    assert!(hp2["homeAliases"].get("ffzy").is_none());
}
