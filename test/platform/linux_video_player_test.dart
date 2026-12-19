import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rhine_music_database/platform/linux_video_player.dart';
import 'package:video_player_platform_interface/video_player_platform_interface.dart';

class _RecordingStreamHandler extends MockStreamHandler {
  int listens = 0;
  int cancels = 0;
  MockStreamHandlerEventSink? _sink;

  @override
  void onListen(Object? arguments, MockStreamHandlerEventSink events) {
    listens += 1;
    _sink = events;
  }

  @override
  void onCancel(Object? arguments) {
    cancels += 1;
    _sink = null;
  }

  void emit(Object? value) => _sink?.success(value);

  void emitError(String code, String message) =>
      _sink?.error(code: code, message: message);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const MethodChannel calls = MethodChannel(linuxVideoPlayerChannel);
  late List<MethodCall> methodCalls;
  late _RecordingStreamHandler events;

  setUp(() {
    methodCalls = <MethodCall>[];
    events = _RecordingStreamHandler();
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(calls, (MethodCall call) async {
          methodCalls.add(call);
          if (call.method == 'create') {
            return 7;
          }
          if (call.method == 'getPosition') {
            return 1250;
          }
          return null;
        });
  });

  tearDown(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(calls, null);
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockStreamHandler(
          EventChannel(linuxVideoPlayerEventChannel(7)),
          null,
        );
  });

  test('creates a network player and forwards controls', () async {
    final LinuxVideoPlayerPlatform platform = LinuxVideoPlayerPlatform();
    final int? playerId = await platform.createWithOptions(
      VideoCreationOptions(
        dataSource: DataSource(
          sourceType: DataSourceType.network,
          uri: 'https://example.test/song.mp4',
        ),
        viewType: VideoViewType.textureView,
      ),
    );

    expect(playerId, 7);
    expect(methodCalls.single.method, 'create');
    expect(methodCalls.single.arguments, <String, Object?>{
      'uri': 'https://example.test/song.mp4',
      'sourceType': 'network',
    });

    await platform.setLooping(7, true);
    await platform.play(7);
    await platform.pause(7);
    await platform.seekTo(7, const Duration(milliseconds: 4200));
    await platform.setPlaybackSpeed(7, 1.5);
    expect(await platform.getPosition(7), const Duration(milliseconds: 1250));
    await platform.dispose(7);

    expect(methodCalls.map((MethodCall call) => call.method).toList(), <String>[
      'create',
      'setLooping',
      'play',
      'pause',
      'seekTo',
      'setPlaybackSpeed',
      'getPosition',
      'dispose',
    ]);
    expect(methodCalls[4].arguments, <String, Object?>{
      'playerId': 7,
      'positionMs': 4200,
    });
  });

  test('rejects unsupported asset data sources', () async {
    final LinuxVideoPlayerPlatform platform = LinuxVideoPlayerPlatform();
    await expectLater(
      platform.createWithOptions(
        VideoCreationOptions(
          dataSource: DataSource(
            sourceType: DataSourceType.asset,
            asset: 'assets/video.mp4',
          ),
          viewType: VideoViewType.textureView,
        ),
      ),
      throwsA(
        isA<PlatformException>().having(
          (PlatformException error) => error.code,
          'code',
          'unsupported-source',
        ),
      ),
    );
    expect(methodCalls, isEmpty);
  });

  test('decodes GStreamer events into video_player events', () async {
    final LinuxVideoPlayerPlatform platform = LinuxVideoPlayerPlatform();
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockStreamHandler(
          EventChannel(linuxVideoPlayerEventChannel(7)),
          events,
        );
    final List<VideoEvent> received = <VideoEvent>[];
    final StreamSubscription<VideoEvent> subscription = platform
        .videoEventsFor(7)
        .listen(received.add);
    await pumpEventQueue();

    events.emit(<String, Object?>{
      'type': 'initialized',
      'durationMs': 60000,
      'width': 1920,
      'height': 1080,
      'rotationCorrection': 0,
    });
    events.emit(<String, Object?>{'type': 'bufferingStart'});
    events.emit(<String, Object?>{
      'type': 'isPlayingStateUpdate',
      'isPlaying': true,
    });
    events.emit(<String, Object?>{'type': 'completed'});
    await pumpEventQueue();

    expect(received, hasLength(4));
    expect(received[0].eventType, VideoEventType.initialized);
    expect(received[0].duration, const Duration(milliseconds: 60000));
    expect(received[0].size, const Size(1920, 1080));
    expect(received[1].eventType, VideoEventType.bufferingStart);
    expect(received[2].eventType, VideoEventType.isPlayingStateUpdate);
    expect(received[2].isPlaying, isTrue);
    expect(received[3].eventType, VideoEventType.completed);

    await subscription.cancel();
    expect(events.cancels, 1);
  });

  test('surfaces GStreamer errors as platform exceptions', () async {
    final LinuxVideoPlayerPlatform platform = LinuxVideoPlayerPlatform();
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockStreamHandler(
          EventChannel(linuxVideoPlayerEventChannel(7)),
          events,
        );
    final List<Object> errors = <Object>[];
    final StreamSubscription<VideoEvent> subscription = platform
        .videoEventsFor(7)
        .listen((_) {}, onError: errors.add);
    await pumpEventQueue();

    events.emitError('gstreamer-error', 'decode failed');
    await pumpEventQueue();

    expect(errors, hasLength(1));
    expect(errors.single, isA<PlatformException>());
    expect((errors.single as PlatformException).message, 'decode failed');
    await subscription.cancel();
  });

  test('renders a Flutter texture for the player id', () {
    final LinuxVideoPlayerPlatform platform = LinuxVideoPlayerPlatform();
    final Widget widget = platform.buildViewWithOptions(
      const VideoViewOptions(playerId: 7),
    );
    expect(widget, isA<Texture>());
    expect((widget as Texture).textureId, 7);
  });

  test(
    'registerWith installs the Linux platform implementation idempotently',
    () {
      final VideoPlayerPlatform previous = VideoPlayerPlatform.instance;
      try {
        LinuxVideoPlayerPlatform.registerWith();
        final VideoPlayerPlatform first = VideoPlayerPlatform.instance;
        LinuxVideoPlayerPlatform.registerWith();
        expect(first, isA<LinuxVideoPlayerPlatform>());
        expect(VideoPlayerPlatform.instance, same(first));
      } finally {
        VideoPlayerPlatform.instance = previous;
      }
    },
  );
}
