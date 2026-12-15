package app.iduanju.ui.tv.components

import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.text.BasicTextField
import androidx.compose.foundation.text.KeyboardActions
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.DisposableEffect
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.runtime.withFrameNanos
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.focus.FocusRequester
import androidx.compose.ui.focus.focusRequester
import androidx.compose.ui.focus.onFocusChanged
import androidx.compose.ui.graphics.SolidColor
import androidx.compose.ui.platform.LocalSoftwareKeyboardController
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.text.TextRange
import androidx.compose.ui.text.TextStyle
import androidx.compose.ui.text.input.ImeAction
import androidx.compose.ui.text.input.KeyboardType
import androidx.compose.ui.text.input.PasswordVisualTransformation
import androidx.compose.ui.text.input.TextFieldValue
import androidx.compose.ui.text.input.VisualTransformation
import androidx.compose.ui.unit.dp
import app.iduanju.ui.theme.IdjThemeColors
import app.iduanju.ui.tv.TvKey
import app.iduanju.ui.tv.TvKeys
import app.iduanju.ui.tv.focus.LocalTvHooks
import app.iduanju.ui.tv.theme.TvDimens

private val TextFieldHeight = 36.dp
private val FieldShape = RoundedCornerShape(TvDimens.cellRadius)

@Composable
internal fun TvSystemTextField(session: TvTextEntrySession, host: TvOverlayHost, onDone: () -> Unit) {
    val modifier = systemFieldModifier(session, host)
    var field by remember { mutableStateOf(fieldValueAtEnd(session.value)) }
    val displayed = if (field.text == session.value) field else fieldValueAtEnd(session.value)
    BasicTextField(
        value = displayed,
        onValueChange = { field = it; session.value = it.text },
        modifier = modifier,
        textStyle = TextStyle(color = IdjThemeColors.bg, fontSize = TvDimens.textBody),
        cursorBrush = SolidColor(IdjThemeColors.bg),
        singleLine = true,
        keyboardOptions = KeyboardOptions(imeAction = ImeAction.Done,
            keyboardType = if (session.spec.isSecret) KeyboardType.Password else KeyboardType.Text),
        keyboardActions = KeyboardActions(onDone = { onDone() }),
        visualTransformation = if (session.spec.isSecret) PasswordVisualTransformation() else VisualTransformation.None,
        decorationBox = { inner -> SystemFieldDecoration(session, inner) },
    )
}

private fun fieldValueAtEnd(text: String) = TextFieldValue(text, TextRange(text.length))

@Composable
private fun systemFieldModifier(session: TvTextEntrySession, host: TvOverlayHost): Modifier {
    val hooks = LocalTvHooks.current
    val keyboard = LocalSoftwareKeyboardController.current
    val requester = remember { FocusRequester() }
    var hadFocus by remember { mutableStateOf(false) }
    val layer = host.top
    DisposableEffect(layer) {
        hooks.isTextInputActive = true
        layer?.onKey = { event ->
            val isBack = TvKeys.from(event) == TvKey.Back
            if (isBack) {
                session.shouldRestoreFieldFocus = true
                session.isEditing = false
            }
            isBack
        }
        onDispose { layer?.onKey = null; hooks.isTextInputActive = false; keyboard?.hide() }
    }
    LaunchedEffect(requester) {
        requester.requestFocus()
        withFrameNanos { }
        keyboard?.show()
    }
    return Modifier.fillMaxWidth().height(TextFieldHeight).background(IdjThemeColors.text, FieldShape)
        .padding(horizontal = TvDimens.spaceMd).focusRequester(requester)
        .onFocusChanged { state ->
            if (state.hasFocus) hadFocus = true
            else if (hadFocus) session.isEditing = false
        }.testTag(TEXT_FIELD_KEY)
}

@Composable
private fun SystemFieldDecoration(session: TvTextEntrySession, inner: @Composable () -> Unit) {
    Box(contentAlignment = Alignment.CenterStart) {
        if (session.value.isEmpty()) {
            Text(session.spec.placeholder, color = IdjThemeColors.elevated, fontSize = TvDimens.textBody, maxLines = 1)
        }
        inner()
    }
}
