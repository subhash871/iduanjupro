package app.iduanju.ui.profile

import android.content.ContentValues
import android.content.Context
import android.graphics.Bitmap
import android.graphics.BitmapFactory
import android.os.Build
import android.os.Environment
import android.provider.MediaStore
import android.util.Base64
import androidx.compose.foundation.Image
import androidx.compose.foundation.background
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.OutlinedTextField
import androidx.compose.material3.Text
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.alpha
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.asImageBitmap
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.compose.ui.window.Dialog
import androidx.compose.ui.window.DialogProperties
import app.iduanju.IdjApp
import app.iduanju.plugin.PluginQrSession
import app.iduanju.plugin.PluginQrStatus
import app.iduanju.ui.components.*
import app.iduanju.ui.theme.IdjThemeColors
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext

/**
 * Universal login dialog for ANY idj1 plugin declaring `permissions.login: true`.
 * Supports pure-HTTP QR login (`authQrStart` / `authQrPoll`) and isolated WebView login (`loginUrl`).
 */
@Composable
fun PluginLoginDialog(
    pluginId: String,
    onDismiss: () -> Unit,
    onLoggedIn: (String) -> Unit = {},
) {
    val c = IdjThemeColors
    val ctx = LocalContext.current
    val ia = IdjApp.instance
    val accounts = ia.pluginAccounts
    val scope = rememberCoroutineScope()
    val pluginName = remember(pluginId) { ia.plugins.manifest(pluginId)?.name ?: "插件" }
    val musicKind = remember(pluginId) {
        val m = ia.plugins.manifest(pluginId)
        if (m?.type == app.iduanju.core.plugin.PluginType.music) app.iduanju.music.MusicSourceKind.fromPluginId(pluginId) else null
    }
    if (musicKind != null) {
        app.iduanju.music.MusicSourceLoginDialog(
            pluginId = pluginId,
            kind = musicKind,
            onDismiss = onDismiss,
            onSuccess = { msg ->
                onLoggedIn(msg)
                onDismiss()
            },
        )
        return
    }
    val supportsQr = remember(pluginId) { accounts.supportsQrLogin(pluginId) }
    val webUrl = remember(pluginId) { accounts.loginUrl(pluginId) }

    var qrBitmap by remember { mutableStateOf<Bitmap?>(null) }
    var statusText by remember { mutableStateOf("正在获取登录二维码…") }
    var expired by remember { mutableStateOf(false) }
    var loading by remember { mutableStateOf(false) }
    var errorText by remember { mutableStateOf<String?>(null) }
    var generation by remember { mutableIntStateOf(0) }
    var useManualCookie by remember { mutableStateOf(!supportsQr) }
    var manualCookie by remember { mutableStateOf("") }
    var savingCookie by remember { mutableStateOf(false) }

    fun launchWebLogin() {
        val url = webUrl ?: return
        val extraUrls = ia.plugins.authorizedCookieProbeUrls(pluginId)
        scope.launch {
            val ok = withContext(Dispatchers.IO) {
                SiteVerifyHost.requestUserVerificationBlocking(
                    title = "$pluginName 登录",
                    url = url,
                    extraCookieUrls = extraUrls,
                    onSyncedPerUrl = { perUrl, ua ->
                        ia.plugins.importWebCookies(pluginId, url, "", ua, perUrlCookies = perUrl)
                    },
                ) { rawCookies, ua ->
                    ia.plugins.importWebCookies(pluginId, url, rawCookies, ua)
                }
            }
            if (ok) {
                val prof = accounts.refreshProfile(pluginId, pullAfter = true)
                if (prof != null) {
                    onLoggedIn(prof.nickname)
                    onDismiss()
                } else {
                    GlassToast.show("未检测到有效登录态，请确认在网页完成登录后再点击「完成」")
                    if (!supportsQr) onDismiss()
                }
            } else if (!supportsQr) {
                onDismiss()
            }
        }
    }

    fun submitManualCookie() {
        val raw = manualCookie.trim()
        if (raw.isEmpty() || savingCookie) return
        savingCookie = true
        scope.launch {
            val count = withContext(Dispatchers.IO) { ia.plugins.importManualCookies(pluginId, raw) }
            if (count <= 0) {
                savingCookie = false
                errorText = "未解析出有效 Cookie，请检查格式"
                return@launch
            }
            val prof = accounts.refreshProfile(pluginId, pullAfter = true)
            if (prof == null) {
                accounts.setFallbackProfile(pluginId, "$pluginName（已导入会话）", subtitle = "已导入 $count 条 Cookie")
            }
            savingCookie = false
            onLoggedIn(prof?.nickname ?: pluginName)
            onDismiss()
        }
    }

    LaunchedEffect(pluginId, generation, supportsQr, useManualCookie) {
        if (!supportsQr || useManualCookie) return@LaunchedEffect
        loading = true
        expired = false
        errorText = null
        statusText = "正在获取登录二维码…"
        qrBitmap = null
        val session: PluginQrSession = try {
            accounts.startQrLogin(pluginId)
        } catch (e: Exception) {
            loading = false
            errorText = e.message ?: "获取二维码失败"
            return@LaunchedEffect
        }
        qrBitmap = session.qrImageBase64?.let { decodeBase64Bitmap(it) }
            ?: session.qrUrl?.let { app.iduanju.music.LocalQrCode.encodeBitmap(it, 384) }
        loading = false
        statusText = "请扫码并在手机上确认登录"
        val deadline = System.currentTimeMillis() + session.expiresIn * 1000L
        while (System.currentTimeMillis() < deadline) {
            delay(2000L)
            when (val st = accounts.pollQrLogin(session)) {
                is PluginQrStatus.Waiting -> statusText = "请扫码并在手机上确认登录"
                is PluginQrStatus.Scanned -> statusText = "已扫码，请在手机上点击确认…"
                is PluginQrStatus.Confirmed -> {
                    statusText = "登录成功，正在同步账号信息…"
                    val prof = accounts.refreshProfile(pluginId, pullAfter = true)
                    onLoggedIn(prof?.nickname ?: pluginName)
                    onDismiss()
                    return@LaunchedEffect
                }
                is PluginQrStatus.Expired -> {
                    expired = true
                    statusText = "二维码已过期，请点击刷新"
                    return@LaunchedEffect
                }
                is PluginQrStatus.Failed -> statusText = st.message
            }
        }
        expired = true
        statusText = "二维码已过期，请点击刷新"
    }

    Dialog(onDismissRequest = onDismiss, properties = DialogProperties(usePlatformDefaultWidth = false)) {
        Column(
            Modifier
                .padding(horizontal = 24.dp)
                .widthIn(max = 380.dp)
                .fillMaxWidth()
                .glassSurface(RoundedCornerShape(24.dp), shadowRadius = 24.dp, fallbackAlpha = 2.4f)
                .padding(22.dp),
            horizontalAlignment = Alignment.CenterHorizontally,
            verticalArrangement = Arrangement.spacedBy(14.dp),
        ) {
            Text("$pluginName 登录", color = c.text, fontSize = 19.sp, fontWeight = FontWeight.Bold)
            Text(
                if (useManualCookie) "粘贴浏览器 Cookie 或打开网页登录" else "使用对应官方 App 扫码确认",
                color = c.secondary,
                fontSize = 13.sp,
            )

            if (useManualCookie) {
                OutlinedTextField(
                    value = manualCookie,
                    onValueChange = { manualCookie = it; errorText = null },
                    placeholder = { Text("粘贴 key1=val1; key2=val2 或 JSON Cookie…") },
                    maxLines = 5,
                    modifier = Modifier.fillMaxWidth(),
                )
                if (errorText != null) {
                    Text(errorText!!, color = c.danger, fontSize = 12.sp, textAlign = TextAlign.Center)
                }
                Row(horizontalArrangement = Arrangement.spacedBy(10.dp)) {
                    GlassButton(
                        if (savingCookie) "校验中…" else "保存 Cookie",
                        size = ButtonSize.Small,
                        enabled = !savingCookie && manualCookie.isNotBlank(),
                        onClick = { submitManualCookie() },
                    )
                    if (webUrl != null) {
                        GlassButton("打开网页登录", tone = ButtonTone.Glass, size = ButtonSize.Small) { launchWebLogin() }
                    }
                    GlassButton("关闭", tone = ButtonTone.Glass, size = ButtonSize.Small, onClick = onDismiss)
                }
                if (supportsQr) {
                    GlassTextButton("改用扫码登录", color = c.accent, fontSize = 13.sp) {
                        errorText = null
                        useManualCookie = false
                    }
                }
            } else {
                Box(
                    Modifier
                        .size(220.dp)
                        .clip(RoundedCornerShape(18.dp))
                        .background(Color.White),
                    contentAlignment = Alignment.Center,
                ) {
                    val bmp = qrBitmap
                    if (bmp != null) {
                        Image(
                            bitmap = bmp.asImageBitmap(),
                            contentDescription = "登录二维码",
                            modifier = Modifier.size(196.dp).alpha(if (expired) 0.25f else 1f),
                            contentScale = ContentScale.Fit,
                        )
                    } else if (loading) {
                        GlassSpinner(size = 28.dp)
                    }
                    if (expired) {
                        GlassButton("刷新二维码", size = ButtonSize.Small) { generation++ }
                    }
                }

                Text(
                    errorText ?: statusText,
                    color = if (errorText != null) c.danger else c.secondary,
                    fontSize = 13.sp,
                    textAlign = TextAlign.Center,
                )

                Row(horizontalArrangement = Arrangement.spacedBy(10.dp)) {
                    val bmp = qrBitmap
                    if (bmp != null && !expired) {
                        GlassButton("保存相册", tone = ButtonTone.Glass, size = ButtonSize.Small) {
                            val saved = saveBitmapToGallery(ctx, bmp, "idj_${pluginId.substringAfterLast('.')}_qr")
                            GlassToast.show(if (saved) "二维码已保存到相册" else "保存失败")
                        }
                    }
                    GlassButton("刷新", tone = ButtonTone.Glass, size = ButtonSize.Small, enabled = !loading) { generation++ }
                    GlassButton("关闭", tone = ButtonTone.Glass, size = ButtonSize.Small, onClick = onDismiss)
                }

                Row(horizontalArrangement = Arrangement.spacedBy(14.dp)) {
                    if (webUrl != null) {
                        GlassTextButton("改用网页登录", color = c.accent, fontSize = 13.sp) { launchWebLogin() }
                    }
                    GlassTextButton("手动导入 Cookie", color = c.secondary, fontSize = 13.sp) {
                        errorText = null
                        useManualCookie = true
                    }
                }
            }

            Text(
                "登录会话仅保存在本插件独立容器内，用于云端历史与收藏同步。",
                color = c.tertiary,
                fontSize = 11.sp,
                textAlign = TextAlign.Center,
            )
        }
    }
}

private fun decodeBase64Bitmap(b64: String): Bitmap? = runCatching {
    val bytes = Base64.decode(b64, Base64.DEFAULT)
    BitmapFactory.decodeByteArray(bytes, 0, bytes.size)
}.getOrNull()

private fun saveBitmapToGallery(ctx: Context, bmp: Bitmap, baseName: String): Boolean = runCatching {
    val fileName = "${baseName}_${System.currentTimeMillis()}.png"
    val values = ContentValues().apply {
        put(MediaStore.Images.Media.DISPLAY_NAME, fileName)
        put(MediaStore.Images.Media.MIME_TYPE, "image/png")
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
            put(MediaStore.Images.Media.RELATIVE_PATH, Environment.DIRECTORY_PICTURES + "/iDuanJu")
        }
    }
    val uri = ctx.contentResolver.insert(MediaStore.Images.Media.EXTERNAL_CONTENT_URI, values) ?: return false
    ctx.contentResolver.openOutputStream(uri)?.use { out ->
        bmp.compress(Bitmap.CompressFormat.PNG, 100, out)
    } ?: return false
    true
}.getOrDefault(false)
