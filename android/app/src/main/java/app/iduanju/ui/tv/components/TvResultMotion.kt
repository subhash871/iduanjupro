package app.iduanju.ui.tv.components

import androidx.compose.animation.core.Animatable
import androidx.compose.animation.core.tween
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.remember
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.CompositingStrategy
import androidx.compose.ui.graphics.graphicsLayer

private const val RESULT_FADE_MS = 150

/** Draw-only reveal: the results join layout and the focus registry immediately. */
@Composable
internal fun rememberTvResultReveal(resultKey: Any?, ready: Boolean = true): Modifier {
    if (android.os.Build.VERSION.SDK_INT <= android.os.Build.VERSION_CODES.M) return Modifier
    val opacity = remember(resultKey) { Animatable(0f) }
    LaunchedEffect(opacity, ready) {
        if (ready && opacity.value < 1f) opacity.animateTo(1f, tween(RESULT_FADE_MS))
    }
    return Modifier.graphicsLayer {
        alpha = opacity.value
        compositingStrategy = CompositingStrategy.ModulateAlpha
    }
}
