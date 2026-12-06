import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rhine_music_database/platform/media_kit.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const MethodChannel channel = MethodChannel(mediaKitChannelName);
  late List<MethodCall> calls;

  Map<String, Object?> capabilities({
    bool available = true,
    String serviceLauncher = 'media-kit',
    String notificationLifecycle = 'media-kit',
    bool wakeLock = true,
    bool miPlaySupported = false,
    int? sampleRateHzMin = 8000,
    int? sampleRateHzMax = 192000,
  }) {
    return <String, Object?>{
      'available': available,
      'serviceLauncher': serviceLauncher,
      'notificationLifecycle': notificationLifecycle,
      'wakeLock': wakeLock,
      'miPlaySupported': miPlaySupported,
      'sampleRateHzMin': sampleRateHzMin,
      'sampleRateHzMax': sampleRateHzMax,
    };
  }

  setUp(() {
    calls = <MethodCall>[];
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (MethodCall call) async {
      calls.add(call);
      return capabilities(miPlaySupported: true);
    });
  });

  tearDown(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, null);
  });

  group('MediaKitCapabilities', () {
    test('parses the native snapshot without inventing support', () {
      final MediaKitCapabilities parsed =
          MediaKitCapabilities.tryParse(capabilities(
        sampleRateHzMin: 44100,
        sampleRateHzMax: 96000,
      ))!;

      expect(parsed.available, isTrue);
      expect(parsed.serviceLauncher, 'media-kit');
      expect(parsed.notificationLifecycle, 'media-kit');
      expect(parsed.wakeLock, isTrue);
      expect(parsed.miPlaySupported, isFalse);
      expect(parsed.sampleRateHzMin, 44100);
      expect(parsed.sampleRateHzMax, 96000);
      expect(parsed.toMap(), capabilities(
        sampleRateHzMin: 44100,
        sampleRateHzMax: 96000,
      ));
    });

    test('missing or impossible fields fall back to unsupported and null',
        () {
      final MediaKitCapabilities parsed =
          MediaKitCapabilities.tryParse(<String, Object?>{
        'available': 'yes',
        'serviceLauncher': 1,
        'sampleRateHzMin': -1,
        'sampleRateHzMax': double.infinity,
      })!;

      expect(parsed.available, isFalse);
      expect(parsed.serviceLauncher, '');
      expect(parsed.notificationLifecycle, '');
      expect(parsed.wakeLock, isFalse);
      expect(parsed.miPlaySupported, isFalse);
      expect(parsed.sampleRateHzMin, isNull);
      expect(parsed.sampleRateHzMax, isNull);
    });

    test('non-map payload is rejected', () {
      expect(MediaKitCapabilities.tryParse(<String>['not', 'a', 'map']),
          isNull);
    });
  });

  group('MethodChannelMediaKit', () {
    test('sends one capabilities call and adopts the native snapshot', () async {
      final MethodChannelMediaKit mediaKit = MethodChannelMediaKit();
      final MediaKitCapabilities parsed = await mediaKit.capabilities();

      expect(calls, hasLength(1));
      expect(calls.single.method, 'capabilities');
      expect(parsed.miPlaySupported, isTrue);
      expect(parsed.wakeLock, isTrue);

      await mediaKit.dispose();
    });

    test('is inert after dispose', () async {
      final MethodChannelMediaKit mediaKit = MethodChannelMediaKit();
      await mediaKit.dispose();

      expect(await mediaKit.capabilities(), MediaKitCapabilities.unavailable);
      expect(calls, isEmpty);
    });

    test('missing platform reports unavailable instead of throwing', () async {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, null);
      final MethodChannelMediaKit mediaKit = MethodChannelMediaKit();

      expect(await mediaKit.capabilities(), MediaKitCapabilities.unavailable);
      await mediaKit.dispose();
    });
  });

  group('source and build guards', () {
    String readSource(String path) {
      final File file = File(path);
      expect(file.existsSync(), isTrue, reason: 'missing $path');
      return file.readAsStringSync();
    }

    test('media-kit direct imports stay behind one Kotlin boundary', () {
      final String bridge = readSource(
        'android/app/src/main/kotlin/rhine/music/database/porting/MediaKitBridge.kt',
      );
      final String service = readSource(
        'android/app/src/main/kotlin/rhine/music/database/porting/MediaPlaybackService.kt',
      );
      final String host = readSource(
        'android/app/src/main/kotlin/rhine/music/database/porting/MediaSessionHost.kt',
      );

      expect(bridge, contains('import com.moriafly.mediakit.core.MediaKit'));
      expect(bridge, contains('MediaNotificationPost.Strategy.InForeground'));
      expect(bridge, contains('WakeLockManager'));
      expect(service, isNot(contains('com.moriafly.mediakit')));
      expect(host, isNot(contains('com.moriafly.mediakit')));
      expect(service, contains('MediaKitServiceBridge'));
      expect(service, contains('mediaKitBridge?.setPlaying('));
    });

    test(
      'service activation and the shared host capability channel are wired',
      () {
        final String host = readSource(
          'android/app/src/main/kotlin/rhine/music/database/porting/MediaSessionHost.kt',
        );
        final String modeHost = readSource(
          'android/app/src/main/kotlin/rhine/music/database/ModeFlutterActivity.kt',
        );
        final String channel = readSource(
          'android/app/src/main/kotlin/rhine/music/database/porting/MediaKitChannel.kt',
        );

        expect(host, contains('MediaKitPlatformBridge.tryStartService'));
        expect(modeHost, contains('MediaKitChannel.install('));
        expect(modeHost, contains('MediaKitChannel.uninstall(this)'));
        expect(channel, contains('rhine.music.database/media_kit'));
        expect(channel, contains('METHOD_CAPABILITIES = "capabilities"'));
      },
    );

    test('Gradle, Manifest, CI and license packaging carry the component', () {
      // media-kit 是子模块：未初始化时这里没有 LICENSE，跳过而不是报失败。
      if (!File('third_party/media-kit/LICENSE').existsSync()) {
        markTestSkipped('media-kit 子模块未初始化');
        return;
      }
      final String settings = readSource('android/settings.gradle.kts');
      final String appBuild = readSource('android/app/build.gradle.kts');
      final String manifest =
          readSource('android/app/src/main/AndroidManifest.xml');
      final String workflow = readSource('.github/workflows/flutter.yaml');
      final String packager = readSource('scripts/package-resources.cjs');
      final String notice = readSource('NOTICE');
      final String mediaKitLicense = readSource('third_party/media-kit/LICENSE');

      expect(settings, contains('include(":media-kit-core")'));
      expect(appBuild, contains('implementation(project(":media-kit-core"))'));
      expect(manifest, contains('android.permission.WAKE_LOCK'));
      expect(workflow, contains('third_party/media-kit'));
      expect(packager, contains("'MediaKit-LICENSE'"));
      expect(notice, contains('LGPL-2.1-or-later'));
      expect(mediaKitLicense, contains('GNU LESSER GENERAL PUBLIC LICENSE'));
    });
  });
}
