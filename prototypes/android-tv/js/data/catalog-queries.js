/* 目录查询：只返回已安装且已启用片源下的内容，片源开关会实时影响首页、搜索与找剧。 */
const Catalog = (() => {
  const HERO_SIZE = 5;
  /* 原版选集分组：300 集以内每 30 集一组（30 集以内即一组）；600 以内每 50 集；更多每 60 集 */
  const EPISODE_GROUP_RULES = [
    { maxTotal: 300, size: 30 },
    { maxTotal: 600, size: 50 },
    { maxTotal: Infinity, size: 60 }
  ];

  const installedSources = () => CATALOG_SOURCES.filter((source) => !source.isInstallable || Store.listInstalledExtras().includes(source.id));
  const enabledSources = () => installedSources().filter(Store.isSourceEnabled);
  const visibleShows = () => {
    const enabledIds = new Set(enabledSources().map((source) => source.id));
    return CATALOG_SHOWS.filter((show) => enabledIds.has(show.sourceId));
  };
  const byHeat = (shows) => [...shows].sort((a, b) => b.heat - a.heat);
  const isUpdating = (show) => show.updatedTo !== null;
  /** 片源的第一个榜（如「全部榜单」「全部」「最新」）代表该片源全部内容。 */
  const isAllBoard = (sourceId, board) => CATALOG_SOURCES.find((entry) => entry.id === sourceId)?.boards[0] === board;
  const showById = (id) => CATALOG_SHOWS.find((show) => show.id === id) ?? null;

  /**
   * 剧集是否属于已安装且已启用的片源；停用片源后，继续观看、收藏、历史同步隐藏。
   * @param {string} showId
   */
  const isShowVisible = (showId) => {
    const show = showById(showId);
    return Boolean(show) && enabledSources().some((source) => source.id === show.sourceId);
  };

  /**
   * 某片源某子榜下的剧集；子榜为该片源第一个榜（全部）时返回全部。
   * @param {string} sourceId
   * @param {string} board
   */
  const showsForBoard = (sourceId, board) => {
    const isAll = isAllBoard(sourceId, board);
    return visibleShows().filter((show) => show.sourceId === sourceId && (isAll || show.board === board));
  };

  /**
   * 首页货架：热播榜 / 新剧榜 / 完结佳作，空货架不返回。
   * @returns {Array<{ id: string, title: string, shows: object[] }>}
   */
  const shelvesFor = (sourceId, board) => {
    const shows = showsForBoard(sourceId, board);
    const newest = [...shows].sort((a, b) => b.year - a.year || Number(isUpdating(b)) - Number(isUpdating(a)));
    return [
      { id: 'hot', title: `${isAllBoard(sourceId, board) ? '' : board}热播榜`, shows: byHeat(shows) },
      { id: 'new', title: '新剧榜', shows: newest },
      { id: 'done', title: '完结佳作', shows: byHeat(shows.filter((show) => !isUpdating(show))) }
    ].filter((shelf) => shelf.shows.length > 0);
  };

  const matchesQuery = (show, query) => {
    const lowered = query.toLowerCase();
    return show.title.includes(query) || show.initials.includes(lowered)
      || show.cast.some((name) => name.includes(query)) || show.genres.includes(query) || show.desc.includes(query);
  };

  /**
   * 搜索：标题、拼音首字母、演员、题材、简介；多片源结果合并为一个列表（与原版一致，不按片源分组）。
   * @param {string} query
   * @param {string[]|null} [sourceIds] 指定片源，null 表示全站
   */
  const search = (query, sourceIds = null) => {
    const trimmed = query.trim();
    if (!trimmed) return [];
    return byHeat(visibleShows().filter((show) => (!sourceIds || sourceIds.includes(show.sourceId)) && matchesQuery(show, trimmed)));
  };

  const FILTER_MATCHERS = {
    board: (show, value) => show.board === value,
    genre: (show, value) => show.genres.includes(value),
    year: (show, value) => String(show.year) === value,
    status: (show, value) => (value === '连载中' ? isUpdating(show) : !isUpdating(show))
  };

  /**
   * 找剧筛选：filters 形如 { genre: '都市' }，未出现的维度视为「全部」。
   * @param {Object<string,string>} filters
   */
  const discover = (filters) => byHeat(visibleShows().filter((show) =>
    Object.entries(filters).every(([dimension, value]) => !value || FILTER_MATCHERS[dimension](show, value))));

  /**
   * 选集区间，如 [{ label: '1-30', start: 1, end: 30 }]。
   * @param {number} total 可播集数
   */
  const episodeGroups = (total) => {
    const { size } = EPISODE_GROUP_RULES.find((rule) => total <= rule.maxTotal);
    return Array.from({ length: Math.ceil(total / size) }, (_, index) => {
      const start = index * size + 1;
      const end = Math.min(total, start + size - 1);
      return { label: `${start}-${end}`, start, end };
    });
  };

  return {
    installedSources,
    enabledSources,
    showsForBoard,
    shelvesFor,
    search,
    discover,
    episodeGroups,
    isShowVisible,
    showById,
    allSources: () => CATALOG_SOURCES,
    sourceById: (id) => CATALOG_SOURCES.find((source) => source.id === id) ?? null,
    heroFor: (sourceId, board) => byHeat(showsForBoard(sourceId, board)).slice(0, HERO_SIZE),
    ranking: () => byHeat(visibleShows()),
    playableEpisodes: (show) => show.updatedTo ?? show.episodes,
    statusLabel: (show) => (isUpdating(show) ? `更新至 ${show.updatedTo} 集` : `全 ${show.episodes} 集`),
    linesFor: (show) => [
      { id: 'main', name: '默认线路', episodes: show.updatedTo ?? show.episodes },
      { id: 'backup', name: '备用线路', episodes: show.updatedTo ?? show.episodes }
    ],
    clipFor: (show) => DEMO_CLIPS[show.clip]
  };
})();
