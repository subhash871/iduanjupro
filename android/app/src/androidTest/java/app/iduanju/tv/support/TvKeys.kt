@file:OptIn(ExperimentalTestApi::class)

package app.iduanju.tv.support

import androidx.compose.ui.semantics.SemanticsProperties
import androidx.compose.ui.semantics.getOrNull
import androidx.compose.ui.test.SemanticsMatcher
import androidx.compose.ui.test.hasTestTag
import androidx.compose.ui.test.junit4.AndroidComposeTestRule
import androidx.compose.ui.test.ExperimentalTestApi
import androidx.compose.ui.test.onRoot
import androidx.compose.ui.test.performKeyInput
import androidx.compose.ui.input.key.Key
import org.junit.Assert.assertEquals

/** 原型测试的 MAX_STEPS。 */
const val MAX_STEPS = 14

/** 读取当前焦点节点的 testTag（与原型 Focus.currentKey 对应）。 */
fun AndroidComposeTestRule<*, *>.focusedTag(): String? {
    val tagged = SemanticsMatcher.keyIsDefined(SemanticsProperties.TestTag)
    return onAllNodes(tagged, useUnmergedTree = true).fetchSemanticsNodes()
        .firstOrNull { it.config.getOrNull(SemanticsProperties.Focused) == true }
        ?.config?.get(SemanticsProperties.TestTag)
}

/** 任何时刻都恰好有一个可见焦点（开发说明 §4 第 1 条）。 */
fun AndroidComposeTestRule<*, *>.assertSingleFocus(label: String) {
    val focused = SemanticsMatcher("focused") { it.config.getOrNull(SemanticsProperties.Focused) == true }
    val count = onAllNodes(focused, useUnmergedTree = true).fetchSemanticsNodes().size
    assertEquals("$label：应恰好有一个焦点元素", 1, count)
}

/** 节点的文字（按钮文案、提示等）。 */
/** 合并树：带 testTag 的容器会把子 Text 合并进来（按钮文案、提示等）。 */
fun AndroidComposeTestRule<*, *>.textOf(tag: String): String? =
    onAllNodes(hasTestTag(tag)).fetchSemanticsNodes().firstOrNull()
        ?.config?.getOrNull(SemanticsProperties.Text)?.joinToString("") { it.text }

fun AndroidComposeTestRule<*, *>.hasTag(tag: String): Boolean =
    onAllNodes(hasTestTag(tag), useUnmergedTree = true).fetchSemanticsNodes().isNotEmpty()

/** 只发遥控器按键：方向键、OK、返回。 */
fun AndroidComposeTestRule<*, *>.press(key: Key) {
    onRoot().performKeyInput { keyDown(key); keyUp(key) }
    waitForIdle()
}

/** 反复按同一个键，直到焦点 key 满足条件；返回最终 key（对应原型 pressUntil）。 */
fun AndroidComposeTestRule<*, *>.pressUntil(key: Key, label: String, predicate: (String) -> Boolean): String {
    repeat(MAX_STEPS) {
        val current = focusedTag()
        if (current != null && predicate(current)) return current
        press(key)
    }
    throw AssertionError("按 $key $MAX_STEPS 次仍未到达：$label（当前焦点 ${focusedTag()}）")
}
