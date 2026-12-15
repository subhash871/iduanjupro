part of '../player_screen.dart';

extension _PlayerScreenDrawerExt on _PlayerScreenState {
  // ==================== 4. Desktop Right Drawer (Grouped Episodes / Quality / Danmaku) ====================

  Widget _buildRightDrawer(IdjColors c, AppController ctrl) {
    return YMDockSurface(
      radius: 18,
      padding: const EdgeInsets.all(14),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(
            width: double.infinity,
            child: YMSegmentedTabs(
              labels: const ['选集', '画质', '弹幕'],
              selectedIndex: _drawerTab,
              onChanged: (i) => _rebuild(() => _drawerTab = i),
            ),
          ),
          const SizedBox(height: 14),
          Expanded(
            child: switch (_drawerTab) {
              0 => _buildEpisodesTab(c, ctrl),
              1 => _buildQualityTab(c, ctrl),
              _ => _buildDanmakuTab(c, ctrl),
            },
          ),
        ],
      ),
    );
  }

  Widget _buildEpisodesTab(IdjColors c, AppController ctrl) {
    final detail = ctrl.activeDetail;
    if (detail == null || detail.lines.isEmpty) {
      return Center(
        child: Text('暂无剧集列表', style: TextStyle(color: c.secondary, fontSize: 13)),
      );
    }
    final line = detail.lines[ctrl.activeLineIndex.clamp(0, detail.lines.length - 1)];
    final eps = line.episodes;
    final groupCount = (eps.length + _epGroupSize - 1) ~/ _epGroupSize;
    final safeGroup = groupCount == 0 ? 0 : _epGroupIndex.clamp(0, groupCount - 1);
    final startIdx = safeGroup * _epGroupSize;
    final endIdx = (startIdx + _epGroupSize).clamp(0, eps.length);

    return ListView(
      padding: const EdgeInsets.only(bottom: 16),
      children: [
        if (detail.lines.length > 1) ...[
          Wrap(
            spacing: 6,
            runSpacing: 6,
            children: List.generate(detail.lines.length, (i) {
              final on = i == ctrl.activeLineIndex;
              return YMControlSurface(
                radius: 999,
                focused: on,
                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
                onTap: () => ctrl.playEpisode(i, ctrl.activeEpisodeIndex),
                child: Text(detail.lines[i].name, style: TextStyle(color: on ? c.accent : c.secondary, fontSize: 12)),
              );
            }),
          ),
          const SizedBox(height: 12),
        ],
        Row(
          children: [
            Text('共 ${eps.length} 集', style: TextStyle(color: c.secondary, fontSize: 12.5)),
            const Spacer(),
            Text(
              '第 ${ctrl.activeEpisodeIndex + 1} 集',
              style: TextStyle(
                color: c.accent,
                fontSize: 12,
                fontWeight: FontWeight.w700,
                fontFamily: IdjFonts.mono,
                fontFamilyFallback: IdjFonts.monoFallback,
              ),
            ),
          ],
        ),
        if (groupCount > 1) ...[
          const SizedBox(height: 10),
          SizedBox(
            height: 30,
            child: ListView.separated(
              scrollDirection: Axis.horizontal,
              itemCount: groupCount,
              separatorBuilder: (_, _) => const SizedBox(width: 6),
              itemBuilder: (_, g) {
                final lo = g * _epGroupSize + 1;
                final hi = ((g + 1) * _epGroupSize).clamp(1, eps.length);
                final on = g == safeGroup;
                return YMControlSurface(
                  radius: 999,
                  focused: on,
                  padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                  onTap: () => _rebuild(() => _epGroupIndex = g),
                  child: Text(
                    '$lo-$hi',
                    style: TextStyle(
                      color: on ? c.accent : c.secondary,
                      fontSize: 11.5,
                      fontFamily: IdjFonts.mono,
                      fontFamilyFallback: IdjFonts.monoFallback,
                      fontWeight: on ? FontWeight.w700 : FontWeight.w500,
                    ),
                  ),
                );
              },
            ),
          ),
        ],
        const SizedBox(height: 12),
        GridView.builder(
          shrinkWrap: true,
          physics: const NeverScrollableScrollPhysics(),
          itemCount: endIdx - startIdx,
          gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
            crossAxisCount: 4,
            crossAxisSpacing: 8,
            mainAxisSpacing: 8,
            childAspectRatio: 1.55,
          ),
          itemBuilder: (_, offset) {
            final idx = startIdx + offset;
            final on = idx == ctrl.activeEpisodeIndex;
            final prebuffered = ctrl.prebufferedEpisodeKeys.contains('${detail.sid}:${ctrl.activeLineIndex}:$idx');
            return MouseRegion(
              cursor: SystemMouseCursors.click,
              child: GestureDetector(
                onTap: () => ctrl.playEpisode(ctrl.activeLineIndex, idx),
                child: Stack(
                  children: [
                    Container(
                      alignment: Alignment.center,
                      decoration: BoxDecoration(
                        color: on ? c.accent : Colors.white.withValues(alpha: 0.06),
                        borderRadius: BorderRadius.circular(10),
                      ),
                      child: Text(
                        '${idx + 1}',
                        style: IdjFonts.monoStyle(
                          color: on ? c.onAccent : c.text,
                          fontSize: 13,
                          fontWeight: on ? FontWeight.w800 : FontWeight.w500,
                        ),
                      ),
                    ),
                    if (prebuffered && !on)
                      Positioned(
                        top: 4,
                        right: 4,
                        child: Tooltip(
                          message: '已预缓冲，秒开切换',
                          child: Container(
                            width: 5,
                            height: 5,
                            decoration: BoxDecoration(color: c.accent.withValues(alpha: 0.8), shape: BoxShape.circle),
                          ),
                        ),
                      ),
                  ],
                ),
              ),
            );
          },
        ),
        const SizedBox(height: 18),
        Divider(color: c.hairline, height: 1),
        const SizedBox(height: 12),
        Text('当前解码与预缓冲', style: TextStyle(color: c.secondary, fontSize: 12)),
        const SizedBox(height: 6),
        Text(
          '${(ctrl.usingSoftwareFallback || !ctrl.settings.hardwareDecode) ? "libmpv 软件解码" : "libmpv 硬件解码 (auto-copy)"}\n'
          '切集预缓冲：${ctrl.settings.prebufferEpisodes > 0 ? "提前预载后 ${ctrl.settings.prebufferEpisodes} 集" : "已关闭"}\n'
          '本地代理端口 127.0.0.1:${ctrl.core?.proxyPort ?? 0}',
          style: IdjFonts.monoStyle(color: c.text, fontSize: 11.8, height: 1.65),
        ),
      ],
    );
  }

  Widget _buildQualityTab(IdjColors c, AppController ctrl) {
    final streams = ctrl.activePlayResult?.streams ?? const [];
    return ListView(
      children: [
        Text('清晰度切换', style: TextStyle(color: c.secondary, fontSize: 12.5)),
        const SizedBox(height: 10),
        if (streams.isEmpty)
          Text('默认单一清晰度', style: TextStyle(color: c.tertiary, fontSize: 13))
        else
          ...List.generate(streams.length, (i) {
            final s = streams[i];
            final on = i == ctrl.activeStreamIndex;
            return Padding(
              padding: const EdgeInsets.only(bottom: 8),
              child: YMControlSurface(
                radius: 12,
                focused: on,
                padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                onTap: () async {
                  await ctrl.selectStream(i);
                  if (mounted) _rebuild(() {});
                },
                child: Row(
                  children: [
                    Text(
                      s.name,
                      style: TextStyle(color: on ? c.accent : c.text, fontSize: 13.5, fontWeight: FontWeight.w600),
                    ),
                    const Spacer(),
                    Text(
                      s.format.toUpperCase(),
                      style: TextStyle(
                        color: c.secondary,
                        fontSize: 11.5,
                        fontFamily: IdjFonts.mono,
                        fontFamilyFallback: IdjFonts.monoFallback,
                      ),
                    ),
                  ],
                ),
              ),
            );
          }),
      ],
    );
  }

  Widget _buildDanmakuTab(IdjColors c, AppController ctrl) {
    final dmCount = ctrl.activePlayResult?.danmaku.length ?? 0;
    return ListView(
      children: [
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            Text('开启弹幕（防碰撞固定轨道）', style: TextStyle(color: c.text, fontSize: 13.5)),
            YMToggleSwitch(
              value: ctrl.settings.danmakuEnabled,
              onChanged: (v) => ctrl.updateSettings(ctrl.settings.copyWith(danmakuEnabled: v)),
            ),
          ],
        ),
        const SizedBox(height: 8),
        Text(dmCount > 0 ? '当前分集已载入 $dmCount 条弹幕' : '当前分集暂无弹幕数据', style: TextStyle(color: c.tertiary, fontSize: 12)),
        const SizedBox(height: 18),
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            Text('弹幕字号', style: TextStyle(color: c.secondary, fontSize: 12.5)),
            Text(
              '${ctrl.settings.danmakuFontSize.round()} px',
              style: IdjFonts.monoStyle(color: c.accent, fontSize: 12, fontWeight: FontWeight.w700),
            ),
          ],
        ),
        Slider(
          value: ctrl.settings.danmakuFontSize.clamp(kDanmakuMinFontSize, kDanmakuMaxFontSize),
          min: kDanmakuMinFontSize,
          max: kDanmakuMaxFontSize,
          divisions: 40,
          activeColor: c.accent,
          onChanged: (v) => ctrl.updateSettings(ctrl.settings.copyWith(danmakuFontSize: v.roundToDouble())),
        ),
        Wrap(
          spacing: 6,
          runSpacing: 6,
          children: kDanmakuFontPresets.map((p) {
            final on = (ctrl.settings.danmakuFontSize - p.size).abs() < 1.5;
            return YMControlSurface(
              radius: 999,
              height: 26,
              focused: on,
              padding: const EdgeInsets.symmetric(horizontal: 10),
              onTap: () => ctrl.updateSettings(ctrl.settings.copyWith(danmakuFontSize: p.size)),
              child: Center(
                child: Text(
                  '${p.label} ${p.size.round()}',
                  style: TextStyle(
                    color: on ? c.accent : c.secondary,
                    fontSize: 11.5,
                    fontWeight: on ? FontWeight.w700 : FontWeight.w500,
                  ),
                ),
              ),
            );
          }).toList(),
        ),
        const SizedBox(height: 14),
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            Text('弹幕速度', style: TextStyle(color: c.secondary, fontSize: 12.5)),
            Text(
              danmakuSpeedLabel(ctrl.settings.danmakuSpeed),
              style: IdjFonts.monoStyle(color: c.accent, fontSize: 12, fontWeight: FontWeight.w700),
            ),
          ],
        ),
        Slider(
          value: ctrl.settings.danmakuSpeed.clamp(kDanmakuMinSpeed, kDanmakuMaxSpeed),
          min: kDanmakuMinSpeed,
          max: kDanmakuMaxSpeed,
          divisions: 30,
          activeColor: c.accent,
          onChanged: (v) => ctrl.updateSettings(ctrl.settings.copyWith(danmakuSpeed: (v * 20).round() / 20.0)),
        ),
        Wrap(
          spacing: 6,
          runSpacing: 6,
          children: kDanmakuSpeedPresets.map((p) {
            final on = (ctrl.settings.danmakuSpeed - p.speed).abs() < 0.06;
            return YMControlSurface(
              radius: 999,
              height: 26,
              focused: on,
              padding: const EdgeInsets.symmetric(horizontal: 10),
              onTap: () => ctrl.updateSettings(ctrl.settings.copyWith(danmakuSpeed: p.speed)),
              child: Center(
                child: Text(
                  p.label,
                  style: TextStyle(
                    color: on ? c.accent : c.secondary,
                    fontSize: 11.5,
                    fontWeight: on ? FontWeight.w700 : FontWeight.w500,
                  ),
                ),
              ),
            );
          }).toList(),
        ),
        const SizedBox(height: 14),
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            Text('不透明度', style: TextStyle(color: c.secondary, fontSize: 12.5)),
            Text(
              '${(ctrl.settings.danmakuOpacity * 100).round()}%',
              style: IdjFonts.monoStyle(color: c.text, fontSize: 12),
            ),
          ],
        ),
        Slider(
          value: ctrl.settings.danmakuOpacity.clamp(0.25, 1.0),
          min: 0.25,
          max: 1.0,
          activeColor: c.accent,
          onChanged: (v) => ctrl.updateSettings(ctrl.settings.copyWith(danmakuOpacity: v)),
        ),
        const SizedBox(height: 10),
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            Text('显示区域（顶部占比）', style: TextStyle(color: c.secondary, fontSize: 12.5)),
            Text(
              ctrl.settings.danmakuTopRatio >= 0.98 ? '全屏' : '${(ctrl.settings.danmakuTopRatio * 100).round()}%',
              style: IdjFonts.monoStyle(color: c.text, fontSize: 12),
            ),
          ],
        ),
        Slider(
          value: ctrl.settings.danmakuTopRatio.clamp(0.15, 1.0),
          min: 0.15,
          max: 1.0,
          divisions: 17,
          activeColor: c.accent,
          onChanged: (v) => ctrl.updateSettings(ctrl.settings.copyWith(danmakuTopRatio: v)),
        ),
      ],
    );
  }

  Widget _buildShortcutFooter(IdjColors c) {
    Widget cap(String k, String label) => Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
          decoration: BoxDecoration(
            color: Colors.white.withValues(alpha: 0.08),
            borderRadius: BorderRadius.circular(5),
            border: Border.all(color: Colors.white.withValues(alpha: 0.16)),
          ),
          child: Text(
            k,
            style: TextStyle(
              color: c.text,
              fontSize: 11,
              fontFamily: IdjFonts.mono,
              fontFamilyFallback: IdjFonts.monoFallback,
            ),
          ),
        ),
        const SizedBox(width: 5),
        Text(label, style: TextStyle(color: c.secondary, fontSize: 12)),
      ],
    );
    return Row(
      children: [
        cap('Space', '播放'),
        const SizedBox(width: 14),
        cap('← / →', '快进 5s'),
        const SizedBox(width: 14),
        cap('↑ / ↓', '上下集'),
        const SizedBox(width: 14),
        cap('长按画面', '2.0×'),
        const SizedBox(width: 14),
        cap('D', '弹幕'),
        const SizedBox(width: 14),
        cap('M / ±', '音量'),
        const SizedBox(width: 14),
        cap('P', '9:16 小窗'),
        const SizedBox(width: 14),
        cap('F / F11', '全屏'),
        const Spacer(),
        Text('双击画面切换全屏 · 9:16 竖屏支持滚轮切集', style: TextStyle(color: c.tertiary, fontSize: 12)),
      ],
    );
  }

  String _fmtRate(double r) => '${r.toStringAsFixed(2).replaceAll(RegExp(r'\.?0+$'), '')}×';

  String _fmtDur(Duration d) {
    final m = d.inMinutes.remainder(60).toString().padLeft(2, '0');
    final s = d.inSeconds.remainder(60).toString().padLeft(2, '0');
    return d.inHours > 0 ? '${d.inHours}:$m:$s' : '$m:$s';
  }
}

// ==================== Mobile-Parity On-Media Glass Controls ====================

class _CircleGlassIcon extends StatelessWidget {
  final IconData icon;
  final double size;
  final double iconSize;
  final bool accent;
  final bool dimmed;
  final String? tooltip;
  final VoidCallback? onTap;

  const _CircleGlassIcon({
    required this.icon,
    this.size = 34,
    this.iconSize = 18,
    this.accent = false,
    this.dimmed = false,
    this.tooltip,
    this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final c = context.idj;
    Widget w = MouseRegion(
      cursor: onTap != null ? SystemMouseCursors.click : SystemMouseCursors.basic,
      child: GestureDetector(
        onTap: onTap,
        child: Opacity(
          opacity: dimmed ? 0.35 : 1.0,
          child: Container(
            width: size,
            height: size,
            decoration: BoxDecoration(
              color: accent ? c.accent.withValues(alpha: 0.20) : Colors.black.withValues(alpha: 0.44),
              shape: BoxShape.circle,
              border: Border.all(
                color: accent ? c.accent.withValues(alpha: 0.6) : Colors.white.withValues(alpha: 0.18),
                width: 0.8,
              ),
            ),
            child: Icon(icon, color: accent ? c.accent : Colors.white, size: iconSize),
          ),
        ),
      ),
    );
    if (tooltip != null) w = Tooltip(message: tooltip!, child: w);
    return w;
  }
}

class _MiniClusterIcon extends StatelessWidget {
  final IconData icon;
  final Color color;
  final String tooltip;
  final VoidCallback onTap;

  const _MiniClusterIcon({required this.icon, required this.color, required this.tooltip, required this.onTap});

  @override
  Widget build(BuildContext context) {
    return Tooltip(
      message: tooltip,
      child: MouseRegion(
        cursor: SystemMouseCursors.click,
        child: GestureDetector(
          onTap: onTap,
          child: SizedBox(width: 30, height: 28, child: Icon(icon, color: color, size: 15)),
        ),
      ),
    );
  }
}

class _DockPill extends StatelessWidget {
  final IconData? icon;
  final String label;
  final bool active;
  final VoidCallback onTap;

  const _DockPill({this.icon, required this.label, required this.active, required this.onTap});

  @override
  Widget build(BuildContext context) {
    final c = context.idj;
    return MouseRegion(
      cursor: SystemMouseCursors.click,
      child: GestureDetector(
        onTap: onTap,
        child: Container(
          height: 34,
          padding: const EdgeInsets.symmetric(horizontal: 11),
          decoration: BoxDecoration(
            color: active ? c.accent.withValues(alpha: 0.20) : Colors.black.withValues(alpha: 0.44),
            borderRadius: BorderRadius.circular(999),
            border: Border.all(
              color: active ? c.accent.withValues(alpha: 0.55) : Colors.white.withValues(alpha: 0.18),
              width: 0.8,
            ),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (icon != null) ...[
                Icon(icon, color: active ? c.accent : Colors.white, size: 14),
                const SizedBox(width: 5),
              ],
              Flexible(
                child: Text(
                  label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    color: active ? c.accent : Colors.white,
                    fontSize: 12.2,
                    fontWeight: FontWeight.w700,
                    fontFamily: icon == null ? IdjFonts.mono : null,
                    fontFamilyFallback: icon == null ? IdjFonts.monoFallback : null,
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
