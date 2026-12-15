/* 演示数据：全部为虚构内容，结构对齐原版插件下发的字段（标题、集数、更新状态、题材、热度、收藏数、出品方、主演、简介）。
 * palette 用于生成 CSS 海报与氛围光；clip 对应 media/ 下的演示片段。 */
const CATALOG_SOURCES = [
  { id: 'demo-drama', name: '演示短剧', kind: '短剧', version: '1.2.0', origin: 'i短剧示例', enabledByDefault: true, boards: ['全部榜单', '真人剧', '漫剧', '剧星榜'] },
  { id: 'demo-ai', name: '示例 AI 剧', kind: '短剧', version: '0.9.3', origin: 'i短剧示例', enabledByDefault: true, hasUpdate: true, boards: ['全部榜单', 'AI 漫剧', 'AI 真人'] },
  { id: 'demo-long', name: '示例长视频', kind: '长视频', version: '2.0.1', origin: '订阅 · demo.example.com', enabledByDefault: true, boards: ['全部', '电视剧', '电影'] },
  { id: 'demo-cms', name: '示例采集站', kind: '采集站', version: 'CMS v10', origin: 'cms.demo.example.com', enabledByDefault: false, boards: ['最新', '悬疑', '青春'] },
  { id: 'demo-new', name: '示例新片源', kind: '短剧', version: '1.0.0', origin: 'plugins.demo.example.com', enabledByDefault: true, isInstallable: true, installUrl: 'https://plugins.demo.example.com/demo-new.idjplugin', boards: ['全部榜单', '新剧榜'] }
];

const CATALOG_SHOWS = [
  { id: 's01', title: '雪夜归来的掌门', initials: 'xygldzm', sourceId: 'demo-drama', board: '真人剧', genres: ['古装', '逆袭', '武侠'], year: 2026, episodes: 82, updatedTo: null, heat: 912.4, favorites: 86.2, studio: '青岚影业', cast: ['林归晚', '沈执'], palette: ['#2b3a55', '#c9d6ea', '#0e1422'], clip: 'tide', desc: '被逐出师门的少年在雪夜归来，以一柄断剑重整没落门派。旧日同门、江湖暗桩与朝堂势力接连登场，他必须在三十日内查清师父之死的真相。' },
  { id: 's02', title: '千金回城记', initials: 'qjhcj', sourceId: 'demo-drama', board: '真人剧', genres: ['都市', '甜宠', '身份'], year: 2026, episodes: 96, updatedTo: 64, heat: 688.1, favorites: 52.7, studio: '星澜短剧', cast: ['许知意', '顾承川'], palette: ['#5a1f33', '#f2a7b8', '#1c0a12'], clip: 'ember', desc: '在小镇长大的姑娘被告知自己是首富遗落的女儿。回城第一天，她就发现家族里每个人都藏着秘密，而那位处处为难她的总裁，竟是她小时候救过的人。' },
  { id: 's03', title: '我在边城开饭馆', initials: 'wzbckfg', sourceId: 'demo-drama', board: '真人剧', genres: ['种田', '美食', '古装'], year: 2025, episodes: 72, updatedTo: null, heat: 421.6, favorites: 33.9, studio: '小满出品', cast: ['宋溪', '陆衡'], palette: ['#6b3d14', '#f3c279', '#20140a'], clip: 'ember', desc: '穿越到边关小城的厨娘，用一口铁锅收服了守城将士的胃，也卷进了一场关于军粮的阴谋。' },
  { id: 's04', title: '重回十八岁那年夏天', initials: 'zhsbsnnxt', sourceId: 'demo-drama', board: '真人剧', genres: ['重生', '青春', '校园'], year: 2026, episodes: 60, updatedTo: 41, heat: 377.0, favorites: 41.2, studio: '夏木影视', cast: ['周南星', '程野'], palette: ['#1f5c63', '#9fe3dc', '#0b1f22'], clip: 'tide', desc: '三十岁的她一觉醒来回到高考前的夏天。这一次，她想弥补所有遗憾，却发现同桌少年也带着前世的记忆。' },
  { id: 's05', title: '外卖小哥的隐藏身份', initials: 'wmxgdycsf', sourceId: 'demo-drama', board: '真人剧', genres: ['都市', '逆袭', '战神'], year: 2025, episodes: 100, updatedTo: null, heat: 1036.8, favorites: 95.4, studio: '星澜短剧', cast: ['韩烈', '白若溪'], palette: ['#2d2d33', '#ffcf5a', '#0d0d10'], clip: 'ember', desc: '每天准时送餐的外卖员，其实是退役的王牌特工。一次普通的订单，把他重新拉回暗流涌动的旧世界。' },
  { id: 's06', title: '星海机甲师', initials: 'xhjjs', sourceId: 'demo-drama', board: '漫剧', genres: ['科幻', '热血', '3D'], year: 2026, episodes: 120, updatedTo: 88, heat: 566.3, favorites: 47.5, studio: '漫游动画', cast: ['配音：江屿'], palette: ['#12204a', '#6fb7ff', '#060a1a'], clip: 'tide', desc: '废弃星港的维修工少年，意外唤醒了一台沉睡千年的古代机甲。' },
  { id: 's07', title: '剑起青云 第二季', initials: 'jqqydej', sourceId: 'demo-drama', board: '漫剧', genres: ['仙侠', '玄幻', '3D'], year: 2026, episodes: 213, updatedTo: 156, heat: 1288.0, favorites: 120.6, studio: '青云动画', cast: ['配音：顾舟'], palette: ['#1b3b2e', '#9ff0b8', '#08140f'], clip: 'aurora', desc: '青云宗外门弟子历经大比之后被卷入宗门内乱，一柄来历不明的古剑开始回应他的心声。' },
  { id: 's08', title: '灵狐与判官', initials: 'lhypg', sourceId: 'demo-drama', board: '漫剧', genres: ['奇幻', '古风', '甜宠'], year: 2025, episodes: 80, updatedTo: null, heat: 302.5, favorites: 28.1, studio: '漫游动画', cast: ['配音：云笙'], palette: ['#4a1d4f', '#f0a0e8', '#16081a'], clip: 'aurora', desc: '修行百年的灵狐为了报恩，化身凡人进入判官府当差，却总在审案时偷偷改写结局。' },
  { id: 's09', title: '闪婚老板是邻居', initials: 'shlbslj', sourceId: 'demo-drama', board: '剧星榜', genres: ['都市', '甜宠', '职场'], year: 2026, episodes: 88, updatedTo: null, heat: 744.9, favorites: 66.0, studio: '小满出品', cast: ['唐糖', '江以南'], palette: ['#6a2a1a', '#ffb38a', '#1f0c07'], clip: 'ember', desc: '为了应付催婚，她和对门的冷面邻居签下一年契约。第二天上班才知道，邻居就是新来的老板。' },
  { id: 's10', title: '妈妈的第二人生', initials: 'mmdders', sourceId: 'demo-drama', board: '剧星榜', genres: ['家庭', '成长', '温情'], year: 2025, episodes: 64, updatedTo: null, heat: 512.2, favorites: 58.3, studio: '夏木影视', cast: ['秦岚月', '周小禾'], palette: ['#3d4a2a', '#e6e29a', '#12160b'], clip: 'tide', desc: '五十岁那年，她第一次为自己报名了舞蹈班。女儿起初不理解，后来却成了她最大的观众。' },
  { id: 's11', title: '九霄神帝', initials: 'jxsd', sourceId: 'demo-ai', board: 'AI 漫剧', genres: ['玄幻', '修仙', '热血'], year: 2026, episodes: 150, updatedTo: 97, heat: 836.7, favorites: 71.8, studio: '示例 AI 工作室', cast: ['AI 生成角色'], palette: ['#3b1e5c', '#c79bff', '#120822'], clip: 'aurora', desc: '陨落的神帝转世为凡人少年，从一座边陲小镇重新开始修行之路。' },
  { id: 's12', title: '机械纪元：黎明', initials: 'jxjylm', sourceId: 'demo-ai', board: 'AI 漫剧', genres: ['科幻', '末世', '冒险'], year: 2026, episodes: 48, updatedTo: null, heat: 233.4, favorites: 19.6, studio: '示例 AI 工作室', cast: ['AI 生成角色'], palette: ['#1d3c4a', '#7ee0ff', '#07141a'], clip: 'tide', desc: '人类与机械共存的第一百年，一台拥有情感的清洁机器人决定离开城市寻找海洋。' },
  { id: 's13', title: '月下告白', initials: 'yxgb', sourceId: 'demo-ai', board: 'AI 真人', genres: ['甜宠', '校园', '治愈'], year: 2025, episodes: 56, updatedTo: null, heat: 188.0, favorites: 22.4, studio: '示例 AI 工作室', cast: ['AI 生成角色'], palette: ['#283255', '#f5e6a8', '#0b0f1f'], clip: 'aurora', desc: '每个满月的夜晚，图书馆顶楼都会出现一封没有署名的信。' },
  { id: 's14', title: '山海旅店', initials: 'shld', sourceId: 'demo-ai', board: 'AI 真人', genres: ['奇幻', '治愈', '单元'], year: 2026, episodes: 40, updatedTo: 22, heat: 276.9, favorites: 25.0, studio: '示例 AI 工作室', cast: ['AI 生成角色'], palette: ['#1e4a3c', '#ffd08a', '#0a1a14'], clip: 'ember', desc: '开在山海之间的旅店只接待迷路的客人，每位客人都会留下一个故事。' },
  { id: 's15', title: '风起长安道', initials: 'fqcad', sourceId: 'demo-long', board: '电视剧', genres: ['古装', '权谋', '悬疑'], year: 2025, episodes: 36, updatedTo: null, heat: 1520.3, favorites: 210.5, studio: '长风影业', cast: ['陈墨', '苏晚', '韩青'], palette: ['#4d2a12', '#e8b06a', '#160c05'], clip: 'ember', desc: '盛世长安，一桩离奇的贡品失窃案牵出朝野三方势力。不良帅与女仵作联手，在十二时辰里追查真相。' },
  { id: 's16', title: '深海回声', initials: 'shhs', sourceId: 'demo-long', board: '电视剧', genres: ['悬疑', '科幻', '冒险'], year: 2026, episodes: 24, updatedTo: 16, heat: 980.6, favorites: 133.2, studio: '蓝鲸影视', cast: ['林深', '许蓝'], palette: ['#0d2b45', '#5cc8e8', '#04101a'], clip: 'tide', desc: '深海科考站失联七十二小时后传回一段奇怪的声呐信号，救援队在海底发现了不该存在的东西。' },
  { id: 's17', title: '小城烟火', initials: 'xcyh', sourceId: 'demo-long', board: '电视剧', genres: ['家庭', '生活', '温情'], year: 2024, episodes: 40, updatedTo: null, heat: 640.0, favorites: 88.8, studio: '长风影业', cast: ['王小川', '李暖'], palette: ['#5a3320', '#ffc59a', '#1a0e08'], clip: 'ember', desc: '江南小城里，三户人家二十年间的悲欢离合，都藏在巷口那家早点铺的蒸汽里。' },
  { id: 's18', title: '一路向南', initials: 'ylxn', sourceId: 'demo-long', board: '电影', genres: ['公路', '喜剧', '成长'], year: 2025, episodes: 1, updatedTo: null, heat: 455.5, favorites: 61.0, studio: '蓝鲸影视', cast: ['赵一舟', '吴夏'], palette: ['#1d4d5e', '#ffe08a', '#081a20'], clip: 'tide', desc: '失业的父亲和叛逆的女儿开着一辆老旧房车，从北方小城出发，一路向南去看海。' },
  { id: 's19', title: '迷雾侦探社', initials: 'mwzts', sourceId: 'demo-cms', board: '悬疑', genres: ['悬疑', '推理', '都市'], year: 2026, episodes: 30, updatedTo: 18, heat: 358.2, favorites: 30.4, studio: '采集站资源', cast: ['顾言', '沈遥'], palette: ['#2a2f3a', '#b9c4d6', '#0c0e12'], clip: 'aurora', desc: '老城区一间不起眼的侦探社，专接警方结不了的怪案。' },
  { id: 's20', title: '青春不散场', initials: 'qcbsc', sourceId: 'demo-cms', board: '青春', genres: ['青春', '校园', '音乐'], year: 2025, episodes: 32, updatedTo: null, heat: 266.7, favorites: 27.9, studio: '采集站资源', cast: ['夏天', '林小满'], palette: ['#5a2d5f', '#ffb3d9', '#1a0c1c'], clip: 'aurora', desc: '毕业前的最后一个学期，五个好朋友决定组一支乐队参加校园音乐节。' },
  { id: 's21', title: '归途有灯', initials: 'gtyd', sourceId: 'demo-new', board: '新剧榜', genres: ['家庭', '温情', '都市'], year: 2026, episodes: 50, updatedTo: 12, heat: 96.3, favorites: 8.8, studio: '示例新片源', cast: ['周屿', '温宁'], palette: ['#4a3a14', '#ffe39a', '#161106'], clip: 'ember', desc: '在外漂泊十年的游子回到故乡，发现父亲一直为他留着门口那盏灯。' }
];

const SEARCH_DISCOVERIES = [
  { text: '外卖员竟是退役王牌特工', query: '外卖', mark: '热' },
  { text: '剑起青云 第二季 更新至 156 集', query: '剑起青云', mark: '热' },
  { text: '一觉醒来回到高考前', query: '重生', mark: '荐' },
  { text: '边关小城的厨娘', query: '边城', mark: '荐' },
  { text: '深海科考站失联七十二小时', query: '深海', mark: '' }
];

const DISCOVER_DIMENSIONS = [
  { id: 'board', name: '类型', options: ['真人剧', '漫剧', 'AI 漫剧', 'AI 真人', '电视剧', '电影'] },
  { id: 'genre', name: '题材', options: ['都市', '古装', '甜宠', '逆袭', '悬疑', '科幻', '玄幻', '家庭', '青春'] },
  { id: 'year', name: '年份', options: ['2026', '2025', '2024'] },
  { id: 'status', name: '状态', options: ['连载中', '已完结'] }
];

const DEMO_CLIPS = {
  ember: 'media/clip-ember.mp4',
  tide: 'media/clip-tide.mp4',
  aurora: 'media/clip-aurora.mp4'
};
