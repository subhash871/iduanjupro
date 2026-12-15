//! `shared/sync/sync-v2-cases.json` 驱动的跨端传输规划用例。

use super::v2_blob::sha256_hex;
use super::v2_fileset::keep_for_export;
use super::v2_json::canonical_bytes;
use super::v2_manifest::{Manifest, SegmentRef, SEGMENTS, VERSION};
use super::v2_plan;
use serde_json::Value;
use std::collections::{BTreeMap, BTreeSet};

const CASES_JSON: &str = include_str!("../../../../shared/sync/sync-v2-cases.json");

fn token_ref(token: &str) -> SegmentRef {
    SegmentRef {
        sha256: sha256_hex(token.as_bytes()),
        bytes: token.len() as u64,
    }
}

fn descriptors(value: &Value) -> BTreeMap<String, SegmentRef> {
    SEGMENTS
        .iter()
        .filter_map(|name| {
            let token = value.get(*name).and_then(Value::as_str)?;
            Some((name.to_string(), token_ref(token)))
        })
        .collect()
}

fn manifest_of(segments: BTreeMap<String, SegmentRef>) -> Manifest {
    Manifest {
        version: VERSION,
        segments,
    }
}

/// 用例未给 `local` 时：v1 回退用例按桌面会导出的六段处理，其余视为仅拉取。
fn local_of(case: &Value) -> Option<Manifest> {
    if let Some(local) = case.get("local").filter(|value| !value.is_null()) {
        return Some(manifest_of(descriptors(local)));
    }
    let v1_fallback = case.get("manifestStatus").and_then(Value::as_u64) == Some(404);
    if !v1_fallback {
        return None;
    }
    let segments = SEGMENTS
        .iter()
        .map(|name| ((*name).to_string(), token_ref(name)))
        .collect();
    Some(manifest_of(segments))
}

fn cached_predicate(case: &Value) -> impl Fn(&SegmentRef) -> bool {
    let tokens: BTreeSet<String> = case
        .get("cached")
        .and_then(Value::as_array)
        .map(|items| {
            items
                .iter()
                .filter_map(Value::as_str)
                .map(|token| sha256_hex(token.as_bytes()))
                .collect()
        })
        .unwrap_or_default();
    move |segment: &SegmentRef| tokens.contains(&segment.sha256)
}

fn expected_names(case: &Value, key: &str) -> Vec<String> {
    case.get(key)
        .and_then(Value::as_array)
        .map(|items| {
            items
                .iter()
                .filter_map(Value::as_str)
                .map(str::to_string)
                .collect()
        })
        .unwrap_or_default()
}

fn tokens_of(manifest: Option<&Manifest>) -> BTreeSet<String> {
    manifest.into_iter().flat_map(Manifest::shas).collect()
}

#[test]
fn shared_v2_plan_cases_all_pass() {
    let root: Value = serde_json::from_str(CASES_JSON).expect("用例文件格式错误");
    let mut failures = Vec::new();
    for case in root["cases"].as_array().expect("cases 必须是数组") {
        if let Some(failure) = check_plan_case(case) {
            failures.push(failure);
        }
    }
    assert!(
        failures.is_empty(),
        "共用 v2 规划用例失败：\n{}",
        failures.join("\n")
    );
}

/// 返回 `None` 表示该用例通过或不属于规划用例。
fn check_plan_case(case: &Value) -> Option<String> {
    let name = case["name"].as_str().unwrap_or("?");
    if name.starts_with("two-generations") || name.starts_with("default-excludes") {
        return None;
    }
    let remote = case
        .get("remote")
        .filter(|value| !value.is_null())
        .map(|value| manifest_of(descriptors(value)));
    let local = local_of(case);
    let plan = v2_plan::plan(remote.as_ref(), local.as_ref(), &cached_predicate(case));
    let mut uploads = plan.uploads;
    let mut downloads = plan.downloads;
    uploads.sort();
    downloads.sort();
    let mut expected_upload = expected_names(case, "expectedUpload");
    let mut expected_download = expected_names(case, "expectedDownload");
    expected_upload.sort();
    expected_download.sort();
    let expected_put = case["expectedManifestPut"].as_bool().unwrap_or(false);
    if uploads != expected_upload {
        return Some(format!("{name} 上传：期望 {expected_upload:?}，实际 {uploads:?}"));
    }
    if downloads != expected_download {
        return Some(format!(
            "{name} 下载：期望 {expected_download:?}，实际 {downloads:?}"
        ));
    }
    (plan.manifest_put != expected_put).then(|| {
        format!(
            "{name} manifest PUT：期望 {expected_put}，实际 {}",
            plan.manifest_put
        )
    })
}

#[test]
fn shared_v2_cleanup_case_matches_spec_formula() {
    let root: Value = serde_json::from_str(CASES_JSON).expect("用例文件格式错误");
    let case = root["cases"]
        .as_array()
        .expect("cases 必须是数组")
        .iter()
        .find(|case| case["name"] == "two-generations-delete-only-orphans")
        .expect("缺少两代清理用例");
    let manifest = |key: &str| {
        case.get(key)
            .filter(|value| !value.is_null())
            .map(|value| manifest_of(descriptors(value)))
    };
    let (previous, current, next) = (manifest("previous"), manifest("remote"), manifest("local"));
    let orphans: BTreeSet<String> =
        v2_plan::orphan_blobs(previous.as_ref(), current.as_ref(), next.as_ref().expect("next"))
            .into_iter()
            .collect();
    let kept = v2_plan::kept_blobs(current.as_ref(), next.as_ref().expect("next"));
    let token_sha = |token: &str| sha256_hex(token.as_bytes());

    let expected_orphans: BTreeSet<String> = expected_names(case, "expectedDeletedTokens")
        .iter()
        .map(|token| token_sha(token))
        .collect();
    let expected_kept: BTreeSet<String> = expected_names(case, "expectedRetainedTokens")
        .iter()
        .map(|token| token_sha(token))
        .collect();
    assert_eq!(orphans, expected_orphans, "回收集必须与共用用例精确一致");
    assert_eq!(kept, expected_kept, "保留集必须与共用用例精确一致");
    // 规格公式：只回收「previous 引用、next/current 都不引用」的 blob，二者严格分区。
    let universe: BTreeSet<String> = tokens_of(previous.as_ref())
        .into_iter()
        .chain(tokens_of(current.as_ref()))
        .chain(tokens_of(next.as_ref()))
        .collect();
    let mut classified = orphans.clone();
    classified.extend(kept.iter().cloned());
    assert_eq!(classified, universe, "每个 blob 都要落在「回收」或「保留」之一");
    assert!(orphans.is_disjoint(&kept), "回收与保留不能重叠");
}

#[test]
fn shared_v2_canonical_golden_matches() {
    let root: Value = serde_json::from_str(CASES_JSON).expect("用例文件格式错误");
    let cases = root["canonicalCases"]
        .as_array()
        .expect("canonicalCases 必须是数组");
    assert!(!cases.is_empty(), "共用用例必须覆盖规范化 JSON 期望");
    for case in cases {
        let name = case["name"].as_str().unwrap_or("?");
        let expected = case["expected"].as_str().expect("expected 必须是字符串");
        let actual = String::from_utf8(canonical_bytes(&case["value"])).expect("规范化输出是 UTF-8");
        assert_eq!(actual, expected, "{name} 规范化 JSON 与共用用例不一致");
    }
}

#[test]
fn shared_v2_default_exclusion_case_filters_large_files() {
    let root: Value = serde_json::from_str(CASES_JSON).expect("用例文件格式错误");
    let case = root["cases"]
        .as_array()
        .expect("cases 必须是数组")
        .iter()
        .find(|case| case["name"] == "default-excludes-large-local-content")
        .expect("缺少默认排除用例");
    let paths = |key: &str| -> Vec<String> {
        case[key]
            .as_array()
            .expect("路径数组")
            .iter()
            .filter_map(Value::as_str)
            .map(str::to_string)
            .collect()
    };
    let kept = |segment: &str, source: Vec<String>| -> BTreeSet<String> {
        source
            .into_iter()
            .filter(|path| keep_for_export(segment, path))
            .collect()
    };
    let expected = |key: &str| -> BTreeSet<String> { paths(key).into_iter().collect() };
    assert_eq!(kept("tvbox", paths("tvboxPaths")), expected("expectedTvboxPaths"));
    assert_eq!(
        kept("novels", paths("novelPaths")),
        expected("expectedNovelPaths")
    );
}
