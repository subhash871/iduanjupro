import 'dart:io';
import 'dart:ui';
import 'package:file_picker/file_picker.dart';
import 'package:material_ui/material_ui.dart';
import '../core/app_controller.dart';
import '../core/models.dart';
import '../theme/doodle_kit.dart';
import '../theme/idj_theme.dart';
import '../theme/motion_kit.dart';
import '../theme/skeleton_kit.dart';
import '../widgets/desktop_chrome.dart';
import 'detail_actor_screens.dart';

class HomeScreen extends StatefulWidget {
  final AppController ctrl;
  const HomeScreen({super.key, required this.ctrl});

  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen> {
  final _quickUrlCtrl = TextEditingController();
  final _scrollCtrl = ScrollController();
  int _heroIdx = 0;
  bool _showBackToTop = false;

  @override
  void initState() {
    super.initState();
    _scrollCtrl.addListener(_onScroll);
  }

  void _onScroll() {
    if (!_scrollCtrl.hasClients) return;
    final showTop = _scrollCtrl.offset > 420;
    if (showTop != _showBackToTop) {
      setState(() => _showBackToTop = showTop);
    }
    if (_scrollCtrl.position.pixels > _scrollCtrl.position.maxScrollExtent - 360) {
      widget.ctrl.loadMoreHome();
    }
  }

  @override
  void dispose() {
    _scrollCtrl.dispose();
    _quickUrlCtrl.dispose();
    super.dispose();
  }

  Future<void> _pickLocalPluginOrBackup() async {
    final res = await FilePicker.platform.pickFiles(
      type: Platform.isMacOS ? FileType.any : FileType.custom,
      allowedExtensions: Platform.isMacOS ? null : ['idjplugin', 'idjbackup', 'json', 'js', 'm3u', 'm3u8', 'mp4', 'mkv'],
    );
    final path = res?.files.single.path;
    if (path != null) {
      await widget.ctrl.handleDroppedFile(path);
    }
  }

  String _shortCatLabel(CategoryDef cat, bool hasGroups) =>
      hasGroups ? cat.shortDisplayName : cat.name;

  @override
  Widget build(BuildContext context) {
    final c = context.idj;
    final ctrl = widget.ctrl;
    final sources = ctrl.videoSources;

    if (sources.isEmpty) {
      if (ctrl.allVideoSources.isNotEmpty) {
        return _buildAllSourcesFoldedState(c, ctrl);
      }
      return _buildCleanEmptyShell(context, c, ctrl);
    }

    final heroPicks = ctrl.homeItems.take(5).toList();
    final safeHeroIdx = heroPicks.isEmpty ? 0 : (_heroIdx % heroPicks.length);
    final groups = ctrl.homeGroups;
    final subCats = ctrl.visibleHomeSubCategories;
    final activeCat = subCats.where((e) => e.id == ctrl.activeCategoryId).firstOrNull ?? subCats.firstOrNull;
    final isRankBoard = activeCat?.isRank == true;

    return LayoutBuilder(
      builder: (context, box) {
        final cols = box.maxWidth >= 1360 ? 6 : (box.maxWidth >= 1040 ? 5 : 4);
        final activeFolder = ctrl.activeHomeFolder;
        final folderItem = activeFolder == null
            ? null
            : ctrl.homeTopBarItems.where((x) => x.kind == 'folder' && x.id == activeFolder.id).firstOrNull;
        return Stack(
          children: [
            CustomScrollView(
              controller: _scrollCtrl,
              slivers: [
            // Full-bleed Ambient Cinema Hero Stage + Crisp Native-Ratio Portrait Poster Deck
            SliverToBoxAdapter(
              child: _buildHero(context, c, ctrl, heroPicks, safeHeroIdx, box.maxWidth),
            ),

            // Active Folder Secondary Member Strip (Remembers Last Active Source + Right-Click Member Menu)
            if (folderItem != null && folderItem.members.isNotEmpty)
              SliverToBoxAdapter(
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(92, 12, 32, 0),
                  child: HorizontalWheelScrollView(
                    height: 36,
                    child: Row(
                      children: [
                        Container(
                          padding: const EdgeInsets.only(right: 10),
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Icon(Icons.folder_open_rounded, size: 14, color: c.accent),
                              const SizedBox(width: 5),
                              Text('${folderItem.label}:', style: TextStyle(color: c.secondary, fontSize: 12.5, fontWeight: FontWeight.w700)),
                            ],
                          ),
                        ),
                        ...folderItem.members.map((m) {
                          final mOn = ctrl.activeSourceId == m.$1;
                          return Padding(
                            padding: const EdgeInsets.only(right: 7),
                            child: GestureDetector(
                              onSecondaryTapDown: (d) async {
                                final act = await showIdjCornerMenu<String>(
                                  context: context,
                                  globalPosition: d.globalPosition,
                                  backgroundColor: c.elevated,
                                  borderColor: c.hairline,
                                  entries: [
                                    IdjCornerMenuEntry(
                                      value: 'out',
                                      child: Text('移出文件夹到顶栏', style: TextStyle(color: c.text, fontSize: 12.8)),
                                    ),
                                    const IdjCornerMenuEntry(
                                      value: 'disable',
                                      child: Text('停用该片源', style: TextStyle(color: Color(0xFFFF453A), fontSize: 12.8)),
                                    ),
                                  ],
                                );
                                if (act == 'out') {
                                  await ctrl.removeSourceFromHomeFolder(m.$1);
                                } else if (act == 'disable') {
                                  await ctrl.disableSourceById(m.$1);
                                }
                              },
                              child: YMControlSurface(
                                radius: 999,
                                focused: mOn,
                                padding: const EdgeInsets.symmetric(horizontal: 13, vertical: 6),
                                onTap: () {
                                  setState(() => _heroIdx = 0);
                                  ctrl.selectSourceInFolder(folderItem.id, m.$1);
                                },
                                child: Text(
                                  m.$2,
                                  style: TextStyle(
                                    color: mOn ? c.accent : c.secondary,
                                    fontSize: 12.5,
                                    fontWeight: mOn ? FontWeight.w700 : FontWeight.w500,
                                  ),
                                ),
                              ),
                            ),
                          );
                        }),
                        YMControlSurface(
                          radius: 999,
                          padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 6),
                          onTap: () {
                            ctrl.editingHomeFolderId = folderItem.id;
                            ctrl.setSourceManageOpen(true);
                          },
                          child: Text('+ 管理组', style: TextStyle(color: c.secondary, fontSize: 12, fontWeight: FontWeight.w600)),
                        ),
                      ],
                    ),
                  ),
                ),
              ),

            // Grouped Board Tabs (e.g. 全部 / 真人剧 / 漫剧 / AI剧) + Quick Jump to 筛选 & 剧星榜
            if (groups.isNotEmpty || ctrl.filterCapablePlugins.isNotEmpty || ctrl.peopleRankPlugins.isNotEmpty)
              SliverToBoxAdapter(
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(92, 14, 32, 4),
                  child: Row(
                    children: [
                      if (groups.isNotEmpty)
                        Expanded(
                          child: HorizontalWheelScrollView(
                            height: 42,
                            child: IdjSlidingCapsuleTabs(
                              itemCount: groups.length,
                              selectedIndex: groups.indexOf(ctrl.activeHomeGroup ?? groups.first).clamp(0, groups.length - 1),
                              height: 34,
                              spacing: 6,
                              capsuleColor: c.accentSoft,
                              capsuleBorderColor: c.accentLine,
                              itemBuilder: (idx, on) {
                                final g = groups[idx];
                                return MouseRegion(
                                  cursor: SystemMouseCursors.click,
                                  child: GestureDetector(
                                    behavior: HitTestBehavior.opaque,
                                    onTap: () {
                                      setState(() => _heroIdx = 0);
                                      ctrl.selectHomeGroup(g);
                                    },
                                    child: Container(
                                      height: 34,
                                      padding: const EdgeInsets.symmetric(horizontal: 14),
                                      alignment: Alignment.center,
                                      child: Text(
                                        g,
                                        style: TextStyle(
                                          color: on ? c.text : c.secondary,
                                          fontSize: 13.5,
                                          fontWeight: on ? FontWeight.w800 : FontWeight.w600,
                                        ),
                                      ),
                                    ),
                                  ),
                                );
                              },
                            ),
                          ),
                        )
                      else
                        const Spacer(),
                      if (ctrl.filterCapablePlugins.isNotEmpty) ...[
                        const SizedBox(width: 8),
                        YMControlSurface(
                          radius: 999,
                          height: 32,
                          padding: const EdgeInsets.symmetric(horizontal: 12),
                          onTap: () {
                            ctrl.setDiscoverMode(1);
                            ctrl.setTab(NavTab.discover);
                          },
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Icon(Icons.tune_rounded, size: 14, color: c.accent),
                              const SizedBox(width: 5),
                              Text('多维筛选', style: TextStyle(color: c.text, fontSize: 12.5, fontWeight: FontWeight.w600)),
                            ],
                          ),
                        ),
                      ],
                      if (ctrl.peopleRankPlugins.isNotEmpty) ...[
                        const SizedBox(width: 8),
                        YMControlSurface(
                          radius: 999,
                          height: 32,
                          padding: const EdgeInsets.symmetric(horizontal: 12),
                          onTap: () {
                            ctrl.setDiscoverMode(2);
                            ctrl.setTab(NavTab.discover);
                          },
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Icon(Icons.workspace_premium_rounded, size: 14, color: c.accentWarm),
                              const SizedBox(width: 5),
                              Text('剧星榜', style: TextStyle(color: c.text, fontSize: 12.5, fontWeight: FontWeight.w600)),
                            ],
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
              ),

            // Sub-category / Board chips (热播 / 推荐 / 新剧 / 热搜 / 必看 / 收藏 / 臻果 / 预约)
            if (subCats.isNotEmpty)
              SliverToBoxAdapter(
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(92, 10, 32, 4),
                  child: HorizontalWheelScrollView(
                    height: 36,
                    child: Row(
                      children: List.generate(subCats.length, (i) {
                        final cat = subCats[i];
                        final active = activeCat?.id == cat.id;
                        return Padding(
                          padding: EdgeInsets.only(right: i < subCats.length - 1 ? 8 : 0),
                          child: YMControlSurface(
                            radius: 999,
                            focused: active,
                            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 7),
                            onTap: () {
                              setState(() => _heroIdx = 0);
                              ctrl.selectHomeCategory(cat.id);
                            },
                            child: Text(
                              _shortCatLabel(cat, groups.isNotEmpty),
                              style: TextStyle(
                                color: active ? c.accent : c.secondary,
                                fontSize: 13,
                                fontWeight: active ? FontWeight.w700 : FontWeight.w500,
                              ),
                            ),
                          ),
                        );
                      }),
                    ),
                  ),
                ),
              ),

            // Continue Watching strip
            if (ctrl.history.isNotEmpty)
              SliverToBoxAdapter(
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(92, 22, 32, 8),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      YMDoodleSectionHeader(
                        title: '继续观看',
                        note: '${ctrl.history.length} 部记录',
                        trailing: MouseRegion(
                          cursor: SystemMouseCursors.click,
                          child: GestureDetector(
                            onTap: () => ctrl.setTab(NavTab.plugins),
                            child: Text('全部历史 →', style: TextStyle(color: c.secondary, fontSize: 12.5)),
                          ),
                        ),
                      ),
                      const SizedBox(height: 14),
                      GridView.builder(
                        shrinkWrap: true,
                        physics: const NeverScrollableScrollPhysics(),
                        itemCount: ctrl.history.take(4).length,
                        gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
                          crossAxisCount: 4,
                          crossAxisSpacing: 16,
                          mainAxisSpacing: 14,
                          childAspectRatio: 1.56,
                        ),
                        itemBuilder: (_, i) => _ContinueCard(
                          item: ctrl.history[i],
                          onTap: () {
                            final h = ctrl.history[i];
                            ctrl.openMedia(MediaItem(
                              id: h.sid.contains(':') ? h.sid.split(':').sublist(1).join(':') : h.sid,
                              pluginId: h.pluginId,
                              title: h.title,
                              cover: h.cover,
                            ));
                          },
                        ),
                      ),
                    ],
                  ),
                ),
              ),

            // Poster Wall Header
            SliverToBoxAdapter(
              child: Padding(
                padding: const EdgeInsets.fromLTRB(92, 16, 32, 12),
                child: YMDoodleSectionHeader(
                  title: activeCat?.name ?? '精选片库',
                  note: ctrl.homeItems.isNotEmpty ? '${ctrl.homeItems.length} 部' : null,
                ),
              ),
            ),

            if (ctrl.loadingHome)
              SliverToBoxAdapter(
                child: YMPosterGridSkeleton(
                  columns: cols,
                  count: cols * 2,
                  aspectRatio: 0.57,
                  padding: const EdgeInsets.fromLTRB(92, 0, 32, 48),
                ),
              )
            else if (ctrl.homeError != null)
              SliverToBoxAdapter(
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(92, 20, 32, 40),
                  child: YMControlSurface(
                    radius: 16,
                    padding: const EdgeInsets.all(20),
                    child: Row(
                      children: [
                        Icon(Icons.error_outline, color: c.danger, size: 20),
                        const SizedBox(width: 12),
                        Expanded(
                          child: Text(ctrl.homeError!, style: TextStyle(color: c.text, fontSize: 13.5)),
                        ),
                        YMAsyncButton(
                          label: '重试',
                          loadingLabel: '加载中…',
                          focused: true,
                          height: 34,
                          loading: ctrl.loadingHome,
                          onPressed: () async {
                            if (ctrl.activeSourceId != null) {
                              await ctrl.selectHomeSource(ctrl.activeSourceId!);
                            }
                          },
                        ),
                      ],
                    ),
                  ),
                ),
              )
            else ...[
              SliverPadding(
                padding: const EdgeInsets.fromLTRB(92, 0, 32, 24),
                sliver: SliverGrid(
                  delegate: SliverChildBuilderDelegate(
                    (_, i) => MediaPosterCard(
                      item: ctrl.homeItems[i],
                      rank: isRankBoard ? (ctrl.homeItems[i].rank ?? (i + 1)) : null,
                      onTap: () => ctrl.openDetail(ctrl.homeItems[i]),
                    ),
                    childCount: ctrl.homeItems.length,
                  ),
                  gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                    crossAxisCount: cols,
                    crossAxisSpacing: 16,
                    mainAxisSpacing: 22,
                    childAspectRatio: 0.57,
                  ),
                ),
              ),
              SliverToBoxAdapter(
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(92, 4, 32, 108),
                  child: Center(
                    child: ctrl.loadingMoreHome
                        ? const YMLoadMoreSkeletonPill(label: '正在加载更多剧集…')
                        : ctrl.homeHasMore
                            ? YMControlSurface(
                                radius: 999,
                                padding: const EdgeInsets.symmetric(horizontal: 22, vertical: 10),
                                onTap: ctrl.loadMoreHome,
                                child: Text('加载更多剧集', style: TextStyle(color: c.text, fontSize: 13, fontWeight: FontWeight.w600)),
                              )
                            : Text(
                                ctrl.homeItems.isEmpty ? '当前分类暂无剧集' : '已加载全部内容',
                                style: TextStyle(color: c.tertiary, fontSize: 12),
                              ),
                  ),
                ),
              ),
            ],
          ],
        ),
            Positioned(
              right: 26,
              bottom: 26,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  AnimatedSwitcher(
                    duration: const Duration(milliseconds: 220),
                    transitionBuilder: (child, anim) => FadeTransition(
                      opacity: anim,
                      child: ScaleTransition(scale: Tween<double>(begin: 0.84, end: 1.0).animate(anim), child: child),
                    ),
                    child: _showBackToTop
                        ? Padding(
                            key: const ValueKey('backToTop'),
                            padding: const EdgeInsets.only(bottom: 10),
                            child: YMControlSurface(
                              radius: 999,
                              width: 44,
                              height: 44,
                              tooltip: '返回顶部',
                              onTap: () {
                                if (_scrollCtrl.hasClients) {
                                  _scrollCtrl.animateTo(
                                    0,
                                    duration: const Duration(milliseconds: 280),
                                    curve: Curves.easeOutCubic,
                                  );
                                }
                              },
                              child: Center(
                                child: Icon(Icons.vertical_align_top_rounded, size: 20, color: c.text),
                              ),
                            ),
                          )
                        : const SizedBox.shrink(key: ValueKey('noBackToTop')),
                  ),
                  YMControlSurface(
                    radius: 999,
                    width: 44,
                    height: 44,
                    tooltip: '刷新列表',
                    onTap: () {
                      if (_scrollCtrl.hasClients) {
                        _scrollCtrl.animateTo(
                          0,
                          duration: const Duration(milliseconds: 240),
                          curve: Curves.easeOutCubic,
                        );
                      }
                      final catId = activeCat?.id ?? ctrl.activeCategoryId;
                      if (catId != null && catId.isNotEmpty) {
                        ctrl.selectHomeCategory(catId);
                      } else if (ctrl.activeSourceId != null) {
                        ctrl.selectHomeSource(ctrl.activeSourceId!);
                      }
                    },
                    child: Center(
                      child: ctrl.loadingHome
                          ? SizedBox(
                              width: 17,
                              height: 17,
                              child: CircularProgressIndicator(strokeWidth: 2, color: c.text),
                            )
                          : Icon(Icons.refresh_rounded, size: 20, color: c.text),
                    ),
                  ),
                ],
              ),
            ),
          ],
        );
      },
    );
  }

  Widget _buildHero(
    BuildContext context,
    IdjColors c,
    AppController ctrl,
    List<MediaItem> picks,
    int activeIdx,
    double viewportWidth,
  ) {
    final item = picks.isEmpty ? null : picks[activeIdx];
    final totalPicks = picks.length;
    final showCascade = viewportWidth >= 1060 && totalPicks >= 2;
    final showThird = viewportWidth >= 1220 && totalPicks >= 3;
    final next1 = totalPicks >= 2 ? picks[(activeIdx + 1) % totalPicks] : null;
    final next2 = totalPicks >= 3 ? picks[(activeIdx + 2) % totalPicks] : null;
    final srcName = ctrl.videoSources
        .where((s) => s.$1 == ctrl.activeSourceId)
        .map((s) => s.$2)
        .firstOrNull;

    return SizedBox(
      height: 338,
      child: Stack(
        fit: StackFit.expand,
        children: [
          // 1) Silky 50px Gaussian-blurred Ambient Cinema Glow (extracts color mood, ZERO upscaled pixelation!)
          if (item != null && item.cover.isNotEmpty)
            ClipRect(
              child: Transform.scale(
                scale: 1.18,
                child: ImageFiltered(
                  imageFilter: ImageFilter.blur(sigmaX: 52, sigmaY: 52),
                  child: Opacity(
                    opacity: c.dark ? 0.44 : 0.16,
                    child: Image.network(
                      item.cover,
                      fit: BoxFit.cover,
                      filterQuality: FilterQuality.low,
                      errorBuilder: (_, _, _) => const SizedBox.shrink(),
                    ),
                  ),
                ),
              ),
            )
          else
            Container(
              decoration: BoxDecoration(
                gradient: RadialGradient(
                  center: const Alignment(-0.4, -0.7),
                  radius: 1.25,
                  colors: [c.ambientStart, c.ambientMid, c.bg],
                ),
              ),
            ),

          // Seamless vertical & horizontal editorial vignette into page background
          DecoratedBox(
            decoration: BoxDecoration(
              gradient: LinearGradient(
                begin: Alignment.topCenter,
                end: Alignment.bottomCenter,
                colors: [
                  c.bg.withValues(alpha: c.dark ? 0.62 : 0.74),
                  c.bg.withValues(alpha: c.dark ? 0.26 : 0.46),
                  c.bg.withValues(alpha: c.dark ? 0.78 : 0.90),
                  c.bg,
                  c.bg,
                ],
                stops: const [0.0, 0.30, 0.72, 0.92, 1.0],
              ),
            ),
          ),
          DecoratedBox(
            decoration: BoxDecoration(
              gradient: LinearGradient(
                begin: Alignment.centerLeft,
                end: Alignment.centerRight,
                colors: [
                  c.bg.withValues(alpha: 0.88),
                  c.bg.withValues(alpha: 0.35),
                  c.bg.withValues(alpha: 0.0),
                ],
                stops: const [0.0, 0.52, 1.0],
              ),
            ),
          ),

          // 2) Editorial Left Info + Crisp Native 2:3 Portrait Poster Deck on Right
          if (item != null)
            Positioned(
              left: 92,
              right: 36,
              top: 62,
              bottom: 28,
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.end,
                children: [
                  // Left editorial column
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisAlignment: MainAxisAlignment.end,
                      children: [
                        // Editorial kicker pill
                        Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Container(
                              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                              decoration: BoxDecoration(
                                color: c.accent.withValues(alpha: c.dark ? 0.16 : 0.14),
                                borderRadius: BorderRadius.circular(999),
                                border: Border.all(color: c.accent.withValues(alpha: 0.42)),
                              ),
                              child: Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  Icon(Icons.local_fire_department_rounded, size: 13, color: c.accent),
                                  const SizedBox(width: 4),
                                  Text(
                                    '焦点推荐 #${activeIdx + 1}',
                                    style: TextStyle(
                                      color: c.accent,
                                      fontSize: 11.5,
                                      fontWeight: FontWeight.w800,
                                      fontFamily: IdjFonts.mono, fontFamilyFallback: IdjFonts.monoFallback,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                            if (srcName != null && srcName.isNotEmpty) ...[
                              const SizedBox(width: 8),
                              Text(
                                srcName,
                                style: TextStyle(color: c.secondary, fontSize: 12, fontWeight: FontWeight.w600),
                              ),
                            ],
                          ],
                        ),
                        const SizedBox(height: 12),
                        Text(
                          item.title,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            color: c.text,
                            fontSize: 30,
                            height: 1.15,
                            fontWeight: FontWeight.w800,
                            letterSpacing: -0.5,
                          ),
                        ),
                        const SizedBox(height: 10),
                        Wrap(
                          spacing: 10,
                          runSpacing: 6,
                          crossAxisAlignment: WrapCrossAlignment.center,
                          children: [
                            if (item.score != null && item.score!.isNotEmpty)
                              Text(
                                '${item.score} 分',
                                style: TextStyle(color: c.accentWarm, fontSize: 13.5, fontWeight: FontWeight.w800),
                              ),
                            if (item.displayMeta.isNotEmpty)
                              Text(item.displayMeta, style: TextStyle(color: c.secondary, fontSize: 13)),
                            ...item.tags.take(3).map(
                              (tag) => Container(
                                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                                decoration: BoxDecoration(
                                  color: c.text.withValues(alpha: 0.08),
                                  borderRadius: BorderRadius.circular(999),
                                ),
                                child: Text(tag, style: TextStyle(color: c.secondary, fontSize: 11.5)),
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 18),
                        Row(
                          children: [
                            MouseRegion(
                              cursor: SystemMouseCursors.click,
                              child: GestureDetector(
                                onTap: () => ctrl.openMedia(item),
                                child: ClipRRect(
                                  borderRadius: BorderRadius.circular(999),
                                  child: Container(
                                    height: 42,
                                    color: c.text,
                                    child: Stack(
                                      alignment: Alignment.center,
                                      children: [
                                        Padding(
                                          padding: const EdgeInsets.symmetric(horizontal: 22),
                                          child: Row(
                                            mainAxisSize: MainAxisSize.min,
                                            children: [
                                              Icon(
                                                item.kind == 'comic'
                                                    ? Icons.menu_book_rounded
                                                    : Icons.play_arrow_rounded,
                                                color: c.bg,
                                                size: 20,
                                              ),
                                              const SizedBox(width: 6),
                                              Text(
                                                item.kind == 'comic' ? '开始阅读' : '立即播放',
                                                style: TextStyle(color: c.bg, fontSize: 14, fontWeight: FontWeight.w800),
                                              ),
                                            ],
                                          ),
                                        ),
                                        Positioned(
                                          left: 0,
                                          right: 0,
                                          bottom: 0,
                                          height: 3.5,
                                          child: FractionallySizedBox(
                                            alignment: Alignment.centerLeft,
                                            widthFactor: 0.42,
                                            child: Container(color: c.accent),
                                          ),
                                        ),
                                      ],
                                    ),
                                  ),
                                ),
                              ),
                            ),
                            const SizedBox(width: 10),
                            Builder(
                              builder: (btnCtx) => YMControlSurface(
                                radius: 999,
                                height: 42,
                                padding: const EdgeInsets.symmetric(horizontal: 18),
                                onTap: () {
                                  IdjMotionOrigin.captureDetail(
                                    btnCtx,
                                    borderRadius: 21.0,
                                    coverUrl: item.cover,
                                    title: item.title,
                                  );
                                  ctrl.openDetail(item);
                                },
                                child: Center(
                                  widthFactor: 1.0,
                                  child: Text(
                                    '详情与选集',
                                    style: TextStyle(color: c.text, fontSize: 13.5, fontWeight: FontWeight.w700),
                                  ),
                                ),
                              ),
                            ),
                            const SizedBox(width: 10),
                            YMControlSurface(
                              circle: true,
                              width: 42,
                              height: 42,
                              tooltip: ctrl.isFavorited(item.sid) ? '取消收藏' : '加入收藏',
                              onTap: () => ctrl.toggleFavoriteItem(item),
                              child: Icon(
                                ctrl.isFavorited(item.sid) ? Icons.favorite : Icons.favorite_border,
                                size: 19,
                                color: ctrl.isFavorited(item.sid) ? c.favorite : c.text,
                              ),
                            ),
                            if (totalPicks > 1) ...[
                              const SizedBox(width: 18),
                              Row(
                                mainAxisSize: MainAxisSize.min,
                                children: List.generate(totalPicks, (i) {
                                  final on = i == activeIdx;
                                  return MouseRegion(
                                    cursor: SystemMouseCursors.click,
                                    child: GestureDetector(
                                      onTap: () => setState(() => _heroIdx = i),
                                      child: AnimatedContainer(
                                        duration: const Duration(milliseconds: 180),
                                        width: on ? 22 : 7,
                                        height: 7,
                                        margin: const EdgeInsets.symmetric(horizontal: 3),
                                        decoration: BoxDecoration(
                                          color: on ? c.accent : c.text.withValues(alpha: 0.25),
                                          borderRadius: BorderRadius.circular(999),
                                        ),
                                      ),
                                    ),
                                  );
                                }),
                              ),
                            ],
                          ],
                        ),
                      ],
                    ),
                  ),

                  const SizedBox(width: 28),

                  // Right: Razor-sharp Native 2:3 Portrait Poster Spotlight + Cascading Preview Cards!
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.end,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      _HeroPosterCard(
                        item: item,
                        width: 162,
                        height: 238,
                        active: true,
                        badge: '#${activeIdx + 1}',
                        onTap: () => ctrl.openDetail(item),
                      ),
                      if (showCascade && next1 != null) ...[
                        const SizedBox(width: 12),
                        _HeroPosterCard(
                          item: next1,
                          width: 118,
                          height: 174,
                          active: false,
                          opacity: 0.84,
                          badge: '#${((activeIdx + 1) % totalPicks) + 1}',
                          onTap: () => setState(() => _heroIdx = (activeIdx + 1) % totalPicks),
                        ),
                      ],
                      if (showThird && next2 != null) ...[
                        const SizedBox(width: 10),
                        _HeroPosterCard(
                          item: next2,
                          width: 96,
                          height: 142,
                          active: false,
                          opacity: 0.56,
                          badge: '#${((activeIdx + 2) % totalPicks) + 1}',
                          onTap: () => setState(() => _heroIdx = (activeIdx + 2) % totalPicks),
                        ),
                      ],
                    ],
                  ),
                ],
              ),
            )
          else if (ctrl.loadingHome)
            Positioned(
              left: 92,
              right: 36,
              top: 66,
              bottom: 20,
              child: const YMShimmerScope(
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.end,
                  children: [
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        mainAxisAlignment: MainAxisAlignment.end,
                        children: [
                          YMSkeletonBox(width: 118, height: 24, radius: 999),
                          SizedBox(height: 14),
                          YMSkeletonBox(width: 340, height: 32, radius: 10),
                          SizedBox(height: 12),
                          YMSkeletonBox(width: 220, height: 16, radius: 6),
                          SizedBox(height: 20),
                          Row(
                            children: [
                              YMSkeletonBox(width: 124, height: 42, radius: 999),
                              SizedBox(width: 10),
                              YMSkeletonBox(width: 110, height: 42, radius: 999),
                            ],
                          ),
                        ],
                      ),
                    ),
                    SizedBox(width: 28),
                    YMSkeletonBox(width: 162, height: 238, radius: 16, subtleBorder: true),
                    SizedBox(width: 12),
                    YMSkeletonBox(width: 118, height: 174, radius: 14, subtleBorder: true),
                  ],
                ),
              ),
            ),
        ],
      ),
    );
  }

  Widget _buildAllSourcesFoldedState(IdjColors c, AppController ctrl) {
    return Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 460),
        child: YMDockSurface(
          radius: 20,
          padding: const EdgeInsets.all(26),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(Icons.visibility_off_outlined, color: c.accent, size: 34),
              const SizedBox(height: 12),
              Text('已收起全部首页顶栏片源',
                  style: TextStyle(color: c.text, fontSize: 17, fontWeight: FontWeight.w800)),
              const SizedBox(height: 6),
              Text(
                '当前共安装 ${ctrl.allVideoSources.length} 个片源，全局搜索仍可正常使用；你可以随时恢复或挑选常驻片源。',
                textAlign: TextAlign.center,
                style: TextStyle(color: c.secondary, fontSize: 13, height: 1.5),
              ),
              const SizedBox(height: 18),
              Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  YMControlSurface(
                    radius: 999,
                    focused: true,
                    padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 9),
                    onTap: ctrl.showAllHomeSources,
                    child: Text('恢复全部显示', style: TextStyle(color: c.accent, fontSize: 13, fontWeight: FontWeight.w700)),
                  ),
                  const SizedBox(width: 10),
                  YMControlSurface(
                    radius: 999,
                    padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 9),
                    onTap: () => ctrl.setSourceManageOpen(true),
                    child: Text('打开顶部管理', style: TextStyle(color: c.text, fontSize: 13, fontWeight: FontWeight.w600)),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildCleanEmptyShell(BuildContext context, IdjColors c, AppController ctrl) {
    return Stack(
      children: [
        Positioned(
          top: 0,
          left: 0,
          right: 0,
          height: 360,
          child: DecoratedBox(
            decoration: BoxDecoration(
              gradient: RadialGradient(
                center: const Alignment(-0.4, -0.85),
                radius: 1.2,
                colors: [c.ambientStart, c.ambientMid, c.bg.withValues(alpha: 0.0)],
              ),
            ),
          ),
        ),
        Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 680),
            child: Padding(
              padding: const EdgeInsets.fromLTRB(96, 60, 48, 48),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      ClipRRect(
                        borderRadius: BorderRadius.circular(14),
                        child: Image.asset('assets/app_icon.png', width: 44, height: 44),
                      ),
                      const SizedBox(width: 14),
                      Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            'i短剧 桌面版',
                            style: TextStyle(
                              color: c.text,
                              fontSize: 28,
                              fontWeight: FontWeight.w800,
                              letterSpacing: -0.5,
                            ),
                          ),
                          const SizedBox(height: 2),
                          Text(
                            '纯净插件驱动空壳  ·  支持拖拽导入插件、订阅源、备份或本地视频',
                            style: TextStyle(color: c.secondary, fontSize: 13.5),
                          ),
                        ],
                      ),
                    ],
                  ),
                  const SizedBox(height: 28),
                  Row(
                    children: [
                      Expanded(
                        child: YMTextField(
                          controller: _quickUrlCtrl,
                          placeholder: '粘贴订阅地址 / .idjplugin / MusicFree / M3U 链接',
                          leadingIcon: Icons.link_rounded,
                          onSubmitted: (v) async {
                            final ok = await ctrl.importUrlSmart(v);
                            if (ok) _quickUrlCtrl.clear();
                          },
                        ),
                      ),
                      const SizedBox(width: 10),
                      ImportActionButton(
                        ctrl: ctrl,
                        label: '立即导入',
                        onTap: () async {
                          final ok = await ctrl.importUrlSmart(_quickUrlCtrl.text);
                          if (ok) _quickUrlCtrl.clear();
                        },
                      ),
                    ],
                  ),
                  if (ctrl.importingSource) ...[
                    const SizedBox(height: 10),
                    Text(
                      ctrl.importingElapsedSec >= 8
                          ? '${ctrl.importingStatusText}（${ctrl.importingElapsedSec}s · 当前网络较慢，正在等待响应…）'
                          : '${ctrl.importingStatusText}（${ctrl.importingElapsedSec}s）',
                      style: TextStyle(color: c.accent, fontSize: 12.5, fontWeight: FontWeight.w600),
                    ),
                  ],
                  const SizedBox(height: 16),
                  Wrap(
                    spacing: 10,
                    runSpacing: 10,
                    children: [
                      YMAsyncButton(
                        label: '选择本地插件 / 备份 / 视频',
                        loadingLabel: '正在解析导入…',
                        icon: Icons.folder_open_rounded,
                        radius: 12,
                        height: 40,
                        loading: ctrl.importingSource,
                        padding: const EdgeInsets.symmetric(horizontal: 14),
                        onPressed: _pickLocalPluginOrBackup,
                      ),
                      YMControlSurface(
                        radius: 12,
                        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
                        onTap: () => ctrl.setTab(NavTab.plugins),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Icon(Icons.tune_rounded, size: 16, color: c.secondary),
                            const SizedBox(width: 7),
                            Text('打开片源与设置', style: TextStyle(color: c.text, fontSize: 13, fontWeight: FontWeight.w600)),
                          ],
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ),
        ),
      ],
    );
  }
}

class _ContinueCard extends StatelessWidget {
  final WatchProgress item;
  final VoidCallback onTap;

  const _ContinueCard({required this.item, required this.onTap});

  @override
  Widget build(BuildContext context) {
    final c = context.idj;
    return MouseRegion(
      cursor: SystemMouseCursors.click,
      child: GestureDetector(
        onTap: onTap,
        child: ClipRRect(
          borderRadius: BorderRadius.circular(14),
          child: Stack(
            fit: StackFit.expand,
            children: [
              if (item.cover.isNotEmpty)
                Image.network(item.cover, fit: BoxFit.cover, errorBuilder: (_, _, _) => Container(color: c.surface))
              else
                Container(color: c.surface),
              DecoratedBox(
                decoration: BoxDecoration(
                  gradient: LinearGradient(
                    begin: Alignment.topCenter,
                    end: Alignment.bottomCenter,
                    colors: [Colors.transparent, Colors.black.withValues(alpha: 0.85)],
                  ),
                ),
              ),
              Positioned(
                left: 12,
                right: 12,
                bottom: 12,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      item.title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(color: Colors.white, fontSize: 13.5, fontWeight: FontWeight.w700),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      item.epTitle ?? '第 ${item.ep} 集',
                      style: const TextStyle(color: Color(0xCCFFFFFF), fontSize: 11.5),
                    ),
                  ],
                ),
              ),
              Positioned(
                left: 0,
                right: 0,
                bottom: 0,
                height: 3,
                child: FractionallySizedBox(
                  alignment: Alignment.centerLeft,
                  widthFactor: item.ratio.clamp(0.08, 1.0),
                  child: Container(color: c.accent),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _HeroPosterCard extends StatefulWidget {
  final MediaItem item;
  final double width;
  final double height;
  final bool active;
  final double opacity;
  final String badge;
  final VoidCallback onTap;

  const _HeroPosterCard({
    required this.item,
    required this.width,
    required this.height,
    required this.active,
    this.opacity = 1.0,
    required this.badge,
    required this.onTap,
  });

  @override
  State<_HeroPosterCard> createState() => _HeroPosterCardState();
}

class _HeroPosterCardState extends State<_HeroPosterCard> {
  bool _hover = false;

  @override
  Widget build(BuildContext context) {
    final c = context.idj;
    final radius = widget.active ? 16.0 : 13.0;
    final reduced = IdjMotion.isReducedMotion(context);
    return MouseRegion(
      cursor: SystemMouseCursors.click,
      onEnter: (_) => setState(() => _hover = true),
      onExit: (_) => setState(() => _hover = false),
      child: GestureDetector(
        onTap: () {
          if (widget.active) {
            IdjMotionOrigin.captureDetail(
              context,
              borderRadius: radius,
              coverUrl: widget.item.cover,
              title: widget.item.title,
            );
          }
          widget.onTap();
        },
        child: AnimatedOpacity(
          duration: reduced ? IdjMotion.reducedFade : const Duration(milliseconds: 180),
          opacity: _hover ? 1.0 : widget.opacity,
          child: AnimatedScale(
            duration: reduced ? Duration.zero : const Duration(milliseconds: 180),
            curve: IdjMotion.continuityCurve,
            scale: (!reduced && _hover) ? 1.035 : 1.0,
            child: Container(
              width: widget.width,
              height: widget.height,
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(radius),
                border: Border.all(
                  color: widget.active
                      ? c.accent.withValues(alpha: 0.72)
                      : (_hover ? c.text.withValues(alpha: 0.35) : c.hairline),
                  width: widget.active ? 1.6 : 1.0,
                ),
                boxShadow: [
                  BoxShadow(
                    color: Colors.black.withValues(
                      alpha: c.dark
                          ? (widget.active ? 0.50 : 0.32)
                          : (widget.active ? 0.16 : 0.10),
                    ),
                    blurRadius: widget.active ? (c.dark ? 26 : 16) : (c.dark ? 14 : 10),
                    offset: Offset(0, c.dark ? 10 : 6),
                  ),
                ],
              ),
              child: ClipRRect(
                borderRadius: BorderRadius.circular(radius - 1),
                child: Stack(
                  fit: StackFit.expand,
                  children: [
                    if (widget.item.cover.isNotEmpty)
                      Image.network(
                        widget.item.cover,
                        fit: BoxFit.cover,
                        filterQuality: FilterQuality.high,
                        errorBuilder: (_, _, _) => Container(
                          color: c.surface,
                          alignment: Alignment.center,
                          child: Icon(Icons.movie_outlined, color: c.tertiary, size: 28),
                        ),
                      )
                    else
                      Container(color: c.surface),
                    Positioned(
                      top: 8,
                      left: 8,
                      child: Container(
                        padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 3),
                        decoration: BoxDecoration(
                          color: widget.active ? c.accent : Colors.black.withValues(alpha: 0.65),
                          borderRadius: BorderRadius.circular(999),
                        ),
                        child: Text(
                          widget.badge,
                          style: TextStyle(
                            color: widget.active ? c.onAccent : Colors.white,
                            fontSize: 10.5,
                            fontWeight: FontWeight.w800,
                            fontFamily: IdjFonts.mono, fontFamilyFallback: IdjFonts.monoFallback,
                          ),
                        ),
                      ),
                    ),
                    if (!widget.active)
                      Positioned(
                        left: 0,
                        right: 0,
                        bottom: 0,
                        child: Container(
                          padding: const EdgeInsets.fromLTRB(8, 22, 8, 8),
                          decoration: const BoxDecoration(
                            gradient: LinearGradient(
                              begin: Alignment.topCenter,
                              end: Alignment.bottomCenter,
                              colors: [Colors.transparent, Color(0xD90A0A0C)],
                            ),
                          ),
                          child: Text(
                            widget.item.title,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                              color: Colors.white,
                              fontSize: 11,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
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
