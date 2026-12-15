import 'dart:io';
import 'dart:ui' as ui;
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:media_kit/media_kit.dart';
import 'package:window_manager/window_manager.dart';
import 'package:iduanju_desktop/core/app_controller.dart';
import 'package:iduanju_desktop/main.dart';

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  final shotDir =
      Platform.environment['IDJ_SHOT_DIR'] ?? '${Directory.systemTemp.path}/idj_ui_shots';

  Future<void> pumpUntil(
    WidgetTester tester,
    bool Function() cond, {
    int maxTicks = 50,
    Duration step = const Duration(milliseconds: 250),
  }) async {
    for (int i = 0; i < maxTicks; i++) {
      await tester.pump(step);
      if (cond()) {
        // Extra frames for images/animations to settle
        await tester.pump(const Duration(milliseconds: 600));
        await tester.pump(const Duration(milliseconds: 600));
        return;
      }
    }
  }

  Future<void> capture(WidgetTester tester, GlobalKey key, String name) async {
    await tester.pump(const Duration(milliseconds: 400));
    final boundary = key.currentContext!.findRenderObject() as RenderRepaintBoundary;
    final img = await boundary.toImage(pixelRatio: 1.5);
    final byteData = await img.toByteData(format: ui.ImageByteFormat.png);
    final bytes = byteData!.buffer.asUint8List();
    final dir = Directory(shotDir);
    if (!dir.existsSync()) dir.createSync(recursive: true);
    final out = File('$shotDir/$name.png');
    out.writeAsBytesSync(bytes);
    debugPrint('CAPTURED $name.png (${bytes.length} bytes)');
  }

  testWidgets('Full live macOS UI drive across Home, Discover, Detail, Actor, Music & Profile',
      (tester) async {
    MediaKit.ensureInitialized();
    await windowManager.ensureInitialized();
    await windowManager.setSize(const Size(1360, 860));

    final ctrl = AppController();
    final rootKey = GlobalKey();

    await tester.pumpWidget(
      RepaintBoundary(
        key: rootKey,
        child: IDuanJuDesktopApp(controller: ctrl),
      ),
    );

    // Boot against real user subscription data
    await ctrl.bootstrap();
    await pumpUntil(tester, () => ctrl.initialized && !ctrl.loadingHome && ctrl.homeItems.isNotEmpty,
        maxTicks: 40);

    expect(ctrl.plugins.length, greaterThanOrEqualTo(7), reason: 'All 7 subscription plugins loaded');
    expect(ctrl.homeCategories.length, greaterThanOrEqualTo(10), reason: 'Hongguo 24 categories loaded');
    expect(ctrl.homeItems.isNotEmpty, isTrue, reason: 'Home items loaded');

    // 1. Home (全部·热播)
    await capture(tester, rootKey, '01_home');

    // 2. Switch to 真人剧 -> open 42:58 Detail Page (has cast + episodes)
    await ctrl.selectHomeGroup('真人剧');
    await pumpUntil(tester, () => !ctrl.loadingHome && ctrl.homeItems.isNotEmpty);
    await ctrl.openDetail(ctrl.homeItems.first);
    await pumpUntil(tester, () => !ctrl.loadingDetail && (ctrl.inspectingDetail?.lines.isNotEmpty ?? false));
    expect(ctrl.inspectingDetail!.lines.first.episodes.isNotEmpty, isTrue);
    await capture(tester, rootKey, '02_detail');

    // 3. Open first Cast Actor Profile if present
    final firstCast = ctrl.inspectingDetail!.cast.where((a) => a.id.isNotEmpty).firstOrNull;
    if (firstCast != null) {
      await ctrl.openActorProfile(ctrl.inspectingDetail!.pluginId, firstCast.id, fallbackName: firstCast.name);
      await pumpUntil(tester, () => !ctrl.loadingActor, maxTicks: 60);
      await capture(tester, rootKey, '03_actor_profile');
      ctrl.closeOverlays();
    }
    ctrl.closeOverlays();
    await tester.pump(const Duration(milliseconds: 300));

    // 4. Discover -> 榜单
    ctrl.setTab(NavTab.discover);
    await pumpUntil(tester, () => !ctrl.loadingDiscoverRank && ctrl.discoverRankItems.isNotEmpty);
    await capture(tester, rootKey, '04_discover_rank');

    // 5. Discover -> 筛选找片 (7-row filterPanel)
    ctrl.setDiscoverMode(1);
    await pumpUntil(tester, () => !ctrl.loadingFilter && ctrl.filterRows.isNotEmpty && ctrl.filterItems.isNotEmpty);
    expect(ctrl.filterRows.length, greaterThanOrEqualTo(5));
    await capture(tester, rootKey, '05_discover_filter');

    // 6. Discover -> 剧星榜 (Top-3 Podium + Ranked Actors)
    ctrl.setDiscoverMode(2);
    await pumpUntil(tester, () => !ctrl.loadingActorRank && ctrl.rankedActors.length >= 6);
    await capture(tester, rootKey, '06_discover_actors');

    // 7. Music -> 发现 (Daily 30 + FM + 今日乐签 + 36 Playlists)
    ctrl.setTab(NavTab.music);
    await pumpUntil(tester, () => ctrl.musicHubLoaded && !ctrl.loadingMusicHub, maxTicks: 60);
    expect(ctrl.unifiedMusicSources.length, greaterThanOrEqualTo(5));
    expect(ctrl.musicCharts.isNotEmpty, isTrue);
    expect(ctrl.musicPlaylists.isNotEmpty, isTrue);
    await capture(tester, rootKey, '07_music_discover');

    // 8. Music -> 排行
    await tester.tap(find.text('排行'));
    await tester.pump(const Duration(milliseconds: 600));
    await capture(tester, rootKey, '08_music_charts');

    // 9. Music -> 音源 (5)
    await tester.tap(find.textContaining('音源 ('));
    await tester.pump(const Duration(milliseconds: 600));
    await capture(tester, rootKey, '09_music_sources');

    // 10. Play a real track & inspect persistent Mini Bar -> global Now Playing overlay + 正在播放 tab
    final sampleTrack = ctrl.musicDailyTracks.firstOrNull ?? ctrl.musicCharts.first.tracks.first;
    debugPrint('STEP10: playMusicTrack ${sampleTrack.title} (${sampleTrack.pluginId})');
    await ctrl.playMusicTrack(sampleTrack, queue: ctrl.musicDailyTracks);
    debugPrint('STEP10: resolved quality=${ctrl.currentAudioQuality}');
    await pumpUntil(tester, () => ctrl.currentAudioQuality.isNotEmpty, maxTicks: 15);
    // Switch to Home and verify Mini Bar stays visible and opens global Now Playing overlay WITHOUT changing tab!
    ctrl.setTab(NavTab.home);
    await tester.pump(const Duration(milliseconds: 500));
    debugPrint('STEP10: on Home, checking Mini Bar');
    const miniBarTip = '拖动可任意挪动位置 · 点击原地展开音乐播放页';
    expect(find.byTooltip(miniBarTip), findsOneWidget);
    await tester.tap(find.text(sampleTrack.title).last);
    await tester.pump(const Duration(milliseconds: 600));
    debugPrint('STEP10: tapped Mini Bar, open=${ctrl.musicNowPlayingOpen}');
    expect(ctrl.musicNowPlayingOpen, isTrue, reason: 'Tapping Mini Bar opens global Now Playing overlay');
    expect(ctrl.activeTab, NavTab.home, reason: 'Tapping Mini Bar must NOT leave Home tab');
    // Also expand EQ panel inside Now Playing to verify chips wrap cleanly!
    final eqBtn = find.textContaining('音效 · ');
    if (eqBtn.evaluate().isNotEmpty) {
      await tester.tap(eqBtn.first);
      await tester.pump(const Duration(milliseconds: 400));
    }
    await capture(tester, rootKey, '18_music_minibar_overlay');
    await tester.tap(find.text('收起'));
    await tester.pump(const Duration(milliseconds: 400));
    expect(ctrl.musicNowPlayingOpen, isFalse);
    expect(find.byTooltip(miniBarTip), findsOneWidget,
        reason: 'Mini Bar stays visible after closing overlay');

    // Return to Music -> 发现 and confirm Mini Bar stays visible inside Music too!
    ctrl.setTab(NavTab.music);
    ctrl.setMusicSubTab(0);
    await tester.pump(const Duration(milliseconds: 500));
    expect(find.byTooltip(miniBarTip), findsOneWidget,
        reason: 'Mini Bar stays visible on Music Discover tab');
    await tester.tap(find.text('正在播放'));
    await tester.pump(const Duration(milliseconds: 600));
    await capture(tester, rootKey, '10_music_playing');
    await ctrl.musicPlayer.pause();

    // 11. Profile -> 片库与账号
    ctrl.setTab(NavTab.plugins);
    await tester.pump(const Duration(milliseconds: 600));
    await capture(tester, rootKey, '11_profile_accounts');

    // 12. Profile -> Open real Hongguo QR Login Dialog
    final scanBtns = find.text('去扫码');
    if (scanBtns.evaluate().isNotEmpty) {
      await tester.tap(scanBtns.first);
      await tester.pump(const Duration(milliseconds: 1800));
      await capture(tester, rootKey, '12_qr_login');
      await tester.tap(find.byIcon(Icons.close_rounded).last);
      await tester.pump(const Duration(milliseconds: 400));
    }

    // 13. Profile -> 插件与订阅
    await tester.tap(find.textContaining('插件与订阅'));
    await tester.pump(const Duration(milliseconds: 500));
    await capture(tester, rootKey, '13_profile_plugins');

    // 14. Profile -> 设置与同步 (also capture scrolled view to verify EQ Wrap & segmented controls)
    await tester.tap(find.text('设置与同步'));
    await tester.pump(const Duration(milliseconds: 500));
    await capture(tester, rootKey, '14_profile_settings');
    final eqHeader = find.text('默认音乐音效 (EQ)');
    if (eqHeader.evaluate().isNotEmpty) {
      await tester.ensureVisible(eqHeader);
      await tester.pump(const Duration(milliseconds: 400));
      await capture(tester, rootKey, '14b_profile_settings_eq');
    }

    // 20-23. Modals & Light Mode verification on Home
    ctrl.setTab(NavTab.home);
    await tester.pump(const Duration(milliseconds: 500));
    ctrl.setSourceManageOpen(true);
    await tester.pump(const Duration(milliseconds: 500));
    await capture(tester, rootKey, '20_source_manage_modal');
    ctrl.setSourceManageOpen(false);
    await tester.pump(const Duration(milliseconds: 400));

    ctrl.setCommandPalette(true);
    await tester.pump(const Duration(milliseconds: 500));
    await capture(tester, rootKey, '22_command_palette');
    ctrl.setCommandPalette(false);
    await tester.pump(const Duration(milliseconds: 400));

    ctrl.reopenOnboarding();
    await tester.pump(const Duration(milliseconds: 500));
    await capture(tester, rootKey, '21_onboarding');
    ctrl.completeOnboarding();
    await tester.pump(const Duration(milliseconds: 400));

    final wasDark = ctrl.settings.darkMode;
    ctrl.toggleTheme();
    await tester.pump(const Duration(milliseconds: 500));
    await capture(tester, rootKey, '23_home_light_mode');
    if (ctrl.settings.darkMode != wasDark) {
      ctrl.toggleTheme();
      await tester.pump(const Duration(milliseconds: 400));
    }

    // 15. Also test live video playback (Hongguo v2.0.2 CENC proxy + libmpv!)
    if (ctrl.homeItems.isNotEmpty) {
      await ctrl.openMedia(ctrl.homeItems.first);
      await pumpUntil(tester, () => !ctrl.loadingPlayer && (ctrl.activePlayResult?.streams.isNotEmpty ?? false),
          maxTicks: 40);
      expect(ctrl.playerError, isNull, reason: 'Hongguo v2.0.2 video playback should succeed cleanly');
      // Wait for libmpv to decode the first live video frame & duration
      await pumpUntil(
        tester,
        () => ctrl.videoPlayer.state.duration > Duration.zero && ctrl.videoPlayer.state.position > Duration.zero,
        maxTicks: 24,
      );
      await capture(tester, rootKey, '15_player_live');

      // 16. Verify 360x640 Mobile-Parity Mini Window HUD + Slide-Up Episode Sheet!
      await ctrl.toggleMiniDramaWindow();
      await tester.pump(const Duration(milliseconds: 800));
      expect(find.byIcon(Icons.grid_view_rounded), findsOneWidget);
      await capture(tester, rootKey, '16_mini_player');

      await tester.tap(find.byIcon(Icons.grid_view_rounded));
      await tester.pump(const Duration(milliseconds: 500));
      expect(find.textContaining('选集 · 共 '), findsOneWidget);
      await capture(tester, rootKey, '17_mini_episodes_sheet');

      await ctrl.toggleMiniDramaWindow();
      await tester.pump(const Duration(milliseconds: 500));

      // 19. Verify TRUE Dual-Window Native Floating NSPanel pop-out + Main Window browsing!
      await ctrl.popOutFloatingVideo();
      await tester.pump(const Duration(milliseconds: 900));
      expect(ctrl.floatingVideoActive, isTrue, reason: 'Native macOS floating video NSPanel opened');
      expect(ctrl.activeTab, isNot(NavTab.player), reason: 'Main window returned to browsing while floating video plays');
      expect(find.text('回主窗'), findsOneWidget);
      await capture(tester, rootKey, '19_dual_window_main_browsing');
      await ctrl.closeFloatingVideo();
      await tester.pump(const Duration(milliseconds: 400));
      await ctrl.videoPlayer.pause();
    }

    ctrl.dispose();
  });
}
