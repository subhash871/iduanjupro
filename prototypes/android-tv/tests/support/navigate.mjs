// 纯键盘导航：根据目标元素与当前焦点的屏幕位置选择方向键，一步步按到目标。
// 只发送方向键，不直接设置焦点；走不通时会报出卡住的位置，便于发现焦点断路。
const MAX_STEPS = 40;
const ROW_TOLERANCE_PX = 24;

const RECTS_SCRIPT = (targetKey) => `(() => {
  const center = (el) => { const r = el.getBoundingClientRect(); return { x: r.left + r.width / 2, y: r.top + r.height / 2 }; };
  const current = document.querySelector('.is-focused');
  const target = [...document.querySelectorAll('[data-focus]')].find((el) => el.dataset.focus === ${JSON.stringify(targetKey)});
  return { current: current && { key: current.dataset.focus, ...center(current) }, target: target && center(target) };
})()`;

/** 优先换行（纵向差距大时按上下），同一行再按左右；被挡住时换另一个轴。 */
const pickDirections = ({ current, target }) => {
  const dy = target.y - current.y;
  const dx = target.x - current.x;
  const vertical = dy > 0 ? 'ArrowDown' : 'ArrowUp';
  const horizontal = dx > 0 ? 'ArrowRight' : 'ArrowLeft';
  return Math.abs(dy) > ROW_TOLERANCE_PX ? [vertical, horizontal] : [horizontal, vertical];
};

const tryPress = async (page, directions, fromKey) => {
  for (const direction of directions) {
    await page.press(direction);
    if ((await page.focusedKey()) !== fromKey) return true;
  }
  return false;
};

/**
 * 用方向键把焦点移到指定 key。
 * @param {{ press: Function, focusedKey: Function, evaluate: Function }} page
 * @param {string} targetKey 目标元素的 data-focus
 */
export const navigateTo = async (page, targetKey) => {
  const visited = new Set();
  for (let step = 0; step < MAX_STEPS; step++) {
    const rects = await page.evaluate(RECTS_SCRIPT(targetKey));
    if (!rects.target) throw new Error(`页面上没有焦点目标 ${targetKey}`);
    if (rects.current?.key === targetKey) return;
    /* 回到走过的位置说明纵向在两栏之间来回打转（两栏行高不对齐），改为先横向跨栏 */
    const directions = pickDirections(rects);
    const isRevisit = visited.has(rects.current?.key);
    visited.add(rects.current?.key);
    const isMoved = await tryPress(page, isRevisit ? [...directions].reverse() : directions, rects.current?.key);
    if (!isMoved) throw new Error(`方向键无法从 ${rects.current?.key} 走向 ${targetKey}`);
  }
  throw new Error(`按了 ${MAX_STEPS} 次方向键仍未到达 ${targetKey}（当前 ${await page.focusedKey()}）`);
};
