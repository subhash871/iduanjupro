import 'package:material_ui/material_ui.dart';

import '../core/app_controller.dart';
import '../theme/doodle_kit.dart';
import '../theme/idj_theme.dart';
import '../core/novel_models.dart';

/// 宽屏小说（idj1 `type: "novel"`，SPEC_ZH §6.6）。
///
/// 左侧书架（PC 本地行：`pluginId + bookId` + 阅读章节），中间分类与书目，右侧详情/目录，
/// 阅读时铺满正文。正文按需从插件拉取，不在 PC 落章节缓存——与手机端"缓存与书架解耦"保持一致。
class NovelScreen extends StatefulWidget {
  final AppController ctrl;

  const NovelScreen({super.key, required this.ctrl});

  @override
  State<NovelScreen> createState() => _NovelScreenState();
}

class _NovelScreenState extends State<NovelScreen> {
  final TextEditingController _search = TextEditingController();
  final ScrollController _reader = ScrollController();
  String? _lastChapterKey;

  AppController get ctrl => widget.ctrl;

  @override
  void initState() {
    super.initState();
    if (ctrl.novelCategories.isEmpty && ctrl.novelPlugins.isNotEmpty) {
      WidgetsBinding.instance.addPostFrameCallback((_) => ctrl.loadNovelHome(reset: true));
    }
  }

  @override
  void dispose() {
    _search.dispose();
    _reader.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final c = context.idj;
    if (ctrl.novelPlugins.isEmpty) return _noPlugins(c);
    if (ctrl.novelChapter != null || ctrl.loadingNovelChapter || ctrl.novelChapterError != null) {
      return _readerView(c);
    }
    return Padding(
      padding: const EdgeInsets.fromLTRB(92, 18, 28, 18),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _header(c),
          const SizedBox(height: 14),
          Expanded(
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                if (ctrl.novelShelf.isNotEmpty) ...[
                  SizedBox(width: 248, child: _shelfPanel(c)),
                  const SizedBox(width: 18),
                ],
                Expanded(child: _browsePanel(c)),
                if (ctrl.novelDetail != null) ...[
                  const SizedBox(width: 18),
                  SizedBox(width: 360, child: _detailPanel(c)),
                ],
              ],
            ),
          ),
        ],
      ),
    );
  }

  // MARK: - header

  Widget _header(IdjColors c) {
    return Row(
      children: [
        const YMTabIcon(glyph: YMTabGlyph.novel, size: 26, active: true),
        const SizedBox(width: 10),
        Text('小说', style: TextStyle(color: c.text, fontSize: 22, fontWeight: FontWeight.w800)),
        const SizedBox(width: 14),
        Expanded(
          child: SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: Row(
              children: [
                for (final p in ctrl.novelPlugins) ...[
                  YMControlSurface(
                    radius: 999,
                    padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
                    onTap: () => ctrl.selectNovelPlugin(p.id),
                    child: Text(
                      p.name,
                      style: TextStyle(
                        color: p.id == ctrl.novelPluginId ? c.accent : c.text,
                        fontSize: 13,
                        fontWeight: p.id == ctrl.novelPluginId ? FontWeight.w800 : FontWeight.w600,
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                ],
              ],
            ),
          ),
        ),
        const SizedBox(width: 10),
        SizedBox(
          width: 240,
          height: 38,
          child: TextField(
            controller: _search,
            style: TextStyle(color: c.text, fontSize: 13),
            textInputAction: TextInputAction.search,
            onSubmitted: (v) async {
              await ctrl.searchNovel(v);
              await ctrl.loadNovelShelf();
            },
            decoration: InputDecoration(
              isDense: true,
              hintText: '搜书名 / 作者',
              hintStyle: TextStyle(color: c.tertiary, fontSize: 13),
              prefixIcon: Icon(Icons.search, size: 18, color: c.tertiary),
              filled: true,
              fillColor: c.controlBg,
              contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
              border: OutlineInputBorder(borderRadius: BorderRadius.circular(14), borderSide: BorderSide.none),
            ),
          ),
        ),
      ],
    );
  }

  // MARK: - shelf

  Widget _shelfPanel(IdjColors c) {
    return Container(
      decoration: BoxDecoration(color: c.surface, borderRadius: BorderRadius.circular(18), border: Border.all(color: c.hairline)),
      padding: const EdgeInsets.symmetric(vertical: 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 14),
            child: Row(
              children: [
                Text('最近阅读', style: TextStyle(color: c.text, fontSize: 14, fontWeight: FontWeight.w800)),
                const Spacer(),
                Text('${ctrl.novelShelf.length}', style: TextStyle(color: c.tertiary, fontSize: 12)),
                const SizedBox(width: 6),
                InkWell(
                  onTap: () => ctrl.clearNovelCache(pluginId: ctrl.novelPluginId),
                  child: Padding(
                    padding: const EdgeInsets.all(3),
                    child: Icon(Icons.cleaning_services_outlined, size: 15, color: c.tertiary),
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 8),
          Expanded(
            child: ListView.builder(
              padding: const EdgeInsets.symmetric(horizontal: 8),
              itemCount: ctrl.novelShelf.length,
              itemBuilder: (context, i) {
                final row = ctrl.novelShelf[i];
                return InkWell(
                  borderRadius: BorderRadius.circular(12),
                  onTap: () => ctrl.resumeNovelShelfEntry(row),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 8),
                    child: Row(
                      children: [
                        _cover(c, row.cover, row.title, width: 38, height: 52),
                        const SizedBox(width: 10),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(row.title, maxLines: 1, overflow: TextOverflow.ellipsis,
                                  style: TextStyle(color: c.text, fontSize: 13, fontWeight: FontWeight.w700)),
                              const SizedBox(height: 3),
                              Text(row.progressLabel, maxLines: 1, overflow: TextOverflow.ellipsis,
                                  style: TextStyle(color: c.secondary, fontSize: 11.5)),
                            ],
                          ),
                        ),
                        InkWell(
                          onTap: () => ctrl.removeNovelShelfEntry(row),
                          child: Padding(
                            padding: const EdgeInsets.all(4),
                            child: Icon(Icons.close, size: 14, color: c.tertiary),
                          ),
                        ),
                      ],
                    ),
                  ),
                );
              },
            ),
          ),
        ],
      ),
    );
  }

  // MARK: - browse

  Widget _browsePanel(IdjColors c) {
    final groups = ctrl.novelGroups;
    final cats = ctrl.novelGroupCategories;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (groups.length > 1)
          SizedBox(
            height: 32,
            child: ListView.separated(
              scrollDirection: Axis.horizontal,
              itemCount: groups.length,
              separatorBuilder: (_, _) => const SizedBox(width: 8),
              itemBuilder: (context, i) {
                final g = groups[i];
                final on = g == ctrl.novelGroup;
                return YMControlSurface(
                  radius: 999,
                  padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                  onTap: () {
                    final first = ctrl.novelCategories.firstWhere((x) => (x.resolvedGroup ?? '分类') == g, orElse: () => ctrl.novelCategories.first);
                    ctrl.selectNovelCategory(first.id);
                  },
                  child: Text(g, style: TextStyle(color: on ? c.accent : c.secondary, fontSize: 12.5, fontWeight: on ? FontWeight.w800 : FontWeight.w600)),
                );
              },
            ),
          ),
        if (cats.isNotEmpty) ...[
          const SizedBox(height: 8),
          SizedBox(
            height: 32,
            child: ListView.separated(
              scrollDirection: Axis.horizontal,
              itemCount: cats.length,
              separatorBuilder: (_, _) => const SizedBox(width: 8),
              itemBuilder: (context, i) {
                final cat = cats[i];
                final on = cat.id == ctrl.novelCategoryId;
                return YMControlSurface(
                  radius: 999,
                  padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                  onTap: () => ctrl.selectNovelCategory(cat.id),
                  child: Text(cat.name, style: TextStyle(color: on ? c.accent : c.secondary, fontSize: 12.5, fontWeight: on ? FontWeight.w800 : FontWeight.w600)),
                );
              },
            ),
          ),
        ],
        const SizedBox(height: 12),
        Expanded(child: _bookGrid(c)),
      ],
    );
  }

  Widget _bookGrid(IdjColors c) {
    if (ctrl.loadingNovel && ctrl.novelItems.isEmpty) {
      return Center(child: CircularProgressIndicator(strokeWidth: 2.4, color: c.accent));
    }
    if (ctrl.novelError != null && ctrl.novelItems.isEmpty) {
      return Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text('这个插件暂时不可用', style: TextStyle(color: c.text, fontSize: 14, fontWeight: FontWeight.w700)),
            const SizedBox(height: 6),
            Text(ctrl.novelError!, textAlign: TextAlign.center, style: TextStyle(color: c.secondary, fontSize: 12)),
            const SizedBox(height: 12),
            YMControlSurface(
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
              onTap: () => ctrl.loadNovelHome(reset: true),
              child: Text('重试', style: TextStyle(color: c.accent, fontSize: 13, fontWeight: FontWeight.w700)),
            ),
          ],
        ),
      );
    }
    if (ctrl.novelItems.isEmpty) {
      return Center(child: Text('这个分类没有返回书籍', style: TextStyle(color: c.secondary, fontSize: 13)));
    }
    return NotificationListener<ScrollNotification>(
      onNotification: (n) {
        if (n.metrics.pixels >= n.metrics.maxScrollExtent - 400 && ctrl.novelHasMore) ctrl.loadMoreNovel();
        return false;
      },
      child: GridView.builder(
        padding: EdgeInsets.zero,
        gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(
          maxCrossAxisExtent: 150,
          mainAxisSpacing: 16,
          crossAxisSpacing: 14,
          childAspectRatio: 0.52,
        ),
        itemCount: ctrl.novelItems.length,
        itemBuilder: (context, i) {
          final item = ctrl.novelItems[i];
          return InkWell(
            borderRadius: BorderRadius.circular(12),
            onTap: () => ctrl.openNovelDetail(item),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                AspectRatio(aspectRatio: 0.72, child: _cover(c, item.cover, item.title)),
                const SizedBox(height: 7),
                Text(item.title, maxLines: 1, overflow: TextOverflow.ellipsis,
                    style: TextStyle(color: c.text, fontSize: 13, fontWeight: FontWeight.w700)),
                const SizedBox(height: 2),
                Text(item.subtitle.isEmpty ? (item.remarks.isEmpty ? ' ' : item.remarks) : item.subtitle,
                    maxLines: 1, overflow: TextOverflow.ellipsis,
                    style: TextStyle(color: c.secondary, fontSize: 11)),
              ],
            ),
          );
        },
      ),
    );
  }

  // MARK: - detail

  Widget _detailPanel(IdjColors c) {
    final info = ctrl.novelDetailInfo;
    final item = ctrl.novelDetail!;
    return Container(
      decoration: BoxDecoration(color: c.surface, borderRadius: BorderRadius.circular(18), border: Border.all(color: c.hairline)),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(14, 12, 8, 10),
            child: Row(
              children: [
                Expanded(
                  child: Text(info?.title.isNotEmpty == true ? info!.title : item.title,
                      maxLines: 2, overflow: TextOverflow.ellipsis,
                      style: TextStyle(color: c.text, fontSize: 16, fontWeight: FontWeight.w800)),
                ),
                InkWell(
                  onTap: ctrl.closeNovelDetail,
                  child: Padding(padding: const EdgeInsets.all(6), child: Icon(Icons.close, size: 16, color: c.tertiary)),
                ),
              ],
            ),
          ),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 14),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                _cover(c, info?.cover.isNotEmpty == true ? info!.cover : item.cover, item.title, width: 76, height: 104),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      if ((info?.author ?? item.author).isNotEmpty)
                        Text(info?.author ?? item.author, style: TextStyle(color: c.secondary, fontSize: 12.5)),
                      const SizedBox(height: 4),
                      Text(info?.meta.isNotEmpty == true ? info!.meta : (item.status.isEmpty ? '—' : item.status),
                          style: TextStyle(color: c.tertiary, fontSize: 11.5)),
                      const SizedBox(height: 8),
                      YMControlSurface(
                        radius: 999,
                        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 7),
                        onTap: ctrl.novelChapters.isEmpty ? null : () => ctrl.openNovelChapter(0),
                        child: Text(ctrl.novelChapters.isEmpty ? '目录加载中…' : '开始阅读',
                            style: TextStyle(color: c.accent, fontSize: 12.5, fontWeight: FontWeight.w800)),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
          if ((info?.desc ?? '').trim().isNotEmpty)
            Padding(
              padding: const EdgeInsets.fromLTRB(14, 12, 14, 0),
              child: Text(info!.desc, maxLines: 6, overflow: TextOverflow.ellipsis,
                  style: TextStyle(color: c.secondary, fontSize: 12, height: 1.5)),
            ),
          const SizedBox(height: 10),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 14),
            child: Row(
              children: [
                _panelTab(c, '目录 ${ctrl.novelChapters.length}', !ctrl.novelReviewsOpen, () {
                  if (ctrl.novelReviewsOpen) ctrl.closeNovelReviews();
                }),
                const SizedBox(width: 8),
                if (ctrl.novelCapability('reviews'))
                  _panelTab(c, '书评', ctrl.novelReviewsOpen, () => ctrl.openNovelReviews()),
              ],
            ),
          ),
          const SizedBox(height: 6),
          Expanded(
            child: ctrl.novelReviewsOpen
                ? _reviewsPanel(c)
                : ctrl.loadingNovelDetail
                    ? Center(child: CircularProgressIndicator(strokeWidth: 2.2, color: c.accent))
                    : ctrl.novelDetailError != null
                    ? Padding(
                        padding: const EdgeInsets.all(14),
                        child: Text(ctrl.novelDetailError!, style: TextStyle(color: c.danger, fontSize: 12)),
                      )
                    : ListView.builder(
                        padding: const EdgeInsets.only(bottom: 12),
                        itemCount: ctrl.novelChapters.length,
                        itemBuilder: (context, i) {
                          final ch = ctrl.novelChapters[i];
                          return InkWell(
                            onTap: () => ctrl.openNovelChapter(i),
                            child: Padding(
                              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 9),
                              child: Row(
                                children: [
                                  Expanded(
                                    child: Text(ch.title, maxLines: 1, overflow: TextOverflow.ellipsis,
                                        style: TextStyle(color: c.text, fontSize: 12.5)),
                                  ),
                                  if (ch.isVip)
                                    Container(
                                      padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 1),
                                      decoration: BoxDecoration(color: c.accentSoft, borderRadius: BorderRadius.circular(4)),
                                      child: Text('VIP', style: TextStyle(color: c.accent, fontSize: 9.5, fontWeight: FontWeight.w800)),
                                    ),
                                ],
                              ),
                            ),
                          );
                        },
                      ),
          ),
        ],
      ),
    );
  }

  Widget _panelTab(IdjColors c, String label, bool on, VoidCallback onTap) {
    return YMControlSurface(
      radius: 999,
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
      onTap: onTap,
      child: Text(label, style: TextStyle(color: on ? c.accent : c.secondary, fontSize: 12, fontWeight: on ? FontWeight.w800 : FontWeight.w600)),
    );
  }

  /// 书评 / 段评（只读）：插件返回什么就展示什么，不发评、不点赞。
  Widget _reviewsPanel(IdjColors c) {
    final para = ctrl.novelParaIndex;
    if (ctrl.loadingNovelReviews && ctrl.novelReviews.isEmpty) {
      return Center(child: CircularProgressIndicator(strokeWidth: 2.2, color: c.accent));
    }
    if (ctrl.novelReviewsError != null && ctrl.novelReviews.isEmpty) {
      return Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('读取失败', style: TextStyle(color: c.text, fontSize: 13, fontWeight: FontWeight.w700)),
            const SizedBox(height: 6),
            Text(ctrl.novelReviewsError!, style: TextStyle(color: c.danger, fontSize: 12)),
            const SizedBox(height: 10),
            YMControlSurface(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
              onTap: () => para == null ? ctrl.openNovelReviews() : ctrl.reloadNovelParagraphComments(),
              child: Text('重试', style: TextStyle(color: c.accent, fontSize: 12.5, fontWeight: FontWeight.w700)),
            ),
          ],
        ),
      );
    }
    if (ctrl.novelReviews.isEmpty) {
      return Center(
        child: Text(para == null ? '还没有书评' : '这一段还没有段评', style: TextStyle(color: c.secondary, fontSize: 12.5)),
      );
    }
    return ListView.builder(
      padding: const EdgeInsets.only(bottom: 12),
      itemCount: ctrl.novelReviews.length + 1,
      itemBuilder: (context, i) {
        if (i == ctrl.novelReviews.length) {
          if (!ctrl.novelReviewsHasMore) return const SizedBox(height: 8);
          return Padding(
            padding: const EdgeInsets.all(10),
            child: Center(
              child: YMControlSurface(
                padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
                onTap: () => para == null ? ctrl.openNovelReviews(reset: false) : ctrl.loadMoreNovelParagraphComments(),
                child: Text('加载更多', style: TextStyle(color: c.accent, fontSize: 12.5, fontWeight: FontWeight.w700)),
              ),
            ),
          );
        }
        final r = ctrl.novelReviews[i];
        return Padding(
          padding: const EdgeInsets.fromLTRB(14, 8, 14, 8),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Text(r.author.isEmpty ? '匿名' : r.author,
                      style: TextStyle(color: c.text, fontSize: 12.5, fontWeight: FontWeight.w700)),
                  if (r.rating != null) ...[
                    const SizedBox(width: 6),
                    Text(r.rating!.toStringAsFixed(1), style: TextStyle(color: c.tertiary, fontSize: 11)),
                  ],
                  const Spacer(),
                  if (r.dateLabel.isNotEmpty) Text(r.dateLabel, style: TextStyle(color: c.tertiary, fontSize: 10.5)),
                ],
              ),
              const SizedBox(height: 4),
              Text(r.content, style: TextStyle(color: c.secondary, fontSize: 12.5, height: 1.55)),
              if (r.likes > 0) ...[
                const SizedBox(height: 4),
                Text('${r.likes} 人赞同', style: TextStyle(color: c.tertiary, fontSize: 10.5)),
              ],
            ],
          ),
        );
      },
    );
  }

  // MARK: - reader

  Widget _readerView(IdjColors c) {
    final book = ctrl.novelDetail;
    final total = ctrl.novelChapters.length;
    final index = ctrl.novelChapterIndex;
    final content = ctrl.novelChapter;
    final key = '${book?.id}:$index';
    if (content != null && key != _lastChapterKey) {
      _lastChapterKey = key;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (_reader.hasClients) _reader.jumpTo(0);
      });
    }
    return Container(
      color: c.bg,
      child: Column(
        children: [
          Container(
            height: 54,
            padding: const EdgeInsets.symmetric(horizontal: 18),
            decoration: BoxDecoration(border: Border(bottom: BorderSide(color: c.hairline))),
            child: Row(
              children: [
                YMControlSurface(
                  radius: 999,
                  padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
                  onTap: ctrl.closeNovelReader,
                  child: Row(children: [
                    Icon(Icons.arrow_back, size: 15, color: c.text),
                    const SizedBox(width: 6),
                    Text('返回', style: TextStyle(color: c.text, fontSize: 12.5, fontWeight: FontWeight.w700)),
                  ]),
                ),
                const SizedBox(width: 14),
                Expanded(
                  child: Text(
                    [book?.title ?? '', total > 0 ? '第 ${index + 1} / $total 章' : '', ctrl.novelChapters.length > index ? ctrl.novelChapters[index].title : '']
                        .where((s) => s.isNotEmpty)
                        .join(' · '),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(color: c.text, fontSize: 13, fontWeight: FontWeight.w700),
                  ),
                ),
                if (ctrl.novelAudioAvailable)
                  _navButton(
                    c,
                    ctrl.novelAudioOpen ? '关闭听书' : '听书',
                    false,
                    () => ctrl.novelAudioOpen ? ctrl.closeNovelAudio() : ctrl.openNovelAudio(),
                  ),
                if (ctrl.novelAudioAvailable) const SizedBox(width: 8),
                _navButton(c, '上一章', index <= 0, () => ctrl.openNovelChapter(index - 1)),
                const SizedBox(width: 8),
                _navButton(c, '下一章', index >= total - 1, () => ctrl.openNovelChapter(index + 1)),
              ],
            ),
          ),
          if (ctrl.novelAudioOpen) _audioBar(c),
          Expanded(
            child: ctrl.novelParaIndex != null
                ? Row(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Expanded(child: _readerBody(c, content, index, total)),
                      Container(
                        width: 320,
                        decoration: BoxDecoration(border: Border(left: BorderSide(color: c.hairline))),
                        child: _paragraphPanel(c),
                      ),
                    ],
                  )
                : _readerBody(c, content, index, total),
          ),
        ],
      ),
    );
  }

  /// 听书条：播放/暂停、进度拖动、音色切换；章节切换时控制器会自动重新取址。
  Widget _audioBar(IdjColors c) {
    final total = ctrl.novelAudioDuration;
    final pos = ctrl.novelAudioPosition.clamp(0.0, total <= 0 ? 0.0 : total);
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 8),
      decoration: BoxDecoration(color: c.surface, border: Border(bottom: BorderSide(color: c.hairline))),
      child: Row(
        children: [
          IconButton(
            onPressed: ctrl.novelAudioLoading ? null : ctrl.toggleNovelAudioPlay,
            iconSize: 26,
            color: c.accent,
            icon: Icon(ctrl.novelAudioLoading
                ? Icons.hourglass_empty
                : (ctrl.novelAudioPlaying ? Icons.pause_circle_filled : Icons.play_circle_filled)),
            tooltip: ctrl.novelAudioPlaying ? '暂停' : '播放',
          ),
          const SizedBox(width: 6),
          if (ctrl.novelAudioLoading)
            Expanded(child: Text('正在向插件取音频…', style: TextStyle(color: c.secondary, fontSize: 12)))
          else if (ctrl.novelAudioError != null)
            Expanded(
              child: Text(ctrl.novelAudioError!, maxLines: 1, overflow: TextOverflow.ellipsis,
                  style: TextStyle(color: c.danger, fontSize: 12)),
            )
          else ...[
            Text(_timeLabel(pos), style: TextStyle(color: c.tertiary, fontSize: 11.5)),
            Expanded(
              child: SliderTheme(
                data: SliderTheme.of(context).copyWith(trackHeight: 2, thumbShape: const RoundSliderThumbShape(enabledThumbRadius: 5)),
                child: Slider(
                  value: total <= 0 ? 0 : pos.clamp(0, total),
                  max: total <= 0 ? 1 : total,
                  activeColor: c.accent,
                  inactiveColor: c.hairline,
                  onChanged: total <= 0 ? null : (v) => ctrl.seekNovelAudio(v),
                ),
              ),
            ),
            Text(_timeLabel(total), style: TextStyle(color: c.tertiary, fontSize: 11.5)),
          ],
          if (ctrl.novelAudioTones.length > 1) ...[
            const SizedBox(width: 8),
            PopupMenuButton<String>(
              tooltip: '音色',
              onSelected: ctrl.selectNovelAudioTone,
              itemBuilder: (_) => [
                for (final tone in ctrl.novelAudioTones)
                  PopupMenuItem(value: tone.id, child: Text(tone.name)),
              ],
              child: Row(children: [
                Icon(Icons.record_voice_over, size: 16, color: c.secondary),
                const SizedBox(width: 4),
                Text('音色', style: TextStyle(color: c.secondary, fontSize: 12)),
              ]),
            ),
          ],
          const SizedBox(width: 6),
          IconButton(
            onPressed: ctrl.closeNovelAudio,
            iconSize: 18,
            color: c.tertiary,
            icon: const Icon(Icons.close),
            tooltip: '关闭听书',
          ),
        ],
      ),
    );
  }

  String _timeLabel(double seconds) {
    if (seconds <= 0 || !seconds.isFinite) return '00:00';
    final total = seconds.round();
    final m = (total ~/ 60).toString().padLeft(2, '0');
    final s = (total % 60).toString().padLeft(2, '0');
    return '$m:$s';
  }

  Widget _paragraphPanel(IdjColors c) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(14, 12, 8, 6),
          child: Row(
            children: [
              Text('第 ${(ctrl.novelParaIndex ?? 0) + 1} 段 · 段评', style: TextStyle(color: c.text, fontSize: 13, fontWeight: FontWeight.w800)),
              const Spacer(),
              InkWell(
                onTap: () {
                  ctrl.closeNovelParagraphComments();
                  setState(() {});
                },
                child: Padding(padding: const EdgeInsets.all(6), child: Icon(Icons.close, size: 15, color: c.tertiary)),
              ),
            ],
          ),
        ),
        Expanded(child: _reviewsPanel(c)),
      ],
    );
  }

  Widget _readerBody(IdjColors c, NovelContent? content, int index, int total) {
    if (ctrl.loadingNovelChapter && content == null) {
      return Center(child: CircularProgressIndicator(strokeWidth: 2.4, color: c.accent));
    }
    if (ctrl.novelChapterError != null) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text('本章加载失败', style: TextStyle(color: c.text, fontSize: 14, fontWeight: FontWeight.w700)),
              const SizedBox(height: 6),
              Text(ctrl.novelChapterError!, textAlign: TextAlign.center, style: TextStyle(color: c.secondary, fontSize: 12)),
              const SizedBox(height: 12),
              YMControlSurface(
                padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
                onTap: () => ctrl.openNovelChapter(index),
                child: Text('重试', style: TextStyle(color: c.accent, fontSize: 13, fontWeight: FontWeight.w700)),
              ),
            ],
          ),
        ),
      );
    }
    final paragraphs = content?.paragraphs ?? const <NovelParagraph>[];
    final lines = paragraphs.isNotEmpty ? paragraphs.map((p) => p.text).toList() : (content?.lines ?? const <String>[]);
    final canComment = ctrl.novelCapability('paragraphComments');
    final chapterTitle = total > index ? ctrl.novelChapters[index].title : '';
    return Scrollbar(
      controller: _reader,
      child: LayoutBuilder(builder: (context, constraints) {
        // 宽屏双栏：按字数均衡切成左右两栏（少于 4 段时保持单栏居中，不压扁到左半屏）。
        final twoColumn = constraints.maxWidth >= 1180 && lines.length >= 4;
        final blocks = _paragraphBlocks(c, lines, paragraphs, canComment);
        final split = _balancedSplit(lines);
        return ListView(
          controller: _reader,
          padding: const EdgeInsets.fromLTRB(0, 26, 0, 80),
          children: [
            Center(
              child: ConstrainedBox(
                constraints: BoxConstraints(maxWidth: twoColumn ? 1120 : 760),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    if (chapterTitle.isNotEmpty)
                      Padding(
                        padding: const EdgeInsets.only(bottom: 18),
                        child: Text(chapterTitle,
                            style: TextStyle(color: c.text, fontSize: 19, fontWeight: FontWeight.w800, height: 1.4)),
                      ),
                    if (twoColumn)
                      Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: blocks.sublist(0, split))),
                          const SizedBox(width: 36),
                          Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: blocks.sublist(split))),
                        ],
                      )
                    else
                      Column(crossAxisAlignment: CrossAxisAlignment.start, children: blocks),
                    for (final url in content?.images ?? const <String>[])
                      Padding(
                        padding: const EdgeInsets.only(top: 6, bottom: 14),
                        child: ClipRRect(
                          borderRadius: BorderRadius.circular(10),
                          child: Image.network(
                            url,
                            fit: BoxFit.fitWidth,
                            errorBuilder: (_, _, _) => Container(
                              height: 120,
                              alignment: Alignment.center,
                              color: c.elevated,
                              child: Text('插图加载失败', style: TextStyle(color: c.tertiary, fontSize: 12)),
                            ),
                          ),
                        ),
                      ),
                    if (canComment && lines.isNotEmpty)
                      Padding(
                        padding: const EdgeInsets.only(top: 2, bottom: 8),
                        child: Text('点任意段落查看段评（只读）', style: TextStyle(color: c.tertiary, fontSize: 11.5)),
                      ),
                    if (content?.authorNote.trim().isNotEmpty == true)
                      Padding(
                        padding: const EdgeInsets.only(top: 4),
                        child: Text('作者的话：${content!.authorNote}',
                            style: TextStyle(color: c.secondary, fontSize: 12.5, height: 1.6)),
                      ),
                    const SizedBox(height: 26),
                    Row(
                      children: [
                        Expanded(child: _navButton(c, '上一章', index <= 0, () => ctrl.openNovelChapter(index - 1), expand: true)),
                        const SizedBox(width: 12),
                        Expanded(child: _navButton(c, '下一章', index >= total - 1, () => ctrl.openNovelChapter(index + 1), expand: true)),
                      ],
                    ),
                  ],
                ),
              ),
            ),
          ],
        );
      }),
    );
  }

  /// 段落视图（可点击看段评）；有 `paragraphs` 时按真实 `p.index` 绑定段评与计数。
  List<Widget> _paragraphBlocks(IdjColors c, List<String> lines, List<NovelParagraph> paragraphs, bool canComment) {
    return [
      for (var i = 0; i < lines.length; i++)
        Builder(builder: (_) {
          final para = i < paragraphs.length ? paragraphs[i] : null;
          final paraIdx = para?.index ?? i;
          final count = para?.commentCount ?? 0;
          return InkWell(
            borderRadius: BorderRadius.circular(8),
            onTap: canComment && paragraphs.isNotEmpty ? () => ctrl.toggleNovelParagraphComments(paraIdx) : null,
            child: Padding(
              padding: const EdgeInsets.only(bottom: 14),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Expanded(child: Text(lines[i], style: TextStyle(color: c.text, fontSize: 15.5, height: 1.85))),
                  if (count > 0)
                    Padding(
                      padding: const EdgeInsets.only(left: 8, top: 4),
                      child: Container(
                        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                        decoration: BoxDecoration(color: c.accentSoft, borderRadius: BorderRadius.circular(6)),
                        child: Text('$count', style: TextStyle(color: c.accent, fontSize: 10.5, fontWeight: FontWeight.w800)),
                      ),
                    ),
                ],
              ),
            ),
          );
        }),
    ];
  }

  /// 双栏平衡点：按字符数累加到一半处（至少各留 1 段）。
  int _balancedSplit(List<String> lines) {
    if (lines.length < 4) return lines.length;
    final totalChars = lines.fold<int>(0, (sum, l) => sum + l.length);
    var acc = 0;
    for (var i = 0; i < lines.length - 1; i++) {
      acc += lines[i].length;
      if (acc >= totalChars ~/ 2) return (i + 1).clamp(1, lines.length - 1);
    }
    return lines.length ~/ 2;
  }

  Widget _navButton(IdjColors c, String label, bool disabled, VoidCallback onTap, {bool expand = false}) {
    return YMControlSurface(
      radius: 999,
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
      onTap: disabled ? null : onTap,
      child: expand
          ? Center(child: Text(label, style: TextStyle(color: disabled ? c.tertiary : c.accent, fontSize: 12.5, fontWeight: FontWeight.w700)))
          : Text(label, style: TextStyle(color: disabled ? c.tertiary : c.accent, fontSize: 12.5, fontWeight: FontWeight.w700)),
    );
  }

  // MARK: - shared

  Widget _cover(IdjColors c, String url, String title, {double? width, double? height}) {
    Widget inner;
    if (url.isEmpty) {
      inner = Container(
        color: c.elevated,
        alignment: Alignment.center,
        child: Text(title.isEmpty ? '书' : title.characters.first,
            style: TextStyle(color: c.tertiary, fontSize: 16, fontWeight: FontWeight.w800)),
      );
    } else {
      inner = Image.network(
        url,
        fit: BoxFit.cover,
        errorBuilder: (_, _, _) => Container(color: c.elevated),
      );
    }
    return ClipRRect(
      borderRadius: BorderRadius.circular(9),
      child: SizedBox(width: width, height: height, child: inner),
    );
  }

  Widget _noPlugins(IdjColors c) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(92, 24, 36, 24),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 620),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const YMTabIcon(glyph: YMTabGlyph.novel, size: 42, active: true),
              const SizedBox(height: 16),
              Text('还没有小说插件', style: TextStyle(color: c.text, fontSize: 20, fontWeight: FontWeight.w800)),
              const SizedBox(height: 8),
              Text(
                '在「插件」页安装一个 type 为 novel 的 .idjplugin 插件后，\n这里会出现它自己的分类、目录与正文。',
                textAlign: TextAlign.center,
                style: TextStyle(color: c.secondary, fontSize: 13, height: 1.6),
              ),
              const SizedBox(height: 18),
              YMControlSurface(
                radius: 999,
                padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 9),
                onTap: () => ctrl.setTab(NavTab.plugins),
                child: Text('去安装插件', style: TextStyle(color: c.accent, fontSize: 13, fontWeight: FontWeight.w700)),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
