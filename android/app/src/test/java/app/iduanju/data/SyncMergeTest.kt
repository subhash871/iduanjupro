package app.iduanju.data

import app.iduanju.core.manga.MangaItem
import app.iduanju.core.novel.LegadoCookies
import app.iduanju.core.novel.LegadoLogin
import app.iduanju.core.novel.NovelCache
import app.iduanju.core.novel.NovelChapter
import app.iduanju.core.novel.NovelHit
import app.iduanju.core.novel.NovelSources
import app.iduanju.manga.MangaStore
import app.iduanju.music.MusicNASConfig
import app.iduanju.music.MusicPlaylist
import app.iduanju.music.MusicSourceKind
import app.iduanju.music.MusicSourcePref
import app.iduanju.music.MusicStore
import app.iduanju.music.MusicSyncMeta
import app.iduanju.music.MusicTrack
import org.junit.Assert.*
import org.junit.Test
import java.io.File
import java.nio.file.Files

class SyncMergeTest {

    @Test
    fun watchHistoryDeletionTombstoneRemovesRecordOnDeviceBAndRevivesOnRewatch() {
        val s1 = WatchProgress("75001", "剧A", "", 4, 5, 60.0, 120.0, 1000L)
        val s2 = WatchProgress("75002", "剧B", "", 1, 2, 30.0, 120.0, 1100L)

        // Device B still has s1 & s2; Device A deleted s1 at t=2000 and only sends s2 + tombstone
        val (mergedOnB, metaB) = LibraryStore.mergeWatchHistoryState(
            localItems = listOf(s1, s2),
            localMeta = WatchHistoryMeta(),
            incomingItems = listOf(s2),
            incomingMeta = WatchHistoryMeta(deleted = mapOf("75001" to 2000L)),
        )
        assertEquals(listOf("75002"), mergedOnB.map { it.seriesId })
        assertEquals(2000L, metaB.deleted["75001"])

        // Re-watching s1 later at t=3000 revives it cleanly even if synced against older tombstone t=2000
        val rewatched = s1.copy(episodeIndex = 6, episodeNumber = 7, updatedAt = 3000L)
        val (revived, metaRevived) = LibraryStore.mergeWatchHistoryState(
            localItems = listOf(rewatched, s2),
            localMeta = metaB,
            incomingItems = listOf(s2),
            incomingMeta = WatchHistoryMeta(deleted = mapOf("75001" to 2000L)),
        )
        assertEquals(7, revived.first { it.seriesId == "75001" }.episodeNumber)
        assertNull(metaRevived.deleted["75001"])

        // Global clear at t=4000 suppresses older items on B while preserving items watched at t=5000
        val newerOnB = WatchProgress("75003", "新剧C", "", 0, 1, 15.0, 120.0, 5000L)
        val (afterClear, _) = LibraryStore.mergeWatchHistoryState(
            localItems = listOf(rewatched, s2, newerOnB),
            localMeta = WatchHistoryMeta(),
            incomingItems = emptyList(),
            incomingMeta = WatchHistoryMeta(clearedAt = 4000L),
        )
        assertEquals(listOf("75003"), afterClear.map { it.seriesId })
    }

    @Test
    fun favoritesAndMangaDeletionTombstonesPropagate() {
        val localFavs = mapOf(
            "75001" to Triple("剧A", "", 1000L),
            "75002" to Triple("剧B", "", 1000L),
        )
        val (mergedFavs, _) = LibraryStore.mergeFavoritesState(
            localItems = localFavs,
            localMeta = FavoritesMeta(added = mapOf("75001" to 1000L, "75002" to 1000L)),
            incomingItems = mapOf("75002" to Triple("剧B", "", 1000L)),
            incomingMeta = FavoritesMeta(
                added = mapOf("75002" to 1000L),
                deleted = mapOf("75001" to 2000L),
            ),
        )
        assertFalse(mergedFavs.containsKey("75001"))
        assertTrue(mergedFavs.containsKey("75002"))

        val m1 = MangaItem("baozi", "m1", "漫画1", "")
        val m2 = MangaItem("baozi", "m2", "漫画2", "")
        val (mergedManga, _) = MangaStore.mergeFavoritesState(
            localItems = listOf(m1, m2),
            localMeta = MangaStore.FavMeta(added = mapOf(m1.id to 1000L, m2.id to 1000L)),
            incomingItems = listOf(m2),
            incomingMeta = MangaStore.FavMeta(added = mapOf(m2.id to 1000L), deleted = mapOf(m1.id to 2000L)),
        )
        assertEquals(listOf(m2.id), mergedManga.map { it.id })
    }

    @Test
    fun crossPlatformSidNormalizationMatchesIosFormat() {
        assertEquals("huangguo:video:abc~123", LibraryStore.normalizePortableSid("hg:video:abc/123"))
        assertEquals("tg:chan:99:0", LibraryStore.normalizePortableSid("tg:chan/99/0"))
        assertEquals("tg:chan:99:0", LibraryStore.normalizePortableSid("tg:chan:99:0"))
    }

    @Test
    fun cloudWatchHistoryWithoutTimestampsPreservesCloudOrderAndLocalNewestRecord() {
        val localNewest = WatchProgress(
            seriesId = "com.iduanju.hongguo:900099",
            title = "刚看的最新短剧",
            cover = "https://img.example.com/newest.jpg",
            episodeIndex = 2,
            episodeNumber = 3,
            seconds = 18.0,
            duration = 60.0,
            updatedAt = 1_765_000_500_000L,
        )
        val localPreviouslyWatched = WatchProgress(
            seriesId = "com.iduanju.hongguo:800005",
            title = "之前本机看过的第5部",
            cover = "https://img.example.com/local5.jpg",
            episodeIndex = 7,
            episodeNumber = 8,
            seconds = 42.0,
            duration = 60.0,
            updatedAt = 1_765_000_100_000L,
        )

        // Simulate 15 Hongguo PC web history items (`updatedAtMs = 0`) ordered newest (index 0) -> oldest (index 14)
        val total = 15
        val cloudItems = (0 until total).map { idx ->
            val rawSid = "8000%02d".format(idx)
            WatchProgress(
                seriesId = "com.iduanju.hongguo:$rawSid",
                title = "云端短剧#$idx",
                cover = "https://img.example.com/c$idx.jpg",
                episodeIndex = 0,
                episodeNumber = 1,
                seconds = 10.0,
                duration = 60.0,
                updatedAt = LibraryStore.cloudHistoryTimestampMs(0L, idx, total),
            )
        }

        val (merged, _) = LibraryStore.mergeWatchHistoryState(
            localItems = listOf(localNewest, localPreviouslyWatched),
            localMeta = WatchHistoryMeta(deleted = mapOf("com.iduanju.hongguo:800012" to 1_765_000_200_000L)),
            incomingItems = cloudItems,
            incomingMeta = WatchHistoryMeta(),
            preferIncomingSyntheticOrder = true,
        )

        // 1. Locally watched items stay at the very front/top in exact descending watch order (never pushed to bottom or cut off by take(10))
        assertEquals("com.iduanju.hongguo:900099", merged[0].seriesId)
        assertEquals("com.iduanju.hongguo:800005", merged[1].seriesId)
        assertEquals(8, merged[1].episodeNumber)
        assertTrue(merged.take(10).any { it.seriesId == "com.iduanju.hongguo:900099" })

        // 2.Locally deleted item (800012) is not resurrected by un-timestamped cloud list
        assertFalse(merged.any { it.seriesId == "com.iduanju.hongguo:800012" })

        // 3. Remaining un-timestamped cloud items strictly preserve cloud newest-to-oldest order (0, 1, 2, 3, 4, 6, ..., 14) without inversion
        val expectedCloudTail = (0 until total)
            .filter { it != 5 && it != 12 }
            .map { "com.iduanju.hongguo:8000%02d".format(it) }
        assertEquals(expectedCloudTail, merged.drop(2).map { it.seriesId })

        // 4. Re-syncing after re-watching 800014 on PC web (moving 800014 to cloud index 0) updates synthetic order cleanly
        val reorderedRaw = listOf(14) + (0 until 14).toList()
        val reorderedCloud = reorderedRaw.mapIndexed { idx, num ->
            WatchProgress(
                seriesId = "com.iduanju.hongguo:8000%02d".format(num),
                title = "云端短剧#$num",
                cover = "https://img.example.com/c$num.jpg",
                episodeIndex = if (num == 14) 5 else 0,
                episodeNumber = if (num == 14) 6 else 1,
                seconds = 12.0,
                duration = 60.0,
                updatedAt = LibraryStore.cloudHistoryTimestampMs(0L, idx, reorderedRaw.size),
            )
        }
        val (resynced, _) = LibraryStore.mergeWatchHistoryState(
            localItems = merged,
            localMeta = WatchHistoryMeta(deleted = mapOf("com.iduanju.hongguo:800012" to 1_765_000_200_000L)),
            incomingItems = reorderedCloud,
            incomingMeta = WatchHistoryMeta(),
            preferIncomingSyntheticOrder = true,
        )
        assertEquals("com.iduanju.hongguo:900099", resynced[0].seriesId)
        assertEquals("com.iduanju.hongguo:800005", resynced[1].seriesId)
        assertEquals("com.iduanju.hongguo:800014", resynced[2].seriesId)
        assertEquals(6, resynced[2].episodeNumber)
    }

    @Test
    fun manualCloudSyncRestoresClearedHistoryWithEpisodesAndSurvivesWebDavMerge() {
        val clearTs = 1_765_001_000_000L
        val clearedMeta = WatchHistoryMeta(
            deleted = mapOf(
                "com.iduanju.hongguo:71001" to clearTs,
                "com.iduanju.hongguo:71002" to clearTs,
            ),
            clearedAt = clearTs,
        )
        val cloudItems = listOf(
            WatchProgress("com.iduanju.hongguo:71001", "剧甲", "https://img.example.com/1.jpg", 35, 36, 18.0, 60.0, 1_765_000_800_000L),
            WatchProgress("com.iduanju.hongguo:71002", "剧乙", "https://img.example.com/2.jpg", 46, 47, 25.0, 60.0, 1_765_000_500_000L),
        )

        // Background sync (`restoreCleared = false`) continues honoring local clear tombstone
        val (passiveMerged, _) = LibraryStore.mergeWatchHistoryState(
            localItems = emptyList(),
            localMeta = clearedMeta,
            incomingItems = cloudItems,
            incomingMeta = WatchHistoryMeta(),
            preferIncomingSyntheticOrder = true,
            restoreCleared = false,
        )
        assertTrue(passiveMerged.isEmpty())

        // Manual sync (`restoreCleared = true`) restores cloud records with exact episodes and newest-first order
        val (restored, restoredMeta) = LibraryStore.mergeWatchHistoryState(
            localItems = emptyList(),
            localMeta = clearedMeta,
            incomingItems = cloudItems,
            incomingMeta = WatchHistoryMeta(),
            preferIncomingSyntheticOrder = true,
            restoreCleared = true,
        )
        assertEquals(listOf("com.iduanju.hongguo:71001", "com.iduanju.hongguo:71002"), restored.map { it.seriesId })
        assertEquals(listOf(36, 47), restored.map { it.episodeNumber })
        assertNull(restoredMeta.deleted["com.iduanju.hongguo:71001"])
        assertNull(restoredMeta.deleted["com.iduanju.hongguo:71002"])

        // Subsequent WebDAV merge carrying the old clearTs must NOT wipe the restored items
        val (afterWebDav, _) = LibraryStore.mergeWatchHistoryState(
            localItems = restored,
            localMeta = restoredMeta,
            incomingItems = emptyList(),
            incomingMeta = WatchHistoryMeta(clearedAt = clearTs),
        )
        assertEquals(listOf("com.iduanju.hongguo:71001", "com.iduanju.hongguo:71002"), afterWebDav.map { it.seriesId })
        assertEquals(listOf(36, 47), afterWebDav.map { it.episodeNumber })

        // Post-clear locally watched drama stays strictly above restored pre-clear cloud records
        val localPostClear = WatchProgress("com.iduanju.hongguo:79999", "清空后新看", "", 4, 5, 10.0, 60.0, clearTs + 1L)
        val (withLocal, _) = LibraryStore.mergeWatchHistoryState(
            localItems = listOf(localPostClear),
            localMeta = clearedMeta,
            incomingItems = cloudItems,
            incomingMeta = WatchHistoryMeta(),
            preferIncomingSyntheticOrder = true,
            restoreCleared = true,
        )
        assertEquals(
            listOf("com.iduanju.hongguo:79999", "com.iduanju.hongguo:71001", "com.iduanju.hongguo:71002"),
            withLocal.map { it.seriesId },
        )
    }

    @Test
    fun musicMergePreservesNewerLoginAndRecentsAndHonorsLogout() {
        val tLocal = MusicTrack("t1", "歌1", "歌手1")
        val tRemote = MusicTrack("t2", "歌2", "歌手2")
        val localSrc = listOf(
            MusicSourcePref("netease", MusicSourceKind.NETEASE.id, true, "MUSIC_U=fresh_local", "本地用户", null),
        )
        val staleRemoteSrc = listOf(
            MusicSourcePref("netease", MusicSourceKind.NETEASE.id, true, null, null, null),
        )

        // Pulling stale remote backup without login MUST NOT wipe local login or local recents
        val merged = MusicStore.mergeState(
            localFavs = listOf(tLocal),
            localRecents = listOf(tLocal),
            localPlaylists = listOf(MusicPlaylist("pl1", "我的歌单", "1 首", tracks = listOf(tLocal), createdAtMs = 1000L)),
            localNas = listOf(MusicNASConfig("n1", MusicSourceKind.NAVIDROME.id, "NAS", "https://nas.test", "u", "p")),
            localSources = localSrc,
            localMeta = MusicSyncMeta(
                favAdded = mapOf("t1" to 2000L),
                recentsPlayedAt = mapOf("t1" to 2000L),
                sourceUpdatedAt = mapOf("netease" to 2000L),
            ),
            incomingFavs = listOf(tRemote),
            incomingRecents = listOf(tRemote),
            incomingPlaylists = emptyList(),
            incomingNas = emptyList(),
            incomingSources = staleRemoteSrc,
            incomingMeta = MusicSyncMeta(
                favAdded = mapOf("t2" to 1500L),
                recentsPlayedAt = mapOf("t2" to 1500L),
                sourceLoggedOutAt = mapOf("netease" to 1000L), // older logout < local login 2000L
            ),
        )
        assertEquals("MUSIC_U=fresh_local", merged.sources.first { it.kind == MusicSourceKind.NETEASE }.customCookie)
        assertEquals(listOf("t1", "t2"), merged.recents.map { it.id })
        assertEquals(listOf("t1", "t2"), merged.favorites.map { it.id })
        assertEquals(1, merged.playlists.size)
        assertEquals(1, merged.nas.size)

        // Newer explicit logout at t=3000 DOES propagate and log out local device
        val afterLogout = MusicStore.mergeState(
            localFavs = merged.favorites,
            localRecents = merged.recents,
            localPlaylists = merged.playlists,
            localNas = merged.nas,
            localSources = merged.sources,
            localMeta = merged.meta,
            incomingFavs = emptyList(),
            incomingRecents = emptyList(),
            incomingPlaylists = emptyList(),
            incomingNas = emptyList(),
            incomingSources = staleRemoteSrc,
            incomingMeta = MusicSyncMeta(sourceLoggedOutAt = mapOf("netease" to 3000L)),
        )
        assertNull(afterLogout.sources.first { it.kind == MusicSourceKind.NETEASE }.customCookie)
    }

    @Test
    fun novelCacheAndLegadoAuthMergeCorrectly() {
        val dir = Files.createTempDirectory("idj-sync-ut").toFile()
        try {
            NovelSources.configureStorage(dir)
            val cache = NovelCache(File(dir, "novel-cache-v2"))
            val src = "https://book.example.invalid"
            val hit = NovelHit("测试小说", "作者", "$src/b/1", "https://img/1.jpg")
            cache.saveBook(src, hit, listOf(NovelChapter("第1章", "$src/c/1", 0)), addedAtMs = 1000L)
            val files = cache.listBookJsonFiles()
            assertEquals(1, files.size)
            val rawJson = files.first().second.readText()

            // Restore into a second cache directory representing Device B
            val cacheB = NovelCache(File(dir, "novel-cache-b"))
            assertTrue(cacheB.mergeBookJson(rawJson))
            val restored = cacheB.books()
            assertEquals(1, restored.size)
            assertEquals("测试小说", restored.first().book.name)
            assertEquals(1000L, restored.first().addedAt)

            // Legado auth + cookie merge
            LegadoLogin.mergeAuthStatesFromSync(
                mapOf(src to mapOf("loginInfo" to "{\"u\":\"alice\"}", "_updatedAtMs" to "2000")),
            )
            assertEquals("{\"u\":\"alice\"}", LegadoLogin.exportAuthStatesForSync()[src]?.get("loginInfo"))

            LegadoCookies.mergeStored(
                listOf(LegadoCookies.Stored("sid", "abc", "book.example.invalid", "/", true, null)),
            )
            assertTrue(LegadoCookies.snapshotAll().any { it.name == "sid" && it.value == "abc" })
        } finally {
            LegadoCookies.clearForTest()
            dir.deleteRecursively()
        }
    }

    @Test
    fun mangaProgressTombstonePreventsResurrectionAndAllowsReRead() {
        val m1 = MangaItem("p.com.test", "m1", "漫画A", "")
        val m2 = MangaItem("p.com.test", "m2", "漫画B", "")
        val p1 = MangaStore.Progress(m1, "c1", "第1话", 2, 10, 1000L)
        val p2 = MangaStore.Progress(m2, "c2", "第2话", 5, 12, 1500L)

        val (merged, meta) = MangaStore.mergeProgressState(
            localItems = listOf(p1, p2),
            localMeta = MangaStore.ProgressMeta(),
            incomingItems = listOf(p2),
            incomingMeta = MangaStore.ProgressMeta(deleted = mapOf(m1.id to 2000L)),
        )
        assertEquals(listOf(m2.id), merged.map { it.item.id })
        assertEquals(2000L, meta.deleted[m1.id])

        val p1Revived = MangaStore.Progress(m1, "c3", "第3话", 1, 8, 3000L)
        val (revived, metaRevived) = MangaStore.mergeProgressState(
            localItems = listOf(p1Revived, p2),
            localMeta = meta,
            incomingItems = listOf(p2),
            incomingMeta = MangaStore.ProgressMeta(deleted = mapOf(m1.id to 2000L)),
        )
        assertEquals(listOf(m1.id, m2.id), revived.map { it.item.id })
        assertNull(metaRevived.deleted[m1.id])
    }
}
