package app.iduanju.core.plugin

import okhttp3.HttpUrl.Companion.toHttpUrl
import okhttp3.OkHttpClient
import okhttp3.Request
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertSame
import org.junit.Assert.assertThrows
import org.junit.Assert.assertTrue
import org.junit.Test

class PluginTlsTest {
    @Test fun `all HTTPS hosts on the default port qualify`() {
        listOf("https://api.example.test/", "https://SUB.other.example:443/").forEach {
            assertTrue(it, PluginTls.appliesTo(it.toHttpUrl()))
        }
        listOf("http://api.example.test:443/", "https://api.example.test:80/").forEach {
            assertFalse(it, PluginTls.appliesTo(it.toHttpUrl()))
        }
    }

    @Test fun `compatibility client preserves hostname verification and rejects HTTP`() {
        val base = OkHttpClient()
        val client = PluginTls.clientFrom(base)
        assertSame(base.hostnameVerifier, client.hostnameVerifier)
        assertFalse(client.followRedirects)
        assertFalse(client.followSslRedirects)
        val error = assertThrows(IllegalStateException::class.java) {
            client.newCall(Request.Builder().url("http://example.invalid/").build()).execute().close()
        }
        assertEquals("插件 TLS 客户端仅支持 HTTPS 默认端口", error.message)
    }
}
