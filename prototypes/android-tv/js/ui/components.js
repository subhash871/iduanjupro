/* 通用组件：海报、卡片、Chip、货架、列表行、开关、空状态、进度条。
 * 所有可聚焦组件都需要调用方传入稳定的焦点 key，返回上一级时据此恢复位置。 */
const RESUME_MIN_SECONDS = 3;
const RESUME_MAX_RATIO = 0.95;

/** 海报配色写成 CSS 自定义属性（值来自数据，属于动态样式）。 */
const paletteStyle = ({ palette: [c0, c1, c2] }) => `--c0:${c0};--c1:${c1};--c2:${c2}`;

/**
 * CSS 生成的海报：配色渐变 + 竖排剧名 + 左下角集数角标。
 * @param {object} show
 * @param {{ isWide?: boolean, rank?: number }} [options]
 */
const posterArt = (show, { isWide = false, rank = 0 } = {}) =>
  h(`span.poster-art${isWide ? '.is-wide' : ''}`, { attrs: { style: paletteStyle(show) } }, [
    h('span.poster-art-title', { text: show.title }),
    h('span.poster-art-studio', { text: show.studio }),
    rank > 0 ? rankBadge(rank) : null,
    isWide ? null : h('span.poster-badge', { text: Catalog.statusLabel(show) })
  ]);

const RANK_MEDALS = ['is-gold', 'is-silver', 'is-bronze'];
/** 排名徽标：前三名用奖牌色，第 1 名带皇冠。 */
const rankBadge = (rank) => h(`span.rank-badge${rank <= RANK_MEDALS.length ? `.${RANK_MEDALS[rank - 1]}` : ''}`, {}, [
  rank === 1 ? h('span.rank-crown', { attrs: { 'aria-hidden': 'true' }, text: '♛' }) : null,
  h('span.rank-number', { text: String(rank) })
]);

/**
 * 竖版海报卡（3:4），标题与「题材 · N 集」在海报下方。
 * @param {object} show
 * @param {{ key: string, onActivate?: Function, rank?: number, meta?: string }} options
 */
const posterCard = (show, { key, onActivate = () => Actions.openDetail(show.id), rank = 0, meta }) =>
  focusable('button.poster-card', key, onActivate, [
    posterArt(show, { rank }),
    h('span.poster-title', { text: show.title }),
    h('span.poster-meta', { text: meta ?? `${show.genres[0]} · ${show.episodes} 集` })
  ]);

/**
 * 进度条，ratio 取 0–1。
 * @param {number} ratio
 */
const progressBar = (ratio) => h('span.progress', { attrs: { style: `--progress:${Math.min(1, Math.max(0, ratio))}` } }, [h('span.progress-fill')]);

/** 多端同步来的进度标注来源设备，如「 · 来自 iPhone」；本机进度不标。 */
const deviceSuffix = ({ device }) => (device && device !== Store.LOCAL_DEVICE ? ` · 来自 ${device}` : '');

/** 观看进度对应的比例，没有记录时为 0。 */
const progressRatio = (progress) => (progress?.duration > 0 ? progress.position / progress.duration : 0);

/**
 * 继续观看卡（16:9）：海报底图 + 标题 +「看到第N集」+ 进度条。
 * @param {{ showId: string, episode: number, position: number, duration: number }} progress
 * @param {{ key: string, onActivate?: Function }} options
 */
const continueCard = (progress, { key, onActivate }) => {
  const show = Catalog.showById(progress.showId);
  return focusable('button.continue-card', key, onActivate ?? (() => Actions.resume(show.id)), [
    posterArt(show, { isWide: true }),
    h('span.continue-overlay', {}, [
      h('span.continue-title', { text: show.title }),
      h('span.continue-meta', { text: `看到第${progress.episode}集 · ${formatTime(progress.position)}${deviceSuffix(progress)}` }),
      progressBar(progressRatio(progress))
    ]),
    h('span.continue-play', {}, [icon('play')])
  ]);
};

/**
 * Chip：未选为玻璃底，选中为原版的反色胶囊。
 * @param {string} label
 * @param {{ key: string, onActivate: Function, isSelected?: boolean, count?: number|null }} options
 */
const chip = (label, { key, onActivate, isSelected = false, count = null }) => {
  const element = focusable(`button.chip${isSelected ? '.is-selected' : ''}`, key, onActivate, [
    h('span', { text: label }),
    count === null ? null : h('span.chip-count', { text: String(count) })
  ]);
  element.setAttribute('aria-pressed', String(isSelected));
  return element;
};

/**
 * 区块标题。
 * @param {{ title: string }} options
 */
const sectionHeader = ({ title }) => h('header.section-header', {}, [h('h2.section-title', { text: title })]);

/** 行尾的「全部」卡片。 */
const shelfMoreTile = ({ label, key, onActivate }) => focusable('button.shelf-more', key, onActivate, [
  h('span.shelf-more-icon', {}, [icon('chevronRight')]),
  h('span.shelf-more-label', { text: label })
]);

/**
 * 横向货架：一行卡片，左右键在行内移动，上下键在行间移动并记住每行位置。
 * 电视端把原版标题右侧的「全部」改为行尾最后一张卡片，上下移动时不会被标题按钮截走焦点。
 * @param {{ id: string, title: string, cards: HTMLElement[], action?: { label: string, key: string, onActivate: Function }, className?: string }} options
 */
const shelf = ({ id, title, cards, action, className = '' }) => h(`section.shelf${className}`, { data: { row: '' } }, [
  sectionHeader({ title }),
  h('ul.shelf-track', { data: { zone: `shelf:${id}`, scrollX: '', scrollKey: `shelf:${id}` } },
    [...cards, action ? shelfMoreTile(action) : null].filter(Boolean).map((card) => h('li', {}, [card])))
]);

/**
 * 设置 / 管理页的列表行。
 * @param {{ key: string, iconName?: string, title: string, subtitle?: string, trailing?: HTMLElement|null, onActivate: Function, isDanger?: boolean }} options
 */
const listRow = ({ key, iconName, title, subtitle, trailing = null, onActivate, isDanger = false }) =>
  focusable(`button.list-row${isDanger ? '.is-danger' : ''}`, key, onActivate, [
    iconName ? icon(iconName) : null,
    h('span.list-row-text', {}, [
      h('span.list-row-title', { text: title }),
      subtitle ? h('span.list-row-subtitle', { text: subtitle }) : null
    ]),
    trailing ?? icon('chevronRight')
  ]);

/** 开关外观（所在行负责聚焦与切换）。 */
const toggleSwitch = (isOn) => h(`span.switch${isOn ? '.is-on' : ''}`, { attrs: { 'aria-hidden': 'true' } }, [h('span.switch-thumb')]);

/**
 * 空状态：图标圈 + 标题 + 说明 + 可选按钮。
 * @param {{ title: string, message?: string, action?: { label: string, key: string, onActivate: Function } }} options
 */
const emptyState = ({ title, message, action }) => h('div.empty-state', {}, [
  h('span.empty-icon', {}, [icon('folder')]),
  h('p.empty-title', { text: title }),
  message ? h('p.empty-message', { text: message }) : null,
  action ? focusable('button.btn.is-primary', action.key, action.onActivate, [action.label]) : null
]);

/** @param {string} label 题材等只读小标签 */
const tag = (label) => h('span.tag', { text: label });

/**
 * 「继续看」的目标集数与主按钮文案（原版三态：开始播放 / 继续第 N 集 / 继续播放 mm:ss）。
 * 与续播规则一致：可续播时从记录处继续；记录那集已看完则进入下一集；否则从头播放该集。
 * @param {object} show
 * @returns {{ episode: number, label: string, progress: object|null }}
 */
const resumeTarget = (show) => {
  const progress = Store.getProgress(show.id);
  if (!progress) return { episode: 1, label: '开始播放', progress: null };
  const { episode } = progress;
  const isFinished = progress.position >= progress.duration * RESUME_MAX_RATIO;
  if (isFinished && episode < Catalog.playableEpisodes(show)) return { episode: episode + 1, label: `播放第 ${episode + 1} 集`, progress };
  if (show.episodes > 1) return { episode, label: `继续第 ${episode} 集`, progress };
  const label = shouldResumeAt(progress, episode) ? `继续播放 ${formatTime(progress.position)}` : '重新播放';
  return { episode, label, progress };
};

/**
 * 是否从记录的秒数续播：同一集、已看超过 3 秒、未到 95%（与原版一致）。
 * @param {object|null} progress
 * @param {number} episode
 */
const shouldResumeAt = (progress, episode) => Boolean(progress) && progress.episode === episode
  && progress.position > RESUME_MIN_SECONDS && progress.position < progress.duration * RESUME_MAX_RATIO;

/** 页面间跳转的统一入口。 */
const Actions = {
  openDetail: (showId) => Router.push('detail', { showId }),
  play: (showId, episode, lineId) => Router.push('player', { showId, episode, lineId }),
  resume: (showId) => Router.push('player', { showId, episode: resumeTarget(Catalog.showById(showId)).episode })
};
