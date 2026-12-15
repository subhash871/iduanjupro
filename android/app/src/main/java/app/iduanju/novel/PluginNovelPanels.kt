package app.iduanju.novel

import android.content.Context
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.horizontalScroll
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.rounded.Pause
import androidx.compose.material.icons.rounded.PlayArrow
import androidx.compose.material3.Icon
import androidx.compose.material3.Text
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.media3.common.MediaItem
import androidx.media3.common.Player
import androidx.media3.datasource.DefaultHttpDataSource
import androidx.media3.exoplayer.ExoPlayer
import androidx.media3.exoplayer.source.DefaultMediaSourceFactory
import app.iduanju.core.plugin.PluginNovelBridge
import app.iduanju.core.plugin.PluginNovelReview
import app.iduanju.core.util.ProviderException
import app.iduanju.music.AppAudioArbiter
import app.iduanju.ui.components.*
import app.iduanju.ui.theme.IdjThemeColors
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.Job
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext

/**
 * idj1 小说插件的只读评论抽屉（SPEC_ZH §6.6）：段评与书评都是只读，不发评、不点赞。
 * 插件运行时只在 IO 线程按需解析，避免阻塞组合期主线程。
 */
@Composable
internal fun PluginNovelCommentsSheet(
    pluginId: String,
    capabilities: Set<String>,
    bookId: String,
    chapterId: String,
    bookTitle: String,
    chapterTitle: String,
    onDismiss: () -> Unit,
) {
    val c = IdjThemeColors
    val scope = rememberCoroutineScope()
    val hasPara = "paragraphComments" in capabilities
    val hasReviews = "reviews" in capabilities
    var tab by remember { mutableIntStateOf(if (hasPara) 0 else 1) }
    var paragraphs by remember { mutableStateOf<List<Triple<Int, String, Int>>>(emptyList()) }
    var paragraphsKey by remember { mutableStateOf("") }
    var selectedPara by remember { mutableStateOf(0) }
    var paraComments by remember { mutableStateOf<List<PluginNovelReview>>(emptyList()) }
    var reviews by remember { mutableStateOf<List<PluginNovelReview>>(emptyList()) }
    var busy by remember { mutableStateOf(true) }
    var error by remember { mutableStateOf<String?>(null) }

    fun message(e: Exception) = (e as? ProviderException)?.message ?: e.message ?: "加载失败"

    LaunchedEffect(pluginId, bookId, chapterId, tab) {
        busy = true
        error = null
        try {
            val plugin = withContext(Dispatchers.IO) { PluginNovelBridge.of(pluginId) }
                ?: throw ProviderException.upstream("插件未启用")
            if (tab == 0) {
                val pKey = "$pluginId|$bookId|$chapterId"
                if (paragraphsKey != pKey || paragraphs.isEmpty()) {
                    val content = withContext(Dispatchers.IO) { plugin.content(bookId, chapterId) }
                    paragraphs = content.paragraphs.mapIndexed { i, text ->
                        Triple(
                            content.paragraphIndices.getOrElse(i) { i },
                            text,
                            content.commentCounts.getOrElse(i) { 0 },
                        )
                    }
                    paragraphsKey = pKey
                    selectedPara = paragraphs.firstOrNull { it.third > 0 }?.first
                        ?: paragraphs.firstOrNull()?.first ?: 0
                }
                paraComments = withContext(Dispatchers.IO) {
                    plugin.paragraphComments(bookId, chapterId, selectedPara)
                }
            } else {
                reviews = withContext(Dispatchers.IO) { plugin.reviews(bookId, 1) }
            }
        } catch (e: Exception) {
            error = message(e)
        } finally {
            busy = false
        }
    }

    fun selectPara(index: Int) {
        if (busy) return
        selectedPara = index
        scope.launch {
            busy = true
            error = null
            try {
                val plugin = withContext(Dispatchers.IO) { PluginNovelBridge.of(pluginId) }
                    ?: throw ProviderException.upstream("插件未启用")
                paraComments = withContext(Dispatchers.IO) { plugin.paragraphComments(bookId, chapterId, index) }
            } catch (e: Exception) {
                error = message(e)
            } finally {
                busy = false
            }
        }
    }

    GlassBottomSheet(onDismiss, title = "只读评论 · $bookTitle", contentPadding = PaddingValues(horizontal = 16.dp)) {
        Column(Modifier.height(440.dp), verticalArrangement = Arrangement.spacedBy(10.dp)) {
            Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                if (hasPara) {
                    ToneChip("段评", tab == 0, small = true) { if (tab != 0) { tab = 0; paraComments = emptyList() } }
                }
                if (hasReviews) {
                    ToneChip("书评", tab == 1, small = true) { if (tab != 1) { tab = 1; reviews = emptyList() } }
                }
                Spacer(Modifier.weight(1f))
                Text("只读", color = c.tertiary, fontSize = 11.sp)
            }
            Text(chapterTitle, color = c.secondary, fontSize = 12.sp, maxLines = 1, overflow = TextOverflow.Ellipsis)
            if (busy) GlassLoadingBar(Modifier.padding(vertical = 8.dp))
            error?.let { Text(it, color = c.danger, fontSize = 13.sp) }
            if (tab == 0) {
                val withComments = paragraphs.filter { it.third > 0 }
                Row(
                    Modifier.horizontalScroll(rememberScrollState()),
                    horizontalArrangement = Arrangement.spacedBy(8.dp),
                ) {
                    for ((idx, _, count) in (if (withComments.isEmpty()) paragraphs.take(24) else withComments)) {
                        ToneChip(
                            if (count > 0) "第${idx + 1}段 ($count)" else "第${idx + 1}段",
                            selectedPara == idx,
                            small = true,
                        ) {
                            selectPara(idx)
                        }
                    }
                }
                paragraphs.firstOrNull { it.first == selectedPara }?.let { (_, text, _) ->
                    Text(
                        text,
                        color = c.secondary,
                        fontSize = 13.sp,
                        lineHeight = 19.sp,
                        maxLines = 3,
                        overflow = TextOverflow.Ellipsis,
                        modifier = Modifier
                            .fillMaxWidth()
                            .clip(RoundedCornerShape(12.dp))
                            .background(c.card)
                            .padding(10.dp),
                    )
                }
                LazyColumn(Modifier.fillMaxWidth().weight(1f), verticalArrangement = Arrangement.spacedBy(10.dp)) {
                    items(paraComments, key = { it.id }) { row -> CommentRow(row) }
                    if (!busy && paraComments.isEmpty() && error == null) {
                        item { Text("这一段还没有段评", color = c.tertiary, fontSize = 12.sp) }
                    }
                }
            } else {
                LazyColumn(Modifier.fillMaxWidth().weight(1f), verticalArrangement = Arrangement.spacedBy(10.dp)) {
                    items(reviews, key = { it.id }) { row -> CommentRow(row) }
                    if (!busy && reviews.isEmpty() && error == null) {
                        item { Text("还没有书评", color = c.tertiary, fontSize = 12.sp) }
                    }
                }
            }
        }
    }
}

@Composable
private fun CommentRow(row: PluginNovelReview) {
    val c = IdjThemeColors
    Column(verticalArrangement = Arrangement.spacedBy(3.dp)) {
        Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(6.dp)) {
            Text(row.author.ifEmpty { "匿名" }, color = c.text, fontSize = 12.5.sp, fontWeight = FontWeight.SemiBold)
            row.rating?.let { Text(String.format("%.1f", it), color = c.tertiary, fontSize = 11.sp) }
            Spacer(Modifier.weight(1f))
            if (row.likes > 0) Text("${row.likes} 赞", color = c.tertiary, fontSize = 10.5.sp)
        }
        Text(row.content, color = c.secondary, fontSize = 12.5.sp, lineHeight = 18.sp)
    }
}

/**
 * 听书播放器状态容器：生命周期挂在阅读器顶层（不随底部菜单收起销毁），同时支持 Progressive 与 HLS 流。
 */
@Stable
internal class PluginNovelAudioState(private val appContext: Context) {
    var playing by mutableStateOf(false); private set
    var busy by mutableStateOf(false); private set
    var error by mutableStateOf<String?>(null); private set
    var tones by mutableStateOf<List<Pair<String, String>>>(emptyList()); private set
    var duration by mutableLongStateOf(0L); private set
    var position by mutableLongStateOf(0L); private set
    var loadedKey by mutableStateOf(""); private set

    private var player: ExoPlayer? = null
    private var loadJob: Job? = null
    private var loadGen = 0

    private fun ensurePlayer(): ExoPlayer {
        player?.let { return it }
        return ExoPlayer.Builder(appContext).build().apply {
            addListener(object : Player.Listener {
                override fun onIsPlayingChanged(isPlaying: Boolean) {
                    playing = isPlaying
                    if (isPlaying) AppAudioArbiter.claim(AppAudioArbiter.Owner.NOVEL_AUDIO)
                    else AppAudioArbiter.release(AppAudioArbiter.Owner.NOVEL_AUDIO)
                }

                override fun onPlaybackStateChanged(state: Int) {
                    if (state == Player.STATE_READY) {
                        val d = this@apply.duration
                        if (d > 0) this@PluginNovelAudioState.duration = d
                        busy = false
                    } else if (state == Player.STATE_ENDED) {
                        playing = false
                    }
                }

                override fun onPlayerError(e: androidx.media3.common.PlaybackException) {
                    error = e.message ?: "音频播放失败"
                    busy = false
                }
            })
            player = this
        }
    }

    fun load(scope: CoroutineScope, pluginId: String, bookId: String, chapterId: String, toneId: String?, force: Boolean = false) {
        val key = "$pluginId|$bookId|$chapterId|${toneId.orEmpty()}"
        if (!force && key == loadedKey && player != null && error == null) return
        loadJob?.cancel()
        val gen = ++loadGen
        loadedKey = key
        busy = true
        error = null
        duration = 0L
        position = 0L
        loadJob = scope.launch {
            runCatching {
                withContext(Dispatchers.IO) {
                    val plugin = PluginNovelBridge.of(pluginId) ?: throw ProviderException.upstream("插件未启用")
                    plugin.audio(bookId, chapterId, toneId)
                }
            }.onSuccess { audio ->
                if (gen != loadGen) return@onSuccess
                tones = audio.tones.map { it.id to it.name }
                duration = audio.durationMs.coerceAtLeast(0L)
                val factory = DefaultHttpDataSource.Factory()
                    .setAllowCrossProtocolRedirects(false)
                    .setDefaultRequestProperties(audio.headers)
                val source = DefaultMediaSourceFactory(appContext)
                    .setDataSourceFactory(factory)
                    .createMediaSource(MediaItem.fromUri(audio.url))
                val p = ensurePlayer()
                p.setMediaSource(source)
                p.prepare()
                p.play()
            }.onFailure {
                if (gen != loadGen) return@onFailure
                error = (it as? ProviderException)?.message ?: it.message ?: "取音频失败"
                busy = false
            }
        }
    }

    fun toggle() {
        val p = player ?: return
        if (playing) p.pause() else p.play()
    }

    fun stop() {
        loadJob?.cancel()
        loadGen++
        loadedKey = ""
        runCatching { player?.stop() }
        playing = false
        busy = false
        AppAudioArbiter.release(AppAudioArbiter.Owner.NOVEL_AUDIO)
    }

    fun pollPosition() {
        val p = player ?: return
        position = p.currentPosition.coerceAtLeast(0L)
        val d = p.duration
        if (d > 0) duration = d
    }

    fun release() {
        loadJob?.cancel()
        loadGen++
        runCatching { player?.stop() }
        AppAudioArbiter.release(AppAudioArbiter.Owner.NOVEL_AUDIO)
        runCatching { player?.release() }
        player = null
        playing = false
    }
}

/**
 * 插件有声书 / AI 音色播放条（`audioPlay`）。播放器由阅读器顶层 [PluginNovelAudioState] 持有，
 * 收起底部菜单后继续播放，退出阅读器时统一释放。
 */
@Composable
internal fun PluginNovelListenPanel(
    state: PluginNovelAudioState,
    pluginId: String,
    bookId: String,
    chapterId: String,
    chapterTitle: String,
    toneId: String?,
    onToneChange: (String?) -> Unit,
    modifier: Modifier = Modifier,
) {
    val c = IdjThemeColors
    val scope = rememberCoroutineScope()
    LaunchedEffect(pluginId, bookId, chapterId, toneId) {
        state.load(scope, pluginId, bookId, chapterId, toneId)
    }
    LaunchedEffect(state) {
        while (true) {
            state.pollPosition()
            kotlinx.coroutines.delay(500)
        }
    }

    Column(modifier, verticalArrangement = Arrangement.spacedBy(8.dp)) {
        Text(chapterTitle, color = c.secondary, fontSize = 12.sp, maxLines = 1, overflow = TextOverflow.Ellipsis)
        Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(12.dp)) {
            Box(
                Modifier
                    .size(44.dp)
                    .clip(CircleShape)
                    .background(c.accentSoft)
                    .clickable(enabled = !state.busy) {
                        if (state.error != null) state.load(scope, pluginId, bookId, chapterId, toneId, force = true)
                        else state.toggle()
                    }
                    .testTag("novel.plugin.audio.toggle"),
                contentAlignment = Alignment.Center,
            ) {
                Icon(
                    if (state.playing) Icons.Rounded.Pause else Icons.Rounded.PlayArrow,
                    contentDescription = if (state.playing) "暂停" else "播放",
                    tint = c.accent,
                )
            }
            Column(Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(4.dp)) {
                if (state.busy) GlassLoadingBar()
                state.error?.let { Text(it, color = c.danger, fontSize = 12.sp, maxLines = 2, overflow = TextOverflow.Ellipsis) }
                if (state.duration > 0) {
                    val fraction = (state.position.toFloat() / state.duration.toFloat()).coerceIn(0f, 1f)
                    Box(
                        Modifier
                            .fillMaxWidth()
                            .height(4.dp)
                            .clip(CircleShape)
                            .background(c.hairline),
                    ) {
                        Box(
                            Modifier
                                .fillMaxWidth(fraction)
                                .height(4.dp)
                                .background(c.accent),
                        )
                    }
                    Text("${state.position / 1000}s / ${state.duration / 1000}s", color = c.tertiary, fontSize = 10.5.sp)
                }
            }
        }
        if (state.tones.size > 1) {
            Row(Modifier.horizontalScroll(rememberScrollState()), horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                for ((id, name) in state.tones) {
                    ToneChip(name, id == toneId, small = true) { onToneChange(id) }
                }
            }
        }
        Text("音频由插件提供；收起菜单后会继续播放，仅当前账号有权访问的章节可播放", color = c.tertiary, fontSize = 10.5.sp)
    }
}
