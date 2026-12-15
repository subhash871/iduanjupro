package app.iduanju.data

import okhttp3.ResponseBody.Companion.asResponseBody
import okio.Buffer
import org.junit.Assert.assertEquals
import org.junit.Assert.assertThrows
import org.junit.Test

class CoverImageBytesTest {
    @Test fun acceptsUnknownLengthAtLimit() {
        val body = Buffer().write(ByteArray(MAX_COVER_BYTES.toInt())).asResponseBody()
        body.use { assertEquals(MAX_COVER_BYTES, it.readCoverBytes().size.toLong()) }
    }

    @Test fun rejectsUnknownLengthBeyondLimit() {
        val body = Buffer().write(ByteArray(MAX_COVER_BYTES.toInt() + 1)).asResponseBody()
        body.use { assertThrows(IllegalStateException::class.java) { it.readCoverBytes() } }
    }

    @Test fun rejectsOversizedDeclaredLength() {
        val body = Buffer().asResponseBody(contentLength = MAX_COVER_BYTES + 1)
        body.use { assertThrows(IllegalStateException::class.java) { it.readCoverBytes() } }
    }
}
