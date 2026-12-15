/* 找剧页内容块（原版 CategoryScreen）：榜单模式的片源 / 子榜行、前三名大海报、第 4 名起列表；
 * 筛选找片模式的维度行、「已选 · 共 N 部」汇总与结果网格。 */
const DiscoverPanels = (() => {
  const PODIUM_SIZE = 3;
  const TAG_LIMIT = 2;
  const ALL_OPTION_LABEL = '全部';
  const LATEST_YEAR = Math.max(...CATALOG_SHOWS.map((show) => show.year));

  /** 榜单卡片焦点 key：discover:rank:<showId>（前三名与列表行共用） */
  const rankKey = (showId) => `discover:rank:${showId}`;
  /** 筛选结果卡片焦点 key：discover:grid:<showId> */
  const gridKey = (showId) => `discover:grid:${showId}`;
  const filterKey = (dimensionId, value) => `discover:filter:${dimensionId}:${value || 'all'}`;
  const RESET_KEY = 'discover:filter:reset';

  /* 原版 RankRow 的「新剧」标签：当年仍在连载的剧 */
  const isNewShow = (show) => show.year === LATEST_YEAR && show.updatedTo !== null;
  const heatLabel = (show) => `${formatHeat(show.heat)}热度`;
  const byHeat = (shows) => [...shows].sort((a, b) => b.heat - a.heat);

  const showTags = (show) => h('span.discover-tags', {}, [
    isNewShow(show) ? h('span.tag.discover-new-tag', { text: '新剧' }) : null,
    ...show.genres.slice(0, TAG_LIMIT).map((genre) => tag(genre))
  ]);

  /**
   * 行首标签 + Chip 行；选中项预置为分区记忆，从别的行进入时先落在选中项上。
   * @param {{ label: string, zone: string, options: Array<{ key: string, label: string, isNeutral?: boolean, onActivate: Function }>, selectedKey: string }} spec
   * @returns {HTMLElement}
   */
  const chipLine = ({ label, zone, options, selectedKey }) => h('div.discover-chip-line', { data: { row: '' } }, [
    h('span.discover-line-label', { text: label }),
    h('div.chip-row', { data: { zone, lastFocus: selectedKey } }, options.map((option) => {
      const isSelected = option.key === selectedKey;
      const element = chip(option.label, { key: option.key, isSelected, onActivate: option.onActivate });
      element.classList.toggle('is-neutral', isSelected && Boolean(option.isNeutral));
      return element;
    }))
  ]);

  /** 原版 PosterCell(rank)：前三名大海报，带奖牌排名徽标，右侧补充剧名、题材、热度与简介。 */
  const podiumCard = (show, rank) => focusable('button.discover-podium-card', rankKey(show.id), () => Actions.openDetail(show.id), [
    posterArt(show, { rank }),
    h('span.discover-podium-info', {}, [
      h('span.discover-podium-title', { text: show.title }),
      showTags(show),
      h('span.discover-heat', { text: heatLabel(show) }),
      h('span.discover-podium-desc', { text: show.desc })
    ])
  ]);

  /** 原版 RankRow：名次 · 小海报 · 剧名 / 题材或新剧 / 更新状态与热度。 */
  const rankRow = (show, rank) => focusable('button.discover-rank-row', rankKey(show.id), () => Actions.openDetail(show.id), [
    h('span.discover-rank-number', { text: String(rank) }),
    h('span.discover-rank-thumb', {}, [posterArt(show)]),
    h('span.discover-rank-text', {}, [
      h('span.discover-rank-title', { text: show.title }),
      showTags(show),
      h('span.discover-rank-meta', {}, [
        h('span', { text: Catalog.statusLabel(show) }),
        h('span.discover-heat', { text: heatLabel(show) })
      ])
    ])
  ]);

  const rankShows = (shows) => {
    if (shows.length === 0) return [emptyState({ title: '这个榜单暂时没有内容', message: '换个子榜或片源看看' })];
    return [
      h('div.discover-podium', { data: { row: '', zone: 'discover:podium' } },
        shows.slice(0, PODIUM_SIZE).map((show, index) => podiumCard(show, index + 1))),
      h('ul.discover-rank-list', {}, shows.slice(PODIUM_SIZE)
        .map((show, index) => h('li', { data: { row: '' } }, [rankRow(show, index + PODIUM_SIZE + 1)])))
    ];
  };

  /**
   * 榜单模式：片源行（原版插件切换）、子榜行、前三名大海报、第 4 名起列表。
   * @param {{ sources: object[], source: object, board: string, onSource: (sourceId: string) => void, onBoard: (board: string) => void }} options
   * @returns {HTMLElement[]}
   */
  const rankPanel = ({ sources, source, board, onSource, onBoard }) => [
    h('div.discover-switches', {}, [
      chipLine({
        label: '片源',
        zone: 'discover:sources',
        selectedKey: `discover:source:${source.id}`,
        options: sources.map(({ id, name }) => ({ key: `discover:source:${id}`, label: name, onActivate: () => onSource(id) }))
      }),
      chipLine({
        label: '子榜',
        zone: 'discover:boards',
        selectedKey: `discover:board:${board}`,
        options: source.boards.map((name) => ({ key: `discover:board:${name}`, label: name, onActivate: () => onBoard(name) }))
      })
    ]),
    ...rankShows(byHeat(Catalog.showsForBoard(source.id, board)))
  ];

  const dimensionLine = (dimension, selectedValue, onSelect) => chipLine({
    label: dimension.name,
    zone: `discover:dim:${dimension.id}`,
    selectedKey: filterKey(dimension.id, selectedValue),
    options: ['', ...dimension.options].map((value) => ({
      key: filterKey(dimension.id, value),
      label: value || ALL_OPTION_LABEL,
      isNeutral: value === '',
      onActivate: () => onSelect(dimension.id, value)
    }))
  });

  /** 原版 FilterPanel 底部：「已选：… · 共 N 部」+ 重置。 */
  const summaryLine = (filters, count, onReset) => {
    const picks = DISCOVER_DIMENSIONS.map((dimension) => filters[dimension.id]).filter(Boolean);
    return h('div.discover-summary', { data: { row: '' } }, [
      h('p.discover-summary-text', {}, [
        h('span', { text: '已选：' }),
        h('span.discover-summary-picks', { text: picks.length > 0 ? picks.join(' · ') : '全部剧集' }),
        h('span', { text: ` · 共 ${count} 部` })
      ]),
      focusable('button.btn.is-glass.discover-reset', RESET_KEY, onReset, [icon('refresh'), h('span', { text: '重置' })])
    ]);
  };

  /**
   * 筛选找片模式：每个维度一行「全部 + 选项」，汇总行，结果网格。
   * @param {{ filters: Object<string,string>, onSelect: (dimensionId: string, value: string) => void, onReset: Function }} options
   * @returns {HTMLElement[]}
   */
  const filterPanel = ({ filters, onSelect, onReset }) => {
    const shows = Catalog.discover(filters);
    const lines = DISCOVER_DIMENSIONS.map((dimension) => dimensionLine(dimension, filters[dimension.id] ?? '', onSelect));
    /* 最后一个维度下移固定落到「重置」，否则空间导航会越过汇总行直接进网格 */
    lines.at(-1).querySelectorAll('[data-focus]').forEach((element) => { element.dataset.navDown = RESET_KEY; });
    return [
      h('div.discover-filter-card', {}, [...lines, summaryLine(filters, shows.length, onReset)]),
      shows.length === 0
        ? emptyState({ title: '没有符合条件的剧集', message: '放宽一个条件，或按「重置」重新挑选' })
        : h('div.poster-grid.discover-grid', { data: { zone: 'discover:grid' } }, shows.map((show) =>
          posterCard(show, { key: gridKey(show.id), meta: show.genres.slice(0, TAG_LIMIT).join(' · ') })))
    ];
  };

  return { rankPanel, filterPanel };
})();
