//! WebDAV 读写：GET 记下强 ETag，PUT 带 `If-Match` / `If-None-Match: *`，412 交给上层整轮重来。
//!
//! 所有路径都相对配置的 WebDAV 根目录；同步 v2 还会用到 MKCOL 建目录和 DELETE 清理旧 blob。

use crate::models::WebDavConfig;
use base64::{engine::general_purpose::STANDARD as B64, Engine as _};
use reqwest::{header, Client, Method, StatusCode};
use std::time::Duration;

const REQUEST_TIMEOUT: Duration = Duration::from_secs(25);
const WEAK_ETAG_PREFIX: &str = "W/";
const MKCOL_METHOD: &[u8] = b"MKCOL";

pub struct RemoteFile {
    pub bytes: Vec<u8>,
    /// 强 ETag；服务器没给或只给弱 ETag 时为 `None`。
    pub etag: Option<String>,
}

#[derive(Debug, Clone, PartialEq)]
pub enum WritePrecondition {
    /// 云端文件未被改动才写入。
    IfMatch(String),
    /// 云端还没有文件才写入。
    IfAbsent,
    /// 服务器不提供强 ETag，只能直接覆盖。
    Unconditional,
}

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum PutOutcome {
    Stored,
    /// HTTP 412：云端在本轮同步期间被别的设备改过。
    Conflict,
}

pub struct WebDavRemote {
    client: Client,
    base: String,
    authorization: String,
}

/// 根据 GET 结果决定 PUT 的前置条件。
pub fn precondition_for(remote: Option<&RemoteFile>) -> WritePrecondition {
    match remote {
        None => WritePrecondition::IfAbsent,
        Some(RemoteFile { etag: Some(tag), .. }) => WritePrecondition::IfMatch(tag.clone()),
        Some(_) => WritePrecondition::Unconditional,
    }
}

fn strong_etag(headers: &header::HeaderMap) -> Option<String> {
    let raw = headers.get(header::ETAG)?.to_str().ok()?.trim();
    (!raw.is_empty() && !raw.starts_with(WEAK_ETAG_PREFIX)).then(|| raw.to_string())
}

impl WebDavRemote {
    pub fn new(cfg: &WebDavConfig) -> Result<Self, String> {
        let client = crate::net_proxy::apply_proxy_policy(Client::builder().timeout(REQUEST_TIMEOUT))
            .build()
            .map_err(|e| format!("创建 WebDAV 客户端失败：{}", e))?;
        Ok(Self {
            client,
            base: cfg.url.trim().trim_end_matches('/').to_string(),
            authorization: format!(
                "Basic {}",
                B64.encode(format!("{}:{}", cfg.username, cfg.password))
            ),
        })
    }

    fn url(&self, relative: &str) -> String {
        let relative = relative.trim_start_matches('/');
        if relative.is_empty() {
            format!("{}/", self.base)
        } else {
            format!("{}/{}", self.base, relative)
        }
    }

    /// 拉取相对路径上的文件；404 返回 `None`。
    pub async fn fetch_at(&self, relative: &str) -> Result<Option<RemoteFile>, String> {
        let resp = self
            .client
            .get(self.url(relative))
            .header(header::AUTHORIZATION, &self.authorization)
            .send()
            .await
            .map_err(|e| format!("WebDAV 拉取失败：{}", e))?;
        if resp.status() == StatusCode::NOT_FOUND {
            return Ok(None);
        }
        if !resp.status().is_success() {
            return Err(format!("WebDAV 拉取返回 HTTP {}", resp.status()));
        }
        let etag = strong_etag(resp.headers());
        let bytes = resp
            .bytes()
            .await
            .map_err(|e| format!("WebDAV 读取响应失败：{}", e))?;
        Ok(Some(RemoteFile {
            bytes: bytes.to_vec(),
            etag,
        }))
    }

    /// 上传到相对路径；前置条件不满足时返回 `Conflict`。
    pub async fn store_at(
        &self,
        relative: &str,
        payload: Vec<u8>,
        precondition: &WritePrecondition,
    ) -> Result<PutOutcome, String> {
        let mut req = self
            .client
            .put(self.url(relative))
            .header(header::AUTHORIZATION, &self.authorization)
            .header(header::CONTENT_TYPE, "application/octet-stream");
        req = match precondition {
            WritePrecondition::IfMatch(tag) => req.header(header::IF_MATCH, tag),
            WritePrecondition::IfAbsent => req.header(header::IF_NONE_MATCH, "*"),
            WritePrecondition::Unconditional => req,
        };
        let resp = req
            .body(payload)
            .send()
            .await
            .map_err(|e| format!("WebDAV 上传失败：{}", e))?;
        if resp.status() == StatusCode::PRECONDITION_FAILED {
            return Ok(PutOutcome::Conflict);
        }
        if !resp.status().is_success() {
            return Err(format!("WebDAV 上传返回 HTTP {}", resp.status()));
        }
        Ok(PutOutcome::Stored)
    }

    /// 创建目录；统一补齐末尾 `/` 避免 Apache/Nginx/坚果云等 WebDAV 将无斜杠 MKCOL 301 重定向为 GET，已存在（405/301/302）视为成功。
    pub async fn mkcol(&self, relative: &str) -> Result<(), String> {
        let method = Method::from_bytes(MKCOL_METHOD).map_err(|e| format!("构造 MKCOL 请求失败：{}", e))?;
        let col_url = format!("{}/", self.url(relative).trim_end_matches('/'));
        let resp = self
            .client
            .request(method, col_url)
            .header(header::AUTHORIZATION, &self.authorization)
            .send()
            .await
            .map_err(|e| format!("WebDAV 创建目录失败：{}", e))?;
        let status = resp.status();
        if status.is_success()
            || status == StatusCode::METHOD_NOT_ALLOWED
            || status == StatusCode::MOVED_PERMANENTLY
            || status == StatusCode::FOUND
        {
            return Ok(());
        }
        Err(format!("WebDAV 创建目录 {relative} 返回 HTTP {status}"))
    }

    /// 删除文件；404 视为成功。
    pub async fn delete_at(&self, relative: &str) -> Result<(), String> {
        let resp = self
            .client
            .delete(self.url(relative))
            .header(header::AUTHORIZATION, &self.authorization)
            .send()
            .await
            .map_err(|e| format!("WebDAV 删除失败：{}", e))?;
        let status = resp.status();
        if status.is_success() || status == StatusCode::NOT_FOUND {
            return Ok(());
        }
        Err(format!("WebDAV 删除 {relative} 返回 HTTP {status}"))
    }
}
