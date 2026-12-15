/* 搜索 Tab（原版 SearchScreen）：左栏输入框 + 屏幕键盘，右栏秒选片源条 + 落地页 / 实时结果。
 * 页内状态：entry.state.query 查询串；entry.state.sourceId 秒选片源，null 表示「全站并发」。 */
const SearchScreen = (() => {
  const ALL_SOURCES_LABEL = '全站并发';
  const DEFAULT_PLACEHOLDER = '搜索短剧 / 演员';
  const INITIALS_HINT = '支持拼音首字母，如 XYGL → 雪夜归来的掌门';
  const MIN_SOURCES_FOR_STRIP = 2;

  const sourceKey = (sourceId) => `search:source:${sourceId ?? 'all'}`;
  const activeSource = (entry) => Catalog.enabledSources().find((source) => source.id === entry.state.sourceId) ?? null;
  const resultsFor = (entry, query = entry.state.query) => Catalog.search(query, activeSource(entry) ? [entry.state.sourceId] : null);

  /** 原版占位：选定片源时为「搜索 X（共 N 个片源）」。 */
  const placeholderFor = (source) =>
    (source ? `搜索 ${source.name}（共 ${Catalog.enabledSources().length} 个片源）` : DEFAULT_PLACEHOLDER);

  /**
   * 状态变化后原地重绘并保持焦点；原焦点元素已不存在时落到 fallbackKey。
   * @param {object} entry 路由条目
   * @param {{ fallbackKey?: string, shouldResetScroll?: boolean }} [options]
   */
  const rerender = (entry, { fallbackKey = SearchKeyboard.FIRST_KEY, shouldResetScroll = false } = {}) => {
    Router.refresh({ fallbackKey });
    if (shouldResetScroll) entry.root.scrollTop = 0;
  };

  const applyEdit = (entry, edit) => {
    const nextQuery = edit(entry.state.query);
    if (nextQuery === entry.state.query) return;
    entry.state.query = nextQuery;
    rerender(entry, { shouldResetScroll: true });
  };

  /** 历史 / 发现词填入输入框，焦点落到第一个结果（无结果时回键盘）。 */
  const pickQuery = (entry, query) => {
    entry.state.query = query;
    const [first] = resultsFor(entry, query);
    rerender(entry, { fallbackKey: first ? SearchPanels.resultKey(first.id) : SearchKeyboard.FIRST_KEY, shouldResetScroll: true });
  };

  const selectSource = (entry, sourceId) => {
    if (entry.state.sourceId === sourceId) return;
    entry.state.sourceId = sourceId;
    rerender(entry, { shouldResetScroll: true });
  };

  const confirmClearHistory = (entry) => Overlay.confirm({
    title: '删除全部历史搜索？',
    message: '删除后无法恢复，搜索发现与实时排行不受影响。',
    confirmLabel: '全部删除',
    onConfirm: () => {
      Store.clearSearches();
      rerender(entry, { fallbackKey: 'search:discovery:0' });
    }
  });

  const inputBox = (query, source) => h('div.search-input', { attrs: { role: 'searchbox', 'aria-label': '搜索' } }, [
    icon('search'),
    query ? h('span.search-input-text', { text: query }) : null,
    h('span.search-caret', { attrs: { 'aria-hidden': 'true' } }),
    query ? null : h('span.search-input-placeholder', { text: placeholderFor(source) })
  ]);

  /** 原版 v1.0.8 秒选片源条：「全站并发」+ 各已启用片源，单选；选中项预置为分区记忆。 */
  const sourceStrip = (entry, source) => {
    const sources = Catalog.enabledSources();
    if (sources.length < MIN_SOURCES_FOR_STRIP) return null;
    const selectedId = source?.id ?? null;
    const options = [{ id: null, name: ALL_SOURCES_LABEL }, ...sources];
    return h('div.search-sources', { data: { row: '' } }, [
      h('span.search-sources-label', { text: '秒选片源' }),
      h('div.chip-row', { data: { zone: 'search:sources', lastFocus: sourceKey(selectedId) } }, options.map(({ id, name }) =>
        chip(name, { key: sourceKey(id), isSelected: id === selectedId, onActivate: () => selectSource(entry, id) })))
    ]);
  };

  const mainPanel = (entry, source) => {
    const { query } = entry.state;
    if (!query) {
      return SearchPanels.landing({ onPick: (term) => pickQuery(entry, term), onClearHistory: () => confirmClearHistory(entry) });
    }
    return SearchPanels.results({ query, sourceLabel: source?.name ?? ALL_SOURCES_LABEL, shows: resultsFor(entry) });
  };

  const mount = (entry) => {
    entry.state.query ??= '';
    entry.state.sourceId ??= null;
    const source = activeSource(entry);
    return h('section.is-tab.search-page', { data: { scrollY: '', scrollKey: 'page' } }, [
      h('div.ambient-glow'),
      h('div.search-layout', {}, [
        h('aside.search-side', {}, [
          inputBox(entry.state.query, source),
          SearchKeyboard.build((edit) => applyEdit(entry, edit)),
          h('p.search-hint', { text: INITIALS_HINT })
        ]),
        h('div.search-main', {}, [sourceStrip(entry, source), mainPanel(entry, source)])
      ])
    ]);
  };

  const centerY = (rect) => (rect.top + rect.bottom) / 2;

  /**
   * 引擎横移要求纵向重叠；键盘行尾右移没有重叠目标时，跨栏落到右栏视口内纵向最近的元素。
   * @param {object} entry 路由条目
   * @returns {boolean} 是否发生移动
   */
  const crossToMainPanel = (entry) => {
    const fromY = centerY(Focus.current().getBoundingClientRect());
    const viewport = entry.root.getBoundingClientRect();
    const distance = (el) => Math.abs(centerY(el.getBoundingClientRect()) - fromY);
    const [nearest] = [...entry.root.querySelectorAll('.search-main [data-focus]')]
      .filter((el) => {
        const rect = el.getBoundingClientRect();
        return rect.height > 0 && rect.bottom > viewport.top && rect.top < viewport.bottom;
      })
      .sort((a, b) => distance(a) - distance(b));
    return Focus.focus(nearest ?? null);
  };

  /** 电脑物理键：字母数字直接输入，Backspace 有输入时删字，否则交给全局返回；键盘行尾右移跨到右栏。 */
  const handleKey = (event, entry) => {
    if (event.key === 'ArrowRight' && Focus.current()?.closest('.search-keyboard')) {
      return Focus.move('right') || crossToMainPanel(entry);
    }
    const edit = SearchKeyboard.editForEvent(event, entry.state.query);
    if (!edit) return false;
    applyEdit(entry, edit);
    return true;
  };

  return { mount, initialFocus: () => SearchKeyboard.FIRST_KEY, onKey: handleKey };
})();

Router.register('search', SearchScreen);
