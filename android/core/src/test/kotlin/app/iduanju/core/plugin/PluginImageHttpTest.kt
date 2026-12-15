package app.iduanju.core.plugin

import okhttp3.CookieJar
import okhttp3.HttpUrl.Companion.toHttpUrl
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotSame
import org.junit.Assert.assertSame
import org.junit.Assert.assertTrue
import org.junit.Test
import java.net.Proxy

class PluginImageHttpTest {
    @Test fun `selects compatibility TLS by scheme and port for each URL`() {
        val first = "https://covers.example.test/".toHttpUrl()
        val tls = PluginImageHttp.clientForAuthorizedUrl(first)
        val system = PluginImageHttp.clientForAuthorizedUrl(first.resolve("http://other.example.test:443/")!!)

        assertNotSame(system.sslSocketFactory, tls.sslSocketFactory)
        assertNotSame(system.connectionPool, tls.connectionPool)
        assertSame(tls, PluginImageHttp.clientForAuthorizedUrl(first.resolve("https://cdn.example.test:443/")!!))
        assertSame(system, PluginImageHttp.clientForAuthorizedUrl(first.resolve("https://cdn.example.test:8443/")!!))
    }

    @Test fun `image clients keep redirects manual and do not store cookies`() {
        val system = PluginImageHttp.clientForAuthorizedUrl("http://covers.example.test/".toHttpUrl())
        val tls = PluginImageHttp.clientForAuthorizedUrl("https://covers.example.test/".toHttpUrl())
        for (client in listOf(system, tls)) {
            assertFalse(client.followRedirects)
            assertFalse(client.followSslRedirects)
            assertSame(CookieJar.NO_COOKIES, client.cookieJar)
        }
        assertSame(system.hostnameVerifier, tls.hostnameVerifier)
    }

    @Test fun `direct image clients bypass system proxy`() {
        val httpDirect = PluginImageHttp.clientForAuthorizedUrl("http://covers.example.test/".toHttpUrl(), direct = true)
        val httpsDirect = PluginImageHttp.clientForAuthorizedUrl("https://covers.example.test/".toHttpUrl(), direct = true)
        assertEquals(Proxy.NO_PROXY, httpDirect.proxy)
        assertEquals(Proxy.NO_PROXY, httpsDirect.proxy)
        assertFalse(httpDirect.followRedirects)
        assertFalse(httpsDirect.followRedirects)
    }

    @Test fun `manifest validates permissions proxy policy`() {
        fun make(proxy: String?): PluginManifest {
            val perms = org.json.JSONObject().put("http", org.json.JSONArray().put("example.com"))
            if (proxy != null) perms.put("proxy", proxy)
            val o = org.json.JSONObject()
                .put("schema", 1).put("id", "com.test.proxy").put("name", "ProxyTest")
                .put("version", "1.0.0").put("author", org.json.JSONObject().put("name", "QA"))
                .put("type", "shortdrama").put("adult", false).put("minAppVersion", "1.6")
                .put("entry", "main.js").put("permissions", perms)
                .put("capabilities", org.json.JSONArray().put("detail").put("play"))
            return PluginManifest.decode(o)
        }
        val def = make(null)
        assertFalse(def.prefersDirect)
        assertTrue(def.problems().isEmpty())

        val direct = make("direct")
        assertTrue(direct.prefersDirect)
        assertTrue(direct.problems().isEmpty())

        val sys = make("system")
        assertFalse(sys.prefersDirect)
        assertTrue(sys.problems().isEmpty())

        val bad = make("socks5")
        assertFalse(bad.prefersDirect)
        assertTrue(bad.problems().any { "permissions.proxy" in it })
    }
}
