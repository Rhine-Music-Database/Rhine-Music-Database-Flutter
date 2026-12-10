// [file] lite_flick_audio_backend.dart - 区块索引: [lite-flick-source] [flick-native-audio-backend]
library;

import 'package:flutter/services.dart';

import '../../flick_bridge/api/audio_api.dart' as rust_audio;
import '../../flick_bridge/audio/source.dart' as rust_source;
import 'lite_flick_runtime.dart';

const String _liteAudioChannel = 'rhine.music.database/lite_audio';

// [lite-flick-source] LiteFlickSource
class LiteFlickSource {
  const LiteFlickSource._({this.path, this.url, this.headers = const {}});

  factory LiteFlickSource.fromUrl(String value) {
    final Uri? uri = Uri.tryParse(value);
    if (uri != null && (uri.scheme == 'http' || uri.scheme == 'https')) {
      return LiteFlickSource._(url: value);
    }
    if (uri != null && uri.scheme == 'file') {
      return LiteFlickSource._(path: uri.toFilePath());
    }
    return LiteFlickSource._(path: value);
  }

  const LiteFlickSource.staged(String path) : this._(path: path);

  final String? path;
  final String? url;
  final Map<String, String> headers;

  bool get isRemote => url != null;
}

abstract interface class LiteFlickAudioBackend {
  Future<void> ensureInitialized();

  Future<void> prepareEngine({int? preferredSampleRate});

  Future<rust_source.SourceIdentity> play(
    LiteFlickSource source, {
    double? positionSecs,
  });

  Future<void> pause();

  Future<void> resume();

  Future<void> seek(double positionSecs);

  Future<void> setVolume(double volume);

  Future<void> setReplaygain(double gainDb);

  Future<void> stop();

  Future<void> shutdown();

  String getState();

  rust_audio.AudioProgress? getProgress();

  rust_audio.AudioEventType? pollEvent();

  int? getSampleRate();

  int? getChannels();

  int? getBitDepth();

  int? getBitrate();
}

// [flick-native-audio-backend] FlickNativeAudioBackend
class FlickNativeAudioBackend implements LiteFlickAudioBackend {
  const FlickNativeAudioBackend({
    this.stagingChannel = const MethodChannel(_liteAudioChannel),
  });

  final MethodChannel stagingChannel;

  @override
  Future<void> ensureInitialized() => LiteFlickRuntime.instance.ensureInitialized();

  @override
  Future<void> prepareEngine({int? preferredSampleRate}) async {
    await ensureInitialized();
    await rust_audio.audioPrepareEngine(
      preferredSampleRate: preferredSampleRate,
    );
  }

  Future<LiteFlickSource> resolveSource(String value) async {
    final Uri? uri = Uri.tryParse(value);
    if (uri != null && uri.scheme == 'content') {
      final String? path = await stagingChannel.invokeMethod<String>(
        'stageAudioUri',
        <String, Object?>{'uri': value},
      );
      if (path == null || path.isEmpty) {
        throw const FormatException('无法暂存 content:// 音频文件');
      }
      return LiteFlickSource.staged(path);
    }
    return LiteFlickSource.fromUrl(value);
  }

  @override
  Future<rust_source.SourceIdentity> play(
    LiteFlickSource source, {
    double? positionSecs,
  }) async {
    await ensureInitialized();
    final String? url = source.url;
    if (url != null) {
      return rust_audio.audioPlayFromHttp(
        url: url,
        headers: source.headers,
        positionSecs: positionSecs,
      );
    }
    return rust_audio.audioPlay(
      path: source.path ?? '',
      positionSecs: positionSecs,
    );
  }

  @override
  Future<void> pause() async {
    await ensureInitialized();
    await rust_audio.audioPause();
  }

  @override
  Future<void> resume() async {
    await ensureInitialized();
    await rust_audio.audioResume();
  }

  @override
  Future<void> seek(double positionSecs) async {
    await ensureInitialized();
    await rust_audio.audioSeek(positionSecs: positionSecs);
  }

  @override
  Future<void> setVolume(double volume) async {
    await ensureInitialized();
    await rust_audio.audioSetVolume(volume: volume);
  }

  @override
  Future<void> setReplaygain(double gainDb) async {
    await ensureInitialized();
    await rust_audio.audioSetReplaygain(gainDb: gainDb);
  }

  @override
  Future<void> stop() async {
    if (!LiteFlickRuntime.instance.initialized) return;
    await rust_audio.audioStop();
  }

  @override
  Future<void> shutdown() async {
    if (!LiteFlickRuntime.instance.initialized) return;
    await rust_audio.audioShutdown();
  }

  @override
  String getState() {
    if (!LiteFlickRuntime.instance.initialized) return 'uninitialized';
    return rust_audio.audioGetState();
  }

  @override
  rust_audio.AudioProgress? getProgress() {
    if (!LiteFlickRuntime.instance.initialized) return null;
    return rust_audio.audioGetProgress();
  }

  @override
  rust_audio.AudioEventType? pollEvent() {
    if (!LiteFlickRuntime.instance.initialized) return null;
    return rust_audio.audioPollEvent();
  }

  @override
  int? getSampleRate() {
    if (!LiteFlickRuntime.instance.initialized) return null;
    return rust_audio.audioGetSampleRate();
  }

  @override
  int? getChannels() {
    if (!LiteFlickRuntime.instance.initialized) return null;
    final BigInt? channels = rust_audio.audioGetChannels();
    return channels?.toInt();
  }

  @override
  int? getBitDepth() {
    if (!LiteFlickRuntime.instance.initialized) return null;
    return rust_audio.audioGetBitDepth();
  }

  @override
  int? getBitrate() {
    if (!LiteFlickRuntime.instance.initialized) return null;
    return rust_audio.audioGetBitrate();
  }
}
