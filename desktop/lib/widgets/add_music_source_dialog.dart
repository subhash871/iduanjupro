import 'dart:io';
import 'package:file_picker/file_picker.dart';
import 'package:material_ui/material_ui.dart';
import '../core/app_controller.dart';
import '../theme/doodle_kit.dart';
import '../theme/idj_theme.dart';
import 'desktop_chrome.dart';

/// Unified Modal Dialog for adding Music Sources:
/// 0: Online URL / Subscription (.idjplugin / MusicFree plugins.json / LX .js)
/// 1: Paste JS Script or Local File
/// 2: Personal NAS Direct Connectors (Navidrome / Emby / Jellyfin / 飞牛音乐 fnOS)
class AddMusicSourceDialog extends StatefulWidget {
  final AppController ctrl;
  final int initialTab; // 0: 订阅/链接, 1: 脚本/文件, 2: 个人 NAS

  const AddMusicSourceDialog({
    super.key,
    required this.ctrl,
    this.initialTab = 0,
  });

  @override
  State<AddMusicSourceDialog> createState() => _AddMusicSourceDialogState();
}

class _AddMusicSourceDialogState extends State<AddMusicSourceDialog> {
  late int _tab;
  final _urlCtrl = TextEditingController();
  final _scriptCtrl = TextEditingController();
  String _scriptProto = 'auto'; // auto | musicfree | lx

  // NAS state (Navidrome / Emby / Jellyfin / fnOS)
  String _nasKind = 'navidrome';
  final _nasNameCtrl = TextEditingController(text: '我的 Navidrome');
  final _nasUrlCtrl = TextEditingController();
  final _nasUserCtrl = TextEditingController();
  final _nasPassCtrl = TextEditingController();
  String? _nasTestBanner;
  bool _nasTestOk = false;

  static const _nasKinds = <({
    String id,
    String label,
    String subtitle,
    String defaultName,
    String urlHint,
    IconData icon,
  })>[
    (
      id: 'navidrome',
      label: 'Navidrome',
      subtitle: 'OpenSubsonic',
      defaultName: '我的 Navidrome',
      urlHint: 'https://music.example.com',
      icon: Icons.dns_rounded,
    ),
    (
      id: 'emby',
      label: 'Emby',
      subtitle: '账号密码 / API Key',
      defaultName: '我的 Emby 音乐',
      urlHint: 'https://emby.example.com:8096',
      icon: Icons.podcasts_rounded,
    ),
    (
      id: 'jellyfin',
      label: 'Jellyfin',
      subtitle: '开源媒体库直连',
      defaultName: '我的 Jellyfin 音乐',
      urlHint: 'https://jellyfin.example.com:8096',
      icon: Icons.album_rounded,
    ),
    (
      id: 'fnos',
      label: '飞牛音乐',
      subtitle: 'fnOS 私有云',
      defaultName: '我的飞牛音乐',
      urlHint: 'http://192.168.1.100:5666',
      icon: Icons.cloud_queue_rounded,
    ),
  ];

  @override
  void initState() {
    super.initState();
    _tab = widget.initialTab.clamp(0, 2);
  }

  @override
  void dispose() {
    _urlCtrl.dispose();
    _scriptCtrl.dispose();
    _nasNameCtrl.dispose();
    _nasUrlCtrl.dispose();
    _nasUserCtrl.dispose();
    _nasPassCtrl.dispose();
    super.dispose();
  }

  void _selectNasKind(String nextKind) {
    final prevDefault = _nasKinds.firstWhere((k) => k.id == _nasKind).defaultName;
    final nextInfo = _nasKinds.firstWhere((k) => k.id == nextKind);
    setState(() {
      _nasKind = nextKind;
      _nasTestBanner = null;
      if (_nasNameCtrl.text.trim().isEmpty || _nasNameCtrl.text.trim() == prevDefault) {
        _nasNameCtrl.text = nextInfo.defaultName;
      }
    });
  }

  Future<void> _importFromUrl() async {
    final u = _urlCtrl.text.trim();
    if (u.isEmpty) {
      widget.ctrl.showToast('请先输入订阅或脚本链接');
      return;
    }
    final ok = await widget.ctrl.importUrlSmart(u);
    if (ok && mounted) {
      Navigator.of(context).pop(true);
    }
  }

  Future<void> _pickLocalFile() async {
    final res = await FilePicker.platform.pickFiles(
      type: Platform.isMacOS ? FileType.any : FileType.custom,
      allowedExtensions: Platform.isMacOS ? null : ['idjplugin', 'js', 'json'],
    );
    final path = res?.files.single.path;
    if (path == null) return;
    await widget.ctrl.handleDroppedFile(path);
    if (mounted) {
      Navigator.of(context).pop(true);
    }
  }

  Future<void> _importPastedScript() async {
    final s = _scriptCtrl.text.trim();
    if (s.isEmpty) {
      widget.ctrl.showToast('请先粘贴脚本代码');
      return;
    }
    final ok = await widget.ctrl.importMusicScript(s, protocol: _scriptProto);
    if (ok && mounted) {
      Navigator.of(context).pop(true);
    }
  }

  Future<void> _testNas() async {
    if (_nasUrlCtrl.text.trim().isEmpty) {
      setState(() {
        _nasTestOk = false;
        _nasTestBanner = '请先填写服务器地址';
      });
      return;
    }
    setState(() {
      _nasTestBanner = null;
    });
    final res = await widget.ctrl.testPersonalNas(
      kind: _nasKind,
      serverUrl: _nasUrlCtrl.text,
      username: _nasUserCtrl.text,
      password: _nasPassCtrl.text,
    );
    if (!mounted) return;
    if (res != null && res['ok'] == true) {
      final count = (res['trackCount'] as num?)?.toInt() ?? 0;
      final ms = (res['latencyMs'] as num?)?.toInt() ?? 0;
      final samples = ((res['sampleTitles'] as List?) ?? const []).map((e) => e.toString()).toList();
      setState(() {
        _nasTestOk = true;
        _nasTestBanner =
            '连接成功（${ms}ms）：读取到 $count 首曲目${samples.isNotEmpty ? " · 例：${samples.take(2).join(" / ")}" : ""}';
      });
    } else {
      setState(() {
        _nasTestOk = false;
        _nasTestBanner = '连接失败，请核对服务器地址、端口及账号凭证（或查看运行日志）';
      });
    }
  }

  Future<void> _saveNas() async {
    if (_nasUrlCtrl.text.trim().isEmpty) {
      setState(() {
        _nasTestOk = false;
        _nasTestBanner = '请填写服务器地址';
      });
      return;
    }
    final ok = await widget.ctrl.addPersonalNas(
      kind: _nasKind,
      name: _nasNameCtrl.text,
      serverUrl: _nasUrlCtrl.text,
      username: _nasUserCtrl.text,
      password: _nasPassCtrl.text,
    );
    if (ok && mounted) {
      Navigator.of(context).pop(true);
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = context.idj;
    final activeNas = _nasKinds.firstWhere((k) => k.id == _nasKind);
    final isEmbyLike = _nasKind == 'emby' || _nasKind == 'jellyfin';

    return Dialog(
      backgroundColor: Colors.transparent,
      child: YMDockSurface(
        radius: 24,
        padding: const EdgeInsets.all(24),
        child: SizedBox(
          width: 600,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              // Header
              Row(
                children: [
                  Container(
                    width: 36,
                    height: 36,
                    decoration: BoxDecoration(
                      color: c.accentSoft,
                      borderRadius: BorderRadius.circular(11),
                    ),
                    child: Icon(Icons.library_music_rounded, color: c.accent, size: 20),
                  ),
                  const SizedBox(width: 12),
                  Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text('添加音乐音源 / 个人 NAS',
                          style: TextStyle(color: c.text, fontSize: 17, fontWeight: FontWeight.w800)),
                      Text('支持在线订阅、MusicFree / 洛雪脚本，以及 Navidrome / Emby / Jellyfin / 飞牛音乐直连',
                          style: TextStyle(color: c.secondary, fontSize: 11.5)),
                    ],
                  ),
                  const Spacer(),
                  IconButton(
                    visualDensity: VisualDensity.compact,
                    onPressed: () => Navigator.of(context).pop(false),
                    icon: Icon(Icons.close_rounded, color: c.secondary, size: 20),
                  ),
                ],
              ),
              const SizedBox(height: 16),

              // Segmented Tabs
              YMSegmentedTabs(
                labels: const ['在线链接 / 订阅', '脚本代码 / 文件', '个人 NAS 曲库'],
                selectedIndex: _tab,
                onChanged: (i) => setState(() => _tab = i),
              ),
              const SizedBox(height: 18),

              // Body
              AnimatedSwitcher(
                duration: const Duration(milliseconds: 200),
                child: switch (_tab) {
                  0 => Column(
                      key: const ValueKey('tab_url'),
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text('订阅地址或音源链接',
                            style: TextStyle(color: c.text, fontSize: 13.5, fontWeight: FontWeight.w700)),
                        const SizedBox(height: 6),
                        Text(
                          '支持 .idjplugin 音乐插件、插件订阅 subscription.json、MusicFree plugins.json、洛雪自定义源 .js 链接',
                          style: TextStyle(color: c.secondary, fontSize: 12),
                        ),
                        const SizedBox(height: 12),
                        YMTextField(
                          controller: _urlCtrl,
                          placeholder: 'https://example.com/subscription.json 或 .js 链接',
                          leadingIcon: Icons.link_rounded,
                          mono: true,
                          onSubmitted: (_) => _importFromUrl(),
                        ),
                        const SizedBox(height: 18),
                        Row(
                          children: [
                            YMAsyncButton(
                              label: '从本地选择文件',
                              loadingLabel: '导入中…',
                              icon: Icons.folder_open_rounded,
                              height: 38,
                              onPressed: _pickLocalFile,
                            ),
                            const Spacer(),
                            YMControlSurface(
                              radius: 999,
                              height: 38,
                              padding: const EdgeInsets.symmetric(horizontal: 16),
                              onTap: () => Navigator.of(context).pop(false),
                              child: Center(
                                  widthFactor: 1.0,
                                  child: Text('取消', style: TextStyle(color: c.secondary, fontSize: 13))),
                            ),
                            const SizedBox(width: 10),
                            YMAsyncButton(
                              label: '立即导入',
                              loadingLabel: '正在解析…',
                              icon: Icons.download_rounded,
                              filled: true,
                              height: 38,
                              loading: widget.ctrl.importingSource,
                              onPressed: _importFromUrl,
                            ),
                          ],
                        ),
                      ],
                    ),
                  1 => Column(
                      key: const ValueKey('tab_script'),
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            Text('音源协议类型',
                                style: TextStyle(color: c.text, fontSize: 13.5, fontWeight: FontWeight.w700)),
                            const SizedBox(width: 14),
                            Expanded(
                              child: YMSegmentedTabs(
                                labels: const ['自动识别', 'MusicFree .js', '洛雪源 .js'],
                                selectedIndex: _scriptProto == 'musicfree' ? 1 : (_scriptProto == 'lx' ? 2 : 0),
                                onChanged: (i) => setState(() {
                                  _scriptProto = i == 1 ? 'musicfree' : (i == 2 ? 'lx' : 'auto');
                                }),
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 12),
                        Container(
                          height: 168,
                          decoration: BoxDecoration(
                            color: c.surface,
                            borderRadius: BorderRadius.circular(14),
                            border: Border.all(color: c.hairline),
                          ),
                          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                          child: TextField(
                            controller: _scriptCtrl,
                            maxLines: null,
                            expands: true,
                            style: IdjFonts.monoStyle(color: c.text, fontSize: 12, height: 1.45),
                            decoration: InputDecoration(
                              border: InputBorder.none,
                              hintText: '直接粘贴 MusicFree 或洛雪自定义音源 .js 脚本内容…',
                              hintStyle: TextStyle(color: c.tertiary, fontSize: 12.5),
                            ),
                          ),
                        ),
                        const SizedBox(height: 16),
                        Row(
                          children: [
                            YMAsyncButton(
                              label: '导入本地 .js / .idjplugin',
                              loadingLabel: '导入中…',
                              icon: Icons.upload_file_rounded,
                              height: 38,
                              onPressed: _pickLocalFile,
                            ),
                            const Spacer(),
                            YMAsyncButton(
                              label: '解析并保存',
                              loadingLabel: '正在保存…',
                              icon: Icons.check_rounded,
                              filled: true,
                              height: 38,
                              onPressed: _importPastedScript,
                            ),
                          ],
                        ),
                      ],
                    ),
                  _ => Column(
                      key: const ValueKey('tab_nas'),
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        // 4 NAS Protocol Cards (Navidrome / Emby / Jellyfin / 飞牛音乐)
                        Row(
                          children: _nasKinds.map((k) {
                            final on = _nasKind == k.id;
                            return Expanded(
                              child: Padding(
                                padding: EdgeInsets.only(right: k.id == 'fnos' ? 0 : 8),
                                child: MouseRegion(
                                  cursor: SystemMouseCursors.click,
                                  child: GestureDetector(
                                    onTap: () => _selectNasKind(k.id),
                                    child: AnimatedContainer(
                                      duration: const Duration(milliseconds: 160),
                                      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 10),
                                      decoration: BoxDecoration(
                                        color: on ? c.accentSoft : c.surface,
                                        borderRadius: BorderRadius.circular(14),
                                        border: Border.all(
                                          color: on ? c.accent.withValues(alpha: 0.7) : c.hairline,
                                          width: on ? 1.4 : 1,
                                        ),
                                      ),
                                      child: Column(
                                        crossAxisAlignment: CrossAxisAlignment.start,
                                        children: [
                                          Icon(k.icon, size: 18, color: on ? c.accent : c.secondary),
                                          const SizedBox(height: 6),
                                          Text(
                                            k.label,
                                            maxLines: 1,
                                            overflow: TextOverflow.ellipsis,
                                            style: TextStyle(
                                              color: on ? c.accent : c.text,
                                              fontSize: 13,
                                              fontWeight: FontWeight.w800,
                                            ),
                                          ),
                                          const SizedBox(height: 2),
                                          Text(
                                            k.subtitle,
                                            maxLines: 1,
                                            overflow: TextOverflow.ellipsis,
                                            style: TextStyle(color: c.tertiary, fontSize: 10.5),
                                          ),
                                        ],
                                      ),
                                    ),
                                  ),
                                ),
                              ),
                            );
                          }).toList(),
                        ),
                        const SizedBox(height: 14),
                        Row(
                          children: [
                            Expanded(
                              flex: 2,
                              child: YMTextField(
                                controller: _nasNameCtrl,
                                placeholder: '自定义显示名称',
                                leadingIcon: Icons.label_outline_rounded,
                              ),
                            ),
                            const SizedBox(width: 10),
                            Expanded(
                              flex: 3,
                              child: YMTextField(
                                controller: _nasUrlCtrl,
                                placeholder: activeNas.urlHint,
                                leadingIcon: Icons.public_rounded,
                                mono: true,
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 10),
                        Row(
                          children: [
                            Expanded(
                              child: YMTextField(
                                controller: _nasUserCtrl,
                                placeholder: isEmbyLike ? '用户名（填 API Key 可留空）' : '用户名',
                                leadingIcon: Icons.person_outline_rounded,
                              ),
                            ),
                            const SizedBox(width: 10),
                            Expanded(
                              child: YMTextField(
                                controller: _nasPassCtrl,
                                placeholder: isEmbyLike ? '密码 或 API Key' : '密码',
                                leadingIcon: Icons.lock_outline_rounded,
                                obscureText: true,
                                onSubmitted: (_) => _saveNas(),
                              ),
                            ),
                          ],
                        ),
                        if (_nasTestBanner != null) ...[
                          const SizedBox(height: 10),
                          Container(
                            width: double.infinity,
                            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                            decoration: BoxDecoration(
                              color: (_nasTestOk ? c.accent : c.danger).withValues(alpha: 0.12),
                              borderRadius: BorderRadius.circular(10),
                              border: Border.all(
                                color: (_nasTestOk ? c.accent : c.danger).withValues(alpha: 0.45),
                              ),
                            ),
                            child: Text(
                              _nasTestBanner!,
                              style: TextStyle(
                                color: _nasTestOk ? c.accent : c.danger,
                                fontSize: 12,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                          ),
                        ],
                        const SizedBox(height: 16),
                        Row(
                          children: [
                            YMAsyncButton(
                              label: '测试连接',
                              loadingLabel: '正在连接测试…',
                              icon: Icons.wifi_tethering_rounded,
                              height: 38,
                              onPressed: _testNas,
                            ),
                            const Spacer(),
                            YMControlSurface(
                              radius: 999,
                              height: 38,
                              padding: const EdgeInsets.symmetric(horizontal: 16),
                              onTap: () => Navigator.of(context).pop(false),
                              child: Center(
                                  widthFactor: 1.0,
                                  child: Text('取消', style: TextStyle(color: c.secondary, fontSize: 13))),
                            ),
                            const SizedBox(width: 10),
                            YMAsyncButton(
                              label: '保存并连接',
                              loadingLabel: '保存中…',
                              icon: Icons.check_rounded,
                              filled: true,
                              height: 38,
                              onPressed: _saveNas,
                            ),
                          ],
                        ),
                      ],
                    ),
                },
              ),
            ],
          ),
        ),
      ),
    );
  }
}
