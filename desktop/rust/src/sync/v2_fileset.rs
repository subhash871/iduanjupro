//! `plugins` / `tvbox` / `novels` 段的确定性二进制文件集（`IDJS` 容器）。
//!
//! 布局：`"IDJS"` + `0x02` + 大端 `u32 文件数`，随后按路径 UTF-8 升序排列的
//! `u32 路径字节数` + `u64 内容字节数` + 路径 + 内容。

use base64::{engine::general_purpose::STANDARD as B64, Engine as _};
use serde_json::{Map, Value};
use std::collections::BTreeMap;

pub const MAGIC: [u8; 4] = *b"IDJS";
pub const VERSION: u8 = 2;
pub const MAX_FILES: usize = 10_000;
pub const MAX_PATH_BYTES: usize = 1024;
/// v2 导出默认不同步的 TVBox 文件扩展名。
pub const TVBOX_EXCLUDED_EXTENSION: &str = ".jar";
/// v2 导出默认不同步的小说根文件。
pub const NOVEL_LOCAL_FILE: &str = "novel-local.txt";

/// 路径 → 原始文件字节。
pub type FileSet = BTreeMap<String, Vec<u8>>;

pub fn encode(files: &FileSet) -> Result<Vec<u8>, String> {
    if files.len() > MAX_FILES {
        return Err(format!("文件集超过 {MAX_FILES} 个文件"));
    }
    let mut out = Vec::new();
    out.extend_from_slice(&MAGIC);
    out.push(VERSION);
    out.extend_from_slice(&(files.len() as u32).to_be_bytes());
    for (path, content) in files {
        validate_path(path)?;
        out.extend_from_slice(&(path.len() as u32).to_be_bytes());
        out.extend_from_slice(&(content.len() as u64).to_be_bytes());
        out.extend_from_slice(path.as_bytes());
        out.extend_from_slice(content);
    }
    Ok(out)
}

pub fn decode(bytes: &[u8]) -> Result<FileSet, String> {
    let mut cursor = Cursor::new(bytes);
    if cursor.take(MAGIC.len())? != MAGIC {
        return Err("文件集缺少 IDJS 头".to_string());
    }
    if cursor.u8()? != VERSION {
        return Err("文件集版本不受支持".to_string());
    }
    let count = cursor.u32()? as usize;
    if count > MAX_FILES {
        return Err(format!("文件集超过 {MAX_FILES} 个文件"));
    }
    let mut files = FileSet::new();
    let mut previous: Option<String> = None;
    for _ in 0..count {
        let (path, content) = read_entry(&mut cursor)?;
        if previous.as_deref().is_some_and(|last| last >= path.as_str()) {
            return Err("文件集路径重复或未按升序排列".to_string());
        }
        previous = Some(path.clone());
        files.insert(path, content);
    }
    if cursor.remaining() > 0 {
        return Err("文件集存在尾随字节".to_string());
    }
    Ok(files)
}

fn read_entry(cursor: &mut Cursor<'_>) -> Result<(String, Vec<u8>), String> {
    let path_len = cursor.u32()? as usize;
    let content_len = cursor.u64()?;
    let path = read_path(cursor, path_len)?;
    let content_len = usize::try_from(content_len).map_err(|_| "文件内容长度超出范围".to_string())?;
    Ok((path, cursor.take(content_len)?.to_vec()))
}

fn read_path(cursor: &mut Cursor<'_>, path_len: usize) -> Result<String, String> {
    if path_len == 0 || path_len > MAX_PATH_BYTES {
        return Err("文件集路径长度非法".to_string());
    }
    let path =
        std::str::from_utf8(cursor.take(path_len)?).map_err(|e| format!("文件集路径不是 UTF-8：{e}"))?;
    validate_path(path)?;
    Ok(path.to_string())
}

pub fn validate_path(path: &str) -> Result<(), String> {
    if path.is_empty() || path.len() > MAX_PATH_BYTES {
        return Err(format!("文件集路径长度非法：{path}"));
    }
    if path.starts_with('/') || path.contains('\\') || path.contains('\0') {
        return Err(format!("文件集路径非法：{path}"));
    }
    if path
        .split('/')
        .any(|part| part.is_empty() || part == "." || part == "..")
    {
        return Err(format!("文件集路径非法：{path}"));
    }
    Ok(())
}

/// `plugins` 段的路径固定为 `<插件目录>/<文件名>` 两层，目录与文件名各自不得再含 `/`。
pub const PLUGIN_PATH_LEVELS: usize = 2;

pub fn validate_plugin_path(path: &str) -> Result<(), String> {
    validate_path(path)?;
    let levels = path.split('/').count();
    if levels != PLUGIN_PATH_LEVELS {
        return Err(format!("插件文件路径必须是 <插件目录>/<文件名> 两层：{path}"));
    }
    Ok(())
}

/// v2 导出默认排除的大文件；读取照旧保留。
pub fn keep_for_export(segment: &str, path: &str) -> bool {
    match segment {
        super::v2_manifest::SEGMENT_TVBOX => !path.to_ascii_lowercase().ends_with(TVBOX_EXCLUDED_EXTENSION),
        super::v2_manifest::SEGMENT_NOVELS => path != NOVEL_LOCAL_FILE,
        _ => true,
    }
}

/// 归档里的嵌套对象（`<目录>` → `<文件名>` → base64 内容）展平成路径表。
pub fn flatten(value: Option<&Value>) -> Result<FileSet, String> {
    let mut files = FileSet::new();
    match value {
        None | Some(Value::Null) => return Ok(files),
        Some(Value::Object(map)) => flatten_into("", map, &mut files)?,
        Some(_) => return Err("文件集字段不是对象".to_string()),
    }
    Ok(files)
}

fn flatten_into(prefix: &str, map: &Map<String, Value>, out: &mut FileSet) -> Result<(), String> {
    for (name, item) in map {
        let path = if prefix.is_empty() {
            name.clone()
        } else {
            format!("{prefix}/{name}")
        };
        match item {
            Value::Object(child) => flatten_into(&path, child, out)?,
            Value::String(text) => {
                let content = B64
                    .decode(text)
                    .map_err(|e| format!("{path} 不是有效的 base64：{e}"))?;
                out.insert(path, content);
            }
            Value::Null => {}
            _ => return Err(format!("{path} 的内容不是 base64 字符串")),
        }
    }
    Ok(())
}

/// 路径表还原成归档使用的嵌套对象，文件内容重新编码为 base64（`pluginFiles` 的形状）。
pub fn nest(files: &FileSet) -> Result<Value, String> {
    let mut root = Map::new();
    for (path, content) in files {
        let parts: Vec<&str> = path.split('/').collect();
        insert_nested(&mut root, &parts, content)?;
    }
    Ok(Value::Object(root))
}

/// 路径表还原成扁平对象：键是完整相对路径，值是 base64（`tvboxFiles` / `novelFiles` 的形状）。
pub fn flat(files: &FileSet) -> Value {
    let map = files
        .iter()
        .map(|(path, content)| (path.clone(), Value::String(B64.encode(content))));
    Value::Object(map.collect())
}

fn insert_nested(node: &mut Map<String, Value>, parts: &[&str], content: &[u8]) -> Result<(), String> {
    let Some((head, rest)) = parts.split_first() else {
        return Err("文件集路径为空".to_string());
    };
    if rest.is_empty() {
        if node.contains_key(*head) {
            return Err(format!("文件集路径冲突：{head}"));
        }
        node.insert((*head).to_string(), Value::String(B64.encode(content)));
        return Ok(());
    }
    let entry = node
        .entry((*head).to_string())
        .or_insert_with(|| Value::Object(Map::new()));
    let Some(child) = entry.as_object_mut() else {
        return Err(format!("文件集路径冲突：{head}"));
    };
    insert_nested(child, rest, content)
}

struct Cursor<'a> {
    data: &'a [u8],
    pos: usize,
}

impl<'a> Cursor<'a> {
    fn new(data: &'a [u8]) -> Self {
        Self { data, pos: 0 }
    }

    fn remaining(&self) -> usize {
        self.data.len().saturating_sub(self.pos)
    }

    fn take(&mut self, len: usize) -> Result<&'a [u8], String> {
        let end = self.pos.checked_add(len).filter(|end| *end <= self.data.len());
        let Some(end) = end else {
            return Err("文件集长度非法".to_string());
        };
        let slice = &self.data[self.pos..end];
        self.pos = end;
        Ok(slice)
    }

    fn u8(&mut self) -> Result<u8, String> {
        let bytes = self.take(1)?;
        bytes.first().copied().ok_or_else(|| "文件集长度非法".to_string())
    }

    fn u32(&mut self) -> Result<u32, String> {
        let bytes = self.take(4)?;
        let Ok(array) = <[u8; 4]>::try_from(bytes) else {
            return Err("文件集长度非法".to_string());
        };
        Ok(u32::from_be_bytes(array))
    }

    fn u64(&mut self) -> Result<u64, String> {
        let bytes = self.take(8)?;
        let Ok(array) = <[u8; 8]>::try_from(bytes) else {
            return Err("文件集长度非法".to_string());
        };
        Ok(u64::from_be_bytes(array))
    }
}
