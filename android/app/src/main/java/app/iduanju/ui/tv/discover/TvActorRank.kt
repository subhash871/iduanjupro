package app.iduanju.ui.tv.discover

import androidx.compose.foundation.background
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.Text
import androidx.compose.runtime.*
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import app.iduanju.core.hongguo.ActorGender
import app.iduanju.core.hongguo.HGRankedActor
import app.iduanju.data.Catalog
import app.iduanju.ui.profile.actorRankingRevision
import app.iduanju.ui.theme.IdjThemeColors
import app.iduanju.ui.tv.TvRoutes
import app.iduanju.ui.tv.components.*
import app.iduanju.ui.tv.focus.LocalTvNavigate
import app.iduanju.ui.tv.focus.tvFocus
import app.iduanju.ui.tv.source.TvSource
import app.iduanju.ui.tv.theme.TvDimens
import coil.compose.AsyncImage
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.launch

@Composable
internal fun TvActorRankPanel(source: TvSource?, prefix: String) {
    val navigate = LocalTvNavigate.current
    if (source == null) {
        TvEmptyState("暂无可用的剧星榜", message = "请在片源管理中启用支持演员榜（peopleRank）的插件",
            action = Triple("片源管理", "$prefix:sources", { navigate(TvRoutes.SOURCES) }))
        return
    }
    key(source, actorRankingRevision) { ActorRankContent(source, prefix) }
}

@Composable
private fun ActorRankContent(source: TvSource, prefix: String) {
    val scope = rememberCoroutineScope()
    val navigate = LocalTvNavigate.current
    var actors by remember { mutableStateOf(emptyList<HGRankedActor>()) }
    var date by remember { mutableStateOf("") }
    var offset by remember { mutableIntStateOf(0) }
    var session by remember { mutableStateOf("") }
    var hasMore by remember { mutableStateOf(true) }
    var loading by remember { mutableStateOf(true) }
    var error by remember { mutableStateOf<String?>(null) }
    var retryable by remember { mutableStateOf(true) }
    var selected by rememberSaveable { mutableStateOf(ActorGender.All) }
    var opened by remember { mutableStateOf<HGRankedActor?>(null) }
    var worksLoading by remember { mutableStateOf(false) }
    var worksMessage by remember { mutableStateOf<String?>(null) }
    var worksJob by remember { mutableStateOf<kotlinx.coroutines.Job?>(null) }

    suspend fun load() {
        loading = true
        error = null
        try {
            val page = source.actorRank(offset, session, actors.size)
            val seen = actors.mapTo(hashSetOf()) { it.id }
            val fresh = page.actors.filter { seen.add(it.id) }
            actors = (actors + fresh).take(300)
            if (page.date.isNotBlank()) date = page.date
            hasMore = page.hasMore && fresh.isNotEmpty() && actors.size < 300 &&
                (page.nextOffset > offset || page.sessionId != session)
            offset = page.nextOffset
            session = page.sessionId
        } catch (e: CancellationException) {
            throw e
        } catch (e: UnsupportedOperationException) {
            retryable = false
            error = e.message ?: "此片源不支持剧星榜"
        } catch (e: Exception) {
            error = "检查网络后重试，或更换片源"
        } finally {
            loading = false
        }
    }
    LaunchedEffect(Unit) { load() }

    fun open(actor: HGRankedActor) {
        worksJob?.cancel()
        opened = actor
        worksLoading = true
        worksMessage = null
        worksJob = scope.launch {
            try {
                val works = source.actorWorks(actor.id)
                when {
                    works == null -> worksMessage = "此片源不支持查看演员作品"
                    works.isEmpty() -> worksMessage = "此片源暂未收录演员作品"
                    else -> {
                        works.forEach { Catalog.rememberPreview(it.seriesId, it.title, it.cover) }
                        navigate(TvRoutes.collection("${actor.name}的作品", works.map { it.seriesId }))
                    }
                }
            } catch (e: CancellationException) {
                throw e
            } catch (e: Exception) {
                worksMessage = "无法加载演员作品，请重试"
            } finally {
                if (opened === actor) worksLoading = false
            }
        }
    }

    val shown = actors.filter { selected == ActorGender.All || it.gender == selected }
    Column(Modifier.fillMaxWidth(), verticalArrangement = Arrangement.spacedBy(TvDimens.spaceMd)) {
        if (date.isNotBlank()) Text("统计截至 $date", color = IdjThemeColors.secondary, fontSize = TvDimens.textMeta)
        if (actors.isNotEmpty()) DiscoverChipLine("演员", "$prefix:gender", "$prefix:gender:${selected.name}",
            ActorGender.entries.map { gender -> Triple("$prefix:gender:${gender.name}", gender.label) { selected = gender } })
        if (shown.isNotEmpty()) {
            val top = if (selected == ActorGender.All) shown.take(3) else emptyList()
            if (top.isNotEmpty()) {
                val podium = if (top.size == 3) listOf(top[1], top[0], top[2]) else top
                ActorRow(podium, prefix, true, ::open)
            }
            shown.drop(top.size).chunked(2).forEach { ActorRow(it, prefix, false, ::open) }
        }
        opened?.let { actor ->
            if (worksLoading || worksMessage != null) {
                val message = if (worksLoading) "正在加载作品…" else worksMessage.orEmpty()
                Text("${actor.name}：$message", color = IdjThemeColors.secondary, fontSize = TvDimens.textMeta)
            }
        }
        when {
            loading -> if (actors.isEmpty()) {
                ActorPodiumSkeleton()
            } else {
                Text("正在加载剧星榜…", color = IdjThemeColors.secondary, fontSize = TvDimens.textMeta)
            }
            error != null -> TvEmptyState(if (retryable) "无法加载剧星榜" else "此片源不支持剧星榜", message = error,
                action = if (retryable) Triple("重试", "$prefix:retry", { scope.launch { load() }; Unit })
                    else Triple("片源管理", "$prefix:sources", { navigate(TvRoutes.SOURCES) }))
            shown.isEmpty() -> TvEmptyState(if (actors.isEmpty()) "剧星榜暂时没有内容" else "已加载的榜单中没有符合条件的演员",
                message = if (hasMore) "加载更多演员后再查看" else null)
        }
        if (hasMore && error == null && actors.isNotEmpty()) {
            TvButton(key = "$prefix:more", text = if (loading) "加载中…" else "加载更多演员", onClick = {
                if (!loading) scope.launch { load() }
            })
        }
    }
}

private const val ACTOR_PODIUM_SIZE = 3
private val ActorPodiumAvatarSize = 62.dp
private const val ACTOR_SCORE_WIDTH = 0.6f

@Composable
private fun ActorPodiumSkeleton() {
    Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.spacedBy(TvDimens.spaceLg)) {
        repeat(ACTOR_PODIUM_SIZE) { ActorPodiumSkeletonCard(Modifier.weight(1f)) }
    }
}

@Composable
private fun ActorPodiumSkeletonCard(modifier: Modifier) {
    Row(
        modifier.background(IdjThemeColors.surface, RoundedCornerShape(TvDimens.cardRadius)).padding(TvDimens.spaceMd),
        verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.spacedBy(TvDimens.spaceMd),
    ) {
        TvSkeletonBlock(Modifier.size(TvDimens.spaceMd, TvDimens.spaceLg))
        TvSkeletonBlock(Modifier.size(ActorPodiumAvatarSize), ActorPodiumAvatarSize / 2)
        Column(Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(TvDimens.spaceXs)) {
            TvSkeletonBlock(Modifier.fillMaxWidth().height(TvDimens.spaceLg))
            TvSkeletonBlock(Modifier.fillMaxWidth(ACTOR_SCORE_WIDTH).height(TvDimens.spaceMd))
        }
    }
}

@Composable
private fun ActorRow(actors: List<HGRankedActor>, prefix: String, podium: Boolean, open: (HGRankedActor) -> Unit) {
    Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.spacedBy(TvDimens.spaceLg)) {
        actors.forEach { actor ->
            val c = IdjThemeColors
            val shape = RoundedCornerShape(TvDimens.cardRadius)
            val focus = tvFocus(key = "$prefix:person:${actor.id}", onClick = { open(actor) }, shape = shape)
            val secondary = if (focus.focused) c.elevated else c.secondary
            Row(focus.modifier.weight(1f).background(if (focus.focused) c.text else c.elevated, shape).padding(TvDimens.spaceMd),
                verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(TvDimens.spaceMd)) {
                Text(actor.rank.toString(), color = if (focus.focused) c.bg else c.rankColor(actor.rank),
                    fontSize = TvDimens.textTitle, fontWeight = FontWeight.ExtraBold)
                Box(Modifier.size(if (podium) ActorPodiumAvatarSize else 40.dp).clip(CircleShape).background(if (focus.focused) c.elevated else c.bg),
                    contentAlignment = Alignment.Center) {
                    Text(actor.name.take(1), color = c.secondary)
                    AsyncImage(actor.avatar, null, Modifier.fillMaxSize(), contentScale = ContentScale.Crop)
                }
                Column(Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(2.dp)) {
                    TvEllipsis(actor.name, if (focus.focused) c.bg else c.text, TvDimens.textTitle, FontWeight.Bold)
                    if (actor.score.isNotBlank()) TvEllipsis(actor.score, secondary, TvDimens.textMeta)
                    if (actor.works.isNotEmpty()) TvEllipsis(actor.works.joinToString(" / "), secondary, TvDimens.textSmall)
                }
            }
        }
        repeat((if (podium) 3 else 2) - actors.size) { Spacer(Modifier.weight(1f)) }
    }
}
