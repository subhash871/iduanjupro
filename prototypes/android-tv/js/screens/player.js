/* 播放器：会话生命周期、遥控器按键、续播与进度记录、自动连播。
 * 续播规则与原版 PlayerSession 一致：同一集、已看超过 3 秒、未到 95% 时从记录处继续；
 * 每 5 秒、切集、暂停、退出时记录进度。 */
(() => {
  const CONTROLS_HIDE_MS = 5000;
  const PROGRESS_SAVE_MS = 5000;
  const SEEK_STEP_SECONDS = 10;
  const SEEK_KEY_DIRECTIONS = { ArrowLeft: -1, ArrowRight: 1 };

  const saveSessionProgress = ({ show, episode, video }) => {
    if (!(video.duration > 0)) return;
    Store.saveProgress({ showId: show.id, episode, position: video.currentTime, duration: video.duration });
  };

  const startPlayback = (session) => {
    session.video.play().catch((error) => {
      if (error.name === 'AbortError') return;
      console.warn(`《${session.show.title}》第 ${session.episode} 集自动播放被拦截：${error.message}`);
      PlayerChrome.updatePlayState(session);
    });
  };

  const showChrome = (session) => {
    session.isChromeVisible = true;
    session.root.classList.remove('is-chrome-hidden');
    clearTimeout(session.hideTimer);
    session.hideTimer = setTimeout(() => hideChromeWhenIdle(session), CONTROLS_HIDE_MS);
  };

  const hideChromeWhenIdle = (session) => {
    if (session.video.paused || Overlay.topRoot()) {
      showChrome(session);
      return;
    }
    session.isChromeVisible = false;
    session.root.classList.add('is-chrome-hidden');
  };

  /**
   * 加载并播放指定集，必要时从记录的秒数续播。
   * @param {object} session
   * @param {number} episode
   */
  const loadEpisode = (session, episode) => {
    if (session.episode !== episode) saveSessionProgress(session);
    session.episode = episode;
    const progress = Store.getProgress(session.show.id);
    session.resumeAt = shouldResumeAt(progress, episode) ? progress.position : 0;
    session.video.defaultPlaybackRate = session.speed;
    session.video.src = Catalog.clipFor(session.show);
    PlayerChrome.updateLabels(session);
    startPlayback(session);
  };

  const seekBy = (session, seconds) => {
    const { video } = session;
    video.currentTime = Math.min(Math.max(0, video.currentTime + seconds), video.duration || 0);
    PlayerChrome.updateTime(session);
    PlayerChrome.flash(session, `${seconds > 0 ? '+' : '−'}${Math.abs(seconds)} 秒`);
  };

  const togglePlay = (session) => {
    if (session.video.paused) startPlayback(session);
    else session.video.pause();
  };

  const handleMetadata = (session) => {
    if (session.resumeAt > 0) {
      session.video.currentTime = session.resumeAt;
      Toast.show(`已从 ${formatTime(session.resumeAt)} 继续播放第 ${session.episode} 集`);
      session.resumeAt = 0;
    }
    session.video.playbackRate = session.speed;
    PlayerChrome.updateTime(session);
  };

  const handleTimeUpdate = (session) => {
    PlayerChrome.updateTime(session);
    if (Date.now() - session.lastSavedAt < PROGRESS_SAVE_MS) return;
    session.lastSavedAt = Date.now();
    saveSessionProgress(session);
  };

  /** 播完：开启自动连播时进入下一集，最后一集则提示。 */
  const handleEnded = (session) => {
    saveSessionProgress(session);
    const hasNext = session.episode < Catalog.playableEpisodes(session.show);
    if (hasNext && Store.isAutoNext()) {
      Toast.show(`自动连播 · 第 ${session.episode + 1} 集`);
      loadEpisode(session, session.episode + 1);
      return;
    }
    Toast.show(hasNext ? '已关闭自动连播' : '已是最后一集');
    showChrome(session);
  };

  const handleError = (session) => {
    Toast.show(`第 ${session.episode} 集加载失败，可在「画质与线路」换线路后重试`);
    showChrome(session);
  };

  /** 绑定视频事件；退出播放器时通过 AbortController 一次性解绑，避免残留回调。 */
  const bindVideo = (session) => {
    const { video } = session;
    const options = { signal: session.listeners.signal };
    video.addEventListener('loadedmetadata', () => handleMetadata(session), options);
    video.addEventListener('timeupdate', () => handleTimeUpdate(session), options);
    video.addEventListener('play', () => PlayerChrome.updatePlayState(session), options);
    video.addEventListener('pause', () => {
      PlayerChrome.updatePlayState(session);
      saveSessionProgress(session);
      showChrome(session);
    }, options);
    video.addEventListener('ended', () => handleEnded(session), options);
    video.addEventListener('error', () => handleError(session), options);
  };

  const playerHandlers = (session) => ({
    onToggle: () => togglePlay(session),
    onBack10: () => seekBy(session, -SEEK_STEP_SECONDS),
    onForward10: () => seekBy(session, SEEK_STEP_SECONDS),
    onEpisodes: () => PlayerPanels.openEpisodes(session, (episode) => loadEpisode(session, episode)),
    onSpeed: () => PlayerPanels.openSpeed(session, (speed) => {
      session.speed = speed;
      session.video.playbackRate = speed;
      PlayerChrome.updateLabels(session);
    }),
    onQuality: () => PlayerPanels.openQuality(session, {
      onQuality: (quality) => { session.quality = quality; PlayerChrome.updateLabels(session); Toast.show(`已切换到 ${quality}`); },
      onLine: (line) => { session.lineId = line.id; Toast.show(`已切换到 ${line.name}`); }
    }),
    onFavorite: () => {
      Toast.show(Store.toggleFavorite(session.show.id) ? `已收藏《${session.show.title}》` : '已移出收藏');
      PlayerChrome.updateLabels(session);
    }
  });

  const mountPlayer = (entry) => {
    const session = Object.assign(entry.state, {
      show: Catalog.showById(entry.params.showId),
      episode: entry.params.episode,
      speed: Store.getSpeed(),
      quality: PLAYER_QUALITIES[0].id,
      // 详情页选集带入的线路优先；缺省用第一条线路
      lineId: entry.params.lineId ?? Catalog.linesFor(Catalog.showById(entry.params.showId))[0].id,
      lastSavedAt: 0,
      listeners: new AbortController(),
      video: h('video.player-video', { attrs: { preload: 'auto', playsinline: '' } })
    });
    session.root = h('section.player-screen', {}, [session.video, PlayerChrome.build(session, playerHandlers(session))]);
    bindVideo(session);
    loadEpisode(session, session.episode);
    showChrome(session);
    return session.root;
  };

  /** 控件隐藏时：左右键直接快退/快进，Enter 播放/暂停，其余方向键只唤出控件。 */
  const handleHiddenChromeKey = (event, session) => {
    const seekDirection = SEEK_KEY_DIRECTIONS[event.key];
    if (seekDirection) {
      Focus.focusKey('player:seek');
      seekBy(session, seekDirection * SEEK_STEP_SECONDS);
      return true;
    }
    if (OK_KEYS.has(event.key)) {
      togglePlay(session);
      return true;
    }
    return Boolean(Focus.DIRECTIONS[event.key]);
  };

  const handlePlayerKey = (event, session) => {
    if (BACK_KEYS.has(event.key)) return false;
    const wasHidden = !session.isChromeVisible;
    showChrome(session);
    if (wasHidden) return handleHiddenChromeKey(event, session);
    const seekDirection = SEEK_KEY_DIRECTIONS[event.key];
    if (seekDirection && Focus.currentKey() === 'player:seek') {
      seekBy(session, seekDirection * SEEK_STEP_SECONDS);
      return true;
    }
    return false;
  };

  Router.register('player', {
    mount: mountPlayer,
    initialFocus: () => 'player:toggle',
    onKey: (event, entry) => handlePlayerKey(event, entry.state),
    /* 返回键：控件可见时先收起控件，再按一次退出播放器 */
    onBack: (entry) => {
      if (!entry.state.isChromeVisible) return false;
      clearTimeout(entry.state.hideTimer);
      entry.state.isChromeVisible = false;
      entry.state.root.classList.add('is-chrome-hidden');
      return true;
    },
    unmount: (entry) => {
      const session = entry.state;
      saveSessionProgress(session);
      session.listeners.abort();
      clearTimeout(session.hideTimer);
      clearTimeout(session.osdTimer);
      session.video.pause();
      session.video.removeAttribute('src');
      session.video.load();
    }
  });
})();
