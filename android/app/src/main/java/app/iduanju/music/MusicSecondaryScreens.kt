package app.iduanju.music

import android.annotation.SuppressLint
import android.graphics.BitmapFactory
import android.net.Uri
import android.os.Message
import android.util.Base64
import android.webkit.CookieManager
import android.webkit.WebChromeClient
import android.webkit.WebResourceRequest
import android.webkit.WebView
import android.webkit.WebViewClient
import androidx.compose.foundation.Image
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.aspectRatio
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.navigationBarsPadding
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.statusBarsPadding
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.itemsIndexed
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.contract.ActivityResultContracts
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.ArrowDownward
import androidx.compose.material.icons.filled.ArrowUpward
import androidx.compose.material.icons.filled.ChevronLeft
import androidx.compose.material.icons.filled.ChevronRight
import androidx.compose.material.icons.filled.Code
import androidx.compose.material.icons.filled.DeleteOutline
import androidx.compose.material.icons.filled.Person
import androidx.compose.material.icons.filled.PlayArrow
import androidx.compose.material.icons.filled.Refresh
import androidx.compose.material.icons.filled.Shuffle
import androidx.compose.material.icons.filled.Storage
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.OutlinedTextField
import androidx.compose.material3.Switch
import androidx.compose.material3.SwitchDefaults
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.DisposableEffect
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.setValue
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.foundation.verticalScroll
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.asImageBitmap
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.input.KeyboardType
import androidx.compose.ui.text.input.PasswordVisualTransformation
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.compose.ui.viewinterop.AndroidView
import androidx.compose.ui.window.Dialog
import androidx.compose.ui.window.DialogProperties
import app.iduanju.IdjApp
import app.iduanju.ui.LocalNavigate
import app.iduanju.ui.components.LocalLayoutMetrics
import coil.compose.AsyncImage
import kotlinx.coroutines.delay
import kotlinx.coroutines.isActive
import kotlinx.coroutines.launch

/** Navigation route builders for Music secondary pages. */
object MusicRoutes {
    fun artist(name: String, artistId: String?, sourceId: String, cover: String = ""): String =
        "music/artist?name=${Uri.encode(name)}&id=${Uri.encode(artistId.orEmpty())}&src=${Uri.encode(sourceId)}&cover=${Uri.encode(cover)}"

    fun album(name: String, albumId: String?, artist: String, artistId: String?, sourceId: String, cover: String = ""): String =
        "music/album?name=${Uri.encode(name)}&id=${Uri.encode(albumId.orEmpty())}&artist=${Uri.encode(artist)}&aid=${Uri.encode(artistId.orEmpty())}&src=${Uri.encode(sourceId)}&cover=${Uri.encode(cover)}"

    fun chart(chartId: String): String = "music/chart/${Uri.encode(chartId)}"
    fun playlist(playlistId: String): String = "music/playlist/${Uri.encode(playlistId)}"
}

// ── 1. Dedicated Music & Sources Settings Screen (Mounted in 我的 -> 音乐与音源设置) ─────────────────

@Composable
fun MusicSettingsScreen(onBack: () -> Unit) {
    val store = IdjApp.instance.musicStore
    val lxStore = IdjApp.instance.lxMusicStore
    val mfStore = IdjApp.instance.musicFreeStore
    val player = IdjApp.instance.musicPlayer
    val pluginsStore = IdjApp.instance.plugins
    val accounts = IdjApp.instance.pluginAccounts
    val go = LocalNavigate.current
    val metrics = LocalLayoutMetrics.current
    val scope = rememberCoroutineScope()

    var loginPluginId by remember { mutableStateOf<String?>(null) }
    var showAddNAS by remember { mutableStateOf(false) }
    var showImportLX by remember { mutableStateOf(false) }
    var showImportMF by remember { mutableStateOf(false) }
    var showEffects by remember { mutableStateOf(false) }
    var toast by remember { mutableStateOf<String?>(null) }

    val musicPlugins = pluginsStore.plugins.filter { it.type == "music" }

    fun notify(msg: String) {
        toast = msg
        scope.launch {
            delay(2200)
            if (toast == msg) toast = null
        }
    }

    val bottomPad = if (player.shouldShowGlobalMiniBar) 96.dp else 32.dp

    Box(Modifier.fillMaxSize().background(YMColors.base)) {
        Column(Modifier.fillMaxSize().statusBarsPadding()) {
            MusicSecondaryTopBar(title = "音乐与音源设置", onBack = onBack)
            LazyColumn(
                modifier = Modifier.fillMaxSize(),
                contentPadding = PaddingValues(start = metrics.pagePadding, end = metrics.pagePadding, top = 8.dp, bottom = bottomPad),
                verticalArrangement = Arrangement.spacedBy(14.dp),
            ) {
                item("intro") {
                    YMDashedCard(Modifier.fillMaxWidth()) {
                        Column(Modifier.padding(14.dp), verticalArrangement = Arrangement.spacedBy(4.dp)) {
                            Text("100% 单软件无服务端 · 纯净本机架构", fontSize = 15.sp, fontWeight = FontWeight.ExtraBold, color = YMColors.fg)
                            Text("App 保持纯净，不内置第三方在线音乐平台。支持通过外部音乐插件（.idjplugin）、MusicFree 插件（.js / 订阅）、洛雪自定义音源（.js）以及个人 NAS（Navidrome / Emby / 飞牛音乐）自由扩展，所有凭证与歌单仅保存于本机。", fontSize = 12.sp, color = YMColors.secondary, lineHeight = 17.sp)
                        }
                    }
                }

                // 1. Installed External Music Plugins & Universal Account Login
                item("login_hdr") {
                    Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.SpaceBetween, verticalAlignment = Alignment.CenterVertically) {
                        Column {
                            Text("外部音乐插件与账号", fontSize = 13.sp, fontWeight = FontWeight.Bold, color = YMColors.secondary)
                            Text("通过插件管理导入 .idjplugin 音乐源", fontSize = 11.sp, color = YMColors.tertiary)
                        }
                        Text("插件管理 ›", fontSize = 13.sp, fontWeight = FontWeight.Bold, color = YMColors.accent, modifier = Modifier.clickable { go("plugins") })
                    }
                }
                if (musicPlugins.isEmpty()) {
                    val hasLX = lxStore.sources.any { it.enabled }
                    item("music_plugins_empty") {
                        YMDashedCard(Modifier.fillMaxWidth().clickable { go("plugins") }) {
                            Row(Modifier.padding(14.dp), verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(12.dp)) {
                                Icon(Icons.Filled.Code, null, tint = YMColors.accent)
                                Column(Modifier.weight(1f)) {
                                    Text(if (hasLX) "还需安装音乐曲库插件" else "暂未安装音乐插件", fontSize = 14.sp, fontWeight = FontWeight.Bold, color = YMColors.fg)
                                    Text(
                                        if (hasLX) "洛雪 .js 仅解析音频直链；前往「插件管理」导入音乐目录插件（.idjplugin）即可开启搜歌、榜单并联动下方洛雪音源"
                                        else "前往「插件管理」导入外部 .idjplugin 音乐插件或添加订阅，支持搜歌、榜单、歌词与通用扫码登录",
                                        fontSize = 11.5.sp,
                                        color = YMColors.secondary,
                                        lineHeight = 16.sp,
                                    )
                                }
                                Icon(Icons.Filled.ChevronRight, null, tint = YMColors.tertiary)
                            }
                        }
                    }
                } else {
                    itemsIndexed(musicPlugins, key = { _, p -> "mplg-${p.id}" }) { _, rec ->
                        val prof = accounts.profiles[rec.id]
                        val manifest = pluginsStore.manifest(rec.id)
                        val allowsLogin = manifest?.login == true
                        val isSyncing = rec.id in accounts.syncing
                        YMDashedCard(Modifier.fillMaxWidth()) {
                            Column(Modifier.padding(14.dp), verticalArrangement = Arrangement.spacedBy(10.dp)) {
                                Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(12.dp)) {
                                    if (!prof?.avatarUrl.isNullOrBlank()) {
                                        YMCoverImage(prof!!.avatarUrl, Modifier.size(40.dp), isCircle = true)
                                    } else {
                                        Box(
                                            Modifier.size(40.dp).clip(CircleShape)
                                                .background(if (prof != null) YMColors.Lime.copy(alpha = 0.2f) else YMColors.fill),
                                            contentAlignment = Alignment.Center,
                                        ) {
                                            Icon(Icons.Filled.Person, null, tint = if (prof != null) YMColors.accent else YMColors.secondary, modifier = Modifier.size(20.dp))
                                        }
                                    }
                                    Column(Modifier.weight(1f)) {
                                        Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(6.dp)) {
                                            Text(rec.name, fontSize = 14.5.sp, fontWeight = FontWeight.Bold, color = YMColors.fg)
                                            if (prof != null) YMQualityPill("已登录", isLossless = true)
                                        }
                                        val loginHint = when (MusicSourceKind.fromPluginId(rec.id)) {
                                            MusicSourceKind.NETEASE -> "手机号 / 邮箱 / 扫码 / 桌面网页 / Cookie"
                                            MusicSourceKind.QQ -> "QQ与微信扫码 / 手机号 / 桌面网页 / Cookie"
                                            MusicSourceKind.KUGOU -> "手机号 / 酷狗与微信扫码 / 桌面网页 / Cookie"
                                            MusicSourceKind.QISHUI -> "抖音扫码 / 桌面网页 / Cookie（免登录也可播）"
                                            else -> manifest?.description ?: "v${rec.version}"
                                        }
                                        Text(
                                            prof?.nickname ?: loginHint,
                                            fontSize = 11.5.sp,
                                            color = YMColors.secondary,
                                            maxLines = 1,
                                            overflow = TextOverflow.Ellipsis,
                                        )
                                    }
                                    Switch(
                                        checked = rec.enabled,
                                        onCheckedChange = { pluginsStore.setEnabled(rec.id, it) },
                                        colors = SwitchDefaults.colors(checkedThumbColor = Color.Black, checkedTrackColor = YMColors.Lime),
                                    )
                                }
                                if (allowsLogin && rec.enabled) {
                                    Row(Modifier.fillMaxWidth(), verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                                        if (prof != null) {
                                            TextButton(
                                                enabled = !isSyncing,
                                                onClick = {
                                                    scope.launch {
                                                        accounts.syncAccount(rec.id, force = true)
                                                        accounts.lastSyncNote[rec.id]?.let { notify(it) }
                                                    }
                                                },
                                            ) { Text(if (isSyncing) "同步中…" else "同步云歌单", color = YMColors.fg, fontSize = 12.sp) }
                                            TextButton(onClick = {
                                                scope.launch {
                                                    accounts.logout(rec.id)
                                                    notify("已退出 ${rec.name}")
                                                }
                                            }) { Text("退出", color = YMColors.secondary, fontSize = 12.sp) }
                                        }
                                        Spacer(Modifier.weight(1f))
                                        Box(
                                            Modifier
                                                .clip(CircleShape)
                                                .background(if (YMColors.dark) Color.White else Color.Black)
                                                .clickable { loginPluginId = rec.id }
                                                .padding(horizontal = 14.dp, vertical = 7.dp),
                                        ) {
                                            Text(if (prof != null) "重新登录" else "账号登录", fontSize = 12.sp, fontWeight = FontWeight.Bold, color = if (YMColors.dark) Color.Black else Color.White)
                                        }
                                    }
                                }
                            }
                        }
                    }
                }

                // 1.4 Yimeng 10-Band Equalizer & Live Audio Route
                item("fx_hdr") { Text("译梦音效与 10 段均衡器", fontSize = 13.sp, fontWeight = FontWeight.Bold, color = YMColors.secondary) }
                item("fx_card") {
                    val fx = player.fxStore.settings
                    val routeInfo = player.audioRoute.info
                    YMDashedCard(Modifier.fillMaxWidth().clickable { showEffects = true }) {
                        Row(
                            Modifier.padding(14.dp),
                            verticalAlignment = Alignment.CenterVertically,
                            horizontalArrangement = Arrangement.spacedBy(12.dp),
                        ) {
                            Column(Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(3.dp)) {
                                Text(
                                    if (fx.on) "10 段均衡器 · ${fx.preset}" else "10 段图形均衡器（关闭 · 原始直通）",
                                    fontSize = 14.5.sp,
                                    fontWeight = FontWeight.Bold,
                                    color = if (fx.on) YMColors.accent else YMColors.fg,
                                )
                                Text("11 种预设曲线 · 低音增强 · 人声清晰 · 峰值限制器", fontSize = 11.5.sp, color = YMColors.secondary)
                                Text("当前输出：${routeInfo.deviceName} · ${routeInfo.capabilityNote}", fontSize = 11.sp, color = YMColors.tertiary)
                            }
                            Text(if (fx.on) "已开启 ▸" else "设置 ▸", fontSize = 12.sp, fontWeight = FontWeight.Bold, color = YMColors.accent)
                        }
                    }
                }

                // 1.5 Preferred Audio Quality
                item("quality_hdr") { Text("全局首选播放音质（各平台按真实支持档位匹配）", fontSize = 13.sp, fontWeight = FontWeight.Bold, color = YMColors.secondary) }
                item("quality_card") {
                    YMDashedCard(Modifier.fillMaxWidth()) {
                        Column(Modifier.padding(14.dp), verticalArrangement = Arrangement.spacedBy(8.dp)) {
                            MusicAudioQuality.entries.forEach { q ->
                                val on = store.settings.preferredQuality == q
                                Row(
                                    Modifier
                                        .fillMaxWidth()
                                        .clip(RoundedCornerShape(12.dp))
                                        .background(if (on) YMColors.Lime.copy(alpha = 0.14f) else Color.Transparent)
                                        .clickable {
                                            IdjApp.instance.musicPlayer.switchQuality(q)
                                            notify("默认音质已设为 ${q.label}")
                                        }
                                        .padding(10.dp),
                                    verticalAlignment = Alignment.CenterVertically,
                                ) {
                                    Column(Modifier.weight(1f)) {
                                        Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(6.dp)) {
                                            Text(q.label, fontSize = 14.sp, fontWeight = FontWeight.Bold, color = if (on) YMColors.accent else YMColors.fg)
                                            if (q == MusicAudioQuality.HIRES || q == MusicAudioQuality.LOSSLESS) {
                                                YMQualityPill(if (q == MusicAudioQuality.HIRES) "HR" else "SQ", isLossless = true)
                                            }
                                        }
                                        Text(q.detail, fontSize = 11.5.sp, color = YMColors.secondary, lineHeight = 16.sp)
                                    }
                                    if (on) Text("当前", fontSize = 11.sp, fontWeight = FontWeight.Bold, color = YMColors.accent)
                                }
                            }
                        }
                    }
                }

                // 2. Auto-Fallback toggle (cross-plugin & personal NAS)
                item("autofallback_card") {
                    YMDashedCard(Modifier.fillMaxWidth()) {
                        Row(Modifier.padding(14.dp), verticalAlignment = Alignment.CenterVertically) {
                            Column(Modifier.weight(1f)) {
                                Text("失败自动换源", fontSize = 14.sp, fontWeight = FontWeight.Bold, color = YMColors.fg)
                                Text("优先匹配个人 NAS 原声，再在已安装的音乐插件间自动补全", fontSize = 11.5.sp, color = YMColors.secondary)
                            }
                            Switch(
                                checked = store.settings.autoFallback,
                                onCheckedChange = { enabled -> store.updateSettings { it.copy(autoFallback = enabled) } },
                                colors = SwitchDefaults.colors(checkedThumbColor = Color.Black, checkedTrackColor = YMColors.Lime),
                            )
                        }
                    }
                }

                // 2.2 MusicFree Plugins & Subscriptions (.js / plugins.json)
                item("mf_hdr") {
                    Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.SpaceBetween, verticalAlignment = Alignment.CenterVertically) {
                        Column {
                            Text("MusicFree 音乐插件（.js / 订阅）", fontSize = 13.sp, fontWeight = FontWeight.Bold, color = YMColors.secondary)
                            Text("本机 QuickJS 沙箱 · 自带搜歌/榜单/歌单/播放", fontSize = 11.sp, color = YMColors.tertiary)
                        }
                        Text("导入插件", fontSize = 13.sp, fontWeight = FontWeight.Bold, color = YMColors.accent, modifier = Modifier.clickable { showImportMF = true })
                    }
                }
                if (mfStore.subscriptions.isNotEmpty()) {
                    itemsIndexed(mfStore.subscriptions, key = { _, sub -> "mfsub-${sub.id}" }) { _, sub ->
                        YMDashedCard(Modifier.fillMaxWidth()) {
                            Row(Modifier.padding(12.dp), verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                                Column(Modifier.weight(1f)) {
                                    Text("订阅 · ${sub.name}", fontSize = 13.5.sp, fontWeight = FontWeight.Bold, color = YMColors.fg, maxLines = 1, overflow = TextOverflow.Ellipsis)
                                    Text("共 ${sub.pluginCount} 个插件 · ${sub.url}", fontSize = 11.sp, color = YMColors.secondary, maxLines = 1, overflow = TextOverflow.Ellipsis)
                                }
                                IconButton(onClick = {
                                    scope.launch {
                                        runCatching { mfStore.refreshSubscription(sub) }
                                            .onSuccess { notify("订阅已更新：导入 ${it.plugins.size} 个插件") }
                                            .onFailure { notify("订阅更新失败：${it.message}") }
                                    }
                                }, modifier = Modifier.size(30.dp)) {
                                    Icon(Icons.Filled.Refresh, "更新", tint = YMColors.secondary, modifier = Modifier.size(16.dp))
                                }
                                IconButton(onClick = { mfStore.removeSubscription(sub.id); notify("已移除订阅") }, modifier = Modifier.size(30.dp)) {
                                    Icon(Icons.Filled.DeleteOutline, "删除", tint = YMColors.tertiary, modifier = Modifier.size(18.dp))
                                }
                            }
                        }
                    }
                }
                if (mfStore.plugins.isEmpty()) {
                    item("mf_empty") {
                        YMDashedCard(Modifier.fillMaxWidth().clickable { showImportMF = true }) {
                            Row(Modifier.padding(14.dp), verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(12.dp)) {
                                Icon(Icons.Filled.Code, null, tint = YMColors.accent)
                                Column(Modifier.weight(1f)) {
                                    Text("导入 MusicFree 插件或订阅链接", fontSize = 14.sp, fontWeight = FontWeight.Bold, color = YMColors.fg)
                                    Text("支持单文件 .js 与 plugins.json 订阅，装完即可直接搜歌、看榜、播歌并联动洛雪音源", fontSize = 11.5.sp, color = YMColors.secondary, lineHeight = 16.sp)
                                }
                                Icon(Icons.Filled.ChevronRight, null, tint = YMColors.tertiary)
                            }
                        }
                    }
                } else {
                    itemsIndexed(mfStore.plugins, key = { _, cfg -> "mf-${cfg.id}" }) { idx, cfg ->
                        YMDashedCard(Modifier.fillMaxWidth()) {
                            Column(Modifier.padding(14.dp), verticalArrangement = Arrangement.spacedBy(6.dp)) {
                                Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(6.dp)) {
                                    Column(Modifier.weight(1f)) {
                                        Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(6.dp)) {
                                            Text(cfg.name, fontSize = 14.5.sp, fontWeight = FontWeight.Bold, color = YMColors.fg, maxLines = 1, overflow = TextOverflow.Ellipsis)
                                            YMQualityPill("v${cfg.version}", isLossless = true)
                                        }
                                        Text(cfg.author.ifBlank { "MusicFree 社区插件" }, fontSize = 11.5.sp, color = YMColors.secondary, maxLines = 1, overflow = TextOverflow.Ellipsis)
                                    }
                                    if (idx > 0) {
                                        IconButton(onClick = { mfStore.promote(cfg.id) }, modifier = Modifier.size(30.dp)) {
                                            Icon(Icons.Filled.ArrowUpward, "置顶", tint = YMColors.secondary, modifier = Modifier.size(16.dp))
                                        }
                                    }
                                    if (!(cfg.sourceURL ?: cfg.srcUrl).isNullOrBlank()) {
                                        IconButton(onClick = {
                                            scope.launch {
                                                runCatching { mfStore.refresh(cfg) }
                                                    .onSuccess { notify("已更新 ${it.name} v${it.version}") }
                                                    .onFailure { notify("更新失败：${it.message}") }
                                            }
                                        }, modifier = Modifier.size(30.dp)) {
                                            Icon(Icons.Filled.Refresh, "更新", tint = YMColors.secondary, modifier = Modifier.size(16.dp))
                                        }
                                    }
                                    Switch(
                                        checked = cfg.enabled,
                                        onCheckedChange = { mfStore.setEnabled(cfg.id, it) },
                                        colors = SwitchDefaults.colors(checkedThumbColor = Color.Black, checkedTrackColor = YMColors.Lime),
                                    )
                                    IconButton(onClick = { mfStore.remove(cfg.id); notify("已移除 ${cfg.name}") }, modifier = Modifier.size(30.dp)) {
                                        Icon(Icons.Filled.DeleteOutline, "删除", tint = YMColors.tertiary, modifier = Modifier.size(18.dp))
                                    }
                                }
                                if (cfg.capabilityBadges.isNotEmpty()) {
                                    Row(horizontalArrangement = Arrangement.spacedBy(6.dp)) {
                                        cfg.capabilityBadges.forEach { badge ->
                                            Box(Modifier.clip(CircleShape).background(YMColors.fill).padding(horizontal = 8.dp, vertical = 2.dp)) {
                                                Text(badge, fontSize = 10.5.sp, fontWeight = FontWeight.SemiBold, color = YMColors.secondary)
                                            }
                                        }
                                    }
                                }
                            }
                        }
                    }
                }

                // 2.5 LX Music (洛雪自定义音源 .js)
                item("lx_hdr") {
                    Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.SpaceBetween, verticalAlignment = Alignment.CenterVertically) {
                        Column {
                            Text("洛雪自定义音源（LX Music .js）", fontSize = 13.sp, fontWeight = FontWeight.Bold, color = YMColors.secondary)
                            Text("本机 QuickJS 沙箱运行 · 兼容洛雪 v2 协议", fontSize = 11.sp, color = YMColors.tertiary)
                        }
                        Text("导入音源", fontSize = 13.sp, fontWeight = FontWeight.Bold, color = YMColors.accent, modifier = Modifier.clickable { showImportLX = true })
                    }
                }
                if (lxStore.sources.isEmpty()) {
                    item("lx_empty") {
                        YMDashedCard(Modifier.fillMaxWidth().clickable { showImportLX = true }) {
                            Row(Modifier.padding(14.dp), verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(12.dp)) {
                                Icon(Icons.Filled.Code, null, tint = YMColors.accent)
                                Column(Modifier.weight(1f)) {
                                    Text("导入洛雪音乐自定义音源脚本（.js）", fontSize = 14.sp, fontWeight = FontWeight.Bold, color = YMColors.fg)
                                    Text("支持链接、剪贴板或本地 .js 文件，未登录或仅试听时自动补全完整直链与无损", fontSize = 11.5.sp, color = YMColors.secondary, lineHeight = 16.sp)
                                }
                                Icon(Icons.Filled.ChevronRight, null, tint = YMColors.tertiary)
                            }
                        }
                    }
                } else {
                    item("lx_prefer") {
                        YMDashedCard(Modifier.fillMaxWidth()) {
                            Row(Modifier.padding(14.dp), verticalAlignment = Alignment.CenterVertically) {
                                Column(Modifier.weight(1f)) {
                                    Text("优先使用洛雪音源解析", fontSize = 14.sp, fontWeight = FontWeight.Bold, color = YMColors.fg)
                                    Text("关闭时仅在官方直连失败或仅返试听片段时自动启用洛雪源", fontSize = 11.5.sp, color = YMColors.secondary)
                                }
                                Switch(
                                    checked = lxStore.preferLXSource,
                                    onCheckedChange = { lxStore.setPrefer(it) },
                                    colors = SwitchDefaults.colors(checkedThumbColor = Color.Black, checkedTrackColor = YMColors.Lime),
                                )
                            }
                        }
                    }
                    itemsIndexed(lxStore.sources, key = { _, cfg -> "lx-${cfg.id}" }) { idx, cfg ->
                        YMDashedCard(Modifier.fillMaxWidth()) {
                            Column(Modifier.padding(14.dp), verticalArrangement = Arrangement.spacedBy(6.dp)) {
                                Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(6.dp)) {
                                    Column(Modifier.weight(1f)) {
                                        Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(6.dp)) {
                                            Text(cfg.name, fontSize = 14.5.sp, fontWeight = FontWeight.Bold, color = YMColors.fg, maxLines = 1, overflow = TextOverflow.Ellipsis)
                                            YMQualityPill("v${cfg.version}", isLossless = true)
                                        }
                                        val metaLine = listOfNotNull(cfg.author.takeIf { it.isNotBlank() }, cfg.qualitySummary).joinToString(" · ")
                                        Text(metaLine, fontSize = 11.5.sp, color = YMColors.secondary, maxLines = 1, overflow = TextOverflow.Ellipsis)
                                    }
                                    if (idx > 0) {
                                        IconButton(onClick = { lxStore.promote(cfg.id) }, modifier = Modifier.size(30.dp)) {
                                            Icon(Icons.Filled.ArrowUpward, "置顶", tint = YMColors.secondary, modifier = Modifier.size(16.dp))
                                        }
                                    }
                                    if (!cfg.sourceURL.isNullOrBlank()) {
                                        IconButton(onClick = {
                                            scope.launch {
                                                runCatching { lxStore.refresh(cfg) }
                                                    .onSuccess { notify("已更新 ${it.name} v${it.version}") }
                                                    .onFailure { notify("更新失败：${it.message}") }
                                            }
                                        }, modifier = Modifier.size(30.dp)) {
                                            Icon(Icons.Filled.Refresh, "更新", tint = YMColors.secondary, modifier = Modifier.size(16.dp))
                                        }
                                    }
                                    Switch(
                                        checked = cfg.enabled,
                                        onCheckedChange = { lxStore.setEnabled(cfg.id, it) },
                                        colors = SwitchDefaults.colors(checkedThumbColor = Color.Black, checkedTrackColor = YMColors.Lime),
                                    )
                                    IconButton(onClick = { lxStore.remove(cfg.id); notify("已移除 ${cfg.name}") }, modifier = Modifier.size(30.dp)) {
                                        Icon(Icons.Filled.DeleteOutline, "删除", tint = YMColors.tertiary, modifier = Modifier.size(18.dp))
                                    }
                                }
                                if (cfg.platformBadges.isNotEmpty()) {
                                    Row(horizontalArrangement = Arrangement.spacedBy(6.dp)) {
                                        cfg.platformBadges.forEach { badge ->
                                            Box(Modifier.clip(CircleShape).background(YMColors.fill).padding(horizontal = 8.dp, vertical = 2.dp)) {
                                                Text(badge, fontSize = 10.5.sp, fontWeight = FontWeight.SemiBold, color = YMColors.secondary)
                                            }
                                        }
                                    }
                                }
                            }
                        }
                    }
                }

                // 3. Resume Policy
                item("resume_hdr") { Text("看视频 / 听书打断后的续播策略", fontSize = 13.sp, fontWeight = FontWeight.Bold, color = YMColors.secondary) }
                item("resume_card") {
                    YMDashedCard(Modifier.fillMaxWidth()) {
                        Column(Modifier.padding(14.dp), verticalArrangement = Arrangement.spacedBy(8.dp)) {
                            MusicResumePolicy.entries.forEach { policy ->
                                val on = AppAudioArbiter.resumePolicy == policy
                                Row(
                                    Modifier
                                        .fillMaxWidth()
                                        .clip(RoundedCornerShape(12.dp))
                                        .background(if (on) YMColors.Lime.copy(alpha = 0.14f) else Color.Transparent)
                                        .clickable { AppAudioArbiter.updatePolicy(policy) }
                                        .padding(10.dp),
                                    verticalAlignment = Alignment.CenterVertically,
                                ) {
                                    Column(Modifier.weight(1f)) {
                                        Text(policy.label, fontSize = 14.sp, fontWeight = FontWeight.Bold, color = if (on) YMColors.accent else YMColors.fg)
                                        Text(policy.detail, fontSize = 11.5.sp, color = YMColors.secondary, lineHeight = 16.sp)
                                    }
                                    if (on) Text("当前", fontSize = 11.sp, fontWeight = FontWeight.Bold, color = YMColors.accent)
                                }
                            }
                        }
                    }
                }

                // 4. Personal NAS
                item("nas_hdr") {
                    Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.SpaceBetween, verticalAlignment = Alignment.CenterVertically) {
                        Text("个人音乐服务器（直连 NAS）", fontSize = 13.sp, fontWeight = FontWeight.Bold, color = YMColors.secondary)
                        Text("添加 NAS", fontSize = 13.sp, fontWeight = FontWeight.Bold, color = YMColors.accent, modifier = Modifier.clickable { showAddNAS = true })
                    }
                }
                itemsIndexed(store.nasConfigs, key = { _, n -> n.id }) { _, cfg ->
                    YMDashedCard(Modifier.fillMaxWidth()) {
                        Row(Modifier.padding(14.dp), verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(10.dp)) {
                            Icon(Icons.Filled.Storage, null, tint = YMColors.accent)
                            Column(Modifier.weight(1f)) {
                                Text("${cfg.name} · ${cfg.kind.label}", fontSize = 14.sp, fontWeight = FontWeight.Bold, color = YMColors.fg)
                                Text(cfg.serverURL, fontSize = 11.5.sp, color = YMColors.secondary, maxLines = 1, overflow = TextOverflow.Ellipsis)
                            }
                            Text("同步", fontSize = 12.5.sp, fontWeight = FontWeight.Bold, color = YMColors.accent, modifier = Modifier.clickable {
                                scope.launch {
                                    notify("正在直连 ${cfg.name}…")
                                    val t = MusicProviderHub.fetchNASTracks(cfg)
                                    store.updateNASTracks(t, cfg.id)
                                    notify(if (t.isNotEmpty()) "已直连 ${cfg.name}：加载 ${t.size} 首" else "连接失败，请核对地址与凭证")
                                }
                            })
                            IconButton(onClick = { store.deleteNAS(cfg.id) }, modifier = Modifier.size(30.dp)) {
                                Icon(Icons.Filled.DeleteOutline, "删除", tint = YMColors.tertiary, modifier = Modifier.size(18.dp))
                            }
                        }
                    }
                }

                // 5. Fallback + LRCLIB + Cache
                item("cache_card") {
                    YMDashedCard(Modifier.fillMaxWidth()) {
                        Column(Modifier.padding(14.dp), verticalArrangement = Arrangement.spacedBy(10.dp)) {
                            Row(Modifier.fillMaxWidth(), verticalAlignment = Alignment.CenterVertically) {
                                Column(Modifier.weight(1f)) {
                                    Text("失败自动换源", fontSize = 14.sp, fontWeight = FontWeight.Bold, color = YMColors.fg)
                                    Text("优先 NAS 无损，再跨源补全完整音轨", fontSize = 11.5.sp, color = YMColors.secondary)
                                }
                                Switch(
                                    checked = store.settings.autoFallback,
                                    onCheckedChange = { v -> store.updateSettings { it.copy(autoFallback = v) } },
                                    colors = SwitchDefaults.colors(checkedThumbColor = Color.Black, checkedTrackColor = YMColors.Lime),
                                )
                            }
                            Row(Modifier.fillMaxWidth(), verticalAlignment = Alignment.CenterVertically) {
                                Column(Modifier.weight(1f)) {
                                    Text("LRCLIB 社区逐行歌词补全", fontSize = 14.sp, fontWeight = FontWeight.Bold, color = YMColors.fg)
                                    Text("外语 / 独立歌曲缺词时直连补齐", fontSize = 11.5.sp, color = YMColors.secondary)
                                }
                                Switch(
                                    checked = store.settings.lrclibEnabled,
                                    onCheckedChange = { v -> store.updateSettings { it.copy(lrclibEnabled = v) } },
                                    colors = SwitchDefaults.colors(checkedThumbColor = Color.Black, checkedTrackColor = YMColors.Lime),
                                )
                            }
                            HorizontalDivider(color = YMColors.border)
                            Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.SpaceBetween, verticalAlignment = Alignment.CenterVertically) {
                                Column {
                                    Text("本机离线音频缓存", fontSize = 14.sp, fontWeight = FontWeight.Bold, color = YMColors.fg)
                                    Text("已缓存 ${store.cachedCount} 首 · ${store.formattedCacheSize}", fontSize = 11.5.sp, color = YMColors.secondary)
                                }
                                Text("清空", fontSize = 13.sp, fontWeight = FontWeight.Bold, color = YMColors.Pink, modifier = Modifier.clickable {
                                    store.clearCache()
                                    notify("已清空离线音乐缓存")
                                })
                            }
                        }
                    }
                }
            }
        }

        toast?.let { msg ->
            Text(
                msg,
                fontSize = 12.5.sp,
                fontWeight = FontWeight.SemiBold,
                color = if (YMColors.dark) Color.Black else Color.White,
                modifier = Modifier
                    .align(Alignment.TopCenter)
                    .statusBarsPadding()
                    .padding(top = 56.dp)
                    .clip(CircleShape)
                    .background(if (YMColors.dark) YMColors.Lime else Color.Black)
                    .padding(horizontal = 14.dp, vertical = 8.dp),
            )
        }
    }

    loginPluginId?.let { pid ->
        val musicKind = MusicSourceKind.fromPluginId(pid)
        if (musicKind != null) {
            MusicSourceLoginDialog(
                pluginId = pid,
                kind = musicKind,
                onDismiss = { loginPluginId = null },
                onSuccess = { msg ->
                    loginPluginId = null
                    notify(msg)
                },
            )
        } else {
            app.iduanju.ui.profile.PluginLoginDialog(
                pluginId = pid,
                onDismiss = { loginPluginId = null },
                onLoggedIn = {
                    loginPluginId = null
                    notify("登录成功")
                    scope.launch { store.syncCloudPlaylists() }
                },
            )
        }
    }

    if (showAddNAS) {
        MusicAddNASDialog(
            onDismiss = { showAddNAS = false },
            onSave = { cfg ->
                store.saveNAS(cfg)
                showAddNAS = false
                notify("已保存 ${cfg.kind.label} 直连配置")
                scope.launch {
                    val tracks = MusicProviderHub.fetchNASTracks(cfg)
                    store.updateNASTracks(tracks, cfg.id)
                    if (tracks.isNotEmpty()) notify("已直连 ${cfg.name}：加载 ${tracks.size} 首")
                }
            },
        )
    }

    if (showImportLX) {
        MusicImportLXDialog(
            onDismiss = { showImportLX = false },
            onImported = { msg ->
                showImportLX = false
                notify(msg)
            },
        )
    }

    if (showImportMF) {
        MusicImportMFDialog(
            onDismiss = { showImportMF = false },
            onImported = { msg ->
                showImportMF = false
                notify(msg)
            },
        )
    }

    if (showEffects) {
        player.audioRoute.refresh()
        MusicEffectsDialog(
            fxStore = player.fxStore,
            routeInfo = player.audioRoute.info,
            onDismiss = { showEffects = false },
        )
    }
}

@Composable
private fun MusicImportLXDialog(
    onDismiss: () -> Unit,
    onImported: (String) -> Unit,
) {
    val context = androidx.compose.ui.platform.LocalContext.current
    val scope = rememberCoroutineScope()
    val lxStore = IdjApp.instance.lxMusicStore
    var urlText by remember { mutableStateOf("") }
    var busy by remember { mutableStateOf(false) }
    var errorMsg by remember { mutableStateOf<String?>(null) }

    val filePicker = rememberLauncherForActivityResult(ActivityResultContracts.OpenDocument()) { uri ->
        if (uri == null) return@rememberLauncherForActivityResult
        scope.launch {
            busy = true; errorMsg = null
            runCatching {
                val text = kotlinx.coroutines.withContext(kotlinx.coroutines.Dispatchers.IO) {
                    context.contentResolver.openInputStream(uri)?.use { it.readBytes().toString(Charsets.UTF_8) } ?: error("无法读取文件")
                }
                lxStore.importScript(text)
            }.onSuccess { cfg ->
                busy = false
                onImported("已导入洛雪源「${cfg.name}」(${cfg.platformBadges.joinToString("/")})")
            }.onFailure { e ->
                busy = false
                errorMsg = e.message ?: "导入失败"
            }
        }
    }

    AlertDialog(
        onDismissRequest = { if (!busy) onDismiss() },
        containerColor = YMColors.card,
        title = { Text("导入洛雪自定义音源（.js）", color = YMColors.fg, fontWeight = FontWeight.Bold, fontSize = 16.sp) },
        text = {
            Column(verticalArrangement = Arrangement.spacedBy(10.dp)) {
                Text("兼容洛雪音乐 (LX Music) globalThis.lx 标准自定义音源脚本，本机 QuickJS 沙箱运行、不内置第三方音源。", fontSize = 12.sp, color = YMColors.secondary, lineHeight = 17.sp)
                OutlinedTextField(
                    value = urlText,
                    onValueChange = { urlText = it },
                    placeholder = { Text("https://example.com/lx-source.js", fontSize = 12.5.sp) },
                    singleLine = true,
                    modifier = Modifier.fillMaxWidth(),
                )
                Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                    TextButton(enabled = !busy, onClick = {
                        val cm = context.getSystemService(android.content.Context.CLIPBOARD_SERVICE) as android.content.ClipboardManager
                        val clip = cm.primaryClip?.getItemAt(0)?.coerceToText(context)?.toString()?.trim().orEmpty()
                        if (clip.isEmpty()) { errorMsg = "剪贴板为空"; return@TextButton }
                        if ((clip.startsWith("http://") || clip.startsWith("https://")) && !clip.contains('\n')) {
                            urlText = clip
                        } else {
                            scope.launch {
                                busy = true; errorMsg = null
                                runCatching { lxStore.importScript(clip) }
                                    .onSuccess { cfg -> busy = false; onImported("已导入洛雪源「${cfg.name}」(${cfg.platformBadges.joinToString("/")})") }
                                    .onFailure { e -> busy = false; errorMsg = e.message ?: "导入失败" }
                            }
                        }
                    }) { Text("粘贴/导入剪贴板", color = YMColors.accent, fontSize = 12.5.sp, fontWeight = FontWeight.Bold) }
                    TextButton(enabled = !busy, onClick = { filePicker.launch(arrayOf("*/*")) }) {
                        Text("选本地 .js 文件", color = YMColors.accent, fontSize = 12.5.sp, fontWeight = FontWeight.Bold)
                    }
                }
                if (busy) {
                    Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                        CircularProgressIndicator(modifier = Modifier.size(16.dp), strokeWidth = 2.dp, color = YMColors.accent)
                        Text("正在下载并校验洛雪协议…", fontSize = 12.sp, color = YMColors.secondary)
                    }
                }
                errorMsg?.let { Text(it, fontSize = 12.sp, color = YMColors.Pink) }
            }
        },
        confirmButton = {
            TextButton(enabled = !busy && urlText.isNotBlank(), onClick = {
                scope.launch {
                    busy = true; errorMsg = null
                    runCatching { lxStore.importFromUrl(urlText) }
                        .onSuccess { cfg -> busy = false; onImported("已导入洛雪源「${cfg.name}」(${cfg.platformBadges.joinToString("/")})") }
                        .onFailure { e -> busy = false; errorMsg = e.message ?: "导入失败" }
                }
            }) { Text("链接导入", color = YMColors.accent, fontWeight = FontWeight.Bold) }
        },
        dismissButton = {
            TextButton(enabled = !busy, onClick = onDismiss) { Text("取消", color = YMColors.secondary) }
        },
    )
}

@Composable
internal fun MusicImportMFDialog(
    onDismiss: () -> Unit,
    onImported: (String) -> Unit,
) {
    val context = androidx.compose.ui.platform.LocalContext.current
    val scope = rememberCoroutineScope()
    val mfStore = IdjApp.instance.musicFreeStore
    var urlText by remember { mutableStateOf("") }
    var busy by remember { mutableStateOf(false) }
    var errorMsg by remember { mutableStateOf<String?>(null) }

    val filePicker = rememberLauncherForActivityResult(ActivityResultContracts.OpenDocument()) { uri ->
        if (uri == null) return@rememberLauncherForActivityResult
        scope.launch {
            busy = true; errorMsg = null
            runCatching {
                val text = kotlinx.coroutines.withContext(kotlinx.coroutines.Dispatchers.IO) {
                    context.contentResolver.openInputStream(uri)?.use { it.readBytes().toString(Charsets.UTF_8) } ?: error("无法读取文件")
                }
                mfStore.importScript(text)
            }.onSuccess { cfg ->
                busy = false
                onImported("已导入 MusicFree「${cfg.name}」(${cfg.capabilityBadges.joinToString("/")})")
            }.onFailure { e ->
                busy = false
                errorMsg = e.message ?: "导入失败"
            }
        }
    }

    AlertDialog(
        onDismissRequest = { if (!busy) onDismiss() },
        containerColor = YMColors.card,
        title = { Text("导入 MusicFree 插件 / 订阅", color = YMColors.fg, fontWeight = FontWeight.Bold, fontSize = 16.sp) },
        text = {
            Column(verticalArrangement = Arrangement.spacedBy(10.dp)) {
                Text("兼容社区 MusicFree 插件（.js）与 plugins.json 订阅，内置 axios/cheerio/crypto-js/dayjs/he/qs 沙箱，支持搜歌、榜单、歌单与播放。", fontSize = 12.sp, color = YMColors.secondary, lineHeight = 17.sp)
                OutlinedTextField(
                    value = urlText,
                    onValueChange = { urlText = it },
                    placeholder = { Text("https://.../plugins.json 或 index.js", fontSize = 12.5.sp) },
                    singleLine = true,
                    modifier = Modifier.fillMaxWidth(),
                )
                Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                    TextButton(enabled = !busy, onClick = {
                        val cm = context.getSystemService(android.content.Context.CLIPBOARD_SERVICE) as android.content.ClipboardManager
                        val clip = cm.primaryClip?.getItemAt(0)?.coerceToText(context)?.toString()?.trim().orEmpty()
                        if (clip.isEmpty()) { errorMsg = "剪贴板为空"; return@TextButton }
                        if ((clip.startsWith("http://") || clip.startsWith("https://")) && !clip.contains('\n')) {
                            urlText = clip
                        } else {
                            scope.launch {
                                busy = true; errorMsg = null
                                runCatching { mfStore.importScript(clip) }
                                    .onSuccess { cfg -> busy = false; onImported("已导入 MusicFree「${cfg.name}」(${cfg.capabilityBadges.joinToString("/")})") }
                                    .onFailure { e -> busy = false; errorMsg = e.message ?: "导入失败" }
                            }
                        }
                    }) { Text("粘贴/导入剪贴板", color = YMColors.accent, fontSize = 12.5.sp, fontWeight = FontWeight.Bold) }
                    TextButton(enabled = !busy, onClick = { filePicker.launch(arrayOf("*/*")) }) {
                        Text("选本地 .js 文件", color = YMColors.accent, fontSize = 12.5.sp, fontWeight = FontWeight.Bold)
                    }
                }
                if (busy) {
                    Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                        CircularProgressIndicator(modifier = Modifier.size(16.dp), strokeWidth = 2.dp, color = YMColors.accent)
                        Text("正在下载并校验 MusicFree 协议…", fontSize = 12.sp, color = YMColors.secondary)
                    }
                }
                errorMsg?.let { Text(it, fontSize = 12.sp, color = YMColors.Pink) }
            }
        },
        confirmButton = {
            TextButton(enabled = !busy && urlText.isNotBlank(), onClick = {
                scope.launch {
                    busy = true; errorMsg = null
                    runCatching { mfStore.importFromURL(urlText) }
                        .onSuccess { res ->
                            busy = false
                            val msg = if (res.subscription != null) {
                                "已导入 MusicFree 订阅：成功 ${res.plugins.size} 个" + if (res.failedCount > 0) "（跳过 ${res.failedCount} 个）" else ""
                            } else {
                                val first = res.plugins.firstOrNull()
                                "已导入 MusicFree「${first?.name.orEmpty()}」(${first?.capabilityBadges?.joinToString("/").orEmpty()})"
                            }
                            onImported(msg)
                        }
                        .onFailure { e -> busy = false; errorMsg = e.message ?: "导入失败" }
                }
            }) { Text("链接导入", color = YMColors.accent, fontWeight = FontWeight.Bold) }
        },
        dismissButton = {
            TextButton(enabled = !busy, onClick = onDismiss) { Text("取消", color = YMColors.secondary) }
        },
    )
}

