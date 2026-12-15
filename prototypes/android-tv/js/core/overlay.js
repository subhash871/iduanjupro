/* 弹层与轻提示。弹层打开期间焦点只在弹层内移动，关闭后回到打开前的元素。 */
const TOAST_DURATION_MS = 2600;

const Overlay = (() => {
  const layers = [];
  let host = null;

  const close = (layer) => {
    const index = layers.indexOf(layer);
    // 同一弹层重复 close 时 indexOf 为 -1，splice(-1, 1) 会误删栈顶的其他弹层
    if (index >= 0) layers.splice(index, 1);
    layer.root.remove();
    Router.syncScopes();
    if (!(layer.returnKey && Focus.focusKey(layer.returnKey))) Focus.focusFirst();
  };

  /**
   * 打开一个弹层面板。
   * @param {{ title: string, subtitle?: string, content: HTMLElement[], variant?: 'side'|'center', onKey?: (event: KeyboardEvent) => boolean }} options
   *   onKey：弹层优先处理按键（如文字输入接收物理键盘），返回 true 表示已处理
   * @returns {{ close: Function, panel: HTMLElement }}
   */
  const open = ({ title, subtitle, content, variant = 'side', onKey }) => {
    const panel = h(`section.sheet.is-${variant}`, { attrs: { role: 'dialog', 'aria-label': title } }, [
      h('header.sheet-header', {}, [
        h('h2.sheet-title', { text: title }),
        subtitle ? h('p.sheet-subtitle', { text: subtitle }) : null
      ]),
      ...content
    ]);
    const root = h(`div.overlay-layer.is-${variant}`, {}, [panel]);
    const layer = { root, returnKey: Focus.currentKey(), onKey };
    layers.push(layer);
    host.append(root);
    Router.syncScopes();
    Focus.focusFirst();
    return { panel, close: () => close(layer) };
  };

  /**
   * 选项菜单（倍速、画质、片源等），选中项带勾。
   * @param {{ title: string, subtitle?: string, options: Array<{ key: string, label: string, detail?: string, isSelected?: boolean, onSelect: Function }> }} options
   * @returns {{ close: Function }}
   */
  const menu = ({ title, subtitle, options }) => {
    let handle = null;
    const rows = options.map((option) => focusable(
      `button.menu-row${option.isSelected ? '.is-selected' : ''}`,
      `menu:${option.key}`,
      () => { handle.close(); option.onSelect(); },
      [
        h('span.menu-check', { attrs: { 'aria-hidden': 'true' }, text: option.isSelected ? '✓' : '' }),
        h('span.menu-label', { text: option.label }),
        option.detail ? h('span.menu-detail', { text: option.detail }) : null
      ]
    ));
    const selected = rows.find((row) => row.classList.contains('is-selected'));
    selected?.setAttribute('data-autofocus', '');
    handle = open({ title, subtitle, content: [h('div.menu-list', {}, rows)] });
    return handle;
  };

  /**
   * 确认弹窗。
   * @param {{ title: string, message: string, confirmLabel: string, onConfirm: Function }} options
   */
  const confirm = ({ title, message, confirmLabel, onConfirm }) => {
    let handle = null;
    const actions = h('div.sheet-actions', {}, [
      focusable('button.btn.is-glass', 'confirm:cancel', () => handle.close(), ['取消']),
      focusable('button.btn.is-danger', 'confirm:ok', () => { handle.close(); onConfirm(); }, [confirmLabel])
    ]);
    actions.firstChild.setAttribute('data-autofocus', '');
    handle = open({ title, content: [h('p.sheet-message', { text: message }), actions], variant: 'center' });
  };

  /** @returns {boolean} 关闭最上层弹层；没有弹层时返回 false */
  const closeTop = () => {
    const layer = layers.at(-1);
    if (!layer) return false;
    close(layer);
    return true;
  };

  return {
    mount: (stage) => { host = stage; },
    open,
    menu,
    confirm,
    closeTop,
    topRoot: () => layers.at(-1)?.root ?? null,
    dispatchKey: (event) => Boolean(layers.at(-1)?.onKey?.(event))
  };
})();

const Toast = (() => {
  let element = null;
  let timer = 0;
  return {
    mount: (stage) => {
      element = h('div.toast', { attrs: { role: 'status', 'aria-live': 'polite' } });
      stage.append(element);
    },
    /** @param {string} message 提示文案 */
    show: (message) => {
      element.textContent = message;
      element.classList.add('is-visible');
      clearTimeout(timer);
      timer = setTimeout(() => element.classList.remove('is-visible'), TOAST_DURATION_MS);
    }
  };
})();
