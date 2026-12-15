import 'dart:io';
import 'package:material_ui/material_ui.dart';

/// Unified cross-platform typography (bundled Noto Sans SC + JetBrains Mono, with crisp OS fallbacks).
/// Eliminates Windows legacy SimSun/Roboto fallback and missing macOS-only `Menlo`.
class IdjFonts {
  static const String bundledSans = 'IdjSans';
  static const String bundledMono = 'IdjMono';

  static String primarySans(String preset) {
    if (preset == 'system') {
      return Platform.isMacOS ? 'PingFang SC' : 'Microsoft YaHei UI';
    }
    return bundledSans;
  }

  static List<String> sansFallback(String preset) {
    if (preset == 'system') {
      return Platform.isMacOS
          ? const ['PingFang SC', 'Hiragino Sans GB', 'SF Pro Text', bundledSans]
          : const ['Microsoft YaHei UI', 'Segoe UI Variable', 'Segoe UI', bundledSans];
    }
    return Platform.isMacOS
        ? const ['PingFang SC', 'SF Pro Text', 'Hiragino Sans GB']
        : const ['Microsoft YaHei UI', 'Segoe UI', 'Microsoft YaHei'];
  }

  static const String mono = bundledMono;
  static const List<String> monoFallback = [
    'SF Mono',
    'Menlo',
    'Cascadia Mono',
    'Consolas',
    bundledSans,
    'PingFang SC',
    'Microsoft YaHei UI',
  ];

  static TextStyle monoStyle({
    Color? color,
    double? fontSize,
    FontWeight? fontWeight,
    double? height,
    double? letterSpacing,
  }) =>
      TextStyle(
        color: color,
        fontSize: fontSize,
        fontWeight: fontWeight,
        height: height,
        letterSpacing: letterSpacing,
        fontFamily: mono,
        fontFamilyFallback: monoFallback,
      );
}

/// Pixel-matched to STV/Views/Theme.swift & android/.../Theme.kt.
/// Deep Obsidian (#0A0A0C) / Warm Paper (#F6F5F1) + Acid Lime (#C8F542 / #4F6B00) + Heart Pink (#FF5FA8).
@immutable
class IdjColors {
  final bool dark;
  final Color bg;
  final Color surface;
  final Color elevated;
  final Color text;
  final Color secondary;
  final Color tertiary;
  final Color accent;
  final Color onAccent;
  final Color accentSoft;
  final Color accentLine;
  final Color accentWarm;
  final Color favorite;
  final Color ok;
  final Color danger;
  final Color hairline;
  final Color dockBg;
  final Color controlBg;
  final Color controlBgOnMedia;
  final Color sketchRim;
  final Color sketchRimOnMedia;
  final Color ambientStart;
  final Color ambientMid;
  final Color paper;
  final Color paperInk;

  const IdjColors({
    required this.dark,
    required this.bg,
    required this.surface,
    required this.elevated,
    required this.text,
    required this.secondary,
    required this.tertiary,
    required this.accent,
    required this.onAccent,
    required this.accentSoft,
    required this.accentLine,
    required this.accentWarm,
    required this.favorite,
    required this.ok,
    required this.danger,
    required this.hairline,
    required this.dockBg,
    required this.controlBg,
    required this.controlBgOnMedia,
    required this.sketchRim,
    required this.sketchRimOnMedia,
    required this.ambientStart,
    required this.ambientMid,
    required this.paper,
    required this.paperInk,
  });

  static const IdjColors darkPalette = IdjColors(
    dark: true,
    bg: Color(0xFF0A0A0C),
    surface: Color(0xFF141418),
    elevated: Color(0xFF26272D),
    text: Color(0xFFF4F4F6),
    secondary: Color(0xFF9A9CA6),
    tertiary: Color(0xA39A9CA6),
    accent: Color(0xFFC8F542),
    onAccent: Color(0xFF0A0A0C),
    accentSoft: Color(0x26C8F542),
    accentLine: Color(0x75C8F542),
    accentWarm: Color(0xFFF2B55C),
    favorite: Color(0xFFFF5FA8),
    ok: Color(0xFF5FD08A),
    danger: Color(0xFFFF6B6B),
    hairline: Color(0x1AFFFFFF),
    dockBg: Color(0xC70E0E12),
    controlBg: Color(0xCC121216),
    controlBgOnMedia: Color(0x8F0B0B0F),
    sketchRim: Color(0x24FFFFFF),
    sketchRimOnMedia: Color(0x38FFFFFF),
    ambientStart: Color(0x21C8F542),
    ambientMid: Color(0x0B6E9130),
    paper: Color(0xFFF7F1E6),
    paperInk: Color(0xFF1A1A1A),
  );

  static const IdjColors lightPalette = IdjColors(
    dark: false,
    bg: Color(0xFFF6F5F1),
    surface: Color(0xFFFFFFFF),
    elevated: Color(0xFFEBEAE6),
    text: Color(0xFF141416),
    secondary: Color(0xFF64666E),
    tertiary: Color(0xAD64666E),
    accent: Color(0xFF4F6B00),
    onAccent: Color(0xFFFFFFFF),
    accentSoft: Color(0x1C4F6B00),
    accentLine: Color(0x664F6B00),
    accentWarm: Color(0xFFD58514),
    favorite: Color(0xFFE63984),
    ok: Color(0xFF1E9E57),
    danger: Color(0xFFE5484D),
    hairline: Color(0x22141416),
    dockBg: Color(0xECFAF9F5),
    controlBg: Color(0xEBFDFCF9),
    controlBgOnMedia: Color(0x960B0B0F),
    sketchRim: Color(0x36141416),
    sketchRimOnMedia: Color(0x38FFFFFF),
    ambientStart: Color(0x164F6B00),
    ambientMid: Color(0x0AD5B96E),
    paper: Color(0xFFF7F1E6),
    paperInk: Color(0xFF1A1A1A),
  );
}

class IdjThemeScope extends InheritedWidget {
  final IdjColors colors;

  const IdjThemeScope({
    super.key,
    required this.colors,
    required super.child,
  });

  static IdjColors of(BuildContext context) {
    final scope = context.dependOnInheritedWidgetOfExactType<IdjThemeScope>();
    return scope?.colors ?? IdjColors.darkPalette;
  }

  @override
  bool updateShouldNotify(IdjThemeScope oldWidget) => colors.dark != oldWidget.colors.dark;
}

extension IdjThemeContext on BuildContext {
  IdjColors get idj => IdjThemeScope.of(this);
}

/// Unified Desktop Continuity Motion Tokens (2/3 of mobile timings, interruptible, reduced-motion aware).
class IdjMotion {
  IdjMotion._();

  /// Fast-start, gentle-settle continuity curve: cubic-bezier(0.32, 0.72, 0.0, 1.0).
  static const Curve continuityCurve = Cubic(0.32, 0.72, 0.0, 1.0);

  /// Same-screen internal displacement curve (reorder, filter, list shift).
  static const Curve internalCurve = Curves.easeInOutCubic;

  /// Panel / card-origin expand duration on desktop (240-360ms).
  static const Duration expand = Duration(milliseconds: 320);

  /// Mini music dock <-> full player overlay morph duration (280-340ms).
  static const Duration miniDockExpand = Duration(milliseconds: 300);

  /// Menus, drawers, and corner-anchored modals (200-280ms).
  static const Duration drawer = Duration(milliseconds: 240);

  /// Shared sliding capsule indicator duration for pointer triggers (240-280ms).
  static const Duration capsule = Duration(milliseconds: 260);

  /// Faster duration for keyboard-triggered transitions (~180ms).
  static const Duration keyboard = Duration(milliseconds: 180);

  /// List filter / reorder displacement duration.
  static const Duration reorder = Duration(milliseconds: 220);

  /// Per-item stagger interval for menu/panel entries (20-50ms).
  static const Duration itemStagger = Duration(milliseconds: 25);

  /// Pure opacity fade duration when OS Reduce Motion is enabled.
  static const Duration reducedFade = Duration(milliseconds: 150);

  /// Outgoing content fades out in the first 30% of travel; incoming fades in after 48%.
  static const double exitFadeEnd = 0.30;
  static const double enterFadeStart = 0.48;

  /// Respects OS-level Reduce Motion / Disable Animations accessibility preference.
  static bool isReducedMotion(BuildContext context) {
    return MediaQuery.disableAnimationsOf(context);
  }

  /// Resolves the effective duration given reduced-motion state and input modality.
  static Duration resolveDuration(
    BuildContext context,
    Duration normal, {
    bool keyboardTriggered = false,
  }) {
    if (isReducedMotion(context)) return reducedFade;
    if (keyboardTriggered) return keyboard;
    return normal;
  }
}
