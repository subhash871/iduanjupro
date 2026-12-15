/* 资料库二级页：观看历史、我的收藏、通用网格。对应原版 ui/library/LibraryListScreen.kt（L:81-302）。
 * 页面骨架、空状态与数据读取来自 mine.js 的 LibraryKit。 */
(() => {
  const HISTORY_EMPTY_KEY = 'history:empty:home';
  const FAVORITES_EMPTY_KEY = 'favorites:empty:home';

  /** 删除某项后应聚焦的相邻项：优先后一项，没有则前一项。 */
  const neighborOf = (ids, removedId) => {
    const index = ids.indexOf(removedId);
    return ids[index + 1] ?? ids[index - 1] ?? null;
  };

  /* ---------- 观看历史 ---------- */

  const removeRecord = (showId) => {
    const nextId = neighborOf(LibraryKit.historyRecords().map((record) => record.showId), showId);
    Store.removeHistory(showId);
    Toast.show('已删除观看记录');
    Router.refresh({ fallbackKey: nextId ? `history:row:${nextId}` : HISTORY_EMPTY_KEY });
  };

  const confirmClear = (count) => Overlay.confirm({
    title: '清空全部观看记录？',
    message: '只删除本机的观看进度，收藏不受影响。',
    confirmLabel: `清空 ${count} 条记录`,
    onConfirm: () => {
      Store.clearHistory();
      Toast.show('已清空观看记录');
      Router.refresh({ fallbackKey: HISTORY_EMPTY_KEY });
    }
  });

  /** 原版 HistoryRow：小海报、标题、「看到第N集 · m:ss」、进度条，右侧单独的 ✕。 */
  const historyItem = (record) => {
    const show = Catalog.showById(record.showId);
    const removeButton = focusable('button.icon-btn.history-remove', `history:remove:${show.id}`, () => removeRecord(show.id), [icon('close')]);
    removeButton.setAttribute('aria-label', `删除《${show.title}》的观看记录`);
    return h('li.history-item', { data: { row: '' } }, [
      focusable('button.history-row', `history:row:${show.id}`, () => Actions.resume(show.id), [
        h('span.history-thumb', {}, [posterArt(show)]),
        h('span.history-info', {}, [
          h('span.history-title', { text: show.title }),
          h('span.history-meta', { text: `看到第${record.episode}集 · ${formatTime(record.position)}` }),
          progressBar(progressRatio(record))
        ]),
        h('span.history-ago', { text: formatAgo(record.updatedAt) })
      ]),
      removeButton
    ]);
  };

  const mountHistory = () => {
    const records = LibraryKit.historyRecords();
    const hasRecords = records.length > 0;
    const clearButton = focusable('button.btn.is-glass', 'history:clear', () => confirmClear(records.length), [icon('delete'), '清空']);
    return LibraryKit.subPage('history-page', [
      LibraryKit.pageHeader({
        title: '观看历史',
        subtitle: hasRecords ? `共 ${records.length} 部 · 确认键续播，右侧 ✕ 删除` : '',
        actions: hasRecords ? [clearButton] : []
      }),
      hasRecords
        ? h('ul.history-list', { data: { zone: 'history:list' } }, records.map((record) => historyItem(record)))
        : LibraryKit.libraryEmpty({ key: HISTORY_EMPTY_KEY, title: '还没有观看记录', message: '看过的剧会按最近观看排在这里，可从上次的位置继续' })
    ]);
  };

  const historyInitialFocus = () => {
    const [record] = LibraryKit.historyRecords();
    return record ? `history:row:${record.showId}` : HISTORY_EMPTY_KEY;
  };

  /* ---------- 我的收藏 ---------- */

  const removeFavorite = (showId) => {
    const nextId = neighborOf(LibraryKit.favoriteShows().map((show) => show.id), showId);
    if (Store.isFavorite(showId)) Store.toggleFavorite(showId);
    Toast.show('已移出收藏');
    Router.refresh({ fallbackKey: nextId ? `favorites:${nextId}` : FAVORITES_EMPTY_KEY });
  };

  /** 原版 FavoriteManageCell 的长按菜单（立即播放 / 查看详情 / 移出收藏），电视上改为确认键打开。 */
  const openFavoriteMenu = (show) => {
    const progress = Store.getProgress(show.id);
    Overlay.menu({
      title: show.title,
      subtitle: '收藏操作',
      options: [
        { key: 'play', label: '立即播放', detail: progress ? `续播第 ${progress.episode} 集` : '从第 1 集开始', onSelect: () => Actions.resume(show.id) },
        { key: 'detail', label: '查看详情', detail: Catalog.statusLabel(show), onSelect: () => Actions.openDetail(show.id) },
        { key: 'remove', label: '移出收藏', onSelect: () => removeFavorite(show.id) }
      ]
    });
  };

  /* 网格页不指定 initialFocus：Router 回落到 DOM 中第一个可聚焦元素，即第一张卡或空状态按钮。 */
  const mountFavorites = () => {
    const shows = LibraryKit.favoriteShows();
    const cards = shows.map((show) => posterCard(show, { key: `favorites:${show.id}`, onActivate: () => openFavoriteMenu(show) }));
    return LibraryKit.subPage('favorites-page', [
      LibraryKit.pageHeader({ title: `我的收藏 · ${shows.length}`, subtitle: shows.length > 0 ? '按收藏时间排列 · 确认键打开操作菜单' : '' }),
      shows.length > 0
        ? LibraryKit.posterGrid('favorites:grid', cards)
        : LibraryKit.libraryEmpty({ key: FAVORITES_EMPTY_KEY, title: '还没有收藏', message: '在详情页或播放页按 ♥ 收藏喜欢的剧' })
    ]);
  };

  /* ---------- 通用网格（首页货架「全部」） ---------- */

  const mountCollection = ({ params: { title = '全部', showIds = [] } }) => {
    const shows = showIds.map((id) => Catalog.showById(id)).filter(Boolean);
    return LibraryKit.subPage('collection-page', [
      LibraryKit.pageHeader({ title, subtitle: `共 ${shows.length} 部` }),
      shows.length > 0
        ? LibraryKit.posterGrid('collection:grid', shows.map((show) => posterCard(show, { key: `collection:${show.id}` })))
        : LibraryKit.libraryEmpty({ key: 'collection:empty:home', title: '暂时没有内容', message: '对应片源可能已停用，可在「我的 › 片源管理」中重新开启' })
    ]);
  };

  Router.register('history', { mount: mountHistory, initialFocus: historyInitialFocus });
  Router.register('favorites', { mount: mountFavorites });
  Router.register('collection', { mount: mountCollection });
})();
