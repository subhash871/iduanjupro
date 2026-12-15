//! 三方合并的统一文档模型、规范化 JSON 与 SHA-256（规格见 `shared/sync/README.md`）。

use serde::{Deserialize, Serialize};
use serde_json::Value;
use sha2::{Digest, Sha256};
use std::collections::BTreeMap;

/// 条目字段：字段名 → 任意 JSON 值。
pub type Fields = BTreeMap<String, Value>;
/// 集合：条目 id → 字段。
pub type Items = BTreeMap<String, Fields>;
/// 删除记录：集合名 → 条目 id → 删除时间（毫秒）。
pub type Tombstones = BTreeMap<String, BTreeMap<String, i64>>;

/// 一组标量设置；`complete` 表示云端这份是否为完整快照。
#[derive(Debug, Clone, Default, PartialEq, Serialize, Deserialize)]
pub struct Group {
    #[serde(default)]
    pub complete: bool,
    #[serde(default)]
    pub values: BTreeMap<String, Value>,
}

#[derive(Debug, Clone, Default, PartialEq, Serialize, Deserialize)]
pub struct SyncDoc {
    #[serde(default)]
    pub groups: BTreeMap<String, Group>,
    #[serde(default)]
    pub collections: BTreeMap<String, Items>,
    #[serde(default)]
    pub tombstones: Tombstones,
}

/// 规范化 JSON：对象键排序、不含空白。
pub fn canonical_json(value: &Value) -> String {
    let mut out = String::new();
    write_canonical(value, &mut out);
    out
}

fn write_canonical(value: &Value, out: &mut String) {
    match value {
        Value::Object(map) => {
            let mut keys: Vec<&String> = map.keys().collect();
            keys.sort();
            out.push('{');
            for (i, key) in keys.iter().enumerate() {
                if i > 0 {
                    out.push(',');
                }
                out.push_str(&Value::String((*key).clone()).to_string());
                out.push(':');
                write_canonical(&map[key.as_str()], out);
            }
            out.push('}');
        }
        Value::Array(list) => {
            out.push('[');
            for (i, item) in list.iter().enumerate() {
                if i > 0 {
                    out.push(',');
                }
                write_canonical(item, out);
            }
            out.push(']');
        }
        Value::Number(n) => {
            if let Some(i) = n.as_i64() {
                out.push_str(&i.to_string());
            } else if let Some(u) = n.as_u64() {
                out.push_str(&u.to_string());
            } else if let Some(f) = n.as_f64() {
                if !f.is_finite() {
                    out.push_str("null");
                } else if f.fract() == 0.0 && f.abs() < 1e15 {
                    out.push_str(&(f as i64).to_string());
                } else {
                    out.push_str(&n.to_string());
                }
            } else {
                out.push_str(&n.to_string());
            }
        }
        scalar => out.push_str(&scalar.to_string()),
    }
}

/// 规范化 JSON 的 SHA-256，十六进制小写。
pub fn value_hash(value: &Value) -> String {
    hex::encode(Sha256::digest(canonical_json(value).as_bytes()))
}

/// 规范化比较两个可能缺失的值。
pub fn same(a: Option<&Value>, b: Option<&Value>) -> bool {
    match (a, b) {
        (None, None) => true,
        (Some(x), Some(y)) => canonical_json(x) == canonical_json(y),
        _ => false,
    }
}

/// 本机值与哈希化基线值比较；`base_hash` 是 `value_hash` 的结果。
pub fn same_as_base(local: Option<&Value>, base_hash: Option<&Value>) -> bool {
    match (local, base_hash) {
        (None, None) => true,
        (Some(v), Some(Value::String(h))) => value_hash(v) == *h,
        _ => false,
    }
}

/// 把文档的值替换成哈希，用作基线；删除记录保持原样。
pub fn hash_doc(doc: &SyncDoc) -> SyncDoc {
    let hash_map = |m: &BTreeMap<String, Value>| -> BTreeMap<String, Value> {
        m.iter()
            .map(|(k, v)| (k.clone(), Value::String(value_hash(v))))
            .collect()
    };
    SyncDoc {
        groups: doc
            .groups
            .iter()
            .map(|(name, g)| {
                (
                    name.clone(),
                    Group {
                        complete: g.complete,
                        values: hash_map(&g.values),
                    },
                )
            })
            .collect(),
        collections: doc
            .collections
            .iter()
            .map(|(name, items)| {
                let hashed: Items = items.iter().map(|(id, f)| (id.clone(), hash_map(f))).collect();
                (name.clone(), hashed)
            })
            .collect(),
        tombstones: doc.tombstones.clone(),
    }
}
