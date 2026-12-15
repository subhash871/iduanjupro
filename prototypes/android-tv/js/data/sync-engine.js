/* WebDAV 多端同步（演示）：流程与文案对齐原版 data/WebDAVSync.kt、ui/profile/WebDAVSyncScreen.kt。
 * 原型没有真实服务器：云端文件 sync.idjbackup 存在本地存储里（Store.getCloudFile）。
 * 第一次连上云端时，里面已有一台 iPhone 的观看记录，用来演示「手机看到哪，电视接着看」。 */
const Sync = (() => {
  const CHANGE_EVENT = 'idj:sync-change';
  const DEFAULT_FOLDER = 'iDuanJu';
  const PEER_DEVICE = 'iPhone';
  const SNAPSHOT_VERSION = 1;
  const SIMULATED_LATENCY_MS = 900;
  const AUTO_SYNC_MIN_INTERVAL_MS = 90_000;
  const MINUTE_MS = 60_000;
  const DOWNLOAD_REVOKE_DELAY_MS = 1000;
  const BYTES_PER_KB = 1024;
  const DEMO_CLIP_SECONDS = 96;
  const PEER_DEMO_EPISODE = 8;
  const PEER_DEMO_POSITION_SECONDS = 48;
  const URL_PATTERN = /^https?:\/\//;
  const DEFAULT_DETAIL = '与 iOS / Android 多端互通：双向合并播放进度（含删除）与收藏。';
  const BUSY_TEXT = { test: '正在测试连接…', sync: '同步中…', push: '正在上传…', pull: '正在拉取…' };
  /* 云端初始内容：iPhone 上的观看进度与收藏 */
  const PEER_HISTORY = [
    { showId: 's09', episode: 12, position: 35, minutesAgo: 12 },
    { showId: 's16', episode: 5, position: 61, minutesAgo: 50 }
  ];
  const PEER_FAVORITES = [{ showId: 's16', minutesAgo: 30 }];
  /* 原版「常用服务快捷填充」 */
  const PRESETS = [
    { id: 'jianguoyun', title: '坚果云 WebDAV', url: 'https://dav.jianguoyun.com/dav/', subtitle: 'https://dav.jianguoyun.com/dav/', hint: '已填入坚果云地址，请填写注册邮箱与应用专用密码' },
    { id: 'nas', title: 'Alist / OpenList / NAS', url: 'https://your-nas.example.com/dav/', subtitle: '支持局域网 http:// 与公网 https://', hint: '请将地址改为你的 WebDAV 根路径' }
  ];
  let busyText = null;

  const emitChange = () => window.dispatchEvent(new CustomEvent(CHANGE_EVENT));
  const delay = (ms) => new Promise((resolve) => setTimeout(resolve, ms));

  /** @returns {{ serverUrl: string, username: string, password: string, folder: string, isAutoSync: boolean, lastSyncAt: number, lastStatus: string, lastPulled: object[] }} */
  const config = () => ({
    serverUrl: '', username: '', password: '', folder: '', isAutoSync: false, lastSyncAt: 0, lastStatus: '', lastPulled: [],
    ...Store.getSyncState()
  });

  /** @param {object} patch 局部更新同步配置并通知界面 */
  const saveConfig = (patch) => {
    Store.setSyncState({ ...config(), ...patch });
    emitChange();
  };

  const isConfigured = () => {
    const { serverUrl, username, password } = config();
    return Boolean(serverUrl && username && password);
  };

  const ensureValid = () => {
    const { serverUrl, username, password } = config();
    if (!URL_PATTERN.test(serverUrl)) throw new Error('WebDAV 地址格式无效（需以 http:// 或 https:// 开头）');
    if (!username || !password) throw new Error('请填写账号与应用密码');
  };

  const peerProgress = ({ showId, episode, position, updatedAt }) =>
    ({ showId, episode, position, duration: DEMO_CLIP_SECONDS, updatedAt, device: PEER_DEVICE });

  const seedCloud = () => {
    const now = Date.now();
    const history = PEER_HISTORY.map((seed) => peerProgress({ ...seed, updatedAt: now - seed.minutesAgo * MINUTE_MS }));
    return {
      version: SNAPSHOT_VERSION, device: PEER_DEVICE, exportedAt: now,
      history: Object.fromEntries(history.map((record) => [record.showId, record])),
      favorites: PEER_FAVORITES.map(({ showId, minutesAgo }) => ({ showId, addedAt: now - minutesAgo * MINUTE_MS })),
      tombstones: { history: {}, favorites: {} }
    };
  };

  const readCloud = () => {
    const existing = Store.getCloudFile();
    if (existing) return existing;
    const seeded = seedCloud();
    Store.setCloudFile(seeded);
    return seeded;
  };

  const snapshotOf = (library) => ({ version: SNAPSHOT_VERSION, device: Store.LOCAL_DEVICE, exportedAt: Date.now(), ...library });
  const sizeInKb = (snapshot) => Math.max(1, Math.round(JSON.stringify(snapshot).length / BYTES_PER_KB));

  const pullAndMerge = () => {
    const { library, summary } = SyncMerge.merge(Store.exportLibrary(), readCloud());
    Store.importLibrary(library);
    const pulled = summary.pulledProgress.map(({ showId, episode, position, device }) => ({ showId, episode, position, device }));
    return { library, summary, pulled };
  };

  /* 各操作的实际内容；isStamped 表示成功后记录同步时间 */
  const OPERATIONS = {
    test: () => {
      readCloud();
      return { message: 'WebDAV 连接正常', isStamped: false };
    },
    sync: () => {
      const { library, summary, pulled } = pullAndMerge();
      Store.setCloudFile(snapshotOf(library));
      return { message: `双向合并完成 · ${SyncMerge.describe(summary)}`, isStamped: true, pulled };
    },
    push: () => {
      const snapshot = snapshotOf(Store.exportLibrary());
      Store.setCloudFile(snapshot);
      return { message: `已上传到云端（${sizeInKb(snapshot)} KB）`, isStamped: true };
    },
    pull: () => {
      const { summary, pulled } = pullAndMerge();
      return { message: `云端拉取成功 · ${SyncMerge.describe(summary)}`, isStamped: true, pulled };
    }
  };

  const applyOperation = (kind) => {
    ensureValid();
    const { message, isStamped, pulled } = OPERATIONS[kind]();
    saveConfig({ lastStatus: message, ...(isStamped ? { lastSyncAt: Date.now() } : {}), ...(pulled ? { lastPulled: pulled } : {}) });
    return { message, isError: false };
  };

  /**
   * 执行一次同步操作（带模拟网络延迟）；同一时间只允许一个操作。
   * @param {'test'|'sync'|'push'|'pull'} kind 测试并保存 / 双向同步 / 仅上传 / 仅拉取
   * @returns {Promise<{ message: string, isError: boolean }>}
   */
  const run = async (kind) => {
    if (busyText) return { message: busyText, isError: true };
    busyText = BUSY_TEXT[kind];
    emitChange();
    await delay(SIMULATED_LATENCY_MS);
    try {
      return applyOperation(kind);
    } catch (error) {
      saveConfig({ lastStatus: error.message });
      return { message: error.message, isError: true };
    } finally {
      busyText = null;
      emitChange();
    }
  };

  /**
   * 原版自动多端同步：开启后在启动与切到后台时双向合并，两次至少间隔 90 秒。
   * @returns {Promise<{ message: string, isError: boolean }|null>} 未触发时为 null
   */
  const autoSyncIfNeeded = async () => {
    const { isAutoSync, lastSyncAt } = config();
    if (!isAutoSync || !isConfigured() || busyText) return null;
    if (Date.now() - lastSyncAt < AUTO_SYNC_MIN_INTERVAL_MS) return null;
    return run('sync');
  };

  /** 「我的」页右侧的状态：未配置 / 已配置 / 已开启自动 / 自动 · 3 分钟前。 */
  const statusBadge = () => {
    if (!isConfigured()) return '未配置';
    const { isAutoSync, lastSyncAt } = config();
    if (lastSyncAt > 0) return isAutoSync ? `自动 · ${formatAgo(lastSyncAt)}` : formatAgo(lastSyncAt);
    return isAutoSync ? '已开启自动' : '已配置';
  };

  const formatStamp = (timestamp) => {
    const date = new Date(timestamp);
    const pad = (value) => String(value).padStart(2, '0');
    return `${date.getMonth() + 1}月${date.getDate()}日 ${pad(date.getHours())}:${pad(date.getMinutes())}`;
  };

  /** 状态卡说明：进行中的操作 > 上次结果（带时间）> 默认介绍。 */
  const statusDetail = () => {
    if (busyText) return busyText;
    const { lastStatus, lastSyncAt } = config();
    if (!lastStatus) return DEFAULT_DETAIL;
    return lastSyncAt > 0 ? `${lastStatus} · ${formatStamp(lastSyncAt)}` : lastStatus;
  };

  /**
   * 常用服务快捷填充：写入地址，远程目录为空时填默认值。
   * @param {string} presetId
   * @returns {string} 给用户的提示
   */
  const applyPreset = (presetId) => {
    const preset = PRESETS.find((entry) => entry.id === presetId);
    saveConfig({ serverUrl: preset.url, folder: config().folder || DEFAULT_FOLDER });
    return preset.hint;
  };

  /** 演示：让云端出现一条来自 iPhone 的新进度，方便反复演示双向同步。 */
  const simulatePeerActivity = () => {
    const cloud = readCloud();
    const watched = new Set([...Object.keys(cloud.history), ...Object.keys(Store.exportLibrary().history)]);
    const show = Catalog.ranking().find((candidate) => !watched.has(candidate.id));
    if (!show) return '云端和本机已看过全部演示剧集';
    const episode = Math.min(PEER_DEMO_EPISODE, Catalog.playableEpisodes(show));
    const record = peerProgress({ showId: show.id, episode, position: PEER_DEMO_POSITION_SECONDS, updatedAt: Date.now() });
    Store.setCloudFile({ ...cloud, device: PEER_DEVICE, exportedAt: Date.now(), history: { ...cloud.history, [show.id]: record } });
    return `云端已更新：${PEER_DEVICE} 看到《${show.title}》第 ${episode} 集`;
  };

  const fileStamp = () => {
    const now = new Date();
    const pad = (value) => String(value).padStart(2, '0');
    return `${now.getFullYear()}${pad(now.getMonth() + 1)}${pad(now.getDate())}-${pad(now.getHours())}${pad(now.getMinutes())}`;
  };

  /** 原版「导出完整备份（.idjbackup）」：浏览器里直接下载合并快照。 */
  const exportBackup = () => {
    const snapshot = snapshotOf(Store.exportLibrary());
    const url = URL.createObjectURL(new Blob([JSON.stringify(snapshot)], { type: 'application/octet-stream' }));
    h('a', { attrs: { href: url, download: `i短剧备份-${fileStamp()}.idjbackup` } }).click();
    setTimeout(() => URL.revokeObjectURL(url), DOWNLOAD_REVOKE_DELAY_MS);
    return `已导出完整备份（${sizeInKb(snapshot)} KB）`;
  };

  return {
    CHANGE_EVENT,
    DEFAULT_FOLDER,
    PRESETS,
    run,
    autoSyncIfNeeded,
    config,
    saveConfig,
    isConfigured,
    busyText: () => busyText,
    statusBadge,
    statusDetail,
    applyPreset,
    clearConfig: () => {
      Store.setSyncState({});
      emitChange();
    },
    simulatePeerActivity,
    exportBackup
  };
})();
