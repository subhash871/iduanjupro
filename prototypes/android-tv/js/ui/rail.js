/* 左侧导航栏：原版宽屏（≥840dp）把底部 Dock 改为侧栏并带搜索钮，电视沿用这一形态。 */
const Rail = (() => {
  const TABS = [
    { name: 'search', label: '搜索', iconName: 'search' },
    { name: 'home', label: '首页', iconName: 'home' },
    { name: 'discover', label: '找剧', iconName: 'grid' },
    { name: 'mine', label: '我的', iconName: 'person' }
  ];
  let element = null;

  const tabButton = ({ name, label, iconName }) => {
    const button = focusable('button.rail-item', `rail:${name}`, () => Router.switchTab(name), [
      icon(iconName),
      h('span.rail-label', { text: label })
    ]);
    button.dataset.tab = name;
    return h('li', {}, [button]);
  };

  /** @returns {HTMLElement} 侧栏根元素 */
  const build = () => {
    element = h('nav.rail', { attrs: { 'aria-label': '主导航' }, data: { zone: 'rail', navCatchAll: '' } }, [
      h('div.rail-brand', { attrs: { 'aria-hidden': 'true' } }, [h('span.rail-brand-mark', { text: 'i' })]),
      h('ul.rail-list', {}, TABS.map(tabButton))
    ]);
    return element;
  };

  /**
   * 标记当前 Tab；从内容区左移进入侧栏时，优先落在当前 Tab 上。
   * @param {string} name
   */
  const setCurrent = (name) => {
    element.dataset.lastFocus = `rail:${name}`;
    element.querySelectorAll('.rail-item').forEach((button) => {
      const isCurrent = button.dataset.tab === name;
      button.classList.toggle('is-current', isCurrent);
      if (isCurrent) button.setAttribute('aria-current', 'page');
      else button.removeAttribute('aria-current');
    });
  };

  return {
    build,
    setCurrent,
    focusTab: (name) => Focus.focusKey(`rail:${name}`),
    contains: (node) => Boolean(node && element.contains(node))
  };
})();
