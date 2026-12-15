# 番茄小说 Web 接口签名研究（a_bogus / msToken）

调查时间：2026-12-01 · 结论以实测为准，未做任何绕过站点登录/付费的行为。

## 1. 结论先说

搜索接口 `/api/author/search/search_book/v1` 的"签名"**不是请求头**，而是两个 **query 参数**：

```
?filter=127,127,127,127&page_count=10&page_index=0&query_type=0&query_word=剑来
 &msToken=<132 字符>&a_bogus=<48 字符>
```

两个参数都由字节的 `bdms` / `secsdk` 运行时在**页面 JS 里现算**，不是固定值。

## 2. 实测证据（Chrome CDP 抓包）

真实浏览器发出的请求（已脱敏）：

```
GET /api/author/search/search_book/v1?...&query_word=剑来
    &msToken=46eAaMwt-rXUdsKXgNhNQZKq6vD26GDx…（132）
    &a_bogus=E7-DvO2YMsm17f3Mohkw9eGm-AL0YW5LgZEzCOZSy0LQ（48）
```

最小必要组合（同一 URL 逐项删减，用浏览器完整头回放）：

| 组合 | 结果 |
| :--- | :--- |
| 完整（msToken + a_bogus） | 200，**11951 字节**，正常 JSON |
| 去掉 `a_bogus` | 200，**0 字节** |
| 去掉 `msToken` | 200，**0 字节** |
| 去掉全部 Cookie | 200，**11949 字节**（Cookie 非必需） |
| 去掉 `sec-ch-ua*` | 200，**11951 字节**（非必需） |
| 去掉 `Referer` | 200，**11951 字节**（非必需） |

结论：服务端只卡 `a_bogus` + `msToken`；请求头不是门槛。

## 3. `a_bogus` 从哪来

- 页面运行时加载 `https://lf-headquarters-speed.yhgfb-cn-static.com/obj/rc-client-security/web/stable/1.0.0.38/bdms.js`
  （238 KB，UMD，导出 `self.bdms`），配合 `secsdk`（runtime-v1.0.0 / runtime-stable / config_127 / project_127 / strategy_127）。
- 页面上下文中可见 `window.secsdk`、`window.useWebSecsdkApi`；`bdms` 初始化参数里 `aid=2503, pageId=24117`。
- `window.byted_acrawler`（抖音 webmssdk 的签名出口）在番茄页面**不存在**，所以不能直接套抖音的公开算法。

### 已验证不通的捷径

用公开的抖音 `a_bogus` 纯 JS 实现（`NearHuiwen/TiktokDouyinCrawler/utils/a_bogus.js`）对同一 query 现算，
得到 **172 字符** 签名，服务端返回 **200 / 0 字节**；浏览器生成的是 **48 字符**。算法族不同，直接套用无效。

## 4. `msToken` 从哪来

- 浏览器侧由 `mssdk` 生成（localStorage / 请求参数），长度 132。
- 公开方案向 `https://mssdk.bytedance.com/web/r/token?ms_appid=<aid>` POST 设备指纹（`strData`）换 `msToken`；
  实测用空 `strData` 返回 `{"resultCode":-7}`，说明需要一份**可用的设备指纹**，不是随便填。

## 4.1 进一步结论（本轮新增）

- 签名调用链在浏览器里是：`muye.js` 请求 → `secsdk-lastest.umd.js` 的 XHR 钩子 → `runtime-v1.0.0.js` eval 的策略脚本 → 注入 `a_bogus`。
  用 `Page.addScriptToEvaluateOnNewDocument` 挂钩 `window.eval`，只捕到一个 46 KB 的策略脚本（不含 `a_bogus`）；真正的签名器是**另一段动态加载的脚本**。
- 抓到的 `a_bogus` 是 **44 字符 URL-safe base64 → 33 字节**：
  ```
  E7-DvO2YMsm17f3Mohkw9eGm-AL0YW5LgZEzCOZSy0LQ
  -> 13bf83bced9832c9b5edfdcca21930f5e1a6f802f4616e4b81913308e652cb42d0
  ```
  两个不同请求的 33 字节里约 2/3 位置完全相同，说明是「固定头 + 少量变量（时间/query 摘要/随机）」的加密块，不是 172 字符那套抖音 a_bogus。
- 因此**纯 JS 复现的最小前提**是先拿到这段加密函数与密钥（在动态签名器里），这一步尚未完成——`Debugger.getScriptSource` 取脚本体被 GC 拒绝（No script for id），`Network.getResponseBody` 也没抓到该脚本。

## 4.2 a_bogus 与 query 绑定（重放实验）

用一次真实请求抓到的 `a_bogus`，换关键词重放：

| 请求 | 结果 |
| :--- | :--- |
| 原 query（剑来）+ 原 a_bogus | 200，**11079 字节** |
| 换 query（雪中悍刀行）+ 原 a_bogus | 200，**0 字节** |
| 原 query、去掉 a_bogus | 200，**0 字节** |

结论：`a_bogus` **按 query 现算且与 query 绑定**，无法缓存复用；必须真算。

## 4.3 签名器定位进展

- 签名发生在 `secsdk` 的 XHR 钩子里（调用栈：`sdk-glue.js` → `secsdk-lastest.umd.js` → `runtime-v1.0.0.js` eval 的策略脚本）。
- 用 `Fetch.enable(resourceType=Script)` 拦截全部脚本体：**没有任何脚本体含 `a_bogus` / `bogus` / `msToken` 字面量**（说明参数名由运行时拼接，或算法在 `bdms.js` 的混淆字符串里）。
- `bdms.js`（238 KB）用 obfuscator.io 风格混淆（内置 `abcdefghijklmnopqrstuvwxyz…` 字符串解码器），只导出 `init`；`useWebSecsdkApi(i)` 的 0–800 号模块里没有暴露 sign/token。
- 在 jsdom 里加载 `secsdk-lastest + bdms + sdk-glue` 并 `bdms.init({aid:2503,pageId:24117})`：不报错，但 XHR 不会被改写（说明签名器还依赖 `runtime` 拉取的策略脚本，未在本地复现）。

下一步唯一有效入口：**对 `bdms.js` 做反混淆**（obfuscator.io：字符串数组 + 解码器 + 控制流平坦化），用 `webcrack`/`deobfuscator` 还原后定位加密函数与密钥；或继续在浏览器里拦 `runtime` 动态拉取的签名字节码。

## 4.4 最终落地方案：改走 App 读接口（openfanqie 开源协议）

Web 接口的 `a_bogus` 是 JSVMP 现算（见上），继续硬拆收益比太低。**开源项目 `openfanqie`（npm，MIT）已经把 App 端协议完整实现**：
匿名设备注册 + `x-gorgon/x-argus/x-helios/x-medusa` 签名 + `/reading/bookapi/search/tab/v` 搜索，纯 JS、零第三方依赖。

本轮把它裁成插件内置模块（esbuild 打包 + Buffer/URLSearchParams/AbortController/setTimeout/crypto 垫片），通过宿主 `host.http` 发请求。

### 实测（真实 Rust 宿主，非 Node 打桩）

```
POST https://log5-applog-lq.fqnovel.com/service/2/device_register/ -> 200
GET  https://api5-normal-sinfonlinea.fqnovel.com/reading/bookapi/search/tab/v -> 200
search("剑来")   -> 12 本
detail(首本)      -> 正常（书名/作者/封面）
chapters          -> 2336 章
第二次搜索        -> 复用已注册设备（不再 device_register）
```

### 插件改动

| 项 | 变化 |
| :--- | :--- |
| `permissions.http` | 增加 `api5-normal-sinfonlinea.fqnovel.com`、`log5-applog-lq.fqnovel.com` |
| `permissions.storage` | `true`（保存匿名设备档案，避免每次搜索重新注册） |
| `search` | 优先走 App 读接口；失败回落书城/榜单扫描 |
| 体积 | 插件 407 KB（内置协议模块） |

`a_bogus` 那套 Web 签名**不再需要**，插件里没有它的代码。

## 5. 直接逆向（不用 WebView）要做什么

1. 拉取与站点灰度一致的 `bdms.js`（版本以 `strategy_127` / `runtime-stable` 为准），定位 `a_bogus` 生成入口；
2. 补环境：`window/navigator/document.screen/performance` 等被读取的字段，凑齐 bdms 的环境数组；
3. 用 Node（jsdom 或纯 stub）跑通后，与浏览器抓到的 48 字符 a_bogus **逐字节比对**（同 query、同 UA、同时刻窗口）；
4. 把跑通的代码裁剪成插件内纯 JS（无 eval、无 DOM），随插件打包；
5. `msToken` 用同一运行时生成，或实现 `mssdk` 的 `strData` 组装；
6. 站点换 bdms 版本即需重新对齐（维护成本始终存在）。

工作量评估：**1–3 个专注工作日**（不含站点改版后的维护），产物是插件内一个 `signer.js`（约 100–300 KB）+ msToken 生成。

## 6. 现状（插件里已实现的部分）

| 能力 | 状态 |
| :--- | :--- |
| 首页 / 榜单 / 详情 / 目录 / 正文 | ✅ 走 SSR 页面，不经过 `/api` 签名 |
| 正文混淆（私用区码位 + 康熙部首） | ✅ 插件内解码表（`tools/fanqie_font_map.py` 可重建） |
| 搜索 | ✅ 优先走 App 读接口（openfanqie 匿名注册 + 签名）；失败时回退到书城/榜单 SSR 扫描 |
