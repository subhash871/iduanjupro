import 'package:flutter_test/flutter_test.dart';
import 'package:iduanju_desktop/core/models.dart';
import 'package:iduanju_desktop/core/novel_models.dart';

void main() {
  test('normalizeDesktopCoverUrl converts unsigned HEIC/HEIF cover URLs to PNG', () {
    expect(
      normalizeDesktopCoverUrl('https://p6-novel.byteimg.com/origin/novel-images/abc~tplv-noop.heic'),
      'https://p6-novel.byteimg.com/origin/novel-images/abc~tplv-noop.png',
    );
    expect(
      normalizeDesktopCoverUrl('https://cdn.example.com/album/cover.HEIF?w=500#v1'),
      'https://cdn.example.com/album/cover.png?w=500#v1',
    );
    expect(
      normalizeDesktopCoverUrl('https://oss.example.com/a.jpg?x-oss-process=image/format,heic'),
      'https://oss.example.com/a.jpg?x-oss-process=image/format,png',
    );
    expect(
      normalizeDesktopCoverUrl('https://api.example.com/cover?id=1&format=heif'),
      'https://api.example.com/cover?id=1&format=png',
    );
  });

  test('normalizeDesktopCoverUrl preserves signed URLs and local Rust proxy URLs', () {
    const signed =
        'https://p3-reading-sign.fqnovelpic.com/novel-pic/a~tplv-resize:225:0.heic?x-expires=1&x-signature=abc';
    expect(normalizeDesktopCoverUrl(signed), signed);

    const localProxy = 'http://127.0.0.1:45678/image/deadbeef.heic';
    expect(normalizeDesktopCoverUrl(localProxy), localProxy);
  });

  test('MusicTrack and NovelItem models normalize unsigned HEIC covers to PNG', () {
    final track = MusicTrack.fromJson({
      'id': '1',
      'pluginId': 'qs',
      'platform': '汽水',
      'title': '测试',
      'artist': '歌手',
      'cover': 'https://p3-luna.ibyteimg.com/img/tos-cn-i-1/abc~c5_720x720.heic',
    });
    expect(track.cover, 'https://p3-luna.ibyteimg.com/img/tos-cn-i-1/abc~c5_720x720.png');

    final novel = NovelItem.fromJson({
      'id': 'n1',
      'pluginId': 'fanqie',
      'title': '测试小说',
      'cover': 'https://p6-novel.byteimg.com/origin/novel-images/abc~tplv-noop.heic',
    });
    expect(novel.cover, 'https://p6-novel.byteimg.com/origin/novel-images/abc~tplv-noop.png');
  });
}
