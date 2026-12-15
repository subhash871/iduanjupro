/* 详情页：信息区（来源、标题、集数与出品方、热度与收藏、主按钮三态 + 收藏 + 简介、标签、主演）+ 选集区。
 * 对应原版 ui/detail/DetailScreen.kt；电视端把选集网格直接铺在信息区下方，下移即可选集。 */
(() => {
  const DETAIL_KEY_PREFIX = 'detail';

  /** 演员列表：数据里漫剧用「配音：」标注，统一去掉前缀，避免拼出「主演：配音：顾舟」。 */
  const castLabel = (show) => show.cast.map((name) => name.replace(/^配音：/, '')).join(' / ');

  const detailActions = (show) => {
    const { label, progress } = resumeTarget(show);
    const isFavorite = Store.isFavorite(show.id);
    const playButton = focusable('button.btn.is-light.detail-play', 'detail:play', () => Actions.resume(show.id), [
      icon('play'),
      h('span.detail-play-text', {}, [
        h('span', { text: label }),
        progress ? progressBar(progressRatio(progress)) : null
      ])
    ]);
    const favoriteButton = focusable(`button.icon-btn${isFavorite ? '.is-active' : ''}`, 'detail:favorite', () => toggleDetailFavorite(show), [
      icon(isFavorite ? 'heart' : 'heartOutline')
    ]);
    favoriteButton.setAttribute('aria-label', isFavorite ? '取消收藏' : '收藏');
    const introButton = focusable('button.btn.is-glass', 'detail:intro', () => openIntro(show), ['简介']);
    return h('div.detail-actions', { data: { zone: 'detail:actions' } }, [playButton, favoriteButton, introButton]);
  };

  const toggleDetailFavorite = (show) => {
    const isFavorite = Store.toggleFavorite(show.id);
    Toast.show(isFavorite ? `已收藏《${show.title}》` : '已移出收藏');
    Router.refresh();
  };

  /** 原版简介「展开 / 收起」在电视上改为弹层阅读全文。 */
  const openIntro = (show) => {
    let handle = null;
    const closeButton = focusable('button.btn.is-glass', 'intro:close', () => handle.close(), ['关闭']);
    handle = Overlay.open({
      title: show.title,
      subtitle: `主演：${castLabel(show)}`,
      content: [h('p.sheet-message', { text: show.desc }), h('div.sheet-actions', {}, [closeButton])]
    });
  };

  const detailInfo = (show) => {
    const source = Catalog.sourceById(show.sourceId);
    return h('div.detail-info', {}, [
      h('span.detail-source', { text: source.name }),
      h('h2.detail-title', { text: show.title }),
      h('p.detail-meta', { text: `${Catalog.statusLabel(show)} · ${show.studio}` }),
      h('p.detail-stats', { text: `${formatHeat(show.heat)}热度 · ${show.favorites}万收藏 · ${show.year}` }),
      detailActions(show),
      h('div.detail-tags', {}, show.genres.map(tag)),
      h('p.detail-cast', { text: `主演：${castLabel(show)}` }),
      h('p.detail-desc', { text: show.desc })
    ]);
  };

  const detailEpisodes = (entry, show) => {
    const progress = Store.getProgress(show.id);
    entry.state.picker ??= defaultPickerState(show, progress?.episode ?? 1);
    const total = Catalog.playableEpisodes(show);
    return h('section.detail-episodes', { data: { row: '' } }, [
      h('header.section-header', {}, [
        h('h2.section-title', { text: `全部选集（${total}）` }),
        h('span.detail-episodes-status', { text: progress ? `看到第 ${progress.episode} 集 · ${Catalog.statusLabel(show)}` : Catalog.statusLabel(show) })
      ]),
      episodePicker({
        show,
        keyPrefix: DETAIL_KEY_PREFIX,
        state: entry.state.picker,
        currentEpisode: progress?.episode ?? 0,
        onChange: (next) => { entry.state.picker = next; Router.refresh(); },
        onPick: (episode) => Actions.play(show.id, episode, entry.state.picker.lineId)
      })
    ]);
  };

  Router.register('detail', {
    mount: (entry) => {
      const show = Catalog.showById(entry.params.showId);
      return h('section.detail-screen', { attrs: { style: paletteStyle(show) }, data: { scrollY: '', scrollKey: 'page' } }, [
        h('div.detail-backdrop', { attrs: { 'aria-hidden': 'true' } }),
        h('div.detail-hero', { data: { row: '' } }, [h('div.detail-poster', {}, [posterArt(show)]), detailInfo(show)]),
        detailEpisodes(entry, show)
      ]);
    },
    initialFocus: () => 'detail:play'
  });
})();
