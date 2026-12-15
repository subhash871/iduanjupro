package app.iduanju.core.plugin

import okhttp3.ConnectionPool
import okhttp3.HttpUrl
import okhttp3.OkHttpClient
import java.security.KeyStore
import java.security.MessageDigest
import java.security.cert.CertificateException
import java.security.cert.CertificateFactory
import java.security.cert.X509Certificate
import javax.net.ssl.SSLContext
import javax.net.ssl.TrustManagerFactory
import javax.net.ssl.X509TrustManager

/** 为通过插件网络授权的 HTTPS 请求补充 ISRG Root X1。 */
internal object PluginTls {
    private const val HTTPS_PORT = 443
    private const val ROOT_RESOURCE = "/app/iduanju/core/plugin/isrg-root-x1.pem"
    // Official Let's Encrypt root, https://letsencrypt.org/certs/isrgrootx1.der (SHA-256 of DER).
    private const val ROOT_SHA256 = "96bcec06264976f37460779acf28c5a7cfe8a3c0aae11a8ffcee05c0bddf08c6"

    fun appliesTo(url: HttpUrl): Boolean = url.isHttps && url.port == HTTPS_PORT

    internal fun loadVerifiedRoot(): X509Certificate {
        val cert = checkNotNull(PluginTls::class.java.getResourceAsStream(ROOT_RESOURCE)).use {
            CertificateFactory.getInstance("X.509").generateCertificate(it) as X509Certificate
        }
        val digest = MessageDigest.getInstance("SHA-256").digest(cert.encoded)
        check(digest.joinToString("") { "%02x".format(it) } == ROOT_SHA256) { "ISRG Root X1 fingerprint mismatch" }
        return cert
    }

    private fun trustManager(store: KeyStore?): X509TrustManager =
        TrustManagerFactory.getInstance(TrustManagerFactory.getDefaultAlgorithm()).run {
            init(store)
            trustManagers.filterIsInstance<X509TrustManager>().single()
        }

    private val tls by lazy {
        val root = loadVerifiedRoot()
        val store = KeyStore.getInstance(KeyStore.getDefaultType()).apply {
            load(null, null)
            setCertificateEntry("isrg-root-x1", root)
        }
        val system = trustManager(null)
        val fallback = trustManager(store)
        val trust = object : X509TrustManager {
            override fun checkClientTrusted(chain: Array<X509Certificate>, authType: String) =
                system.checkClientTrusted(chain, authType)

            override fun checkServerTrusted(chain: Array<X509Certificate>, authType: String) {
                try {
                    system.checkServerTrusted(chain, authType)
                } catch (systemFailure: CertificateException) {
                    try {
                        fallback.checkServerTrusted(chain, authType)
                    } catch (fallbackFailure: CertificateException) {
                        systemFailure.addSuppressed(fallbackFailure)
                        throw systemFailure
                    }
                }
            }

            override fun getAcceptedIssuers(): Array<X509Certificate> =
                system.acceptedIssuers + fallback.acceptedIssuers
        }
        val context = SSLContext.getInstance("TLS").apply { init(null, arrayOf(trust), null) }
        context.socketFactory to trust
    }

    fun clientFrom(base: OkHttpClient, allowHttpsRedirects: Boolean = false): OkHttpClient {
        val (socketFactory, trustManager) = tls
        return base.newBuilder()
            // Never share the compatibility client's connections with the system-only clients.
            .connectionPool(ConnectionPool())
            .followRedirects(allowHttpsRedirects)
            .followSslRedirects(false)
            .addInterceptor { chain ->
                check(appliesTo(chain.request().url)) { "插件 TLS 客户端仅支持 HTTPS 默认端口" }
                chain.proceed(chain.request())
            }
            .sslSocketFactory(socketFactory, trustManager)
            // Keep OkHttp's default hostname verifier.
            .build()
    }
}
