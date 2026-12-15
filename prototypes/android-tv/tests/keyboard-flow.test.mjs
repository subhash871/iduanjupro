// 键盘端到端：只用方向键 / Enter / Esc，走「找剧 → 选集 → 播放 → 返回 → 续看」，并校验逐级返回恢复原位置。
// 运行：node --test 'prototypes/android-tv/tests/*.test.mjs'
import assert from 'node:assert/strict';
import { after, before, test } from 'node:test';
import { launchPrototype } from './support/browser.mjs';

const MAX_STEPS = 14;
const MIN_WATCH_SECONDS = 4;
const RESUME_TOLERANCE_SECONDS = 1.5;
const PLAYBACK_TIMEOUT_MS = 15000;

let session = null;
let page = null;

before(async () => {
  session = await launchPrototype();
  page = session.page;
});

after(async () => {
  await session?.close();
});

/** 反复按同一个键，直到焦点 key 满足条件；返回最终 key。 */
const pressUntil = async (key, predicate, label) => {
  for (let step = 0; step < MAX_STEPS; step++) {
    const current = await page.focusedKey();
    if (current && predicate(current)) return current;
    await page.press(key);
  }
  throw new Error(`按 ${key} ${MAX_STEPS} 次仍未到达：${label}（当前焦点 ${await page.focusedKey()}）`);
};

const assertSingleFocus = async () => {
  const count = await page.evaluate("document.querySelectorAll('.is-focused').length");
  assert.equal(count, 1, '任何时刻都应恰好有一个焦点元素');
};

const videoTime = () => page.evaluate("document.querySelector('.player-video')?.currentTime ?? -1");
const progressOf = (showId) => page.evaluate(`Store.getProgress('${showId}')`);
const playLabel = () => page.evaluate("document.querySelector('[data-focus=\"detail:play\"]').textContent");

const state = { showId: '', cardKey: '', episode: 0, savedPosition: 0 };

test('从首页经侧栏进入找剧', async () => {
  await pressUntil('ArrowLeft', (key) => key.startsWith('rail:'), '进入侧栏');
  await pressUntil('ArrowDown', (key) => key === 'rail:discover', '侧栏「找剧」');
  await page.press('Enter');
  assert.match(await page.focusedKey(), /^discover:/, 'Enter 后焦点应进入找剧内容区');
  await assertSingleFocus();
});

test('找剧中选一部剧进入详情', async () => {
  state.cardKey = await pressUntil('ArrowDown', (key) => /^discover:[a-z-]+:s\d+$/.test(key), '找剧里的剧集卡片');
  state.showId = state.cardKey.split(':').at(-1);
  await page.press('Enter');
  assert.equal(await page.focusedKey(), 'detail:play', '详情页初始焦点应在主按钮');
  assert.match(await playLabel(), /开始播放/);
});

test('在详情页选集并开始播放', async () => {
  await pressUntil('ArrowDown', (key) => /^detail:ep:\d+$/.test(key), '选集网格');
  await page.press('ArrowRight', { times: 2 });
  const episodeKey = await page.focusedKey();
  state.episode = Number(episodeKey.split(':').at(-1));
  assert.ok(state.episode > 1, `右移两格后应选中靠后的集数，实际 ${episodeKey}`);
  await page.press('Enter');
  await page.waitFor(`(document.querySelector('.player-video')?.currentTime ?? 0) > ${MIN_WATCH_SECONDS}`, { timeoutMs: PLAYBACK_TIMEOUT_MS, label: '视频实际播放' });
  const label = await page.evaluate("document.querySelector('.player-episode-short').textContent");
  assert.match(label, new RegExp(`第${state.episode}集`));
});

test('返回详情时焦点回到刚才那一集，进度已记录', async () => {
  await pressUntil('Escape', (key) => key.startsWith('detail:'), '退出播放器');
  assert.equal(await page.focusedKey(), `detail:ep:${state.episode}`, '应恢复到进入播放器前的选集格');
  const progress = await progressOf(state.showId);
  assert.equal(progress.episode, state.episode);
  assert.ok(progress.position > MIN_WATCH_SECONDS - 1, `进度应已记录，实际 ${progress.position}`);
  state.savedPosition = progress.position;
  assert.match(await playLabel(), new RegExp(`继续第 ${state.episode} 集`));
  await assertSingleFocus();
});

test('续看：从主按钮继续，定位到上次的位置', async () => {
  await pressUntil('ArrowUp', (key) => key === 'detail:play', '主按钮');
  await page.press('Enter');
  await page.waitFor(`(document.querySelector('.player-video')?.currentTime ?? 0) >= ${state.savedPosition - RESUME_TOLERANCE_SECONDS}`, { timeoutMs: PLAYBACK_TIMEOUT_MS, label: '续播到记录位置' });
  const label = await page.evaluate("document.querySelector('.player-episode-short').textContent");
  assert.match(label, new RegExp(`第${state.episode}集`));
  const toast = await page.evaluate("document.querySelector('.toast').textContent");
  assert.match(toast, /继续播放/);
  assert.ok(await videoTime() >= state.savedPosition - RESUME_TOLERANCE_SECONDS);
});

test('逐级返回：播放器 → 详情主按钮 → 找剧原卡片 → 侧栏', async () => {
  await pressUntil('Escape', (key) => key.startsWith('detail:'), '退回详情');
  assert.equal(await page.focusedKey(), 'detail:play');
  await page.press('Escape');
  assert.equal(await page.focusedKey(), state.cardKey, '应回到找剧里进入详情前的那张卡');
  await page.press('Escape');
  assert.equal(await page.focusedKey(), 'rail:discover', '一级页再按返回应回到侧栏当前 Tab');
});

test('首页「继续观看」出现刚看的剧，整个流程无页面错误', async () => {
  await pressUntil('ArrowUp', (key) => key === 'rail:home', '侧栏「首页」');
  await page.press('Enter');
  const hasContinueCard = await page.evaluate(`[...document.querySelectorAll('.continue-card')].some((card) => card.dataset.focus.endsWith('${state.showId}'))`);
  assert.ok(hasContinueCard, '继续观看货架应包含刚看的剧');
  assert.deepEqual(page.errors(), []);
});
