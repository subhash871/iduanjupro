/* 多端同步的智能合并，对齐原版 AppBackup 的「最后写入为准 + 删除墓碑」：
 * - 同一部剧的进度取 updatedAt 较新的一条；同一部收藏取 addedAt 较新的一条；
 * - 两端墓碑取较晚的删除时间；删除时间不早于记录时间的记录视为已删除，不会被同步回来。
 * 纯函数，不读写存储。 */
const SyncMerge = (() => {
  const unionKeys = (a, b) => [...new Set([...Object.keys(a), ...Object.keys(b)])];

  const mergeTimestamps = (local = {}, remote = {}) =>
    Object.fromEntries(unionKeys(local, remote).map((id) => [id, Math.max(local[id] ?? 0, remote[id] ?? 0)]));

  const newerProgress = (local, remote) => {
    if (!local) return remote;
    if (!remote) return local;
    return remote.updatedAt > local.updatedAt ? remote : local;
  };

  const mergeHistory = (local, remote, buried) => {
    const kept = unionKeys(local, remote)
      .map((id) => newerProgress(local[id], remote[id]))
      .filter((record) => !(buried[record.showId] >= record.updatedAt));
    return {
      history: Object.fromEntries(kept.map((record) => [record.showId, record])),
      pulled: kept.filter((record) => record !== local[record.showId]),
      removedCount: Object.keys(local).filter((id) => !kept.some((record) => record.showId === id)).length
    };
  };

  const mergeFavorites = (local, remote, buried) => {
    const merged = new Map(local.map((entry) => [entry.showId, entry]));
    remote.forEach((entry) => {
      const mine = merged.get(entry.showId);
      if (!mine || entry.addedAt > mine.addedAt) merged.set(entry.showId, entry);
    });
    const kept = [...merged.values()]
      .filter((entry) => !(buried[entry.showId] >= entry.addedAt))
      .sort((a, b) => b.addedAt - a.addedAt);
    return {
      favorites: kept,
      pulled: kept.filter((entry) => !local.includes(entry)),
      removedCount: local.filter((entry) => !kept.some((survivor) => survivor.showId === entry.showId)).length
    };
  };

  /**
   * 合并本机资料库与云端快照。
   * @param {{ history: object, favorites: object[], tombstones: object }} local 本机资料库（Store.exportLibrary）
   * @param {{ history?: object, favorites?: object[], tombstones?: object }} remote 云端 sync.idjbackup 快照
   * @returns {{ library: object, summary: { pulledProgress: object[], pulledFavorites: object[], removedCount: number } }}
   */
  const merge = (local, remote) => {
    const tombstones = {
      history: mergeTimestamps(local.tombstones.history, remote.tombstones?.history),
      favorites: mergeTimestamps(local.tombstones.favorites, remote.tombstones?.favorites)
    };
    const history = mergeHistory(local.history, remote.history ?? {}, tombstones.history);
    const favorites = mergeFavorites(local.favorites, remote.favorites ?? [], tombstones.favorites);
    return {
      library: { history: history.history, favorites: favorites.favorites, tombstones },
      summary: {
        pulledProgress: history.pulled,
        pulledFavorites: favorites.pulled,
        removedCount: history.removedCount + favorites.removedCount
      }
    };
  };

  /**
   * 合并结果的一句话摘要，如「拉取 2 条进度、1 部收藏，同步 1 条删除」。
   * @param {{ pulledProgress: object[], pulledFavorites: object[], removedCount: number }} summary
   */
  const describe = ({ pulledProgress, pulledFavorites, removedCount }) => {
    const pulled = [
      pulledProgress.length > 0 ? `${pulledProgress.length} 条进度` : '',
      pulledFavorites.length > 0 ? `${pulledFavorites.length} 部收藏` : ''
    ].filter(Boolean);
    const parts = [
      pulled.length > 0 ? `拉取 ${pulled.join('、')}` : '',
      removedCount > 0 ? `同步 ${removedCount} 条删除` : ''
    ].filter(Boolean);
    return parts.length > 0 ? parts.join('，') : '两端已是最新';
  };

  return { merge, describe };
})();
