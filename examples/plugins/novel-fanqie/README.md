# 番茄小说 · idj1 小说插件（参考实现）

`id = com.iduanju.novel.fanqie` · `type = "novel"` · 只读、不登录、不调用任何写接口。

## 它做什么

| 导出 | 数据来源 |
| :--- | :--- |
| `home` / `category` | 首页与 `/rank` 的 SSR 状态（`window.__INITIAL_STATE__`）：主编推荐 / 本周强推 / 男生 / 女生 / 最近更新 / 热榜 |
| `detail` | `/page/<bookId>` 的 SSR `page` 节点（书名、作者、简介、封面、字数、状态、分类） |
| `chapters` | `/api/reader/directory/detail?bookId=`（章节标题是明文） |
| `content` | `/reader/<itemId>` 的 SSR `reader.chapterData.content` |
| `search` | **走 App 读接口**（内置 openfanqie 协议模块：匿名设备注册 + `x-gorgon/x-argus/x-helios/x-medusa` 签名 + `/reading/bookapi/search/tab/v`），失败时回退到书城/榜单扫描 |
| `suggestions` | 书城榜单标题前缀匹配 |

## 正文为什么能读

番茄给正文混入两类字符，肉眼正常、复制出来是乱码：

1. **私用区 U+E000–U+F8FF**：页面加载一个字体子集（`awesome-font/c/<hash>.otf`），把真字画在这些码位上；
2. **康熙部首 / CJK 部首补充**：`⼀ ⾝ ⻔` 这类字形相同但码位不同的字符。

插件内置了「码位 → 汉字」「部首 → 汉字」两张表，正文与书名都能还原。
两张表由 `tools/fanqie_font_map.py` 生成：下载页面声明的字体子集，与 Adobe **SourceHanSansSC-Normal 2.002** 的字形轮廓做精确匹配（子集字体保留了原字体轮廓）。

## 字体版本变了怎么办

页面里的 `awesome-font/c/<hash>.otf` 会随站点发版变化。插件顶部的 `FONT_VERSION` 记录了当前表对应的 hash；变了以后：

```bash
python3 examples/plugins/novel-fanqie/tools/fanqie_font_map.py \
  --font-url https://lf3-awef.bytetos.com/obj/awesome-font/c/<NEW_HASH>.otf \
  --reference /path/to/SourceHanSansSC-Normal.otf \
  --out /tmp/fanqie-tables.js
```

把输出的 `const PUA=… / const RADICAL=…` 两行替换进 `main.js`（`// —— 混淆解码表 ——` 段），再把 `FONT_VERSION` 改成新 hash，重新打包即可。

## 打包与安装

```bash
python3 scripts/pack-plugins.py                 # 生成 local-plugins/fanqie.idjplugin
```

App 内：我的 → 插件 → 添加 → 文件（PC 直接拖进窗口）。

## 边界

- 仅使用公开只读网页与匿名只读搜索接口，不登录、不写评论、不做任何付费章节绕过；登录墙/下架章节会返回 `E_NOT_FOUND`。
- 搜索优先走内置 App 读接口（匿名设备注册持久化在 `host.storage`），失败时自动回退到书城/榜单 SSR 书目扫描。
- 目录接口可能对部分书返回空（需登录），插件会明确报错而不是给空目录。
