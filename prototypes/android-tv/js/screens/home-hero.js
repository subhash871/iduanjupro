/* 首页 Hero 轮播：左侧海报，右侧「榜名 · TOP n」/ 标题 / 标签 / 两行信息 / 双按钮 / 圆点；
 * 宽屏右侧附「热播速览」，列出接下来的几部（只展示，不可聚焦）。
 * 原版：HomeScreen.kt PosterHero / HeroPage / HeroCta / HeroDots / HeroSideStack（H:2368-2600），
 * 每 6 秒自动轮播。当前序号存在 entry.state.heroIndex，返回上一级重新 mount 时据此复原。 */
const HomeHero = (() => {
  const AUTOPLAY_MS = 6000;
  const SIDE_ROW_COUNT = 3;
  const KEY_DETAIL = 'home:hero:detail';
  const KEY_PLAY = 'home:hero:play';
  const ZONE = 'home:hero';
  let active = null;
  let autoplayTimer = 0;
  let wasFocusInHero = false;

  const pickCount = () => active?.picks.length ?? 0;
  const currentIndex = () => active.entry.state.heroIndex;
  const wrapIndex = (index) => (index + pickCount()) % pickCount();
  const kickerText = (index) => `${active.boardTitle} · TOP ${index + 1}`;

  /** 播放按钮：开始播放 / 继续第 N 集（原版三态文案），有进度时底部嵌一条进度。 */
  const playButton = (show) => {
    const { label, progress } = resumeTarget(show);
    return focusable('button.btn.is-primary.home-hero-play', KEY_PLAY, () => Actions.resume(show.id), [
      icon('play'),
      h('span', { text: label }),
      progress ? progressBar(progressRatio(progress)) : null
    ]);
  };

  const actionButtons = (show) => {
    const buttons = [
      focusable('button.btn.is-glass', KEY_DETAIL, () => Actions.openDetail(show.id), ['查看详情']),
      playButton(show)
    ];
    buttons.forEach((button) => { button.dataset.navUp = active.navUpKey; });
    return h('div.home-hero-actions', {}, buttons);
  };

  const dots = (index) => {
    if (pickCount() <= 1) return null;
    return h('div.home-hero-dots', { attrs: { role: 'img', 'aria-label': `第 ${index + 1} 部，共 ${pickCount()} 部` } },
      active.picks.map((_, dotIndex) => h(`span.home-hero-dot${dotIndex === index ? '.is-current' : ''}`)));
  };

  const infoColumn = (show, index) => h('div.home-hero-info', {}, [
    h('p.home-hero-kicker', {}, [h('span.home-hero-sparkle', { attrs: { 'aria-hidden': 'true' }, text: '✦' }), kickerText(index)]),
    h('h2.home-hero-title', { text: show.title }),
    h('div.home-hero-tags', {}, show.genres.map((genre) => tag(genre))),
    h('p.home-hero-meta', { text: `${show.episodes} 集 · ${formatHeat(show.heat)}热度` }),
    h('p.home-hero-meta', { text: `${show.genres[0]} · ${Catalog.statusLabel(show)} · ${show.studio}` }),
    h('div.home-hero-footer', {}, [actionButtons(show), dots(index)])
  ]);

  const heroCard = (enterDirection) => {
    const index = currentIndex();
    const show = active.picks[index];
    const card = h('article.home-hero', { attrs: { style: paletteStyle(show), 'aria-label': `${kickerText(index)}：${show.title}` }, data: { zone: ZONE } }, [
      h('div.home-hero-poster', {}, [posterArt(show)]),
      infoColumn(show, index)
    ]);
    if (enterDirection) card.dataset.enter = enterDirection;
    return card;
  };

  /** 「热播速览」：当前之后的几部，顺序与按右键切换的顺序一致。 */
  const sideRow = (pickIndex) => {
    const show = active.picks[pickIndex];
    return h('li.home-side-row', {}, [
      h('span.home-side-thumb', { attrs: { style: paletteStyle(show), 'aria-hidden': 'true' } }),
      h('span.home-side-rank', { text: String(pickIndex + 1) }),
      h('span.home-side-text', {}, [
        h('span.home-side-name', { text: show.title }),
        h('span.home-side-meta', { text: `${show.genres[0]} · ${show.episodes} 集` })
      ])
    ]);
  };

  const sideStack = (enterDirection) => {
    const rowCount = Math.min(SIDE_ROW_COUNT, pickCount() - 1);
    const upcoming = Array.from({ length: rowCount }, (_, offset) => wrapIndex(currentIndex() + offset + 1));
    const aside = h('aside.home-hero-side', { attrs: { 'aria-label': '热播速览' } }, [
      h('header.home-side-header', {}, [
        h('h3.home-side-title', { text: '热播速览' }),
        h('span.home-side-board', { text: active.boardTitle }),
        h('span.home-side-hint', { attrs: { 'aria-hidden': 'true' }, text: '◀ ▶ 切换' })
      ]),
      h('ol.home-side-list', {}, upcoming.map(sideRow))
    ]);
    if (enterDirection) aside.dataset.enter = enterDirection;
    return aside;
  };

  const heroRow = (enterDirection = '') => {
    const isSolo = pickCount() <= 1;
    return h(`div.home-hero-row${isSolo ? '.is-solo' : ''}`, { data: { row: '' } }, [
      heroCard(enterDirection),
      isSolo ? null : sideStack(enterDirection)
    ]);
  };

  /**
   * 页面氛围光：取当前 Hero 的配色（原版 AmbientGlow 的位置与半径）。
   * @param {{ isEntering?: boolean }} [options] 轮播切换时新图层淡入
   * @returns {HTMLElement}
   */
  const glow = ({ isEntering = false } = {}) => {
    if (pickCount() === 0) return h('div.ambient-glow');
    const style = paletteStyle(active.picks[currentIndex()]);
    return h(`div.ambient-glow.home-glow${isEntering ? '.is-entering' : ''}`, { attrs: { style } });
  };

  /** 新氛围光叠在旧图层上淡入，淡入结束后移除旧图层（只动 opacity）。 */
  const swapGlow = (root) => {
    const previous = [...root.querySelectorAll('.home-glow')];
    const next = glow({ isEntering: true });
    previous.at(-1).after(next);
    next.addEventListener('animationend', () => previous.forEach((layer) => layer.remove()), { once: true });
  };

  /** 切到相邻一部：替换 Hero 行，保留分区记忆；焦点原本在 Hero 内时回到同一个按钮。 */
  const showPick = (delta) => {
    const root = active.entry.root;
    const oldRow = root.querySelector('.home-hero-row');
    const focusKey = oldRow.contains(Focus.current()) ? Focus.currentKey() : null;
    const lastFocus = oldRow.querySelector('[data-zone]').dataset.lastFocus;
    active.entry.state.heroIndex = wrapIndex(currentIndex() + delta);
    const newRow = heroRow(delta > 0 ? 'next' : 'prev');
    if (lastFocus) newRow.querySelector('[data-zone]').dataset.lastFocus = lastFocus;
    oldRow.replaceWith(newRow);
    swapGlow(root);
    if (focusKey) Focus.focusKey(focusKey);
  };

  const isFocusInHero = () => Boolean(active?.entry.root?.querySelector('.home-hero')?.contains(Focus.current()));

  /** 页面被二级页遮住、弹层打开或焦点停在 Hero 内时暂停，避免目标跳走。 */
  const isAutoplayPaused = () => {
    const root = active?.entry.root;
    return !root?.isConnected || root.hidden || Boolean(Overlay.topRoot()) || isFocusInHero();
  };

  const scheduleAutoplay = () => {
    clearTimeout(autoplayTimer);
    if (pickCount() > 1) autoplayTimer = setTimeout(handleAutoplayTick, AUTOPLAY_MS);
  };

  /* 首页离开或被二级页盖住时停表；返回首页重新构建 Hero 时再启动 */
  const handleAutoplayTick = () => {
    const root = active?.entry.root;
    if (!root?.isConnected || root.hidden) return;
    if (!isAutoplayPaused()) showPick(1);
    scheduleAutoplay();
  };

  /**
   * 构建 Hero 行并接管自动轮播（重复调用会重置计时）。
   * @param {object} entry 首页路由条目，读写 entry.state.heroIndex
   * @param {{ picks: object[], boardTitle: string, navUpKey: string }} context 轮播剧集、榜名、按钮上移目标
   * @returns {HTMLElement|null} 没有可展示的剧时返回 null
   */
  const build = (entry, { picks, boardTitle, navUpKey }) => {
    active = { entry, picks, boardTitle, navUpKey };
    wasFocusInHero = false;
    if (picks.length === 0) {
      clearTimeout(autoplayTimer);
      return null;
    }
    entry.state.heroIndex = Math.min(entry.state.heroIndex ?? 0, picks.length - 1);
    scheduleAutoplay();
    return heroRow();
  };

  /**
   * 遥控器左右键：第一个按钮按左键切上一部（已是第一部时交还给焦点引擎，便于进入侧栏），
   * 最后一个按钮按右键切下一部（循环）。
   * @param {KeyboardEvent} event
   * @returns {boolean} 是否已处理
   */
  const handleKey = (event) => {
    if (pickCount() <= 1) return false;
    const focusKey = Focus.currentKey();
    const isPrevious = event.key === 'ArrowLeft' && focusKey === KEY_DETAIL && currentIndex() > 0;
    const isNext = event.key === 'ArrowRight' && focusKey === KEY_PLAY;
    if (!isPrevious && !isNext) return false;
    showPick(isNext ? 1 : -1);
    return true;
  };

  /**
   * 页面根节点的 tv:focus 监听：焦点离开 Hero 时重新开始 6 秒计时。
   * @param {CustomEvent} event
   */
  const handleFocus = (event) => {
    const isInHero = Boolean(event.target.closest('.home-hero'));
    if (wasFocusInHero && !isInHero) scheduleAutoplay();
    wasFocusInHero = isInHero;
  };

  /** 离开首页（切 Tab）时清掉定时器。 */
  const dispose = () => {
    clearTimeout(autoplayTimer);
    active = null;
  };

  return { KEY_DETAIL, KEY_PLAY, build, glow, handleKey, handleFocus, dispose };
})();
