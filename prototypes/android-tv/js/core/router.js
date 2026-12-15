/* 页面栈路由：一级 Tab（首页/搜索/找剧/我的）+ 逐级压栈的二级页面。
 * 返回时重新渲染上一级，并恢复焦点 key、各分区停留位置与滚动位置。
 *
 * 页面定义（Router.register 的第二个参数）：
 *   mount(entry) → HTMLElement   必需，按 entry.params / entry.state 渲染
 *   initialFocus(entry) → string 可选，首次进入时聚焦的 key
 *   onKey(event, entry) → boolean 可选，优先处理按键，返回 true 表示已处理
 *   onBack(entry) → boolean       可选，页内先消费返回键
 *   unmount(entry)                可选，离开（出栈 / 切 Tab）时清理 */
const Router = (() => {
  const HOME_TAB = 'home';
  const definitions = new Map();
  const tabEntries = new Map();
  let stack = [];
  let host = null;
  let rail = null;

  /** @typedef {{ name: string, params: object, state: object, root: HTMLElement|null, focusKey: string|null, zones: object, scroll: object, isVisited: boolean }} Entry */

  const makeEntry = (name, params = {}) =>
    ({ name, params, state: {}, root: null, focusKey: null, zones: {}, scroll: {}, isVisited: false });
  /** @returns {Entry|null} 栈顶页面 */
  const top = () => stack.at(-1) ?? null;
  const definitionOf = (entry) => {
    const definition = definitions.get(entry.name);
    if (!definition) throw new Error(`未注册的页面：${entry.name}`);
    return definition;
  };
  const isAtTabRoot = () => stack.length === 1;
  const scrollersOf = (root) => [root, ...root.querySelectorAll('[data-scroll-key]')].filter((el) => el.dataset.scrollKey);

  const snapshot = (entry) => {
    if (!entry?.root) return;
    entry.zones = Focus.saveZones(entry.root);
    entry.scroll = Object.fromEntries(scrollersOf(entry.root).map((el) => [el.dataset.scrollKey, [el.scrollLeft, el.scrollTop]]));
  };

  const restoreScroll = (entry) => scrollersOf(entry.root).forEach((el) => {
    const [left, top] = entry.scroll[el.dataset.scrollKey] ?? [0, 0];
    el.scrollLeft = left;
    el.scrollTop = top;
  });

  /** 根据当前是否有弹层、是否在一级页，更新可聚焦范围与侧栏显隐。 */
  const syncScopes = () => {
    rail.hidden = !isAtTabRoot();
    Rail.setCurrent(stack[0]?.name ?? '');
    const overlayRoot = Overlay.topRoot();
    if (overlayRoot) Focus.setScopes([overlayRoot]);
    else Focus.setScopes(isAtTabRoot() ? [rail, top().root] : [top().root]);
  };

  const render = (entry) => {
    const root = definitionOf(entry).mount(entry);
    root.classList.add('screen');
    if (entry.root?.isConnected) entry.root.replaceWith(root);
    else host.append(root);
    entry.root = root;
    Focus.restoreZones(root, entry.zones);
    restoreScroll(entry);
  };

  const focusEntry = (entry) => {
    const preferred = entry.isVisited ? entry.focusKey : definitionOf(entry).initialFocus?.(entry);
    entry.isVisited = true;
    if (preferred && Focus.focusKey(preferred)) return true;
    const fallback = [...entry.root.querySelectorAll('[data-focus]')].find((el) => el.getClientRects().length > 0);
    return Focus.focus(fallback ?? null);
  };

  /** 记录每个页面内最后停留的焦点，返回或从侧栏右移时据此恢复。 */
  const trackContentFocus = (event) => {
    const entry = top();
    if (entry?.root?.contains(event.target)) entry.focusKey = event.target.dataset.focus;
  };

  const show = (entry) => {
    render(entry);
    syncScopes();
    focusEntry(entry);
  };

  /**
   * 压入二级页面。
   * @param {string} name 页面名
   * @param {object} [params] 页面参数
   */
  const push = (name, params = {}) => {
    const current = top();
    snapshot(current);
    current.root.hidden = true;
    stack.push(makeEntry(name, params));
    show(top());
  };

  const pop = () => {
    const leaving = stack.pop();
    definitionOf(leaving).unmount?.(leaving);
    leaving.root.remove();
    top().root.hidden = false;
    show(top());
    return true;
  };

  /**
   * 切换一级 Tab，保留各 Tab 的焦点与滚动位置。
   * @param {string} name Tab 页面名
   * @param {{ focusContent?: boolean }} [options] 是否把焦点移入内容区
   */
  const switchTab = (name, { focusContent = true } = {}) => {
    const leaving = stack[0];
    if (leaving?.name === name && isAtTabRoot()) return;
    if (leaving) {
      snapshot(leaving);
      definitionOf(leaving).unmount?.(leaving);
      leaving.root.remove();
    }
    const entry = tabEntries.get(name) ?? makeEntry(name);
    tabEntries.set(name, entry);
    stack = [entry];
    if (focusContent) show(entry);
    else { render(entry); syncScopes(); Rail.focusTab(name); }
  };

  const backAtTabRoot = () => {
    if (!rail.contains(Focus.current())) return Rail.focusTab(stack[0].name);
    if (stack[0].name !== HOME_TAB) {
      switchTab(HOME_TAB, { focusContent: false });
      return true;
    }
    Toast.show('已在首页 · 电视上再按返回键将退出 i短剧');
    return true;
  };

  /** 逐级返回：先关弹层，再交给页面，再出栈，最后回到侧栏 / 首页。 */
  const back = () => {
    if (Overlay.closeTop()) return true;
    const entry = top();
    if (definitionOf(entry).onBack?.(entry)) return true;
    return stack.length > 1 ? pop() : backAtTabRoot();
  };

  /**
   * 原地重绘当前页面，保持焦点与滚动位置；原焦点元素已不存在时落到 fallbackKey。
   * @param {{ fallbackKey?: string }} [options]
   */
  const refresh = ({ fallbackKey } = {}) => {
    const entry = top();
    snapshot(entry);
    render(entry);
    syncScopes();
    const isRestored = Boolean(entry.focusKey) && Focus.focusKey(entry.focusKey);
    if (!isRestored && !(fallbackKey && Focus.focusKey(fallbackKey))) focusEntry(entry);
  };

  return {
    register: (name, definition) => definitions.set(name, definition),
    start: ({ hostElement, railElement, initialTab }) => {
      host = hostElement;
      rail = railElement;
      host.addEventListener('tv:focus', trackContentFocus);
      switchTab(initialTab);
    },
    focusContent: () => focusEntry(top()),
    push,
    back,
    refresh,
    switchTab,
    syncScopes,
    /* 以下三项供调试与验收脚本读取当前页面状态 */
    top,
    currentTab: () => stack[0]?.name ?? null,
    depth: () => stack.length,
    /* 焦点在侧栏或弹层内时，按键不交给页面 */
    dispatchKey: (event) => Boolean(top() && !Overlay.topRoot() && !Rail.contains(Focus.current())
      && definitionOf(top()).onKey?.(event, top()))
  };
})();
