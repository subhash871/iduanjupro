// PR 评审回归：弹层重复 close 不误删栈顶其他弹层；详情页切备用线路后选集，播放器保持该线路。
// 运行：node --test 'prototypes/android-tv/tests/*.test.mjs'
import assert from 'node:assert/strict';
import { after, before, test } from 'node:test';
import { launchPrototype } from './support/browser.mjs';

let session = null;
let page = null;

before(async () => {
  session = await launchPrototype();
  page = session.page;
});

after(async () => {
  await session?.close();
});

test('重复 close 同一弹层不会误删栈顶的其他弹层', async () => {
  const remaining = await page.evaluate(`(() => {
    const first = Overlay.open({ title: '第一层', content: [] });
    const second = Overlay.open({ title: '第二层', content: [] });
    first.close();
    first.close();
    return {
      layers: document.querySelectorAll('.overlay-layer').length,
      hasTop: Boolean(Overlay.topRoot())
    };
  })()`);
  assert.equal(remaining.layers, 1, '第二层弹层应保留在 DOM 中');
  assert.equal(remaining.hasTop, true, '第二层弹层应仍在弹层栈顶，未被重复 close 误删');
  await page.evaluate('Overlay.closeTop()');
});

test('详情页切到备用线路后点选集，播放器保持备用线路', async () => {
  await page.evaluate("Actions.openDetail('s01')");
  await page.waitFor("document.querySelector('[data-focus=\"detail:line:backup\"]')", { label: '详情页出现备用线路' });
  await page.evaluate("document.querySelector('[data-focus=\"detail:line:backup\"]').click()");
  await page.waitFor("document.querySelector('[data-focus=\"detail:ep:2\"]')", { label: '选集网格出现' });
  await page.evaluate("document.querySelector('[data-focus=\"detail:ep:2\"]').click()");
  await page.waitFor("document.querySelector('.player-video')", { label: '进入播放器' });
  assert.equal(await page.evaluate('Router.top().state.lineId'), 'backup', '选集应把详情页选中的备用线路带进播放器');
  assert.equal(await page.evaluate('Router.top().params.episode'), 2, '播放的集数应与所点选集一致');
});
