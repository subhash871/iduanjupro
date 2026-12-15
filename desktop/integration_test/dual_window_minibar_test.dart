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
    int maxTicks = 40,
    Duration step = const Duration(milliseconds: 250),
  }) async {
    for (int i = 0; i < maxTicks; i++) {
      await tester.pump(step);
      if (cond()) {
        await tester.pump(const Duration(milliseconds: 400));
        return;
      }
    }
  }

  Future<void> capture(WidgetTester tester, GlobalKey key, String name) async {
    await tester.pump(const Duration(milliseconds: 300));
    final boundary = key.currentContext!.findRenderObject() as RenderRepaintBoundary;
    final img = await boundary.toImage(pixelRatio: 1.5);
    final byteData = await img.toByteData(format: ui.ImageByteFormat.png);
    final bytes = byteData!.buffer.asUint8List();
    final dir = Directory(shotDir);
    if (!dir.existsSync()) dir.createSync(recursive: true);
    File('$shotDir/$name.png').writeAsBytesSync(bytes);
    debugPrint('CAPTURED $name.png (${bytes.length} bytes)');
  }

  testWidgets('Verify persistent Music Mini Bar overlay + True Dual-Window Floating Video NSPanel',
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

    await ctrl.bootstrap();
    await pumpUntil(tester, () => ctrl.initialized && !ctrl.loadingHome && ctrl.homeItems.isNotEmpty);
    debugPrint('BOOTED: plugins=${ctrl.plugins.length} homeItems=${ctrl.homeItems.length}');

    // 1. Load Music Hub & play a track — verify Mini Bar stays visible INSIDE Music Discover AND on Home!
    ctrl.setTab(NavTab.music);
    await pumpUntil(tester, () => ctrl.musicHubLoaded && !ctrl.loadingMusicHub, maxTicks: 50);
    final track = ctrl.musicDailyTracks.firstOrNull ?? ctrl.musicCharts.first.tracks.first;
    await ctrl.playMusicTrack(track, queue: ctrl.musicDailyTracks);
    await pumpUntil(tester, () => ctrl.currentTrack != null && ctrl.currentAudioQuality.isNotEmpty, maxTicks: 24);
    await tester.pump(const Duration(milliseconds: 400));

    // Confirm Mini Bar is STILL visible on Music -> 发现!
    expect(ctrl.activeTab, NavTab.music);
    expect(ctrl.musicSubTab, 0);
    expect(find.byTooltip('点击原地展开歌词与播放详情（不切换当前页面）'), findsOneWidget,
        reason: 'Mini Bar MUST remain visible inside Music Discover');
    await capture(tester, rootKey, '20_music_discover_with_minibar');

    // Switch to Home, confirm Mini Bar stays visible, and tap it -> opens global Now Playing overlay WITHOUT leaving Home!
    ctrl.setTab(NavTab.home);
    await tester.pump(const Duration(milliseconds: 500));
    expect(find.byTooltip('点击原地展开歌词与播放详情（不切换当前页面）'), findsOneWidget);
    await tester.tap(find.text(track.title).last);
    await tester.pump(const Duration(milliseconds: 500));
    expect(ctrl.musicNowPlayingOpen, isTrue, reason: 'Tapping Mini Bar opens global Now Playing overlay');
    expect(ctrl.activeTab, NavTab.home, reason: 'Tapping Mini Bar must NOT jump away from Home');
    await capture(tester, rootKey, '21_global_music_overlay');

    // Collapse overlay -> back on Home with Mini Bar STILL right there!
    await tester.tap(find.text('收起'));
    await tester.pump(const Duration(milliseconds: 400));
    expect(ctrl.musicNowPlayingOpen, isFalse);
    expect(ctrl.activeTab, NavTab.home);
    expect(find.byTooltip('点击原地展开歌词与播放详情（不切换当前页面）'), findsOneWidget,
        reason: 'Mini Bar MUST stay visible after collapsing overlay');
    await ctrl.musicPlayer.pause();

    // 2. Open live short drama -> Pop out TRUE Independent Native macOS Floating NSPanel!
    await ctrl.openMedia(ctrl.homeItems.first);
    await pumpUntil(tester, () => !ctrl.loadingPlayer && (ctrl.activePlayResult?.streams.isNotEmpty ?? false),
        maxTicks: 40);
    expect(ctrl.playerError, isNull);
    await tester.pump(const Duration(milliseconds: 800));

    await ctrl.popOutFloatingVideo();
    await tester.pump(const Duration(milliseconds: 900));
    expect(ctrl.floatingVideoActive, isTrue, reason: 'Independent macOS NSPanel floating player opened');
    expect(ctrl.activeTab, NavTab.home, reason: 'Main window returned cleanly to full-size Home browsing');
    expect(find.text('回主窗'), findsOneWidget, reason: 'Top bar shows live floating-window pill');
    await capture(tester, rootKey, '22_dual_window_main_browsing');

    // Seamless restore back to main window player!
    await ctrl.restoreFloatingVideoToMain();
    await tester.pump(const Duration(milliseconds: 800));
    expect(ctrl.floatingVideoActive, isFalse, reason: 'Restored smoothly back into Main Window player');
    expect(ctrl.activeTab, NavTab.player);
    await ctrl.videoPlayer.pause();

    ctrl.dispose();
  });
}
