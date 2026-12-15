use crate::models::{DanmakuItem, LyricsResult};
use regex::Regex;
use serde_json::Value;
use std::collections::HashMap;

pub(super) fn str_field(val: Option<&Value>) -> String {
    match val {
        Some(Value::String(s)) => s.trim().to_string(),
        Some(Value::Number(n)) => n.to_string(),
        _ => String::new(),
    }
}

pub(super) fn opt_str_field(val: Option<&Value>) -> Option<String> {
    let s = str_field(val);
    if s.is_empty() {
        None
    } else {
        Some(s)
    }
}

pub(super) fn str_vec(val: Option<&Value>) -> Vec<String> {
    val.and_then(|v| v.as_array())
        .map(|a| {
            a.iter()
                .filter_map(|x| x.as_str().map(|s| s.trim().to_string()))
                .filter(|s| !s.is_empty())
                .collect()
        })
        .unwrap_or_default()
}

pub(super) fn extract_headers_map(val: Option<&Value>) -> HashMap<String, String> {
    let mut headers = HashMap::new();
    if let Some(obj) = val.and_then(|v| v.as_object()) {
        for (k, v) in obj {
            if let Some(vs) = v.as_str() {
                headers.insert(k.clone(), vs.to_string());
            }
        }
    }
    headers
}

pub(super) fn infer_actor_gender(intro: &str) -> String {
    if intro.contains("女演员") || intro.contains("女星") || intro.contains("女主角") || intro.contains("她")
    {
        "female".to_string()
    } else if intro.contains("男演员")
        || intro.contains("男星")
        || intro.contains("男主角")
        || intro.contains("他")
    {
        "male".to_string()
    } else {
        "all".to_string()
    }
}

pub(super) fn parse_lyrics_value(raw: &Value, source: &str) -> Option<LyricsResult> {
    if let Some(s) = raw.as_str() {
        if !s.trim().is_empty() {
            return Some(LyricsResult {
                lrc: s.to_string(),
                trans: None,
                roma: None,
                source: source.to_string(),
            });
        }
    }
    if let Some(o) = raw.as_object() {
        let lrc = o
            .get("lrc")
            .or_else(|| o.get("lyric"))
            .and_then(|v| v.as_str())
            .unwrap_or("")
            .trim()
            .to_string();
        if !lrc.is_empty() {
            let trans = o
                .get("tlyric")
                .or_else(|| o.get("tlrc"))
                .or_else(|| o.get("trans"))
                .and_then(|v| v.as_str())
                .map(|s| s.trim().to_string())
                .filter(|s| !s.is_empty());
            let roma = o
                .get("romalrc")
                .and_then(|v| v.as_str())
                .map(|s| s.trim().to_string())
                .filter(|s| !s.is_empty());
            return Some(LyricsResult {
                lrc,
                trans,
                roma,
                source: source.to_string(),
            });
        }
    }
    None
}

pub(super) fn parse_danmaku_value(val: Option<&Value>) -> Vec<DanmakuItem> {
    let mut items = Vec::new();
    let Some(v) = val else { return items };
    let arr = v.get("items").and_then(|x| x.as_array()).or_else(|| v.as_array());
    if let Some(list) = arr {
        for x in list.iter().take(12_000) {
            let text = x
                .get("text")
                .and_then(|t| t.as_str())
                .unwrap_or("")
                .trim()
                .to_string();
            if text.is_empty() {
                continue;
            }
            let time = x
                .get("time")
                .and_then(|t| t.as_f64())
                .or_else(|| x.get("progress").and_then(|p| p.as_f64()).map(|ms| ms / 1000.0))
                .unwrap_or(0.0);
            let color = match x.get("color") {
                Some(Value::String(s)) if !s.is_empty() => s.clone(),
                Some(Value::Number(n)) => {
                    format!("#{:06X}", n.as_u64().unwrap_or(0xFFFFFF) & 0xFFFFFF)
                }
                _ => "#FFFFFF".to_string(),
            };
            let mode = match x.get("mode") {
                Some(Value::String(s)) => s.clone(),
                Some(Value::Number(n)) => match n.as_i64() {
                    Some(5) => "top".into(),
                    Some(4) => "bottom".into(),
                    _ => "scroll".into(),
                },
                _ => "scroll".into(),
            };
            let likes = x.get("likes").and_then(|l| l.as_i64()).unwrap_or(0);
            items.push(DanmakuItem {
                time,
                text,
                color,
                mode,
                likes,
            });
        }
    }
    items.sort_by(|a, b| a.time.partial_cmp(&b.time).unwrap_or(std::cmp::Ordering::Equal));
    items
}

pub(super) fn parse_danmaku_xml(xml: &str) -> Vec<DanmakuItem> {
    let mut items = Vec::new();
    let Ok(re) = Regex::new(r#"<d\s+p="([^"]+)">([^<]+)</d>"#) else {
        return items;
    };
    for cap in re.captures_iter(xml).take(12_000) {
        let p = &cap[1];
        let text = cap[2]
            .replace("&amp;", "&")
            .replace("&lt;", "<")
            .replace("&gt;", ">")
            .replace("&quot;", "\"")
            .trim()
            .to_string();
        if text.is_empty() {
            continue;
        }
        let parts: Vec<&str> = p.split(',').collect();
        let time = parts.first().and_then(|s| s.parse::<f64>().ok()).unwrap_or(0.0);
        let mode_num = parts.get(1).and_then(|s| s.parse::<i64>().ok()).unwrap_or(1);
        let mode = match mode_num {
            5 => "top",
            4 => "bottom",
            _ => "scroll",
        }
        .to_string();
        let color_num = parts
            .get(3)
            .and_then(|s| s.parse::<u64>().ok())
            .unwrap_or(0xFFFFFF);
        items.push(DanmakuItem {
            time,
            text,
            color: format!("#{:06X}", color_num & 0xFFFFFF),
            mode,
            likes: 0,
        });
    }
    items.sort_by(|a, b| a.time.partial_cmp(&b.time).unwrap_or(std::cmp::Ordering::Equal));
    items
}
