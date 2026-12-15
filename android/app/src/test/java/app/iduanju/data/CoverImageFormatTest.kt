package app.iduanju.data

import android.os.Build
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test

class CoverImageFormatTest {
    @Test
    fun pre14PrefersDecodableFormatsAndExcludesAvifFromFallback() {
        val preferredFormats = setOf("image/webp", "image/jpeg", "image/png", "image/gif", "image/bmp")
        for (sdk in listOf(Build.VERSION_CODES.M, Build.VERSION_CODES.TIRAMISU)) {
            val mediaRanges = CoverImageFormat.accept(sdk).split(',')
            assertEquals(preferredFormats, mediaRanges.filterNot { ';' in it }.toSet())
            assertEquals(setOf("image/avif;q=0", "*/*;q=0.8"), mediaRanges.filter { ';' in it }.toSet())
        }
    }

    @Test
    fun android14AdvertisesAvif() {
        assertTrue("image/avif" in CoverImageFormat.accept(Build.VERSION_CODES.UPSIDE_DOWN_CAKE).split(','))
    }
}
