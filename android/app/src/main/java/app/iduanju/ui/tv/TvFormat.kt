package app.iduanju.ui.tv

import java.util.Locale

/** 原型的 formatTime：秒数 → m:ss；超过一小时 → h:mm:ss。 */
fun formatSeconds(seconds: Double): String {
    val total = seconds.toLong().coerceAtLeast(0L)
    val hours = total / SECONDS_PER_HOUR
    val minutes = total % SECONDS_PER_HOUR / SECONDS_PER_MINUTE
    val secs = total % SECONDS_PER_MINUTE
    return if (hours > 0L) String.format(Locale.US, "%d:%02d:%02d", hours, minutes, secs)
    else String.format(Locale.US, "%d:%02d", minutes, secs)
}

/** 原型的 formatAgo：刚刚 / N 分钟前 / N 小时前 / N 天前。 */
fun formatAgo(timestamp: Long, now: Long = System.currentTimeMillis()): String {
    val diffSeconds = ((now - timestamp) / 1_000L).coerceAtLeast(0L)
    return when {
        diffSeconds < SECONDS_PER_MINUTE -> "刚刚"
        diffSeconds < SECONDS_PER_HOUR -> "${diffSeconds / SECONDS_PER_MINUTE} 分钟前"
        diffSeconds < SECONDS_PER_DAY -> "${diffSeconds / SECONDS_PER_HOUR} 小时前"
        else -> "${diffSeconds / SECONDS_PER_DAY} 天前"
    }
}

/** 续播规则（原版 PlayerSession.resumeFor）：同一集、已看超过 3 秒、未到 95%。 */
const val RESUME_MIN_SECONDS = 3.0
const val RESUME_MAX_RATIO = 0.95

private const val SECONDS_PER_MINUTE = 60L
private const val SECONDS_PER_HOUR = 3_600L
private const val SECONDS_PER_DAY = 86_400L
