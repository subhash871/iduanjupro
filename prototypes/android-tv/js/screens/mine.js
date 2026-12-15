/* 「我的」一级 Tab：账号卡、继续观看、我的收藏、功能分组。对应原版 ui/profile/ProfileScreen.kt（PR:125-357），
 * 其中「数据备份与迁移」分组对应 PR:195-218。
 * 同时提供资料库二级页（library.js）共用的页面骨架与数据读取：LibraryKit。 */
const LibraryKit = (() => {
  const TOP_SNAP_MARGIN_REM = 5;

  const remToPx = (rem) => rem * parseFloat(getComputedStyle(document.documentElement).fontSize);
  const scrollBehavior = () => (matchMedia('(prefers-reduced-motion: reduce)').matches ? 'auto' : 'smooth');

  /**
   * 焦点所在行能完整落在第一屏时把页面滚回顶部，让不可聚焦的页头（账号卡、标题）保持可见。
   * @param {HTMLElement} root 可纵向滚动的页面根元素
   * @returns {HTMLElement} root 本身
   */
  const keepHeaderVisible = (root) => {
    root.addEventListener('tv:focus', ({ target }) => {
      if (root.scrollTop === 0) return;
      const row = target.closest('[data-row]') ?? target;
      const bottom = row.getBoundingClientRect().bottom - root.getBoundingClientRect().top + root.scrollTop;
      if (bottom + remToPx(TOP_SNAP_MARGIN_REM) <= root.clientHeight) root.scrollTo({ top: 0, behavior: scrollBehavior() });
    });
    return root;
  };

  /**
   * 二级页根元素：全宽（侧栏隐藏）、可纵向滚动并记住滚动位置。
   * @param {string} className 页面专属类名
   * @param {Array<HTMLElement|null>} children
   * @returns {HTMLElement}
   */
  const subPage = (className, children) =>
    keepHeaderVisible(h(`section.sub-page.${className}`, { data: { scrollY: '', scrollKey: 'page' } }, children));

  /**
   * 二级页标题区：左侧标题与说明，右侧操作按钮（返回由遥控器返回键负责）。
   * @param {{ title: string, subtitle?: string, actions?: HTMLElement[] }} options
   * @returns {HTMLElement}
   */
  const pageHeader = ({ title, subtitle, actions = [] }) => h('header.page-header', { data: { row: '' } }, [
    h('div.page-heading', {}, [
      h('h2.page-title', { text: title }),
      subtitle ? h('p.page-subtitle', { text: subtitle }) : null
    ]),
    actions.length > 0 ? h('div.page-actions', { data: { zone: 'page:actions' } }, actions) : null
  ]);

  /** 空状态的「去首页看看」：逐级返回到一级页，再切到首页。 */
  const returnToHome = () => {
    for (let depth = Router.depth(); depth > 1; depth -= 1) Router.back();
    if (Router.depth() === 1) Router.switchTab('home');
  };

  /**
   * 资料库空状态：带一个可聚焦按钮，保证页面上始终有焦点。
   * @param {{ key: string, title: string, message: string }} options
   * @returns {HTMLElement}
   */
  const libraryEmpty = ({ key, title, message }) => h('div.library-empty', { data: { row: '' } }, [
    emptyState({ title, message, action: { label: '去首页看看', key, onActivate: returnToHome } })
  ]);

  /**
   * 海报网格（收藏、通用网格）。网格不加 data-row，滚动跟随单张卡片。
   * @param {string} zone 分区名
   * @param {HTMLElement[]} cards
   * @returns {HTMLElement}
   */
  const posterGrid = (zone, cards) => h('ul.poster-grid.library-grid', { data: { zone } }, cards.map((card) => h('li', {}, [card])));

  /** @returns {object[]} 按收藏时间倒序的剧集，忽略目录里已不存在的条目 */
  const favoriteShows = () => [...Store.listFavorites()]
    .sort((a, b) => b.addedAt - a.addedAt)
    .filter(({ showId }) => Catalog.isShowVisible(showId))
    .map(({ showId }) => Catalog.showById(showId));

  /** @returns {object[]} 观看记录（最近在前），只保留已启用片源下的剧 */
  const historyRecords = () => Store.listHistory().filter(({ showId }) => Catalog.isShowVisible(showId));

  return { keepHeaderVisible, subPage, pageHeader, libraryEmpty, posterGrid, favoriteShows, historyRecords };
})();

(() => {
  const CONTINUE_LIMIT = 10;
  const FAVORITES_LIMIT = 6;
  const APP_VERSION = '1.0.8';
  const FOOTNOTE = '所有数据由本机直连上游；观看记录和收藏保存在本机，可通过 WebDAV 与手机多端同步。';

  const accountStat = (label, value) => h('span.account-stat', {}, [
    h('span.account-stat-value', { text: value }),
    h('span.account-stat-label', { text: label })
  ]);

  /** 顶部账号卡：品牌圆标 + 名称 + 本机数据概览，只展示不聚焦。 */
  const accountCard = (historyCount, favoriteCount) => h('header.account-card', {}, [
    h('span.account-mark', { attrs: { 'aria-hidden': 'true' }, text: 'i' }),
    h('div.account-text', {}, [
      h('h2.account-name', { text: 'i短剧' }),
      h('p.account-note', { text: '演示账号 · 本地数据' })
    ]),
    h('div.account-stats', {}, [
      accountStat('观看记录', String(historyCount)),
      accountStat('收藏', String(favoriteCount)),
      accountStat('已启用片源', `${Catalog.enabledSources().length}/${Catalog.installedSources().length}`)
    ])
  ]);

  /** 原版 ContinueShelf：没有观看记录时整行隐藏。 */
  const continueShelf = (records) => (records.length === 0 ? null : shelf({
    id: 'mine-continue',
    title: '继续观看',
    cards: records.slice(0, CONTINUE_LIMIT).map((record) => continueCard(record, { key: `mine:continue:${record.showId}` })),
    action: { label: '全部', key: 'mine:continue:all', onActivate: () => Router.push('history') }
  }));

  /** 原版 favoritesBlock：前 6 部 +「管理 · 全部 N」；没有收藏时给出提示。 */
  const favoritesShelf = (shows) => {
    const cards = shows.slice(0, FAVORITES_LIMIT).map((show) => posterCard(show, { key: `mine:fav:${show.id}` }));
    const hint = h('p.mine-fav-hint', { text: '在详情页或播放页按 ♥ 收藏，喜欢的剧会出现在这里' });
    return shelf({
      id: 'mine-favorites',
      title: '我的收藏',
      cards: cards.length > 0 ? cards : [hint],
      action: { label: shows.length > 0 ? `管理 · 全部 ${shows.length}` : '全部 0', key: 'mine:fav:all', onActivate: () => Router.push('favorites') }
    });
  };

  const rowTrailing = (text) => h('span.row-trailing', {}, [text ? h('span', { text }) : null, icon('chevronRight')]);

  /** 原版 GroupItem：小标题 + 虚线分组卡，卡内每行可聚焦。 */
  const settingsGroup = ({ id, title, rows }) => h('section.mine-group', {}, [
    h('h3.mine-group-title', { text: title }),
    h('div.list-group', { data: { zone: `mine:group:${id}` } }, rows)
  ]);

  /** 原版 backupGroupBlock：WebDAV 多端同步、导出完整备份、从备份文件恢复（电视上没有文件管理器）。 */
  const backupGroup = () => settingsGroup({ id: 'backup', title: '数据备份与迁移', rows: [
    listRow({ key: 'mine:row:webdav', iconName: 'cloudUpload', title: 'WebDAV 多端同步', subtitle: 'iOS / Android 双向合并进度、收藏与已装插件', trailing: rowTrailing(Sync.statusBadge()), onActivate: () => Router.push('sync') }),
    listRow({ key: 'mine:row:export', iconName: 'file', title: '导出完整备份（.idjbackup）', subtitle: '打包观看进度、收藏与删除记录', onActivate: () => Toast.show(Sync.exportBackup()) }),
    listRow({ key: 'mine:row:restore', iconName: 'restore', title: '从备份文件恢复', subtitle: '智能合并导入，不覆盖本机更新的观看进度', onActivate: () => Toast.show('电视上请用 WebDAV 多端同步迁移数据') })
  ] });

  const libraryGroup = (historyCount, favoriteCount) => settingsGroup({ id: 'library', title: '资料库', rows: [
    listRow({ key: 'mine:row:history', iconName: 'history', title: '观看历史', subtitle: '续看进度可通过 WebDAV 多端同步', trailing: rowTrailing(historyCount > 0 ? String(historyCount) : ''), onActivate: () => Router.push('history') }),
    listRow({ key: 'mine:row:favorites', iconName: 'heart', title: '我的收藏', subtitle: '播放、查看详情或移出收藏', trailing: rowTrailing(String(favoriteCount)), onActivate: () => Router.push('favorites') })
  ] });

  const manageGroup = () => settingsGroup({ id: 'manage', title: '片源与更新', rows: [
    listRow({ key: 'mine:row:sources', iconName: 'extension', title: '片源管理', subtitle: '开关片源、添加插件', trailing: rowTrailing(`${Catalog.installedSources().length} 个片源`), onActivate: () => Router.push('sources') }),
    listRow({ key: 'mine:row:update', iconName: 'refresh', title: '检查更新', subtitle: '当前版本', trailing: rowTrailing(APP_VERSION), onActivate: () => Toast.show('已是最新版本（演示）') })
  ] });

  const confirmReset = () => Overlay.confirm({
    title: '重置演示数据？',
    message: '将清空本机保存的观看记录、收藏、搜索历史、片源开关与播放设置，然后重新载入原型。',
    confirmLabel: '重置并重新载入',
    onConfirm: () => {
      Store.clearAll();
      location.reload();
    }
  });

  const demoGroup = () => settingsGroup({ id: 'demo', title: '演示数据', rows: [
    listRow({ key: 'mine:row:reset', iconName: 'delete', title: '重置演示数据', subtitle: '清空观看记录、收藏与片源设置', isDanger: true, onActivate: confirmReset })
  ] });

  const mount = () => {
    const records = LibraryKit.historyRecords();
    const shows = LibraryKit.favoriteShows();
    return LibraryKit.keepHeaderVisible(h('section.is-tab.mine-page', { data: { scrollY: '', scrollKey: 'page' } }, [
      accountCard(records.length, shows.length),
      continueShelf(records),
      favoritesShelf(shows),
      h('div.mine-groups', { data: { row: '' } }, [backupGroup(), libraryGroup(records.length, shows.length), manageGroup(), demoGroup()]),
      h('p.mine-footnote', { text: `${FOOTNOTE} i短剧 ${APP_VERSION}` })
    ]));
  };

  /** 首次进入：有观看记录落在第一张继续观看卡，其次第一部收藏，最后「观看历史」行。 */
  const initialFocus = () => {
    const [record] = LibraryKit.historyRecords();
    if (record) return `mine:continue:${record.showId}`;
    const [show] = LibraryKit.favoriteShows();
    return show ? `mine:fav:${show.id}` : 'mine:fav:all';
  };

  Router.register('mine', { mount, initialFocus });
})();
