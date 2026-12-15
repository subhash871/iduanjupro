part of '../app_controller.dart';

class TgChannelPreviewSession {
  final String username;
  int? focusMsgId;
  TgChannel info;
  List<TgPost> posts;
  int? beforeCursor;
  String source; // 'mtproto' | 'web'
  bool loading;
  bool loadingMore;
  String? error;
  String searchQuery;

  TgChannelPreviewSession({
    required this.username,
    this.focusMsgId,
    TgChannel? initialInfo,
    List<TgPost>? initialPosts,
    this.beforeCursor,
    this.source = 'web',
    this.loading = false,
    this.loadingMore = false,
    this.error,
    this.searchQuery = '',
  }) : info = initialInfo ?? TgChannel(username: username),
       posts = initialPosts ?? <TgPost>[];
}

extension AppControllerTelegramExt on AppController {
  // ==================== Computed Telegram Lists & Active Overlay ====================

  List<TgChannel> get visibleTgChannels => tgChannels.where((c) => !c.isAdult || settings.showAdult).toList();

  TgChannelPreviewSession? get activeTgPreview => tgPreviewStack.isEmpty ? null : tgPreviewStack.last;

  bool get hasOpenTelegramOverlay =>
      tgImageViewerTarget != null ||
      tgSuggestRulePost != null ||
      tgBotTarget != null ||
      tgInviteTarget != null ||
      tgAuthModalOpen ||
      tgManageModalOpen ||
      tgPreviewStack.isNotEmpty;

  /// Closes the topmost open Telegram modal/drawer; returns true if one was closed.
  bool closeTopTelegramOverlay() {
    if (tgImageViewerTarget != null) {
      tgImageViewerTarget = null;
      notifyListeners();
      return true;
    }
    if (tgSuggestRulePost != null) {
      tgSuggestRulePost = null;
      notifyListeners();
      return true;
    }
    if (tgBotTarget != null) {
      tgBotTarget = null;
      notifyListeners();
      return true;
    }
    if (tgInviteTarget != null) {
      tgInviteTarget = null;
      notifyListeners();
      return true;
    }
    if (tgAuthModalOpen) {
      tgAuthModalOpen = false;
      notifyListeners();
      return true;
    }
    if (tgManageModalOpen) {
      tgManageModalOpen = false;
      notifyListeners();
      return true;
    }
    if (tgPreviewStack.isNotEmpty) {
      tgPreviewStack.removeLast();
      notifyListeners();
      return true;
    }
    return false;
  }

  TgChannel? findTgChannel(String username) {
    final clean = username.trim().replaceFirst(RegExp(r'^@'), '').toLowerCase();
    if (clean.isEmpty) return null;
    return tgChannels.where((c) => c.id == clean).firstOrNull;
  }

  // ==================== Feed, Pagination, Search & Channel CRUD ====================

  void ensureTelegramLoaded() {
    if (!tgFeedLoaded && !loadingTgFeed) {
      unawaited(loadTelegramFeed(reset: true));
    }
    unawaited(refreshTelegramAuth());
    if (tgAuth.isReady && tgChats.isEmpty && !loadingTgChats) {
      unawaited(loadTelegramChats());
    }
  }

  void setTgAuthModalOpen(bool open) {
    if (tgAuthModalOpen == open) return;
    tgAuthModalOpen = open;
    if (open) {
      unawaited(refreshTelegramAuth());
    }
    notifyListeners();
  }

  void setTgManageModalOpen(bool open) {
    if (tgManageModalOpen == open) return;
    tgManageModalOpen = open;
    notifyListeners();
  }

  void openTgSuggestRuleModal(TgPost? post) {
    tgSuggestRulePost = post;
    notifyListeners();
  }

  Future<void> selectTelegramChannel(String? username) async {
    final clean = username?.trim().replaceFirst(RegExp(r'^@'), '');
    final normalized = (clean == null || clean.isEmpty) ? null : clean;
    tgSelectedChatId = null;
    tgSelectedChatTitle = '';
    tgSelectedChannel = normalized;
    tgSearchQuery = '';
    await loadTelegramFeed(reset: true);
  }

  Future<void> selectTelegramChat(TdChat chat) async {
    tgSelectedChannel = null;
    tgSelectedChatId = chat.id;
    tgSelectedChatTitle = chat.title.trim().isEmpty
        ? (chat.username.isEmpty ? '会话 #${chat.id}' : '@${chat.username}')
        : chat.title.trim();
    tgSearchQuery = '';
    await loadTelegramFeed(reset: true);
  }

  bool get canLoadMoreTgFeed {
    if (loadingTgFeed || loadingMoreTgFeed) return false;
    if (tgSelectedChatId != null || tgSelectedChannel != null || tgSearchQuery.trim().isNotEmpty) {
      return _tgSingleBefore != null && _tgSingleBefore! > 0;
    }
    return _tgCursors.isNotEmpty;
  }

  Future<void> loadTelegramFeed({bool reset = true}) async {
    if (core == null) return;
    if (!reset && !canLoadMoreTgFeed) return;
    final gen = ++_tgLoadGen;
    if (reset) {
      loadingTgFeed = true;
      tgFeedError = null;
      tgChannelErrors = {};
      _tgCursors = {};
      _tgSingleBefore = null;
    } else {
      loadingMoreTgFeed = true;
    }
    notifyListeners();

    try {
      final q = tgSearchQuery.trim();
      Map<String, dynamic> res;
      if (tgSelectedChatId != null) {
        if (q.isNotEmpty) {
          res = await core!.invoke('tg.search', {
            'chatId': tgSelectedChatId,
            'query': q,
            if (!reset && _tgSingleBefore != null) 'before': _tgSingleBefore,
          }) as Map<String, dynamic>;
        } else {
          res = await core!.invoke('tg.chat.history', {
            'chatId': tgSelectedChatId,
            if (!reset && _tgSingleBefore != null) 'before': _tgSingleBefore,
          }) as Map<String, dynamic>;
        }
      } else if (q.isNotEmpty) {
        res = await core!.invoke('tg.search', {
          'query': q,
          if (tgSelectedChannel != null) 'channel': tgSelectedChannel,
          if (!reset && _tgSingleBefore != null) 'before': _tgSingleBefore,
        }) as Map<String, dynamic>;
      } else {
        res = await core!.invoke('tg.feed.load', {
          if (tgSelectedChannel != null) 'channel': tgSelectedChannel,
          if (!reset && tgSelectedChannel != null && _tgSingleBefore != null) 'before': _tgSingleBefore,
          if (!reset && tgSelectedChannel == null && _tgCursors.isNotEmpty) 'cursors': _tgCursors,
        }) as Map<String, dynamic>;
      }

      if (_disposed || gen != _tgLoadGen) return;

      final incoming = ((res['posts'] as List?) ?? const [])
          .whereType<Map>()
          .map((e) => TgPost.fromJson(Map<String, dynamic>.from(e)))
          .where((p) => !p.isService)
          .toList();

      if (reset) {
        tgPosts = incoming;
      } else {
        final seen = tgPosts.map((p) => p.uniqueKey).toSet();
        tgPosts = [...tgPosts, ...incoming.where((p) => seen.add(p.uniqueKey))];
      }

      if (res['channels'] is List) {
        tgChannels = (res['channels'] as List)
            .whereType<Map>()
            .map((e) => TgChannel.fromJson(Map<String, dynamic>.from(e)))
            .where((c) => c.username.isNotEmpty)
            .toList();
      }
      if (res['cursors'] is Map) {
        final next = <String, int>{};
        (res['cursors'] as Map).forEach((k, v) {
          final b = (v as num?)?.toInt() ?? 0;
          if (b > 0) next[k.toString().toLowerCase()] = b;
        });
        _tgCursors = next;
      } else {
        _tgCursors = {};
      }
      _tgSingleBefore = (res['before'] as num?)?.toInt();
      tgBlockedCount = (res['blockedCount'] as num?)?.toInt() ?? 0;
      final src = (res['source'] ?? '').toString().trim();
      if (src.isNotEmpty) tgFeedSource = src;

      if (res['errors'] is Map) {
        tgChannelErrors = (res['errors'] as Map).map((k, v) => MapEntry(k.toString().toLowerCase(), v.toString()));
      } else {
        tgChannelErrors = {};
      }
      tgFeedLoaded = true;
    } catch (e) {
      if (_disposed || gen != _tgLoadGen) return;
      final clean = e.toString().replaceFirst(RegExp(r'^\[[^\]]+\]\s*'), '');
      if (reset) {
        tgFeedError = clean;
        tgPosts = [];
      } else {
        showToast(clean);
      }
      tgFeedLoaded = true;
    } finally {
      if (!_disposed && gen == _tgLoadGen) {
        loadingTgFeed = false;
        loadingMoreTgFeed = false;
        notifyListeners();
      }
    }
  }

  Future<void> searchTelegramPosts(String query) async {
    tgSearchQuery = query.trim();
    await loadTelegramFeed(reset: true);
  }

  Future<String?> addTelegramChannel(String raw, {bool isAdult = false, bool adBlock = true}) async {
    if (core == null) return '核心尚未就绪';
    try {
      final res = await core!.invoke('tg.channel.add', {
        'raw': raw.trim(),
        'isAdult': isAdult,
        'adBlock': adBlock,
      }) as Map<String, dynamic>;
      if (_disposed) return null;
      if (res['channels'] is List) {
        tgChannels = (res['channels'] as List)
            .whereType<Map>()
            .map((e) => TgChannel.fromJson(Map<String, dynamic>.from(e)))
            .toList();
      }
      final ch = res['channel'] is Map ? TgChannel.fromJson(Map<String, dynamic>.from(res['channel'] as Map)) : null;
      final existed = res['alreadyExists'] == true;
      showToast(existed ? '频道 @${ch?.username ?? raw} 已在订阅列表中' : '已订阅 @${ch?.username ?? raw}');
      notifyListeners();
      if (!existed) {
        unawaited(loadTelegramFeed(reset: true));
      }
      return null;
    } catch (e) {
      return e.toString().replaceFirst(RegExp(r'^\[[^\]]+\]\s*'), '');
    }
  }

  Future<void> removeTelegramChannel(String username) async {
    if (core == null) return;
    final clean = username.trim().replaceFirst(RegExp(r'^@'), '');
    try {
      final res = await core!.invoke('tg.channel.remove', {'username': clean}) as Map<String, dynamic>;
      if (_disposed) return;
      if (res['channels'] is List) {
        tgChannels = (res['channels'] as List)
            .whereType<Map>()
            .map((e) => TgChannel.fromJson(Map<String, dynamic>.from(e)))
            .toList();
      }
      if (tgSelectedChannel?.toLowerCase() == clean.toLowerCase()) {
        tgSelectedChannel = null;
      }
      showToast('已取消订阅 @$clean');
      notifyListeners();
      unawaited(loadTelegramFeed(reset: true));
    } catch (e) {
      showToast('移除频道失败：$e');
    }
  }

  Future<void> updateTelegramChannel(String username, {String? title, bool? isAdult, bool? adBlock}) async {
    if (core == null) return;
    try {
      final res = await core!.invoke('tg.channel.update', {
        'username': username,
        'title': ?title,
        'isAdult': ?isAdult,
        'adBlock': ?adBlock,
      }) as Map<String, dynamic>;
      if (_disposed) return;
      if (res['channels'] is List) {
        tgChannels = (res['channels'] as List)
            .whereType<Map>()
            .map((e) => TgChannel.fromJson(Map<String, dynamic>.from(e)))
            .toList();
      }
      notifyListeners();
      if (adBlock != null || isAdult != null) {
        unawaited(loadTelegramFeed(reset: true));
      }
    } catch (e) {
      showToast('更新频道设置失败：$e');
    }
  }

  // ==================== Ad-Block Rules & Mirror Config ====================

  Future<String?> addTelegramRule({required String kind, required String pattern, String? channel}) async {
    if (core == null) return '核心尚未就绪';
    try {
      final res = await core!.invoke('tg.rule.add', {
        'kind': kind,
        'pattern': pattern,
        if (channel != null && channel.trim().isNotEmpty) 'channel': channel.trim(),
      }) as Map<String, dynamic>;
      if (_disposed) return null;
      if (res['rules'] is List) {
        tgRules = (res['rules'] as List)
            .whereType<Map>()
            .map((e) => TgRule.fromJson(Map<String, dynamic>.from(e)))
            .toList();
      }
      notifyListeners();
      unawaited(loadTelegramFeed(reset: true));
      return null;
    } catch (e) {
      return e.toString().replaceFirst(RegExp(r'^\[[^\]]+\]\s*'), '');
    }
  }

  Future<void> removeTelegramRule(String id) async {
    if (core == null) return;
    try {
      final res = await core!.invoke('tg.rule.remove', {'id': id}) as Map<String, dynamic>;
      if (_disposed) return;
      if (res['rules'] is List) {
        tgRules = (res['rules'] as List)
            .whereType<Map>()
            .map((e) => TgRule.fromJson(Map<String, dynamic>.from(e)))
            .toList();
      }
      notifyListeners();
      unawaited(loadTelegramFeed(reset: true));
    } catch (_) {}
  }

  Future<void> toggleTelegramRule(String id, bool enabled) async {
    if (core == null) return;
    try {
      final res = await core!.invoke('tg.rule.toggle', {'id': id, 'enabled': enabled}) as Map<String, dynamic>;
      if (_disposed) return;
      if (res['rules'] is List) {
        tgRules = (res['rules'] as List)
            .whereType<Map>()
            .map((e) => TgRule.fromJson(Map<String, dynamic>.from(e)))
            .toList();
      }
      notifyListeners();
      unawaited(loadTelegramFeed(reset: true));
    } catch (_) {}
  }

  Future<List<TgRule>> suggestTelegramRules(TgPost post) async {
    if (core == null) return const [];
    try {
      final res = await core!.invoke('tg.rule.suggest', {'post': post.toJson()}) as Map<String, dynamic>;
      return ((res['suggestions'] as List?) ?? const [])
          .whereType<Map>()
          .map((e) => TgRule.fromJson(Map<String, dynamic>.from(e)))
          .toList();
    } catch (_) {
      return const [];
    }
  }

  Future<String?> updateTelegramFilterConfig({String? filterMode, bool? heuristics, String? baseUrl}) async {
    if (core == null) return '核心尚未就绪';
    try {
      final res = await core!.invoke('tg.filter.config', {
        'filterMode': ?filterMode,
        'heuristics': ?heuristics,
        'baseUrl': ?baseUrl,
      }) as Map<String, dynamic>;
      if (_disposed) return null;
      tgFilterMode = (res['filterMode'] ?? tgFilterMode).toString();
      tgHeuristics = res['heuristics'] == true;
      tgBaseUrl = (res['baseUrl'] ?? tgBaseUrl).toString();
      notifyListeners();
      unawaited(loadTelegramFeed(reset: true));
      return null;
    } catch (e) {
      return e.toString().replaceFirst(RegExp(r'^\[[^\]]+\]\s*'), '');
    }
  }

  // ==================== Pure-Rust MTProto (`TG API`) Auth & Chats ====================

  Future<void> refreshTelegramAuth() async {
    if (core == null) return;
    try {
      final res = await core!.invoke('tg.auth.status') as Map<String, dynamic>;
      if (_disposed) return;
      final prevReady = tgAuth.isReady;
      tgAuth = TdAuthStatus.fromJson(res);
      notifyListeners();
      if (!prevReady && tgAuth.isReady) {
        unawaited(loadTelegramChats());
        if (tgFeedLoaded) {
          unawaited(loadTelegramFeed(reset: true));
        }
      }
    } catch (_) {}
  }

  Future<String?> _invokeTgAuthStep(String method, [Map<String, dynamic> params = const {}]) async {
    if (core == null) return '核心尚未就绪';
    try {
      final prevReady = tgAuth.isReady;
      final res = await core!.invoke(method, params) as Map<String, dynamic>;
      if (_disposed) return null;
      tgAuth = TdAuthStatus.fromJson(res);
      notifyListeners();
      if (!prevReady && tgAuth.isReady) {
        showToast('TG API 已登录：${tgAuth.user}');
        unawaited(loadTelegramChats());
        unawaited(loadTelegramFeed(reset: true));
        if (activeTgPreview != null) {
          unawaited(loadTgPreviewPage(reset: true));
        }
      }
      return null;
    } catch (e) {
      await refreshTelegramAuth();
      return e.toString().replaceFirst(RegExp(r'^\[[^\]]+\]\s*'), '');
    }
  }

  Future<String?> saveTelegramCredentials({
    required String apiId,
    required String apiHash,
    required String socksProxy,
  }) => _invokeTgAuthStep('tg.auth.save_creds', {
    'apiId': apiId.trim(),
    'apiHash': apiHash.trim(),
    'socksProxy': socksProxy.trim(),
  });

  Future<String?> clearTelegramCredentials() => _invokeTgAuthStep('tg.auth.clear_creds');

  Future<String?> startTelegramAuth() => _invokeTgAuthStep('tg.auth.start');

  Future<String?> sendTelegramPhone(String phone) => _invokeTgAuthStep('tg.auth.phone', {'phone': phone.trim()});

  Future<String?> sendTelegramCode(String code) => _invokeTgAuthStep('tg.auth.code', {'code': code.trim()});

  Future<String?> sendTelegramPassword(String password) =>
      _invokeTgAuthStep('tg.auth.password', {'password': password});

  Future<String?> logoutTelegram() async {
    final err = await _invokeTgAuthStep('tg.auth.logout');
    if (err == null) {
      tgChats = [];
      if (tgSelectedChatId != null) {
        tgSelectedChatId = null;
        tgSelectedChatTitle = '';
      }
      notifyListeners();
    }
    return err;
  }

  Future<String?> resetTelegramSession() => _invokeTgAuthStep('tg.auth.reset');

  Future<String?> setTelegramSensitiveContent(bool enabled) async {
    final err = await _invokeTgAuthStep('tg.auth.sensitive', {'enabled': enabled});
    if (err == null) {
      showToast(enabled ? '已开启显示敏感内容，正在刷新频道…' : '已关闭敏感内容显示');
      unawaited(loadTelegramFeed(reset: true));
      if (activeTgPreview != null) {
        unawaited(loadTgPreviewPage(reset: true));
      }
    }
    return err;
  }

  Future<void> loadTelegramChats() async {
    if (core == null || loadingTgChats) return;
    loadingTgChats = true;
    notifyListeners();
    try {
      final res = await core!.invoke('tg.chats.list', {'limit': 160}) as Map<String, dynamic>;
      if (_disposed) return;
      tgChats = ((res['chats'] as List?) ?? const [])
          .whereType<Map>()
          .map((e) => TdChat.fromJson(Map<String, dynamic>.from(e)))
          .toList();
    } catch (_) {
    } finally {
      if (!_disposed) {
        loadingTgChats = false;
        notifyListeners();
      }
    }
  }

  // ==================== In-App Deep-Link Router (`t.me` / `tg://` / `@user`) ====================

  Future<void> openTelegramOrExternalUrl(String rawUrl) async {
    final deep = TgDeepLink.parse(rawUrl);
    if (deep == null) {
      await openExternalUrl(rawUrl);
      return;
    }

    // Ensure Telegram tab is visible so in-app drawers/modals have full context
    if (activeTab != NavTab.telegram) {
      if (!settings.enableTelegram) {
        await updateSettings(settings.copyWith(enableTelegram: true));
      }
      setTab(NavTab.telegram);
    }

    switch (deep) {
      case TgDeepLinkChannel(:final username, :final msgId):
        tgBotTarget = null;
        tgInviteTarget = null;
        await openTgChannelPreview(username, focusMsgId: msgId);
      case TgDeepLinkBot(:final bot, :final payload):
        tgBotTarget = (bot: bot, payload: payload);
        notifyListeners();
      case TgDeepLinkInvite(:final url):
        tgBotTarget = null;
        tgInviteTarget = url;
        notifyListeners();
      case TgDeepLinkPrivateChat(:final chatId):
        tgBotTarget = null;
        tgInviteTarget = null;
        if (tgAuth.isStarting) {
          await Future<void>.delayed(const Duration(milliseconds: 800));
          await refreshTelegramAuth();
        }
        if (tgAuth.isReady) {
          tgPreviewStack.clear();
          final matched = tgChats.where((c) => c.id == chatId).firstOrNull;
          await selectTelegramChat(matched ?? TdChat(id: chatId, title: '私密频道'));
        } else {
          showToast('私有频道帖子链接需先登录 TG API');
          tgAuthModalOpen = true;
          notifyListeners();
        }
    }
  }

  /// Explicit escape hatch («在 Telegram 中打开»): prefers native `tg://` desktop client when available.
  Future<void> openInExternalTelegramApp(String rawUrl) async {
    final deep = TgDeepLink.parse(rawUrl);
    String? tgScheme;
    if (deep is TgDeepLinkChannel) {
      final postPart = deep.msgId != null ? '&post=${deep.msgId}' : '';
      tgScheme = 'tg://resolve?domain=${deep.username}$postPart';
    } else if (deep is TgDeepLinkBot) {
      final key = deep.mode == 'startapp' ? 'startapp' : 'start';
      final p = deep.payload.isNotEmpty ? '&$key=${Uri.encodeQueryComponent(deep.payload)}' : '';
      tgScheme = 'tg://resolve?domain=${deep.bot}$p';
    } else if (deep is TgDeepLinkInvite) {
      tgScheme = 'tg://join?invite=${deep.hash}';
    } else if (deep is TgDeepLinkPrivateChat) {
      final postPart = deep.msgId != null ? '&post=${deep.msgId}' : '';
      tgScheme = 'tg://privatepost?channel=${deep.rawChatId}$postPart';
    }

    if (tgScheme != null) {
      try {
        if (Platform.isMacOS) {
          final res = await Process.run('open', [tgScheme]);
          if (res.exitCode == 0) return;
        } else if (Platform.isWindows) {
          await Process.run('rundll32', ['url.dll,FileProtocolHandler', tgScheme]);
          return;
        }
      } catch (_) {}
    }

    final fallback = rawUrl.startsWith('http://') || rawUrl.startsWith('https://')
        ? rawUrl
        : 'https://${rawUrl.replaceFirst(RegExp(r'^/+'), '')}';
    await openExternalUrl(fallback);
  }

  // ==================== In-App Public Channel Preview Stack ====================

  Future<void> openTgChannelPreview(String username, {int? focusMsgId}) async {
    final clean = TgChannel.normalize(username) ?? username.trim().replaceFirst(RegExp(r'^@'), '');
    if (clean.isEmpty) return;

    // If the top preview is already this channel, update focusMsgId & reload
    final top = activeTgPreview;
    if (top != null && top.username.toLowerCase() == clean.toLowerCase()) {
      top.focusMsgId = focusMsgId;
      top.searchQuery = '';
      notifyListeners();
      await loadTgPreviewPage(reset: true);
      return;
    }

    final existing = findTgChannel(clean);
    final session = TgChannelPreviewSession(username: clean, focusMsgId: focusMsgId, initialInfo: existing);
    tgPreviewStack.add(session);
    notifyListeners();
    await loadTgPreviewPage(reset: true);
  }

  void popTgChannelPreview({bool clearAll = false}) {
    if (tgPreviewStack.isEmpty) return;
    if (clearAll) {
      tgPreviewStack.clear();
    } else {
      tgPreviewStack.removeLast();
    }
    notifyListeners();
  }

  Future<void> loadTgPreviewPage({bool reset = true}) async {
    final session = activeTgPreview;
    if (core == null || session == null) return;
    if (reset) {
      if (session.loading) return;
      session.loading = true;
      session.error = null;
    } else {
      if (session.loading || session.loadingMore || session.beforeCursor == null) {
        return;
      }
      session.loadingMore = true;
    }
    notifyListeners();

    try {
      final q = session.searchQuery.trim();
      final int? cursor;
      if (reset) {
        cursor = (q.isEmpty && session.focusMsgId != null && session.focusMsgId! > 0) ? session.focusMsgId! + 1 : null;
      } else {
        cursor = session.beforeCursor;
      }

      Map<String, dynamic> res;
      if (q.isNotEmpty) {
        res = await core!.invoke('tg.search', {
          'channel': session.username,
          'query': q,
          'before': ?cursor,
        }) as Map<String, dynamic>;
      } else {
        res = await core!.invoke('tg.feed.load', {
          'channel': session.username,
          'before': ?cursor,
        }) as Map<String, dynamic>;
      }

      if (_disposed) return;
      if (res['info'] is Map) {
        session.info = TgChannel.fromJson(Map<String, dynamic>.from(res['info'] as Map));
      } else {
        final sub = findTgChannel(session.username);
        if (sub != null) session.info = sub;
      }
      final posts = ((res['posts'] as List?) ?? const [])
          .whereType<Map>()
          .map((e) => TgPost.fromJson(Map<String, dynamic>.from(e)))
          .where((p) => !p.isService)
          .toList();

      if (reset) {
        session.posts = posts;
      } else {
        final seen = session.posts.map((p) => p.msgId).toSet();
        session.posts = [...session.posts, ...posts.where((p) => seen.add(p.msgId))];
      }
      session.beforeCursor = (res['before'] as num?)?.toInt();
      final src = (res['source'] ?? '').toString().trim();
      if (src.isNotEmpty) session.source = src;

      // Ensure focused message is fetched even if older or single
      if (reset &&
          q.isEmpty &&
          session.focusMsgId != null &&
          session.focusMsgId! > 0 &&
          !session.posts.any((p) => p.msgId == session.focusMsgId)) {
        try {
          final single = await core!.invoke('tg.post.resolve', {
            'channel': session.username,
            'msgId': session.focusMsgId,
          }) as Map<String, dynamic>;
          if (single['post'] is Map) {
            final resolved = TgPost.fromJson(Map<String, dynamic>.from(single['post'] as Map));
            session.posts = [resolved, ...session.posts];
          }
        } catch (_) {}
      }
    } catch (e) {
      if (_disposed) return;
      final clean = e.toString().replaceFirst(RegExp(r'^\[[^\]]+\]\s*'), '');
      if (reset) {
        session.error = clean;
      } else {
        showToast(clean);
      }
    } finally {
      session.loading = false;
      session.loadingMore = false;
      if (!_disposed) notifyListeners();
    }
  }

  // ==================== Media Tap: Built-in Photo Viewer & >20MB MTProto Video Playback ====================

  void _replaceTgPostInLists(TgPost upgraded) {
    final idx = tgPosts.indexWhere((p) => p.uniqueKey == upgraded.uniqueKey);
    if (idx >= 0) {
      final copy = List<TgPost>.from(tgPosts);
      copy[idx] = upgraded;
      tgPosts = copy;
    }
    for (final s in tgPreviewStack) {
      final pIdx = s.posts.indexWhere((p) => p.uniqueKey == upgraded.uniqueKey);
      if (pIdx >= 0) {
        final copy = List<TgPost>.from(s.posts);
        copy[pIdx] = upgraded;
        s.posts = copy;
      }
    }
  }

  Future<void> openTelegramMedia(TgPost post, int mediaIndex, {ValueChanged<TgPost>? onPostUpgraded}) async {
    if (mediaIndex < 0 || mediaIndex >= post.media.length) return;
    final m = post.media[mediaIndex];

    // 1. Built-in fullscreen zoomable photo gallery (never jumps out to browser!)
    if (m.kind == TgMediaKind.photo) {
      final photos = <String>[];
      int initial = 0;
      for (int i = 0; i < post.media.length; i++) {
        final item = post.media[i];
        if (item.kind == TgMediaKind.photo && item.thumb.trim().isNotEmpty) {
          if (i == mediaIndex) initial = photos.length;
          photos.add(item.thumb.trim());
        }
      }
      if (photos.isEmpty) return;
      final chTitle =
          findTgChannel(post.channel)?.displayName ?? (post.author.isNotEmpty ? post.author : '@${post.channel}');
      tgImageViewerTarget = (urls: photos, initialIndex: initial, title: chTitle);
      notifyListeners();
      return;
    }

    // 2. Direct/proxied video or GIF ready to play immediately
    if (m.video != null && m.video!.trim().isNotEmpty) {
      await playTelegramPostVideo(post, mediaIndex);
      return;
    }

    // 3. >20MB Large Video (`m.video == null`): dynamically resolve via pure-Rust MTProto!
    if (core == null) return;
    if (!tgAuth.isReady && !tgAuth.isStarting) {
      showToast('该视频超过 20MB，网页预览无直链；登录 TG API 后即可在应用内直接原画播放');
      tgAuthModalOpen = true;
      notifyListeners();
      return;
    }

    final key = '${post.uniqueKey}#$mediaIndex';
    if (resolvingTgPostKeys.contains(key)) return;
    resolvingTgPostKeys.add(key);
    notifyListeners();

    try {
      showToast('正在通过 TG API 获取原画视频流…');
      String targetChan = post.channel;
      int targetMsgId = post.msgId;
      if ((targetChan.isEmpty || targetChan.startsWith('-')) && m.link.isNotEmpty) {
        final parsed = TgDeepLink.parse(m.link);
        if (parsed is TgDeepLinkChannel && parsed.msgId != null) {
          targetChan = parsed.username;
          targetMsgId = parsed.msgId!;
        }
      }
      final res =
          await core!.invoke('tg.post.resolve', {'channel': targetChan, 'msgId': targetMsgId}) as Map<String, dynamic>;
      if (_disposed) return;

      var upgraded = TgPost.fromJson(Map<String, dynamic>.from(res['post'] as Map));
      // Album item fallback: if tapped index belongs to a grouped media item with its own msgId in `m.link`
      final hasAtIdx =
          mediaIndex < upgraded.media.length &&
          upgraded.media[mediaIndex].video != null &&
          upgraded.media[mediaIndex].video!.isNotEmpty;
      if (!hasAtIdx && m.link.isNotEmpty) {
        final linkDeep = TgDeepLink.parse(m.link);
        if (linkDeep is TgDeepLinkChannel && linkDeep.msgId != null && linkDeep.msgId != targetMsgId) {
          final singleRes = await core!.invoke('tg.post.resolve', {
            'channel': linkDeep.username,
            'msgId': linkDeep.msgId,
          }) as Map<String, dynamic>;
          final singlePost = TgPost.fromJson(Map<String, dynamic>.from(singleRes['post'] as Map));
          final singleVid = singlePost.media.where((x) => x.video != null && x.video!.isNotEmpty).firstOrNull;
          if (singleVid != null && mediaIndex < upgraded.media.length) {
            final nextMedia = List<TgMedia>.from(upgraded.media);
            nextMedia[mediaIndex] = singleVid;
            upgraded = TgPost(
              channel: upgraded.channel,
              chatId: upgraded.chatId,
              msgId: upgraded.msgId,
              date: upgraded.date,
              author: upgraded.author,
              text: upgraded.text,
              textLinks: upgraded.textLinks,
              media: nextMedia,
              links: upgraded.links,
              buttons: upgraded.buttons,
              preview: upgraded.preview,
              views: upgraded.views,
              forwardedFrom: upgraded.forwardedFrom,
              isService: upgraded.isService,
              blockedReason: upgraded.blockedReason,
            );
          }
        }
      }

      _replaceTgPostInLists(upgraded);
      onPostUpgraded?.call(upgraded);

      int playIdx = mediaIndex;
      if (playIdx >= upgraded.media.length ||
          upgraded.media[playIdx].video == null ||
          upgraded.media[playIdx].video!.isEmpty) {
        playIdx = upgraded.media.indexWhere((x) => x.video != null && x.video!.isNotEmpty);
      }
      if (playIdx >= 0) {
        await playTelegramPostVideo(upgraded, playIdx);
      } else {
        showToast('未能解析到视频流，可尝试在 Telegram 客户端打开');
      }
    } catch (e) {
      if (_disposed) return;
      final clean = e.toString().replaceFirst(RegExp(r'^\[[^\]]+\]\s*'), '');
      showToast(clean);
      if (!tgAuth.isReady) {
        tgAuthModalOpen = true;
      }
    } finally {
      resolvingTgPostKeys.remove(key);
      if (!_disposed) notifyListeners();
    }
  }

  Future<void> playTelegramPostVideo(TgPost post, int mediaIndex) async {
    final playableEntries = <(int, TgMedia)>[];
    int targetEpIdx = 0;
    for (int i = 0; i < post.media.length; i++) {
      final item = post.media[i];
      if (item.video != null && item.video!.trim().isNotEmpty) {
        if (i == mediaIndex) targetEpIdx = playableEntries.length;
        playableEntries.add((i, item));
      }
    }
    if (playableEntries.isEmpty) return;

    if (floatingVideoActive) {
      await closeFloatingVideo();
    }
    tgBotTarget = null;
    if (activeTab != NavTab.player) _returnTab = activeTab;
    musicNowPlayingOpen = false;
    await _resetVideoStageForNewPlayback(clearPlayCache: true);

    final chName =
        findTgChannel(post.channel)?.displayName ?? (post.author.isNotEmpty ? post.author : '@${post.channel}');
    final firstLineText = post.text.split('\n').map((s) => s.trim()).where((s) => s.isNotEmpty).firstOrNull;
    final title = (firstLineText != null && firstLineText.isNotEmpty)
        ? (firstLineText.length > 48 ? '${firstLineText.substring(0, 48)}…' : firstLineText)
        : '$chName · #${post.msgId}';

    final episodes = <EpisodeItem>[];
    for (int idx = 0; idx < playableEntries.length; idx++) {
      final (_, media) = playableEntries[idx];
      final label = playableEntries.length == 1
          ? (media.fileName?.trim().isNotEmpty == true ? media.fileName!.trim() : '原画视频')
          : '视频 ${idx + 1}${media.sizeLabel.isNotEmpty ? " (${media.sizeLabel})" : ""}';
      episodes.add(EpisodeItem(id: media.video!.trim(), name: label, duration: media.duration));
    }

    verticalDramaMode = false;
    activeLiveChannelTitle = null;
    activeDetail = MediaDetail(
      id: '${post.channel}/${post.msgId}',
      pluginId: 'telegram',
      title: title,
      cover: playableEntries[targetEpIdx].$2.thumb,
      desc: post.text,
      author: chName,
      tags: ['Telegram', if (post.channel.isNotEmpty) '@${post.channel}'],
      actors: const [],
      lines: [PlayLine(name: 'Telegram 直连流', episodes: episodes)],
      chapters: const [],
    );
    inspectingDetail = null;
    inspectingActor = null;
    activeTab = NavTab.player;
    notifyListeners();
    await playEpisode(0, targetEpIdx);
  }

  Future<void> downloadTelegramMedia(TgPost post, int mediaIndex, {String? directUrlOverride}) async {
    if (core == null) return;
    String? targetUrl = directUrlOverride?.trim();
    String? fileName;

    if (targetUrl == null || targetUrl.isEmpty) {
      if (mediaIndex < 0 || mediaIndex >= post.media.length) return;
      var m = post.media[mediaIndex];
      fileName = m.fileName;
      if (m.kind == TgMediaKind.photo) {
        targetUrl = m.thumb.trim();
      } else if (m.video != null && m.video!.trim().isNotEmpty) {
        targetUrl = m.video!.trim();
      } else if (tgAuth.isReady) {
        showToast('正在通过 TG API 解析下载流…');
        try {
          final res = await core!.invoke('tg.post.resolve', {
            'channel': post.channel,
            'msgId': post.msgId,
          }) as Map<String, dynamic>;
          final upgraded = TgPost.fromJson(Map<String, dynamic>.from(res['post'] as Map));
          _replaceTgPostInLists(upgraded);
          final resolvedMedia = mediaIndex < upgraded.media.length
              ? upgraded.media[mediaIndex]
              : upgraded.media.where((x) => x.video != null).firstOrNull;
          targetUrl = resolvedMedia?.video?.trim();
          fileName ??= resolvedMedia?.fileName;
        } catch (e) {
          showToast('解析失败：${e.toString().replaceFirst(RegExp(r"^\[[^\]]+\]\s*"), "")}');
          return;
        }
      } else {
        showToast('大视频超过 20MB，请先登录 TG API 后再下载');
        tgAuthModalOpen = true;
        notifyListeners();
        return;
      }
    }

    if (targetUrl == null || targetUrl.isEmpty) {
      showToast('未找到可下载的媒体地址');
      return;
    }

    showToast('开始下载 Telegram 媒体到 Downloads 目录…');
    try {
      final res = await core!.invoke('tg.media.download', {
        'url': targetUrl,
        if (fileName != null && fileName.trim().isNotEmpty) 'fileName': fileName.trim(),
      }) as Map<String, dynamic>;
      final savedPath = (res['path'] ?? '').toString();
      showToast('已保存至：$savedPath');
    } catch (e) {
      showToast('下载失败：${e.toString().replaceFirst(RegExp(r"^\[[^\]]+\]\s*"), "")}');
    }
  }
}
