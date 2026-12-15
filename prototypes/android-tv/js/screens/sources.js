/* 片源管理：健康概览、按类型分组的片源开关（整组全开 / 全停）、添加片源、播放设置。
 * 对应原版 ui/profile/PluginsScreen.kt（健康卡、按类型分组、插件行、「+」菜单）与 SourcesScreen.kt（播放设置）。
 * 开关写入 Store 后，首页频道、搜索与找剧通过 Catalog 实时生效。 */
const SOURCE_KIND_ORDER = ['短剧', '长视频', '采集站'];
const SOURCE_KIND_ICONS = { 短剧: 'bolt', 长视频: 'movie', 采集站: 'dns' };
const SUBSCRIPTION_ORIGIN_PREFIX = '订阅';

const SourcesScreen = (() => {
  const versionText = (version) => (/^\d/.test(version) ? `v${version}` : version);

  const toggleSource = (source) => {
    const isEnabled = !Store.isSourceEnabled(source);
    Store.setSourceEnabled(source.id, isEnabled);
    Toast.show(`${isEnabled ? '已启用' : '已停用'}「${source.name}」`);
    Router.refresh();
  };

  const setGroupEnabled = (sources, isEnabled) => {
    sources.forEach((source) => Store.setSourceEnabled(source.id, isEnabled));
    Toast.show(`${isEnabled ? '已全部启用' : '已全部停用'} ${sources.length} 个片源`);
    Router.refresh();
  };

  /** 片源行：名称 +「可更新」徽标、「v版本 · 来源 · 状态」、右侧开关；Enter 切换。 */
  const sourceRow = (source) => {
    const isEnabled = Store.isSourceEnabled(source);
    const row = focusable('button.list-row.source-row', `sources:toggle:${source.id}`, () => toggleSource(source), [
      icon(SOURCE_KIND_ICONS[source.kind]),
      h('span.list-row-text', {}, [
        h('span.list-row-title', {}, [
          h('span', { text: source.name }),
          source.hasUpdate ? h('span.source-badge', { text: '可更新' }) : null
        ]),
        h('span.list-row-subtitle', { text: `${versionText(source.version)} · ${source.origin} · ${isEnabled ? '已启用' : '已停用'}` })
      ]),
      toggleSwitch(isEnabled)
    ]);
    row.setAttribute('aria-pressed', String(isEnabled));
    return row;
  };

  const kindGroup = (kind, sources) => h('section.sources-group', { data: { row: '' } }, [
    h('header.sources-group-header', {}, [
      h('h3.sources-group-title', { text: `${kind} · ${sources.length}` }),
      h('div.sources-group-actions', {}, [
        chip('全开', { key: `sources:group:${kind}:on`, onActivate: () => setGroupEnabled(sources, true) }),
        chip('全停', { key: `sources:group:${kind}:off`, onActivate: () => setGroupEnabled(sources, false) })
      ])
    ]),
    h('div.list-group', { data: { zone: `sources:list:${kind}` } }, sources.map(sourceRow))
  ]);

  const settingsSection = ({ title, rows }) => h('section.sources-group', { data: { row: '' } }, [
    h('header.sources-group-header', {}, [h('h3.sources-group-title', { text: title })]),
    h('div.list-group', {}, rows)
  ]);

  const addSection = () => settingsSection({
    title: '添加片源',
    rows: [
      listRow({ key: 'sources:add:url', iconName: 'link', title: '从网址添加', subtitle: '演示：安装示例新片源', onActivate: SourcesPanels.openInstall }),
      ...SOURCE_UNSUPPORTED_ADDERS.map(({ id, iconName, title }) =>
        listRow({ key: `sources:add:${id}`, iconName, title, onActivate: () => Toast.show('演示环境请使用「从网址添加」') }))
    ]
  });

  const playbackSection = () => {
    const isAutoNext = Store.isAutoNext();
    return settingsSection({
      title: '播放设置',
      rows: [
        listRow({ key: 'sources:speed', iconName: 'speed', title: '默认倍速', onActivate: SourcesPanels.openSpeed,
          trailing: h('span.sources-value', { text: PlayerChrome.speedText(Store.getSpeed()) }) }),
        listRow({ key: 'sources:autonext', iconName: 'skipNext', title: '自动连播', subtitle: '播完自动进入下一集',
          trailing: toggleSwitch(isAutoNext), onActivate: () => { Store.setAutoNext(!isAutoNext); Router.refresh(); } })
      ]
    });
  };

  /** 健康卡：已启用 n/N、可更新、订阅源（原版 PL:1343-1371）。 */
  const healthCards = (installed) => {
    const cards = [
      { value: `${Catalog.enabledSources().length}/${installed.length}`, label: '已启用' },
      { value: String(installed.filter((source) => source.hasUpdate).length), label: '可更新' },
      { value: String(installed.filter((source) => source.origin.startsWith(SUBSCRIPTION_ORIGIN_PREFIX)).length), label: '订阅源' }
    ];
    return h('ul.sources-health', {}, cards.map(({ value, label }) => h('li.health-card', {}, [
      h('span.health-value', { text: value }),
      h('span.health-label', { text: label })
    ])));
  };

  const mount = () => {
    const installed = Catalog.installedSources();
    const groups = SOURCE_KIND_ORDER
      .map((kind) => ({ kind, sources: installed.filter((source) => source.kind === kind) }))
      .filter(({ sources }) => sources.length > 0);
    return h('section.sources-screen', { data: { scrollY: '', scrollKey: 'page' } }, [
      h('div.ambient-glow'),
      h('div.sources-layout', {}, [
        h('aside.sources-aside', {}, [
          h('h2.sources-title', { text: '片源管理' }),
          h('p.sources-intro', { text: '启用或停用片源会立即影响首页频道、搜索和找剧。插件在独立沙箱中运行，彼此的 Cookie 与存储互相隔离。' }),
          healthCards(installed)
        ]),
        h('div.sources-main', {}, [...groups.map(({ kind, sources }) => kindGroup(kind, sources)), addSection(), playbackSection()])
      ])
    ]);
  };

  return { mount, initialFocus: () => `sources:toggle:${Catalog.installedSources()[0]?.id}` };
})();

Router.register('sources', SourcesScreen);
