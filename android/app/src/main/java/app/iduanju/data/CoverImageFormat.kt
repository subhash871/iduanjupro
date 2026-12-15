package app.iduanju.data

import android.os.Build

internal object CoverImageFormat {
    private const val LEGACY_ACCEPT =
        "image/webp,image/jpeg,image/png,image/gif,image/bmp,image/avif;q=0,*/*;q=0.8"
    private const val MODERN_ACCEPT = "image/avif,image/webp,image/apng,image/*,*/*;q=0.8"

    // Android 14 起保证支持静态 AVIF。旧版保留通配回退，精确匹配的 q=0 优先排除 AVIF。
    fun accept(sdk: Int = Build.VERSION.SDK_INT): String =
        if (sdk >= Build.VERSION_CODES.UPSIDE_DOWN_CAKE) MODERN_ACCEPT else LEGACY_ACCEPT
}
