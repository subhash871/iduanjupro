import 'dart:async';

import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../core/app_controller.dart';
import '../core/tg_models.dart';
import '../theme/doodle_kit.dart';
import '../theme/idj_theme.dart';
import '../theme/motion_kit.dart';
import '../widgets/desktop_chrome.dart';

part 'telegram/telegram_preview_and_viewer.dart';
part 'telegram/telegram_auth_and_rules_modals.dart';

class TelegramScreen extends StatefulWidget {
  final AppController ctrl;
  const TelegramScreen({super.key, required this.ctrl});

  @override
  State<TelegramScreen> createState() => _TelegramScreenState();
}

class _TelegramScreenState extends State<TelegramScreen> {
  final _searchCtrl = TextEditingController();
  final _quickAddCtrl = TextEditingController();
  final _feedScrollCtrl = ScrollController();
  bool _quickAddOpen = false;
  bool _quickAddAdult = false;
  bool _addingChannel = false;

  @override
  void initState() {
    super.initState();
    _searchCtrl.text = widget.ctrl.tgSearchQuery;
    _feedScrollCtrl.addListener(_onFeedScroll);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) {
        widget.ctrl.ensureTelegramLoaded();
      }
    });
  }

  void _onFeedScroll() {
    if (!_feedScrollCtrl.hasClients) return;
    final pos = _feedScrollCtrl.position;
    if (pos.pixels >= pos.maxScrollExtent - 420) {
      final ctrl = widget.ctrl;
      if (ctrl.canLoadMoreTgFeed) {
        unawaited(ctrl.loadTelegramFeed(reset: false));
      }
    }
  }

  @override
  void dispose() {
    _feedScrollCtrl.removeListener(_onFeedScroll);
    _feedScrollCtrl.dispose();
    _searchCtrl.dispose();
    _quickAddCtrl.dispose();
    super.dispose();
  }

  Future<void> _submitQuickAdd() async {
    final raw = _quickAddCtrl.text.trim();
    if (raw.isEmpty || _addingChannel) return;
    // If user pasted an invite/bot/private link, route it directly in-app!
    final deep = TgDeepLink.parse(raw);
    if (deep is TgDeepLinkInvite || deep is TgDeepLinkBot || deep is TgDeepLinkPrivateChat) {
      _quickAddCtrl.clear();
      setState(() => _quickAddOpen = false);
      await widget.ctrl.openTelegramOrExternalUrl(raw);
      return;
    }
    setState(() => _addingChannel = true);
    final err = await widget.ctrl.addTelegramChannel(raw, isAdult: _quickAddAdult);
    if (!mounted) return;
    setState(() => _addingChannel = false);
    if (err != null) {
      widget.ctrl.showToast(err);
    } else {
      _quickAddCtrl.clear();
      setState(() {
        _quickAddOpen = false;
        _quickAddAdult = false;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = context.idj;
    final ctrl = widget.ctrl;
    final leftInset = ctrl.railExpanded ? 200.0 : 82.0;

    return Stack(
      fit: StackFit.expand,
      children: [
        Padding(
          padding: EdgeInsets.fromLTRB(leftInset, 56, 20, 16),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              SizedBox(width: 264, child: _buildChannelSidebar(c, ctrl)),
              const SizedBox(width: 16),
              Expanded(child: _buildMainFeedArea(c, ctrl)),
            ],
          ),
        ),

        if (ctrl.activeTgPreview != null)
          Positioned.fill(
            child: _TgChannelPreviewDrawer(ctrl: ctrl, session: ctrl.activeTgPreview!),
          ),

        if (ctrl.tgManageModalOpen) Positioned.fill(child: _TgManageAndRulesModal(ctrl: ctrl)),

        if (ctrl.tgAuthModalOpen) Positioned.fill(child: _TgAuthModal(ctrl: ctrl)),

        if (ctrl.tgBotTarget != null)
          Positioned.fill(
            child: _TgBotModal(ctrl: ctrl, bot: ctrl.tgBotTarget!.bot, payload: ctrl.tgBotTarget!.payload),
          ),

        if (ctrl.tgInviteTarget != null)
          Positioned.fill(
            child: _TgInviteModal(ctrl: ctrl, inviteUrl: ctrl.tgInviteTarget!),
          ),

        if (ctrl.tgSuggestRulePost != null)
          Positioned.fill(
            child: _TgSuggestRuleModal(ctrl: ctrl, post: ctrl.tgSuggestRulePost!),
          ),
      ],
    );
  }

  Widget _buildChannelSidebar(IdjColors c, AppController ctrl) {
    final channels = ctrl.visibleTgChannels;
    final auth = ctrl.tgAuth;
    final allSelected = ctrl.tgSelectedChannel == null && ctrl.tgSelectedChatId == null;

    return YMDockSurface(
      radius: 22,
      padding: const EdgeInsets.fromLTRB(12, 12, 12, 10),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          // MTProto Connection Status Card
          YMControlSurface(
            radius: 14,
            focused: auth.isReady,
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
            onTap: () => ctrl.setTgAuthModalOpen(true),
            child: Row(
              children: [
                Container(
                  width: 9,
                  height: 9,
                  decoration: BoxDecoration(
                    color: auth.isReady ? c.ok : (auth.isStarting ? c.accentWarm : c.secondary),
                    shape: BoxShape.circle,
                  ),
                ),
                const SizedBox(width: 9),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        auth.isReady ? 'TG API 已登录' : (auth.isStarting ? '正在连接 TG API…' : 'TG API 未登录'),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(color: c.text, fontSize: 12.8, fontWeight: FontWeight.w700),
                      ),
                      const SizedBox(height: 1),
                      Text(
                        auth.isReady ? (auth.user.isNotEmpty ? auth.user : '原画大视频直连就绪') : '点击登录解锁大视频与受限源',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(color: c.secondary, fontSize: 11),
                      ),
                    ],
                  ),
                ),
                Icon(Icons.chevron_right_rounded, size: 17, color: c.secondary),
              ],
            ),
          ),
          const SizedBox(height: 10),

          // Subscribed Header + Quick Add Toggle
          Row(
            children: [
              const SizedBox(width: 4),
              Text(
                '订阅频道 (${channels.length})',
                style: TextStyle(color: c.secondary, fontSize: 11.8, fontWeight: FontWeight.w700),
              ),
              const Spacer(),
              YMControlSurface(
                radius: 999,
                height: 26,
                focused: _quickAddOpen,
                padding: const EdgeInsets.symmetric(horizontal: 9),
                tooltip: '添加公开频道、私密邀请链接或 @用户名',
                onTap: () => setState(() => _quickAddOpen = !_quickAddOpen),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(_quickAddOpen ? Icons.close_rounded : Icons.add_rounded, size: 14, color: c.accent),
                    const SizedBox(width: 3),
                    Text(
                      '添加',
                      style: TextStyle(color: c.accent, fontSize: 11.5, fontWeight: FontWeight.w700),
                    ),
                  ],
                ),
              ),
            ],
          ),

          if (_quickAddOpen) ...[
            const SizedBox(height: 8),
            Container(
              padding: const EdgeInsets.all(10),
              decoration: BoxDecoration(
                color: c.bg.withValues(alpha: 0.55),
                borderRadius: BorderRadius.circular(14),
                border: Border.all(color: c.hairline),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  YMTextField(
                    controller: _quickAddCtrl,
                    placeholder: '@频道名 或 t.me/链接',
                    mono: true,
                    onSubmitted: (_) => _submitQuickAdd(),
                  ),
                  if (ctrl.settings.showAdult) ...[
                    const SizedBox(height: 8),
                    Row(
                      children: [
                        Expanded(
                          child: Text('标记为 18+ 成人频道', style: TextStyle(color: c.secondary, fontSize: 11.5)),
                        ),
                        YMToggleSwitch(value: _quickAddAdult, onChanged: (v) => setState(() => _quickAddAdult = v)),
                      ],
                    ),
                  ],
                  const SizedBox(height: 8),
                  YMAsyncButton(
                    label: _addingChannel ? '添加中…' : '确认添加',
                    loadingLabel: '添加中…',
                    filled: true,
                    height: 32,
                    onPressed: _submitQuickAdd,
                  ),
                ],
              ),
            ),
          ],
          const SizedBox(height: 8),

          // Scrollable Channel & MTProto Dialogs List
          Expanded(
            child: ListView(
              padding: EdgeInsets.zero,
              children: [
                _buildSidebarItem(
                  c: c,
                  selected: allSelected,
                  title: '全部订阅聚合',
                  subtitle: channels.isEmpty ? '暂未添加频道' : '按发布时间混排 ${channels.length} 个频道',
                  leading: Container(
                    width: 34,
                    height: 34,
                    decoration: BoxDecoration(color: allSelected ? c.accent : c.surface, shape: BoxShape.circle),
                    child: Icon(Icons.dynamic_feed_rounded, size: 17, color: allSelected ? c.onAccent : c.accent),
                  ),
                  onTap: () => ctrl.selectTelegramChannel(null),
                ),
                const SizedBox(height: 4),
                for (final ch in channels) ...[_buildSubscribedChannelRow(c, ctrl, ch), const SizedBox(height: 3)],

                if (auth.isReady) ...[
                  const SizedBox(height: 12),
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 4),
                    child: Row(
                      children: [
                        Text(
                          '已加入频道 / 群组 (${ctrl.tgChats.length})',
                          style: TextStyle(color: c.secondary, fontSize: 11.8, fontWeight: FontWeight.w700),
                        ),
                        const Spacer(),
                        GestureDetector(
                          onTap: ctrl.loadingTgChats ? null : () => ctrl.loadTelegramChats(),
                          child: MouseRegion(
                            cursor: SystemMouseCursors.click,
                            child: Icon(
                              Icons.refresh_rounded,
                              size: 15,
                              color: ctrl.loadingTgChats ? c.tertiary : c.secondary,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                  if (ctrl.loadingTgChats && ctrl.tgChats.isEmpty)
                    Padding(
                      padding: const EdgeInsets.symmetric(vertical: 14),
                      child: Center(
                        child: SizedBox(
                          width: 18,
                          height: 18,
                          child: CircularProgressIndicator(strokeWidth: 2, color: c.accent),
                        ),
                      ),
                    )
                  else if (ctrl.tgChats.isEmpty)
                    Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 8),
                      child: Text('点击右上刷新可读取账号已加入的私密频道与群组', style: TextStyle(color: c.tertiary, fontSize: 11.5)),
                    )
                  else
                    for (final chat in ctrl.tgChats) ...[
                      _buildSidebarItem(
                        c: c,
                        selected: ctrl.tgSelectedChatId == chat.id,
                        title: chat.title.isEmpty
                            ? (chat.username.isEmpty ? '会话 #${chat.id}' : '@${chat.username}')
                            : chat.title,
                        subtitle: chat.username.isNotEmpty ? '@${chat.username}' : (chat.isChannel ? '私密频道' : '群组会话'),
                        badgeCount: chat.unread,
                        leading: _TgAvatar(url: '', label: chat.title.isEmpty ? '@' : chat.title, size: 34),
                        onTap: () => ctrl.selectTelegramChat(chat),
                      ),
                      const SizedBox(height: 3),
                    ],
                ],
              ],
            ),
          ),

          const SizedBox(height: 8),
          Divider(color: c.hairline, height: 1),
          const SizedBox(height: 8),
          YMControlSurface(
            radius: 12,
            height: 34,
            padding: const EdgeInsets.symmetric(horizontal: 10),
            onTap: () => ctrl.setTgManageModalOpen(true),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Icon(Icons.shield_outlined, size: 15, color: c.secondary),
                const SizedBox(width: 6),
                Text(
                  '频道管理与广告过滤 (${ctrl.tgRules.where((r) => r.enabled).length})',
                  style: TextStyle(color: c.text, fontSize: 12.2, fontWeight: FontWeight.w600),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildSubscribedChannelRow(IdjColors c, AppController ctrl, TgChannel ch) {
    final selected = ctrl.tgSelectedChatId == null && ctrl.tgSelectedChannel?.toLowerCase() == ch.id;
    final hasWarn = ch.previewUnavailable != null || ctrl.tgChannelErrors.containsKey(ch.id);
    return GestureDetector(
      onSecondaryTapUp: (d) => _showChannelContextMenu(context, c, ctrl, ch, d.globalPosition),
      child: _buildSidebarItem(
        c: c,
        selected: selected,
        title: ch.displayName,
        subtitle: ['@${ch.username}', if (ch.subscribers.isNotEmpty) ch.subscribers].join(' · '),
        warning: hasWarn,
        isAdult: ch.isAdult,
        leading: _TgAvatar(url: ch.avatar, label: ch.displayName, size: 34),
        onTap: () => ctrl.selectTelegramChannel(ch.username),
      ),
    );
  }

  Future<void> _showChannelContextMenu(
    BuildContext context,
    IdjColors c,
    AppController ctrl,
    TgChannel ch,
    Offset pos,
  ) async {
    final res = await showIdjCornerMenu<String>(
      context: context,
      globalPosition: pos,
      backgroundColor: c.elevated,
      borderColor: c.hairline,
      entries: [
        IdjCornerMenuEntry(
          value: 'preview',
          child: Text('独立预览 @${ch.username}', style: TextStyle(color: c.text, fontSize: 13)),
        ),
        IdjCornerMenuEntry(
          value: 'toggle_adblock',
          child: Text(ch.adBlock ? '关闭该频道广告拦截' : '开启该频道广告拦截', style: TextStyle(color: c.text, fontSize: 13)),
        ),
        IdjCornerMenuEntry(
          value: 'toggle_adult',
          child: Text(ch.isAdult ? '取消 18+ 成人标记' : '标记为 18+ 成人频道', style: TextStyle(color: c.text, fontSize: 13)),
        ),
        IdjCornerMenuEntry(
          value: 'external',
          child: Text('在 Telegram 客户端打开', style: TextStyle(color: c.secondary, fontSize: 13)),
        ),
        const IdjCornerMenuEntry.divider(),
        IdjCornerMenuEntry(
          value: 'remove',
          child: Text(
            '取消订阅 @${ch.username}',
            style: TextStyle(color: c.danger, fontSize: 13, fontWeight: FontWeight.w600),
          ),
        ),
      ],
    );
    if (res == null) return;
    switch (res) {
      case 'preview':
        await ctrl.openTgChannelPreview(ch.username);
      case 'toggle_adblock':
        await ctrl.updateTelegramChannel(ch.username, adBlock: !ch.adBlock);
      case 'toggle_adult':
        await ctrl.updateTelegramChannel(ch.username, isAdult: !ch.isAdult);
      case 'external':
        await ctrl.openInExternalTelegramApp('t.me/${ch.username}');
      case 'remove':
        await ctrl.removeTelegramChannel(ch.username);
    }
  }

  Widget _buildSidebarItem({
    required IdjColors c,
    required bool selected,
    required String title,
    required String subtitle,
    required Widget leading,
    required VoidCallback onTap,
    bool warning = false,
    bool isAdult = false,
    int badgeCount = 0,
  }) {
    return MouseRegion(
      cursor: SystemMouseCursors.click,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: onTap,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 140),
          padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 7),
          decoration: BoxDecoration(
            color: selected ? c.accentSoft : Colors.transparent,
            borderRadius: BorderRadius.circular(12),
            border: Border.all(color: selected ? c.accentLine : Colors.transparent, width: 1),
          ),
          child: Row(
            children: [
              leading,
              const SizedBox(width: 9),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Flexible(
                          child: Text(
                            title,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              color: c.text,
                              fontSize: 13,
                              fontWeight: selected ? FontWeight.w800 : FontWeight.w600,
                            ),
                          ),
                        ),
                        if (isAdult) ...[
                          const SizedBox(width: 4),
                          Container(
                            padding: const EdgeInsets.symmetric(horizontal: 4.5, vertical: 1),
                            decoration: BoxDecoration(
                              color: c.favorite.withValues(alpha: 0.16),
                              borderRadius: BorderRadius.circular(4),
                            ),
                            child: Text(
                              '18+',
                              style: IdjFonts.monoStyle(color: c.favorite, fontSize: 9.5, fontWeight: FontWeight.w800),
                            ),
                          ),
                        ],
                      ],
                    ),
                    const SizedBox(height: 1.5),
                    Text(
                      subtitle,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(color: c.secondary, fontSize: 11),
                    ),
                  ],
                ),
              ),
              if (warning)
                Padding(
                  padding: const EdgeInsets.only(left: 4),
                  child: Icon(Icons.warning_amber_rounded, size: 15, color: c.accentWarm),
                )
              else if (badgeCount > 0)
                Container(
                  margin: const EdgeInsets.only(left: 4),
                  padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1.5),
                  decoration: BoxDecoration(color: c.accent, borderRadius: BorderRadius.circular(999)),
                  child: Text(
                    badgeCount > 99 ? '99+' : '$badgeCount',
                    style: IdjFonts.monoStyle(color: c.onAccent, fontSize: 10, fontWeight: FontWeight.w800),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildMainFeedArea(IdjColors c, AppController ctrl) {
    final activeCh = ctrl.tgSelectedChannel != null ? ctrl.findTgChannel(ctrl.tgSelectedChannel!) : null;
    final headerTitle = ctrl.tgSelectedChatId != null
        ? ctrl.tgSelectedChatTitle
        : (activeCh?.displayName ?? (ctrl.tgSelectedChannel != null ? '@${ctrl.tgSelectedChannel}' : 'Telegram 频道动态'));
    final headerSub = ctrl.tgSelectedChatId != null
        ? 'MTProto 会话直连'
        : activeCh != null
        ? [
            '@${activeCh.username}',
            if (activeCh.subscribers.isNotEmpty) activeCh.subscribers,
            if (activeCh.about.trim().isNotEmpty) activeCh.about.trim().replaceAll('\n', ' '),
          ].join(' · ')
        : '点击帖子内任意 @频道、t.me 链接、按钮或高清大图均在应用内直接打开';

    final channelSpecificErr = ctrl.tgSelectedChannel != null
        ? ctrl.tgChannelErrors[ctrl.tgSelectedChannel!.toLowerCase()]
        : null;
    final bannerErr = ctrl.tgFeedError ?? channelSpecificErr;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        // Top Feed Toolbar
        YMDockSurface(
          radius: 18,
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
          child: Row(
            children: [
              if (activeCh != null) ...[
                _TgAvatar(url: activeCh.avatar, label: activeCh.displayName, size: 38),
                const SizedBox(width: 11),
              ],
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Row(
                      children: [
                        Flexible(
                          child: Text(
                            headerTitle,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(color: c.text, fontSize: 16, fontWeight: FontWeight.w800),
                          ),
                        ),
                        const SizedBox(width: 8),
                        _TgBackendBadge(source: ctrl.tgFeedSource, authReady: ctrl.tgAuth.isReady),
                        if (ctrl.tgBlockedCount > 0) ...[
                          const SizedBox(width: 6),
                          Container(
                            padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
                            decoration: BoxDecoration(color: c.surface, borderRadius: BorderRadius.circular(999)),
                            child: Text(
                              '已拦广告 ${ctrl.tgBlockedCount}',
                              style: TextStyle(color: c.secondary, fontSize: 10.8),
                            ),
                          ),
                        ],
                      ],
                    ),
                    const SizedBox(height: 2),
                    Text(
                      headerSub,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(color: c.secondary, fontSize: 12),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 12),
              SizedBox(
                width: 236,
                child: YMTextField(
                  controller: _searchCtrl,
                  placeholder: ctrl.tgSelectedChannel != null ? '搜索 @${ctrl.tgSelectedChannel}…' : '搜索频道消息或粘贴 t.me 链接…',
                  leadingIcon: Icons.search_rounded,
                  onSubmitted: (v) {
                    final trimmed = v.trim();
                    if (TgDeepLink.parse(trimmed) != null) {
                      _searchCtrl.clear();
                      unawaited(ctrl.openTelegramOrExternalUrl(trimmed));
                      return;
                    }
                    unawaited(ctrl.searchTelegramPosts(trimmed));
                  },
                ),
              ),
              if (ctrl.tgSearchQuery.isNotEmpty) ...[
                const SizedBox(width: 6),
                YMControlSurface(
                  radius: 999,
                  height: 34,
                  padding: const EdgeInsets.symmetric(horizontal: 11),
                  onTap: () {
                    _searchCtrl.clear();
                    unawaited(ctrl.searchTelegramPosts(''));
                  },
                  child: Center(
                    child: Text('清除', style: TextStyle(color: c.secondary, fontSize: 12)),
                  ),
                ),
              ],
              const SizedBox(width: 8),
              YMControlSurface(
                circle: true,
                width: 36,
                height: 36,
                tooltip: '刷新动态',
                onTap: ctrl.loadingTgFeed ? null : () => ctrl.loadTelegramFeed(reset: true),
                child: Icon(Icons.refresh_rounded, size: 17, color: ctrl.loadingTgFeed ? c.tertiary : c.text),
              ),
              if (ctrl.tgSelectedChannel != null) ...[
                const SizedBox(width: 6),
                YMControlSurface(
                  circle: true,
                  width: 36,
                  height: 36,
                  tooltip: '在 Telegram 客户端打开 @${ctrl.tgSelectedChannel}',
                  onTap: () => ctrl.openInExternalTelegramApp('t.me/${ctrl.tgSelectedChannel}'),
                  child: Icon(Icons.send_rounded, size: 15, color: c.secondary),
                ),
              ],
            ],
          ),
        ),
        const SizedBox(height: 12),

        if (bannerErr != null && bannerErr.isNotEmpty) ...[
          _TgWarningBanner(ctrl: ctrl, message: bannerErr, channelUsername: ctrl.tgSelectedChannel),
          const SizedBox(height: 10),
        ],

        // Feed Body
        Expanded(child: _buildFeedBody(c, ctrl)),
      ],
    );
  }

  Widget _buildFeedBody(IdjColors c, AppController ctrl) {
    if (ctrl.visibleTgChannels.isEmpty && ctrl.tgSelectedChatId == null && ctrl.tgSelectedChannel == null) {
      return Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 460),
          child: YMDockSurface(
            radius: 22,
            padding: const EdgeInsets.all(28),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Container(
                  width: 54,
                  height: 54,
                  decoration: BoxDecoration(color: c.accentSoft, shape: BoxShape.circle),
                  child: YMTabIcon(glyph: YMTabGlyph.telegram, size: 26, active: true),
                ),
                const SizedBox(height: 14),
                Text(
                  '添加你的第一个 Telegram 频道',
                  style: TextStyle(color: c.text, fontSize: 17, fontWeight: FontWeight.w800),
                ),
                const SizedBox(height: 8),
                Text(
                  '支持公开频道免登录网页预览，以及纯 Rust 原生 TG API (MTProto) 直连：点击帖子内的 t.me 频道链接、超 20MB 原画大视频和高清图片均在应用内直接打开，不再乱跳浏览器。',
                  textAlign: TextAlign.center,
                  style: TextStyle(color: c.secondary, fontSize: 13, height: 1.55),
                ),
                const SizedBox(height: 18),
                Row(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    YMControlSurface(
                      radius: 999,
                      height: 36,
                      focused: true,
                      padding: const EdgeInsets.symmetric(horizontal: 16),
                      onTap: () => setState(() => _quickAddOpen = true),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(Icons.add_rounded, size: 16, color: c.accent),
                          const SizedBox(width: 5),
                          Text(
                            '添加公开频道',
                            style: TextStyle(color: c.accent, fontSize: 13, fontWeight: FontWeight.w700),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(width: 10),
                    YMControlSurface(
                      radius: 999,
                      height: 36,
                      padding: const EdgeInsets.symmetric(horizontal: 16),
                      onTap: () => ctrl.setTgAuthModalOpen(true),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(Icons.key_rounded, size: 15, color: c.text),
                          const SizedBox(width: 6),
                          Text(
                            '登录 TG API',
                            style: TextStyle(color: c.text, fontSize: 13, fontWeight: FontWeight.w600),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
      );
    }

    if (ctrl.loadingTgFeed && ctrl.tgPosts.isEmpty) {
      return Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            CircularProgressIndicator(strokeWidth: 2.4, color: c.accent),
            const SizedBox(height: 12),
            Text('正在同步 Telegram 频道消息…', style: TextStyle(color: c.secondary, fontSize: 13)),
          ],
        ),
      );
    }

    if (ctrl.tgPosts.isEmpty) {
      return Center(
        child: Text(
          ctrl.tgSearchQuery.isNotEmpty ? '未找到匹配「${ctrl.tgSearchQuery}」的频道消息' : '暂无可显示的消息，可尝试刷新或登录 TG API',
          style: TextStyle(color: c.secondary, fontSize: 13.5),
        ),
      );
    }

    return ListView.builder(
      controller: _feedScrollCtrl,
      padding: const EdgeInsets.only(bottom: 48),
      itemCount: ctrl.tgPosts.length + (ctrl.loadingMoreTgFeed ? 1 : 0),
      itemBuilder: (context, idx) {
        if (idx >= ctrl.tgPosts.length) {
          return Padding(
            padding: const EdgeInsets.symmetric(vertical: 20),
            child: Center(
              child: SizedBox(
                width: 22,
                height: 22,
                child: CircularProgressIndicator(strokeWidth: 2.2, color: c.accent),
              ),
            ),
          );
        }
        final post = ctrl.tgPosts[idx];
        final ch = ctrl.findTgChannel(post.channel);
        return Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 780),
            child: Padding(
              padding: const EdgeInsets.only(bottom: 12),
              child: _TgPostCard(key: ValueKey('tg_post_${post.uniqueKey}'), ctrl: ctrl, post: post, channel: ch),
            ),
          ),
        );
      },
    );
  }
}

class _TgBackendBadge extends StatelessWidget {
  final String source;
  final bool authReady;

  const _TgBackendBadge({required this.source, required this.authReady});

  @override
  Widget build(BuildContext context) {
    final c = context.idj;
    final isMt = source == 'mtproto' || authReady;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 7.5, vertical: 2),
      decoration: BoxDecoration(
        color: isMt ? c.accentSoft : c.surface,
        borderRadius: BorderRadius.circular(999),
        border: Border.all(color: isMt ? c.accentLine : c.hairline, width: 0.8),
      ),
      child: Text(
        isMt ? 'TG API 直连' : '网页预览',
        style: TextStyle(color: isMt ? c.accent : c.secondary, fontSize: 10.8, fontWeight: FontWeight.w700),
      ),
    );
  }
}

class _TgWarningBanner extends StatelessWidget {
  final AppController ctrl;
  final String message;
  final String? channelUsername;

  const _TgWarningBanner({required this.ctrl, required this.message, this.channelUsername});

  @override
  Widget build(BuildContext context) {
    final c = context.idj;
    final auth = ctrl.tgAuth;
    final looksSensitiveRestricted =
        message.contains('敏感') ||
        message.contains('18+') ||
        message.contains('受限') ||
        message.contains('porn') ||
        message.contains('restricted');

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 11),
      decoration: BoxDecoration(
        color: c.accentWarm.withValues(alpha: 0.12),
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: c.accentWarm.withValues(alpha: 0.38)),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(Icons.warning_amber_rounded, size: 18, color: c.accentWarm),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(message, style: TextStyle(color: c.text, fontSize: 12.6, height: 1.45)),
                if (auth.isReady && looksSensitiveRestricted && !auth.sensitiveEnabled && !auth.sensitiveCanChange) ...[
                  const SizedBox(height: 4),
                  Text(
                    '提示：若当前账号「显示敏感内容」开关受区域限制不可直接开启，请先在 Telegram 官方桌面端或 web.telegram.org「设置 → 隐私与安全 → 敏感内容」中开启后再回此处刷新。',
                    style: TextStyle(color: c.secondary, fontSize: 11.5, height: 1.4),
                  ),
                ],
                const SizedBox(height: 8),
                Wrap(
                  spacing: 8,
                  runSpacing: 6,
                  children: [
                    if (!auth.isReady)
                      YMControlSurface(
                        radius: 999,
                        height: 28,
                        focused: true,
                        padding: const EdgeInsets.symmetric(horizontal: 12),
                        onTap: () => ctrl.setTgAuthModalOpen(true),
                        child: Center(
                          widthFactor: 1,
                          child: Text(
                            '去登录 TG API',
                            style: TextStyle(color: c.accent, fontSize: 11.8, fontWeight: FontWeight.w700),
                          ),
                        ),
                      ),
                    if (auth.isReady && !auth.sensitiveEnabled && auth.sensitiveCanChange)
                      YMControlSurface(
                        radius: 999,
                        height: 28,
                        focused: true,
                        padding: const EdgeInsets.symmetric(horizontal: 12),
                        onTap: () => ctrl.setTelegramSensitiveContent(true),
                        child: Center(
                          widthFactor: 1,
                          child: Text(
                            '一键开启显示敏感内容',
                            style: TextStyle(color: c.accent, fontSize: 11.8, fontWeight: FontWeight.w700),
                          ),
                        ),
                      ),
                    if (auth.isReady && looksSensitiveRestricted)
                      YMControlSurface(
                        radius: 999,
                        height: 28,
                        padding: const EdgeInsets.symmetric(horizontal: 12),
                        onTap: () => ctrl.setTgAuthModalOpen(true),
                        child: Center(
                          widthFactor: 1,
                          child: Text(
                            'TG API 设置',
                            style: TextStyle(color: c.text, fontSize: 11.8, fontWeight: FontWeight.w600),
                          ),
                        ),
                      ),
                    if (channelUsername != null && channelUsername!.isNotEmpty)
                      YMControlSurface(
                        radius: 999,
                        height: 28,
                        padding: const EdgeInsets.symmetric(horizontal: 12),
                        onTap: () => ctrl.openInExternalTelegramApp('t.me/$channelUsername'),
                        child: Center(
                          widthFactor: 1,
                          child: Text('在 Telegram 客户端打开', style: TextStyle(color: c.secondary, fontSize: 11.8)),
                        ),
                      ),
                  ],
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _TgAvatar extends StatelessWidget {
  final String url;
  final String label;
  final double size;

  const _TgAvatar({required this.url, required this.label, this.size = 38});

  @override
  Widget build(BuildContext context) {
    final c = context.idj;
    final clean = label.trim().replaceFirst(RegExp(r'^@'), '');
    final initial = clean.isEmpty ? 'T' : clean.characters.first.toUpperCase();
    Widget fallback() => Container(
      width: size,
      height: size,
      decoration: BoxDecoration(color: c.elevated, shape: BoxShape.circle),
      alignment: Alignment.center,
      child: Text(
        initial,
        style: TextStyle(color: c.accent, fontSize: size * 0.42, fontWeight: FontWeight.w800),
      ),
    );

    if (url.trim().isEmpty) return fallback();
    return ClipOval(
      child: Image.network(
        url,
        width: size,
        height: size,
        fit: BoxFit.cover,
        gaplessPlayback: true,
        errorBuilder: (_, _, _) => fallback(),
      ),
    );
  }
}

// ==================== Rich Post Card (In-App Linkify + Media Grid + Buttons) ====================

final RegExp _kRawTgUrlRegex = RegExp(
  r'(?:https?://|tg://)[^\s<>"\x27，。！？；：、（）【】《》「」『』]+|'
  r'(?<![A-Za-z0-9_/:.])(?:t\.me|telegram\.me|telegram\.dog)/[^\s<>"\x27，。！？；：、（）【】《》「」『』]+',
  caseSensitive: false,
);
final RegExp _kMentionRegex = RegExp(r'(?<![A-Za-z0-9_])@([A-Za-z0-9_]{4,32})(?![A-Za-z0-9_])');

class _TgLinkSpanSpec {
  final int start;
  final int end;
  final String url;
  const _TgLinkSpanSpec(this.start, this.end, this.url);
}

String _trimTrailingPunctuation(String raw) {
  var end = raw.length;
  while (end > 0) {
    final ch = raw[end - 1];
    final sub = raw.substring(0, end);
    final openParens = '('.allMatches(sub).length;
    final closeParens = ')'.allMatches(sub).length;
    final unbalancedParen = ch == ')' && openParens < closeParens;
    if ('.,;:!?]}'.contains(ch) || unbalancedParen) {
      end--;
    } else {
      break;
    }
  }
  return raw.substring(0, end);
}

List<_TgLinkSpanSpec> _extractPostLinkSpans(TgPost post) {
  final t = post.text;
  if (t.isEmpty) return const [];
  final spans = <_TgLinkSpanSpec>[];

  void addIfDisjoint(int s, int e, String url) {
    if (s < 0 || e > t.length || s >= e || url.trim().isEmpty) return;
    if (spans.any((x) => s < x.end && e > x.start)) return;
    spans.add(_TgLinkSpanSpec(s, e, url.trim()));
  }

  for (final tl in post.textLinks) {
    final s = tl.offset.clamp(0, t.length);
    final e = (tl.offset + tl.length).clamp(s, t.length);
    addIfDisjoint(s, e, tl.url);
  }

  for (final m in _kRawTgUrlRegex.allMatches(t)) {
    final cleaned = _trimTrailingPunctuation(m.group(0)!);
    if (cleaned.isEmpty) continue;
    final s = m.start;
    final e = s + cleaned.length;
    final low = cleaned.toLowerCase();
    final target = (low.startsWith('http://') || low.startsWith('https://') || low.startsWith('tg://'))
        ? cleaned
        : 'https://$cleaned';
    addIfDisjoint(s, e, target);
  }

  for (final m in _kMentionRegex.allMatches(t)) {
    final uname = m.group(1)!;
    if (isValidTgUsername(uname)) {
      addIfDisjoint(m.start, m.end, 't.me/$uname');
    }
  }

  spans.sort((a, b) => a.start.compareTo(b.start));
  return spans;
}

class _TgPostCard extends StatefulWidget {
  final AppController ctrl;
  final TgPost post;
  final TgChannel? channel;
  final bool highlighted;

  const _TgPostCard({
    super.key,
    required this.ctrl,
    required this.post,
    this.channel,
    this.highlighted = false,
  });

  @override
  State<_TgPostCard> createState() => _TgPostCardState();
}

class _TgPostCardState extends State<_TgPostCard> {
  bool _expanded = false;
  bool _unfoldBlocked = false;
  final Set<int> _revealedSpoilers = {};
  final List<TapGestureRecognizer> _recognizers = [];

  @override
  void dispose() {
    for (final r in _recognizers) {
      r.dispose();
    }
    _recognizers.clear();
    super.dispose();
  }

  void _clearRecognizers() {
    for (final r in _recognizers) {
      r.dispose();
    }
    _recognizers.clear();
  }

  @override
  Widget build(BuildContext context) {
    final c = context.idj;
    final p = widget.post;
    final ctrl = widget.ctrl;
    final ch = widget.channel;

    // Folded ad-blocked bar
    if (p.blockedReason != null && !_unfoldBlocked) {
      return Container(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 9),
        decoration: BoxDecoration(
          color: c.surface.withValues(alpha: 0.65),
          borderRadius: BorderRadius.circular(14),
          border: Border.all(color: c.hairline, width: 0.8),
        ),
        child: Row(
          children: [
            Icon(Icons.shield_outlined, size: 15, color: c.tertiary),
            const SizedBox(width: 8),
            Expanded(
              child: Text(
                '已折叠广告 · ${ch?.displayName ?? "@${p.channel}"}（${p.blockedReason}）',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(color: c.secondary, fontSize: 12),
              ),
            ),
            GestureDetector(
              onTap: () => setState(() => _unfoldBlocked = true),
              child: MouseRegion(
                cursor: SystemMouseCursors.click,
                child: Text(
                  '展开查看',
                  style: TextStyle(color: c.accent, fontSize: 12, fontWeight: FontWeight.w700),
                ),
              ),
            ),
          ],
        ),
      );
    }

    final displayName = ch?.displayName ?? (p.author.trim().isNotEmpty ? p.author.trim() : '@${p.channel}');
    final firstDownloadableIdx = p.media.indexWhere(
      (m) => m.kind == TgMediaKind.photo || m.video != null || ctrl.tgAuth.isReady,
    );

    // Detect bot quick chip from buttons or links
    TgDeepLinkBot? botChip;
    for (final b in p.buttons) {
      final dl = TgDeepLink.parse(b.url);
      if (dl is TgDeepLinkBot) {
        botChip = dl;
        break;
      }
    }
    if (botChip == null) {
      for (final l in p.links) {
        final dl = TgDeepLink.parse(l);
        if (dl is TgDeepLinkBot) {
          botChip = dl;
          break;
        }
      }
    }

    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: widget.highlighted ? c.accent.withValues(alpha: 0.08) : c.surface.withValues(alpha: 0.82),
        borderRadius: BorderRadius.circular(18),
        border: Border.all(
          color: widget.highlighted ? c.accentLine : c.hairline,
          width: widget.highlighted ? 1.3 : 0.8,
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // Header: Avatar + Channel Title + @username + Time
          Row(
            children: [
              GestureDetector(
                onTap: p.channel.isNotEmpty && !p.channel.startsWith('-')
                    ? () => ctrl.openTgChannelPreview(p.channel)
                    : null,
                child: MouseRegion(
                  cursor: p.channel.isNotEmpty ? SystemMouseCursors.click : SystemMouseCursors.basic,
                  child: _TgAvatar(url: ch?.avatar ?? '', label: displayName, size: 38),
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: GestureDetector(
                  onTap: p.channel.isNotEmpty && !p.channel.startsWith('-')
                      ? () => ctrl.openTgChannelPreview(p.channel)
                      : null,
                  child: MouseRegion(
                    cursor: p.channel.isNotEmpty ? SystemMouseCursors.click : SystemMouseCursors.basic,
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            Flexible(
                              child: Text(
                                displayName,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(color: c.text, fontSize: 14.2, fontWeight: FontWeight.w800),
                              ),
                            ),
                            if (p.channel.isNotEmpty && !p.channel.startsWith('-')) ...[
                              const SizedBox(width: 6),
                              Text('@${p.channel}', style: TextStyle(color: c.accent, fontSize: 12)),
                            ],
                          ],
                        ),
                        if (p.forwardedFrom.isNotEmpty)
                          Padding(
                            padding: const EdgeInsets.only(top: 1.5),
                            child: Text(
                              '转发自 ${p.forwardedFrom}',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(color: c.secondary, fontSize: 11.5),
                            ),
                          ),
                      ],
                    ),
                  ),
                ),
              ),
              Text(p.timeLabel, style: IdjFonts.monoStyle(color: c.tertiary, fontSize: 11.5)),
            ],
          ),

          // Rich Post Text
          if (p.text.trim().isNotEmpty) ...[const SizedBox(height: 11), _buildRichText(c, ctrl, p)],

          // Media Grid (Photos / Videos / GIFs)
          if (p.media.isNotEmpty) ...[const SizedBox(height: 12), _buildMediaGrid(c, ctrl, p)],

          // Link Preview Card
          if (p.preview != null) ...[const SizedBox(height: 10), _buildPreviewCard(c, ctrl, p.preview!)],

          // Inline Keyboard Buttons
          if (p.buttons.isNotEmpty) ...[const SizedBox(height: 10), _buildButtonsGrid(c, ctrl, p.buttons)],

          // Footer Bar
          const SizedBox(height: 12),
          Row(
            children: [
              Text('#${p.msgId}', style: IdjFonts.monoStyle(color: c.tertiary, fontSize: 11.2)),
              if (p.views.isNotEmpty) ...[
                const SizedBox(width: 12),
                Icon(Icons.visibility_outlined, size: 13.5, color: c.tertiary),
                const SizedBox(width: 4),
                Text(p.views, style: TextStyle(color: c.tertiary, fontSize: 11.5)),
              ],
              const Spacer(),
              if (botChip != null) ...[
                YMControlSurface(
                  radius: 999,
                  height: 26,
                  padding: const EdgeInsets.symmetric(horizontal: 9),
                  onTap: () {
                    ctrl.tgBotTarget = (bot: botChip!.bot, payload: botChip.payload);
                    ctrl.notifyListeners();
                  },
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(Icons.smart_toy_outlined, size: 13, color: c.accent),
                      const SizedBox(width: 4),
                      Text(
                        '@${botChip.bot}',
                        style: TextStyle(color: c.accent, fontSize: 11.5, fontWeight: FontWeight.w700),
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: 8),
              ],
              if (firstDownloadableIdx >= 0)
                _FooterIconBtn(
                  icon: Icons.download_rounded,
                  tooltip: '下载媒体到 Downloads',
                  onTap: () => ctrl.downloadTelegramMedia(p, firstDownloadableIdx),
                ),
              _FooterIconBtn(
                icon: Icons.block_rounded,
                tooltip: '加入广告屏蔽规则',
                onTap: () => ctrl.openTgSuggestRuleModal(p),
              ),
              _FooterIconBtn(
                icon: Icons.link_rounded,
                tooltip: '复制帖子链接',
                onTap: () {
                  Clipboard.setData(ClipboardData(text: p.permalink));
                  ctrl.showToast('已复制链接：${p.permalink}');
                },
              ),
              _FooterIconBtn(
                icon: Icons.send_rounded,
                tooltip: '在 Telegram 客户端中打开',
                onTap: () => ctrl.openInExternalTelegramApp(p.permalink),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildRichText(IdjColors c, AppController ctrl, TgPost p) {
    _clearRecognizers();
    final spans = _extractPostLinkSpans(p);
    final t = p.text;
    final children = <InlineSpan>[];
    var cursor = 0;
    for (final sp in spans) {
      if (sp.start > cursor) {
        children.add(TextSpan(text: t.substring(cursor, sp.start)));
      }
      final rec = TapGestureRecognizer()..onTap = () => unawaited(ctrl.openTelegramOrExternalUrl(sp.url));
      _recognizers.add(rec);
      children.add(
        TextSpan(
          text: t.substring(sp.start, sp.end),
          recognizer: rec,
          style: TextStyle(
            color: c.accent,
            fontWeight: FontWeight.w600,
            decoration: TextDecoration.underline,
            decorationColor: c.accent.withValues(alpha: 0.45),
          ),
        ),
      );
      cursor = sp.end;
    }
    if (cursor < t.length) {
      children.add(TextSpan(text: t.substring(cursor)));
    }

    final isLong = t.length > 320 || '\n'.allMatches(t).length > 8;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text.rich(
          TextSpan(
            style: TextStyle(color: c.text, fontSize: 13.8, height: 1.56),
            children: children,
          ),
          maxLines: (!_expanded && isLong) ? 9 : null,
          overflow: (!_expanded && isLong) ? TextOverflow.ellipsis : TextOverflow.clip,
        ),
        if (!_expanded && isLong)
          Padding(
            padding: const EdgeInsets.only(top: 4),
            child: GestureDetector(
              onTap: () => setState(() => _expanded = true),
              child: MouseRegion(
                cursor: SystemMouseCursors.click,
                child: Text(
                  '展开全文',
                  style: TextStyle(color: c.accent, fontSize: 12.6, fontWeight: FontWeight.w700),
                ),
              ),
            ),
          ),
      ],
    );
  }

  Widget _buildMediaGrid(IdjColors c, AppController ctrl, TgPost p) {
    final count = p.media.length;
    if (count == 1) {
      return SizedBox(height: 320, width: double.infinity, child: _buildSingleMediaTile(c, ctrl, p, 0, radius: 14));
    }
    final cols = count == 2 || count == 4 ? 2 : 3;
    final tileH = cols == 2 ? 200.0 : 156.0;
    return Wrap(
      spacing: 6,
      runSpacing: 6,
      children: List.generate(count, (i) {
        return SizedBox(
          width: cols == 2 ? 356 : 235,
          height: tileH,
          child: _buildSingleMediaTile(c, ctrl, p, i, radius: 11),
        );
      }),
    );
  }

  Widget _buildSingleMediaTile(IdjColors c, AppController ctrl, TgPost p, int index, {required double radius}) {
    final m = p.media[index];
    final key = '${p.uniqueKey}#$index';
    final resolving = ctrl.resolvingTgPostKeys.contains(key);
    final spoiled = m.spoiler && !_revealedSpoilers.contains(index);
    final needsApiLogin = m.requiresMtprotoResolve && !ctrl.tgAuth.isReady;

    return MouseRegion(
      cursor: SystemMouseCursors.click,
      child: GestureDetector(
        onTap: () {
          if (spoiled) {
            setState(() => _revealedSpoilers.add(index));
            return;
          }
          unawaited(ctrl.openTelegramMedia(p, index));
        },
        child: ClipRRect(
          borderRadius: BorderRadius.circular(radius),
          child: Stack(
            fit: StackFit.expand,
            children: [
              ColoredBox(color: c.bg),
              if (m.thumb.trim().isNotEmpty)
                Image.network(
                  m.thumb,
                  fit: BoxFit.cover,
                  gaplessPlayback: true,
                  errorBuilder: (_, _, _) => Center(
                    child: Icon(
                      m.isVideoOrGif ? Icons.ondemand_video_rounded : Icons.broken_image_outlined,
                      color: c.tertiary,
                      size: 32,
                    ),
                  ),
                )
              else
                Center(
                  child: Icon(
                    m.isVideoOrGif ? Icons.movie_creation_outlined : Icons.image_outlined,
                    color: c.tertiary,
                    size: 36,
                  ),
                ),

              if (spoiled)
                Container(
                  color: Colors.black.withValues(alpha: 0.78),
                  alignment: Alignment.center,
                  child: Container(
                    padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                    decoration: BoxDecoration(
                      color: Colors.white.withValues(alpha: 0.14),
                      borderRadius: BorderRadius.circular(999),
                    ),
                    child: const Text(
                      '剧透遮罩 · 点击显示',
                      style: TextStyle(color: Colors.white, fontSize: 12, fontWeight: FontWeight.w600),
                    ),
                  ),
                )
              else if (m.isVideoOrGif) ...[
                Center(
                  child: Container(
                    width: 48,
                    height: 48,
                    decoration: BoxDecoration(
                      color: Colors.black.withValues(alpha: 0.62),
                      shape: BoxShape.circle,
                      border: Border.all(color: Colors.white.withValues(alpha: 0.25)),
                    ),
                    alignment: Alignment.center,
                    child: resolving
                        ? SizedBox(
                            width: 22,
                            height: 22,
                            child: CircularProgressIndicator(strokeWidth: 2.2, color: c.accent),
                          )
                        : Icon(
                            needsApiLogin ? Icons.lock_open_rounded : Icons.play_arrow_rounded,
                            color: Colors.white,
                            size: needsApiLogin ? 22 : 28,
                          ),
                  ),
                ),
                Positioned(
                  left: 8,
                  bottom: 8,
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      if (m.durationLabel.isNotEmpty) _MediaBadge(text: m.durationLabel),
                      if (m.sizeLabel.isNotEmpty) ...[
                        const SizedBox(width: 5),
                        _MediaBadge(text: m.sizeLabel),
                      ] else if (m.requiresMtprotoResolve) ...[
                        const SizedBox(width: 5),
                        _MediaBadge(
                          text: ctrl.tgAuth.isReady ? 'TG API 原画直连' : '大视频 · 需登录 TG API',
                          accent: ctrl.tgAuth.isReady,
                        ),
                      ],
                    ],
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildPreviewCard(IdjColors c, AppController ctrl, TgLinkPreview pv) {
    return MouseRegion(
      cursor: SystemMouseCursors.click,
      child: GestureDetector(
        onTap: () => unawaited(ctrl.openTelegramOrExternalUrl(pv.url)),
        child: Container(
          padding: const EdgeInsets.all(11),
          decoration: BoxDecoration(
            color: c.bg.withValues(alpha: 0.55),
            borderRadius: BorderRadius.circular(12),
            border: Border(left: BorderSide(color: c.accent, width: 3)),
          ),
          child: Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    if (pv.site.isNotEmpty)
                      Text(
                        pv.site,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(color: c.accent, fontSize: 11.5, fontWeight: FontWeight.w700),
                      ),
                    if (pv.title.isNotEmpty)
                      Padding(
                        padding: const EdgeInsets.only(top: 2),
                        child: Text(
                          pv.title,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(color: c.text, fontSize: 13, fontWeight: FontWeight.w700),
                        ),
                      ),
                    if (pv.desc.isNotEmpty)
                      Padding(
                        padding: const EdgeInsets.only(top: 2),
                        child: Text(
                          pv.desc,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(color: c.secondary, fontSize: 12),
                        ),
                      ),
                  ],
                ),
              ),
              if (pv.image.trim().isNotEmpty) ...[
                const SizedBox(width: 10),
                ClipRRect(
                  borderRadius: BorderRadius.circular(8),
                  child: Image.network(
                    pv.image,
                    width: 56,
                    height: 56,
                    fit: BoxFit.cover,
                    errorBuilder: (_, _, _) => const SizedBox.shrink(),
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildButtonsGrid(IdjColors c, AppController ctrl, List<TgButton> buttons) {
    return Wrap(
      spacing: 8,
      runSpacing: 7,
      children: buttons.map((b) {
        final isTg = TgDeepLink.parse(b.url) != null;
        return YMControlSurface(
          radius: 10,
          height: 34,
          padding: const EdgeInsets.symmetric(horizontal: 13),
          tooltip: b.url,
          onTap: () => unawaited(ctrl.openTelegramOrExternalUrl(b.url)),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(
                isTg ? Icons.near_me_rounded : Icons.open_in_new_rounded,
                size: 13.5,
                color: isTg ? c.accent : c.secondary,
              ),
              const SizedBox(width: 6),
              ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 260),
                child: Text(
                  b.text,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(color: c.text, fontSize: 12.6, fontWeight: FontWeight.w600),
                ),
              ),
            ],
          ),
        );
      }).toList(),
    );
  }
}

class _MediaBadge extends StatelessWidget {
  final String text;
  final bool accent;

  const _MediaBadge({required this.text, this.accent = false});

  @override
  Widget build(BuildContext context) {
    final c = context.idj;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2.5),
      decoration: BoxDecoration(color: Colors.black.withValues(alpha: 0.65), borderRadius: BorderRadius.circular(6)),
      child: Text(
        text,
        style: IdjFonts.monoStyle(color: accent ? c.accent : Colors.white, fontSize: 10.8, fontWeight: FontWeight.w700),
      ),
    );
  }
}

class _FooterIconBtn extends StatelessWidget {
  final IconData icon;
  final String tooltip;
  final VoidCallback onTap;

  const _FooterIconBtn({required this.icon, required this.tooltip, required this.onTap});

  @override
  Widget build(BuildContext context) {
    final c = context.idj;
    return Tooltip(
      message: tooltip,
      child: MouseRegion(
        cursor: SystemMouseCursors.click,
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 3),
            child: Icon(icon, size: 16, color: c.secondary),
          ),
        ),
      ),
    );
  }
}
