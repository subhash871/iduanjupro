/* 片源管理的弹层：从网址安装示例片源、默认倍速。 */
const SOURCE_UNSUPPORTED_ADDERS = [
  { id: 'file', iconName: 'file', title: '从文件导入（.idjplugin）' },
  { id: 'paste', iconName: 'paste', title: '粘贴插件内容' },
  { id: 'subscription', iconName: 'rss', title: '添加订阅地址' },
  { id: 'cms', iconName: 'dns', title: '添加采集站' }
];

const SourcesPanels = (() => {
  /** 从网址添加：预填示例片源地址，确认后安装并刷新列表。 */
  const openInstall = () => {
    const candidate = Catalog.allSources().find((source) => source.isInstallable);
    if (Catalog.installedSources().includes(candidate)) {
      Toast.show(`「${candidate.name}」已安装`);
      return;
    }
    let handle = null;
    const install = () => {
      Store.installExtra(candidate.id);
      handle.close();
      Toast.show(`已安装 ${candidate.name}`);
      Router.refresh();
    };
    handle = Overlay.open({
      title: '从网址添加',
      subtitle: '演示环境已预填示例片源地址',
      content: [
        h('p.sources-url', { text: candidate.installUrl }),
        h('p.sheet-message', { text: `${candidate.name} · ${candidate.kind} · v${candidate.version}` }),
        h('div.sheet-actions', {}, [
          focusable('button.btn.is-glass', 'install:cancel', () => handle.close(), ['取消']),
          focusable('button.btn.is-primary', 'install:confirm', install, ['安装'])
        ])
      ]
    });
    Focus.focusKey('install:confirm');
  };

  /** 默认倍速：新打开的视频按此倍速播放（原版 SourcesScreen 播放设置）。 */
  const openSpeed = () => Overlay.menu({
    title: '默认倍速',
    subtitle: '新打开的视频按此倍速播放',
    options: PLAYER_SPEEDS.map((speed) => ({
      key: `default-speed:${speed}`,
      label: PlayerChrome.speedText(speed),
      isSelected: speed === Store.getSpeed(),
      onSelect: () => { Store.setSpeed(speed); Router.refresh(); }
    }))
  });

  return { openInstall, openSpeed };
})();
