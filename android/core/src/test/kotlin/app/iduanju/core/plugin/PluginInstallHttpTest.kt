package app.iduanju.core.plugin

import okhttp3.CookieJar
import okhttp3.HttpUrl.Companion.toHttpUrl
import okhttp3.OkHttpClient
import okhttp3.Request
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotSame
import org.junit.Assert.assertSame
import org.junit.Assert.assertThrows
import org.junit.Test

class PluginInstallHttpTest {
    @Test fun `install client uses isolated compatibility TLS without redirects or cookies`() {
        val defaultClient = OkHttpClient()
        val install = PluginInstallHttp.client
        val imageTls = PluginImageHttp.clientForAuthorizedUrl("https://covers.example.test/".toHttpUrl())

        assertFalse(install.followRedirects)
        assertFalse(install.followSslRedirects)
        assertSame(CookieJar.NO_COOKIES, install.cookieJar)
        assertSame(defaultClient.hostnameVerifier, install.hostnameVerifier)
        assertNotSame(defaultClient.sslSocketFactory, install.sslSocketFactory)
        assertNotSame(imageTls.connectionPool, install.connectionPool)
    }

    @Test fun `install client rejects non-HTTPS or non-443 requests`() {
        for (url in listOf("http://example.invalid/plugin.json", "https://example.invalid:8443/plugin.json")) {
            val error = assertThrows(IllegalStateException::class.java) {
                PluginInstallHttp.client.newCall(Request.Builder().url(url).build()).execute().close()
            }
            assertEquals("插件 TLS 客户端仅支持 HTTPS 默认端口", error.message)
        }
    }
}
