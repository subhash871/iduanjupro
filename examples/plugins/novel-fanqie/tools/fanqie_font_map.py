#!/usr/bin/env python3
"""重建番茄小说插件的混淆解码表。

原理：页面加载的 `awesome-font/c/<hash>.otf` 是 Adobe SourceHanSansSC-Normal 的子集，
子集保留了原字体的字形轮廓。把每个私用区码位的轮廓与参考字体的汉字轮廓做精确哈希匹配，
就得到「码位 → 真字」；部首字形同样方式得到「部首 → 汉字」。

依赖：pip install fonttools

用法：
  python3 fanqie_font_map.py --font-url https://…/dc027189e0ba4cd.otf \
      --reference SourceHanSansSC-Normal.otf --out /tmp/fanqie-tables.js
"""

import argparse
import hashlib
import json
import unicodedata
import urllib.request

from fontTools.pens.recordingPen import RecordingPen
from fontTools.ttLib import TTFont


def outline_hash(glyph_set, name):
    pen = RecordingPen()
    try:
        glyph_set[name].draw(pen)
    except Exception:
        return None
    return hashlib.sha1(repr(pen.value).encode()).hexdigest()


def download(url, path):
    req = urllib.request.Request(url, headers={"User-Agent": "Mozilla/5.0"})
    with urllib.request.urlopen(req, timeout=60) as r, open(path, "wb") as f:
        f.write(r.read())


def build_tables(subset_path, reference_path):
    sub = TTFont(subset_path)
    sgs = sub.getGlyphSet()
    ref = TTFont(reference_path)
    rgs = ref.getGlyphSet()
    rcmap = ref.getBestCmap()

    ref_hash = {}
    for cp, name in rcmap.items():
        if not (
            0x4E00 <= cp <= 0x9FFF
            or 0x3400 <= cp <= 0x4DBF
            or 0x30 <= cp <= 0x39
            or 0x41 <= cp <= 0x5A
            or 0x61 <= cp <= 0x7A
        ):
            continue
        h = outline_hash(rgs, name)
        if h:
            ref_hash.setdefault(h, chr(cp))

    pua = {}
    for cp, name in sub.getBestCmap().items():
        if not (0xE000 <= cp <= 0xF8FF):
            continue
        ch = ref_hash.get(outline_hash(sgs, name))
        if ch:
            pua[cp] = ch

    # 部首 → 汉字（子集里若包含部首字符，用同一套轮廓匹配）
    radical = {}
    for cp in list(range(0x2E80, 0x2EF4)) + list(range(0x2F00, 0x2FE0)):
        name = rcmap.get(cp)
        if not name:
            continue
        ch = ref_hash.get(outline_hash(rgs, name))
        if ch:
            radical[chr(cp)] = ch

    def fold(ch):
        for _ in range(3):
            if ch in radical:
                ch = radical[ch]
                continue
            cp = ord(ch)
            if 0x2F00 <= cp <= 0x2FDF or 0xF900 <= cp <= 0xFAFF:
                n = unicodedata.normalize("NFKC", ch)
                if n != ch and len(n) == 1:
                    ch = n
                    continue
            break
        return ch

    pua = {cp: fold(ch) for cp, ch in pua.items()}
    return pua, radical


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--font-url", required=True)
    ap.add_argument("--reference", required=True, help="SourceHanSansSC-Normal.otf")
    ap.add_argument("--out", default="fanqie-tables.js")
    args = ap.parse_args()

    download(args.font_url, "/tmp/fanqie-subset.otf")
    pua, radical = build_tables("/tmp/fanqie-subset.otf", args.reference)
    pua_js = "{" + ",".join(
        "0x%X:%s" % (cp, json.dumps(ch, ensure_ascii=False)) for cp, ch in sorted(pua.items())
    ) + "}"
    rad_js = "{" + ",".join(
        "%s:%s" % (json.dumps(k, ensure_ascii=False), json.dumps(v, ensure_ascii=False))
        for k, v in sorted(radical.items())
    ) + "}"
    with open(args.out, "w", encoding="utf-8") as f:
        f.write("const PUA=%s;\nconst RADICAL=%s;\n" % (pua_js, rad_js))
    print("PUA", len(pua), "RADICAL", len(radical), "->", args.out)


if __name__ == "__main__":
    main()
