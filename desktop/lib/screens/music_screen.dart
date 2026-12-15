import 'dart:async';
import 'dart:ui';
import 'package:material_ui/material_ui.dart';
import '../core/app_controller.dart';
import '../core/models.dart';
import '../theme/doodle_kit.dart';
import '../theme/idj_theme.dart';
import '../theme/skeleton_kit.dart';
import '../widgets/add_music_source_dialog.dart';
import '../widgets/desktop_chrome.dart';
import 'detail_actor_screens.dart';
import 'music_now_playing_overlay.dart';

// ==================== Coda × iDuanJu Fused Design Tokens (Music-Only) ====================

class _CodaPalette {
  static Color accent(IdjColors c) => c.accent;
  static Color onAccent(IdjColors c) => c.onAccent;
  static Color accentDeep(IdjColors c) => c.dark ? const Color(0xFF4F8E1A) : const Color(0xFF394E00);
  static Color heart(IdjColors c) => const Color(0xFFFF5FA8);

  static LinearGradient accentGradient(IdjColors c) => LinearGradient(
        colors: c.dark
            ? [c.accent, const Color(0xFF5CD65C)]
            : [const Color(0xFF648A06), c.accent],
        begin: Alignment.topLeft,
        end: Alignment.bottomRight,
      );

  static const LinearGradient heartGradient = LinearGradient(
    colors: [Color(0xFFFF6BB3), Color(0xFFD62B72)],
    begin: Alignment.topLeft,
    end: Alignment.bottomRight,
  );

  static const List<Color> limeMixPalette = [
    Color(0xFF82DE24),
    Color(0xFFC8F542),
    Color(0xFF246212),
    Color(0xFF5CD65C),
  ];
  static const List<Color> oceanMixPalette = [
    Color(0xFF00A8E8),
    Color(0xFF5CE1E6),
    Color(0xFF0A4B78),
    Color(0xFF48CAE4),
  ];
  static const List<Color> heartMixPalette = [
    Color(0xFFFF5FA8),
    Color(0xFFFF9AC7),
    Color(0xFFB81D66),
    Color(0xFFFF7EB6),
  ];

  static Color canvas(IdjColors c) => c.bg;
  static Color card(IdjColors c) => c.surface;
  static Color fill(IdjColors c) => c.dark ? const Color(0x16FFFFFF) : const Color(0x0D000000);
  static Color hairline(IdjColors c) => c.hairline;
  static Color primaryCTA(IdjColors c) => c.dark ? c.accent : const Color(0xFF141416);
  static Color onPrimaryCTA(IdjColors c) => c.dark ? c.onAccent : Colors.white;

  static List<Color> platformColors(String label) {
    final l = label.toLowerCase();
    if (l.contains('qq')) {
      return const [Color(0xFF12B86E), Color(0xFFF5CC1B), Color(0xFF0B8F72), Color(0xFF8ED65A)];
    }
    if (l.contains('酷狗') || l.contains('kugou')) {
      return const [Color(0xFF0062FF), Color(0xFF5FB2FF), Color(0xFF0040C2), Color(0xFF8FB4FF)];
    }
    if (l.contains('汽水') || l.contains('qishui')) {
      return const [Color(0xFF18A83A), Color(0xFF9AD03A), Color(0xFF0B5A2C), Color(0xFF22B3A0)];
    }
    if (l.contains('波点') || l.contains('bodian')) {
      return const [Color(0xFF05C995), Color(0xFF3FD9B4), Color(0xFF067A63), Color(0xFF7FE3C6)];
    }
    if (l.contains('nas') || l.contains('navidrome') || l.contains('emby')) {
      return const [Color(0xFF5B5CE6), Color(0xFF9E8CFF), Color(0xFF312E91), Color(0xFF7CC6FE)];
    }
    return limeMixPalette;
  }
}

const List<({String id, String title, IconData icon, List<Color> colors, String keyword})> _kCodaMoods = [
  (id: 'default', title: '默认漫游', icon: Icons.auto_awesome_rounded, colors: [Color(0xFF18A83A), Color(0xFF9AD03A), Color(0xFF0B5A2C)], keyword: ''),
  (id: 'focus', title: '专注', icon: Icons.center_focus_strong_rounded, colors: [Color(0xFF0A8BFF), Color(0xFF5FD6FF), Color(0xFF00409E)], keyword: '纯音乐 专注'),
  (id: 'emo', title: '深夜 EMO', icon: Icons.nights_stay_rounded, colors: [Color(0xFF3D2C8D), Color(0xFF916BBF), Color(0xFF1C0C5B)], keyword: '深夜 伤感'),
  (id: 'drive', title: '驾车', icon: Icons.directions_car_rounded, colors: [Color(0xFF3060E0), Color(0xFF78B4FF), Color(0xFF12308C)], keyword: '车载 节奏'),
  (id: 'heal', title: '治愈', icon: Icons.spa_rounded, colors: [Color(0xFF00B596), Color(0xFF7FE8C8), Color(0xFF045E5C)], keyword: '治愈 轻柔'),
  (id: 'chill', title: 'Chill', icon: Icons.local_cafe_rounded, colors: [Color(0xFFE056A1), Color(0xFFFF9EC7), Color(0xFF8F1D5C)], keyword: 'Chill R&B'),
  (id: 'sport', title: '运动燃脂', icon: Icons.local_fire_department_rounded, colors: [Color(0xFFEC4949), Color(0xFFFF8A7A), Color(0xFF9E1924)], keyword: '运动 燃'),
  (id: 'nostalgic', title: '怀旧经典', icon: Icons.mic_external_on_rounded, colors: [Color(0xFFC98A2E), Color(0xFFF5D076), Color(0xFF6E440C)], keyword: '经典 老歌'),
  (id: 'sleep', title: '助眠', icon: Icons.bedtime_rounded, colors: [Color(0xFF473BF0), Color(0xFF8E82FF), Color(0xFF211A82)], keyword: '助眠 轻音乐'),
  (id: 'rain', title: '雨天', icon: Icons.water_drop_rounded, colors: [Color(0xFF1E7BA8), Color(0xFF67C9E8), Color(0xFF0B3F63)], keyword: '雨天 舒缓'),
  (id: 'edm', title: '电子派对', icon: Icons.bolt_rounded, colors: [Color(0xFF9B2BF0), Color(0xFFE47CFF), Color(0xFF4A0E85)], keyword: '电音 EDM'),
  (id: 'happy', title: '开心', icon: Icons.wb_sunny_rounded, colors: [Color(0xFFFF7A18), Color(0xFFFFCA58), Color(0xFFB54100)], keyword: '轻快 开心'),
  (id: 'ktv', title: 'KTV 必点', icon: Icons.mic_rounded, colors: [Color(0xFFD92B8E), Color(0xFFFF78C4), Color(0xFF7A0F4D)], keyword: '华语 金曲'),
  (id: 'guofeng', title: '国风', icon: Icons.air_rounded, colors: [Color(0xFFC42E3B), Color(0xFFFF7A85), Color(0xFF6E111B)], keyword: '国风 古风'),
];

/// Coda × iDuanJu fused Desktop Music Hub: unified top capsule bar + full-width canvas
/// (zero duplicate sidebar next to the host DesktopShell NavRail).
class MusicScreen extends StatefulWidget {
  final AppController ctrl;
  const MusicScreen({super.key, required this.ctrl});

  @override
  State<MusicScreen> createState() => _MusicScreenState();
}

class _MusicScreenState extends State<MusicScreen> {
  final _searchCtrl = TextEditingController();
  final _playlistFilterCtrl = TextEditingController();
  final _collectionFilterCtrl = TextEditingController();
  Timer? _playlistSearchDebounce;

  int get _subTab => widget.ctrl.musicSubTab;
  set _subTab(int idx) => widget.ctrl.setMusicSubTab(idx);
  String _chartPlatformFilter = 'all';
  String _playlistFilter = '';
  String _collectionFilter = '';
  String? _activeMoodId;
  bool _showingSearch = false;
  int _lastSearchTrigger = 0;
  int _lastAlbumTrigger = 0;

  String? _openedCollectionTitle;
  String? _openedCollectionSubtitle;
  String? _openedCollectionCover;
  List<MusicTrack>? _openedCollectionTracks;
  bool _loadingCollection = false;

  @override
  void initState() {
    super.initState();
    _lastSearchTrigger = widget.ctrl.musicSearchTrigger;
    _lastAlbumTrigger = widget.ctrl.musicAlbumTrigger;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      widget.ctrl.ensureMusicHubLoaded();
    });
  }

  @override
  void dispose() {
    _playlistSearchDebounce?.cancel();
    _searchCtrl.dispose();
    _playlistFilterCtrl.dispose();
    _collectionFilterCtrl.dispose();
    super.dispose();
  }

  void _onPlaylistSearchChanged(String raw) {
    setState(() => _playlistFilter = raw);
    _playlistSearchDebounce?.cancel();
    final trimmed = raw.trim();
    if (trimmed.isEmpty) {
      unawaited(widget.ctrl.searchMusicPlaylists(''));
      return;
    }
    _playlistSearchDebounce = Timer(const Duration(milliseconds: 420), () {
      if (!mounted) return;
      unawaited(widget.ctrl.searchMusicPlaylists(trimmed));
    });
  }

  void _submitPlaylistSearch(String raw) {
    _playlistSearchDebounce?.cancel();
    final trimmed = raw.trim();
    setState(() => _playlistFilter = raw);
    unawaited(widget.ctrl.searchMusicPlaylists(trimmed));
  }

  void _openAddSourceModal({int initialTab = 0}) {
    showDialog<bool>(
      context: context,
      builder: (_) => AddMusicSourceDialog(ctrl: widget.ctrl, initialTab: initialTab),
    );
  }

  Future<void> _openPlaylist(MusicPlaylist pl) async {
    if (_subTab == 3) _subTab = 0;
    _collectionFilterCtrl.clear();
    setState(() {
      _showingSearch = false;
      _collectionFilter = '';
      _openedCollectionTitle = pl.name;
      _openedCollectionSubtitle = pl.subtitle;
      _openedCollectionCover = pl.cover;
      _openedCollectionTracks = pl.tracks.isNotEmpty ? pl.tracks : null;
      _loadingCollection = pl.tracks.isEmpty;
    });
    if (pl.tracks.isEmpty) {
      final fetched = await widget.ctrl.fetchPlaylistTracks(pl);
      if (!mounted) return;
      setState(() {
        _openedCollectionTracks = fetched;
        _loadingCollection = false;
      });
    }
  }

  Future<void> _openAlbumForTrack(MusicTrack track) async {
    final album = track.album.trim();
    if (album.isEmpty) return;
    if (_subTab == 3) _subTab = 0;
    _collectionFilterCtrl.clear();
    setState(() {
      _showingSearch = false;
      _collectionFilter = '';
      _openedCollectionTitle = album;
      _openedCollectionSubtitle = track.artist.trim().isNotEmpty ? '专辑 · ${track.artist}' : '专辑曲目列表';
      _openedCollectionCover = track.cover;
      _openedCollectionTracks = null;
      _loadingCollection = true;
    });
    final fetched = await widget.ctrl.fetchAlbumTracks(track);
    if (!mounted) return;
    setState(() {
      _openedCollectionTracks = fetched;
      _loadingCollection = false;
    });
  }

  void _openStaticCollection(String title, String subtitle, String cover, List<MusicTrack> tracks) {
    if (_subTab == 3) _subTab = 0;
    _collectionFilterCtrl.clear();
    setState(() {
      _showingSearch = false;
      _collectionFilter = '';
      _openedCollectionTitle = title;
      _openedCollectionSubtitle = subtitle;
      _openedCollectionCover = cover;
      _openedCollectionTracks = tracks;
      _loadingCollection = false;
    });
  }

  void _closeCollection() {
    _collectionFilterCtrl.clear();
    setState(() {
      _collectionFilter = '';
      _openedCollectionTitle = null;
      _openedCollectionTracks = null;
      _loadingCollection = false;
    });
  }

  void _selectSubTab(int idx) {
    setState(() {
      _showingSearch = false;
      _openedCollectionTitle = null;
      _subTab = idx;
    });
  }

  String _pageTitle() {
    if (_openedCollectionTitle != null) return _openedCollectionTitle!;
    if (_showingSearch) return '聚合搜索';
    return switch (_subTab) {
      0 => '推荐',
      1 => '探索与榜单',
      2 => '音乐库',
      3 => '正在播放',
      _ => '音源与账号',
    };
  }

  @override
  Widget build(BuildContext context) {
    final c = context.idj;
    final ctrl = widget.ctrl;
    if (ctrl.musicSearchTrigger != _lastSearchTrigger) {
      _lastSearchTrigger = ctrl.musicSearchTrigger;
      _searchCtrl.text = ctrl.musicSearchQuery;
      _showingSearch = true;
      _openedCollectionTitle = null;
    }
    if (ctrl.musicAlbumTrigger != _lastAlbumTrigger) {
      _lastAlbumTrigger = ctrl.musicAlbumTrigger;
      final albumTrack = ctrl.pendingAlbumTrack;
      if (albumTrack != null) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted) _openAlbumForTrack(albumTrack);
        });
      }
    }
    final sources = ctrl.unifiedMusicSources;

    return Container(
      color: _CodaPalette.canvas(c),
      padding: const EdgeInsets.fromLTRB(84, 54, 24, 18),
      child: LayoutBuilder(
        builder: (context, constraints) {
          final isWide = constraints.maxWidth >= 780;
          return Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              if (_openedCollectionTitle == null)
                Padding(
                  padding: const EdgeInsets.only(bottom: 16),
                  child: _buildUnifiedTopBar(c, ctrl, sources, isWide: isWide),
                ),
              Expanded(
                child: AnimatedSwitcher(
                  duration: const Duration(milliseconds: 200),
                  switchInCurve: Curves.easeOutCubic,
                  child: KeyedSubtree(
                    key: ValueKey('coda_ms_${_openedCollectionTitle ?? ""}_${_showingSearch}_$_subTab'),
                    child: _openedCollectionTitle != null
                        ? _buildCollectionView(c, ctrl)
                        : _showingSearch
                            ? _buildSearchCatalog(c, ctrl)
                            : switch (_subTab) {
                                0 => _buildDiscoverTab(c, ctrl, sources),
                                1 => _buildChartsTab(c, ctrl),
                                2 => _buildCollectionTab(c, ctrl),
                                3 => MusicNowPlayingBody(
                                    ctrl: ctrl,
                                    isOverlay: false,
                                    onOpenPlaylist: _openPlaylist,
                                    onOpenCollection: _openStaticCollection,
                                  ),
                                _ => _buildMusicSources(c, ctrl, sources),
                              },
                  ),
                ),
              ),
            ],
          );
        },
      ),
    );
  }

  // ==================== Unified Single-Bar Top Navigation (Zero Duplicate Sidebar) ====================

  Widget _buildUnifiedTopBar(
    IdjColors c,
    AppController ctrl,
    List<UnifiedMusicSource> sources, {
    required bool isWide,
  }) {
    final enabledCount = sources.where((s) => s.enabled).length;
    final loggedCount = sources.where((s) => s.profile != null).length;
    final tabs = const [
      (idx: 0, label: '推荐', icon: Icons.home_rounded),
      (idx: 1, label: '探索', icon: Icons.explore_rounded),
      (idx: 2, label: '音乐库', icon: Icons.library_music_rounded),
      (idx: 3, label: '正在播放', icon: Icons.graphic_eq_rounded),
      (idx: 4, label: '音源', icon: Icons.tune_rounded),
    ];

    final segmented = Container(
      padding: const EdgeInsets.all(3),
      decoration: BoxDecoration(
        color: _CodaPalette.fill(c),
        borderRadius: BorderRadius.circular(999),
        border: Border.all(color: _CodaPalette.hairline(c), width: 0.6),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: tabs.map((t) {
          final active = !_showingSearch && _openedCollectionTitle == null && _subTab == t.idx;
          return MouseRegion(
            cursor: SystemMouseCursors.click,
            child: GestureDetector(
              onTap: () => _selectSubTab(t.idx),
              child: AnimatedContainer(
                duration: const Duration(milliseconds: 160),
                padding: const EdgeInsets.symmetric(horizontal: 13, vertical: 6),
                decoration: BoxDecoration(
                  color: active ? _CodaPalette.card(c) : Colors.transparent,
                  borderRadius: BorderRadius.circular(999),
                  boxShadow: active
                      ? [
                          BoxShadow(
                            color: Colors.black.withValues(alpha: c.dark ? 0.30 : 0.08),
                            blurRadius: 6,
                            offset: const Offset(0, 2),
                          ),
                        ]
                      : null,
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(
                      t.icon,
                      size: 14,
                      color: active ? _CodaPalette.accent(c) : c.secondary,
                    ),
                    const SizedBox(width: 5),
                    Text(
                      t.label,
                      style: TextStyle(
                        color: active ? c.text : c.secondary,
                        fontSize: 13,
                        fontWeight: active ? FontWeight.w700 : FontWeight.w500,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          );
        }).toList(),
      ),
    );

    if (!isWide) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Text(
                _pageTitle(),
                style: TextStyle(color: c.text, fontSize: 24, fontWeight: FontWeight.w800, letterSpacing: -0.4),
              ),
              const Spacer(),
              if (_subTab != 4) _buildCodaSearchBox(c, ctrl, width: 210),
            ],
          ),
          const SizedBox(height: 10),
          SingleChildScrollView(scrollDirection: Axis.horizontal, child: segmented),
        ],
      );
    }

    return Row(
      children: [
        Text(
          _pageTitle(),
          style: TextStyle(
            color: c.text,
            fontSize: 26,
            fontWeight: FontWeight.w800,
            letterSpacing: -0.4,
          ),
        ),
        if (enabledCount > 0) ...[
          const SizedBox(width: 10),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 3),
            decoration: BoxDecoration(
              color: _CodaPalette.fill(c),
              borderRadius: BorderRadius.circular(999),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Container(
                  width: 6,
                  height: 6,
                  decoration: BoxDecoration(
                    color: loggedCount > 0 ? _CodaPalette.accent(c) : c.tertiary,
                    shape: BoxShape.circle,
                  ),
                ),
                const SizedBox(width: 5),
                Text(
                  '$enabledCount 源',
                  style: IdjFonts.monoStyle(color: c.secondary, fontSize: 11, fontWeight: FontWeight.w600),
                ),
              ],
            ),
          ),
        ],
        const SizedBox(width: 18),
        segmented,
        const Spacer(),
        if (_subTab != 4) _buildCodaSearchBox(c, ctrl, width: 250),
        const SizedBox(width: 8),
        MouseRegion(
          cursor: SystemMouseCursors.click,
          child: Tooltip(
            message: '我喜欢的音乐 (${ctrl.musicFavorites.length})',
            child: GestureDetector(
              onTap: () => _selectSubTab(2),
              child: Container(
                width: 36,
                height: 36,
                decoration: BoxDecoration(
                  color: _CodaPalette.fill(c),
                  shape: BoxShape.circle,
                ),
                child: Icon(
                  Icons.favorite_rounded,
                  size: 16,
                  color: _subTab == 2 ? _CodaPalette.heart(c) : c.secondary,
                ),
              ),
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildCodaSearchBox(IdjColors c, AppController ctrl, {double width = 280}) {
    return SizedBox(
      width: width,
      height: 36,
      child: TextField(
        controller: _searchCtrl,
        onSubmitted: (q) {
          if (q.trim().isEmpty) return;
          setState(() {
            _showingSearch = true;
            _openedCollectionTitle = null;
          });
          ctrl.searchMusic(q);
        },
        style: TextStyle(color: c.text, fontSize: 13),
        decoration: InputDecoration(
          hintText: '搜索歌曲、歌手或专辑',
          hintStyle: TextStyle(color: c.tertiary, fontSize: 12.5),
          prefixIcon: Icon(Icons.search_rounded, size: 17, color: c.secondary),
          suffixIcon: _searchCtrl.text.isNotEmpty
              ? IconButton(
                  padding: EdgeInsets.zero,
                  icon: Icon(Icons.close_rounded, size: 15, color: c.secondary),
                  onPressed: () {
                    _searchCtrl.clear();
                    setState(() => _showingSearch = false);
                  },
                )
              : null,
          filled: true,
          fillColor: _CodaPalette.fill(c),
          contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 0),
          border: OutlineInputBorder(
            borderRadius: BorderRadius.circular(11),
            borderSide: BorderSide.none,
          ),
          enabledBorder: OutlineInputBorder(
            borderRadius: BorderRadius.circular(11),
            borderSide: BorderSide.none,
          ),
          focusedBorder: OutlineInputBorder(
            borderRadius: BorderRadius.circular(11),
            borderSide: BorderSide(color: _CodaPalette.accent(c).withValues(alpha: 0.5), width: 1.2),
          ),
        ),
      ),
    );
  }

  // ==================== 0. 推荐 (Coda Home: Hero Cards + 3-Row Track Matrix + Mood Panel + Playlists) ====================

  Widget _buildDiscoverTab(IdjColors c, AppController ctrl, List<UnifiedMusicSource> sources) {
    if (sources.isEmpty) {
      return _buildNoMusicSourceEmpty(c);
    }
    if (ctrl.loadingMusicHub && ctrl.musicPlaylists.isEmpty && ctrl.musicDailyTracks.isEmpty) {
      return LayoutBuilder(
        builder: (_, box) {
          final cols = box.maxWidth >= 1020 ? 5 : (box.maxWidth >= 760 ? 4 : 3);
          return YMMusicDiscoverSkeleton(columns: cols);
        },
      );
    }

    final dailyCover = ctrl.musicDailyTracks.firstOrNull?.cover ?? '';
    final recTracks = ctrl.musicDailyTracks.isNotEmpty
        ? ctrl.musicDailyTracks
        : ctrl.musicCharts.expand((ch) => ch.tracks).take(18).toList();
    final now = DateTime.now();

    return LayoutBuilder(
      builder: (context, box) {
        final cols = box.maxWidth >= 1060 ? 5 : (box.maxWidth >= 760 ? 4 : 3);
        return CustomScrollView(
          slivers: [
            // 1) 专属精选推荐 — Coda Tall Flowing Gradient & Cover-Melt Featured Cards
            SliverToBoxAdapter(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  _codaSectionHeader(c, '专属精选推荐'),
                  const SizedBox(height: 12),
                  SizedBox(
                    height: 288,
                    child: ListView(
                      scrollDirection: Axis.horizontal,
                      children: [
                        _CodaDesktopFeaturedCard(
                          badge: '${now.month}月${now.day}日 · 日推',
                          badgeIcon: Icons.calendar_today_rounded,
                          headline: '每日推荐',
                          caption: '根据你的口味每天更新',
                          detail: ctrl.musicDailyTracks.take(3).map((t) => t.title).join('、'),
                          coverUrl: dailyCover,
                          palette: _CodaPalette.limeMixPalette,
                          onTap: () {
                            if (ctrl.musicDailyTracks.isNotEmpty) {
                              _openStaticCollection(
                                '每日推荐',
                                '共 ${ctrl.musicDailyTracks.length} 首 · 每日更新',
                                dailyCover,
                                ctrl.musicDailyTracks,
                              );
                            }
                          },
                          onPlay: () {
                            if (ctrl.musicDailyTracks.isNotEmpty) {
                              ctrl.playMusicTrack(ctrl.musicDailyTracks.first, queue: ctrl.musicDailyTracks);
                            }
                          },
                        ),
                        const SizedBox(width: 14),
                        _CodaDesktopFeaturedCard(
                          badge: '漫游电台',
                          badgeIcon: Icons.podcasts_rounded,
                          headline: ctrl.musicFmLabel,
                          caption: '随心探索 · 无缝切歌',
                          detail: ctrl.musicFmTracks.isNotEmpty
                              ? ctrl.musicFmTracks.take(2).map((t) => '${t.title} - ${t.artist}').join('、')
                              : '直连多源探索你的专属频段',
                          coverUrl: '',
                          palette: _CodaPalette.oceanMixPalette,
                          onTap: () {
                            if (ctrl.musicFmTracks.isNotEmpty) {
                              _openStaticCollection(
                                ctrl.musicFmLabel,
                                '私人频段 · ${ctrl.musicFmTracks.length} 首',
                                ctrl.musicFmTracks.first.cover,
                                ctrl.musicFmTracks,
                              );
                            }
                          },
                          onPlay: () {
                            if (ctrl.musicFmTracks.isNotEmpty) {
                              ctrl.playMusicTrack(ctrl.musicFmTracks.first, queue: ctrl.musicFmTracks);
                            }
                          },
                        ),
                        const SizedBox(width: 14),
                        _CodaDesktopFeaturedCard(
                          badge: '音乐库',
                          badgeIcon: Icons.favorite_rounded,
                          headline: '心动模式',
                          caption: '只听喜欢的',
                          detail: ctrl.musicFavorites.isEmpty
                              ? '点 ♥ 收藏歌曲后开启专属循环'
                              : '已收藏 ${ctrl.musicFavorites.length} 首 · ${ctrl.musicFavorites.take(2).map((t) => t.title).join('、')}',
                          coverUrl: '',
                          palette: _CodaPalette.heartMixPalette,
                          onTap: () => _selectSubTab(2),
                          onPlay: () {
                            if (ctrl.musicFavorites.isNotEmpty) {
                              ctrl.playMusicTrack(ctrl.musicFavorites.first, queue: ctrl.musicFavorites);
                            } else {
                              _selectSubTab(2);
                            }
                          },
                        ),
                        ...ctrl.musicCharts.take(3).map((ch) => Padding(
                              padding: const EdgeInsets.only(left: 14),
                              child: _CodaDesktopFeaturedCard(
                                badge: ch.pluginName.replaceAll('全平台音乐目录（洛雪伴侣）', '热门榜'),
                                badgeIcon: Icons.trending_up_rounded,
                                headline: ch.name,
                                caption: ch.updatedLabel.isNotEmpty ? ch.updatedLabel : '实时趋势榜',
                                detail: ch.tracks.take(3).map((t) => t.title).join('、'),
                                coverUrl: ch.covers.firstOrNull ?? '',
                                palette: _CodaPalette.platformColors(ch.pluginName),
                                onTap: () => _openStaticCollection(
                                  ch.name,
                                  '${ch.pluginName} · ${ch.tracks.length} 首',
                                  ch.covers.firstOrNull ?? '',
                                  ch.tracks,
                                ),
                                onPlay: () {
                                  if (ch.tracks.isNotEmpty) {
                                    ctrl.playMusicTrack(ch.tracks.first, queue: ch.tracks);
                                  }
                                },
                              ),
                            )),
                      ],
                    ),
                  ),
                ],
              ),
            ),

            // 2) 根据你喜爱的歌曲推荐 — Coda 3-Row Horizontal Track Matrix
            if (recTracks.isNotEmpty)
              SliverToBoxAdapter(
                child: Padding(
                  padding: const EdgeInsets.only(top: 28),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      _codaSectionHeader(
                        c,
                        '根据你喜爱的歌曲推荐',
                        onTap: () => _openStaticCollection(
                          '今日精选推荐',
                          '共 ${recTracks.length} 首',
                          recTracks.first.cover,
                          recTracks,
                        ),
                      ),
                      const SizedBox(height: 10),
                      SizedBox(
                        height: 186,
                        child: ListView.separated(
                          scrollDirection: Axis.horizontal,
                          itemCount: (recTracks.take(15).length / 3).ceil(),
                          separatorBuilder: (_, _) => const SizedBox(width: 24),
                          itemBuilder: (_, colIdx) {
                            final start = colIdx * 3;
                            final slice = recTracks.skip(start).take(3).toList();
                            return SizedBox(
                              width: 332,
                              child: Column(
                                children: slice.map((t) {
                                  final active = ctrl.currentTrack?.uid == t.uid;
                                  return _MusicTrackRowTile(
                                    track: t,
                                    active: active,
                                    dense: true,
                                    showDivider: false,
                                    favorited: ctrl.isMusicFavorited(t),
                                    onTap: () => ctrl.playMusicTrack(t, queue: recTracks),
                                    onPlayNext: () => ctrl.playTrackNextInQueue(t),
                                    onOpenAlbum: t.album.trim().isNotEmpty ? () => _openAlbumForTrack(t) : null,
                                    onToggleFav: () => ctrl.toggleMusicFavorite(t),
                                  );
                                }).toList(),
                              ),
                            );
                          },
                        ),
                      ),
                    ],
                  ),
                ),
              ),

            // 3) 听歌模式 — Coda Mood Scene Tiles Panel
            SliverToBoxAdapter(
              child: Padding(
                padding: const EdgeInsets.only(top: 26),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    _codaSectionHeader(c, '听歌模式', note: '按当下氛围一键调频'),
                    const SizedBox(height: 12),
                    ClipRRect(
                      borderRadius: BorderRadius.circular(22),
                      child: Container(
                        padding: const EdgeInsets.all(14),
                        decoration: BoxDecoration(
                          color: c.dark ? const Color(0xFF191B22) : const Color(0xFF20222C),
                        ),
                        child: box.maxWidth >= 820
                            ? GridView.builder(
                                shrinkWrap: true,
                                physics: const NeverScrollableScrollPhysics(),
                                itemCount: _kCodaMoods.length,
                                gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
                                  crossAxisCount: 7,
                                  crossAxisSpacing: 10,
                                  mainAxisSpacing: 10,
                                  mainAxisExtent: 94,
                                ),
                                itemBuilder: (_, i) {
                                  final m = _kCodaMoods[i];
                                  final selected = _activeMoodId == m.id;
                                  return MouseRegion(
                                    cursor: SystemMouseCursors.click,
                                    child: GestureDetector(
                                      onTap: () {
                                        setState(() => _activeMoodId = m.id);
                                        if (m.keyword.isEmpty) {
                                          if (ctrl.musicFmTracks.isNotEmpty) {
                                            ctrl.playMusicTrack(ctrl.musicFmTracks.first, queue: ctrl.musicFmTracks);
                                          } else if (recTracks.isNotEmpty) {
                                            ctrl.playMusicTrack(recTracks.first, queue: recTracks);
                                          }
                                        } else {
                                          _searchCtrl.text = m.keyword;
                                          setState(() {
                                            _showingSearch = true;
                                            _openedCollectionTitle = null;
                                          });
                                          ctrl.searchMusic(m.keyword);
                                        }
                                      },
                                      child: Container(
                                        padding: const EdgeInsets.all(11),
                                        decoration: BoxDecoration(
                                          borderRadius: BorderRadius.circular(18),
                                          gradient: LinearGradient(
                                            begin: Alignment.topLeft,
                                            end: Alignment.bottomRight,
                                            colors: [m.colors[0], m.colors[2]],
                                          ),
                                          border: Border.all(
                                            color: Colors.white.withValues(alpha: selected ? 0.85 : 0.18),
                                            width: selected ? 1.5 : 0.6,
                                          ),
                                        ),
                                        child: Column(
                                          crossAxisAlignment: CrossAxisAlignment.start,
                                          mainAxisAlignment: MainAxisAlignment.spaceBetween,
                                          children: [
                                            Row(
                                              children: [
                                                Icon(m.icon, color: Colors.white, size: 22),
                                                const Spacer(),
                                                if (selected)
                                                  const _CodaEqualizerBars(active: true, color: Colors.white, height: 11),
                                              ],
                                            ),
                                            Text(
                                              m.title,
                                              maxLines: 1,
                                              overflow: TextOverflow.ellipsis,
                                              style: const TextStyle(color: Colors.white, fontSize: 13, fontWeight: FontWeight.w700),
                                            ),
                                          ],
                                        ),
                                      ),
                                    ),
                                  );
                                },
                              )
                            : SizedBox(
                                height: 102,
                                child: ListView.separated(
                                  scrollDirection: Axis.horizontal,
                                  itemCount: _kCodaMoods.length,
                                  separatorBuilder: (_, _) => const SizedBox(width: 10),
                                  itemBuilder: (_, i) {
                                    final m = _kCodaMoods[i];
                                    final selected = _activeMoodId == m.id;
                                    return MouseRegion(
                                      cursor: SystemMouseCursors.click,
                                      child: GestureDetector(
                                        onTap: () {
                                          setState(() => _activeMoodId = m.id);
                                          if (m.keyword.isEmpty) {
                                            if (ctrl.musicFmTracks.isNotEmpty) {
                                              ctrl.playMusicTrack(ctrl.musicFmTracks.first, queue: ctrl.musicFmTracks);
                                            } else if (recTracks.isNotEmpty) {
                                              ctrl.playMusicTrack(recTracks.first, queue: recTracks);
                                            }
                                          } else {
                                            _searchCtrl.text = m.keyword;
                                            setState(() {
                                              _showingSearch = true;
                                              _openedCollectionTitle = null;
                                            });
                                            ctrl.searchMusic(m.keyword);
                                          }
                                        },
                                        child: Container(
                                          width: 102,
                                          height: 102,
                                          padding: const EdgeInsets.all(11),
                                          decoration: BoxDecoration(
                                            borderRadius: BorderRadius.circular(18),
                                            gradient: LinearGradient(
                                              begin: Alignment.topLeft,
                                              end: Alignment.bottomRight,
                                              colors: [m.colors[0], m.colors[2]],
                                            ),
                                            border: Border.all(
                                              color: Colors.white.withValues(alpha: selected ? 0.85 : 0.18),
                                              width: selected ? 1.5 : 0.6,
                                            ),
                                          ),
                                          child: Column(
                                            crossAxisAlignment: CrossAxisAlignment.start,
                                            mainAxisAlignment: MainAxisAlignment.spaceBetween,
                                            children: [
                                              Row(
                                                children: [
                                                  Icon(m.icon, color: Colors.white, size: 22),
                                                  const Spacer(),
                                                  if (selected)
                                                    const _CodaEqualizerBars(active: true, color: Colors.white, height: 11),
                                                ],
                                              ),
                                              Text(
                                                m.title,
                                                maxLines: 1,
                                                overflow: TextOverflow.ellipsis,
                                                style: const TextStyle(color: Colors.white, fontSize: 13, fontWeight: FontWeight.w700),
                                              ),
                                            ],
                                          ),
                                        ),
                                      ),
                                    );
                                  },
                                ),
                              ),
                      ),
                    ),
                  ],
                ),
              ),
            ),

            // 4) Recommended Playlists Grid with online + local playlist search
            SliverToBoxAdapter(
              child: Padding(
                padding: const EdgeInsets.only(top: 28, bottom: 14),
                child: Builder(
                  builder: (_) {
                    final qTrim = _playlistFilter.trim();
                    final onlineMatchesCurrent = qTrim.isNotEmpty &&
                        ctrl.musicPlaylistSearchQuery == qTrim;
                    final String note;
                    if (qTrim.isEmpty) {
                      note = '${ctrl.musicPlaylists.length} 个精选歌单';
                    } else if (ctrl.searchingMusicPlaylists) {
                      note = '正在在线搜索「$qTrim」歌单…';
                    } else if (onlineMatchesCurrent && ctrl.musicSearchPlaylists.isNotEmpty) {
                      note = '在线找到 ${ctrl.musicSearchPlaylists.length} 个相关歌单';
                    } else if (onlineMatchesCurrent && ctrl.musicPlaylistSearchOnlineSources == 0) {
                      note = '本地筛选（更新音乐插件可支持在线搜歌单）';
                    } else {
                      note = '搜索「$qTrim」';
                    }
                    return _codaSectionHeader(
                      c,
                      qTrim.isEmpty ? '推荐歌单' : '歌单搜索',
                      note: note,
                      trailing: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          SizedBox(
                            width: 230,
                            height: 32,
                            child: TextField(
                              controller: _playlistFilterCtrl,
                              onChanged: _onPlaylistSearchChanged,
                              onSubmitted: _submitPlaylistSearch,
                              style: TextStyle(color: c.text, fontSize: 12),
                              decoration: InputDecoration(
                                hintText: '搜索歌单（支持在线直搜）…',
                                hintStyle: TextStyle(color: c.tertiary, fontSize: 11.5),
                                prefixIcon: Icon(Icons.search_rounded, size: 15, color: c.secondary),
                                suffixIcon: ctrl.searchingMusicPlaylists && qTrim.isNotEmpty
                                    ? Padding(
                                        padding: const EdgeInsets.all(8),
                                        child: SizedBox(
                                          width: 14,
                                          height: 14,
                                          child: CircularProgressIndicator(
                                            strokeWidth: 1.8,
                                            color: _CodaPalette.accent(c),
                                          ),
                                        ),
                                      )
                                    : (_playlistFilter.isNotEmpty
                                        ? IconButton(
                                            padding: EdgeInsets.zero,
                                            icon: Icon(Icons.close_rounded, size: 14, color: c.secondary),
                                            onPressed: () {
                                              _playlistSearchDebounce?.cancel();
                                              _playlistFilterCtrl.clear();
                                              setState(() => _playlistFilter = '');
                                              unawaited(ctrl.searchMusicPlaylists(''));
                                            },
                                          )
                                        : null),
                                filled: true,
                                fillColor: _CodaPalette.fill(c),
                                contentPadding: const EdgeInsets.symmetric(horizontal: 10, vertical: 0),
                                border: OutlineInputBorder(
                                  borderRadius: BorderRadius.circular(999),
                                  borderSide: BorderSide.none,
                                ),
                              ),
                            ),
                          ),
                          const SizedBox(width: 8),
                          YMAsyncButton(
                            label: '刷新',
                            loadingLabel: '刷新中…',
                            icon: Icons.refresh_rounded,
                            height: 32,
                            loading: ctrl.loadingMusicHub,
                            onPressed: () => ctrl.ensureMusicHubLoaded(force: true),
                          ),
                        ],
                      ),
                    );
                  },
                ),
              ),
            ),

            Builder(
              builder: (_) {
                final qRaw = _playlistFilter.trim();
                final q = qRaw.toLowerCase();
                final List<MusicPlaylist> shownPlaylists;
                if (q.isEmpty) {
                  shownPlaylists = ctrl.musicPlaylists;
                } else {
                  final seen = <String>{};
                  final merged = <MusicPlaylist>[];
                  if (ctrl.musicPlaylistSearchQuery == qRaw) {
                    for (final pl in ctrl.musicSearchPlaylists) {
                      if (seen.add('${pl.pluginId}:${pl.id}')) merged.add(pl);
                    }
                  }
                  for (final pl in [...ctrl.musicPlaylists, ...ctrl.musicCloudPlaylists]) {
                    if ((pl.name.toLowerCase().contains(q) || pl.subtitle.toLowerCase().contains(q)) &&
                        seen.add('${pl.pluginId}:${pl.id}')) {
                      merged.add(pl);
                    }
                  }
                  shownPlaylists = merged;
                }
                if (q.isNotEmpty && shownPlaylists.isEmpty) {
                  return SliverToBoxAdapter(
                    child: Padding(
                      padding: const EdgeInsets.symmetric(vertical: 40),
                      child: Center(
                        child: Text(
                          ctrl.searchingMusicPlaylists
                              ? '正在向各音乐源在线检索「$qRaw」相关歌单…'
                              : '未找到与「$qRaw」匹配的歌单',
                          style: TextStyle(color: c.secondary, fontSize: 13),
                        ),
                      ),
                    ),
                  );
                }
                return SliverPadding(
                  padding: const EdgeInsets.only(bottom: 96),
                  sliver: SliverGrid(
                    delegate: SliverChildBuilderDelegate(
                      (_, i) {
                        final pl = shownPlaylists[i];
                        return _PlaylistTile(playlist: pl, onTap: () => _openPlaylist(pl));
                      },
                      childCount: shownPlaylists.length,
                    ),
                    gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                      crossAxisCount: cols,
                      crossAxisSpacing: 16,
                      mainAxisSpacing: 22,
                      childAspectRatio: 0.77,
                    ),
                  ),
                );
              },
            ),
          ],
        );
      },
    );
  }

  Widget _codaSectionHeader(IdjColors c, String title, {String? note, VoidCallback? onTap, Widget? trailing}) {
    final titleRow = Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(title, style: TextStyle(color: c.text, fontSize: 19, fontWeight: FontWeight.w800)),
        if (onTap != null) ...[
          const SizedBox(width: 4),
          Icon(Icons.chevron_right_rounded, color: _CodaPalette.accent(c), size: 22),
        ],
        if (note != null && note.isNotEmpty) ...[
          const SizedBox(width: 10),
          Text(note, style: TextStyle(color: c.secondary, fontSize: 12)),
        ],
      ],
    );
    return Row(
      children: [
        if (onTap != null)
          MouseRegion(
            cursor: SystemMouseCursors.click,
            child: GestureDetector(onTap: onTap, child: titleRow),
          )
        else
          titleRow,
        const Spacer(),
        ?trailing,
      ],
    );
  }

  // ==================== 1. 探索与榜单 (Charts) ====================

  Widget _buildChartsTab(IdjColors c, AppController ctrl) {
    if (ctrl.loadingMusicHub && ctrl.musicCharts.isEmpty) {
      return const YMMusicChartsSkeleton();
    }
    if (ctrl.musicCharts.isEmpty) {
      return _buildNoMusicSourceEmpty(c);
    }

    final platforms = <String>{'all', ...ctrl.musicCharts.map((e) => e.pluginName)}.toList();
    final List<MusicChart> shown;
    if (_chartPlatformFilter == 'all') {
      final seen = <String>{};
      final deduped = <MusicChart>[];
      final ordered = [
        ...ctrl.musicCharts.where((e) => !e.pluginName.contains('全平台')),
        ...ctrl.musicCharts.where((e) => e.pluginName.contains('全平台')),
      ];
      for (final ch in ordered) {
        final topKey = ch.tracks.isNotEmpty ? ch.tracks.first.title : '';
        final sig = '${ch.name}::$topKey';
        if (seen.add(sig)) deduped.add(ch);
      }
      shown = deduped;
    } else {
      shown = ctrl.musicCharts.where((e) => e.pluginName == _chartPlatformFilter).toList();
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        SizedBox(
          height: 34,
          child: ListView.separated(
            scrollDirection: Axis.horizontal,
            itemCount: platforms.length,
            separatorBuilder: (_, _) => const SizedBox(width: 8),
            itemBuilder: (_, i) {
              final p = platforms[i];
              final on = _chartPlatformFilter == p;
              return MouseRegion(
                cursor: SystemMouseCursors.click,
                child: GestureDetector(
                  onTap: () => setState(() => _chartPlatformFilter = p),
                  child: Container(
                    padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
                    alignment: Alignment.center,
                    decoration: BoxDecoration(
                      color: on ? _CodaPalette.accent(c).withValues(alpha: 0.14) : _CodaPalette.fill(c),
                      borderRadius: BorderRadius.circular(999),
                    ),
                    child: Text(
                      p == 'all' ? '全部平台 (${ctrl.musicCharts.length})' : p,
                      style: TextStyle(
                        color: on ? _CodaPalette.accent(c) : c.secondary,
                        fontSize: 12.5,
                        fontWeight: on ? FontWeight.w700 : FontWeight.w500,
                      ),
                    ),
                  ),
                ),
              );
            },
          ),
        ),
        const SizedBox(height: 16),
        Expanded(
          child: GridView.builder(
            padding: const EdgeInsets.only(bottom: 96),
            itemCount: shown.length,
            gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
              crossAxisCount: 2,
              crossAxisSpacing: 16,
              mainAxisSpacing: 14,
              mainAxisExtent: 138,
            ),
            itemBuilder: (_, i) {
              final chart = shown[i];
              return _ChartCard(
                chart: chart,
                onTap: () => _openStaticCollection(
                  chart.name,
                  '${chart.pluginName} · ${chart.updatedLabel} · ${chart.tracks.length} 首',
                  chart.covers.firstOrNull ?? '',
                  chart.tracks,
                ),
                onPlayFirst: () {
                  if (chart.tracks.isNotEmpty) {
                    ctrl.playMusicTrack(chart.tracks.first, queue: chart.tracks);
                  }
                },
              );
            },
          ),
        ),
      ],
    );
  }

  // ==================== 2. 音乐库 (Favorites + Cloud Playlists) ====================

  Widget _buildCollectionTab(IdjColors c, AppController ctrl) {
    final loginSources = ctrl.unifiedMusicSources.where((s) => s.enabled && s.allowsLogin).toList();
    final unloggedSources = loginSources.where((s) => s.profile == null).toList();
    final loggedSources = loginSources.where((s) => s.profile != null).toList();

    return ListView(
      padding: const EdgeInsets.only(bottom: 96),
      children: [
        // Coda Red-Heart Hero Banner
        Container(
          padding: const EdgeInsets.all(16),
          decoration: BoxDecoration(
            color: _CodaPalette.card(c),
            borderRadius: BorderRadius.circular(20),
            border: Border.all(color: _CodaPalette.hairline(c)),
          ),
          child: Row(
            children: [
              Container(
                width: 72,
                height: 72,
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(16),
                  gradient: _CodaPalette.heartGradient,
                ),
                child: const Icon(Icons.favorite_rounded, color: Colors.white, size: 32),
              ),
              const SizedBox(width: 16),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text('我喜欢的音乐', style: TextStyle(color: c.text, fontSize: 19, fontWeight: FontWeight.w800)),
                    const SizedBox(height: 4),
                    Text('共 ${ctrl.musicFavorites.length} 首收藏歌曲', style: TextStyle(color: c.secondary, fontSize: 13)),
                  ],
                ),
              ),
              if (ctrl.musicFavorites.isNotEmpty)
                MouseRegion(
                  cursor: SystemMouseCursors.click,
                  child: GestureDetector(
                    onTap: () => ctrl.playMusicTrack(ctrl.musicFavorites.first, queue: ctrl.musicFavorites),
                    child: Container(
                      height: 40,
                      padding: const EdgeInsets.symmetric(horizontal: 20),
                      alignment: Alignment.center,
                      decoration: BoxDecoration(
                        color: _CodaPalette.primaryCTA(c),
                        borderRadius: BorderRadius.circular(999),
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(Icons.play_arrow_rounded, color: _CodaPalette.onPrimaryCTA(c), size: 20),
                          const SizedBox(width: 4),
                          Text('播放全部', style: TextStyle(color: _CodaPalette.onPrimaryCTA(c), fontSize: 13.5, fontWeight: FontWeight.w700)),
                        ],
                      ),
                    ),
                  ),
                ),
            ],
          ),
        ),
        const SizedBox(height: 14),
        if (ctrl.musicFavorites.isEmpty)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 20),
            child: Text('点击任意歌曲右侧 ♥ 即可收入你的音乐库', style: TextStyle(color: c.secondary, fontSize: 13)),
          )
        else
          ...ctrl.musicFavorites.map((t) => _MusicTrackRowTile(
                track: t,
                active: ctrl.currentTrack?.uid == t.uid,
                favorited: true,
                onTap: () => ctrl.playMusicTrack(t, queue: ctrl.musicFavorites),
                onPlayNext: () => ctrl.playTrackNextInQueue(t),
                onOpenAlbum: t.album.trim().isNotEmpty ? () => _openAlbumForTrack(t) : null,
                onToggleFav: () => ctrl.toggleMusicFavorite(t),
              )),
        const SizedBox(height: 28),
        _codaSectionHeader(
          c,
          '云端歌单',
          note: ctrl.musicCloudPlaylists.isNotEmpty
              ? '${ctrl.musicCloudPlaylists.length} 个（已连接 ${loggedSources.length} 个账号）'
              : '登录后同步',
          trailing: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (loggedSources.isNotEmpty) ...[
                YMAsyncButton(
                  label: '同步云歌单',
                  loadingLabel: '同步中…',
                  icon: Icons.sync_rounded,
                  height: 30,
                  onPressed: () async {
                    for (final s in loggedSources) {
                      await ctrl.syncAccount(s.id);
                    }
                  },
                ),
                const SizedBox(width: 8),
              ],
              ...unloggedSources.take(3).map((s) => Padding(
                    padding: const EdgeInsets.only(left: 6),
                    child: MouseRegion(
                      cursor: SystemMouseCursors.click,
                      child: GestureDetector(
                        onTap: () => showDialog(
                          context: context,
                          builder: (_) => QrLoginDialog(
                            ctrl: ctrl,
                            pluginId: s.id,
                            pluginName: s.name,
                            supportsQr: s.supportsQrLogin,
                            loginUrl: s.loginUrl,
                          ),
                        ),
                        child: Container(
                          height: 30,
                          padding: const EdgeInsets.symmetric(horizontal: 12),
                          alignment: Alignment.center,
                          decoration: BoxDecoration(
                            color: _CodaPalette.accent(c).withValues(alpha: 0.14),
                            borderRadius: BorderRadius.circular(999),
                          ),
                          child: Text(
                            '登录 ${s.name}',
                            style: TextStyle(color: _CodaPalette.accent(c), fontSize: 12, fontWeight: FontWeight.w700),
                          ),
                        ),
                      ),
                    ),
                  )),
            ],
          ),
        ),
        const SizedBox(height: 14),
        if (ctrl.musicCloudPlaylists.isEmpty)
          Text(
            '在「音源与 NAS」登录任意支持账号同步的音乐源后，你的云端红心歌单与日推将自动同步到此处。',
            style: TextStyle(color: c.secondary, fontSize: 13),
          )
        else
          GridView.builder(
            shrinkWrap: true,
            physics: const NeverScrollableScrollPhysics(),
            itemCount: ctrl.musicCloudPlaylists.length,
            gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
              crossAxisCount: 5,
              crossAxisSpacing: 16,
              mainAxisSpacing: 20,
              childAspectRatio: 0.77,
            ),
            itemBuilder: (_, i) => _PlaylistTile(
              playlist: ctrl.musicCloudPlaylists[i],
              onTap: () => _openPlaylist(ctrl.musicCloudPlaylists[i]),
            ),
          ),
      ],
    );
  }

  // ==================== 4. 音源与 NAS 管理 ====================

  String _formatSyncTime(int? ms) {
    if (ms == null || ms <= 0) return '';
    final dt = DateTime.fromMillisecondsSinceEpoch(ms);
    final diff = DateTime.now().difference(dt);
    if (diff.inMinutes < 1) return '刚刚同步';
    if (diff.inMinutes < 60) return '${diff.inMinutes} 分钟前同步';
    if (diff.inHours < 24) return '${diff.inHours} 小时前同步';
    return '${dt.month}/${dt.day} ${dt.hour.toString().padLeft(2, '0')}:${dt.minute.toString().padLeft(2, '0')}';
  }

  Widget _buildMusicSources(IdjColors c, AppController ctrl, List<UnifiedMusicSource> sources) {
    final pluginSources = sources.where((s) => s.protocol != 'nas').toList();
    final nasSources = sources.where((s) => s.protocol == 'nas').toList();

    return ListView(
      padding: const EdgeInsets.only(bottom: 96),
      children: [
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 16),
          decoration: BoxDecoration(
            color: _CodaPalette.card(c),
            borderRadius: BorderRadius.circular(18),
            border: Border.all(color: _CodaPalette.hairline(c)),
          ),
          child: Row(
            children: [
              Container(
                width: 42,
                height: 42,
                decoration: BoxDecoration(
                  color: _CodaPalette.accent(c).withValues(alpha: 0.14),
                  borderRadius: BorderRadius.circular(12),
                ),
                child: Icon(Icons.library_music_rounded, color: _CodaPalette.accent(c), size: 22),
              ),
              const SizedBox(width: 14),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text('多平台聚合音源与账号', style: TextStyle(color: c.text, fontSize: 15, fontWeight: FontWeight.w800)),
                    const SizedBox(height: 2),
                    Text(
                      '支持插件订阅 / MusicFree / 洛雪自定义源，以及 Navidrome / Emby / Jellyfin / 飞牛音乐直连',
                      style: TextStyle(color: c.secondary, fontSize: 12),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 12),
              MouseRegion(
                cursor: SystemMouseCursors.click,
                child: GestureDetector(
                  onTap: () => _openAddSourceModal(initialTab: 2),
                  child: Container(
                    height: 36,
                    padding: const EdgeInsets.symmetric(horizontal: 14),
                    alignment: Alignment.center,
                    decoration: BoxDecoration(color: _CodaPalette.fill(c), borderRadius: BorderRadius.circular(999)),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(Icons.dns_rounded, size: 15, color: _CodaPalette.accent(c)),
                        const SizedBox(width: 6),
                        Text('直连个人 NAS', style: TextStyle(color: c.text, fontSize: 12.5, fontWeight: FontWeight.w700)),
                      ],
                    ),
                  ),
                ),
              ),
              const SizedBox(width: 10),
              MouseRegion(
                cursor: SystemMouseCursors.click,
                child: GestureDetector(
                  onTap: () => _openAddSourceModal(initialTab: 0),
                  child: Container(
                    height: 36,
                    padding: const EdgeInsets.symmetric(horizontal: 16),
                    alignment: Alignment.center,
                    decoration: BoxDecoration(
                      color: _CodaPalette.primaryCTA(c),
                      borderRadius: BorderRadius.circular(999),
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(Icons.add_rounded, size: 16, color: _CodaPalette.onPrimaryCTA(c)),
                        const SizedBox(width: 4),
                        Text('添加音源', style: TextStyle(color: _CodaPalette.onPrimaryCTA(c), fontSize: 12.5, fontWeight: FontWeight.w700)),
                      ],
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 24),
        _codaSectionHeader(c, '在线音乐源与账号管理', note: '${pluginSources.length} 个音源 · 支持扫码与 Cookie 登录'),
        const SizedBox(height: 12),
        if (pluginSources.isEmpty)
          Container(
            padding: const EdgeInsets.symmetric(vertical: 28, horizontal: 20),
            decoration: BoxDecoration(
              color: _CodaPalette.card(c),
              borderRadius: BorderRadius.circular(16),
              border: Border.all(color: _CodaPalette.hairline(c)),
            ),
            child: Center(
              child: Column(
                children: [
                  Text('尚未接入在线音乐源', style: TextStyle(color: c.text, fontSize: 14, fontWeight: FontWeight.w700)),
                  const SizedBox(height: 6),
                  Text('点击右上角「添加音源」或拖拽 .idjplugin / .js 文件到窗口', style: TextStyle(color: c.secondary, fontSize: 12.5)),
                ],
              ),
            ),
          )
        else
          ...pluginSources.map((s) => _buildMusicSourceCard(c, ctrl, s)),

        const SizedBox(height: 24),
        _codaSectionHeader(
          c,
          '个人曲库直连（NAS）',
          note: 'Navidrome · Emby · Jellyfin · 飞牛音乐 (${nasSources.length})',
          trailing: MouseRegion(
            cursor: SystemMouseCursors.click,
            child: GestureDetector(
              onTap: () => _openAddSourceModal(initialTab: 2),
              child: Container(
                height: 30,
                padding: const EdgeInsets.symmetric(horizontal: 12),
                alignment: Alignment.center,
                decoration: BoxDecoration(
                  color: _CodaPalette.accent(c).withValues(alpha: 0.14),
                  borderRadius: BorderRadius.circular(999),
                ),
                child: Text('+ 添加 NAS', style: TextStyle(color: _CodaPalette.accent(c), fontSize: 12, fontWeight: FontWeight.w700)),
              ),
            ),
          ),
        ),
        const SizedBox(height: 12),
        if (nasSources.isEmpty)
          MouseRegion(
            cursor: SystemMouseCursors.click,
            child: GestureDetector(
              onTap: () => _openAddSourceModal(initialTab: 2),
              child: Container(
                padding: const EdgeInsets.all(16),
                decoration: BoxDecoration(
                  color: _CodaPalette.card(c),
                  borderRadius: BorderRadius.circular(16),
                  border: Border.all(color: _CodaPalette.hairline(c)),
                ),
                child: Row(
                  children: [
                    Container(
                      width: 40,
                      height: 40,
                      decoration: BoxDecoration(
                        color: _CodaPalette.accent(c).withValues(alpha: 0.12),
                        borderRadius: BorderRadius.circular(11),
                      ),
                      child: Icon(Icons.cloud_queue_rounded, color: _CodaPalette.accent(c), size: 20),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text('直连你的 Navidrome / Emby / Jellyfin / 飞牛音乐',
                              style: TextStyle(color: c.text, fontSize: 14, fontWeight: FontWeight.w700)),
                          const SizedBox(height: 2),
                          Text('电脑直连家中 FLAC / ALAC 原流，无需中转服务器', style: TextStyle(color: c.secondary, fontSize: 12)),
                        ],
                      ),
                    ),
                    Icon(Icons.chevron_right_rounded, color: c.secondary, size: 20),
                  ],
                ),
              ),
            ),
          )
        else
          ...nasSources.map((s) => _buildNasSourceCard(c, ctrl, s)),

        const SizedBox(height: 24),
        _codaSectionHeader(c, '看视频打断后的音乐续播策略', note: '切走看剧后自动恢复听歌'),
        const SizedBox(height: 12),
        Container(
          padding: const EdgeInsets.all(14),
          decoration: BoxDecoration(
            color: _CodaPalette.card(c),
            borderRadius: BorderRadius.circular(16),
            border: Border.all(color: _CodaPalette.hairline(c)),
          ),
          child: Align(
            alignment: Alignment.centerLeft,
            child: YMSegmentedTabs(
              labels: const ['智能续播（3分钟内）', '总是自动续播', '不自动续播'],
              selectedIndex: switch (ctrl.settings.musicResumePolicy) {
                'always' => 1,
                'never' => 2,
                _ => 0,
              },
              onChanged: (i) {
                final next = i == 1 ? 'always' : (i == 2 ? 'never' : 'smart');
                ctrl.updateSettings(ctrl.settings.copyWith(musicResumePolicy: next));
              },
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildMusicSourceCard(IdjColors c, AppController ctrl, UnifiedMusicSource s) {
    final prof = s.profile;
    final syncTime = _formatSyncTime(prof?.lastSyncedAtMs);
    final metaChips = <String>[
      if (prof != null && prof.id.isNotEmpty) 'ID: ${prof.id}',
      if (prof != null && prof.level != null) 'Lv.${prof.level}',
      if (prof != null && prof.playlistCount != null) '云歌单 ${prof.playlistCount} 个',
      if (prof != null && prof.cookieCount > 0) '会话 ${prof.cookieCount} 项',
      if (syncTime.isNotEmpty) syncTime,
    ];

    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: Container(
        padding: const EdgeInsets.all(16),
        decoration: BoxDecoration(
          color: _CodaPalette.card(c),
          borderRadius: BorderRadius.circular(18),
          border: Border.all(color: _CodaPalette.hairline(c)),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              crossAxisAlignment: CrossAxisAlignment.center,
              children: [
                if (prof != null)
                  Container(
                    width: 44,
                    height: 44,
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      border: Border.all(color: _CodaPalette.accent(c).withValues(alpha: 0.55), width: 1.5),
                    ),
                    child: ClipOval(
                      child: prof.avatarUrl.isNotEmpty
                          ? Image.network(
                              prof.avatarUrl,
                              width: 44,
                              height: 44,
                              fit: BoxFit.cover,
                              gaplessPlayback: true,
                              errorBuilder: (_, _, _) => _UserInitialAvatar(
                                text: prof.nickname.isNotEmpty ? prof.nickname[0] : s.name[0],
                              ),
                            )
                          : _UserInitialAvatar(text: prof.nickname.isNotEmpty ? prof.nickname[0] : s.name[0]),
                    ),
                  )
                else
                  Container(
                    width: 44,
                    height: 44,
                    decoration: BoxDecoration(
                      color: s.enabled ? _CodaPalette.accent(c).withValues(alpha: 0.14) : _CodaPalette.fill(c),
                      borderRadius: BorderRadius.circular(12),
                    ),
                    child: Icon(
                      s.protocol == 'lx' ? Icons.bolt_rounded : Icons.music_note_rounded,
                      color: s.enabled ? _CodaPalette.accent(c) : c.tertiary,
                      size: 20,
                    ),
                  ),
                const SizedBox(width: 14),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Wrap(
                        spacing: 8,
                        runSpacing: 4,
                        crossAxisAlignment: WrapCrossAlignment.center,
                        children: [
                          Text(s.name, style: TextStyle(color: c.text, fontSize: 15, fontWeight: FontWeight.w800)),
                          Container(
                            padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
                            decoration: BoxDecoration(
                              color: _CodaPalette.accent(c).withValues(alpha: 0.12),
                              borderRadius: BorderRadius.circular(6),
                            ),
                            child: Text(s.protocolLabel,
                                style: TextStyle(color: _CodaPalette.accent(c), fontSize: 10.5, fontWeight: FontWeight.w700)),
                          ),
                          if (s.version.isNotEmpty) Text('v${s.version}', style: TextStyle(color: c.tertiary, fontSize: 11)),
                          if (prof != null)
                            Container(
                              padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
                              decoration: BoxDecoration(
                                color: const Color(0xFF30D158).withValues(alpha: 0.16),
                                borderRadius: BorderRadius.circular(999),
                              ),
                              child: Text(
                                prof.vipLabel.isNotEmpty ? prof.vipLabel : '已登录',
                                style: const TextStyle(color: Color(0xFF30D158), fontSize: 10.5, fontWeight: FontWeight.w800),
                              ),
                            ),
                        ],
                      ),
                      const SizedBox(height: 4),
                      if (prof != null) ...[
                        Text(
                          prof.nickname.isNotEmpty ? prof.nickname : s.name,
                          style: TextStyle(color: c.text, fontSize: 13, fontWeight: FontWeight.w700),
                        ),
                        if (metaChips.isNotEmpty) ...[
                          const SizedBox(height: 4),
                          Text(metaChips.join(' · '), style: TextStyle(color: c.secondary, fontSize: 11.5)),
                        ],
                      ] else
                        Text(
                          s.author.isNotEmpty ? '作者：${s.author}' : (s.sourceUrl ?? '本地导入音源'),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(color: c.secondary, fontSize: 12),
                        ),
                    ],
                  ),
                ),
                const SizedBox(width: 12),
                if (s.allowsLogin) ...[
                  if (prof != null) ...[
                    YMAsyncButton(
                      label: '同步',
                      loadingLabel: '同步中…',
                      icon: Icons.sync_rounded,
                      height: 32,
                      onPressed: () => ctrl.syncAccount(s.id),
                    ),
                    const SizedBox(width: 8),
                    YMAsyncButton(
                      label: '退出',
                      loadingLabel: '退出中…',
                      height: 32,
                      onPressed: () => ctrl.logoutAccount(s.id),
                    ),
                  ] else
                    YMControlSurface(
                      radius: 999,
                      focused: true,
                      height: 32,
                      padding: const EdgeInsets.symmetric(horizontal: 14),
                      onTap: () => showDialog(
                        context: context,
                        builder: (_) => QrLoginDialog(
                          ctrl: ctrl,
                          pluginId: s.id,
                          pluginName: s.name,
                          supportsQr: s.supportsQrLogin,
                          loginUrl: s.loginUrl,
                        ),
                      ),
                      child: Center(
                        widthFactor: 1.0,
                        child: Text('登录账号', style: TextStyle(color: _CodaPalette.accent(c), fontSize: 12, fontWeight: FontWeight.w700)),
                      ),
                    ),
                  const SizedBox(width: 10),
                ],
                YMToggleSwitch(
                  value: s.enabled,
                  onChanged: (v) async {
                    await ctrl.core?.invoke('music.toggle', {'id': s.id, 'enabled': v});
                    await ctrl.refreshSnapshot();
                    ctrl.musicHubLoaded = false;
                    await ctrl.ensureMusicHubLoaded(force: true);
                  },
                ),
                const SizedBox(width: 4),
                YMAsyncIconButton(
                  icon: Icons.delete_outline_rounded,
                  tooltip: '移除该音源',
                  onPressed: () async {
                    await ctrl.core?.invoke('music.remove', {'id': s.id});
                    await ctrl.refreshSnapshot();
                    ctrl.musicHubLoaded = false;
                    ctrl.showToast('已移除音源「${s.name}」');
                  },
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildNasSourceCard(IdjColors c, AppController ctrl, UnifiedMusicSource s) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: Container(
        padding: const EdgeInsets.all(16),
        decoration: BoxDecoration(
          color: _CodaPalette.card(c),
          borderRadius: BorderRadius.circular(18),
          border: Border.all(color: _CodaPalette.hairline(c)),
        ),
        child: Row(
          children: [
            Container(
              width: 42,
              height: 42,
              decoration: BoxDecoration(
                color: s.enabled ? _CodaPalette.accent(c).withValues(alpha: 0.14) : _CodaPalette.fill(c),
                borderRadius: BorderRadius.circular(12),
              ),
              child: Icon(Icons.dns_rounded, color: s.enabled ? _CodaPalette.accent(c) : c.tertiary, size: 20),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Text(s.name, style: TextStyle(color: c.text, fontSize: 14.5, fontWeight: FontWeight.w800)),
                      const SizedBox(width: 8),
                      Container(
                        padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
                        decoration: BoxDecoration(
                          color: _CodaPalette.accent(c).withValues(alpha: 0.12),
                          borderRadius: BorderRadius.circular(6),
                        ),
                        child: Text(s.protocolLabel,
                            style: TextStyle(color: _CodaPalette.accent(c), fontSize: 10.5, fontWeight: FontWeight.w700)),
                      ),
                    ],
                  ),
                  const SizedBox(height: 3),
                  Text(
                    s.sourceUrl ?? s.author,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: IdjFonts.monoStyle(color: c.secondary, fontSize: 11.5),
                  ),
                ],
              ),
            ),
            const SizedBox(width: 10),
            YMAsyncButton(
              label: '浏览曲库',
              loadingLabel: '拉取中…',
              icon: Icons.library_music_outlined,
              focused: true,
              height: 32,
              onPressed: () async {
                final tracks = await ctrl.fetchNasTracks(s.id);
                if (!mounted) return;
                if (tracks.isEmpty) {
                  ctrl.showToast('未拉取到曲目，请检查 NAS 服务状态或账号权限');
                } else {
                  _openStaticCollection(
                    s.name,
                    '${s.protocolLabel} · 共 ${tracks.length} 首无损曲目',
                    tracks.first.cover,
                    tracks,
                  );
                }
              },
            ),
            const SizedBox(width: 10),
            YMToggleSwitch(
              value: s.enabled,
              onChanged: (v) async {
                await ctrl.core?.invoke('music.toggle', {'id': s.id, 'enabled': v});
                await ctrl.refreshSnapshot();
              },
            ),
            const SizedBox(width: 4),
            YMAsyncIconButton(
              icon: Icons.delete_outline_rounded,
              tooltip: '移除 NAS 配置',
              onPressed: () async {
                await ctrl.core?.invoke('music.remove', {'id': s.id});
                await ctrl.refreshSnapshot();
                ctrl.showToast('已移除 NAS「${s.name}」');
              },
            ),
          ],
        ),
      ),
    );
  }

  // ==================== Inline Search Results & Coda Detail Collection View ====================

  Widget _buildSearchCatalog(IdjColors c, AppController ctrl) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            MouseRegion(
              cursor: SystemMouseCursors.click,
              child: GestureDetector(
                onTap: () => setState(() => _showingSearch = false),
                child: Container(
                  height: 34,
                  padding: const EdgeInsets.symmetric(horizontal: 14),
                  decoration: BoxDecoration(color: _CodaPalette.fill(c), borderRadius: BorderRadius.circular(999)),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(Icons.chevron_left_rounded, size: 18, color: _CodaPalette.accent(c)),
                      const SizedBox(width: 2),
                      Text('返回', style: TextStyle(color: c.text, fontSize: 12.5, fontWeight: FontWeight.w600)),
                    ],
                  ),
                ),
              ),
            ),
            const SizedBox(width: 12),
            Text(
              '搜索结果 · ${ctrl.musicResults.length} 首${ctrl.musicSearchPlaylists.isNotEmpty ? " · ${ctrl.musicSearchPlaylists.length} 个歌单" : ""}',
              style: TextStyle(color: c.text, fontSize: 16, fontWeight: FontWeight.w800),
            ),
          ],
        ),
        const SizedBox(height: 14),
        if (ctrl.musicSearchPlaylists.isNotEmpty) ...[
          _codaSectionHeader(c, '相关歌单', note: '${ctrl.musicSearchPlaylists.length} 个在线歌单'),
          const SizedBox(height: 10),
          SizedBox(
            height: 204,
            child: ListView.separated(
              scrollDirection: Axis.horizontal,
              itemCount: ctrl.musicSearchPlaylists.length,
              separatorBuilder: (_, _) => const SizedBox(width: 14),
              itemBuilder: (_, i) {
                final pl = ctrl.musicSearchPlaylists[i];
                return SizedBox(
                  width: 150,
                  child: _PlaylistTile(playlist: pl, onTap: () => _openPlaylist(pl)),
                );
              },
            ),
          ),
          const SizedBox(height: 18),
        ],
        Expanded(
          child: ctrl.searchingMusic
              ? const YMMusicTrackListSkeleton()
              : ctrl.musicResults.isEmpty && ctrl.musicSearchPlaylists.isEmpty
                  ? Center(child: Text('未找到匹配歌曲或歌单', style: TextStyle(color: c.secondary, fontSize: 14)))
                  : ctrl.musicResults.isEmpty
                      ? Center(child: Text('未找到匹配单曲，可直接点击上方相关歌单收听', style: TextStyle(color: c.secondary, fontSize: 13)))
                      : ListView.builder(
                      padding: const EdgeInsets.only(bottom: 96),
                      itemCount: ctrl.musicResults.length,
                      itemBuilder: (_, i) {
                        final t = ctrl.musicResults[i];
                        return _MusicTrackRowTile(
                          track: t,
                          index: i + 1,
                          active: ctrl.currentTrack?.uid == t.uid,
                          favorited: ctrl.isMusicFavorited(t),
                          onTap: () => ctrl.playMusicTrack(t, queue: ctrl.musicResults),
                          onPlayNext: () => ctrl.playTrackNextInQueue(t),
                          onOpenAlbum: t.album.trim().isNotEmpty ? () => _openAlbumForTrack(t) : null,
                          onToggleFav: () => ctrl.toggleMusicFavorite(t),
                        );
                      },
                    ),
        ),
      ],
    );
  }

  Widget _buildCollectionView(IdjColors c, AppController ctrl) {
    final allTracks = _openedCollectionTracks ?? const <MusicTrack>[];
    final q = _collectionFilter.trim().toLowerCase();
    final tracks = q.isEmpty
        ? allTracks
        : allTracks
            .where((t) =>
                t.title.toLowerCase().contains(q) ||
                t.artist.toLowerCase().contains(q) ||
                t.album.toLowerCase().contains(q))
            .toList();

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        // Top back button + Coda inline collection filter bar
        Row(
          children: [
            MouseRegion(
              cursor: SystemMouseCursors.click,
              child: GestureDetector(
                onTap: _closeCollection,
                child: Container(
                  width: 36,
                  height: 36,
                  decoration: BoxDecoration(color: _CodaPalette.fill(c), shape: BoxShape.circle),
                  child: Icon(Icons.chevron_left_rounded, size: 22, color: _CodaPalette.accent(c)),
                ),
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: SizedBox(
                height: 36,
                child: TextField(
                  controller: _collectionFilterCtrl,
                  onChanged: (v) => setState(() => _collectionFilter = v),
                  style: TextStyle(color: c.text, fontSize: 13),
                  decoration: InputDecoration(
                    hintText: '在列表中搜索歌曲或歌手',
                    hintStyle: TextStyle(color: c.tertiary, fontSize: 12.5),
                    prefixIcon: Icon(Icons.search_rounded, size: 16, color: c.secondary),
                    suffixIcon: _collectionFilter.isNotEmpty
                        ? IconButton(
                            padding: EdgeInsets.zero,
                            icon: Icon(Icons.close_rounded, size: 14, color: c.secondary),
                            onPressed: () {
                              _collectionFilterCtrl.clear();
                              setState(() => _collectionFilter = '');
                            },
                          )
                        : null,
                    filled: true,
                    fillColor: _CodaPalette.fill(c),
                    contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 0),
                    border: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(999),
                      borderSide: BorderSide.none,
                    ),
                  ),
                ),
              ),
            ),
          ],
        ),
        const SizedBox(height: 18),

        // Coda Detail Side-by-Side Header (Cover + Title + Meta + Black/White Play Pill)
        Row(
          crossAxisAlignment: CrossAxisAlignment.end,
          children: [
            ClipRRect(
              borderRadius: BorderRadius.circular(18),
              child: _openedCollectionCover != null && _openedCollectionCover!.isNotEmpty
                  ? Image.network(
                      _openedCollectionCover!,
                      width: 152,
                      height: 152,
                      fit: BoxFit.cover,
                      gaplessPlayback: true,
                      errorBuilder: (_, _, _) => Container(
                        width: 152,
                        height: 152,
                        color: _CodaPalette.card(c),
                        child: Icon(Icons.album_rounded, color: c.tertiary, size: 42),
                      ),
                    )
                  : Container(
                      width: 152,
                      height: 152,
                      decoration: BoxDecoration(
                        gradient: _CodaPalette.accentGradient(c),
                      ),
                      child: Icon(Icons.music_note_rounded, color: _CodaPalette.onAccent(c), size: 46),
                    ),
            ),
            const SizedBox(width: 22),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    _openedCollectionTitle ?? '',
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(color: c.text, fontSize: 24, fontWeight: FontWeight.w800),
                  ),
                  if (_openedCollectionSubtitle != null) ...[
                    const SizedBox(height: 6),
                    Text(_openedCollectionSubtitle!, style: TextStyle(color: c.secondary, fontSize: 13)),
                  ],
                  const SizedBox(height: 16),
                  Row(
                    children: [
                      if (tracks.isNotEmpty) ...[
                        MouseRegion(
                          cursor: SystemMouseCursors.click,
                          child: GestureDetector(
                            onTap: () => ctrl.playMusicTrack(tracks.first, queue: tracks),
                            child: Container(
                              height: 44,
                              padding: const EdgeInsets.symmetric(horizontal: 24),
                              alignment: Alignment.center,
                              decoration: BoxDecoration(
                                color: _CodaPalette.primaryCTA(c),
                                borderRadius: BorderRadius.circular(999),
                              ),
                              child: Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  Icon(Icons.play_arrow_rounded, color: _CodaPalette.onPrimaryCTA(c), size: 20),
                                  const SizedBox(width: 5),
                                  Text('播放 (${tracks.length})',
                                      style: TextStyle(color: _CodaPalette.onPrimaryCTA(c), fontSize: 14, fontWeight: FontWeight.w700)),
                                ],
                              ),
                            ),
                          ),
                        ),
                        const SizedBox(width: 10),
                        MouseRegion(
                          cursor: SystemMouseCursors.click,
                          child: GestureDetector(
                            onTap: () {
                              final shuf = List<MusicTrack>.from(tracks)..shuffle();
                              ctrl.playMusicTrack(shuf.first, queue: shuf);
                            },
                            child: Container(
                              height: 44,
                              padding: const EdgeInsets.symmetric(horizontal: 18),
                              alignment: Alignment.center,
                              decoration: BoxDecoration(
                                color: _CodaPalette.fill(c),
                                borderRadius: BorderRadius.circular(999),
                              ),
                              child: Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  Icon(Icons.shuffle_rounded, color: c.text, size: 17),
                                  const SizedBox(width: 6),
                                  Text('随机播放', style: TextStyle(color: c.text, fontSize: 13.5, fontWeight: FontWeight.w600)),
                                ],
                              ),
                            ),
                          ),
                        ),
                      ],
                    ],
                  ),
                ],
              ),
            ),
          ],
        ),
        const SizedBox(height: 18),
        Divider(color: _CodaPalette.hairline(c), height: 1),
        const SizedBox(height: 6),
        Expanded(
          child: _loadingCollection
              ? const YMMusicTrackListSkeleton()
              : tracks.isEmpty
                  ? Center(child: Text(q.isEmpty ? '暂无歌曲列表' : '未找到匹配「$q」的歌曲', style: TextStyle(color: c.secondary, fontSize: 14)))
                  : ListView.builder(
                      padding: const EdgeInsets.only(bottom: 96),
                      itemCount: tracks.length,
                      itemBuilder: (_, i) {
                        final t = tracks[i];
                        return _MusicTrackRowTile(
                          track: t,
                          index: i + 1,
                          active: ctrl.currentTrack?.uid == t.uid,
                          favorited: ctrl.isMusicFavorited(t),
                          onTap: () => ctrl.playMusicTrack(t, queue: tracks),
                          onPlayNext: () => ctrl.playTrackNextInQueue(t),
                          onOpenAlbum: t.album.trim().isNotEmpty ? () => _openAlbumForTrack(t) : null,
                          onToggleFav: () => ctrl.toggleMusicFavorite(t),
                        );
                      },
                    ),
        ),
      ],
    );
  }

  Widget _buildNoMusicSourceEmpty(IdjColors c) {
    return Center(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            width: 64,
            height: 64,
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              gradient: _CodaPalette.accentGradient(c),
            ),
            child: Icon(Icons.music_note_rounded, size: 30, color: _CodaPalette.onAccent(c)),
          ),
          const SizedBox(height: 14),
          Text('尚未安装音乐插件或音源', style: TextStyle(color: c.text, fontSize: 18, fontWeight: FontWeight.w800)),
          const SizedBox(height: 6),
          Text('可在「音源与 NAS」导入插件订阅、MusicFree / 洛雪 JS 或添加个人 Navidrome NAS',
              style: TextStyle(color: c.secondary, fontSize: 13)),
          const SizedBox(height: 20),
          MouseRegion(
            cursor: SystemMouseCursors.click,
            child: GestureDetector(
              onTap: () => _selectSubTab(4),
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 22, vertical: 11),
                decoration: BoxDecoration(
                  color: _CodaPalette.primaryCTA(c),
                  borderRadius: BorderRadius.circular(999),
                ),
                child: Text('前往音源设置',
                    style: TextStyle(color: _CodaPalette.onPrimaryCTA(c), fontSize: 13.5, fontWeight: FontWeight.w700)),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

// ==================== Coda Desktop Sub-Widgets ====================

class _CodaDesktopFeaturedCard extends StatefulWidget {
  final String badge;
  final IconData badgeIcon;
  final String headline;
  final String caption;
  final String detail;
  final String coverUrl;
  final List<Color> palette;
  final VoidCallback onTap;
  final VoidCallback onPlay;

  const _CodaDesktopFeaturedCard({
    required this.badge,
    required this.badgeIcon,
    required this.headline,
    required this.caption,
    required this.detail,
    required this.coverUrl,
    required this.palette,
    required this.onTap,
    required this.onPlay,
  });

  @override
  State<_CodaDesktopFeaturedCard> createState() => _CodaDesktopFeaturedCardState();
}

class _CodaDesktopFeaturedCardState extends State<_CodaDesktopFeaturedCard> {
  bool _hovered = false;

  @override
  Widget build(BuildContext context) {
    final c = context.idj;
    final isCover = widget.coverUrl.isNotEmpty;
    final p = widget.palette;
    final deep = p.length > 2 ? p[2] : _CodaPalette.accentDeep(c);

    return MouseRegion(
      cursor: SystemMouseCursors.click,
      onEnter: (_) => setState(() => _hovered = true),
      onExit: (_) => setState(() => _hovered = false),
      child: GestureDetector(
        onTap: widget.onTap,
        child: AnimatedScale(
          duration: const Duration(milliseconds: 180),
          curve: Curves.easeOutCubic,
          scale: _hovered ? 1.02 : 1.0,
          child: Container(
            width: 218,
            height: 286,
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(22),
              boxShadow: [
                BoxShadow(
                  color: deep.withValues(alpha: _hovered ? 0.34 : 0.22),
                  blurRadius: _hovered ? 18 : 12,
                  offset: const Offset(0, 7),
                ),
              ],
            ),
            child: ClipRRect(
              borderRadius: BorderRadius.circular(22),
              child: Stack(
                fit: StackFit.expand,
                children: [
                  // Flowing gradient / Cover-melt background
                  Container(
                    decoration: BoxDecoration(
                      gradient: LinearGradient(
                        begin: Alignment.topLeft,
                        end: Alignment.bottomRight,
                        colors: [p[0], p.length > 3 ? p[3] : p[1], deep],
                      ),
                    ),
                  ),
                  if (isCover) ...[
                    Positioned(
                      top: 0,
                      left: 0,
                      right: 0,
                      height: 218,
                      child: Image.network(
                        widget.coverUrl,
                        fit: BoxFit.cover,
                        gaplessPlayback: true,
                        errorBuilder: (_, _, _) => const SizedBox.shrink(),
                      ),
                    ),
                    DecoratedBox(
                      decoration: BoxDecoration(
                        gradient: LinearGradient(
                          begin: Alignment.topCenter,
                          end: Alignment.bottomCenter,
                          stops: const [0.0, 0.52, 0.78, 1.0],
                          colors: [
                            Colors.black.withValues(alpha: 0.22),
                            Colors.transparent,
                            deep.withValues(alpha: 0.88),
                            deep,
                          ],
                        ),
                      ),
                    ),
                  ] else ...[
                    // Soft overlapping gradient cloud accents
                    Positioned(
                      top: -28,
                      right: -24,
                      child: ImageFiltered(
                        imageFilter: ImageFilter.blur(sigmaX: 28, sigmaY: 28),
                        child: Container(
                          width: 140,
                          height: 110,
                          decoration: BoxDecoration(color: p[1].withValues(alpha: 0.85), shape: BoxShape.circle),
                        ),
                      ),
                    ),
                    Positioned(
                      bottom: 24,
                      left: -30,
                      child: ImageFiltered(
                        imageFilter: ImageFilter.blur(sigmaX: 28, sigmaY: 28),
                        child: Container(
                          width: 150,
                          height: 110,
                          decoration: BoxDecoration(color: deep.withValues(alpha: 0.72), shape: BoxShape.circle),
                        ),
                      ),
                    ),
                    DecoratedBox(
                      decoration: BoxDecoration(
                        gradient: LinearGradient(
                          begin: Alignment.topCenter,
                          end: Alignment.bottomCenter,
                          stops: const [0.45, 1.0],
                          colors: [Colors.transparent, deep.withValues(alpha: 0.65)],
                        ),
                      ),
                    ),
                  ],

                  // Top-left platform badge
                  Positioned(
                    top: 14,
                    left: 15,
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(widget.badgeIcon, color: Colors.white, size: 14),
                        const SizedBox(width: 5),
                        Text(
                          widget.badge,
                          style: const TextStyle(
                            color: Colors.white,
                            fontSize: 12.5,
                            fontWeight: FontWeight.w700,
                            shadows: [Shadow(color: Color(0x55000000), blurRadius: 4)],
                          ),
                        ),
                      ],
                    ),
                  ),

                  // Top-right hover white circular play button (Coda FeaturedCardPlayButton)
                  Positioned(
                    top: 10,
                    right: 10,
                    child: AnimatedOpacity(
                      duration: const Duration(milliseconds: 160),
                      opacity: _hovered ? 1.0 : 0.0,
                      child: GestureDetector(
                        onTap: widget.onPlay,
                        child: Container(
                          width: 34,
                          height: 34,
                          decoration: const BoxDecoration(
                            color: Colors.white,
                            shape: BoxShape.circle,
                            boxShadow: [BoxShadow(color: Color(0x33000000), blurRadius: 8, offset: Offset(0, 3))],
                          ),
                          child: Icon(Icons.play_arrow_rounded, color: deep, size: 20),
                        ),
                      ),
                    ),
                  ),

                  // Big centered title for mix cards
                  if (!isCover)
                    Center(
                      child: Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 14),
                        child: Text(
                          widget.headline,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            color: Colors.white,
                            fontSize: 32,
                            fontWeight: FontWeight.w800,
                            shadows: [Shadow(color: Color(0x28000000), blurRadius: 8, offset: Offset(0, 2))],
                          ),
                        ),
                      ),
                    ),

                  // Bottom text stack
                  Positioned(
                    left: 15,
                    right: 15,
                    bottom: 14,
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(
                          widget.caption,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(color: Color(0xDDFFFFFF), fontSize: 11.5, fontWeight: FontWeight.w600),
                        ),
                        if (isCover) ...[
                          const SizedBox(height: 2),
                          Text(
                            widget.headline,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(color: Colors.white, fontSize: 16, fontWeight: FontWeight.w800),
                          ),
                        ],
                        const SizedBox(height: 3),
                        Text(
                          widget.detail.isNotEmpty ? widget.detail : '点击进入详情或直接播放',
                          maxLines: isCover ? 1 : 2,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(color: Color(0xE6FFFFFF), fontSize: 12, height: 1.3),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _PlaylistTile extends StatefulWidget {
  final MusicPlaylist playlist;
  final VoidCallback onTap;

  const _PlaylistTile({required this.playlist, required this.onTap});

  @override
  State<_PlaylistTile> createState() => _PlaylistTileState();
}

class _PlaylistTileState extends State<_PlaylistTile> {
  bool _hovered = false;

  @override
  Widget build(BuildContext context) {
    final c = context.idj;
    final pl = widget.playlist;
    return MouseRegion(
      cursor: SystemMouseCursors.click,
      onEnter: (_) => setState(() => _hovered = true),
      onExit: (_) => setState(() => _hovered = false),
      child: GestureDetector(
        onTap: widget.onTap,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Expanded(
              child: AnimatedScale(
                duration: const Duration(milliseconds: 160),
                scale: _hovered ? 1.02 : 1.0,
                child: Container(
                  decoration: BoxDecoration(
                    borderRadius: BorderRadius.circular(18),
                    boxShadow: [
                      BoxShadow(
                        color: Colors.black.withValues(alpha: _hovered ? 0.16 : 0.08),
                        blurRadius: _hovered ? 14 : 8,
                        offset: const Offset(0, 4),
                      ),
                    ],
                  ),
                  child: ClipRRect(
                    borderRadius: BorderRadius.circular(18),
                    child: Stack(
                      fit: StackFit.expand,
                      children: [
                        if (pl.cover.isNotEmpty)
                          Image.network(
                            pl.cover,
                            fit: BoxFit.cover,
                            gaplessPlayback: true,
                            errorBuilder: (_, _, _) => Container(color: _CodaPalette.card(c)),
                          )
                        else
                          Container(
                            color: _CodaPalette.card(c),
                            alignment: Alignment.center,
                            child: Icon(Icons.album_rounded, color: c.tertiary, size: 32),
                          ),
                        // Top-left subtle monochrome source mark
                        Positioned(
                          top: 8,
                          left: 8,
                          child: Container(
                            padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 3),
                            decoration: BoxDecoration(
                              color: Colors.black.withValues(alpha: 0.28),
                              borderRadius: BorderRadius.circular(999),
                            ),
                            child: Text(
                              pl.pluginName.replaceAll('全平台音乐目录（洛雪伴侣）', '精选'),
                              style: const TextStyle(color: Colors.white, fontSize: 9.5, fontWeight: FontWeight.w600),
                            ),
                          ),
                        ),
                        // Top-right Coda PlayCountBadge
                        if (pl.playCountText.isNotEmpty)
                          Positioned(
                            top: 8,
                            right: 8,
                            child: Container(
                              padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 3),
                              decoration: BoxDecoration(
                                color: Colors.black.withValues(alpha: 0.45),
                                borderRadius: BorderRadius.circular(999),
                              ),
                              child: Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  const Icon(Icons.play_arrow_rounded, color: Colors.white, size: 11),
                                  const SizedBox(width: 2),
                                  Text(
                                    pl.playCountText,
                                    style: const TextStyle(color: Colors.white, fontSize: 10, fontWeight: FontWeight.w600),
                                  ),
                                ],
                              ),
                            ),
                          ),
                        // Hover bottom-left Coda PlayOverlayButton
                        Positioned(
                          left: 9,
                          bottom: 9,
                          child: AnimatedOpacity(
                            duration: const Duration(milliseconds: 160),
                            opacity: _hovered ? 1.0 : 0.0,
                            child: Container(
                              width: 36,
                              height: 36,
                              decoration: BoxDecoration(
                                color: _CodaPalette.accent(c),
                                shape: BoxShape.circle,
                                boxShadow: const [BoxShadow(color: Color(0x44000000), blurRadius: 8, offset: Offset(0, 3))],
                              ),
                              child: Icon(Icons.play_arrow_rounded, color: _CodaPalette.onAccent(c), size: 20),
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
            const SizedBox(height: 8),
            SizedBox(
              height: 36,
              child: Text(
                pl.name,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  color: _hovered ? _CodaPalette.accent(c) : c.text,
                  fontSize: 13,
                  fontWeight: FontWeight.w600,
                  height: 1.32,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _ChartCard extends StatelessWidget {
  final MusicChart chart;
  final VoidCallback onTap;
  final VoidCallback onPlayFirst;

  const _ChartCard({required this.chart, required this.onTap, required this.onPlayFirst});

  @override
  Widget build(BuildContext context) {
    final c = context.idj;
    final cover = chart.covers.firstOrNull ?? '';
    return MouseRegion(
      cursor: SystemMouseCursors.click,
      child: GestureDetector(
        onTap: onTap,
        child: Container(
          padding: const EdgeInsets.all(13),
          decoration: BoxDecoration(
            color: _CodaPalette.card(c),
            borderRadius: BorderRadius.circular(18),
            border: Border.all(color: _CodaPalette.hairline(c)),
          ),
          child: Row(
            children: [
              Stack(
                children: [
                  ClipRRect(
                    borderRadius: BorderRadius.circular(13),
                    child: cover.isNotEmpty
                        ? Image.network(
                            cover,
                            width: 108,
                            height: 108,
                            fit: BoxFit.cover,
                            gaplessPlayback: true,
                            errorBuilder: (_, _, _) => _ChartFallbackCover(title: chart.name),
                          )
                        : _ChartFallbackCover(title: chart.name),
                  ),
                  Positioned(
                    right: 6,
                    bottom: 6,
                    child: GestureDetector(
                      onTap: onPlayFirst,
                      child: Container(
                        width: 30,
                        height: 30,
                        decoration: BoxDecoration(color: _CodaPalette.accent(c), shape: BoxShape.circle),
                        child: Icon(Icons.play_arrow_rounded, color: _CodaPalette.onAccent(c), size: 18),
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(width: 14),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    Row(
                      children: [
                        Expanded(
                          child: Text(chart.name,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(color: c.text, fontSize: 15.5, fontWeight: FontWeight.w800)),
                        ),
                        const SizedBox(width: 6),
                        Container(
                          padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
                          decoration: BoxDecoration(
                            color: _CodaPalette.accent(c).withValues(alpha: 0.12),
                            borderRadius: BorderRadius.circular(999),
                          ),
                          child: Text(
                            chart.pluginName.replaceAll('全平台音乐目录（洛雪伴侣）', '热门榜'),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(color: _CodaPalette.accent(c), fontSize: 10.5, fontWeight: FontWeight.w700),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 8),
                    ...chart.tracks.take(3).toList().asMap().entries.map((entry) {
                      final i = entry.key;
                      final t = entry.value;
                      return Padding(
                        padding: const EdgeInsets.only(bottom: 4),
                        child: Row(
                          children: [
                            SizedBox(
                              width: 16,
                              child: Text(
                                '${i + 1}',
                                style: IdjFonts.monoStyle(
                                  color: i == 0 ? _CodaPalette.accent(c) : c.tertiary,
                                  fontSize: 12,
                                  fontWeight: FontWeight.w800,
                                ),
                              ),
                            ),
                            Expanded(
                              child: Text(
                                '${t.title} - ${t.artist}',
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(color: c.secondary, fontSize: 12.2),
                              ),
                            ),
                          ],
                        ),
                      );
                    }),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _MusicTrackRowTile extends StatelessWidget {
  final MusicTrack track;
  final int? index;
  final bool active;
  final bool favorited;
  final bool dense;
  final bool showDivider;
  final VoidCallback onTap;
  final VoidCallback? onPlayNext;
  final VoidCallback? onOpenAlbum;
  final VoidCallback onToggleFav;

  const _MusicTrackRowTile({
    required this.track,
    this.index,
    required this.active,
    required this.favorited,
    this.dense = false,
    this.showDivider = true,
    required this.onTap,
    this.onPlayNext,
    this.onOpenAlbum,
    required this.onToggleFav,
  });

  @override
  Widget build(BuildContext context) {
    final c = context.idj;
    final artSide = dense ? 44.0 : 46.0;
    return MouseRegion(
      cursor: SystemMouseCursors.click,
      child: GestureDetector(
        onTap: onTap,
        child: Container(
          padding: EdgeInsets.symmetric(horizontal: dense ? 6 : 8, vertical: dense ? 7 : 8),
          decoration: BoxDecoration(
            color: active ? _CodaPalette.accent(c).withValues(alpha: c.dark ? 0.14 : 0.08) : Colors.transparent,
            borderRadius: active ? BorderRadius.circular(10) : null,
            border: showDivider ? Border(bottom: BorderSide(color: _CodaPalette.hairline(c), width: 0.6)) : null,
          ),
          child: Row(
            children: [
              if (index != null)
                SizedBox(
                  width: 28,
                  child: Text(
                    '$index',
                    textAlign: TextAlign.center,
                    style: IdjFonts.monoStyle(
                      color: active || (index! <= 3) ? _CodaPalette.accent(c) : c.tertiary,
                      fontSize: 12.5,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
              ClipRRect(
                borderRadius: BorderRadius.circular(dense ? 6 : 8),
                child: track.cover.isNotEmpty
                    ? Image.network(
                        track.cover,
                        width: artSide,
                        height: artSide,
                        fit: BoxFit.cover,
                        gaplessPlayback: true,
                        errorBuilder: (_, _, _) => Container(width: artSide, height: artSide, color: _CodaPalette.card(c)),
                      )
                    : Container(
                        width: artSide,
                        height: artSide,
                        color: _CodaPalette.card(c),
                        child: Icon(Icons.music_note_rounded, color: c.secondary, size: 18),
                      ),
              ),
              const SizedBox(width: 11),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      track.title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        color: active ? _CodaPalette.accent(c) : c.text,
                        fontSize: dense ? 13.5 : 14,
                        fontWeight: active ? FontWeight.w700 : FontWeight.w600,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      '${track.artist}${track.album.isNotEmpty ? " - ${track.album}" : ""}',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(color: c.secondary, fontSize: 11.8),
                    ),
                  ],
                ),
              ),
              if (active) ...[
                const SizedBox(width: 8),
                _CodaEqualizerBars(active: true, color: _CodaPalette.accent(c), height: 13),
              ] else if (!dense) ...[
                const SizedBox(width: 8),
                Text(track.platform, style: TextStyle(color: c.tertiary, fontSize: 11)),
              ],
              if (!dense && onOpenAlbum != null) ...[
                const SizedBox(width: 2),
                IconButton(
                  visualDensity: VisualDensity.compact,
                  tooltip: '查看专辑：${track.album}',
                  onPressed: onOpenAlbum,
                  icon: Icon(Icons.album_outlined, color: c.secondary, size: 17),
                ),
              ],
              if (!dense && onPlayNext != null)
                IconButton(
                  visualDensity: VisualDensity.compact,
                  tooltip: '下一首播放',
                  onPressed: onPlayNext,
                  icon: Icon(Icons.playlist_play_rounded, color: c.secondary, size: 19),
                ),
              IconButton(
                visualDensity: VisualDensity.compact,
                onPressed: onToggleFav,
                icon: Icon(
                  favorited ? Icons.favorite_rounded : Icons.favorite_border_rounded,
                  color: favorited ? _CodaPalette.heart(c) : c.tertiary,
                  size: 17,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _CodaEqualizerBars extends StatefulWidget {
  final bool active;
  final Color color;
  final double height;
  const _CodaEqualizerBars({required this.active, required this.color, this.height = 13});

  @override
  State<_CodaEqualizerBars> createState() => _CodaEqualizerBarsState();
}

class _CodaEqualizerBarsState extends State<_CodaEqualizerBars> with SingleTickerProviderStateMixin {
  late final AnimationController _ac;

  @override
  void initState() {
    super.initState();
    _ac = AnimationController(vsync: this, duration: const Duration(milliseconds: 900));
    if (widget.active) _ac.repeat(reverse: true);
  }

  @override
  void didUpdateWidget(covariant _CodaEqualizerBars oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.active && !_ac.isAnimating) {
      _ac.repeat(reverse: true);
    } else if (!widget.active && _ac.isAnimating) {
      _ac.stop();
    }
  }

  @override
  void dispose() {
    _ac.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: _ac,
      builder: (_, _) {
        final t = _ac.value;
        final h1 = widget.height * (0.3 + 0.65 * t);
        final h2 = widget.height * (0.95 - 0.55 * t);
        final h3 = widget.height * (0.35 + 0.6 * (1 - (t - 0.5).abs() * 2));
        final h4 = widget.height * (0.25 + 0.7 * (1 - t));
        return SizedBox(
          width: 16,
          height: widget.height,
          child: Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            crossAxisAlignment: CrossAxisAlignment.end,
            children: [h1, h2, h3, h4]
                .map((h) => Container(
                      width: 2.4,
                      height: h.clamp(3.0, widget.height),
                      decoration: BoxDecoration(color: widget.color, borderRadius: BorderRadius.circular(1.2)),
                    ))
                .toList(),
          ),
        );
      },
    );
  }
}

class _UserInitialAvatar extends StatelessWidget {
  final String text;
  const _UserInitialAvatar({required this.text});

  @override
  Widget build(BuildContext context) {
    final c = context.idj;
    return Container(
      color: _CodaPalette.accent(c).withValues(alpha: 0.16),
      alignment: Alignment.center,
      child: Text(
        text.toUpperCase(),
        style: TextStyle(color: _CodaPalette.accent(c), fontSize: 18, fontWeight: FontWeight.w900),
      ),
    );
  }
}

class _ChartFallbackCover extends StatelessWidget {
  final String title;
  const _ChartFallbackCover({required this.title});

  @override
  Widget build(BuildContext context) {
    final c = context.idj;
    final ch = title.isNotEmpty ? title.substring(0, 1) : '榜';
    return Container(
      width: 108,
      height: 108,
      decoration: BoxDecoration(
        gradient: _CodaPalette.accentGradient(c),
      ),
      alignment: Alignment.center,
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          Text(ch, style: TextStyle(color: _CodaPalette.onAccent(c), fontSize: 32, fontWeight: FontWeight.w900)),
          const SizedBox(height: 2),
          Text(
            'TOP CHART',
            style: TextStyle(
              color: _CodaPalette.onAccent(c).withValues(alpha: 0.78),
              fontSize: 9,
              letterSpacing: 1,
              fontWeight: FontWeight.w700,
            ),
          ),
        ],
      ),
    );
  }
}
