/* 本地状态：收藏、观看历史（续看进度）、搜索历史、片源开关。
 * 持久化到 localStorage；不可用时（隐私模式等）退化为内存存储。 */
const Store = (() => {
  const STORAGE_PREFIX = 'idj-tv-prototype:v1:';
  const MAX_SEARCH_HISTORY = 10;
  const LOCAL_DEVICE = '这台电视';
  const sessionCache = new Map();
  let hasWarned = false;

  const warnOnce = (message) => {
    if (!hasWarned) console.warn(message);
    hasWarned = true;
  };

  /** 存储值的结构须与默认值一致（数组 / 普通对象 / 基本类型），否则视为损坏。 */
  const isSameShape = (value, fallback) => (Array.isArray(fallback)
    ? Array.isArray(value)
    : typeof value === typeof fallback && value !== null && !Array.isArray(value));

  /** 本会话写过的值优先，写入失败时也能读到最新值；本地值损坏时回退默认值。 */
  const read = (name, fallback) => {
    if (sessionCache.has(name)) return sessionCache.get(name);
    try {
      const raw = localStorage.getItem(STORAGE_PREFIX + name);
      const value = raw === null ? fallback : JSON.parse(raw);
      return isSameShape(value, fallback) ? value : fallback;
    } catch (error) {
      warnOnce(`读取本地状态 ${name} 失败，改用默认值：${error.message}`);
      return fallback;
    }
  };

  const write = (name, value) => {
    sessionCache.set(name, value);
    try {
      localStorage.setItem(STORAGE_PREFIX + name, JSON.stringify(value));
    } catch (error) {
      warnOnce(`写入本地状态 ${name} 失败，本次会话仅保留在内存：${error.message}`);
    }
  };

  /** 清空原型写入的全部本地状态（「我的 → 重置演示数据」）。 */
  const clearAll = () => {
    sessionCache.clear();
    try {
      Object.keys(localStorage).filter((key) => key.startsWith(STORAGE_PREFIX)).forEach((key) => localStorage.removeItem(key));
    } catch (error) {
      warnOnce(`清空本地状态失败：${error.message}`);
    }
  };

  /** @typedef {{ showId: string, episode: number, position: number, duration: number, updatedAt: number, device: string }} Progress */
  /** @typedef {{ history: Object<string, Progress>, favorites: Array<{ showId: string, addedAt: number }>, tombstones: { history: Object<string, number>, favorites: Object<string, number> } }} Library */

  const EMPTY_TOMBSTONES = { history: {}, favorites: {} };

  /** 删除留下墓碑（删除时间），多端同步时比墓碑旧的记录不会被同步回来。 */
  const buryAll = (kind, showIds) => {
    const tombstones = read('tombstones', EMPTY_TOMBSTONES);
    const now = Date.now();
    const buried = Object.fromEntries(showIds.map((showId) => [showId, now]));
    write('tombstones', { ...tombstones, [kind]: { ...tombstones[kind], ...buried } });
  };

  /**
   * 记录本机的观看进度（同一部剧只保留最近一条）。
   * @param {{ showId: string, episode: number, position: number, duration: number }} progress
   */
  const saveProgress = ({ showId, episode, position, duration }) => {
    const history = read('history', {});
    const record = { showId, episode, position, duration, updatedAt: Date.now(), device: LOCAL_DEVICE };
    write('history', { ...history, [showId]: record });
  };

  /** @returns {Progress[]} 按最近观看排序 */
  const listHistory = () => Object.values(read('history', {})).sort((a, b) => b.updatedAt - a.updatedAt);

  /** @param {string} showId 删除该剧的观看记录 */
  const removeHistory = (showId) => {
    write('history', Object.fromEntries(Object.entries(read('history', {})).filter(([id]) => id !== showId)));
    buryAll('history', [showId]);
  };

  const clearHistory = () => {
    buryAll('history', Object.keys(read('history', {})));
    write('history', {});
  };

  /**
   * 切换收藏状态。
   * @param {string} showId
   * @returns {boolean} 切换后是否已收藏
   */
  const toggleFavorite = (showId) => {
    const favorites = read('favorites', []);
    const isFavorite = favorites.some((entry) => entry.showId === showId);
    write('favorites', isFavorite
      ? favorites.filter((entry) => entry.showId !== showId)
      : [{ showId, addedAt: Date.now() }, ...favorites]);
    if (isFavorite) buryAll('favorites', [showId]);
    return !isFavorite;
  };

  /** @param {string} query 记入搜索历史（去重、置顶、最多保留 10 条） */
  const addSearch = (query) => {
    const trimmed = query.trim();
    if (!trimmed) return;
    const rest = read('searches', []).filter((entry) => entry !== trimmed);
    write('searches', [trimmed, ...rest].slice(0, MAX_SEARCH_HISTORY));
  };

  /**
   * 片源启用状态；未设置过时取片源自身的默认值。
   * @param {{ id: string, enabledByDefault: boolean }} source
   * @returns {boolean}
   */
  const isSourceEnabled = ({ id, enabledByDefault }) => read('sources', {})[id] ?? enabledByDefault;

  /**
   * @param {string} sourceId
   * @param {boolean} isEnabled 启用或停用片源
   */
  const setSourceEnabled = (sourceId, isEnabled) => write('sources', { ...read('sources', {}), [sourceId]: isEnabled });

  /** @returns {Library} 参与多端同步的资料库：进度、收藏与删除墓碑 */
  const exportLibrary = () => ({
    history: read('history', {}),
    favorites: read('favorites', []),
    tombstones: read('tombstones', EMPTY_TOMBSTONES)
  });

  /** @param {Library} library 用合并后的资料库整体替换本机数据 */
  const importLibrary = ({ history, favorites, tombstones }) => {
    write('history', history);
    write('favorites', favorites);
    write('tombstones', tombstones);
  };

  return {
    LOCAL_DEVICE,
    clearAll,
    saveProgress,
    listHistory,
    removeHistory,
    clearHistory,
    exportLibrary,
    importLibrary,
    getProgress: (showId) => read('history', {})[showId] ?? null,
    toggleFavorite,
    isFavorite: (showId) => read('favorites', []).some((entry) => entry.showId === showId),
    listFavorites: () => read('favorites', []),
    addSearch,
    listSearches: () => read('searches', []),
    clearSearches: () => write('searches', []),
    isSourceEnabled,
    setSourceEnabled,
    listInstalledExtras: () => read('installed', []),
    installExtra: (sourceId) => write('installed', [...new Set([...read('installed', []), sourceId])]),
    getSpeed: () => read('speed', 1),
    setSpeed: (speed) => write('speed', speed),
    isAutoNext: () => read('autoNext', true),
    setAutoNext: (isOn) => write('autoNext', isOn),
    getSyncState: () => read('sync', {}),
    setSyncState: (state) => write('sync', state),
    /* 模拟的 WebDAV 云端文件（sync.idjbackup），与本机数据分开存放 */
    getCloudFile: () => read('cloud', null),
    setCloudFile: (snapshot) => write('cloud', snapshot)
  };
})();
