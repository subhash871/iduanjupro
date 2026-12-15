part of '../player_screen.dart';

extension _PlayerScreenMiniWindowExt on _PlayerScreenState {
  // ==================== 3. Mobile-Parity 9:16 Mini Window (STV VerticalPlayerView 1:1!) ====================

  Widget _buildMiniMobileStyleWindow(BuildContext context, IdjColors c, AppController ctrl) {
    final detail = ctrl.activeDetail;
    final eps = detail?.lines.elementAtOrNull(ctrl.activeLineIndex)?.episodes ?? const [];
    final epNum = ctrl.activeEpisodeIndex + 1;
    final epBadge = eps.length > 1 ? '第 $epNum/${eps.length} 集' : '选集';
    final isFav = detail != null && ctrl.isFavorited(detail.sid);
    final hasPrev = ctrl.activeEpisodeIndex > 0;
    final hasNext = ctrl.activeEpisodeIndex + 1 < eps.length;
    final chrome = _chromeVisible || _miniSheet != _MiniSheet.none || !ctrl.videoPlayer.state.playing;

    return MouseRegion(
      onHover: (_) => _flashChrome(),
      onEnter: (_) => _flashChrome(),
      cursor: chrome ? SystemMouseCursors.basic : SystemMouseCursors.none,
      child: Listener(
        onPointerSignal: (sig) {
          if (sig is PointerScrollEvent && _miniSheet == _MiniSheet.none) {
            _handleWheelEpisodeSwitch(sig);
          }
        },
        child: Container(
          color: Colors.black,
          child: Stack(
            fit: StackFit.expand,
            children: [
              // 1) Full-bleed Video + Mobile Touch Gestures (tap chrome, double-tap play/pause, long-press 2x!)
              GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTap: () {
                  if (_miniSheet != _MiniSheet.none) {
                    _rebuild(() => _miniSheet = _MiniSheet.none);
                  } else {
                    _rebuild(() => _chromeVisible = !_chromeVisible);
                    if (_chromeVisible) _rearmAutoHide();
                  }
                },
                onDoubleTap: () {
                  ctrl.videoPlayer.playOrPause();
                  _showOsd(ctrl.videoPlayer.state.playing ? '已暂停' : '继续播放');
                  _flashChrome();
                },
                onLongPressStart: (_) => _startHold2x(),
                onLongPressEnd: (_) => _endHold2x(),
                child: Video(
                  key: const ValueKey('idj_video_surface'),
                  controller: ctrl.videoController,
                  controls: NoVideoControls,
                  fit: BoxFit.cover,
                ),
              ),

              // 1b) Anti-Residue First-Frame Curtain in Mini Window too
              Positioned.fill(
                child: IgnorePointer(
                  ignoring: ctrl.videoFirstFrameReady && !ctrl.loadingPlayer,
                  child: AnimatedOpacity(
                    opacity: (!ctrl.videoFirstFrameReady || ctrl.loadingPlayer) && ctrl.playerError == null ? 1.0 : 0.0,
                    duration: ctrl.videoFirstFrameReady ? const Duration(milliseconds: 200) : Duration.zero,
                    child: Container(
                      color: const Color(0xFF0A0A0C),
                      child: const Center(child: YMVideoBufferingBadge(compact: true)),
                    ),
                  ),
                ),
              ),

              // 2) Full-Width Collision-Free Danmaku in Mini Window (ZERO left/right edge stalling!)
              if (ctrl.settings.danmakuEnabled &&
                  ctrl.videoFirstFrameReady &&
                  (ctrl.activePlayResult?.danmaku.isNotEmpty ?? false))
                Positioned(
                  top: Platform.isMacOS ? 36 : 42,
                  left: 0,
                  right: 0,
                  height: 112,
                  child: DanmakuOverlay(
                    items: ctrl.activePlayResult!.danmaku,
                    player: ctrl.videoPlayer,
                    opacity: ctrl.settings.danmakuOpacity,
                    fontSize: ctrl.settings.danmakuFontSize,
                    topAreaRatio: ctrl.settings.danmakuTopRatio,
                    speed: ctrl.settings.danmakuSpeed,
                    compact: true,
                    fontPreset: ctrl.settings.fontPreset,
                  ),
                ),

              // 2b) Permanent opaque top drag strip so the mini window can ALWAYS be dragged even after playback starts & HUD hides!
              Positioned(
                top: 0,
                left: Platform.isMacOS ? 74 : 0,
                right: Platform.isMacOS ? 0 : 72,
                height: 40,
                child: WindowDragSurface(ctrl: ctrl, allowDoubleClickMaximize: false),
              ),

              // 3) Top Drag-to-Move Zone + Mobile Top Bar (SAFELY BELOW macOS Traffic Lights — ZERO OVERLAP!)
              Positioned(
                top: 0,
                left: 0,
                right: 0,
                child: IgnorePointer(
                  ignoring: !chrome,
                  child: AnimatedOpacity(
                    opacity: chrome ? 1.0 : 0.0,
                    duration: const Duration(milliseconds: 180),
                    child: Container(
                      padding: EdgeInsets.fromLTRB(12, Platform.isMacOS ? 42 : 12, 12, 16),
                      decoration: BoxDecoration(
                        gradient: LinearGradient(
                          begin: Alignment.topCenter,
                          end: Alignment.bottomCenter,
                          colors: [Colors.black.withValues(alpha: 0.78), Colors.transparent],
                        ),
                      ),
                      child: SizedBox(
                        height: 36,
                        child: Stack(
                          alignment: Alignment.center,
                          children: [
                            Positioned.fill(child: WindowDragSurface(ctrl: ctrl, allowDoubleClickMaximize: false)),
                            // Dead-center drag handle pill
                            IgnorePointer(
                              child: Container(
                                width: 34,
                                height: 4,
                                decoration: BoxDecoration(
                                  color: Colors.white.withValues(alpha: 0.30),
                                  borderRadius: BorderRadius.circular(999),
                                ),
                              ),
                            ),
                            Row(
                              children: [
                                // Mobile top-left back button (safely below traffic lights!)
                                _CircleGlassIcon(
                                  icon: Icons.chevron_left_rounded,
                                  size: 34,
                                  iconSize: 20,
                                  tooltip: '退出播放',
                                  onTap: ctrl.closePlayer,
                                ),
                                const Spacer(),
                                // Mobile PlayerIconCluster on top-right: Favorite + Quick Mute
                                Container(
                                  padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 3),
                                  decoration: BoxDecoration(
                                    color: Colors.black.withValues(alpha: 0.45),
                                    borderRadius: BorderRadius.circular(999),
                                    border: Border.all(color: Colors.white.withValues(alpha: 0.16), width: 0.8),
                                  ),
                                  child: Row(
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      if (detail != null)
                                        _MiniClusterIcon(
                                          icon: isFav ? Icons.favorite_rounded : Icons.favorite_border_rounded,
                                          color: isFav ? c.favorite : Colors.white,
                                          tooltip: isFav ? '取消收藏' : '收藏',
                                          onTap: () => ctrl.toggleFavorite(detail),
                                        ),
                                      Builder(
                                        builder: (_) {
                                          final vol = ctrl.effectiveVideoVolume;
                                          final muted = ctrl.videoMuted || vol <= 0.001;
                                          return _MiniClusterIcon(
                                            icon: _volumeIcon(vol, muted),
                                            color: muted ? c.accent : Colors.white,
                                            tooltip: muted ? '取消静音 (M)' : '静音 (M)',
                                            onTap: () {
                                              ctrl.toggleVideoMute();
                                              _showOsd(
                                                ctrl.videoMuted
                                                    ? '已静音'
                                                    : '音量 ${(ctrl.effectiveVideoVolume * 100).round()}%',
                                              );
                                            },
                                          );
                                        },
                                      ),
                                    ],
                                  ),
                                ),
                                if (!Platform.isMacOS) ...[
                                  const SizedBox(width: 4),
                                  WindowCaptionButtons(ctrl: ctrl, onMedia: true, compact: true),
                                ],
                              ],
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
              ),

              // 4) Long-press 2.0x / OSD pill
              if (_longPressSpeedActive || _osdText != null)
                Positioned(
                  top: Platform.isMacOS ? 86 : 56,
                  left: 0,
                  right: 0,
                  child: Center(
                    child: IgnorePointer(
                      child: Container(
                        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                        decoration: BoxDecoration(
                          color: Colors.black.withValues(alpha: 0.72),
                          borderRadius: BorderRadius.circular(999),
                          border: Border.all(color: c.accent.withValues(alpha: 0.45)),
                        ),
                        child: Text(
                          _longPressSpeedActive ? '2.0× 倍速播放中' : _osdText!,
                          style: TextStyle(color: c.accent, fontSize: 12, fontWeight: FontWeight.w700),
                        ),
                      ),
                    ),
                  ),
                ),

              // 5) Mobile Center Controls (`⟲10 · ▶/⏸ · ⟳10`) — hidden while sheet is open
              if (_miniSheet == _MiniSheet.none &&
                  ctrl.videoFirstFrameReady &&
                  !ctrl.loadingPlayer &&
                  ctrl.playerError == null)
                Positioned.fill(
                  child: IgnorePointer(
                    ignoring: !chrome,
                    child: AnimatedOpacity(
                      opacity: chrome ? 1.0 : 0.0,
                      duration: const Duration(milliseconds: 180),
                      child: Center(child: _buildCenterControls(c, ctrl, compact: true)),
                    ),
                  ),
                ),

              if (ctrl.videoFirstFrameReady && ctrl.playerBuffering && !ctrl.loadingPlayer && ctrl.playerError == null)
                const Center(child: YMVideoBufferingBadge(compact: true)),

              // 6) Mobile `portraitControls` Bottom Stack: Title + Subline + Timeline + `PlayerPortraitDock`!
              if (_miniSheet == _MiniSheet.none)
                Positioned(
                  left: 0,
                  right: 0,
                  bottom: 0,
                  child: IgnorePointer(
                    ignoring: !chrome,
                    child: AnimatedOpacity(
                      opacity: chrome ? 1.0 : 0.0,
                      duration: const Duration(milliseconds: 180),
                      child: Container(
                        padding: const EdgeInsets.fromLTRB(14, 34, 14, 14),
                        decoration: BoxDecoration(
                          gradient: LinearGradient(
                            begin: Alignment.topCenter,
                            end: Alignment.bottomCenter,
                            colors: [Colors.transparent, Colors.black.withValues(alpha: 0.88)],
                          ),
                        ),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            // Mobile Title + Subline + Prev/Next Episode Stepper
                            Row(
                              crossAxisAlignment: CrossAxisAlignment.end,
                              children: [
                                Expanded(
                                  child: Column(
                                    crossAxisAlignment: CrossAxisAlignment.start,
                                    children: [
                                      Text(
                                        detail?.title ?? (ctrl.activeLiveChannelTitle ?? '正在播放'),
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: const TextStyle(
                                          color: Colors.white,
                                          fontSize: 16,
                                          fontWeight: FontWeight.w800,
                                          shadows: [Shadow(color: Colors.black, blurRadius: 6)],
                                        ),
                                      ),
                                      const SizedBox(height: 2),
                                      Text(
                                        eps.isNotEmpty
                                            ? '${eps.elementAtOrNull(ctrl.activeEpisodeIndex)?.name ?? "第$epNum集"} · 共${eps.length}集'
                                            : '小窗置顶放映',
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: TextStyle(color: Colors.white.withValues(alpha: 0.68), fontSize: 11.5),
                                      ),
                                    ],
                                  ),
                                ),
                                if (hasPrev || hasNext) ...[
                                  const SizedBox(width: 8),
                                  _CircleGlassIcon(
                                    icon: Icons.keyboard_arrow_up_rounded,
                                    size: 30,
                                    iconSize: 18,
                                    tooltip: '上一集',
                                    dimmed: !hasPrev,
                                    onTap: hasPrev ? () => _stepEpisode(-1) : null,
                                  ),
                                  const SizedBox(width: 6),
                                  _CircleGlassIcon(
                                    icon: Icons.keyboard_arrow_down_rounded,
                                    size: 30,
                                    iconSize: 18,
                                    tooltip: '下一集',
                                    dimmed: !hasNext,
                                    onTap: hasNext ? () => _stepEpisode(1) : null,
                                  ),
                                ],
                              ],
                            ),
                            const SizedBox(height: 8),

                            // Interactive Mobile Scrub Timeline + Timestamps
                            _buildTimeline(c, ctrl, showTimestampsInline: true),
                            const SizedBox(height: 8),

                            // 1:1 Mobile `PlayerPortraitDock`: Play/Pause + Episodes Capsule | Speed + Danmaku + Expand!
                            Row(
                              children: [
                                StreamBuilder<bool>(
                                  stream: ctrl.videoPlayer.stream.playing,
                                  initialData: ctrl.videoPlayer.state.playing,
                                  builder: (_, snap) {
                                    final playing = snap.data == true;
                                    return _CircleGlassIcon(
                                      icon: playing ? Icons.pause_rounded : Icons.play_arrow_rounded,
                                      size: 36,
                                      iconSize: 19,
                                      onTap: () {
                                        ctrl.videoPlayer.playOrPause();
                                        _flashChrome();
                                      },
                                    );
                                  },
                                ),
                                const SizedBox(width: 8),
                                Expanded(
                                  child: Align(
                                    alignment: Alignment.centerLeft,
                                    child: _DockPill(
                                      icon: Icons.grid_view_rounded,
                                      label: epBadge,
                                      active: false,
                                      onTap: () => _rebuild(() {
                                        _miniEpGroup = ctrl.activeEpisodeIndex ~/ _epGroupSize;
                                        _miniSheet = _MiniSheet.episodes;
                                      }),
                                    ),
                                  ),
                                ),
                                if (!ctrl.isPlayingLive) ...[
                                  const SizedBox(width: 6),
                                  _DockPill(
                                    label: _fmtRate(ctrl.playbackSpeed),
                                    active: (ctrl.playbackSpeed - 1.0).abs() > 0.01,
                                    onTap: () => _rebuild(() => _miniSheet = _MiniSheet.rates),
                                  ),
                                ],
                                const SizedBox(width: 6),
                                _CircleGlassIcon(
                                  icon: ctrl.settings.danmakuEnabled
                                      ? Icons.subtitles_rounded
                                      : Icons.subtitles_off_outlined,
                                  size: 34,
                                  iconSize: 16,
                                  accent: ctrl.settings.danmakuEnabled,
                                  tooltip: ctrl.settings.danmakuEnabled ? '关闭弹幕' : '开启弹幕',
                                  onTap: () {
                                    final next = !ctrl.settings.danmakuEnabled;
                                    ctrl.updateSettings(ctrl.settings.copyWith(danmakuEnabled: next));
                                    _showOsd(next ? '弹幕：开' : '弹幕：关');
                                  },
                                ),
                                const SizedBox(width: 6),
                                _CircleGlassIcon(
                                  icon: Icons.open_in_full_rounded,
                                  size: 34,
                                  iconSize: 15,
                                  tooltip: '还原主窗',
                                  onTap: ctrl.toggleMiniDramaWindow,
                                ),
                              ],
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                ),

              // 7) Mobile Slide-Up Sheets inside Mini Window (`EpisodePickerSheet` / `SpeedSheet`)
              if (_miniSheet != _MiniSheet.none && !(_miniSheet == _MiniSheet.rates && ctrl.isPlayingLive))
                Positioned(left: 0, right: 0, bottom: 0, child: _buildMiniBottomSheet(c, ctrl)),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildMiniBottomSheet(IdjColors c, AppController ctrl) {
    final detail = ctrl.activeDetail;
    final eps = detail?.lines.elementAtOrNull(ctrl.activeLineIndex)?.episodes ?? const [];
    final groupCount = eps.isEmpty ? 0 : ((eps.length + _epGroupSize - 1) ~/ _epGroupSize);
    final safeGroup = groupCount == 0 ? 0 : _miniEpGroup.clamp(0, groupCount - 1);
    final startIdx = safeGroup * _epGroupSize;
    final endIdx = (startIdx + _epGroupSize).clamp(0, eps.length);

    return ClipRRect(
      borderRadius: const BorderRadius.vertical(top: Radius.circular(22)),
      child: BackdropFilter(
        filter: ImageFilter.blur(sigmaX: 24, sigmaY: 24),
        child: Container(
          constraints: BoxConstraints(maxHeight: _miniSheet == _MiniSheet.episodes ? 420 : 210),
          padding: const EdgeInsets.fromLTRB(14, 14, 14, 16),
          decoration: BoxDecoration(
            color: const Color(0xE8101014),
            borderRadius: const BorderRadius.vertical(top: Radius.circular(22)),
            border: Border.all(color: Colors.white.withValues(alpha: 0.14), width: 0.8),
          ),
          child: _miniSheet == _MiniSheet.episodes
              ? Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Text(
                          '选集 · 共 ${eps.length} 集',
                          style: const TextStyle(color: Colors.white, fontSize: 15, fontWeight: FontWeight.w800),
                        ),
                        const Spacer(),
                        IconButton(
                          visualDensity: VisualDensity.compact,
                          onPressed: () => _rebuild(() => _miniSheet = _MiniSheet.none),
                          icon: const Icon(Icons.close_rounded, color: Colors.white70, size: 18),
                        ),
                      ],
                    ),
                    if (groupCount > 1) ...[
                      const SizedBox(height: 8),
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
                            return GestureDetector(
                              onTap: () => _rebuild(() => _miniEpGroup = g),
                              child: Container(
                                padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 5),
                                decoration: BoxDecoration(
                                  color: on
                                      ? Colors.white.withValues(alpha: 0.18)
                                      : Colors.white.withValues(alpha: 0.06),
                                  borderRadius: BorderRadius.circular(999),
                                ),
                                child: Text(
                                  '$lo-$hi',
                                  style: TextStyle(
                                    color: on ? c.accent : Colors.white70,
                                    fontSize: 12,
                                    fontWeight: on ? FontWeight.w700 : FontWeight.w500,
                                    fontFamily: IdjFonts.mono,
                                    fontFamilyFallback: IdjFonts.monoFallback,
                                  ),
                                ),
                              ),
                            );
                          },
                        ),
                      ),
                    ],
                    const SizedBox(height: 12),
                    Flexible(
                      child: GridView.builder(
                        shrinkWrap: true,
                        itemCount: endIdx - startIdx,
                        gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
                          crossAxisCount: 5,
                          crossAxisSpacing: 8,
                          mainAxisSpacing: 8,
                          childAspectRatio: 1.45,
                        ),
                        itemBuilder: (_, offset) {
                          final idx = startIdx + offset;
                          final on = idx == ctrl.activeEpisodeIndex;
                          return MouseRegion(
                            cursor: SystemMouseCursors.click,
                            child: GestureDetector(
                              onTap: () {
                                _rebuild(() => _miniSheet = _MiniSheet.none);
                                ctrl.playEpisode(ctrl.activeLineIndex, idx);
                              },
                              child: Container(
                                alignment: Alignment.center,
                                decoration: BoxDecoration(
                                  color: on ? c.accent.withValues(alpha: 0.22) : Colors.white.withValues(alpha: 0.08),
                                  borderRadius: BorderRadius.circular(10),
                                  border: on ? Border.all(color: c.accent, width: 1) : null,
                                ),
                                child: Text(
                                  '${idx + 1}',
                                  style: TextStyle(
                                    color: on ? c.accent : Colors.white,
                                    fontSize: 13,
                                    fontWeight: on ? FontWeight.w800 : FontWeight.w500,
                                    fontFamily: IdjFonts.mono,
                                    fontFamilyFallback: IdjFonts.monoFallback,
                                  ),
                                ),
                              ),
                            ),
                          );
                        },
                      ),
                    ),
                  ],
                )
              : Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        const Text(
                          '播放倍速',
                          style: TextStyle(color: Colors.white, fontSize: 15, fontWeight: FontWeight.w800),
                        ),
                        const Spacer(),
                        IconButton(
                          visualDensity: VisualDensity.compact,
                          onPressed: () => _rebuild(() => _miniSheet = _MiniSheet.none),
                          icon: const Icon(Icons.close_rounded, color: Colors.white70, size: 18),
                        ),
                      ],
                    ),
                    const SizedBox(height: 10),
                    Wrap(
                      spacing: 8,
                      runSpacing: 8,
                      children: _speeds.map((sp) {
                        final on = (ctrl.playbackSpeed - sp).abs() < 0.01;
                        return MouseRegion(
                          cursor: SystemMouseCursors.click,
                          child: GestureDetector(
                            onTap: () {
                              ctrl.setPlaybackSpeed(sp);
                              _rebuild(() => _miniSheet = _MiniSheet.none);
                              _showOsd('倍速 ${_fmtRate(sp)}');
                            },
                            child: Container(
                              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 9),
                              decoration: BoxDecoration(
                                color: on ? c.accent.withValues(alpha: 0.22) : Colors.white.withValues(alpha: 0.08),
                                borderRadius: BorderRadius.circular(12),
                                border: on ? Border.all(color: c.accent) : null,
                              ),
                              child: Text(
                                _fmtRate(sp),
                                style: TextStyle(
                                  color: on ? c.accent : Colors.white,
                                  fontSize: 13.5,
                                  fontWeight: on ? FontWeight.w800 : FontWeight.w600,
                                  fontFamily: IdjFonts.mono,
                                  fontFamilyFallback: IdjFonts.monoFallback,
                                ),
                              ),
                            ),
                          ),
                        );
                      }).toList(),
                    ),
                  ],
                ),
        ),
      ),
    );
  }

  // ==================== Shared Mobile-Style Center Controls & Timeline ====================

  Widget _buildCenterControls(IdjColors c, AppController ctrl, {required bool compact}) {
    final playSize = compact ? 56.0 : 68.0;
    final skipSize = compact ? 42.0 : 48.0;
    final gap = compact ? 22.0 : 36.0;

    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        if (!ctrl.isPlayingLive) ...[
          _CircleGlassIcon(
            icon: Icons.replay_10_rounded,
            size: skipSize,
            iconSize: compact ? 21 : 24,
            tooltip: '快退 10 秒',
            onTap: () => _seekRelative(-10),
          ),
          SizedBox(width: gap),
        ],
        StreamBuilder<bool>(
          stream: ctrl.videoPlayer.stream.playing,
          initialData: ctrl.videoPlayer.state.playing,
          builder: (_, snap) {
            final playing = snap.data == true;
            return _CircleGlassIcon(
              icon: playing ? Icons.pause_rounded : Icons.play_arrow_rounded,
              size: playSize,
              iconSize: compact ? 28 : 34,
              onTap: () {
                ctrl.videoPlayer.playOrPause();
                _flashChrome();
              },
            );
          },
        ),
        if (!ctrl.isPlayingLive) ...[
          SizedBox(width: gap),
          _CircleGlassIcon(
            icon: Icons.forward_10_rounded,
            size: skipSize,
            iconSize: compact ? 21 : 24,
            tooltip: '快进 10 秒',
            onTap: () => _seekRelative(10),
          ),
        ],
      ],
    );
  }

  Widget _buildTimeline(IdjColors c, AppController ctrl, {bool showTimestampsInline = false}) {
    if (ctrl.isPlayingLive) return const SizedBox.shrink();
    return StreamBuilder<Duration>(
      stream: ctrl.videoPlayer.stream.position,
      initialData: ctrl.videoPlayer.state.position,
      builder: (_, posSnap) {
        final rawPos = posSnap.data ?? Duration.zero;
        final resolved = _resolveTimeline(ctrl, rawPos);
        final pos = resolved.pos;
        final dur = resolved.dur;
        final maxMs = dur.inMilliseconds > 0 ? dur.inMilliseconds.toDouble() : 1.0;
        final liveFrac = (pos.inMilliseconds / maxMs).clamp(0.0, 1.0);
        final shownFrac = _scrubbing ? _scrubFraction : liveFrac;
        final shownPos = _scrubbing ? Duration(milliseconds: (_scrubFraction * maxMs).round()) : pos;

        return Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            SliderTheme(
              data: SliderThemeData(
                trackHeight: _scrubbing ? 5 : 3,
                activeTrackColor: c.accent,
                inactiveTrackColor: Colors.white.withValues(alpha: 0.24),
                thumbColor: Colors.white,
                thumbShape: RoundSliderThumbShape(enabledThumbRadius: _scrubbing ? 7 : 5),
                overlayShape: const RoundSliderOverlayShape(overlayRadius: 12),
              ),
              child: Slider(
                value: shownFrac,
                onChangeStart: (v) {
                  _hideChromeTimer?.cancel();
                  _rebuild(() {
                    _scrubbing = true;
                    _scrubFraction = v;
                  });
                },
                onChanged: (v) => _rebuild(() => _scrubFraction = v),
                onChangeEnd: (v) {
                  final target = Duration(milliseconds: (v * maxMs).round());
                  _beginSeekHold(ctrl, target);
                  ctrl.videoPlayer.seek(target);
                  _rebuild(() => _scrubbing = false);
                  _rearmAutoHide();
                },
              ),
            ),
            if (showTimestampsInline)
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 4),
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Text(
                      _fmtDur(shownPos),
                      style: const TextStyle(
                        color: Colors.white70,
                        fontSize: 10.5,
                        fontFamily: IdjFonts.mono,
                        fontFamilyFallback: IdjFonts.monoFallback,
                      ),
                    ),
                    Text(
                      _fmtDur(dur),
                      style: const TextStyle(
                        color: Colors.white54,
                        fontSize: 10.5,
                        fontFamily: IdjFonts.mono,
                        fontFamilyFallback: IdjFonts.monoFallback,
                      ),
                    ),
                  ],
                ),
              ),
          ],
        );
      },
    );
  }

  Widget _buildTimeText(AppController ctrl) {
    if (ctrl.isPlayingLive) {
      return const Text(
        'LIVE',
        style: TextStyle(
          color: Color(0xFFC8F542),
          fontSize: 11.5,
          fontWeight: FontWeight.w800,
          letterSpacing: 1.0,
          fontFamily: IdjFonts.mono,
          fontFamilyFallback: IdjFonts.monoFallback,
        ),
      );
    }
    return StreamBuilder<Duration>(
      stream: ctrl.videoPlayer.stream.position,
      initialData: ctrl.videoPlayer.state.position,
      builder: (_, snap) {
        final resolved = _resolveTimeline(ctrl, snap.data ?? Duration.zero);
        final dur = resolved.dur;
        final shownPos = _scrubbing && dur > Duration.zero
            ? Duration(milliseconds: (_scrubFraction * dur.inMilliseconds).round())
            : resolved.pos;
        return Text(
          '${_fmtDur(shownPos)} / ${_fmtDur(dur)}',
          style: const TextStyle(
            color: Colors.white70,
            fontSize: 12,
            fontFamily: IdjFonts.mono,
            fontFamilyFallback: IdjFonts.monoFallback,
          ),
        );
      },
    );
  }
}
