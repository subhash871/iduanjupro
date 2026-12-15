# 探花视频 · idj1 插件（会员拦截页 → CDN 直连）

`id = com.iduanju.video.thdh` · `type = "video"` · `adult = true` · `v1.0.1`

## 它解决的场景

站点的 `/index.php/vod/play/...` 被替换成「您没有权限访问」的拦截页，但视频文件本身放在公开 CDN 上：

```text
详情页主贴封面:  https://<cdn>/<yyyyMMdd>/<hash>/1.jpg
同目录播放列表:  https://<cdn>/<yyyyMMdd>/<hash>/index.m3u8
```

插件不解锁会员、不登录、不伪造会话，只做三件事：

1. `home()` / `category()` / `search()` / `detail()` 将主贴与卡片封面规范化到 `permissions.media` 已声明的干净 CDN 域名（同时挽救已 TLS 失效的 `img1.askcdn1.com` 封面）；
2. `play()` 优先探测无片头广告、标准 HTTPS:443 的一线镜像 CDN（避开带 18s 片头广告和 `:65` 分片端口的二线代理节点），解析主 m3u8 的 `RESOLUTION` / `BANDWIDTH` 并验证子列表真实可拉取；
3. 输出带清晰画质名（如 `720P · 线路1` ~ `线路4`）的实测可播流列表，不再回退显示域名或塞入 404 假路径。

主封面只在 `.module-info-poster` 容器里取，绝不回退到相关推荐帖的封面——否则会播成另一部片。

## v1.0.1 变更

- 在 `manifest.json` 的 `permissions.http` 与 `permissions.media` 中补齐站点全部有效 CDN 域名，修复 iOS / Android 封面因域名未授权而全部空白的问题。
- 将失效域名（`img1.askcdn1.com`）与未知轮换域名的 `/<yyyyMMdd>/<hash>/...` 封面自动映射到一线干净 CDN 镜像。
- `play()` 探测 `index.m3u8` 与子播放列表，按真实分辨率设置 `name`（如 `720P · 线路1`），移除 `1000kb/hls/index.m3u8`、`hls/index.m3u8` 等 404 盲猜路径及失效镜像主机。
