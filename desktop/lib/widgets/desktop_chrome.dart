import 'dart:io';
import 'dart:ui';
import 'package:flutter/gestures.dart';
import 'package:material_ui/material_ui.dart';
import 'package:window_manager/window_manager.dart';
import '../core/app_controller.dart';
import '../theme/doodle_kit.dart';
import '../theme/idj_theme.dart';

/// Bulletproof frameless window drag surface that NEVER gets stolen by video playback,
/// Focus scopes, or GestureDetector double-tap arena delays.
/// Uses an explicit transparent hit surface + PointerDown timestamp for double-click maximize.
class WindowDragSurface extends StatefulWidget {
  final Widget? child;
  final AppController? ctrl;
  final bool allowDoubleClickMaximize;

  const WindowDragSurface({
    super.key,
    this.child,
    this.ctrl,
    this.allowDoubleClickMaximize = true,
  });

  @override
  State<WindowDragSurface> createState() => _WindowDragSurfaceState();
}

class _WindowDragSurfaceState extends State<WindowDragSurface> {
  DateTime _lastPrimaryDown = DateTime.fromMillisecondsSinceEpoch(0);

  Future<void> _onPointerDown(PointerDownEvent e) async {
    if (e.buttons != kPrimaryMouseButton) return;
    final now = DateTime.now();
    if (widget.allowDoubleClickMaximize &&
        now.difference(_lastPrimaryDown).inMilliseconds < 320) {
      _lastPrimaryDown = DateTime.fromMillisecondsSinceEpoch(0);
      try {
        if (await windowManager.isMaximized()) {
          await windowManager.unmaximize();
          widget.ctrl?.setWindowMaximized(false);
        } else {
          await windowManager.maximize();
          widget.ctrl?.setWindowMaximized(true);
        }
      } catch (_) {}
      return;
    }
    _lastPrimaryDown = now;
    try {
      await windowManager.startDragging();
    } catch (_) {}
  }

  @override
  Widget build(BuildContext context) {
    return Listener(
      behavior: HitTestBehavior.opaque,
      onPointerDown: _onPointerDown,
      child: ColoredBox(
        color: Colors.transparent,
        child: widget.child ?? const SizedBox.expand(),
      ),
    );
  }
}

/// Custom desktop ScrollBehavior allowing smooth mouse click-drag scrolling in horizontal strips too.
class DesktopScrollBehavior extends MaterialScrollBehavior {
  const DesktopScrollBehavior();

  @override
  Set<PointerDeviceKind> get dragDevices => {
        PointerDeviceKind.touch,
        PointerDeviceKind.mouse,
        PointerDeviceKind.trackpad,
        PointerDeviceKind.stylus,
      };
}

/// Horizontal scroll container designed for Desktop mouse users:
/// - Vertical mouse wheel automatically scrolls horizontally (no need to know Shift+Wheel!).
/// - Displays crisp left/right chevron buttons + edge fade masks whenever content overflows.
class HorizontalWheelScrollView extends StatefulWidget {
  final Widget child;
  final double height;
  final bool showArrows;
  final EdgeInsetsGeometry? padding;
  final double? arrowTopOffset;

  const HorizontalWheelScrollView({
    super.key,
    required this.child,
    this.height = 36,
    this.showArrows = true,
    this.padding,
    this.arrowTopOffset,
  });

  @override
  State<HorizontalWheelScrollView> createState() => _HorizontalWheelScrollViewState();
}

class _HorizontalWheelScrollViewState extends State<HorizontalWheelScrollView> {
  final _ctrl = ScrollController();
  bool _canLeft = false;
  bool _canRight = false;

  @override
  void initState() {
    super.initState();
    _ctrl.addListener(_updateArrows);
    WidgetsBinding.instance.addPostFrameCallback((_) => _updateArrows());
  }

  @override
  void didUpdateWidget(covariant HorizontalWheelScrollView oldWidget) {
    super.didUpdateWidget(oldWidget);
    WidgetsBinding.instance.addPostFrameCallback((_) => _updateArrows());
  }

  @override
  void dispose() {
    _ctrl.removeListener(_updateArrows);
    _ctrl.dispose();
    super.dispose();
  }

  void _updateArrows() {
    if (!mounted || !_ctrl.hasClients) return;
    final pos = _ctrl.position;
    final left = pos.pixels > 4;
    final right = pos.maxScrollExtent > 4 && pos.pixels < pos.maxScrollExtent - 4;
    if (left != _canLeft || right != _canRight) {
      setState(() {
        _canLeft = left;
        _canRight = right;
      });
    }
  }

  void _scrollBy(double delta) {
    if (!_ctrl.hasClients) return;
    final max = _ctrl.position.maxScrollExtent;
    if (max <= 0) return;
    final target = (_ctrl.offset + delta).clamp(0.0, max);
    _ctrl.animateTo(
      target,
      duration: const Duration(milliseconds: 220),
      curve: Curves.easeOutCubic,
    );
  }

  void _onPointerSignal(PointerSignalEvent signal) {
    if (signal is! PointerScrollEvent || !_ctrl.hasClients) return;
    final max = _ctrl.position.maxScrollExtent;
    if (max <= 0) return;
    // Prefer vertical wheel delta (most desktop mice) or horizontal trackpad delta
    final delta = signal.scrollDelta.dx.abs() > signal.scrollDelta.dy.abs()
        ? signal.scrollDelta.dx
        : signal.scrollDelta.dy;
    if (delta == 0) return;
    final target = (_ctrl.offset + delta).clamp(0.0, max);
    _ctrl.jumpTo(target);
  }

  @override
  Widget build(BuildContext context) {
    final c = context.idj;
    final leftFade = widget.showArrows && _canLeft;
    final rightFade = widget.showArrows && _canRight;

    Widget scrollView = ScrollConfiguration(
      behavior: const DesktopScrollBehavior().copyWith(scrollbars: false),
      child: SingleChildScrollView(
        controller: _ctrl,
        scrollDirection: Axis.horizontal,
        padding: widget.padding ??
            EdgeInsets.only(
              left: leftFade ? 30 : 0,
              right: rightFade ? 30 : 0,
            ),
        child: widget.child,
      ),
    );

    if (leftFade || rightFade) {
      scrollView = ShaderMask(
        shaderCallback: (bounds) {
          final w = bounds.width.clamp(120.0, 9999.0);
          final lClear = leftFade ? (24.0 / w).clamp(0.01, 0.18) : 0.0;
          final lFull = leftFade ? (54.0 / w).clamp(lClear + 0.01, 0.30) : 0.0;
          final rClear = rightFade ? (1.0 - 24.0 / w).clamp(0.82, 0.99) : 1.0;
          final rFull = rightFade ? (1.0 - 54.0 / w).clamp(0.70, rClear - 0.01) : 1.0;
          return LinearGradient(
            begin: Alignment.centerLeft,
            end: Alignment.centerRight,
            colors: [
              leftFade ? Colors.transparent : Colors.white,
              leftFade ? Colors.transparent : Colors.white,
              Colors.white,
              Colors.white,
              rightFade ? Colors.transparent : Colors.white,
              rightFade ? Colors.transparent : Colors.white,
            ],
            stops: [0.0, lClear, lFull, rFull, rClear, 1.0],
          ).createShader(bounds);
        },
        blendMode: BlendMode.dstIn,
        child: scrollView,
      );
    }

    return SizedBox(
      width: double.infinity,
      height: widget.height,
      child: Listener(
        onPointerSignal: _onPointerSignal,
        child: NotificationListener<ScrollMetricsNotification>(
          onNotification: (_) {
            _updateArrows();
            return false;
          },
          child: Stack(
            alignment: Alignment.centerLeft,
            children: [
              Positioned.fill(
                child: Align(
                  alignment: Alignment.centerLeft,
                  child: scrollView,
                ),
              ),
              if (leftFade)
                Positioned(
                  left: 0,
                  top: widget.arrowTopOffset ?? 0,
                  bottom: widget.arrowTopOffset == null ? 0 : null,
                  child: _EdgeScrollButton(
                    icon: Icons.chevron_left_rounded,
                    alignLeft: true,
                    bg: c.bg,
                    onTap: () => _scrollBy(-220),
                  ),
                ),
              if (rightFade)
                Positioned(
                  right: 0,
                  top: widget.arrowTopOffset ?? 0,
                  bottom: widget.arrowTopOffset == null ? 0 : null,
                  child: _EdgeScrollButton(
                    icon: Icons.chevron_right_rounded,
                    alignLeft: false,
                    bg: c.bg,
                    onTap: () => _scrollBy(220),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}

class _EdgeScrollButton extends StatefulWidget {
  final IconData icon;
  final bool alignLeft;
  final Color bg;
  final VoidCallback onTap;

  const _EdgeScrollButton({
    required this.icon,
    required this.alignLeft,
    required this.bg,
    required this.onTap,
  });

  @override
  State<_EdgeScrollButton> createState() => _EdgeScrollButtonState();
}

class _EdgeScrollButtonState extends State<_EdgeScrollButton> {
  bool _hover = false;

  @override
  Widget build(BuildContext context) {
    final c = context.idj;
    return SizedBox(
      width: 28,
      child: Align(
        alignment: widget.alignLeft ? Alignment.centerLeft : Alignment.centerRight,
        child: MouseRegion(
          cursor: SystemMouseCursors.click,
          onEnter: (_) => setState(() => _hover = true),
          onExit: (_) => setState(() => _hover = false),
          child: GestureDetector(
            onTap: widget.onTap,
            child: Container(
              width: 24,
              height: 24,
              decoration: BoxDecoration(
                color: _hover ? c.elevated : c.dockBg,
                shape: BoxShape.circle,
                border: Border.all(color: _hover ? c.accent : c.hairline, width: 0.9),
                boxShadow: [
                  BoxShadow(
                    color: Colors.black.withValues(alpha: c.dark ? 0.32 : 0.10),
                    blurRadius: 8,
                    offset: const Offset(0, 2),
                  ),
                ],
              ),
              child: Icon(widget.icon, size: 16, color: _hover ? c.accent : c.text),
            ),
          ),
        ),
      ),
    );
  }
}

/// Native-feeling Windows/Linux Window Caption Controls (Hide to Tray / Minimize / Maximize / Close)
/// for frameless `TitleBarStyle.hidden` windows so Windows users always have full window control.
class WindowCaptionButtons extends StatelessWidget {
  final AppController ctrl;
  final bool onMedia;
  final bool compact;

  const WindowCaptionButtons({
    super.key,
    required this.ctrl,
    this.onMedia = false,
    this.compact = false,
  });

  @override
  Widget build(BuildContext context) {
    if (Platform.isMacOS) return const SizedBox.shrink();
    final c = context.idj;
    final fg = onMedia ? Colors.white : c.text;
    final size = compact ? 28.0 : 32.0;

    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        if (!compact)
          _CaptionBtn(
            icon: Icons.vertical_align_bottom_rounded,
            tooltip: '最小化到系统托盘',
            fg: fg,
            size: size,
            onTap: ctrl.hideToTray,
          ),
        _CaptionBtn(
          icon: Icons.remove_rounded,
          tooltip: '最小化',
          fg: fg,
          size: size,
          onTap: () => windowManager.minimize(),
        ),
        if (!compact)
          _CaptionBtn(
            icon: ctrl.windowMaximized ? Icons.filter_none_rounded : Icons.crop_square_rounded,
            iconSize: ctrl.windowMaximized ? 13 : 14.5,
            tooltip: ctrl.windowMaximized ? '向下还原' : '最大化',
            fg: fg,
            size: size,
            onTap: () async {
              if (await windowManager.isMaximized()) {
                await windowManager.unmaximize();
                ctrl.setWindowMaximized(false);
              } else {
                await windowManager.maximize();
                ctrl.setWindowMaximized(true);
              }
            },
          ),
        _CaptionBtn(
          icon: Icons.close_rounded,
          tooltip: ctrl.settings.closeToTray ? '最小化到系统托盘（右键托盘退出）' : '关闭退出',
          fg: fg,
          danger: true,
          size: size,
          onTap: () async {
            if (ctrl.settings.closeToTray) {
              await ctrl.hideToTray();
            } else {
              await ctrl.quitApp();
            }
          },
        ),
      ],
    );
  }
}

class _CaptionBtn extends StatefulWidget {
  final IconData icon;
  final double iconSize;
  final String tooltip;
  final Color fg;
  final bool danger;
  final double size;
  final VoidCallback onTap;

  const _CaptionBtn({
    required this.icon,
    this.iconSize = 16,
    required this.tooltip,
    required this.fg,
    this.danger = false,
    required this.size,
    required this.onTap,
  });

  @override
  State<_CaptionBtn> createState() => _CaptionBtnState();
}

class _CaptionBtnState extends State<_CaptionBtn> {
  bool _hover = false;

  @override
  Widget build(BuildContext context) {
    final c = context.idj;
    final bg = _hover
        ? (widget.danger ? const Color(0xFFE5484D) : widget.fg.withValues(alpha: 0.12))
        : Colors.transparent;
    final iconCol = _hover && widget.danger ? Colors.white : widget.fg.withValues(alpha: _hover ? 1.0 : 0.82);

    return Tooltip(
      message: widget.tooltip,
      child: MouseRegion(
        cursor: SystemMouseCursors.click,
        onEnter: (_) => setState(() => _hover = true),
        onExit: (_) => setState(() => _hover = false),
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: widget.onTap,
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 120),
            width: widget.size + 4,
            height: widget.size,
            margin: const EdgeInsets.only(left: 2),
            decoration: BoxDecoration(
              color: bg,
              borderRadius: BorderRadius.circular(8),
              border: _hover && !widget.danger
                  ? Border.all(color: c.hairline, width: 0.8)
                  : null,
            ),
            child: Icon(widget.icon, size: widget.iconSize, color: iconCol),
          ),
        ),
      ),
    );
  }
}

/// Interactive import button with animated pulse & live seconds counter so slow networks never look frozen.
class ImportActionButton extends StatelessWidget {
  final AppController ctrl;
  final String label;
  final VoidCallback onTap;
  final double height;

  const ImportActionButton({
    super.key,
    required this.ctrl,
    required this.label,
    required this.onTap,
    this.height = 42,
  });

  @override
  Widget build(BuildContext context) {
    final c = context.idj;
    final busy = ctrl.importingSource;
    final sec = ctrl.importingElapsedSec;
    return MouseRegion(
      cursor: busy ? SystemMouseCursors.progress : SystemMouseCursors.click,
      child: GestureDetector(
        onTap: busy ? null : onTap,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 180),
          height: height,
          padding: const EdgeInsets.symmetric(horizontal: 18),
          alignment: Alignment.center,
          decoration: BoxDecoration(
            color: busy ? c.accent.withValues(alpha: 0.22) : c.accent,
            borderRadius: BorderRadius.circular(14),
            border: busy ? Border.all(color: c.accent.withValues(alpha: 0.65), width: 1.2) : null,
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (busy) ...[
                _PulseDot(color: c.accent),
                const SizedBox(width: 8),
                Text(
                  sec > 0 ? '导入中 ${sec}s…' : '连接中…',
                  style: TextStyle(color: c.accent, fontSize: 13.5, fontWeight: FontWeight.w800),
                ),
              ] else
                Text(
                  label,
                  style: TextStyle(color: c.onAccent, fontSize: 13.5, fontWeight: FontWeight.w800),
                ),
            ],
          ),
        ),
      ),
    );
  }
}

class _PulseDot extends StatefulWidget {
  final Color color;
  const _PulseDot({required this.color});

  @override
  State<_PulseDot> createState() => _PulseDotState();
}

class _PulseDotState extends State<_PulseDot> with SingleTickerProviderStateMixin {
  late final AnimationController _ac;

  @override
  void initState() {
    super.initState();
    _ac = AnimationController(vsync: this, duration: const Duration(milliseconds: 900))..repeat(reverse: true);
  }

  @override
  void dispose() {
    _ac.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return FadeTransition(
      opacity: Tween<double>(begin: 0.3, end: 1.0).animate(_ac),
      child: Container(
        width: 8,
        height: 8,
        decoration: BoxDecoration(color: widget.color, shape: BoxShape.circle),
      ),
    );
  }
}

/// Opens a URL in the user's native system browser (macOS / Windows / Linux) with zero extra plugins.
Future<bool> openExternalUrl(String url) async {
  final u = url.trim();
  if (!u.startsWith('http://') && !u.startsWith('https://')) return false;
  try {
    if (Platform.isMacOS) {
      final r = await Process.run('open', [u]);
      return r.exitCode == 0;
    } else if (Platform.isWindows) {
      final r = await Process.run('cmd', ['/c', 'start', '', u]);
      return r.exitCode == 0;
    } else {
      final r = await Process.run('xdg-open', [u]);
      return r.exitCode == 0;
    }
  } catch (_) {
    return false;
  }
}

/// Universal async action button with built-in loading spinner, double-click lock, and consistent centering.
class YMAsyncButton extends StatefulWidget {
  final String label;
  final String? loadingLabel;
  final IconData? icon;
  final Future<void> Function()? onPressed;
  final bool? loading;
  final bool filled;
  final bool focused;
  final bool danger;
  final double height;
  final double radius;
  final EdgeInsetsGeometry padding;
  final String? tooltip;

  const YMAsyncButton({
    super.key,
    required this.label,
    this.loadingLabel,
    this.icon,
    required this.onPressed,
    this.loading,
    this.filled = false,
    this.focused = false,
    this.danger = false,
    this.height = 34,
    this.radius = 999,
    this.padding = const EdgeInsets.symmetric(horizontal: 14),
    this.tooltip,
  });

  @override
  State<YMAsyncButton> createState() => _YMAsyncButtonState();
}

class _YMAsyncButtonState extends State<YMAsyncButton> {
  bool _busy = false;

  Future<void> _handleTap() async {
    final fn = widget.onPressed;
    if (fn == null || _busy || widget.loading == true) return;
    setState(() => _busy = true);
    try {
      await fn();
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = context.idj;
    final isBusy = _busy || widget.loading == true;
    final fgColor = widget.filled
        ? (isBusy ? c.accent : c.onAccent)
        : (widget.danger ? c.danger : (widget.focused ? c.accent : c.text));
    final text = isBusy ? (widget.loadingLabel ?? '${widget.label}中…') : widget.label;

    final inner = Row(
      mainAxisSize: MainAxisSize.min,
      mainAxisAlignment: MainAxisAlignment.center,
      children: [
        if (isBusy) ...[
          SizedBox(
            width: 13,
            height: 13,
            child: CircularProgressIndicator(
              strokeWidth: 2,
              valueColor: AlwaysStoppedAnimation<Color>(fgColor),
            ),
          ),
          const SizedBox(width: 6),
        ] else if (widget.icon != null) ...[
          Icon(widget.icon, size: 15, color: fgColor),
          const SizedBox(width: 5),
        ],
        Text(
          text,
          style: TextStyle(
            color: fgColor,
            fontSize: 12.5,
            fontWeight: (widget.filled || widget.focused) ? FontWeight.w800 : FontWeight.w600,
          ),
        ),
      ],
    );

    Widget btn;
    if (widget.filled) {
      btn = MouseRegion(
        cursor: isBusy ? SystemMouseCursors.progress : SystemMouseCursors.click,
        child: GestureDetector(
          onTap: isBusy ? null : _handleTap,
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 160),
            height: widget.height,
            padding: widget.padding,
            alignment: Alignment.center,
            decoration: BoxDecoration(
              color: isBusy ? c.accent.withValues(alpha: 0.18) : c.accent,
              borderRadius: BorderRadius.circular(widget.radius),
              border: isBusy ? Border.all(color: c.accent.withValues(alpha: 0.55)) : null,
            ),
            child: inner,
          ),
        ),
      );
    } else {
      btn = MouseRegion(
        cursor: isBusy ? SystemMouseCursors.progress : SystemMouseCursors.click,
        child: YMControlSurface(
          radius: widget.radius,
          height: widget.height,
          focused: widget.focused || isBusy,
          padding: widget.padding,
          onTap: isBusy ? null : _handleTap,
          child: Center(widthFactor: 1.0, child: inner),
        ),
      );
    }
    return widget.tooltip != null ? Tooltip(message: widget.tooltip!, child: btn) : btn;
  }
}

/// Compact async icon button that turns into a subtle spinner while its Future is running.
class YMAsyncIconButton extends StatefulWidget {
  final IconData icon;
  final String? tooltip;
  final Color? color;
  final double size;
  final Future<void> Function()? onPressed;

  const YMAsyncIconButton({
    super.key,
    required this.icon,
    this.tooltip,
    this.color,
    this.size = 18,
    required this.onPressed,
  });

  @override
  State<YMAsyncIconButton> createState() => _YMAsyncIconButtonState();
}

class _YMAsyncIconButtonState extends State<YMAsyncIconButton> {
  bool _busy = false;

  Future<void> _run() async {
    final fn = widget.onPressed;
    if (fn == null || _busy) return;
    setState(() => _busy = true);
    try {
      await fn();
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = context.idj;
    final col = widget.color ?? c.secondary;
    return IconButton(
      visualDensity: VisualDensity.compact,
      tooltip: widget.tooltip,
      onPressed: _busy ? null : _run,
      icon: _busy
          ? SizedBox(
              width: widget.size - 2,
              height: widget.size - 2,
              child: CircularProgressIndicator(
                strokeWidth: 2,
                valueColor: AlwaysStoppedAnimation<Color>(c.accent),
              ),
            )
          : Icon(widget.icon, color: col, size: widget.size),
    );
  }
}
