package app.iduanju.tg

import app.iduanju.core.tg.TDEngine

/** Real TDLib JNI factory when built with `io.github.tdlib-android:core`. */
object TDEngineFactory {
    val available: Boolean = true
    fun make(): TDEngine = TDLibJniEngine()
}
