package app.iduanju.ui.tv.components

import android.os.Handler
import android.os.Looper
import androidx.compose.foundation.Image
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.RowScope
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.shape.RoundedCornerShape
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
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import app.iduanju.music.LocalQrCode
import app.iduanju.ui.theme.IdjThemeColors
import app.iduanju.ui.tv.focus.LocalTvFocusScope
import app.iduanju.ui.tv.focus.LocalTvRegistry
import app.iduanju.ui.tv.focus.tvFocus
import app.iduanju.ui.tv.theme.TvDimens
import kotlinx.coroutines.delay

private val CHARACTER_ROWS = listOf("1234567890", "qwertyuiop", "asdfghjkl@", "zxcvbnm.-_")
private const val ACTION_ROW_SYMBOLS = ":/"
private const val KEY_PREFIX = "text:key:"
private const val SECRET_DOT = "•"
private const val REVEAL_LAST_MS = 1_200L
private const val HINT = "按 OK 打开系统输入法，也可用屏幕键盘或手机扫码输入"
internal const val TEXT_FIELD_KEY = "text:field"
private val KeyShape = RoundedCornerShape(TvDimens.cellRadius)
private val TextEntrySheetWidth = 536.dp
private val QrCardWidth = 138.dp

/** 屏幕文字输入弹层的参数。 */
data class TvTextEntrySpec(
    val title: String,
    val value: String = "",
    val placeholder: String = "",
    val isSecret: Boolean = false,
    val snippets: List<String> = emptyList(),
    val onSubmit: (String) -> Unit,
)

/** 一次输入会话：值、大写状态与密码的末字符短暂明文。 */
class TvTextEntrySession(val spec: TvTextEntrySpec, initial: String) {
    var value by mutableStateOf(initial)
    var isEditing by mutableStateOf(false)
    internal var shouldRestoreFieldFocus by mutableStateOf(false)
    var isShifted by mutableStateOf(false)
    var isRevealing by mutableStateOf(false)
}

/** 打开文字输入弹层：「完成」先关闭弹层再回调 onSubmit，返回键取消时不回调。可在按键回调里直接调用。 */
fun openTextEntry(host: TvOverlayHost, spec: TvTextEntrySpec) {
    val session = TvTextEntrySession(spec, spec.value)
    host.open(
        TvOverlaySpec(
            title = spec.title,
            subtitle = HINT,
            variant = TvOverlayVariant.Center,
            autofocusKey = TEXT_FIELD_KEY,
            centerWidth = TextEntrySheetWidth,
        ) { TvTextEntryBody(session, host) },
    )
}

@Composable
private fun TvTextEntryBody(session: TvTextEntrySession, host: TvOverlayHost) {
    val mainHandler = remember { Handler(Looper.getMainLooper()) }
    var qrUrl by remember(session) { mutableStateOf<String?>(null) }
    var lanEndpoint by remember(session) { mutableStateOf<String?>(null) }

    DisposableEffect(session) {
        val srv = runCatching {
            TvLanInputServer(
                fieldTitle = session.spec.title,
                placeholder = session.spec.placeholder,
                isSecret = session.spec.isSecret,
                initialValueProvider = { session.value },
                onReceive = { pushed, submitNow ->
                    mainHandler.post {
                        session.value = pushed
                        session.isRevealing = false
                        if (submitNow && pushed.isNotEmpty()) {
                            host.closeTop()
                            session.spec.onSubmit(pushed)
                        }
                    }
                },
            )
        }.getOrNull()
        qrUrl = srv?.qrUrl
        lanEndpoint = srv?.lanIp?.let { "$it:${srv.port}" }
        onDispose { srv?.close() }
    }

    Row(
        Modifier.fillMaxWidth(),
        horizontalArrangement = Arrangement.spacedBy(TvDimens.spaceLg),
        verticalAlignment = Alignment.Top,
    ) {
        Column(Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(TvDimens.spaceMd)) {
            EntryField(session, host)
            SnippetRow(session)
            EntryKeyboard(session, host)
        }
        QrInputCard(qrUrl = qrUrl, lanEndpoint = lanEndpoint)
    }
}

@Composable
private fun QrInputCard(qrUrl: String?, lanEndpoint: String?) {
    val c = IdjThemeColors
    val qrBitmap = remember(qrUrl) { qrUrl?.let { LocalQrCode.encode(it, pixelSize = 320) } }
    Column(
        Modifier.width(QrCardWidth)
            .background(Color.White.copy(alpha = 0.055f), RoundedCornerShape(TvDimens.cardRadius))
            .border(1.dp, c.glassBorder, RoundedCornerShape(TvDimens.cardRadius))
            .padding(TvDimens.spaceMd),
        horizontalAlignment = Alignment.CenterHorizontally,
        verticalArrangement = Arrangement.spacedBy(TvDimens.spaceSm),
    ) {
        Text("手机扫码快输", color = c.accent, fontSize = TvDimens.textMeta, fontWeight = FontWeight.Bold)
        if (qrBitmap != null) {
            Image(
                bitmap = qrBitmap,
                contentDescription = "手机扫码输入",
                modifier = Modifier.size(110.dp).clip(RoundedCornerShape(8.dp)).background(Color.White),
            )
            Text(
                lanEndpoint ?: "",
                color = c.secondary,
                fontSize = TvDimens.textSmall,
                maxLines = 1,
                overflow = TextOverflow.Ellipsis,
                textAlign = TextAlign.Center,
            )
        } else {
            Box(
                Modifier.size(110.dp)
                    .background(Color.White.copy(alpha = 0.04f), RoundedCornerShape(8.dp))
                    .padding(TvDimens.spaceSm),
                contentAlignment = Alignment.Center,
            ) {
                Text("连接局域网 Wi-Fi 后可扫码粘贴", color = c.secondary, fontSize = TvDimens.textSmall, textAlign = TextAlign.Center)
            }
        }
    }
}

@Composable
private fun EntryField(session: TvTextEntrySession, host: TvOverlayHost) {
    if (session.isEditing) {
        TvSystemTextField(session, host) { host.closeTop(); session.spec.onSubmit(session.value) }
        return
    }
    EntryFieldButton(session)
}

@Composable
private fun EntryFieldButton(session: TvTextEntrySession) {
    val c = IdjThemeColors
    val shown = shownText(session)
    val registry = LocalTvRegistry.current
    val scope = LocalTvFocusScope.current
    if (session.shouldRestoreFieldFocus) {
        LaunchedEffect(session) {
            withFrameNanos { }
            session.shouldRestoreFieldFocus = false
            if (registry.activeScope === scope) registry.requestFocus(TEXT_FIELD_KEY)
        }
    }
    val focus = tvFocus(TEXT_FIELD_KEY, { session.isEditing = true; session.isRevealing = false }, shape = KeyShape)
    val background = if (focus.focused) c.text else Color.White.copy(alpha = 0.07f)
    val tint = if (focus.focused) c.bg else c.text
    Box(
        focus.modifier.fillMaxWidth().height(36.dp).background(background, KeyShape).border(1.dp, c.glassBorder, KeyShape).padding(horizontal = TvDimens.spaceMd),
        contentAlignment = Alignment.CenterStart,
    ) {
        Text(shown.ifEmpty { session.spec.placeholder.ifEmpty { "系统输入法" } }, color = tint, fontSize = TvDimens.textBody, maxLines = 1)
    }
    if (session.isRevealing) LaunchedEffect(session.value) { delay(REVEAL_LAST_MS); session.isRevealing = false }
}

/** 密码显示为圆点；刚输入的最后一个字符短暂明文，方便核对。 */
private fun shownText(session: TvTextEntrySession): String {
    if (!session.spec.isSecret || session.value.isEmpty()) return session.value
    val chars = session.value.toList()
    val last = if (session.isRevealing) chars.lastOrNull()?.toString() ?: "" else SECRET_DOT
    return SECRET_DOT.repeat((chars.size - 1).coerceAtLeast(0)) + last
}

/** 快捷片段（如 https://、.com），一次追加一整段。 */
@Composable
private fun SnippetRow(session: TvTextEntrySession) {
    if (session.spec.snippets.isEmpty()) return
    TvChipRow(Modifier.fillMaxWidth()) {
        session.spec.snippets.forEachIndexed { index, snippet -> TvChip("text:snippet:$index", snippet, { append(session, snippet) }, zone = "text:snippets") }
    }
}

@Composable
private fun EntryKeyboard(session: TvTextEntrySession, host: TvOverlayHost) {
    Column(verticalArrangement = Arrangement.spacedBy(TvDimens.spaceXs)) {
        CHARACTER_ROWS.forEach { row -> KeyRow { row.forEach { c -> CharacterKey(session, c) } } }
        KeyRow { ActionRow(session, host) }
    }
}

@Composable
private fun KeyRow(content: @Composable RowScope.() -> Unit) {
    Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.spacedBy(TvDimens.spaceXs), content = content)
}

private fun append(session: TvTextEntrySession, text: String) {
    session.value += if (session.isShifted) text.uppercase() else text
    session.isRevealing = session.spec.isSecret && text.isNotEmpty()
}

@Composable
private fun RowScope.CharacterKey(session: TvTextEntrySession, character: Char) {
    val label = if (session.isShifted && character.isLetter()) character.uppercaseChar().toString() else character.toString()
    EntryKey(KEY_PREFIX + character, label, Modifier.weight(1f)) { append(session, character.toString()) }
}

/** 末行：⇧ 大写、网址常用的 : /、退格、清空、完成。 */
@Composable
private fun RowScope.ActionRow(session: TvTextEntrySession, host: TvOverlayHost) {
    EntryKey("text:shift", "⇧ 大写", Modifier.weight(2f), isSelected = session.isShifted) { session.isShifted = !session.isShifted }
    ACTION_ROW_SYMBOLS.forEach { c -> EntryKey(KEY_PREFIX + c, c.toString(), Modifier.weight(1f)) { append(session, c.toString()) } }
    EntryKey("text:backspace", "退格", Modifier.weight(2f)) { session.value = session.value.dropLast(1); session.isRevealing = false }
    EntryKey("text:clear", "清空", Modifier.weight(2f)) { session.value = ""; session.isRevealing = false }
    EntryKey("text:done", "完成", Modifier.weight(2f), isPrimary = true) { host.closeTop(); session.spec.onSubmit(session.value) }
}

@Composable
private fun RowScope.EntryKey(key: String, label: String, modifier: Modifier, isSelected: Boolean = false, isPrimary: Boolean = false, onClick: () -> Unit) {
    val focus = tvFocus(key = key, onClick = onClick, shape = KeyShape, zone = "text:keyboard")
    val c = IdjThemeColors
    val bg = when {
        focus.focused -> c.text
        isPrimary -> c.accent
        isSelected -> c.accentSoft
        else -> Color.White.copy(alpha = 0.07f)
    }
    val tint = when {
        focus.focused -> c.bg
        isPrimary -> c.onAccent
        isSelected -> c.accent
        else -> c.text
    }
    Box(focus.modifier.then(modifier).height(34.dp).background(bg, KeyShape).border(1.dp, c.glassBorder, KeyShape), contentAlignment = Alignment.Center) {
        Text(label, color = tint, fontSize = TvDimens.textBody, fontWeight = FontWeight.SemiBold, maxLines = 1)
    }
}
