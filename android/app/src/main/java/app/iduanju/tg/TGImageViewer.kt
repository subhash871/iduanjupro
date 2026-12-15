package app.iduanju.tg

import android.content.ContentValues
import android.content.Context
import android.os.Build
import android.os.Environment
import android.provider.MediaStore
import androidx.compose.animation.AnimatedVisibility
import androidx.compose.animation.fadeIn
import androidx.compose.animation.fadeOut
import androidx.compose.foundation.background
import androidx.compose.foundation.gestures.awaitEachGesture
import androidx.compose.foundation.gestures.awaitFirstDown
import androidx.compose.foundation.gestures.calculatePan
import androidx.compose.foundation.gestures.calculateZoom
import androidx.compose.foundation.gestures.detectTapGestures
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.pager.HorizontalPager
import androidx.compose.foundation.pager.rememberPagerState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.outlined.Download
import androidx.compose.material.icons.rounded.Close
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.Text
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.input.pointer.positionChanged
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.layout.onSizeChanged
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.IntSize
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.compose.ui.window.Dialog
import androidx.compose.ui.window.DialogProperties
import app.iduanju.IdjApp
import app.iduanju.core.tg.TDFileRef
import app.iduanju.core.tg.TGClient
import app.iduanju.core.tg.TGMedia
import app.iduanju.core.tg.TGPost
import app.iduanju.ui.components.GlassSpinner
import app.iduanju.ui.components.GlassToast
import coil.compose.AsyncImage
import coil.compose.AsyncImagePainter
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext
import okhttp3.OkHttpClient
import okhttp3.Request
import java.io.File
import java.util.concurrent.TimeUnit

@Immutable
data class TGImageViewerState(
    val urls: List<String>,
    val initialIndex: Int = 0,
    val title: String = "",
)

internal fun tgPhotoViewerFor(post: TGPost, tappedMediaIndex: Int, title: String = ""): TGImageViewerState? {
    val photoIndices = post.media.indices.filter { post.media[it].kind == TGMedia.Kind.photo && post.media[it].thumb.isNotEmpty() }
    if (photoIndices.isEmpty()) return null
    val initial = photoIndices.indexOf(tappedMediaIndex).coerceAtLeast(0)
    return TGImageViewerState(
        urls = photoIndices.map { post.media[it].thumb },
        initialIndex = initial,
        title = title.ifBlank { "@${post.channel}" },
    )
}

/**
 * Fullscreen in-app Telegram photo gallery with swipeable HorizontalPager,
 * multi-touch pinch-to-zoom, double-tap zoom, Coil (`tdfile://` + HTTPS), and MediaStore save.
 */
@Composable
fun TGImageViewerDialog(
    state: TGImageViewerState,
    onDismiss: () -> Unit,
) {
    if (state.urls.isEmpty()) return
    val ctx = LocalContext.current
    val scope = rememberCoroutineScope()
    val startPage = state.initialIndex.coerceIn(0, state.urls.size - 1)
    val pagerState = rememberPagerState(initialPage = startPage) { state.urls.size }
    var showChrome by remember { mutableStateOf(true) }
    var saving by remember { mutableStateOf(false) }

    Dialog(
        onDismissRequest = onDismiss,
        properties = DialogProperties(
            usePlatformDefaultWidth = false,
            decorFitsSystemWindows = false,
        ),
    ) {
        Box(
            Modifier
                .fillMaxSize()
                .background(Color.Black.copy(alpha = 0.96f)),
        ) {
            HorizontalPager(
                state = pagerState,
                modifier = Modifier.fillMaxSize(),
            ) { page ->
                ZoomablePhotoPage(
                    url = state.urls[page],
                    isCurrentPage = pagerState.currentPage == page,
                    onToggleChrome = { showChrome = !showChrome },
                )
            }

            AnimatedVisibility(
                visible = showChrome,
                enter = fadeIn(),
                exit = fadeOut(),
                modifier = Modifier.align(Alignment.TopCenter),
            ) {
                Row(
                    Modifier
                        .fillMaxWidth()
                        .statusBarsPadding()
                        .padding(horizontal = 12.dp, vertical = 10.dp),
                    verticalAlignment = Alignment.CenterVertically,
                ) {
                    IconButton(
                        onClick = onDismiss,
                        modifier = Modifier
                            .size(40.dp)
                            .clip(CircleShape)
                            .background(Color.Black.copy(alpha = 0.52f)),
                    ) {
                        Icon(Icons.Rounded.Close, contentDescription = "关闭", tint = Color.White)
                    }
                    Column(
                        Modifier
                            .weight(1f)
                            .padding(horizontal = 12.dp),
                        horizontalAlignment = Alignment.CenterHorizontally,
                    ) {
                        if (state.urls.size > 1) {
                            Text(
                                "${pagerState.currentPage + 1} / ${state.urls.size}",
                                color = Color.White,
                                fontSize = 15.sp,
                                fontWeight = FontWeight.SemiBold,
                            )
                        } else if (state.title.isNotBlank()) {
                            Text(
                                state.title,
                                color = Color.White,
                                fontSize = 15.sp,
                                fontWeight = FontWeight.SemiBold,
                                maxLines = 1,
                                overflow = TextOverflow.Ellipsis,
                            )
                        }
                    }
                    IconButton(
                        enabled = !saving,
                        onClick = {
                            val targetUrl = state.urls.getOrNull(pagerState.currentPage) ?: return@IconButton
                            scope.launch {
                                saving = true
                                val err = saveTelegramPhotoToGallery(ctx, targetUrl)
                                saving = false
                                if (err == null) {
                                    GlassToast.show("已保存到相册")
                                } else {
                                    GlassToast.show("保存失败：$err")
                                }
                            }
                        },
                        modifier = Modifier
                            .size(40.dp)
                            .clip(CircleShape)
                            .background(Color.Black.copy(alpha = 0.52f)),
                    ) {
                        if (saving) {
                            GlassSpinner(size = 18.dp)
                        } else {
                            Icon(Icons.Outlined.Download, contentDescription = "保存图片", tint = Color.White)
                        }
                    }
                }
            }
        }
    }
}

@Composable
private fun ZoomablePhotoPage(
    url: String,
    isCurrentPage: Boolean,
    onToggleChrome: () -> Unit,
) {
    var scale by remember(url) { mutableFloatStateOf(1f) }
    var offset by remember(url) { mutableStateOf(Offset.Zero) }
    var containerSize by remember { mutableStateOf(IntSize.Zero) }
    var painterState by remember(url) { mutableStateOf<AsyncImagePainter.State>(AsyncImagePainter.State.Empty) }

    LaunchedEffect(isCurrentPage) {
        if (!isCurrentPage) {
            scale = 1f
            offset = Offset.Zero
        }
    }

    Box(
        Modifier
            .fillMaxSize()
            .onSizeChanged { containerSize = it }
            .pointerInput(url) {
                detectTapGestures(
                    onDoubleTap = { tap ->
                        if (scale > 1.05f) {
                            scale = 1f
                            offset = Offset.Zero
                        } else {
                            val nextScale = 2.5f
                            val cx = containerSize.width / 2f
                            val cy = containerSize.height / 2f
                            val raw = Offset((cx - tap.x) * (nextScale - 1f), (cy - tap.y) * (nextScale - 1f))
                            scale = nextScale
                            offset = clampZoomOffset(raw, nextScale, containerSize)
                        }
                    },
                    onTap = { onToggleChrome() },
                )
            }
            .pointerInput(url) {
                awaitEachGesture {
                    awaitFirstDown(requireUnconsumed = false)
                    do {
                        val event = awaitPointerEvent()
                        val pressedCount = event.changes.count { it.pressed }
                        if (pressedCount >= 2 || scale > 1.02f) {
                            val zoomChange = event.calculateZoom()
                            val panChange = event.calculatePan()
                            if (zoomChange != 1f || panChange != Offset.Zero) {
                                val nextScale = (scale * zoomChange).coerceIn(1f, 5f)
                                if (nextScale <= 1.01f) {
                                    scale = 1f
                                    offset = Offset.Zero
                                } else {
                                    scale = nextScale
                                    offset = clampZoomOffset(offset + panChange, nextScale, containerSize)
                                }
                                event.changes.forEach { if (it.positionChanged()) it.consume() }
                            }
                        }
                    } while (event.changes.any { it.pressed })
                }
            },
        contentAlignment = Alignment.Center,
    ) {
        AsyncImage(
            model = url,
            contentDescription = "图片",
            contentScale = ContentScale.Fit,
            onState = { painterState = it },
            modifier = Modifier
                .fillMaxSize()
                .graphicsLayer {
                    scaleX = scale
                    scaleY = scale
                    translationX = offset.x
                    translationY = offset.y
                },
        )
        when (painterState) {
            is AsyncImagePainter.State.Loading -> GlassSpinner(size = 28.dp)
            is AsyncImagePainter.State.Error -> Text("图片加载失败", color = Color.White.copy(alpha = 0.72f), fontSize = 14.sp)
            else -> {}
        }
    }
}

private fun clampZoomOffset(raw: Offset, scale: Float, size: IntSize): Offset {
    if (size.width <= 0 || size.height <= 0 || scale <= 1f) return Offset.Zero
    val maxX = (size.width * (scale - 1f)) / 2f
    val maxY = (size.height * (scale - 1f)) / 2f
    return Offset(
        x = raw.x.coerceIn(-maxX, maxX),
        y = raw.y.coerceIn(-maxY, maxY),
    )
}

private val photoSaveHttp by lazy {
    OkHttpClient.Builder().callTimeout(25, TimeUnit.SECONDS).build()
}

private suspend fun saveTelegramPhotoToGallery(ctx: Context, url: String): String? = withContext(Dispatchers.IO) {
    runCatching {
        val bytesAndMime: Pair<ByteArray, String> = if (url.startsWith("${TDFileRef.SCHEME}://", ignoreCase = true)) {
            val f: File = IdjApp.instance.tdlib.file(url, userDownload = true)
            val bytes = f.readBytes()
            bytes to detectImageMime(bytes, f.name)
        } else {
            val req = Request.Builder().url(url).header("User-Agent", TGClient.UA).build()
            photoSaveHttp.newCall(req).execute().use { resp ->
                if (resp.code !in 200..299) throw IllegalStateException("HTTP ${resp.code}")
                val body = resp.body?.bytes() ?: throw IllegalStateException("空响应")
                val headerMime = resp.header("Content-Type")?.substringBefore(';')?.trim().orEmpty()
                val mime = if (headerMime.startsWith("image/")) headerMime else detectImageMime(body, url)
                body to mime
            }
        }
        val (bytes, mime) = bytesAndMime
        val ext = when (mime) {
            "image/png" -> "png"
            "image/webp" -> "webp"
            else -> "jpg"
        }
        val fileName = "tg_${System.currentTimeMillis()}.$ext"
        val resolver = ctx.contentResolver
        val values = ContentValues().apply {
            put(MediaStore.Images.Media.DISPLAY_NAME, fileName)
            put(MediaStore.Images.Media.MIME_TYPE, mime)
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
                put(MediaStore.Images.Media.RELATIVE_PATH, "${Environment.DIRECTORY_PICTURES}/iDuanJu")
                put(MediaStore.Images.Media.IS_PENDING, 1)
            }
        }
        val uri = resolver.insert(MediaStore.Images.Media.EXTERNAL_CONTENT_URI, values)
            ?: throw IllegalStateException("无法创建媒体文件")
        try {
            resolver.openOutputStream(uri)?.use { out -> out.write(bytes) }
                ?: throw IllegalStateException("无法写入媒体文件")
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
                val done = ContentValues().apply { put(MediaStore.Images.Media.IS_PENDING, 0) }
                resolver.update(uri, done, null, null)
            }
        } catch (t: Throwable) {
            runCatching { resolver.delete(uri, null, null) }
            throw t
        }
        null
    }.getOrElse { it.message ?: "未知错误" }
}

private fun detectImageMime(bytes: ByteArray, nameHint: String): String {
    if (bytes.size >= 8 && bytes[0] == 0x89.toByte() && bytes[1] == 0x50.toByte() && bytes[2] == 0x4E.toByte()) {
        return "image/png"
    }
    if (bytes.size >= 12 && bytes[0] == 'R'.code.toByte() && bytes[1] == 'I'.code.toByte() &&
        bytes[8] == 'W'.code.toByte() && bytes[9] == 'E'.code.toByte()
    ) {
        return "image/webp"
    }
    val lower = nameHint.lowercase()
    return when {
        lower.endsWith(".png") -> "image/png"
        lower.endsWith(".webp") -> "image/webp"
        else -> "image/jpeg"
    }
}
