/* 搜索页右栏：输入为空时的落地页（历史搜索 / 搜索发现 / 搜索实时排行），有输入时的结果网格。
 * 对应原版 SearchScreen 的 SearchLandingContent、SearchChip、TopRankCard、CompactRankRow 与结果网格。 */
const SearchPanels = (() => {
  const TOP_RANK_COUNT = 3;
  const MEDAL_CLASSES = ['is-gold', 'is-silver', 'is-bronze'];

  /** 结果卡片的焦点 key：search:result:<showId> */
  const resultKey = (showId) => `search:result:${showId}`;
  const rankKey = (showId) => `search:rank:${showId}`;

  const sectionHead = (title) => h('header.section-header', {}, [h('h2.section-title', { text: title })]);

  /** 原版历史搜索：Chip 选中即填入输入框；「全部删除」放在行尾，遥控器右移即可到达。 */
  const historySection = ({ onPick, onClearHistory }) => {
    const terms = Store.listSearches();
    if (terms.length === 0) return null;
    const clearChip = focusable('button.chip', 'search:history:clear', onClearHistory, [
      icon('delete'),
      h('span', { text: '全部删除' })
    ]);
    return h('section', { data: { row: '' } }, [
      sectionHead('历史搜索'),
      h('div.chip-row', { data: { zone: 'search:history' } }, [
        ...terms.map((term) => chip(term, { key: `search:history:${term}`, onActivate: () => onPick(term) })),
        clearChip
      ])
    ]);
  };

  /** 原版搜索发现：带 ·热 / ·荐 标记的安静胶囊。 */
  const discoveryChip = ({ text, query, mark }, index, onPick) => {
    const element = chip(text, { key: `search:discovery:${index}`, onActivate: () => onPick(query) });
    if (mark) element.append(h('span.search-mark', { text: `·${mark}` }));
    return element;
  };

  const discoverySection = (onPick) => h('section', { data: { row: '' } }, [
    sectionHead('搜索发现'),
    h('div.chip-row', { data: { zone: 'search:discovery' } },
      SEARCH_DISCOVERIES.map((item, index) => discoveryChip(item, index, onPick)))
  ]);

  /** 原版 TopRankCard：海报 + 底部奖牌色渐变 + TOPn / 剧名 / 集数与热度。 */
  const topRankCard = (show, rank) => focusable(`button.search-top-card.${MEDAL_CLASSES[rank - 1]}`, rankKey(show.id),
    () => Actions.openDetail(show.id), [
      posterArt(show),
      h('span.search-top-info', {}, [
        h('span.search-top-label', { text: `TOP${rank}` }),
        h('span.search-top-title', { text: show.title }),
        h('span.search-top-meta', { text: `${show.episodes} 集 · ${formatHeat(show.heat)}热度` })
      ])
    ]);

  /** 原版 CompactRankRow：小海报右上角名次 + 剧名 + 热度 / 集数。 */
  const compactRankRow = (show, rank) => focusable('button.search-rank-row', rankKey(show.id),
    () => Actions.openDetail(show.id), [
      h('span.search-rank-thumb', {}, [posterArt(show), h('span.search-rank-number', { text: String(rank) })]),
      h('span.search-rank-text', {}, [
        h('span.search-rank-title', { text: show.title }),
        h('span.search-rank-meta', {}, [
          h('span.search-rank-heat', { text: formatHeat(show.heat) }),
          h('span', { text: `${show.episodes}集` })
        ])
      ])
    ]);

  const rankingSection = () => {
    const shows = Catalog.ranking();
    if (shows.length === 0) return [];
    return [
      h('section', { data: { row: '' } }, [
        sectionHead('搜索实时排行'),
        h('div.search-top-cards', { data: { zone: 'search:top' } },
          shows.slice(0, TOP_RANK_COUNT).map((show, index) => topRankCard(show, index + 1)))
      ]),
      h('ul.search-rank-list', {}, shows.slice(TOP_RANK_COUNT)
        .map((show, index) => h('li', { data: { row: '' } }, [compactRankRow(show, index + TOP_RANK_COUNT + 1)])))
    ];
  };

  /**
   * 落地页：历史搜索（有记录时）、搜索发现、搜索实时排行。
   * @param {{ onPick: (query: string) => void, onClearHistory: Function }} handlers
   * @returns {HTMLElement}
   */
  const landing = (handlers) => h('div.search-landing', {}, [
    historySection(handlers),
    discoverySection(handlers.onPick),
    ...rankingSection()
  ]);

  const openResult = (query, showId) => {
    Store.addSearch(query);
    Actions.openDetail(showId);
  };

  /**
   * 结果页：标题「搜索「q」」+ 当前片源 + 海报网格；无结果时显示空状态。
   * @param {{ query: string, sourceLabel: string, shows: object[] }} options
   * @returns {HTMLElement}
   */
  const results = ({ query, sourceLabel, shows }) => h('div.search-results', {}, [
    h('header.search-results-header', { data: { row: '' } }, [
      h('h2.search-results-title', { text: `搜索「${query}」` }),
      h('p.search-results-source', { text: `当前片源：${sourceLabel}` })
    ]),
    shows.length === 0
      ? emptyState({ title: '无搜索结果', message: '换个关键词，或切换到其他片源试试' })
      : h('div.poster-grid', { data: { zone: 'search:results' } }, shows.map((show) =>
        posterCard(show, { key: resultKey(show.id), onActivate: () => openResult(query, show.id) })))
  ]);

  return { landing, results, resultKey };
})();
