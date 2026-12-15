package app.iduanju.ui.home

/**
 * 同步恢复的首页刷新闸门：只负责「判定」。
 *
 * 恢复前记下 [HomeFingerprint]，恢复后再算一次；只有真的变了才说明首页需要重建。
 * 它不持有缓存、不发通知——通知由 [HomeCacheRevision] 负责，缓存由调用方传入的清理动作负责。
 */
internal class HomeRefreshGate {
    private var before: HomeFingerprint? = null

    /** 恢复开始：记下恢复前的首页结构。 */
    fun begin(before: HomeFingerprint) {
        this.before = before
    }

    /** 恢复结束：返回首页是否需要重建；没登记过恢复或指纹一致都返回 false。 */
    fun finish(after: HomeFingerprint): Boolean {
        val previous = before ?: return false
        before = null
        return previous != after
    }
}

/** 进程内唯一的首页刷新闸门：AppBackup 在恢复前后各喂一次指纹。 */
internal val homeRefreshGate = HomeRefreshGate()

/** 恢复收尾：指纹真的变了才执行 [resetHomeCaches]（清缓存 + 推进修订号），绝不无谓清空首页。 */
internal inline fun HomeRefreshGate.applyRestore(after: HomeFingerprint, resetHomeCaches: () -> Unit): Boolean {
    if (!finish(after)) return false
    resetHomeCaches()
    return true
}
