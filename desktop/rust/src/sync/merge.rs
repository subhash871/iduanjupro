//! 三方合并规则（规格见 `shared/sync/README.md` 的「规则」一节）。
//!
//! `base` 必须是 `hash_doc` 之后的哈希化基线；`None` 表示没有基线。

use super::doc::{same_as_base, Fields, Group, Items, SyncDoc, Tombstones};
use serde_json::Value;
use std::collections::{BTreeMap, BTreeSet};

/// 删除记录保留 180 天。
pub const TOMBSTONE_TTL_MS: i64 = 180 * 24 * 60 * 60 * 1000;
/// 每个集合最多保留的删除记录条数。
pub const TOMBSTONE_LIMIT: usize = 500;

enum ItemOutcome {
    Keep(Fields),
    Drop,
    DropWithTombstone,
}

/// 合并本机、基线、云端三份文档，返回合并结果（分组的 `complete` 恒为 `false`）。
pub fn merge(local: &SyncDoc, base: Option<&SyncDoc>, remote: &SyncDoc, now_ms: i64) -> SyncDoc {
    let groups = merge_groups(local, base, remote);
    let mut collections = BTreeMap::new();
    let mut fresh: Tombstones = BTreeMap::new();
    for name in union_keys(
        &local.collections,
        base.map(|b| &b.collections),
        &remote.collections,
    ) {
        let (items, deleted) = merge_collection(&name, local, base, remote);
        if !deleted.is_empty() {
            fresh.insert(name.clone(), deleted.into_iter().map(|id| (id, now_ms)).collect());
        }
        if !items.is_empty() {
            collections.insert(name, items);
        }
    }
    let sources = [
        base.map(|b| &b.tombstones),
        Some(&remote.tombstones),
        Some(&fresh),
    ];
    let tombstones = merge_tombstones(&sources, &collections, now_ms);
    SyncDoc {
        groups,
        collections,
        tombstones,
    }
}

fn union_keys<V>(
    a: &BTreeMap<String, V>,
    b: Option<&BTreeMap<String, V>>,
    c: &BTreeMap<String, V>,
) -> BTreeSet<String> {
    let mut keys: BTreeSet<String> = a.keys().cloned().collect();
    keys.extend(c.keys().cloned());
    if let Some(b) = b {
        keys.extend(b.keys().cloned());
    }
    keys
}

fn merge_groups(local: &SyncDoc, base: Option<&SyncDoc>, remote: &SyncDoc) -> BTreeMap<String, Group> {
    let mut out = BTreeMap::new();
    for name in union_keys(&local.groups, base.map(|b| &b.groups), &remote.groups) {
        let l = local.groups.get(&name).map(|g| &g.values);
        let b = base.and_then(|d| d.groups.get(&name)).map(|g| &g.values);
        let r = remote.groups.get(&name);
        let values = merge_group_values(l, b, r, base.is_some());
        if !values.is_empty() {
            out.insert(
                name,
                Group {
                    complete: false,
                    values,
                },
            );
        }
    }
    out
}

fn merge_group_values(
    l: Option<&BTreeMap<String, Value>>,
    b: Option<&BTreeMap<String, Value>>,
    r: Option<&Group>,
    has_base: bool,
) -> BTreeMap<String, Value> {
    let empty = BTreeMap::new();
    let (l, b) = (l.unwrap_or(&empty), b.unwrap_or(&empty));
    let rv = r.map(|g| &g.values).unwrap_or(&empty);
    let remote_complete = r.is_some_and(|g| g.complete);
    let mut out = BTreeMap::new();
    for key in union_keys(l, Some(b), rv) {
        let lv = l.get(&key);
        let picked = if !has_base {
            rv.get(&key).or(lv)
        } else if !same_as_base(lv, b.get(&key)) {
            lv
        } else if let Some(r) = rv.get(&key) {
            Some(r)
        } else if remote_complete {
            None
        } else {
            lv
        };
        if let Some(v) = picked {
            out.insert(key, v.clone());
        }
    }
    out
}

fn merge_collection(
    name: &str,
    local: &SyncDoc,
    base: Option<&SyncDoc>,
    remote: &SyncDoc,
) -> (Items, Vec<String>) {
    let empty = Items::new();
    let l = local.collections.get(name).unwrap_or(&empty);
    let b = base.map(|d| d.collections.get(name).unwrap_or(&empty));
    let r = remote.collections.get(name).unwrap_or(&empty);
    let remote_tombs = remote.tombstones.get(name);
    let mut items = Items::new();
    let mut deleted = Vec::new();
    for id in union_keys(l, b, r) {
        let has_t = remote_tombs.is_some_and(|t| t.contains_key(&id));
        let base_item = b.map(|items| items.get(&id));
        match merge_item(l.get(&id), base_item, r.get(&id), has_t) {
            ItemOutcome::Keep(fields) => {
                items.insert(id, fields);
            }
            ItemOutcome::DropWithTombstone => deleted.push(id),
            ItemOutcome::Drop => {}
        }
    }
    (items, deleted)
}

/// `b`：外层 `None` 表示没有基线，内层 `None` 表示基线里没有这条。
fn merge_item(
    l: Option<&Fields>,
    b: Option<Option<&Fields>>,
    r: Option<&Fields>,
    has_t: bool,
) -> ItemOutcome {
    match b {
        None => match (r, l) {
            (Some(r), _) => ItemOutcome::Keep(r.clone()),
            (None, Some(l)) if !has_t => ItemOutcome::Keep(l.clone()),
            (None, _) => ItemOutcome::Drop,
        },
        Some(None) => match (l, r) {
            (Some(l), Some(r)) => ItemOutcome::Keep(merge_fields(l, None, r)),
            (Some(only), None) | (None, Some(only)) => ItemOutcome::Keep(only.clone()),
            (None, None) => ItemOutcome::Drop,
        },
        Some(Some(b)) => match (l, r) {
            (None, _) => ItemOutcome::DropWithTombstone,
            (Some(l), None) if has_t && item_same_as_base(l, b) => ItemOutcome::Drop,
            (Some(l), None) => ItemOutcome::Keep(l.clone()),
            (Some(l), Some(r)) => ItemOutcome::Keep(merge_fields(l, Some(b), r)),
        },
    }
}

fn item_same_as_base(l: &Fields, b: &Fields) -> bool {
    l.keys().chain(b.keys()).all(|k| same_as_base(l.get(k), b.get(k)))
}

fn merge_fields(l: &Fields, b: Option<&Fields>, r: &Fields) -> Fields {
    let empty = Fields::new();
    let b = b.unwrap_or(&empty);
    let mut out = Fields::new();
    for key in union_keys(l, Some(b), r) {
        let lf = l.get(&key);
        let picked = if !same_as_base(lf, b.get(&key)) {
            lf
        } else {
            r.get(&key).or(lf)
        };
        if let Some(v) = picked {
            out.insert(key, v.clone());
        }
    }
    out
}

/// 合并删除记录：取较新时间 → 去掉仍存在的条目 → 清过期 → 每个集合限量。
fn merge_tombstones(
    sources: &[Option<&Tombstones>],
    merged: &BTreeMap<String, Items>,
    now_ms: i64,
) -> Tombstones {
    let cutoff = now_ms - TOMBSTONE_TTL_MS;
    let mut combined: Tombstones = BTreeMap::new();
    for (name, ids) in sources.iter().flatten().flat_map(|t| t.iter()) {
        let target = combined.entry(name.clone()).or_default();
        for (id, at) in ids {
            let slot = target.entry(id.clone()).or_insert(*at);
            *slot = (*slot).max(*at);
        }
    }
    let mut out = Tombstones::new();
    for (name, ids) in combined {
        let alive = merged.get(&name);
        let mut kept: Vec<(String, i64)> = ids
            .into_iter()
            .filter(|(id, at)| *at >= cutoff && !alive.is_some_and(|items| items.contains_key(id)))
            .collect();
        kept.sort_by(|a, b| b.1.cmp(&a.1).then_with(|| a.0.cmp(&b.0)));
        kept.truncate(TOMBSTONE_LIMIT);
        if !kept.is_empty() {
            out.insert(name, kept.into_iter().collect());
        }
    }
    out
}

#[cfg(test)]
#[path = "merge_tests.rs"]
mod tests;
