# WebDAV 同步 v2：分片与内容寻址增量传输

本规格只替换 `sync.idjbackup` 的 WebDAV 传输与封装层。归档字段、恢复逻辑和 `README.md` 的三方合并规则保持不变。手动导出 / 导入的 `.idjbackup` 仍使用 v1。

## 路径与兼容

相对用户配置的 WebDAV 远程目录：

```text
sync.idjbackup                  # v1，只读兼容；v2 同步绝不修改或删除
sync2/manifest.json             # 当前 manifest，最后提交
sync2/manifest.previous.json    # 前一代 manifest
sync2/blobs/<sha256>            # raw-deflate 压缩后的段内容
```

读取先请求 `sync2/manifest.json`：404 时回退读取 v1；存在但损坏、版本未知或段校验失败时直接报错，禁止回退到可能过期的 v1。v1 读取成功后，本轮合并结果写到 `sync2/`，原文件不动，因此旧端仍可继续使用 v1。

manifest 是不压缩的 UTF-8 JSON：

```json
{
  "version": 2,
  "segments": {
    "prefs": { "sha256": "64 位小写十六进制", "bytes": 123 },
    "portable": { "sha256": "64 位小写十六进制", "bytes": 456 },
    "plugins": { "sha256": "64 位小写十六进制", "bytes": 789 },
    "tvbox": { "sha256": "64 位小写十六进制", "bytes": 101 },
    "novels": { "sha256": "64 位小写十六进制", "bytes": 112 },
    "legado": { "sha256": "64 位小写十六进制", "bytes": 131 }
  }
}
```

六个段必须全部出现，禁止额外段名。`sha256` 是**未压缩段原始字节**的 SHA-256，`bytes` 是未压缩字节数。blob 内容是 raw deflate（RFC 1951），不带 `IDJB` 头、zlib 包装或 base64。下载并解压后必须同时校验长度和哈希；缓存命中也执行同样校验。

## 段映射

| 段 | 未压缩原始字节 | 还原到 v1 归档字段 |
| --- | --- | --- |
| `prefs` | 规范化 JSON 对象 | 根对象中除另外五段以外的字段，包括 `magic`、`version`、`createdAt`、`appVersion`、`androidPrefsBase64`、`defaultsPlistBase64`、`pluginsIndexBase64` |
| `portable` | 规范化 JSON 值；不存在时为 `null` | `portable` |
| `plugins` | 下述二进制文件集 | 展平路径 `<插件目录>/<文件名>` 重建两层 `pluginFiles` 对象；目录与文件名各自不得再含 `/` |
| `tvbox` | 下述二进制文件集 | `tvboxFiles` |
| `novels` | 下述二进制文件集 | `novelFiles` |
| `legado` | 书源 JSON 原始字节；空字节表示字段不存在 | `legadoSourcesBase64` |

JSON 小字段保持 JSON，不做 base64。只有还原归档供旧恢复层使用时，才在内存中把文件内容编码为各字段原有的 base64；网络与磁盘缓存不保存这种膨胀形式。

规范化 JSON：对象键按 UTF-8 升序递归排序，数组顺序不变，无多余空白；字符串使用标准 JSON 转义（`\b`、`\f`、`\n`、`\r`、`\t` 使用简写）；整数不保留 `.0`，`-0` 归为 `0`，其他有限数值采用可往返的最短十进制表示，非有限数值无效。各端可先用原生最短往返文本，但若它是科学计数法，最终必须展开为无指数形式（例如 `1e-7` 写成 `0.0000001`，`1e20` 写成 `100000000000000000000`），避免跨端来回改写段哈希。双向同步以远端归档为写回底稿时必须保留其 `createdAt` 与 `appVersion`，避免时间戳或平台版本字符串变化造成上传。语义相同的原生偏好与插件索引沿用远端编码，避免仅 plist / JSON 编码顺序变化重写 `prefs`。

### 文件集二进制格式

`plugins`、`tvbox`、`novels` 使用确定性二进制容器，不引入 zip/base64：

```text
"IDJS" + 0x02
u32 文件数
重复按路径 UTF-8 字节升序排列的文件项：
  u32 路径 UTF-8 字节数
  u64 文件内容字节数
  路径 UTF-8 字节
  文件原始字节
```

整数均为大端。路径必须是安全的相对路径：非空、以 `/` 分隔、不含 `\`、NUL、空段、`.` 或 `..`，不得以 `/` 开头。单段文件数最多 10000，单路径最多 1024 字节，段解压后最多 96 MiB；各端原有单文件和总大小限制继续生效。写入或读取遇到非法长度、重复路径、尾随字节时必须失败。

## 默认不同步大文件

- `tvbox` 段默认排除所有扩展名为 `.jar`（不区分大小写）的文件，包括 spider jar；只同步 TVBox 配置、仓库和其他状态文件。
- `novels` 段默认排除根路径 `novel-local.txt`；书架元数据、阅读进度及其他状态照常同步。
- 上述规则适用于 v2 导出。读取 v1 时仍按旧规则兼容恢复；v2 缺少这些文件时不得删除本机已有文件。

## 本地缓存

各端在应用私有缓存目录保存 `sync2/blobs/<sha256>`，内容是**未压缩段原始字节**，不上传该目录。写入必须原子化；读取时核对文件名哈希、内容哈希和 manifest 的 `bytes`。导出段后也写入缓存，供下一轮下载判断复用。损坏缓存按未命中处理并覆盖，不当作同步失败。

缓存剪枝不得删除当前本地导出、当前远端和前一代 manifest 引用的段；其余可在私有缓存容量压力下清理，不影响正确性。

## 读取与增量下载

1. GET 当前 manifest；若是 v2，再 GET 前一代 manifest（404 视为没有前代）。
2. 对当前 manifest 的每个段，先查本地哈希缓存；仅缓存未命中时 GET 对应 blob。
3. 六段全部校验成功后重建归档，再进入原有 `L / B / R` 三方合并与恢复流程。
4. 任一段失败都不得恢复半份归档。旧端或不支持某段的平台仍通过归档写回保留其他平台的原生数据。

## 写入与增量上传

1. 合并得到待上传归档，按上表生成六段并计算描述符。
2. 将待上传 manifest 与当前远端 manifest 的六段描述符逐一比较；只对哈希不同的段 PUT 新 blob。内容寻址 blob 重复写入无害，但哈希相同就不得 PUT。
3. **六段描述符全部相同则本次没有任何 PUT**：不上传 blob、previous 或当前 manifest。本地导出结果与基线一致时同样跳过 PUT；禁止用 `createdAt` 等易变元数据制造伪变化。
4. 有变化时先并行或串行上传缺失 blob，再把旧当前 manifest 写到 `manifest.previous.json`，最后用原当前 manifest 的强 ETag 通过 `If-Match` PUT 新 `manifest.json`；首次创建使用 `If-None-Match: *`。当前 manifest 是唯一提交点。
5. 412 时整轮重试，沿用既有最多 3 次规则；已上传的未引用 blob 不视为有效数据。仅拉取模式不执行任何 PUT。仅上传也必须先保留远端 `createdAt/appVersion` 与对端原生段；内容没有变化时同样零 PUT，不得以未传 carryover 的方式抹掉对端偏好、插件或小说状态。

## 两代保留与清理

保留「新当前 manifest + 它的 previous」共最近两代。设更新前当前为 `C`、更新前 previous 为 `P`、新当前为 `N`：成功提交 `N` 后保留 `N` 与 `C`，对 `P` 引用但 `N/C` 均不引用的 blob 发出 DELETE。`manifest.previous.json` 被覆盖为 `C`，不删除 v1 文件。

清理发生在新当前 manifest 提交成功之后；清理失败不得回滚已提交 manifest，应记录错误并由后续同步继续清理。若某次冲突留下从未进入 `P` 的孤儿 blob，允许延迟到具备目录列举能力时清理，不得误删仍被任一保留 manifest 引用的内容。

## 测试约定

三端共同读取 `sync-v2-cases.json`，至少覆盖：只上传变化段、只下载缓存缺失段、完全无变化跳过 PUT、v1 回退、两代 blob 回收及默认排除 jar / `novel-local.txt`。各端另测文件集与 JSON 往返、哈希/长度校验、缓存损坏降级和现有三方合并用例，确保传输替换不改变合并语义。
