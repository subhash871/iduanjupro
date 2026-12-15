package app.iduanju.core.hongguo

import java.io.IOException
import java.security.cert.CertPathValidatorException
import java.security.cert.CertificateException
import java.util.Collections
import java.util.IdentityHashMap
import javax.net.ssl.SSLException
import javax.net.ssl.SSLHandshakeException
import javax.net.ssl.SSLPeerUnverifiedException

/** Only fixed text may be surfaced in diagnostics: exception messages can contain signed URLs. */
internal enum class HGTlsFailure(val description: String) {
    CERTIFICATE("TLS 证书或服务器身份验证失败；请检查设备时间、系统更新和网络"),
    HANDSHAKE("TLS 握手失败；请检查系统更新和网络"),
    OTHER("TLS 连接失败；请检查系统更新和网络"),
}

internal fun Throwable.hgTlsFailure(): HGTlsFailure? {
    val seen = Collections.newSetFromMap(IdentityHashMap<Throwable, Boolean>())
    var next: Throwable? = this
    var category: HGTlsFailure? = null
    while (next != null && seen.add(next)) {
        when (next) {
            is CertificateException, is CertPathValidatorException, is SSLPeerUnverifiedException ->
                return HGTlsFailure.CERTIFICATE
            is SSLHandshakeException -> category = HGTlsFailure.HANDSHAKE
            is SSLException -> if (category == null) category = HGTlsFailure.OTHER
        }
        next = next.cause
    }
    return category
}

/** Keep the first TLS failure across retries, without preventing a fallback from succeeding. */
internal class HGTlsAttempt {
    private var first: HGTlsException? = null

    fun record(error: Exception) {
        if (first != null) return
        first = if (error is HGTlsException) error
        else error.hgTlsFailure()?.let { HGTlsException(it, error) }
    }

    fun failure(): IOException? = first
}

private class HGTlsException(category: HGTlsFailure, cause: Exception) :
    IOException("红果：${category.description}", cause)
