//! 同步 v2 的段映射、blob、缓存与传输规划单元测试。

use super::test_support::phone_archive;
use super::v2_blob::{deflate_raw, inflate_verified, sha256_hex};
use super::v2_cache::BlobCache;
use super::v2_json::canonical_bytes;
use super::v2_manifest::{Manifest, SegmentRef, SEGMENTS, VERSION};
use super::v2_plan;
use super::v2_segment;
use base64::{engine::general_purpose::STANDARD as B64, Engine as _};
use serde_json::{json, Value};
use std::collections::{BTreeMap, BTreeSet};
use std::path::PathBuf;

fn b64(bytes: &[u8]) -> String {
    B64.encode(bytes)
}

fn same_json(left: &Value, right: &Value) -> bool {
    canonical_bytes(left) == canonical_bytes(right)
}

fn archive_with_files() -> Value {
    let mut archive = phone_archive(json!({ "cmsSites": [] }));
    archive["pluginFiles"] = json!({ "p1": { "main.js": b64(b"// p1") } });
    archive["tvboxFiles"] =
        json!({ "tvbox_store_v2.json": b64(b"{}"), "repos/main.json": b64(br#"{"a":1}"#) });
    archive["novelFiles"] = json!({ "android-books/a/book.json": b64(b"{}") });
    archive["legadoSourcesBase64"] = json!(b64(br#"{"bookSourceUrl":"x"}"#));
    archive
}

/// 只有一个用例会用到临时目录；用 uuid 避免并发冲突。
fn temp_dir(tag: &str) -> PathBuf {
    let dir = std::env::temp_dir().join(format!("idj_v2_{tag}_{}", uuid::Uuid::new_v4().simple()));
    std::fs::create_dir_all(&dir).expect("创建临时目录");
    dir
}

#[test]
fn segment_join_restores_exact_file_key_shapes() {
    let archive = archive_with_files();
    let joined = v2_segment::join(&v2_segment::split(&archive).expect("拆分段")).expect("还原归档");
    assert_eq!(
        joined["pluginFiles"]["p1"]["main.js"],
        json!(b64(b"// p1")),
        "pluginFiles 必须是嵌套对象"
    );
    assert_eq!(
        joined["tvboxFiles"]["repos/main.json"],
        json!(b64(br#"{"a":1}"#)),
        "tvboxFiles 的键是完整路径"
    );
    assert!(
        joined["tvboxFiles"].get("repos").is_none(),
        "tvboxFiles 不能还原成嵌套对象"
    );
    assert_eq!(
        joined["novelFiles"]["android-books/a/book.json"],
        json!(b64(b"{}"))
    );
    assert!(
        joined["novelFiles"].get("android-books").is_none(),
        "novelFiles 不能还原成嵌套对象"
    );
    assert_eq!(joined["legadoSourcesBase64"], archive["legadoSourcesBase64"]);
    assert!(same_json(&joined["portable"], &archive["portable"]));
}

#[test]
fn segment_join_keeps_other_prefs_fields() {
    let mut archive = phone_archive(json!({}));
    archive["defaultsPlistBase64"] = json!("TkVX");
    archive["androidPrefsBase64"] = json!("T0xE");
    archive["pluginsIndexBase64"] = json!("SU5EWA==");
    archive["customTopLevel"] = json!({ "k": [1, 2.5] });
    let joined = v2_segment::join(&v2_segment::split(&archive).expect("拆分段")).expect("还原归档");
    let kept = [
        "magic",
        "version",
        "appVersion",
        "createdAt",
        "defaultsPlistBase64",
        "androidPrefsBase64",
        "pluginsIndexBase64",
        "customTopLevel",
    ];
    for key in kept {
        assert!(same_json(&joined[key], &archive[key]), "prefs 必须保留 {key}");
    }
    assert!(joined.get("portable").is_some());
}

#[test]
fn segment_split_excludes_jar_and_novel_local_content() {
    let mut archive = phone_archive(json!({}));
    archive["tvboxFiles"] = json!({
        "local/spider.jar": b64(b"jar"),
        "local/SPIDER.JAR": b64(b"JAR"),
        "local/config.json": b64(b"{}"),
        "tvbox_store_v2.json": b64(b"{}")
    });
    archive["novelFiles"] =
        json!({ "novel-local.txt": b64(b"local"), "android-books/a/book.json": b64(b"{}") });
    let joined = v2_segment::join(&v2_segment::split(&archive).expect("拆分段")).expect("还原归档");
    let tvbox = joined["tvboxFiles"].as_object().expect("tvboxFiles 是对象");
    assert!(!tvbox.contains_key("local/spider.jar"));
    assert!(!tvbox.contains_key("local/SPIDER.JAR"));
    assert!(tvbox.contains_key("local/config.json"));
    assert!(tvbox.contains_key("tvbox_store_v2.json"));
    let novels = joined["novelFiles"].as_object().expect("novelFiles 是对象");
    assert!(!novels.contains_key("novel-local.txt"));
    assert!(novels.contains_key("android-books/a/book.json"));
}

#[test]
fn segment_without_legado_or_portable_stays_minimal() {
    let mut archive = phone_archive(json!({}));
    if let Some(root) = archive.as_object_mut() {
        root.remove("portable");
    }
    let segments = v2_segment::split(&archive).expect("拆分段");
    assert_eq!(segments["portable"], b"null");
    assert!(segments["legado"].is_empty());
    let joined = v2_segment::join(&segments).expect("还原归档");
    assert!(joined.get("portable").is_none());
    assert!(joined.get("legadoSourcesBase64").is_none());
    assert!(joined["pluginFiles"].is_object());
}

#[test]
fn blob_round_trips_and_verifies_length_and_hash() {
    let raw = br#"{"a":1}"#;
    let blob = deflate_raw(raw).expect("压缩段");
    assert!(!blob.starts_with(b"IDJB"), "blob 不带 IDJB 头");
    assert_eq!(
        inflate_verified(&blob, &sha256_hex(raw), raw.len() as u64).expect("解压段"),
        raw.to_vec()
    );
    assert!(inflate_verified(&blob, &sha256_hex(b"other"), raw.len() as u64).is_err());
    assert!(inflate_verified(&blob, &sha256_hex(raw), raw.len() as u64 + 1).is_err());
}

#[test]
fn cache_round_trips_and_drops_corrupted_entry() {
    let dir = temp_dir("cache");
    let cache = BlobCache::new(&dir).expect("打开缓存");
    let raw = b"segment-raw".to_vec();
    let sha = sha256_hex(&raw);
    cache.store(&sha, &raw).expect("写入缓存");
    assert!(cache.has(&sha));
    assert_eq!(cache.load(&sha, raw.len() as u64), Some(raw.clone()));

    std::fs::write(dir.join("sync2").join("blobs").join(&sha), b"broken").expect("破坏缓存");
    assert_eq!(cache.load(&sha, raw.len() as u64), None, "损坏缓存按未命中处理");
    assert!(!cache.has(&sha), "损坏缓存文件会被删除");

    cache.store(&sha, &raw).expect("重写缓存");
    assert_eq!(
        cache.load(&sha, raw.len() as u64 + 1),
        None,
        "长度不符按未命中处理"
    );
    let _ = std::fs::remove_dir_all(&dir);
}

#[test]
fn cache_prune_keeps_listed_segments_and_clears_tmp() {
    let dir = temp_dir("prune");
    let cache = BlobCache::new(&dir).expect("打开缓存");
    let keep_raw = b"keep".to_vec();
    let drop_raw = b"drop".to_vec();
    cache.store(&sha256_hex(&keep_raw), &keep_raw).expect("写入缓存");
    cache.store(&sha256_hex(&drop_raw), &drop_raw).expect("写入缓存");
    let blobs = dir.join("sync2").join("blobs");
    let leftover = blobs.join("abcdef.tmp");
    std::fs::write(&leftover, b"half").expect("模拟写入中断");
    let keep: BTreeSet<String> = [sha256_hex(&keep_raw)].into_iter().collect();
    cache.prune(&keep).expect("剪枝");
    assert!(cache.has(&sha256_hex(&keep_raw)));
    assert!(!cache.has(&sha256_hex(&drop_raw)));
    assert!(!leftover.exists(), "剪枝要清掉写入中断留下的 .tmp");
    let _ = std::fs::remove_dir_all(&dir);
}

fn manifest_from(tokens: &[(&str, &str)]) -> Manifest {
    let segments = tokens
        .iter()
        .map(|(name, token)| {
            (
                name.to_string(),
                SegmentRef {
                    sha256: sha256_hex(token.as_bytes()),
                    bytes: token.len() as u64,
                },
            )
        })
        .collect::<BTreeMap<_, _>>();
    Manifest {
        version: VERSION,
        segments,
    }
}

#[test]
fn plan_uploads_only_segments_whose_hash_changed() {
    let remote = manifest_from(&[
        ("prefs", "a"),
        ("portable", "old"),
        ("plugins", "c"),
        ("tvbox", "d"),
        ("novels", "e"),
        ("legado", "f"),
    ]);
    let local = manifest_from(&[
        ("prefs", "a"),
        ("portable", "new"),
        ("plugins", "c"),
        ("tvbox", "d"),
        ("novels", "e"),
        ("legado", "f"),
    ]);
    let cached = |_: &SegmentRef| true;
    let plan = v2_plan::plan(Some(&remote), Some(&local), &cached);
    assert_eq!(plan.uploads, vec!["portable".to_string()]);
    assert!(plan.downloads.is_empty());
    assert!(plan.manifest_put);
}

#[test]
fn plan_skips_everything_when_all_segments_match() {
    let tokens: Vec<(&str, &str)> = SEGMENTS.iter().map(|name| (*name, "same")).collect();
    let remote = manifest_from(&tokens);
    let local = manifest_from(&tokens);
    let plan = v2_plan::plan(Some(&remote), Some(&local), &|_| true);
    assert!(plan.uploads.is_empty());
    assert!(plan.downloads.is_empty());
    assert!(!plan.manifest_put, "六段描述符全同则一个 PUT 都没有");
}

#[test]
fn orphan_blobs_are_previous_exclusive_only() {
    let previous = manifest_from(&[
        ("prefs", "old"),
        ("portable", "kept"),
        ("plugins", "gone"),
        ("tvbox", "tv"),
        ("novels", "n"),
        ("legado", "l"),
    ]);
    let current = manifest_from(&[
        ("prefs", "cur"),
        ("portable", "kept"),
        ("plugins", "cur-p"),
        ("tvbox", "tv"),
        ("novels", "n"),
        ("legado", "l"),
    ]);
    let next = manifest_from(&[
        ("prefs", "new"),
        ("portable", "new-port"),
        ("plugins", "cur-p"),
        ("tvbox", "tv2"),
        ("novels", "n"),
        ("legado", "l"),
    ]);
    let orphans = v2_plan::orphan_blobs(Some(&previous), Some(&current), &next);
    let orphan_set: BTreeSet<String> = orphans.into_iter().collect();
    let sha = |token: &str| sha256_hex(token.as_bytes());
    assert!(orphan_set.contains(&sha("old")));
    assert!(orphan_set.contains(&sha("gone")));
    assert!(!orphan_set.contains(&sha("kept")), "current 仍引用的段不能删");
    assert!(!orphan_set.contains(&sha("cur")), "next 仍引用的段不能删");
    assert!(
        v2_plan::orphan_blobs(None, Some(&current), &next).is_empty(),
        "没有前一代就不删任何 blob"
    );
}

#[test]
fn retained_blobs_cover_three_generations() {
    let previous = manifest_from(&[
        ("prefs", "p"),
        ("portable", "only-prev"),
        ("plugins", "x"),
        ("tvbox", "y"),
        ("novels", "z"),
        ("legado", "w"),
    ]);
    let current = manifest_from(&[
        ("prefs", "c"),
        ("portable", "only-cur"),
        ("plugins", "x"),
        ("tvbox", "y"),
        ("novels", "z"),
        ("legado", "w"),
    ]);
    let next = manifest_from(&[
        ("prefs", "n"),
        ("portable", "only-next"),
        ("plugins", "x"),
        ("tvbox", "y"),
        ("novels", "z"),
        ("legado", "w"),
    ]);
    let keep = v2_plan::retained_blobs(Some(&previous), Some(&current), &next);
    for token in ["only-prev", "only-cur", "only-next", "x"] {
        assert!(keep.contains(&sha256_hex(token.as_bytes())), "{token} 必须保留");
    }
}

#[test]
fn plugin_segment_requires_exactly_two_level_paths() {
    let mut three_levels = phone_archive(json!({}));
    three_levels["pluginFiles"] = json!({ "p1": { "lib": { "a.js": b64(b"a") } } });
    assert!(v2_segment::split(&three_levels).is_err(), "多余一层必须失败");

    let mut no_separator = phone_archive(json!({}));
    no_separator["pluginFiles"] = json!({ "main.js": b64(b"a") });
    assert!(v2_segment::split(&no_separator).is_err(), "缺少一层必须失败");

    let mut valid = phone_archive(json!({}));
    valid["pluginFiles"] = json!({ "p1": { "main.js": b64(b"a") } });
    let segments = v2_segment::split(&valid).expect("两层路径合法");

    let mut tampered = segments.clone();
    let mut files = super::v2_fileset::FileSet::new();
    files.insert("p1/lib/a.js".into(), b"a".to_vec());
    tampered.insert(
        "plugins".into(),
        super::v2_fileset::encode(&files).expect("构造非法段"),
    );
    assert!(v2_segment::join(&tampered).is_err(), "读取也必须拒绝三层路径");
    assert!(v2_segment::join(&segments).is_ok());
}

#[test]
fn paths_derive_v2_root_from_configured_file() {
    use super::v2_paths::V2Paths;
    use crate::models::WebDavConfig;
    let cfg = |path: &str| WebDavConfig {
        url: "https://dav.example.com/remote".into(),
        username: "u".into(),
        password: "p".into(),
        remote_path: path.into(),
        last_sync_ms: None,
    };
    let paths = V2Paths::new(&cfg("iDuanJu/sync.idjbackup"));
    assert_eq!(paths.v1, "iDuanJu/sync.idjbackup");
    assert_eq!(paths.manifest, "iDuanJu/sync2/manifest.json");
    assert_eq!(paths.previous, "iDuanJu/sync2/manifest.previous.json");
    assert_eq!(paths.blob("abc"), "iDuanJu/sync2/blobs/abc");
    let dir_style = V2Paths::new(&cfg("iDuanJu/backup"));
    assert_eq!(dir_style.v1, "iDuanJu/backup/sync.idjbackup");
    assert_eq!(dir_style.manifest, "iDuanJu/backup/sync2/manifest.json");
    let root_only = V2Paths::new(&cfg(""));
    assert_eq!(root_only.manifest, "sync2/manifest.json");
    assert_eq!(root_only.v1, "sync.idjbackup");
}
