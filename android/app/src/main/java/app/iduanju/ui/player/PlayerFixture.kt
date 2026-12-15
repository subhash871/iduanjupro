package app.iduanju.ui.player

import app.iduanju.core.hongguo.HGSeriesDetail

/** 播放器夹具入口：本地彩条（手机端原有）与电视端 debug 夹具片源（ui-tv-）共用的挂钩点。 */
object PlayerFixture {
    const val COLOR_BARS = "ui-color-bars"
    const val TV_PREFIX = "ui-tv-"

    /** debug 夹具提供的详情；release 为 null。 */
    var detailProvider: ((String) -> HGSeriesDetail)? = null

    /** 夹具视频的资产名（手机端原片为 High Profile，低版本模拟器的软解播不了，电视端夹具可换成 Baseline 版本）。 */
    var videoAsset: String = "player_landscape.mp4"

    fun isFixture(seriesId: String): Boolean = seriesId == COLOR_BARS || seriesId.startsWith(TV_PREFIX)
}
