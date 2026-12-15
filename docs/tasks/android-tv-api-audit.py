#!/usr/bin/env python3
"""对照 Android 5.0 的 android.jar，列出 dex 中直接引用的、该平台上不存在的方法 / 字段 / 类。

用法: python3 docs/tasks/android-tv-api-audit.py <platforms/android-21/android.jar> <解压出的 classes*.dex 目录> <build-tools/*/dexdump>
只看 Landroid/* 的引用；j$/ 等脱糖库与 androidx 自带类不在范围内。
"""
import re
import subprocess
import sys
import zipfile
from collections import defaultdict

# java.lang.Object / java.lang.Enum 等基础方法：android.jar 里这些类也在，但保险起见视为存在
BASE_METHODS = {"toString", "hashCode", "equals", "getClass", "wait", "notify", "notifyAll", "finalize", "clone"}


def parse_class(data):
    """解析 class 文件，返回 (类名, 父类名, 接口列表, {方法描述符}, {字段描述符})。"""
    pos = 8
    cp_count = int.from_bytes(data[pos:pos + 2], "big")
    pos += 2
    cp = [None] * cp_count
    i = 1
    while i < cp_count:
        tag = data[pos]
        pos += 1
        if tag == 1:
            ln = int.from_bytes(data[pos:pos + 2], "big")
            cp[i] = ("utf8", data[pos + 2:pos + 2 + ln].decode("utf-8", "replace"))
            pos += 2 + ln
        elif tag in (3, 4):
            cp[i] = ("num", None)
            pos += 4
        elif tag in (5, 6):
            cp[i] = ("num", None)
            pos += 8
            i += 1
        elif tag in (7, 8, 16, 19, 20):
            cp[i] = ("ref", int.from_bytes(data[pos:pos + 2], "big"))
            pos += 2
        elif tag in (9, 10, 11, 12, 17, 18):
            cp[i] = ("member", int.from_bytes(data[pos:pos + 2], "big"), int.from_bytes(data[pos + 2:pos + 4], "big"))
            pos += 4
        elif tag == 15:
            cp[i] = ("mh", None)
            pos += 3
        else:
            raise ValueError("unknown cp tag %d" % tag)
        i += 1

    def utf8(idx):
        return cp[idx][1]

    access = int.from_bytes(data[pos:pos + 2], "big")
    pos += 2
    this_class = utf8(cp[int.from_bytes(data[pos:pos + 2], "big")][1])
    pos += 2
    super_idx = int.from_bytes(data[pos:pos + 2], "big")
    super_class = utf8(cp[super_idx][1]) if super_idx else None
    pos += 2
    if_count = int.from_bytes(data[pos:pos + 2], "big")
    pos += 2
    interfaces = [utf8(cp[int.from_bytes(data[pos + 2 * k:pos + 2 * k + 2], "big")][1]) for k in range(if_count)]
    pos += 2 * if_count
    members = []
    for _ in range(2):  # fields then methods
        count = int.from_bytes(data[pos:pos + 2], "big")
        pos += 2
        bucket = set()
        for _ in range(count):
            pos += 2  # access
            name = utf8(int.from_bytes(data[pos:pos + 2], "big"))
            pos += 2
            desc = utf8(int.from_bytes(data[pos:pos + 2], "big"))
            pos += 2
            attr_count = int.from_bytes(data[pos:pos + 2], "big")
            pos += 2
            for _ in range(attr_count):
                pos += 2  # attr name
                ln = int.from_bytes(data[pos:pos + 4], "big")
                pos += 4 + ln
            bucket.add(name + desc)
        members.append(bucket)
    return this_class, super_class, interfaces, members[1], members[0]


def load_platform(jar_path):
    classes = {}
    with zipfile.ZipFile(jar_path) as zf:
        for info in zf.infolist():
            if not info.filename.endswith(".class") or info.filename.startswith("META-INF"):
                continue
            name, super_class, interfaces, methods, fields = parse_class(zf.read(info))
            classes[name] = (super_class, interfaces, methods, fields)
    return classes


def has_member(classes, cls, member, kind):
    """沿父类 / 接口链查找成员；kind 0 方法 1 字段。"""
    seen = set()
    stack = [cls]
    while stack:
        cur = stack.pop()
        if cur in seen or cur not in classes:
            continue
        seen.add(cur)
        super_class, interfaces, methods, fields = classes[cur]
        bucket = methods if kind == 0 else fields
        if member in bucket:
            return True
        if kind == 0 and member.split("(")[0] in BASE_METHODS:
            return True
        if super_class:
            stack.append(super_class)
        stack.extend(interfaces)
    return False


def dex_refs(dex_dir, dexdump, owner_prefix="Lapp/iduanju/"):
    """只统计 owner_prefix 开头的类里的指令（即我们自己的代码），androidx 等库内部的版本判断不在范围内。"""
    methods, fields, types = defaultdict(set), defaultdict(set), defaultdict(set)
    import glob
    for dex in sorted(glob.glob(dex_dir + "/classes*.dex")):
        out = subprocess.run([dexdump, "-d", dex], capture_output=True, text=True, errors="replace").stdout
        current = ""
        for line in out.splitlines():
            m = re.search(r"Class descriptor\s*:\s*'([^']+)'", line)
            if m:
                current = m.group(1)
                continue
            if not current.startswith(owner_prefix):
                continue
            m = re.search(r"invoke-\w+ \{[^}]*\}, (Landroid/[^;]+;)\.([\w$<>]+):(\(.*)$", line)
            if m:
                methods[(m.group(1), m.group(2) + m.group(3).split(" ")[0])].add(current)
                continue
            m = re.search(r"\b[sgip](?:get|put)\w* v\d+(?:, v\d+)?, (Landroid/[^;]+;)\.([\w$]+):(\S+)", line)
            if m:
                fields[(m.group(1), m.group(2) + m.group(3))].add(current)
                continue
            m = re.search(r"\b(?:new-instance|check-cast|instance-of|const-class) v\d+, (Landroid/[^;]+;)", line)
            if m:
                types[m.group(1)].add(current)
    return methods, fields, types


def main():
    jar, dex_dir = sys.argv[1], sys.argv[2]
    dexdump = sys.argv[3] if len(sys.argv) > 3 else "dexdump"
    classes = load_platform(jar)
    print("platform classes:", len(classes))
    methods, fields, types = dex_refs(dex_dir, dexdump)
    missing_methods = sorted(k for k in methods if k[0][1:-1] in classes and not has_member(classes, k[0][1:-1], k[1], 0))
    missing_fields = sorted(k for k in fields if k[0][1:-1] in classes and not has_member(classes, k[0][1:-1], k[1], 1))
    missing_classes = sorted(k for k in list(methods) + list(fields) if k[0][1:-1] not in classes)
    missing_types = sorted(t for t in types if t[1:-1] not in classes)
    print("\n== 方法目标类不存在 ==")
    for k in missing_classes:
        print("  ", k[0], k[1][:90], " <-", ", ".join(sorted(c[1:-1].split("/")[-1] for c in methods[k] | fields[k])))
    print("\n== 类型不存在（new-instance / check-cast）==")
    for t in missing_types:
        print("  ", t, " <-", ", ".join(sorted(c[1:-1].split("/")[-1] for c in types[t])))
    print("\n== 方法不存在（目标类存在）==")
    for k in missing_methods:
        print("  ", k[0], k[1], " <-", ", ".join(sorted(c[1:-1].split("/")[-1] for c in methods[k])))
    print("\n== 字段不存在 ==")
    for k in missing_fields:
        print("  ", k[0], k[1], " <-", ", ".join(sorted(c[1:-1].split("/")[-1] for c in fields[k])))


if __name__ == "__main__":
    main()
