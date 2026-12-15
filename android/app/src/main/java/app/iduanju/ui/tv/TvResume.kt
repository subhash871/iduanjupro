package app.iduanju.ui.tv

import app.iduanju.IdjApp
import app.iduanju.data.WatchProgress

/** 「继续看」的目标集数与主按钮文案（原型 resumeTarget）：开始播放 / 继续第 N 集 / 继续播放 mm:ss。 */
data class TvResumeTarget(val episode: Int, val label: String, val progress: WatchProgress?)

/** 是否从记录的秒数续播：同一集、已看超过 3 秒、未到 95%（与原版 PlayerSession.resumeFor 一致）。 */
fun shouldResumeAt(progress: WatchProgress?, episode: Int): Boolean {
    if (progress == null || progress.episodeNumber != episode) return false
    return progress.seconds > RESUME_MIN_SECONDS && progress.seconds < progress.duration * RESUME_MAX_RATIO
}

/** 与原型 resumeTarget 一致的三态：记录那集已看完则进入下一集；多集剧用集数，单集用秒数。 */
fun tvResumeTarget(seriesId: String, totalEpisodes: Int, progress: WatchProgress? = IdjApp.instance.library.progress(seriesId)): TvResumeTarget {
    if (progress == null) return TvResumeTarget(1, "开始播放", null)
    val episode = progress.episodeNumber
    val isFinished = progress.duration > 0 && progress.seconds >= progress.duration * RESUME_MAX_RATIO
    if (isFinished && episode < totalEpisodes) return TvResumeTarget(episode + 1, "播放第 ${episode + 1} 集", progress)
    if (totalEpisodes > 1) return TvResumeTarget(episode, "继续第 $episode 集", progress)
    val label = if (shouldResumeAt(progress, episode)) "继续播放 ${formatSeconds(progress.seconds)}" else "重新播放"
    return TvResumeTarget(episode, label, progress)
}
