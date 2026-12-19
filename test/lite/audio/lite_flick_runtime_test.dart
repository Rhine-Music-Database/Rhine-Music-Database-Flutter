import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rhine_music_database/lite/audio/flick/lite_flick_runtime.dart';

void main() {
  test('native audio only requests an Android context on Android', () {
    expect(liteFlickNeedsAndroidContext(TargetPlatform.android), isTrue);
    expect(liteFlickNeedsAndroidContext(TargetPlatform.linux), isFalse);
    expect(liteFlickNeedsAndroidContext(TargetPlatform.windows), isFalse);
    expect(liteFlickNeedsAndroidContext(TargetPlatform.macOS), isFalse);
  });

  test(
    'failed Flick initialization can be retried in the same process',
    () async {
      int attempts = 0;
      final LiteFlickRuntime runtime = LiteFlickRuntime.test(() async {
        attempts += 1;
        if (attempts == 1) throw StateError('transient bridge failure');
      });

      await expectLater(runtime.ensureInitialized(), throwsStateError);
      expect(runtime.initialized, isFalse);

      await runtime.ensureInitialized();
      expect(attempts, 2);
      expect(runtime.initialized, isTrue);
    },
  );

  test('concurrent callers share one Flick initialization attempt', () async {
    int attempts = 0;
    final LiteFlickRuntime runtime = LiteFlickRuntime.test(() async {
      attempts += 1;
      await Future<void>.delayed(const Duration(milliseconds: 10));
    });

    await Future.wait(<Future<void>>[
      runtime.ensureInitialized(),
      runtime.ensureInitialized(),
    ]);

    expect(attempts, 1);
    expect(runtime.initialized, isTrue);
  });
}
