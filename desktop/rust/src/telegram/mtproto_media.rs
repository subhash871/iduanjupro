use super::models::{TgButton, TgLinkPreview, TgMedia, TgMediaKind, TgPost, TgTextLink};
use crate::proxy::TgVideoStreamMeta;
use axum::http::StatusCode;
use bytes::Bytes;
use grammers_client::media::{Document, Downloadable, Media, Photo, PhotoSize};
use grammers_client::message::Message;
use grammers_client::{tl, Client};
use parking_lot::RwLock;
use std::collections::HashMap;
use std::pin::Pin;

const MAX_CHUNK_SIZE: i32 = 512 * 1024;
const MTPROTO_TICKETS_CAP: usize = 4096;

#[derive(Clone)]
pub enum MtprotoImageTicket {
    Photo(Photo),
    Thumb {
        thumb: PhotoSize,
        dc_id: Option<i32>,
    },
    DocumentImage {
        doc: Document,
        mime: String,
    },
    RawLocation {
        location: tl::enums::InputFileLocation,
        dc_id: Option<i32>,
    },
}

#[derive(Clone)]
pub struct MtprotoVideoTicket {
    pub doc: Document,
    pub mime: String,
    pub size: Option<u64>,
    pub file_name: String,
}

struct DcThumbDownloadable {
    thumb: PhotoSize,
    dc_id: Option<i32>,
}

impl Downloadable for DcThumbDownloadable {
    fn to_raw_input_location(&self) -> Option<tl::enums::InputFileLocation> {
        self.thumb.to_raw_input_location()
    }

    fn to_data(&self) -> Option<Vec<u8>> {
        self.thumb.to_data()
    }

    fn size(&self) -> Option<usize> {
        Some(self.thumb.size()).filter(|&s| s > 0)
    }

    fn dc_id(&self) -> Option<i32> {
        self.dc_id
    }
}

struct RawLocDownloadable {
    location: tl::enums::InputFileLocation,
    dc_id: Option<i32>,
}

impl Downloadable for RawLocDownloadable {
    fn to_raw_input_location(&self) -> Option<tl::enums::InputFileLocation> {
        Some(self.location.clone())
    }

    fn dc_id(&self) -> Option<i32> {
        self.dc_id
    }
}

pub struct MtprotoMediaRegistry {
    proxy_port: u16,
    seq: RwLock<u64>,
    images: RwLock<HashMap<String, (u64, MtprotoImageTicket)>>,
    videos: RwLock<HashMap<String, (u64, MtprotoVideoTicket)>>,
}

impl MtprotoMediaRegistry {
    pub fn new(proxy_port: u16) -> Self {
        Self {
            proxy_port,
            seq: RwLock::new(0),
            images: RwLock::new(HashMap::new()),
            videos: RwLock::new(HashMap::new()),
        }
    }

    fn next_seq(&self) -> u64 {
        let mut s = self.seq.write();
        *s = s.wrapping_add(1);
        *s
    }

    pub fn register_image(&self, key_hint: &str, item: MtprotoImageTicket) -> String {
        let token = format!("{:x}", md5_u128(key_hint.as_bytes()));
        let ts = self.next_seq();
        let mut map = self.images.write();
        if !map.contains_key(&token) && map.len() >= MTPROTO_TICKETS_CAP {
            if let Some(oldest) = map.iter().min_by_key(|(_, (t, _))| *t).map(|(k, _)| k.clone()) {
                map.remove(&oldest);
            }
        }
        map.insert(token.clone(), (ts, item));
        format!("http://127.0.0.1:{}/tg/image/{}", self.proxy_port, token)
    }

    pub fn register_video(&self, key_hint: &str, ext: &str, item: MtprotoVideoTicket) -> String {
        let token = format!("{:x}", md5_u128(key_hint.as_bytes()));
        let ts = self.next_seq();
        let mut map = self.videos.write();
        if !map.contains_key(&token) && map.len() >= MTPROTO_TICKETS_CAP {
            if let Some(oldest) = map.iter().min_by_key(|(_, (t, _))| *t).map(|(k, _)| k.clone()) {
                map.remove(&oldest);
            }
        }
        map.insert(token.clone(), (ts, item));
        let clean_ext = if ext.starts_with('.') {
            ext.to_string()
        } else {
            format!(".{}", ext)
        };
        format!(
            "http://127.0.0.1:{}/tg/video/{}{}",
            self.proxy_port, token, clean_ext
        )
    }

    pub fn get_image(&self, ticket: &str) -> Option<MtprotoImageTicket> {
        let ts = self.next_seq();
        let mut map = self.images.write();
        let entry = map.get_mut(ticket)?;
        entry.0 = ts;
        Some(entry.1.clone())
    }

    pub fn get_video(&self, ticket: &str) -> Option<MtprotoVideoTicket> {
        let ts = self.next_seq();
        let mut map = self.videos.write();
        let entry = map.get_mut(ticket)?;
        entry.0 = ts;
        Some(entry.1.clone())
    }

    pub fn clear(&self) {
        self.images.write().clear();
        self.videos.write().clear();
    }
}

fn md5_u128(input: &[u8]) -> u128 {
    use md5::{Digest, Md5};
    let digest = Md5::digest(input);
    u128::from_be_bytes(digest.into())
}

fn sniff_image_mime(bytes: &[u8], fallback: &str) -> String {
    if bytes.starts_with(&[0x89, b'P', b'N', b'G']) {
        "image/png".to_string()
    } else if bytes.len() >= 12 && &bytes[0..4] == b"RIFF" && &bytes[8..12] == b"WEBP" {
        "image/webp".to_string()
    } else if bytes.starts_with(b"GIF8") {
        "image/gif".to_string()
    } else if bytes.starts_with(&[0xFF, 0xD8]) {
        "image/jpeg".to_string()
    } else {
        fallback.to_string()
    }
}

pub async fn download_image_bytes(
    client: &Client,
    item: MtprotoImageTicket,
) -> Result<(String, Bytes), String> {
    let mut out = Vec::new();
    let fallback_mime = match &item {
        MtprotoImageTicket::DocumentImage { mime, .. } if !mime.is_empty() => mime.clone(),
        _ => "image/jpeg".to_string(),
    };
    let mut iter = match item {
        MtprotoImageTicket::Photo(photo) => client.iter_download(&photo),
        MtprotoImageTicket::Thumb { thumb, dc_id } => {
            let dl = DcThumbDownloadable { thumb, dc_id };
            client.iter_download(&dl)
        }
        MtprotoImageTicket::DocumentImage { doc, .. } => client.iter_download(&doc),
        MtprotoImageTicket::RawLocation { location, dc_id } => {
            let dl = RawLocDownloadable { location, dc_id };
            client.iter_download(&dl)
        }
    };
    while let Some(chunk) = iter
        .next()
        .await
        .map_err(|e| format!("下载 Telegram 图片失败：{}", e))?
    {
        out.extend_from_slice(&chunk);
        if out.len() > 48 * 1024 * 1024 {
            break;
        }
    }
    if out.is_empty() {
        return Err("Telegram 返回空图片数据".to_string());
    }
    let ct = sniff_image_mime(&out, &fallback_mime);
    Ok((ct, Bytes::from(out)))
}

fn parse_byte_range(range_hdr: &str, total: u64) -> Option<Result<(u64, u64), ()>> {
    let spec = range_hdr.trim().strip_prefix("bytes=")?;
    let first = spec.split(',').next()?.trim();
    let (start_s, end_s) = first.split_once('-')?;
    if total == 0 {
        return Some(Err(()));
    }
    if start_s.trim().is_empty() {
        let suffix = end_s.trim().parse::<u64>().ok()?;
        if suffix == 0 {
            return Some(Err(()));
        }
        let s = total.saturating_sub(suffix);
        return Some(Ok((s, total - 1)));
    }
    let start = start_s.trim().parse::<u64>().ok()?;
    if start >= total {
        return Some(Err(()));
    }
    if end_s.trim().is_empty() {
        return Some(Ok((start, total - 1)));
    }
    let end = end_s.trim().parse::<u64>().ok()?;
    if end < start {
        return Some(Err(()));
    }
    Some(Ok((start, end.min(total - 1))))
}

pub async fn open_mtproto_video_stream(
    client: Client,
    entry: MtprotoVideoTicket,
    range_header: Option<String>,
    is_head: bool,
) -> Result<TgVideoStreamMeta, (StatusCode, String)> {
    let content_type = if entry.mime.trim().is_empty() {
        "video/mp4".to_string()
    } else {
        entry.mime.clone()
    };
    let total = entry
        .size
        .or_else(|| entry.doc.size().map(|s| s as u64))
        .unwrap_or(0);

    let (status, start, end_inclusive, content_range) = if total > 0 {
        if let Some(hdr) = &range_header {
            match parse_byte_range(hdr, total) {
                Some(Ok((s, e))) => (
                    StatusCode::PARTIAL_CONTENT,
                    s,
                    e,
                    Some(format!("bytes {}-{}/{}", s, e, total)),
                ),
                Some(Err(())) => {
                    return Err((StatusCode::RANGE_NOT_SATISFIABLE, format!("bytes */{}", total)));
                }
                None => (StatusCode::OK, 0, total - 1, None),
            }
        } else {
            (StatusCode::OK, 0, total - 1, None)
        }
    } else {
        (StatusCode::OK, 0, u64::MAX / 2, None)
    };

    let content_length = if total > 0 { end_inclusive - start + 1 } else { 0 };

    if is_head {
        return Ok(TgVideoStreamMeta {
            status,
            content_type,
            content_length,
            content_range,
            stream: None,
        });
    }

    // Align MTProto `upload.getFile` offsets strictly to `MAX_CHUNK_SIZE` (512 KiB).
    // Because 1 MiB = 2 * 512 KiB, `(offset % 1 MiB) + 512 KiB <= 1 MiB` ALWAYS holds,
    // guaranteeing zero `400 OFFSET_INVALID` errors on real Telegram servers while preserving
    // automatic DC migration (303) & `copy_auth_to_dc` inside `DownloadIter`!
    let chunk_sz = MAX_CHUNK_SIZE as u64;
    let skip_chunks = (start / chunk_sz) as i32;
    let mut skip_in_first = (start % chunk_sz) as usize;
    let mut remaining = if total > 0 { content_length } else { u64::MAX };
    let doc = entry.doc;

    let (tx, rx) = tokio::sync::mpsc::channel::<Result<Bytes, std::io::Error>>(4);
    tokio::spawn(async move {
        let mut iter = client
            .iter_download(&doc)
            .chunk_size(MAX_CHUNK_SIZE)
            .skip_chunks(skip_chunks);
        while remaining > 0 {
            match iter.next().await {
                Ok(Some(chunk)) => {
                    if chunk.is_empty() {
                        break;
                    }
                    let slice = if skip_in_first > 0 {
                        if skip_in_first >= chunk.len() {
                            skip_in_first -= chunk.len();
                            continue;
                        }
                        let s = skip_in_first;
                        skip_in_first = 0;
                        &chunk[s..]
                    } else {
                        &chunk[..]
                    };
                    let take = (slice.len() as u64).min(remaining) as usize;
                    remaining -= take as u64;
                    if tx.send(Ok(Bytes::copy_from_slice(&slice[..take]))).await.is_err() {
                        break;
                    }
                }
                Ok(None) => break,
                Err(e) => {
                    let _ = tx
                        .send(Err(std::io::Error::other(format!(
                            "MTProto 视频流读取失败：{}",
                            e
                        ))))
                        .await;
                    break;
                }
            }
        }
    });

    let stream: Pin<Box<dyn futures_util::Stream<Item = Result<Bytes, std::io::Error>> + Send>> =
        Box::pin(futures_util::stream::unfold(rx, |mut rx| async move {
            rx.recv().await.map(|item| (item, rx))
        }));

    Ok(TgVideoStreamMeta {
        status,
        content_type,
        content_length,
        content_range,
        stream: Some(stream),
    })
}

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
enum DocClass {
    Gif,
    Video,
    Photo,
    Other,
}

fn classify_document(doc: &Document) -> (DocClass, &'static str, String) {
    let mime = doc.mime_type().unwrap_or("").trim().to_ascii_lowercase();
    let fname = doc.name().unwrap_or("").trim().to_ascii_lowercase();
    let ext = fname
        .rsplit_once('.')
        .map(|(_, e)| format!(".{}", e))
        .unwrap_or_default();

    if mime == "image/gif"
        || (doc.is_animated() && (mime.starts_with("video/") || ext == ".mp4" || ext == ".gif"))
    {
        let out_ext = if mime == "image/gif" || ext == ".gif" {
            ".gif"
        } else {
            ".mp4"
        };
        let out_mime = if mime.is_empty() {
            "video/mp4".to_string()
        } else {
            mime
        };
        return (DocClass::Gif, out_ext, out_mime);
    }

    let is_video_ext = matches!(
        ext.as_str(),
        ".mp4" | ".mkv" | ".mov" | ".m4v" | ".webm" | ".ts" | ".avi" | ".flv"
    );
    if mime.starts_with("video/") || is_video_ext {
        let out_ext = match ext.as_str() {
            ".mkv" => ".mkv",
            ".webm" => ".webm",
            ".mov" => ".mov",
            ".ts" => ".ts",
            ".avi" => ".avi",
            ".flv" => ".flv",
            _ => ".mp4",
        };
        let out_mime = if mime.starts_with("video/") {
            mime
        } else {
            match out_ext {
                ".mkv" => "video/x-matroska",
                ".webm" => "video/webm",
                ".mov" => "video/quicktime",
                ".ts" => "video/mp2t",
                ".avi" => "video/x-msvideo",
                ".flv" => "video/x-flv",
                _ => "video/mp4",
            }
            .to_string()
        };
        return (DocClass::Video, out_ext, out_mime);
    }

    let is_photo_ext = matches!(
        ext.as_str(),
        ".jpg" | ".jpeg" | ".png" | ".webp" | ".bmp" | ".heic"
    );
    if mime.starts_with("image/") || is_photo_ext {
        let out_mime = if mime.starts_with("image/") {
            mime
        } else {
            "image/jpeg".to_string()
        };
        return (DocClass::Photo, ".jpg", out_mime);
    }

    (DocClass::Other, "", mime)
}

fn best_raster_thumb(thumbs: Vec<PhotoSize>) -> Option<PhotoSize> {
    // Prefer downloadable/cached raster thumbs over tiny stripped thumbs, and skip vector Path thumbs ("j")
    let best_full = thumbs
        .iter()
        .filter(|t| {
            matches!(
                t,
                PhotoSize::Size(_) | PhotoSize::Progressive(_) | PhotoSize::Cached(_)
            )
        })
        .max_by_key(|t| t.size())
        .cloned();
    if best_full.is_some() {
        return best_full;
    }
    thumbs
        .into_iter()
        .filter(|t| matches!(t, PhotoSize::Stripped(_)) && t.size() > 0)
        .max_by_key(|t| t.size())
}

fn slice_utf16(text: &str, offset: usize, length: usize) -> Option<String> {
    if length == 0 {
        return None;
    }
    let units: Vec<u16> = text.encode_utf16().collect();
    let end = offset.checked_add(length)?;
    if end > units.len() {
        return None;
    }
    String::from_utf16(&units[offset..end]).ok()
}

fn format_views(v: i32) -> String {
    if v >= 1_000_000 {
        format!("{:.1}M", v as f64 / 1_000_000.0)
    } else if v >= 10_000 {
        format!("{:.1}K", v as f64 / 1_000.0)
    } else if v > 0 {
        v.to_string()
    } else {
        String::new()
    }
}

/// Converts a slice of `grammers_client::message::Message` (descending or any order) into
/// grouped `Vec<TgPost>` (merging consecutive/same `grouped_id` media albums!).
pub fn map_messages_to_posts(
    messages: &[Message],
    channel_label: &str,
    chat_id: Option<i64>,
    registry: &MtprotoMediaRegistry,
) -> Vec<TgPost> {
    struct DraftPost {
        grouped_id: Option<i64>,
        items: Vec<(i32, TgMedia)>,
        post: TgPost,
    }

    let mut drafts: Vec<DraftPost> = Vec::new();
    let mut group_idx: HashMap<i64, usize> = HashMap::new();

    for msg in messages {
        if matches!(msg.raw, tl::enums::Message::Empty(_)) {
            continue;
        }
        let msg_id = msg.id();
        if msg_id <= 0 {
            continue;
        }
        let gid = msg.grouped_id();

        // Extract media item (if any) + optional webpage preview / attachment fallback
        let mut media_item: Option<TgMedia> = None;
        let mut preview_item: Option<TgLinkPreview> = None;
        let mut attachment_fallback: Option<String> = None;
        let link_url = if !channel_label.is_empty() && !channel_label.starts_with('-') {
            format!("https://t.me/{}/{}", channel_label, msg_id)
        } else {
            String::new()
        };

        if let Some(media) = msg.media() {
            match media {
                Media::Photo(photo) => {
                    let spoiler = photo.is_spoiler();
                    let thumb_url = registry.register_image(
                        &format!("photo:{}:{}:{}", chat_id.unwrap_or(0), msg_id, photo.id()),
                        MtprotoImageTicket::Photo(photo),
                    );
                    media_item = Some(TgMedia {
                        kind: TgMediaKind::Photo,
                        thumb: thumb_url,
                        video: None,
                        duration: 0,
                        link: link_url.clone(),
                        spoiler,
                        size: None,
                        file_name: None,
                        mime: Some("image/jpeg".to_string()),
                    });
                }
                Media::Document(doc) => {
                    let (cls, ext, mime) = classify_document(&doc);
                    let spoiler = doc.is_spoiler();
                    let size = doc.size().map(|s| s as u64);
                    let fname = doc
                        .name()
                        .map(str::trim)
                        .filter(|s| !s.is_empty())
                        .map(str::to_string);
                    let dc_id = doc.dc_id();
                    match cls {
                        DocClass::Video | DocClass::Gif => {
                            let thumb_url = best_raster_thumb(doc.thumbs())
                                .map(|th| {
                                    registry.register_image(
                                        &format!("docthumb:{}:{}:{}", chat_id.unwrap_or(0), msg_id, doc.id()),
                                        MtprotoImageTicket::Thumb { thumb: th, dc_id },
                                    )
                                })
                                .unwrap_or_default();
                            let dur = doc.duration().map(|d| d.round() as i32).unwrap_or(0);
                            let video_url = registry.register_video(
                                &format!("docvid:{}:{}:{}", chat_id.unwrap_or(0), msg_id, doc.id()),
                                ext,
                                MtprotoVideoTicket {
                                    doc,
                                    mime: mime.clone(),
                                    size,
                                    file_name: fname.clone().unwrap_or_default(),
                                },
                            );
                            media_item = Some(TgMedia {
                                kind: if cls == DocClass::Gif {
                                    TgMediaKind::Gif
                                } else {
                                    TgMediaKind::Video
                                },
                                thumb: thumb_url,
                                video: Some(video_url),
                                duration: dur,
                                link: link_url.clone(),
                                spoiler,
                                size,
                                file_name: fname,
                                mime: Some(mime),
                            });
                        }
                        DocClass::Photo => {
                            let img_url = registry.register_image(
                                &format!("docimg:{}:{}:{}", chat_id.unwrap_or(0), msg_id, doc.id()),
                                MtprotoImageTicket::DocumentImage {
                                    doc,
                                    mime: mime.clone(),
                                },
                            );
                            media_item = Some(TgMedia {
                                kind: TgMediaKind::Photo,
                                thumb: img_url,
                                video: None,
                                duration: 0,
                                link: link_url.clone(),
                                spoiler,
                                size,
                                file_name: fname,
                                mime: Some(mime),
                            });
                        }
                        DocClass::Other => {
                            let label = fname.unwrap_or_else(|| "文件附件".to_string());
                            attachment_fallback = Some(format!("📎 {}", label));
                        }
                    }
                }
                Media::WebPage(wp) => {
                    if let tl::enums::WebPage::Page(page) = wp.raw.webpage {
                        let image = page
                            .photo
                            .map(Photo::from_raw)
                            .map(|ph| {
                                registry.register_image(
                                    &format!("wp:{}:{}:{}", chat_id.unwrap_or(0), msg_id, ph.id()),
                                    MtprotoImageTicket::Photo(ph),
                                )
                            })
                            .unwrap_or_default();
                        preview_item = Some(TgLinkPreview {
                            site: page.site_name.unwrap_or_default(),
                            title: page.title.unwrap_or_default(),
                            desc: page.description.unwrap_or_default(),
                            image,
                            url: page.url,
                        });
                    }
                }
                _ => {}
            }
        }

        // Extract text & entities
        let mut text = msg.text().to_string();
        let mut text_links: Vec<TgTextLink> = Vec::new();
        let mut links: Vec<String> = Vec::new();
        if let Some(entities) = msg.fmt_entities() {
            for ent in entities {
                match ent {
                    tl::enums::MessageEntity::TextUrl(e)
                        if e.offset >= 0 && e.length > 0 && !e.url.is_empty() =>
                    {
                        text_links.push(TgTextLink {
                            offset: e.offset as usize,
                            length: e.length as usize,
                            url: e.url.clone(),
                        });
                        if !links.contains(&e.url) {
                            links.push(e.url.clone());
                        }
                    }
                    tl::enums::MessageEntity::Url(e) if e.offset >= 0 && e.length > 0 => {
                        if let Some(raw_u) = slice_utf16(&text, e.offset as usize, e.length as usize) {
                            let full = if raw_u.contains("://") {
                                raw_u
                            } else {
                                format!("https://{}", raw_u)
                            };
                            text_links.push(TgTextLink {
                                offset: e.offset as usize,
                                length: e.length as usize,
                                url: full.clone(),
                            });
                            if !links.contains(&full) {
                                links.push(full);
                            }
                        }
                    }
                    tl::enums::MessageEntity::Mention(e) if e.offset >= 0 && e.length > 0 => {
                        if let Some(m) = slice_utf16(&text, e.offset as usize, e.length as usize) {
                            let uname = m.trim_start_matches('@');
                            if !uname.is_empty() {
                                let url = format!("https://t.me/{}", uname);
                                text_links.push(TgTextLink {
                                    offset: e.offset as usize,
                                    length: e.length as usize,
                                    url,
                                });
                            }
                        }
                    }
                    _ => {}
                }
            }
        }

        if text.is_empty() && media_item.is_none() {
            if let Some(att) = attachment_fallback {
                text = att;
            }
        }

        // Extract inline buttons
        let mut buttons: Vec<TgButton> = Vec::new();
        if let Some(tl::enums::ReplyMarkup::ReplyInlineMarkup(markup)) = msg.reply_markup() {
            for row in markup.rows {
                let tl::enums::KeyboardInlineButtonRow::Row(r) = row;
                for raw_btn in r.buttons {
                    let tl::enums::KeyboardInlineButton::Button(btn) = raw_btn;
                    let url_opt = match btn.r#type {
                        tl::enums::InlineButtonType::Url(u) => Some(u.url),
                        tl::enums::InlineButtonType::UrlAuth(u) => Some(u.url),
                        tl::enums::InlineButtonType::WebView(u) => Some(u.url),
                        _ => None,
                    };
                    if let Some(url) = url_opt {
                        let label = btn.text.trim().to_string();
                        if !label.is_empty() && !url.is_empty() {
                            buttons.push(TgButton { text: label, url });
                        }
                    }
                }
            }
        }

        // Merge into existing album draft if `grouped_id` matches
        if let Some(g) = gid {
            if let Some(&idx) = group_idx.get(&g) {
                let draft = &mut drafts[idx];
                if let Some(m) = media_item {
                    draft.items.push((msg_id, m));
                }
                if draft.post.text.is_empty() && !text.is_empty() {
                    draft.post.text = text;
                    draft.post.text_links = text_links;
                    draft.post.links = links;
                }
                if draft.post.buttons.is_empty() && !buttons.is_empty() {
                    draft.post.buttons = buttons;
                }
                if draft.post.preview.is_none() && preview_item.is_some() {
                    draft.post.preview = preview_item;
                }
                if draft.post.views.is_empty() {
                    if let Some(v) = msg.view_count() {
                        draft.post.views = format_views(v);
                    }
                }
                // Use lowest msg_id in album as canonical permalink msg_id (matches Telegram album permalinks)
                if msg_id < draft.post.msg_id {
                    draft.post.msg_id = msg_id;
                }
                continue;
            }
        }

        let is_service = msg.action().is_some();
        if is_service && text.is_empty() && media_item.is_none() {
            continue;
        }

        let author = msg
            .post_author()
            .map(str::to_string)
            .or_else(|| msg.sender().and_then(|s| s.name().map(str::to_string)))
            .unwrap_or_default();
        let forwarded_from = match msg.forward_header() {
            Some(tl::enums::MessageFwdHeader::Header(h)) => h.from_name.unwrap_or_default(),
            None => String::new(),
        };
        let date = msg.date().as_second();
        let views = msg.view_count().map(format_views).unwrap_or_default();

        let post = TgPost {
            channel: channel_label.to_string(),
            chat_id,
            msg_id,
            date,
            author,
            text,
            text_links,
            media: Vec::new(),
            links,
            buttons,
            preview: preview_item,
            views,
            forwarded_from,
            is_service,
            blocked_reason: None,
        };
        let mut items = Vec::new();
        if let Some(m) = media_item {
            items.push((msg_id, m));
        }
        let idx = drafts.len();
        if let Some(g) = gid {
            group_idx.insert(g, idx);
        }
        drafts.push(DraftPost {
            grouped_id: gid,
            items,
            post,
        });
    }

    let mut out = Vec::with_capacity(drafts.len());
    for mut d in drafts {
        let _ = d.grouped_id;
        // Sort album media items ascending by message ID so photos/videos render in original album order
        d.items.sort_by_key(|(id, _)| *id);
        d.post.media = d.items.into_iter().map(|(_, m)| m).collect();
        out.push(d.post);
    }
    out.sort_by_key(|p| std::cmp::Reverse(p.msg_id));
    out
}
