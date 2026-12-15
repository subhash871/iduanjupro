package app.iduanju.core.plugin

import okhttp3.CookieJar
import okhttp3.OkHttpClient
import java.util.concurrent.TimeUnit

/** 用于插件/订阅安装下载的 HTTPS:443 客户端（系统证书链失败时回退 ISRG Root X1，手动校验跳转、无 Cookie）。 */
object PluginInstallHttp {
    private const val CALL_TIMEOUT_SECONDS = 20L

    private val systemHttp = OkHttpClient.Builder()
        .followRedirects(false)
        .followSslRedirects(false)
        .cookieJar(CookieJar.NO_COOKIES)
        .callTimeout(CALL_TIMEOUT_SECONDS, TimeUnit.SECONDS)
        .build()

    val client: OkHttpClient by lazy { PluginTls.clientFrom(systemHttp) }

    /** 用于应用更新检查与 APK 下载的 HTTPS:443 客户端（允许同协议 HTTPS 302 跳转，禁止降级 HTTP，兼容旧设备 ISRG Root X1）。 */
    val updateClient: OkHttpClient by lazy {
        val base = OkHttpClient.Builder()
            .connectTimeout(15, TimeUnit.SECONDS)
            .readTimeout(30, TimeUnit.SECONDS)
            .cookieJar(CookieJar.NO_COOKIES)
            .build()
        PluginTls.clientFrom(base, allowHttpsRedirects = true)
    }
}
