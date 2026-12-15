import 'package:flutter_test/flutter_test.dart';
import 'package:iduanju_desktop/core/models.dart';
import 'package:iduanju_desktop/core/search_grouper.dart';

void main() {
  group('SearchResultGrouper', () {
    test('normalizes quality noise while preserving seasons', () {
      expect(
        SearchResultGrouper.normalizeTitle('庆余年（HD国语）'),
        SearchResultGrouper.normalizeTitle('庆余年 4K'),
      );
      expect(
        SearchResultGrouper.normalizeTitle('庆余年 第二季 [1080P]'),
        SearchResultGrouper.normalizeTitle('庆余年第2季'),
      );
      expect(
        SearchResultGrouper.normalizeTitle('庆余年 S2'),
        SearchResultGrouper.normalizeTitle('庆余年第二季'),
      );
      expect(
        SearchResultGrouper.normalizeTitle('庆余年第一季'),
        isNot(SearchResultGrouper.normalizeTitle('庆余年第二季')),
      );
    });

    test('groups duplicate titles and prioritizes pinned + complete primary', () {
      const a = MediaItem(id: '1', pluginId: 'src.a', title: '庆余年（HD）', cover: '', episodeCount: 30);
      const b = MediaItem(id: '2', pluginId: 'src.b', title: '庆余年 4K', cover: 'https://img.example.com/1.jpg', episodeCount: 46);
      const c = MediaItem(id: '3', pluginId: 'src.c', title: '庆余年第二季', cover: 'https://img.example.com/2.jpg', episodeCount: 36);

      final groups = SearchResultGrouper.group([a, b, c], pinnedSourceIds: {'src.b'});
      expect(groups.length, 2);
      expect(groups[0].sourceCount, 2);
      expect(groups[0].primary.id, '2');
      expect(groups[1].sourceCount, 1);
      expect(groups[1].primary.id, '3');
    });
  });

  group('DetailBlock & CategoryDef.isHome', () {
    test('parses blocks and isHome cleanly from JSON', () {
      final cat = CategoryDef.fromJson({'id': 'home', 'name': '首页', 'isHome': true});
      expect(cat.isHome, isTrue);

      final detail = MediaDetail.fromJson({
        'id': 'p1',
        'pluginId': 'com.test',
        'title': '测试',
        'cover': '',
        'desc': '',
        'tags': [],
        'actors': [],
        'lines': [],
        'chapters': [],
        'blocks': [
          {'type': 'text', 'text': '标题', 'style': 'heading'},
          {'type': 'image', 'url': 'https://example.com/1.jpg', 'caption': '说明'},
          {'type': 'video', 'url': 'https://example.com/v.m3u8', 'proxiedUrl': 'http://127.0.0.1:9999/s/1', 'format': 'hls'},
        ],
        'nestedItems': [
          {'id': 'n1', 'pluginId': 'com.test', 'title': '子篇1', 'cover': ''},
          {'id': 'n2', 'pluginId': 'com.test', 'title': '子篇2', 'cover': ''},
        ],
      });
      expect(detail.blocks.length, 3);
      expect(detail.blocks[0].isHeading, isTrue);
      expect(detail.blocks[1].caption, '说明');
      expect(detail.blocks[2].playableUrl, 'http://127.0.0.1:9999/s/1');
      expect(detail.nestedItems.map((e) => e.id).toList(), ['n1', 'n2']);
    });
  });
}
