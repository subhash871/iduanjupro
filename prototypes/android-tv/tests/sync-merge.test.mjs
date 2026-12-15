// 单元测试：多端同步的智能合并（js/data/sync-merge.js，纯函数）。
// 运行：node --test 'prototypes/android-tv/tests/*.test.mjs'
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { resolve } from 'node:path';
import { test } from 'node:test';
import vm from 'node:vm';

const SOURCE = readFileSync(resolve(import.meta.dirname, '../js/data/sync-merge.js'), 'utf8');
const context = vm.createContext({});
vm.runInContext(`${SOURCE}\nglobalThis.SyncMerge = SyncMerge;`, context);
const { merge, describe } = context.SyncMerge;

const progress = (showId, updatedAt, device = '这台电视') => ({ showId, episode: 1, position: 10, duration: 96, updatedAt, device });
/* vm 沙箱里创建的数组属于另一个 realm，转成本 realm 的数组再做结构比较 */
const ids = (list) => Array.from(list, ({ showId }) => showId);
const library = ({ history = {}, favorites = [], tombstones = { history: {}, favorites: {} } } = {}) => ({ history, favorites, tombstones });

test('同一部剧取更新时间较新的进度，不同的剧取并集', () => {
  const local = library({ history: { a: progress('a', 100), b: progress('b', 300) } });
  const remote = library({ history: { a: progress('a', 200, 'iPhone'), b: progress('b', 250, 'iPhone'), c: progress('c', 50, 'iPhone') } });
  const { library: merged, summary } = merge(local, remote);
  assert.equal(merged.history.a.device, 'iPhone');
  assert.equal(merged.history.b.device, '这台电视');
  assert.ok(merged.history.c);
  assert.deepEqual(ids(summary.pulledProgress).sort(), ['a', 'c']);
});

test('本机删除后，云端较旧的同一条记录不会被同步回来', () => {
  const local = library({ tombstones: { history: { a: 500 }, favorites: {} } });
  const remote = library({ history: { a: progress('a', 400, 'iPhone') } });
  const { library: merged, summary } = merge(local, remote);
  assert.equal(merged.history.a, undefined);
  assert.equal(merged.tombstones.history.a, 500);
  assert.equal(summary.pulledProgress.length, 0);
});

test('云端的删除会同步到本机；删除后重新观看的记录保留', () => {
  const local = library({ history: { a: progress('a', 100), b: progress('b', 900) } });
  const remote = library({ tombstones: { history: { a: 300, b: 300 }, favorites: {} } });
  const { library: merged, summary } = merge(local, remote);
  assert.equal(merged.history.a, undefined, '比删除时间旧的记录被删除');
  assert.ok(merged.history.b, '删除之后又看过的记录保留');
  assert.equal(summary.removedCount, 1);
});

test('收藏按收藏时间合并，云端独有的会拉下来，被删除的会去掉，结果按时间倒序', () => {
  const local = library({ favorites: [{ showId: 'a', addedAt: 100 }, { showId: 'b', addedAt: 200 }] });
  const remote = library({
    favorites: [{ showId: 'c', addedAt: 300 }],
    tombstones: { history: {}, favorites: { a: 150 } }
  });
  const { library: merged, summary } = merge(local, remote);
  assert.deepEqual(ids(merged.favorites), ['c', 'b']);
  assert.deepEqual(ids(summary.pulledFavorites), ['c']);
  assert.equal(summary.removedCount, 1);
});

test('合并摘要文案', () => {
  assert.equal(describe({ pulledProgress: [1, 2], pulledFavorites: [1], removedCount: 1 }), '拉取 2 条进度、1 部收藏，同步 1 条删除');
  assert.equal(describe({ pulledProgress: [], pulledFavorites: [], removedCount: 0 }), '两端已是最新');
});
