package app.iduanju.core.update

import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Assert.assertThrows
import org.junit.Test

class AppReleaseMirrorTest {
    @Test fun `normalizes valid HTTPS mirror prefixes including trailing hash`() {
        assertNull(AppRelease.normalizeMirrorPrefix("   "))
        assertEquals("https://gh-proxy.com/", AppRelease.normalizeMirrorPrefix("https://gh-proxy.com/#"))
        assertEquals("https://ghfast.top/", AppRelease.normalizeMirrorPrefix("https://ghfast.top"))
        assertEquals("https://mirror.example.com/gh/", AppRelease.normalizeMirrorPrefix("https://mirror.example.com/gh"))
    }

    @Test fun `rejects insecure, credentialed, or IP literal mirror prefixes`() {
        for (bad in listOf(
            "http://gh-proxy.com/",
            "https://user:pass@gh-proxy.com/",
            "https://127.0.0.1/",
            "https://gh-proxy.com:8443/",
            "https://gh-proxy.com/?a=1",
        )) {
            assertThrows(IllegalArgumentException::class.java) {
                AppRelease.normalizeMirrorPrefix(bad)
            }
        }
    }

    @Test fun `applies mirror prefix only to official GitHub release hosts`() {
        val api = AppRelease.API
        val apk = "https://github.com/my-name-is-alan/iDuanJu/releases/download/v1.0.13-android/iDuanJu.apk"
        assertEquals("https://gh-proxy.com/$api", AppRelease.applyMirror(api, "https://gh-proxy.com/"))
        assertEquals("https://gh-proxy.com/$apk", AppRelease.applyMirror(apk, "https://gh-proxy.com/"))
        assertEquals("https://other.example.com/a.apk", AppRelease.applyMirror("https://other.example.com/a.apk", "https://gh-proxy.com/"))
        assertEquals(apk, AppRelease.applyMirror(apk, null))
    }
}
