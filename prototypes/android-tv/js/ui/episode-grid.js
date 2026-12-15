/* 选集组件：线路 → 区间 → 正序/倒序 → 集数网格（原版 DetailScreen 选集抽屉的顺序）。
 * 纯构建函数，状态由调用方保存；详情页与播放器选集面板共用。 */

/** @typedef {{ lineId: string, rangeIndex: number, isDescending: boolean }} EpisodePickerState */

/**
 * 默认选集状态：区间定位到当前集所在分组。
 * @param {object} show
 * @param {number} currentEpisode
 * @returns {EpisodePickerState}
 */
const defaultPickerState = (show, currentEpisode) => {
  const groups = Catalog.episodeGroups(Catalog.playableEpisodes(show));
  const rangeIndex = Math.max(0, groups.findIndex((group) => currentEpisode >= group.start && currentEpisode <= group.end));
  return { lineId: Catalog.linesFor(show)[0].id, rangeIndex, isDescending: false };
};

/** 选集区的一行：可选的行首标签 + 一组 Chip（单独成区，上下移动时记住位置）。 */
const pickerRow = ({ zone, label, children }) => h('div.picker-row', { data: { row: '' } }, [
  label ? h('span.picker-label', { text: label }) : null,
  h('div.picker-chips', { data: { zone } }, children)
]);

/** 线路 Chip：带集数，选中即切换线路。 */
const lineChips = ({ show, keyPrefix, state, onChange }) => Catalog.linesFor(show).map((line) => chip(line.name, {
  key: `${keyPrefix}:line:${line.id}`,
  isSelected: line.id === state.lineId,
  count: line.episodes,
  onActivate: () => onChange({ ...state, lineId: line.id })
}));

/** 区间 Chip（如 1-30）+ 正序 / 倒序切换；倒序时区间也倒排。 */
const rangeChips = ({ show, keyPrefix, state, onChange }) => {
  const groups = Catalog.episodeGroups(Catalog.playableEpisodes(show));
  const chips = groups.map((group, index) => chip(group.label, {
    key: `${keyPrefix}:range:${index}`,
    isSelected: index === state.rangeIndex,
    onActivate: () => onChange({ ...state, rangeIndex: index })
  }));
  const orderChip = chip(state.isDescending ? '倒序' : '正序', {
    key: `${keyPrefix}:order`,
    onActivate: () => onChange({ ...state, isDescending: !state.isDescending })
  });
  return [...(state.isDescending ? chips.reverse() : chips), orderChip];
};

/** 单集格：当前集带标记，Enter 播放该集。 */
const episodeCell = ({ number, keyPrefix, currentEpisode, onPick }) => {
  const isCurrent = number === currentEpisode;
  const cell = focusable(`button.episode-cell${isCurrent ? '.is-current' : ''}`, `${keyPrefix}:ep:${number}`, () => onPick(number), [
    h('span', { text: String(number) })
  ]);
  cell.setAttribute('aria-label', `第 ${number} 集${isCurrent ? '（当前）' : ''}`);
  return cell;
};

/**
 * 构建选集区。
 * @param {{ show: object, keyPrefix: string, state: EpisodePickerState, currentEpisode: number, onChange: Function, onPick: Function }} options
 * @returns {HTMLElement}
 */
const episodePicker = ({ show, keyPrefix, state, currentEpisode, onChange, onPick }) => {
  const groups = Catalog.episodeGroups(Catalog.playableEpisodes(show));
  const { start, end } = groups[Math.min(state.rangeIndex, groups.length - 1)];
  const numbers = Array.from({ length: end - start + 1 }, (_, index) => start + index);
  const ordered = state.isDescending ? numbers.reverse() : numbers;
  return h('div.episode-picker', {}, [
    pickerRow({ zone: `${keyPrefix}:lines`, label: `线路 · 共 ${Catalog.linesFor(show).length} 条`, children: lineChips({ show, keyPrefix, state, onChange }) }),
    pickerRow({ zone: `${keyPrefix}:ranges`, label: '', children: rangeChips({ show, keyPrefix, state, onChange }) }),
    h('ol.episode-grid', { data: { row: '', zone: `${keyPrefix}:grid` } },
      ordered.map((number) => h('li', {}, [episodeCell({ number, keyPrefix, currentEpisode, onPick })])))
  ]);
};
