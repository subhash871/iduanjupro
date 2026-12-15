package app.iduanju.ui.tv.search

import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.text.BasicTextField
import androidx.compose.foundation.text.KeyboardActions
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.focus.FocusRequester
import androidx.compose.ui.focus.focusRequester
import androidx.compose.ui.focus.onFocusChanged
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.SolidColor
import androidx.compose.ui.platform.LocalSoftwareKeyboardController
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.text.TextStyle
import androidx.compose.ui.text.input.ImeAction
import androidx.compose.ui.unit.dp
import app.iduanju.ui.theme.IdjThemeColors
import app.iduanju.ui.tv.TvKey
import app.iduanju.ui.tv.components.TvButton
import app.iduanju.ui.tv.components.TvChip
import app.iduanju.ui.tv.components.TvEllipsis
import app.iduanju.ui.tv.components.TvIcon
import app.iduanju.ui.tv.components.TvIconView
import app.iduanju.ui.tv.focus.LocalTvHooks
import app.iduanju.ui.tv.focus.TvCatchAll
import app.iduanju.ui.tv.focus.tvFocus
import app.iduanju.ui.tv.theme.TvDimens

/** 搜索页的两栏都是全高入口：左右键跨栏，回到另一栏上次停留的位置（§4 第 6 条）。 */
val SEARCH_SIDE = TvCatchAll("search-side")
val SEARCH_MAIN = TvCatchAll("search-main")
const val FIELD_KEY = "search:field"
const val SUBMIT_KEY = "search:submit"
private const val SIDE_ZONE = "search:side"
private val PillShape = RoundedCornerShape(50)
private val FieldBorder = Color.White.copy(alpha = 0.13f)
private const val AUTOSUBMIT_DELAY_MS = 400L

/** 输入内容变化后自动搜索（原型是输入即结果）；输入法打开时不打断。 */
@Composable
fun SearchAutoSubmit(vm: TvSearchState, sources: List<app.iduanju.ui.tv.source.TvSource>) {
    LaunchedEffect(vm.query.trim(), vm.sourceId, sources, vm.submitVersion) {
        kotlinx.coroutines.delay(AUTOSUBMIT_DELAY_MS)
        vm.search(sources)
    }
    LaunchedEffect(vm.query.trim(), vm.sourceId, sources, vm.submitVersion) {
        kotlinx.coroutines.delay(AUTOSUBMIT_DELAY_MS)
        vm.loadSuggestions(sources)
    }
}

/**
 * 搜索框：获得焦点后按 OK 调起系统输入法（开发说明 §8 第 3 条），输入过程中右侧实时给结果、下方给联想。
 * 输入法打开时方向键交给输入框与输入法；关闭后焦点回到搜索框。
 */
@Composable
fun SearchField(vm: TvSearchState, placeholder: String, onSubmit: () -> Unit) {
    val hooks = LocalTvHooks.current
    val keyboard = LocalSoftwareKeyboardController.current
    hooks.isTextInputActive = vm.isEditing
    Row(Modifier.fillMaxWidth(), verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(TvDimens.spaceMd)) {
        Box(Modifier.weight(1f)) {
            if (vm.isEditing) TextField(vm, placeholder, keyboard, onSubmit)
            else FieldButton(vm, placeholder) { vm.isEditing = true }
        }
        TvButton(key = SUBMIT_KEY, text = "搜索", onClick = { keyboard?.hide(); vm.isEditing = false; onSubmit() }, zone = SIDE_ZONE, nav = mapOf(TvKey.Direction.Up to FIELD_KEY))
    }
}

@Composable
private fun FieldButton(vm: TvSearchState, placeholder: String, onClick: () -> Unit) {
    val focus = tvFocus(key = FIELD_KEY, onClick = onClick, shape = PillShape, zone = SIDE_ZONE)
    val bg = if (focus.focused) IdjThemeColors.text else Color.White.copy(alpha = 0.07f)
    val tint = if (focus.focused) IdjThemeColors.bg else IdjThemeColors.text
    Row(
        focus.modifier.fillMaxWidth().height(36.dp).background(bg, PillShape).border(1.dp, FieldBorder, PillShape).padding(horizontal = TvDimens.spaceLg),
        verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(TvDimens.spaceSm),
    ) {
        TvIconView(TvIcon.Search, tint = if (focus.focused) IdjThemeColors.bg else IdjThemeColors.secondary)
        TvEllipsis(vm.query.ifEmpty { placeholder }, color = if (vm.query.isEmpty() && !focus.focused) IdjThemeColors.secondary else tint, fontSize = TvDimens.textBody, modifier = Modifier.weight(1f))
    }
}

@Composable
private fun TextField(vm: TvSearchState, placeholder: String, keyboard: androidx.compose.ui.platform.SoftwareKeyboardController?, onSubmit: () -> Unit) {
    val c = IdjThemeColors
    val requester = remember { FocusRequester() }
    var hadFocus by remember { mutableStateOf(false) }
    LaunchedEffect(Unit) { requester.requestFocus() }
    BasicTextField(
        value = vm.query,
        onValueChange = { vm.query = it },
        modifier = Modifier.fillMaxWidth().height(36.dp).background(c.text, PillShape).border(1.dp, FieldBorder, PillShape).padding(horizontal = TvDimens.spaceLg)
            .focusRequester(requester).onFocusChanged { state ->
                if (state.hasFocus) {
                    hadFocus = true
                    keyboard?.show()
                } else if (hadFocus) {
                    vm.isEditing = false
                }
            }
            .testTag(FIELD_KEY),
        textStyle = TextStyle(color = c.bg, fontSize = TvDimens.textBody),
        cursorBrush = SolidColor(c.bg),
        singleLine = true,
        keyboardOptions = KeyboardOptions(imeAction = ImeAction.Search),
        keyboardActions = KeyboardActions(onSearch = { keyboard?.hide(); vm.isEditing = false; onSubmit() }),
        decorationBox = { inner -> FieldDecoration(placeholder, vm.query.isEmpty(), inner) },
    )
}

@Composable
private fun FieldDecoration(placeholder: String, isEmpty: Boolean, inner: @Composable () -> Unit) {
    val c = IdjThemeColors
    Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(TvDimens.spaceSm)) {
        TvIconView(TvIcon.Search, tint = c.bg)
        Box(Modifier.weight(1f), contentAlignment = Alignment.CenterStart) {
            if (isEmpty) TvEllipsis(placeholder, color = c.bg.copy(alpha = 0.6f), fontSize = TvDimens.textBody)
            inner()
        }
    }
}

/** 联想列表（PluginVideo.suggestions）：按 OK 填入输入框并搜索。 */
@Composable
fun SearchSuggestions(suggestions: List<app.iduanju.core.hongguo.HGSeries>, onPick: (String) -> Unit) {
    if (suggestions.isEmpty()) return
    Column(Modifier.padding(top = TvDimens.spaceMd), verticalArrangement = Arrangement.spacedBy(TvDimens.spaceXs)) {
        suggestions.forEachIndexed { index, s ->
            TvChip(key = "search:suggest:$index", label = s.title, onClick = { onPick(s.title) }, zone = "search:suggest", modifier = Modifier.fillMaxWidth())
        }
    }
}
