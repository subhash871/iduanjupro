package app.iduanju.ui.tv.player

import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.relocation.BringIntoViewRequester
import androidx.compose.foundation.relocation.bringIntoViewRequester
import androidx.compose.runtime.Composable
import androidx.compose.runtime.DisposableEffect
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.key
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.semantics.onClick
import androidx.compose.ui.semantics.selected
import androidx.compose.ui.semantics.semantics
import app.iduanju.BuildConfig
import app.iduanju.ui.UiEvidence
import app.iduanju.ui.tv.TvKey
import app.iduanju.ui.tv.TvKeys
import app.iduanju.ui.tv.components.LocalTvOverlayHost
import app.iduanju.ui.tv.components.TvMenuOption
import app.iduanju.ui.tv.components.TvMenuRow
import app.iduanju.ui.tv.focus.tvFocus
import app.iduanju.ui.tv.theme.TvDimens

internal const val SPEED_MENU_FOCUS_KEY = "player:menu-speed"
internal const val QUALITY_MENU_FOCUS_KEY = "player:menu-quality"

@Composable
internal fun TvPlayerMenu(focusKey: String, options: List<TvMenuOption>) {
    val host = LocalTvOverlayHost.current
    val layer = host.top ?: return
    var activeIndex by remember(layer) { mutableIntStateOf(options.indexOfFirst { it.isSelected }.coerceAtLeast(0)) }
    val select: (TvMenuOption) -> Unit = { option -> host.close(layer); option.onSelect() }
    val focus = tvFocus(focusKey, { select(options[activeIndex]) }, showFocusRing = false, scaleOnFocus = false)
    DisposableEffect(layer) {
        layer.onKey = { event ->
            when (val key = TvKeys.from(event)) {
                is TvKey.Move -> { activeIndex = nextMenuRow(activeIndex, options.lastIndex, key.direction); true }
                TvKey.Ok -> { select(options[activeIndex]); true }
                TvKey.Back -> { host.close(layer); true }
                else -> false
            }
        }
        onDispose { layer.onKey = null }
    }
    Column(focus.modifier, verticalArrangement = Arrangement.spacedBy(TvDimens.spaceXs)) {
        options.forEachIndexed { index, option ->
            key(option.key) { TvPlayerMenuRow(option, index == activeIndex, focus.focused, select) }
        }
    }
}

private fun nextMenuRow(index: Int, lastIndex: Int, direction: TvKey.Direction): Int = when (direction) {
    TvKey.Direction.Up -> (index - 1).coerceAtLeast(0)
    TvKey.Direction.Down -> (index + 1).coerceAtMost(lastIndex)
    TvKey.Direction.Left, TvKey.Direction.Right -> index
}

@Composable
private fun TvPlayerMenuRow(option: TvMenuOption, highlighted: Boolean, menuFocused: Boolean, select: (TvMenuOption) -> Unit) {
    val requester = remember { BringIntoViewRequester() }
    val rowKey = "menu:${option.key}"
    LaunchedEffect(highlighted, menuFocused) {
        if (highlighted && menuFocused) {
            if (BuildConfig.DEBUG) UiEvidence.onTvFocus?.invoke(rowKey)
            requester.bringIntoView()
        }
    }
    val modifier = Modifier.bringIntoViewRequester(requester).testTag(rowKey).semantics(mergeDescendants = true) {
        selected = option.isSelected
        onClick { select(option); true }
    }
    TvMenuRow(option, highlighted, modifier)
}
