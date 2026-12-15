import 'package:material_ui/material_ui.dart';
import '../core/app_controller.dart';
import '../core/models.dart';
import '../theme/doodle_kit.dart';
import '../theme/idj_theme.dart';
import '../theme/skeleton_kit.dart';
import '../widgets/desktop_chrome.dart';
import 'detail_actor_screens.dart';

/// 找剧 Screen: full mobile parity (`CategoryView` + `ActorRankView`) in Obsidian Doodle.
/// Sub-tabs: 榜单 / 筛选找片 / 剧星榜.
class DiscoverScreen extends StatelessWidget {
  final AppController ctrl;
  const DiscoverScreen({super.key, required this.ctrl});

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(92, 62, 32, 0),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              YMDoodleTab(
                label: '榜单',
                active: ctrl.discoverMode == 0,
                onTap: () => ctrl.setDiscoverMode(0),
              ),
              const SizedBox(width: 8),
              YMDoodleTab(
                label: '筛选找片',
                active: ctrl.discoverMode == 1,
                onTap: () => ctrl.setDiscoverMode(1),
              ),
              const SizedBox(width: 8),
              YMDoodleTab(
                label: '剧星榜',
                active: ctrl.discoverMode == 2,
                onTap: () => ctrl.setDiscoverMode(2),
              ),
            ],
          ),
          const SizedBox(height: 16),
          Expanded(
            child: switch (ctrl.discoverMode) {
              0 => _RankBoardTab(ctrl: ctrl),
              1 => _MultiFilterTab(ctrl: ctrl),
              _ => _ActorRankTab(ctrl: ctrl),
            },
          ),
        ],
      ),
    );
  }
}

// ==================== 1. 榜单 (Rank Board) ====================

class _RankBoardTab extends StatelessWidget {
  final AppController ctrl;
  const _RankBoardTab({required this.ctrl});

  String _shortLabel(CategoryDef cat, bool hasGroups) =>
      hasGroups ? cat.shortDisplayName : cat.name;

  @override
  Widget build(BuildContext context) {
    final c = context.idj;
    final plugins = ctrl.rankCapablePlugins;
    if (plugins.isEmpty) {
      return _EmptyPluginHint(
        title: '暂未安装视频 / 短剧插件',
        subtitle: '前往「我的 → 插件与订阅」导入插件或订阅链接后即可查看榜单。',
        onAction: () => ctrl.setTab(NavTab.plugins),
      );
    }

    final groups = ctrl.discoverRankGroups;
    final subs = ctrl.discoverVisibleRankSubs;
    final items = ctrl.discoverRankItems;

    return LayoutBuilder(
      builder: (context, box) {
        final cols = box.maxWidth >= 1220 ? 5 : (box.maxWidth >= 920 ? 4 : 3);
        final topItems = items.take(cols).toList();
        final restItems = items.length > cols ? items.sublist(cols) : const <MediaItem>[];

        return CustomScrollView(
          slivers: [
            SliverToBoxAdapter(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  if (plugins.length > 1) ...[
                    _CompactPluginPickerStrip(
                      ctrl: ctrl,
                      plugins: plugins,
                      selectedId: ctrl.discoverPluginId ?? plugins.first.id,
                      onSelect: ctrl.selectDiscoverRankPlugin,
                    ),
                    const SizedBox(height: 12),
                  ],
                  if (groups.isNotEmpty) ...[
                    HorizontalWheelScrollView(
                      height: 36,
                      child: Row(
                        children: List.generate(groups.length, (i) {
                          final g = groups[i];
                          final on = g == (ctrl.discoverRankGroup ?? groups.first);
                          return Padding(
                            padding: EdgeInsets.only(right: i < groups.length - 1 ? 8 : 0),
                            child: YMControlSurface(
                              radius: 999,
                              focused: on,
                              padding: const EdgeInsets.symmetric(horizontal: 15, vertical: 7),
                              onTap: () => ctrl.selectDiscoverRankGroup(g),
                              child: Text(
                                g,
                                style: TextStyle(
                                  color: on ? c.accent : c.secondary,
                                  fontSize: 13,
                                  fontWeight: on ? FontWeight.w800 : FontWeight.w500,
                                ),
                              ),
                            ),
                          );
                        }),
                      ),
                    ),
                    const SizedBox(height: 10),
                  ],
                  if (subs.isNotEmpty)
                    HorizontalWheelScrollView(
                      height: 36,
                      child: Row(
                        children: List.generate(subs.length, (i) {
                          final cat = subs[i];
                          final on = cat.id == (ctrl.discoverRankCatId ?? subs.first.id);
                          return Padding(
                            padding: EdgeInsets.only(right: i < subs.length - 1 ? 8 : 0),
                            child: YMControlSurface(
                              radius: 999,
                              focused: on,
                              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 7),
                              onTap: () => ctrl.selectDiscoverRankCategory(cat.id),
                              child: Text(
                                _shortLabel(cat, groups.isNotEmpty),
                                style: TextStyle(
                                  color: on ? c.accent : c.secondary,
                                  fontSize: 12.5,
                                  fontWeight: on ? FontWeight.w700 : FontWeight.w500,
                                ),
                              ),
                            ),
                          );
                        }),
                      ),
                    ),
                  const SizedBox(height: 18),
                ],
              ),
            ),

            if (items.isEmpty && ctrl.loadingDiscoverRank)
              SliverToBoxAdapter(
                child: YMPosterGridSkeleton(
                  columns: cols,
                  count: cols * 2,
                  aspectRatio: 0.58,
                  padding: const EdgeInsets.only(bottom: 48),
                ),
              )
            else ...[
              // Top Ranked Posters
              SliverGrid(
                delegate: SliverChildBuilderDelegate(
                  (_, i) => MediaPosterCard(
                    item: topItems[i],
                    rank: topItems[i].rank ?? (i + 1),
                    onTap: () => ctrl.openDetail(topItems[i]),
                  ),
                  childCount: topItems.length,
                ),
                gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                  crossAxisCount: cols,
                  crossAxisSpacing: 16,
                  mainAxisSpacing: 18,
                  childAspectRatio: 0.58,
                ),
              ),
              if (restItems.isNotEmpty) ...[
                SliverToBoxAdapter(
                  child: Padding(
                    padding: const EdgeInsets.only(top: 22, bottom: 10),
                    child: YMDoodleSectionHeader(title: '更多上榜好剧', note: '共 ${items.length} 部'),
                  ),
                ),
                SliverGrid(
                  delegate: SliverChildBuilderDelegate(
                    (_, i) {
                      final it = restItems[i];
                      final rank = it.rank ?? (cols + i + 1);
                      return _RankListRow(
                        item: it,
                        rank: rank,
                        onTap: () => ctrl.openDetail(it),
                      );
                    },
                    childCount: restItems.length,
                  ),
                  gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
                    crossAxisCount: 2,
                    crossAxisSpacing: 24,
                    mainAxisSpacing: 4,
                    mainAxisExtent: 86,
                  ),
                ),
              ],
              SliverToBoxAdapter(
                child: Padding(
                  padding: const EdgeInsets.only(top: 20, bottom: 96),
                  child: Center(
                    child: ctrl.loadingDiscoverRank
                        ? const YMLoadMoreSkeletonPill(label: '正在加载更多榜单…')
                        : ctrl.discoverRankHasMore && ctrl.discoverRankCatId != null
                            ? YMControlSurface(
                                radius: 999,
                                padding: const EdgeInsets.symmetric(horizontal: 22, vertical: 10),
                                onTap: () => ctrl.selectDiscoverRankCategory(ctrl.discoverRankCatId!, loadMore: true),
                                child: Text('加载更多榜单', style: TextStyle(color: c.text, fontSize: 13, fontWeight: FontWeight.w600)),
                              )
                            : Text('已展示当前榜单全部内容', style: TextStyle(color: c.tertiary, fontSize: 12)),
                  ),
                ),
              ),
            ],
          ],
        );
      },
    );
  }
}

class _RankListRow extends StatelessWidget {
  final MediaItem item;
  final int rank;
  final VoidCallback onTap;

  const _RankListRow({required this.item, required this.rank, required this.onTap});

  @override
  Widget build(BuildContext context) {
    final c = context.idj;
    return MouseRegion(
      cursor: SystemMouseCursors.click,
      child: GestureDetector(
        onTap: onTap,
        child: Container(
          padding: const EdgeInsets.symmetric(vertical: 8),
          decoration: BoxDecoration(border: Border(bottom: BorderSide(color: c.hairline))),
          child: Row(
            children: [
              SizedBox(
                width: 34,
                child: Text(
                  '$rank',
                  textAlign: TextAlign.center,
                  style: TextStyle(
                    color: c.secondary,
                    fontSize: 16,
                    fontWeight: FontWeight.w800,
                    fontFamily: IdjFonts.mono, fontFamilyFallback: IdjFonts.monoFallback,
                  ),
                ),
              ),
              const SizedBox(width: 8),
              ClipRRect(
                borderRadius: BorderRadius.circular(8),
                child: item.cover.isNotEmpty
                    ? Image.network(item.cover, width: 46, height: 64, fit: BoxFit.cover,
                        errorBuilder: (_, _, _) => Container(width: 46, height: 64, color: c.surface))
                    : Container(width: 46, height: 64, color: c.surface),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      item.title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(color: c.text, fontSize: 14, fontWeight: FontWeight.w700),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      item.tags.isNotEmpty ? item.tags.take(3).join(' · ') : item.displayMeta,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(color: c.secondary, fontSize: 12),
                    ),
                  ],
                ),
              ),
              if (item.formattedPlayCount.isNotEmpty)
                Text(
                  item.formattedPlayCount,
                  style: TextStyle(color: c.accentWarm, fontSize: 12, fontWeight: FontWeight.w700, fontFamily: IdjFonts.mono, fontFamilyFallback: IdjFonts.monoFallback),
                ),
            ],
          ),
        ),
      ),
    );
  }
}

// ==================== 2. 筛选找片 (`filterPanel`) ====================

class _MultiFilterTab extends StatelessWidget {
  final AppController ctrl;
  const _MultiFilterTab({required this.ctrl});

  @override
  Widget build(BuildContext context) {
    final c = context.idj;
    final plugins = ctrl.filterCapablePlugins;
    if (plugins.isEmpty) {
      return _EmptyPluginHint(
        title: '暂无支持多维筛选的插件',
        subtitle: '安装支持多维筛选（filterPanel）的插件后，可按剧种、题材、年份、状态等维度找剧。',
        onAction: () => ctrl.setTab(NavTab.plugins),
      );
    }

    return LayoutBuilder(
      builder: (context, box) {
        final cols = box.maxWidth >= 1280 ? 6 : (box.maxWidth >= 980 ? 5 : 4);
        return CustomScrollView(
          slivers: [
            SliverToBoxAdapter(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  if (plugins.length > 1) ...[
                    _CompactPluginPickerStrip(
                      ctrl: ctrl,
                      plugins: plugins,
                      selectedId: ctrl.filterPluginId ?? plugins.first.id,
                      onSelect: ctrl.selectFilterPlugin,
                    ),
                    const SizedBox(height: 12),
                  ],
                  // Obsidian Doodle Multi-Row Filter Panel
                  YMDockSurface(
                    radius: 18,
                    padding: const EdgeInsets.fromLTRB(16, 14, 16, 12),
                    child: ctrl.filterRows.isEmpty
                        ? const YMFilterPanelSkeleton()
                        : Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              ...ctrl.filterRows.map((row) {
                                final currentVal = ctrl.selectedFilters[row.type] ?? '';
                                final allOpts = [const FilterOption(id: '', name: '全部'), ...row.items];
                                return Padding(
                                  padding: const EdgeInsets.only(bottom: 7),
                                  child: Row(
                                    crossAxisAlignment: CrossAxisAlignment.center,
                                    children: [
                                      SizedBox(
                                        width: 68,
                                        child: Text(
                                          row.name,
                                          maxLines: 1,
                                          overflow: TextOverflow.ellipsis,
                                          style: TextStyle(color: c.tertiary, fontSize: 12.5, fontWeight: FontWeight.w600),
                                        ),
                                      ),
                                      Expanded(
                                        child: (row.type == 'year' || row.name.contains('年份') || row.name.contains('年代'))
                                            ? Row(
                                                children: [
                                                  PopupMenuButton<String>(
                                                    tooltip: '选择${row.name}',
                                                    constraints: const BoxConstraints(maxHeight: 340, minWidth: 136),
                                                    initialValue: currentVal,
                                                    onSelected: (v) => ctrl.selectFilterOption(row.type, v),
                                                    itemBuilder: (_) => allOpts.map((opt) {
                                                      final on = currentVal == opt.id;
                                                      return PopupMenuItem<String>(
                                                        value: opt.id,
                                                        height: 36,
                                                        child: Row(
                                                          children: [
                                                            Expanded(
                                                              child: Text(
                                                                opt.id.isEmpty ? '全部${row.name}' : opt.name,
                                                                style: TextStyle(
                                                                  color: on ? c.accent : c.text,
                                                                  fontSize: 13,
                                                                  fontWeight: on ? FontWeight.w700 : FontWeight.w400,
                                                                ),
                                                              ),
                                                            ),
                                                            if (on) Icon(Icons.check_rounded, size: 15, color: c.accent),
                                                          ],
                                                        ),
                                                      );
                                                    }).toList(),
                                                    child: YMControlSurface(
                                                      radius: 999,
                                                      focused: currentVal.isNotEmpty,
                                                      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 5),
                                                      child: Row(
                                                        mainAxisSize: MainAxisSize.min,
                                                        children: [
                                                          Text(
                                                            currentVal.isEmpty
                                                                ? '全部${row.name}'
                                                                : allOpts.firstWhere((o) => o.id == currentVal, orElse: () => allOpts.first).name,
                                                            style: TextStyle(
                                                              color: currentVal.isNotEmpty ? c.accent : c.secondary,
                                                              fontSize: 12.2,
                                                              fontWeight: currentVal.isNotEmpty ? FontWeight.w700 : FontWeight.w500,
                                                            ),
                                                          ),
                                                          const SizedBox(width: 4),
                                                          Icon(Icons.unfold_more_rounded, size: 15, color: currentVal.isNotEmpty ? c.accent : c.tertiary),
                                                        ],
                                                      ),
                                                    ),
                                                  ),
                                                  if (currentVal.isNotEmpty) ...[
                                                    const SizedBox(width: 6),
                                                    InkWell(
                                                      borderRadius: BorderRadius.circular(999),
                                                      onTap: () => ctrl.selectFilterOption(row.type, ''),
                                                      child: Padding(
                                                        padding: const EdgeInsets.all(4),
                                                        child: Icon(Icons.close_rounded, size: 14, color: c.tertiary),
                                                      ),
                                                    ),
                                                  ],
                                                ],
                                              )
                                            : HorizontalWheelScrollView(
                                                height: 32,
                                                child: Row(
                                                  children: List.generate(allOpts.length, (idx) {
                                                    final opt = allOpts[idx];
                                                    final on = currentVal == opt.id;
                                                    return Padding(
                                                      padding: EdgeInsets.only(right: idx < allOpts.length - 1 ? 6 : 0),
                                                      child: YMControlSurface(
                                                        radius: 999,
                                                        focused: on,
                                                        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
                                                        onTap: () => ctrl.selectFilterOption(row.type, opt.id),
                                                        child: Text(
                                                          opt.name,
                                                          style: TextStyle(
                                                            color: on ? c.accent : c.secondary,
                                                            fontSize: 12.2,
                                                            fontWeight: on ? FontWeight.w700 : FontWeight.w500,
                                                          ),
                                                        ),
                                                      ),
                                                    );
                                                  }),
                                                ),
                                              ),
                                      ),
                                    ],
                                  ),
                                );
                              }),
                              if (ctrl.selectedFilters.isNotEmpty) ...[
                                Divider(color: c.hairline, height: 14),
                                Row(
                                  children: [
                                    Text(
                                      '已选 ${ctrl.selectedFilters.length} 项条件',
                                      style: TextStyle(color: c.accent, fontSize: 12.5, fontWeight: FontWeight.w700),
                                    ),
                                    const Spacer(),
                                    YMControlSurface(
                                      radius: 999,
                                      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 5),
                                      onTap: ctrl.resetAllFilters,
                                      child: Text('重置筛选', style: TextStyle(color: c.secondary, fontSize: 12)),
                                    ),
                                  ],
                                ),
                              ],
                            ],
                          ),
                  ),
                  const SizedBox(height: 18),
                  YMDoodleSectionHeader(
                    title: '筛选结果',
                    note: ctrl.filterItems.isNotEmpty ? '${ctrl.filterItems.length} 部' : null,
                  ),
                  const SizedBox(height: 12),
                ],
              ),
            ),

            if (ctrl.filterItems.isEmpty && ctrl.loadingFilter)
              SliverToBoxAdapter(
                child: YMPosterGridSkeleton(
                  columns: cols,
                  count: cols * 2,
                  aspectRatio: 0.57,
                  padding: const EdgeInsets.only(bottom: 48),
                ),
              )
            else ...[
              SliverGrid(
                delegate: SliverChildBuilderDelegate(
                  (_, i) => MediaPosterCard(
                    item: ctrl.filterItems[i],
                    onTap: () => ctrl.openDetail(ctrl.filterItems[i]),
                  ),
                  childCount: ctrl.filterItems.length,
                ),
                gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                  crossAxisCount: cols,
                  crossAxisSpacing: 16,
                  mainAxisSpacing: 22,
                  childAspectRatio: 0.57,
                ),
              ),
              SliverToBoxAdapter(
                child: Padding(
                  padding: const EdgeInsets.only(top: 20, bottom: 96),
                  child: Center(
                    child: ctrl.loadingFilter
                        ? const YMLoadMoreSkeletonPill(label: '正在加载更多筛选结果…')
                        : ctrl.filterHasMore
                            ? YMControlSurface(
                                radius: 999,
                                padding: const EdgeInsets.symmetric(horizontal: 22, vertical: 10),
                                onTap: () => ctrl.queryFilteredItems(loadMore: true),
                                child: Text('加载更多筛选结果', style: TextStyle(color: c.text, fontSize: 13, fontWeight: FontWeight.w600)),
                              )
                            : Text(
                                ctrl.filterItems.isEmpty ? '当前条件下暂无匹配剧集' : '已加载全部筛选结果',
                                style: TextStyle(color: c.tertiary, fontSize: 12),
                              ),
                  ),
                ),
              ),
            ],
          ],
        );
      },
    );
  }
}

// ==================== 3. 剧星榜 (`peopleRank`) ====================

class _ActorRankTab extends StatelessWidget {
  final AppController ctrl;
  const _ActorRankTab({required this.ctrl});

  @override
  Widget build(BuildContext context) {
    final c = context.idj;
    final plugins = ctrl.peopleRankPlugins;
    if (plugins.isEmpty) {
      return _EmptyPluginHint(
        title: '暂无演员榜插件',
        subtitle: '安装支持剧星榜（peopleRank）的插件后即可查看短剧演员人气排名与演员作品集。',
        onAction: () => ctrl.setTab(NavTab.plugins),
      );
    }

    final list = ctrl.filteredRankedActors;
    final hasPodium = list.length >= 3;
    final podiumList = hasPodium ? list.take(3).toList() : const <RankedActorItem>[];
    final restList = hasPodium ? list.sublist(3) : list;

    return CustomScrollView(
      slivers: [
        SliverToBoxAdapter(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  for (final g in const [('all', '全部演员'), ('female', '女演员'), ('male', '男演员')])
                    Padding(
                      padding: const EdgeInsets.only(right: 8),
                      child: YMControlSurface(
                        radius: 999,
                        focused: ctrl.actorGenderFilter == g.$1,
                        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 7),
                        onTap: () => ctrl.setActorGenderFilter(g.$1),
                        child: Text(
                          g.$2,
                          style: TextStyle(
                            color: ctrl.actorGenderFilter == g.$1 ? c.accent : c.secondary,
                            fontSize: 13,
                            fontWeight: ctrl.actorGenderFilter == g.$1 ? FontWeight.w700 : FontWeight.w500,
                          ),
                        ),
                      ),
                    ),
                  const Spacer(),
                  if (ctrl.actorRankDate.isNotEmpty)
                    Text('统计截至 ${ctrl.actorRankDate}', style: TextStyle(color: c.tertiary, fontSize: 12)),
                ],
              ),
              const SizedBox(height: 18),
              if (hasPodium)
                Row(
                  crossAxisAlignment: CrossAxisAlignment.end,
                  children: [
                    Expanded(
                      child: _PodiumCard(
                        actor: podiumList[1],
                        place: 2,
                        onTap: () => ctrl.openActorProfile(podiumList[1].pluginId, podiumList[1].id, fallbackName: podiumList[1].name),
                      ),
                    ),
                    const SizedBox(width: 14),
                    Expanded(
                      child: _PodiumCard(
                        actor: podiumList[0],
                        place: 1,
                        onTap: () => ctrl.openActorProfile(podiumList[0].pluginId, podiumList[0].id, fallbackName: podiumList[0].name),
                      ),
                    ),
                    const SizedBox(width: 14),
                    Expanded(
                      child: _PodiumCard(
                        actor: podiumList[2],
                        place: 3,
                        onTap: () => ctrl.openActorProfile(podiumList[2].pluginId, podiumList[2].id, fallbackName: podiumList[2].name),
                      ),
                    ),
                  ],
                ),
              const SizedBox(height: 16),
            ],
          ),
        ),

        if (list.isEmpty && ctrl.loadingActorRank)
          const SliverToBoxAdapter(
            child: Padding(
              padding: EdgeInsets.only(bottom: 64),
              child: YMActorRankSkeleton(),
            ),
          )
        else ...[
          SliverGrid(
            delegate: SliverChildBuilderDelegate(
              (_, i) {
                final a = restList[i];
                final shownRank = ctrl.actorGenderFilter == 'all' ? a.rank : (hasPodium ? i + 4 : i + 1);
                return _ActorRankRowTile(
                  actor: a,
                  rank: shownRank,
                  onTap: () => ctrl.openActorProfile(a.pluginId, a.id, fallbackName: a.name),
                );
              },
              childCount: restList.length,
            ),
            gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
              crossAxisCount: 2,
              crossAxisSpacing: 24,
              mainAxisSpacing: 2,
              mainAxisExtent: 80,
            ),
          ),
          SliverToBoxAdapter(
            child: Padding(
              padding: const EdgeInsets.only(top: 20, bottom: 96),
              child: Center(
                child: ctrl.loadingActorRank
                    ? const YMLoadMoreSkeletonPill(label: '正在加载更多演员…')
                    : ctrl.actorRankHasMore
                        ? YMControlSurface(
                            radius: 999,
                            padding: const EdgeInsets.symmetric(horizontal: 22, vertical: 10),
                            onTap: ctrl.loadMoreActorRank,
                            child: Text('加载更多演员', style: TextStyle(color: c.text, fontSize: 13, fontWeight: FontWeight.w600)),
                          )
                        : Text('已经到底了', style: TextStyle(color: c.tertiary, fontSize: 12)),
              ),
            ),
          ),
        ],
      ],
    );
  }
}

class _PodiumCard extends StatelessWidget {
  final RankedActorItem actor;
  final int place;
  final VoidCallback onTap;

  const _PodiumCard({required this.actor, required this.place, required this.onTap});

  Color get _tint => switch (place) {
        1 => const Color(0xFFFFD166),
        2 => const Color(0xFFD0D5DD),
        _ => const Color(0xFFE08E5A),
      };

  @override
  Widget build(BuildContext context) {
    final c = context.idj;
    final avatarSize = place == 1 ? 76.0 : 60.0;
    final cardHeight = place == 1 ? 228.0 : (place == 2 ? 206.0 : 194.0);
    return MouseRegion(
      cursor: SystemMouseCursors.click,
      child: GestureDetector(
        onTap: onTap,
        child: Container(
          height: cardHeight,
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(20),
            gradient: LinearGradient(
              begin: Alignment.topCenter,
              end: Alignment.bottomCenter,
              colors: [_tint.withValues(alpha: 0.22), c.surface.withValues(alpha: 0.55)],
            ),
            border: Border.all(color: _tint.withValues(alpha: 0.35)),
          ),
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  Icon(place == 1 ? Icons.workspace_premium_rounded : Icons.military_tech_rounded,
                      color: _tint, size: place == 1 ? 20 : 16),
                  const SizedBox(width: 4),
                  Text('NO.$place', style: TextStyle(color: _tint, fontSize: 12, fontWeight: FontWeight.w800, fontFamily: IdjFonts.mono, fontFamilyFallback: IdjFonts.monoFallback)),
                ],
              ),
              const SizedBox(height: 10),
              Container(
                width: avatarSize,
                height: avatarSize,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  border: Border.all(color: _tint, width: 2.5),
                ),
                child: ClipOval(
                  child: actor.avatar.isNotEmpty
                      ? Image.network(actor.avatar, fit: BoxFit.cover,
                          errorBuilder: (_, _, _) => Container(color: c.surface, alignment: Alignment.center, child: Text(actor.name.isNotEmpty ? actor.name[0] : '?')))
                      : Container(color: c.surface, alignment: Alignment.center, child: Text(actor.name.isNotEmpty ? actor.name[0] : '?')),
                ),
              ),
              const SizedBox(height: 10),
              Text(actor.name, maxLines: 1, overflow: TextOverflow.ellipsis,
                  style: TextStyle(color: c.text, fontSize: 15.5, fontWeight: FontWeight.w800)),
              const SizedBox(height: 4),
              Text(actor.score, maxLines: 1, style: TextStyle(color: _tint, fontSize: 12.5, fontWeight: FontWeight.w700, fontFamily: IdjFonts.mono, fontFamilyFallback: IdjFonts.monoFallback)),
              if (actor.subTitles.isNotEmpty) ...[
                const SizedBox(height: 4),
                Text(
                  actor.subTitles.take(2).join(' · '),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(color: c.secondary, fontSize: 11.5),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

class _ActorRankRowTile extends StatelessWidget {
  final RankedActorItem actor;
  final int rank;
  final VoidCallback onTap;

  const _ActorRankRowTile({required this.actor, required this.rank, required this.onTap});

  @override
  Widget build(BuildContext context) {
    final c = context.idj;
    return MouseRegion(
      cursor: SystemMouseCursors.click,
      child: GestureDetector(
        onTap: onTap,
        child: Container(
          padding: const EdgeInsets.symmetric(vertical: 10),
          decoration: BoxDecoration(border: Border(bottom: BorderSide(color: c.hairline))),
          child: Row(
            children: [
              SizedBox(
                width: 32,
                child: Text('$rank', textAlign: TextAlign.center,
                    style: TextStyle(color: c.secondary, fontSize: 15, fontWeight: FontWeight.w800, fontFamily: IdjFonts.mono, fontFamilyFallback: IdjFonts.monoFallback)),
              ),
              const SizedBox(width: 8),
              ClipOval(
                child: actor.avatar.isNotEmpty
                    ? Image.network(actor.avatar, width: 48, height: 48, fit: BoxFit.cover,
                        errorBuilder: (_, _, _) => Container(width: 48, height: 48, color: c.surface))
                    : Container(width: 48, height: 48, color: c.surface),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Flexible(
                          child: Text(actor.name, maxLines: 1, overflow: TextOverflow.ellipsis,
                              style: TextStyle(color: c.text, fontSize: 14.5, fontWeight: FontWeight.w700)),
                        ),
                        if (actor.change == 1 && actor.changeNum > 0) ...[
                          const SizedBox(width: 6),
                          Text('▲${actor.changeNum}', style: const TextStyle(color: Color(0xFFFF5E5E), fontSize: 11, fontWeight: FontWeight.w700)),
                        ] else if (actor.change == 2 && actor.changeNum > 0) ...[
                          const SizedBox(width: 6),
                          Text('▼${actor.changeNum}', style: const TextStyle(color: Color(0xFF4ADE80), fontSize: 11, fontWeight: FontWeight.w700)),
                        ],
                      ],
                    ),
                    if (actor.subTitles.isNotEmpty || actor.intro.isNotEmpty) ...[
                      const SizedBox(height: 3),
                      Text(
                        actor.subTitles.isNotEmpty ? actor.subTitles.join(' · ') : actor.intro,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(color: c.secondary, fontSize: 12),
                      ),
                    ],
                  ],
                ),
              ),
              const SizedBox(width: 8),
              Text(actor.score, style: TextStyle(color: c.accentWarm, fontSize: 13, fontWeight: FontWeight.w700, fontFamily: IdjFonts.mono, fontFamilyFallback: IdjFonts.monoFallback)),
            ],
          ),
        ),
      ),
    );
  }
}

class _CompactPluginPickerStrip extends StatefulWidget {
  final AppController ctrl;
  final List<InstalledPlugin> plugins;
  final String selectedId;
  final ValueChanged<String> onSelect;

  const _CompactPluginPickerStrip({
    required this.ctrl,
    required this.plugins,
    required this.selectedId,
    required this.onSelect,
  });

  @override
  State<_CompactPluginPickerStrip> createState() => _CompactPluginPickerStripState();
}

class _CompactPluginPickerStripState extends State<_CompactPluginPickerStrip> {
  bool _pickerOpen = false;
  final _filterCtrl = TextEditingController();

  @override
  void dispose() {
    _filterCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final c = context.idj;
    final plugins = widget.plugins;
    final visibleQuick = <InstalledPlugin>[];
    final activeP = plugins.where((p) => p.id == widget.selectedId).firstOrNull;
    if (activeP != null) visibleQuick.add(activeP);
    for (final p in plugins) {
      if (visibleQuick.length >= 6) break;
      if (!visibleQuick.any((x) => x.id == p.id)) visibleQuick.add(p);
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Expanded(
              child: HorizontalWheelScrollView(
                height: 36,
                child: Row(
                  children: visibleQuick.map((p) {
                    final on = p.id == widget.selectedId;
                    return Padding(
                      padding: const EdgeInsets.only(right: 8),
                      child: YMControlSurface(
                        radius: 999,
                        focused: on,
                        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 7),
                        onTap: () => widget.onSelect(p.id),
                        child: Text(
                          widget.ctrl.displaySourceName(p.id, p.name),
                          style: TextStyle(
                            color: on ? c.accent : c.secondary,
                            fontSize: 13,
                            fontWeight: on ? FontWeight.w700 : FontWeight.w500,
                          ),
                        ),
                      ),
                    );
                  }).toList(),
                ),
              ),
            ),
            if (plugins.length > 6) ...[
              const SizedBox(width: 8),
              YMControlSurface(
                radius: 999,
                focused: _pickerOpen,
                padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
                onTap: () => setState(() {
                  _pickerOpen = !_pickerOpen;
                  if (_pickerOpen) _filterCtrl.clear();
                }),
                child: Text(
                  '全部片源 (${plugins.length}) ${_pickerOpen ? "▴" : "▾"}',
                  style: TextStyle(color: c.text, fontSize: 12.5, fontWeight: FontWeight.w700),
                ),
              ),
            ],
          ],
        ),
        if (_pickerOpen && plugins.length > 6) ...[
          const SizedBox(height: 8),
          Container(
            padding: const EdgeInsets.all(10),
            decoration: BoxDecoration(
              color: c.surface,
              borderRadius: BorderRadius.circular(14),
              border: Border.all(color: c.hairline),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                YMTextField(
                  controller: _filterCtrl,
                  placeholder: '搜索片源名称或 ID 秒选…',
                  leadingIcon: Icons.search_rounded,
                  onChanged: (_) => setState(() {}),
                ),
                const SizedBox(height: 8),
                Wrap(
                  spacing: 6,
                  runSpacing: 6,
                  children: plugins.where((p) {
                    final q = _filterCtrl.text.trim().toLowerCase();
                    if (q.isEmpty) return true;
                    return widget.ctrl.displaySourceName(p.id, p.name).toLowerCase().contains(q) ||
                        p.name.toLowerCase().contains(q) ||
                        p.id.toLowerCase().contains(q);
                  }).map((p) {
                    final on = p.id == widget.selectedId;
                    return YMControlSurface(
                      radius: 999,
                      focused: on,
                      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 5),
                      onTap: () {
                        setState(() => _pickerOpen = false);
                        widget.onSelect(p.id);
                      },
                      child: Text(
                        widget.ctrl.displaySourceName(p.id, p.name),
                        style: TextStyle(color: on ? c.accent : c.text, fontSize: 12.5, fontWeight: on ? FontWeight.w700 : FontWeight.w500),
                      ),
                    );
                  }).toList(),
                ),
              ],
            ),
          ),
        ],
      ],
    );
  }
}

class _EmptyPluginHint extends StatelessWidget {
  final String title;
  final String subtitle;
  final VoidCallback onAction;

  const _EmptyPluginHint({required this.title, required this.subtitle, required this.onAction});

  @override
  Widget build(BuildContext context) {
    final c = context.idj;
    return Center(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(Icons.extension_outlined, size: 42, color: c.tertiary),
          const SizedBox(height: 12),
          Text(title, style: TextStyle(color: c.text, fontSize: 17, fontWeight: FontWeight.w800)),
          const SizedBox(height: 6),
          Text(subtitle, style: TextStyle(color: c.secondary, fontSize: 13)),
          const SizedBox(height: 18),
          YMControlSurface(
            radius: 999,
            focused: true,
            padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 10),
            onTap: onAction,
            child: Text('前往插件管理', style: TextStyle(color: c.accent, fontSize: 13.5, fontWeight: FontWeight.w700)),
          ),
        ],
      ),
    );
  }
}
