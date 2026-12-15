part of '../app_controller.dart';

extension AppControllerNovelExt on AppController {
  // ==================== 小说（idj1 `type: "novel"`） ====================

  List<InstalledPlugin> get novelPlugins =>
      visiblePlugins.where((p) => p.type == 'novel').toList();

  /// 当前小说插件是否声明了某项可选能力（书评、段评、听书…）。
  bool novelCapability(String cap) {
    final pid = novelPluginId;
    if (pid == null) return false;
    for (final p in plugins) {
      if (p.id == pid) return p.capabilities.contains(cap);
    }
    return false;
  }

  List<String> get novelGroups {
    final out = <String>[];
    for (final c in novelCategories) {
      final g = c.resolvedGroup ?? '分类';
      if (!out.contains(g)) out.add(g);
    }
    return out;
  }

  List<CategoryDef> get novelGroupCategories => novelCategories
      .where((c) => (c.resolvedGroup ?? '分类') == (novelGroup ?? '分类'))
      .toList();

  Future<void> loadNovelShelf() async {
    if (core == null) return;
    try {
      final rows =
          await core!.invoke('novel.shelf', <String, dynamic>{}) as List;
      novelShelf = rows
          .map(
            (e) =>
                NovelShelfEntry.fromJson(Map<String, dynamic>.from(e as Map)),
          )
          .toList();
      notifyListeners();
    } catch (_) {
      // Shelf is local state only; a corrupt file must not block the tab.
    }
  }

  Future<void> selectNovelPlugin(String id) async {
    if (novelPluginId == id) return;
    _novelGen++;
    novelPluginId = id;
    novelCategories = [];
    novelCategoryId = null;
    novelGroup = null;
    novelItems = [];
    novelPage = 1;
    _novelNextOffset = null;
    _novelSessionId = null;
    _novelSearchQuery = null;
    novelHasMore = false;
    novelError = null;
    closeNovelDetail();
    notifyListeners();
    await loadNovelHome(reset: true);
  }

  /// `home()` 的 categories 决定分组与栏目；`items` 为空时自动进入第一个栏目。
  Future<void> loadNovelHome({bool reset = true}) async {
    final pid = novelPluginId;
    if (core == null || pid == null) return;
    final gen = ++_novelGen;
    loadingNovel = true;
    novelError = null;
    if (reset) {
      novelItems = [];
      novelPage = 1;
      _novelNextOffset = null;
      _novelSessionId = null;
      _novelSearchQuery = null;
      novelHasMore = false;
    }
    notifyListeners();
    try {
      final home = await core!.invoke('novel.home', {
        'pluginId': pid,
      }) as Map<String, dynamic>;
      if (gen != _novelGen) return;
      novelCategories = ((home['categories'] as List?) ?? const [])
          .map((e) => CategoryDef.fromJson(Map<String, dynamic>.from(e as Map)))
          .toList();
      final first = novelCategories.firstOrNull;
      novelGroup = first?.resolvedGroup ?? '分类';
      novelCategoryId = first?.id;
      final items = ((home['items'] as List?) ?? const [])
          .map((e) => NovelItem.fromJson(Map<String, dynamic>.from(e as Map)))
          .toList();
      if (items.isNotEmpty) {
        novelItems = items;
        novelPage = 2;
        novelHasMore = false;
      } else if (novelCategoryId != null) {
        await _loadNovelCategory(novelCategoryId!, 1, replace: true);
        return;
      }
    } catch (e) {
      if (gen != _novelGen) return;
      novelError = '$e';
    }
    if (gen == _novelGen) {
      loadingNovel = false;
      notifyListeners();
    }
  }

  Future<void> selectNovelCategory(String id) async {
    final cat = novelCategories.where((c) => c.id == id).firstOrNull;
    final targetGroup = cat?.resolvedGroup ?? '分类';
    if (novelCategoryId == id &&
        novelGroup == targetGroup &&
        _novelSearchQuery == null) {
      return;
    }
    novelGroup = targetGroup;
    novelCategoryId = id;
    _novelNextOffset = null;
    _novelSessionId = null;
    _novelSearchQuery = null;
    await _loadNovelCategory(id, 1, replace: true);
  }

  Future<void> loadMoreNovel() async {
    if (loadingNovel || !novelHasMore) return;
    final sq = _novelSearchQuery;
    if (sq != null && sq.isNotEmpty) {
      await _loadNovelSearch(sq, novelPage, replace: false);
      return;
    }
    final cat = novelCategoryId;
    if (cat == null) return;
    await _loadNovelCategory(cat, novelPage, replace: false);
  }

  Future<void> _loadNovelCategory(
    String categoryId,
    int page, {
    required bool replace,
  }) async {
    final pid = novelPluginId;
    if (core == null || pid == null) return;
    final gen = ++_novelGen;
    loadingNovel = true;
    novelError = null;
    if (replace) {
      _novelNextOffset = null;
      _novelSessionId = null;
    }
    notifyListeners();
    try {
      final res = await core!.invoke('novel.category', {
        'pluginId': pid,
        'categoryId': categoryId,
        'page': page,
        if (!replace && _novelNextOffset != null) 'offset': _novelNextOffset,
        if (!replace && _novelSessionId != null) 'sessionId': _novelSessionId,
      }) as Map<String, dynamic>;
      if (gen != _novelGen) return;
      final fresh = ((res['items'] as List?) ?? const [])
          .map((e) => NovelItem.fromJson(Map<String, dynamic>.from(e as Map)))
          .toList();
      final base = replace ? <NovelItem>[] : novelItems;
      final seen = base.map((x) => x.id).toSet();
      final added = fresh.where((x) => seen.add(x.id)).toList();
      novelItems = base + added;
      _novelNextOffset = res['nextOffset'];
      final sid = res['sessionId']?.toString();
      if (sid != null && sid.isNotEmpty) _novelSessionId = sid;
      novelHasMore = res['hasMore'] == true && added.isNotEmpty;
      novelPage = page + 1;
    } catch (e) {
      if (gen != _novelGen) return;
      novelError = '$e';
    }
    if (gen == _novelGen) {
      loadingNovel = false;
      notifyListeners();
    }
  }

  Future<void> searchNovel(String keyword) async {
    final kw = keyword.trim();
    if (kw.isEmpty) return;
    _novelSearchQuery = kw;
    novelCategoryId = null;
    _novelNextOffset = null;
    _novelSessionId = null;
    await _loadNovelSearch(kw, 1, replace: true);
  }

  Future<void> _loadNovelSearch(
    String keyword,
    int page, {
    required bool replace,
  }) async {
    final pid = novelPluginId;
    if (core == null || pid == null) return;
    final gen = ++_novelGen;
    loadingNovel = true;
    novelError = null;
    notifyListeners();
    try {
      final res = await core!.invoke('novel.search', {
        'pluginId': pid,
        'keyword': keyword,
        'page': page,
      }) as Map<String, dynamic>;
      if (gen != _novelGen) return;
      final fresh = ((res['items'] as List?) ?? const [])
          .map((e) => NovelItem.fromJson(Map<String, dynamic>.from(e as Map)))
          .toList();
      final base = replace ? <NovelItem>[] : novelItems;
      final seen = base.map((x) => x.id).toSet();
      final added = fresh.where((x) => seen.add(x.id)).toList();
      novelItems = base + added;
      novelHasMore = res['hasMore'] == true && added.isNotEmpty;
      novelPage = page + 1;
    } catch (e) {
      if (gen != _novelGen) return;
      novelError = '$e';
    }
    if (gen == _novelGen) {
      loadingNovel = false;
      notifyListeners();
    }
  }

  Future<void> openNovelDetail(NovelItem item) async {
    final pid = novelPluginId;
    if (core == null || pid == null) return;
    final gen = ++_novelDetailGen;
    novelDetail = item;
    novelDetailInfo = null;
    novelChapters = [];
    novelDetailError = null;
    novelReviews = [];
    novelReviewsOpen = false;
    novelParaIndex = null;
    loadingNovelDetail = true;
    notifyListeners();
    try {
      final detail = await core!.invoke('novel.detail', {
        'pluginId': pid,
        'bookId': item.id,
      }) as Map<String, dynamic>;
      if (gen != _novelDetailGen) return;
      novelDetailInfo = NovelDetail.fromJson(detail);
      final inline = ((detail['chapters'] as List?) ?? const [])
          .map(
            (e) =>
                NovelChapterItem.fromJson(Map<String, dynamic>.from(e as Map)),
          )
          .toList();
      if (inline.isNotEmpty) {
        novelChapters = inline;
      } else {
        final acc = <NovelChapterItem>[];
        final seen = <String>{};
        final seenCursors = <String>{};
        var chPage = 1;
        String? cursor;
        for (var round = 0; round < 50; round++) {
          final res = await core!.invoke('novel.chapters', {
            'pluginId': pid,
            'bookId': item.id,
            'page': chPage,
            if (cursor != null && cursor.isNotEmpty) 'cursor': cursor,
          }) as Map<String, dynamic>;
          if (gen != _novelDetailGen) return;
          final rows = ((res['chapters'] as List?) ?? const [])
              .map(
                (e) => NovelChapterItem.fromJson(
                  Map<String, dynamic>.from(e as Map),
                ),
              )
              .toList();
          var added = 0;
          for (final ch in rows) {
            if (seen.add(ch.id)) {
              acc.add(ch);
              added++;
            }
          }
          if (res['hasMore'] != true || added == 0) break;
          final next = res['nextCursor']?.toString().trim();
          if (next != null && next.isNotEmpty) {
            if (!seenCursors.add(next)) break;
            cursor = next;
          } else {
            cursor = null;
          }
          chPage++;
        }
        novelChapters = acc;
      }
    } catch (e) {
      if (gen != _novelDetailGen) return;
      novelDetailError = '$e';
    }
    if (gen == _novelDetailGen) {
      loadingNovelDetail = false;
      notifyListeners();
    }
  }

  void closeNovelDetail() {
    _novelDetailGen++;
    _novelChapterGen++;
    unawaited(closeNovelAudio());
    novelDetail = null;
    novelDetailInfo = null;
    novelChapters = [];
    novelDetailError = null;
    novelChapter = null;
    novelChapterError = null;
    novelParaIndex = null;
    novelReviewsOpen = false;
    novelReviews = [];
    novelReviewsError = null;
    _novelReviewsCursor = null;
    novelReviewsHasMore = false;
    loadingNovelChapter = false;
    notifyListeners();
  }

  void closeNovelReader() {
    _novelChapterGen++;
    unawaited(closeNovelAudio());
    novelChapter = null;
    novelChapterError = null;
    novelParaIndex = null;
    novelReviewsOpen = false;
    novelReviews = [];
    novelReviewsError = null;
    _novelReviewsCursor = null;
    novelReviewsHasMore = false;
    loadingNovelChapter = false;
    notifyListeners();
  }

  /// 正文按需拉取；同时把阅读位置写回本地书架（`pluginId + bookId` 为键）。
  Future<void> openNovelChapter(int index) async {
    final pid = novelPluginId;
    final book = novelDetail;
    if (core == null || pid == null || book == null || novelChapters.isEmpty) {
      return;
    }
    final gen = ++_novelChapterGen;
    final safe = index.clamp(0, novelChapters.length - 1);
    final chapter = novelChapters[safe];
    novelChapterIndex = safe;
    novelParaIndex = null;
    novelReviewsOpen = false;
    novelReviews = [];
    novelReviewsError = null;
    novelChapterError = null;
    loadingNovelChapter = true;
    if (novelChapter != null) novelChapter = null;
    notifyListeners();
    try {
      final content = await core!.invoke('novel.content', {
        'pluginId': pid,
        'bookId': book.id,
        'chapterId': chapter.id,
      }) as Map<String, dynamic>;
      if (gen != _novelChapterGen) return;
      novelChapter = NovelContent.fromJson(content);
      await _upsertNovelShelf(book, chapter, safe);
      if (novelAudioOpen) {
        await openNovelAudio();
      }
    } catch (e) {
      if (gen != _novelChapterGen) return;
      novelChapterError = '$e';
    }
    if (gen == _novelChapterGen) {
      loadingNovelChapter = false;
      notifyListeners();
    }
  }

  Future<void> _upsertNovelShelf(
    NovelItem book,
    NovelChapterItem chapter,
    int index,
  ) async {
    final pid = novelPluginId;
    if (core == null || pid == null) return;
    final total = novelChapters.length;
    final ratio = total <= 0 ? 0.0 : (index + 1) / total;
    try {
      await core!.invoke('novel.shelf_upsert', {
        'pluginId': pid,
        'bookId': book.id,
        'title': book.title,
        'author': book.author,
        'cover': book.cover,
        'chapterId': chapter.id,
        'chapterIndex': index,
        'chapterTitle': chapter.title,
        'chapterCount': total,
        'progressRatio': ratio,
      });
      await loadNovelShelf();
      if (accountProfiles.containsKey(pid) &&
          novelCapability('accountReportNovelProgress')) {
        unawaited(
          core!
              .invoke('novel.report_progress', {
                'pluginId': pid,
                'bookId': book.id,
                'chapterId': chapter.id,
                'chapterIndex': index,
                'progressRatio': ratio,
                'readAtMs': DateTime.now().millisecondsSinceEpoch,
              })
              .catchError((_) => null),
        );
      }
    } catch (_) {
      // 本地书架写失败不影响阅读本身。
    }
  }

  /// 清掉本机缓存的章节正文（`pluginId` 为空 = 所有小说插件）。
  Future<int> clearNovelCache({String? pluginId}) async {
    if (core == null) return 0;
    try {
      final res = await core!.invoke('novel.clear_cache', {
        'pluginId': ?pluginId,
      }) as Map<String, dynamic>;
      final removed = (res['removed'] as num?)?.toInt() ?? 0;
      showToast('已清理 $removed 章缓存');
      return removed;
    } catch (e) {
      showToast('清理缓存失败：$e');
      return 0;
    }
  }

  Future<void> removeNovelShelfEntry(NovelShelfEntry row) async {
    if (core == null) return;
    try {
      await core!.invoke('novel.shelf_remove', {
        'pluginId': row.pluginId,
        'bookId': row.bookId,
      });
      if (accountProfiles.containsKey(row.pluginId) &&
          plugins.any(
            (p) =>
                p.id == row.pluginId &&
                p.capabilities.contains('accountSetBookshelf'),
          )) {
        unawaited(
          core!
              .invoke('novel.set_bookshelf', {
                'pluginId': row.pluginId,
                'bookId': row.bookId,
                'inShelf': false,
              })
              .catchError((_) => null),
        );
      }
    } catch (_) {}
    await loadNovelShelf();
  }

  /// 从书架行继续阅读：切到对应插件 → 打开详情 → 跳到上次章节。
  Future<void> resumeNovelShelfEntry(NovelShelfEntry row) async {
    if (novelPluginId != row.pluginId) {
      novelPluginId = row.pluginId;
      await loadNovelHome(reset: true);
    }
    await openNovelDetail(
      NovelItem(
        id: row.bookId,
        pluginId: row.pluginId,
        title: row.title,
        author: row.author,
        cover: row.cover,
      ),
    );
    if (novelChapters.isNotEmpty) {
      await openNovelChapter(
        row.chapterIndex.clamp(0, novelChapters.length - 1),
      );
    }
  }

  // ==================== 听书（插件 `audioPlay`） ====================

  bool get novelAudioAvailable =>
      novelCapability('audioPlay') &&
      novelDetail != null &&
      novelChapters.isNotEmpty;

  /// 打开听书条并播放当前章节；已打开时切章会重新取址。
  Future<void> openNovelAudio() async {
    final pid = novelPluginId;
    final book = novelDetail;
    if (core == null || pid == null || book == null || novelChapters.isEmpty) {
      return;
    }
    final gen = ++_novelAudioGen;
    novelAudioOpen = true;
    novelAudioError = null;
    novelAudioLoading = true;
    notifyListeners();
    try {
      final chapter =
          novelChapters[novelChapterIndex.clamp(0, novelChapters.length - 1)];
      final res = await core!.invoke('novel.audio', {
        'pluginId': pid,
        'bookId': book.id,
        'chapterId': chapter.id,
        if (novelAudioToneId != null) 'toneId': novelAudioToneId,
      }) as Map<String, dynamic>;
      if (gen != _novelAudioGen) return;
      final rawUrl = (res['url'] ?? '').toString();
      final proxiedUrl = (res['proxiedUrl'] ?? '').toString();
      final url = proxiedUrl.isNotEmpty ? proxiedUrl : rawUrl;
      if (url.isEmpty) throw StateError('插件没有返回音频地址');
      final headers = ((res['headers'] as Map?) ?? const {}).map(
        (k, v) => MapEntry(k.toString(), v.toString()),
      );
      final isLocalProxy =
          url.startsWith('http://127.0.0.1:') || url.startsWith('http://localhost:');
      final tones = ((res['tones'] as List?) ?? const [])
          .whereType<Map>()
          .map(
            (e) => NovelAudioTone(
              id: (e['id'] ?? '').toString(),
              name: (e['name'] ?? '').toString(),
            ),
          )
          .where((t) => t.id.isNotEmpty && t.name.isNotEmpty)
          .toList();
      if (tones.isNotEmpty) novelAudioTones = tones;
      novelAudioUrl = url;
      novelAudioPosition = 0;
      novelAudioDuration =
          ((res['durationMs'] as num?)?.toDouble() ?? 0) / 1000.0;
      // 音频仲裁：听书开播时暂停音乐与视频，避免双声道重叠。
      unawaited(musicPlayer.pause());
      unawaited(videoPlayer.pause());
      await novelAudioPlayer.open(
        isLocalProxy || headers.isEmpty
            ? Media(url)
            : Media(url, httpHeaders: headers),
      );
      if (gen != _novelAudioGen) return;
      await novelAudioPlayer.play();
    } catch (e) {
      if (gen != _novelAudioGen) return;
      novelAudioError = '$e';
      // 保持听书条展开以便呈现错误原因与重试入口。
    }
    if (gen == _novelAudioGen) {
      novelAudioLoading = false;
      notifyListeners();
    }
  }

  Future<void> toggleNovelAudioPlay() async {
    if (!novelAudioOpen || novelAudioError != null || novelAudioUrl == null) {
      await openNovelAudio();
      return;
    }
    if (novelAudioPlaying) {
      await novelAudioPlayer.pause();
    } else {
      unawaited(musicPlayer.pause());
      unawaited(videoPlayer.pause());
      await novelAudioPlayer.play();
    }
    notifyListeners();
  }

  Future<void> closeNovelAudio() async {
    _novelAudioGen++;
    novelAudioOpen = false;
    novelAudioError = null;
    novelAudioPlaying = false;
    novelAudioPosition = 0;
    novelAudioDuration = 0;
    novelAudioTones = [];
    novelAudioUrl = null;
    await novelAudioPlayer.stop();
    notifyListeners();
  }

  Future<void> seekNovelAudio(double seconds) async {
    if (!novelAudioOpen) return;
    await novelAudioPlayer.seek(
      Duration(milliseconds: (seconds * 1000).round()),
    );
  }

  Future<void> selectNovelAudioTone(String toneId) async {
    novelAudioToneId = toneId;
    if (novelAudioOpen) await openNovelAudio();
  }

  /// 详情页右栏：书评（只读）。`reset=false` 表示继续翻页。
  Future<void> openNovelReviews({bool reset = true}) async {
    final pid = novelPluginId;
    final book = novelDetail;
    if (core == null || pid == null || book == null) return;
    if (!novelCapability('reviews')) return;
    novelReviewsOpen = true;
    if (loadingNovelReviews) return;
    loadingNovelReviews = true;
    novelReviewsError = null;
    if (reset) {
      novelReviews = [];
      _novelReviewsCursor = null;
      novelReviewsHasMore = false;
    }
    notifyListeners();
    try {
      final res = await core!.invoke('novel.reviews', {
        'pluginId': pid,
        'bookId': book.id,
        'page': reset ? 1 : (novelReviews.length ~/ 20) + 2,
        if (!reset && _novelReviewsCursor != null)
          'cursor': _novelReviewsCursor,
      }) as Map<String, dynamic>;
      final page = NovelReviewPage.fromJson(res);
      final seen = novelReviews.map((r) => r.id).toSet();
      novelReviews = reset
          ? page.items
          : novelReviews + page.items.where((r) => seen.add(r.id)).toList();
      _novelReviewsCursor = page.nextCursor;
      novelReviewsHasMore = page.hasMore;
    } catch (e) {
      novelReviewsError = '$e';
    }
    loadingNovelReviews = false;
    notifyListeners();
  }

  void closeNovelReviews() {
    novelReviewsOpen = false;
    novelReviews = [];
    novelReviewsError = null;
    _novelReviewsCursor = null;
    novelReviewsHasMore = false;
    notifyListeners();
  }

  /// 阅读器里点某一段：拉这一段的段评（只读）。
  Future<void> toggleNovelParagraphComments(int paraIndex) async {
    if (novelParaIndex == paraIndex) {
      closeNovelParagraphComments();
      return;
    }
    novelParaIndex = paraIndex;
    await _loadNovelParagraphComments(paraIndex, reset: true);
  }

  Future<void> reloadNovelParagraphComments() async {
    final para = novelParaIndex;
    if (para == null) return;
    await _loadNovelParagraphComments(para, reset: true);
  }

  Future<void> loadMoreNovelParagraphComments() async {
    final para = novelParaIndex;
    if (para == null || loadingNovelReviews || !novelReviewsHasMore) return;
    await _loadNovelParagraphComments(para, reset: false);
  }

  Future<void> _loadNovelParagraphComments(
    int paraIndex, {
    required bool reset,
  }) async {
    final pid = novelPluginId;
    final book = novelDetail;
    if (core == null || pid == null || book == null || novelChapters.isEmpty) {
      return;
    }
    novelReviewsOpen = true;
    novelReviewsError = null;
    if (reset) {
      novelReviews = [];
      _novelReviewsCursor = null;
      novelReviewsHasMore = false;
    }
    loadingNovelReviews = true;
    notifyListeners();
    try {
      final res = await core!.invoke('novel.paragraph_comments', {
        'pluginId': pid,
        'bookId': book.id,
        'chapterId':
            novelChapters[novelChapterIndex.clamp(0, novelChapters.length - 1)]
                .id,
        'paraIndex': paraIndex,
        if (!reset && _novelReviewsCursor != null)
          'cursor': _novelReviewsCursor,
      }) as Map<String, dynamic>;
      if (novelParaIndex != paraIndex) return;
      final page = NovelReviewPage.fromJson(res);
      final seen = novelReviews.map((r) => r.id).toSet();
      novelReviews = reset
          ? page.items
          : novelReviews + page.items.where((r) => seen.add(r.id)).toList();
      _novelReviewsCursor = page.nextCursor;
      novelReviewsHasMore = page.hasMore;
    } catch (e) {
      if (novelParaIndex != paraIndex) return;
      novelReviewsError = '$e';
    }
    if (novelParaIndex == paraIndex) {
      loadingNovelReviews = false;
      notifyListeners();
    }
  }

  void closeNovelParagraphComments() {
    novelParaIndex = null;
    novelReviewsOpen = false;
    novelReviews = [];
    novelReviewsError = null;
    _novelReviewsCursor = null;
    novelReviewsHasMore = false;
    notifyListeners();
  }

  Future<void> refreshLogs({String scope = ''}) async {
    if (core == null) return;
    final list = await core!.invoke('logs.list', {'scope': scope}) as List;
    logs = list
        .map((e) => CoreLogEntry.fromJson(Map<String, dynamic>.from(e as Map)))
        .toList()
        .reversed
        .toList();
    notifyListeners();
  }
}
