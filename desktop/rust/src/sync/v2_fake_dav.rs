//! 同步 v2 集成测试用的进程内 WebDAV 假服务：多路径 KV + ETag + MKCOL + DELETE。

use axum::{
    body::Bytes,
    extract::{DefaultBodyLimit, State},
    http::{HeaderMap, Method, StatusCode, Uri},
    Router,
};
use parking_lot::Mutex;
use std::collections::{BTreeMap, BTreeSet};
use std::sync::Arc;

#[derive(Default)]
pub struct FakeDav {
    pub files: BTreeMap<String, Vec<u8>>,
    /// 每个文件各自的 ETag 版本，与真实 WebDAV 一致。
    pub etags: BTreeMap<String, u64>,
    pub dirs: BTreeSet<String>,
    pub version: u64,
    pub puts: Vec<String>,
    pub put_headers: Vec<(String, HeaderMap)>,
    pub gets: Vec<String>,
    pub deletes: Vec<String>,
    pub mkcols: Vec<String>,
    /// 接下来几次 PUT 之前，模拟别的设备先写了一版。
    pub foreign_writes: usize,
    /// 只在写这个路径时模拟外部写入；`None` 表示任何路径都算。
    pub foreign_path: Option<String>,
}

pub type Shared = Arc<Mutex<FakeDav>>;

impl FakeDav {
    pub fn seed(&mut self, key: &str, bytes: Vec<u8>) {
        self.files.insert(key.to_string(), bytes);
        self.bump_etag(key);
    }

    fn bump_etag(&mut self, key: &str) {
        self.version += 1;
        let entry = self.etags.entry(key.to_string()).or_default();
        *entry += 1;
    }

    fn etag_of(&self, key: &str) -> Option<String> {
        self.etags.get(key).map(|version| format!("\"{version}\""))
    }

    pub fn body_of(&self, key: &str) -> Option<&Vec<u8>> {
        self.files.get(key)
    }

    pub fn puts_under(&self, prefix: &str) -> Vec<String> {
        self.puts
            .iter()
            .filter(|key| key.starts_with(prefix))
            .cloned()
            .collect()
    }

    pub fn blob_keys(&self, prefix: &str) -> Vec<String> {
        self.files
            .keys()
            .filter(|key| key.starts_with(prefix))
            .cloned()
            .collect()
    }

    pub fn header_of(&self, index: usize, name: &str) -> Option<String> {
        let (_, headers) = self.put_headers.get(index)?;
        headers
            .get(name)
            .and_then(|value| value.to_str().ok())
            .map(str::to_string)
    }
}

pub async fn start(dav: Shared) -> String {
    let app = Router::new()
        .fallback(handle)
        .layer(DefaultBodyLimit::disable())
        .with_state(dav);
    let listener = tokio::net::TcpListener::bind("127.0.0.1:0")
        .await
        .expect("监听测试端口");
    let addr = listener.local_addr().expect("读取测试端口");
    tokio::spawn(async move {
        if let Err(e) = axum::serve(listener, app).await {
            eprintln!("测试 WebDAV 服务退出：{e}");
        }
    });
    format!("http://{addr}")
}

async fn handle(
    State(shared): State<Shared>,
    method: Method,
    uri: Uri,
    headers: HeaderMap,
    body: Bytes,
) -> (StatusCode, HeaderMap, Vec<u8>) {
    let key = uri.path().trim_start_matches('/').to_string();
    let mut dav = shared.lock();
    match method.as_str() {
        "GET" => {
            dav.gets.push(key.clone());
            handle_get(&dav, &key)
        }
        "PUT" => handle_put(&mut dav, &key, &headers, body.to_vec()),
        "MKCOL" => handle_mkcol(&mut dav, key.trim_end_matches('/')),
        "DELETE" => handle_delete(&mut dav, &key),
        _ => (StatusCode::METHOD_NOT_ALLOWED, HeaderMap::new(), Vec::new()),
    }
}

fn handle_get(dav: &FakeDav, key: &str) -> (StatusCode, HeaderMap, Vec<u8>) {
    let Some(bytes) = dav.files.get(key) else {
        return (StatusCode::NOT_FOUND, HeaderMap::new(), Vec::new());
    };
    let mut headers = HeaderMap::new();
    if let Some(etag) = dav.etag_of(key) {
        if let Ok(tag) = etag.parse() {
            headers.insert("etag", tag);
        }
    }
    (StatusCode::OK, headers, bytes.clone())
}

fn handle_put(
    dav: &mut FakeDav,
    key: &str,
    headers: &HeaderMap,
    body: Vec<u8>,
) -> (StatusCode, HeaderMap, Vec<u8>) {
    dav.puts.push(key.to_string());
    dav.put_headers.push((key.to_string(), headers.clone()));
    let foreign_target = dav.foreign_path.as_deref().is_none_or(|path| path == key);
    if dav.foreign_writes > 0 && foreign_target {
        dav.foreign_writes -= 1;
        dav.bump_etag(key);
    }
    let current = dav.files.get(key).and_then(|_| dav.etag_of(key));
    let if_match = headers.get("if-match").and_then(|value| value.to_str().ok());
    let if_none_match = headers.get("if-none-match").and_then(|value| value.to_str().ok());
    let matched = if_match.is_none_or(|tag| Some(tag) == current.as_deref());
    let absent = if_none_match != Some("*") || current.is_none();
    if !matched || !absent {
        return (StatusCode::PRECONDITION_FAILED, HeaderMap::new(), Vec::new());
    }
    dav.files.insert(key.to_string(), body);
    dav.bump_etag(key);
    (StatusCode::CREATED, HeaderMap::new(), Vec::new())
}

fn handle_mkcol(dav: &mut FakeDav, key: &str) -> (StatusCode, HeaderMap, Vec<u8>) {
    dav.mkcols.push(key.to_string());
    if !dav.dirs.insert(key.to_string()) {
        return (StatusCode::METHOD_NOT_ALLOWED, HeaderMap::new(), Vec::new());
    }
    (StatusCode::CREATED, HeaderMap::new(), Vec::new())
}

fn handle_delete(dav: &mut FakeDav, key: &str) -> (StatusCode, HeaderMap, Vec<u8>) {
    if dav.files.remove(key).is_some() || dav.dirs.remove(key) {
        dav.deletes.push(key.to_string());
        dav.bump_etag(key);
        return (StatusCode::NO_CONTENT, HeaderMap::new(), Vec::new());
    }
    (StatusCode::NOT_FOUND, HeaderMap::new(), Vec::new())
}
