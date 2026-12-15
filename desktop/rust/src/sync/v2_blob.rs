//! v2 段 blob：raw deflate（RFC 1951，不带 `IDJB` 头或 zlib 包装）与段哈希。

use flate2::{read::DeflateDecoder, write::DeflateEncoder, Compression};
use sha2::{Digest, Sha256};
use std::io::{Read, Write};

/// 单个段解压后的字节上限（规格：96 MiB）。
pub const MAX_SEGMENT_BYTES: usize = 96 * 1024 * 1024;

pub fn sha256_hex(bytes: &[u8]) -> String {
    hex::encode(Sha256::digest(bytes))
}

pub fn deflate_raw(bytes: &[u8]) -> Result<Vec<u8>, String> {
    let mut encoder = DeflateEncoder::new(Vec::new(), Compression::default());
    encoder
        .write_all(bytes)
        .map_err(|e| format!("压缩同步段失败：{e}"))?;
    encoder.finish().map_err(|e| format!("压缩同步段失败：{e}"))
}

pub fn inflate_raw(bytes: &[u8]) -> Result<Vec<u8>, String> {
    let limit = MAX_SEGMENT_BYTES as u64 + 1;
    let mut out = Vec::new();
    DeflateDecoder::new(bytes)
        .take(limit)
        .read_to_end(&mut out)
        .map_err(|e| format!("解压同步段失败：{e}"))?;
    if out.len() > MAX_SEGMENT_BYTES {
        return Err("同步段解压后超过 96 MiB".to_string());
    }
    Ok(out)
}

/// 解压后核对长度与哈希；任一项不符都视为坏段。
pub fn inflate_verified(blob: &[u8], sha256: &str, bytes: u64) -> Result<Vec<u8>, String> {
    let raw = inflate_raw(blob)?;
    verify_segment(&raw, sha256, bytes)?;
    Ok(raw)
}

pub fn verify_segment(raw: &[u8], sha256: &str, bytes: u64) -> Result<(), String> {
    if raw.len() as u64 != bytes {
        return Err(format!("同步段长度不符：期望 {bytes}，实际 {}", raw.len()));
    }
    if sha256_hex(raw) != sha256 {
        return Err("同步段哈希不符".to_string());
    }
    Ok(())
}
