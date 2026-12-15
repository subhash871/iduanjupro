package app.iduanju.ui.tv.components

import java.net.HttpURLConnection
import java.net.URL
import java.util.concurrent.CountDownLatch
import java.util.concurrent.TimeUnit
import java.util.concurrent.atomic.AtomicReference
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test

class TvLanInputServerTest {
    @Test
    fun servesMobileFormChecksTokenAndDeliversPushedUrl() {
        val received = AtomicReference<Pair<String, Boolean>>()
        val latch = CountDownLatch(1)

        TvLanInputServer(
            fieldTitle = "从网址添加片源",
            placeholder = "插件包或订阅地址",
            isSecret = false,
            initialValueProvider = { "https://init.example.com" },
            onReceive = { value, submit ->
                received.set(value to submit)
                latch.countDown()
            },
        ).use { server ->
            val base = "http://127.0.0.1:${server.port}"

            // Wrong token must be rejected with 403
            val badConn = URL("$base/q/wrongtoken").openConnection() as HttpURLConnection
            assertEquals(403, badConn.responseCode)
            badConn.disconnect()

            // Valid GET returns mobile HTML page with title and initial value
            val getConn = URL("$base/q/${server.token}").openConnection() as HttpURLConnection
            assertEquals(200, getConn.responseCode)
            val html = getConn.inputStream.bufferedReader().readText()
            assertTrue(html.contains("从网址添加片源"))
            assertTrue(html.contains("https://init.example.com"))
            getConn.disconnect()

            // POST pushes subscription URL and submit=1 flag
            val pushedUrl = "https://my-name-is-alan.github.io/idj-plugins/subscription.json"
            val postConn = (URL("$base/q/${server.token}?submit=1").openConnection() as HttpURLConnection).apply {
                requestMethod = "POST"
                doOutput = true
                setRequestProperty("Content-Type", "text/plain; charset=utf-8")
            }
            postConn.outputStream.use { it.write(pushedUrl.toByteArray(Charsets.UTF_8)) }
            assertEquals(200, postConn.responseCode)
            postConn.disconnect()

            assertTrue(latch.await(3, TimeUnit.SECONDS))
            assertEquals(pushedUrl to true, received.get())
        }
    }
}
