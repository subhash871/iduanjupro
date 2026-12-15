package app.iduanju.ui.tv.components

import androidx.compose.foundation.horizontalScroll
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.runtime.Composable
import androidx.compose.runtime.CompositionLocalProvider
import androidx.compose.runtime.DisposableEffect
import androidx.compose.runtime.remember
import androidx.compose.ui.Modifier
import androidx.compose.ui.layout.boundsInRoot
import androidx.compose.ui.layout.onGloballyPositioned
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import app.iduanju.ui.tv.focus.LocalTvClipId
import app.iduanju.ui.tv.focus.LocalTvRegistry
import app.iduanju.ui.tv.theme.TvDimens

/**
 * 横向滚动行：上报自己的可视范围，让引擎知道哪些卡片已被裁到屏幕外（§4 第 5 条）。
 * 行内所有卡片都已组合，左右键由引擎在行内移动。
 */
@Composable
fun TvClipRow(
    scroll: androidx.compose.foundation.ScrollState,
    modifier: Modifier = Modifier,
    contentPadding: PaddingValues = PaddingValues(0.dp),
    content: @Composable () -> Unit,
) {
    val registry = LocalTvRegistry.current
    val clipId = remember { android.view.View.generateViewId() }
    DisposableEffect(clipId) { onDispose { registry.removeClip(clipId) } }
    CompositionLocalProvider(LocalTvClipId provides clipId) {
        Row(
            modifier.fillMaxWidth().onGloballyPositioned { registry.setClip(clipId, it.boundsInRoot()) }
                .horizontalScroll(scroll).padding(contentPadding),
            horizontalArrangement = Arrangement.spacedBy(TvDimens.spaceLg),
        ) { content() }
    }
}

/**
 * 横向货架：一行卡片，行尾是「全部」卡片（电视端把原版标题右侧的「全部」移到行尾）。
 * 区块标题由调用方用 HomeShelfTitle 绘制；[title] 只作货架的滚动记忆标识。
 * @param cards 卡片内容，每张自带焦点 key
 * @param action 行尾「全部」：label、key、回调
 * @param actionHeight 行尾操作块与货架封面同高
 */
@Composable
fun TvShelf(
    title: String?,
    scroll: androidx.compose.foundation.ScrollState,
    modifier: Modifier = Modifier,
    action: Triple<String, String, () -> Unit>? = null,
    actionHeight: Dp = TvDimens.posterWidth * 4f / 3f,
    cards: @Composable () -> Unit,
) {
    Column(modifier) {
        TvClipRow(scroll, Modifier, PaddingValues(horizontal = 10.dp, vertical = 12.dp)) {
            cards()
            action?.let { (label, key, onClick) -> TvShelfMoreTile(key = key, label = label, onClick = onClick, tileHeight = actionHeight) }
        }
    }
}
