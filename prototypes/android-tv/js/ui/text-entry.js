/* 屏幕文字输入弹层：电视上没有输入法，WebDAV 地址、账号、密码靠遥控器在屏幕键盘上逐字输入；
 * 在电脑上也可以直接用物理键盘打字（经 Overlay.open 的 onKey 优先接收）。
 * 键盘只改动输入框与字母键的文字，不重建按键，焦点始终停在原位。 */
const TextEntry = (() => {
  const CHARACTER_ROWS = [[...'1234567890'], [...'qwertyuiop'], [...'asdfghjkl@'], [...'zxcvbnm.-_']];
  const ACTION_ROW_SYMBOLS = [':', '/'];
  const KEY_PREFIX = 'text:key:';
  const AUTOFOCUS_CHARACTER = 'a';
  const LETTER_PATTERN = /^[a-z]$/;
  const SECRET_DOT = '•';
  const REVEAL_LAST_MS = 1200;
  const HINT = '方向键选字、Enter 输入，也可以直接用电脑键盘打字；返回键取消';

  /**
   * @typedef {{ value: string, placeholder: string, isSecret: boolean, isShifted: boolean, isRevealing: boolean,
   *   revealTimer: number, field: HTMLElement, letterKeys: Array<{ element: HTMLElement, character: string }>,
   *   shiftKey: HTMLElement|null, handle: { close: Function }|null, onSubmit: (value: string) => void }} Session
   */

  /** 密码显示为圆点；刚输入的最后一个字符短暂明文，方便核对。 */
  const shownText = ({ value, isSecret, isRevealing }) => {
    if (!isSecret) return value;
    const characters = Array.from(value);
    const lastShown = isRevealing ? characters.at(-1) : SECRET_DOT;
    return `${SECRET_DOT.repeat(characters.length - 1)}${lastShown}`;
  };

  /** 重绘输入框：有内容时显示文字 + 光标，否则显示光标 + 占位文字；内容过长时停在末尾。 */
  const renderField = (session) => {
    const caret = h('span.text-entry-caret', { attrs: { 'aria-hidden': 'true' } });
    const track = h('span.text-entry-track', {}, session.value.length > 0
      ? [h('span.text-entry-value', { text: shownText(session) }), caret]
      : [caret, h('span.text-entry-placeholder', { text: session.placeholder })]);
    session.field.replaceChildren(track);
    track.scrollLeft = track.scrollWidth;
  };

  const setValue = (session, nextValue, isTyped) => {
    session.value = nextValue;
    clearTimeout(session.revealTimer);
    session.isRevealing = session.isSecret && isTyped;
    if (session.isRevealing) {
      session.revealTimer = setTimeout(() => {
        session.isRevealing = false;
        renderField(session);
      }, REVEAL_LAST_MS);
    }
    renderField(session);
  };

  const append = (session, text) => setValue(session, `${session.value}${text}`, true);
  const deleteLast = (session) => setValue(session, Array.from(session.value).slice(0, -1).join(''), false);
  const typedCharacter = (session, character) => (session.isShifted ? character.toUpperCase() : character);

  const characterKey = (session, character) => {
    const element = focusable('button.text-key', `${KEY_PREFIX}${character}`,
      () => append(session, typedCharacter(session, character)), [character]);
    if (LETTER_PATTERN.test(character)) session.letterKeys.push({ element, character });
    if (character === AUTOFOCUS_CHARACTER) element.setAttribute('data-autofocus', '');
    return element;
  };

  /** 「⇧ 大写」开关：切换字母键的大小写显示，开启时按键高亮。 */
  const toggleShift = (session) => {
    session.isShifted = !session.isShifted;
    session.letterKeys.forEach(({ element, character }) => { element.textContent = typedCharacter(session, character); });
    session.shiftKey.classList.toggle('is-selected', session.isShifted);
    session.shiftKey.setAttribute('aria-pressed', String(session.isShifted));
  };

  const actionKey = ({ name, label, iconName, modifier = '' }, onActivate) =>
    focusable(`button.text-key.is-action${modifier}`, `text:${name}`, onActivate, [
      iconName ? icon(iconName) : null,
      h('span', { text: label })
    ]);

  const submit = (session) => {
    clearTimeout(session.revealTimer);
    session.handle.close();
    session.onSubmit(session.value);
  };

  const keyRow = (keys) => h('div.text-entry-row', { data: { row: '' } }, keys);

  /** 末行：⇧ 大写、网址常用的 : /、退格、清空、完成。 */
  const actionRow = (session) => {
    session.shiftKey = actionKey({ name: 'shift', label: '⇧ 大写' }, () => toggleShift(session));
    session.shiftKey.setAttribute('aria-pressed', 'false');
    return keyRow([
      session.shiftKey,
      ...ACTION_ROW_SYMBOLS.map((symbol) => characterKey(session, symbol)),
      actionKey({ name: 'backspace', label: '退格', iconName: 'backspace' }, () => deleteLast(session)),
      actionKey({ name: 'clear', label: '清空', iconName: 'delete' }, () => setValue(session, '', false)),
      actionKey({ name: 'done', label: '完成', modifier: '.is-primary' }, () => submit(session))
    ]);
  };

  const keyboard = (session) => h('div.text-entry-keyboard', {
    attrs: { role: 'group', 'aria-label': '屏幕键盘' },
    data: { zone: 'text:keyboard' }
  }, [
    ...CHARACTER_ROWS.map((row) => keyRow(row.map((character) => characterKey(session, character)))),
    actionRow(session)
  ]);

  /** 快捷片段（如 https://、.com），一次追加一整段。 */
  const snippetRow = (session, snippets) => (snippets.length === 0 ? null : h('div.chip-row.text-entry-snippets', {
    data: { row: '', zone: 'text:snippets' }
  }, snippets.map((snippet, index) => chip(snippet, { key: `text:snippet:${index}`, onActivate: () => append(session, snippet) }))));

  /**
   * 物理键盘：可打印字符直接追加；Backspace 有内容时删字，内容为空时交给全局（关闭弹层）；
   * 方向键、Enter、Esc 维持默认行为。
   * @param {Session} session
   * @param {KeyboardEvent} event
   * @returns {boolean} 是否已处理
   */
  const handleKey = (session, event) => {
    if (event.ctrlKey || event.metaKey || event.altKey) return false;
    if (Array.from(event.key).length === 1) {
      append(session, event.key);
      return true;
    }
    if (event.key !== 'Backspace' || session.value.length === 0) return false;
    deleteLast(session);
    return true;
  };

  /**
   * 打开文字输入弹层。「完成」先关闭弹层再回调 onSubmit（与 Overlay.menu / confirm 的顺序一致），
   * 回调里触发的页面重绘因此不会被弹层挡住；返回键取消时不回调。
   * @param {{ title: string, value?: string, placeholder?: string, isSecret?: boolean, snippets?: string[], onSubmit: (value: string) => void }} options
   */
  const open = ({ title, value = '', placeholder = '', isSecret = false, snippets = [], onSubmit }) => {
    const session = {
      value, placeholder, isSecret, isShifted: false, isRevealing: false, revealTimer: 0,
      field: h('div.text-entry-field'), letterKeys: [], shiftKey: null, handle: null, onSubmit
    };
    session.handle = Overlay.open({
      title,
      subtitle: HINT,
      variant: 'center',
      content: [session.field, snippetRow(session, snippets), keyboard(session)],
      onKey: (event) => handleKey(session, event)
    });
    renderField(session);
  };

  return { open };
})();
