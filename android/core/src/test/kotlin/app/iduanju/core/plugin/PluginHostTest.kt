package app.iduanju.core.plugin

import org.json.JSONArray
import org.json.JSONObject
import org.junit.Assert.*
import org.junit.Test
import java.io.File
import java.nio.file.Files

class PluginHostTest {
    private val manifestJSON = """{"schema":1,"id":"com.example.test.video","name":"Test","version":"1.0.0","author":{"name":"t"},
        "type":"video","adult":false,"minAppVersion":"1.0","entry":"main.js","permissions":{"http":["*.example.com"],"media":["cdn.example.net"],"storage":true},
        "capabilities":["home","detail","play"],"settings":[{"key":"token","name":"T","type":"secret"},{"key":"lang","name":"L","type":"select","default":"zh","options":["zh","en"]}]}"""

    private fun host(): PluginHost {
        val m = PluginManifest.decode(manifestJSON)
        return PluginHost(m, Files.createTempDirectory("plg").toFile(), secrets = { if (it == "token") "S3CRET" else null })
    }

    @Test fun credentialURLsAndHeaderInjectionAreRejected() {
        val h=host();h.fixture={_,_->Triple(200,emptyMap(),ByteArray(0))}
        assertFalse(h.allowed("https://u:p@www.example.com/"))
        val headers=PluginOut.headers(JSONObject().put("Referer","safe\r\nInjected: yes").put("User-Agent","safe").put("Authorization","blocked"))
        assertFalse(headers.containsKey("Referer"));assertFalse(headers.containsKey("Authorization"));assertEquals("safe",headers["User-Agent"])
    }

    @Test fun manifestAndBundle() {
        val m = PluginManifest.decode(manifestJSON)
        assertEquals(emptyList<String>(), m.problems())
        val bad = PluginManifest.decode(manifestJSON.replace("\"com.example.test.video\"", "\"Bad\"").replace("\"*.example.com\"", "\"1.2.3.4\""))
        assertTrue(bad.problems().any { it.startsWith("id") }); assertTrue(bad.problems().any { it.startsWith("域名格式不对") })
        val noPlay = PluginManifest.decode(manifestJSON.replace("\"play\"]", "\"search\"]"))
        assertTrue(noPlay.problems().contains("type=video 必须实现 play"))
        try { PluginManifest.decode(JSONObject(manifestJSON).put("compat", "tvbox")); fail() } catch (e: PluginException) { assertTrue(e.message!!.contains("idj1")) }
        val b = PluginBundle.parse(JSONObject().put("manifest", JSONObject(manifestJSON)).put("files", JSONObject().put("main.js", "export default { home() {} }")).toString())
        assertTrue(PluginGlue.script(b.source).contains("globalThis.__plugin = { home"))
        try { PluginGlue.script("import x from 'y'\nexport default {}"); fail() } catch (_: PluginException) {}
        // Shorthand flat-string integrity (e.g. moytv plugin packs)
        val src = "export default { home() {} }"
        val goodHash = PluginManifest.fileHash(src.toByteArray())
        val goodStr = JSONObject().put("manifest", JSONObject(manifestJSON).put("integrity", goodHash)).put("files", JSONObject().put("main.js", src)).toString()
        assertEquals(goodHash, PluginBundle.parse(goodStr).manifest.integrityHash)
        val badStr = JSONObject().put("manifest", JSONObject(manifestJSON).put("integrity", "sha256-AAAA")).put("files", JSONObject().put("main.js", src)).toString()
        try { PluginBundle.parse(badStr); fail("mismatched string integrity must fail") } catch (_: PluginException) {}
        assertFalse("authorization" in PluginHost.FORBIDDEN_HEADERS)
        // Shipped app bundle must have zero bundled .idjplugin files
        val bundledFiles = File("../../STV/Resources/Plugins").takeIf { it.isDirectory }
            ?.listFiles { f -> f.name.endsWith(".idjplugin") }.orEmpty()
        assertEquals("STV/Resources/Plugins must not contain bundled third-party plugins", 0, bundledFiles.size)

        // Every external packed plugin in local-plugins/ must parse + validate, including hongguo v2
        val localFiles = File("../../local-plugins").takeIf { it.isDirectory }
            ?.listFiles { f -> f.name.endsWith(".idjplugin") }.orEmpty()
        assertTrue("expected packed plugins in local-plugins/", localFiles.isNotEmpty())
        var foundHongguo = false
        val foundMusic = HashSet<String>()
        val foundPureComics = HashSet<String>()
        val foundNovels = HashSet<String>()
        localFiles.forEach { f ->
            val pb = PluginBundle.parse(f.readText())
            assertEquals("manifest problems in ${f.name}", emptyList<String>(), pb.manifest.problems())
            PluginGlue.script(pb.source)
            if (pb.manifest.id == "com.iduanju.hongguo") {
                foundHongguo = true
                assertFalse(pb.manifest.adult)
                assertEquals(PluginType.shortdrama, pb.manifest.type)
                assertTrue(pb.manifest.login)
                assertEquals("https://hongguoduanju.com/", pb.manifest.loginUrl)
                assertTrue(pb.manifest.cookieShare.isNotEmpty())
                val requiredCaps = setOf(
                    "home", "category", "search", "suggestions", "detail", "play", "danmaku",
                    "filterPanel", "peopleRank", "person",
                    "authQrStart", "authQrPoll", "accountProfile", "accountLogout",
                    "accountHistory", "accountReportProgress", "accountFavorites", "accountSetFavorite",
                )
                assertTrue("missing caps: ${requiredCaps - pb.manifest.capabilities}", pb.manifest.capabilities.containsAll(requiredCaps))
            } else if (pb.manifest.type == PluginType.music) {
                foundMusic += pb.manifest.id
                assertFalse(pb.manifest.adult)
                assertTrue(pb.manifest.capabilities.containsAll(setOf("play", "search", "charts", "lyrics")))
            } else if (pb.manifest.type == PluginType.novel) {
                foundNovels += pb.manifest.id
                assertFalse(pb.manifest.adult)
                // SPEC_ZH §6.6: 小说插件必须实现详情 → 目录 → 正文这条链路。
                assertTrue(
                    "novel plugin ${pb.manifest.id} missing exports",
                    pb.manifest.capabilities.containsAll(setOf("detail", "chapters", "content")),
                )
            } else if (pb.manifest.id in setOf("com.iduanju.comic.baozimh", "com.iduanju.comic.mangadex")) {
                foundPureComics += pb.manifest.id
                assertFalse(pb.manifest.adult)
                assertEquals(PluginType.comic, pb.manifest.type)
            }
        }
        assertTrue("local-plugins/hongguo.idjplugin must be present", foundHongguo)
        assertEquals(
            setOf("com.iduanju.music.netease", "com.iduanju.music.qq", "com.iduanju.music.kugou", "com.iduanju.music.qishui", "com.iduanju.music.catalog"),
            foundMusic,
        )
        assertEquals(setOf("com.iduanju.comic.baozimh", "com.iduanju.comic.mangadex"), foundPureComics)
        // local-plugins/ 是 .gitignore 的本地目录：有小说插件就按 §6.6 校验，没有也不算失败。
        if (foundNovels.isNotEmpty()) {
            assertTrue(
                "unexpected novel packs: $foundNovels",
                foundNovels.all { it == "com.iduanju.novel.fanqie" },
            )
        }
    }

    @Test fun loginUrlCookieShareAndSessionPersistence() {
        val validJson = """{
            "schema":1,"id":"com.example.login","name":"LoginTest","version":"1.0.0","author":{"name":"t"},
            "type":"shortdrama","adult":false,"minAppVersion":"1.6","entry":"main.js",
            "loginUrl":"https://auth.example.com/login",
            "permissions":{
                "http":["auth.example.com","api.example.com","other.example.com"],
                "login":true,
                "cookieShare":[{"from":"auth.example.com","to":["api.example.com"],"names":["sessionid","uid_tt"]}]
            },
            "capabilities":["home","detail","play"]
        }"""
        val m = PluginManifest.decode(validJson)
        assertEquals(emptyList<String>(), m.problems())

        // Invalid cases
        assertTrue(PluginManifest.decode(validJson.replace("\"login\":true", "\"login\":false")).problems().isNotEmpty())
        assertTrue(PluginManifest.decode(validJson.replace("\"api.example.com\"],\"names\"", "\"evil.net\"],\"names\"")).problems().isNotEmpty())
        assertTrue(PluginManifest.decode(validJson.replace("\"sessionid\",\"uid_tt\"", "\"*\"")).problems().isNotEmpty())
        assertTrue(PluginManifest.decode(validJson.replace("https://auth.example.com/login", "http://auth.example.com/login")).problems().isNotEmpty())
        assertTrue(PluginManifest.decode(validJson.replace("https://auth.example.com/login", "https://evil.net/login")).problems().isNotEmpty())

        // Runtime host: host.has + cookieShare forwarding + session persistence across reloads + clearCookies
        val dir = Files.createTempDirectory("plg-login").toFile()
        val h1 = PluginHost(m, dir)
        assertEquals("true", h1.handle("host.has", JSONObject().put("cap", "http.direct").toString()))
        assertEquals("true", h1.handle("host.has", JSONObject().put("cap", "cookieShare").toString()))
        assertEquals("true", h1.handle("host.has", JSONObject().put("cap", "cookie").toString()))
        assertEquals("true", h1.handle("host.has", JSONObject().put("cap", "http.cookies").toString()))

        h1.importCookies("https://auth.example.com/", "sessionid=S1; uid_tt=U1; private_only=NOPE")
        assertEquals("\"S1\"", h1.handle("cookie.get", JSONObject().put("url", "https://api.example.com/v1/user").put("name", "sessionid").toString()))
        assertEquals("null", h1.handle("cookie.get", JSONObject().put("url", "https://api.example.com/v1/user").put("name", "private_only").toString()))
        h1.handle("cookie.set", JSONObject().put("url", "https://api.example.com/").put("name", "os").put("value", "pc").toString())
        assertEquals("\"pc\"", h1.handle("cookie.get", JSONObject().put("url", "https://api.example.com/").put("name", "os").toString()))

        val apiCookies = h1.cookiesForUrl("https://api.example.com/v1/user").associate { it.name to it.value }
        assertEquals(mapOf("sessionid" to "S1", "uid_tt" to "U1", "os" to "pc"), apiCookies)
        assertTrue("other.example.com must not receive shared cookies", h1.cookiesForUrl("https://other.example.com/v1").isEmpty())

        // Non-login plugin cannot call cookie.get or cookie.set
        try {
            host().handle("cookie.get", JSONObject().put("url", "https://www.example.com/").put("name", "a").toString())
            fail("expected E_PERMISSION for cookie.get without login=true")
        } catch (e: PluginException) {
            assertEquals("E_PERMISSION", e.code)
        }

        // Reload in a fresh PluginHost instance on the same directory
        val h2 = PluginHost(m, dir)
        val reloaded = h2.cookiesForUrl("https://api.example.com/v1/user").associate { it.name to it.value }
        assertEquals(mapOf("sessionid" to "S1", "uid_tt" to "U1", "os" to "pc"), reloaded)

        // Portable JSON export/import round-trip + clear
        val exported = h2.exportCookiesJson()
        val h3 = PluginHost(m, Files.createTempDirectory("plg-login-copy").toFile())
        h3.importCookiesJson(exported)
        assertEquals(mapOf("sessionid" to "S1", "uid_tt" to "U1", "os" to "pc"), h3.cookiesForUrl("https://api.example.com/v1/user").associate { it.name to it.value })

        h2.clearCookies()
        assertTrue(h2.cookiesForUrl("https://api.example.com/v1/user").isEmpty())
        assertTrue(PluginHost(m, dir).cookiesForUrl("https://api.example.com/v1/user").isEmpty())
    }

    @Test fun domainPolicy() {
        val p = DomainPolicy(listOf("*.example.com", "exact.org"))
        assertTrue(p.allows("example.com")); assertTrue(p.allows("a.b.example.com")); assertTrue(p.allows("exact.org"))
        assertFalse(p.allows("www.exact.org")); assertFalse(p.allows("badexample.com")); assertFalse(p.allows("example.com.evil.net"))
        val h = host()
        assertFalse(h.allowed("https://evil.net/")); assertFalse(h.allowed("ftp://www.example.com/")); assertFalse(h.allowed("https://www.example.com:8443/"))
        assertFalse(h.allowed("https://127.0.0.1/"))
    }

    @Test fun cryptoCodecHtmlM3u8() {
        val h = host()
        fun call(n: String, a: JSONObject) = h.handle(n, a.toString())
        assertEquals("\"5d41402abc4b2a76b9719d911017c592\"", call("crypto.hash", JSONObject().put("alg", "md5").put("data", "hello")))
        assertEquals("\"9307b3b915efb5171ff14d8cb55fbcc798c6c0ef1456d66ded1a6aa723a58b7b\"", call("crypto.hmac", JSONObject().put("alg", "sha256").put("key", "key").put("data", "hello")))
        val key = "k".repeat(16); val iv = "v".repeat(16)
        val ct = JSONArray("[" + call("crypto.aes", JSONObject().put("op", "encrypt").put("mode", "cbc").put("key", key).put("iv", iv).put("data", "秘密 text")) + "]").getString(0)
        assertEquals("\"秘密 text\"", call("crypto.aes", JSONObject().put("op", "decrypt").put("mode", "cbc").put("key", key).put("iv", iv).put("data", ct)))
        assertEquals("\"aGk=\"", call("codec.convert", JSONObject().put("data", "hi").put("from", "utf8").put("to", "base64")))
        assertEquals("\"6869\"", call("codec.convert", JSONObject().put("data", "hi")))
        val doc = call("html.parse", JSONObject().put("text", "<div class=a><a href='/x/1'>One</a><a href='/x/2'>Two</a></div>").put("base", "https://www.example.com/list"))!!.toInt()
        val links = JSONArray(call("html.select", JSONObject().put("id", doc).put("q", "div.a a")))
        assertEquals(2, links.length())
        assertEquals("\"Two\"", call("html.text", JSONObject().put("id", links.getInt(1))))
        assertEquals("\"/x/1\"", call("html.attr", JSONObject().put("id", links.getInt(0)).put("k", "href")))
        assertEquals("\"https://www.example.com/x/1\"", call("html.attr", JSONObject().put("id", links.getInt(0)).put("k", "abs:href")))
        assertEquals("\"https://www.example.com/a/b.m3u8\"", call("url.resolve", JSONObject().put("base", "https://www.example.com/a/index.html").put("rel", "b.m3u8")))
        val m3 = JSONObject(call("m3u8.parse", JSONObject().put("text", "#EXTM3U\n#EXT-X-STREAM-INF:BANDWIDTH=800000,RESOLUTION=1280x720\nmid/index.m3u8\n").put("base", "https://cdn.example.net/v/master.m3u8")))
        assertEquals("https://cdn.example.net/v/mid/index.m3u8", m3.getJSONArray("variants").getJSONObject(0).getString("url"))
        val packed = "eval(function(p,a,c,k,e,d){e=function(c){return c};return p}('0 1=\\'2\\'',3,3,'var|src|https'.split('|'),0,{}))"
        assertEquals("\"var src='https'\"", call("codec.unpack", JSONObject().put("js", packed)))
        call("storage.set", JSONObject().put("k", "a").put("v", JSONObject().put("n", 1)))
        assertEquals("{\"n\":1}", call("storage.get", JSONObject().put("k", "a")))
        val st = JSONObject(call("settings.all", JSONObject())!!)
        assertEquals("@@secret:token@@", st.getString("token")); assertEquals("zh", st.getString("lang"))
        try { call("nope", JSONObject()); fail() } catch (e: PluginException) { assertEquals("E_UNSUPPORTED", e.code) }
    }

    @Test fun httpRedirectGuardAndSecrets() {
        val h = host()
        val seen = ArrayList<String>()
        h.fixture = { m, u -> seen += "$m $u"
            when {
                u.endsWith("/start") -> Triple(302, mapOf("location" to "https://cdn.example.com/next"), ByteArray(0))
                u.endsWith("/next") -> Triple(200, mapOf("content-type" to "application/json"), "{\"ok\":true}".toByteArray())
                u.endsWith("/leak") -> Triple(302, mapOf("location" to "https://evil.net/steal"), ByteArray(0))
                else -> null
            }
        }
        val r = JSONObject(h.handle("http.request", JSONObject().put("url", "https://www.example.com/start").put("responseType", "json").toString())!!)
        assertEquals(200, r.getInt("status")); assertEquals(true, r.getJSONObject("body").getBoolean("ok")); assertEquals("https://cdn.example.com/next", r.getString("url"))
        try { h.handle("http.request", JSONObject().put("url", "https://www.example.com/leak").toString()); fail() } catch (e: PluginException) { assertEquals("E_PERMISSION", e.code) }
        try { h.handle("http.request", JSONObject().put("url", "https://evil.net/").toString()); fail() } catch (e: PluginException) { assertEquals("E_PERMISSION", e.code) }
        assertFalse(seen.any { it.contains("evil.net") })
        h.beginCall()
        repeat(PluginHost.MAX_REQUESTS_PER_CALL) { runCatching { h.handle("http.request", JSONObject().put("url", "https://www.example.com/next").toString()) } }
        try { h.handle("http.request", JSONObject().put("url", "https://www.example.com/next").toString()); fail() } catch (e: PluginException) { assertEquals("E_RATE_LIMIT", e.code) }
    }

    @Test fun seasonParserHandlesSubtitleSuffixesAndSpinoffs() {
        val sp = app.iduanju.core.hongguo.SeasonParser
        val s1 = app.iduanju.core.hongguo.HGSeries(seriesId = "s1", title = "和离后我带女儿横扫魔域", episodeCount = 1000)
        val s3 = app.iduanju.core.hongguo.HGSeries(seriesId = "s3", title = "和离后我带女儿横扫魔域第三季完结篇", episodeCount = 520)
        val s2 = app.iduanju.core.hongguo.HGSeries(seriesId = "s2", title = "和离后我带女儿横扫魔域第二季", episodeCount = 521)
        val spin = app.iduanju.core.hongguo.HGSeries(seriesId = "s_spin", title = "和离后我带女儿横扫魔域番外篇", episodeCount = 12)

        val p3 = sp.parse(s3.title)
        assertEquals("和离后我带女儿横扫魔域", p3.base)
        assertEquals(3, p3.number)
        assertTrue(p3.explicit)
        assertFalse(sp.parse("春风四季").explicit)

        val sorted = sp.sorted(listOf(s3, spin, s2, s1))
        assertEquals(listOf("s1", "s2", "s3", "s_spin"), sorted.map { it.seriesId })
        assertEquals("第1季", sp.label(s1, sorted))
        assertEquals("第2季", sp.label(s2, sorted))
        assertEquals("第3季", sp.label(s3, sorted))
        assertEquals("番外", sp.label(spin, sorted))
    }

    @Test fun detailBlocksAndIsHomeCategoryParsedWithDomainGuard() {
        val cats = PluginOut.categories(JSONArray("""[{"id":"home","name":"首页","isHome":true},{"id":"hot","name":"热门"}]"""))
        assertEquals(2, cats.size)
        assertTrue(cats[0].isHome)
        assertFalse(cats[1].isHome)

        val m = PluginManifest.decode(manifestJSON)
        val policy = DomainPolicy(m.mediaDomains + m.httpDomains)
        val rawBlocks = JSONArray("""[
            { "type": "text", "text": "小标题", "style": "heading" },
            { "type": "text", "text": "正文第一行\n正文第二行" },
            { "type": "image", "url": "https://cdn.example.net/1.jpg", "caption": "图1" },
            { "type": "image", "url": "https://evil.invalid/blocked.jpg" },
            { "type": "video", "url": "https://cdn.example.net/v1.m3u8", "format": "hls", "poster": "https://cdn.example.net/p.jpg", "caption": "视频1" },
            { "type": "video", "url": "http://127.0.0.1/local.mp4" }
        ]""")
        val blocks = PluginVideo.parseBlocks(rawBlocks, policy, m.id, skipDns = true)
        assertEquals(4, blocks.size)
        val b0 = blocks[0] as app.iduanju.core.hongguo.HGDetailBlock.Text
        assertEquals("小标题", b0.text)
        assertTrue(b0.heading)
        val b1 = blocks[1] as app.iduanju.core.hongguo.HGDetailBlock.Text
        assertTrue(b1.text.contains("\n"))
        assertFalse(b1.heading)
        val b2 = blocks[2] as app.iduanju.core.hongguo.HGDetailBlock.Image
        assertEquals("图1", b2.caption)
        val b3 = blocks[3] as app.iduanju.core.hongguo.HGDetailBlock.Video
        assertEquals("https://cdn.example.net/v1.m3u8", b3.url)
        assertEquals("hls", b3.format)
        assertEquals("视频1", b3.caption)
    }

    @Test fun dynamicDomainPermissionHookUpdatesPolicyWithoutPassivePrompt() {
        assertEquals("*.911bl2026.xyz", DomainRule.suggestedWildcard("api.911bl2026.xyz"))
        assertEquals("*.example.com.cn", DomainRule.suggestedWildcard("img.example.com.cn"))
        assertNull(DomainRule.suggestedWildcard("demo.pages.dev"))
        assertEquals("*.demo.pages.dev", DomainRule.suggestedWildcard("api.demo.pages.dev"))
        assertNull(DomainRule.suggestedWildcard("127.0.0.1"))

        val h = host()
        h.fixture = { _, u ->
            if (u == "https://www.example.com/jump") {
                Triple(302, mapOf("location" to "https://redir.mirror2026.xyz/final"), ByteArray(0))
            } else {
                Triple(200, mapOf("content-type" to "text/plain"), "ok:$u".toByteArray())
            }
        }
        val asked = mutableListOf<String>()
        h.onDomainPermissionRequired = { reqHost ->
            asked += reqHost
            if (reqHost.endsWith("mirror2026.xyz")) {
                h.addExtraDomain("*.mirror2026.xyz")
                true
            } else {
                false
            }
        }

        // Passive http.allowed must NOT prompt
        assertEquals("false", h.handle("http.allowed", JSONObject().put("url", "https://api.mirror2026.xyz/a").toString()))
        assertTrue(asked.isEmpty())

        // Direct request prompts once, grants *.mirror2026.xyz, and succeeds immediately
        val r1 = JSONObject(h.handle("http.request", JSONObject().put("url", "https://api.mirror2026.xyz/a").toString())!!)
        assertEquals("ok:https://api.mirror2026.xyz/a", r1.getString("body"))
        assertEquals(listOf("api.mirror2026.xyz"), asked)
        assertEquals("true", h.handle("http.allowed", JSONObject().put("url", "https://img.mirror2026.xyz/b").toString()))

        // 302 redirect to sibling subdomain succeeds without another prompt
        val r2 = JSONObject(h.handle("http.request", JSONObject().put("url", "https://www.example.com/jump").toString())!!)
        assertEquals("ok:https://redir.mirror2026.xyz/final", r2.getString("body"))
        assertEquals(1, asked.size)

        // Denied host throws E_PERMISSION; IP literal never prompts
        try {
            h.handle("http.request", JSONObject().put("url", "https://denied.test/x").toString())
            fail()
        } catch (e: PluginException) {
            assertEquals("E_PERMISSION", e.code)
        }
        assertEquals(listOf("api.mirror2026.xyz", "denied.test"), asked)
        try {
            h.handle("http.request", JSONObject().put("url", "https://127.0.0.1/").toString())
            fail()
        } catch (e: PluginException) {
            assertEquals("E_PERMISSION", e.code)
        }
        assertEquals(2, asked.size)
    }
}
