package app.iduanju.ui.tv.search

import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import androidx.compose.ui.zIndex
import app.iduanju.ui.theme.IdjThemeColors
import app.iduanju.ui.tv.components.TvIcon
import app.iduanju.ui.tv.components.TvIconView
import app.iduanju.ui.tv.focus.tvFocus
import app.iduanju.ui.tv.theme.TvDimens

private const val KEYBOARD_ZONE = "search:keyboard"
private const val KEY_COLUMNS = 6
private val KeyHeight = 36.dp
private val KeyShape = RoundedCornerShape(TvDimens.cellRadius)
private val BoardShape = RoundedCornerShape(TvDimens.cardRadius)
private val CharacterRows = SEARCH_CHARACTERS.chunked(KEY_COLUMNS).map { row ->
    row.map { SearchKey(it.toString(), it.toString()) }
}
private val ActionRow = listOf(SearchKey(SEARCH_CLEAR, "清空"), SearchKey(SEARCH_BACKSPACE, "退格"))

private data class SearchKey(val id: String, val label: String)

@Composable
internal fun SearchKeyboard(onEdit: (String) -> Unit) {
    val colors = IdjThemeColors
    Column(
        Modifier.fillMaxWidth().padding(top = TvDimens.spaceMd).testTag(KEYBOARD_ZONE)
            .background(colors.surface, BoardShape).border(1.dp, colors.elevated, BoardShape)
            .padding(TvDimens.spaceMd),
        verticalArrangement = Arrangement.spacedBy(TvDimens.spaceXs),
    ) {
        CharacterRows.forEach { keys -> KeyboardRow(keys, onEdit) }
        KeyboardRow(ActionRow, onEdit)
    }
}

@Composable
private fun KeyboardRow(keys: List<SearchKey>, onEdit: (String) -> Unit) {
    Row(horizontalArrangement = Arrangement.spacedBy(TvDimens.spaceXs)) {
        keys.forEach { key -> KeyboardButton(key, Modifier.weight(1f)) { onEdit(key.id) } }
    }
}

@Composable
private fun KeyboardButton(key: SearchKey, modifier: Modifier, onClick: () -> Unit) {
    val focus = tvFocus(key = "search:key:${key.id}", onClick = onClick, shape = KeyShape, zone = KEYBOARD_ZONE, showFocusRing = false)
    val colors = IdjThemeColors
    val isAction = key.id != key.label
    val background = if (focus.focused) colors.text else colors.elevated
    val foreground = if (focus.focused) colors.bg else if (isAction) colors.secondary else colors.text
    Row(
        modifier.zIndex(if (focus.focused) 1f else 0f).then(focus.modifier).height(KeyHeight)
            .background(background, KeyShape),
        horizontalArrangement = Arrangement.spacedBy(TvDimens.spaceXs, Alignment.CenterHorizontally),
        verticalAlignment = Alignment.CenterVertically,
    ) {
        if (key.id == SEARCH_CLEAR) TvIconView(TvIcon.Delete, tint = foreground)
        if (key.id == SEARCH_BACKSPACE) Text("⌫", color = foreground, fontSize = TvDimens.textTab)
        Text(key.label, color = foreground, fontSize = if (isAction) TvDimens.textMeta else TvDimens.textTab, fontWeight = FontWeight.SemiBold)
    }
}
