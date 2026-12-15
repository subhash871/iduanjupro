import 'dart:io';
import 'dart:ui' as ui;
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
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
      Platform.environment['IDJ_SHOT_DIR'] ?? '${Directory.systemTemp.path}/idj_comic_ui_shots';

  Future<void> pumpUntil(
    WidgetTester tester,
    bool Function() cond, {
    int maxTicks = 80,
    Duration step = const Duration(milliseconds: 250),
  }) async {
    for (int i = 0; i < maxTicks; i++) {
      await tester.pump(step);
      if (cond()) {
        await tester.pump(const Duration(milliseconds: 600));
        return;
      }
    }
  }

  Future<void> capture(WidgetTester tester, GlobalKey key, String name) async {
    await tester.pump(const Duration(milliseconds: 500));
    final boundary = key.currentContext!.findRenderObject() as RenderRepaintBoundary;
    final img = await boundary.toImage(pixelRatio: 1.5);
    final byteData = await img.toByteData(format: ui.ImageByteFormat.png);
    final bytes = byteData!.buffer.asUint8List();
    final dir = Directory(shotDir);
    if (!dir.existsSync()) dir.createSync(recursive: true);
    File('$shotDir/$name.png').writeAsBytesSync(bytes);
    debugPrint('CAPTURED $name.png (${bytes.length} bytes)');
  }

  testWidgets('Live macOS UI drive across comic plugins: Home -> Detail -> Reader pages',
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
    await pumpUntil(tester, () => ctrl.initialized && !ctrl.loadingHome, maxTicks: 60);
    debugPrint('BOOTED: plugins=${ctrl.plugins.length} comicPlugins=${ctrl.comicPlugins.length}');
    expect(ctrl.comicPlugins.isNotEmpty, isTrue, reason: 'Comic plugins must be installed');

    // 1. Open Comic tab directly -> verify quick-launch comic source chips render cleanly
    ctrl.setTab(NavTab.comic);
    await tester.pump(const Duration(milliseconds: 500));
    expect(find.text('宽屏漫画阅览室'), findsOneWidget);
    await capture(tester, rootKey, '01_comic_hub');

    // 2. Drive representative comic plugins end-to-end through the real UI
    final targets = <(String, String, bool)>[
      ('com.iduanju.comic.baozimh', 'baozimh', true),
      ('com.iduanju.comic.mangadex', 'mangadex', true),
      ('com.idj.bundled.jm18comic', 'jm18comic', false),
      ('com.iduanju.hp.cosplaytele', 'cosplaytele', false),
      ('com.iduanju.hp.nhentai', 'nhentai', false),
      ('com.iduanju.hp.danbooru', 'danbooru', false),
      ('com.iduanju.hp.wnacg', 'wnacg', false),
    ];

    int shotIndex = 2;
    for (final (pid, tag, captureShots) in targets) {
      if (!ctrl.comicPlugins.any((p) => p.id == pid)) {
        debugPrint('SKIP $pid (not installed/visible)');
        continue;
      }

      ctrl.setTab(NavTab.home);
      await tester.pump(const Duration(milliseconds: 200));
      await ctrl.selectHomeSource(pid);
      await pumpUntil(
        tester,
        () => !ctrl.loadingHome && (ctrl.homeItems.isNotEmpty || ctrl.homeError != null),
        maxTicks: 80,
      );
      debugPrint(
        'HOME [$tag]: items=${ctrl.homeItems.length} cats=${ctrl.homeCategories.length} err=${ctrl.homeError}',
      );
      expect(ctrl.homeError, isNull, reason: '$tag home failed: ${ctrl.homeError}');
      expect(ctrl.homeItems.isNotEmpty, isTrue, reason: '$tag home returned 0 items');

      if (captureShots) {
        // Wait briefly for cover images to decode before capturing Home
        await tester.pump(const Duration(milliseconds: 1200));
        await capture(tester, rootKey, '${shotIndex.toString().padLeft(2, '0')}_${tag}_home');
        shotIndex++;
      }

      // Click first comic via exact Home card path (openDetail -> isComic -> openComic)
      final firstItem = ctrl.homeItems.first;
      await ctrl.openDetail(firstItem);
      await pumpUntil(
        tester,
        () => !ctrl.loadingComic && (ctrl.comicImages.isNotEmpty || ctrl.comicError != null),
        maxTicks: 100,
      );
      debugPrint(
        'READER [$tag]: title="${ctrl.activeComic?.title}" chaps=${ctrl.activeComic?.chapters.length} imgs=${ctrl.comicImages.length} err=${ctrl.comicError}',
      );
      expect(ctrl.activeTab, NavTab.comic, reason: '$tag must enter Comic reader tab');
      expect(ctrl.comicError, isNull, reason: '$tag reader error: ${ctrl.comicError}');
      expect(ctrl.comicImages.isNotEmpty, isTrue, reason: '$tag chapter returned 0 images');

      // Wait for real HTTP image decode via local Rust proxy and verify zero broken-image placeholders
      await tester.pump(const Duration(milliseconds: 1800));
      await tester.pump(const Duration(milliseconds: 1200));
      expect(
        find.byIcon(Icons.broken_image_outlined),
        findsNothing,
        reason: '$tag rendered broken image placeholder in reader',
      );

      if (captureShots) {
        await capture(tester, rootKey, '${shotIndex.toString().padLeft(2, '0')}_${tag}_reader');
        shotIndex++;
      }

      // On Baozi, verify dual-page prefetch, next-chapter preload, mode switch, and chapter drawer
      if (tag == 'baozimh') {
        // Verify Rust proxy preloaded pages 2 & 3 (next dual spread) with X-Idj-Cache: HIT!
        if (ctrl.comicImages.length >= 4) {
          final client = HttpClient();
          try {
            for (final idx in [2, 3]) {
              final u = ctrl.comicImages[idx].displayUrl;
              final req = await client.getUrl(Uri.parse(u));
              final resp = await req.close();
              final cacheHdr = resp.headers.value('x-idj-cache');
              await resp.drain<void>();
              debugPrint('PREFETCH CHECK [baozimh page $idx]: status=${resp.statusCode} X-Idj-Cache=$cacheHdr');
              expect(resp.statusCode, 200);
              expect(cacheHdr, 'HIT', reason: 'Page $idx (next dual spread) must be preloaded in Rust proxy cache!');
            }
          } finally {
            client.close();
          }
        }

        // Verify keyboard navigation auto-advances across chapters even AFTER clicking toolbar buttons (focus-safe!)
        if (ctrl.activeComic!.chapters.length > 2) {
          // 1) In Dual-Page RTL mode, press ArrowLeft (and ArrowDown/PageDown) all the way past the last spread -> Chapter 1!
          final totalDualSlides = (ctrl.comicImages.length / 2).ceil();
          for (int step = 0; step < totalDualSlides; step++) {
            await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
            await tester.pump(const Duration(milliseconds: 260));
          }
          await pumpUntil(
            tester,
            () => ctrl.activeComicChapterIndex == 1 && !ctrl.loadingComic && ctrl.comicImages.isNotEmpty,
            maxTicks: 40,
          );
          debugPrint('KEYBOARD DUAL->CH1: chIdx=${ctrl.activeComicChapterIndex} imgs=${ctrl.comicImages.length}');
          expect(ctrl.activeComicChapterIndex, 1, reason: 'Keyboard ArrowDown past last dual spread must auto-advance to Chapter 1');
          expect(ctrl.isComicChapterCached(1), isTrue, reason: 'Chapter 1 should have been preloaded');

          // 2) Switch to Webtoon mode (toolbar click!) -> verify keyboard STILL works without refocusing,
          //    and pressing ArrowDown at bottom of chapter auto-advances to Chapter 2!
          final webtoonBtn = find.text('条漫');
          expect(webtoonBtn, findsOneWidget);
          await tester.tap(webtoonBtn);
          await tester.pump(const Duration(milliseconds: 500));
          // Scroll to very bottom of Chapter 1 in Webtoon, then press ArrowDown -> Chapter 2!
          final listScroll = tester.widget<ListView>(find.byType(ListView).first).controller!;
          listScroll.jumpTo(listScroll.position.maxScrollExtent);
          await tester.pump(const Duration(milliseconds: 500));
          await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
          await pumpUntil(
            tester,
            () => ctrl.activeComicChapterIndex == 2 && !ctrl.loadingComic && ctrl.comicImages.isNotEmpty,
            maxTicks: 40,
          );
          debugPrint('KEYBOARD WEBTOON->CH2: chIdx=${ctrl.activeComicChapterIndex} imgs=${ctrl.comicImages.length}');
          expect(ctrl.activeComicChapterIndex, 2, reason: 'Keyboard ArrowDown at Webtoon bottom must auto-advance to Chapter 2');

          // 3) Return to Chapter 0 via keyboard `[` (twice) to verify prev-chapter shortcut too
          await tester.pump(const Duration(milliseconds: 450));
          await tester.sendKeyEvent(LogicalKeyboardKey.bracketLeft);
          await pumpUntil(tester, () => ctrl.activeComicChapterIndex == 1 && !ctrl.loadingComic, maxTicks: 30);
          await tester.pump(const Duration(milliseconds: 450));
          await tester.sendKeyEvent(LogicalKeyboardKey.bracketLeft);
          await pumpUntil(tester, () => ctrl.activeComicChapterIndex == 0 && !ctrl.loadingComic, maxTicks: 30);
          expect(ctrl.activeComicChapterIndex, 0);
        }

        final singleBtn = find.text('单页');
        if (singleBtn.evaluate().isNotEmpty) {
          await tester.tap(singleBtn.first);
          await tester.pump(const Duration(milliseconds: 800));
          await capture(tester, rootKey, '${shotIndex.toString().padLeft(2, '0')}_${tag}_single');
          shotIndex++;
        }
        final dirBtn = find.textContaining('目录 (');
        if (dirBtn.evaluate().isNotEmpty) {
          await tester.tap(dirBtn.first);
          await tester.pump(const Duration(milliseconds: 500));
          expect(find.textContaining('章节目录 ('), findsOneWidget);
          await capture(tester, rootKey, '${shotIndex.toString().padLeft(2, '0')}_${tag}_chapters');
          shotIndex++;
        }
      }

      ctrl.closeComic();
      await tester.pump(const Duration(milliseconds: 300));
    }

    ctrl.dispose();
  });
}
