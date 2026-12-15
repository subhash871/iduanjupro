/* DOM 与格式化小工具。原型通过 file:// 直接打开，Chromium 会拦截 file:// 下的
 * ES module 加载，所以各脚本以经典脚本方式按序加载，顶层 const 即命名空间。 */
const SECONDS_PER_MINUTE = 60;
const TEN_THOUSAND = 10000;
const MS_PER_SECOND = 1000;
const HOURS_PER_DAY = 24;

/**
 * 创建元素。spec 形如 'button.card.is-wide'。
 * @param {string} spec 标签名加可选类名
 * @param {{ attrs?: Object<string,string>, data?: Object<string,string>, on?: Object<string,Function>, text?: string }} [props]
 * @param {Array<Node|string|null|false|undefined>} [children]
 * @returns {HTMLElement}
 */
const h = (spec, { attrs = {}, data = {}, on = {}, text } = {}, children = []) => {
  const [tag, ...classes] = spec.split('.');
  const el = document.createElement(tag);
  if (classes.length > 0) el.className = classes.join(' ');
  Object.entries(attrs).forEach(([name, value]) => el.setAttribute(name, value));
  Object.entries(data).forEach(([name, value]) => { el.dataset[name] = value; });
  Object.entries(on).forEach(([name, handler]) => el.addEventListener(name, handler));
  if (text !== undefined) el.textContent = text;
  el.append(...children.filter((child) => child !== null && child !== false && child !== undefined));
  return el;
};

/**
 * 可聚焦按钮的快捷构造。
 * @param {string} spec 标签与类名，通常是 'button.xxx'
 * @param {string} key 稳定的焦点 key
 * @param {Function} onActivate Enter / 点击时执行
 * @param {Array<Node|string|null>} [children]
 * @returns {HTMLElement}
 */
const focusable = (spec, key, onActivate, children = []) =>
  h(spec, { attrs: { type: 'button' }, data: { focus: key }, on: { click: onActivate } }, children);

/**
 * 秒数格式化为 m:ss 或 h:mm:ss。
 * @param {number} totalSeconds
 * @returns {string}
 */
const formatTime = (totalSeconds) => {
  const safe = Math.max(0, Math.floor(Number.isFinite(totalSeconds) ? totalSeconds : 0));
  const hours = Math.floor(safe / (SECONDS_PER_MINUTE * SECONDS_PER_MINUTE));
  const minutes = Math.floor(safe / SECONDS_PER_MINUTE) % SECONDS_PER_MINUTE;
  const seconds = String(safe % SECONDS_PER_MINUTE).padStart(2, '0');
  return hours > 0 ? `${hours}:${String(minutes).padStart(2, '0')}:${seconds}` : `${minutes}:${seconds}`;
};

/**
 * 热度数值（单位：万）格式化，如 500.6 → "500.6万"。
 * @param {number} heatInTenThousands
 * @returns {string}
 */
const formatHeat = (heatInTenThousands) =>
  heatInTenThousands >= TEN_THOUSAND ? `${(heatInTenThousands / TEN_THOUSAND).toFixed(1)}亿` : `${heatInTenThousands}万`;

/**
 * 相对时间文案，如 "刚刚""5 分钟前""3 天前"。
 * @param {number} timestamp 毫秒时间戳
 * @returns {string}
 */
const formatAgo = (timestamp) => {
  const minutes = Math.floor((Date.now() - timestamp) / (SECONDS_PER_MINUTE * MS_PER_SECOND));
  if (minutes < 1) return '刚刚';
  if (minutes < SECONDS_PER_MINUTE) return `${minutes} 分钟前`;
  const hours = Math.floor(minutes / SECONDS_PER_MINUTE);
  return hours < HOURS_PER_DAY ? `${hours} 小时前` : `${Math.floor(hours / HOURS_PER_DAY)} 天前`;
};
