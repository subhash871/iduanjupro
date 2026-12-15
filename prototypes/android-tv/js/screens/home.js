/* 首页：顶部片源 Tab +「频道」入口、子榜 Chip、Hero 轮播、继续观看、榜单货架。
 * 原版：HomeScreen.kt 顶部 Tab（H:2043-2153）、插件页布局（H:2342-2547）、货架（H:2612-2690）、
 * 继续观看（H:2698-2800）、空状态（H:753-769）。
 * 页内状态：entry.state = { sourceId, board, heroIndex }；Tab 与子榜都用 Enter 切换。 */
(() => {
  const RANKED_COUNT = 3;
  const CONTINUE_LIMIT = 10;
  const DEFAULT_BOARD_TITLE = '热播榜';
  const tabKey = (sourceId) => `home:tab:${sourceId}`;
  const boardKey = (board) => `home:board:${board}`;

  /** 给元素加显式方向目标（焦点引擎的 data-nav-* 覆盖），返回元素本身。 */
  const withNav = (element, direction, key) => {
    element.dataset[`nav${direction}`] = key;
    return element;
  };

  /**
   * 解析页内状态：片源被停用或子榜不存在时回落到第一个。
   * @returns {{ source: object, board: string }|null} 没有启用任何片源时返回 null
   */
  const resolveContext = (entry) => {
    const sources = Catalog.enabledSources();
    const source = sources.find(({ id }) => id === entry.state.sourceId) ?? sources[0];
    if (!source) return null;
    if (source.id !== entry.state.sourceId) entry.state.heroIndex = 0;
    const board = source.boards.includes(entry.state.board) ? entry.state.board : source.boards[0];
    Object.assign(entry.state, { sourceId: source.id, board });
    return { source, board };
  };

  /** 切换片源 / 子榜前把各行滚回行首、清掉分区记忆（Router.refresh 按 DOM 快照恢复）。 */
  const resetRowMemory = (root) => {
    root.querySelectorAll('[data-scroll-x]').forEach((track) => { track.scrollLeft = 0; });
    root.querySelectorAll('[data-last-focus]').forEach((zone) => { delete zone.dataset.lastFocus; });
  };

  const applyState = (entry, patch) => {
    Object.assign(entry.state, patch, { heroIndex: 0 });
    resetRowMemory(entry.root);
    Router.refresh();
  };

  const selectSource = (entry, sourceId) => {
    if (sourceId === entry.state.sourceId) return;
    applyState(entry, { sourceId, board: Catalog.sourceById(sourceId).boards[0] });
  };

  const selectBoard = (entry, board) => {
    if (board !== entry.state.board) applyState(entry, { board });
  };

  /** 「频道」弹层：列出已启用片源，选中后跳到对应 Tab 并把焦点放在该 Tab 上。 */
  const openChannels = (entry) => Overlay.menu({
    title: '频道',
    subtitle: '选择片源，直接跳到对应的 Tab',
    options: Catalog.enabledSources().map((source) => ({
      key: source.id,
      label: source.name,
      detail: `${source.kind} · ${source.boards.length} 个榜单`,
      isSelected: source.id === entry.state.sourceId,
      onSelect: () => {
        selectSource(entry, source.id);
        Focus.focusKey(tabKey(source.id));
      }
    }))
  });

  const sourceTab = (entry, source) => {
    const isSelected = source.id === entry.state.sourceId;
    const tab = focusable(`button.top-tab${isSelected ? '.is-selected' : ''}`, tabKey(source.id), () => selectSource(entry, source.id), [source.name]);
    tab.setAttribute('role', 'tab');
    tab.setAttribute('aria-selected', String(isSelected));
    return withNav(tab, 'Down', boardKey(entry.state.board));
  };

  /** 顶栏：片源文字 Tab（下移固定落到选中的子榜）+ 右侧「频道」按钮。 */
  const topBar = (entry) => h('header.home-top', { data: { row: '' } }, [
    h('div.top-tabs.home-tabs', { attrs: { role: 'tablist', 'aria-label': '片源' }, data: { zone: 'home:tabs' } },
      Catalog.enabledSources().map((source) => sourceTab(entry, source))),
    withNav(focusable('button.btn.is-glass.home-channels', 'home:channels', () => openChannels(entry), [
      icon('filter'),
      h('span', { text: '频道' })
    ]), 'Down', boardKey(entry.state.board))
  ]);

  /**
   * 子榜 Chip 行：上移固定回到选中的片源 Tab；有 Hero 时下移进入「查看详情」
   * （Hero 按钮在高卡片的底部，按几何会被下方货架抢走）。
   */
  const boardRow = (entry, { source, hasHero }) => h('div.chip-row.home-boards', { data: { row: '', zone: 'home:boards' } },
    source.boards.map((board) => {
      const element = withNav(chip(board, {
        key: boardKey(board),
        isSelected: board === entry.state.board,
        onActivate: () => selectBoard(entry, board)
      }), 'Up', tabKey(source.id));
      return hasHero ? withNav(element, 'Down', HomeHero.KEY_DETAIL) : element;
    }));

  /** 继续观看：只保留属于已启用片源的记录；没有记录时不显示。 */
  const continueShelf = () => {
    const records = Store.listHistory()
      .filter(({ showId }) => Catalog.isShowVisible(showId))
      .slice(0, CONTINUE_LIMIT);
    if (records.length === 0) return null;
    return shelf({
      id: 'continue',
      title: '继续观看',
      className: '.home-continue',
      action: { label: '全部', key: 'home:continue:all', onActivate: () => Router.push('history') },
      cards: records.map((progress) => continueCard(progress, { key: `home:continue:${progress.showId}` }))
    });
  };

  /** 榜单货架：热播榜前三名带排名徽标，「全部」进通用网格页。 */
  const boardShelf = (source, { id, title, shows }) => shelf({
    id,
    title,
    action: {
      label: '全部',
      key: `home:shelf:${id}:all`,
      onActivate: () => Router.push('collection', { title: `${source.name} · ${title}`, showIds: shows.map((show) => show.id) })
    },
    cards: shows.map((show, index) => posterCard(show, {
      key: `home:shelf:${id}:${show.id}`,
      rank: id === 'hot' && index < RANKED_COUNT ? index + 1 : 0
    }))
  });

  const tabRoot = (children) => h('section.is-tab.home-screen', { data: { scrollY: '', scrollKey: 'page' } }, children);

  /** 没有启用任何片源时的空状态（原版 H:753-769）。 */
  const emptyPage = () => {
    HomeHero.dispose();
    return tabRoot([
      h('div.ambient-glow'),
      h('div.home-empty', {}, [emptyState({
        title: '暂未安装片源插件',
        message: 'App 保持纯净，不内置任何片源。请前往片源管理导入插件包或添加订阅。',
        action: { label: '前往安装插件', key: 'home:empty:install', onActivate: () => Router.push('sources') }
      })])
    ]);
  };

  const mountHome = (entry) => {
    const context = resolveContext(entry);
    if (!context) return emptyPage();
    const { source, board } = context;
    const shelves = Catalog.shelvesFor(source.id, board);
    const heroRow = HomeHero.build(entry, {
      picks: Catalog.heroFor(source.id, board),
      boardTitle: shelves[0]?.title ?? DEFAULT_BOARD_TITLE,
      navUpKey: boardKey(board)
    });
    const root = tabRoot([
      HomeHero.glow(),
      topBar(entry),
      boardRow(entry, { source, hasHero: Boolean(heroRow) }),
      heroRow,
      continueShelf(),
      ...shelves.map((boardShelfSpec) => boardShelf(source, boardShelfSpec))
    ]);
    root.addEventListener('tv:focus', HomeHero.handleFocus);
    return root;
  };

  Router.register('home', {
    mount: mountHome,
    initialFocus: () => HomeHero.KEY_DETAIL,
    onKey: (event) => HomeHero.handleKey(event),
    unmount: () => HomeHero.dispose()
  });
})();
