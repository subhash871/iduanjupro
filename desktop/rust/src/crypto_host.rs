use aes::Aes128;
use aes::Aes192;
use aes::Aes256;
use aes_gcm::{
    aead::{Aead, Payload},
    Aes128Gcm, Aes256Gcm, KeyInit as GcmKeyInit, Nonce,
};
use base64::{engine::general_purpose::STANDARD as B64, Engine as _};
use cipher::{
    block_padding::{NoPadding, Pkcs7},
    BlockDecryptMut, BlockEncryptMut, KeyIvInit, StreamCipher,
};
use flate2::read::{DeflateDecoder, GzDecoder, ZlibDecoder};
use hmac::{Hmac, Mac};
use md5::Md5;
use rand::RngCore;
use regex::Regex;
use rsa::pkcs1::DecodeRsaPublicKey;
use rsa::pkcs8::DecodePublicKey;
use rsa::{Oaep, Pkcs1v15Encrypt, Pkcs1v15Sign, RsaPublicKey};
use serde_json::{json, Value};
use sha1::Sha1;
use sha2::{Digest, Sha256, Sha384, Sha512};
use std::io::Read;
use url::Url;

pub fn decode_bytes(s: &str, enc: Option<&str>) -> Result<Vec<u8>, String> {
    match enc.unwrap_or("utf8").to_ascii_lowercase().as_str() {
        "utf8" | "text" => Ok(s.as_bytes().to_vec()),
        "hex" => hex::decode(s.trim()).map_err(|_| "hex 不合法".to_string()),
        "base64" => {
            let mut clean: String = s
                .chars()
                .filter(|c| !c.is_whitespace())
                .map(|c| match c {
                    '-' => '+',
                    '_' => '/',
                    _ => c,
                })
                .collect();
            while clean.len() % 4 != 0 {
                clean.push('=');
            }
            B64.decode(clean.as_bytes())
                .map_err(|_| "base64 不合法".to_string())
        }
        "latin1" => Ok(s.chars().map(|c| (c as u32 & 0xFF) as u8).collect()),
        other => Err(format!("不支持的编码 {}", other)),
    }
}

pub fn encode_bytes(data: &[u8], enc: Option<&str>) -> Result<String, String> {
    match enc.unwrap_or("hex").to_ascii_lowercase().as_str() {
        "hex" => Ok(hex::encode(data)),
        "base64" => Ok(B64.encode(data)),
        "utf8" | "text" => Ok(String::from_utf8_lossy(data).into_owned()),
        "latin1" => Ok(data.iter().map(|&b| b as char).collect()),
        other => Err(format!("不支持的编码 {}", other)),
    }
}

pub fn hash_bytes(alg: &str, data: &[u8]) -> Result<Vec<u8>, String> {
    match alg.to_ascii_lowercase().as_str() {
        "md5" => Ok(Md5::digest(data).to_vec()),
        "sha1" => Ok(Sha1::digest(data).to_vec()),
        "sha256" => Ok(Sha256::digest(data).to_vec()),
        "sha384" => Ok(Sha384::digest(data).to_vec()),
        "sha512" => Ok(Sha512::digest(data).to_vec()),
        other => Err(format!("不支持的哈希 {}", other)),
    }
}

pub fn hmac_bytes(alg: &str, key: &[u8], data: &[u8]) -> Result<Vec<u8>, String> {
    match alg.to_ascii_lowercase().as_str() {
        "md5" => {
            let mut m = <Hmac<Md5> as Mac>::new_from_slice(key).map_err(|e| e.to_string())?;
            m.update(data);
            Ok(m.finalize().into_bytes().to_vec())
        }
        "sha1" => {
            let mut m = <Hmac<Sha1> as Mac>::new_from_slice(key).map_err(|e| e.to_string())?;
            m.update(data);
            Ok(m.finalize().into_bytes().to_vec())
        }
        "sha256" => {
            let mut m = <Hmac<Sha256> as Mac>::new_from_slice(key).map_err(|e| e.to_string())?;
            m.update(data);
            Ok(m.finalize().into_bytes().to_vec())
        }
        "sha512" => {
            let mut m = <Hmac<Sha512> as Mac>::new_from_slice(key).map_err(|e| e.to_string())?;
            m.update(data);
            Ok(m.finalize().into_bytes().to_vec())
        }
        other => Err(format!("不支持的 HMAC {}", other)),
    }
}

pub fn aes_crypt(
    encrypt: bool,
    mode: &str,
    key: &[u8],
    iv: Option<&[u8]>,
    data: &[u8],
    padding: bool,
) -> Result<Vec<u8>, String> {
    aes_crypt_aad(encrypt, mode, key, iv, data, padding, None)
}

pub fn aes_crypt_aad(
    encrypt: bool,
    mode: &str,
    key: &[u8],
    iv: Option<&[u8]>,
    data: &[u8],
    padding: bool,
    aad: Option<&[u8]>,
) -> Result<Vec<u8>, String> {
    match mode.to_ascii_lowercase().as_str() {
        "gcm" => {
            let iv = iv.ok_or("GCM 需要 iv")?;
            if iv.len() != 12 {
                return Err("GCM 需要 12 字节 iv".to_string());
            }
            let nonce = Nonce::from_slice(iv);
            let payload = Payload {
                msg: data,
                aad: aad.unwrap_or(&[]),
            };
            match key.len() {
                16 => {
                    let c = Aes128Gcm::new_from_slice(key).map_err(|e| e.to_string())?;
                    if encrypt {
                        c.encrypt(nonce, payload).map_err(|_| "AES-GCM 加密失败".into())
                    } else {
                        c.decrypt(nonce, payload).map_err(|_| "AES-GCM 解密失败".into())
                    }
                }
                32 => {
                    let c = Aes256Gcm::new_from_slice(key).map_err(|e| e.to_string())?;
                    if encrypt {
                        c.encrypt(nonce, payload).map_err(|_| "AES-GCM 加密失败".into())
                    } else {
                        c.decrypt(nonce, payload).map_err(|_| "AES-GCM 解密失败".into())
                    }
                }
                _ => Err("AES-GCM key 须为 16 或 32 字节".to_string()),
            }
        }
        "ctr" => {
            let iv = iv.ok_or("CTR 需要 16 字节 iv")?;
            if iv.len() != 16 {
                return Err("CTR 需要 16 字节 iv".to_string());
            }
            let mut buf = data.to_vec();
            match key.len() {
                16 => {
                    let mut c =
                        ctr::Ctr128BE::<Aes128>::new_from_slices(key, iv).map_err(|e| e.to_string())?;
                    c.apply_keystream(&mut buf);
                }
                24 => {
                    let mut c =
                        ctr::Ctr128BE::<Aes192>::new_from_slices(key, iv).map_err(|e| e.to_string())?;
                    c.apply_keystream(&mut buf);
                }
                32 => {
                    let mut c =
                        ctr::Ctr128BE::<Aes256>::new_from_slices(key, iv).map_err(|e| e.to_string())?;
                    c.apply_keystream(&mut buf);
                }
                _ => return Err("AES key 长度必须是 16/24/32 字节".into()),
            }
            Ok(buf)
        }
        "cbc" => {
            let iv = iv.ok_or("CBC 需要 16 字节 iv")?;
            if iv.len() != 16 {
                return Err("CBC 需要 16 字节 iv".to_string());
            }
            macro_rules! do_cbc {
                ($aes:ty) => {
                    if encrypt {
                        let c =
                            cbc::Encryptor::<$aes>::new_from_slices(key, iv).map_err(|e| e.to_string())?;
                        if padding {
                            Ok(c.encrypt_padded_vec_mut::<Pkcs7>(data))
                        } else {
                            if data.len() % 16 != 0 {
                                return Err("数据长度不是 16 的倍数".into());
                            }
                            Ok(c.encrypt_padded_vec_mut::<NoPadding>(data))
                        }
                    } else {
                        let c =
                            cbc::Decryptor::<$aes>::new_from_slices(key, iv).map_err(|e| e.to_string())?;
                        if padding {
                            c.decrypt_padded_vec_mut::<Pkcs7>(data)
                                .map_err(|_| "AES-CBC 解密失败".into())
                        } else {
                            c.decrypt_padded_vec_mut::<NoPadding>(data)
                                .map_err(|_| "AES-CBC 解密失败".into())
                        }
                    }
                };
            }
            match key.len() {
                16 => do_cbc!(Aes128),
                24 => do_cbc!(Aes192),
                32 => do_cbc!(Aes256),
                _ => Err("AES key 长度必须是 16/24/32 字节".into()),
            }
        }
        "ecb" => {
            macro_rules! do_ecb {
                ($aes:ty) => {
                    if encrypt {
                        let c = ecb::Encryptor::<$aes>::new_from_slice(key).map_err(|e| e.to_string())?;
                        if padding {
                            Ok(c.encrypt_padded_vec_mut::<Pkcs7>(data))
                        } else {
                            if data.len() % 16 != 0 {
                                return Err("数据长度不是 16 的倍数".into());
                            }
                            Ok(c.encrypt_padded_vec_mut::<NoPadding>(data))
                        }
                    } else {
                        let c = ecb::Decryptor::<$aes>::new_from_slice(key).map_err(|e| e.to_string())?;
                        if padding {
                            c.decrypt_padded_vec_mut::<Pkcs7>(data)
                                .map_err(|_| "AES-ECB 解密失败".into())
                        } else {
                            c.decrypt_padded_vec_mut::<NoPadding>(data)
                                .map_err(|_| "AES-ECB 解密失败".into())
                        }
                    }
                };
            }
            match key.len() {
                16 => do_ecb!(Aes128),
                24 => do_ecb!(Aes192),
                32 => do_ecb!(Aes256),
                _ => Err("AES key 长度必须是 16/24/32 字节".into()),
            }
        }
        other => Err(format!("不支持的 AES 模式 {}", other)),
    }
}

fn parse_rsa_pub(pem: &str) -> Result<RsaPublicKey, String> {
    RsaPublicKey::from_public_key_pem(pem)
        .or_else(|_| RsaPublicKey::from_pkcs1_pem(pem))
        .map_err(|e| format!("RSA 公钥解析失败：{}", e))
}

pub fn rsa_encrypt(pem: &str, data: &[u8], oaep: bool) -> Result<Vec<u8>, String> {
    let key = parse_rsa_pub(pem)?;
    let mut rng = rand::thread_rng();
    if oaep {
        key.encrypt(&mut rng, Oaep::new::<Sha1>(), data)
            .map_err(|e| format!("RSA-OAEP 加密失败：{}", e))
    } else {
        key.encrypt(&mut rng, Pkcs1v15Encrypt, data)
            .map_err(|e| format!("RSA-PKCS1 加密失败：{}", e))
    }
}

pub fn rsa_verify(pem: &str, data: &[u8], sig: &[u8], hash: &str) -> Result<bool, String> {
    let key = parse_rsa_pub(pem)?;
    let res = match hash.to_ascii_lowercase().as_str() {
        "sha1" => {
            let digest = Sha1::digest(data);
            key.verify(Pkcs1v15Sign::new::<Sha1>(), &digest, sig)
        }
        _ => {
            let digest = Sha256::digest(data);
            key.verify(Pkcs1v15Sign::new::<Sha256>(), &digest, sig)
        }
    };
    Ok(res.is_ok())
}

pub fn random_hex(n: usize) -> String {
    let clamped = n.clamp(1, 1024);
    let mut bytes = vec![0u8; clamped];
    rand::thread_rng().fill_bytes(&mut bytes);
    hex::encode(bytes)
}

pub fn gunzip_bytes(data: &[u8]) -> Result<Vec<u8>, String> {
    let mut out = Vec::new();
    if data.len() >= 2 && data[0] == 0x1f && data[1] == 0x8b {
        GzDecoder::new(data)
            .read_to_end(&mut out)
            .map_err(|e| format!("gunzip 失败：{}", e))?;
        return Ok(out);
    }
    if data.len() >= 2 && data[0] == 0x78 {
        ZlibDecoder::new(data)
            .read_to_end(&mut out)
            .map_err(|e| format!("zlib 解压失败：{}", e))?;
        return Ok(out);
    }
    DeflateDecoder::new(data)
        .read_to_end(&mut out)
        .map_err(|e| format!("deflate 解压失败：{}", e))?;
    Ok(out)
}

/// Pure string-substitution Dean Edwards Packer unpacker (no JS eval).
pub fn unpack_packer(js: &str) -> String {
    let Ok(re) = Regex::new(
        r#"(?s)return p\}\s*\(\s*'((?:\\.|[^'\\])*)'\s*,\s*(\d+)\s*,\s*(\d+)\s*,\s*'((?:\\.|[^'\\])*)'\.split\(['"]\|['"]\)"#,
    ) else {
        return String::new();
    };
    let Some(caps) = re.captures(js) else {
        return String::new();
    };
    let payload = caps[1].replace("\\'", "'").replace("\\\\", "\\");
    let radix: usize = caps[2].parse().unwrap_or(36).clamp(2, 62);
    let count: usize = caps[3].parse().unwrap_or(0);
    let symtab: Vec<&str> = caps[4].split('|').collect();

    fn base_encode(mut n: usize, radix: usize) -> String {
        const ALPHABET: &[u8] = b"0123456789abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ";
        if n == 0 {
            return "0".to_string();
        }
        let mut chars = Vec::new();
        while n > 0 {
            chars.push(ALPHABET[n % radix] as char);
            n /= radix;
        }
        chars.into_iter().rev().collect()
    }

    let mut dict = std::collections::HashMap::new();
    for i in 0..count {
        let key = base_encode(i, radix);
        let val = symtab
            .get(i)
            .copied()
            .filter(|s| !s.is_empty())
            .map(|s| s.to_string())
            .unwrap_or_else(|| key.clone());
        dict.insert(key, val);
    }
    let Ok(word_re) = Regex::new(r"\b\w+\b") else {
        return payload;
    };
    word_re
        .replace_all(&payload, |m: &regex::Captures| {
            let w = &m[0];
            dict.get(w).cloned().unwrap_or_else(|| w.to_string())
        })
        .into_owned()
}

pub fn parse_m3u8(text: &str, base_url: &str) -> Value {
    let base = Url::parse(base_url).ok();
    let resolve = |raw: &str| -> String {
        if let Some(ref b) = base {
            b.join(raw.trim())
                .map(|u| u.to_string())
                .unwrap_or_else(|_| raw.trim().to_string())
        } else {
            raw.trim().to_string()
        }
    };
    let mut variants = Vec::new();
    let mut segments = Vec::new();
    let mut pending_variant: Option<(i64, String)> = None;
    let mut pending_dur: Option<f64> = None;
    let mut current_key: Option<Value> = None;

    for raw_line in text.lines() {
        let line = raw_line.trim();
        if line.is_empty() {
            continue;
        }
        if let Some(rest) = line.strip_prefix("#EXT-X-STREAM-INF:") {
            let bw = extract_attr(rest, "BANDWIDTH")
                .and_then(|v| v.parse::<i64>().ok())
                .unwrap_or(0);
            let res = extract_attr(rest, "RESOLUTION").unwrap_or_default();
            pending_variant = Some((bw, res));
        } else if let Some(rest) = line.strip_prefix("#EXTINF:") {
            let dur_str = rest.split(',').next().unwrap_or("0").trim();
            pending_dur = dur_str.parse::<f64>().ok();
        } else if let Some(rest) = line.strip_prefix("#EXT-X-KEY:") {
            let method = extract_attr(rest, "METHOD").unwrap_or_else(|| "NONE".into());
            let uri = extract_attr(rest, "URI").map(|u| resolve(&u));
            let iv = extract_attr(rest, "IV");
            current_key = Some(json!({ "method": method, "uri": uri, "iv": iv }));
        } else if !line.starts_with('#') {
            let url = resolve(line);
            if let Some((bw, res)) = pending_variant.take() {
                variants.push(json!({ "url": url, "bandwidth": bw, "resolution": res }));
            } else {
                segments.push(json!({
                    "url": url,
                    "duration": pending_dur.take().unwrap_or(0.0),
                    "key": current_key
                }));
            }
        }
    }
    json!({
        "isMaster": !variants.is_empty(),
        "variants": variants,
        "segments": segments
    })
}

fn extract_attr(attrs: &str, name: &str) -> Option<String> {
    let pat = format!(r#"{}=(?:"([^"]*)"|([^,\s]*))"#, regex::escape(name));
    let re = Regex::new(&pat).ok()?;
    let caps = re.captures(attrs)?;
    caps.get(1)
        .or_else(|| caps.get(2))
        .map(|m| m.as_str().to_string())
}
