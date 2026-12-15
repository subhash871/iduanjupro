/* 播放器界面层：顶栏（标题、集数、规格徽标）、中央状态、底栏（来源·集数、标题、控件行、进度条）与设置面板。
 * 对应原版 ui/player/PlayerChrome.kt 与 PlayerPanels.kt。session 为播放器会话（见 player.js）。 */
const PLAYER_SPEEDS = [0.75, 1, 1.25, 1.5, 2, 3];
const PLAYER_QUALITIES = [
  { id: '1080p', size: '1920×1080' },
  { id: '720p', size: '1280×720' },
  { id: '480p', size: '854×480' }
];
const OSD_DURATION_MS = 900;
/* 演示数据只有一季 */
const DEMO_SEASON_LABEL = 'S1';

const PlayerChrome = (() => {
  const speedText = (speed) => `${Number.isInteger(speed) ? speed.toFixed(1) : speed}×`;

  const transportButton = ({ key, iconName, label, onActivate }) => {
    const button = focusable('button.icon-btn.player-transport', key, onActivate, [icon(iconName)]);
    button.setAttribute('aria-label', label);
    return button;
  };

  const pillButton = ({ key, iconName, onActivate }) =>
    focusable('button.player-pill', key, onActivate, [icon(iconName), h('span.player-pill-text')]);

  /* 原版横屏顶栏只放规格徽标，标题与集数在底栏 */
  const buildTop = () => h('header.player-top', {}, [
    h('div.player-badges', {}, [
      h('span.player-badge.is-solid.player-quality-badge'),
      h('span.player-badge', { text: 'SDR' }),
      h('span.player-badge.is-outline', { text: 'H.264' }),
      h('span.player-badge', { text: '演示片段' })
    ])
  ]);

  const buildControls = (handlers) => h('div.player-controls', { data: { zone: 'player:controls' } }, [
    transportButton({ key: 'player:back10', iconName: 'replay', label: '后退 10 秒', onActivate: handlers.onBack10 }),
    transportButton({ key: 'player:toggle', iconName: 'pause', label: '播放 / 暂停', onActivate: handlers.onToggle }),
    transportButton({ key: 'player:forward10', iconName: 'forward', label: '前进 10 秒', onActivate: handlers.onForward10 }),
    pillButton({ key: 'player:episodes', iconName: 'episodes', onActivate: handlers.onEpisodes }),
    pillButton({ key: 'player:speed', iconName: 'speed', onActivate: handlers.onSpeed }),
    pillButton({ key: 'player:quality', iconName: 'quality', onActivate: handlers.onQuality }),
    pillButton({ key: 'player:favorite', iconName: 'heartOutline', onActivate: handlers.onFavorite })
  ]);

  const buildBottom = (session, handlers) => h('footer.player-bottom', {}, [
    h('p.player-source-line', {}, [
      h('span.player-source', { text: Catalog.sourceById(session.show.sourceId).name }),
      h('span.player-episode-short')
    ]),
    h('div.player-title-row', {}, [h('p.player-title-large', { text: session.show.title }), buildControls(handlers)]),
    focusable('button.seek-bar', 'player:seek', handlers.onToggle, [
      h('span.seek-track', {}, [h('span.seek-fill'), h('span.seek-thumb')])
    ]),
    h('p.player-times', {}, [h('span.time-current', { text: '0:00' }), h('span.time-remain', { text: '-0:00' })])
  ]);

  /**
   * 构建播放器界面层。
   * @param {object} session 播放器会话
   * @param {Object<string, Function>} handlers 控件回调
   * @returns {HTMLElement}
   */
  const build = (session, handlers) => h('div.player-chrome', {}, [
    buildTop(),
    h('div.player-center', {}, [h('span.player-state', {}, [icon('play')]), h('span.player-osd')]),
    buildBottom(session, handlers)
  ]);

  const setText = (root, selector, text) => { root.querySelector(selector).textContent = text; };

  /** 根据会话刷新集数、倍速、画质、收藏等静态信息。 */
  const updateLabels = (session) => {
    const { root, show, episode } = session;
    const total = Catalog.playableEpisodes(show);
    setText(root, '.player-episode-short', `${DEMO_SEASON_LABEL} · 第${episode}集 / 共 ${total} 集`);
    setText(root, '.player-quality-badge', session.quality.toUpperCase());
    setText(root, '[data-focus="player:episodes"] .player-pill-text', '选集');
    setText(root, '[data-focus="player:speed"] .player-pill-text', speedText(session.speed));
    setText(root, '[data-focus="player:quality"] .player-pill-text', session.quality.toUpperCase());
    const isFavorite = Store.isFavorite(show.id);
    const favorite = root.querySelector('[data-focus="player:favorite"]');
    favorite.classList.toggle('is-active', isFavorite);
    favorite.querySelector('.icon').replaceWith(icon(isFavorite ? 'heart' : 'heartOutline'));
    setText(favorite, '.player-pill-text', isFavorite ? '已收藏' : '收藏');
  };

  /** 刷新时间、进度条与播放/暂停图标。 */
  const updateTime = ({ root, video }) => {
    const duration = Number.isFinite(video.duration) ? video.duration : 0;
    const ratio = duration > 0 ? video.currentTime / duration : 0;
    root.querySelector('.seek-bar').style.setProperty('--progress', String(ratio));
    setText(root, '.time-current', formatTime(video.currentTime));
    setText(root, '.time-remain', `-${formatTime(duration - video.currentTime)}`);
  };

  const updatePlayState = ({ root, video }) => {
    root.classList.toggle('is-paused', video.paused);
    root.querySelector('[data-focus="player:toggle"] .icon').replaceWith(icon(video.paused ? 'play' : 'pause'));
  };

  /** 画面中央短暂显示提示，如「+10 秒」。 */
  const flash = (session, text) => {
    const osd = session.root.querySelector('.player-osd');
    osd.textContent = text;
    osd.classList.add('is-visible');
    clearTimeout(session.osdTimer);
    session.osdTimer = setTimeout(() => osd.classList.remove('is-visible'), OSD_DURATION_MS);
  };

  return { build, updateLabels, updateTime, updatePlayState, flash, speedText };
})();

const PlayerPanels = (() => {
  /**
   * 选集面板：与详情页共用选集组件，打开时聚焦当前集。
   * @param {object} session
   * @param {(episode: number) => void} onPick
   */
  const openEpisodes = (session, onPick) => {
    const { show } = session;
    const container = h('div.player-episode-panel');
    let handle = null;
    const render = (state) => {
      const picker = episodePicker({
        show, keyPrefix: 'player-ep', state, currentEpisode: session.episode,
        onChange: (next) => { const key = Focus.currentKey(); render(next); Focus.focusKey(key); },
        onPick: (episode) => { handle.close(); onPick(episode); }
      });
      container.replaceChildren(picker);
    };
    render(defaultPickerState(show, session.episode));
    handle = Overlay.open({ title: `选集 · 共${Catalog.playableEpisodes(show)}集`, subtitle: Catalog.statusLabel(show), content: [container] });
    Focus.focusKey(`player-ep:ep:${session.episode}`);
  };

  /** 倍速：原版预设 0.75 / 1.0 / 1.25 / 1.5 / 2.0 / 3.0。 */
  const openSpeed = (session, onSelect) => Overlay.menu({
    title: '倍速',
    subtitle: '选 1.0× 即恢复原速',
    options: PLAYER_SPEEDS.map((speed) => ({
      key: `speed:${speed}`,
      label: PlayerChrome.speedText(speed),
      isSelected: speed === session.speed,
      onSelect: () => onSelect(speed)
    }))
  });

  /** 画质与线路：原版文案「切换后保持集数与进度」。 */
  const openQuality = (session, { onQuality, onLine }) => Overlay.menu({
    title: '画质与线路',
    subtitle: '切换后保持集数与进度',
    options: [
      ...PLAYER_QUALITIES.map((quality) => ({
        key: `quality:${quality.id}`, label: quality.id, detail: quality.size,
        isSelected: quality.id === session.quality, onSelect: () => onQuality(quality.id)
      })),
      ...Catalog.linesFor(session.show).map((line) => ({
        key: `line:${line.id}`, label: line.name, detail: line.id === session.lineId ? '当前线路' : `${line.episodes} 集`,
        isSelected: line.id === session.lineId, onSelect: () => onLine(line)
      }))
    ]
  });

  return { openEpisodes, openSpeed, openQuality };
})();
