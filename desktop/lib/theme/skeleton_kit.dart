import 'package:material_ui/material_ui.dart';
import 'doodle_kit.dart';
import 'idj_theme.dart';

/// Shared synchronized shimmer driver for Obsidian Doodle / Daylight Paper skeletons.
/// Wrap any skeleton subtree in [YMShimmerScope] so all bones sweep in unison on one vsync controller.
class YMShimmerScope extends StatefulWidget {
  final Widget child;
  const YMShimmerScope({super.key, required this.child});

  @override
  State<YMShimmerScope> createState() => _YMShimmerScopeState();
}

class _YMShimmerScopeState extends State<YMShimmerScope>
    with SingleTickerProviderStateMixin {
  late final AnimationController _ctrl;

  @override
  void initState() {
    super.initState();
    _ctrl = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 1450),
    )..repeat();
  }

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final c = context.idj;
    final dark = c.dark;
    final base = dark ? const Color(0xFF17171D) : const Color(0xFFE7E5DD);
    final highlight = dark ? const Color(0xFF282934) : const Color(0xFFF5F4EE);
    final tint = dark
        ? c.accent.withValues(alpha: 0.08)
        : c.accent.withValues(alpha: 0.07);

    return AnimatedBuilder(
      animation: _ctrl,
      child: widget.child,
      builder: (_, child) {
        final slide = -1.3 + (_ctrl.value * 2.6);
        return ShaderMask(
          blendMode: BlendMode.srcATop,
          shaderCallback: (bounds) => LinearGradient(
            begin: Alignment(slide - 0.55, -0.35),
            end: Alignment(slide + 0.55, 0.35),
            colors: [
              base.withValues(alpha: 0.0),
              highlight.withValues(alpha: dark ? 0.65 : 0.85),
              tint,
              base.withValues(alpha: 0.0),
            ],
            stops: const [0.0, 0.44, 0.56, 1.0],
          ).createShader(bounds),
          child: child,
        );
      },
    );
  }
}

/// Rounded skeleton bone styled to match Obsidian Doodle surfaces.
class YMSkeletonBox extends StatelessWidget {
  final double? width;
  final double? height;
  final double radius;
  final bool subtleBorder;

  const YMSkeletonBox({
    super.key,
    this.width,
    this.height,
    this.radius = 12,
    this.subtleBorder = false,
  });

  @override
  Widget build(BuildContext context) {
    final c = context.idj;
    final fill = c.dark ? const Color(0xFF16161C) : const Color(0xFFE5E3DB);
    return Container(
      width: width,
      height: height,
      decoration: BoxDecoration(
        color: fill,
        borderRadius: BorderRadius.circular(radius),
        border: subtleBorder
            ? Border.all(
                color: c.text.withValues(alpha: c.dark ? 0.06 : 0.08),
                width: 0.8,
              )
            : null,
      ),
    );
  }
}

/// Circular skeleton bone for avatars, vinyl covers, and icon clusters.
class YMSkeletonCircle extends StatelessWidget {
  final double size;
  const YMSkeletonCircle({super.key, required this.size});

  @override
  Widget build(BuildContext context) {
    final c = context.idj;
    final fill = c.dark ? const Color(0xFF16161C) : const Color(0xFFE5E3DB);
    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(color: fill, shape: BoxShape.circle),
    );
  }
}

// ==================== 1. App Boot & Home Feed Skeleton ====================

class YMBootHomeSkeleton extends StatelessWidget {
  const YMBootHomeSkeleton({super.key});

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (_, box) {
        final cols = box.maxWidth >= 1400
            ? 7
            : box.maxWidth >= 1150
                ? 6
                : box.maxWidth >= 880
                    ? 5
                    : 4;
        return YMShimmerScope(
          child: SingleChildScrollView(
            physics: const NeverScrollableScrollPhysics(),
            padding: const EdgeInsets.fromLTRB(92, 62, 32, 40),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                // Source pill row
                const Row(
                  children: [
                    YMSkeletonBox(width: 92, height: 34, radius: 999),
                    SizedBox(width: 10),
                    YMSkeletonBox(width: 92, height: 34, radius: 999),
                    SizedBox(width: 10),
                    YMSkeletonBox(width: 78, height: 34, radius: 999),
                  ],
                ),
                const SizedBox(height: 18),
                // Hero banner skeleton
                const YMSkeletonBox(height: 290, radius: 22, subtleBorder: true),
                const SizedBox(height: 20),
                // Category pill row
                const Wrap(
                  spacing: 10,
                  runSpacing: 8,
                  children: [
                    YMSkeletonBox(width: 74, height: 30, radius: 999),
                    YMSkeletonBox(width: 68, height: 30, radius: 999),
                    YMSkeletonBox(width: 82, height: 30, radius: 999),
                    YMSkeletonBox(width: 76, height: 30, radius: 999),
                    YMSkeletonBox(width: 64, height: 30, radius: 999),
                    YMSkeletonBox(width: 72, height: 30, radius: 999),
                  ],
                ),
                const SizedBox(height: 22),
                const YMSkeletonBox(width: 132, height: 22, radius: 8),
                const SizedBox(height: 14),
                _PosterGridBones(columns: cols, count: cols * 2, aspectRatio: 0.57),
              ],
            ),
          ),
        );
      },
    );
  }
}

/// Responsive 2:3 poster grid skeleton for Home, Discover Rank, and Filter tabs.
class YMPosterGridSkeleton extends StatelessWidget {
  final int columns;
  final int count;
  final double aspectRatio;
  final EdgeInsetsGeometry padding;

  const YMPosterGridSkeleton({
    super.key,
    required this.columns,
    this.count = 12,
    this.aspectRatio = 0.57,
    this.padding = EdgeInsets.zero,
  });

  @override
  Widget build(BuildContext context) {
    return YMShimmerScope(
      child: Padding(
        padding: padding,
        child: _PosterGridBones(
          columns: columns,
          count: count,
          aspectRatio: aspectRatio,
        ),
      ),
    );
  }
}

class _PosterGridBones extends StatelessWidget {
  final int columns;
  final int count;
  final double aspectRatio;
  const _PosterGridBones({
    required this.columns,
    required this.count,
    required this.aspectRatio,
  });

  @override
  Widget build(BuildContext context) {
    return GridView.builder(
      shrinkWrap: true,
      physics: const NeverScrollableScrollPhysics(),
      itemCount: count,
      gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
        crossAxisCount: columns,
        crossAxisSpacing: 16,
        mainAxisSpacing: 22,
        childAspectRatio: aspectRatio,
      ),
      itemBuilder: (_, idx) => Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Expanded(
            child: YMSkeletonBox(radius: 14, subtleBorder: true),
          ),
          const SizedBox(height: 9),
          FractionallySizedBox(
            widthFactor: idx.isEven ? 0.84 : 0.72,
            child: const YMSkeletonBox(height: 13, radius: 6),
          ),
          const SizedBox(height: 6),
          FractionallySizedBox(
            widthFactor: idx.isEven ? 0.52 : 0.60,
            child: const YMSkeletonBox(height: 10, radius: 5),
          ),
        ],
      ),
    );
  }
}

/// Compact shimmer pill strip used for pagination "load more" instead of a spinner.
class YMLoadMoreSkeletonPill extends StatelessWidget {
  final String label;
  const YMLoadMoreSkeletonPill({super.key, this.label = '正在加载更多…'});

  @override
  Widget build(BuildContext context) {
    final c = context.idj;
    return YMShimmerScope(
      child: Container(
        height: 36,
        padding: const EdgeInsets.symmetric(horizontal: 18),
        decoration: BoxDecoration(
          color: c.dark ? const Color(0xFF16161C) : const Color(0xFFE7E5DD),
          borderRadius: BorderRadius.circular(999),
          border: Border.all(color: c.hairline),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            YMCrayonWave(active: true, width: 18, height: 10),
            const SizedBox(width: 8),
            Text(
              label,
              style: TextStyle(color: c.secondary, fontSize: 12.5, fontWeight: FontWeight.w600),
            ),
          ],
        ),
      ),
    );
  }
}

// ==================== 2. Discover Filter Panel & Actor Rank Skeletons ====================

class YMFilterPanelSkeleton extends StatelessWidget {
  const YMFilterPanelSkeleton({super.key});

  @override
  Widget build(BuildContext context) {
    return YMShimmerScope(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: List.generate(4, (row) {
          return Padding(
            padding: const EdgeInsets.only(bottom: 9),
            child: Row(
              children: [
                const YMSkeletonBox(width: 44, height: 14, radius: 6),
                const SizedBox(width: 14),
                Expanded(
                  child: Wrap(
                    spacing: 8,
                    runSpacing: 6,
                    children: List.generate(7, (i) {
                      final w = 48.0 + ((row * 13 + i * 17) % 34);
                      return YMSkeletonBox(width: w, height: 26, radius: 999);
                    }),
                  ),
                ),
              ],
            ),
          );
        }),
      ),
    );
  }
}

class YMActorRankSkeleton extends StatelessWidget {
  const YMActorRankSkeleton({super.key});

  @override
  Widget build(BuildContext context) {
    return YMShimmerScope(
      child: Column(
        children: [
          // Top-3 staggered podium skeleton matching 206 / 228 / 194 heights
          Row(
            crossAxisAlignment: CrossAxisAlignment.end,
            children: const [
              Expanded(child: _PodiumBone(height: 206)),
              SizedBox(width: 16),
              Expanded(child: _PodiumBone(height: 228)),
              SizedBox(width: 16),
              Expanded(child: _PodiumBone(height: 194)),
            ],
          ),
          const SizedBox(height: 22),
          // 2-column ranked actor rows
          GridView.builder(
            shrinkWrap: true,
            physics: const NeverScrollableScrollPhysics(),
            itemCount: 8,
            gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
              crossAxisCount: 2,
              crossAxisSpacing: 24,
              mainAxisSpacing: 8,
              mainAxisExtent: 76,
            ),
            itemBuilder: (_, _) => const Row(
              children: [
                YMSkeletonBox(width: 24, height: 16, radius: 6),
                SizedBox(width: 12),
                YMSkeletonCircle(size: 50),
                SizedBox(width: 14),
                Expanded(
                  child: Column(
                    mainAxisAlignment: MainAxisAlignment.center,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      YMSkeletonBox(width: 110, height: 14, radius: 6),
                      SizedBox(height: 7),
                      YMSkeletonBox(width: 170, height: 10, radius: 5),
                    ],
                  ),
                ),
                YMSkeletonBox(width: 58, height: 22, radius: 999),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _PodiumBone extends StatelessWidget {
  final double height;
  const _PodiumBone({required this.height});

  @override
  Widget build(BuildContext context) {
    return Container(
      height: height,
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 18),
      decoration: BoxDecoration(
        color: context.idj.dark ? const Color(0xFF131318) : const Color(0xFFEBE9E2),
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: context.idj.hairline),
      ),
      child: const Column(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          YMSkeletonCircle(size: 64),
          SizedBox(height: 12),
          YMSkeletonBox(width: 90, height: 15, radius: 6),
          SizedBox(height: 8),
          YMSkeletonBox(width: 130, height: 11, radius: 5),
          SizedBox(height: 10),
          YMSkeletonBox(width: 72, height: 20, radius: 999),
        ],
      ),
    );
  }
}

// ==================== 3. Drama Detail, Actor Profile & QR Skeletons ====================

class YMDetailBodySkeleton extends StatelessWidget {
  const YMDetailBodySkeleton({super.key});

  @override
  Widget build(BuildContext context) {
    return YMShimmerScope(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const SizedBox(height: 18),
          // Synopsis bones
          const YMSkeletonBox(width: double.infinity, height: 13, radius: 6),
          const SizedBox(height: 8),
          const YMSkeletonBox(width: double.infinity, height: 13, radius: 6),
          const SizedBox(height: 8),
          const FractionallySizedBox(widthFactor: 0.62, child: YMSkeletonBox(height: 13, radius: 6)),
          const SizedBox(height: 24),
          // Cast avatar row bones
          const YMSkeletonBox(width: 96, height: 18, radius: 6),
          const SizedBox(height: 12),
          SizedBox(
            height: 86,
            child: ListView.separated(
              scrollDirection: Axis.horizontal,
              physics: const NeverScrollableScrollPhysics(),
              itemCount: 6,
              separatorBuilder: (_, _) => const SizedBox(width: 16),
              itemBuilder: (_, _) => const Column(
                children: [
                  YMSkeletonCircle(size: 56),
                  SizedBox(height: 8),
                  YMSkeletonBox(width: 48, height: 10, radius: 5),
                ],
              ),
            ),
          ),
          const SizedBox(height: 22),
          // Episode matrix bones
          const YMSkeletonBox(width: 118, height: 18, radius: 6),
          const SizedBox(height: 12),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: List.generate(
              20,
              (_) => const YMSkeletonBox(width: 72, height: 36, radius: 10, subtleBorder: true),
            ),
          ),
        ],
      ),
    );
  }
}

class YMActorBioSkeleton extends StatelessWidget {
  const YMActorBioSkeleton({super.key});

  @override
  Widget build(BuildContext context) {
    return const YMShimmerScope(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(height: 10),
          YMSkeletonBox(width: 420, height: 13, radius: 6),
          SizedBox(height: 8),
          YMSkeletonBox(width: 310, height: 13, radius: 6),
        ],
      ),
    );
  }
}

class YMQrCodeSkeleton extends StatelessWidget {
  const YMQrCodeSkeleton({super.key});

  @override
  Widget build(BuildContext context) {
    return YMShimmerScope(
      child: SizedBox(
        width: 180,
        height: 180,
        child: Stack(
          children: [
            // 3 classic QR finder squares
            Positioned(top: 4, left: 4, child: _qrFinder()),
            Positioned(top: 4, right: 4, child: _qrFinder()),
            Positioned(bottom: 4, left: 4, child: _qrFinder()),
            // Center data module matrix
            Center(
              child: Wrap(
                spacing: 8,
                runSpacing: 8,
                children: List.generate(
                  9,
                  (i) => Container(
                    width: 14,
                    height: 14,
                    decoration: BoxDecoration(
                      color: i.isEven ? const Color(0xFFD6D4CC) : const Color(0xFFE7E5DD),
                      borderRadius: BorderRadius.circular(3),
                    ),
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _qrFinder() {
    return Container(
      width: 44,
      height: 44,
      padding: const EdgeInsets.all(7),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: const Color(0xFFD0CEC6), width: 4),
      ),
      child: Container(
        decoration: BoxDecoration(
          color: const Color(0xFFD0CEC6),
          borderRadius: BorderRadius.circular(3),
        ),
      ),
    );
  }
}

// ==================== 4. Music Hub Skeletons (Discover / Charts / Tracks) ====================

class YMMusicDiscoverSkeleton extends StatelessWidget {
  final int columns;
  const YMMusicDiscoverSkeleton({super.key, this.columns = 6});

  @override
  Widget build(BuildContext context) {
    return YMShimmerScope(
      child: SingleChildScrollView(
        physics: const NeverScrollableScrollPhysics(),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            // Top 3 Hero cards matching 34:32:34 Daily Rec + Personal FM + Ticket Stub
            const Row(
              children: [
                Expanded(flex: 34, child: YMSkeletonBox(height: 156, radius: 18, subtleBorder: true)),
                SizedBox(width: 14),
                Expanded(flex: 32, child: YMSkeletonBox(height: 156, radius: 18, subtleBorder: true)),
                SizedBox(width: 14),
                Expanded(flex: 34, child: YMSkeletonBox(height: 156, radius: 18, subtleBorder: true)),
              ],
            ),
            const SizedBox(height: 24),
            const YMSkeletonBox(width: 120, height: 20, radius: 6),
            const SizedBox(height: 14),
            GridView.builder(
              shrinkWrap: true,
              physics: const NeverScrollableScrollPhysics(),
              itemCount: columns * 2,
              gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                crossAxisCount: columns,
                crossAxisSpacing: 16,
                mainAxisSpacing: 18,
                childAspectRatio: 0.78,
              ),
              itemBuilder: (_, idx) => Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const AspectRatio(
                    aspectRatio: 1,
                    child: YMSkeletonBox(radius: 14, subtleBorder: true),
                  ),
                  const SizedBox(height: 8),
                  FractionallySizedBox(
                    widthFactor: idx.isEven ? 0.85 : 0.70,
                    child: const YMSkeletonBox(height: 12, radius: 5),
                  ),
                  const SizedBox(height: 5),
                  const FractionallySizedBox(
                    widthFactor: 0.50,
                    child: YMSkeletonBox(height: 10, radius: 5),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class YMMusicChartsSkeleton extends StatelessWidget {
  const YMMusicChartsSkeleton({super.key});

  @override
  Widget build(BuildContext context) {
    return YMShimmerScope(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Row(
            children: [
              YMSkeletonBox(width: 68, height: 30, radius: 999),
              SizedBox(width: 8),
              YMSkeletonBox(width: 78, height: 30, radius: 999),
              SizedBox(width: 8),
              YMSkeletonBox(width: 86, height: 30, radius: 999),
              SizedBox(width: 8),
              YMSkeletonBox(width: 74, height: 30, radius: 999),
            ],
          ),
          const SizedBox(height: 16),
          Expanded(
            child: GridView.builder(
              physics: const NeverScrollableScrollPhysics(),
              itemCount: 6,
              gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
                crossAxisCount: 3,
                crossAxisSpacing: 16,
                mainAxisSpacing: 16,
                mainAxisExtent: 148,
              ),
              itemBuilder: (_, _) => Container(
                padding: const EdgeInsets.all(14),
                decoration: BoxDecoration(
                  color: context.idj.dark ? const Color(0xFF121217) : const Color(0xFFECEAE3),
                  borderRadius: BorderRadius.circular(18),
                  border: Border.all(color: context.idj.hairline),
                ),
                child: const Row(
                  children: [
                    YMSkeletonBox(width: 112, height: 112, radius: 14),
                    SizedBox(width: 14),
                    Expanded(
                      child: Column(
                        mainAxisAlignment: MainAxisAlignment.center,
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          YMSkeletonBox(width: 110, height: 15, radius: 6),
                          SizedBox(height: 12),
                          YMSkeletonBox(width: double.infinity, height: 11, radius: 5),
                          SizedBox(height: 8),
                          YMSkeletonBox(width: 140, height: 11, radius: 5),
                          SizedBox(height: 8),
                          YMSkeletonBox(width: 120, height: 11, radius: 5),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class YMMusicTrackListSkeleton extends StatelessWidget {
  final int count;
  const YMMusicTrackListSkeleton({super.key, this.count = 8});

  @override
  Widget build(BuildContext context) {
    return YMShimmerScope(
      child: ListView.separated(
        physics: const NeverScrollableScrollPhysics(),
        itemCount: count,
        separatorBuilder: (_, _) => const SizedBox(height: 10),
        itemBuilder: (_, idx) => Padding(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
          child: Row(
            children: [
              const YMSkeletonBox(width: 24, height: 14, radius: 5),
              const SizedBox(width: 14),
              const YMSkeletonBox(width: 42, height: 42, radius: 10),
              const SizedBox(width: 14),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    FractionallySizedBox(
                      widthFactor: idx.isEven ? 0.42 : 0.34,
                      child: const YMSkeletonBox(height: 13, radius: 6),
                    ),
                    const SizedBox(height: 7),
                    FractionallySizedBox(
                      widthFactor: idx.isEven ? 0.26 : 0.30,
                      child: const YMSkeletonBox(height: 10, radius: 5),
                    ),
                  ],
                ),
              ),
              const YMSkeletonBox(width: 52, height: 22, radius: 999),
            ],
          ),
        ),
      ),
    );
  }
}

// ==================== 5. Command Palette, Comic Reader & Video Buffering ====================

class YMSearchPaletteSkeleton extends StatelessWidget {
  final int count;
  const YMSearchPaletteSkeleton({super.key, this.count = 5});

  @override
  Widget build(BuildContext context) {
    return YMShimmerScope(
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 8),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: List.generate(
            count,
            (i) => Padding(
              padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 7),
              child: Row(
                children: [
                  const YMSkeletonBox(width: 34, height: 46, radius: 7),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        FractionallySizedBox(
                          widthFactor: i.isEven ? 0.55 : 0.42,
                          child: const YMSkeletonBox(height: 13, radius: 6),
                        ),
                        const SizedBox(height: 7),
                        FractionallySizedBox(
                          widthFactor: 0.32,
                          child: const YMSkeletonBox(height: 10, radius: 5),
                        ),
                      ],
                    ),
                  ),
                  const YMSkeletonBox(width: 54, height: 22, radius: 999),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class YMComicPagesSkeleton extends StatelessWidget {
  final bool dualPage;
  const YMComicPagesSkeleton({super.key, this.dualPage = true});

  @override
  Widget build(BuildContext context) {
    return YMShimmerScope(
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 960),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              const Expanded(
                child: AspectRatio(
                  aspectRatio: 0.70,
                  child: YMSkeletonBox(radius: 14, subtleBorder: true),
                ),
              ),
              if (dualPage) ...[
                const SizedBox(width: 12),
                const Expanded(
                  child: AspectRatio(
                    aspectRatio: 0.70,
                    child: YMSkeletonBox(radius: 14, subtleBorder: true),
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

/// Sleek Obsidian Doodle video buffering badge (replaces bare Material CircularProgressIndicator).
class YMVideoBufferingBadge extends StatelessWidget {
  final bool compact;
  const YMVideoBufferingBadge({super.key, this.compact = false});

  @override
  Widget build(BuildContext context) {
    final c = context.idj;
    return Container(
      padding: EdgeInsets.symmetric(
        horizontal: compact ? 14 : 18,
        vertical: compact ? 9 : 11,
      ),
      decoration: BoxDecoration(
        color: Colors.black.withValues(alpha: 0.72),
        borderRadius: BorderRadius.circular(999),
        border: Border.all(color: c.accent.withValues(alpha: 0.42), width: 1),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          YMCrayonWave(active: true, width: compact ? 20 : 24, height: compact ? 11 : 13),
          const SizedBox(width: 9),
          Text(
            compact ? '缓冲中…' : '正在解析并缓冲视频流…',
            style: TextStyle(
              color: Colors.white.withValues(alpha: 0.92),
              fontSize: compact ? 12 : 13,
              fontWeight: FontWeight.w700,
            ),
          ),
        ],
      ),
    );
  }
}
