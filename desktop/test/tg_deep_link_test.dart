import 'package:flutter_test/flutter_test.dart';
import 'package:iduanju_desktop/core/tg_models.dart';

void main() {
  group('TgDeepLink & TgChannel desktop in-app router', () {
    test('normalizes public channel usernames and rejects invites/bots/reserved paths', () {
      expect(TgChannel.normalize('durov'), 'durov');
      expect(TgChannel.normalize('@AV16899'), 'AV16899');
      expect(TgChannel.normalize('t.me/s/AV16899?before=88'), 'AV16899');
      expect(TgChannel.normalize('t.me/AV16899/123'), 'AV16899');
      expect(TgChannel.normalize('t.me/+InviteHash123'), isNull);
      expect(TgChannel.normalize('t.me/joinchat/InviteHash123'), isNull);
      expect(TgChannel.normalize('t.me/c/123456789/10'), isNull);
      expect(TgChannel.normalize('t.me/FilesBot?start=vid_99'), isNull);
      expect(TgChannel.normalize('t.me/addstickers/pack'), isNull);
    });

    test('classifies channel, post, bot, invite, private chat, and tg:// URIs', () {
      final ch = TgDeepLink.parse('t.me/AV16899');
      expect(ch, isA<TgDeepLinkChannel>());
      expect((ch as TgDeepLinkChannel).username, 'AV16899');
      expect(ch.msgId, isNull);

      final post = TgDeepLink.parse('t.me/AV16899/456');
      expect(post, isA<TgDeepLinkChannel>());
      expect((post as TgDeepLinkChannel).username, 'AV16899');
      expect(post.msgId, 456);

      final mention = TgDeepLink.parse('@telegram_news');
      expect(mention, isA<TgDeepLinkChannel>());
      expect((mention as TgDeepLinkChannel).username, 'telegram_news');

      final bot = TgDeepLink.parse('t.me/ShowFileBot?start=ep_42');
      expect(bot, isA<TgDeepLinkBot>());
      expect((bot as TgDeepLinkBot).bot, 'ShowFileBot');
      expect(bot.payload, 'ep_42');

      final inv = TgDeepLink.parse('t.me/+XyZ_123-abc');
      expect(inv, isA<TgDeepLinkInvite>());
      expect((inv as TgDeepLinkInvite).hash, 'XyZ_123-abc');

      final priv = TgDeepLink.parse('t.me/c/1987654321/55');
      expect(priv, isA<TgDeepLinkPrivateChat>());
      expect((priv as TgDeepLinkPrivateChat).chatId, -1001987654321);
      expect(priv.msgId, 55);

      expect(TgDeepLink.parse('t.me/share/url?url=example.com'), isNull);
      expect(TgDeepLink.parse('example.com/AV16899'), isNull);
    });

    test('detects >20MB large video requiring MTProto resolve', () {
      final largeVid = TgMedia.fromJson({'kind': 'video', 'thumb': 'thumb.jpg', 'duration': 740});
      expect(largeVid.isVideoOrGif, isTrue);
      expect(largeVid.requiresMtprotoResolve, isTrue);
      expect(largeVid.durationLabel, '12:20');
    });
  });
}
