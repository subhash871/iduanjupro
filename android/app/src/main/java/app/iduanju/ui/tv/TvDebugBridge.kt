package app.iduanju.ui.tv

/** debug 夹具的反射入口：main 不能引用 debug 源集的类，按类名加载并调用 install()。 */
object TvDebugBridge {
    private const val FIXTURE_CLASS = "app.iduanju.debug.TvFixture"

    /** release 或没有夹具类时静默跳过。 */
    fun install() {
        if (!app.iduanju.BuildConfig.DEBUG) return
        runCatching {
            val instance = Class.forName(FIXTURE_CLASS).getField("INSTANCE").get(null)
            instance.javaClass.getMethod("install").invoke(instance)
        }
    }
}
