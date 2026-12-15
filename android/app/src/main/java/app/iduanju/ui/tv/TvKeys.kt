package app.iduanju.ui.tv

import androidx.compose.ui.input.key.Key
import androidx.compose.ui.input.key.KeyEvent
import androidx.compose.ui.input.key.key
import androidx.compose.ui.input.key.KeyEventType
import androidx.compose.ui.input.key.type

/** 遥控器按键的统一抽象：方向键、OK、返回、媒体键。 */
sealed interface TvKey {
    enum class Direction { Up, Down, Left, Right }

    data class Move(val direction: Direction) : TvKey
    data object Ok : TvKey
    data object Back : TvKey
    data object MediaPlayPause : TvKey
    data object MediaFastForward : TvKey
    data object MediaRewind : TvKey
}

/** 把 Compose 的 KeyEvent 映射为 [TvKey]；不认识的键返回 null。 */
object TvKeys {
    fun from(event: KeyEvent): TvKey? = when (event.key) {
        Key.DirectionUp -> TvKey.Move(TvKey.Direction.Up)
        Key.DirectionDown -> TvKey.Move(TvKey.Direction.Down)
        Key.DirectionLeft -> TvKey.Move(TvKey.Direction.Left)
        Key.DirectionRight -> TvKey.Move(TvKey.Direction.Right)
        Key.DirectionCenter, Key.Enter, Key.NumPadEnter -> TvKey.Ok
        Key.Back, Key.Escape -> TvKey.Back
        Key.MediaPlayPause -> TvKey.MediaPlayPause
        Key.MediaFastForward -> TvKey.MediaFastForward
        Key.MediaRewind -> TvKey.MediaRewind
        else -> null
    }

    fun isKeyDown(event: KeyEvent): Boolean = event.type == KeyEventType.KeyDown
}
