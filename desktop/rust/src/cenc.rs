use aes::Aes128;
use cipher::{KeyIvInit, StreamCipher};
use image::{DynamicImage, GenericImageView, ImageFormat, RgbaImage};
use std::io::Cursor;

/// Strips fake PNG / GIF / JPEG header bytes prepended before MPEG-TS sync byte 0x47.
pub fn strip_fake_ts_header(data: &[u8]) -> &[u8] {
    if data.first() == Some(&0x47) && (data.len() < 189 || data.get(188) == Some(&0x47)) {
        return data;
    }
    let limit = data.len().min(4096);
    for i in 0..limit {
        if data[i] == 0x47 {
            let ok1 = i + 188 >= data.len() || data[i + 188] == 0x47;
            let ok2 = i + 376 >= data.len() || data[i + 376] == 0x47;
            if ok1 && ok2 {
                return &data[i..];
            }
        }
    }
    data
}

/// Reassembles horizontal stripe-scrambled comic images (e.g. 18comic `transform: {type: "stripes", segments: 10}`).
pub fn descramble_stripes(img_bytes: &[u8], segments: u32) -> Result<Vec<u8>, String> {
    if segments <= 1 {
        return Ok(img_bytes.to_vec());
    }
    let img = image::load_from_memory(img_bytes).map_err(|e| format!("图片解码失败：{}", e))?;
    let (w, h) = img.dimensions();
    let rgba = img.to_rgba8();
    let mut out = RgbaImage::new(w, h);
    let rem = h % segments;
    let base_h = h / segments;
    let mut dst_y = 0u32;
    for i in (0..segments).rev() {
        let seg_h = if i == segments - 1 { base_h + rem } else { base_h };
        let src_y = i * base_h;
        for row in 0..seg_h {
            if src_y + row < h && dst_y + row < h {
                for x in 0..w {
                    out.put_pixel(x, dst_y + row, *rgba.get_pixel(x, src_y + row));
                }
            }
        }
        dst_y += seg_h;
    }
    let mut encoded = Cursor::new(Vec::new());
    let rgb = DynamicImage::ImageRgba8(out).into_rgb8();
    rgb.write_to(&mut encoded, ImageFormat::Jpeg)
        .map_err(|e| format!("图片重编码失败：{}", e))?;
    Ok(encoded.into_inner())
}

/// Pure-Rust ISO/IEC 23001-7 `cenc` (AES-128-CTR) in-place MP4 decryptor.
/// Supports progressive MP4 (senc in stbl) and fragmented MP4 (moof/traf senc).
pub fn decrypt_cenc_mp4(bytes: &mut [u8], key_hex: &str) -> Result<bool, String> {
    let key = hex::decode(key_hex.trim()).map_err(|_| "content key 不是合法 hex".to_string())?;
    if key.len() != 16 {
        return Err("content key 必须是 32 位 hex (16 字节)".to_string());
    }
    let mut patches: Vec<(usize, Vec<u8>)> = Vec::new();
    let mut jobs: Vec<(Vec<u8>, Vec<(usize, usize)>)> = Vec::new();
    let top = read_boxes(bytes, 0, bytes.len());
    let Some(moov) = top.iter().find(|b| &b.kind == b"moov") else {
        return Err("MP4 缺少 moov".to_string());
    };
    let mut tracks: std::collections::HashMap<u32, TrackEncInfo> = std::collections::HashMap::new();
    let mut trex_default_size: std::collections::HashMap<u32, u32> = std::collections::HashMap::new();

    for b in read_boxes(bytes, moov.body, moov.end) {
        if &b.kind == b"pssh" {
            patches.push((b.start + 4, b"free".to_vec()));
        } else if &b.kind == b"mvex" {
            for t in read_boxes(bytes, b.body, b.end) {
                if &t.kind == b"trex" && t.body + 20 <= t.end {
                    trex_default_size.insert(u32_be(bytes, t.body + 4), u32_be(bytes, t.body + 16));
                }
            }
        } else if &b.kind == b"trak" {
            if let Some((info, mut trak_jobs)) = parse_trak(bytes, &b, &mut patches)? {
                jobs.append(&mut trak_jobs);
                tracks.insert(info.track_id, info);
            }
        }
    }
    if tracks.is_empty() {
        return Ok(false);
    }

    for moof in top.iter().filter(|b| &b.kind == b"moof") {
        for traf in read_boxes(bytes, moof.body, moof.end)
            .into_iter()
            .filter(|b| &b.kind == b"traf")
        {
            let mut frag_jobs = parse_traf(bytes, moof, &traf, &tracks, &trex_default_size, &mut patches)?;
            jobs.append(&mut frag_jobs);
        }
    }

    for (iv_raw, ranges) in jobs {
        let mut iv = [0u8; 16];
        let copy_len = iv_raw.len().min(16);
        iv[..copy_len].copy_from_slice(&iv_raw[..copy_len]);
        let mut cipher = ctr::Ctr128BE::<Aes128>::new_from_slices(&key, &iv)
            .map_err(|e| format!("AES-CTR 初始化失败：{}", e))?;
        for (off, len) in ranges {
            if len == 0 {
                continue;
            }
            if off + len > bytes.len() {
                return Err("CENC 样本越界".to_string());
            }
            cipher.apply_keystream(&mut bytes[off..off + len]);
        }
    }

    for (off, val) in patches {
        if off + val.len() <= bytes.len() {
            bytes[off..off + val.len()].copy_from_slice(&val);
        }
    }
    Ok(true)
}

#[derive(Clone)]
struct Mp4Box {
    kind: [u8; 4],
    start: usize,
    body: usize,
    end: usize,
}

#[derive(Clone)]
struct TrackEncInfo {
    track_id: u32,
    iv_size: usize,
}

fn u16_be(b: &[u8], o: usize) -> u16 {
    u16::from_be_bytes([b[o], b[o + 1]])
}
fn u32_be(b: &[u8], o: usize) -> u32 {
    u32::from_be_bytes([b[o], b[o + 1], b[o + 2], b[o + 3]])
}
fn u64_be(b: &[u8], o: usize) -> u64 {
    u64::from_be_bytes([
        b[o],
        b[o + 1],
        b[o + 2],
        b[o + 3],
        b[o + 4],
        b[o + 5],
        b[o + 6],
        b[o + 7],
    ])
}

fn read_boxes(b: &[u8], start: usize, end: usize) -> Vec<Mp4Box> {
    let mut out = Vec::new();
    let mut cur = start;
    while cur + 8 <= end {
        let size32 = u32_be(b, cur) as usize;
        let kind = [b[cur + 4], b[cur + 5], b[cur + 6], b[cur + 7]];
        let (size, hdr) = if size32 == 1 {
            if cur + 16 > end {
                break;
            }
            (u64_be(b, cur + 8) as usize, 16)
        } else if size32 == 0 {
            (end - cur, 8)
        } else {
            (size32, 8)
        };
        if size < hdr || cur + size > end {
            break;
        }
        out.push(Mp4Box {
            kind,
            start: cur,
            body: cur + hdr,
            end: cur + size,
        });
        cur += size;
    }
    out
}

fn parse_trak(
    b: &[u8],
    trak: &Mp4Box,
    patches: &mut Vec<(usize, Vec<u8>)>,
) -> Result<Option<(TrackEncInfo, Vec<(Vec<u8>, Vec<(usize, usize)>)>)>, String> {
    let children = read_boxes(b, trak.body, trak.end);
    let mut track_id = 0u32;
    if let Some(tkhd) = children.iter().find(|x| &x.kind == b"tkhd") {
        let ver = b[tkhd.body];
        let id_off = if ver == 1 { tkhd.body + 20 } else { tkhd.body + 12 };
        if id_off + 4 <= tkhd.end {
            track_id = u32_be(b, id_off);
        }
    }
    let Some(mdia) = children.iter().find(|x| &x.kind == b"mdia") else {
        return Ok(None);
    };
    let Some(minf) = read_boxes(b, mdia.body, mdia.end)
        .into_iter()
        .find(|x| &x.kind == b"minf")
    else {
        return Ok(None);
    };
    let Some(stbl) = read_boxes(b, minf.body, minf.end)
        .into_iter()
        .find(|x| &x.kind == b"stbl")
    else {
        return Ok(None);
    };
    let stbl_boxes = read_boxes(b, stbl.body, stbl.end);
    let Some(stsd) = stbl_boxes.iter().find(|x| &x.kind == b"stsd") else {
        return Ok(None);
    };
    if stsd.body + 8 > stsd.end {
        return Ok(None);
    }

    let mut iv_size: Option<usize> = None;
    for entry in read_boxes(b, stsd.body + 8, stsd.end) {
        if &entry.kind != b"encv" && &entry.kind != b"enca" {
            continue;
        }
        let header_skip = if &entry.kind == b"encv" { 78 } else { 28 };
        if entry.body + header_skip >= entry.end {
            continue;
        }
        for sub in read_boxes(b, entry.body + header_skip, entry.end) {
            if &sub.kind != b"sinf" {
                continue;
            }
            for sb in read_boxes(b, sub.body, sub.end) {
                if &sb.kind == b"frma" && sb.body + 4 <= sb.end {
                    patches.push((entry.start + 4, b[sb.body..sb.body + 4].to_vec()));
                } else if &sb.kind == b"schi" {
                    for sc in read_boxes(b, sb.body, sb.end) {
                        if &sc.kind == b"tenc" && sc.body + 8 <= sc.end {
                            iv_size = Some(b[sc.body + 7] as usize);
                        }
                    }
                }
            }
            patches.push((sub.start + 4, b"free".to_vec()));
        }
    }
    let Some(iv_sz) = iv_size else {
        return Ok(None);
    };

    let mut jobs = Vec::new();
    if let Some(senc) = stbl_boxes.iter().find(|x| &x.kind == b"senc") {
        let sample_offsets = compute_stbl_sample_ranges(b, &stbl_boxes);
        jobs = parse_senc(b, senc, iv_sz, &sample_offsets)?;
        patches.push((senc.start + 4, b"free".to_vec()));
    }
    Ok(Some((
        TrackEncInfo {
            track_id,
            iv_size: iv_sz,
        },
        jobs,
    )))
}

fn compute_stbl_sample_ranges(b: &[u8], stbl_boxes: &[Mp4Box]) -> Vec<(usize, usize)> {
    // stsz: sample sizes
    let mut sizes = Vec::new();
    if let Some(stsz) = stbl_boxes.iter().find(|x| &x.kind == b"stsz") {
        if stsz.body + 12 <= stsz.end {
            let fixed = u32_be(b, stsz.body + 4) as usize;
            let count = u32_be(b, stsz.body + 8) as usize;
            if fixed > 0 {
                sizes.resize(count, fixed);
            } else {
                for i in 0..count {
                    let o = stsz.body + 12 + i * 4;
                    if o + 4 <= stsz.end {
                        sizes.push(u32_be(b, o) as usize);
                    }
                }
            }
        }
    }
    // stco / co64: chunk offsets
    let mut chunks = Vec::new();
    if let Some(stco) = stbl_boxes.iter().find(|x| &x.kind == b"stco") {
        if stco.body + 8 <= stco.end {
            let n = u32_be(b, stco.body + 4) as usize;
            for i in 0..n {
                let o = stco.body + 8 + i * 4;
                if o + 4 <= stco.end {
                    chunks.push(u32_be(b, o) as usize);
                }
            }
        }
    } else if let Some(co64) = stbl_boxes.iter().find(|x| &x.kind == b"co64") {
        if co64.body + 8 <= co64.end {
            let n = u32_be(b, co64.body + 4) as usize;
            for i in 0..n {
                let o = co64.body + 8 + i * 8;
                if o + 8 <= co64.end {
                    chunks.push(u64_be(b, o) as usize);
                }
            }
        }
    }
    // stsc: sample-to-chunk
    let mut stsc_entries = Vec::new();
    if let Some(stsc) = stbl_boxes.iter().find(|x| &x.kind == b"stsc") {
        if stsc.body + 8 <= stsc.end {
            let n = u32_be(b, stsc.body + 4) as usize;
            for i in 0..n {
                let o = stsc.body + 8 + i * 12;
                if o + 12 <= stsc.end {
                    stsc_entries.push((u32_be(b, o) as usize, u32_be(b, o + 4) as usize));
                }
            }
        }
    }
    let mut out = Vec::with_capacity(sizes.len());
    let mut sample_idx = 0usize;
    for (ci, &chunk_off) in chunks.iter().enumerate() {
        let chunk_num = ci + 1;
        let mut spc = 1usize;
        for &(first_chunk, samples_per_chunk) in &stsc_entries {
            if first_chunk <= chunk_num {
                spc = samples_per_chunk;
            } else {
                break;
            }
        }
        let mut cur = chunk_off;
        for _ in 0..spc {
            if sample_idx >= sizes.len() {
                break;
            }
            let sz = sizes[sample_idx];
            out.push((cur, sz));
            cur += sz;
            sample_idx += 1;
        }
    }
    out
}

fn parse_traf(
    b: &[u8],
    moof: &Mp4Box,
    traf: &Mp4Box,
    tracks: &std::collections::HashMap<u32, TrackEncInfo>,
    trex_default_size: &std::collections::HashMap<u32, u32>,
    patches: &mut Vec<(usize, Vec<u8>)>,
) -> Result<Vec<(Vec<u8>, Vec<(usize, usize)>)>, String> {
    let children = read_boxes(b, traf.body, traf.end);
    let Some(tfhd) = children.iter().find(|x| &x.kind == b"tfhd") else {
        return Ok(Vec::new());
    };
    if tfhd.body + 8 > tfhd.end {
        return Ok(Vec::new());
    }
    let flags = u32_be(b, tfhd.body) & 0x00ff_ffff;
    let track_id = u32_be(b, tfhd.body + 4);
    let Some(info) = tracks.get(&track_id) else {
        return Ok(Vec::new());
    };
    let mut cur = tfhd.body + 8;
    let mut base_offset = moof.start;
    if (flags & 0x01) != 0 && cur + 8 <= tfhd.end {
        base_offset = u64_be(b, cur) as usize;
        cur += 8;
    }
    if (flags & 0x02) != 0 {
        cur += 4;
    }
    if (flags & 0x08) != 0 {
        cur += 4;
    }
    let mut def_size = trex_default_size.get(&track_id).copied().unwrap_or(0) as usize;
    if (flags & 0x10) != 0 && cur + 4 <= tfhd.end {
        def_size = u32_be(b, cur) as usize;
    }

    let mut samples = Vec::new();
    for trun in children.iter().filter(|x| &x.kind == b"trun") {
        if trun.body + 8 > trun.end {
            continue;
        }
        let tflags = u32_be(b, trun.body) & 0x00ff_ffff;
        let count = u32_be(b, trun.body + 4) as usize;
        let mut p = trun.body + 8;
        let mut data_off = base_offset;
        if (tflags & 0x01) != 0 && p + 4 <= trun.end {
            let rel = u32_be(b, p) as i32 as isize;
            data_off = (base_offset as isize + rel) as usize;
            p += 4;
        }
        if (tflags & 0x04) != 0 {
            p += 4;
        }
        for _ in 0..count {
            if (tflags & 0x100) != 0 {
                p += 4;
            }
            let sz = if (tflags & 0x200) != 0 && p + 4 <= trun.end {
                let v = u32_be(b, p) as usize;
                p += 4;
                v
            } else {
                def_size
            };
            if (tflags & 0x400) != 0 {
                p += 4;
            }
            if (tflags & 0x800) != 0 {
                p += 4;
            }
            samples.push((data_off, sz));
            data_off += sz;
        }
    }
    let Some(senc) = children.iter().find(|x| &x.kind == b"senc") else {
        return Ok(Vec::new());
    };
    patches.push((senc.start + 4, b"free".to_vec()));
    parse_senc(b, senc, info.iv_size, &samples)
}

fn parse_senc(
    b: &[u8],
    senc: &Mp4Box,
    iv_size: usize,
    samples: &[(usize, usize)],
) -> Result<Vec<(Vec<u8>, Vec<(usize, usize)>)>, String> {
    if senc.body + 8 > senc.end {
        return Ok(Vec::new());
    }
    let flags = u32_be(b, senc.body) & 0x00ff_ffff;
    let count = u32_be(b, senc.body + 4) as usize;
    let use_subsamples = (flags & 0x02) != 0;
    let mut cur = senc.body + 8;
    let mut jobs = Vec::with_capacity(count);
    for i in 0..count {
        if cur + iv_size > senc.end {
            break;
        }
        let iv = b[cur..cur + iv_size].to_vec();
        cur += iv_size;
        let Some(&(sample_off, sample_len)) = samples.get(i) else {
            break;
        };
        if use_subsamples {
            if cur + 2 > senc.end {
                break;
            }
            let sub_count = u16_be(b, cur) as usize;
            cur += 2;
            let mut ranges = Vec::with_capacity(sub_count);
            let mut at = sample_off;
            for _ in 0..sub_count {
                if cur + 6 > senc.end {
                    break;
                }
                let clear = u16_be(b, cur) as usize;
                let enc = u32_be(b, cur + 2) as usize;
                cur += 6;
                at += clear;
                if enc > 0 {
                    ranges.push((at, enc));
                }
                at += enc;
            }
            jobs.push((iv, ranges));
        } else {
            jobs.push((iv, vec![(sample_off, sample_len)]));
        }
    }
    Ok(jobs)
}

#[cfg(test)]
mod tests {
    use super::*;
    use image::Rgba;

    #[test]
    fn test_descramble_stripes_outputs_valid_jpeg_from_rgba_png() {
        // Build a 16x40 RGBA PNG with distinct stripe colors, then descramble into JPEG.
        let mut src = RgbaImage::new(16, 40);
        for y in 0..40u32 {
            let v = (y * 6) as u8;
            for x in 0..16u32 {
                src.put_pixel(x, y, Rgba([v, 255 - v, 128, 255]));
            }
        }
        let mut png_bytes = Cursor::new(Vec::new());
        src.write_to(&mut png_bytes, ImageFormat::Png).unwrap();

        let out_jpeg = descramble_stripes(&png_bytes.into_inner(), 10)
            .expect("descramble_stripes must re-encode RGBA image to valid JPEG");
        assert!(out_jpeg.len() > 20);
        assert_eq!(&out_jpeg[0..2], &[0xFF, 0xD8], "output must start with JPEG SOI");
        let decoded = image::load_from_memory(&out_jpeg).expect("output JPEG must decode");
        assert_eq!(decoded.dimensions(), (16, 40));
    }
}
