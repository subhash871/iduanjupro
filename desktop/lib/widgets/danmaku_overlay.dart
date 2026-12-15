import 'dart:collection';
import 'dart:ui' as ui;
import 'package:flutter/scheduler.dart';
import 'package:material_ui/material_ui.dart';
import 'package:media_kit/media_kit.dart';
import '../core/models.dart';
import '../theme/idj_theme.dart';

/// High-FPS, collision-free, non-clamping Danmaku engine.
/// - Pre-schedules fixed lanes per layout & item list so comments NEVER jump lanes mid-flight.
/// - Uses a ValueNotifier-driven CustomPainter (zero widget tree rebuilds per frame!) anchored to libmpv stream position.
/// - Caches laid-out stroke & fill TextPainters in a bounded LRU so 60/120fps scrolling never re-shapes strings every frame.
/// - Clips smoothly at viewport bounds with ZERO edge clamping so mini/narrow windows never stall at edges.
class DanmakuOverlay extends StatefulWidget {
  final List<DanmakuItem> items;
  final Player player;
  final double opacity;
  final double fontSize;
  final double topAreaRatio;
  final double speed;
  final bool compact;
  final String fontPreset;

  const DanmakuOverlay({
    super.key,
    required this.items,
    required this.player,
    required this.opacity,
    required this.fontSize,
    required this.topAreaRatio,
    this.speed = 1.0,
    this.compact = false,
    this.fontPreset = 'bundled',
  });

  @override
  State<DanmakuOverlay> createState() => _DanmakuOverlayState();
}

class _DanmakuOverlayState extends State<DanmakuOverlay> with SingleTickerProviderStateMixin {
  late final Ticker _ticker;
  final ValueNotifier<double> _clockNotifier = ValueNotifier<double>(0.0);
  Duration _lastTickElapsed = Duration.zero;
  double _clockSec = 0.0;
  double _lastSyncedPlayerSec = -1.0;

  // Cached schedule invalidated only when items, viewport size, font size, speed, or font preset changes
  List<_ScheduledDanmaku> _scheduled = const [];
  double _maxScheduledDuration = 18.0;
  final _DanmakuPainterCache _painterCache = _DanmakuPainterCache();
  List<DanmakuItem>? _scheduledForItems;
  int _scheduledItemCount = -1;
  double _scheduledWidth = 0;
  double _scheduledHeight = 0;
  double _scheduledFontSize = 0;
  double _scheduledSpeed = 0;
  String _scheduledFontPreset = '';

  @override
  void initState() {
    super.initState();
    _clockSec = widget.player.state.position.inMilliseconds / 1000.0;
    _lastSyncedPlayerSec = _clockSec;
    _clockNotifier.value = _clockSec;
    _ticker = createTicker(_onTick)..start();
  }

  @override
  void didUpdateWidget(covariant DanmakuOverlay oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!identical(oldWidget.items, widget.items) || oldWidget.items.length != widget.items.length) {
      _scheduledForItems = null;
      _painterCache.clear();
      _clockSec = widget.player.state.position.inMilliseconds / 1000.0;
      _lastSyncedPlayerSec = _clockSec;
      _clockNotifier.value = _clockSec;
    }
  }

  void _onTick(Duration elapsed) {
    if (!mounted) return;
    final dtSec = _lastTickElapsed == Duration.zero
        ? 0.0
        : (elapsed - _lastTickElapsed).inMicroseconds / 1000000.0;
    _lastTickElapsed = elapsed;

    final state = widget.player.state;
    final playerSec = state.position.inMilliseconds / 1000.0;
    final playing = state.playing && !state.buffering;

    // Resync smoothly on seek, episode reset, or >0.35s drift from libmpv position
    if ((playerSec - _lastSyncedPlayerSec).abs() > 0.001) {
      final drift = (playerSec - _clockSec).abs();
      if (drift > 0.35 || !playing) {
        _clockSec = playerSec;
      } else {
        // Gentle pull towards authoritative media position so animations never stutter
        _clockSec += (playerSec - _clockSec) * 0.25;
      }
      _lastSyncedPlayerSec = playerSec;
    }

    if (playing && dtSec > 0 && dtSec < 0.25) {
      final rate = state.rate > 0 ? state.rate : 1.0;
      _clockSec += dtSec * rate;
    }

    // Repaint ONLY the CustomPaint layer when playhead moved (0 widget rebuilds; 0 repaints while paused).
    if ((_clockSec - _clockNotifier.value).abs() > 1e-4) {
      _clockNotifier.value = _clockSec;
    }
  }

  @override
  void dispose() {
    _ticker.dispose();
    _painterCache.clear();
    _clockNotifier.dispose();
    super.dispose();
  }

  double get _effectiveFontSize {
    final base = widget.fontSize.clamp(kDanmakuMinFontSize, kDanmakuMaxFontSize);
    return widget.compact ? (base * 0.65).clamp(13.0, 22.0) : base;
  }

  double get _effectiveSpeed => widget.speed.clamp(kDanmakuMinSpeed, kDanmakuMaxSpeed);

  static const _emojiMap = <String, String>{
    '[笑哭]': '😂',
    '[赞]': '👍',
    '[强]': '👍',
    '[捂脸]': '🤦',
    '[大哭]': '😭',
    '[泪奔]': '😭',
    '[流泪]': '😢',
    '[比心]': '🫶',
    '[爱心]': '❤️',
    '[狗头]': '🐶',
    '[玫瑰]': '🌹',
    '[色]': '😍',
    '[爱慕]': '🥰',
    '[呲牙]': '😁',
    '[偷笑]': '🤭',
    '[发怒]': '😠',
    '[惊呆]': '😲',
    '[惊讶]': '😮',
    '[鼓掌]': '👏',
    '[思考]': '🤔',
    '[好的]': '👌',
    '[灵机一动]': '💡',
    '[看]': '👀',
    '[吃瓜]': '🍉',
    '[打call]': '📣',
  };

  static String _formatDanmakuText(String raw) {
    var s = raw.replaceAll(RegExp(r'[\r\n]+'), ' ').trim();
    if (s.contains('[')) {
      s = s.replaceAllMapped(RegExp(r'\[[^\]]{1,6}\]'), (m) => _emojiMap[m.group(0)] ?? m.group(0)!);
    }
    return s;
  }

  void _ensureSchedule(double width, double height) {
    final fontSize = _effectiveFontSize;
    final speedMult = _effectiveSpeed;
    if (identical(_scheduledForItems, widget.items) &&
        _scheduledItemCount == widget.items.length &&
        (_scheduledWidth - width).abs() < 4.0 &&
        (_scheduledHeight - height).abs() < 4.0 &&
        (_scheduledFontSize - fontSize).abs() < 0.2 &&
        (_scheduledSpeed - speedMult).abs() < 0.01 &&
        _scheduledFontPreset == widget.fontPreset) {
      return;
    }

    _scheduledForItems = widget.items;
    _scheduledItemCount = widget.items.length;
    _scheduledWidth = width;
    _scheduledHeight = height;
    _scheduledFontSize = fontSize;
    _scheduledSpeed = speedMult;
    _scheduledFontPreset = widget.fontPreset;
    _painterCache.clear();

    if (widget.items.isEmpty || width < 80 || height < 24) {
      _scheduled = const [];
      _maxScheduledDuration = 18.0;
      return;
    }

    final laneHeight = (fontSize * 1.44).ceilToDouble();
    final maxLanes = (height / laneHeight).floor().clamp(1, widget.compact ? 4 : 24);

    // Copy & sort chronologically so lane scheduler is deterministic and never flickers
    final sorted = List<DanmakuItem>.from(widget.items)
      ..sort((a, b) => a.time.compareTo(b.time));

    final fontFamily = IdjFonts.primarySans(widget.fontPreset);
    final fallbacks = IdjFonts.sansFallback(widget.fontPreset);

    // Scroll speed scales comfortably with viewport width (including 2K/4K/TV monitors) and user speed multiplier
    final baseSpeed = (widget.compact
            ? (width / 3.8).clamp(88.0, 145.0)
            : (width / 7.4).clamp(115.0, 260.0)) *
        speedMult;
    final horizontalGap = widget.compact ? 22.0 : (fontSize * 1.8).clamp(32.0, 72.0);

    final laneTailClearAt = List<double>.filled(maxLanes, -9999.0);
    final laneExitAt = List<double>.filled(maxLanes, -9999.0);
    final pinnedClearAt = List<double>.filled(maxLanes, -9999.0);

    final out = <_ScheduledDanmaku>[];
    var maxDur = 12.0;
    final measurer = TextPainter(textDirection: ui.TextDirection.ltr, maxLines: 1);

    for (final dm in sorted) {
      final cleanText = _formatDanmakuText(dm.text);
      if (cleanText.isEmpty) continue;
      final isHot = dm.likes >= 50;
      final style = TextStyle(
        fontSize: fontSize,
        fontWeight: isHot ? FontWeight.w800 : FontWeight.w700,
        fontFamily: fontFamily,
        fontFamilyFallback: fallbacks,
        height: 1.15,
      );
      measurer.text = TextSpan(text: cleanText, style: style);
      measurer.layout();
      final tw = measurer.width;
      final color = _resolveColor(dm.color, isHot);

      if (dm.mode == 'top' || dm.mode == 'bottom') {
        // Fixed centered danmaku (non-overlapping top slots)
        int chosen = -1;
        for (int l = 0; l < maxLanes; l++) {
          if (dm.time >= pinnedClearAt[l]) {
            chosen = l;
            break;
          }
        }
        if (chosen == -1) continue;
        final dur = (3.8 / speedMult).clamp(1.8, 7.5);
        if (dur > maxDur) maxDur = dur;
        pinnedClearAt[chosen] = dm.time + dur + 0.15;
        out.add(_ScheduledDanmaku(
          text: cleanText,
          color: color,
          isHot: isHot,
          time: dm.time,
          duration: dur,
          lane: chosen,
          topY: chosen * laneHeight + 2.0,
          textWidth: tw,
          speed: 0.0,
          pinned: true,
        ));
        continue;
      }

      // Slightly boost speed for long comments so they don't linger endlessly
      final lenBoost = 1.0 + (tw / width).clamp(0.0, 0.5) * 0.42;
      final speed = baseSpeed * lenBoost;
      final totalDist = width + tw + 16.0;
      final dur = totalDist / speed;
      if (dur > maxDur) maxDur = dur;
      final timeToEnterFully = (tw + horizontalGap) / speed;
      final timeToReachLeftEdge = width / speed;

      int chosen = -1;
      for (int l = 0; l < maxLanes; l++) {
        // Condition 1: previous comment's tail has fully entered viewport + margin
        // Condition 2: this comment won't overtake previous comment before previous exits left edge
        if (dm.time >= laneTailClearAt[l] && (dm.time + timeToReachLeftEdge) >= laneExitAt[l]) {
          chosen = l;
          break;
        }
      }
      if (chosen == -1) {
        // All lanes busy at this timestamp — drop cleanly instead of overlapping / flying wildly!
        continue;
      }

      laneTailClearAt[chosen] = dm.time + timeToEnterFully;
      laneExitAt[chosen] = dm.time + dur;
      out.add(_ScheduledDanmaku(
        text: cleanText,
        color: color,
        isHot: isHot,
        time: dm.time,
        duration: dur,
        lane: chosen,
        topY: chosen * laneHeight + 2.0,
        textWidth: tw,
        speed: speed,
        pinned: false,
      ));
    }

    measurer.dispose();
    _scheduled = out;
    _maxScheduledDuration = maxDur;
  }

  static Color _resolveColor(String hex, bool isHot) {
    final cleaned = hex.trim().replaceFirst('#', '');
    if (cleaned.length == 6) {
      final parsed = int.tryParse(cleaned, radix: 16);
      if (parsed != null) {
        final col = Color(0xFF000000 | parsed);
        if (col == Colors.white && isHot) {
          return const Color(0xFFFFF3B0);
        }
        return col;
      }
    }
    return isHot ? const Color(0xFFFFF3B0) : Colors.white;
  }

  @override
  Widget build(BuildContext context) {
    return IgnorePointer(
      child: LayoutBuilder(
        builder: (_, box) {
          final w = box.maxWidth;
          final h = box.maxHeight;
          _ensureSchedule(w, h);
          return ClipRect(
            child: Opacity(
              opacity: widget.opacity.clamp(0.15, 1.0),
              child: RepaintBoundary(
                child: CustomPaint(
                  size: Size(w, h),
                  painter: _DanmakuPainter(
                    clock: _clockNotifier,
                    entries: _scheduled,
                    maxDuration: _maxScheduledDuration,
                    painterCache: _painterCache,
                    fontSize: _effectiveFontSize,
                    fontFamily: IdjFonts.primarySans(widget.fontPreset),
                    fontFallback: IdjFonts.sansFallback(widget.fontPreset),
                    compact: widget.compact,
                  ),
                ),
              ),
            ),
          );
        },
      ),
    );
  }
}

class _CachedDanmakuPainters {
  final TextPainter stroke;
  final TextPainter fill;

  const _CachedDanmakuPainters(this.stroke, this.fill);

  void dispose() {
    stroke.dispose();
    fill.dispose();
  }
}

class _DanmakuPainterCache {
  static const int _maxEntries = 160;
  final LinkedHashMap<int, _CachedDanmakuPainters> _map = LinkedHashMap<int, _CachedDanmakuPainters>();

  _CachedDanmakuPainters getOrBuild({
    required int index,
    required _ScheduledDanmaku entry,
    required double fontSize,
    required String fontFamily,
    required List<String> fontFallback,
    required Paint strokePaint,
  }) {
    final existing = _map.remove(index);
    if (existing != null) {
      _map[index] = existing;
      return existing;
    }

    final weight = entry.isHot ? FontWeight.w800 : FontWeight.w700;
    final stroke = TextPainter(
      textDirection: ui.TextDirection.ltr,
      maxLines: 1,
      text: TextSpan(
        text: entry.text,
        style: TextStyle(
          fontSize: fontSize,
          fontWeight: weight,
          fontFamily: fontFamily,
          fontFamilyFallback: fontFallback,
          height: 1.15,
          foreground: strokePaint,
        ),
      ),
    )..layout();

    final fill = TextPainter(
      textDirection: ui.TextDirection.ltr,
      maxLines: 1,
      text: TextSpan(
        text: entry.text,
        style: TextStyle(
          fontSize: fontSize,
          fontWeight: weight,
          fontFamily: fontFamily,
          fontFamilyFallback: fontFallback,
          height: 1.15,
          color: entry.color,
        ),
      ),
    )..layout();

    final pair = _CachedDanmakuPainters(stroke, fill);
    if (_map.length >= _maxEntries) {
      final oldestKey = _map.keys.first;
      _map.remove(oldestKey)?.dispose();
    }
    _map[index] = pair;
    return pair;
  }

  void clear() {
    for (final v in _map.values) {
      v.dispose();
    }
    _map.clear();
  }
}

class _ScheduledDanmaku {
  final String text;
  final Color color;
  final bool isHot;
  final double time;
  final double duration;
  final int lane;
  final double topY;
  final double textWidth;
  final double speed;
  final bool pinned;

  const _ScheduledDanmaku({
    required this.text,
    required this.color,
    required this.isHot,
    required this.time,
    required this.duration,
    required this.lane,
    required this.topY,
    required this.textWidth,
    required this.speed,
    required this.pinned,
  });
}

class _DanmakuPainter extends CustomPainter {
  final ValueNotifier<double> clock;
  final List<_ScheduledDanmaku> entries;
  final double maxDuration;
  final _DanmakuPainterCache painterCache;
  final double fontSize;
  final String fontFamily;
  final List<String> fontFallback;
  final bool compact;

  _DanmakuPainter({
    required this.clock,
    required this.entries,
    required this.maxDuration,
    required this.painterCache,
    required this.fontSize,
    required this.fontFamily,
    required this.fontFallback,
    required this.compact,
  }) : super(repaint: clock);

  @override
  void paint(Canvas canvas, Size size) {
    if (entries.isEmpty || size.width <= 0 || size.height <= 0) return;

    final nowSec = clock.value;
    // Binary search for first entry that could still be alive using actual max scheduled duration
    int lo = 0;
    int hi = entries.length;
    final cutoff = nowSec - (maxDuration + 1.0);
    while (lo < hi) {
      final mid = (lo + hi) >> 1;
      if (entries[mid].time < cutoff) {
        lo = mid + 1;
      } else {
        hi = mid;
      }
    }

    final strokePaint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = compact ? (fontSize * 0.14).clamp(2.2, 3.4) : (fontSize * 0.14).clamp(2.6, 5.2)
      ..strokeJoin = StrokeJoin.round
      ..color = const Color(0xE0000000);

    for (int i = lo; i < entries.length; i++) {
      final e = entries[i];
      if (e.time > nowSec) break;
      final elapsed = nowSec - e.time;
      if (elapsed < 0 || elapsed > e.duration) continue;

      final double x;
      if (e.pinned) {
        x = ((size.width - e.textWidth) * 0.5).clamp(8.0, size.width);
      } else {
        // Pure unclamped linear travel from right edge (+width) off the left edge (-textWidth)!
        x = size.width - elapsed * e.speed;
        if (x + e.textWidth < -2.0 || x > size.width + 2.0) continue;
      }

      if (e.topY + fontSize * 1.3 > size.height) continue;

      final cached = painterCache.getOrBuild(
        index: i,
        entry: e,
        fontSize: fontSize,
        fontFamily: fontFamily,
        fontFallback: fontFallback,
        strokePaint: strokePaint,
      );
      final pos = Offset(x, e.topY);
      cached.stroke.paint(canvas, pos);
      cached.fill.paint(canvas, pos);
    }
  }

  @override
  bool shouldRepaint(covariant _DanmakuPainter oldDelegate) =>
      !identical(oldDelegate.entries, entries) ||
      oldDelegate.fontSize != fontSize ||
      oldDelegate.fontFamily != fontFamily ||
      oldDelegate.maxDuration != maxDuration;
}
