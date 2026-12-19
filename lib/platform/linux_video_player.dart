// [file] linux_video_player.dart - 区块索引: [linux-video-player]
import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:video_player_platform_interface/video_player_platform_interface.dart';

const String linuxVideoPlayerChannel = 'rhine.music/linux_video';

String linuxVideoPlayerEventChannel(int playerId) =>
    'rhine.music/linux_video/$playerId/events';

// [linux-video-player] LinuxVideoPlayerPlatform
/// GStreamer-backed Linux implementation of the `video_player` contract.
class LinuxVideoPlayerPlatform extends VideoPlayerPlatform {
  LinuxVideoPlayerPlatform({MethodChannel? channel})
    : _channel = channel ?? const MethodChannel(linuxVideoPlayerChannel);

  final MethodChannel _channel;
  final Map<int, StreamController<VideoEvent>> _events =
      <int, StreamController<VideoEvent>>{};
  final Map<int, StreamSubscription<dynamic>> _subscriptions =
      <int, StreamSubscription<dynamic>>{};

  static void registerWith() {
    if (VideoPlayerPlatform.instance is! LinuxVideoPlayerPlatform) {
      VideoPlayerPlatform.instance = LinuxVideoPlayerPlatform();
    }
  }

  @override
  Future<void> init() async {
    await _channel.invokeMethod<void>('init');
  }

  @override
  Future<int?> createWithOptions(VideoCreationOptions options) async {
    final DataSource source = options.dataSource;
    if (source.sourceType != DataSourceType.network &&
        source.sourceType != DataSourceType.file) {
      throw PlatformException(
        code: 'unsupported-source',
        message: 'Linux 视频播放仅支持网络地址和本地文件',
      );
    }
    final String uri = source.uri ?? '';
    if (uri.isEmpty) {
      throw PlatformException(code: 'invalid-source', message: '视频地址为空');
    }
    final int? playerId = await _channel.invokeMethod<int>(
      'create',
      <String, Object?>{'uri': uri, 'sourceType': source.sourceType.name},
    );
    if (playerId == null || playerId <= 0) {
      throw PlatformException(
        code: 'create-failed',
        message: '无法创建 Linux 视频播放器',
      );
    }
    return playerId;
  }

  @override
  Stream<VideoEvent> videoEventsFor(int playerId) {
    final StreamController<VideoEvent> controller =
        StreamController<VideoEvent>();
    _events[playerId] = controller;
    final EventChannel channel = EventChannel(
      linuxVideoPlayerEventChannel(playerId),
    );
    _subscriptions[playerId] = channel.receiveBroadcastStream().listen(
      (dynamic message) {
        if (controller.isClosed || message is! Map) {
          return;
        }
        final Map<String, Object?> event = <String, Object?>{
          for (final MapEntry<dynamic, dynamic> entry in message.entries)
            '${entry.key}': entry.value,
        };
        if (event['type'] == 'error') {
          controller.addError(
            PlatformException(
              code: event['code']?.toString() ?? 'video-error',
              message: event['message']?.toString() ?? 'Linux 视频解码失败',
            ),
          );
          return;
        }
        final VideoEvent? decoded = _decodeEvent(event);
        if (decoded != null) {
          controller.add(decoded);
        }
      },
      onError: (Object error, StackTrace stackTrace) {
        if (!controller.isClosed) {
          controller.addError(error, stackTrace);
        }
      },
    );
    controller.onCancel = () async {
      final StreamSubscription<dynamic>? subscription = _subscriptions.remove(
        playerId,
      );
      await subscription?.cancel();
      if (identical(_events[playerId], controller)) {
        _events.remove(playerId);
      }
    };
    return controller.stream;
  }

  static VideoEvent? _decodeEvent(Map<String, Object?> event) {
    switch (event['type']) {
      case 'initialized':
        return VideoEvent(
          eventType: VideoEventType.initialized,
          duration: Duration(milliseconds: _intValue(event['durationMs'])),
          size: Size(
            _doubleValue(event['width']).toDouble(),
            _doubleValue(event['height']).toDouble(),
          ),
          rotationCorrection: _intValue(event['rotationCorrection']),
        );
      case 'completed':
        return VideoEvent(eventType: VideoEventType.completed);
      case 'bufferingStart':
        return VideoEvent(eventType: VideoEventType.bufferingStart);
      case 'bufferingEnd':
        return VideoEvent(eventType: VideoEventType.bufferingEnd);
      case 'isPlayingStateUpdate':
        return VideoEvent(
          eventType: VideoEventType.isPlayingStateUpdate,
          isPlaying: event['isPlaying'] == true,
        );
      default:
        return VideoEvent(eventType: VideoEventType.unknown);
    }
  }

  static int _intValue(Object? value) => value is num ? value.toInt() : 0;

  static double _doubleValue(Object? value) =>
      value is num ? value.toDouble() : 0;

  @override
  Future<void> dispose(int playerId) async {
    final StreamSubscription<dynamic>? subscription = _subscriptions.remove(
      playerId,
    );
    await subscription?.cancel();
    final StreamController<VideoEvent>? controller = _events.remove(playerId);
    if (controller != null && !controller.isClosed) {
      await controller.close();
    }
    await _channel.invokeMethod<void>('dispose', <String, Object?>{
      'playerId': playerId,
    });
  }

  @override
  Future<void> setLooping(int playerId, bool looping) =>
      _invoke('setLooping', playerId, <String, Object?>{'looping': looping});

  @override
  Future<void> play(int playerId) => _invoke('play', playerId);

  @override
  Future<void> pause(int playerId) => _invoke('pause', playerId);

  // Rhine owns MV audio; the GStreamer pipeline intentionally uses a fakesink.
  @override
  Future<void> setVolume(int playerId, double volume) => Future<void>.value();

  @override
  Future<void> seekTo(int playerId, Duration position) => _invoke(
    'seekTo',
    playerId,
    <String, Object?>{'positionMs': position.inMilliseconds},
  );

  @override
  Future<void> setPlaybackSpeed(int playerId, double speed) =>
      _invoke('setPlaybackSpeed', playerId, <String, Object?>{'speed': speed});

  @override
  Future<Duration> getPosition(int playerId) async {
    final int? milliseconds = await _channel.invokeMethod<int>(
      'getPosition',
      <String, Object?>{'playerId': playerId},
    );
    return Duration(milliseconds: milliseconds ?? 0);
  }

  @override
  Widget buildViewWithOptions(VideoViewOptions options) =>
      Texture(textureId: options.playerId);

  @override
  Widget buildView(int playerId) => Texture(textureId: playerId);

  @override
  Future<void> setMixWithOthers(bool mixWithOthers) => Future<void>.value();

  @override
  Future<void> setAllowBackgroundPlayback(bool allowBackgroundPlayback) =>
      Future<void>.value();

  @override
  Future<void> setPreventsDisplaySleepDuringVideoPlayback(
    int playerId,
    bool preventsDisplaySleepDuringVideoPlayback,
  ) => Future<void>.value();

  @override
  Future<List<VideoAudioTrack>> getAudioTracks(int playerId) async =>
      const <VideoAudioTrack>[];

  @override
  Future<void> selectAudioTrack(int playerId, String trackId) =>
      Future<void>.value();

  @override
  Future<List<VideoTrack>> getVideoTracks(int playerId) async =>
      const <VideoTrack>[];

  @override
  Future<void> selectVideoTrack(int playerId, VideoTrack? track) =>
      Future<void>.value();

  Future<void> _invoke(
    String method,
    int playerId, [
    Map<String, Object?> arguments = const <String, Object?>{},
  ]) => _channel.invokeMethod<void>(method, <String, Object?>{
    'playerId': playerId,
    ...arguments,
  });
}
