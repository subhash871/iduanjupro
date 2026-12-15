package app.iduanju.music

import org.json.JSONObject
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

class QishuiQrAndLocalQrCodeTest {

    @Test
    fun localQrCodeEncodesShortAndLongQishuiUrlsUpToVersion10() {
        val shortUrl = "https://music.163.com/login?codekey=000000000000"
        val mShort = LocalQrCode.encodeMatrix(shortUrl)
        assertNotNull(mShort)
        assertEquals(33, mShort!!.size) // Version 4

        val qishuiIndexUrl =
            "https://bff-pc.qishui.com/ucenter_web/app/sdk-next?device_platform=PC&next_url=https%3A%2F%2Fbff-pc.qishui.com%2Fucenter_web%2Fapp%2Fsdk-next&qr_source_aid=386088&token=" +
                "0".repeat(32) + "_lq&uc_sdk=scan-auth"
        assertTrue(qishuiIndexUrl.toByteArray(Charsets.UTF_8).size > 106)
        val mQishui = LocalQrCode.encodeMatrix(qishuiIndexUrl)
        assertNotNull("LocalQrCode must encode full Qishui qrcode_index_url without returning null", mQishui)
        assertEquals(53, mQishui!!.size) // Version 9 (<=230 bytes)

        val v10Payload = "https://example.com/" + "a".repeat(240)
        val mV10 = LocalQrCode.encodeMatrix(v10Payload)
        assertNotNull(mV10)
        assertEquals(57, mV10!!.size) // Version 10 (<=271 bytes)

        assertNull(LocalQrCode.encodeMatrix("a".repeat(272)))
    }

    @Test
    fun qishuiPollParserHandlesStatus2Scanned2046AndConfirmedCookies() {
        assertEquals(
            MusicProviderHub.QishuiQRParsedEvent.Scanned,
            MusicProviderHub.parseQishuiQRPollPayload(JSONObject("""{"data":{"status":"2","error_code":0}}""")),
        )
        assertEquals(
            MusicProviderHub.QishuiQRParsedEvent.Scanned,
            MusicProviderHub.parseQishuiQRPollPayload(JSONObject("""{"data":{"status":2,"error_code":0}}""")),
        )
        assertEquals(
            MusicProviderHub.QishuiQRParsedEvent.Waiting,
            MusicProviderHub.parseQishuiQRPollPayload(JSONObject("""{"data":{"status":"new","error_code":0}}""")),
        )
        assertEquals(
            MusicProviderHub.QishuiQRParsedEvent.Expired,
            MusicProviderHub.parseQishuiQRPollPayload(JSONObject("""{"data":{"status":"new","error_code":2}}""")),
        )
        assertEquals(
            MusicProviderHub.QishuiQRParsedEvent.RateLimited,
            MusicProviderHub.parseQishuiQRPollPayload(JSONObject("""{"data":{"status":"new","error_code":7,"description":"访问太频繁"}}""")),
        )
        assertEquals(
            MusicProviderHub.QishuiQRParsedEvent.SecondVerifyRequired("二次验证"),
            MusicProviderHub.parseQishuiQRPollPayload(JSONObject("""{"data":{"error_code":2046,"description":"二次验证"}}""")),
        )

        val confirmed = MusicProviderHub.parseQishuiQRPollPayload(
            JSONObject("""{"data":{"status":"confirmed","error_code":0,"sessionid_ss":"ss_xyz","redirect_url":"https://api.qishui.com/r"}}"""),
        )
        assertTrue(confirmed is MusicProviderHub.QishuiQRParsedEvent.Confirmed)
        val c = confirmed as MusicProviderHub.QishuiQRParsedEvent.Confirmed
        assertEquals("ss_xyz", c.extraCookies["sessionid_ss"])
        assertEquals("https://api.qishui.com/r", c.redirectUrl)

        assertFalse(MusicProviderHub.hasQishuiLoginCookie(mapOf("passport_csrf_token" to "tok")))
        assertTrue(MusicProviderHub.hasQishuiLoginCookie(mapOf("sessionid_ss" to "ss_xyz")))
    }

    @Test
    fun qishuiSessionHelpersAndMd5Stub() {
        assertEquals("900150983CD24FB0D6963F7D28E17F72", MusicProviderHub.qishuiMd5Upper("abc"))
        val token = MusicProviderHub.randomQishuiMsToken()
        assertEquals(120, token.length)
        assertTrue(token.endsWith("=="))

        val session = MusicProviderHub.QishuiQRSession(
            token = "tok",
            imageBase64 = MusicProviderHub.normalizeQishuiQrBase64("data:image/png;base64,iVBORw0KGgo"),
            qrText = "https://bff-pc.qishui.com/ucenter_web/app/sdk-next?token=tok",
            initialCookie = "passport_csrf_token=csrf1; Path=/; HttpOnly",
            deviceId = "1234567890123456",
            installId = "123456789012345",
        )
        assertEquals("csrf1", session.csrfToken())
        assertEquals("iVBORw0KGgo=", session.imageBase64)
        session.mergeSetCookies(listOf("odin_tt=odin1; Path=/; Secure"))
        assertEquals("odin1", session.snapshotCookies()["odin_tt"])
        assertNull(session.snapshotCookies()["Path"])

        session.recordResult(MusicProviderHub.QishuiQRPoll.Scanned)
        session.markCooldown(5_000L, nowMs = 1_000L)
        assertEquals(MusicProviderHub.QishuiQRPoll.Scanned, session.activeCooldownResult(nowMs = 3_000L))
        assertNull(session.activeCooldownResult(nowMs = 7_000L))
    }
}
