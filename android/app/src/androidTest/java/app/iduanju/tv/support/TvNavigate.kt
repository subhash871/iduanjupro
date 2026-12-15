package app.iduanju.tv.support

import androidx.compose.ui.input.key.Key
import androidx.compose.ui.test.junit4.AndroidComposeTestRule
import androidx.compose.ui.test.hasTestTag
import kotlin.math.abs

private const val NAVIGATE_MAX_STEPS = 40
private const val ROW_TOLERANCE_PX = 24f

/** 用方向键把焦点移到指定 key（对应原型 navigate.mjs）：按当前与目标的屏幕位置选方向，走不通时报出卡住的位置。 */
fun AndroidComposeTestRule<*, *>.navigateTo(target: String): Unit {
    var visited = HashSet<String>()
    for (step in 0 until NAVIGATE_MAX_STEPS) {
        val current = focusedTag()
        if (current == target) return
        val from = boundsOf(current ?: return throwError("没有焦点"))
        val to = boundsOf(target)
        val dy = to.center.y - from.center.y
        val dx = to.center.x - from.center.x
        val vertical = if (dy > 0) Key.DirectionDown else Key.DirectionUp
        val horizontal = if (dx > 0) Key.DirectionRight else Key.DirectionLeft
        val directions = if (abs(dy) > ROW_TOLERANCE_PX) listOf(vertical, horizontal) else listOf(horizontal, vertical)
        val isRevisit = !visited.add(current ?: "")
        val moved = (if (isRevisit) directions.reversed() else directions).any { key -> press(key); focusedTag() != current }
        if (!moved) throwError("方向键无法从 $current 走向 $target")
    }
    throwError("按了 $NAVIGATE_MAX_STEPS 次方向键仍未到达 $target（当前 ${focusedTag()}）")
}

private fun AndroidComposeTestRule<*, *>.boundsOf(tag: String) =
    onAllNodes(hasTestTag(tag), useUnmergedTree = true).fetchSemanticsNodes().firstOrNull()?.boundsInRoot ?: throw AssertionError("页面上没有焦点目标 $tag（当前 ${focusedTag()}）")

private fun throwError(message: String): Nothing = throw AssertionError(message)
