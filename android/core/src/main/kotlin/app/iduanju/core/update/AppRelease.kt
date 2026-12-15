package app.iduanju.core.update

import app.iduanju.core.util.NetGuard
import okhttp3.HttpUrl.Companion.toHttpUrlOrNull
import org.json.JSONArray

/** One Android build published as a GitHub release (tag `v<x.y.z>-android`, one .apk asset). */
data class AppRelease(
    val tag: String,
    val version: List<Int>,
    val name: String,
    val notes: String,
    val apkUrl: String,
    val apkName: String,
    val apkSize: Long,
    /** Lower-case hex SHA-256 from the asset's `digest` ("sha256:…"), when GitHub provides it. */
    val sha256: String?,
    val htmlUrl: String,
    val publishedAt: String = "",
) {
    val versionName get() = version.joinToString(".")

    companion object {
        const val REPO = "my-name-is-alan/iDuanJu"
        const val API = "https://api.github.com/repos/$REPO/releases?per_page=30"
        val MIRROR_PRESETS = listOf("https://gh-proxy.com/", "https://ghfast.top/")
        private val GITHUB_HOSTS = setOf(
            "github.com",
            "api.github.com",
            "objects.githubusercontent.com",
            "release-assets.githubusercontent.com",
            "raw.githubusercontent.com",
        )

        /**
         * Normalizes a user-supplied GitHub mirror prefix (e.g. `https://gh-proxy.com/#` → `https://gh-proxy.com/`).
         * Returns null for blank input (direct GitHub); throws [IllegalArgumentException] for non-HTTPS/private/credentialed URLs.
         */
        fun normalizeMirrorPrefix(raw: String): String? {
            val cleaned = raw.trim().trimEnd('#').trim()
            if (cleaned.isEmpty()) return null
            val u = cleaned.toHttpUrlOrNull()
                ?: throw IllegalArgumentException("更新加速镜像地址格式无效（需以 https:// 开头）")
            if (u.scheme != "https" || u.port != 443 ||
                u.encodedUsername.isNotEmpty() || u.encodedPassword.isNotEmpty() ||
                u.query != null || u.fragment != null ||
                u.host.isEmpty() || NetGuard.isIPLiteral(u.host)
            ) {
                throw IllegalArgumentException("更新加速镜像仅支持无凭证的公网 https:// 域名（443 端口）")
            }
            val base = u.toString()
            return if (base.endsWith("/")) base else "$base/"
        }

        /** Rewrites official GitHub URLs through a validated [mirrorPrefix]; non-GitHub URLs are left untouched. */
        fun applyMirror(targetUrl: String, mirrorPrefix: String?): String {
            val prefix = mirrorPrefix?.takeIf { it.isNotBlank() } ?: return targetUrl
            val u = targetUrl.toHttpUrlOrNull() ?: return targetUrl
            if (!u.isHttps || u.host.lowercase() !in GITHUB_HOSTS) return targetUrl
            val norm = if (prefix.endsWith("/")) prefix else "$prefix/"
            return norm + targetUrl
        }

        fun mirrorHost(mirrorPrefix: String?): String =
            mirrorPrefix?.toHttpUrlOrNull()?.host.orEmpty()

        /** "v1.5.4-android" / "1.5.4-android" / "1.5.4" → [1, 5, 4]; null if there is no leading numeric version. */
        fun parseVersion(s: String): List<Int>? {
            val m = Regex("""^v?(\d+(?:\.\d+)*)""").find(s.trim()) ?: return null
            return m.groupValues[1].split('.').map { it.toIntOrNull() ?: return null }
        }

        fun compare(a: List<Int>, b: List<Int>): Int {
            for (i in 0 until maxOf(a.size, b.size)) {
                val d = a.getOrElse(i) { 0 }.compareTo(b.getOrElse(i) { 0 })
                if (d != 0) return d
            }
            return 0
        }

        /** True only when automatic update checks are enabled and the throttle window has elapsed. */
        fun shouldAutoCheck(
            autoCheckEnabled: Boolean,
            lastCheckMs: Long,
            nowMs: Long,
            intervalMs: Long,
        ): Boolean = autoCheckEnabled && (nowMs - lastCheckMs >= intervalMs)

        /** All non-draft releases that carry an .apk, sorted by version descending. */
        fun allAndroid(json: String): List<AppRelease> {
            val arr = JSONArray(json)
            val out = mutableListOf<AppRelease>()
            for (i in 0 until arr.length()) {
                val r = arr.optJSONObject(i) ?: continue
                val tag = r.optString("tag_name")
                if (r.optBoolean("draft") || tag.isBlank()) continue
                val ver = parseVersion(tag) ?: continue
                val assets = r.optJSONArray("assets") ?: continue
                val apk = (0 until assets.length()).mapNotNull { assets.optJSONObject(it) }
                    .firstOrNull { it.optString("name").endsWith(".apk", ignoreCase = true) } ?: continue
                out += AppRelease(
                    tag = tag, version = ver,
                    name = r.optString("name").ifBlank { tag },
                    notes = r.optString("body"),
                    apkUrl = apk.optString("browser_download_url"),
                    apkName = apk.optString("name"),
                    apkSize = apk.optLong("size"),
                    sha256 = apk.optString("digest").takeIf { it.startsWith("sha256:") }?.removePrefix("sha256:")?.lowercase(),
                    htmlUrl = r.optString("html_url"),
                    publishedAt = r.optString("published_at"),
                )
            }
            return out.sortedWith { a, b -> compare(b.version, a.version) }
        }

        /** Newest non-draft release that carries an .apk (supports both unified releases and legacy `*-android` tags). */
        fun newestAndroid(json: String): AppRelease? = allAndroid(json).firstOrNull()

        /** Strips markdown noise (headings, bold, code fences, the 校验 block) so the notes read cleanly in a dialog. */
        fun plainNotes(md: String): String = md.substringBefore("### 校验").lines()
            .filterNot { it.trim().startsWith("```") }
            .joinToString("\n") { it.replace(Regex("^#+\\s*"), "").replace("**", "").replace(Regex("^>\\s?"), "") }
            .replace(Regex("\n{3,}"), "\n\n").trim()
    }
}
