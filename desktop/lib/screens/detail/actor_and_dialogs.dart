part of '../detail_actor_screens.dart';

/// Actor Profile & Filmography Page (`person({ id })`).
class ActorProfileScreen extends StatefulWidget {
  final AppController ctrl;
  final ActorProfileResult? initialProfile;
  const ActorProfileScreen({super.key, required this.ctrl, this.initialProfile});

  @override
  State<ActorProfileScreen> createState() => _ActorProfileScreenState();
}

class _ActorProfileScreenState extends State<ActorProfileScreen> {
  ActorProfileResult? _retainedProfile;

  @override
  void initState() {
    super.initState();
    _retainedProfile = widget.ctrl.inspectingActor ?? widget.initialProfile;
  }

  @override
  void didUpdateWidget(covariant ActorProfileScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    final live = widget.ctrl.inspectingActor ?? widget.initialProfile;
    if (live != null) _retainedProfile = live;
  }

  @override
  Widget build(BuildContext context) {
    final c = context.idj;
    final ctrl = widget.ctrl;
    final liveProfile = ctrl.inspectingActor;
    if (liveProfile != null) _retainedProfile = liveProfile;
    final profile = liveProfile ?? widget.initialProfile ?? _retainedProfile;
    if (profile == null) return const SizedBox.shrink();
    final actor = profile.actor;

    return Container(
      color: c.bg,
      child: LayoutBuilder(
        builder: (context, box) {
          final cols = box.maxWidth >= 1360 ? 6 : (box.maxWidth >= 1040 ? 5 : 4);
          return CustomScrollView(
            slivers: [
              SliverToBoxAdapter(
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(92, 64, 36, 20),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          YMControlSurface(
                            radius: 999,
                            height: 36,
                            padding: const EdgeInsets.symmetric(horizontal: 14),
                            onTap: ctrl.closeOverlays,
                            child: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Icon(Icons.arrow_back_rounded, size: 16, color: c.text),
                                const SizedBox(width: 6),
                                Text(
                                  '返回',
                                  style: TextStyle(color: c.text, fontSize: 13, fontWeight: FontWeight.w600),
                                ),
                              ],
                            ),
                          ),
                          const SizedBox(width: 12),
                          if (ctrl.loadingActor) const YMCrayonWave(active: true, width: 20, height: 10),
                        ],
                      ),
                      const SizedBox(height: 24),
                      Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Container(
                            width: 108,
                            height: 108,
                            decoration: BoxDecoration(
                              shape: BoxShape.circle,
                              border: Border.all(color: c.accent.withValues(alpha: 0.7), width: 2.5),
                            ),
                            child: ClipOval(
                              child: actor.avatar.isNotEmpty
                                  ? Image.network(
                                      actor.avatar,
                                      fit: BoxFit.cover,
                                      errorBuilder: (_, _, _) => _AvatarInitial(actor.name),
                                    )
                                  : _AvatarInitial(actor.name),
                            ),
                          ),
                          const SizedBox(width: 24),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  actor.name,
                                  style: TextStyle(color: c.text, fontSize: 28, fontWeight: FontWeight.w800),
                                ),
                                if (actor.role.isNotEmpty) ...[
                                  const SizedBox(height: 4),
                                  Text(
                                    actor.role,
                                    style: TextStyle(color: c.accent, fontSize: 13.5, fontWeight: FontWeight.w600),
                                  ),
                                ],
                                if (ctrl.loadingActor && actor.intro.isEmpty)
                                  const YMActorBioSkeleton()
                                else if (actor.intro.isNotEmpty) ...[
                                  const SizedBox(height: 10),
                                  ConstrainedBox(
                                    constraints: const BoxConstraints(maxWidth: 720),
                                    child: Text(
                                      actor.intro,
                                      maxLines: 4,
                                      overflow: TextOverflow.ellipsis,
                                      style: TextStyle(color: c.secondary, fontSize: 13.5, height: 1.65),
                                    ),
                                  ),
                                ],
                                const SizedBox(height: 12),
                                Row(
                                  children: [
                                    YMControlSurface(
                                      radius: 999,
                                      focused: true,
                                      height: 34,
                                      padding: const EdgeInsets.symmetric(horizontal: 14),
                                      onTap: () {
                                        ctrl.closeOverlays();
                                        ctrl.openSearch(actor.name, pluginId: actor.pluginId);
                                      },
                                      child: Row(
                                        mainAxisSize: MainAxisSize.min,
                                        children: [
                                          Icon(Icons.search_rounded, size: 15, color: c.accent),
                                          const SizedBox(width: 6),
                                          Text(
                                            '搜索全站作品',
                                            style: TextStyle(
                                              color: c.accent,
                                              fontSize: 12.5,
                                              fontWeight: FontWeight.w700,
                                            ),
                                          ),
                                        ],
                                      ),
                                    ),
                                  ],
                                ),
                              ],
                            ),
                          ),
                        ],
                      ),
                      if (profile.related.isNotEmpty) ...[
                        const SizedBox(height: 24),
                        const YMDoodleSectionHeader(title: '常合作演员'),
                        const SizedBox(height: 12),
                        HorizontalWheelScrollView(
                          height: 86,
                          arrowTopOffset: 14,
                          child: Row(
                            children: List.generate(profile.related.length, (i) {
                              final r = profile.related[i];
                              return Padding(
                                padding: EdgeInsets.only(right: i < profile.related.length - 1 ? 14 : 0),
                                child: MouseRegion(
                                  cursor: SystemMouseCursors.click,
                                  child: Builder(
                                    builder: (chipCtx) => GestureDetector(
                                      onTap: () {
                                        IdjMotionOrigin.captureActor(
                                          chipCtx,
                                          borderRadius: 999.0,
                                          avatarUrl: r.avatar,
                                          name: r.name,
                                        );
                                        ctrl.openActorProfile(r.pluginId, r.id, fallbackName: r.name);
                                      },
                                      child: SizedBox(
                                        width: 68,
                                        child: Column(
                                          children: [
                                            ClipOval(
                                              child: r.avatar.isNotEmpty
                                                  ? Image.network(
                                                      r.avatar,
                                                      width: 52,
                                                      height: 52,
                                                      fit: BoxFit.cover,
                                                      errorBuilder: (_, _, _) => SizedBox(
                                                        width: 52,
                                                        height: 52,
                                                        child: _AvatarInitial(r.name),
                                                      ),
                                                    )
                                                  : SizedBox(width: 52, height: 52, child: _AvatarInitial(r.name)),
                                            ),
                                            const SizedBox(height: 5),
                                            Text(
                                              r.name,
                                              maxLines: 1,
                                              overflow: TextOverflow.ellipsis,
                                              style: TextStyle(color: c.text, fontSize: 11.5),
                                            ),
                                          ],
                                        ),
                                      ),
                                    ),
                                  ),
                                ),
                              );
                            }),
                          ),
                        ),
                      ],
                      const SizedBox(height: 26),
                      YMDoodleSectionHeader(title: '参演作品', note: '${profile.total} 部'),
                    ],
                  ),
                ),
              ),
              if (ctrl.loadingActor && profile.works.isEmpty)
                SliverToBoxAdapter(
                  child: YMPosterGridSkeleton(
                    columns: cols,
                    count: cols * 2,
                    aspectRatio: 0.59,
                    padding: const EdgeInsets.fromLTRB(92, 0, 36, 96),
                  ),
                )
              else if (profile.works.isEmpty)
                SliverToBoxAdapter(
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(92, 24, 36, 96),
                    child: YMDockSurface(
                      radius: 18,
                      padding: const EdgeInsets.all(22),
                      child: Row(
                        children: [
                          Icon(
                            ctrl.actorError != null ? Icons.error_outline : Icons.movie_filter_outlined,
                            color: ctrl.actorError != null ? c.danger : c.secondary,
                            size: 20,
                          ),
                          const SizedBox(width: 12),
                          Expanded(
                            child: Text(
                              ctrl.actorError != null
                                  ? '加载演员资料失败：${ctrl.actorError}'
                                  : '当前片源暂未收录「${actor.name}」的参演作品列表',
                              style: TextStyle(color: c.secondary, fontSize: 13.5),
                            ),
                          ),
                          YMControlSurface(
                            radius: 999,
                            focused: true,
                            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
                            onTap: () {
                              ctrl.closeOverlays();
                              ctrl.openSearch(actor.name);
                            },
                            child: Text(
                              '全站搜索「${actor.name}」',
                              style: TextStyle(color: c.accent, fontSize: 12.5, fontWeight: FontWeight.w700),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                )
              else
                SliverPadding(
                  padding: const EdgeInsets.fromLTRB(92, 0, 36, 96),
                  sliver: SliverGrid(
                    delegate: SliverChildBuilderDelegate(
                      (_, i) => MediaPosterCard(item: profile.works[i], onTap: () => ctrl.openDetail(profile.works[i])),
                      childCount: profile.works.length,
                    ),
                    gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                      crossAxisCount: cols,
                      crossAxisSpacing: 16,
                      mainAxisSpacing: 14,
                      childAspectRatio: 0.63,
                    ),
                  ),
                ),
            ],
          );
        },
      ),
    );
  }
}

/// Universal Plugin Login Modal supporting BOTH QR Login (`authQrStart`/`authQrPoll`)
/// AND Browser + Cookie Import Login for ANY plugin declaring `permissions.login: true`
/// (QQ Music, Kugou, NetEase, Qishui, Hongguo, Bilibili, etc.).
class QrLoginDialog extends StatefulWidget {
  final AppController ctrl;
  final String pluginId;
  final String pluginName;
  final bool? supportsQr;
  final String? loginUrl;

  const QrLoginDialog({
    super.key,
    required this.ctrl,
    required this.pluginId,
    required this.pluginName,
    this.supportsQr,
    this.loginUrl,
  });

  @override
  State<QrLoginDialog> createState() => _QrLoginDialogState();
}

class _QrLoginDialogState extends State<QrLoginDialog> {
  late bool _supportsQr;
  String? _loginUrl;
  int _mode = 0; // 0: 扫码登录, 1: 浏览器 + Cookie 登录
  QrLoginSession? _session;
  String _statusText = '正在生成登录二维码…';
  bool _loadingQr = false;
  bool _expired = false;
  String? _error;
  Timer? _pollTimer;

  final _cookieCtrl = TextEditingController();
  String? _cookieStatus;
  bool _cookieError = false;

  @override
  void initState() {
    super.initState();
    final pl = widget.ctrl.plugins.where((p) => p.id == widget.pluginId).firstOrNull;
    _supportsQr = widget.supportsQr ?? (pl?.supportsQrLogin ?? false);
    _loginUrl = widget.loginUrl ?? pl?.resolvedLoginUrl;
    _mode = _supportsQr ? 0 : 1;
    if (_supportsQr) {
      _start();
    }
  }

  Future<void> _start() async {
    _pollTimer?.cancel();
    setState(() {
      _loadingQr = true;
      _session = null;
      _error = null;
      _expired = false;
      _statusText = '正在生成登录二维码…';
    });
    try {
      final sess = await widget.ctrl.startQrLogin(widget.pluginId);
      if (!mounted) return;
      setState(() {
        _loadingQr = false;
        _session = sess;
        _statusText = '请使用「${widget.pluginName}」手机 App 扫一扫';
      });
      _pollTimer = Timer.periodic(const Duration(seconds: 2), (_) => _poll());
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _loadingQr = false;
        _error = e.toString();
      });
    }
  }

  Future<void> _poll() async {
    final s = _session;
    if (s == null || !mounted || _mode != 0) return;
    try {
      final res = await widget.ctrl.pollQrLogin(s);
      if (!mounted) return;
      final st = (res['status'] ?? '').toString();
      if (st == 'scanned') {
        setState(() => _statusText = '已扫码，请在手机上点击确认登录');
      } else if (st == 'confirmed') {
        _pollTimer?.cancel();
        widget.ctrl.showToast('${widget.pluginName} 登录成功，正在同步云端数据');
        Navigator.of(context).pop(true);
      } else if (st == 'expired') {
        _pollTimer?.cancel();
        setState(() {
          _expired = true;
          _statusText = '二维码已过期，请点击刷新';
        });
      }
    } catch (_) {}
  }

  Future<void> _importCookies() async {
    final raw = _cookieCtrl.text.trim();
    if (raw.isEmpty) {
      setState(() {
        _cookieError = true;
        _cookieStatus = '请先粘贴从浏览器复制的 Cookie 内容';
      });
      return;
    }
    setState(() {
      _cookieError = false;
      _cookieStatus = null;
    });
    try {
      final res = await widget.ctrl.importPluginCookies(widget.pluginId, url: _loginUrl ?? '', cookies: raw);
      if (!mounted) return;
      if (res['loggedIn'] == true) {
        final nick = (res['profile'] is Map ? res['profile']['nickname'] : null)?.toString() ?? '';
        widget.ctrl.showToast(
          nick.isNotEmpty ? '${widget.pluginName} 登录成功：$nick' : '${widget.pluginName} Cookie 已导入并登录',
        );
        Navigator.of(context).pop(true);
      } else {
        setState(() {
          _cookieError = true;
          _cookieStatus = (res['message'] ?? '未识别到有效登录状态，请确认粘贴了登录后的完整 Cookie').toString();
        });
      }
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _cookieError = true;
        _cookieStatus = '导入失败：$e';
      });
    }
  }

  @override
  void dispose() {
    _pollTimer?.cancel();
    _cookieCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final c = context.idj;
    return Dialog(
      backgroundColor: Colors.transparent,
      child: YMDockSurface(
        radius: 22,
        padding: const EdgeInsets.all(24),
        child: SizedBox(
          width: _mode == 1 ? 480 : 380,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  Icon(_mode == 0 ? Icons.qr_code_scanner_rounded : Icons.cookie_outlined, color: c.accent, size: 20),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      '${widget.pluginName} 账号登录',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(color: c.text, fontSize: 17, fontWeight: FontWeight.w800),
                    ),
                  ),
                  IconButton(
                    visualDensity: VisualDensity.compact,
                    onPressed: () => Navigator.of(context).pop(false),
                    icon: Icon(Icons.close_rounded, color: c.secondary, size: 20),
                  ),
                ],
              ),
              if (_supportsQr) ...[
                const SizedBox(height: 12),
                YMSegmentedTabs(
                  labels: const ['App 扫码登录', '浏览器 / Cookie 登录'],
                  selectedIndex: _mode,
                  onChanged: (i) {
                    setState(() => _mode = i);
                    if (i == 0 && _session == null && !_loadingQr) _start();
                  },
                ),
              ],
              const SizedBox(height: 16),
              if (_mode == 0) ...[
                Center(
                  child: Container(
                    width: 220,
                    height: 220,
                    padding: const EdgeInsets.all(14),
                    decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(16)),
                    alignment: Alignment.center,
                    child: _error != null
                        ? Text(
                            _error!,
                            textAlign: TextAlign.center,
                            style: TextStyle(color: c.danger, fontSize: 12.5),
                          )
                        : (_session == null || _loadingQr)
                        ? const YMQrCodeSkeleton()
                        : Opacity(opacity: _expired ? 0.25 : 1.0, child: _buildQrWidget(_session!)),
                  ),
                ),
                const SizedBox(height: 14),
                Text(
                  _statusText,
                  textAlign: TextAlign.center,
                  style: TextStyle(
                    color: _expired ? c.accentWarm : c.secondary,
                    fontSize: 13.5,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                const SizedBox(height: 14),
                Row(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    YMAsyncButton(
                      label: '刷新二维码',
                      loadingLabel: '获取中…',
                      icon: Icons.refresh_rounded,
                      focused: _expired || _error != null,
                      loading: _loadingQr,
                      onPressed: _start,
                    ),
                  ],
                ),
              ] else ...[
                Text(
                  _supportsQr
                      ? '如果扫码受限或更习惯网页登录，可直接在系统浏览器登录后复制 Cookie 粘贴到下方：'
                      : '该插件使用网页会话鉴权（如 QQ / 酷狗 / 网页账号）：先在系统浏览器完成登录，再复制 Cookie 粘贴到下方即可同步账号与云歌单。',
                  style: TextStyle(color: c.secondary, fontSize: 12.5, height: 1.55),
                ),
                if (_loginUrl != null && _loginUrl!.isNotEmpty) ...[
                  const SizedBox(height: 12),
                  Row(
                    children: [
                      YMAsyncButton(
                        label: '在浏览器打开登录页',
                        loadingLabel: '正在打开…',
                        icon: Icons.open_in_new_rounded,
                        focused: true,
                        onPressed: () async {
                          final ok = await openExternalUrl(_loginUrl!);
                          if (!ok) {
                            widget.ctrl.showToast('无法自动拉起浏览器，请手动访问：$_loginUrl');
                          }
                        },
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Text(
                          _loginUrl!,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: IdjFonts.monoStyle(color: c.tertiary, fontSize: 11),
                        ),
                      ),
                    ],
                  ),
                ],
                const SizedBox(height: 12),
                Container(
                  height: 118,
                  decoration: BoxDecoration(
                    color: c.surface,
                    borderRadius: BorderRadius.circular(14),
                    border: Border.all(color: c.hairline),
                  ),
                  padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                  child: TextField(
                    controller: _cookieCtrl,
                    maxLines: null,
                    expands: true,
                    style: IdjFonts.monoStyle(color: c.text, fontSize: 12, height: 1.4),
                    decoration: InputDecoration(
                      border: InputBorder.none,
                      hintText: '粘贴 Cookie（支持 F12 请求头 key1=val1; key2=val2 或 Cookie-Editor 导出的 JSON 数组）…',
                      hintStyle: TextStyle(color: c.tertiary, fontSize: 12),
                    ),
                  ),
                ),
                if (_cookieStatus != null) ...[
                  const SizedBox(height: 8),
                  Text(
                    _cookieStatus!,
                    style: TextStyle(
                      color: _cookieError ? c.danger : c.accent,
                      fontSize: 12,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ],
                const SizedBox(height: 14),
                Row(
                  children: [
                    Expanded(
                      child: Text(
                        '提示：移动端已登录也可通过 WebDAV / .idjbackup 备份直接同步到电脑端免登。',
                        style: TextStyle(color: c.tertiary, fontSize: 11),
                      ),
                    ),
                    const SizedBox(width: 12),
                    YMAsyncButton(
                      label: '验证并登录',
                      loadingLabel: '正在校验…',
                      icon: Icons.verified_user_outlined,
                      filled: true,
                      height: 36,
                      onPressed: _importCookies,
                    ),
                  ],
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildQrWidget(QrLoginSession s) {
    if (s.qrImageBase64 != null && s.qrImageBase64!.isNotEmpty) {
      try {
        final bytes = base64Decode(s.qrImageBase64!);
        return Image.memory(bytes, fit: BoxFit.contain);
      } catch (_) {}
    }
    if (s.qrUrl != null && s.qrUrl!.isNotEmpty) {
      return QrImageView(data: s.qrUrl!, version: QrVersions.auto, size: 192, backgroundColor: Colors.white);
    }
    return const Text('无有效二维码', style: TextStyle(color: Colors.black54));
  }
}

class _SwitchSourceCandidate {
  final String sourceName;
  final MediaItem item;
  final int tier;

  const _SwitchSourceCandidate({required this.sourceName, required this.item, required this.tier});
}

class _SwitchSourceDialog extends StatefulWidget {
  final AppController ctrl;
  final MediaDetail detail;

  const _SwitchSourceDialog({required this.ctrl, required this.detail});

  @override
  State<_SwitchSourceDialog> createState() => _SwitchSourceDialogState();
}

class _SwitchSourceDialogState extends State<_SwitchSourceDialog> {
  bool _loading = true;
  int _searchedCount = 0;
  int _totalSources = 0;
  List<_SwitchSourceCandidate> _candidates = const [];

  @override
  void initState() {
    super.initState();
    _runSearch();
  }

  int _matchTier(String itemTitle, String targetNorm) {
    if (targetNorm.isEmpty) return 2;
    final candNorm = SearchResultGrouper.normalizeTitle(itemTitle);
    if (candNorm == targetNorm) return 0;
    final minLen = candNorm.length < targetNorm.length ? candNorm.length : targetNorm.length;
    if (minLen >= 2 && (candNorm.contains(targetNorm) || targetNorm.contains(candNorm))) {
      return 1;
    }
    return 2;
  }

  Future<void> _runSearch() async {
    final ctrl = widget.ctrl;
    final q = widget.detail.title.trim();
    final targets = ctrl.switchableSourcesFor(widget.detail.pluginId);
    setState(() {
      _totalSources = targets.length;
      _searchedCount = 0;
      _loading = true;
    });
    if (q.isEmpty || targets.isEmpty || ctrl.core == null) {
      if (mounted) setState(() => _loading = false);
      return;
    }

    final targetNorm = SearchResultGrouper.normalizeTitle(q);
    final collected = <_SwitchSourceCandidate>[];
    final seen = <String>{};

    await Future.wait(
      targets.map((src) async {
        final srcId = src.$1;
        final srcLabel = ctrl.displaySourceName(src.$1, src.$2);
        try {
          final r =
              await ctrl.core!
                      .invoke('plugin.search', {'keyword': q, 'pluginId': srcId, 'page': 1})
                      .timeout(const Duration(seconds: 12))
                  as Map<String, dynamic>;
          final items = ((r['items'] as List?) ?? const [])
              .map((e) => MediaItem.fromJson(Map<String, dynamic>.from(e as Map)))
              .toList();
          for (final it in items) {
            if (it.sid != widget.detail.sid && seen.add(it.sid)) {
              collected.add(
                _SwitchSourceCandidate(sourceName: srcLabel, item: it, tier: _matchTier(it.title, targetNorm)),
              );
            }
          }
        } catch (_) {}
        if (!mounted) return;
        final sorted = List<_SwitchSourceCandidate>.from(collected)
          ..sort((a, b) {
            if (a.tier != b.tier) return a.tier.compareTo(b.tier);
            return (b.item.episodeCount ?? 0).compareTo(a.item.episodeCount ?? 0);
          });
        final exactOrSub = sorted.where((x) => x.tier <= 1).toList();
        setState(() {
          _searchedCount += 1;
          _candidates = (exactOrSub.isNotEmpty ? exactOrSub : sorted).take(24).toList();
        });
      }),
    );

    if (mounted) {
      setState(() => _loading = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = context.idj;
    final ctrl = widget.ctrl;
    final curSource = ctrl.sourceDisplayNameFor(widget.detail.pluginId);
    final curEps = widget.detail.totalEps;

    return Dialog(
      backgroundColor: Colors.transparent,
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 520, maxHeight: 600),
        child: YMDockSurface(
          radius: 22,
          padding: const EdgeInsets.fromLTRB(22, 18, 22, 18),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              Row(
                children: [
                  Icon(Icons.swap_horiz_rounded, color: c.accent, size: 20),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          '换源',
                          style: TextStyle(color: c.text, fontSize: 17, fontWeight: FontWeight.w800),
                        ),
                        Text(
                          _loading
                              ? '正在搜索其他片源（$_searchedCount/${_totalSources == 0 ? 1 : _totalSources}）…'
                              : '当前：$curSource · 找到 ${_candidates.length} 个候选片源',
                          style: TextStyle(color: c.secondary, fontSize: 12),
                        ),
                      ],
                    ),
                  ),
                  IconButton(
                    onPressed: () => Navigator.of(context).pop(),
                    icon: Icon(Icons.close_rounded, color: c.secondary, size: 18),
                    tooltip: '关闭',
                  ),
                ],
              ),
              const SizedBox(height: 12),
              Flexible(
                child: _loading && _candidates.isEmpty
                    ? Padding(
                        padding: const EdgeInsets.symmetric(vertical: 42),
                        child: Center(
                          child: Column(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              const YMCrayonWave(active: true, width: 28, height: 14),
                              const SizedBox(height: 12),
                              Text(
                                '正在并发搜索「${widget.detail.title}」…',
                                style: TextStyle(color: c.secondary, fontSize: 13),
                              ),
                            ],
                          ),
                        ),
                      )
                    : _candidates.isEmpty
                    ? Padding(
                        padding: const EdgeInsets.symmetric(vertical: 38),
                        child: Center(
                          child: Text(
                            '已搜索 $_totalSources 个已启用片源，未找到「${widget.detail.title}」的其他源',
                            textAlign: TextAlign.center,
                            style: TextStyle(color: c.secondary, fontSize: 13),
                          ),
                        ),
                      )
                    : ListView.separated(
                        shrinkWrap: true,
                        itemCount: _candidates.length,
                        separatorBuilder: (_, _) => const SizedBox(height: 8),
                        itemBuilder: (ctx, idx) {
                          final cand = _candidates[idx];
                          final item = cand.item;
                          final candEps = item.episodeCount ?? 0;
                          final extraEps = (curEps > 0 && candEps > curEps) ? (candEps - curEps) : 0;
                          final metaParts = <String>[
                            if (candEps > 0) '共 $candEps 集',
                            if (item.remarks.trim().isNotEmpty) item.remarks.trim(),
                          ];
                          return InkWell(
                            borderRadius: BorderRadius.circular(14),
                            onTap: () {
                              Navigator.of(context).pop();
                              ctrl.switchDetailSource(widget.detail, item);
                            },
                            child: Container(
                              padding: const EdgeInsets.all(10),
                              decoration: BoxDecoration(
                                color: c.surface,
                                borderRadius: BorderRadius.circular(14),
                                border: Border.all(color: c.hairline, width: 0.7),
                              ),
                              child: Row(
                                children: [
                                  ClipRRect(
                                    borderRadius: BorderRadius.circular(8),
                                    child: SizedBox(
                                      width: 48,
                                      height: 64,
                                      child: item.cover.isNotEmpty
                                          ? Image.network(
                                              item.cover,
                                              fit: BoxFit.cover,
                                              errorBuilder: (_, _, _) => Container(color: c.bg),
                                            )
                                          : Container(color: c.bg),
                                    ),
                                  ),
                                  const SizedBox(width: 12),
                                  Expanded(
                                    child: Column(
                                      crossAxisAlignment: CrossAxisAlignment.start,
                                      children: [
                                        Row(
                                          children: [
                                            Container(
                                              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                                              decoration: BoxDecoration(
                                                color: c.accent.withValues(alpha: 0.16),
                                                borderRadius: BorderRadius.circular(999),
                                              ),
                                              child: Text(
                                                cand.sourceName,
                                                style: TextStyle(
                                                  color: c.accent,
                                                  fontSize: 11,
                                                  fontWeight: FontWeight.w700,
                                                ),
                                              ),
                                            ),
                                            if (extraEps > 0) ...[
                                              const SizedBox(width: 6),
                                              Container(
                                                padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
                                                decoration: BoxDecoration(
                                                  color: c.accent,
                                                  borderRadius: BorderRadius.circular(999),
                                                ),
                                                child: Text(
                                                  '多 $extraEps 集',
                                                  style: TextStyle(
                                                    color: c.onAccent,
                                                    fontSize: 10.5,
                                                    fontWeight: FontWeight.w800,
                                                  ),
                                                ),
                                              ),
                                            ] else if (cand.tier == 0) ...[
                                              const SizedBox(width: 6),
                                              Text(
                                                '同名',
                                                style: TextStyle(
                                                  color: c.secondary,
                                                  fontSize: 11,
                                                  fontWeight: FontWeight.w600,
                                                ),
                                              ),
                                            ],
                                          ],
                                        ),
                                        const SizedBox(height: 5),
                                        Text(
                                          item.title,
                                          maxLines: 1,
                                          overflow: TextOverflow.ellipsis,
                                          style: TextStyle(color: c.text, fontSize: 14.5, fontWeight: FontWeight.w700),
                                        ),
                                        if (metaParts.isNotEmpty) ...[
                                          const SizedBox(height: 3),
                                          Text(
                                            metaParts.join(' · '),
                                            maxLines: 1,
                                            overflow: TextOverflow.ellipsis,
                                            style: TextStyle(color: c.secondary, fontSize: 12),
                                          ),
                                        ],
                                      ],
                                    ),
                                  ),
                                  Icon(Icons.chevron_right_rounded, color: c.tertiary, size: 18),
                                ],
                              ),
                            ),
                          );
                        },
                      ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
