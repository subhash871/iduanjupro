package app.iduanju.music

import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.statusBarsPadding
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.layout.widthIn
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.LazyRow
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.text.BasicTextField
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.rounded.Cancel
import androidx.compose.material.icons.rounded.ChevronLeft
import androidx.compose.material.icons.rounded.ChevronRight
import androidx.compose.material.icons.rounded.ContentCopy
import androidx.compose.material.icons.rounded.CreateNewFolder
import androidx.compose.material.icons.rounded.PlayArrow
import androidx.compose.material.icons.rounded.Search
import androidx.compose.material.icons.rounded.Shuffle
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.OutlinedTextField
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.draw.shadow
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.SolidColor
import androidx.compose.ui.text.TextStyle
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import app.iduanju.IdjApp
import app.iduanju.ui.LocalNavigate
import app.iduanju.ui.components.GlassPullToRefresh
import app.iduanju.ui.components.LocalLayoutMetrics
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch
import java.util.Calendar
import java.util.Locale

// ==================== 1. Coda Artist Detail Screen (歌手详情) ====================

@Composable
fun MusicArtistDetailScreen(
    name: String,
    artistId: String?,
    sourceId: String,
    coverHint: String,
    onBack: () -> Unit,
) {
    val player = IdjApp.instance.musicPlayer
    val go = LocalNavigate.current
    val metrics = LocalLayoutMetrics.current
    val pad = if (metrics.useRail) 28.dp else 20.dp
    val isWide = metrics.widthDp >= 600
    val sourceKind = remember(sourceId) { MusicSourceKind.fromId(sourceId) }

    var detail by remember { mutableStateOf<MusicArtistDetail?>(null) }
    var loading by remember { mutableStateOf(true) }
    var bioExpanded by remember { mutableStateOf(false) }

    LaunchedEffect(name, artistId, sourceId) {
        loading = true
        detail = MusicProviderHub.fetchArtistDetail(name, artistId, sourceId, coverHint)
        loading = false
    }

    val cover = detail?.coverURL?.ifBlank { coverHint } ?: coverHint
    val bottomPad = if (player.shouldShowGlobalMiniBar) 112.dp else 40.dp

    @Composable
    fun ArtistActions() {
        val enabled = !detail?.hotSongs.isNullOrEmpty()
        Row(
            modifier = Modifier.then(if (isWide) Modifier.widthIn(max = 328.dp) else Modifier.fillMaxWidth()),
            horizontalArrangement = Arrangement.spacedBy(12.dp),
        ) {
            Row(
                modifier = Modifier
                    .weight(1f)
                    .height(50.dp)
                    .clip(CircleShape)
                    .background(CodaTheme.primaryCTA)
                    .clickable(enabled = enabled) {
                        val list = detail?.hotSongs.orEmpty()
                        list.firstOrNull()?.let { player.play(it, list, openFull = false) }
                    },
                horizontalArrangement = Arrangement.spacedBy(6.dp, Alignment.CenterHorizontally),
                verticalAlignment = Alignment.CenterVertically,
            ) {
                Icon(Icons.Rounded.PlayArrow, null, tint = CodaTheme.onPrimaryCTA, modifier = Modifier.size(21.dp))
                Text("播放", fontSize = 15.sp, fontWeight = FontWeight.SemiBold, color = CodaTheme.onPrimaryCTA)
            }
            Row(
                modifier = Modifier
                    .weight(1f)
                    .height(50.dp)
                    .clip(CircleShape)
                    .background(CodaTheme.fill)
                    .clickable(enabled = enabled) {
                        val list = detail?.hotSongs.orEmpty().shuffled()
                        if (list.isNotEmpty()) {
                            player.playMode = MusicPlayMode.SHUFFLE
                            player.play(list.first(), list, openFull = false)
                        }
                    },
                horizontalArrangement = Arrangement.spacedBy(6.dp, Alignment.CenterHorizontally),
                verticalAlignment = Alignment.CenterVertically,
            ) {
                Icon(Icons.Rounded.Shuffle, null, tint = CodaTheme.fg, modifier = Modifier.size(19.dp))
                Text("随机播放", fontSize = 15.sp, fontWeight = FontWeight.SemiBold, color = CodaTheme.fg)
            }
        }
    }

    Box(Modifier.fillMaxSize().background(CodaTheme.canvas)) {
        Column(Modifier.fillMaxSize().statusBarsPadding()) {
            MusicSecondaryTopBar(title = detail?.name ?: name, onBack = onBack)
            LazyColumn(
                modifier = Modifier.fillMaxSize(),
                contentPadding = PaddingValues(top = 10.dp, bottom = bottomPad),
                verticalArrangement = Arrangement.spacedBy(22.dp),
            ) {
                // Coda Circular Portrait Header
                item("artist_hero") {
                    if (isWide) {
                        Row(
                            modifier = Modifier.fillMaxWidth().padding(horizontal = pad),
                            verticalAlignment = Alignment.Bottom,
                            horizontalArrangement = Arrangement.spacedBy(24.dp),
                        ) {
                            YMCoverImage(
                                url = cover,
                                isCircle = true,
                                modifier = Modifier
                                    .size(196.dp)
                                    .shadow(14.dp, CircleShape)
                                    .border(0.8.dp, CodaTheme.divider, CircleShape),
                            )
                            Column(Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(10.dp)) {
                                Text(detail?.name ?: name, fontSize = 30.sp, fontWeight = FontWeight.Bold, color = CodaTheme.fg)
                                Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                                    Text(
                                        sourceKind.label,
                                        fontSize = 11.5.sp,
                                        fontWeight = FontWeight.SemiBold,
                                        color = CodaTheme.accent,
                                        modifier = Modifier.clip(CircleShape).background(CodaTheme.accent.copy(alpha = 0.12f)).padding(horizontal = 8.dp, vertical = 3.dp),
                                    )
                                    detail?.let { d ->
                                        Text("${d.hotSongs.size} 首热门 · ${d.albums.size} 张专辑", fontSize = 13.5.sp, color = CodaTheme.secondary)
                                    }
                                }
                                Spacer(Modifier.height(4.dp))
                                ArtistActions()
                            }
                        }
                    } else {
                        Column(
                            modifier = Modifier.fillMaxWidth().padding(horizontal = pad),
                            horizontalAlignment = Alignment.CenterHorizontally,
                            verticalArrangement = Arrangement.spacedBy(16.dp),
                        ) {
                            YMCoverImage(
                                url = cover,
                                isCircle = true,
                                modifier = Modifier
                                    .size(188.dp)
                                    .shadow(14.dp, CircleShape)
                                    .border(0.8.dp, CodaTheme.divider, CircleShape),
                            )
                            Column(horizontalAlignment = Alignment.CenterHorizontally, verticalArrangement = Arrangement.spacedBy(5.dp)) {
                                Text(detail?.name ?: name, fontSize = 26.sp, fontWeight = FontWeight.Bold, color = CodaTheme.fg, textAlign = TextAlign.Center)
                                detail?.let { d ->
                                    Text("${sourceKind.label} · ${d.hotSongs.size} 首热门 · ${d.albums.size} 张专辑", fontSize = 13.sp, color = CodaTheme.secondary)
                                }
                            }
                            ArtistActions()
                        }
                    }
                }

                // Collapsible Artist Bio
                detail?.bio?.takeIf { it.isNotBlank() }?.let { bio ->
                    item("bio") {
                        Column(
                            modifier = Modifier
                                .padding(horizontal = pad)
                                .fillMaxWidth()
                                .clip(RoundedCornerShape(16.dp))
                                .background(CodaTheme.subtleFill)
                                .clickable { bioExpanded = !bioExpanded }
                                .padding(14.dp),
                            verticalArrangement = Arrangement.spacedBy(6.dp),
                        ) {
                            Text(
                                bio,
                                fontSize = 13.5.sp,
                                color = CodaTheme.secondary,
                                maxLines = if (bioExpanded) Int.MAX_VALUE else 3,
                                overflow = TextOverflow.Ellipsis,
                                lineHeight = 20.sp,
                            )
                            Text(if (bioExpanded) "收起简介" else "展开全部简介", fontSize = 12.5.sp, fontWeight = FontWeight.SemiBold, color = CodaTheme.accent)
                        }
                    }
                }

                if (loading) {
                    item("loading") {
                        Box(Modifier.fillMaxWidth().padding(vertical = 40.dp), contentAlignment = Alignment.Center) {
                            CircularProgressIndicator(Modifier.size(24.dp), color = CodaTheme.accent, strokeWidth = 2.2.dp)
                        }
                    }
                } else {
                    val hot = detail?.hotSongs.orEmpty()
                    if (hot.isNotEmpty()) {
                        item("hot_songs") {
                            Column(Modifier.padding(horizontal = pad), verticalArrangement = Arrangement.spacedBy(10.dp)) {
                                CodaSectionHeader("热门单曲")
                                CodaResponsiveTrackList(
                                    tracks = hot.take(if (metrics.widthDp >= 700) 24 else 20),
                                    twoCol = metrics.widthDp >= 700,
                                    showRank = true,
                                    onPlay = { t -> player.play(t, hot, openFull = false) },
                                )
                            }
                        }
                    }
                    val albums = detail?.albums.orEmpty()
                    if (albums.isNotEmpty()) {
                        item("albums_shelf") {
                            val cardSide = if (isWide) 168.dp else 148.dp
                            Column(verticalArrangement = Arrangement.spacedBy(14.dp)) {
                                CodaSectionHeader("专辑", modifier = Modifier.padding(horizontal = pad))
                                LazyRow(
                                    contentPadding = PaddingValues(horizontal = pad),
                                    horizontalArrangement = Arrangement.spacedBy(16.dp),
                                ) {
                                    items(albums, key = { it.id }) { al ->
                                        Column(
                                            modifier = Modifier
                                                .width(cardSide)
                                                .clickable {
                                                    go(MusicRoutes.album(al.name, al.id, al.artist, al.artistId, al.sourceId, al.coverURL))
                                                },
                                            verticalArrangement = Arrangement.spacedBy(7.dp),
                                        ) {
                                            Box(
                                                Modifier
                                                    .size(cardSide)
                                                    .clip(RoundedCornerShape(16.dp))
                                                    .border(0.5.dp, CodaTheme.divider, RoundedCornerShape(16.dp)),
                                            ) {
                                                YMCoverImage(al.coverURL, Modifier.fillMaxSize(), corner = 16.dp)
                                            }
                                            Text(al.name, fontSize = 13.5.sp, fontWeight = FontWeight.SemiBold, color = CodaTheme.fg, maxLines = 2, lineHeight = 18.sp, overflow = TextOverflow.Ellipsis)
                                            Text(
                                                listOfNotNull(al.yearText, al.trackCount.takeIf { it > 0 }?.let { "${it} 首" }).joinToString(" · "),
                                                fontSize = 12.sp,
                                                color = CodaTheme.secondary,
                                                maxLines = 1,
                                            )
                                        }
                                    }
                                }
                            }
                        }
                    }
                }
            }
        }
    }
}

// ==================== 2. Coda Album Detail Screen (专辑详情) ====================

@Composable
fun MusicAlbumDetailScreen(
    name: String,
    albumId: String?,
    artist: String,
    artistId: String?,
    sourceId: String,
    coverHint: String,
    onBack: () -> Unit,
) {
    val player = IdjApp.instance.musicPlayer
    val store = IdjApp.instance.musicStore
    val go = LocalNavigate.current
    val metrics = LocalLayoutMetrics.current
    val scope = rememberCoroutineScope()
    val pad = if (metrics.useRail) 28.dp else 20.dp
    val isWide = metrics.widthDp >= 600

    var detail by remember { mutableStateOf<MusicAlbumDetail?>(null) }
    var loading by remember { mutableStateOf(true) }
    var filterText by remember { mutableStateOf("") }
    var toast by remember { mutableStateOf<String?>(null) }

    LaunchedEffect(name, albumId, artist, sourceId) {
        loading = true
        detail = MusicProviderHub.fetchAlbumDetail(name, albumId, artist, artistId, sourceId, coverHint)
        loading = false
    }

    val filteredTracks = remember(detail, filterText) {
        val list = detail?.tracks.orEmpty()
        val q = filterText.trim()
        if (q.isEmpty()) list else list.filter { it.title.contains(q, ignoreCase = true) || it.artist.contains(q, ignoreCase = true) }
    }
    val cover = detail?.coverURL?.ifBlank { coverHint } ?: coverHint
    val meta = listOfNotNull(detail?.releaseDate?.takeIf { it.isNotBlank() }, detail?.company?.takeIf { it.isNotBlank() }, detail?.tracks?.size?.let { "${it} 首歌曲" }).joinToString(" · ")
    val bottomPad = if (player.shouldShowGlobalMiniBar) 112.dp else 40.dp

    @Composable
    fun ArtistLink() {
        Row(
            modifier = Modifier.clickable {
                go(MusicRoutes.artist(detail?.artist ?: artist, detail?.artistId ?: artistId, sourceId, cover))
            },
            verticalAlignment = Alignment.CenterVertically,
            horizontalArrangement = Arrangement.spacedBy(2.dp),
        ) {
            Text(detail?.artist ?: artist, fontSize = 16.sp, fontWeight = FontWeight.SemiBold, color = CodaTheme.accent)
            Icon(Icons.Rounded.ChevronRight, null, tint = CodaTheme.accent, modifier = Modifier.size(18.dp))
        }
    }

    @Composable
    fun AlbumActions() {
        val enabled = !detail?.tracks.isNullOrEmpty()
        Row(
            modifier = Modifier.then(if (isWide) Modifier.widthIn(max = 360.dp) else Modifier.fillMaxWidth()),
            horizontalArrangement = Arrangement.spacedBy(12.dp),
            verticalAlignment = Alignment.CenterVertically,
        ) {
            Row(
                modifier = Modifier
                    .weight(1f)
                    .height(50.dp)
                    .clip(CircleShape)
                    .background(CodaTheme.primaryCTA)
                    .clickable(enabled = enabled) {
                        val list = detail?.tracks.orEmpty()
                        list.firstOrNull()?.let { player.play(it, list, openFull = false) }
                    },
                horizontalArrangement = Arrangement.spacedBy(6.dp, Alignment.CenterHorizontally),
                verticalAlignment = Alignment.CenterVertically,
            ) {
                Icon(Icons.Rounded.PlayArrow, null, tint = CodaTheme.onPrimaryCTA, modifier = Modifier.size(21.dp))
                Text("播放", fontSize = 15.sp, fontWeight = FontWeight.SemiBold, color = CodaTheme.onPrimaryCTA)
            }
            Row(
                modifier = Modifier
                    .weight(1f)
                    .height(50.dp)
                    .clip(CircleShape)
                    .background(CodaTheme.fill)
                    .clickable(enabled = enabled) {
                        val list = detail?.tracks.orEmpty().shuffled()
                        if (list.isNotEmpty()) {
                            player.playMode = MusicPlayMode.SHUFFLE
                            player.play(list.first(), list, openFull = false)
                        }
                    },
                horizontalArrangement = Arrangement.spacedBy(6.dp, Alignment.CenterHorizontally),
                verticalAlignment = Alignment.CenterVertically,
            ) {
                Icon(Icons.Rounded.Shuffle, null, tint = CodaTheme.fg, modifier = Modifier.size(19.dp))
                Text("随机", fontSize = 15.sp, fontWeight = FontWeight.SemiBold, color = CodaTheme.fg)
            }
            Box(
                modifier = Modifier
                    .size(50.dp)
                    .clip(CircleShape)
                    .background(CodaTheme.fill)
                    .clickable(enabled = enabled) {
                        val d = detail ?: return@clickable
                        val (added, _) = store.cloneChartAsPlaylist(d.name, d.tracks)
                        toast = "已收藏专辑为歌单（$added 首）"
                        scope.launch { delay(2200); toast = null }
                    },
                contentAlignment = Alignment.Center,
            ) {
                Icon(Icons.Rounded.CreateNewFolder, "收进歌单", tint = CodaTheme.fg, modifier = Modifier.size(21.dp))
            }
        }
    }

    Box(Modifier.fillMaxSize().background(CodaTheme.canvas)) {
        Column(Modifier.fillMaxSize().statusBarsPadding()) {
            MusicSecondaryTopBar(title = detail?.name ?: name, onBack = onBack)
            LazyColumn(
                modifier = Modifier.fillMaxSize(),
                contentPadding = PaddingValues(start = pad, end = pad, top = 8.dp, bottom = bottomPad),
                verticalArrangement = Arrangement.spacedBy(20.dp),
            ) {
                item("filter") {
                    CodaInlineFilterBar(value = filterText, onValueChange = { filterText = it }, placeholder = "在专辑中搜索")
                }

                item("hero") {
                    if (isWide) {
                        Row(Modifier.fillMaxWidth(), verticalAlignment = Alignment.Bottom, horizontalArrangement = Arrangement.spacedBy(24.dp)) {
                            YMCoverImage(cover, Modifier.size(210.dp).shadow(16.dp, RoundedCornerShape(18.dp)), corner = 18.dp)
                            Column(Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(8.dp)) {
                                Text(detail?.name ?: name, fontSize = 26.sp, fontWeight = FontWeight.Bold, color = CodaTheme.fg)
                                ArtistLink()
                                if (meta.isNotBlank()) Text(meta, fontSize = 13.sp, color = CodaTheme.secondary)
                                Spacer(Modifier.height(6.dp))
                                AlbumActions()
                            }
                        }
                    } else {
                        Column(Modifier.fillMaxWidth(), horizontalAlignment = Alignment.CenterHorizontally, verticalArrangement = Arrangement.spacedBy(16.dp)) {
                            YMCoverImage(cover, Modifier.size(224.dp).shadow(18.dp, RoundedCornerShape(16.dp)), corner = 16.dp)
                            Column(horizontalAlignment = Alignment.CenterHorizontally, verticalArrangement = Arrangement.spacedBy(5.dp)) {
                                Text(detail?.name ?: name, fontSize = 22.sp, fontWeight = FontWeight.Bold, color = CodaTheme.fg, textAlign = TextAlign.Center)
                                ArtistLink()
                                if (meta.isNotBlank()) Text(meta, fontSize = 12.5.sp, color = CodaTheme.secondary)
                            }
                            AlbumActions()
                        }
                    }
                }

                if (loading) {
                    item("loading") {
                        Box(Modifier.fillMaxWidth().padding(vertical = 40.dp), contentAlignment = Alignment.Center) {
                            CircularProgressIndicator(Modifier.size(24.dp), color = CodaTheme.accent, strokeWidth = 2.2.dp)
                        }
                    }
                } else if (filteredTracks.isNotEmpty()) {
                    item("tracks") {
                        CodaResponsiveTrackList(
                            tracks = filteredTracks,
                            twoCol = metrics.widthDp >= 740,
                            showRank = true,
                            onPlay = { t -> player.play(t, filteredTracks, openFull = false) },
                        )
                    }
                    detail?.description?.takeIf { it.isNotBlank() }?.let { desc ->
                        item("desc") {
                            Column(
                                Modifier
                                    .fillMaxWidth()
                                    .clip(RoundedCornerShape(16.dp))
                                    .background(CodaTheme.subtleFill)
                                    .padding(14.dp),
                                verticalArrangement = Arrangement.spacedBy(6.dp),
                            ) {
                                Text("专辑介绍", fontSize = 14.5.sp, fontWeight = FontWeight.Bold, color = CodaTheme.fg)
                                Text(desc, fontSize = 13.sp, color = CodaTheme.secondary, lineHeight = 20.sp)
                            }
                        }
                    }
                } else {
                    item("empty") {
                        Text(
                            if (filterText.isBlank()) "暂未获取到该专辑的曲目列表" else "未找到匹配「$filterText」的歌曲",
                            fontSize = 14.sp,
                            color = CodaTheme.secondary,
                            textAlign = TextAlign.Center,
                            modifier = Modifier.fillMaxWidth().padding(top = 36.dp),
                        )
                    }
                }
            }
        }
        CodaDetailToast(toast, Modifier.align(Alignment.TopCenter).statusBarsPadding().padding(top = 56.dp))
    }
}

// ==================== 3. Coda Pushable Chart / Playlist Detail Screen ====================

@Composable
fun MusicTrackListScreen(
    title: String,
    subtitle: String,
    tracks: List<MusicTrack>,
    canClone: Boolean,
    remoteSource: MusicSourceKind? = null,
    remotePlaylistId: String? = null,
    remotePluginId: String? = null,
    playlistId: String? = null,
    onBack: () -> Unit,
) {
    val player = IdjApp.instance.musicPlayer
    val store = IdjApp.instance.musicStore
    val metrics = LocalLayoutMetrics.current
    val scope = rememberCoroutineScope()
    val pad = if (metrics.useRail) 28.dp else 20.dp

    var loadedTracks by remember(playlistId, remotePlaylistId) { mutableStateOf<List<MusicTrack>>(emptyList()) }
    var loadingRemote by remember(playlistId, remotePlaylistId) { mutableStateOf(false) }
    var filterText by remember { mutableStateOf("") }
    var toast by remember { mutableStateOf<String?>(null) }

    val displayTracks = loadedTracks.ifEmpty { tracks }
    val filteredTracks = remember(displayTracks, filterText) {
        val q = filterText.trim()
        if (q.isEmpty()) displayTracks else displayTracks.filter {
            it.title.contains(q, ignoreCase = true) ||
                it.artist.contains(q, ignoreCase = true) ||
                it.album.contains(q, ignoreCase = true)
        }
    }
    val bottomPad = if (player.shouldShowGlobalMiniBar) 112.dp else 40.dp

    suspend fun loadRemote(force: Boolean) {
        if ((remoteSource == null && remotePluginId.isNullOrBlank()) || remotePlaylistId.isNullOrBlank()) return
        if (!force && displayTracks.isNotEmpty()) return
        loadingRemote = true
        val fetched = MusicProviderHub.fetchRemotePlaylistTracks(remoteSource ?: MusicSourceKind.PLUGIN, remotePlaylistId, null, remotePluginId)
        if (fetched.isNotEmpty()) {
            loadedTracks = fetched
            if (playlistId != null && playlistId.startsWith("cloud:")) {
                store.updateCloudPlaylistTracks(playlistId, fetched)
            }
        }
        loadingRemote = false
    }

    LaunchedEffect(remoteSource, remotePlaylistId, remotePluginId) {
        loadRemote(force = false)
    }

    Box(Modifier.fillMaxSize().background(CodaTheme.canvas)) {
        Column(Modifier.fillMaxSize().statusBarsPadding()) {
            MusicSecondaryTopBar(title = title, onBack = onBack)
            GlassPullToRefresh(
                isRefreshing = loadingRemote && displayTracks.isNotEmpty(),
                onRefresh = { scope.launch { loadRemote(force = true) } },
                modifier = Modifier.weight(1f).fillMaxWidth(),
            ) {
                LazyColumn(
                    modifier = Modifier.fillMaxSize(),
                    contentPadding = PaddingValues(start = pad, end = pad, top = 8.dp, bottom = bottomPad),
                    verticalArrangement = Arrangement.spacedBy(16.dp),
                ) {
                    item("filter") {
                        CodaInlineFilterBar(value = filterText, onValueChange = { filterText = it }, placeholder = "在列表中搜索歌曲或歌手")
                    }

                    item("header") {
                        val cover = displayTracks.firstOrNull()?.coverURL.orEmpty()
                        Row(
                            modifier = Modifier.fillMaxWidth(),
                            verticalAlignment = Alignment.CenterVertically,
                            horizontalArrangement = Arrangement.spacedBy(14.dp),
                        ) {
                            if (cover.isNotBlank()) {
                                val side = if (metrics.useRail) 116.dp else 84.dp
                                YMCoverImage(cover, Modifier.size(side).shadow(10.dp, RoundedCornerShape(16.dp)), corner = 16.dp)
                            }
                            Column(Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(5.dp)) {
                                Text(title, fontSize = if (metrics.useRail) 24.sp else 20.sp, fontWeight = FontWeight.Bold, color = CodaTheme.fg, maxLines = 2, overflow = TextOverflow.Ellipsis)
                                Text(subtitle, fontSize = 12.5.sp, color = CodaTheme.secondary, maxLines = 2, overflow = TextOverflow.Ellipsis)
                            }
                        }
                    }

                    item("actions") {
                        val enabled = filteredTracks.isNotEmpty()
                        Row(
                            modifier = Modifier.then(if (metrics.useRail) Modifier.widthIn(max = 380.dp) else Modifier.fillMaxWidth()),
                            horizontalArrangement = Arrangement.spacedBy(12.dp),
                            verticalAlignment = Alignment.CenterVertically,
                        ) {
                            Row(
                                modifier = Modifier
                                    .weight(1f)
                                    .height(48.dp)
                                    .clip(CircleShape)
                                    .background(CodaTheme.primaryCTA)
                                    .clickable(enabled = enabled) {
                                        filteredTracks.firstOrNull()?.let { player.play(it, filteredTracks, openFull = false) }
                                    },
                                horizontalArrangement = Arrangement.spacedBy(6.dp, Alignment.CenterHorizontally),
                                verticalAlignment = Alignment.CenterVertically,
                            ) {
                                Icon(Icons.Rounded.PlayArrow, null, tint = CodaTheme.onPrimaryCTA, modifier = Modifier.size(20.dp))
                                Text("播放（${filteredTracks.size}）", fontSize = 15.sp, fontWeight = FontWeight.SemiBold, color = CodaTheme.onPrimaryCTA)
                            }
                            Row(
                                modifier = Modifier
                                    .weight(if (metrics.useRail) 0.72f else 0.85f)
                                    .height(48.dp)
                                    .clip(CircleShape)
                                    .background(CodaTheme.fill)
                                    .clickable(enabled = enabled) {
                                        val shuf = filteredTracks.shuffled()
                                        if (shuf.isNotEmpty()) {
                                            player.playMode = MusicPlayMode.SHUFFLE
                                            player.play(shuf.first(), shuf, openFull = false)
                                        }
                                    },
                                horizontalArrangement = Arrangement.spacedBy(5.dp, Alignment.CenterHorizontally),
                                verticalAlignment = Alignment.CenterVertically,
                            ) {
                                Icon(Icons.Rounded.Shuffle, null, tint = CodaTheme.fg, modifier = Modifier.size(18.dp))
                                Text("随机", fontSize = 15.sp, fontWeight = FontWeight.SemiBold, color = CodaTheme.fg)
                            }
                            if (canClone) {
                                Box(
                                    modifier = Modifier
                                        .size(48.dp)
                                        .clip(CircleShape)
                                        .background(CodaTheme.fill)
                                        .clickable(enabled = displayTracks.isNotEmpty()) {
                                            val (added, skipped) = store.cloneChartAsPlaylist(title, displayTracks)
                                            toast = "已克隆到音乐库：导入 $added 首" + if (skipped > 0) "，跳过 $skipped 首重复" else ""
                                            scope.launch { delay(2200); toast = null }
                                        },
                                    contentAlignment = Alignment.Center,
                                ) {
                                    Icon(Icons.Rounded.ContentCopy, "克隆歌单", tint = CodaTheme.fg, modifier = Modifier.size(19.dp))
                                }
                            }
                        }
                    }

                    if (loadingRemote && displayTracks.isEmpty()) {
                        item("loading_remote") {
                            Row(
                                Modifier.fillMaxWidth().padding(vertical = 44.dp),
                                horizontalArrangement = Arrangement.spacedBy(10.dp, Alignment.CenterHorizontally),
                                verticalAlignment = Alignment.CenterVertically,
                            ) {
                                CircularProgressIndicator(Modifier.size(20.dp), color = CodaTheme.accent, strokeWidth = 2.dp)
                                Text("正在直连拉取歌单曲目…", fontSize = 13.5.sp, color = CodaTheme.secondary)
                            }
                        }
                    } else if (filteredTracks.isEmpty()) {
                        item("empty_list") {
                            Text(
                                if (filterText.isBlank()) "该歌单暂未拉取到可播放曲目，可下拉刷新重试" else "未找到匹配「$filterText」的歌曲",
                                fontSize = 13.5.sp,
                                color = CodaTheme.secondary,
                                textAlign = TextAlign.Center,
                                modifier = Modifier.fillMaxWidth().padding(vertical = 44.dp),
                            )
                        }
                    } else {
                        item("tracks") {
                            CodaResponsiveTrackList(
                                tracks = filteredTracks,
                                twoCol = metrics.widthDp >= 740,
                                showRank = true,
                                onPlay = { t -> player.play(t, filteredTracks, openFull = false) },
                            )
                        }
                    }
                }
            }
        }
        CodaDetailToast(toast, Modifier.align(Alignment.TopCenter).statusBarsPadding().padding(top = 56.dp))
    }
}

// ==================== 4. Coda Daily Recommendations Screen (每日推荐) ====================

@Composable
fun MusicDailyRecScreen(onBack: () -> Unit) {
    val player = IdjApp.instance.musicPlayer
    val store = IdjApp.instance.musicStore
    val metrics = LocalLayoutMetrics.current
    val scope = rememberCoroutineScope()
    val pad = if (metrics.useRail) 28.dp else 20.dp

    var tracks by remember { mutableStateOf(MusicProviderHub.cachedDailyTracks(30)) }
    var isPersonalized by remember { mutableStateOf(false) }
    var subtitle by remember { mutableStateOf("正在拉取今日专属推荐…") }
    var loading by remember { mutableStateOf(tracks.isEmpty()) }
    var toast by remember { mutableStateOf<String?>(null) }

    LaunchedEffect(Unit) {
        loading = true
        val res = MusicProviderHub.fetchDailyRecommendations(store.enabledOnlineSources, store.cookieMap(), force = false)
        if (res.tracks.isNotEmpty()) {
            tracks = res.tracks
            isPersonalized = res.isPersonalized
            subtitle = res.subtitle
        } else if (tracks.isNotEmpty()) {
            subtitle = "多源今日混排精选 · 共 ${tracks.size} 首"
        }
        loading = false
    }

    val cal = remember { Calendar.getInstance() }
    val month = cal.get(Calendar.MONTH) + 1
    val day = String.format(Locale.US, "%02d", cal.get(Calendar.DAY_OF_MONTH))
    val wkNames = arrayOf("", "周日", "周一", "周二", "周三", "周四", "周五", "周六")
    val wk = wkNames[cal.get(Calendar.DAY_OF_WEEK)]
    val bottomPad = if (player.shouldShowGlobalMiniBar) 112.dp else 40.dp

    Box(Modifier.fillMaxSize().background(CodaTheme.canvas)) {
        Column(Modifier.fillMaxSize().statusBarsPadding()) {
            MusicSecondaryTopBar(title = "每日推荐", onBack = onBack)
            LazyColumn(
                modifier = Modifier.fillMaxSize(),
                contentPadding = PaddingValues(start = pad, end = pad, top = 8.dp, bottom = bottomPad),
                verticalArrangement = Arrangement.spacedBy(18.dp),
            ) {
                // Coda Flowing Gradient Daily Hero Banner (concentric: outer 28dp == tile 14dp + 14dp inset)
                item("banner") {
                    val heroInset = 14.dp
                    val calRadius = 14.dp
                    val heroRadius = CodaConcentric.outer(calRadius, heroInset) // 28dp
                    val heroShape = RoundedCornerShape(heroRadius)
                    Box(
                        modifier = Modifier
                            .fillMaxWidth()
                            .shadow(12.dp, heroShape, ambientColor = CodaTheme.accentDeep.copy(alpha = 0.25f), spotColor = CodaTheme.accentDeep.copy(alpha = 0.25f))
                            .clip(heroShape),
                    ) {
                        CodaFlowingGradient(palette = CodaTheme.limeMixPalette, variant = 0, modifier = Modifier.matchParentSize())
                        Row(
                            modifier = Modifier.fillMaxWidth().padding(heroInset),
                            verticalAlignment = Alignment.CenterVertically,
                            horizontalArrangement = Arrangement.spacedBy(16.dp),
                        ) {
                            Column(
                                modifier = Modifier
                                    .size(74.dp, 86.dp)
                                    .clip(RoundedCornerShape(calRadius))
                                    .background(Color.White.copy(alpha = 0.20f)),
                                horizontalAlignment = Alignment.CenterHorizontally,
                                verticalArrangement = Arrangement.Center,
                            ) {
                                Text("${month}月", fontSize = 12.sp, fontWeight = FontWeight.Bold, color = Color.White.copy(alpha = 0.88f))
                                Text(day, fontSize = 34.sp, fontWeight = FontWeight.Black, color = Color.White, lineHeight = 36.sp)
                                Text(wk, fontSize = 11.sp, fontWeight = FontWeight.Medium, color = Color.White.copy(alpha = 0.82f))
                            }
                            Column(Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(5.dp)) {
                                Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                                    Text("每日推荐", fontSize = 24.sp, fontWeight = FontWeight.Bold, color = Color.White)
                                    if (isPersonalized) {
                                        Text(
                                            "私人日推",
                                            fontSize = 10.5.sp,
                                            fontWeight = FontWeight.Bold,
                                            color = Color.White,
                                            modifier = Modifier.clip(CircleShape).background(Color.White.copy(alpha = 0.24f)).padding(horizontal = 8.dp, vertical = 3.dp),
                                        )
                                    }
                                }
                                Text(subtitle, fontSize = 13.5.sp, color = Color.White.copy(alpha = 0.92f), maxLines = 1, overflow = TextOverflow.Ellipsis)
                                Text("根据你的听歌口味每日清晨更新", fontSize = 12.sp, color = Color.White.copy(alpha = 0.76f))
                            }
                        }
                    }
                }

                // Action Pills
                item("actions") {
                    val enabled = tracks.isNotEmpty()
                    Row(
                        modifier = Modifier.then(if (metrics.useRail) Modifier.widthIn(max = 380.dp) else Modifier.fillMaxWidth()),
                        horizontalArrangement = Arrangement.spacedBy(12.dp),
                        verticalAlignment = Alignment.CenterVertically,
                    ) {
                        Row(
                            modifier = Modifier
                                .weight(1f)
                                .height(48.dp)
                                .clip(CircleShape)
                                .background(CodaTheme.primaryCTA)
                                .clickable(enabled = enabled) {
                                    tracks.firstOrNull()?.let { player.play(it, tracks, openFull = false) }
                                },
                            horizontalArrangement = Arrangement.spacedBy(6.dp, Alignment.CenterHorizontally),
                            verticalAlignment = Alignment.CenterVertically,
                        ) {
                            Icon(Icons.Rounded.PlayArrow, null, tint = CodaTheme.onPrimaryCTA, modifier = Modifier.size(20.dp))
                            Text("全部播放", fontSize = 15.sp, fontWeight = FontWeight.SemiBold, color = CodaTheme.onPrimaryCTA)
                        }
                        Row(
                            modifier = Modifier
                                .height(48.dp)
                                .clip(CircleShape)
                                .background(CodaTheme.fill)
                                .clickable(enabled = enabled) {
                                    tracks = tracks.shuffled()
                                    toast = "已重排今日推荐顺序"
                                    scope.launch { delay(2000); toast = null }
                                }
                                .padding(horizontal = 16.dp),
                            horizontalArrangement = Arrangement.spacedBy(5.dp),
                            verticalAlignment = Alignment.CenterVertically,
                        ) {
                            Icon(Icons.Rounded.Shuffle, null, tint = CodaTheme.fg, modifier = Modifier.size(18.dp))
                            Text("随机重排", fontSize = 14.5.sp, fontWeight = FontWeight.SemiBold, color = CodaTheme.fg)
                        }
                        Box(
                            modifier = Modifier
                                .size(48.dp)
                                .clip(CircleShape)
                                .background(CodaTheme.fill)
                                .clickable(enabled = enabled) {
                                    val (added, _) = store.cloneChartAsPlaylist("每日推荐 $month/$day", tracks)
                                    toast = "已存为歌单：导入 $added 首"
                                    scope.launch { delay(2200); toast = null }
                                },
                            contentAlignment = Alignment.Center,
                        ) {
                            Icon(Icons.Rounded.CreateNewFolder, "存为本地歌单", tint = CodaTheme.fg, modifier = Modifier.size(20.dp))
                        }
                    }
                }

                if (loading && tracks.isEmpty()) {
                    item("loading") {
                        Box(Modifier.fillMaxWidth().padding(vertical = 48.dp), contentAlignment = Alignment.Center) {
                            CircularProgressIndicator(Modifier.size(24.dp), color = CodaTheme.accent, strokeWidth = 2.2.dp)
                        }
                    }
                } else if (tracks.isEmpty()) {
                    item("empty") {
                        Text("暂未拉取到推荐曲目，请检查网络连接后重试", fontSize = 13.5.sp, color = CodaTheme.secondary, textAlign = TextAlign.Center, modifier = Modifier.fillMaxWidth().padding(vertical = 44.dp))
                    }
                } else {
                    item("tracks") {
                        CodaResponsiveTrackList(
                            tracks = tracks,
                            twoCol = metrics.widthDp >= 740,
                            showRank = true,
                            onPlay = { t -> player.play(t, tracks, openFull = false) },
                        )
                    }
                }
            }
        }
        CodaDetailToast(toast, Modifier.align(Alignment.TopCenter).statusBarsPadding().padding(top = 56.dp))
    }
}

// ==================== Shared Detail Helpers ====================

@Composable
private fun CodaInlineFilterBar(
    value: String,
    onValueChange: (String) -> Unit,
    placeholder: String,
) {
    Row(
        modifier = Modifier
            .fillMaxWidth()
            .height(40.dp)
            .clip(CircleShape)
            .background(CodaTheme.fill)
            .padding(horizontal = 14.dp),
        verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.spacedBy(8.dp),
    ) {
        Icon(Icons.Rounded.Search, null, tint = CodaTheme.secondary, modifier = Modifier.size(16.dp))
        Box(Modifier.weight(1f), contentAlignment = Alignment.CenterStart) {
            if (value.isEmpty()) {
                Text(placeholder, fontSize = 14.sp, color = CodaTheme.tertiary, maxLines = 1)
            }
            BasicTextField(
                value = value,
                onValueChange = onValueChange,
                singleLine = true,
                textStyle = TextStyle(color = CodaTheme.fg, fontSize = 14.sp),
                cursorBrush = SolidColor(CodaTheme.accent),
                modifier = Modifier.fillMaxWidth(),
            )
        }
        if (value.isNotEmpty()) {
            Icon(Icons.Rounded.Cancel, "清空", tint = CodaTheme.tertiary, modifier = Modifier.size(16.dp).clickable { onValueChange("") })
        }
    }
}

@Composable
private fun CodaDetailToast(message: String?, modifier: Modifier = Modifier) {
    message?.let { msg ->
        Text(
            text = msg,
            fontSize = 13.sp,
            fontWeight = FontWeight.SemiBold,
            color = CodaTheme.onPrimaryCTA,
            modifier = modifier
                .shadow(8.dp, CircleShape)
                .clip(CircleShape)
                .background(CodaTheme.primaryCTA)
                .padding(horizontal = 16.dp, vertical = 8.dp),
        )
    }
}

@Composable
internal fun MusicSecondaryTopBar(title: String, onBack: () -> Unit) {
    Row(
        modifier = Modifier.fillMaxWidth().padding(horizontal = 10.dp, vertical = 6.dp),
        verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.spacedBy(4.dp),
    ) {
        IconButton(onClick = onBack, modifier = Modifier.size(38.dp)) {
            Icon(Icons.Rounded.ChevronLeft, "返回", tint = CodaTheme.accent, modifier = Modifier.size(28.dp))
        }
        Text(
            text = title,
            fontSize = 18.sp,
            fontWeight = FontWeight.Bold,
            color = CodaTheme.fg,
            maxLines = 1,
            overflow = TextOverflow.Ellipsis,
            modifier = Modifier.weight(1f),
        )
    }
}

@Composable
internal fun MusicAddNASDialog(onDismiss: () -> Unit, onSave: (MusicNASConfig) -> Unit) {
    val kinds = listOf(MusicSourceKind.NAVIDROME, MusicSourceKind.FNOS, MusicSourceKind.EMBY)
    var kind by remember { mutableStateOf(MusicSourceKind.NAVIDROME) }
    var name by remember { mutableStateOf("家庭音乐库") }
    var url by remember { mutableStateOf("http://192.168.1.10:4533") }
    var user by remember { mutableStateOf("") }
    var pass by remember { mutableStateOf("") }

    AlertDialog(
        onDismissRequest = onDismiss,
        containerColor = CodaTheme.surface,
        title = {
            Column(verticalArrangement = Arrangement.spacedBy(2.dp)) {
                Text("添加个人 NAS 直连", color = CodaTheme.fg, fontSize = 17.sp, fontWeight = FontWeight.Bold)
                Text("纯客户端直连，密码仅保存在本机", color = CodaTheme.secondary, fontSize = 12.sp)
            }
        },
        text = {
            Column(verticalArrangement = Arrangement.spacedBy(10.dp)) {
                Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                    kinds.forEach { k ->
                        val on = k == kind
                        Box(
                            Modifier
                                .weight(1f)
                                .height(36.dp)
                                .clip(CircleShape)
                                .background(if (on) CodaTheme.primaryCTA else CodaTheme.fill)
                                .clickable {
                                    kind = k
                                    url = when (k) {
                                        MusicSourceKind.NAVIDROME -> "http://192.168.1.10:4533"
                                        MusicSourceKind.EMBY -> "http://192.168.1.10:8096"
                                        else -> "http://192.168.1.10:5666"
                                    }
                                },
                            contentAlignment = Alignment.Center,
                        ) {
                            Text(k.label, fontSize = 12.5.sp, fontWeight = if (on) FontWeight.Bold else FontWeight.Medium, color = if (on) CodaTheme.onPrimaryCTA else CodaTheme.secondary)
                        }
                    }
                }
                OutlinedTextField(name, { name = it }, label = { Text("显示名称") }, singleLine = true, modifier = Modifier.fillMaxWidth())
                OutlinedTextField(url, { url = it }, label = { Text("服务器地址（含端口）") }, singleLine = true, modifier = Modifier.fillMaxWidth())
                OutlinedTextField(user, { user = it }, label = { Text("用户名") }, singleLine = true, modifier = Modifier.fillMaxWidth())
                OutlinedTextField(pass, { pass = it }, label = { Text("密码 / API Token") }, singleLine = true, modifier = Modifier.fillMaxWidth())
            }
        },
        confirmButton = {
            TextButton(
                enabled = url.isNotBlank(),
                onClick = {
                    onSave(
                        MusicNASConfig(
                            id = "nas-${System.currentTimeMillis()}",
                            kindId = kind.id,
                            name = name.ifBlank { kind.label },
                            serverURL = url.trim(),
                            username = user.trim(),
                            passwordOrToken = pass.trim(),
                        ),
                    )
                },
            ) { Text("保存并直连曲库", color = CodaTheme.accent, fontWeight = FontWeight.Bold) }
        },
        dismissButton = { TextButton(onClick = onDismiss) { Text("取消", color = CodaTheme.secondary) } },
    )
}
