/* WebDAV 多端同步（二级页）：对应原版 ui/profile/WebDAVSyncScreen.kt，文案照抄原版，按 16:9 重排为两栏。
 * 左栏吸顶：状态卡、同步操作、结果提示、「最近一次从云端合并」（电视端新增的「手机看到哪，电视接着看」入口）；
 * 右栏随页面滚动：常用服务快捷填充、服务器配置、管理、演示。
 * 两栏各是一个分区，并标记为横向全高入口（data-nav-catch-all）：上下移动不越栏，
 * 左右移动不要求高度重叠，总能跨到另一栏，并优先回到该栏上次停留的位置。
 * 同步逻辑全部在 Sync（data/sync-engine.js），本页只负责呈现与转发操作。 */
(() => {
  const PULLED_LIMIT = 4;
  const SECRET_DOT = '•';
  const KEY_NOW = 'sync:now';
  const KEY_FIRST_PRESET = 'sync:preset:jianguoyun';
  const FOOTNOTE = '密码只保存在本机，不会写入导出的备份文件。坚果云请前往网页版「安全选项」生成应用专用密码。';
  const CLEARED_MESSAGE = '已清除 WebDAV 配置';
  const TOOL_BUTTONS = [
    { kind: 'test', label: '测试并保存' },
    { kind: 'push', label: '仅上传' },
    { kind: 'pull', label: '仅拉取' }
  ];
  /* 原版 LinkRow 图标：坚果云 Cloud、NAS Dns */
  const PRESET_ICONS = { jianguoyun: 'cloudUpload', nas: 'dns' };
  /* 原版四个 GlassTextField：占位文字与图标照抄；label 在填写后显示在值上方 */
  const FIELDS = [
    { name: 'serverUrl', iconName: 'link', label: '服务器地址', placeholder: '服务器地址，如 https://dav.jianguoyun.com/dav/', snippets: ['https://', 'http://', '.com', '/dav/'] },
    { name: 'username', iconName: 'person', label: '账号 / 邮箱', placeholder: '账号 / 邮箱', snippets: ['@qq.com', '@163.com', '@gmail.com', '.com'] },
    { name: 'password', iconName: 'key', label: '应用密码', placeholder: '应用密码', isSecret: true, snippets: [] },
    { name: 'folder', iconName: 'folder', label: '远程目录', placeholder: `远程目录（默认 ${Sync.DEFAULT_FOLDER}）`, snippets: [Sync.DEFAULT_FOLDER] }
  ];
  let activeEntry = null;

  const initialFocus = () => (Sync.isConfigured() ? KEY_NOW : KEY_FIRST_PRESET);
  const isInFront = (entry) => Router.top() === entry && !Overlay.topRoot();

  /** 引擎状态变化（忙碌、配置、结果）时原地重绘；有弹层或已离开本页时不打扰，回到本页时会重新 mount。 */
  const handleSyncChange = () => {
    if (activeEntry && isInFront(activeEntry)) Router.refresh({ fallbackKey: initialFocus() });
  };

  /* ---------- 同步操作 ---------- */

  const showOutcome = (entry, outcome) => {
    entry.state.result = outcome;
    if (isInFront(entry)) Router.refresh();
  };

  /** 忙碌时再按无效；结果写入页面状态并弹 Toast（原版 runAction）。 */
  const runOperation = (entry, kind) => {
    if (Sync.busyText()) return;
    Sync.run(kind)
      .then((outcome) => showOutcome(entry, outcome))
      .catch((error) => console.error(`WebDAV 操作「${kind}」出错：${error.message}`));
  };

  const markBusy = (element, isBusy) => {
    if (isBusy) element.setAttribute('aria-disabled', 'true');
    return element;
  };

  /* ---------- 左栏 ---------- */

  const statusCard = () => {
    const isConfigured = Sync.isConfigured();
    return h('div.sync-status', {}, [
      h('span.sync-status-icon', {}, [icon(isConfigured ? 'cloudUpload' : 'cloudOff')]),
      h('div.sync-status-text', {}, [
        h('h3.sync-status-title', { text: isConfigured ? '多端智能合并同步' : '尚未配置 WebDAV' }),
        h('p.sync-status-detail', { text: Sync.statusDetail() })
      ])
    ]);
  };

  /** 主按钮与三个玻璃按钮；忙碌时主按钮显示进行中的文案并转圈，四个按钮都变暗。 */
  const actionButtons = (entry) => {
    const busyText = Sync.busyText();
    const busyClass = busyText ? '.is-busy' : '';
    const primary = focusable(`button.btn.is-primary.sync-now${busyClass}`, KEY_NOW, () => runOperation(entry, 'sync'), [
      icon('sync'),
      h('span', { text: busyText ?? '立即双向同步（推荐）' })
    ]);
    const tools = TOOL_BUTTONS.map(({ kind, label }) =>
      markBusy(focusable(`button.btn.is-glass.sync-tool${busyClass}`, `sync:${kind}`, () => runOperation(entry, kind), [label]), busyText));
    return h('div.sync-actions', { data: { row: '' } }, [
      markBusy(primary, busyText),
      h('div.sync-tools', {}, tools)
    ]);
  };

  /** 原版 Note：上次操作的结果，错误用 danger 色。 */
  const resultNote = ({ result }) => (result
    ? h(`p.sync-note${result.isError ? '.is-error' : ''}`, { attrs: { role: 'status' }, text: result.message })
    : null);

  const pulledRow = (record) => listRow({
    key: `sync:pulled:${record.showId}`,
    iconName: 'cloudDownload',
    title: `《${Catalog.showById(record.showId).title}》`,
    subtitle: `看到第 ${record.episode} 集 · ${formatTime(record.position)}${deviceSuffix(record)}`,
    trailing: h('span.sync-resume', {}, [h('span', { text: '接着看' }), icon('play')]),
    onActivate: () => Actions.resume(record.showId)
  });

  /** 「最近一次从云端合并」：手机上看到哪，电视上 Enter 接着看；列表为空时不显示。 */
  const pulledSection = () => {
    const records = Sync.config().lastPulled
      .filter(({ showId }) => Catalog.showById(showId))
      .slice(0, PULLED_LIMIT);
    if (records.length === 0) return null;
    return h('section.sync-pulled', { data: { row: '' } }, [
      h('h3.sync-group-title', { text: '最近一次从云端合并' }),
      h('div.list-group', {}, records.map(pulledRow))
    ]);
  };

  const aside = (entry) => h('aside.sync-aside', { data: { zone: 'sync:aside', navCatchAll: '' } }, [
    h('h2.sync-title', { text: 'WebDAV 多端同步' }),
    statusCard(),
    actionButtons(entry),
    resultNote(entry.state),
    pulledSection()
  ]);

  /* ---------- 右栏 ---------- */

  const settingsGroup = ({ title, rows, footer }) => h('section.sync-group', { data: { row: '' } }, [
    h('h3.sync-group-title', { text: title }),
    h('div.list-group', {}, rows),
    footer ? h('p.sync-footnote', { text: footer }) : null
  ]);

  /** 快捷填充：写入地址（远程目录为空时填默认值），提示同时写入结果并弹 Toast。 */
  const presetRow = (entry, preset) => listRow({
    key: `sync:preset:${preset.id}`,
    iconName: PRESET_ICONS[preset.id],
    title: preset.title,
    subtitle: preset.subtitle,
    onActivate: () => {
      entry.state.result = { message: Sync.applyPreset(preset.id), isError: false };
      if (isInFront(entry)) Router.refresh();
    }
  });

  const editField = (field, value) => TextEntry.open({
    title: field.label,
    value,
    placeholder: field.placeholder,
    isSecret: field.isSecret ?? false,
    snippets: field.snippets,
    onSubmit: (nextValue) => Sync.saveConfig({ [field.name]: nextValue })
  });

  /** 配置字段行：空时显示占位文字；填写后上方小字为字段名，下方为值（密码为掩码）。Enter 打开屏幕键盘。 */
  const fieldRow = (field, value) => {
    const shown = field.isSecret ? SECRET_DOT.repeat(Array.from(value).length) : value;
    const text = value
      ? [h('span.sync-field-label', { text: field.label }), h('span.sync-field-value', { text: shown })]
      : [h('span.sync-field-placeholder', { text: field.placeholder })];
    return focusable('button.list-row.sync-field', `sync:field:${field.name}`, () => editField(field, value), [
      icon(field.iconName),
      h('span.list-row-text', {}, text),
      icon('chevronRight')
    ]);
  };

  const autoRow = (isAutoSync) => {
    const row = listRow({
      key: 'sync:auto',
      iconName: 'sync',
      title: '自动多端同步',
      subtitle: '启动与切到后台时自动双向合并观看进度与收藏',
      trailing: toggleSwitch(isAutoSync),
      onActivate: () => Sync.saveConfig({ isAutoSync: !isAutoSync })
    });
    row.setAttribute('aria-pressed', String(isAutoSync));
    return row;
  };

  const confirmClear = (entry) => Overlay.confirm({
    title: '清除 WebDAV 配置？',
    message: '仅清除本机保存的服务器信息与密码，不会删除云端已同步文件。',
    confirmLabel: '清除配置',
    onConfirm: () => {
      entry.state.result = { message: CLEARED_MESSAGE, isError: false };
      Sync.clearConfig();
    }
  });

  const manageGroup = (entry) => settingsGroup({
    title: '管理',
    rows: [listRow({ key: 'sync:clear', iconName: 'delete', title: '清除 WebDAV 配置', isDanger: true, onActivate: () => confirmClear(entry) })]
  });

  const demoGroup = (entry) => settingsGroup({
    title: '演示',
    rows: [listRow({
      key: 'sync:demo:peer',
      iconName: 'history',
      title: '模拟 iPhone 观看新进度',
      subtitle: '演示工具：在云端写入一条手机上的新进度，再点「立即双向同步」',
      onActivate: () => {
        entry.state.result = { message: Sync.simulatePeerActivity(), isError: false };
        if (isInFront(entry)) Router.refresh();
      }
    })]
  });

  const main = (entry) => {
    const { isAutoSync, ...values } = Sync.config();
    return h('div.sync-main', { data: { zone: 'sync:main', navCatchAll: '' } }, [
      settingsGroup({ title: '常用服务快捷填充', rows: Sync.PRESETS.map((preset) => presetRow(entry, preset)) }),
      settingsGroup({
        title: '服务器配置',
        rows: [...FIELDS.map((field) => fieldRow(field, values[field.name])), autoRow(isAutoSync)],
        footer: FOOTNOTE
      }),
      Sync.isConfigured() ? manageGroup(entry) : null,
      demoGroup(entry)
    ]);
  };

  /* ---------- 页面注册 ---------- */

  const mount = (entry) => {
    if (!activeEntry) window.addEventListener(Sync.CHANGE_EVENT, handleSyncChange);
    activeEntry = entry;
    return h('section.sync-screen', { data: { scrollY: '', scrollKey: 'page' } }, [
      h('div.ambient-glow'),
      h('div.sync-layout', {}, [aside(entry), main(entry)])
    ]);
  };

  const unmount = () => {
    window.removeEventListener(Sync.CHANGE_EVENT, handleSyncChange);
    activeEntry = null;
  };

  Router.register('sync', { mount, initialFocus, unmount });
})();
