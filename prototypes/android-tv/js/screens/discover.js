/* 找剧 Tab（原版 CategoryScreen）：顶部文字 Tab「榜单 / 筛选找片」，两种模式共用一个页面。
 * 页内状态：entry.state.mode（rank | filter）、sourceId、board、filters；返回时由路由按状态重绘并恢复焦点与滚动。 */
const DiscoverScreen = (() => {
  const MODES = [
    { id: 'rank', label: '榜单' },
    { id: 'filter', label: '筛选找片' }
  ];
  const DEFAULT_MODE = MODES[0].id;

  const tabKey = (mode) => `discover:tab:${mode}`;

  /** 合并状态并原地重绘（焦点 key 保持不变）。 */
  const update = (entry, changes, { shouldResetScroll = false } = {}) => {
    Object.assign(entry.state, changes);
    Router.refresh();
    if (shouldResetScroll) entry.root.scrollTop = 0;
  };

  /** 当前片源与子榜；所选片源被停用或子榜不存在时回落到第一个。 */
  const resolveBoard = (entry) => {
    const sources = Catalog.enabledSources();
    const source = sources.find(({ id }) => id === entry.state.sourceId) ?? sources[0] ?? null;
    const board = source?.boards.includes(entry.state.board) ? entry.state.board : source?.boards[0];
    return { sources, source, board };
  };

  const modeTabs = (entry) => h('nav.top-tabs.discover-tabs', {
    attrs: { 'aria-label': '找剧方式' },
    data: { zone: 'discover:tabs', lastFocus: tabKey(entry.state.mode) }
  }, MODES.map(({ id, label }) => {
    const isSelected = id === entry.state.mode;
    const tab = focusable(`button.top-tab${isSelected ? '.is-selected' : ''}`, tabKey(id),
      () => (isSelected ? null : update(entry, { mode: id }, { shouldResetScroll: true })), [label]);
    tab.setAttribute('aria-pressed', String(isSelected));
    return tab;
  }));

  const rankContent = (entry) => {
    const { sources, source, board } = resolveBoard(entry);
    if (!source) return [emptyState({ title: '暂无已启用的片源', message: '到「我的 → 片源管理」启用片源后再来看榜单' })];
    return DiscoverPanels.rankPanel({
      sources,
      source,
      board,
      onSource: (sourceId) => update(entry, { sourceId, board: null }),
      onBoard: (nextBoard) => update(entry, { sourceId: source.id, board: nextBoard })
    });
  };

  const filterContent = (entry) => DiscoverPanels.filterPanel({
    filters: entry.state.filters,
    onSelect: (dimensionId, value) => update(entry, { filters: { ...entry.state.filters, [dimensionId]: value } }),
    onReset: () => update(entry, { filters: {} })
  });

  const mount = (entry) => {
    entry.state.mode ??= DEFAULT_MODE;
    entry.state.filters ??= {};
    const isRankMode = entry.state.mode === 'rank';
    return h(`section.is-tab.discover-page.is-${entry.state.mode}`, { data: { scrollY: '', scrollKey: 'page' } }, [
      h('div.ambient-glow'),
      h('header.discover-header', { data: { row: '' } }, [modeTabs(entry)]),
      ...(isRankMode ? rankContent(entry) : filterContent(entry))
    ]);
  };

  return { mount, initialFocus: (entry) => tabKey(entry.state.mode) };
})();

Router.register('discover', DiscoverScreen);
