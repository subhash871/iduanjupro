// Telegram Channel & MTProto models + synchronous `TgDeepLink` in-app link router (1:1 with Rust & mobile).

const Set<String> kReservedTmePaths = {
  's',
  'iv',
  'share',
  'addstickers',
  'addemoji',
  'addtheme',
  'setlanguage',
  'proxy',
  'socks',
  'bg',
  'login',
  'contact',
  'nft',
  'giftcode',
  'boost',
  'addlist',
  'c',
  'joinchat',
  'confirmphone',
  'invoice',
};

bool isValidTgUsername(String raw) {
  final s = raw.trim();
  if (s.length < 4 || s.length > 64) return false;
  if (kReservedTmePaths.contains(s.toLowerCase())) return false;
  var allDigits = true;
  for (var i = 0; i < s.length; i++) {
    final code = s.codeUnitAt(i);
    final isUpper = code >= 0x41 && code <= 0x5A;
    final isLower = code >= 0x61 && code <= 0x7A;
    final isDigit = code >= 0x30 && code <= 0x39;
    final isUnder = code == 0x5F;
    if (!isUpper && !isLower && !isDigit && !isUnder) return false;
    if (!isDigit) allDigits = false;
  }
  return !allDigits;
}

bool _isValidBotOrUser(String raw) {
  final s = raw.trim();
  if (s.length < 3 || s.length > 64) return false;
  if (kReservedTmePaths.contains(s.toLowerCase())) return false;
  for (var i = 0; i < s.length; i++) {
    final code = s.codeUnitAt(i);
    final ok =
        (code >= 0x41 && code <= 0x5A) ||
        (code >= 0x61 && code <= 0x7A) ||
        (code >= 0x30 && code <= 0x39) ||
        code == 0x5F;
    if (!ok) return false;
  }
  return true;
}

bool _isValidInviteHash(String raw) {
  final s = raw.trim();
  if (s.isEmpty || s.length > 128) return false;
  for (var i = 0; i < s.length; i++) {
    final code = s.codeUnitAt(i);
    final ok =
        (code >= 0x41 && code <= 0x5A) ||
        (code >= 0x61 && code <= 0x7A) ||
        (code >= 0x30 && code <= 0x39) ||
        code == 0x5F ||
        code == 0x2D;
    if (!ok) return false;
  }
  return true;
}

class TgChannel {
  final String username;
  final String title;
  final String avatar;
  final String subscribers;
  final String about;
  final bool isAdult;
  final int addedAt;
  final String? previewUnavailable;
  final bool adBlock;

  const TgChannel({
    required this.username,
    this.title = '',
    this.avatar = '',
    this.subscribers = '',
    this.about = '',
    this.isAdult = false,
    this.addedAt = 0,
    this.previewUnavailable,
    this.adBlock = true,
  });

  String get id => username.toLowerCase();
  String get displayName => title.trim().isEmpty ? '@$username' : title.trim();

  factory TgChannel.fromJson(Map<String, dynamic> j) => TgChannel(
    username: (j['username'] ?? '').toString().trim(),
    title: (j['title'] ?? '').toString(),
    avatar: (j['avatar'] ?? '').toString(),
    subscribers: (j['subscribers'] ?? '').toString(),
    about: (j['about'] ?? '').toString(),
    isAdult: j['isAdult'] == true,
    addedAt: (j['addedAt'] as num?)?.toInt() ?? 0,
    previewUnavailable: (j['previewUnavailable'] as String?)?.trim().isNotEmpty == true
        ? (j['previewUnavailable'] as String).trim()
        : null,
    adBlock: j['adBlock'] != false,
  );

  Map<String, dynamic> toJson() => {
    'username': username,
    'title': title,
    'avatar': avatar,
    'subscribers': subscribers,
    'about': about,
    'isAdult': isAdult,
    'addedAt': addedAt,
    if (previewUnavailable != null) 'previewUnavailable': previewUnavailable,
    'adBlock': adBlock,
  };

  static String? normalize(String raw) {
    var s = raw.trim();
    if (s.isEmpty) return null;
    for (final p in ['https://', 'http://']) {
      if (s.toLowerCase().startsWith(p)) {
        s = s.substring(p.length);
        break;
      }
    }
    for (final p in [
      'www.t.me/s/',
      'www.t.me/',
      't.me/s/',
      't.me/',
      'www.telegram.me/s/',
      'www.telegram.me/',
      'telegram.me/s/',
      'telegram.me/',
      'telegram.dog/s/',
      'telegram.dog/',
      '@',
    ]) {
      if (s.toLowerCase().startsWith(p)) {
        s = s.substring(p.length);
        break;
      }
    }
    if (s.toLowerCase().startsWith('s/')) {
      s = s.substring(2);
    }
    if (s.startsWith('+')) return null;
    final qIdx = s.indexOf('?');
    if (qIdx >= 0) {
      final q = s.substring(qIdx + 1).toLowerCase();
      if (q.split('&').any((kv) => kv.startsWith('start=') || kv.startsWith('startapp='))) {
        return null;
      }
    }
    final seg = s.split(RegExp(r'[/?#]')).first.trim();
    return isValidTgUsername(seg) ? seg : null;
  }
}

class TgTextLink {
  final int offset;
  final int length;
  final String url;

  const TgTextLink({required this.offset, required this.length, required this.url});

  factory TgTextLink.fromJson(Map<String, dynamic> j) => TgTextLink(
    offset: (j['offset'] as num?)?.toInt() ?? 0,
    length: (j['length'] as num?)?.toInt() ?? 0,
    url: (j['url'] ?? '').toString(),
  );

  Map<String, dynamic> toJson() => {'offset': offset, 'length': length, 'url': url};
}

enum TgMediaKind { photo, video, gif }

class TgMedia {
  final TgMediaKind kind;
  final String thumb;
  final String? video;
  final int duration;
  final String link;
  final bool spoiler;
  final int? size;
  final String? fileName;
  final String? mime;

  const TgMedia({
    required this.kind,
    this.thumb = '',
    this.video,
    this.duration = 0,
    this.link = '',
    this.spoiler = false,
    this.size,
    this.fileName,
    this.mime,
  });

  bool get isVideoOrGif => kind == TgMediaKind.video || kind == TgMediaKind.gif;
  bool get requiresMtprotoResolve => isVideoOrGif && (video == null || video!.trim().isEmpty);

  String get durationLabel {
    if (duration <= 0) return kind == TgMediaKind.gif ? 'GIF' : '';
    final h = duration ~/ 3600;
    final m = (duration % 3600) ~/ 60;
    final s = duration % 60;
    if (h > 0) {
      return '$h:${m.toString().padLeft(2, '0')}:${s.toString().padLeft(2, '0')}';
    }
    return '${m.toString().padLeft(2, '0')}:${s.toString().padLeft(2, '0')}';
  }

  String get sizeLabel {
    final bytes = size;
    if (bytes == null || bytes <= 0) return '';
    if (bytes >= 1024 * 1024 * 1024) {
      return '${(bytes / (1024 * 1024 * 1024)).toStringAsFixed(2)} GB';
    }
    if (bytes >= 1024 * 1024) {
      return '${(bytes / (1024 * 1024)).toStringAsFixed(1)} MB';
    }
    return '${(bytes / 1024).toStringAsFixed(0)} KB';
  }

  factory TgMedia.fromJson(Map<String, dynamic> j) {
    final kStr = (j['kind'] ?? 'photo').toString().toLowerCase();
    final kind = switch (kStr) {
      'video' => TgMediaKind.video,
      'gif' => TgMediaKind.gif,
      _ => TgMediaKind.photo,
    };
    final vRaw = (j['video'] as String?)?.trim();
    return TgMedia(
      kind: kind,
      thumb: (j['thumb'] ?? '').toString(),
      video: (vRaw != null && vRaw.isNotEmpty) ? vRaw : null,
      duration: (j['duration'] as num?)?.toInt() ?? 0,
      link: (j['link'] ?? '').toString(),
      spoiler: j['spoiler'] == true,
      size: (j['size'] as num?)?.toInt(),
      fileName: j['fileName'] as String?,
      mime: j['mime'] as String?,
    );
  }

  Map<String, dynamic> toJson() => {
    'kind': kind.name,
    'thumb': thumb,
    if (video != null) 'video': video,
    'duration': duration,
    'link': link,
    'spoiler': spoiler,
    if (size != null) 'size': size,
    if (fileName != null) 'fileName': fileName,
    if (mime != null) 'mime': mime,
  };
}

class TgButton {
  final String text;
  final String url;

  const TgButton({required this.text, required this.url});

  factory TgButton.fromJson(Map<String, dynamic> j) =>
      TgButton(text: (j['text'] ?? '').toString(), url: (j['url'] ?? '').toString());

  Map<String, dynamic> toJson() => {'text': text, 'url': url};
}

class TgLinkPreview {
  final String site;
  final String title;
  final String desc;
  final String image;
  final String url;

  const TgLinkPreview({this.site = '', this.title = '', this.desc = '', this.image = '', required this.url});

  factory TgLinkPreview.fromJson(Map<String, dynamic> j) => TgLinkPreview(
    site: (j['site'] ?? '').toString(),
    title: (j['title'] ?? '').toString(),
    desc: (j['desc'] ?? '').toString(),
    image: (j['image'] ?? '').toString(),
    url: (j['url'] ?? '').toString(),
  );

  Map<String, dynamic> toJson() => {'site': site, 'title': title, 'desc': desc, 'image': image, 'url': url};
}

class TgPost {
  final String channel;
  final int? chatId;
  final int msgId;
  final int date;
  final String author;
  final String text;
  final List<TgTextLink> textLinks;
  final List<TgMedia> media;
  final List<String> links;
  final List<TgButton> buttons;
  final TgLinkPreview? preview;
  final String views;
  final String forwardedFrom;
  final bool isService;
  final String? blockedReason;

  const TgPost({
    required this.channel,
    this.chatId,
    required this.msgId,
    this.date = 0,
    this.author = '',
    this.text = '',
    this.textLinks = const [],
    this.media = const [],
    this.links = const [],
    this.buttons = const [],
    this.preview,
    this.views = '',
    this.forwardedFrom = '',
    this.isService = false,
    this.blockedReason,
  });

  String get uniqueKey => '${chatId ?? channel.toLowerCase()}/$msgId';

  String get permalink {
    if (channel.isNotEmpty && !channel.startsWith('-')) {
      return 'https://t.me/$channel/$msgId';
    }
    if (chatId != null && chatId! < -1000000000000) {
      final raw = -1000000000000 - chatId!;
      return 'https://t.me/c/$raw/$msgId';
    }
    return 'https://t.me/$channel/$msgId';
  }

  String get timeLabel {
    if (date <= 0) return '#$msgId';
    final dt = DateTime.fromMillisecondsSinceEpoch(date * 1000);
    final now = DateTime.now();
    final diff = now.difference(dt);
    if (diff.inMinutes < 1 && !diff.isNegative) return '刚刚';
    if (diff.inHours < 1 && !diff.isNegative) return '${diff.inMinutes} 分钟前';
    if (diff.inHours < 24 && dt.day == now.day) {
      return '${dt.hour.toString().padLeft(2, '0')}:${dt.minute.toString().padLeft(2, '0')}';
    }
    if (dt.year == now.year) {
      return '${dt.month.toString().padLeft(2, '0')}-${dt.day.toString().padLeft(2, '0')} '
          '${dt.hour.toString().padLeft(2, '0')}:${dt.minute.toString().padLeft(2, '0')}';
    }
    return '${dt.year}-${dt.month.toString().padLeft(2, '0')}-${dt.day.toString().padLeft(2, '0')}';
  }

  factory TgPost.fromJson(Map<String, dynamic> j) => TgPost(
    channel: (j['channel'] ?? '').toString(),
    chatId: (j['chatId'] as num?)?.toInt(),
    msgId: (j['msgId'] as num?)?.toInt() ?? 0,
    date: (j['date'] as num?)?.toInt() ?? 0,
    author: (j['author'] ?? '').toString(),
    text: (j['text'] ?? '').toString(),
    textLinks: ((j['textLinks'] as List?) ?? const [])
        .whereType<Map>()
        .map((e) => TgTextLink.fromJson(Map<String, dynamic>.from(e)))
        .toList(),
    media: ((j['media'] as List?) ?? const [])
        .whereType<Map>()
        .map((e) => TgMedia.fromJson(Map<String, dynamic>.from(e)))
        .toList(),
    links: ((j['links'] as List?) ?? const []).map((e) => e.toString()).toList(),
    buttons: ((j['buttons'] as List?) ?? const [])
        .whereType<Map>()
        .map((e) => TgButton.fromJson(Map<String, dynamic>.from(e)))
        .toList(),
    preview: j['preview'] is Map ? TgLinkPreview.fromJson(Map<String, dynamic>.from(j['preview'] as Map)) : null,
    views: (j['views'] ?? '').toString(),
    forwardedFrom: (j['forwardedFrom'] ?? '').toString(),
    isService: j['isService'] == true,
    blockedReason: (j['blockedReason'] as String?)?.trim().isNotEmpty == true
        ? (j['blockedReason'] as String).trim()
        : null,
  );

  Map<String, dynamic> toJson() => {
    'channel': channel,
    if (chatId != null) 'chatId': chatId,
    'msgId': msgId,
    'date': date,
    'author': author,
    'text': text,
    'textLinks': textLinks.map((e) => e.toJson()).toList(),
    'media': media.map((e) => e.toJson()).toList(),
    'links': links,
    'buttons': buttons.map((e) => e.toJson()).toList(),
    if (preview != null) 'preview': preview!.toJson(),
    'views': views,
    'forwardedFrom': forwardedFrom,
    'isService': isService,
    if (blockedReason != null) 'blockedReason': blockedReason,
  };
}

class TgRule {
  final String id;
  final String kind; // 'keyword' | 'regex' | 'domain'
  final String pattern;
  final String? channel;
  final bool enabled;

  const TgRule({required this.id, required this.kind, required this.pattern, this.channel, this.enabled = true});

  String get kindLabel => switch (kind) {
    'regex' => '正则',
    'domain' => '域名',
    _ => '关键词',
  };

  factory TgRule.fromJson(Map<String, dynamic> j) => TgRule(
    id: (j['id'] ?? '').toString(),
    kind: (j['kind'] ?? 'keyword').toString(),
    pattern: (j['pattern'] ?? '').toString(),
    channel: (j['channel'] as String?)?.trim().isNotEmpty == true ? (j['channel'] as String).trim() : null,
    enabled: j['enabled'] != false,
  );
}

class TdAuthStatus {
  final String state;
  final String label;
  final String hint;
  final String user;
  final String error;
  final bool hasCredentials;
  final String apiId;
  final String socksProxy;
  final bool sensitiveEnabled;
  final bool sensitiveCanChange;

  const TdAuthStatus({
    this.state = 'needsCredentials',
    this.label = '未填写 api_id / api_hash',
    this.hint = '',
    this.user = '',
    this.error = '',
    this.hasCredentials = false,
    this.apiId = '',
    this.socksProxy = '',
    this.sensitiveEnabled = false,
    this.sensitiveCanChange = false,
  });

  bool get isReady => state == 'ready';
  bool get isStarting => state == 'starting';

  factory TdAuthStatus.fromJson(Map<String, dynamic> j) => TdAuthStatus(
    state: (j['state'] ?? 'needsCredentials').toString(),
    label: (j['label'] ?? '').toString(),
    hint: (j['hint'] ?? '').toString(),
    user: (j['user'] ?? '').toString(),
    error: (j['error'] ?? '').toString(),
    hasCredentials: j['hasCredentials'] == true,
    apiId: (j['apiId'] ?? '').toString(),
    socksProxy: (j['socksProxy'] ?? '').toString(),
    sensitiveEnabled: j['sensitiveEnabled'] == true,
    sensitiveCanChange: j['sensitiveCanChange'] == true,
  );
}

class TdChat {
  final int id;
  final String title;
  final String username;
  final bool isChannel;
  final int unread;

  const TdChat({required this.id, required this.title, this.username = '', this.isChannel = true, this.unread = 0});

  factory TdChat.fromJson(Map<String, dynamic> j) => TdChat(
    id: (j['id'] as num?)?.toInt() ?? 0,
    title: (j['title'] ?? '').toString(),
    username: (j['username'] ?? '').toString(),
    isChannel: j['isChannel'] != false,
    unread: (j['unread'] as num?)?.toInt() ?? 0,
  );
}

class TdInviteInfo {
  final String hash;
  final String title;
  final String about;
  final int participantsCount;
  final bool isChannel;
  final bool alreadyJoined;
  final int? chatId;
  final String? username;

  const TdInviteInfo({
    required this.hash,
    required this.title,
    this.about = '',
    this.participantsCount = 0,
    this.isChannel = true,
    this.alreadyJoined = false,
    this.chatId,
    this.username,
  });

  factory TdInviteInfo.fromJson(Map<String, dynamic> j) => TdInviteInfo(
    hash: (j['hash'] ?? '').toString(),
    title: (j['title'] ?? '').toString(),
    about: (j['about'] ?? '').toString(),
    participantsCount: (j['participantsCount'] as num?)?.toInt() ?? 0,
    isChannel: j['isChannel'] != false,
    alreadyJoined: j['alreadyJoined'] == true,
    chatId: (j['chatId'] as num?)?.toInt(),
    username: j['username'] as String?,
  );
}

sealed class TgDeepLink {
  const TgDeepLink();

  static TgDeepLink? parse(String raw) {
    var trimmed = raw.trim().replaceAll(RegExp(r'[)\]>，。,;！？]+$'), '');
    if (trimmed.isEmpty) return null;

    if (trimmed.startsWith('@')) {
      final rest = trimmed.substring(1);
      final parts = rest.split(RegExp(r'[/?#]'));
      final user = parts.first.trim();
      if (isValidTgUsername(user)) {
        final msgId = parts.length >= 2 ? int.tryParse(parts[1]) : null;
        return TgDeepLinkChannel(username: user, msgId: (msgId != null && msgId > 0) ? msgId : null);
      }
      return null;
    }

    final low = trimmed.toLowerCase();
    if (!low.startsWith('http://') && !low.startsWith('https://') && !low.startsWith('tg://')) {
      if (low.startsWith('t.me/') ||
          low.startsWith('www.t.me/') ||
          low.startsWith('telegram.me/') ||
          low.startsWith('telegram.dog/')) {
        trimmed = 'https://$trimmed';
      } else {
        return null;
      }
    }

    final uri = Uri.tryParse(trimmed);
    if (uri == null) return null;
    final scheme = uri.scheme.toLowerCase();
    final qp = <String, String>{};
    uri.queryParameters.forEach((k, v) {
      qp[k.toLowerCase()] = v;
    });

    if (scheme == 'tg') {
      final action = uri.host.toLowerCase();
      switch (action) {
        case 'join':
          final hash = (qp['invite'] ?? '').trim();
          if (_isValidInviteHash(hash)) {
            return TgDeepLinkInvite(hash: hash, url: 'https://t.me/+$hash');
          }
          return null;
        case 'privatepost':
          final rawChatId = int.tryParse((qp['channel'] ?? '').trim());
          if (rawChatId == null || rawChatId <= 0) return null;
          final post = int.tryParse((qp['post'] ?? qp['msgid'] ?? '').trim());
          return TgDeepLinkPrivateChat(
            rawChatId: rawChatId,
            chatId: -1000000000000 - rawChatId,
            msgId: (post != null && post > 0) ? post : null,
          );
        case 'resolve':
          final domain = (qp['domain'] ?? '').trim();
          final start = qp['start'];
          if (start != null && start.isNotEmpty && _isValidBotOrUser(domain)) {
            return TgDeepLinkBot(bot: domain, payload: start, mode: 'start');
          }
          final startApp = qp['startapp'];
          if (startApp != null && startApp.isNotEmpty && _isValidBotOrUser(domain)) {
            return TgDeepLinkBot(bot: domain, payload: startApp, mode: 'startapp');
          }
          if (isValidTgUsername(domain)) {
            final post = int.tryParse((qp['post'] ?? '').trim());
            return TgDeepLinkChannel(username: domain, msgId: (post != null && post > 0) ? post : null);
          }
          return null;
        default:
          return null;
      }
    }

    if (scheme != 'http' && scheme != 'https') return null;
    const tgHosts = {'t.me', 'www.t.me', 'telegram.me', 'www.telegram.me', 'telegram.dog', 'www.telegram.dog'};
    if (!tgHosts.contains(uri.host.toLowerCase())) return null;

    final segs = uri.pathSegments.where((s) => s.isNotEmpty).toList();
    if (segs.isEmpty) return null;

    if (segs[0].startsWith('+')) {
      final hash = segs[0].substring(1);
      if (_isValidInviteHash(hash)) {
        return TgDeepLinkInvite(hash: hash, url: 'https://t.me/+$hash');
      }
      return null;
    }
    if (segs[0].toLowerCase() == 'joinchat') {
      final hash = segs.length >= 2 ? segs[1] : '';
      if (_isValidInviteHash(hash)) {
        return TgDeepLinkInvite(hash: hash, url: 'https://t.me/+$hash');
      }
      return null;
    }
    if (segs[0].toLowerCase() == 'c') {
      if (segs.length < 2) return null;
      final rawChatId = int.tryParse(segs[1]);
      if (rawChatId == null || rawChatId <= 0) return null;
      final msgId = segs.length >= 3 ? int.tryParse(segs.last) : null;
      return TgDeepLinkPrivateChat(
        rawChatId: rawChatId,
        chatId: -1000000000000 - rawChatId,
        msgId: (msgId != null && msgId > 0) ? msgId : null,
      );
    }
    if (segs[0].toLowerCase() == 's') {
      if (segs.length < 2 || !isValidTgUsername(segs[1])) return null;
      final msgId = segs.length >= 3 ? int.tryParse(segs[2]) : null;
      return TgDeepLinkChannel(username: segs[1], msgId: (msgId != null && msgId > 0) ? msgId : null);
    }

    if (kReservedTmePaths.contains(segs[0].toLowerCase())) return null;

    final start = qp['start'];
    if (start != null && start.isNotEmpty && _isValidBotOrUser(segs[0])) {
      return TgDeepLinkBot(bot: segs[0], payload: start, mode: 'start');
    }
    final startApp = qp['startapp'];
    if (startApp != null && startApp.isNotEmpty && _isValidBotOrUser(segs[0])) {
      return TgDeepLinkBot(bot: segs[0], payload: startApp, mode: 'startapp');
    }
    if ((qp.containsKey('start') || qp.containsKey('startapp')) &&
        segs[0].toLowerCase().endsWith('bot') &&
        _isValidBotOrUser(segs[0])) {
      return TgDeepLinkBot(bot: segs[0], payload: '', mode: qp.containsKey('startapp') ? 'startapp' : 'start');
    }

    if (isValidTgUsername(segs[0])) {
      int? msgId;
      if (segs.length >= 2) {
        final parsed = int.tryParse(segs.last);
        if (parsed == null || parsed <= 0) return null;
        msgId = parsed;
      }
      return TgDeepLinkChannel(username: segs[0], msgId: msgId);
    }

    return null;
  }
}

class TgDeepLinkChannel extends TgDeepLink {
  final String username;
  final int? msgId;
  const TgDeepLinkChannel({required this.username, this.msgId});
}

class TgDeepLinkBot extends TgDeepLink {
  final String bot;
  final String payload;
  final String mode;
  const TgDeepLinkBot({required this.bot, required this.payload, this.mode = 'start'});
}

class TgDeepLinkPrivateChat extends TgDeepLink {
  final int rawChatId;
  final int chatId;
  final int? msgId;
  const TgDeepLinkPrivateChat({required this.rawChatId, required this.chatId, this.msgId});
}

class TgDeepLinkInvite extends TgDeepLink {
  final String hash;
  final String url;
  const TgDeepLinkInvite({required this.hash, required this.url});
}
