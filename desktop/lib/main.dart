import 'package:material_ui/material_ui.dart';
import 'package:media_kit/media_kit.dart';
import 'package:window_manager/window_manager.dart';
import 'core/app_controller.dart';
import 'core/http_proxy_override.dart';
import 'core/tray_service.dart';
import 'screens/desktop_shell.dart';
import 'theme/idj_theme.dart';
import 'widgets/desktop_chrome.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  IdjDesktopHttpOverrides.install();
  // Generous in-memory image cache so covers and comic pages never reload/flicker across tab switches
  PaintingBinding.instance.imageCache.maximumSize = 2000;
  PaintingBinding.instance.imageCache.maximumSizeBytes = 256 << 20;
  MediaKit.ensureInitialized();
  await windowManager.ensureInitialized();

  const windowOptions = WindowOptions(
    size: Size(1360, 860),
    minimumSize: Size(960, 640),
    center: true,
    backgroundColor: Color(0xFF0A0A0C),
    titleBarStyle: TitleBarStyle.hidden,
    title: 'i短剧',
  );
  windowManager.waitUntilReadyToShow(windowOptions, () async {
    await windowManager.show();
    await windowManager.focus();
  });

  final controller = AppController();
  final trayService = TrayService(controller);
  await trayService.init();
  controller.bootstrap();
  runApp(IDuanJuDesktopApp(controller: controller));
}

class IDuanJuDesktopApp extends StatelessWidget {
  final AppController controller;
  const IDuanJuDesktopApp({super.key, required this.controller});

  ThemeData _buildTheme(Brightness brightness, String fontPreset) {
    final fontFamily = IdjFonts.primarySans(fontPreset);
    final fallbacks = IdjFonts.sansFallback(fontPreset);
    final base = ThemeData(
      brightness: brightness,
      scaffoldBackgroundColor:
          brightness == Brightness.dark ? const Color(0xFF0A0A0C) : const Color(0xFFF6F5F1),
      useMaterial3: true,
      fontFamily: fontFamily,
      fontFamilyFallback: fallbacks,
    );
    return base.copyWith(
      textTheme: base.textTheme.apply(
        fontFamily: fontFamily,
        fontFamilyFallback: fallbacks,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: controller,
      builder: (_, _) {
        final dark = controller.settings.darkMode;
        final preset = controller.settings.fontPreset;
        return MaterialApp(
          title: 'i短剧',
          debugShowCheckedModeBanner: false,
          scrollBehavior: const DesktopScrollBehavior(),
          themeMode: dark ? ThemeMode.dark : ThemeMode.light,
          theme: _buildTheme(Brightness.light, preset),
          darkTheme: _buildTheme(Brightness.dark, preset),
          home: DesktopShell(ctrl: controller),
        );
      },
    );
  }
}
