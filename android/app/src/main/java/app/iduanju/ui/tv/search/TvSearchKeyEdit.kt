package app.iduanju.ui.tv.search

internal const val FIRST_SEARCH_KEY = "search:key:A"
internal const val SEARCH_CHARACTERS = "ABCDEFGHIJKLMNOPQRSTUVWXYZ1234567890"
internal const val SEARCH_BACKSPACE = "backspace"
internal const val SEARCH_CLEAR = "clear"
private const val MAX_QUERY_LENGTH = 16

internal fun applySearchKey(query: String, key: String): String = when (key) {
    SEARCH_CLEAR -> ""
    SEARCH_BACKSPACE -> if (query.isEmpty()) query else query.substring(0, query.offsetByCodePoints(query.length, -1))
    else -> if (query.length < MAX_QUERY_LENGTH) query + key else query
}
