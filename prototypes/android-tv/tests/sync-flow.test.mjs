// 键盘端到端：WebDAV 多端同步。只用方向键 / Enter / Esc 与键盘输入，走
// 「我的 → 配置 WebDAV → 双向同步拉到 iPhone 进度 → 电视续播 → 返回恢复位置 → 上传让云端拿到电视进度」。
// 运行：node --test 'prototypes/android-tv/tests/*.test.mjs'
import assert from 'node:assert/strict';
import { after, before, test } from 'node:test';
import { launchPrototype } from './support/browser.mjs';
import { navigateTo } from './support/navigate.mjs';

const MAX_STEPS = 14;
const SYNC_TIMEOUT_MS = 6000;
const PLAYBACK_TIMEOUT_MS = 15000;
/* 模拟云端里 iPhone 的初始进度：《闪婚老板是邻居》第 12 集 0:35 */
const PEER_SHOW_ID = 's09';
const PEER_EPISODE = 12;
const PEER_POSITION_SECONDS = 35;
const RESUME_TOLERANCE_SECONDS = 1.5;
const USERNAME = 'demo@tv.com';
const PASSWORD = 'pass';

let session = null;
let page = null;

before(async () => {
  session = await launchPrototype();
  page = session.page;
});

after(async () => {
  await session?.close();
});

const pressUntil = async (key, predicate, label) => {
  for (let step = 0; step < MAX_STEPS; step++) {
    const current = await page.focusedKey();
    if (current && predicate(current)) return current;
    await page.press(key);
  }
  throw new Error(`按 ${key} ${MAX_STEPS} 次仍未到达：${label}（当前焦点 ${await page.focusedKey()}）`);
};

const toastText = () => page.evaluate("document.querySelector('.toast').textContent");
// 同步页的操作结果就地显示在结果横幅（.sync-note），不再弹 Toast；播放器内的 Toast 仍然保留
const noteText = () => page.evaluate("document.querySelector('.sync-note')?.textContent ?? ''");
const waitToast = (pattern, label) =>
  page.waitFor(`/${pattern}/.test(document.querySelector('.toast').textContent)`, { timeoutMs: SYNC_TIMEOUT_MS, label });
const waitNote = (pattern, label) =>
  page.waitFor(`/${pattern}/.test(document.querySelector('.sync-note')?.textContent ?? '')`, { timeoutMs: SYNC_TIMEOUT_MS, label });
const hasFocusable = (key) => page.evaluate(`[...document.querySelectorAll('[data-focus]')].some((el) => el.dataset.focus === ${JSON.stringify(key)})`);
const assertSingleFocus = async () =>
  assert.equal(await page.evaluate("document.querySelectorAll('.is-focused').length"), 1, '任何时刻都应恰好有一个焦点元素');

test('从「我的」进入 WebDAV 多端同步，状态为未配置', async () => {
  await pressUntil('ArrowLeft', (key) => key.startsWith('rail:'), '进入侧栏');
  await pressUntil('ArrowDown', (key) => key === 'rail:mine', '侧栏「我的」');
  await page.press('Enter');
  await navigateTo(page, 'mine:row:webdav');
  assert.match(await page.evaluate("document.querySelector('[data-focus=\"mine:row:webdav\"]').textContent"), /未配置/);
  await page.press('Enter');
  assert.equal(await page.focusedKey(), 'sync:preset:jianguoyun', '未配置时初始焦点在坚果云快捷填充');
});

test('快捷填充地址，用物理键盘填账号、用屏幕键盘填密码', async () => {
  await page.press('Enter');
  assert.match(await noteText(), /坚果云/);
  await navigateTo(page, 'sync:field:username');
  await page.press('Enter');
  for (const char of USERNAME) await page.press(char);
  await navigateTo(page, 'text:done');
  await page.press('Enter');
  await navigateTo(page, 'sync:field:password');
  await page.press('Enter');
  for (const char of PASSWORD) {
    await navigateTo(page, `text:key:${char}`);
    await page.press('Enter');
  }
  await navigateTo(page, 'text:done');
  await page.press('Enter');
  const config = await page.evaluate('Sync.config()');
  assert.equal(config.serverUrl, 'https://dav.jianguoyun.com/dav/');
  assert.equal(config.username, USERNAME);
  assert.equal(config.password, PASSWORD);
  await assertSingleFocus();
});

test('测试并保存，再立即双向同步，拉到 iPhone 的进度', async () => {
  await navigateTo(page, 'sync:test');
  await page.press('Enter');
  await waitNote('WebDAV 连接正常', '测试连接结果');
  await navigateTo(page, 'sync:now');
  await page.press('Enter');
  await waitNote('双向合并完成', '双向同步结果');
  const progress = await page.evaluate(`Store.getProgress('${PEER_SHOW_ID}')`);
  assert.equal(progress.device, 'iPhone');
  assert.equal(progress.episode, PEER_EPISODE);
  assert.ok(await hasFocusable(`sync:pulled:${PEER_SHOW_ID}`), '「最近一次从云端合并」应列出 iPhone 的进度');
});

test('从合并记录直接续播：电视接着手机的进度看', async () => {
  await navigateTo(page, `sync:pulled:${PEER_SHOW_ID}`);
  await page.press('Enter');
  await page.waitFor(`(document.querySelector('.player-video')?.currentTime ?? 0) >= ${PEER_POSITION_SECONDS - RESUME_TOLERANCE_SECONDS}`,
    { timeoutMs: PLAYBACK_TIMEOUT_MS, label: '续播到 iPhone 的位置' });
  assert.match(await page.evaluate("document.querySelector('.player-episode-short').textContent"), new RegExp(`第${PEER_EPISODE}集`));
  assert.match(await toastText(), /继续播放/);
});

test('返回同步页焦点恢复到那条合并记录，进度改由电视记录', async () => {
  await pressUntil('Escape', (key) => key.startsWith('sync:'), '退出播放器');
  assert.equal(await page.focusedKey(), `sync:pulled:${PEER_SHOW_ID}`);
  const progress = await page.evaluate(`Store.getProgress('${PEER_SHOW_ID}')`);
  assert.equal(progress.device, '这台电视');
  assert.ok(progress.position >= PEER_POSITION_SECONDS - RESUME_TOLERANCE_SECONDS);
});

test('仅上传后，云端拿到电视的最新进度', async () => {
  await navigateTo(page, 'sync:push');
  await page.press('Enter');
  await waitNote('已上传到云端', '上传结果');
  const cloud = await page.evaluate(`Store.getCloudFile().history['${PEER_SHOW_ID}']`);
  assert.equal(cloud.device, '这台电视');
});

test('开启自动同步后返回「我的」，状态与继续观看同步更新', async () => {
  await navigateTo(page, 'sync:auto');
  await page.press('Enter');
  assert.equal(await page.evaluate('Sync.config().isAutoSync'), true);
  await page.press('Escape');
  assert.equal(await page.focusedKey(), 'mine:row:webdav', '返回「我的」应回到入口行');
  assert.match(await page.evaluate("document.querySelector('[data-focus=\"mine:row:webdav\"]').textContent"), /自动/);
  const otherPeerCard = await page.evaluate("[...document.querySelectorAll('.continue-card')].map((card) => card.textContent).join('|')");
  assert.match(otherPeerCard, /来自 iPhone/, '仍来自手机的进度应标注来源设备');
  assert.deepEqual(page.errors(), []);
});
