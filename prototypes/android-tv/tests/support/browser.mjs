// 无依赖的 Chrome 驱动：通过 DevTools 协议（Node 内置 WebSocket）发送真实按键事件、读取状态、截图。
// 用法见 tests/keyboard-flow.test.mjs。可用 CHROME_PATH 指定浏览器路径。
import { spawn } from 'node:child_process';
import { mkdtemp, rm, writeFile } from 'node:fs/promises';
import { tmpdir } from 'node:os';
import { join, resolve } from 'node:path';
import { pathToFileURL } from 'node:url';

const DEFAULT_CHROME = '/Applications/Google Chrome.app/Contents/MacOS/Google Chrome';
const VIEWPORT = { width: 1920, height: 1080 };
const LAUNCH_TIMEOUT_MS = 15000;
const POLL_INTERVAL_MS = 100;
const KEY_CODES = { ArrowUp: 38, ArrowDown: 40, ArrowLeft: 37, ArrowRight: 39, Enter: 13, Escape: 27, Backspace: 8, Tab: 9 };

const PROTOTYPE_URL = pathToFileURL(resolve(import.meta.dirname, '../../index.html')).href;

const waitForDevtoolsUrl = (chrome) => new Promise((resolveUrl, reject) => {
  const timer = setTimeout(() => reject(new Error('Chrome 启动超时：未拿到 DevTools 地址')), LAUNCH_TIMEOUT_MS);
  chrome.stderr.on('data', (chunk) => {
    const match = String(chunk).match(/DevTools listening on (ws:\/\/\S+)/);
    if (!match) return;
    clearTimeout(timer);
    resolveUrl(match[1]);
  });
  chrome.on('exit', (code) => reject(new Error(`Chrome 提前退出，退出码 ${code}`)));
});

const connect = async (wsUrl) => {
  const socket = new WebSocket(wsUrl);
  await new Promise((resolveOpen, reject) => {
    socket.addEventListener('open', resolveOpen, { once: true });
    socket.addEventListener('error', () => reject(new Error(`无法连接 ${wsUrl}`)), { once: true });
  });
  const pending = new Map();
  const listeners = new Map();
  let nextId = 1;
  socket.addEventListener('message', ({ data }) => {
    const message = JSON.parse(data);
    if (message.method) listeners.get(message.method)?.forEach((handler) => handler(message.params));
    const waiter = pending.get(message.id);
    if (!waiter) return;
    pending.delete(message.id);
    if (message.error) waiter.reject(new Error(`${waiter.method} 失败：${message.error.message}`));
    else waiter.resolve(message.result);
  });
  const send = (method, params = {}) => new Promise((resolveSend, reject) => {
    const id = nextId++;
    pending.set(id, { resolve: resolveSend, reject, method });
    socket.send(JSON.stringify({ id, method, params }));
  });
  const on = (method, handler) => listeners.set(method, [...(listeners.get(method) ?? []), handler]);
  return { send, on, close: () => socket.close() };
};

const keyEventFields = (key) => {
  if (key.length === 1) {
    const upper = key.toUpperCase();
    const code = /[A-Z]/.test(upper) ? `Key${upper}` : `Digit${key}`;
    return { key, code, text: key, windowsVirtualKeyCode: upper.charCodeAt(0) };
  }
  return { key, code: key, windowsVirtualKeyCode: KEY_CODES[key] ?? 0 };
};

const collectErrors = (cdp) => {
  const errors = [];
  cdp.on('Runtime.exceptionThrown', ({ exceptionDetails }) => errors.push(exceptionDetails.exception?.description ?? exceptionDetails.text));
  cdp.on('Runtime.consoleAPICalled', ({ type, args }) => {
    if (type === 'error') errors.push(args.map((arg) => arg.value ?? arg.description).join(' '));
  });
  cdp.on('Log.entryAdded', ({ entry }) => {
    if (entry.level === 'error') errors.push(`${entry.text} ${entry.url ?? ''}`.trim());
  });
  return errors;
};

const createPage = (cdp) => {
  const errors = collectErrors(cdp);
  const evaluate = async (expression) => {
    const { result, exceptionDetails } = await cdp.send('Runtime.evaluate', { expression, returnByValue: true, awaitPromise: true });
    if (exceptionDetails) throw new Error(`页面脚本出错：${exceptionDetails.exception?.description ?? exceptionDetails.text}`);
    return result.value;
  };
  const press = async (key, { times = 1 } = {}) => {
    for (let count = 0; count < times; count++) {
      const fields = keyEventFields(key);
      await cdp.send('Input.dispatchKeyEvent', { type: 'keyDown', ...fields });
      await cdp.send('Input.dispatchKeyEvent', { type: 'keyUp', ...fields, text: undefined });
    }
  };
  const waitFor = async (expression, { timeoutMs = 5000, label = expression } = {}) => {
    const deadline = Date.now() + timeoutMs;
    while (Date.now() < deadline) {
      const value = await evaluate(expression);
      if (value) return value;
      await new Promise((tick) => setTimeout(tick, POLL_INTERVAL_MS));
    }
    throw new Error(`等待超时（${timeoutMs}ms）：${label}`);
  };
  const screenshot = async (filePath, { scale = 0.5 } = {}) => {
    const clip = { x: 0, y: 0, ...VIEWPORT, scale };
    const { data } = await cdp.send('Page.captureScreenshot', { format: 'png', clip });
    await writeFile(filePath, Buffer.from(data, 'base64'));
  };
  return { evaluate, press, waitFor, screenshot, errors: () => [...errors], focusedKey: () => evaluate("document.querySelector('.is-focused')?.dataset.focus ?? null") };
};

/** 连上 Chrome 的第一个页面标签并设为 1920×1080。 */
const openPage = async (chrome) => {
  const port = new URL(await waitForDevtoolsUrl(chrome)).port;
  const targets = await (await fetch(`http://127.0.0.1:${port}/json/list`)).json();
  const cdp = await connect(targets.find((target) => target.type === 'page').webSocketDebuggerUrl);
  await cdp.send('Emulation.setDeviceMetricsOverride', { ...VIEWPORT, deviceScaleFactor: 1, mobile: false });
  return cdp;
};

/**
 * 启动无头 Chrome 并打开原型；启动失败时清理进程与临时目录。
 * @param {{ url?: string }} [options]
 * @returns {Promise<{ page: ReturnType<typeof createPage>, close: () => Promise<void> }>}
 */
export const launchPrototype = async ({ url = PROTOTYPE_URL } = {}) => {
  const profileDir = await mkdtemp(join(tmpdir(), 'idj-tv-proto-'));
  const chrome = spawn(process.env.CHROME_PATH ?? DEFAULT_CHROME, [
    '--headless=new', '--remote-debugging-port=0', `--user-data-dir=${profileDir}`,
    '--autoplay-policy=no-user-gesture-required', '--mute-audio', '--no-first-run',
    '--no-default-browser-check', `--window-size=${VIEWPORT.width},${VIEWPORT.height}`, 'about:blank'
  ]);
  const hasExited = new Promise((resolveExit) => chrome.once('exit', resolveExit));
  let cdp = null;
  const close = async () => {
    cdp?.close();
    chrome.kill('SIGKILL');
    await hasExited;
    await rm(profileDir, { recursive: true, force: true });
  };
  try {
    cdp = await openPage(chrome);
    const page = createPage(cdp);
    await Promise.all(['Page.enable', 'Runtime.enable', 'Log.enable'].map((method) => cdp.send(method)));
    await cdp.send('Page.navigate', { url });
    await page.waitFor("document.readyState === 'complete' && Boolean(document.querySelector('.is-focused'))", { label: '原型完成启动并出现焦点' })
      .catch((error) => { throw new Error(`${error.message}；页面错误：${page.errors().join(' | ') || '无'}`); });
    return { page, close };
  } catch (error) {
    await close();
    throw error;
  }
};
