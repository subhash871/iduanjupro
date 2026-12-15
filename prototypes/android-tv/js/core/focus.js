/* 焦点引擎：方向键空间导航、分区记忆、滚动跟随。
 * 可聚焦元素统一标记 data-focus="<稳定 key>"；data-zone 划分行/区，
 * 从区外进入时优先回到该区上次停留的元素（TV 常规行为）。 */
const Focus = (() => {
  const DIRECTIONS = { ArrowUp: 'up', ArrowDown: 'down', ArrowLeft: 'left', ArrowRight: 'right' };
  const EDGE_TOLERANCE_PX = 12;
  const CROSS_GAP_WEIGHT = 4;
  const CENTER_WEIGHT = 0.15;
  const SCROLL_MARGIN_REM = 5;
  let scopes = [];
  let currentEl = null;

  const centerX = (r) => (r.left + r.right) / 2;
  const centerY = (r) => (r.top + r.bottom) / 2;
  const gapBetween = (aStart, aEnd, bStart, bEnd) => Math.max(0, bStart - aEnd, aStart - bEnd);
  const AXES = {
    up: { primary: (f, t) => f.top - t.bottom, cross: (f, t) => gapBetween(f.left, f.right, t.left, t.right), center: (f, t) => Math.abs(centerX(f) - centerX(t)) },
    down: { primary: (f, t) => t.top - f.bottom, cross: (f, t) => gapBetween(f.left, f.right, t.left, t.right), center: (f, t) => Math.abs(centerX(f) - centerX(t)) },
    left: { primary: (f, t) => f.left - t.right, cross: (f, t) => gapBetween(f.top, f.bottom, t.top, t.bottom), center: (f, t) => Math.abs(centerY(f) - centerY(t)) },
    right: { primary: (f, t) => t.left - f.right, cross: (f, t) => gapBetween(f.top, f.bottom, t.top, t.bottom), center: (f, t) => Math.abs(centerY(f) - centerY(t)) }
  };

  const isVisible = (el) => el.getClientRects().length > 0 && !el.closest('[hidden], [inert]');
  const candidates = () => scopes.flatMap((root) => [...root.querySelectorAll('[data-focus]')]).filter(isVisible);
  const remToPx = (rem) => rem * parseFloat(getComputedStyle(document.documentElement).fontSize);
  const scrollBehavior = () => (matchMedia('(prefers-reduced-motion: reduce)').matches ? 'auto' : 'smooth');

  /** 计算候选元素在给定方向上的得分，越小越近；不在该方向返回 Infinity。 */
  const scoreOf = (dir, from, to) => {
    const axis = AXES[dir];
    const primary = axis.primary(from, to);
    if (primary < -EDGE_TOLERANCE_PX) return Infinity;
    return Math.max(primary, 0) + axis.cross(from, to) * CROSS_GAP_WEIGHT + axis.center(from, to) * CENTER_WEIGHT;
  };

  const scrollAxis = (scroller, target, isHorizontal) => {
    const box = scroller.getBoundingClientRect();
    const rect = target.getBoundingClientRect();
    const margin = remToPx(SCROLL_MARGIN_REM);
    const [start, end, boxStart, boxEnd] = isHorizontal
      ? [rect.left, rect.right, box.left, box.right]
      : [rect.top, rect.bottom, box.top, box.bottom];
    const delta = start - margin < boxStart ? start - margin - boxStart : Math.max(0, end + margin - boxEnd);
    if (delta !== 0) scroller.scrollBy({ [isHorizontal ? 'left' : 'top']: delta, behavior: scrollBehavior() });
  };

  /** 让元素进入可视区：横向滚动容器跟随元素，纵向容器跟随其所在行（data-row）。 */
  const ensureVisible = (el) => {
    const rowScroller = el.closest('[data-scroll-x]');
    if (rowScroller) scrollAxis(rowScroller, el, true);
    const pageScroller = el.closest('[data-scroll-y]');
    if (pageScroller) scrollAxis(pageScroller, el.closest('[data-row]') ?? el, false);
  };

  const rememberZone = (el) => {
    const zone = el.closest('[data-zone]');
    if (zone) zone.dataset.lastFocus = el.dataset.focus;
  };

  /**
   * 聚焦指定元素并广播 tv:focus 事件。
   * @param {HTMLElement | null} el
   * @returns {boolean} 是否成功聚焦
   */
  const focusElement = (el) => {
    if (!el) return false;
    currentEl?.classList.remove('is-focused');
    currentEl = el;
    el.classList.add('is-focused');
    el.focus({ preventScroll: true });
    rememberZone(el);
    ensureVisible(el);
    el.dispatchEvent(new CustomEvent('tv:focus', { bubbles: true }));
    return true;
  };

  const findByKey = (key) => candidates().find((el) => el.dataset.focus === key) ?? null;

  /** 进入新分区时，优先恢复该分区上次停留的元素。 */
  const preferZoneMemory = (target) => {
    const zone = target.closest('[data-zone]');
    if (!zone?.dataset.lastFocus || zone.contains(currentEl)) return target;
    const remembered = [...zone.querySelectorAll('[data-focus]')].find((el) => el.dataset.focus === zone.dataset.lastFocus);
    return remembered && isVisible(remembered) ? remembered : target;
  };

  const isHorizontal = (dir) => dir === 'left' || dir === 'right';
  const scrollerOf = (el) => el.closest('[data-scroll-x]');

  /** 被别的横向滚动行裁到可视区外的元素（看不见的卡片）不参与打分。 */
  const isClippedElsewhere = (el) => {
    const scroller = scrollerOf(el);
    if (!scroller || scroller === scrollerOf(currentEl)) return false;
    const box = scroller.getBoundingClientRect();
    const rect = el.getBoundingClientRect();
    return rect.right <= box.left || rect.left >= box.right;
  };

  /**
   * 候选是否可达：
   * - 标记 data-nav-catch-all 的全高入口（侧栏、搜索键盘）只能横向进入，不要求高度重叠；
   *   在入口内部上下移动不会越界，离开只能横向（右移进内容区走 Router.focusContent 恢复）；
   * - 其余横向移动要求与当前元素在纵向上有重叠，行尾不会斜跳到别的行。
   */
  const isReachable = (dir, el, from) => {
    if (isClippedElsewhere(el)) return false;
    const currentCatchAll = currentEl.closest('[data-nav-catch-all]');
    if (currentCatchAll && !isHorizontal(dir)) return currentCatchAll.contains(el);
    const catchAll = el.closest('[data-nav-catch-all]');
    if (catchAll && !catchAll.contains(currentEl)) return isHorizontal(dir);
    if (!isHorizontal(dir) || catchAll) return true;
    return AXES[dir].cross(from, el.getBoundingClientRect()) === 0;
  };

  const explicitTarget = (dir) => {
    const override = currentEl?.dataset[`nav${dir[0].toUpperCase()}${dir.slice(1)}`];
    if (override === undefined) return undefined;
    return override === 'none' ? null : findByKey(override);
  };

  /**
   * 按方向移动焦点。
   * @param {'up'|'down'|'left'|'right'} dir
   * @returns {boolean} 是否发生移动
   */
  const move = (dir) => {
    if (!currentEl || !isVisible(currentEl)) return focusFirst();
    const explicit = explicitTarget(dir);
    if (explicit !== undefined) return focusElement(explicit);
    const from = currentEl.getBoundingClientRect();
    const ranked = candidates()
      .filter((el) => el !== currentEl && isReachable(dir, el, from))
      .map((el) => ({ el, score: scoreOf(dir, from, el.getBoundingClientRect()) }))
      .filter(({ score }) => Number.isFinite(score))
      .sort((a, b) => a.score - b.score);
    return ranked.length > 0 && focusElement(preferZoneMemory(ranked[0].el));
  };

  /** 聚焦作用域内的 [data-autofocus] 或第一个可聚焦元素。 */
  const focusFirst = () => {
    const all = candidates();
    return focusElement(all.find((el) => el.hasAttribute('data-autofocus')) ?? all[0] ?? null);
  };

  /** 记录根元素内所有分区的停留位置，供重新渲染后恢复。 */
  const saveZones = (root) => Object.fromEntries(
    [...root.querySelectorAll('[data-zone][data-last-focus]')].map((zone) => [zone.dataset.zone, zone.dataset.lastFocus])
  );

  const restoreZones = (root, memory = {}) => {
    root.querySelectorAll('[data-zone]').forEach((zone) => {
      const key = memory[zone.dataset.zone];
      if (key) zone.dataset.lastFocus = key;
    });
  };

  return {
    DIRECTIONS,
    move,
    focusFirst,
    saveZones,
    restoreZones,
    focus: focusElement,
    focusKey: (key) => focusElement(findByKey(key)),
    current: () => (currentEl && isVisible(currentEl) ? currentEl : null),
    currentKey: () => currentEl?.dataset.focus ?? null,
    setScopes: (roots) => { scopes = roots.filter(Boolean); },
    inScope: (el) => scopes.some((root) => root.contains(el)),
    activate: () => currentEl?.click()
  };
})();
