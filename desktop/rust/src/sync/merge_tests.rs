//! 用 `shared/sync/three-way-cases.json` 驱动的三端共用用例。

use super::*;
use crate::sync::doc::{canonical_json, hash_doc, SyncDoc};
use serde_json::{json, Map, Value};

const CASES_JSON: &str = include_str!("../../../../shared/sync/three-way-cases.json");

fn parse_doc(v: &Value) -> SyncDoc {
    serde_json::from_value(v.clone()).expect("用例文档格式错误")
}

/// 转成用例 `expected` 的形状：分组只保留 values。
fn to_expected_shape(doc: &SyncDoc) -> Value {
    let groups: Map<String, Value> = doc
        .groups
        .iter()
        .map(|(k, g)| (k.clone(), json!(g.values)))
        .collect();
    json!({ "groups": groups, "collections": doc.collections, "tombstones": doc.tombstones })
}

#[test]
fn shared_cases_constants_match_spec() {
    let root: Value = serde_json::from_str(CASES_JSON).unwrap();
    assert_eq!(root["tombstoneTtlMs"].as_i64(), Some(TOMBSTONE_TTL_MS));
    assert_eq!(root["tombstoneLimit"].as_u64(), Some(TOMBSTONE_LIMIT as u64));
}

#[test]
fn shared_three_way_cases_all_pass() {
    let root: Value = serde_json::from_str(CASES_JSON).unwrap();
    let now_ms = root["nowMs"].as_i64().unwrap();
    let cases = root["cases"].as_array().unwrap();
    let mut failures = Vec::new();
    for case in cases {
        let name = case["name"].as_str().unwrap_or("?");
        let local = parse_doc(&case["local"]);
        let base = (!case["base"].is_null()).then(|| hash_doc(&parse_doc(&case["base"])));
        let remote = parse_doc(&case["remote"]);
        let got = to_expected_shape(&merge(&local, base.as_ref(), &remote, now_ms));
        if canonical_json(&got) != canonical_json(&case["expected"]) {
            failures.push(format!("{name}\n  期望: {}\n  实际: {}", case["expected"], got));
        }
    }
    assert!(
        failures.is_empty(),
        "共 {} 条用例，失败 {} 条：\n{}",
        cases.len(),
        failures.len(),
        failures.join("\n")
    );
    assert_eq!(cases.len(), 23, "共用用例条数变化，请同步检查规格");
}

#[test]
fn tombstones_are_capped_per_collection() {
    let now_ms = 1_800_000_000_000_i64;
    let mut remote = SyncDoc::default();
    let ids = remote.tombstones.entry("cmsSites".into()).or_default();
    for i in 0..(TOMBSTONE_LIMIT as i64 + 20) {
        ids.insert(format!("id{i}"), now_ms - i);
    }
    let merged = merge(&SyncDoc::default(), None, &remote, now_ms);
    let kept = &merged.tombstones["cmsSites"];
    assert_eq!(kept.len(), TOMBSTONE_LIMIT);
    assert!(kept.contains_key("id0"), "最新的删除记录必须保留");
    assert!(!kept.contains_key(&format!("id{}", TOMBSTONE_LIMIT as i64 + 19)));
}

#[test]
fn canonical_json_normalizes_integral_floats() {
    assert_eq!(canonical_json(&json!(2.0)), "2");
    assert_eq!(canonical_json(&json!(2)), "2");
    assert_eq!(
        canonical_json(&json!({ "b": 2.0, "a": 1.5 })),
        r#"{"a":1.5,"b":2}"#
    );
    assert_eq!(
        crate::sync::doc::value_hash(&json!(2.0)),
        crate::sync::doc::value_hash(&json!(2))
    );
}
