package app.iduanju.tg

import androidx.compose.foundation.background
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.lazy.rememberLazyListState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.text.KeyboardActions
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.outlined.Logout
import androidx.compose.material.icons.outlined.Campaign
import androidx.compose.material.icons.outlined.Groups
import androidx.compose.material.icons.outlined.Refresh
import androidx.compose.material.icons.outlined.Shield
import androidx.compose.material3.Text
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.input.ImeAction
import androidx.compose.ui.text.input.KeyboardType
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import app.iduanju.IdjApp
import app.iduanju.core.tg.*
import app.iduanju.ui.components.*
import app.iduanju.ui.profile.Group
import app.iduanju.ui.profile.LinkRow
import app.iduanju.ui.profile.Note
import app.iduanju.ui.profile.ProfileIcons
import app.iduanju.ui.profile.RowDivider
import app.iduanju.ui.profile.SettingsPage
import app.iduanju.ui.profile.SubPage
import app.iduanju.ui.profile.SwitchRow
import app.iduanju.ui.theme.IdjThemeColors
import kotlinx.coroutines.launch

/**
 * TDLib login & joined private channels settings page (1:1 port of iOS `TDLibSettingsView`).
 * Credentials and DB key are stored only on-device in private `idj_tdlib` prefs (never synced/exported).
 */
@Composable
fun TDLibSettingsScreen(
    onBack: () -> Unit,
    onOpenChat: (chatId: Long, title: String) -> Unit,
) {
    val c = IdjThemeColors
    val td = IdjApp.instance.tdlib
    val scope = rememberCoroutineScope()

    var apiId by remember { mutableStateOf(td.credentials()?.apiId.orEmpty()) }
    var apiHash by remember { mutableStateOf(td.credentials()?.apiHash.orEmpty()) }
    var phone by remember { mutableStateOf("") }
    var code by remember { mutableStateOf("") }
    var password by remember { mutableStateOf("") }
    var note by remember { mutableStateOf<String?>(null) }
    var busy by remember { mutableStateOf(false) }
    var confirmLogout by remember { mutableStateOf(false) }

    LaunchedEffect(Unit) {
        if (td.authState is TDAuthState.Idle && td.hasLocalSession) {
            td.start()
        } else if (td.authState.isReady) {
            td.refreshSensitive()
            if (td.chats.isEmpty()) td.loadChats()
        }
    }

    SettingsPage("TDLib 登录", onBack) {
        Group("状态", footer = "登录状态保存在本机应用私有目录，杀掉 App 重进会自动恢复；不会随 WebDAV 备份上传。") {
            Row(
                Modifier.fillMaxWidth().padding(horizontal = 14.dp, vertical = 14.dp),
                verticalAlignment = Alignment.CenterVertically,
                horizontalArrangement = Arrangement.spacedBy(10.dp),
            ) {
                Box(Modifier.size(9.dp).clip(CircleShape).background(if (td.authState.isReady) c.accent else c.secondary.copy(0.45f)))
                Text(td.authState.label, color = c.text, fontSize = 15.sp, fontWeight = FontWeight.Medium, modifier = Modifier.weight(1f))
                if (td.authState.isStarting || busy) GlassSpinner(size = 18.dp)
            }
            if (td.authState is TDAuthState.Unavailable) {
                RowDivider()
                Text(
                    "当前安装包未链接 TDLib 原生库。公开频道网页预览不受影响；私有频道、受限频道直读和机器人 /start 需要包含 TDLib 的构建。",
                    color = c.secondary, fontSize = 13.sp, lineHeight = 18.sp,
                    modifier = Modifier.padding(horizontal = 14.dp, vertical = 12.dp),
                )
            }
            if (td.authState is TDAuthState.Failed && td.hasLocalSession) {
                RowDivider()
                LinkRow("重置本地会话", ProfileIcons.trash, sub = "只删本机 TDLib 数据库，需重新登录", tint = c.danger) {
                    td.resetLocalSession()
                    note = "已重置本地会话"
                }
            }
        }

        Group("API 凭据", footer = "前往 my.telegram.org → API development tools 使用你自己的账号申请。应用不内置任何人的 api_id / api_hash。") {
            Column(Modifier.fillMaxWidth().padding(14.dp), verticalArrangement = Arrangement.spacedBy(10.dp)) {
                GlassTextField(
                    value = apiId,
                    onValueChange = { apiId = it.filter(Char::isDigit) },
                    placeholder = "api_id（数字）",
                    keyboardOptions = KeyboardOptions(keyboardType = KeyboardType.Number, imeAction = ImeAction.Next),
                )
                GlassTextField(
                    value = apiHash,
                    onValueChange = { apiHash = it },
                    placeholder = "api_hash（32 位十六进制）",
                    secure = true,
                    keyboardOptions = KeyboardOptions(autoCorrectEnabled = false, imeAction = ImeAction.Done),
                )
                GlassButton(
                    text = "仅保存到本机",
                    modifier = Modifier.fillMaxWidth(),
                    tone = ButtonTone.Primary,
                    onClick = {
                        val creds = TDCredentials(apiId.trim(), apiHash.trim().lowercase())
                        if (!creds.isValid) {
                            note = "api_id 应为数字，api_hash 应为 32 位十六进制"
                        } else {
                            td.saveCredentials(creds)
                            note = "已保存到本机"
                        }
                    },
                )
            }
            if (!td.authState.isReady && td.credentials() != null) {
                RowDivider()
                LinkRow("清除凭据", ProfileIcons.trash, tint = c.danger) {
                    td.clearCredentials()
                    apiId = ""
                    apiHash = ""
                    note = "已清除本机凭据"
                }
            }
        }

        if (td.engineAvailable) {
            Group("登录与已加入频道") {
                when (td.authState) {
                    is TDAuthState.Idle, is TDAuthState.NeedsCredentials, is TDAuthState.Failed, is TDAuthState.Closed -> {
                        Box(Modifier.fillMaxWidth().padding(14.dp)) {
                            GlassButton(
                                text = "启动 TDLib",
                                modifier = Modifier.fillMaxWidth(),
                                enabled = !busy,
                                onClick = {
                                    scope.launch {
                                        busy = true
                                        note = null
                                        td.start()
                                        busy = false
                                    }
                                },
                            )
                        }
                    }
                    is TDAuthState.Starting -> {
                        Row(Modifier.fillMaxWidth().padding(14.dp), verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(10.dp)) {
                            GlassSpinner(size = 18.dp)
                            Text("正在连接 Telegram 服务器…", color = c.secondary, fontSize = 14.sp)
                        }
                    }
                    is TDAuthState.WaitPhone -> {
                        Column(Modifier.fillMaxWidth().padding(14.dp), verticalArrangement = Arrangement.spacedBy(10.dp)) {
                            GlassTextField(
                                value = phone,
                                onValueChange = { phone = it },
                                placeholder = "+86 手机号（含国际区号）",
                                keyboardOptions = KeyboardOptions(keyboardType = KeyboardType.Phone, imeAction = ImeAction.Done),
                            )
                            GlassButton(
                                text = "发送验证码",
                                modifier = Modifier.fillMaxWidth(),
                                enabled = phone.isNotBlank() && !busy,
                                onClick = {
                                    scope.launch {
                                        busy = true
                                        note = td.submitPhone(phone)
                                        busy = false
                                    }
                                },
                            )
                        }
                    }
                    is TDAuthState.WaitCode -> {
                        Column(Modifier.fillMaxWidth().padding(14.dp), verticalArrangement = Arrangement.spacedBy(10.dp)) {
                            GlassTextField(
                                value = code,
                                onValueChange = { code = it },
                                placeholder = "Telegram 验证码",
                                keyboardOptions = KeyboardOptions(keyboardType = KeyboardType.Number, imeAction = ImeAction.Done),
                            )
                            GlassButton(
                                text = "提交验证码登录",
                                modifier = Modifier.fillMaxWidth(),
                                enabled = code.isNotBlank() && !busy,
                                onClick = {
                                    scope.launch {
                                        busy = true
                                        note = td.submitCode(code)
                                        if (note == null) code = ""
                                        busy = false
                                    }
                                },
                            )
                        }
                    }
                    is TDAuthState.WaitPassword -> {
                        Column(Modifier.fillMaxWidth().padding(14.dp), verticalArrangement = Arrangement.spacedBy(10.dp)) {
                            GlassTextField(
                                value = password,
                                onValueChange = { password = it },
                                placeholder = "两步验证密码",
                                secure = true,
                                keyboardOptions = KeyboardOptions(autoCorrectEnabled = false, imeAction = ImeAction.Done),
                            )
                            GlassButton(
                                text = "提交两步验证密码",
                                modifier = Modifier.fillMaxWidth(),
                                enabled = password.isNotBlank() && !busy,
                                onClick = {
                                    scope.launch {
                                        busy = true
                                        note = td.submitPassword(password)
                                        if (note == null) password = ""
                                        busy = false
                                    }
                                },
                            )
                        }
                    }
                    is TDAuthState.Ready -> {
                        LinkRow("刷新已加入的频道 / 群", Icons.Outlined.Refresh, trailing = "${td.chats.size}") {
                            scope.launch {
                                busy = true
                                td.loadChats()
                                busy = false
                            }
                        }
                        td.chats.forEach { chat ->
                            RowDivider()
                            LinkRow(
                                title = chat.title.ifBlank { "频道 ${chat.id}" },
                                icon = if (chat.isChannel) Icons.Outlined.Campaign else Icons.Outlined.Groups,
                                trailing = if (chat.unread > 0) "${chat.unread}" else null,
                            ) {
                                onOpenChat(chat.id, chat.title.ifBlank { "频道 ${chat.id}" })
                            }
                        }
                        RowDivider()
                        LinkRow("退出登录", Icons.AutoMirrored.Outlined.Logout, tint = c.danger) { confirmLogout = true }
                    }
                    else -> {}
                }
            }

            if (td.authState.isReady) {
                Group(
                    title = "受限频道",
                    footer = if (td.sensitiveCanChange) {
                        "对应 Telegram 账号设置「显示敏感内容」（同步到你的账号）。受限频道读不到时打开它。"
                    } else {
                        "Telegram 暂不允许此账号在第三方客户端修改。请在 web.telegram.org 或桌面版 设置 → 隐私与安全 → 敏感内容 开启后回来刷新。"
                    },
                ) {
                    SwitchRow(
                        title = "显示敏感内容",
                        icon = Icons.Outlined.Shield,
                        sub = if (td.sensitiveCanChange) "允许读取受限频道消息" else "当前账号仅支持在官方客户端修改",
                        on = td.sensitiveEnabled,
                    ) { on ->
                        if (!td.sensitiveCanChange) {
                            note = "Telegram 暂不允许此账号在第三方客户端修改该项"
                        } else {
                            scope.launch {
                                runCatching { td.setSensitive(on) }
                                    .onFailure { note = "修改失败：${it.message}" }
                            }
                        }
                    }
                }
            }
        }

        Note(note, error = note?.contains("失败") == true || note?.contains("应为") == true || note?.contains("错误") == true)
    }

    if (confirmLogout) {
        GlassConfirm(
            onDismissRequest = { confirmLogout = false },
            title = "退出 Telegram 登录？",
            confirmText = "退出登录并删除本机会话",
            message = "会在 Telegram 端注销本设备，下次需要重新接收验证码。日常离开页面或关闭 App 无需退出。",
            destructive = true,
            onConfirm = {
                confirmLogout = false
                scope.launch { td.logOut(); note = "已退出登录" }
            },
        )
    }
}

/**
 * Joined private/public channel or group browsed directly through TDLib (`getChatHistory` + `searchChatMessages`).
 * 1:1 port of iOS `TDChatView`.
 */
@Composable
fun TDChatScreen(
    chatId: Long,
    title: String,
    onBack: () -> Unit,
    onPlay: (String) -> Unit,
) {
    val c = IdjThemeColors
    val td = IdjApp.instance.tdlib
    val scope = rememberCoroutineScope()
    val listState = rememberLazyListState()

    val posts = remember { mutableStateListOf<TGPost>() }
    var query by remember { mutableStateOf("") }
    var activeQuery by remember { mutableStateOf("") }
    var loading by remember { mutableStateOf(false) }
    var error by remember { mutableStateOf<String?>(null) }
    var hasMore by remember { mutableStateOf(true) }

    val channel = remember(title, chatId) { TGChannel(username = "td$chatId", title = title) }
    val (actions, actionOverlays) = rememberTGActions(
        onPlay = onPlay,
        chatId = chatId,
        channelTitleHint = title,
    )

    suspend fun loadPage(reset: Boolean) {
        if (loading) return
        loading = true
        error = null
        try {
            val cursor = if (reset) 0 else (posts.minOfOrNull { it.msgId } ?: 0)
            val batch = if (activeQuery.isBlank()) {
                td.history(chatId, "td$chatId", before = cursor)
            } else {
                td.search(chatId, "td$chatId", activeQuery, before = cursor)
            }
            if (reset) posts.clear()
            val seen = posts.mapTo(HashSet()) { it.id }
            val fresh = batch.filter { seen.add(it.id) }
            posts.addAll(fresh)
            hasMore = fresh.isNotEmpty()
        } catch (t: Throwable) {
            error = t.message ?: "加载失败"
        } finally {
            loading = false
        }
    }

    LaunchedEffect(chatId) { loadPage(reset = true) }


    SubPage(title, onBack, { listState.firstVisibleItemIndex > 0 || listState.firstVisibleItemScrollOffset > 4 }) { top ->
        LazyColumn(
            modifier = Modifier.fillMaxSize(),
            state = listState,
            contentPadding = PaddingValues(top = top + 8.dp, bottom = WindowInsets.navigationBars.asPaddingValues().calculateBottomPadding() + 24.dp),
        ) {
            item("search") {
                Row(
                    Modifier.fillMaxWidth().padding(horizontal = 16.dp, vertical = 6.dp),
                    verticalAlignment = Alignment.CenterVertically,
                    horizontalArrangement = Arrangement.spacedBy(8.dp),
                ) {
                    GlassTextField(
                        value = query,
                        onValueChange = { query = it },
                        modifier = Modifier.weight(1f),
                        placeholder = "搜索本频道消息…",
                        capsule = true,
                        keyboardOptions = KeyboardOptions(imeAction = ImeAction.Search),
                        keyboardActions = KeyboardActions(onSearch = {
                            activeQuery = query.trim()
                            scope.launch { loadPage(reset = true) }
                        }),
                    )
                    GlassButton(
                        text = if (activeQuery.isNotEmpty() && query.isBlank()) "清除" else "搜索",
                        tone = ButtonTone.Tinted,
                        size = ButtonSize.Small,
                        onClick = {
                            activeQuery = query.trim()
                            scope.launch { loadPage(reset = true) }
                        },
                    )
                }
            }
            error?.let { msg ->
                item("err") {
                    Text(msg, color = c.accentWarm, fontSize = 13.sp, modifier = Modifier.padding(horizontal = 16.dp, vertical = 8.dp))
                }
            }
            items(posts, key = { it.id }) { p ->
                Column {
                    PostCard(
                        p = p,
                        ch = channel,
                        blocked = false,
                        open = actions.openUrl,
                        onMedia = actions.onMedia,
                        openExternal = actions.openExternalTelegram,
                    ) {
                        GlassToast.show("私有频道可在「频道管理 → 屏蔽规则」配置全局屏蔽词")
                    }
                    Hairline(Modifier.padding(start = 66.dp))
                }
            }
            if (loading) {
                item("loading") {
                    Box(Modifier.fillMaxWidth().padding(24.dp), contentAlignment = Alignment.Center) { GlassSpinner(size = 24.dp) }
                }
            } else if (posts.isNotEmpty() && hasMore) {
                item("more") {
                    LaunchedEffect(posts.size) { loadPage(reset = false) }
                    Box(Modifier.fillMaxWidth().padding(20.dp), contentAlignment = Alignment.Center) { GlassSpinner(size = 22.dp) }
                }
            } else if (posts.isEmpty() && error == null) {
                item("empty") {
                    Text(
                        if (activeQuery.isBlank()) "暂无消息" else "没有匹配「$activeQuery」的消息",
                        color = c.secondary, fontSize = 14.sp,
                        modifier = Modifier.fillMaxWidth().padding(top = 48.dp, start = 24.dp, end = 24.dp),
                    )
                }
            }
        }
    }

    actionOverlays()
}

/**
 * Interactive bot deep-link sheet (`t.me/<bot>?start=<payload>`), matching iOS `TGBotSheet`.
 * Only sends `/start` on explicit user tap.
 */
@OptIn(androidx.compose.material3.ExperimentalMaterial3Api::class)
@Composable
internal fun TGBotSheet(
    link: TGBotLink,
    onDismiss: () -> Unit,
    onOpenUrl: (String) -> Unit,
    onOpenExternal: (String) -> Unit = onOpenUrl,
    onMedia: (TGPost, Int) -> Unit,
) {
    val c = IdjThemeColors
    val td = IdjApp.instance.tdlib
    val scope = rememberCoroutineScope()
    var replies by remember(link) { mutableStateOf<List<TGPost>>(emptyList()) }
    var running by remember(link) { mutableStateOf(false) }
    var error by remember(link) { mutableStateOf<String?>(null) }

    GlassBottomSheet(onDismiss, title = "机器人链接 @${link.bot}", doneText = "完成", scroll = true) {
        Column(Modifier.fillMaxWidth().padding(top = 6.dp, bottom = 14.dp), verticalArrangement = Arrangement.spacedBy(12.dp)) {
            Text("参数：${link.payload}", color = c.secondary, fontSize = 12.sp)
            Text(
                if (td.authState.isReady) {
                    "将以你的 Telegram 账号向 @${link.bot} 发送 /start ${link.payload}，并在此显示回复。不会自动批量发送。"
                } else {
                    "以账号身份与机器人交互需先完成「频道管理 → TDLib 登录」（${td.authState.label}）。也可以直接在 Telegram 中打开。"
                },
                color = c.secondary, fontSize = 13.sp, lineHeight = 18.sp,
            )
            Row(horizontalArrangement = Arrangement.spacedBy(10.dp)) {
                GlassButton("在 Telegram 中打开", modifier = Modifier.weight(1f), tone = ButtonTone.Tinted) {
                    onOpenExternal(link.webUrl)
                }
                if (td.authState.isReady) {
                    GlassButton(
                        text = if (running) "等待回复…" else "发送 /start",
                        modifier = Modifier.weight(1f),
                        enabled = !running,
                        onClick = {
                            scope.launch {
                                running = true
                                error = null
                                runCatching { td.startBot(link) }
                                    .onSuccess { replies = it }
                                    .onFailure { error = it.message ?: "发送失败" }
                                running = false
                            }
                        },
                    )
                }
            }
            error?.let { Text(it, color = c.danger, fontSize = 13.sp) }
            replies.forEach { p ->
                PostCard(
                    p = p,
                    ch = null,
                    blocked = false,
                    open = onOpenUrl,
                    onMedia = onMedia,
                    openExternal = onOpenExternal,
                    onBlock = {},
                )
                Hairline()
            }
        }
    }
}
