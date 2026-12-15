import 'models.dart';

class SearchResultGroup {
  final String key;
  final List<MediaItem> items;

  const SearchResultGroup({required this.key, required this.items});

  MediaItem get primary => items.first;
  int get sourceCount => items.length;
}

class SearchResultGrouper {
  static final _bracketNoiseRe = RegExp(r'[\(\[\{【（]([^)\]}】）]{1,18})[\)\]\}】）]');
  static final _innerNoiseRe = RegExp(
    r'^(?:hd|bd|4k|8k|1080p|720p|480p|tc|ts|cam|web[- ]?dl|bluray|dvd|uhd|hdr|dolby|国语|粤语|英语|日语|韩语|原声|双语|中字|中英双字|中英字幕|繁中|简中|高清|超清|蓝光|标清|全集|完结|已完结|全\d+集|更新至?\d+集|第\d+集|未删减|删减版|完整版|抢先版|修复版|导演剪辑版|剧场版|纯享版|解说|[\s·/／\-_|,，]+)+$',
    caseSensitive: false,
  );
  static final _trailingNoiseRe = RegExp(
    r'(?:[\s\-_/·]+(?:hd|bd|4k|1080p|720p|tc|ts|国语|粤语|双语|中字|高清|超清|蓝光|全集|完结|未删减|抢先版|完整版|更新至?\d+集|全\d+集))+$',
    caseSensitive: false,
  );
  static final _seasonZhRe = RegExp(r'第([一二三四五六七八九十百\d]+)([季部])');
  static final _seasonEnRe = RegExp(r'(?:^|[\s\-_])(?:season\s*|s)0?(\d{1,2})(?=$|[\s\-_])', caseSensitive: false);
  static final _nonAlnumRe = RegExp(r'[^\p{L}\p{N}]+', unicode: true);

  static String _toHalfWidth(String input) {
    final buf = StringBuffer();
    for (final rune in input.runes) {
      if (rune == 0x3000) {
        buf.writeCharCode(0x20);
      } else if (rune >= 0xFF01 && rune <= 0xFF5E) {
        buf.writeCharCode(rune - 0xFEE0);
      } else {
        buf.writeCharCode(rune);
      }
    }
    return buf.toString();
  }

  static int? _parseSeasonNumber(String raw) {
    final direct = int.tryParse(raw);
    if (direct != null) return direct;
    const digits = {
      '零': 0, '一': 1, '二': 2, '两': 2, '三': 3,
      '四': 4, '五': 5, '六': 6, '七': 7, '八': 8, '九': 9,
    };
    if (raw == '十') return 10;
    if (raw.contains('十')) {
      final parts = raw.split('十');
      final tens = parts[0].isEmpty ? 1 : (digits[parts[0][0]] ?? 1);
      final ones = (parts.length > 1 && parts[1].isNotEmpty) ? (digits[parts[1][0]] ?? 0) : 0;
      return tens * 10 + ones;
    }
    return raw.isNotEmpty ? digits[raw[0]] : null;
  }

  static String normalizeTitle(String raw) {
    final base = raw.trim();
    if (base.isEmpty) return '';
    var s = _toHalfWidth(base).toLowerCase();

    s = s.replaceAllMapped(_bracketNoiseRe, (m) {
      final inner = (m.group(1) ?? '').trim();
      if (inner.isNotEmpty && _innerNoiseRe.hasMatch(inner)) return ' ';
      return m.group(0)!;
    });

    s = s.replaceAll(_trailingNoiseRe, '');

    s = s.replaceAllMapped(_seasonZhRe, (m) {
      final n = _parseSeasonNumber(m.group(1) ?? '');
      final unit = m.group(2) ?? '季';
      return n != null ? '第$n$unit' : m.group(0)!;
    });

    s = s.replaceAllMapped(_seasonEnRe, (m) {
      final n = int.tryParse(m.group(1) ?? '');
      return (n != null && n > 0) ? '第$n季' : m.group(0)!;
    });

    final cleaned = s.replaceAll(_nonAlnumRe, '');
    return cleaned.isEmpty ? base.toLowerCase() : cleaned;
  }

  static List<SearchResultGroup> group(
    List<MediaItem> items, {
    Set<String> pinnedSourceIds = const {},
  }) {
    final order = <String>[];
    final buckets = <String, List<MediaItem>>{};
    final seenIds = <String, Set<String>>{};

    for (final item in items) {
      final key = normalizeTitle(item.title);
      if (!buckets.containsKey(key)) {
        order.add(key);
        buckets[key] = [];
        seenIds[key] = {};
      }
      if (seenIds[key]!.add(item.sid)) {
        buckets[key]!.add(item);
      }
    }

    return order.map((key) {
      final list = buckets[key]!;
      final indexed = list.asMap().entries.toList()
        ..sort((a, b) {
          final ia = a.value, ib = b.value;
          final pa = pinnedSourceIds.contains(ia.pluginId);
          final pb = pinnedSourceIds.contains(ib.pluginId);
          if (pa != pb) return pa ? -1 : 1;
          final ca = ia.cover.isNotEmpty;
          final cb = ib.cover.isNotEmpty;
          if (ca != cb) return ca ? -1 : 1;
          final ea = ia.episodeCount ?? 0;
          final eb = ib.episodeCount ?? 0;
          if (ea != eb) return eb.compareTo(ea);
          return a.key.compareTo(b.key);
        });
      return SearchResultGroup(key: key, items: indexed.map((e) => e.value).toList());
    }).toList();
  }
}
