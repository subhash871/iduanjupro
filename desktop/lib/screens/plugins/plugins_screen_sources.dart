part of '../plugins_screen.dart';

extension _PluginsScreenSourcesExt on _PluginsScreenState {
  Widget _buildBatchDockBar(IdjColors c, AppController ctrl) {
    final filteredIds = _filteredPlugins(ctrl).map((e) => e.id).toSet();
    final allFilteredSelected = filteredIds.isNotEmpty && filteredIds.every(_selectedIds.contains);
    final count = _selectedIds.length;

    return YMDockSurface(
      radius: 999,
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            '已选 $count 个',
            style: TextStyle(
              color: c.text,
              fontSize: 13,
              fontWeight: FontWeight.w800,
              fontFamily: IdjFonts.mono,
              fontFamilyFallback: IdjFonts.monoFallback,
            ),
          ),
          const SizedBox(width: 10),
          YMAsyncButton(
            label: allFilteredSelected ? '取消全选' : '全选当前 (${filteredIds.length})',
            height: 30,
            padding: const EdgeInsets.symmetric(horizontal: 10),
            onPressed: () async {
              _rebuild(() {
                if (allFilteredSelected) {
                  _selectedIds.removeAll(filteredIds);
                } else {
                  _selectedIds.addAll(filteredIds);
                }
              });
            },
          ),
          const SizedBox(width: 8),
          YMAsyncButton(
            label: '批量启用',
            focused: count > 0,
            height: 30,
            padding: const EdgeInsets.symmetric(horizontal: 11),
            onPressed: count == 0
                ? null
                : () async {
                    final ids = Set<String>.from(_selectedIds);
                    await ctrl.togglePluginsBatch(ids, true);
                    if (mounted) _rebuild(() => _selectedIds.clear());
                  },
          ),
          const SizedBox(width: 6),
          YMAsyncButton(
            label: '批量停用',
            height: 30,
            padding: const EdgeInsets.symmetric(horizontal: 11),
            onPressed: count == 0
                ? null
                : () async {
                    final ids = Set<String>.from(_selectedIds);
                    await ctrl.togglePluginsBatch(ids, false);
                    if (mounted) _rebuild(() => _selectedIds.clear());
                  },
          ),
          const SizedBox(width: 6),
          MouseRegion(
            cursor: count > 0 ? SystemMouseCursors.click : SystemMouseCursors.basic,
            child: GestureDetector(
              onTap: count == 0
                  ? null
                  : () async {
                      final ids = Set<String>.from(_selectedIds);
                      final ok = await _confirmDangerDialog(
                        c: c,
                        title: '批量卸载 ${ids.length} 个插件？',
                        message: '此操作会移除所选插件包及其本地缓存/登录态，可随时重新安装。',
                      );
                      if (!ok) return;
                      await ctrl.removePluginsBatch(ids);
                      if (mounted) {
                        _rebuild(() {
                          _selectedIds.clear();
                          _batchMode = false;
                        });
                      }
                    },
              child: Container(
                height: 30,
                padding: const EdgeInsets.symmetric(horizontal: 12),
                alignment: Alignment.center,
                decoration: BoxDecoration(
                  color: count > 0 ? c.danger.withValues(alpha: 0.16) : c.elevated,
                  borderRadius: BorderRadius.circular(999),
                  border: Border.all(color: count > 0 ? c.danger.withValues(alpha: 0.5) : c.hairline),
                ),
                child: Text(
                  '批量卸载',
                  style: TextStyle(color: count > 0 ? c.danger : c.tertiary, fontSize: 12, fontWeight: FontWeight.w700),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildSubscriptionsMode(IdjColors c, AppController ctrl) {
    final q = _subSearch.trim().toLowerCase();
    final filtered = ctrl.subscriptions.where((s) {
      if (q.isEmpty) return true;
      return '${s.name} ${s.url}'.toLowerCase().contains(q);
    }).toList();

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            SizedBox(
              width: 300,
              height: 36,
              child: YMTextField(
                controller: _subSearchCtrl,
                placeholder: '搜索订阅名称或 URL…',
                leadingIcon: Icons.search_rounded,
                onChanged: (v) => _rebuild(() => _subSearch = v),
              ),
            ),
            if (_subSearch.isNotEmpty) ...[
              const SizedBox(width: 6),
              YMAsyncIconButton(
                icon: Icons.close_rounded,
                tooltip: '清空搜索',
                onPressed: () async {
                  _subSearchCtrl.clear();
                  _rebuild(() => _subSearch = '');
                },
              ),
            ],
            const Spacer(),
            Text('共 ${filtered.length} 个订阅 · 刷新会自动同步并更新对应插件包', style: TextStyle(color: c.tertiary, fontSize: 12)),
            const SizedBox(width: 10),
            YMAsyncButton(
              label: '添加订阅',
              icon: Icons.add_rounded,
              filled: true,
              height: 32,
              padding: const EdgeInsets.symmetric(horizontal: 12),
              onPressed: () => _openAddPluginModal(initialTab: 0),
            ),
          ],
        ),
        const SizedBox(height: 12),
        Expanded(
          child: ctrl.subscriptions.isEmpty
              ? _buildEmptyCard(
                  c,
                  icon: Icons.rss_feed_rounded,
                  title: '还没有添加任何插件订阅源',
                  subtitle: '添加一个 HTTPS 订阅链接（subscription.json），即可统一拉取和检查多个插件的更新。',
                  actionLabel: '添加订阅地址',
                  onAction: () => _openAddPluginModal(initialTab: 0),
                )
              : filtered.isEmpty
              ? _buildEmptyCard(
                  c,
                  icon: Icons.search_off_rounded,
                  title: '没有匹配的订阅源',
                  subtitle: '请更换搜索关键词。',
                  actionLabel: '清空搜索',
                  onAction: () async {
                    _subSearchCtrl.clear();
                    _rebuild(() => _subSearch = '');
                  },
                )
              : ListView.separated(
                  padding: const EdgeInsets.only(bottom: 72),
                  itemCount: filtered.length,
                  separatorBuilder: (_, _) => const SizedBox(height: 8),
                  itemBuilder: (context, index) {
                    final sub = filtered[index];
                    return Container(
                      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
                      decoration: BoxDecoration(
                        color: c.surface,
                        borderRadius: BorderRadius.circular(14),
                        border: Border.all(color: c.hairline),
                      ),
                      child: Row(
                        children: [
                          Container(
                            width: 34,
                            height: 34,
                            decoration: BoxDecoration(color: c.accentSoft, borderRadius: BorderRadius.circular(10)),
                            child: Icon(Icons.rss_feed_rounded, color: c.accent, size: 18),
                          ),
                          const SizedBox(width: 12),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Row(
                                  children: [
                                    Flexible(
                                      child: Text(
                                        sub.name,
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: TextStyle(color: c.text, fontSize: 14, fontWeight: FontWeight.w800),
                                      ),
                                    ),
                                    const SizedBox(width: 8),
                                    _buildMiniTag(c, '${sub.pluginCount} 插件', color: c.accent),
                                    if (sub.cmsCount > 0) ...[
                                      const SizedBox(width: 6),
                                      _buildMiniTag(c, '${sub.cmsCount} 采集站', color: c.accentWarm),
                                    ],
                                    const SizedBox(width: 8),
                                    Text(
                                      '更新于 ${_formatRelativeTime(sub.updatedAtMs)}',
                                      style: TextStyle(color: c.tertiary, fontSize: 11),
                                    ),
                                  ],
                                ),
                                const SizedBox(height: 3),
                                Text(
                                  sub.url,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: IdjFonts.monoStyle(color: c.secondary, fontSize: 11.5),
                                ),
                              ],
                            ),
                          ),
                          const SizedBox(width: 10),
                          YMAsyncButton(
                            label: '同步',
                            icon: Icons.refresh_rounded,
                            height: 30,
                            padding: const EdgeInsets.symmetric(horizontal: 10),
                            onPressed: () => ctrl.refreshSubscription(sub.url),
                          ),
                          const SizedBox(width: 6),
                          YMAsyncIconButton(
                            icon: Icons.delete_outline_rounded,
                            tooltip: '移除订阅记录',
                            onPressed: () async {
                              final ok = await _confirmDangerDialog(
                                c: c,
                                title: '移除订阅「${sub.name}」？',
                                message: '仅删除该订阅记录，已安装的插件会保留在频道工作台中。',
                                confirmLabel: '确认移除',
                              );
                              if (ok) await ctrl.removeSubscription(sub.url);
                            },
                          ),
                        ],
                      ),
                    );
                  },
                ),
        ),
      ],
    );
  }

  Widget _buildMacCmsMode(IdjColors c, AppController ctrl) {
    final q = _cmsSearch.trim().toLowerCase();
    final filtered = ctrl.maccmsSites.where((s) {
      if (_cmsFilter == 'enabled' && !s.enabled) return false;
      if (_cmsFilter == 'disabled' && s.enabled) return false;
      if (_cmsFilter == 'adult' && !s.adult) return false;
      if (q.isNotEmpty) {
        if (!'${s.name} ${s.api}'.toLowerCase().contains(q)) return false;
      }
      return true;
    }).toList();

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            SizedBox(
              width: 280,
              height: 36,
              child: YMTextField(
                controller: _cmsSearchCtrl,
                placeholder: '搜索采集站名称或接口地址…',
                leadingIcon: Icons.search_rounded,
                onChanged: (v) => _rebuild(() => _cmsSearch = v),
              ),
            ),
            const SizedBox(width: 10),
            _buildFilterChip(
              c,
              label: '全部 ${ctrl.maccmsSites.length}',
              active: _cmsFilter == 'all',
              onTap: () => _rebuild(() => _cmsFilter = 'all'),
            ),
            const SizedBox(width: 6),
            _buildFilterChip(
              c,
              label: '已启用',
              active: _cmsFilter == 'enabled',
              accent: c.ok,
              onTap: () => _rebuild(() => _cmsFilter = 'enabled'),
            ),
            const SizedBox(width: 6),
            _buildFilterChip(
              c,
              label: '已停用',
              active: _cmsFilter == 'disabled',
              onTap: () => _rebuild(() => _cmsFilter = 'disabled'),
            ),
            if (ctrl.maccmsSites.any((s) => s.adult)) ...[
              const SizedBox(width: 6),
              _buildFilterChip(
                c,
                label: '18+',
                active: _cmsFilter == 'adult',
                accent: c.danger,
                onTap: () => _rebuild(() => _cmsFilter = 'adult'),
              ),
            ],
            const Spacer(),
            YMAsyncButton(
              label: ctrl.testingSourceSpeed ? '测速中…' : '一键测速',
              icon: Icons.bolt_rounded,
              height: 32,
              padding: const EdgeInsets.symmetric(horizontal: 11),
              onPressed: ctrl.testingSourceSpeed ? null : ctrl.runSourcesSpeedTest,
            ),
            if (ctrl.deadTestedSourceCount > 0) ...[
              const SizedBox(width: 6),
              YMAsyncButton(
                label: '停用失效 (${ctrl.deadTestedSourceCount})',
                icon: Icons.cleaning_services_rounded,
                height: 32,
                padding: const EdgeInsets.symmetric(horizontal: 11),
                onPressed: ctrl.disableDeadTestedSources,
              ),
            ],
            const SizedBox(width: 8),
            YMAsyncButton(
              label: '添加采集站',
              icon: Icons.add_rounded,
              filled: true,
              height: 32,
              padding: const EdgeInsets.symmetric(horizontal: 12),
              onPressed: () => _openAddPluginModal(initialTab: 2),
            ),
          ],
        ),
        const SizedBox(height: 12),
        Expanded(
          child: ctrl.maccmsSites.isEmpty
              ? _buildEmptyCard(
                  c,
                  icon: Icons.dns_rounded,
                  title: '暂未添加苹果 CMS 采集站',
                  subtitle: '点击右上角「添加采集站」填入公开 HTTPS 采集接口（?ac=list / ?ac=detail）即可聚合检索。',
                  actionLabel: '添加采集站',
                  onAction: () => _openAddPluginModal(initialTab: 2),
                )
              : filtered.isEmpty
              ? _buildEmptyCard(
                  c,
                  icon: Icons.filter_list_off_rounded,
                  title: '没有匹配的采集站',
                  subtitle: '请更换搜索关键词或重置筛选。',
                  actionLabel: '重置筛选',
                  onAction: () async {
                    _cmsSearchCtrl.clear();
                    _rebuild(() {
                      _cmsSearch = '';
                      _cmsFilter = 'all';
                    });
                  },
                )
              : ListView.separated(
                  padding: const EdgeInsets.only(bottom: 72),
                  itemCount: filtered.length,
                  separatorBuilder: (_, _) => const SizedBox(height: 8),
                  itemBuilder: (context, index) {
                    final site = filtered[index];
                    return Container(
                      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 11),
                      decoration: BoxDecoration(
                        color: c.surface,
                        borderRadius: BorderRadius.circular(14),
                        border: Border.all(color: c.hairline),
                      ),
                      child: Row(
                        children: [
                          Container(
                            width: 8,
                            height: 8,
                            decoration: BoxDecoration(color: site.enabled ? c.ok : c.tertiary, shape: BoxShape.circle),
                          ),
                          const SizedBox(width: 12),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Row(
                                  children: [
                                    Text(
                                      site.name,
                                      style: TextStyle(color: c.text, fontSize: 13.5, fontWeight: FontWeight.w700),
                                    ),
                                    const SizedBox(width: 8),
                                    _buildMiniTag(c, 'MacCMS', color: c.secondary),
                                    if (site.adult) ...[
                                      const SizedBox(width: 6),
                                      _buildMiniTag(c, '18+', color: c.danger),
                                    ],
                                    if (ctrl.sourceLatencyMs.containsKey(site.key)) ...[
                                      const SizedBox(width: 6),
                                      _buildMiniTag(
                                        c,
                                        ctrl.sourceLatencyMs[site.key]! > 0
                                            ? '${ctrl.sourceLatencyMs[site.key]}ms'
                                            : '失效',
                                        color: ctrl.sourceLatencyMs[site.key]! > 0 ? c.ok : c.danger,
                                      ),
                                    ],
                                  ],
                                ),
                                const SizedBox(height: 2),
                                Text(
                                  site.api,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: IdjFonts.monoStyle(color: c.secondary, fontSize: 11.5),
                                ),
                              ],
                            ),
                          ),
                          const SizedBox(width: 10),
                          YMToggleSwitch(value: site.enabled, onChanged: (v) => ctrl.toggleMacCmsSite(site.key, v)),
                          const SizedBox(width: 6),
                          YMAsyncIconButton(
                            icon: Icons.delete_outline_rounded,
                            tooltip: '移除采集站',
                            onPressed: () => ctrl.removeMacCmsSite(site.key),
                          ),
                        ],
                      ),
                    );
                  },
                ),
        ),
      ],
    );
  }

  Widget _buildEmptyCard(
    IdjColors c, {
    required IconData icon,
    required String title,
    required String subtitle,
    required String actionLabel,
    required Future<void> Function() onAction,
  }) {
    return Center(
      child: Container(
        constraints: const BoxConstraints(maxWidth: 440),
        padding: const EdgeInsets.symmetric(horizontal: 28, vertical: 28),
        decoration: BoxDecoration(
          color: c.surface,
          borderRadius: BorderRadius.circular(18),
          border: Border.all(color: c.hairline),
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              width: 44,
              height: 44,
              decoration: BoxDecoration(color: c.accentSoft, borderRadius: BorderRadius.circular(12)),
              child: Icon(icon, color: c.accent, size: 22),
            ),
            const SizedBox(height: 12),
            Text(
              title,
              style: TextStyle(color: c.text, fontSize: 15, fontWeight: FontWeight.w800),
            ),
            const SizedBox(height: 6),
            Text(
              subtitle,
              textAlign: TextAlign.center,
              style: TextStyle(color: c.secondary, fontSize: 12.5, height: 1.5),
            ),
            const SizedBox(height: 16),
            YMAsyncButton(label: actionLabel, filled: true, height: 34, onPressed: onAction),
          ],
        ),
      ),
    );
  }
}
