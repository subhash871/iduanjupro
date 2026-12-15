package app.iduanju.ui.tv.components

import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.BoxWithConstraints
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.aspectRatio
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.runtime.Composable
import androidx.compose.ui.Modifier
import androidx.compose.ui.unit.Dp
import app.iduanju.ui.theme.IdjThemeColors
import app.iduanju.ui.tv.theme.TvDimens

private const val DEFAULT_COLUMNS = 8
private const val POSTER_RATIO = 3f / 4f
private const val TITLE_FRACTION = 0.8f
private const val META_FRACTION = 0.55f

@Composable
internal fun TvSkeletonBlock(modifier: Modifier, radius: Dp = TvDimens.tagRadius) {
    Box(modifier.background(IdjThemeColors.elevated, RoundedCornerShape(radius)))
}

@Composable
internal fun TvPosterSkeletonRow(modifier: Modifier = Modifier, maxColumns: Int = DEFAULT_COLUMNS) {
    BoxWithConstraints(modifier.fillMaxWidth()) {
        val gap = TvDimens.spaceLg
        val columns = ((maxWidth + gap) / (TvDimens.posterWidth + gap)).toInt().coerceIn(1, maxColumns)
        val width = minOf(TvDimens.posterWidth, maxWidth)
        Row(horizontalArrangement = Arrangement.spacedBy(gap)) {
            repeat(columns) { TvPosterSkeleton(width) }
        }
    }
}

@Composable
private fun TvPosterSkeleton(width: Dp) {
    Column(Modifier.width(width), verticalArrangement = Arrangement.spacedBy(TvDimens.spaceXs)) {
        TvSkeletonBlock(Modifier.fillMaxWidth().aspectRatio(POSTER_RATIO), TvDimens.posterRadius)
        TvSkeletonBlock(Modifier.fillMaxWidth(TITLE_FRACTION).height(TvDimens.spaceMd))
        TvSkeletonBlock(Modifier.fillMaxWidth(META_FRACTION).height(TvDimens.spaceSm))
    }
}
