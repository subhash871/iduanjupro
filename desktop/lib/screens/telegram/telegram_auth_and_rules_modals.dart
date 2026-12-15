part of '../telegram_screen.dart';

// ==================== 4. Pure-Rust MTProto (`TG API`) Login & Sensitive Content Modal ====================

class _TgAuthModal extends StatefulWidget {
  final AppController ctrl;
  const _TgAuthModal({required this.ctrl});

  @override
  State<_TgAuthModal> createState() => _TgAuthModalState();
}

class _TgAuthModalState extends State<_TgAuthModal> {
  final _apiIdCtrl = TextEditingController();
  final _apiHashCtrl = TextEditingController();
  final _socksCtrl = TextEditingController();
  final _phoneCtrl = TextEditingController();
  final _codeCtrl = TextEditingController();
  final _passCtrl = TextEditingController();
  bool _busy = false;
  String? _localErr;
  bool _editingCreds = false;

  @override
  void initState() {
    super.initState();
    final st = widget.ctrl.tgAuth;
    _apiIdCtrl.text = st.apiId;
    _socksCtrl.text = st.socksProxy;
  }

  @override
  void dispose() {
    _apiIdCtrl.dispose();
    _apiHashCtrl.dispose();
    _socksCtrl.dispose();
    _phoneCtrl.dispose();
    _codeCtrl.dispose();
    _passCtrl.dispose();
    super.dispose();
  }

  Future<void> _run(Future<String?> Function() action) async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _localErr = null;
    });
    final err = await action();
    if (!mounted) return;
    setState(() {
      _busy = false;
      _localErr = err;
    });
  }

  @override
  Widget build(BuildContext context) {
    final c = context.idj;
    final ctrl = widget.ctrl;
    final st = ctrl.tgAuth;
    final showCredForm = !st.hasCredentials || st.state == 'needsCredentials' || _editingCreds;

    return ColoredBox(
      color: Colors.black.withValues(alpha: 0.58),
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 520, maxHeight: 650),
          child: YMDockSurface(
            radius: 22,
            padding: const EdgeInsets.fromLTRB(24, 20, 24, 18),
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  // Header
                  Row(
                    children: [
                      Container(
                        width: 40,
                        height: 40,
                        decoration: BoxDecoration(
                          color: st.isReady ? c.ok.withValues(alpha: 0.16) : c.accentSoft,
                          shape: BoxShape.circle,
                        ),
                        child: Icon(
                          st.isReady ? Icons.verified_user_rounded : Icons.key_rounded,
                          color: st.isReady ? c.ok : c.accent,
                          size: 20,
                        ),
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              'TG API 原生直连 (MTProto)',
                              style: TextStyle(color: c.text, fontSize: 16.5, fontWeight: FontWeight.w800),
                            ),
                            const SizedBox(height: 2),
                            Text(
                              st.label.isEmpty ? st.state : st.label,
                              style: TextStyle(
                                color: st.isReady ? c.ok : c.secondary,
                                fontSize: 12.2,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                          ],
                        ),
                      ),
                      IconButton(
                        onPressed: () => ctrl.setTgAuthModalOpen(false),
                        icon: Icon(Icons.close_rounded, color: c.secondary, size: 20),
                      ),
                    ],
                  ),
                  const SizedBox(height: 12),
                  Text(
                    '纯 Rust 原生加密传输，应用不内置任何第三方凭据。使用你自己的 api_id / api_hash 登录后，即可在应用内直接原画播放超 20MB / 数 GB 大视频、浏览受限频道与私密群组。',
                    style: TextStyle(color: c.secondary, fontSize: 12.4, height: 1.48),
                  ),

                  if ((_localErr ?? st.error).trim().isNotEmpty) ...[
                    const SizedBox(height: 12),
                    Container(
                      padding: const EdgeInsets.all(11),
                      decoration: BoxDecoration(
                        color: c.danger.withValues(alpha: 0.12),
                        borderRadius: BorderRadius.circular(12),
                        border: Border.all(color: c.danger.withValues(alpha: 0.35)),
                      ),
                      child: SelectableText(
                        (_localErr ?? st.error).trim(),
                        style: TextStyle(color: c.danger, fontSize: 12.4),
                      ),
                    ),
                  ],

                  const SizedBox(height: 16),

                  // 1. Credentials Form
                  if (showCredForm) ...[
                    Row(
                      children: [
                        Text(
                          '1. 填写 API 凭据与 SOCKS5 代理',
                          style: TextStyle(color: c.text, fontSize: 13.5, fontWeight: FontWeight.w700),
                        ),
                        const Spacer(),
                        GestureDetector(
                          onTap: () => ctrl.openExternalUrl(Uri.https('my.telegram.org', '/apps').toString()),
                          child: MouseRegion(
                            cursor: SystemMouseCursors.click,
                            child: Text(
                              '前往 my.telegram.org 申请 ↗',
                              style: TextStyle(color: c.accent, fontSize: 12, fontWeight: FontWeight.w700),
                            ),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 10),
                    YMTextField(controller: _apiIdCtrl, placeholder: 'api_id（纯数字，例如 12345678）', mono: true),
                    const SizedBox(height: 8),
                    YMTextField(
                      controller: _apiHashCtrl,
                      placeholder: st.hasCredentials ? 'api_hash（32 位十六进制，重填后保存）' : 'api_hash（32 位十六进制字符串）',
                      mono: true,
                      obscureText: true,
                    ),
                    const SizedBox(height: 8),
                    YMTextField(
                      controller: _socksCtrl,
                      placeholder: 'SOCKS5 代理（可选，如 127.0.0.1:7890；留空自动检测本地代理）',
                      mono: true,
                    ),
                    const SizedBox(height: 8),
                    Wrap(
                      spacing: 6,
                      runSpacing: 6,
                      children: [
                        for (final preset in const [
                          ('自动/直连', ''),
                          ('Clash 7890', 'socks5://127.0.0.1:7890'),
                          ('Clash Verge 7897', 'socks5://127.0.0.1:7897'),
                          ('v2rayN 10808', 'socks5://127.0.0.1:10808'),
                        ])
                          YMControlSurface(
                            radius: 999,
                            height: 26,
                            focused: _socksCtrl.text.trim() == preset.$2,
                            padding: const EdgeInsets.symmetric(horizontal: 10),
                            onTap: () => setState(() => _socksCtrl.text = preset.$2),
                            child: Center(
                              widthFactor: 1,
                              child: Text(preset.$1, style: TextStyle(color: c.secondary, fontSize: 11.2)),
                            ),
                          ),
                      ],
                    ),
                    const SizedBox(height: 14),
                    Row(
                      children: [
                        if (_editingCreds) ...[
                          Expanded(
                            child: OutlinedButton(
                              onPressed: _busy ? null : () => setState(() => _editingCreds = false),
                              child: const Text('取消'),
                            ),
                          ),
                          const SizedBox(width: 10),
                        ],
                        Expanded(
                          flex: 2,
                          child: FilledButton(
                            style: FilledButton.styleFrom(backgroundColor: c.accent, foregroundColor: c.onAccent),
                            onPressed: _busy
                                ? null
                                : () => _run(() async {
                                    final err = await ctrl.saveTelegramCredentials(
                                      apiId: _apiIdCtrl.text,
                                      apiHash: _apiHashCtrl.text,
                                      socksProxy: _socksCtrl.text,
                                    );
                                    if (err != null) return err;
                                    _editingCreds = false;
                                    return ctrl.startTelegramAuth();
                                  }),
                            child: Text(
                              _busy ? '正在连接…' : '保存凭据并启动连接',
                              style: const TextStyle(fontWeight: FontWeight.w700),
                            ),
                          ),
                        ),
                      ],
                    ),
                  ] else ...[
                    // Saved creds summary bar
                    Container(
                      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
                      decoration: BoxDecoration(
                        color: c.bg.withValues(alpha: 0.55),
                        borderRadius: BorderRadius.circular(12),
                        border: Border.all(color: c.hairline),
                      ),
                      child: Row(
                        children: [
                          Expanded(
                            child: Text(
                              'api_id: ${st.apiId}${st.socksProxy.isNotEmpty ? " · 代理 ${st.socksProxy}" : ""}',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: IdjFonts.monoStyle(color: c.secondary, fontSize: 11.8),
                            ),
                          ),
                          GestureDetector(
                            onTap: _busy ? null : () => setState(() => _editingCreds = true),
                            child: MouseRegion(
                              cursor: SystemMouseCursors.click,
                              child: Text(
                                '修改凭据/代理',
                                style: TextStyle(color: c.accent, fontSize: 12, fontWeight: FontWeight.w700),
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(height: 14),

                    // State-specific step UI
                    if (st.state == 'closed') ...[
                      FilledButton(
                        style: FilledButton.styleFrom(backgroundColor: c.accent, foregroundColor: c.onAccent),
                        onPressed: _busy ? null : () => _run(ctrl.startTelegramAuth),
                        child: Text(
                          _busy ? '正在连接…' : '启动 TG API 连接',
                          style: const TextStyle(fontWeight: FontWeight.w700),
                        ),
                      ),
                    ] else if (st.state == 'starting') ...[
                      Padding(
                        padding: const EdgeInsets.symmetric(vertical: 14),
                        child: Row(
                          mainAxisAlignment: MainAxisAlignment.center,
                          children: [
                            SizedBox(
                              width: 18,
                              height: 18,
                              child: CircularProgressIndicator(strokeWidth: 2, color: c.accent),
                            ),
                            const SizedBox(width: 10),
                            Text('正在握手 Telegram 数据中心…', style: TextStyle(color: c.secondary, fontSize: 13)),
                          ],
                        ),
                      ),
                    ] else if (st.state == 'waitPhone') ...[
                      Text(
                        '输入手机号（带国际区号，如 +86138...）',
                        style: TextStyle(color: c.text, fontSize: 13, fontWeight: FontWeight.w700),
                      ),
                      const SizedBox(height: 8),
                      YMTextField(
                        controller: _phoneCtrl,
                        placeholder: '+86 13800138000',
                        mono: true,
                        onSubmitted: (_) => _run(() => ctrl.sendTelegramPhone(_phoneCtrl.text)),
                      ),
                      const SizedBox(height: 12),
                      FilledButton(
                        style: FilledButton.styleFrom(backgroundColor: c.accent, foregroundColor: c.onAccent),
                        onPressed: _busy ? null : () => _run(() => ctrl.sendTelegramPhone(_phoneCtrl.text)),
                        child: Text(_busy ? '发送中…' : '发送登录验证码', style: const TextStyle(fontWeight: FontWeight.w700)),
                      ),
                    ] else if (st.state == 'waitCode') ...[
                      Text(
                        '输入 Telegram 客户端或短信收到的验证码${st.hint.isNotEmpty ? "（${st.hint}）" : ""}',
                        style: TextStyle(color: c.text, fontSize: 13, fontWeight: FontWeight.w700),
                      ),
                      const SizedBox(height: 8),
                      YMTextField(
                        controller: _codeCtrl,
                        placeholder: '5 位数字验证码',
                        mono: true,
                        onSubmitted: (_) => _run(() => ctrl.sendTelegramCode(_codeCtrl.text)),
                      ),
                      const SizedBox(height: 12),
                      FilledButton(
                        style: FilledButton.styleFrom(backgroundColor: c.accent, foregroundColor: c.onAccent),
                        onPressed: _busy ? null : () => _run(() => ctrl.sendTelegramCode(_codeCtrl.text)),
                        child: Text(_busy ? '验证中…' : '提交验证码', style: const TextStyle(fontWeight: FontWeight.w700)),
                      ),
                    ] else if (st.state == 'waitPassword') ...[
                      Text(
                        '输入两步验证密码${st.hint.isNotEmpty ? "（提示：${st.hint}）" : ""}',
                        style: TextStyle(color: c.text, fontSize: 13, fontWeight: FontWeight.w700),
                      ),
                      const SizedBox(height: 8),
                      YMTextField(
                        controller: _passCtrl,
                        placeholder: '两步验证云密码',
                        obscureText: true,
                        onSubmitted: (_) => _run(() => ctrl.sendTelegramPassword(_passCtrl.text)),
                      ),
                      const SizedBox(height: 12),
                      FilledButton(
                        style: FilledButton.styleFrom(backgroundColor: c.accent, foregroundColor: c.onAccent),
                        onPressed: _busy ? null : () => _run(() => ctrl.sendTelegramPassword(_passCtrl.text)),
                        child: Text(_busy ? '验证中…' : '验证并完成登录', style: const TextStyle(fontWeight: FontWeight.w700)),
                      ),
                    ] else if (st.isReady) ...[
                      // Sensitive Content Switch (Point 4)
                      Container(
                        padding: const EdgeInsets.all(14),
                        decoration: BoxDecoration(
                          color: c.bg.withValues(alpha: 0.55),
                          borderRadius: BorderRadius.circular(14),
                          border: Border.all(color: c.hairline),
                        ),
                        child: Row(
                          children: [
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    '显示敏感内容（解锁 18+ 受限频道）',
                                    style: TextStyle(color: c.text, fontSize: 13.5, fontWeight: FontWeight.w700),
                                  ),
                                  const SizedBox(height: 3),
                                  Text(
                                    st.sensitiveCanChange
                                        ? '开启后可直接浏览被 Telegram 标记敏感限制的频道'
                                        : (st.sensitiveEnabled
                                              ? '当前账号已开启敏感内容显示'
                                              : '当前账号受号码归属地限制无法通过 API 修改，请先在 Telegram 官方桌面版或网页版「设置 → 隐私与安全 → 敏感内容」开启'),
                                    style: TextStyle(color: c.secondary, fontSize: 11.8, height: 1.4),
                                  ),
                                ],
                              ),
                            ),
                            const SizedBox(width: 12),
                            Opacity(
                              opacity: st.sensitiveCanChange && !_busy ? 1.0 : 0.45,
                              child: IgnorePointer(
                                ignoring: !st.sensitiveCanChange || _busy,
                                child: YMToggleSwitch(
                                  value: st.sensitiveEnabled,
                                  onChanged: (v) => _run(() => ctrl.setTelegramSensitiveContent(v)),
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(height: 14),
                      Row(
                        children: [
                          Expanded(
                            child: OutlinedButton(
                              onPressed: _busy ? null : () => _run(ctrl.logoutTelegram),
                              child: Text('退出账号', style: TextStyle(color: c.danger)),
                            ),
                          ),
                          const SizedBox(width: 10),
                          Expanded(
                            child: FilledButton(
                              style: FilledButton.styleFrom(backgroundColor: c.accent, foregroundColor: c.onAccent),
                              onPressed: () => ctrl.setTgAuthModalOpen(false),
                              child: const Text('完成', style: TextStyle(fontWeight: FontWeight.w700)),
                            ),
                          ),
                        ],
                      ),
                    ],

                    if (!st.isReady) ...[
                      const SizedBox(height: 10),
                      Row(
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          TextButton(
                            onPressed: _busy ? null : () => _run(ctrl.resetTelegramSession),
                            child: Text('重置本地会话', style: TextStyle(color: c.secondary, fontSize: 12)),
                          ),
                          Text('·', style: TextStyle(color: c.tertiary)),
                          TextButton(
                            onPressed: _busy ? null : () => _run(ctrl.clearTelegramCredentials),
                            child: Text('清除凭据', style: TextStyle(color: c.danger, fontSize: 12)),
                          ),
                        ],
                      ),
                    ],
                  ],
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

// ==================== 5. Channel Management & Ad-Block Rules Modal ====================

class _TgManageAndRulesModal extends StatefulWidget {
  final AppController ctrl;
  const _TgManageAndRulesModal({required this.ctrl});

  @override
  State<_TgManageAndRulesModal> createState() => _TgManageAndRulesModalState();
}

class _TgManageAndRulesModalState extends State<_TgManageAndRulesModal> {
  int _tab = 0; // 0: 广告屏蔽与镜像, 1: 已订阅频道管理
  String _ruleKind = 'keyword';
  final _rulePatternCtrl = TextEditingController();
  final _ruleChannelCtrl = TextEditingController();
  final _baseUrlCtrl = TextEditingController();

  @override
  void initState() {
    super.initState();
    _baseUrlCtrl.text = widget.ctrl.tgBaseUrl;
  }

  @override
  void dispose() {
    _rulePatternCtrl.dispose();
    _ruleChannelCtrl.dispose();
    _baseUrlCtrl.dispose();
    super.dispose();
  }

  Future<void> _addRule() async {
    final pat = _rulePatternCtrl.text.trim();
    if (pat.isEmpty) return;
    final err = await widget.ctrl.addTelegramRule(kind: _ruleKind, pattern: pat, channel: _ruleChannelCtrl.text.trim());
    if (!mounted) return;
    if (err != null) {
      widget.ctrl.showToast(err);
    } else {
      _rulePatternCtrl.clear();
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
          constraints: const BoxConstraints(maxWidth: 620, maxHeight: 620),
          child: YMDockSurface(
            radius: 22,
            padding: const EdgeInsets.fromLTRB(22, 18, 22, 16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  children: [
                    Icon(Icons.shield_outlined, color: c.accent, size: 21),
                    const SizedBox(width: 9),
                    Text(
                      'Telegram 频道与广告过滤设置',
                      style: TextStyle(color: c.text, fontSize: 16.5, fontWeight: FontWeight.w800),
                    ),
                    const Spacer(),
                    IconButton(
                      onPressed: () => ctrl.setTgManageModalOpen(false),
                      icon: Icon(Icons.close_rounded, color: c.secondary, size: 20),
                    ),
                  ],
                ),
                const SizedBox(height: 10),
                YMSegmentedTabs(
                  labels: ['广告过滤与镜像 (${ctrl.tgRules.length})', '已订阅频道 (${ctrl.tgChannels.length})'],
                  selectedIndex: _tab,
                  onChanged: (i) => setState(() => _tab = i),
                ),
                const SizedBox(height: 14),
                Expanded(child: _tab == 0 ? _buildRulesAndMirrorTab(c, ctrl) : _buildChannelsManageTab(c, ctrl)),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildRulesAndMirrorTab(IdjColors c, AppController ctrl) {
    return ListView(
      children: [
        Row(
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    '命中广告时的处理方式',
                    style: TextStyle(color: c.text, fontSize: 13.5, fontWeight: FontWeight.w700),
                  ),
                  Text('折叠模式保留一行提示可手动展开；隐藏模式直接从列表剔除', style: TextStyle(color: c.secondary, fontSize: 11.8)),
                ],
              ),
            ),
            const SizedBox(width: 12),
            YMSegmentedTabs(
              labels: const ['折叠提示', '直接隐藏'],
              selectedIndex: ctrl.tgFilterMode == 'hide' ? 1 : 0,
              height: 30,
              onChanged: (i) => ctrl.updateTelegramFilterConfig(filterMode: i == 1 ? 'hide' : 'fold'),
            ),
          ],
        ),
        const SizedBox(height: 12),
        Row(
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    '智能启发式博彩/引流广告识别',
                    style: TextStyle(color: c.text, fontSize: 13.5, fontWeight: FontWeight.w700),
                  ),
                  Text('自动拦截高频博彩、USDT 返佣与外部推广按钮（不误杀频道自身取片机器人）', style: TextStyle(color: c.secondary, fontSize: 11.8)),
                ],
              ),
            ),
            const SizedBox(width: 12),
            YMToggleSwitch(
              value: ctrl.tgHeuristics,
              onChanged: (v) => ctrl.updateTelegramFilterConfig(heuristics: v),
            ),
          ],
        ),
        const SizedBox(height: 14),
        Text(
          '网页预览镜像域名（未登录 TG API 时使用）',
          style: TextStyle(color: c.text, fontSize: 13.2, fontWeight: FontWeight.w700),
        ),
        const SizedBox(height: 6),
        Row(
          children: [
            Expanded(
              child: YMTextField(controller: _baseUrlCtrl, placeholder: '默认官方 t.me 域名或自建反代 HTTPS 地址', mono: true),
            ),
            const SizedBox(width: 8),
            YMAsyncButton(
              label: '保存',
              loadingLabel: '保存中…',
              height: 38,
              onPressed: () async {
                final err = await ctrl.updateTelegramFilterConfig(baseUrl: _baseUrlCtrl.text.trim());
                if (err != null) {
                  ctrl.showToast(err);
                } else {
                  ctrl.showToast('已更新网页预览域名');
                }
              },
            ),
          ],
        ),
        const SizedBox(height: 18),
        Text(
          '添加自定义屏蔽规则',
          style: TextStyle(color: c.text, fontSize: 13.2, fontWeight: FontWeight.w700),
        ),
        const SizedBox(height: 8),
        YMSegmentedTabs(
          labels: const ['关键词', '正则表达式', '外链域名'],
          selectedIndex: _ruleKind == 'regex' ? 1 : (_ruleKind == 'domain' ? 2 : 0),
          height: 30,
          onChanged: (i) => setState(() {
            _ruleKind = i == 1 ? 'regex' : (i == 2 ? 'domain' : 'keyword');
          }),
        ),
        const SizedBox(height: 8),
        Row(
          children: [
            Expanded(
              flex: 3,
              child: YMTextField(
                controller: _rulePatternCtrl,
                placeholder: _ruleKind == 'domain'
                    ? '例如 *.spam.com'
                    : (_ruleKind == 'regex' ? r'例如 商务合作\s*@\w+' : '输入屏蔽词…'),
                mono: _ruleKind != 'keyword',
                onSubmitted: (_) => _addRule(),
              ),
            ),
            const SizedBox(width: 8),
            Expanded(
              flex: 2,
              child: YMTextField(
                controller: _ruleChannelCtrl,
                placeholder: '限定 @频道（留空全局）',
                mono: true,
                onSubmitted: (_) => _addRule(),
              ),
            ),
            const SizedBox(width: 8),
            YMAsyncButton(label: '添加', loadingLabel: '…', filled: true, height: 40, onPressed: _addRule),
          ],
        ),
        const SizedBox(height: 14),
        for (final r in ctrl.tgRules)
          Container(
            margin: const EdgeInsets.only(bottom: 7),
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
            decoration: BoxDecoration(
              color: c.bg.withValues(alpha: 0.5),
              borderRadius: BorderRadius.circular(11),
              border: Border.all(color: c.hairline),
            ),
            child: Row(
              children: [
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                  decoration: BoxDecoration(color: c.accentSoft, borderRadius: BorderRadius.circular(6)),
                  child: Text(
                    r.kindLabel,
                    style: TextStyle(color: c.accent, fontSize: 10.5, fontWeight: FontWeight.w700),
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    r.channel != null ? '${r.pattern}  (@${r.channel})' : r.pattern,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: IdjFonts.monoStyle(color: c.text, fontSize: 12.2),
                  ),
                ),
                YMToggleSwitch(value: r.enabled, onChanged: (v) => ctrl.toggleTelegramRule(r.id, v)),
                const SizedBox(width: 6),
                IconButton(
                  visualDensity: VisualDensity.compact,
                  onPressed: () => ctrl.removeTelegramRule(r.id),
                  icon: Icon(Icons.delete_outline_rounded, size: 17, color: c.danger),
                ),
              ],
            ),
          ),
      ],
    );
  }

  Widget _buildChannelsManageTab(IdjColors c, AppController ctrl) {
    if (ctrl.tgChannels.isEmpty) {
      return Center(
        child: Text('暂未订阅任何公开频道', style: TextStyle(color: c.secondary, fontSize: 13)),
      );
    }
    return ListView.separated(
      itemCount: ctrl.tgChannels.length,
      separatorBuilder: (_, _) => const SizedBox(height: 8),
      itemBuilder: (_, idx) {
        final ch = ctrl.tgChannels[idx];
        return Container(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
          decoration: BoxDecoration(
            color: c.bg.withValues(alpha: 0.55),
            borderRadius: BorderRadius.circular(12),
            border: Border.all(color: c.hairline),
          ),
          child: Row(
            children: [
              _TgAvatar(url: ch.avatar, label: ch.displayName, size: 36),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      ch.displayName,
                      style: TextStyle(color: c.text, fontSize: 13.5, fontWeight: FontWeight.w700),
                    ),
                    Text(
                      '@${ch.username}${ch.subscribers.isNotEmpty ? " · ${ch.subscribers}" : ""}',
                      style: TextStyle(color: c.secondary, fontSize: 11.5),
                    ),
                  ],
                ),
              ),
              YMControlSurface(
                radius: 999,
                height: 26,
                focused: ch.adBlock,
                padding: const EdgeInsets.symmetric(horizontal: 9),
                onTap: () => ctrl.updateTelegramChannel(ch.username, adBlock: !ch.adBlock),
                child: Center(
                  child: Text(
                    ch.adBlock ? '拦广告:开' : '拦广告:关',
                    style: TextStyle(
                      color: ch.adBlock ? c.accent : c.secondary,
                      fontSize: 11,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
              ),
              const SizedBox(width: 6),
              YMControlSurface(
                radius: 999,
                height: 26,
                focused: ch.isAdult,
                padding: const EdgeInsets.symmetric(horizontal: 9),
                onTap: () => ctrl.updateTelegramChannel(ch.username, isAdult: !ch.isAdult),
                child: Center(
                  child: Text(
                    '18+',
                    style: TextStyle(
                      color: ch.isAdult ? c.favorite : c.tertiary,
                      fontSize: 11,
                      fontWeight: FontWeight.w800,
                    ),
                  ),
                ),
              ),
              const SizedBox(width: 6),
              IconButton(
                visualDensity: VisualDensity.compact,
                tooltip: '取消订阅',
                onPressed: () => ctrl.removeTelegramChannel(ch.username),
                icon: Icon(Icons.delete_outline_rounded, size: 18, color: c.danger),
              ),
            ],
          ),
        );
      },
    );
  }
}

class _TgSuggestRuleModal extends StatefulWidget {
  final AppController ctrl;
  final TgPost post;

  const _TgSuggestRuleModal({required this.ctrl, required this.post});

  @override
  State<_TgSuggestRuleModal> createState() => _TgSuggestRuleModalState();
}

class _TgSuggestRuleModalState extends State<_TgSuggestRuleModal> {
  List<TgRule> _suggestions = const [];
  final Set<int> _selected = {};
  bool _onlyThisChannel = false;
  final _customCtrl = TextEditingController();

  @override
  void initState() {
    super.initState();
    unawaited(_load());
  }

  Future<void> _load() async {
    final list = await widget.ctrl.suggestTelegramRules(widget.post);
    if (!mounted) return;
    setState(() {
      _suggestions = list;
      if (list.isNotEmpty) _selected.add(0);
    });
  }

  @override
  void dispose() {
    _customCtrl.dispose();
    super.dispose();
  }

  Future<void> _apply() async {
    final chan = _onlyThisChannel ? widget.post.channel : null;
    for (final idx in _selected) {
      if (idx >= 0 && idx < _suggestions.length) {
        final s = _suggestions[idx];
        await widget.ctrl.addTelegramRule(kind: s.kind, pattern: s.pattern, channel: chan);
      }
    }
    final custom = _customCtrl.text.trim();
    if (custom.isNotEmpty) {
      await widget.ctrl.addTelegramRule(kind: 'keyword', pattern: custom, channel: chan);
    }
    widget.ctrl.openTgSuggestRuleModal(null);
    widget.ctrl.showToast('已加入屏蔽规则');
  }

  @override
  Widget build(BuildContext context) {
    final c = context.idj;
    return ColoredBox(
      color: Colors.black.withValues(alpha: 0.56),
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 460),
          child: YMDockSurface(
            radius: 22,
            padding: const EdgeInsets.fromLTRB(22, 18, 22, 18),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  children: [
                    Icon(Icons.block_rounded, color: c.accent, size: 20),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        '从这条消息提取屏蔽规则',
                        style: TextStyle(color: c.text, fontSize: 16, fontWeight: FontWeight.w800),
                      ),
                    ),
                    IconButton(
                      onPressed: () => widget.ctrl.openTgSuggestRuleModal(null),
                      icon: Icon(Icons.close_rounded, color: c.secondary, size: 19),
                    ),
                  ],
                ),
                const SizedBox(height: 10),
                if (_suggestions.isNotEmpty) ...[
                  Wrap(
                    spacing: 7,
                    runSpacing: 7,
                    children: List.generate(_suggestions.length, (i) {
                      final s = _suggestions[i];
                      final on = _selected.contains(i);
                      return YMControlSurface(
                        radius: 999,
                        height: 28,
                        focused: on,
                        padding: const EdgeInsets.symmetric(horizontal: 11),
                        onTap: () => setState(() {
                          if (on) {
                            _selected.remove(i);
                          } else {
                            _selected.add(i);
                          }
                        }),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Text(
                              '${s.kindLabel}: ${s.pattern}',
                              style: TextStyle(
                                color: on ? c.accent : c.text,
                                fontSize: 11.8,
                                fontWeight: on ? FontWeight.w700 : FontWeight.w500,
                              ),
                            ),
                          ],
                        ),
                      );
                    }),
                  ),
                  const SizedBox(height: 12),
                ],
                YMTextField(controller: _customCtrl, placeholder: '补充自定义屏蔽关键词（可选）…'),
                if (widget.post.channel.isNotEmpty) ...[
                  const SizedBox(height: 10),
                  Row(
                    children: [
                      Expanded(
                        child: Text(
                          '仅对 @${widget.post.channel} 生效',
                          style: TextStyle(color: c.secondary, fontSize: 12.5),
                        ),
                      ),
                      YMToggleSwitch(value: _onlyThisChannel, onChanged: (v) => setState(() => _onlyThisChannel = v)),
                    ],
                  ),
                ],
                const SizedBox(height: 16),
                FilledButton(
                  style: FilledButton.styleFrom(backgroundColor: c.accent, foregroundColor: c.onAccent),
                  onPressed: _apply,
                  child: const Text('加入屏蔽', style: TextStyle(fontWeight: FontWeight.w700)),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
