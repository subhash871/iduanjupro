# WebDAV 配置三方合并

`sync.idjbackup` 里的配置（设置项、插件、订阅、采集站、TG 频道、TVBox 配置、书源等）在合并时，以「上次同步时的状态」作为基线做三方合并：

- 本机在两次同步之间改过的配置，不会被云端旧值覆盖；
- 只有云端变了的配置，照常拉下来；
- 在任一端删除的条目，不会再被同步回来。

观看进度、收藏、搜索历史、漫画、小说、音乐收藏和内容过滤原本就按时间戳合并，并有删除记录，不走这套规则。

三端（iOS、Android 含电视端、桌面）共用 `three-way-cases.json` 这份用例。

## 基线

- 每台设备在本地私有目录保存 `sync-base.json`，不上传。内容：
  - `version`；
  - `target`：服务器地址、远程目录和账号拼接而成，不含密码；
  - 基线文档：值替换成规范化 JSON 的 SHA-256；
  - 删除记录。
- 写入基线的时机：
  - 「双向同步」和「仅上传」：PUT 成功之后，以上传内容为准。
  - 「仅拉取」：恢复完成后，以云端内容为准。
- 视为没有基线：基线文件不存在、`target` 不一致或读取失败。
- 清除 WebDAV 配置时，删除基线文件。

## 文档模型

各端把归档里参与三方合并的部分抽取成统一结构：

```json
{
  "groups": { "<分组>": { "complete": true, "values": { "<键>": "<任意 JSON 值>" } } },
  "collections": { "<集合>": { "<条目 id>": { "<字段>": "<任意 JSON 值>" } } },
  "tombstones": { "<集合>": { "<条目 id>": 1800000000000 } }
}
```

- **分组**：一组标量设置。数组、对象整体当作一个值。
- **`complete`**：是否为完整快照，取决于云端那份数据。原生设置（Android `androidPrefsBase64`、iOS `defaultsPlistBase64`）导出的是全部键，为 `true`，这时云端缺少某个键代表它被删除了。`portable.homePrefs` 这类各端字段不全的分组为 `false`。
- **集合**：带 id 的条目，按字段比较。
- **删除记录**：写在归档的 `portable.configTombstones` 中，键为集合名。跨端集合名统一使用下表：

  | 集合 | 来源 | 条目 id |
  |---|---|---|
  | `cmsSites` | `portable.cmsSites` | `key` |
  | `pluginSubscriptions` | `portable.pluginSubscriptions` | `url` |
  | `pluginBundles` | `portable.pluginBundles` | `id` |
  | `tgChannels` | `portable.tgChannels` | `username` 转小写（与两端 `TGStore` 的频道 id 一致） |
  | `homeFolders` | `portable.homePrefs.homeFolders` | `id` |
  | `tvboxRepos` / `tvboxDepots` | `tvboxFiles/tvbox_store_v2.json` | `id` |
  | `legadoSources` | `legadoSourcesBase64` | `bookSourceUrl`，缺失时用 `sourceUrl` |

  只在单端出现的集合，名字加平台前缀，例如 `android:idj/stv.tg.rules`。

## 规则

`same(x, y)` 比较规范化 JSON：对象键排序、不含空白。`⊥` 表示不存在。

**标量**：对每个分组的每个键，记本机、基线、云端的值为 `l`、`b`、`r`：

| 条件 | 结果 |
|---|---|
| 没有基线 | `r ≠ ⊥` 取 `r`，否则取 `l` |
| `!same(l, b)` | 取 `l`（本机改过；`l = ⊥` 表示本机删除） |
| `r ≠ ⊥` | 取 `r` |
| 云端该分组存在且 `complete` | `⊥`（云端删除） |
| 其他 | 取 `l` |

**条目**：对每个集合的每个 id，云端删除记录记为 `T`：

| 基线 | 本机 / 云端 | 结果 |
|---|---|---|
| 没有基线 | `r ≠ ⊥` | 取 `r` |
| 没有基线 | `r = ⊥` 且有 `T` | 删除 |
| 没有基线 | `r = ⊥` 且没有 `T` | 取 `l` |
| `b = ⊥` | `l = ⊥` | 取 `r` |
| `b = ⊥` | `r = ⊥` | 取 `l` |
| `b = ⊥` | 都有 | 按字段合并（基线字段全为 `⊥`） |
| `b ≠ ⊥` | `l = ⊥` | 删除，新增删除记录，时间为 `nowMs` |
| `b ≠ ⊥` | `r = ⊥` 且有 `T` | 本机条目与基线相同则删除，否则保留 `l` |
| `b ≠ ⊥` | `r = ⊥` 且没有 `T` | 取 `l`（云端缺少条目不算删除） |
| `b ≠ ⊥` | 都有 | 按字段合并 |

**按字段合并**：对每个字段，`!same(lf, bf)` 时取 `lf`（`⊥` 表示删去该字段）；否则 `rf ≠ ⊥` 时取 `rf`；否则取 `lf`。

**删除记录**：
1. 合并基线、云端和本次新增的删除记录，同一条取较新的时间。
2. 去掉合并结果里仍存在的条目。
3. 清掉早于 `nowMs - tombstoneTtlMs` 的记录。
4. 每个集合只保留最新的 `tombstoneLimit` 条。

**输出**：省略空分组、空集合和空的删除记录集合。

## 同步流程

```text
syncNow:
  GET 云端，记下强 ETag
  云端没有文件 → 上传本机（带 If-None-Match: *），写基线，结束
  L = 本机导出（恢复前）；B = 基线；R = 云端
  M = merge(L, B, R, now)
  把 M 写回 R 得到 R'；删除本机存在但 M 里没有的条目和键
  restore(R')；同一份配置若同时出现在原生段和 portable 段，只认一个权威来源
  导出并上传（带 If-Match），412 时整轮重来，最多 3 次
  写基线

pushOnly: M = merge(L, B, L, now)，用于生成本机删除对应的删除记录，然后上传 M
pullOnly: 保持原有的「云端优先」恢复，恢复后以 R 写基线
```

只写入设备本地的键（设备 ID、播放内核、引导页状态、下载列表、更新检查时间等）不导出，也不导入。

## 导出约定

- `complete=false` 分组里的字段为空时，导出空值（`[]` 或 `{}`），不要省略。否则「恢复默认排序」「清空隐藏」这类操作传不出去。适用于 `homeOrder`、`homeHidden`、`homeAliases`、`pinnedSearchSources`。导入时空值按直接赋值处理。
- `portable.adultUnlocked` 导出持久化的成人内容开关：Android 为 `gate.adult`，iOS 为 `stv.sources.huangguo`，桌面为 `show_adult`。不导出会话级的解锁状态，否则开关会在设备之间来回跳。导入时 `true` 和 `false` 都直接赋值。
