/* 搜索页屏幕键盘：A–Z、0–9 网格加「清空」「退格」，并把电脑物理键映射为同样的编辑动作。
 * 只负责「旧查询串 → 新查询串」的编辑函数，重绘与焦点保持由 search.js 处理。 */
const SearchKeyboard = (() => {
  const CHARACTERS = [...'ABCDEFGHIJKLMNOPQRSTUVWXYZ1234567890'];
  const MAX_QUERY_LENGTH = 16;
  const EDITABLE_CHARACTER = /^[a-z0-9]$/i;
  const KEY_PREFIX = 'search:key:';
  const FIRST_KEY = `${KEY_PREFIX}${CHARACTERS[0]}`;

  /** @typedef {(query: string) => string} QueryEdit 把旧查询串变成新查询串 */

  const appendCharacter = (query, character) =>
    (query.length >= MAX_QUERY_LENGTH ? query : `${query}${character.toUpperCase()}`);
  const deleteLast = (query) => Array.from(query).slice(0, -1).join('');
  const clearAll = () => '';

  const characterKey = (character, onEdit) => focusable(
    'button.search-key',
    `${KEY_PREFIX}${character}`,
    () => onEdit((query) => appendCharacter(query, character)),
    [character]
  );

  const actionKey = ({ name, label, iconName, edit }, onEdit) => focusable(
    'button.search-key.is-action',
    `${KEY_PREFIX}${name}`,
    () => onEdit(edit),
    [iconName ? icon(iconName) : null, h('span', { text: label })]
  );

  /**
   * 构建屏幕键盘（6 列网格，末行为清空 / 退格）。
   * 键盘吸顶不随右栏滚动，标记为横向全高入口：右栏任意高度左移都能回到键盘（优先分区记忆）。
   * @param {(edit: QueryEdit) => void} onEdit 按键回调，参数是编辑函数
   * @returns {HTMLElement}
   */
  const build = (onEdit) => h('div.search-keyboard', {
    attrs: { role: 'group', 'aria-label': '屏幕键盘' },
    data: { zone: 'search:keyboard', navCatchAll: '' }
  }, [
    ...CHARACTERS.map((character) => characterKey(character, onEdit)),
    actionKey({ name: 'clear', label: '清空', iconName: 'delete', edit: clearAll }, onEdit),
    actionKey({ name: 'backspace', label: '退格', iconName: 'backspace', edit: deleteLast }, onEdit)
  ]);

  /**
   * 把物理键盘事件翻译成编辑函数；字母数字追加，Backspace 仅在有输入时删字，其余返回 null。
   * @param {KeyboardEvent} event
   * @param {string} query 当前查询串
   * @returns {QueryEdit | null}
   */
  const editForEvent = (event, query) => {
    if (event.ctrlKey || event.metaKey || event.altKey) return null;
    if (EDITABLE_CHARACTER.test(event.key)) return (current) => appendCharacter(current, event.key);
    if (event.key === 'Backspace' && query.length > 0) return deleteLast;
    return null;
  };

  return { FIRST_KEY, build, editForEvent };
})();
