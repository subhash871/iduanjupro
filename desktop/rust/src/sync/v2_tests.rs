//! 同步 v2 的 JSON、文件集与 manifest 单元测试。

use super::v2_fileset::{self, FileSet};
use super::v2_json::canonical_bytes;
use super::v2_manifest::{Manifest, SegmentRef, SEGMENTS, VERSION};
use base64::{engine::general_purpose::STANDARD as B64, Engine as _};
use serde_json::{json, Value};
use std::collections::BTreeMap;

fn b64(bytes: &[u8]) -> String {
    B64.encode(bytes)
}

#[test]
fn canonical_json_sorts_keys_and_normalizes_numbers() {
    let value = json!({ "b": 1.0, "a": { "d": -0.0, "c": 1.5 }, "list": [2, 1] });
    assert_eq!(
        String::from_utf8(canonical_bytes(&value)).unwrap(),
        r#"{"a":{"c":1.5,"d":0},"b":1,"list":[2,1]}"#
    );
}

#[test]
fn canonical_json_expands_scientific_numbers_for_cross_platform_parity() {
    let value = json!({ "small": 1e-7, "large": 1e20, "negative": -1.25e-7 });
    assert_eq!(
        String::from_utf8(canonical_bytes(&value)).unwrap(),
        r#"{"large":100000000000000000000,"negative":-0.000000125,"small":0.0000001}"#
    );
}

#[test]
fn canonical_json_escapes_strings_without_whitespace() {
    let value = json!({ "s": "引号\"换行\n", "n": null, "t": true });
    assert_eq!(
        String::from_utf8(canonical_bytes(&value)).unwrap(),
        "{\"n\":null,\"s\":\"引号\\\"换行\\n\",\"t\":true}"
    );
}

#[test]
fn fileset_round_trips_in_path_order() {
    let mut files = FileSet::new();
    files.insert("b/second.txt".into(), b"2".to_vec());
    files.insert("a.bin".into(), vec![0, 1, 2]);
    let encoded = v2_fileset::encode(&files).unwrap();
    assert!(encoded.starts_with(b"IDJS\x02"));
    assert_eq!(v2_fileset::decode(&encoded).unwrap(), files);
    assert_eq!(
        v2_fileset::decode(&v2_fileset::encode(&FileSet::new()).unwrap())
            .unwrap()
            .len(),
        0
    );
}

#[test]
fn fileset_rejects_trailing_bytes_and_duplicate_paths() {
    let mut files = FileSet::new();
    files.insert("a".into(), b"1".to_vec());
    let mut encoded = v2_fileset::encode(&files).unwrap();
    encoded.push(0);
    assert!(v2_fileset::decode(&encoded).is_err(), "尾随字节必须失败");

    let mut duplicated = b"IDJS\x02".to_vec();
    duplicated.extend_from_slice(&2u32.to_be_bytes());
    for _ in 0..2 {
        duplicated.extend_from_slice(&1u32.to_be_bytes());
        duplicated.extend_from_slice(&1u64.to_be_bytes());
        duplicated.push(b'a');
        duplicated.push(b'1');
    }
    assert!(v2_fileset::decode(&duplicated).is_err(), "重复路径必须失败");
}

#[test]
fn fileset_rejects_unsafe_paths() {
    for path in ["", "/abs", "a//b", "a/../b", "./a", "a\\b", "a/./c"] {
        let mut files = FileSet::new();
        files.insert(path.to_string(), b"x".to_vec());
        assert!(v2_fileset::encode(&files).is_err(), "{path} 必须被拒绝");
    }
    let too_long = "a".repeat(v2_fileset::MAX_PATH_BYTES + 1);
    assert!(v2_fileset::validate_path(&too_long).is_err());
}

#[test]
fn fileset_nests_and_flattens_base64_content() {
    let value = json!({ "p1": { "main.js": b64(b"console.log(1)"), "util.js": b64(b"util"), "lib.js": b64(b"lib") } });
    let files = v2_fileset::flatten(Some(&value)).unwrap();
    assert_eq!(files.len(), 3);
    assert_eq!(files["p1/main.js"], b"console.log(1)");
    assert_eq!(v2_fileset::flatten(None).unwrap().len(), 0);
    let nested = v2_fileset::nest(&files).unwrap();
    assert_eq!(nested["p1"]["main.js"], json!(b64(b"console.log(1)")));
    assert_eq!(nested["p1"]["util.js"], json!(b64(b"util")));
    assert_eq!(nested["p1"]["lib.js"], json!(b64(b"lib")));
}

#[test]
fn plugin_paths_must_be_two_levels() {
    for path in ["p1/main.js", "p1/lib/util.js"] {
        assert_eq!(
            v2_fileset::validate_plugin_path(path).is_ok(),
            path == "p1/main.js",
            "{path}"
        );
    }
    assert!(
        v2_fileset::validate_plugin_path("main.js").is_err(),
        "缺少 / 必须失败"
    );
    let flat =
        v2_fileset::flat(&v2_fileset::flatten(Some(&json!({ "p1": { "main.js": b64(b"a") } }))).unwrap());
    assert_eq!(flat["p1/main.js"], json!(b64(b"a")));
}

#[test]
fn fileset_flatten_rejects_non_base64_values() {
    let value = json!({ "p1": { "main.js": 3 } });
    assert!(v2_fileset::flatten(Some(&value)).is_err());
    assert!(v2_fileset::flatten(Some(&json!("text"))).is_err());
}

#[test]
fn manifest_rejects_unknown_or_missing_segments() {
    let mut segments = BTreeMap::new();
    for name in SEGMENTS {
        segments.insert(name.to_string(), b"x".to_vec());
    }
    let manifest = Manifest::from_segments(&segments).unwrap();
    let encoded = manifest.encode().unwrap();
    assert_eq!(Manifest::decode(&encoded).unwrap(), manifest);

    let mut with_extra = manifest.clone();
    with_extra.segments.insert(
        "extra".into(),
        SegmentRef {
            sha256: "a".repeat(64),
            bytes: 0,
        },
    );
    assert!(with_extra.encode().is_err());

    let mut missing = manifest.clone();
    missing.segments.remove(SEGMENTS[0]);
    assert!(missing.encode().is_err());

    let mut wrong_version = manifest;
    wrong_version.version = VERSION + 1;
    assert!(wrong_version.encode().is_err());
    assert!(Manifest::decode(&Value::String("bad".into()).to_string().into_bytes()).is_err());
}
