package app.iduanju.core

import app.iduanju.core.hongguo.HGProtocol
import app.iduanju.core.hongguo.HGTlsFailure
import app.iduanju.core.hongguo.HongguoClient
import app.iduanju.core.hongguo.hgTlsFailure
import okhttp3.OkHttpClient
import okhttp3.Protocol
import okhttp3.Response
import okhttp3.ResponseBody.Companion.toResponseBody
import org.junit.Assert.*
import org.junit.Rule
import org.junit.Test
import org.junit.rules.TemporaryFolder
import java.io.ByteArrayOutputStream
import java.io.IOException
import java.io.PrintStream
import java.security.cert.CertPathValidatorException
import javax.net.ssl.SSLHandshakeException
import javax.net.ssl.SSLPeerUnverifiedException

class HGTlsDiagnosticsTest {
    @get:Rule val temporary = TemporaryFolder()

    @Test fun classifiesByCauseNotBySecretBearingMessage() {
        val handshake = SSLHandshakeException("token=secret")
        assertEquals(HGTlsFailure.HANDSHAKE, IOException(handshake).hgTlsFailure())
        handshake.initCause(CertPathValidatorException("device_id=secret"))
        assertEquals(HGTlsFailure.CERTIFICATE, IOException(handshake).hgTlsFailure())
        assertEquals(HGTlsFailure.CERTIFICATE, SSLPeerUnverifiedException("cookie=secret").hgTlsFailure())
        assertNull(IOException("SSLHandshakeException").hgTlsFailure())
    }

    @Test fun laterFailuresDoNotReplaceFirstTlsCause() {
        val first = SSLHandshakeException("signed request token=secret")
        var attempts = 0
        val http = OkHttpClient.Builder().addInterceptor { chain ->
            check(chain.request().url.host == "test.invalid" || chain.request().url.host in configHosts)
            if (chain.request().url.host != "test.invalid") throw IOException("offline")
            if (++attempts == 1) throw first
            throw SSLPeerUnverifiedException("second secret")
        }.build()
        val client = HongguoClient(temporary.newFolder(), http)
        val error = assertThrows(IOException::class.java) { client.list("https://test.invalid/?iid=secret") }
        assertSame(first, error.cause)
        assertTrue(error.message.orEmpty().contains("TLS 握手失败"))
        assertFalse(error.message.orEmpty().contains("secret"))
        assertEquals(3, attempts)
    }

    @Test fun retrySuccessIsNotReplacedByEarlierTlsFailure() {
        var attempts = 0
        val http = OkHttpClient.Builder().addInterceptor { chain ->
            if (chain.request().url.host != "test.invalid") throw IOException("offline")
            if (++attempts == 1) throw SSLHandshakeException("first attempt")
            Response.Builder().request(chain.request()).protocol(Protocol.HTTP_1_1)
                .code(200).message("OK").body("{\"code\":0}".toResponseBody()).build()
        }.build()
        val client = HongguoClient(temporary.newFolder(), http)
        assertEquals(0, client.list("https://test.invalid").getInt("code"))
        assertEquals(2, attempts)
    }

    @Test fun failedConfigDownloadLogsOnlyFixedDiagnosticsAndRetainsConfig() {
        val before = HGProtocol.current
        val http = OkHttpClient.Builder().addInterceptor { chain ->
            if (chain.request().url.host == "raw.githubusercontent.com") {
                throw SSLPeerUnverifiedException("https://user:password@example.invalid/?token=secret")
            }
            Response.Builder().request(chain.request()).protocol(Protocol.HTTP_1_1)
                .code(502).message("server message token=secret").body("secret".toResponseBody()).build()
        }.build()
        val buffer = ByteArrayOutputStream()
        val previous = System.err
        PrintStream(buffer, true, "UTF-8").use { stream ->
            try {
                System.setErr(stream)
                assertFalse(HGProtocol.refresh(http, temporary.newFolder()))
            } finally {
                System.setErr(previous)
            }
        }
        val log = buffer.toString("UTF-8")
        assertSame(before, HGProtocol.current)
        assertTrue(log.contains("协议配置下载未更新"))
        assertTrue(log.contains("TLS 证书"))
        assertTrue(log.contains("HTTP 502"))
        assertFalse(log.contains("secret"))
        assertFalse(log.contains("password"))
    }

    private companion object {
        val configHosts = setOf("raw.githubusercontent.com", "cdn.jsdelivr.net", "fastly.jsdelivr.net")
    }
}
