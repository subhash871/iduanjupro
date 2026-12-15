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

// ── 2. Real Serverless Source Login Dialog (Phone SMS/Pwd + Native QR + Anti-H5 Desktop WebView + Manual) ──

internal object MusicWebLoginGuard {
    const val DESKTOP_UA =
        "Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/131.0.0.0 Safari/537.36"

    private val allowedSchemes = setOf("http", "https", "about", "data", "blob", "javascript")

    private val blockedHosts = setOf(
        "a.app.qq.com",
        "apps.apple.com",
        "itunes.apple.com",
        "android.myapp.com",
        "sj.qq.com",
        "durl.kugou.com",
        "dl.kugou.com",
        "down.kugou.com",
        "download.kugou.com",
        "t.kugou.com",
        "m.kugou.com",
        "lf-luna.douyin.com",
        "d.douyin.com",
        "v.douyin.com",
        "zlink.fqnovel.com",
    )

    private val blockedPathFragments = listOf(
        "/m/applink",
        "/applink",
        "/openapp",
        "/appdownload",
        "/download/app",
        "/download_app",
        "/luna/download",
        "/qishui/download",
        "/store/app",
        "/m/down",
        "/r/redirect",
        "/client/download",
        "openinapp",
    )

    fun desktopLoginUrl(kind: MusicSourceKind): String = when (kind) {
        MusicSourceKind.NETEASE -> "https://music.163.com/#/login"
        MusicSourceKind.QQ -> "https://y.qq.com/"
        MusicSourceKind.KUGOU -> "https://www.kugou.com/"
        MusicSourceKind.QISHUI -> "https://music.douyin.com/"
        else -> "https://music.163.com/#/login"
    }

    fun cookieDomains(kind: MusicSourceKind): List<String> = when (kind) {
        MusicSourceKind.NETEASE -> listOf("https://music.163.com/", "https://interface.music.163.com/")
        MusicSourceKind.QQ -> listOf("https://y.qq.com/", "https://u.y.qq.com/", "https://qq.com/")
        MusicSourceKind.KUGOU -> listOf("https://www.kugou.com/", "https://kugou.com/", "https://login-user.kugou.com/")
        MusicSourceKind.QISHUI -> listOf("https://music.douyin.com/", "https://api.qishui.com/", "https://www.douyin.com/")
        else -> listOf("https://music.163.com/")
    }

    fun shouldBlock(rawUrl: String?): Boolean {
        val u = rawUrl?.trim().orEmpty()
        if (u.isEmpty()) return false
        val uri = runCatching { Uri.parse(u) }.getOrNull() ?: return false
        val scheme = uri.scheme?.lowercase().orEmpty()
        if (scheme.isNotEmpty() && scheme !in allowedSchemes) return true
        if (scheme != "http" && scheme != "https") return false
        val host = uri.host?.lowercase().orEmpty()
        if (host in blockedHosts) return true
        val lower = u.lowercase()
        return blockedPathFragments.any { lower.contains(it) }
    }

    fun mergeCookies(rawCookieStrings: List<String>): Map<String, String> {
        val out = LinkedHashMap<String, String>()
        for (raw in rawCookieStrings) {
            if (raw.isBlank()) continue
            for (part in raw.split(';')) {
                val t = part.trim()
                val idx = t.indexOf('=')
                if (idx > 0) {
                    val k = t.substring(0, idx).trim()
                    val v = t.substring(idx + 1).trim()
                    if (k.isNotEmpty() && v.isNotEmpty()) out[k] = v
                }
            }
        }
        return out
    }

    fun matchesLoggedInCookies(cookies: Map<String, String>, kind: MusicSourceKind): Boolean {
        fun has(k: String) = !cookies[k].isNullOrBlank()
        return when (kind) {
            MusicSourceKind.NETEASE -> has("MUSIC_U")
            MusicSourceKind.QQ -> has("qm_keyst") || has("qqmusic_key") || has("musickey") || (has("uin") && has("skey"))
            MusicSourceKind.KUGOU -> has("t") || has("token") || has("KugooID")
            MusicSourceKind.QISHUI -> has("sessionid") || has("sessionid_ss") || has("sid_tt")
            else -> false
        }
    }

    val antiH5Script: String = """
        (function() {
          try {
            Object.defineProperty(navigator, 'platform', { get: function() { return 'Win32'; }, configurable: true });
            Object.defineProperty(navigator, 'maxTouchPoints', { get: function() { return 0; }, configurable: true });
            Object.defineProperty(navigator, 'userAgentData', {
              get: function() { return { mobile: false, platform: 'Windows', brands: [{ brand: 'Chromium', version: '131' }] }; },
              configurable: true
            });
          } catch (e) {}
          var isBlockedUrl = function(u) {
            if (!u || typeof u !== 'string') return false;
            var s = u.trim().toLowerCase();
            if (!s || s.startsWith('/') || s.startsWith('#') || s.startsWith('.')) return false;
            if (/^[a-z][a-z0-9+.-]*:/.test(s)) {
              if (!(s.startsWith('http:') || s.startsWith('https:') || s.startsWith('about:') || s.startsWith('data:') || s.startsWith('blob:') || s.startsWith('javascript:'))) return true;
            }
            return s.indexOf('/m/applink') >= 0 || s.indexOf('a.app.qq.com') >= 0 || s.indexOf('/openapp') >= 0;
          };
          try {
            var origOpen = window.open;
            window.open = function(url) {
              if (isBlockedUrl(url)) return null;
              if (origOpen) return origOpen.apply(window, arguments);
              return null;
            };
          } catch (e) {}
          try {
            var desc = Object.getOwnPropertyDescriptor(HTMLIFrameElement.prototype, 'src');
            if (desc && desc.set) {
              Object.defineProperty(HTMLIFrameElement.prototype, 'src', {
                get: desc.get,
                set: function(v) { if (!isBlockedUrl(v)) desc.set.call(this, v); },
                configurable: true
              });
            }
            var origSetAttr = Element.prototype.setAttribute;
            Element.prototype.setAttribute = function(k, v) {
              if (this.tagName === 'IFRAME' && String(k).toLowerCase() === 'src' && isBlockedUrl(v)) return;
              return origSetAttr.call(this, k, v);
            };
          } catch (e) {}
        })();
    """.trimIndent()
}

@SuppressLint("SetJavaScriptEnabled")
@Composable
internal fun MusicSourceLoginDialog(
    pluginId: String,
    kind: MusicSourceKind,
    onDismiss: () -> Unit,
    onSuccess: (String) -> Unit,
) {
    val store = IdjApp.instance.musicStore
    val pref = remember(pluginId, kind) {
        store.sourcePrefs.firstOrNull { it.kind == kind }
            ?: MusicSourcePref(id = kind.id, kindId = kind.id, enabled = true)
    }
    MusicSourceLoginDialog(
        pref = pref,
        targetPluginId = pluginId,
        onDismiss = onDismiss,
        onSuccess = onSuccess,
    )
}

@Composable
internal fun MusicSourceLoginDialog(
    pref: MusicSourcePref,
    targetPluginId: String? = null,
    onDismiss: () -> Unit,
    onSuccess: (String) -> Unit,
) {
    val store = IdjApp.instance.musicStore
    val scope = rememberCoroutineScope()
    val isNetEase = pref.kind == MusicSourceKind.NETEASE
    val isQQ = pref.kind == MusicSourceKind.QQ
    val isKugou = pref.kind == MusicSourceKind.KUGOU
    val isQishui = pref.kind == MusicSourceKind.QISHUI
    val modes = when (pref.kind) {
        MusicSourceKind.NETEASE -> listOf("手机号", "扫码", "桌面网页", "Cookie")
        MusicSourceKind.QQ -> listOf("扫码", "手机号", "桌面网页", "Cookie")
        MusicSourceKind.KUGOU -> listOf("手机号", "扫码", "桌面网页", "Cookie")
        MusicSourceKind.QISHUI -> listOf("扫码", "桌面网页", "Cookie")
        else -> listOf("桌面网页", "Cookie")
    }
    var modeIdx by remember { mutableIntStateOf(0) }

    // Phone + SMS / Password / Email state (NetEase + QQ + Kugou)
    var phoneAuthMode by remember { mutableIntStateOf(0) } // 0 = SMS, 1 = Phone Password, 2 = Email Password
    var countryCode by remember { mutableStateOf("86") }
    var phoneNumber by remember { mutableStateOf("") }
    var emailAddress by remember { mutableStateOf("") }
    var smsCode by remember { mutableStateOf("") }
    var phonePassword by remember { mutableStateOf("") }
    var smsCooldown by remember { mutableIntStateOf(0) }
    var smsSending by remember { mutableStateOf(false) }
    var phoneSubmitting by remember { mutableStateOf(false) }
    var phoneMessage by remember { mutableStateOf<String?>(null) }
    var phoneNeedFallback by remember { mutableStateOf(false) }
    var qqSecurityUrl by remember { mutableStateOf<String?>(null) }

    // QR state (NetEase + QQ/WeChat + Kugou/WeChat + Qishui/Douyin)
    var qqQRKind by remember { mutableStateOf(MusicProviderHub.QQQRKind.QQ) }
    var qqQRSession by remember { mutableStateOf<MusicProviderHub.QQQRSession?>(null) }
    var kugouQRKind by remember { mutableStateOf(MusicProviderHub.KugouQRKind.KUGOU) }
    var kugouWXSession by remember { mutableStateOf<MusicProviderHub.KugouWeChatQRSession?>(null) }
    var qishuiQRSession by remember { mutableStateOf<MusicProviderHub.QishuiQRSession?>(null) }
    var neteaseQRSession by remember { mutableStateOf<MusicProviderHub.NetEaseQRSession?>(null) }
    var qrKey by remember { mutableStateOf("") }
    var qrText by remember { mutableStateOf("") }
    var qrBase64 by remember { mutableStateOf<String?>(null) }
    var qrRawBytes by remember { mutableStateOf<ByteArray?>(null) }
    var qrStatus by remember { mutableStateOf("正在生成二维码…") }
    var qrNeedWebFallback by remember { mutableStateOf(false) }
    var qrRefreshTick by remember { mutableIntStateOf(0) }

    // Desktop WebView state
    var webViewRef by remember { mutableStateOf<WebView?>(null) }
    var webStatus by remember { mutableStateOf("已启用桌面模式 · 自动拦截跳转外部 App") }
    var webStatusAlert by remember { mutableStateOf(false) }
    var webDelivered by remember { mutableStateOf(false) }

    var manualCookie by remember { mutableStateOf(pref.customCookie.orEmpty()) }

    LaunchedEffect(smsCooldown) {
        if (smsCooldown > 0) {
            delay(1000)
            smsCooldown -= 1
        }
    }

    fun completeLogin(cookie: String, prefilledNick: String? = null, prefilledAvatar: String? = null) {
        val clean = cookie.trim()
        if (clean.isEmpty()) return
        scope.launch {
            var nick = prefilledNick
            var avatar = prefilledAvatar
            if (isNetEase && nick.isNullOrBlank()) {
                val acc = MusicProviderHub.fetchNetEaseAccount(clean)
                if (acc != null) {
                    nick = acc.first
                    avatar = acc.second
                }
            } else if (isQQ && nick.isNullOrBlank()) {
                val acc = MusicProviderHub.fetchQQAccount(clean)
                if (acc != null) {
                    nick = acc.first
                    avatar = acc.second
                }
            } else if (isQishui && nick.isNullOrBlank()) {
                val acc = MusicProviderHub.fetchQishuiAccount(clean)
                if (acc != null) {
                    nick = acc.first
                    avatar = acc.second
                }
            }
            if (targetPluginId != null) {
                kotlinx.coroutines.withContext(kotlinx.coroutines.Dispatchers.IO) {
                    IdjApp.instance.plugins.importManualCookies(targetPluginId, clean)
                }
                val prof = IdjApp.instance.pluginAccounts.refreshProfile(targetPluginId, pullAfter = true)
                if (prof != null) {
                    if (nick.isNullOrBlank()) nick = prof.nickname
                    if (avatar.isNullOrBlank()) avatar = prof.avatarUrl
                } else {
                    val fallbackNick = nick?.takeIf { it.isNotBlank() } ?: "${pref.kind.fullName}账号"
                    IdjApp.instance.pluginAccounts.setFallbackProfile(
                        pluginId = targetPluginId,
                        nickname = fallbackNick,
                        avatarUrl = avatar.orEmpty(),
                        subtitle = "已登录 · 本机凭证",
                    )
                }
            }
            store.setSourceAccount(pref.id, clean, nick, avatar)
            val syncedCount = store.syncCloudPlaylists()
            val syncNote = if (syncedCount > 0) " · 已同步 $syncedCount 个云端歌单" else ""
            onSuccess("已登录 ${pref.kind.fullName}" + (nick?.let { "：$it" }.orEmpty()) + syncNote)
        }
    }

    fun inspectWebCookies(manual: Boolean = false) {
        if (webDelivered) return
        val cm = CookieManager.getInstance()
        val raws = MusicWebLoginGuard.cookieDomains(pref.kind).mapNotNull { url ->
            runCatching { cm.getCookie(url) }.getOrNull()
        }
        val mergedMap = MusicWebLoginGuard.mergeCookies(raws)
        if (MusicWebLoginGuard.matchesLoggedInCookies(mergedMap, pref.kind)) {
            webDelivered = true
            runCatching { cm.flush() }
            val merged = mergedMap.entries.joinToString("; ") { "${it.key}=${it.value}" }
            completeLogin(merged)
        } else if (manual) {
            webStatus = "暂未检测到登录凭证，请先在页面内完成登录"
            webStatusAlert = false
        }
    }

    val activeMode = modes[modeIdx.coerceIn(0, modes.lastIndex)]

    LaunchedEffect(activeMode, qrRefreshTick, qqQRKind, kugouQRKind) {
        if (activeMode != "扫码") return@LaunchedEffect
        qrKey = ""
        qrText = ""
        qrBase64 = null
        qrRawBytes = null
        qqQRSession = null
        kugouWXSession = null
        qishuiQRSession = null
        neteaseQRSession = null
        qrNeedWebFallback = false
        qrStatus = when {
            isQQ -> if (qqQRKind == MusicProviderHub.QQQRKind.QQ) "正在生成 QQ 登录二维码…" else "正在生成微信登录二维码…"
            isKugou -> if (kugouQRKind == MusicProviderHub.KugouQRKind.KUGOU) "正在生成酷狗二维码…" else "正在生成酷狗微信登录二维码…"
            isQishui -> "正在生成抖音 / 汽水扫码二维码…"
            else -> "正在生成网易云二维码…"
        }
        if (isQQ) {
            val session = MusicProviderHub.createQQQR(qqQRKind)
            if (session == null) {
                qrStatus = "二维码获取失败，请切换另一种扫码或「桌面网页」"
                return@LaunchedEffect
            }
            qqQRSession = session
            qrRawBytes = session.imageBytes
            qrStatus = if (session.kind == MusicProviderHub.QQQRKind.QQ) "请用手机 QQ 扫码登录" else "请用微信扫码登录"
            while (isActive) {
                delay(if (session.kind == MusicProviderHub.QQQRKind.WECHAT) 400 else 2200)
                when (val res = MusicProviderHub.pollQQQR(session)) {
                    is MusicProviderHub.QQQRPoll.Waiting -> {
                        qrStatus = if (session.kind == MusicProviderHub.QQQRKind.QQ) "等待手机 QQ 扫码…" else "等待微信扫码…"
                    }
                    is MusicProviderHub.QQQRPoll.Scanned -> {
                        qrStatus = if (session.kind == MusicProviderHub.QQQRKind.QQ) "已扫码，请在手机 QQ 点击确认登录" else "已扫码，请在微信上点击确认登录"
                    }
                    is MusicProviderHub.QQQRPoll.Expired -> {
                        qrStatus = "二维码已过期，正在刷新…"
                        qrRefreshTick++
                        return@LaunchedEffect
                    }
                    is MusicProviderHub.QQQRPoll.Refused -> {
                        qrStatus = "已取消授权，点击「刷新二维码」重试"
                        return@LaunchedEffect
                    }
                    is MusicProviderHub.QQQRPoll.Authorized -> {
                        completeLogin(res.cookie, res.nickname, res.avatarURL)
                        return@LaunchedEffect
                    }
                    is MusicProviderHub.QQQRPoll.Failed -> qrStatus = res.message
                }
            }
        } else if (isQishui) {
            val session = MusicProviderHub.createQishuiQR()
            if (session == null) {
                qrStatus = "汽水二维码获取失败，请切换「桌面网页」"
                qrNeedWebFallback = true
                return@LaunchedEffect
            }
            qishuiQRSession = session
            qrBase64 = session.imageBase64
            qrText = session.qrText
            qrStatus = "请用抖音或汽水音乐 App 扫一扫确认登录"
            while (isActive) {
                delay(2500)
                when (val res = MusicProviderHub.pollQishuiQR(session)) {
                    is MusicProviderHub.QishuiQRPoll.Waiting -> qrStatus = "请用抖音或汽水音乐 App 扫一扫确认登录"
                    is MusicProviderHub.QishuiQRPoll.Scanned -> qrStatus = "已扫码，请在抖音或汽水音乐 App 点击确认登录"
                    is MusicProviderHub.QishuiQRPoll.Expired -> {
                        qrStatus = "二维码已过期，正在刷新…"
                        qrRefreshTick++
                        return@LaunchedEffect
                    }
                    is MusicProviderHub.QishuiQRPoll.Refused -> {
                        qrStatus = "已取消授权，点击「刷新二维码」重试"
                        return@LaunchedEffect
                    }
                    is MusicProviderHub.QishuiQRPoll.Authorized -> {
                        completeLogin(res.cookie, res.nickname, res.avatarURL)
                        return@LaunchedEffect
                    }
                    is MusicProviderHub.QishuiQRPoll.NeedWebFallback -> {
                        qrStatus = res.message
                        qrNeedWebFallback = true
                        return@LaunchedEffect
                    }
                    is MusicProviderHub.QishuiQRPoll.Failed -> qrStatus = res.message
                }
            }
        } else if (isKugou) {
            if (kugouQRKind == MusicProviderHub.KugouQRKind.WECHAT) {
                val session = MusicProviderHub.createKugouWeChatQR()
                if (session == null) {
                    qrStatus = "酷狗微信二维码获取失败，请切换「酷狗扫码」或「手机号」"
                    return@LaunchedEffect
                }
                kugouWXSession = session
                qrBase64 = session.imageBase64
                qrText = session.qrText
                qrStatus = "请用微信扫码登录酷狗"
                while (isActive) {
                    delay(400)
                    when (val res = MusicProviderHub.pollKugouWeChatQR(session.uuid)) {
                        is MusicProviderHub.KugouQRPoll.Waiting -> qrStatus = "等待微信扫码…"
                        is MusicProviderHub.KugouQRPoll.Scanned -> qrStatus = "已扫码，请在微信点击确认登录"
                        is MusicProviderHub.KugouQRPoll.Expired -> {
                            qrStatus = "二维码已过期，正在刷新…"
                            qrRefreshTick++
                            return@LaunchedEffect
                        }
                        is MusicProviderHub.KugouQRPoll.Authorized -> {
                            completeLogin(res.cookie, res.nickname, res.avatarURL)
                            return@LaunchedEffect
                        }
                        is MusicProviderHub.KugouQRPoll.Failed -> qrStatus = res.message
                    }
                }
            } else {
                val session = MusicProviderHub.createKugouQR()
                if (session == null) {
                    qrStatus = "酷狗二维码获取失败，请切换「手机号」或「桌面网页」"
                    return@LaunchedEffect
                }
                qrKey = session.key
                qrText = session.qrText
                qrBase64 = session.imageBase64
                qrStatus = "请用酷狗音乐 App 扫码登录"
                while (isActive) {
                    delay(2200)
                    when (val res = MusicProviderHub.pollKugouQR(session.key)) {
                        is MusicProviderHub.KugouQRPoll.Waiting -> qrStatus = "等待酷狗 App 扫码…"
                        is MusicProviderHub.KugouQRPoll.Scanned -> qrStatus = "已扫码${res.nickname?.let { "（$it）" }.orEmpty()}，请在酷狗 App 确认登录"
                        is MusicProviderHub.KugouQRPoll.Expired -> {
                            qrStatus = "二维码已过期，正在刷新…"
                            qrRefreshTick++
                            return@LaunchedEffect
                        }
                        is MusicProviderHub.KugouQRPoll.Authorized -> {
                            completeLogin(res.cookie, res.nickname, res.avatarURL)
                            return@LaunchedEffect
                        }
                        is MusicProviderHub.KugouQRPoll.Failed -> qrStatus = res.message
                    }
                }
            }
        } else {
            val session = MusicProviderHub.createNetEaseQRSession()
            if (session == null) {
                qrStatus = "二维码获取失败，请切换「手机号」或「桌面网页」"
                qrNeedWebFallback = true
                return@LaunchedEffect
            }
            neteaseQRSession = session
            qrKey = session.key
            qrText = session.url
            qrStatus = "请用网易云音乐 App 扫码登录"
            while (isActive) {
                delay(2200)
                when (val res = MusicProviderHub.pollNetEaseQR(session)) {
                    is MusicProviderHub.NetEaseQRPoll.Waiting -> qrStatus = "等待网易云 App 扫码…"
                    is MusicProviderHub.NetEaseQRPoll.Scanned -> qrStatus = "已扫码${res.nickname?.let { "（$it）" }.orEmpty()}，请在手机上确认登录"
                    is MusicProviderHub.NetEaseQRPoll.Expired -> {
                        qrStatus = "二维码已过期，正在刷新…"
                        qrRefreshTick++
                        return@LaunchedEffect
                    }
                    is MusicProviderHub.NetEaseQRPoll.Refused -> {
                        qrStatus = res.message
                        qrNeedWebFallback = true
                        return@LaunchedEffect
                    }
                    is MusicProviderHub.NetEaseQRPoll.Authorized -> {
                        completeLogin(res.cookie)
                        return@LaunchedEffect
                    }
                    is MusicProviderHub.NetEaseQRPoll.Failed -> qrStatus = res.message
                }
            }
        }
    }

    Dialog(onDismissRequest = onDismiss, properties = DialogProperties(usePlatformDefaultWidth = false)) {
        Column(
            Modifier
                .fillMaxWidth(0.95f)
                .heightIn(min = 420.dp, max = 720.dp)
                .clip(RoundedCornerShape(22.dp))
                .background(YMColors.card)
                .padding(16.dp),
            verticalArrangement = Arrangement.spacedBy(12.dp),
        ) {
            Row(Modifier.fillMaxWidth(), verticalAlignment = Alignment.CenterVertically) {
                Column(Modifier.weight(1f)) {
                    Text("登录 ${pref.kind.fullName}", fontSize = 17.sp, fontWeight = FontWeight.ExtraBold, color = YMColors.fg)
                    Text("本机直连上游，绝无任何中转服务端", fontSize = 11.5.sp, color = YMColors.secondary)
                }
                TextButton(onClick = onDismiss) { Text("关闭", color = YMColors.secondary) }
            }

            Row(horizontalArrangement = Arrangement.spacedBy(6.dp)) {
                modes.forEachIndexed { i, m ->
                    val on = i == modeIdx
                    Box(
                        Modifier
                            .clip(CircleShape)
                            .background(if (on) (if (YMColors.dark) Color.White else Color.Black) else YMColors.fill)
                            .clickable { modeIdx = i }
                            .padding(horizontal = 12.dp, vertical = 7.dp),
                    ) {
                        Text(m, fontSize = 12.sp, fontWeight = FontWeight.Bold, color = if (on) (if (YMColors.dark) Color.Black else Color.White) else YMColors.secondary)
                    }
                }
            }

            when (activeMode) {
                "手机号" -> {
                    Column(
                        Modifier
                            .fillMaxWidth()
                            .verticalScroll(rememberScrollState()),
                        verticalArrangement = Arrangement.spacedBy(12.dp),
                    ) {
                        if (isNetEase) {
                            Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                                listOf(0 to "短信验证码", 1 to "手机密码", 2 to "邮箱密码").forEach { (mIdx, label) ->
                                    val on = phoneAuthMode == mIdx
                                    Box(
                                        Modifier
                                            .clip(CircleShape)
                                            .background(if (on) (if (YMColors.dark) Color.White else Color.Black) else YMColors.fill)
                                            .clickable {
                                                phoneAuthMode = mIdx
                                                phoneMessage = null
                                                phoneNeedFallback = false
                                            }
                                            .padding(horizontal = 11.dp, vertical = 6.dp),
                                    ) {
                                        Text(label, fontSize = 12.sp, fontWeight = FontWeight.Bold, color = if (on) (if (YMColors.dark) Color.Black else Color.White) else YMColors.secondary)
                                    }
                                }
                            }
                        }

                        val isEmailMode = isNetEase && phoneAuthMode == 2
                        if (isEmailMode) {
                            OutlinedTextField(
                                value = emailAddress,
                                onValueChange = { emailAddress = it },
                                placeholder = { Text("请输入网易云邮箱（如 xxx@163.com）") },
                                singleLine = true,
                                keyboardOptions = KeyboardOptions(keyboardType = KeyboardType.Email),
                                modifier = Modifier.fillMaxWidth(),
                            )
                            OutlinedTextField(
                                value = phonePassword,
                                onValueChange = { phonePassword = it },
                                placeholder = { Text("请输入网易云邮箱密码") },
                                singleLine = true,
                                visualTransformation = PasswordVisualTransformation(),
                                modifier = Modifier.fillMaxWidth(),
                            )
                        } else {
                            Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.spacedBy(8.dp), verticalAlignment = Alignment.CenterVertically) {
                                OutlinedTextField(
                                    value = countryCode,
                                    onValueChange = { countryCode = it.filter(Char::isDigit).take(4) },
                                    prefix = { Text("+", color = YMColors.secondary) },
                                    singleLine = true,
                                    keyboardOptions = KeyboardOptions(keyboardType = KeyboardType.Number),
                                    modifier = Modifier.width(86.dp),
                                )
                                OutlinedTextField(
                                    value = phoneNumber,
                                    onValueChange = { phoneNumber = it },
                                    placeholder = { Text("请输入手机号") },
                                    singleLine = true,
                                    keyboardOptions = KeyboardOptions(keyboardType = KeyboardType.Phone),
                                    modifier = Modifier.weight(1f),
                                )
                            }

                            if (isQQ || isKugou || phoneAuthMode == 0) {
                                Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.spacedBy(8.dp), verticalAlignment = Alignment.CenterVertically) {
                                    OutlinedTextField(
                                        value = smsCode,
                                        onValueChange = { smsCode = it.filter(Char::isDigit).take(8) },
                                        placeholder = { Text("短信验证码") },
                                        singleLine = true,
                                        keyboardOptions = KeyboardOptions(keyboardType = KeyboardType.Number),
                                        modifier = Modifier.weight(1f),
                                    )
                                    val canSend = !smsSending && smsCooldown == 0 && phoneNumber.count(Char::isDigit) >= 6
                                    Box(
                                        Modifier
                                            .height(54.dp)
                                            .clip(RoundedCornerShape(12.dp))
                                            .background(YMColors.fill)
                                            .clickable(enabled = canSend) {
                                                scope.launch {
                                                    smsSending = true
                                                    phoneMessage = null
                                                    phoneNeedFallback = false
                                                    if (isQQ) {
                                                        when (val res = MusicProviderHub.sendQQSMSCode(phoneNumber, countryCode)) {
                                                            is MusicProviderHub.QQSMSResult.Sent -> {
                                                                phoneMessage = "验证码已发送，请查收短信"
                                                                smsCooldown = 60
                                                            }
                                                            is MusicProviderHub.QQSMSResult.CaptchaRequired -> {
                                                                phoneMessage = "QQ 音乐要求先完成安全滑块验证，验证后再重新点击「获取验证码」"
                                                                phoneNeedFallback = true
                                                                qqSecurityUrl = res.securityURL
                                                            }
                                                            is MusicProviderHub.QQSMSResult.Failed -> {
                                                                phoneMessage = res.message
                                                                phoneNeedFallback = true
                                                            }
                                                        }
                                                    } else if (isKugou) {
                                                        when (val res = MusicProviderHub.sendKugouSMSCode(phoneNumber, countryCode)) {
                                                            is MusicProviderHub.NetEaseSMSResult.Sent -> {
                                                                phoneMessage = "酷狗验证码已发送，请查收短信"
                                                                smsCooldown = 60
                                                            }
                                                            is MusicProviderHub.NetEaseSMSResult.Failed -> {
                                                                phoneMessage = res.message
                                                                phoneNeedFallback = true
                                                            }
                                                        }
                                                    } else {
                                                        when (val res = MusicProviderHub.sendNetEaseSMSCode(phoneNumber, countryCode)) {
                                                            is MusicProviderHub.NetEaseSMSResult.Sent -> {
                                                                phoneMessage = "验证码已发送，请查收短信"
                                                                smsCooldown = 60
                                                            }
                                                            is MusicProviderHub.NetEaseSMSResult.Failed -> {
                                                                phoneMessage = res.message
                                                                phoneNeedFallback = res.message.contains("限制") || res.message.contains("频繁") || res.message.contains("风险") || res.message.contains("验证")
                                                            }
                                                        }
                                                    }
                                                    smsSending = false
                                                }
                                            }
                                            .padding(horizontal = 14.dp),
                                        contentAlignment = Alignment.Center,
                                    ) {
                                        if (smsSending) {
                                            CircularProgressIndicator(Modifier.size(18.dp), color = YMColors.fg, strokeWidth = 2.dp)
                                        } else {
                                            Text(
                                                if (smsCooldown > 0) "${smsCooldown}s" else "获取验证码",
                                                fontSize = 13.sp,
                                                fontWeight = FontWeight.Bold,
                                                color = if (canSend) YMColors.fg else YMColors.secondary,
                                            )
                                        }
                                    }
                                }
                            } else {
                                OutlinedTextField(
                                    value = phonePassword,
                                    onValueChange = { phonePassword = it },
                                    placeholder = { Text("请输入网易云账号密码") },
                                    singleLine = true,
                                    visualTransformation = PasswordVisualTransformation(),
                                    modifier = Modifier.fillMaxWidth(),
                                )
                            }
                        }

                        phoneMessage?.takeIf { it.isNotBlank() }?.let { msg ->
                            Column(
                                Modifier
                                    .fillMaxWidth()
                                    .clip(RoundedCornerShape(12.dp))
                                    .background(YMColors.fill)
                                    .padding(12.dp),
                                verticalArrangement = Arrangement.spacedBy(8.dp),
                            ) {
                                Text(msg, fontSize = 12.5.sp, color = if (phoneNeedFallback) YMColors.accent else YMColors.fg)
                                if (phoneNeedFallback) {
                                    Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                                        val qrIdx = modes.indexOf("扫码")
                                        if (qrIdx >= 0) {
                                            Box(
                                                Modifier
                                                    .clip(CircleShape)
                                                    .background(if (YMColors.dark) Color.White else Color.Black)
                                                    .clickable { modeIdx = qrIdx }
                                                    .padding(horizontal = 12.dp, vertical = 6.dp),
                                            ) {
                                                Text(
                                                    if (isQQ) "切换 QQ/微信扫码" else if (isKugou) "切换酷狗/微信扫码" else "切换扫码登录",
                                                    fontSize = 11.5.sp,
                                                    fontWeight = FontWeight.Bold,
                                                    color = if (YMColors.dark) Color.Black else Color.White,
                                                )
                                            }
                                        }
                                        val webIdx = modes.indexOf("桌面网页")
                                        if (webIdx >= 0) {
                                            Box(
                                                Modifier
                                                    .clip(CircleShape)
                                                    .background(YMColors.card)
                                                    .clickable { modeIdx = webIdx }
                                                    .padding(horizontal = 12.dp, vertical = 6.dp),
                                            ) {
                                                Text("切换桌面网页", fontSize = 11.5.sp, fontWeight = FontWeight.SemiBold, color = YMColors.fg)
                                            }
                                        }
                                    }
                                }
                            }
                        }

                        val canSubmit = !phoneSubmitting && if (isEmailMode) {
                            emailAddress.contains("@") && phonePassword.isNotEmpty()
                        } else {
                            phoneNumber.count(Char::isDigit) >= 6 &&
                                (if (isNetEase && phoneAuthMode == 1) phonePassword.isNotEmpty() else smsCode.isNotBlank())
                        }
                        Box(
                            Modifier
                                .fillMaxWidth()
                                .clip(CircleShape)
                                .background(
                                    (if (YMColors.dark) Color.White else Color.Black).copy(alpha = if (canSubmit) 1f else 0.45f),
                                )
                                .clickable(enabled = canSubmit) {
                                    scope.launch {
                                        phoneSubmitting = true
                                        phoneMessage = null
                                        phoneNeedFallback = false
                                        if (isQQ) {
                                            when (val res = MusicProviderHub.loginQQByPhone(phoneNumber, countryCode, smsCode)) {
                                                is MusicProviderHub.QQPhoneLoginResult.Authorized -> {
                                                    completeLogin(res.cookie, res.nickname, res.avatarURL)
                                                }
                                                is MusicProviderHub.QQPhoneLoginResult.Failed -> {
                                                    phoneMessage = res.message
                                                    phoneNeedFallback = true
                                                }
                                            }
                                        } else if (isKugou) {
                                            when (val res = MusicProviderHub.loginKugouByPhone(phoneNumber, countryCode, smsCode)) {
                                                is MusicProviderHub.NetEasePhoneLoginResult.Authorized -> {
                                                    completeLogin(res.cookie, res.nickname, res.avatarURL)
                                                }
                                                is MusicProviderHub.NetEasePhoneLoginResult.RequiresWebOrQR -> {
                                                    phoneMessage = res.message
                                                    phoneNeedFallback = true
                                                }
                                                is MusicProviderHub.NetEasePhoneLoginResult.Failed -> {
                                                    phoneMessage = res.message
                                                    phoneNeedFallback = true
                                                }
                                            }
                                        } else {
                                            val res = if (isEmailMode) {
                                                MusicProviderHub.loginNetEaseByEmail(emailAddress, phonePassword)
                                            } else {
                                                MusicProviderHub.loginNetEaseByPhone(
                                                    phone = phoneNumber,
                                                    countryCode = countryCode,
                                                    captcha = if (phoneAuthMode == 0) smsCode else null,
                                                    password = if (phoneAuthMode == 1) phonePassword else null,
                                                )
                                            }
                                            when (res) {
                                                is MusicProviderHub.NetEasePhoneLoginResult.Authorized -> {
                                                    completeLogin(res.cookie, res.nickname, res.avatarURL)
                                                }
                                                is MusicProviderHub.NetEasePhoneLoginResult.RequiresWebOrQR -> {
                                                    phoneMessage = res.message
                                                    phoneNeedFallback = true
                                                }
                                                is MusicProviderHub.NetEasePhoneLoginResult.Failed -> {
                                                    phoneMessage = res.message
                                                    phoneNeedFallback = res.message.contains("风险") || res.message.contains("验证")
                                                }
                                            }
                                        }
                                        phoneSubmitting = false
                                    }
                                }
                                .padding(vertical = 13.dp),
                            contentAlignment = Alignment.Center,
                        ) {
                            if (phoneSubmitting) {
                                CircularProgressIndicator(Modifier.size(18.dp), color = if (YMColors.dark) Color.Black else Color.White, strokeWidth = 2.dp)
                            } else {
                                Text("立即登录", fontSize = 14.5.sp, fontWeight = FontWeight.Bold, color = if (YMColors.dark) Color.Black else Color.White)
                            }
                        }

                        Text(
                            when {
                                isQQ -> "本机直连 QQ 音乐官方短信登录接口（零中转）。若触发腾讯安全滑块，将打开官方验证页由你手动完成；也可直接使用「扫码」支持 QQ / 微信登录。"
                                isKugou -> "本机直连酷狗官方 Android v7 加密短信登录接口（零中转）。登录成功后自动启用无损直链与自动续期；也可一键切换「酷狗/微信扫码」。"
                                else -> "本机直连网易云 EAPI 接口，支持手机号验证码、手机密码与 163 邮箱密码登录，凭证不经过任何中转服务器。若触发风控滑块，可一键切换「扫码」或「桌面网页」。"
                            },
                            fontSize = 11.5.sp,
                            color = YMColors.secondary,
                            lineHeight = 16.sp,
                        )
                    }
                }

                "扫码" -> {
                    Column(Modifier.fillMaxWidth(), horizontalAlignment = Alignment.CenterHorizontally, verticalArrangement = Arrangement.spacedBy(12.dp)) {
                        if (isQQ) {
                            Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                                MusicProviderHub.QQQRKind.entries.forEach { k ->
                                    val on = qqQRKind == k
                                    Box(
                                        Modifier
                                            .clip(CircleShape)
                                            .background(if (on) (if (YMColors.dark) Color.White else Color.Black) else YMColors.fill)
                                            .clickable { if (qqQRKind != k) qqQRKind = k }
                                            .padding(horizontal = 14.dp, vertical = 6.dp),
                                    ) {
                                        Text(k.label, fontSize = 12.sp, fontWeight = FontWeight.Bold, color = if (on) (if (YMColors.dark) Color.Black else Color.White) else YMColors.secondary)
                                    }
                                }
                            }
                        } else if (isKugou) {
                            Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                                MusicProviderHub.KugouQRKind.entries.forEach { k ->
                                    val on = kugouQRKind == k
                                    Box(
                                        Modifier
                                            .clip(CircleShape)
                                            .background(if (on) (if (YMColors.dark) Color.White else Color.Black) else YMColors.fill)
                                            .clickable { if (kugouQRKind != k) kugouQRKind = k }
                                            .padding(horizontal = 14.dp, vertical = 6.dp),
                                    ) {
                                        Text(k.label, fontSize = 12.sp, fontWeight = FontWeight.Bold, color = if (on) (if (YMColors.dark) Color.Black else Color.White) else YMColors.secondary)
                                    }
                                }
                            }
                        }
                        Box(
                            Modifier.size(204.dp).clip(RoundedCornerShape(18.dp)).background(Color.White),
                            contentAlignment = Alignment.Center,
                        ) {
                            val qrBmp = remember(qrKey, qrBase64, qrText, qrRawBytes) {
                                val fromRaw = qrRawBytes?.let { bytes ->
                                    runCatching { BitmapFactory.decodeByteArray(bytes, 0, bytes.size)?.asImageBitmap() }.getOrNull()
                                }
                                val decoded = fromRaw ?: qrBase64?.let { b64 ->
                                    runCatching {
                                        val bytes = Base64.decode(b64, Base64.DEFAULT)
                                        BitmapFactory.decodeByteArray(bytes, 0, bytes.size)?.asImageBitmap()
                                    }.getOrNull()
                                }
                                decoded ?: if (qrText.isNotBlank()) LocalQrCode.encode(qrText) else null
                            }
                            if (qrBmp != null) {
                                Image(bitmap = qrBmp, contentDescription = "登录二维码", modifier = Modifier.size(186.dp))
                            } else {
                                CircularProgressIndicator(Modifier.size(24.dp), color = Color.Black, strokeWidth = 2.dp)
                            }
                        }
                        Text(
                            qrStatus,
                            fontSize = 13.5.sp,
                            fontWeight = FontWeight.SemiBold,
                            color = if (qrNeedWebFallback) YMColors.accent else YMColors.fg,
                            textAlign = TextAlign.Center,
                        )
                        if (qrNeedWebFallback) {
                            val webIdx = modes.indexOf("桌面网页")
                            if (webIdx >= 0) {
                                Box(
                                    Modifier
                                        .clip(CircleShape)
                                        .background(YMColors.accent)
                                        .clickable { modeIdx = webIdx }
                                        .padding(horizontal = 16.dp, vertical = 8.dp),
                                ) {
                                    Text("切换桌面网页登录", fontSize = 12.5.sp, fontWeight = FontWeight.Bold, color = Color.Black)
                                }
                            }
                        }
                        Text(
                            when {
                                isQQ && qqQRKind == MusicProviderHub.QQQRKind.QQ -> "用手机 QQ 扫一扫或截图相册扫码，确认后自动保存 QQ 音乐本机凭证。"
                                isQQ -> "用微信扫一扫或截图相册扫码，确认后自动保存 QQ 音乐本机凭证。"
                                isKugou && kugouQRKind == MusicProviderHub.KugouQRKind.WECHAT -> "用微信扫一扫或截图相册扫码，确认后自动保存酷狗本机凭证。"
                                isKugou -> "用酷狗音乐 App 扫一扫或截图相册扫码，确认后自动保存本机凭证。"
                                isQishui -> "用抖音或汽水音乐 App 扫一扫或截图相册扫码，确认后自动解锁完整搜索与个人歌单。"
                                else -> "用网易云音乐 App 扫一扫或截图相册扫码，确认后自动保存本机凭证。"
                            },
                            fontSize = 11.5.sp,
                            color = YMColors.secondary,
                            textAlign = TextAlign.Center,
                        )
                        Row(horizontalArrangement = Arrangement.spacedBy(10.dp)) {
                            TextButton(onClick = { qrRefreshTick++ }) { Text("刷新二维码", color = YMColors.accent) }
                            TextButton(onClick = {
                                scope.launch {
                                    if (isQQ) {
                                        qqQRSession?.let { s ->
                                            val res = MusicProviderHub.pollQQQR(s)
                                            if (res is MusicProviderHub.QQQRPoll.Authorized) completeLogin(res.cookie, res.nickname, res.avatarURL)
                                        }
                                    } else if (isQishui) {
                                        qishuiQRSession?.let { s ->
                                            when (val res = MusicProviderHub.pollQishuiQR(s)) {
                                                is MusicProviderHub.QishuiQRPoll.Authorized -> completeLogin(res.cookie, res.nickname, res.avatarURL)
                                                is MusicProviderHub.QishuiQRPoll.NeedWebFallback -> {
                                                    qrStatus = res.message
                                                    qrNeedWebFallback = true
                                                }
                                                is MusicProviderHub.QishuiQRPoll.Scanned -> qrStatus = "已扫码，请在抖音或汽水音乐 App 点击确认登录"
                                                is MusicProviderHub.QishuiQRPoll.Failed -> qrStatus = res.message
                                                else -> Unit
                                            }
                                        }
                                    } else if (isKugou && kugouWXSession != null) {
                                        kugouWXSession?.let { s ->
                                            val res = MusicProviderHub.pollKugouWeChatQR(s.uuid)
                                            if (res is MusicProviderHub.KugouQRPoll.Authorized) completeLogin(res.cookie, res.nickname, res.avatarURL)
                                        }
                                    } else if (isNetEase && neteaseQRSession != null) {
                                        neteaseQRSession?.let { s ->
                                            val res = MusicProviderHub.pollNetEaseQR(s)
                                            when (res) {
                                                is MusicProviderHub.NetEaseQRPoll.Authorized -> completeLogin(res.cookie)
                                                is MusicProviderHub.NetEaseQRPoll.Refused -> {
                                                    qrStatus = res.message
                                                    qrNeedWebFallback = true
                                                }
                                                else -> Unit
                                            }
                                        }
                                    } else if (qrKey.isNotBlank()) {
                                        if (isKugou) {
                                            val res = MusicProviderHub.pollKugouQR(qrKey)
                                            if (res is MusicProviderHub.KugouQRPoll.Authorized) completeLogin(res.cookie, res.nickname, res.avatarURL)
                                        } else {
                                            val res = MusicProviderHub.pollNetEaseQR(qrKey)
                                            if (res is MusicProviderHub.NetEaseQRPoll.Authorized) completeLogin(res.cookie)
                                        }
                                    }
                                }
                            }) { Text("我已确认登录", color = YMColors.fg, fontWeight = FontWeight.Bold) }
                        }
                    }
                }

                "桌面网页" -> {
                    val targetUrl = MusicWebLoginGuard.desktopLoginUrl(pref.kind)
                    val guideText = when (pref.kind) {
                        MusicSourceKind.NETEASE -> "桌面版网易云：支持手机号验证码 / 密码 / 扫码，登录完成后自动捕获凭证。"
                        MusicSourceKind.QQ -> "桌面版 QQ 音乐：点击右上角「登录」可用 QQ 账号密码或扫码（已拦截跳去 QQ / QQ音乐 App）。"
                        MusicSourceKind.KUGOU -> "桌面版酷狗：点击右上角「登录」可用手机号验证码或扫码（已拦截跳去酷狗 App）。"
                        MusicSourceKind.QISHUI -> "桌面版汽水音乐 / 抖音网页：支持抖音扫码或手机号登录，登录完成后自动捕获凭证。"
                        else -> "桌面版网页登录：登录完成后自动捕获凭证。"
                    }
                    LaunchedEffect(targetUrl) {
                        while (isActive && !webDelivered) {
                            delay(1500)
                            inspectWebCookies(manual = false)
                        }
                    }
                    Column(Modifier.fillMaxWidth(), verticalArrangement = Arrangement.spacedBy(8.dp)) {
                        Row(Modifier.fillMaxWidth(), verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(6.dp)) {
                            Box(
                                Modifier
                                    .weight(1f)
                                    .clip(CircleShape)
                                    .background(YMColors.fill)
                                    .padding(horizontal = 10.dp, vertical = 5.dp),
                            ) {
                                Text(
                                    webStatus,
                                    fontSize = 11.sp,
                                    fontWeight = FontWeight.SemiBold,
                                    color = if (webStatusAlert) YMColors.accent else YMColors.secondary,
                                    maxLines = 1,
                                    overflow = TextOverflow.Ellipsis,
                                )
                            }
                            Box(
                                Modifier
                                    .clip(CircleShape)
                                    .background(YMColors.fill)
                                    .clickable { webViewRef?.let { if (it.canGoBack()) it.goBack() } }
                                    .padding(horizontal = 8.dp, vertical = 5.dp),
                            ) { Text("返回", fontSize = 11.sp, color = YMColors.fg) }
                            Box(
                                Modifier
                                    .clip(CircleShape)
                                    .background(YMColors.fill)
                                    .clickable { webViewRef?.reload() }
                                    .padding(horizontal = 8.dp, vertical = 5.dp),
                            ) { Text("刷新", fontSize = 11.sp, color = YMColors.fg) }
                            Box(
                                Modifier
                                    .clip(CircleShape)
                                    .background(if (YMColors.dark) Color.White else Color.Black)
                                    .clickable { inspectWebCookies(manual = true) }
                                    .padding(horizontal = 9.dp, vertical = 5.dp),
                            ) { Text("读取凭证", fontSize = 11.sp, fontWeight = FontWeight.Bold, color = if (YMColors.dark) Color.Black else Color.White) }
                        }

                        Text(guideText, fontSize = 11.5.sp, color = YMColors.secondary, lineHeight = 16.sp)

                        Box(Modifier.fillMaxWidth().height(440.dp).clip(RoundedCornerShape(14.dp))) {
                            AndroidView(
                                factory = { ctx ->
                                    WebView(ctx).apply {
                                        settings.javaScriptEnabled = true
                                        settings.domStorageEnabled = true
                                        settings.userAgentString = MusicWebLoginGuard.DESKTOP_UA
                                        settings.useWideViewPort = true
                                        settings.loadWithOverviewMode = true
                                        settings.builtInZoomControls = true
                                        settings.displayZoomControls = false
                                        settings.setSupportMultipleWindows(true)
                                        settings.javaScriptCanOpenWindowsAutomatically = true
                                        CookieManager.getInstance().setAcceptCookie(true)
                                        CookieManager.getInstance().setAcceptThirdPartyCookies(this, true)
                                        webViewClient = object : WebViewClient() {
                                            override fun shouldOverrideUrlLoading(view: WebView?, request: WebResourceRequest?): Boolean {
                                                val urlStr = request?.url?.toString()
                                                if (MusicWebLoginGuard.shouldBlock(urlStr)) {
                                                    webStatus = "已拦截外部 App 跳转，请在桌面网页内登录"
                                                    webStatusAlert = true
                                                    return true
                                                }
                                                return false
                                            }

                                            @Deprecated("Deprecated in Java")
                                            override fun shouldOverrideUrlLoading(view: WebView?, url: String?): Boolean {
                                                if (MusicWebLoginGuard.shouldBlock(url)) {
                                                    webStatus = "已拦截外部 App 跳转，请在桌面网页内登录"
                                                    webStatusAlert = true
                                                    return true
                                                }
                                                return false
                                            }

                                            override fun onPageStarted(view: WebView?, url: String?, favicon: android.graphics.Bitmap?) {
                                                view?.evaluateJavascript(MusicWebLoginGuard.antiH5Script, null)
                                            }

                                            override fun onPageFinished(view: WebView?, url: String?) {
                                                view?.evaluateJavascript(MusicWebLoginGuard.antiH5Script, null)
                                                inspectWebCookies(manual = false)
                                            }
                                        }
                                        webChromeClient = object : WebChromeClient() {
                                            override fun onCreateWindow(
                                                view: WebView?,
                                                isDialog: Boolean,
                                                isUserGesture: Boolean,
                                                resultMsg: Message?,
                                            ): Boolean {
                                                val mainWeb = view ?: return false
                                                val transport = resultMsg?.obj as? WebView.WebViewTransport ?: return false
                                                val helper = WebView(mainWeb.context).apply {
                                                    webViewClient = object : WebViewClient() {
                                                        override fun shouldOverrideUrlLoading(v: WebView?, req: WebResourceRequest?): Boolean {
                                                            val u = req?.url?.toString()
                                                            if (!u.isNullOrBlank()) {
                                                                if (MusicWebLoginGuard.shouldBlock(u)) {
                                                                    webStatus = "已拦截外部 App 跳转，请在桌面网页内登录"
                                                                    webStatusAlert = true
                                                                } else {
                                                                    mainWeb.loadUrl(u)
                                                                }
                                                            }
                                                            v?.destroy()
                                                            return true
                                                        }
                                                    }
                                                }
                                                transport.webView = helper
                                                resultMsg.sendToTarget()
                                                return true
                                            }
                                        }
                                        webViewRef = this
                                        loadUrl(targetUrl)
                                    }
                                },
                                modifier = Modifier.fillMaxSize(),
                            )
                        }
                    }
                }

                else -> {
                    Column(verticalArrangement = Arrangement.spacedBy(10.dp)) {
                        Text("粘贴 ${pref.kind.fullName} Cookie（仅存本机）", fontSize = 12.sp, color = YMColors.secondary)
                        OutlinedTextField(
                            value = manualCookie,
                            onValueChange = { manualCookie = it },
                            placeholder = { Text("MUSIC_U=...;") },
                            maxLines = 5,
                            modifier = Modifier.fillMaxWidth(),
                        )
                        Box(
                            Modifier
                                .fillMaxWidth()
                                .clip(CircleShape)
                                .background(if (YMColors.dark) Color.White else Color.Black)
                                .clickable(enabled = manualCookie.isNotBlank()) { completeLogin(manualCookie) }
                                .padding(vertical = 12.dp),
                            contentAlignment = Alignment.Center,
                        ) {
                            Text("保存并验证", fontSize = 14.sp, fontWeight = FontWeight.Bold, color = if (YMColors.dark) Color.Black else Color.White)
                        }
                    }
                }
            }
        }
    }

    qqSecurityUrl?.let { secUrl ->
        Dialog(onDismissRequest = { qqSecurityUrl = null }, properties = DialogProperties(usePlatformDefaultWidth = false)) {
            Column(
                Modifier
                    .fillMaxWidth(0.94f)
                    .heightIn(min = 420.dp, max = 640.dp)
                    .clip(RoundedCornerShape(20.dp))
                    .background(YMColors.card)
                    .padding(14.dp),
                verticalArrangement = Arrangement.spacedBy(10.dp),
            ) {
                Row(Modifier.fillMaxWidth(), verticalAlignment = Alignment.CenterVertically) {
                    Column(Modifier.weight(1f)) {
                        Text("腾讯安全验证", fontSize = 16.sp, fontWeight = FontWeight.ExtraBold, color = YMColors.fg)
                        Text("完成滑块验证后关闭此页，再重新点击「获取验证码」", fontSize = 11.5.sp, color = YMColors.secondary)
                    }
                    TextButton(onClick = { qqSecurityUrl = null }) { Text("完成/关闭", color = YMColors.accent) }
                }
                Box(Modifier.fillMaxWidth().height(460.dp).clip(RoundedCornerShape(14.dp))) {
                    AndroidView(
                        factory = { ctx ->
                            WebView(ctx).apply {
                                settings.javaScriptEnabled = true
                                settings.domStorageEnabled = true
                                webViewClient = WebViewClient()
                                loadUrl(secUrl)
                            }
                        },
                        modifier = Modifier.fillMaxSize(),
                    )
                }
            }
        }
    }
}

