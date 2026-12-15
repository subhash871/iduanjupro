package app.iduanju.update

import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.itemsIndexed
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.outlined.History
import androidx.compose.material.icons.outlined.SystemUpdate
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.Text
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import app.iduanju.core.update.AppRelease
import app.iduanju.ui.components.ButtonTone
import app.iduanju.ui.components.DialogAction
import app.iduanju.ui.components.GlassAlert
import app.iduanju.ui.components.GlassProgressBar
import app.iduanju.ui.theme.IdjThemeColors
import kotlinx.coroutines.launch

/** 发现新版本 / 回退历史版本: notes, then 下载 → progress → 安装 (system installer). */
@Composable
fun UpdateDialog(u: AppUpdater) {
    val r = u.offer ?: return
    val c = IdjThemeColors
    val scope = rememberCoroutineScope()
    var hint by remember(r.tag) { mutableStateOf<String?>(null) }
    val phase = u.phase
    val downloading = phase is AppUpdater.Phase.Downloading
    val notes = remember(r.tag) { AppRelease.plainNotes(r.notes).ifBlank { r.name } }
    val cmp = remember(r.tag, u.currentVersion) { AppRelease.compare(r.version, u.currentVersion) }
    val isDowngrade = cmp < 0
    val isSame = cmp == 0
    val title = when {
        isDowngrade -> "回退到版本 ${r.versionName}"
        isSame -> "重新安装 ${r.versionName}"
        else -> "发现新版本 ${r.versionName}"
    }
    val idleLabel = when {
        isDowngrade -> "下载旧版"
        isSame -> "下载重装"
        else -> "更新"
    }
    val confirm = when (phase) {
        is AppUpdater.Phase.Downloading -> DialogAction("下载中…", ButtonTone.Primary, loading = true) {}
        is AppUpdater.Phase.Ready -> DialogAction("安装", ButtonTone.Primary) {
            if (!u.install(phase.file)) hint = "请允许 i短剧「安装未知应用」，返回后再点一次「安装」。"
        }
        is AppUpdater.Phase.Failed -> DialogAction("重试", ButtonTone.Primary) { scope.launch { u.download(r) } }
        AppUpdater.Phase.Idle -> DialogAction(idleLabel, ButtonTone.Primary) { scope.launch { u.download(r) } }
    }
    GlassAlert(
        onDismissRequest = { if (phase !is AppUpdater.Phase.Downloading) u.dismiss() },
        title = title,
        icon = Icons.Outlined.SystemUpdate,
        dismissible = !downloading,
        message = buildString {
            append("当前 ${u.currentVersion.joinToString(".")} · 安装包 ${"%.1f".format(r.apkSize / 1048576.0)} MB")
            if (u.mirrorPrefix.isNotEmpty() && !r.sha256.isNullOrBlank()) append(" · 镜像加速（SHA-256 校验）")
        },
        actions = buildList {
            add(confirm)
            if (!downloading) {
                add(DialogAction(if (isDowngrade || isSame) "取消" else "稍后") { u.dismiss() })
                if (!isDowngrade && !isSame) {
                    add(DialogAction("忽略此版本", ButtonTone.Plain) { u.ignore(r) })
                }
            }
        },
    ) {
        Column(verticalArrangement = Arrangement.spacedBy(10.dp)) {
            if (isDowngrade) {
                Text(
                    "提示：Android 系统不支持直接覆盖降级。如安装提示冲突，请先在「数据备份与迁移」导出备份，卸载当前版本后再安装此旧版 APK。",
                    color = c.accentWarm,
                    fontSize = 12.5.sp,
                    lineHeight = 18.sp,
                )
            }
            when (phase) {
                is AppUpdater.Phase.Downloading -> {
                    val p = if (phase.total > 0) phase.read.toFloat() / phase.total else 0f
                    GlassProgressBar({ p }, height = 5.dp)
                    Text("正在下载 ${(p * 100).toInt()}%", color = c.secondary, fontSize = 12.sp)
                }
                is AppUpdater.Phase.Failed -> Text(phase.message, color = c.accentWarm, fontSize = 13.sp, lineHeight = 18.sp)
                else -> {}
            }
            hint?.let { Text(it, color = c.accent, fontSize = 13.sp, lineHeight = 18.sp) }
            Text(notes, color = c.text, fontSize = 14.sp, lineHeight = 20.sp)
        }
    }
}

/** Android 历史版本列表：支持查看全部 Android 发布版本，点击即可升级或下载旧版回退。 */
@Composable
fun ReleaseListDialog(u: AppUpdater, onDismiss: () -> Unit) {
    val c = IdjThemeColors
    val scope = rememberCoroutineScope()
    var loading by remember { mutableStateOf(true) }
    var error by remember { mutableStateOf<String?>(null) }
    var releases by remember { mutableStateOf<List<AppRelease>>(emptyList()) }

    fun reload() {
        loading = true
        error = null
        scope.launch {
            runCatching { u.fetchReleaseList() }
                .onSuccess { releases = it }
                .onFailure { error = it.message ?: "获取版本列表失败" }
            loading = false
        }
    }

    LaunchedEffect(Unit) { reload() }

    GlassAlert(
        onDismissRequest = onDismiss,
        title = "Android 版本列表",
        icon = Icons.Outlined.History,
        message = "当前版本 ${u.currentVersion.joinToString(".")} · 点击任意版本可升级或回退",
        actions = listOf(
            DialogAction("刷新") { if (!loading) reload() },
            DialogAction("关闭", ButtonTone.Plain) { onDismiss() },
        ),
    ) {
        when {
            loading && releases.isEmpty() -> {
                Box(Modifier.fillMaxWidth().height(120.dp), contentAlignment = Alignment.Center) {
                    CircularProgressIndicator(strokeWidth = 2.dp, color = c.accent)
                }
            }
            error != null && releases.isEmpty() -> {
                Text(error ?: "加载失败", color = c.accentWarm, fontSize = 13.sp, lineHeight = 18.sp)
            }
            releases.isEmpty() -> {
                Text("暂无可用的 Android 发布版本", color = c.secondary, fontSize = 13.sp)
            }
            else -> {
                LazyColumn(
                    modifier = Modifier.fillMaxWidth().heightIn(max = 320.dp),
                    verticalArrangement = Arrangement.spacedBy(8.dp),
                ) {
                    itemsIndexed(releases, key = { _, item -> item.tag }) { index, rel ->
                        val cmp = AppRelease.compare(rel.version, u.currentVersion)
                        val isCurrent = cmp == 0
                        val isOlder = cmp < 0
                        val badge = when {
                            isCurrent -> "当前"
                            index == 0 -> "最新"
                            isOlder -> "历史"
                            else -> "新版"
                        }
                        val actionText = when {
                            isOlder -> "回退"
                            isCurrent -> "重装"
                            else -> "更新"
                        }
                        val date = rel.publishedAt.take(10)
                        val notes = remember(rel.tag) { AppRelease.plainNotes(rel.notes).ifBlank { rel.name } }
                        Column(
                            modifier = Modifier
                                .fillMaxWidth()
                                .clip(RoundedCornerShape(12.dp))
                                .background(c.surface.copy(alpha = 0.65f))
                                .border(
                                    width = if (isCurrent) 1.dp else 0.6.dp,
                                    color = if (isCurrent) c.accent.copy(alpha = 0.65f) else c.hairline,
                                    shape = RoundedCornerShape(12.dp),
                                )
                                .clickable {
                                    onDismiss()
                                    u.selectRelease(rel)
                                }
                                .padding(horizontal = 12.dp, vertical = 10.dp),
                            verticalArrangement = Arrangement.spacedBy(4.dp),
                        ) {
                            Row(
                                modifier = Modifier.fillMaxWidth(),
                                verticalAlignment = Alignment.CenterVertically,
                                horizontalArrangement = Arrangement.SpaceBetween,
                            ) {
                                Row(
                                    verticalAlignment = Alignment.CenterVertically,
                                    horizontalArrangement = Arrangement.spacedBy(6.dp),
                                ) {
                                    Text(
                                        "v${rel.versionName}",
                                        color = c.text,
                                        fontSize = 14.sp,
                                        fontWeight = FontWeight.SemiBold,
                                    )
                                    Text(
                                        badge,
                                        color = if (isCurrent || index == 0) c.accent else c.secondary,
                                        fontSize = 11.sp,
                                        fontWeight = FontWeight.Medium,
                                    )
                                }
                                Row(
                                    verticalAlignment = Alignment.CenterVertically,
                                    horizontalArrangement = Arrangement.spacedBy(8.dp),
                                ) {
                                    if (date.isNotEmpty()) {
                                        Text(date, color = c.tertiary, fontSize = 11.sp)
                                    }
                                    Text(
                                        actionText,
                                        color = c.accent,
                                        fontSize = 12.sp,
                                        fontWeight = FontWeight.SemiBold,
                                    )
                                }
                            }
                            Text(
                                "${"%.1f".format(rel.apkSize / 1048576.0)} MB · ${rel.apkName}",
                                color = c.tertiary,
                                fontSize = 11.sp,
                                maxLines = 1,
                                overflow = TextOverflow.Ellipsis,
                            )
                            Text(
                                notes,
                                color = c.secondary,
                                fontSize = 12.sp,
                                lineHeight = 17.sp,
                                maxLines = 2,
                                overflow = TextOverflow.Ellipsis,
                            )
                        }
                    }
                }
            }
        }
    }
}
