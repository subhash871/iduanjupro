package app.iduanju.data

import okhttp3.ResponseBody

internal const val MAX_COVER_BYTES = 30L * 1024 * 1024

internal fun ResponseBody.readCoverBytes(): ByteArray {
    if (contentLength() > MAX_COVER_BYTES) error("图片太大")
    val source = source()
    // 同时限制分块传输和透明解压后的响应。
    if (source.request(MAX_COVER_BYTES + 1)) error("图片太大")
    return source.readByteArray()
}
