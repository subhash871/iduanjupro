import 'package:flutter_test/flutter_test.dart';
import 'package:iduanju_desktop/core/app_controller.dart';
import 'package:iduanju_desktop/core/models.dart';

void main() {
  group('AppController.shouldMarkFirstFrameReady', () {
    test('stays false when only dimensions/duration arrive before playback advances', () {
      expect(
        AppController.shouldMarkFirstFrameReady(
          width: 1280,
          height: 720,
          position: Duration.zero,
          buffering: true,
        ),
        isFalse,
      );
      expect(
        AppController.shouldMarkFirstFrameReady(
          width: 1280,
          height: 720,
          position: Duration.zero,
          buffering: false,
        ),
        isFalse,
      );
      expect(
        AppController.shouldMarkFirstFrameReady(
          width: 1280,
          height: 720,
          position: const Duration(milliseconds: 500),
          buffering: true,
        ),
        isFalse,
      );
    });

    test('becomes true once buffering ends and playback timeline advances', () {
      expect(
        AppController.shouldMarkFirstFrameReady(
          width: 1280,
          height: 720,
          position: const Duration(milliseconds: 80),
          buffering: false,
        ),
        isTrue,
      );
      expect(
        AppController.shouldMarkFirstFrameReady(
          width: 0,
          height: 0,
          position: const Duration(milliseconds: 350),
          buffering: false,
        ),
        isTrue,
      );
    });
  });

  group('Issue #62 & #56: live playback speed & video volume settings', () {
    test('effectiveRateFor locks live channels to 1.0x while preserving VOD rate', () {
      expect(AppController.effectiveRateFor(2.0, isLive: true), 1.0);
      expect(AppController.effectiveRateFor(0.5, isLive: true), 1.0);
      expect(AppController.effectiveRateFor(1.75, isLive: false), 1.75);
      expect(AppController.effectiveRateFor(5.0, isLive: false), 3.0);
      expect(AppController.effectiveRateFor(0.1, isLive: false), 0.5);
    });

    test('AppSettings.videoVolume defaults to 1.0 and round-trips with clamping', () {
      const defaults = AppSettings();
      expect(defaults.videoVolume, 1.0);

      final parsed = AppSettings.fromJson({'videoVolume': 0.35});
      expect(parsed.videoVolume, closeTo(0.35, 1e-6));
      expect(parsed.toJson()['videoVolume'], closeTo(0.35, 1e-6));

      expect(AppSettings.fromJson({'videoVolume': -0.4}).videoVolume, 0.0);
      expect(AppSettings.fromJson({'videoVolume': 1.8}).videoVolume, 1.0);
      expect(AppSettings.fromJson(const {}).videoVolume, 1.0);
    });

    test('AppSettings.musicVolume defaults to 1.0 and round-trips with clamping', () {
      const defaults = AppSettings();
      expect(defaults.musicVolume, 1.0);

      final parsed = AppSettings.fromJson({'musicVolume': 0.42});
      expect(parsed.musicVolume, closeTo(0.42, 1e-6));
      expect(parsed.toJson()['musicVolume'], closeTo(0.42, 1e-6));

      expect(AppSettings.fromJson({'musicVolume': -0.2}).musicVolume, 0.0);
      expect(AppSettings.fromJson({'musicVolume': 1.5}).musicVolume, 1.0);
      expect(AppSettings.fromJson(const {}).musicVolume, 1.0);
    });
  });

  group('Local stream open error detection, cache expiry & diagnostics', () {
    test('PlayResult.isExpiredAt handles seconds, milliseconds and 20s margin', () {
      final now = DateTime.fromMillisecondsSinceEpoch(1_700_000_000_000);
      final stream = const StreamItem(
        name: '1080P',
        url: 'https://cdn.example.com/a.mp4',
        format: 'mp4',
        headers: {},
      );
      final freshSec = PlayResult.fromJson({
        'streams': [
          {'name': '1080P', 'url': stream.url, 'format': 'mp4'},
        ],
        'expiresAt': 1_700_000_120,
      });
      expect(freshSec.isExpiredAt(now), isFalse);

      final almostExpiredSec = PlayResult(
        streams: [stream],
        danmaku: const [],
        expiresAt: 1_700_000_010,
      );
      expect(almostExpiredSec.isExpiredAt(now), isTrue);

      final expiredMs = PlayResult(
        streams: [stream],
        danmaku: const [],
        expiresAt: 1_699_999_990_000,
      );
      expect(expiredMs.isExpiredAt(now), isTrue);

      final noExpiry = PlayResult(streams: [stream], danmaku: const []);
      expect(noExpiry.isExpiredAt(now), isFalse);
    });

    test('isEpisodeCacheEntryValid rejects expired, stale, or empty entries', () {
      final now = DateTime.fromMillisecondsSinceEpoch(1_700_000_000_000);
      final stream = const StreamItem(
        name: '默认',
        url: 'https://cdn.example.com/ep1.mp4',
        format: 'mp4',
        headers: {},
      );
      final valid = PlayResult(
        streams: [stream],
        danmaku: const [],
        expiresAt: 1_700_000_300,
      );
      expect(
        AppController.isEpisodeCacheEntryValid(
          valid,
          now.subtract(const Duration(minutes: 3)),
          now,
        ),
        isTrue,
      );
      expect(
        AppController.isEpisodeCacheEntryValid(
          valid,
          now.subtract(const Duration(minutes: 8)),
          now,
        ),
        isFalse,
      );
      expect(
        AppController.isEpisodeCacheEntryValid(
          PlayResult(streams: [stream], danmaku: const [], expiresAt: 1_700_000_005),
          now.subtract(const Duration(seconds: 5)),
          now,
        ),
        isFalse,
      );
      expect(
        AppController.isEpisodeCacheEntryValid(
          const PlayResult(streams: [], danmaku: []),
          now,
          now,
        ),
        isFalse,
      );
    });

    test('isStreamOpenOrNetworkError distinguishes open errors from hwdec errors', () {
      expect(
        AppController.isStreamOpenOrNetworkError(
          'Failed to open http://127.0.0.1:50208/stream/f914ee1f122e4b6eb43a7117640b1b3a.mp4.',
        ),
        isTrue,
      );
      expect(AppController.isStreamOpenOrNetworkError('Connection timed out'), isTrue);
      expect(AppController.isStreamOpenOrNetworkError('VideoToolbox hwdec init failed'), isFalse);
    });

    test('formatPlaybackFailureMessage includes proxy root cause when available', () {
      expect(
        AppController.formatPlaybackFailureMessage(
          'Failed to open http://127.0.0.1:50208/stream/abc.mp4.',
          proxyReason: '上游返回 HTTP 403 (cdn.example.com)',
        ),
        '播放失败：上游返回 HTTP 403 (cdn.example.com)（Failed to open http://127.0.0.1:50208/stream/abc.mp4.）',
      );
      expect(
        AppController.formatPlaybackFailureMessage('Failed to open foo'),
        '播放失败：Failed to open foo',
      );
    });
  });
}
