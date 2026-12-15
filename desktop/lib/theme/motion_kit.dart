import 'dart:math' as math;
import 'dart:ui' show lerpDouble;
import 'package:material_ui/material_ui.dart';
import 'idj_theme.dart';

/// Captures and stores trigger widget rects for card-origin / corner-origin continuity morphs.
/// Keeps a short freshness window so keyboard or deep-link triggers cleanly fall back to center scale.
class IdjMotionOrigin {
  IdjMotionOrigin._();

  static Rect? _detailRect;
  static double _detailRadius = 14.0;
  static String? _detailCoverUrl;
  static String? _detailTitle;
  static DateTime? _detailCapturedAt;

  static Rect? _actorRect;
  static double _actorRadius = 999.0;
  static String? _actorAvatarUrl;
  static String? _actorName;
  static DateTime? _actorCapturedAt;

  static Rect? _sourceManageRect;
  static DateTime? _sourceManageCapturedAt;

  static const Duration _freshTtl = Duration(milliseconds: 1200);

  /// Measures a widget's global screen Rect via its RenderBox.
  static Rect? captureRect(BuildContext context) {
    final ro = context.findRenderObject();
    if (ro is! RenderBox || !ro.hasSize || !ro.attached) return null;
    final topLeft = ro.localToGlobal(Offset.zero);
    if (!topLeft.dx.isFinite || !topLeft.dy.isFinite) return null;
    if (ro.size.width <= 1 || ro.size.height <= 1) return null;
    return topLeft & ro.size;
  }

  /// Converts a global Rect into local coordinates of the given container [context].
  static Rect? toLocalRect(BuildContext context, Rect? globalRect) {
    if (globalRect == null) return null;
    final ro = context.findRenderObject();
    if (ro is! RenderBox || !ro.hasSize || !ro.attached) return globalRect;
    final localTopLeft = ro.globalToLocal(globalRect.topLeft);
    return localTopLeft & globalRect.size;
  }

  static void captureDetail(
    BuildContext context, {
    double borderRadius = 14.0,
    String? coverUrl,
    String? title,
  }) {
    final rect = captureRect(context);
    if (rect == null) return;
    _detailRect = rect;
    _detailRadius = borderRadius;
    _detailCoverUrl = coverUrl;
    _detailTitle = title;
    _detailCapturedAt = DateTime.now();
  }

  static void captureActor(
    BuildContext context, {
    double borderRadius = 999.0,
    String? avatarUrl,
    String? name,
  }) {
    final rect = captureRect(context);
    if (rect == null) return;
    _actorRect = rect;
    _actorRadius = borderRadius;
    _actorAvatarUrl = avatarUrl;
    _actorName = name;
    _actorCapturedAt = DateTime.now();
  }

  static void captureSourceManage(BuildContext context) {
    final rect = captureRect(context);
    if (rect == null) return;
    _sourceManageRect = rect;
    _sourceManageCapturedAt = DateTime.now();
  }

  static bool _isFresh(DateTime? ts) =>
      ts != null && DateTime.now().difference(ts) <= _freshTtl;

  static Rect? get freshDetailRect => _isFresh(_detailCapturedAt) ? _detailRect : null;
  static double get detailRadius => _detailRadius;
  static String? get detailCoverUrl => _isFresh(_detailCapturedAt) ? _detailCoverUrl : null;
  static String? get detailTitle => _isFresh(_detailCapturedAt) ? _detailTitle : null;

  static Rect? get freshActorRect => _isFresh(_actorCapturedAt) ? _actorRect : null;
  static double get actorRadius => _actorRadius;
  static String? get actorAvatarUrl => _isFresh(_actorCapturedAt) ? _actorAvatarUrl : null;
  static String? get actorName => _isFresh(_actorCapturedAt) ? _actorName : null;

  static Rect? get freshSourceManageRect =>
      _isFresh(_sourceManageCapturedAt) ? _sourceManageRect : null;
}

/// Mode b & Mode c: Transform-only, interruptible, opaque rect-morph overlay.
/// Expands smoothly from [originRect] (local to the overlay container) to full container bounds.
/// - Outgoing preview fades out in 0-30%; incoming panel content fades in 48-100%.
/// - Never scales the underlying application window.
/// - Window resize never triggers animation (static exemption).
/// - Reduced Motion falls back to 150ms pure opacity fade with zero translation/scale.
class IdjRectMorphOverlay extends StatefulWidget {
  final bool visible;
  final Rect? originRect;
  final double originRadius;
  final double targetRadius;
  final Color surfaceColor;
  final Duration duration;
  final Widget? originPreview;
  final Widget? child;

  const IdjRectMorphOverlay({
    super.key,
    required this.visible,
    required this.surfaceColor,
    this.originRect,
    this.originRadius = 14.0,
    this.targetRadius = 0.0,
    this.duration = IdjMotion.expand,
    this.originPreview,
    this.child,
  });

  @override
  State<IdjRectMorphOverlay> createState() => _IdjRectMorphOverlayState();
}

class _IdjRectMorphOverlayState extends State<IdjRectMorphOverlay>
    with SingleTickerProviderStateMixin {
  late final AnimationController _ac;
  final FocusScopeNode _overlayFocusScope = FocusScopeNode(debugLabel: 'IdjRectMorphOverlay');
  FocusNode? _previousFocus;
  Widget? _cachedChild;
  Widget? _cachedPreview;
  Rect? _activeOriginRect;
  double _activeOriginRadius = 14.0;

  @override
  void initState() {
    super.initState();
    _ac = AnimationController(
      vsync: this,
      duration: widget.duration,
      value: widget.visible ? 1.0 : 0.0,
    );
    _ac.addStatusListener(_handleStatus);
    if (widget.visible) {
      _cachedChild = widget.child;
      _cachedPreview = widget.originPreview;
      _activeOriginRect = widget.originRect;
      _activeOriginRadius = widget.originRadius;
    }
  }

  void _handleStatus(AnimationStatus status) {
    if (status == AnimationStatus.dismissed && !widget.visible && mounted) {
      setState(() {
        _cachedChild = null;
        _cachedPreview = null;
      });
    }
  }

  @override
  void didUpdateWidget(covariant IdjRectMorphOverlay oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.visible) {
      if (widget.child != null) _cachedChild = widget.child;
      if (widget.originPreview != null) _cachedPreview = widget.originPreview;
      if (!oldWidget.visible) {
        _activeOriginRect = widget.originRect;
        _activeOriginRadius = widget.originRadius;
        _previousFocus = FocusManager.instance.primaryFocus;
        final reduced = IdjMotion.isReducedMotion(context);
        _ac.duration = reduced ? IdjMotion.reducedFade : widget.duration;
        _ac.forward();
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted && widget.visible) {
            _overlayFocusScope.requestFocus();
          }
        });
      }
    } else if (oldWidget.visible && !widget.visible) {
      // If a newer originRect was provided (e.g. draggable mini dock moved), update return target.
      if (widget.originRect != null) {
        _activeOriginRect = widget.originRect;
        _activeOriginRadius = widget.originRadius;
      }
      final reduced = IdjMotion.isReducedMotion(context);
      _ac.duration = reduced
          ? IdjMotion.reducedFade
          : Duration(milliseconds: (widget.duration.inMilliseconds * 0.85).round());
      _ac.reverse();
      if (_previousFocus != null && _previousFocus!.canRequestFocus) {
        _previousFocus!.requestFocus();
      }
      _previousFocus = null;
    }
  }

  @override
  void dispose() {
    _ac.removeStatusListener(_handleStatus);
    _ac.dispose();
    _overlayFocusScope.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final renderedChild = widget.visible ? (widget.child ?? _cachedChild) : _cachedChild;
    if (renderedChild == null && _ac.isDismissed) {
      return const SizedBox.shrink();
    }

    final reduced = IdjMotion.isReducedMotion(context);
    final preview = widget.visible ? (widget.originPreview ?? _cachedPreview) : _cachedPreview;

    return IgnorePointer(
      ignoring: !widget.visible,
      child: FocusScope(
        node: _overlayFocusScope,
        canRequestFocus: widget.visible,
        child: LayoutBuilder(
          builder: (context, constraints) {
            final targetSize = constraints.biggest;
            if (targetSize.width <= 0 || targetSize.height <= 0) {
              return const SizedBox.shrink();
            }

            return AnimatedBuilder(
              animation: _ac,
              builder: (context, child) {
                final raw = _ac.value;
                if (raw <= 0.001 && !widget.visible) {
                  return const SizedBox.shrink();
                }

                // Reduced motion: pure 150ms opacity fade, zero translation or scale.
                if (reduced) {
                  return Opacity(
                    opacity: raw.clamp(0.0, 1.0),
                    child: ColoredBox(
                      color: widget.surfaceColor,
                      child: child ?? const SizedBox.shrink(),
                    ),
                  );
                }

                final t = IdjMotion.continuityCurve.transform(raw);

                // Smooth cross-dissolve driven by the SAME eased spatial progress `t` with no empty gap:
                // outgoing preview fades in 0-35%, incoming content is mounted early and fades in 25-85%.
                final exitOpacity = (1.0 - (t / 0.35)).clamp(0.0, 1.0).toDouble();
                final enterOpacity = ((t - 0.25) / 0.60).clamp(0.0, 1.0).toDouble();

                final origin = _activeOriginRect;
                final double tx;
                final double ty;
                final double sx;
                final double sy;
                final double radius;

                if (origin != null &&
                    origin.width > 4 &&
                    origin.height > 4 &&
                    origin.right > -targetSize.width &&
                    origin.left < targetSize.width * 2) {
                  final targetCenter = Offset(targetSize.width / 2, targetSize.height / 2);
                  final clampedOriginCenter = Offset(
                    origin.center.dx.clamp(0.0, targetSize.width),
                    origin.center.dy.clamp(0.0, targetSize.height),
                  );
                  tx = lerpDouble(clampedOriginCenter.dx - targetCenter.dx, 0.0, t)!;
                  ty = lerpDouble(clampedOriginCenter.dy - targetCenter.dy, 0.0, t)!;
                  final minSx = (origin.width / targetSize.width).clamp(0.04, 1.0);
                  final minSy = (origin.height / targetSize.height).clamp(0.04, 1.0);
                  sx = lerpDouble(minSx, 1.0, t)!;
                  sy = lerpDouble(minSy, 1.0, t)!;
                  final effectiveOriginRadius =
                      _activeOriginRadius.clamp(0.0, math.min(origin.width, origin.height) / 2);
                  // Scale radius inversely to avoid exaggerated corner distortion at small scales.
                  final visualStartRadius = effectiveOriginRadius / math.max(0.25, math.min(minSx, minSy));
                  radius = lerpDouble(
                    visualStartRadius.clamp(0.0, 84.0),
                    widget.targetRadius,
                    t,
                  )!;
                } else {
                  // Gentle center fallback for keyboard / deep-link open.
                  tx = 0.0;
                  ty = lerpDouble(14.0, 0.0, t)!;
                  final s = lerpDouble(0.955, 1.0, t)!;
                  sx = s;
                  sy = s;
                  radius = lerpDouble(18.0, widget.targetRadius, t)!;
                }

                // Subtle backdrop scrim behind the expanding opaque panel (never scales main window).
                final scrimAlpha = (0.36 * t).clamp(0.0, 0.36);

                return Stack(
                  fit: StackFit.expand,
                  children: [
                    if (t < 0.995)
                      IgnorePointer(
                        child: ColoredBox(
                          color: Colors.black.withValues(alpha: scrimAlpha),
                        ),
                      ),
                    Transform.translate(
                      offset: Offset(tx, ty),
                      transformHitTests: false,
                      child: Transform.scale(
                        scaleX: sx,
                        scaleY: sy,
                        alignment: Alignment.center,
                        transformHitTests: false,
                        child: ClipRRect(
                          borderRadius: BorderRadius.circular(radius),
                          child: ColoredBox(
                            color: widget.surfaceColor,
                            child: Stack(
                              fit: StackFit.expand,
                              children: [
                                // Mount incoming content early so layout is ready before fade-in begins.
                                Opacity(
                                  opacity: enterOpacity,
                                    child: child ?? const SizedBox.shrink(),
                                  ),
                                // Outgoing origin preview fades out in first 30% travel.
                                if (preview != null && exitOpacity > 0.001)
                                  IgnorePointer(
                                    child: Opacity(
                                      opacity: exitOpacity,
                                      child: preview,
                                    ),
                                  ),
                              ],
                            ),
                          ),
                        ),
                      ),
                    ),
                  ],
                );
              },
              child: renderedChild,
            );
          },
        ),
      ),
    );
  }
}

/// Mode d: Top-anchored search / command palette overlay with focus transfer & return.
class IdjTopAnchoredOverlay extends StatefulWidget {
  final bool visible;
  final bool keyboardTriggered;
  final VoidCallback onDismiss;
  final FocusNode? initialFocusNode;
  final Widget? child;

  const IdjTopAnchoredOverlay({
    super.key,
    required this.visible,
    required this.onDismiss,
    this.keyboardTriggered = true,
    this.initialFocusNode,
    this.child,
  });

  @override
  State<IdjTopAnchoredOverlay> createState() => _IdjTopAnchoredOverlayState();
}

class _IdjTopAnchoredOverlayState extends State<IdjTopAnchoredOverlay>
    with SingleTickerProviderStateMixin {
  late final AnimationController _ac;
  FocusNode? _previousFocus;
  Widget? _cachedChild;

  @override
  void initState() {
    super.initState();
    _ac = AnimationController(
      vsync: this,
      duration: IdjMotion.keyboard,
      value: widget.visible ? 1.0 : 0.0,
    );
    _ac.addStatusListener((status) {
      if (status == AnimationStatus.dismissed && !widget.visible && mounted) {
        setState(() => _cachedChild = null);
      }
    });
    if (widget.visible) _cachedChild = widget.child;
  }

  @override
  void didUpdateWidget(covariant IdjTopAnchoredOverlay oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.visible) {
      if (widget.child != null) _cachedChild = widget.child;
      if (!oldWidget.visible) {
        _previousFocus = FocusManager.instance.primaryFocus;
        _ac.duration = IdjMotion.resolveDuration(
          context,
          IdjMotion.drawer,
          keyboardTriggered: widget.keyboardTriggered,
        );
        _ac.forward();
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted && widget.visible) {
            widget.initialFocusNode?.requestFocus();
          }
        });
      }
    } else if (oldWidget.visible && !widget.visible) {
      _ac.duration = IdjMotion.resolveDuration(
        context,
        IdjMotion.keyboard,
        keyboardTriggered: true,
      );
      _ac.reverse();
      if (_previousFocus != null && _previousFocus!.canRequestFocus) {
        _previousFocus!.requestFocus();
      }
      _previousFocus = null;
    }
  }

  @override
  void dispose() {
    _ac.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final content = widget.visible ? (widget.child ?? _cachedChild) : _cachedChild;
    if (content == null && _ac.isDismissed) return const SizedBox.shrink();

    final reduced = IdjMotion.isReducedMotion(context);

    return IgnorePointer(
      ignoring: !widget.visible,
      child: AnimatedBuilder(
        animation: _ac,
        builder: (context, child) {
          final raw = _ac.value;
          if (raw <= 0.001 && !widget.visible) return const SizedBox.shrink();
          final t = reduced ? raw : IdjMotion.continuityCurve.transform(raw);
          return GestureDetector(
            onTap: widget.onDismiss,
            child: Container(
              color: Colors.black.withValues(alpha: 0.52 * t),
              alignment: const Alignment(0, -0.34),
              child: GestureDetector(
                onTap: () {},
                child: reduced
                    ? Opacity(opacity: t.clamp(0.0, 1.0), child: child)
                    : Transform.translate(
                        offset: Offset(0, lerpDouble(-18.0, 0.0, t)!),
                        child: Transform.scale(
                          scaleX: lerpDouble(0.975, 1.0, t)!,
                          scaleY: lerpDouble(0.955, 1.0, t)!,
                          alignment: Alignment.topCenter,
                          child: Opacity(
                            opacity: (raw / 0.65).clamp(0.0, 1.0),
                            child: child,
                          ),
                        ),
                      ),
              ),
            ),
          );
        },
        child: content != null ? RepaintBoundary(child: content) : null,
      ),
    );
  }
}

/// Mode f: Trigger-corner anchored modal overlay (e.g. SourceManageModal from top-right button).
class IdjCornerRevealOverlay extends StatefulWidget {
  final bool visible;
  final Alignment originAlignment;
  final Duration duration;
  final Widget? child;

  const IdjCornerRevealOverlay({
    super.key,
    required this.visible,
    this.originAlignment = Alignment.topRight,
    this.duration = IdjMotion.drawer,
    this.child,
  });

  @override
  State<IdjCornerRevealOverlay> createState() => _IdjCornerRevealOverlayState();
}

class _IdjCornerRevealOverlayState extends State<IdjCornerRevealOverlay>
    with SingleTickerProviderStateMixin {
  late final AnimationController _ac;
  final FocusScopeNode _scopeNode = FocusScopeNode(debugLabel: 'IdjCornerRevealOverlay');
  FocusNode? _previousFocus;
  Widget? _cachedChild;

  @override
  void initState() {
    super.initState();
    _ac = AnimationController(
      vsync: this,
      duration: widget.duration,
      value: widget.visible ? 1.0 : 0.0,
    );
    _ac.addStatusListener((status) {
      if (status == AnimationStatus.dismissed && !widget.visible && mounted) {
        setState(() => _cachedChild = null);
      }
    });
    if (widget.visible) _cachedChild = widget.child;
  }

  @override
  void didUpdateWidget(covariant IdjCornerRevealOverlay oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.visible) {
      if (widget.child != null) _cachedChild = widget.child;
      if (!oldWidget.visible) {
        _previousFocus = FocusManager.instance.primaryFocus;
        _ac.duration = IdjMotion.resolveDuration(context, widget.duration);
        _ac.forward();
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted && widget.visible) _scopeNode.requestFocus();
        });
      }
    } else if (oldWidget.visible && !widget.visible) {
      _ac.duration = IdjMotion.resolveDuration(
        context,
        Duration(milliseconds: (widget.duration.inMilliseconds * 0.85).round()),
      );
      _ac.reverse();
      if (_previousFocus != null && _previousFocus!.canRequestFocus) {
        _previousFocus!.requestFocus();
      }
      _previousFocus = null;
    }
  }

  @override
  void dispose() {
    _ac.dispose();
    _scopeNode.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final content = widget.visible ? (widget.child ?? _cachedChild) : _cachedChild;
    if (content == null && _ac.isDismissed) return const SizedBox.shrink();

    final reduced = IdjMotion.isReducedMotion(context);

    return IgnorePointer(
      ignoring: !widget.visible,
      child: FocusScope(
        node: _scopeNode,
        canRequestFocus: widget.visible,
        child: AnimatedBuilder(
          animation: _ac,
          builder: (context, child) {
            final raw = _ac.value;
            if (raw <= 0.001 && !widget.visible) return const SizedBox.shrink();
            final t = reduced ? raw : IdjMotion.continuityCurve.transform(raw);
            if (reduced) {
              return Opacity(opacity: t.clamp(0.0, 1.0), child: child);
            }
            return Transform.scale(
              scale: lerpDouble(0.92, 1.0, t)!,
              alignment: widget.originAlignment,
              child: Opacity(
                opacity: (raw / 0.55).clamp(0.0, 1.0),
                child: child,
              ),
            );
          },
          child: content,
        ),
      ),
    );
  }
}

/// Entry descriptor for [showIdjCornerMenu].
class IdjCornerMenuEntry<T> {
  final T? value;
  final Widget? child;
  final bool isDivider;

  const IdjCornerMenuEntry({
    required this.value,
    required this.child,
  }) : isDivider = false;

  const IdjCornerMenuEntry.divider()
      : value = null,
        child = null,
        isDivider = true;
}

/// Mode f: Corner-anchored desktop context menu expanding from the click/trigger corner
/// with 25ms staggered item fade-in and Reduced Motion support.
Future<T?> showIdjCornerMenu<T>({
  required BuildContext context,
  required Offset globalPosition,
  required List<IdjCornerMenuEntry<T>> entries,
  required Color backgroundColor,
  required Color borderColor,
  double minWidth = 196,
  double maxWidth = 260,
}) {
  final reduced = IdjMotion.isReducedMotion(context);
  final duration = reduced ? IdjMotion.reducedFade : IdjMotion.drawer;

  return Navigator.of(context, rootNavigator: true).push<T>(
    PageRouteBuilder<T>(
      opaque: false,
      barrierDismissible: true,
      barrierColor: Colors.transparent,
      transitionDuration: duration,
      reverseTransitionDuration: Duration(
        milliseconds: (duration.inMilliseconds * 0.78).round(),
      ),
      pageBuilder: (ctx, animation, _) {
        final screen = MediaQuery.sizeOf(ctx);
        const edgePad = 10.0;
        final estHeight = entries.fold<double>(
              12.0,
              (sum, e) => sum + (e.isDivider ? 9.0 : 35.0),
            );
        final openLeft = globalPosition.dx + maxWidth + edgePad > screen.width;
        final openUp = globalPosition.dy + estHeight + edgePad > screen.height;

        final left = (openLeft
                ? (globalPosition.dx - maxWidth).clamp(edgePad, math.max(edgePad, screen.width - maxWidth - edgePad))
                : globalPosition.dx.clamp(edgePad, math.max(edgePad, screen.width - minWidth - edgePad)))
            .toDouble();
        final top = (openUp
                ? (globalPosition.dy - estHeight).clamp(edgePad, math.max(edgePad, screen.height - estHeight - edgePad))
                : globalPosition.dy.clamp(edgePad, math.max(edgePad, screen.height - estHeight - edgePad)))
            .toDouble();

        final originAlignment = Alignment(openLeft ? 1.0 : -1.0, openUp ? 1.0 : -1.0);

        return Stack(
          children: [
            Positioned.fill(
              child: GestureDetector(
                behavior: HitTestBehavior.translucent,
                onTap: () => Navigator.of(ctx).pop(),
                onSecondaryTap: () => Navigator.of(ctx).pop(),
              ),
            ),
            Positioned(
              left: left,
              top: top,
              child: AnimatedBuilder(
                animation: animation,
                builder: (_, _) {
                  final raw = animation.value;
                  final t = reduced ? raw : IdjMotion.continuityCurve.transform(raw);
                  final panel = Material(
                    color: Colors.transparent,
                    child: ConstrainedBox(
                      constraints: BoxConstraints(minWidth: minWidth, maxWidth: maxWidth),
                      child: Container(
                        padding: const EdgeInsets.symmetric(vertical: 6),
                        decoration: BoxDecoration(
                          color: backgroundColor,
                          borderRadius: BorderRadius.circular(12),
                          border: Border.all(color: borderColor),
                          boxShadow: [
                            BoxShadow(
                              color: Colors.black.withValues(alpha: 0.34),
                              blurRadius: 22,
                              offset: const Offset(0, 10),
                            ),
                          ],
                        ),
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            for (int i = 0; i < entries.length; i++)
                              _buildCornerMenuRow(
                                ctx,
                                entries[i],
                                i,
                                raw,
                                reduced,
                                borderColor,
                              ),
                          ],
                        ),
                      ),
                    ),
                  );

                  if (reduced) {
                    return Opacity(opacity: raw.clamp(0.0, 1.0), child: panel);
                  }

                  return Transform.scale(
                    scaleX: lerpDouble(0.84, 1.0, t)!,
                    scaleY: lerpDouble(0.76, 1.0, t)!,
                    alignment: originAlignment,
                    child: Opacity(
                      opacity: (raw / 0.35).clamp(0.0, 1.0),
                      child: panel,
                    ),
                  );
                },
              ),
            ),
          ],
        );
      },
    ),
  );
}

Widget _buildCornerMenuRow<T>(
  BuildContext ctx,
  IdjCornerMenuEntry<T> entry,
  int index,
  double animValue,
  bool reduced,
  Color dividerColor,
) {
  if (entry.isDivider) {
    return Divider(height: 9, thickness: 1, color: dividerColor);
  }
  // 25ms staggered fade-in starting once the menu panel is ~35% expanded.
  final staggerStart = reduced ? 0.0 : (0.30 + index * 0.075).clamp(0.0, 0.78);
  final itemOpacity = reduced
      ? animValue.clamp(0.0, 1.0)
      : ((animValue - staggerStart) / (1.0 - staggerStart).clamp(0.18, 1.0)).clamp(0.0, 1.0);

  return Opacity(
    opacity: itemOpacity,
    child: InkWell(
      borderRadius: BorderRadius.circular(8),
      onTap: () => Navigator.of(ctx).pop(entry.value),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
        child: entry.child ?? const SizedBox.shrink(),
      ),
    ),
  );
}

/// Mode g: Single shared sliding capsule indicator for the vertical floating navigation rail.
/// Uses transform-only movement with subtle stretch & cross-axis compression at travel midpoint;
/// keeps all clickable hit-test targets completely stationary.
class IdjSlidingCapsuleRail extends StatefulWidget {
  final int itemCount;
  final int selectedIndex;
  final double itemHeight;
  final double itemVerticalMargin;
  final bool expanded;
  final Color capsuleColor;
  final Color capsuleBorderColor;
  final bool keyboardTriggered;
  final Widget Function(int index, bool active) itemBuilder;

  const IdjSlidingCapsuleRail({
    super.key,
    required this.itemCount,
    required this.selectedIndex,
    required this.expanded,
    required this.capsuleColor,
    required this.capsuleBorderColor,
    required this.itemBuilder,
    this.itemHeight = 42.0,
    this.itemVerticalMargin = 3.0,
    this.keyboardTriggered = false,
  });

  @override
  State<IdjSlidingCapsuleRail> createState() => _IdjSlidingCapsuleRailState();
}

class _IdjSlidingCapsuleRailState extends State<IdjSlidingCapsuleRail>
    with SingleTickerProviderStateMixin {
  late final AnimationController _ac;
  int _fromIndex = 0;
  int _toIndex = 0;

  @override
  void initState() {
    super.initState();
    _fromIndex = widget.selectedIndex.clamp(0, math.max(0, widget.itemCount - 1)).toInt();
    _toIndex = _fromIndex;
    _ac = AnimationController(
      vsync: this,
      duration: IdjMotion.capsule,
      value: 1.0,
    );
  }

  @override
  void didUpdateWidget(covariant IdjSlidingCapsuleRail oldWidget) {
    super.didUpdateWidget(oldWidget);
    final safeNext = widget.selectedIndex.clamp(0, math.max(0, widget.itemCount - 1)).toInt();
    if (safeNext != _toIndex) {
      // Interruptible: start from current visual position if mid-flight.
      final curT = IdjMotion.continuityCurve.transform(_ac.value);
      final visualIdx = lerpDouble(_fromIndex.toDouble(), _toIndex.toDouble(), curT) ?? _toIndex.toDouble();
      _fromIndex = visualIdx.round().clamp(0, math.max(0, widget.itemCount - 1)).toInt();
      _toIndex = safeNext;
      _ac.duration = IdjMotion.resolveDuration(
        context,
        IdjMotion.capsule,
        keyboardTriggered: widget.keyboardTriggered,
      );
      _ac.forward(from: 0.0);
    }
  }

  @override
  void dispose() {
    _ac.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final stride = widget.itemHeight + widget.itemVerticalMargin * 2;
    final reduced = IdjMotion.isReducedMotion(context);
    final validSelection = widget.selectedIndex >= 0 && widget.selectedIndex < widget.itemCount;

    return Stack(
      children: [
        if (validSelection)
          Positioned(
            left: 0,
            right: 0,
            top: widget.itemVerticalMargin,
            height: widget.itemHeight,
            child: IgnorePointer(
              child: AnimatedBuilder(
                animation: _ac,
                builder: (_, _) {
                  final raw = _ac.value;
                  final t = reduced ? 1.0 : IdjMotion.continuityCurve.transform(raw);
                  final y = lerpDouble(_fromIndex * stride, _toIndex * stride, t)!;
                  final distance = (_toIndex - _fromIndex).abs();
                  final pulse = (reduced || distance == 0) ? 0.0 : math.sin(math.pi * t);
                  // Leading edge stretches along travel axis, cross axis compresses ~14%.
                  final scaleY = 1.0 + (0.14 * math.min(distance, 3) * 0.5) * pulse;
                  final scaleX = 1.0 - 0.14 * pulse;

                  return Transform.translate(
                    offset: Offset(0, y),
                    child: Transform.scale(
                      scaleX: scaleX,
                      scaleY: scaleY,
                      alignment: Alignment.center,
                      child: DecoratedBox(
                        decoration: BoxDecoration(
                          color: widget.capsuleColor,
                          borderRadius: BorderRadius.circular(999),
                          border: Border.all(color: widget.capsuleBorderColor, width: 1.0),
                        ),
                      ),
                    ),
                  );
                },
              ),
            ),
          ),
        Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            for (int i = 0; i < widget.itemCount; i++)
              Padding(
                padding: EdgeInsets.symmetric(vertical: widget.itemVerticalMargin),
                child: SizedBox(
                  height: widget.itemHeight,
                  child: widget.itemBuilder(i, i == widget.selectedIndex),
                ),
              ),
          ],
        ),
      ],
    );
  }
}

/// Mode g: Single shared horizontal sliding capsule bar for top tabs / segmented pills.
/// Measures tab item rects via GlobalKeys, animates via transform-only with subtle stretch &
/// ~15% height compression at travel midpoint, and suppresses animation during window resize.
class IdjSlidingCapsuleTabs extends StatefulWidget {
  final int itemCount;
  final int selectedIndex;
  final double height;
  final double spacing;
  final Color capsuleColor;
  final Color capsuleBorderColor;
  final double capsuleRadius;
  final bool keyboardTriggered;
  final Widget Function(int index, bool active) itemBuilder;

  const IdjSlidingCapsuleTabs({
    super.key,
    required this.itemCount,
    required this.selectedIndex,
    required this.capsuleColor,
    required this.capsuleBorderColor,
    required this.itemBuilder,
    this.height = 34.0,
    this.spacing = 6.0,
    this.capsuleRadius = 999.0,
    this.keyboardTriggered = false,
  });

  @override
  State<IdjSlidingCapsuleTabs> createState() => _IdjSlidingCapsuleTabsState();
}

class _IdjSlidingCapsuleTabsState extends State<IdjSlidingCapsuleTabs>
    with SingleTickerProviderStateMixin {
  late final AnimationController _ac;
  final GlobalKey _rowKey = GlobalKey();
  List<GlobalKey> _itemKeys = [];

  Rect? _fromRect;
  Rect? _toRect;
  int _lastSelected = -1;
  Size? _lastWindowSize;

  @override
  void initState() {
    super.initState();
    _syncKeys();
    _lastSelected = widget.selectedIndex;
    _ac = AnimationController(
      vsync: this,
      duration: IdjMotion.capsule,
      value: 1.0,
    );
    WidgetsBinding.instance.addPostFrameCallback((_) => _measureAndSnap());
  }

  void _syncKeys() {
    if (_itemKeys.length != widget.itemCount) {
      _itemKeys = List.generate(widget.itemCount, (_) => GlobalKey());
    }
  }

  Rect? _measureItem(int idx) {
    if (idx < 0 || idx >= _itemKeys.length) return null;
    final rowRo = _rowKey.currentContext?.findRenderObject();
    final itemRo = _itemKeys[idx].currentContext?.findRenderObject();
    if (rowRo is! RenderBox || itemRo is! RenderBox || !rowRo.hasSize || !itemRo.hasSize) {
      return null;
    }
    final offset = itemRo.localToGlobal(Offset.zero, ancestor: rowRo);
    return offset & itemRo.size;
  }

  void _measureAndSnap() {
    if (!mounted) return;
    final rect = _measureItem(widget.selectedIndex);
    if (rect != null) {
      setState(() {
        _fromRect = rect;
        _toRect = rect;
        _ac.value = 1.0;
      });
    }
  }

  @override
  void didUpdateWidget(covariant IdjSlidingCapsuleTabs oldWidget) {
    super.didUpdateWidget(oldWidget);
    final countChanged = oldWidget.itemCount != widget.itemCount;
    if (countChanged) {
      _syncKeys();
    }
    if (widget.selectedIndex != _lastSelected) {
      final prevVisual = _currentVisualRect() ?? _measureItem(_lastSelected);
      _lastSelected = widget.selectedIndex;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        final nextRect = _measureItem(widget.selectedIndex);
        if (nextRect == null) return;
        final reduced = IdjMotion.isReducedMotion(context);
        if (prevVisual == null || reduced) {
          setState(() {
            _fromRect = nextRect;
            _toRect = nextRect;
            _ac.value = 1.0;
          });
        } else {
          setState(() {
            _fromRect = prevVisual;
            _toRect = nextRect;
          });
          _ac.duration = IdjMotion.resolveDuration(
            context,
            IdjMotion.capsule,
            keyboardTriggered: widget.keyboardTriggered,
          );
          _ac.forward(from: 0.0);
        }
      });
    } else {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        final measured = _measureItem(widget.selectedIndex);
        if (measured != null && measured != _toRect) {
          if (_ac.isCompleted) {
            _measureAndSnap();
          } else {
            setState(() => _toRect = measured);
          }
        }
      });
    }
  }

  Rect? _currentVisualRect() {
    if (_fromRect == null || _toRect == null) return _toRect;
    final t = IdjMotion.continuityCurve.transform(_ac.value);
    return Rect.lerp(_fromRect, _toRect, t);
  }

  @override
  void dispose() {
    _ac.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    // Static exemption: window resize must snap without animating.
    final winSize = MediaQuery.sizeOf(context);
    if (_lastWindowSize != null && _lastWindowSize != winSize) {
      WidgetsBinding.instance.addPostFrameCallback((_) => _measureAndSnap());
    }
    _lastWindowSize = winSize;

    final reduced = IdjMotion.isReducedMotion(context);

    return SizedBox(
      height: widget.height,
      child: Stack(
        clipBehavior: Clip.none,
        alignment: Alignment.centerLeft,
        children: [
          if (_toRect != null && widget.selectedIndex >= 0 && widget.selectedIndex < widget.itemCount)
            Positioned(
              left: 0,
              top: 0,
              height: widget.height,
              child: IgnorePointer(
                child: AnimatedBuilder(
                  animation: _ac,
                  builder: (_, _) {
                    final raw = _ac.value;
                    final t = reduced ? 1.0 : IdjMotion.continuityCurve.transform(raw);
                    final rect = Rect.lerp(_fromRect ?? _toRect, _toRect, t) ?? _toRect!;
                    final moving = (_fromRect != null &&
                        _toRect != null &&
                        (_fromRect!.left - _toRect!.left).abs() > 1.0);
                    final pulse = (reduced || !moving) ? 0.0 : math.sin(math.pi * t);
                    // Stretch slightly along X and compress height ~15% at midpoint.
                    final stretchX = 1.0 + 0.08 * pulse;
                    final compressY = 1.0 - 0.15 * pulse;

                    return Transform.translate(
                      offset: Offset(rect.left, 0),
                      child: Transform.scale(
                        scaleX: stretchX,
                        scaleY: compressY,
                        alignment: Alignment.center,
                        child: Container(
                          width: rect.width,
                          height: widget.height,
                          decoration: BoxDecoration(
                            color: widget.capsuleColor,
                            borderRadius: BorderRadius.circular(widget.capsuleRadius),
                            border: Border.all(color: widget.capsuleBorderColor, width: 1.0),
                          ),
                        ),
                      ),
                    );
                  },
                ),
              ),
            ),
          Row(
            key: _rowKey,
            mainAxisSize: MainAxisSize.min,
            children: [
              for (int i = 0; i < widget.itemCount; i++)
                Padding(
                  padding: EdgeInsets.only(right: i == widget.itemCount - 1 ? 0 : widget.spacing),
                  child: KeyedSubtree(
                    key: _itemKeys[i],
                    child: widget.itemBuilder(i, i == widget.selectedIndex),
                  ),
                ),
            ],
          ),
        ],
      ),
    );
  }
}

/// Mode g: Directional content transition where incoming content slides gently from the
/// selected tab's side (+1 = right/down, -1 = left/up), respecting Reduced Motion.
class IdjDirectionalSwitcher extends StatelessWidget {
  final int direction;
  final Axis axis;
  final Duration duration;
  final Widget child;

  const IdjDirectionalSwitcher({
    super.key,
    required this.child,
    this.direction = 1,
    this.axis = Axis.horizontal,
    this.duration = IdjMotion.capsule,
  });

  @override
  Widget build(BuildContext context) {
    final reduced = IdjMotion.isReducedMotion(context);
    final effectiveDuration = reduced ? IdjMotion.reducedFade : duration;

    return AnimatedSwitcher(
      duration: effectiveDuration,
      reverseDuration: Duration(milliseconds: (effectiveDuration.inMilliseconds * 0.72).round()),
      switchInCurve: IdjMotion.continuityCurve,
      switchOutCurve: Curves.easeInCubic,
      transitionBuilder: (widget, anim) {
        if (reduced) {
          return FadeTransition(opacity: anim, child: widget);
        }
        final isEntering = widget.key == child.key;
        final sign = isEntering ? direction.toDouble() : -direction.toDouble();
        final beginOffset = axis == Axis.horizontal
            ? Offset(0.028 * sign, 0.0)
            : Offset(0.0, 0.022 * sign);
        final slide = Tween<Offset>(begin: beginOffset, end: Offset.zero).animate(anim);
        return FadeTransition(
          opacity: anim,
          child: AnimatedBuilder(
            animation: slide,
            builder: (_, childWidget) => FractionalTranslation(
              translation: slide.value,
              transformHitTests: false,
              child: childWidget,
            ),
            child: widget,
          ),
        );
      },
      child: child,
    );
  }
}

/// Mode h: Lightweight transform-only list/filter reorder transition wrapper.
/// Smoothly shifts items when their index/filter changes, while explicitly suppressing
/// animation when the desktop window is resized (static exemption).
class IdjReorderMotionItem extends StatefulWidget {
  final int index;
  final Widget child;

  const IdjReorderMotionItem({
    super.key,
    required this.index,
    required this.child,
  });

  @override
  State<IdjReorderMotionItem> createState() => _IdjReorderMotionItemState();
}

class _IdjReorderMotionItemState extends State<IdjReorderMotionItem>
    with SingleTickerProviderStateMixin {
  late final AnimationController _ac;
  double _startDy = 0.0;
  Rect? _lastGlobalRect;
  Size? _lastWinSize;
  bool _pendingMeasure = false;

  @override
  void initState() {
    super.initState();
    _ac = AnimationController(
      vsync: this,
      duration: IdjMotion.reorder,
      value: 1.0,
    );
    _scheduleMeasure(animateFromOld: false);
  }

  double? _lastScrollPixels;

  void _scheduleMeasure({required bool animateFromOld}) {
    if (_pendingMeasure) return;
    _pendingMeasure = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _pendingMeasure = false;
      if (!mounted) return;
      final ro = context.findRenderObject();
      if (ro is! RenderBox || !ro.hasSize || !ro.attached) return;
      final newRect = ro.localToGlobal(Offset.zero) & ro.size;
      final pos = Scrollable.maybeOf(context)?.position;
      final curScroll = (pos != null && pos.hasPixels && pos.axis == Axis.vertical) ? pos.pixels : null;
      final prevRect = _lastGlobalRect;
      final prevScroll = _lastScrollPixels;
      _lastGlobalRect = newRect;
      _lastScrollPixels = curScroll;

      if (!animateFromOld || prevRect == null) return;
      if (IdjMotion.isReducedMotion(context)) {
        _startDy = 0.0;
        _ac.value = 1.0;
        return;
      }
      final scrollDelta = (curScroll != null && prevScroll != null) ? (curScroll - prevScroll) : 0.0;
      final dy = (prevRect.top - newRect.top) - scrollDelta;
      if (dy.abs() > 0.5 && dy.abs() < 480.0) {
        _startDy = dy;
        _ac.duration = IdjMotion.reorder;
        _ac.forward(from: 0.0);
      }
    });
  }

  @override
  void didUpdateWidget(covariant IdjReorderMotionItem oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.index != widget.index) {
      _scheduleMeasure(animateFromOld: true);
    } else {
      _scheduleMeasure(animateFromOld: false);
    }
  }

  @override
  void dispose() {
    _ac.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final winSize = MediaQuery.sizeOf(context);
    if (_lastWinSize != null && _lastWinSize != winSize) {
      // Static exemption: window resize snaps immediately with zero animation.
      _startDy = 0.0;
      _ac.value = 1.0;
      _lastGlobalRect = null;
    }
    _lastWinSize = winSize;

    return AnimatedBuilder(
      animation: _ac,
      builder: (_, child) {
        if (_ac.isCompleted || _startDy.abs() < 0.1) {
          return child ?? const SizedBox.shrink();
        }
        final t = IdjMotion.internalCurve.transform(_ac.value);
        final dy = lerpDouble(_startDy, 0.0, t)!;
        return Transform.translate(
          offset: Offset(0, dy),
          transformHitTests: false,
          child: child,
        );
      },
      child: widget.child,
    );
  }
}
