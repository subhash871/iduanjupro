package app.iduanju.core.plugin

import okhttp3.CookieJar
import okhttp3.HttpUrl
import okhttp3.OkHttpClient
import java.net.Proxy
import java.util.concurrent.TimeUnit

object PluginImageHttp {
    private const val CALL_TIMEOUT_SECONDS = 20L

    private val systemHttp = OkHttpClient.Builder()
        .followRedirects(false)
        .followSslRedirects(false)
        .cookieJar(CookieJar.NO_COOKIES)
        .callTimeout(CALL_TIMEOUT_SECONDS, TimeUnit.SECONDS)
        .build()
    private val directHttp = systemHttp.newBuilder().proxy(Proxy.NO_PROXY).build()
    private val tlsHttp by lazy { PluginTls.clientFrom(systemHttp) }
    private val tlsDirectHttp by lazy { tlsHttp.newBuilder().proxy(Proxy.NO_PROXY).build() }

    /** 调用方须先授权当前跳转目标，且每一跳均须重新选择客户端。 */
    fun clientForAuthorizedUrl(url: HttpUrl, direct: Boolean = false): OkHttpClient = when {
        PluginTls.appliesTo(url) -> if (direct) tlsDirectHttp else tlsHttp
        else -> if (direct) directHttp else systemHttp
    }
}
