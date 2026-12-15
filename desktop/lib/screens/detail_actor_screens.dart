import 'dart:async';
import 'dart:convert';
import 'dart:ui';

import 'package:material_ui/material_ui.dart';
import 'package:media_kit/media_kit.dart';
import 'package:media_kit_video/media_kit_video.dart';
import 'package:qr_flutter/qr_flutter.dart';

import '../core/app_controller.dart';
import '../core/models.dart';
import '../core/search_grouper.dart';
import '../theme/doodle_kit.dart';
import '../theme/idj_theme.dart';
import '../theme/motion_kit.dart';
import '../theme/skeleton_kit.dart';
import '../widgets/desktop_chrome.dart';

part 'detail/drama_detail_screen.dart';
part 'detail/actor_and_dialogs.dart';

/// Shared frameless 2:3 Obsidian Doodle Poster Card (zero box borders, optional top-left rank badge).
class MediaPosterCard extends StatefulWidget {
  final MediaItem item;
  final int? rank;
  final VoidCallback onTap;

  const MediaPosterCard({super.key, required this.item, this.rank, required this.onTap});

  @override
  State<MediaPosterCard> createState() => _MediaPosterCardState();
}

class _MediaPosterCardState extends State<MediaPosterCard> {
  bool _hovered = false;

  Color _rankColor(int r, IdjColors c) => switch (r) {
    1 => const Color(0xFFFFD166),
    2 => const Color(0xFFD0D5DD),
    3 => const Color(0xFFE08E5A),
    _ => c.text.withValues(alpha: 0.85),
  };

  @override
  Widget build(BuildContext context) {
    final c = context.idj;
    final it = widget.item;
    final meta = it.displayMeta;
    final reduced = IdjMotion.isReducedMotion(context);
    final hoverScale = (!reduced && _hovered) ? 1.03 : 1.0;
    return MouseRegion(
      cursor: SystemMouseCursors.click,
      onEnter: (_) => setState(() => _hovered = true),
      onExit: (_) => setState(() => _hovered = false),
      child: GestureDetector(
        onTap: () {
          IdjMotionOrigin.captureDetail(context, borderRadius: 14.0, coverUrl: it.cover, title: it.title);
          widget.onTap();
        },
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Expanded(
              child: AnimatedContainer(
                duration: reduced ? Duration.zero : const Duration(milliseconds: 160),
                curve: IdjMotion.continuityCurve,
                transform: Matrix4.diagonal3Values(hoverScale, hoverScale, 1.0),
                transformAlignment: Alignment.center,
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(14),
                  boxShadow: _hovered
                      ? [BoxShadow(color: c.accent.withValues(alpha: 0.16), blurRadius: 20, offset: const Offset(0, 8))]
                      : null,
                ),
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(14),
                  child: Stack(
                    fit: StackFit.expand,
                    children: [
                      if (it.cover.isNotEmpty)
                        Image.network(
                          it.cover,
                          fit: BoxFit.cover,
                          errorBuilder: (_, _, _) => Container(
                            color: c.surface,
                            alignment: Alignment.center,
                            child: Icon(Icons.movie_outlined, color: c.tertiary, size: 28),
                          ),
                        )
                      else
                        Container(
                          color: c.surface,
                          alignment: Alignment.center,
                          child: Icon(Icons.movie_outlined, color: c.tertiary, size: 28),
                        ),
                      // Subtle bottom shadow for legibility of score/remarks
                      Positioned(
                        left: 0,
                        right: 0,
                        bottom: 0,
                        height: 46,
                        child: DecoratedBox(
                          decoration: BoxDecoration(
                            gradient: LinearGradient(
                              begin: Alignment.topCenter,
                              end: Alignment.bottomCenter,
                              colors: [Colors.transparent, Colors.black.withValues(alpha: 0.78)],
                            ),
                          ),
                        ),
                      ),
                      if (widget.rank != null)
                        Positioned(
                          top: 8,
                          left: 8,
                          child: Container(
                            padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2.5),
                            decoration: BoxDecoration(
                              color: Colors.black.withValues(alpha: 0.72),
                              borderRadius: BorderRadius.circular(8),
                              border: Border.all(color: _rankColor(widget.rank!, c).withValues(alpha: 0.65), width: 1),
                            ),
                            child: Text(
                              '#${widget.rank}',
                              style: TextStyle(
                                color: _rankColor(widget.rank!, c),
                                fontSize: 11.5,
                                fontWeight: FontWeight.w800,
                                fontFamily: IdjFonts.mono,
                                fontFamilyFallback: IdjFonts.monoFallback,
                              ),
                            ),
                          ),
                        ),
                      if (it.isNew)
                        Positioned(
                          top: 8,
                          right: 8,
                          child: Container(
                            padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                            decoration: BoxDecoration(color: c.accent, borderRadius: BorderRadius.circular(6)),
                            child: Text(
                              '新剧',
                              style: TextStyle(color: c.onAccent, fontSize: 10, fontWeight: FontWeight.w800),
                            ),
                          ),
                        ),
                      if (meta.isNotEmpty || (it.score != null && it.score!.isNotEmpty))
                        Positioned(
                          left: 8,
                          right: 8,
                          bottom: 7,
                          child: Row(
                            children: [
                              Expanded(
                                child: Text(
                                  meta,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: const TextStyle(
                                    color: Color(0xFFE6E6EC),
                                    fontSize: 11,
                                    fontWeight: FontWeight.w600,
                                  ),
                                ),
                              ),
                              if (it.score != null && it.score!.isNotEmpty) ...[
                                const SizedBox(width: 4),
                                Text(
                                  it.score!,
                                  style: TextStyle(
                                    color: c.accentWarm,
                                    fontSize: 11.5,
                                    fontWeight: FontWeight.w800,
                                    fontFamily: IdjFonts.mono,
                                    fontFamilyFallback: IdjFonts.monoFallback,
                                  ),
                                ),
                              ],
                            ],
                          ),
                        ),
                    ],
                  ),
                ),
              ),
            ),
            const SizedBox(height: 8),
            SizedBox(
              height: 36,
              child: Text(
                it.title,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  color: _hovered ? c.accent : c.text,
                  fontSize: 13,
                  height: 1.32,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
            if (it.tags.isNotEmpty)
              Padding(
                padding: const EdgeInsets.only(top: 2),
                child: Text(
                  it.tags.take(2).join(' · '),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(color: c.tertiary, fontSize: 11.5),
                ),
              ),
          ],
        ),
      ),
    );
  }
}
