//! v2 段使用的规范化 JSON（规格 `shared/sync/sync-v2.md`）。
//!
//! 对象键按 UTF-8 字节升序递归排序，数组顺序不变，无多余空白；字符串用标准 JSON 转义；
//! 整数不带 `.0`，`-0` 归为 `0`，其余有限数值取可往返的最短十进制表示。

use serde_json::{Map, Number, Value};

/// 超过该绝对值的 f64 不再按整数输出，避免丢精度。
const MAX_INTEGER_F64: f64 = 9_007_199_254_740_992.0;

pub fn canonical_bytes(value: &Value) -> Vec<u8> {
    let mut out = Vec::new();
    write_value(value, &mut out);
    out
}

fn write_value(value: &Value, out: &mut Vec<u8>) {
    match value {
        Value::Null => out.extend_from_slice(b"null"),
        Value::Bool(true) => out.extend_from_slice(b"true"),
        Value::Bool(false) => out.extend_from_slice(b"false"),
        Value::Number(number) => out.extend_from_slice(format_number(number).as_bytes()),
        Value::String(_) => out.extend_from_slice(json_string(value).as_bytes()),
        Value::Array(items) => write_array(items, out),
        Value::Object(map) => write_object(map, out),
    }
}

fn write_array(items: &[Value], out: &mut Vec<u8>) {
    out.push(b'[');
    for (index, item) in items.iter().enumerate() {
        if index > 0 {
            out.push(b',');
        }
        write_value(item, out);
    }
    out.push(b']');
}

fn write_object(map: &Map<String, Value>, out: &mut Vec<u8>) {
    let mut keys: Vec<&String> = map.keys().collect();
    keys.sort_by(|left, right| left.as_bytes().cmp(right.as_bytes()));
    out.push(b'{');
    for (index, key) in keys.iter().enumerate() {
        if index > 0 {
            out.push(b',');
        }
        out.extend_from_slice(json_string(&Value::String((*key).clone())).as_bytes());
        out.push(b':');
        if let Some(item) = map.get(key.as_str()) {
            write_value(item, out);
        }
    }
    out.push(b'}');
}

fn json_string(value: &Value) -> String {
    serde_json::to_string(value).unwrap_or_else(|_| "\"\"".to_string())
}

fn format_number(number: &Number) -> String {
    if let Some(text) = number.as_i64() {
        return text.to_string();
    }
    if let Some(text) = number.as_u64() {
        return text.to_string();
    }
    match number.as_f64() {
        Some(value) => format_float(value),
        None => number.to_string(),
    }
}

fn format_float(value: f64) -> String {
    if value == 0.0 {
        return "0".to_string();
    }
    if value.fract() == 0.0 && value.abs() <= MAX_INTEGER_F64 {
        return format!("{}", value as i64);
    }
    expand_exponent(&format!("{value}"))
}

/// 与 Android `BigDecimal.toPlainString` 对齐：原生最短往返文本若为科学计数法，最终展开成无指数十进制。
fn expand_exponent(text: &str) -> String {
    let Some((mantissa, exponent)) = text.split_once(['e', 'E']) else {
        return text.to_string();
    };
    let Ok(exponent) = exponent.parse::<i32>() else {
        return text.to_string();
    };
    let (sign, unsigned) = mantissa
        .strip_prefix('-')
        .map_or(("", mantissa), |value| ("-", value));
    let mut digits = unsigned.replace('.', "");
    let point = unsigned.find('.').unwrap_or(unsigned.len()) as i32 + exponent;
    if point <= 0 {
        return format!("{sign}0.{}{}", "0".repeat((-point) as usize), digits);
    }
    if point as usize >= digits.len() {
        digits.push_str(&"0".repeat(point as usize - digits.len()));
        return format!("{sign}{digits}");
    }
    digits.insert(point as usize, '.');
    format!("{sign}{digits}")
}
