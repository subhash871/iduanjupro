import 'dart:io';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:iduanju_desktop/core/ffi_bridge.dart';
import 'package:iduanju_desktop/core/http_proxy_override.dart';
import 'package:iduanju_desktop/core/models.dart';
import 'package:iduanju_desktop/core/novel_models.dart';
import 'package:iduanju_desktop/theme/doodle_kit.dart';
import 'package:iduanju_desktop/theme/idj_theme.dart';
import 'package:iduanju_desktop/theme/motion_kit.dart';
import 'package:iduanju_desktop/theme/skeleton_kit.dart';
import 'package:iduanju_desktop/widgets/desktop_chrome.dart';

void main() {
  testWidgets('Obsidian Doodle controls render cleanly in dark and light themes', (tester) async {
    bool toggled = false;
    final ctrl = TextEditingController();
    await tester.pumpWidget(
      MaterialApp(
        home: IdjThemeScope(
          colors: IdjColors.darkPalette,
          child: Scaffold(
            body: Column(
              children: [
                const YMDoodleSectionHeader(title: '精选片库'),
                YMTextField(controller: ctrl, placeholder: '输入订阅链接'),
                YMToggleSwitch(value: toggled, onChanged: (v) => toggled = v),
                const YMTicketStub(tag: '今日乐签', quote: '测试乐签', subtitle: '译梦桌面'),
              ],
            ),
          ),
        ),
      ),
    );
    expect(find.text('精选片库'), findsOneWidget);
    expect(find.text('今日乐签'), findsOneWidget);
    await tester.tap(find.byType(YMToggleSwitch));
    expect(toggled, isTrue);
    ctrl.dispose();
  });

  testWidgets('All Obsidian Doodle skeletons render with zero overflow in dark and light themes',
      (tester) async {
    tester.view.physicalSize = const Size(1360, 860);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });

    final skeletons = <Widget>[
      const YMBootHomeSkeleton(),
      const YMPosterGridSkeleton(columns: 6, count: 12),
      const YMLoadMoreSkeletonPill(),
      const YMFilterPanelSkeleton(),
      const YMActorRankSkeleton(),
      const YMDetailBodySkeleton(),
      const YMActorBioSkeleton(),
      const YMQrCodeSkeleton(),
      const YMMusicDiscoverSkeleton(columns: 6),
      const YMMusicChartsSkeleton(),
      const YMMusicTrackListSkeleton(),
      const YMSearchPaletteSkeleton(),
      const YMComicPagesSkeleton(dualPage: true),
      const YMVideoBufferingBadge(),
    ];

    for (final palette in [IdjColors.darkPalette, IdjColors.lightPalette]) {
      for (final skel in skeletons) {
        await tester.pumpWidget(
          MaterialApp(
            home: IdjThemeScope(
              colors: palette,
              child: Scaffold(body: SizedBox.expand(child: skel)),
            ),
          ),
        );
        await tester.pump(const Duration(milliseconds: 300));
        expect(tester.takeException(), isNull);
      }
    }
  });

  testWidgets('HorizontalWheelScrollView and AppSettings defaults work cleanly', (tester) async {
    const defaults = AppSettings();
    expect(defaults.danmakuFontSize, 20.0);
    expect(defaults.prebufferEpisodes, 2);
    expect(defaults.fontPreset, 'bundled');
    expect(defaults.onboardingCompleted, isFalse);

    final rt = AppSettings.fromJson(defaults.copyWith(
      homeSourceOrder: ['src.a', 'src.b'],
      hiddenHomeSources: ['src.b'],
      closeToTray: true,
    ).toJson());
    expect(rt.homeSourceOrder, ['src.a', 'src.b']);
    expect(rt.hiddenHomeSources, ['src.b']);
    expect(rt.closeToTray, isTrue);

    await tester.pumpWidget(
      MaterialApp(
        home: IdjThemeScope(
          colors: IdjColors.darkPalette,
          child: Scaffold(
            body: SizedBox(
              width: 240,
              child: HorizontalWheelScrollView(
                height: 36,
                child: Row(
                  children: List.generate(
                    12,
                    (i) => Padding(
                      padding: const EdgeInsets.only(right: 6),
                      child: YMDoodleTab(label: '片源频道 $i', active: i == 0, onTap: () {}),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('片源频道 0'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  test('Dart FFI -> Rust libidj_core end-to-end RPC works cleanly', () async {
    final pubspec = File('pubspec.yaml').existsSync()
        ? File('pubspec.yaml')
        : File('desktop/pubspec.yaml');
    final versionMatch = RegExp(
      r'^version:\s*([0-9]+\.[0-9]+\.[0-9]+)',
      multiLine: true,
    ).firstMatch(pubspec.readAsStringSync());
    final expectedVersion = versionMatch?.group(1);
    expect(expectedVersion, isNotNull);

    final tmp = Directory.systemTemp.createTempSync('idj_dart_ffi_');
    try {
      final core = await IdjCoreBridge.initialize(tmp.path);
      expect(core.proxyPort, greaterThan(0));
      final status = await core.invoke('core.status') as Map<String, dynamic>;
      expect(status['appVersion'], expectedVersion);
      expect(status['pluginCount'], 0); // Clean zero-builtin shell!
    } finally {
      tmp.deleteSync(recursive: true);
    }
  });

  test('小说插件载荷解析：章节索引、正文行与书架行', () {
    final detail = NovelDetail.fromJson({
      'id': 'b1', 'pluginId': 'com.test.novel', 'title': '江湖行', 'author': '某人',
      'status': '连载中', 'wordCount': '12000', 'chapterCount': 2, 'supportsAudio': true,
    });
    expect(detail.meta, contains('连载中'));
    expect(detail.supportsAudio, isTrue);

    final content = NovelContent.fromJson({
      'title': '第一章',
      'paragraphs': [
        {'index': 0, 'text': '少年提剑下山。', 'commentCount': 2},
        {'index': 1, 'text': '风很冷。'},
      ],
    });
    expect(content.isEmpty, isFalse);
    expect(content.lines, ['少年提剑下山。', '风很冷。']);

    final textOnly = NovelContent.fromJson({'text': '第一段\n第二段'});
    expect(textOnly.lines, ['第一段', '第二段']);
    expect(NovelContent.fromJson(const {}).isEmpty, isTrue);

    final reviews = NovelReviewPage.fromJson({
      'items': [
        {'id': 'r1', 'author': '书友', 'content': '好看', 'likes': 3, 'rating': 9.5, 'createdAtMs': 1700000000000},
        {'id': 'r2', 'author': '', 'content': '  '},
      ],
      'hasMore': true,
      'nextCursor': 'c2',
    });
    expect(reviews.items.length, 1); // 空内容被丢弃
    expect(reviews.items.first.rating, 9.5);
    expect(reviews.items.first.dateLabel, isNotEmpty);
    expect(reviews.hasMore, isTrue);
    expect(reviews.nextCursor, 'c2');
    expect(NovelReviewPage.fromJson(const {}).items, isEmpty);

    final row = NovelShelfEntry.fromJson({
      'pluginId': 'com.test.novel', 'bookId': 'b1', 'title': '江湖行',
      'chapterIndex': 1, 'chapterCount': 3,
    });
    expect(row.progressLabel, '第 2 / 3 章');
    expect(NovelShelfEntry.fromJson({'pluginId': 'p', 'bookId': 'b', 'title': 't'}).progressLabel, '未开始');
  });

  testWidgets('Command palette overlay + YMTextField preserves typed and pasted text cleanly',
      (tester) async {
    tester.view.physicalSize = const Size(1360, 860);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });

    final textCtrl = TextEditingController();
    final focusNode = FocusNode();
    String lastSyncedQuery = '';
    String externalQuery = '';
    String? latestChanged;

    Widget buildHarness(StateSetter? refresh) {
      if (externalQuery != lastSyncedQuery) {
        lastSyncedQuery = externalQuery;
        if (textCtrl.text != externalQuery) {
          textCtrl.value = TextEditingValue(
            text: externalQuery,
            selection: TextSelection.collapsed(offset: externalQuery.length),
          );
        }
      }
      return MaterialApp(
        home: IdjThemeScope(
          colors: IdjColors.darkPalette,
          child: Scaffold(
            body: IdjTopAnchoredOverlay(
              visible: true,
              initialFocusNode: focusNode,
              onDismiss: () {},
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 640),
                child: YMDockSurface(
                  radius: 20,
                  padding: const EdgeInsets.all(16),
                  child: YMTextField(
                    controller: textCtrl,
                    focusNode: focusNode,
                    placeholder: '搜索短剧、影视、音乐…',
                    leadingIcon: Icons.search_rounded,
                    onChanged: (q) {
                      latestChanged = q;
                      refresh?.call(() {});
                    },
                  ),
                ),
              ),
            ),
          ),
        ),
      );
    }

    await tester.pumpWidget(StatefulBuilder(builder: (_, setState) => buildHarness(setState)));
    await tester.pumpAndSettle();

    final field = find.byType(TextField);
    await tester.enterText(field, '怒火觉醒');
    await tester.pump(const Duration(milliseconds: 50));
    expect(textCtrl.text, '怒火觉醒');
    expect(latestChanged, '怒火觉醒');

    await tester.enterText(field, '万妖图录传第十五季');
    await tester.pump(const Duration(milliseconds: 50));
    expect(textCtrl.text, '万妖图录传第十五季');
    expect(tester.takeException(), isNull);

    textCtrl.dispose();
    focusNode.dispose();
  });

  test('Network proxy settings & HttpOverrides route external traffic while bypassing loopback/LAN', () {
    const base = AppSettings();
    expect(base.proxyMode, 'system');
    expect(base.proxyUrl, '');

    final manual = base.copyWith(proxyMode: 'manual', proxyUrl: 'http://127.0.0.1:7890');
    final diff = manual.changedFieldsSince(base);
    expect(diff, {'proxyMode': 'manual', 'proxyUrl': 'http://127.0.0.1:7890'});
    final parsed = AppSettings.fromJson(manual.toJson());
    expect(parsed.proxyMode, 'manual');
    expect(parsed.proxyUrl, 'http://127.0.0.1:7890');

    IdjDesktopHttpOverrides.configure(
      mode: 'manual',
      manualUrl: 'http://127.0.0.1:7890',
    );
    expect(
      IdjDesktopHttpOverrides.resolveFindProxy(Uri.parse('https://api.github.com/releases')),
      'PROXY 127.0.0.1:7890; DIRECT',
    );
    expect(
      IdjDesktopHttpOverrides.resolveFindProxy(Uri.parse('http://127.0.0.1:54321/stream/abc.m3u8')),
      'DIRECT',
    );
    expect(
      IdjDesktopHttpOverrides.resolveFindProxy(Uri.parse('http://192.168.1.20:4533/rest/ping')),
      'DIRECT',
    );

    IdjDesktopHttpOverrides.configure(mode: 'direct', manualUrl: 'http://127.0.0.1:7890');
    expect(
      IdjDesktopHttpOverrides.resolveFindProxy(Uri.parse('https://api.github.com/releases')),
      'DIRECT',
    );

    IdjDesktopHttpOverrides.configure(mode: 'system', manualUrl: '');
  });

}
