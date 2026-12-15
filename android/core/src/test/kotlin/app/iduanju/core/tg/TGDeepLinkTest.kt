package app.iduanju.core.tg

import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Test

class TGDeepLinkTest {
    @Test
    fun parsesPublicChannelsAndPosts() {
        assertEquals(TGDeepLink.Channel("AV16899", null), TGDeepLink.parse("https://t.me/AV16899"))
        assertEquals(TGDeepLink.Channel("AV16899", null), TGDeepLink.parse("t.me/AV16899"))
        assertEquals(TGDeepLink.Channel("durov", null), TGDeepLink.parse("https://telegram.me/durov/"))
        assertEquals(TGDeepLink.Channel("AV16899", null), TGDeepLink.parse("https://t.me/s/AV16899"))
        assertEquals(TGDeepLink.Channel("durov", null), TGDeepLink.parse("https://www.t.me/s/durov?before=300"))

        assertEquals(TGDeepLink.Channel("AV16899", 123), TGDeepLink.parse("https://t.me/AV16899/123"))
        assertEquals(TGDeepLink.Channel("AV16899", 123), TGDeepLink.parse("https://t.me/s/AV16899/123"))
        assertEquals(TGDeepLink.Channel("AV16899", 123), TGDeepLink.parse("https://t.me/AV16899/123?single"))
        assertEquals(TGDeepLink.Channel("AV16899", null), TGDeepLink.parse("tg://resolve?domain=AV16899"))
        assertEquals(TGDeepLink.Channel("AV16899", 456), TGDeepLink.parse("tg://resolve?domain=AV16899&post=456"))
    }

    @Test
    fun parsesMentions() {
        assertEquals(TGDeepLink.Channel("AV16899", null), TGDeepLink.parse("@AV16899"))
        assertEquals(TGDeepLink.Channel("telegram_news", null), TGDeepLink.parse("  @telegram_news  "))
        assertNull(TGDeepLink.parse("@ab"))
        assertNull(TGDeepLink.parse("@joinchat"))
    }

    @Test
    fun parsesBotStartAndStartAppLinks() {
        assertEquals(
            TGDeepLink.Bot(TGBotLink("files_bot", "ep_12")),
            TGDeepLink.parse("https://t.me/files_bot?start=ep_12"),
        )
        assertEquals(
            TGDeepLink.Bot(TGBotLink("mini_bot", "app_payload")),
            TGDeepLink.parse("https://t.me/mini_bot?startapp=app_payload"),
        )
        assertEquals(
            TGDeepLink.Bot(TGBotLink("mini_bot", "sub_app")),
            TGDeepLink.parse("https://t.me/mini_bot/player?startapp=sub_app"),
        )
        assertEquals(
            TGDeepLink.Bot(TGBotLink("files_bot", "hello world")),
            TGDeepLink.parse("tg://resolve?domain=files_bot&start=hello+world"),
        )
        assertEquals(
            TGDeepLink.Bot(TGBotLink("files_bot", "99")),
            TGDeepLink.parse("t.me/files_bot?start=99"),
        )
    }

    @Test
    fun parsesPrivateSupergroupChatLinks() {
        assertEquals(
            TGDeepLink.PrivateChat(chatId = -1_001_234_567_890L, msgId = 42),
            TGDeepLink.parse("https://t.me/c/1234567890/42"),
        )
        assertEquals(
            TGDeepLink.PrivateChat(chatId = -1_001_234_567_890L, msgId = 99),
            TGDeepLink.parse("https://t.me/c/1234567890/5/99"),
        )
        assertEquals(
            TGDeepLink.PrivateChat(chatId = -1_001_234_567_890L, msgId = 42),
            TGDeepLink.parse("tg://privatepost?channel=1234567890&post=42"),
        )
    }

    @Test
    fun parsesInviteLinks() {
        assertEquals(
            TGDeepLink.Invite("https://t.me/+AbCdEfGh_123"),
            TGDeepLink.parse("https://t.me/+AbCdEfGh_123"),
        )
        assertEquals(
            TGDeepLink.Invite("https://t.me/+AbCdEfGh_123"),
            TGDeepLink.parse("t.me/+AbCdEfGh_123"),
        )
        assertEquals(
            TGDeepLink.Invite("https://t.me/joinchat/AbCdEfGh_123"),
            TGDeepLink.parse("https://t.me/joinchat/AbCdEfGh_123"),
        )
        assertEquals(
            TGDeepLink.Invite("https://t.me/+AbCdEfGh_123"),
            TGDeepLink.parse("tg://join?invite=AbCdEfGh_123"),
        )
    }

    @Test
    fun excludesReservedPathsAndExternalUrls() {
        val reserved = listOf(
            "https://t.me/iv?url=https://example.com&rhash=abc",
            "https://t.me/share/url?url=https://example.com",
            "https://t.me/addstickers/Animals",
            "https://t.me/addemoji/EmojiPack",
            "https://t.me/addtheme/Classic",
            "https://t.me/setlanguage/zh-hans",
            "https://t.me/proxy?server=1.2.3.4&port=443&secret=ee",
            "https://t.me/socks?server=1.2.3.4&port=1080",
            "https://t.me/bg/pattern",
            "https://t.me/login/1234",
            "https://t.me/contact/1234",
            "https://t.me/nft/PlushPepe-1",
            "https://t.me/giftcode/abc123",
            "https://t.me/boost/durov",
            "https://t.me/addlist/folderHash",
            "https://t.me/c",
            "https://t.me/joinchat",
            "https://t.me/s",
        )
        for (u in reserved) {
            assertNull("Expected null for reserved URL: $u", TGDeepLink.parse(u))
        }

        val external = listOf(
            "https://example.com",
            "https://example.com/t.me/durov",
            "https://telegram.org/faq",
            "mailto:test@example.com",
            "",
            "   ",
        )
        for (u in external) {
            assertNull("Expected null for external URL: $u", TGDeepLink.parse(u))
        }
    }
}
