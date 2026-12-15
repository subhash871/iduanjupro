/// idj1 `type: "novel"` payloads (SPEC_ZH §6.6), decoded from the Rust `novel.*` RPCs.
///
/// The PC reads chapter bodies on demand and keeps only a small shelf row per book (identity =
/// `pluginId + bookId`), mirroring the mobile shelf keys `web|plugin:<pluginId>|<bookId>`.
library;

import 'models.dart';

class NovelItem {
  final String id;
  final String pluginId;
  final String title;
  final String author;
  final String cover;
  final String desc;
  final String remarks;
  final List<String> tags;
  final String status;
  final int? chapterCount;
  final String score;
  final String latestChapter;

  const NovelItem({
    required this.id,
    required this.pluginId,
    required this.title,
    this.author = '',
    this.cover = '',
    this.desc = '',
    this.remarks = '',
    this.tags = const [],
    this.status = '',
    this.chapterCount,
    this.score = '',
    this.latestChapter = '',
  });

  factory NovelItem.fromJson(Map<String, dynamic> j) => NovelItem(
        id: (j['id'] ?? '').toString(),
        pluginId: (j['pluginId'] ?? '').toString(),
        title: (j['title'] ?? '').toString(),
        author: (j['author'] ?? '').toString(),
        cover: normalizeDesktopCoverUrl((j['cover'] ?? '').toString()),
        desc: (j['desc'] ?? '').toString(),
        remarks: (j['remarks'] ?? '').toString(),
        tags: ((j['tags'] as List?) ?? const []).map((e) => e.toString()).toList(),
        status: (j['status'] ?? '').toString(),
        chapterCount: (j['chapterCount'] as num?)?.toInt(),
        score: (j['score'] ?? '').toString(),
        latestChapter: (j['latestChapter'] ?? '').toString(),
      );

  String get subtitle => [author, latestChapter].where((s) => s.trim().isNotEmpty).join(' · ');
}

class NovelChapterItem {
  final String id;
  final String title;
  final int index;
  final bool isVip;

  const NovelChapterItem({required this.id, required this.title, this.index = 0, this.isVip = false});

  factory NovelChapterItem.fromJson(Map<String, dynamic> j) => NovelChapterItem(
        id: (j['id'] ?? '').toString(),
        title: (j['title'] ?? '').toString(),
        index: (j['index'] as num?)?.toInt() ?? 0,
        isVip: j['isVip'] == true,
      );
}

class NovelDetail {
  final String id;
  final String pluginId;
  final String title;
  final String author;
  final String cover;
  final String desc;
  final String status;
  final String wordCount;
  final List<String> tags;
  final int? chapterCount;
  final String latestChapter;
  final bool supportsAudio;

  const NovelDetail({
    required this.id,
    required this.pluginId,
    required this.title,
    this.author = '',
    this.cover = '',
    this.desc = '',
    this.status = '',
    this.wordCount = '',
    this.tags = const [],
    this.chapterCount,
    this.latestChapter = '',
    this.supportsAudio = false,
  });

  factory NovelDetail.fromJson(Map<String, dynamic> j) => NovelDetail(
        id: (j['id'] ?? '').toString(),
        pluginId: (j['pluginId'] ?? '').toString(),
        title: (j['title'] ?? '').toString(),
        author: (j['author'] ?? '').toString(),
        cover: normalizeDesktopCoverUrl((j['cover'] ?? '').toString()),
        desc: (j['desc'] ?? '').toString(),
        status: (j['status'] ?? '').toString(),
        wordCount: (j['wordCount'] ?? '').toString(),
        tags: ((j['tags'] as List?) ?? const []).map((e) => e.toString()).toList(),
        chapterCount: (j['chapterCount'] as num?)?.toInt(),
        latestChapter: (j['latestChapter'] ?? '').toString(),
        supportsAudio: j['supportsAudio'] == true,
      );

  String get meta => [status, wordCount.isEmpty ? '' : '$wordCount 字', chapterCount == null ? '' : '${chapterCount!} 章']
      .where((s) => s.trim().isNotEmpty)
      .join(' · ');
}

class NovelParagraph {
  final int index;
  final String text;
  final int commentCount;

  const NovelParagraph({required this.index, required this.text, this.commentCount = 0});

  factory NovelParagraph.fromJson(Map<String, dynamic> j) => NovelParagraph(
        index: (j['index'] as num?)?.toInt() ?? 0,
        text: (j['text'] ?? '').toString(),
        commentCount: (j['commentCount'] as num?)?.toInt() ?? 0,
      );
}

class NovelContent {
  final String title;
  final List<NovelParagraph> paragraphs;
  final String text;
  final List<String> images;
  final String authorNote;

  const NovelContent({
    this.title = '',
    this.paragraphs = const [],
    this.text = '',
    this.images = const [],
    this.authorNote = '',
  });

  factory NovelContent.fromJson(Map<String, dynamic> j) => NovelContent(
        title: (j['title'] ?? '').toString(),
        paragraphs: ((j['paragraphs'] as List?) ?? const [])
            .whereType<Map>()
            .map((e) => NovelParagraph.fromJson(e.cast<String, dynamic>()))
            .toList(),
        text: (j['text'] ?? '').toString(),
        images: ((j['images'] as List?) ?? const [])
            .map((e) => e is Map ? (e['proxiedUrl'] ?? e['url'] ?? '').toString() : e.toString())
            .where((s) => s.isNotEmpty)
            .toList(),
        authorNote: (j['authorNote'] ?? '').toString(),
      );

  bool get isEmpty => paragraphs.isEmpty && text.trim().isEmpty && images.isEmpty;

  /// Reader lines: one paragraph per block (authorNote is rendered separately below the body).
  List<String> get lines {
    final out = <String>[];
    if (paragraphs.isNotEmpty) {
      out.addAll(paragraphs.map((p) => p.text).where((t) => t.trim().isNotEmpty));
    } else {
      out.addAll(text.split('\n').map((s) => s.trim()).where((s) => s.isNotEmpty));
    }
    return out;
  }
}

/// 听书音色（插件 `audioPlay().tones`）。
class NovelAudioTone {
  final String id;
  final String name;

  const NovelAudioTone({required this.id, required this.name});
}

/// 只读书评 / 段评（插件 `reviews` / `paragraphComments`）。
class NovelReview {
  final String id;
  final String author;
  final String avatar;
  final double? rating;
  final String content;
  final int likes;
  final int createdAtMs;

  const NovelReview({
    required this.id,
    this.author = '',
    this.avatar = '',
    this.rating,
    required this.content,
    this.likes = 0,
    this.createdAtMs = 0,
  });

  factory NovelReview.fromJson(Map<String, dynamic> j) => NovelReview(
        id: (j['id'] ?? '').toString(),
        author: (j['author'] ?? '').toString(),
        avatar: (j['avatar'] ?? '').toString(),
        rating: (j['rating'] as num?)?.toDouble(),
        content: (j['content'] ?? '').toString(),
        likes: (j['likes'] as num?)?.toInt() ?? 0,
        createdAtMs: (j['createdAtMs'] as num?)?.toInt() ?? 0,
      );

  String get dateLabel {
    if (createdAtMs <= 0) return '';
    final d = DateTime.fromMillisecondsSinceEpoch(createdAtMs);
    return '${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';
  }
}

class NovelReviewPage {
  final List<NovelReview> items;
  final bool hasMore;
  final String? nextCursor;

  const NovelReviewPage({this.items = const [], this.hasMore = false, this.nextCursor});

  factory NovelReviewPage.fromJson(Map<String, dynamic> j) => NovelReviewPage(
        items: ((j['items'] as List?) ?? const [])
            .whereType<Map>()
            .map((e) => NovelReview.fromJson(e.cast<String, dynamic>()))
            .where((r) => r.content.trim().isNotEmpty)
            .toList(),
        hasMore: j['hasMore'] == true,
        nextCursor: (j['nextCursor'] as String?)?.trim().isEmpty == false ? j['nextCursor'] as String : null,
      );
}

class NovelShelfEntry {
  final String pluginId;
  final String bookId;
  final String title;
  final String author;
  final String cover;
  final String chapterId;
  final int chapterIndex;
  final String chapterTitle;
  final int chapterCount;
  final double progressRatio;
  final int updatedAtMs;

  const NovelShelfEntry({
    required this.pluginId,
    required this.bookId,
    required this.title,
    this.author = '',
    this.cover = '',
    this.chapterId = '',
    this.chapterIndex = 0,
    this.chapterTitle = '',
    this.chapterCount = 0,
    this.progressRatio = 0,
    this.updatedAtMs = 0,
  });

  factory NovelShelfEntry.fromJson(Map<String, dynamic> j) => NovelShelfEntry(
        pluginId: (j['pluginId'] ?? '').toString(),
        bookId: (j['bookId'] ?? '').toString(),
        title: (j['title'] ?? '').toString(),
        author: (j['author'] ?? '').toString(),
        cover: normalizeDesktopCoverUrl((j['cover'] ?? '').toString()),
        chapterId: (j['chapterId'] ?? '').toString(),
        chapterIndex: (j['chapterIndex'] as num?)?.toInt() ?? 0,
        chapterTitle: (j['chapterTitle'] ?? '').toString(),
        chapterCount: (j['chapterCount'] as num?)?.toInt() ?? 0,
        progressRatio: (j['progressRatio'] as num?)?.toDouble() ?? 0,
        updatedAtMs: (j['updatedAtMs'] as num?)?.toInt() ?? 0,
      );

  String get progressLabel {
    if (chapterCount > 0) return '第 ${chapterIndex + 1} / $chapterCount 章';
    if (chapterTitle.isNotEmpty) return chapterTitle;
    return '未开始';
  }
}
