part of '../telegram_screen.dart';

// ==================== 1. In-App Public Channel Preview Drawer ====================

class _TgChannelPreviewDrawer extends StatefulWidget {
  final AppController ctrl;
  final TgChannelPreviewSession session;

  const _TgChannelPreviewDrawer({required this.ctrl, required this.session});

  @override
  State<_TgChannelPreviewDrawer> createState() => _TgChannelPreviewDrawerState();
}

class _TgChannelPreviewDrawerState extends State<_TgChannelPreviewDrawer> {
  final _searchCtrl = TextEditingController();
  final _scrollCtrl = ScrollController();

  @override
  void initState() {
    super.initState();
    _searchCtrl.text = widget.session.searchQuery;
    _scrollCtrl.addListener(_onScroll);
  }

  @override
  void didUpdateWidget(covariant _TgChannelPreviewDrawer oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.session.username != widget.session.username) {
      _searchCtrl.text = widget.session.searchQuery;
      if (_scrollCtrl.hasClients) {
        _scrollCtrl.jumpTo(0);
      }
    }
  }

  void _onScroll() {
    if (!_scrollCtrl.hasClients) return;
    final pos = _scrollCtrl.position;
    if (pos.pixels >= pos.maxScrollExtent - 380) {
      final s = widget.session;
      if (!s.loading && !s.loadingMore && s.beforeCursor != null) {
        unawaited(widget.ctrl.loadTgPreviewPage(reset: false));
      }
    }
  }

  @override
  void dispose() {
    _scrollCtrl.removeListener(_onScroll);
    _scrollCtrl.dispose();
    _searchCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final c = context.idj;
    final ctrl = widget.ctrl;
    final s = widget.session;
    final subscribed = ctrl.findTgChannel(s.username) != null;
    final stackDepth = ctrl.tgPreviewStack.length;

    return ColoredBox(
      color: Colors.black.withValues(alpha: 0.56),
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: () => ctrl.popTgChannelPreview(clearAll: true),
        child: Align(
          alignment: Alignment.centerRight,
          child: GestureDetector(
            onTap: () {}, // Consume taps inside drawer
            child: Container(
              width: 720,
              margin: const EdgeInsets.fromLTRB(24, 54, 16, 16),
              child: YMDockSurface(
                radius: 24,
                padding: const EdgeInsets.fromLTRB(20, 16, 20, 16),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    // Drawer Top Bar
                    Row(
                      children: [
                        if (stackDepth > 1) ...[
                          YMControlSurface(
                            radius: 999,
                            height: 32,
                            padding: const EdgeInsets.symmetric(horizontal: 10),
                            onTap: () => ctrl.popTgChannelPreview(),
                            child: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Icon(Icons.arrow_back_rounded, size: 15, color: c.text),
                                const SizedBox(width: 4),
                                Text(
                                  '返回 @${ctrl.tgPreviewStack[stackDepth - 2].username}',
                                  style: TextStyle(color: c.text, fontSize: 12, fontWeight: FontWeight.w600),
                                ),
                              ],
                            ),
                          ),
                          const SizedBox(width: 10),
                        ],
                        _TgAvatar(url: s.info.avatar, label: s.info.displayName, size: 42),
                        const SizedBox(width: 12),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Row(
                                children: [
                                  Flexible(
                                    child: Text(
                                      s.info.displayName,
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: TextStyle(color: c.text, fontSize: 16.5, fontWeight: FontWeight.w800),
                                    ),
                                  ),
                                  const SizedBox(width: 8),
                                  _TgBackendBadge(source: s.source, authReady: ctrl.tgAuth.isReady),
                                ],
                              ),
                              const SizedBox(height: 2),
                              Text(
                                ['@${s.username}', if (s.info.subscribers.isNotEmpty) s.info.subscribers].join(' · '),
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(color: c.secondary, fontSize: 12),
                              ),
                            ],
                          ),
                        ),
                        YMControlSurface(
                          radius: 999,
                          height: 34,
                          focused: !subscribed,
                          padding: const EdgeInsets.symmetric(horizontal: 14),
                          onTap: () async {
                            if (subscribed) {
                              await ctrl.removeTelegramChannel(s.username);
                            } else {
                              final err = await ctrl.addTelegramChannel(s.username);
                              if (err != null) ctrl.showToast(err);
                            }
                          },
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Icon(
                                subscribed ? Icons.check_rounded : Icons.add_rounded,
                                size: 15,
                                color: subscribed ? c.secondary : c.accent,
                              ),
                              const SizedBox(width: 4),
                              Text(
                                subscribed ? '已订阅' : '订阅频道',
                                style: TextStyle(
                                  color: subscribed ? c.secondary : c.accent,
                                  fontSize: 12.6,
                                  fontWeight: FontWeight.w700,
                                ),
                              ),
                            ],
                          ),
                        ),
                        const SizedBox(width: 8),
                        YMControlSurface(
                          circle: true,
                          width: 34,
                          height: 34,
                          tooltip: '在 Telegram 客户端打开',
                          onTap: () => ctrl.openInExternalTelegramApp('t.me/${s.username}'),
                          child: Icon(Icons.send_rounded, size: 15, color: c.secondary),
                        ),
                        const SizedBox(width: 6),
                        YMControlSurface(
                          circle: true,
                          width: 34,
                          height: 34,
                          tooltip: '关闭预览 (Esc)',
                          onTap: () => ctrl.popTgChannelPreview(clearAll: true),
                          child: Icon(Icons.close_rounded, size: 17, color: c.secondary),
                        ),
                      ],
                    ),

                    if (s.info.about.trim().isNotEmpty) ...[
                      const SizedBox(height: 8),
                      Text(
                        s.info.about.trim(),
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(color: c.secondary, fontSize: 12.2, height: 1.4),
                      ),
                    ],

                    const SizedBox(height: 10),
                    Row(
                      children: [
                        Expanded(
                          child: YMTextField(
                            controller: _searchCtrl,
                            placeholder: '在 @${s.username} 中搜索消息…',
                            leadingIcon: Icons.search_rounded,
                            onSubmitted: (q) {
                              s.searchQuery = q.trim();
                              s.focusMsgId = null;
                              unawaited(ctrl.loadTgPreviewPage(reset: true));
                            },
                          ),
                        ),
                        if (s.searchQuery.isNotEmpty) ...[
                          const SizedBox(width: 8),
                          YMControlSurface(
                            radius: 999,
                            height: 36,
                            padding: const EdgeInsets.symmetric(horizontal: 12),
                            onTap: () {
                              _searchCtrl.clear();
                              s.searchQuery = '';
                              unawaited(ctrl.loadTgPreviewPage(reset: true));
                            },
                            child: Center(
                              child: Text('清除', style: TextStyle(color: c.secondary, fontSize: 12)),
                            ),
                          ),
                        ],
                      ],
                    ),

                    if (s.focusMsgId != null && s.focusMsgId! > 0) ...[
                      const SizedBox(height: 8),
                      Container(
                        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
                        decoration: BoxDecoration(color: c.accentSoft, borderRadius: BorderRadius.circular(10)),
                        child: Row(
                          children: [
                            Icon(Icons.my_location_rounded, size: 14, color: c.accent),
                            const SizedBox(width: 7),
                            Expanded(
                              child: Text(
                                '已定位至消息 #${s.focusMsgId}',
                                style: TextStyle(color: c.accent, fontSize: 12.2, fontWeight: FontWeight.w700),
                              ),
                            ),
                            GestureDetector(
                              onTap: () {
                                s.focusMsgId = null;
                                unawaited(ctrl.loadTgPreviewPage(reset: true));
                              },
                              child: MouseRegion(
                                cursor: SystemMouseCursors.click,
                                child: Text(
                                  '查看频道最新消息',
                                  style: TextStyle(color: c.text, fontSize: 12, fontWeight: FontWeight.w700),
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ],

                    if (s.error != null && s.error!.isNotEmpty) ...[
                      const SizedBox(height: 10),
                      _TgWarningBanner(ctrl: ctrl, message: s.error!, channelUsername: s.username),
                    ],

                    const SizedBox(height: 10),
                    Expanded(
                      child: s.loading && s.posts.isEmpty
                          ? Center(child: CircularProgressIndicator(strokeWidth: 2.2, color: c.accent))
                          : s.posts.isEmpty
                          ? Center(
                              child: Text(
                                s.searchQuery.isNotEmpty ? '没有匹配的消息' : '暂无公开消息',
                                style: TextStyle(color: c.secondary, fontSize: 13),
                              ),
                            )
                          : ListView.separated(
                              controller: _scrollCtrl,
                              padding: const EdgeInsets.only(bottom: 24),
                              itemCount: s.posts.length + (s.loadingMore ? 1 : 0),
                              separatorBuilder: (_, _) => const SizedBox(height: 10),
                              itemBuilder: (_, i) {
                                if (i >= s.posts.length) {
                                  return Padding(
                                    padding: const EdgeInsets.symmetric(vertical: 16),
                                    child: Center(
                                      child: SizedBox(
                                        width: 20,
                                        height: 20,
                                        child: CircularProgressIndicator(strokeWidth: 2, color: c.accent),
                                      ),
                                    ),
                                  );
                                }
                                final post = s.posts[i];
                                return _TgPostCard(
                                  key: ValueKey('preview_${s.username}_${post.msgId}'),
                                  ctrl: ctrl,
                                  post: post,
                                  channel: s.info,
                                  highlighted: s.focusMsgId == post.msgId,
                                );
                              },
                            ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

// ==================== 2. Global Built-In Fullscreen Photo Viewer ====================

class TgImageViewerOverlay extends StatefulWidget {
  final AppController ctrl;
  final List<String> urls;
  final int initialIndex;
  final String title;

  const TgImageViewerOverlay({
    super.key,
    required this.ctrl,
    required this.urls,
    required this.initialIndex,
    required this.title,
  });

  @override
  State<TgImageViewerOverlay> createState() => _TgImageViewerOverlayState();
}

class _TgImageViewerOverlayState extends State<TgImageViewerOverlay> {
  late int _index;
  final _transformCtrl = TransformationController();
  final _focusNode = FocusNode(debugLabel: 'TgImageViewer');

  @override
  void initState() {
    super.initState();
    _index = widget.initialIndex.clamp(0, widget.urls.length - 1);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _focusNode.requestFocus();
    });
  }

  @override
  void dispose() {
    _transformCtrl.dispose();
    _focusNode.dispose();
    super.dispose();
  }

  void _go(int next) {
    if (next < 0 || next >= widget.urls.length) return;
    setState(() {
      _index = next;
      _transformCtrl.value = Matrix4.identity();
    });
  }

  void _toggleDoubleClickZoom() {
    final currentScale = _transformCtrl.value.getMaxScaleOnAxis();
    setState(() {
      if (currentScale > 1.08) {
        _transformCtrl.value = Matrix4.identity();
      } else {
        _transformCtrl.value = Matrix4.diagonal3Values(2.2, 2.2, 1.0);
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final c = context.idj;
    final url = widget.urls[_index];

    return Focus(
      focusNode: _focusNode,
      onKeyEvent: (_, event) {
        if (event is! KeyDownEvent) return KeyEventResult.ignored;
        if (event.logicalKey == LogicalKeyboardKey.arrowLeft) {
          _go(_index - 1);
          return KeyEventResult.handled;
        }
        if (event.logicalKey == LogicalKeyboardKey.arrowRight) {
          _go(_index + 1);
          return KeyEventResult.handled;
        }
        if (event.logicalKey == LogicalKeyboardKey.escape) {
          widget.ctrl.tgImageViewerTarget = null;
          widget.ctrl.notifyListeners();
          return KeyEventResult.handled;
        }
        return KeyEventResult.ignored;
      },
      child: ColoredBox(
        color: Colors.black.withValues(alpha: 0.94),
        child: Stack(
          fit: StackFit.expand,
          children: [
            GestureDetector(
              onDoubleTap: _toggleDoubleClickZoom,
              child: InteractiveViewer(
                transformationController: _transformCtrl,
                minScale: 0.8,
                maxScale: 5.0,
                child: Center(
                  child: Image.network(
                    url,
                    fit: BoxFit.contain,
                    gaplessPlayback: true,
                    loadingBuilder: (_, child, progress) {
                      if (progress == null) return child;
                      return Center(child: CircularProgressIndicator(strokeWidth: 2.4, color: c.accent));
                    },
                    errorBuilder: (_, _, _) =>
                        const Text('图片加载失败', style: TextStyle(color: Colors.white70, fontSize: 14)),
                  ),
                ),
              ),
            ),

            // Top Toolbar
            Positioned(
              top: 18,
              left: 22,
              right: 22,
              child: Row(
                children: [
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 7),
                    decoration: BoxDecoration(
                      color: Colors.black.withValues(alpha: 0.55),
                      borderRadius: BorderRadius.circular(999),
                    ),
                    child: Text(
                      widget.urls.length > 1 ? '${widget.title} · ${_index + 1} / ${widget.urls.length}' : widget.title,
                      style: const TextStyle(color: Colors.white, fontSize: 13.5, fontWeight: FontWeight.w700),
                    ),
                  ),
                  const Spacer(),
                  YMControlSurface(
                    radius: 999,
                    onMedia: true,
                    height: 36,
                    padding: const EdgeInsets.symmetric(horizontal: 14),
                    tooltip: '保存原图到 Downloads 文件夹',
                    onTap: () => widget.ctrl.downloadTelegramMedia(
                      const TgPost(channel: 'telegram', msgId: 0),
                      0,
                      directUrlOverride: url,
                    ),
                    child: const Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(Icons.download_rounded, size: 16, color: Colors.white),
                        SizedBox(width: 6),
                        Text(
                          '保存原图',
                          style: TextStyle(color: Colors.white, fontSize: 12.8, fontWeight: FontWeight.w700),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(width: 10),
                  YMControlSurface(
                    circle: true,
                    onMedia: true,
                    width: 36,
                    height: 36,
                    tooltip: '关闭看图 (Esc)',
                    onTap: () {
                      widget.ctrl.tgImageViewerTarget = null;
                      widget.ctrl.notifyListeners();
                    },
                    child: const Icon(Icons.close_rounded, size: 19, color: Colors.white),
                  ),
                ],
              ),
            ),

            // Left / Right Navigation Arrows
            if (_index > 0)
              Positioned(
                left: 22,
                top: 0,
                bottom: 0,
                child: Center(
                  child: YMControlSurface(
                    circle: true,
                    onMedia: true,
                    width: 44,
                    height: 44,
                    tooltip: '上一张 (←)',
                    onTap: () => _go(_index - 1),
                    child: const Icon(Icons.chevron_left_rounded, size: 26, color: Colors.white),
                  ),
                ),
              ),
            if (_index + 1 < widget.urls.length)
              Positioned(
                right: 22,
                top: 0,
                bottom: 0,
                child: Center(
                  child: YMControlSurface(
                    circle: true,
                    onMedia: true,
                    width: 44,
                    height: 44,
                    tooltip: '下一张 (→)',
                    onTap: () => _go(_index + 1),
                    child: const Icon(Icons.chevron_right_rounded, size: 26, color: Colors.white),
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

// ==================== 3. In-App Bot `/start` Modal & Invite Join Modal ====================

class _TgBotModal extends StatefulWidget {
  final AppController ctrl;
  final String bot;
  final String payload;

  const _TgBotModal({required this.ctrl, required this.bot, required this.payload});

  @override
  State<_TgBotModal> createState() => _TgBotModalState();
}

class _TgBotModalState extends State<_TgBotModal> {
  bool _loading = false;
  String? _error;
  List<TgPost> _replies = const [];

  @override
  void initState() {
    super.initState();
    if (widget.ctrl.tgAuth.isReady) {
      unawaited(_runBotStart());
    }
  }

  Future<void> _runBotStart() async {
    if (_loading || widget.ctrl.core == null) return;
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final res = await widget.ctrl.core!.invoke('tg.bot.start', {
        'bot': widget.bot,
        'payload': widget.payload,
      }) as Map<String, dynamic>;
      if (!mounted) return;
      final list = ((res['posts'] as List?) ?? const [])
          .whereType<Map>()
          .map((e) => TgPost.fromJson(Map<String, dynamic>.from(e)))
          .toList();
      setState(() => _replies = list);
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _error = e.toString().replaceFirst(RegExp(r'^\[[^\]]+\]\s*'), '');
      });
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = context.idj;
    final ctrl = widget.ctrl;
    final botUrl = widget.payload.isEmpty
        ? 't.me/${widget.bot}'
        : 't.me/${widget.bot}?start=${Uri.encodeQueryComponent(widget.payload)}';

    return ColoredBox(
      color: Colors.black.withValues(alpha: 0.56),
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 640, maxHeight: 620),
          child: YMDockSurface(
            radius: 22,
            padding: const EdgeInsets.fromLTRB(22, 18, 22, 18),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  children: [
                    Icon(Icons.smart_toy_outlined, color: c.accent, size: 22),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            '取片机器人 @${widget.bot}',
                            style: TextStyle(color: c.text, fontSize: 16.5, fontWeight: FontWeight.w800),
                          ),
                          if (widget.payload.isNotEmpty)
                            Text(
                              '/start ${widget.payload}',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: IdjFonts.monoStyle(color: c.secondary, fontSize: 11.5),
                            ),
                        ],
                      ),
                    ),
                    YMControlSurface(
                      radius: 999,
                      height: 30,
                      padding: const EdgeInsets.symmetric(horizontal: 11),
                      onTap: () => ctrl.openInExternalTelegramApp(botUrl),
                      child: Center(
                        child: Text('在 Telegram 打开', style: TextStyle(color: c.secondary, fontSize: 12)),
                      ),
                    ),
                    const SizedBox(width: 8),
                    IconButton(
                      onPressed: () {
                        ctrl.tgBotTarget = null;
                        ctrl.notifyListeners();
                      },
                      icon: Icon(Icons.close_rounded, color: c.secondary, size: 20),
                    ),
                  ],
                ),
                const SizedBox(height: 12),
                if (!ctrl.tgAuth.isReady) ...[
                  Text(
                    '机器人取片（?start=）需要通过你的 Telegram 账号向 @${widget.bot} 发送指令并接收返回的视频或文件。请先登录 TG API 后即可在此处直接取片播放！',
                    style: TextStyle(color: c.secondary, fontSize: 13, height: 1.5),
                  ),
                  const SizedBox(height: 16),
                  FilledButton(
                    style: FilledButton.styleFrom(backgroundColor: c.accent, foregroundColor: c.onAccent),
                    onPressed: () {
                      ctrl.tgBotTarget = null;
                      ctrl.setTgAuthModalOpen(true);
                    },
                    child: const Text('去登录 TG API', style: TextStyle(fontWeight: FontWeight.w700)),
                  ),
                ] else if (_loading)
                  Padding(
                    padding: const EdgeInsets.symmetric(vertical: 32),
                    child: Column(
                      children: [
                        CircularProgressIndicator(strokeWidth: 2.2, color: c.accent),
                        const SizedBox(height: 12),
                        Text('正在向 @${widget.bot} 发送取片请求并等待响应…', style: TextStyle(color: c.secondary, fontSize: 13)),
                      ],
                    ),
                  )
                else if (_error != null) ...[
                  Text(_error!, style: TextStyle(color: c.danger, fontSize: 13)),
                  const SizedBox(height: 12),
                  FilledButton(onPressed: _runBotStart, child: const Text('重试')),
                ] else if (_replies.isEmpty)
                  Padding(
                    padding: const EdgeInsets.symmetric(vertical: 24),
                    child: Center(
                      child: Text(
                        '机器人暂未返回消息，可点击重试或在 Telegram 客户端中查看',
                        style: TextStyle(color: c.secondary, fontSize: 13),
                      ),
                    ),
                  )
                else
                  Flexible(
                    child: ListView.separated(
                      shrinkWrap: true,
                      itemCount: _replies.length,
                      separatorBuilder: (_, _) => const SizedBox(height: 10),
                      itemBuilder: (_, idx) => _TgPostCard(ctrl: ctrl, post: _replies[idx]),
                    ),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _TgInviteModal extends StatefulWidget {
  final AppController ctrl;
  final String inviteUrl;

  const _TgInviteModal({required this.ctrl, required this.inviteUrl});

  @override
  State<_TgInviteModal> createState() => _TgInviteModalState();
}

class _TgInviteModalState extends State<_TgInviteModal> {
  bool _checking = false;
  bool _joining = false;
  TdInviteInfo? _info;
  String? _error;

  @override
  void initState() {
    super.initState();
    if (widget.ctrl.tgAuth.isReady) {
      unawaited(_checkInvite());
    }
  }

  Future<void> _checkInvite() async {
    if (_checking || widget.ctrl.core == null) return;
    setState(() {
      _checking = true;
      _error = null;
    });
    try {
      final res = await widget.ctrl.core!.invoke('tg.invite.check', {'url': widget.inviteUrl}) as Map<String, dynamic>;
      if (!mounted) return;
      final parsed = TdInviteInfo.fromJson(res);
      if (parsed.alreadyJoined && parsed.chatId != null) {
        final ctrl = widget.ctrl;
        ctrl.tgInviteTarget = null;
        ctrl.tgPreviewStack.clear();
        await ctrl.selectTelegramChat(
          TdChat(id: parsed.chatId!, title: parsed.title, username: parsed.username ?? '', isChannel: parsed.isChannel),
        );
        return;
      }
      setState(() => _info = parsed);
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _error = e.toString().replaceFirst(RegExp(r'^\[[^\]]+\]\s*'), '');
      });
    } finally {
      if (mounted) setState(() => _checking = false);
    }
  }

  Future<void> _joinNow() async {
    if (_joining || widget.ctrl.core == null) return;
    setState(() {
      _joining = true;
      _error = null;
    });
    try {
      final res = await widget.ctrl.core!.invoke('tg.invite.join', {'url': widget.inviteUrl}) as Map<String, dynamic>;
      if (!mounted) return;
      final chat = TdChat.fromJson(res);
      final ctrl = widget.ctrl;
      ctrl.tgInviteTarget = null;
      ctrl.tgPreviewStack.clear();
      unawaited(ctrl.loadTelegramChats());
      await ctrl.selectTelegramChat(chat);
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _error = e.toString().replaceFirst(RegExp(r'^\[[^\]]+\]\s*'), '');
      });
    } finally {
      if (mounted) setState(() => _joining = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = context.idj;
    final ctrl = widget.ctrl;

    return ColoredBox(
      color: Colors.black.withValues(alpha: 0.56),
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 440),
          child: YMDockSurface(
            radius: 22,
            padding: const EdgeInsets.fromLTRB(22, 18, 22, 18),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  children: [
                    Icon(Icons.group_add_outlined, color: c.accent, size: 21),
                    const SizedBox(width: 9),
                    Expanded(
                      child: Text(
                        'Telegram 私密邀请链接',
                        style: TextStyle(color: c.text, fontSize: 16, fontWeight: FontWeight.w800),
                      ),
                    ),
                    IconButton(
                      onPressed: () {
                        ctrl.tgInviteTarget = null;
                        ctrl.notifyListeners();
                      },
                      icon: Icon(Icons.close_rounded, color: c.secondary, size: 19),
                    ),
                  ],
                ),
                const SizedBox(height: 10),
                if (!ctrl.tgAuth.isReady) ...[
                  Text(
                    '私密邀请链接（t.me/+...）需要先登录 TG API 才能在应用内预览与一键加入。',
                    style: TextStyle(color: c.secondary, fontSize: 13, height: 1.5),
                  ),
                  const SizedBox(height: 16),
                  Row(
                    children: [
                      Expanded(
                        child: OutlinedButton(
                          onPressed: () {
                            final u = widget.inviteUrl;
                            ctrl.tgInviteTarget = null;
                            ctrl.notifyListeners();
                            unawaited(ctrl.openInExternalTelegramApp(u));
                          },
                          child: const Text('外部打开'),
                        ),
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: FilledButton(
                          style: FilledButton.styleFrom(backgroundColor: c.accent, foregroundColor: c.onAccent),
                          onPressed: () {
                            ctrl.tgInviteTarget = null;
                            ctrl.setTgAuthModalOpen(true);
                          },
                          child: const Text('去登录 TG API', style: TextStyle(fontWeight: FontWeight.w700)),
                        ),
                      ),
                    ],
                  ),
                ] else if (_checking)
                  Padding(
                    padding: const EdgeInsets.symmetric(vertical: 20),
                    child: Row(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        SizedBox(
                          width: 18,
                          height: 18,
                          child: CircularProgressIndicator(strokeWidth: 2, color: c.accent),
                        ),
                        const SizedBox(width: 10),
                        Text('正在解析邀请信息…', style: TextStyle(color: c.secondary, fontSize: 13)),
                      ],
                    ),
                  )
                else if (_info != null) ...[
                  Container(
                    padding: const EdgeInsets.all(14),
                    decoration: BoxDecoration(
                      color: c.bg.withValues(alpha: 0.6),
                      borderRadius: BorderRadius.circular(14),
                      border: Border.all(color: c.hairline),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          _info!.title.isEmpty ? '私密频道 / 群组' : _info!.title,
                          style: TextStyle(color: c.text, fontSize: 15.5, fontWeight: FontWeight.w800),
                        ),
                        const SizedBox(height: 4),
                        Text(
                          [
                            _info!.isChannel ? '私密频道' : '私密群组',
                            if (_info!.participantsCount > 0) '${_info!.participantsCount} 位成员',
                          ].join(' · '),
                          style: TextStyle(color: c.secondary, fontSize: 12.2),
                        ),
                        if (_info!.about.trim().isNotEmpty) ...[
                          const SizedBox(height: 6),
                          Text(
                            _info!.about.trim(),
                            maxLines: 3,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(color: c.secondary, fontSize: 12, height: 1.4),
                          ),
                        ],
                      ],
                    ),
                  ),
                  if (_error != null) ...[
                    const SizedBox(height: 8),
                    Text(_error!, style: TextStyle(color: c.danger, fontSize: 12.5)),
                  ],
                  const SizedBox(height: 14),
                  FilledButton(
                    style: FilledButton.styleFrom(backgroundColor: c.accent, foregroundColor: c.onAccent),
                    onPressed: _joining ? null : _joinNow,
                    child: Text(_joining ? '正在加入…' : '加入并在应用内打开', style: const TextStyle(fontWeight: FontWeight.w700)),
                  ),
                ] else ...[
                  Text(_error ?? '无法读取该邀请链接', style: TextStyle(color: c.danger, fontSize: 13)),
                  const SizedBox(height: 12),
                  OutlinedButton(
                    onPressed: () => ctrl.openInExternalTelegramApp(widget.inviteUrl),
                    child: const Text('在 Telegram 客户端中打开'),
                  ),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }
}
