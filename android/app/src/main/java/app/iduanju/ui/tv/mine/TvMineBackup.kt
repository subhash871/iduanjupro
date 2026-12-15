package app.iduanju.ui.tv.mine

import android.content.ActivityNotFoundException
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.contract.ActivityResultContracts
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.setValue
import androidx.compose.ui.platform.LocalContext
import app.iduanju.data.AppBackup
import app.iduanju.ui.tv.components.LocalTvOverlayHost
import app.iduanju.ui.tv.focus.LocalTvToast
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext

internal class MineBackupActions(val export: () -> Unit, val restore: () -> Unit)

@Composable
internal fun rememberMineBackupActions(): MineBackupActions {
    val context = LocalContext.current
    val scope = rememberCoroutineScope()
    val toast = LocalTvToast.current
    val host = LocalTvOverlayHost.current
    var busy by remember { mutableStateOf(false) }

    fun runBackup(failure: String, work: suspend () -> String) {
        if (busy) return
        busy = true
        scope.launch {
            try {
                toast.show(work())
            } catch (e: CancellationException) {
                throw e
            } catch (e: Exception) {
                toast.show("$failure：${e.message ?: "未知错误"}")
            } finally {
                busy = false
            }
        }
    }

    val export = rememberLauncherForActivityResult(ActivityResultContracts.CreateDocument("application/octet-stream")) { uri ->
        if (uri != null) runBackup("备份导出失败") {
            val bytes = AppBackup.createBackupData(context)
            withContext(Dispatchers.IO) {
                context.contentResolver.openOutputStream(uri)?.use { it.write(bytes) } ?: error("无法写入目标文件")
            }
            "已导出完整备份（${maxOf(1, bytes.size / 1024)} KB）"
        }
    }
    val restore = rememberLauncherForActivityResult(ActivityResultContracts.OpenDocument()) { uri ->
        if (uri != null) host.confirm("从备份文件恢复？", "备份会与本机数据合并。", "合并恢复") {
            runBackup("备份恢复失败") {
                val bytes = withContext(Dispatchers.IO) {
                    context.contentResolver.openInputStream(uri)?.use { stream ->
                        val maxBytes = 128 * 1024 * 1024
                        val out = java.io.ByteArrayOutputStream()
                        val buf = ByteArray(64 * 1024)
                        var total = 0
                        while (true) {
                            val n = stream.read(buf)
                            if (n < 0) break
                            total += n
                            if (total > maxBytes) error("备份文件过大（超过 128 MB）")
                            out.write(buf, 0, n)
                        }
                        out.toByteArray()
                    } ?: error("无法读取备份文件")
                }
                AppBackup.restore(context, bytes).toastText
            }
        }
    }

    fun launchPicker(open: () -> Unit) {
        if (busy) { toast.show("正在处理备份，请稍候"); return }
        try {
            open()
        } catch (_: ActivityNotFoundException) {
            toast.show("此设备未安装文件选择器，请使用 WebDAV 多端同步")
        } catch (_: SecurityException) {
            toast.show("此设备不允许打开文件选择器，请使用 WebDAV 多端同步")
        }
    }
    return MineBackupActions(
        export = { launchPicker { export.launch("iDuanJu-${System.currentTimeMillis()}.idjbackup") } },
        restore = { launchPicker { restore.launch(arrayOf("*/*")) } },
    )
}
