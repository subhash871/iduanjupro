package app.iduanju.tv

import android.content.Context
import android.content.ContextWrapper
import android.util.Base64
import androidx.test.ext.junit.runners.AndroidJUnit4
import app.iduanju.IdjApp
import app.iduanju.data.WebDAVSync
import kotlinx.coroutines.runBlocking
import okhttp3.mockwebserver.MockResponse
import okhttp3.mockwebserver.MockWebServer
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Assert.fail
import org.junit.Test
import org.junit.runner.RunWith

@RunWith(AndroidJUnit4::class)
class WebDavSafetyTest {
    @Test fun redirectWithinOriginPreservesDavRequest() = runBlocking {
        MockWebServer().use { server ->
            server.enqueue(MockResponse().setResponseCode(307).setHeader("Location", "/canonical/"))
            server.enqueue(MockResponse().setResponseCode(207))
            assertEquals("WebDAV 连接正常", connection(server).testConnection())
            val first = server.takeRequest()
            val second = server.takeRequest()
            assertEquals("/canonical/", second.path)
            assertEquals("PROPFIND", second.method)
            assertEquals("0", second.getHeader("Depth"))
            assertEquals(first.getHeader("Authorization"), second.getHeader("Authorization"))
        }
    }

    @Test fun redirectOutsideOriginStopsBeforeSecondRequest() = runBlocking {
        MockWebServer().use { origin ->
            MockWebServer().use { other ->
                other.enqueue(MockResponse().setResponseCode(207))
                origin.enqueue(MockResponse().setResponseCode(307).setHeader("Location", other.url("/other/")))
                try {
                    connection(origin).testConnection()
                    fail("A redirect to another port must be rejected")
                } catch (e: WebDAVSync.SyncException) {
                    assertTrue(e.message.orEmpty().contains("跳转"))
                }
                assertEquals(1, origin.requestCount)
                assertEquals(0, other.requestCount)
            }
        }
    }

    @Test fun automaticSyncIgnoresUncommittedEdits() = runBlocking {
        MockWebServer().use { saved ->
            MockWebServer().use { draft ->
                saved.enqueue(MockResponse().setResponseCode(401))
                val sync = connection(saved)
                sync.saveConfig(automatic = true)
                sync.serverURL = draft.url("/dav/").toString()
                sync.password = "draft"
                sync.autoSyncIfNeeded(0)
                assertEquals(1, saved.requestCount)
                assertEquals(0, draft.requestCount)
                assertEquals(saved.url("/dav/").toString(), WebDAVSync(context).serverURL)
                assertTrue(sync.lastStatus.orEmpty().contains("401"))
            }
        }
    }

    @Test fun corruptEncryptedCredentialDoesNotRestoreLegacyPassword() {
        val prefs = context.getSharedPreferences("webdav", Context.MODE_PRIVATE)
        prefs.edit()
            .putString("stv.webdav.passEnc", "unreadable")
            .putString("stv.webdav.passFb", Base64.encodeToString("legacy".toByteArray(), Base64.NO_WRAP))
            .apply()
        assertEquals("", WebDAVSync(context).password)
    }

    private val context = object : ContextWrapper(IdjApp.instance) {
        private val prefsName = "webdav-test-${java.util.UUID.randomUUID()}"
        override fun getSharedPreferences(name: String, mode: Int) = super.getSharedPreferences(prefsName, mode)
    }

    private fun connection(server: MockWebServer) = WebDAVSync(context).apply {
        serverURL = server.url("/dav/").toString()
        username = "test"
        password = "test-password"
    }
}
